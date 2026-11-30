import AppIntents
import Foundation

/// «Записать оплату» — the action of a Shortcuts automation «Транзакция»
/// (iOS 17+: «when I pay with these Wallet cards»). It doesn't book
/// anything: the payment waits in «Новые оплаты» (`PendingPaymentsStore`)
/// for the user to file it with one tap.
///
/// `alwaysAllowed`: the automation runs right after Apple Pay, usually with
/// the phone locked, and the action only queues on this device — it reads
/// nothing and writes no money until the user files it in the app.
struct RecordPaymentIntent: AppIntent {
    static let title: LocalizedStringResource = "payments.intent.title"
    static let description = IntentDescription("payments.intent.description")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let openAppWhenRun = false

    /// The automation's «Сумма» — text like «$5.00» or «1 250,00 ₽».
    @Parameter(title: "payments.intent.amount")
    var amount: String

    @Parameter(title: "payments.intent.merchant")
    var merchant: String?

    @Parameter(title: "payments.intent.card")
    var card: String?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let payment = PaymentIntentSupport.payment(amount: amount, merchant: merchant, card: card, now: Date()) else {
            throw $amount.needsValueError("payments.intent.amount.request")
        }
        PendingPaymentsStore.shared.add(payment)
        UserDefaults.standard.set(payment.date.timeIntervalSince1970, forKey: PaymentIntentSupport.lastPaymentKey)
        AppLogger.data.info("Apple Pay payment queued for filing")
        return .result(dialog: IntentDialog(stringLiteral: PaymentIntentSupport.queuedText(payment)))
    }
}

enum PaymentIntentSupport {
    /// When the automation last delivered a payment — the «Быстрые кнопки»
    /// status (apps can't ask Shortcuts which automations exist).
    static let lastPaymentKey = "applePay.lastPaymentAt"

    /// The payment the automation's values describe; nil for an amount that
    /// can't be read.
    static func payment(amount: String, merchant: String?, card: String?, now: Date) -> PendingPayment? {
        guard let parsed = PaymentAmountParser.parse(amount) else { return nil }
        return PendingPayment(
            amount: parsed.amount,
            currencyCode: parsed.currency,
            merchant: PendingPayment.clean(merchant),
            card: PendingPayment.clean(card),
            date: now,
            rawAmount: String(amount.prefix(40))
        )
    }

    /// «В «Новые оплаты»: Starbucks».
    static func queuedText(_ payment: PendingPayment) -> String {
        let what = payment.merchant ?? payment.rawAmount
        return String(format: String(localized: "payments.intent.queued"), what)
    }
}
