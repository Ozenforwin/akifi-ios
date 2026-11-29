import Foundation
import Observation

// «Новые оплаты» (1.6.1, Vladimir: «Делай»): Apple Pay payments that a
// Shortcuts automation hands over — «Транзакция» → «Записать оплату»
// (`RecordPaymentIntent`). They wait here, on this device only, until the
// user files them: «Записать» books the prepared draft through the same
// path as quick entry; «Изменить» opens the full form. Third-party apps
// can't read Wallet themselves (FinanceKit is US-only, Apple Card / Cash),
// so the automation is the only way in.

/// One payment waiting to be filed.
struct PendingPayment: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    /// Main units, positive.
    let amount: Decimal
    /// ISO code read from the amount («$5.00» → USD); nil when the text
    /// named none — the account's currency is assumed then.
    let currencyCode: String?
    /// «Продавец» of the transaction.
    let merchant: String?
    /// The Wallet card's name.
    let card: String?
    let date: Date
    /// The amount as Shortcuts passed it, for the record.
    let rawAmount: String

    init(id: UUID = UUID(), amount: Decimal, currencyCode: String?, merchant: String?, card: String?, date: Date, rawAmount: String) {
        self.id = id
        self.amount = amount
        self.currencyCode = currencyCode
        self.merchant = merchant
        self.card = card
        self.date = date
        self.rawAmount = rawAmount
    }

    /// Merchant / card text as typed by Wallet: trimmed, nil when empty.
    static func clean(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : String(trimmed.prefix(120))
    }
}

// MARK: - Amount text

/// Reads the amount Shortcuts passes as text — formatted for the phone's
/// region and the card's currency: «$5.00», «5,00 €», «1 250,00 ₽»,
/// «₫81,000», «LKR 15,000.00», «€1.234,56». Pure, unit-tested.
enum PaymentAmountParser {
    /// Symbols that name one currency (longest first). «$» is read as US
    /// dollars; «¥» as yen. Anything else is left to the account.
    static let symbols: [(String, String)] = [
        ("US$", "USD"), ("A$", "AUD"), ("C$", "CAD"), ("HK$", "HKD"), ("S$", "SGD"), ("NZ$", "NZD"), ("R$", "BRL"),
        ("руб.", "RUB"), ("руб", "RUB"), ("р.", "RUB"),
        ("$", "USD"), ("€", "EUR"), ("£", "GBP"), ("₽", "RUB"), ("₸", "KZT"), ("₫", "VND"), ("₹", "INR"),
        ("₺", "TRY"), ("₴", "UAH"), ("₾", "GEL"), ("₩", "KRW"), ("฿", "THB"), ("¥", "JPY"), ("₱", "PHP"),
        ("zł", "PLN"), ("Kč", "CZK"), ("Rp", "IDR"), ("RM", "MYR"),
    ]

    static func parse(_ raw: String, isKnownCode: (String) -> Bool = { Currency(code: $0) != nil }) -> (amount: Decimal, currency: String?)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Currency: a 3-letter ISO code first, then a symbol.
        var currency: String?
        let letters = text.uppercased().split { !$0.isLetter }
        for word in letters where word.count == 3 && word.allSatisfy({ $0.isASCII }) {
            if isKnownCode(String(word)) { currency = String(word); break }
        }
        if currency == nil {
            for (symbol, code) in symbols where text.localizedCaseInsensitiveContains(symbol) {
                currency = code
                break
            }
        }

        // The number: from the first digit to the last, separators kept.
        let chars = Array(text)
        guard let first = chars.firstIndex(where: \.isNumber),
              let last = chars.lastIndex(where: \.isNumber) else { return nil }
        let spaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "\u{2009}", "'", "’"]
        var body = String(chars[first...last].filter { !spaces.contains($0) })
        guard body.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) else { return nil }

        let dots = body.filter { $0 == "." }.count
        let commas = body.filter { $0 == "," }.count
        if dots > 0 && commas > 0 {
            // Both: the later one is the decimal separator.
            let decimal: Character = body.lastIndex(of: ".")! > body.lastIndex(of: ",")! ? "." : ","
            let group: Character = decimal == "." ? "," : "."
            body.removeAll { $0 == group }
            body = body.replacingOccurrences(of: String(decimal), with: ".")
        } else if dots + commas > 0 {
            let separator: Character = dots > 0 ? "." : ","
            let count = max(dots, commas)
            let tail = body.split(separator: separator, omittingEmptySubsequences: false).last ?? ""
            if count > 1 || tail.count == 3 {
                // «1,250,000», «81,000», «1.500» — grouping.
                body.removeAll { $0 == separator }
            } else {
                body = body.replacingOccurrences(of: String(separator), with: ".")
            }
        }
        guard let amount = Decimal(string: body, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else { return nil }
        return (amount, currency)
    }
}

