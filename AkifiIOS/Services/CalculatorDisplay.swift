import Foundation

/// How the calculator keypad shows what is being typed.
enum CalculatorDisplay {
    /// «412350» → «412 350», «1500,5+20000» → «1 500,5+20 000»: the whole
    /// part of every number in threes, as amounts read everywhere else in
    /// the app. Spaces already in `text` (a formatted result) are dropped
    /// first; the fraction after «,» / «.» is left alone.
    static func grouped(_ text: String, separator: Character = " ") -> String {
        var out = ""
        var run = ""
        var inFraction = false
        func flushRun() {
            guard !run.isEmpty else { return }
            out += inFraction ? run : group(run, separator: separator)
            run = ""
        }
        for character in text where !character.isWhitespace {
            if character.isASCII, character.isNumber {
                run.append(character)
                continue
            }
            flushRun()
            if character == "," || character == "." {
                inFraction = true
            } else if "+-−×÷".contains(character) {
                inFraction = false
            }
            out.append(character)
        }
        flushRun()
        return out
    }

    /// A typed amount back to a number: «1 234,50» / «1234.5» → 1234.5.
    /// Group spaces (any width) are ignored, «,» and «.» both mark the
    /// fraction; nil for anything else.
    static func parseAmount(_ text: String) -> Double? {
        let digits = String(text.filter { !$0.isWhitespace }).replacingOccurrences(of: ",", with: ".")
        guard !digits.isEmpty else { return nil }
        return Double(digits)
    }

    /// An amount for a text field the user may then edit: «1 234,5» — in
    /// threes, the locale's decimal mark, up to two decimals, none when whole.
    static func fieldText(_ value: Double, decimalSeparator: String = Locale.current.decimalSeparator ?? ",") -> String {
        let rounded = (value * 100).rounded() / 100
        let whole = rounded.rounded(.towardZero)
        let cents = Int(((rounded - whole) * 100).rounded())
        var text = String(Int64(whole))
        if cents != 0 {
            text += decimalSeparator + (cents % 10 == 0 ? String(cents / 10) : String(format: "%02d", cents))
        }
        return grouped(text)
    }

    private static func group(_ digits: String, separator: Character) -> String {
        guard digits.count > 3 else { return digits }
        var result = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { result.append(separator) }
            result.append(digit)
        }
        return result
    }
}
