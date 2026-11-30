import Foundation

/// Money on a receipt, in the receipt's own currency: «380 000 ₫»,
/// «412,50 ₽», «12,99 $» — never «380000.00».
enum ReceiptMoney {
    /// Minor units the currency stores (ISO 4217, capped at 2): VND 0,
    /// RUB / USD 2. The split math works in these.
    static func scale(for currency: Currency) -> Int {
        MoneyRounding.storageScale(forCurrency: currency.code)
    }

    /// `amount` rounded to what `currency` can store.
    static func rounded(_ amount: Decimal, currency: Currency) -> Decimal {
        MoneyRounding.rounded(amount, scale: scale(for: currency))
    }

    /// Fraction digits shown: the currency's usual display digits (RUB 0,
    /// USD 2), but the stored kopecks when the amount has them — a
    /// «412,50 ₽» receipt must not read «413 ₽».
    static func fractionDigits(for amount: Decimal, currency: Currency) -> Int {
        let stored = scale(for: currency)
        let display = min(currency.decimals, stored)
        let rounded = MoneyRounding.rounded(amount, scale: stored)
        return MoneyRounding.rounded(rounded, scale: 0) == rounded ? display : stored
    }

    /// «380 000 ₫» — grouped in the locale's way, the symbol after a
    /// non-breaking space (the amount never wraps away from it).
    static func format(_ amount: Decimal, currency: Currency, locale: Locale = .current) -> String {
        "\(number(amount, currency: currency, locale: locale))\u{00A0}\(currency.symbol)"
    }

    /// Only the number: «380 000».
    static func number(_ amount: Decimal, currency: Currency, locale: Locale = .current) -> String {
        let digits = fractionDigits(for: amount, currency: currency)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfUp
        let value = MoneyRounding.rounded(abs(amount), scale: digits)
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// A server number (binary Double) as the Decimal it was sent as.
    static func decimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite else { return nil }
        return MoneyRounding.decimal(fromJSONNumber: value)
    }

    /// The text a money field starts with: «380 000», «412,5».
    static func fieldText(_ amount: Decimal) -> String {
        CalculatorDisplay.fieldText(NSDecimalNumber(decimal: amount).doubleValue)
    }

    /// A typed amount back: «380 000» / «412,50» → Decimal.
    static func parse(_ text: String) -> Decimal? {
        let cleaned = String(text.filter { !$0.isWhitespace }).replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }
}
