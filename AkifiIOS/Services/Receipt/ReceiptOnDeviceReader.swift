import CoreGraphics
import Foundation

/// A line of text Apple Vision found on the receipt photo.
struct ReceiptTextLine: Equatable, Sendable {
    let text: String
    /// Normalised to the upright image, origin TOP-left (0…1) — Vision's
    /// own boxes start bottom-left; `ReceiptTextRecognizer` flips them.
    let box: CGRect
    var confidence: Float = 1
}

/// Lines of one printed row («Total Amount:» … «380,000»), left to right.
struct ReceiptTextRow: Equatable, Sendable {
    let lines: [ReceiptTextLine]
    var text: String { lines.map(\.text).joined(separator: "  ") }
    var midY: CGFloat { lines.map(\.box.midY).reduce(0, +) / CGFloat(max(lines.count, 1)) }
}

/// The total the phone found by itself.
struct ReceiptOnDeviceTotal: Equatable, Sendable {
    let amount: Decimal
    /// Found next to a clear «итого / total amount / tổng cộng» — shown
    /// as a stage of the scan; a weak guess only pre-fills the fallback.
    let isConfident: Bool
    /// ISO code when the receipt shows it (₫, руб, Rp…, a Vietnamese address).
    let currencyCode: String?
}

/// Reads the total off Vision's text lines — the fallback when the
/// server can't be reached, and the «Нашёл итог» stage of the scan.
/// Pure: no Vision here, only strings and boxes.
enum ReceiptOnDeviceReader {
    // MARK: Rows