// MARK: - Store

/// The waiting payments, newest first, in a file of this device (not
/// synced: the automation is set up per device, and a payment is filed
/// once). Cleared on sign-out.
@Observable @MainActor
final class PendingPaymentsStore {
    static let shared = PendingPaymentsStore()

    private(set) var items: [PendingPayment] = []
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL = PendingPaymentsStore.defaultURL) {
        self.fileURL = fileURL
        reload()
    }

    nonisolated static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PendingPayments", isDirectory: true).appendingPathComponent("payments.json")
    }

    var count: Int { items.count }

    func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PendingPayment].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted { $0.date > $1.date }
    }

    func add(_ payment: PendingPayment) {
        items.removeAll { $0.id == payment.id }
        items.insert(payment, at: 0)
        items.sort { $0.date > $1.date }
        persist()
    }

    func remove(_ id: PendingPayment.ID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func removeAll() {
        items = []
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            // Readable after the first unlock — the automation runs right
            // after a payment, often with the phone locked.
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLogger.data.error("Pending payments not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Filing

/// Which account a Wallet card books to: what the user chose last time
/// for that card, else an account whose name the card's name contains.
enum CardAccountMemory {
    static let key = "applePay.cardAccounts"

    static func remember(card: String?, accountId: String?, defaults: UserDefaults = .standard) {
        guard let card = PendingPayment.clean(card)?.lowercased(), let accountId else { return }
        var map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        map[card] = accountId
        defaults.set(map, forKey: key)
    }

    static func accountId(for card: String?, context: QuickEntryContext, defaults: UserDefaults = .standard) -> String? {
        guard let card = PendingPayment.clean(card) else { return nil }
        let map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        if let id = map[card.lowercased()], context.account(id) != nil { return id }
        let words = QuickEntryText.words(card).map { $0.lowercased() }
        return context.accounts.first { account in
            let name = QuickEntryText.words(account.name).map { $0.lowercased() }
            return !name.isEmpty && name.allSatisfy { words.contains($0) }
        }?.id
    }
}

enum PendingPaymentPlanner {
    /// The transaction a payment becomes: an expense of its amount in its
    /// currency on the card's account (or the usual default), dated when
    /// it was paid, described by the merchant, filed where that merchant
    /// and amount usually go.
    static func draft(for payment: PendingPayment, context: QuickEntryContext, defaults: UserDefaults = .standard, now: Date = Date()) -> QuickEntryDraft {
        let merchant = PendingPayment.clean(payment.merchant) ?? ""
        let currency = payment.currencyCode.flatMap { Currency(code: $0)?.code }
        return QuickEntryEngine.draft(
            text: merchant,
            mode: .expense,
            overrides: QuickEntryOverrides(
                type: .expense,
                amount: payment.amount,
                currencyCode: currency,
                currencyDefault: currency.map { .code($0) } ?? .account,
                accountId: CardAccountMemory.accountId(for: payment.card, context: context, defaults: defaults),
                category: .automatic,
                date: payment.date,
                description: merchant
            ),
            context: context,
            now: now
        )
    }

    /// The full form, prefilled the same way («Изменить»).
    static func formPrefill(for payment: PendingPayment, context: QuickEntryContext, defaults: UserDefaults = .standard, now: Date = Date()) -> TransactionFormPrefill {
        let draft = draft(for: payment, context: context, defaults: defaults, now: now)
        let accountCurrency = context.account(draft.accountId)?.currency.uppercased() ?? context.fallbackCurrency
        let entry = draft.currencyCode.uppercased()
        return TransactionFormPrefill(
            type: .expense,
            amount: draft.amount,
            currencyCode: entry == accountCurrency ? nil : entry,
            accountId: draft.accountId,
            categoryId: draft.categoryId,
            date: payment.date,
            description: draft.description
        )
    }
}
