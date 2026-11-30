import Foundation

/// Values a NEW transfer form opens with: quick entry's «Перевод» (what was
/// typed and the draft's account) or the «+» menu over a chosen account.
/// Editing an existing transfer ignores it.
struct TransferFormPrefill: Equatable, Sendable {
    /// Main units of `currencyCode` (or of the source account's currency).
    var amount: Decimal?
    /// Set only when the amount is in another currency than the source
    /// account's — the form keeps it as the user's pick.
    var currencyCode: String?
    var fromAccountId: String?
    var date: Date?
    var description: String?

    init(
        amount: Decimal? = nil,
        currencyCode: String? = nil,
        fromAccountId: String? = nil,
        date: Date? = nil,
        description: String? = nil
    ) {
        self.amount = amount
        self.currencyCode = currencyCode
        self.fromAccountId = fromAccountId
        self.date = date
        self.description = description
    }

    /// Quick entry's draft handed to the transfer form: the amount, the
    /// account it was going to (now the source), the date and the words.
    /// The currency only when it isn't the account's own.
    static func from(draft: QuickEntryDraft, accountCurrency: String?) -> TransferFormPrefill {
        let entry = draft.currencyCode.uppercased()
        let note = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return TransferFormPrefill(
            amount: draft.amount.flatMap { $0 > 0 ? $0 : nil },
            currencyCode: accountCurrency.flatMap { $0.uppercased() == entry ? nil : entry },
            fromAccountId: draft.accountId,
            date: draft.date,
            description: note.isEmpty ? nil : note
        )
    }
}

/// Which account a NEW form starts on (forms used to start on «Без счёта»
/// — a new user's first operation went nowhere).
enum FormAccountDefaults {
    /// The requested account when it is one of `accounts`, else the
    /// primary one, else the first; nil only without accounts.
    static func accountId(requested: String?, accounts: [Account]) -> String? {
        if let requested, accounts.contains(where: { $0.id == requested }) { return requested }
        return (accounts.first(where: \.isPrimary) ?? accounts.first)?.id
    }

    /// The two ends of a new transfer: «откуда» as `accountId(requested:)`;
    /// «куда» only when it can't be anything else — exactly one other
    /// account.
    static func transferEnds(fromRequested: String?, accounts: [Account]) -> (from: String?, to: String?) {
        let from = accountId(requested: fromRequested, accounts: accounts)
        let others = accounts.filter { $0.id != from }
        return (from, others.count == 1 ? others.first?.id : nil)
    }
}