    /// Vision's lines grouped into printed rows (a price is often its own
    /// observation, level with its label), top to bottom.
    static func rows(_ lines: [ReceiptTextLine]) -> [ReceiptTextRow] {
        var rows: [[ReceiptTextLine]] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let last = rows.indices.last {
                let row = rows[last]
                let rowMid = row.map(\.box.midY).reduce(0, +) / CGFloat(row.count)
                let height = min(line.box.height, row.map(\.box.height).min() ?? line.box.height)
                if abs(line.box.midY - rowMid) < max(height * 0.55, 0.004) {
                    rows[last].append(line)
                    continue
                }
            }
            rows.append([line])
        }
        return rows.map { ReceiptTextRow(lines: $0.sorted { $0.box.minX < $1.box.minX }) }
    }

    // MARK: Numbers

    /// Money-looking numbers in `text`, left to right: «145,000» → 145000,
    /// «1 234,50» → 1234.5, «380.000đ» → 380000. Times («14:24»), dates
    /// («29/11/2026») and percentages are skipped.
    static func amounts(in text: String) -> [Decimal] {
        let pattern = #"(?<![\d:/.,])\d{1,3}(?:[ \u00A0\u202F.,]\d{3})+(?:[.,]\d{1,2})?(?![\d:/%])|(?<![\d:/.,])\d+(?:[.,]\d{1,2})?(?![\d:/%])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            return parseAmount(String(text[r]))
        }
    }

    /// One printed number: the last «.» / «,» followed by 1–2 digits is the
    /// decimal mark, any other separator groups thousands.
    static func parseAmount(_ token: String) -> Decimal? {
        let compact = token.filter { !$0.isWhitespace && $0 != "\u{00A0}" && $0 != "\u{202F}" }
        guard !compact.isEmpty else { return nil }
        if let separator = compact.lastIndex(where: { $0 == "." || $0 == "," }) {
            let fraction = compact[compact.index(after: separator)...]
            let whole = compact[..<separator].filter(\.isNumber)
            if (1...2).contains(fraction.count), fraction.allSatisfy(\.isNumber) {
                return Decimal(string: "\(whole.isEmpty ? "0" : String(whole)).\(fraction)", locale: Locale(identifier: "en_US_POSIX"))
            }
        }
        let digits = compact.filter(\.isNumber)
        return digits.isEmpty ? nil : Decimal(string: String(digits))
    }

    // MARK: Total

    private enum Strength: Int { case weak = 1, strong = 2 }

    /// Labels of the final amount, accents and case folded.
    private static let strongLabels = [
        "итого к оплате", "к оплате", "итого", "итог", "всего к оплате",
        "total amount", "grand total", "amount due", "total due", "total to pay", "total payment",
        "tong cong", "tong thanh toan", "tong tien", "thanh toan", "khach phai tra",
        "total bayar", "jumlah bayar", "grand total",
    ]
    private static let weakLabels = ["total", "всего", "tong", "jumlah", "summe", "gesamt"]
    /// Rows that look like a total but are not the amount paid.
    private static let excluded = [
        "subtotal", "sub total", "sub-total", "подытог", "tam tinh", "tong so luong", "total qty",
        "total items", "total item", "кол-во", "количество", "cash", "tien mat", "khach dua",
        "change", "tien thua", "сдача", "наличн", "получено", "vat", "ндс", "tax", "thue",
        "discount", "скидк", "giam gia", "service", "phi dich vu", "tip",
    ]

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "đ", with: "d")
    }

    private static func strength(of row: String) -> Strength? {
        let folded = fold(row)
        if excluded.contains(where: { folded.contains($0) }) { return nil }
        if strongLabels.contains(where: { folded.contains($0) }) { return .strong }
        if weakLabels.contains(where: { containsWord($0, in: folded) }) { return .weak }
        return nil
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        text.range(of: "(^|[^\\p{L}])\(NSRegularExpression.escapedPattern(for: word))($|[^\\p{L}])", options: .regularExpression) != nil
    }

    /// The receipt's total: the row labelled «итого / total amount /
    /// tổng cộng…» (its last number, or the next row's when the label
    /// stands alone). Among labels of equal strength the biggest amount
    /// wins (a total after tax beats one before), then the lowest row.
    static func total(in lines: [ReceiptTextLine]) -> ReceiptOnDeviceTotal? {
        let rows = rows(lines)
        var candidates: [(amount: Decimal, strength: Strength, row: Int)] = []
        for (index, row) in rows.enumerated() {
            guard let strength = strength(of: row.text) else { continue }
            var amount = amounts(in: labelTail(row.text)).last
            if amount == nil, index + 1 < rows.count {
                let next = rows[index + 1].text
                if fold(next).range(of: "\\p{L}{3,}", options: .regularExpression) == nil {
                    amount = amounts(in: next).last
                }
            }
            if let amount, amount > 0 { candidates.append((amount, strength, index)) }
        }
        guard let best = candidates.max(by: { a, b in
            if a.strength != b.strength { return a.strength.rawValue < b.strength.rawValue }
            if a.amount != b.amount { return a.amount < b.amount }
            return a.row < b.row
        }) else { return nil }
        let confident = best.strength == .strong || candidates.count == 1
        return ReceiptOnDeviceTotal(amount: best.amount, isConfident: confident, currencyCode: currencyCode(in: lines))
    }

    /// The text after the label (a «2» in «Number person: 2» or a VAT
    /// rate «8%» before it must not be the amount).
    private static func labelTail(_ text: String) -> String {
        guard let colon = text.lastIndex(of: ":") else { return text }
        let tail = text[text.index(after: colon)...]
        return amounts(in: String(tail)).isEmpty ? text : String(tail)
    }

    // MARK: Currency

    private static let vietnameseLetters = Set("ăâđêôơưạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ")

    /// The receipt's currency when it shows one: a sign or code, or a
    /// Vietnamese address (receipts there rarely print «₫»).
    static func currencyCode(in lines: [ReceiptTextLine]) -> String? {
        let text = lines.map(\.text).joined(separator: "\n")
        let upper = text.uppercased()
        func has(_ pattern: String) -> Bool { upper.range(of: pattern, options: .regularExpression) != nil }
        if text.contains("₫") || has("\\bVN[DĐ]\\b") || has("\\d\\s?Đ\\b") { return "VND" }
        if text.contains("₽") || has("\\bРУБ") || has("\\bRUB\\b") { return "RUB" }
        if text.contains("₸") || has("\\bKZT\\b") || has("\\d\\s?ТГ\\b") { return "KZT" }
        if text.contains("฿") || has("\\bTHB\\b") || text.contains("บาท") { return "THB" }
        if has("\\bRP\\.?\\s?\\d") || has("\\bIDR\\b") { return "IDR" }
        if text.contains("€") || has("\\bEUR\\b") { return "EUR" }
        if text.contains("₺") || has("\\bTRY\\b") { return "TRY" }
        if text.contains("₾") || has("\\bGEL\\b") { return "GEL" }
        let vietnamese = Set(text.lowercased()).intersection(vietnameseLetters)
        if vietnamese.count >= 2 || upper.contains(".VN") { return "VND" }
        if text.contains("$") || has("\\bUSD\\b") { return "USD" }
        return nil
    }
}
