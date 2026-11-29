import Foundation

/// One price read off a price tag: «45.000đ», «$4.99», «25K», «1,5tr».
struct PriceTagReading: Equatable, Sendable {
    /// Main units of `currency`.
    let amount: Decimal
    /// ISO code: the one printed on the tag, or the one the user said the
    /// tags are in.
    let currency: String
    /// The tag printed its currency («₫», «$», «VND»).
    let isExplicit: Bool
}

/// Reads the price out of one line of text the camera recognised on a price
/// tag (`PriceScanView`).
///
/// A tag line holds more than the price — a weight, a date, a barcode, an
/// item code — so every number is weighed and the most price-like one wins:
///
/// - a printed currency («45.000đ», «$4.99», «Rp 15.000», «VND 45,000»);
/// - a thousands shorthand («25K», «1,5tr», «25 nghìn»);
/// - thousands grouping («45.000», «45 000») or cents («4.99»);
/// - a bare number only when it could be a price (2…7 digits, not a year,
///   no leading zero).
///
/// A number followed by a unit («500g», «1,5L», «30%») or glued to letters
/// that aren't a currency («A4», «SKU123») is not a price. Neither is one
/// worth less than a cent or more than a million dollars at today's rate —
/// «12.50» on a tag in dong is not a price.
///
/// Separators follow the receipt rule (`ReceiptOnDeviceReader.parseAmount`):
/// the last «.» / «,» followed by one or two digits is the decimal mark,
/// any other separator groups thousands.
///
/// Pure: same text, same reading.
enum PriceTagReader {
    /// The best price in `text`, or nil when nothing there is one.
    /// - assumed: the currency of a price that prints none (the user's
    ///   «Цены в» choice);
    /// - rates: units per 1 USD (`CurrencyManager.rates`) — the sanity range
    ///   is checked only for currencies listed there.
    static func read(_ text: String, assumed: String, rates: [String: Double] = [:]) -> PriceTagReading? {
        var best: Candidate?
        for candidate in candidates(in: text, assumed: assumed.uppercased()) {
            guard isPlausible(candidate.reading, rates: rates) else { continue }
            // The later one wins a tie: «было 50.000 — 45.000».
            if candidate.score >= (best?.score ?? Int.min) {
                best = candidate
            }
        }
        return best?.reading
    }

    // MARK: - Candidates

    struct Candidate: Equatable {
        let reading: PriceTagReading
        let score: Int
    }

