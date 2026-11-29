import CoreGraphics
import Foundation

/// A price the camera sees: where its text is on screen and what it reads.
struct PriceScanItem: Identifiable, Equatable, Sendable {
    /// The scanner's id of the recognised text — stable while it stays in
    /// view.
    let id: String
    let reading: PriceTagReading
    /// The text's box in the camera view's coordinates.
    let rect: CGRect
}

/// The converted amount drawn next to a price tag.
struct PriceScanPlate: Identifiable, Equatable, Sendable {
    let id: String
    let reading: PriceTagReading
    /// `reading.amount` in the «Показывать в» currency.
    let converted: Decimal
    /// Centre of the plate in the camera view's coordinates.
    let center: CGPoint
}

/// How old the rate behind the conversion is.
enum PriceScanRateAge: Equatable, Sendable {
    /// Quoted by the network or the server within `PriceScanMath.staleAfter`.
    case fresh
    /// The oldest of the two quotes, when older than that (offline abroad).
    case stale(Date)
    /// A currency only the built-in table knows — a rough rate.
    case approximate
}

/// The arithmetic and layout of «Пересчёт цен». Pure.
enum PriceScanMath {
    // MARK: Conversion

    /// Units of `to` per one `from`; rates are units per 1 USD
    /// (`CurrencyManager.rates`). Nil when either rate is missing — never 1:1.
    static func rate(from: String, to: String, rates: [String: Double]) -> Decimal? {
        func perDollar(_ code: String) -> Double? {
            if let rate = rates[code], rate > 0, rate.isFinite { return rate }
            return code == "USD" ? 1 : nil
        }
        guard let fromRate = perDollar(from), let toRate = perDollar(to) else { return nil }
        return Decimal(toRate) / Decimal(fromRate)
    }

    /// `amount` of `from` in `to`; nil for the same currency or a missing
    /// rate.
    static func convert(_ amount: Decimal, from: String, to: String, rates: [String: Double]) -> Decimal? {
        guard from != to, let rate = rate(from: from, to: to, rates: rates) else { return nil }
        return amount * rate
    }

    // MARK: Text

    /// «≈ 171 ₽», «≈ 3,93 $», «≈ 0,38 €»: whole units from 100 up, the
    /// currency's own digits below, cents below one.
    static func approx(_ value: Decimal, currency: Currency, locale: Locale = .current) -> String {
        "≈ " + amount(value, currency: currency, locale: locale)
    }

    /// The number and symbol without «≈»: «171 ₽».
    static func amount(_ value: Decimal, currency: Currency, locale: Locale = .current) -> String {
        let digits: Int
        if value >= 100 {
            digits = 0
        } else if value >= 1 {
            digits = min(currency.decimals, 2)
        } else {
            digits = 2
        }
        let number = value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        return "\(number)\u{00A0}\(currency.symbol)"
    }

    /// «1 ₽ ≈ 316 ₫» — the pair read the way the bigger number comes out:
    /// «1 $ ≈ 82,5 ₽», not «1 ₽ ≈ 0,012 $».
    static func rateLine(from: Currency, to: Currency, rates: [String: Double], locale: Locale = .current) -> String? {
        guard from != to, let rate = rate(from: from.code, to: to.code, rates: rates), rate > 0 else { return nil }
        let (one, other, value) = rate >= 1 ? (from, to, rate) : (to, from, 1 / rate)
        let digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2)
        let number = value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
        return "1\u{00A0}\(one.symbol) ≈ \(number)\u{00A0}\(other.symbol)"
    }

    // MARK: Rate age

    /// A quote older than this is shown with its date.
    static let staleAfter: TimeInterval = 36 * 3600

    /// How old the `from` → `to` rate is. USD is the table's base and has
    /// no quote of its own.
    static func rateAge(from: String, to: String, quotedAt: [String: Date], now: Date = Date()) -> PriceScanRateAge {
        var oldest: Date?
        for code in [from, to] where code != "USD" {
            guard let date = quotedAt[code] else { return .approximate }
            oldest = min(oldest ?? date, date)
        }
        guard let oldest, now.timeIntervalSince(oldest) > staleAfter else { return .fresh }
        return .stale(oldest)
    }

    // MARK: Layout

    /// Room a plate takes — for keeping plates apart, the view sizes the
    /// real one.
    static let plateSize = CGSize(width: 116, height: 32)
    /// Gap between a tag's text and its plate.
    static let plateGap: CGFloat = 6
    /// Plates on screen at once: the biggest prices first.
    static let maxPlates = 6

    /// The plates to draw: prices in another currency than `to`, biggest
    /// text first (the price on a tag is its largest print), under the text
    /// — above it when the panel at the bottom is in the way — and never on
    /// top of each other.
    /// - canvas: the camera view's size;
    /// - top / bottom: the bands the controls cover.
    static func plates(
        for items: [PriceScanItem],
        to: String,
        rates: [String: Double],
        canvas: CGSize,
        top: CGFloat,
        bottom: CGFloat,
        limit: Int = maxPlates
    ) -> [PriceScanPlate] {
        let visible = items
            .filter { $0.rect.midY > top && $0.rect.midY < canvas.height - bottom }
            .sorted { lhs, rhs in
                lhs.rect.height != rhs.rect.height ? lhs.rect.height > rhs.rect.height : lhs.id < rhs.id
            }
        let size = plateSize
        let margin: CGFloat = 8
        var placed: [CGRect] = []
        var plates: [PriceScanPlate] = []
        for item in visible {
            guard plates.count < limit,
                  let converted = convert(item.reading.amount, from: item.reading.currency, to: to, rates: rates)
            else { continue }
            var y = item.rect.maxY + plateGap + size.height / 2
            if y + size.height / 2 > canvas.height - bottom {
                y = item.rect.minY - plateGap - size.height / 2
            }
            if y - size.height / 2 < top {
                y = item.rect.midY
            }
            let halfWidth = size.width / 2 + margin
            let x = min(max(item.rect.midX, halfWidth), max(halfWidth, canvas.width - halfWidth))
            let frame = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
            guard !placed.contains(where: { $0.intersects(frame) }) else { continue }
            placed.append(frame)
            plates.append(PriceScanPlate(id: item.id, reading: item.reading, converted: converted, center: CGPoint(x: x, y: y)))
        }
        return plates
    }

    // MARK: Recording

    /// The expense form for a scanned price: on the user's account in the
    /// price's currency when there is one (a dong cash account in Vietnam —
    /// nothing to convert), else on the default account with the price's
    /// currency as the entry currency.
    static func recordPrefill(_ reading: PriceTagReading, accounts: [Account], now: Date = Date()) -> TransactionFormPrefill {
        let same = accounts.filter { $0.accountType.isMoney && $0.currency.uppercased() == reading.currency }
        let account = same.first(where: \.isPrimary) ?? same.first
        return TransactionFormPrefill(
            type: .expense,
            amount: reading.amount,
            currencyCode: account == nil ? reading.currency : nil,
            accountId: account?.id,
            categoryId: nil,
            date: now,
            description: ""
        )
    }
}