    /// Every price-looking number in `text`, left to right, with its weight.
    static func candidates(in text: String, assumed: String) -> [Candidate] {
        let range = NSRange(text.startIndex..., in: text)
        return numberRegex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            return candidate(token: String(text[r]), before: text[..<r.lowerBound], after: text[r.upperBound...], assumed: assumed)
        }
    }

    /// A grouped number («45.000», «1 234 567,89», «1'000») or a plain one
    /// («45000», «4.99»), not part of a date, a time, a fraction or a
    /// percentage. One number groups with one separator: «45.000 500ml» is
    /// a price and a volume, not 45 000 500.
    private static let numberRegex: NSRegularExpression = {
        let grouped = #"\d{1,3}([   .,'’])\d{3}(?:\1\d{3})*(?:[.,]\d{1,2})?"#
        let plain = #"\d+(?:[.,]\d{1,2})?"#
        let pattern = #"(?<![\d.,:/])(?:"# + grouped + "|" + plain + #")(?![\d:%]|[.,]\d|/\d)"#
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static func candidate(token: String, before: Substring, after: Substring, assumed: String) -> Candidate? {
        guard var amount = number(token) else { return nil }
        let digits = token.filter(\.isNumber)
        // «0903…», «012345»: a phone or a code, never a price.
        if digits.count > 1, digits.first == "0", !hasFraction(token) { return nil }

        var rest = after
        // «45.-» — a whole price in some countries.
        if rest.hasPrefix(".-") || rest.hasPrefix(",-") { rest = rest.dropFirst(2) }

        // Thousands shorthand: «25K», «1,5tr», «25 nghìn».
        var multiplied = false
        let afterSpace = rest.drop { $0 == " " || $0 == "\u{00A0}" }
        if let (factor, length) = multiplier(at: afterSpace) {
            amount *= factor
            multiplied = true
            rest = afterSpace.dropFirst(length)
        }

        let suffix = rest.drop { $0 == " " || $0 == "\u{00A0}" }
        var currency = mark(atStartOf: suffix, assumed: assumed)
        if currency == nil, !multiplied, isUnit(at: suffix) { return nil }
        if currency == nil {
            switch prefix(before, assumed: assumed) {
            case .currency(let code): currency = code
            case .code: return nil
            case .none: break
            }
        }

        let grouped = hasGrouping(token)
        let fraction = hasFraction(token)
        if currency == nil, !multiplied, !grouped, !fraction {
            // A bare number: an item code, an aisle, a year — unless it
            // could only be a price.
            guard (2...7).contains(digits.count) else { return nil }
            if digits.count == 4, let year = Int(digits), (1900...2099).contains(year) { return nil }
        }
        // A bare «12345678» glued to a currency is still a barcode.
        if !grouped, !fraction, digits.count > 9 { return nil }

        var score = 0
        if currency != nil { score += 4 }
        if multiplied { score += 3 }
        if grouped { score += 2 }
        if fraction { score += 1 }
        let reading = PriceTagReading(amount: amount, currency: currency ?? assumed, isExplicit: currency != nil)
        return Candidate(reading: reading, score: score)
    }

    // MARK: - Numbers

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// «45.000» → 45000, «4,99» → 4.99, «1'234.50» → 1234.5.
    static func number(_ token: String) -> Decimal? {
        let compact = token.filter { !$0.isWhitespace && $0 != "'" && $0 != "’" }
        guard !compact.isEmpty else { return nil }
        if let separator = compact.lastIndex(where: { $0 == "." || $0 == "," }) {
            let fraction = compact[compact.index(after: separator)...]
            if (1...2).contains(fraction.count), fraction.allSatisfy(\.isNumber) {
                let whole = compact[..<separator].filter(\.isNumber)
                return Decimal(string: "\(whole.isEmpty ? "0" : String(whole)).\(fraction)", locale: posix)
            }
        }
        let digits = compact.filter(\.isNumber)
        return digits.isEmpty ? nil : Decimal(string: String(digits), locale: posix)
    }

    /// Ends in «.dd» / «,d» — cents.
    private static func hasFraction(_ token: String) -> Bool {
        guard let separator = token.lastIndex(where: { $0 == "." || $0 == "," }) else { return false }
        let fraction = token[token.index(after: separator)...]
        return (1...2).contains(fraction.count) && fraction.allSatisfy(\.isNumber)
    }

    /// Has a thousands separator: «45.000», «45 000».
    private static func hasGrouping(_ token: String) -> Bool {
        var body = Substring(token)
        if hasFraction(token), let separator = token.lastIndex(where: { $0 == "." || $0 == "," }) {
            body = token[..<separator]
        }
        return body.contains { !$0.isNumber }
    }

    // MARK: - Shorthand and units

    /// «k» / «K» (not «kg», «km», «kr»), «tr» / «triệu», «nghìn» / «ngàn»,
    /// «тыс»: the factor and how many characters it takes.
    private static func multiplier(at text: Substring) -> (Decimal, Int)? {
        let lower = text.lowercased()
        let words: [(String, Decimal)] = [
            ("triệu", 1_000_000), ("trieu", 1_000_000), ("tr", 1_000_000),
            ("nghìn", 1_000), ("ngàn", 1_000), ("nghin", 1_000), ("ngan", 1_000),
            ("тыс.", 1_000), ("тыс", 1_000), ("k", 1_000),
        ]
        for (word, factor) in words where lower.hasPrefix(word) {
            let next = lower.dropFirst(word.count).first
            // «25kđ» / «25k₫» still read as thousands of dong.
            if let next, next.isLetter, next != "đ" { continue }
            return (factor, word.count)
        }
        return nil
    }

    /// Units a number on a tag measures (weight, volume, size, share,
    /// time) — when one follows, the number is not the price.
    private static let units: [String] = [
        "kcal", "ккал", "gram", "grams", "gr", "kg", "mg", "ml", "cl", "lit", "litre", "liter", "lbs", "lb", "oz",
        "cm", "mm", "km", "m", "g", "l", "pcs", "pc", "pack", "x", "×", "°",
        "шт", "гр", "кг", "мг", "мл", "см", "мм", "км", "г", "л", "м", "мин", "ч",
        "mah", "gb", "tb", "mb", "w", "v", "h", "min",
        "năm", "tháng", "ngày", "phút", "giờ",
    ]

    private static func isUnit(at text: Substring) -> Bool {
        let lower = text.lowercased()
        for unit in units where lower.hasPrefix(unit) {
            let next = lower.dropFirst(unit.count).first
            if let next, next.isLetter { continue }
            return true
        }
        return false
    }

    // MARK: - Currency marks

    /// «$» on a tag in Singapore is Singapore dollars.
    private static let dollars = ["USD", "SGD", "AUD", "CAD", "HKD", "NZD", "TWD", "MXN", "ARS", "CLP", "COP"]
    private static let yen = ["JPY", "CNY"]
    private static let krona = ["SEK", "NOK", "DKK", "ISK"]
    private static let rupee = ["INR", "LKR", "PKR", "NPR"]

    /// The ISO codes read as a currency on a tag («VND 45,000», «45 USD») —
    /// the common ones only: «TOP 10» or «ALL 50» are not prices in pa'anga
    /// and lek.
    static let knownCodes: Set<String> = [
        "USD", "EUR", "GBP", "CHF", "RUB", "BYN", "UAH", "KZT", "UZS", "KGS", "TJS", "AMD", "AZN", "GEL", "TRY",
        "VND", "THB", "IDR", "MYR", "SGD", "PHP", "KHR", "LAK", "MMK", "JPY", "KRW", "CNY", "HKD", "TWD", "MNT",
        "INR", "LKR", "NPR", "BDT", "PKR", "MVR", "AED", "QAR", "SAR", "OMR", "BHD", "KWD", "JOD", "ILS", "EGP",
        "MAD", "TND", "ZAR", "KES", "MUR", "PLN", "CZK", "HUF", "RON", "BGN", "RSD", "NOK", "SEK", "DKK", "ISK",
        "CAD", "AUD", "NZD", "MXN", "BRL", "ARS", "CLP", "COP", "PEN", "UYU",
    ]

    /// Marks printed before the number, longest first.
    private static let prefixMarks: [(String, [String])] = [
        ("US$", ["USD"]), ("NT$", ["TWD"]), ("HK$", ["HKD"]), ("NZ$", ["NZD"]), ("S$", ["SGD"]),
        ("A$", ["AUD"]), ("C$", ["CAD"]), ("R$", ["BRL"]), ("$", dollars),
        ("€", ["EUR"]), ("£", ["GBP"]), ("¥", yen), ("￥", yen), ("₩", ["KRW"]), ("₫", ["VND"]),
        ("₽", ["RUB"]), ("฿", ["THB"]), ("₹", ["INR"]), ("₺", ["TRY"]), ("₸", ["KZT"]), ("₾", ["GEL"]),
        ("₴", ["UAH"]), ("₱", ["PHP"]), ("₪", ["ILS"]),
        ("Rp", ["IDR"]), ("RP", ["IDR"]), ("RM", ["MYR"]), ("Rs", rupee), ("CHF", ["CHF"]), ("Fr", ["CHF"]),
    ]

    /// Marks printed after the number (after any shorthand), longest first.
    /// Letter marks need a word boundary after them («45.000 dừa» is not
    /// dong).
    private static let suffixMarks: [(String, [String])] = [
        ("₫", ["VND"]), ("vnđ", ["VND"]), ("vnd", ["VND"]), ("đ", ["VND"]), ("d", ["VND"]),
        ("₽", ["RUB"]), ("руб", ["RUB"]), ("р.", ["RUB"]), ("р", ["RUB"]),
        ("€", ["EUR"]), ("$", dollars), ("£", ["GBP"]), ("₺", ["TRY"]), ("tl", ["TRY"]),
        ("₸", ["KZT"]), ("тг", ["KZT"]), ("₾", ["GEL"]), ("лари", ["GEL"]), ("₴", ["UAH"]), ("грн", ["UAH"]),
        ("zł", ["PLN"]), ("kč", ["CZK"]), ("฿", ["THB"]), ("บาท", ["THB"]), ("baht", ["THB"]), ("₹", ["INR"]),
        ("lei", ["RON"]), ("лв", ["BGN"]), ("kr", krona), ("ft", ["HUF"]), ("₩", ["KRW"]), ("원", ["KRW"]),
        ("円", ["JPY"]), ("元", ["CNY"]), ("¥", yen), ("₪", ["ILS"]), ("₱", ["PHP"]), ("сум", ["UZS"]), ("сом", ["KGS"]),
    ]

    /// The mark's currency: the assumed one when the mark is shared by it
    /// («$» while «Цены в» is SGD), else the mark's main one.
    private static func resolve(_ codes: [String], assumed: String) -> String {
        codes.contains(assumed) ? assumed : codes[0]
    }

    /// A currency mark (or an ISO code) at the start of `text`.
    private static func mark(atStartOf text: Substring, assumed: String) -> String? {
        let lower = text.lowercased()
        for (mark, codes) in suffixMarks where lower.hasPrefix(mark) {
            let next = lower.dropFirst(mark.count).first
            if mark.last?.isLetter == true, let next, next.isLetter { continue }
            return resolve(codes, assumed: assumed)
        }
        let word = String(text.prefix { $0.isLetter })
        if word.count == 3, word == word.uppercased(), knownCodes.contains(word) { return word }
        return nil
    }

    private enum Prefix: Equatable {
        case currency(String)
        /// Glued to letters that are no currency: «A4», «SKU123».
        case code
        case none
    }

    /// What is printed right before the number.
    private static func prefix(_ before: Substring, assumed: String) -> Prefix {
        var text = before
        let glued = text.last.map { !$0.isWhitespace } ?? false
        while let last = text.last, last == " " || last == "\u{00A0}" { text.removeLast() }
        // «Rp. 15.000», «Fr. 4.50», «Giá: 45.000».
        if let last = text.last, last == "." || last == ":" { text.removeLast() }
        while let last = text.last, last == " " || last == "\u{00A0}" { text.removeLast() }

        for (mark, codes) in prefixMarks where text.hasSuffix(mark) {
            // A letter mark must start a word: «GRP 15» is no rupiah.
            if mark.first?.isLetter == true {
                let start = text.index(text.endIndex, offsetBy: -mark.count)
                if start > text.startIndex, text[text.index(before: start)].isLetter { continue }
            }
            return .currency(resolve(codes, assumed: assumed))
        }
        let word = String(text.reversed().prefix { $0.isLetter }.reversed())
        if word.count == 3, word == word.uppercased(), knownCodes.contains(word) { return .currency(word) }
        if glued, let last = before.last, last.isLetter || last == "#" || last == "№" || last == "×" { return .code }
        return .none
    }

    // MARK: - Sanity

    /// Between a cent and a million dollars at today's rate, when the rate
    /// is known.
    private static func isPlausible(_ reading: PriceTagReading, rates: [String: Double]) -> Bool {
        guard reading.amount > 0 else { return false }
        guard let rate = rates[reading.currency] ?? (reading.currency == "USD" ? 1 : nil), rate > 0 else { return true }
        let dollars = reading.amount / Decimal(rate)
        return dollars >= Decimal(string: "0.01")! && dollars <= 1_000_000
    }
}
