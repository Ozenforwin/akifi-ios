import Foundation

/// One row of an on-device table.
typealias LocalRow = [String: LocalValue]

/// A JSON value the way the on-device store keeps it. Numbers stay the
/// decimal text they came as: a sum that went through `Double` would not
/// come back to the kopeck.
enum LocalValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([LocalValue])
    case object([String: LocalValue])

    var isNull: Bool { self == .null }

    /// The value as text — how Postgres casts it for a filter.
    var text: String? {
        switch self {
        case .null: nil
        case .bool(let value): value ? "true" : "false"
        case .number(let literal): literal
        case .string(let value): value
        case .array, .object: String(data: json, encoding: .utf8)
        }
    }

    var decimal: Decimal? {
        switch self {
        case .number(let literal), .string(let literal): Decimal(string: literal, locale: Self.posix)
        default: nil
        }
    }

    var int: Int? {
        switch self {
        case .number(let literal), .string(let literal): Int(literal) ?? decimal.map { NSDecimalNumber(decimal: $0).intValue }
        default: nil
        }
    }

    var flag: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var items: [LocalValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    static func decimal(_ value: Decimal) -> LocalValue {
        .number(NSDecimalNumber(decimal: value).stringValue)
    }

    static func optional(_ value: String?) -> LocalValue {
        value.map(LocalValue.string) ?? .null
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    // MARK: JSON

    static func parse(_ data: Data) throws -> LocalValue { try LocalJSON.parse(data) }

    var json: Data {
        var out = Data()
        write(to: &out)
        return out
    }

    func write(to out: inout Data) {
        switch self {
        case .null: out.append(contentsOf: "null".utf8)
        case .bool(let value): out.append(contentsOf: (value ? "true" : "false").utf8)
        case .number(let literal): out.append(contentsOf: literal.utf8)
        case .string(let value): Self.write(value, to: &out)
        case .array(let values):
            out.append(UInt8(ascii: "["))
            for (index, value) in values.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                value.write(to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .object(let fields):
            out.append(UInt8(ascii: "{"))
            // Sorted: the same row is the same bytes (backups, tests).
            for (index, key) in fields.keys.sorted().enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                Self.write(key, to: &out)
                out.append(UInt8(ascii: ":"))
                fields[key, default: .null].write(to: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func write(_ text: String, to out: inout Data) {
        out.append(UInt8(ascii: "\""))
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out.append(contentsOf: "\\\"".utf8)
            case UInt8(ascii: "\\"): out.append(contentsOf: "\\\\".utf8)
            case 0x0A: out.append(contentsOf: "\\n".utf8)
            case 0x0D: out.append(contentsOf: "\\r".utf8)
            case 0x09: out.append(contentsOf: "\\t".utf8)
            case 0..<0x20: out.append(contentsOf: String(format: "\\u%04x", byte).utf8)
            default: out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

/// What the database refused, in PostgREST's own shape — the app's error
/// handling reads the same codes whichever side answered.
struct LocalFinanceError: Error, Equatable {
    var status: Int
    var code: String
    var message: String

    var body: Data {
        LocalValue.object([
            "code": .string(code), "message": .string(message), "details": .null, "hint": .null
        ]).json
    }

    static func notNull(_ column: String, _ table: String) -> Self {
        Self(status: 400, code: "23502", message: "null value in column \"\(column)\" of relation \"\(table)\" violates not-null constraint")
    }
    static func duplicate(_ table: String) -> Self {
        Self(status: 409, code: "23505", message: "duplicate key value violates unique constraint of \"\(table)\"")
    }
    static func missingReference(_ column: String, _ table: String) -> Self {
        Self(status: 409, code: "23503", message: "\"\(column)\" of \"\(table)\" points at a row that does not exist")
    }
    static func check(_ message: String) -> Self { Self(status: 400, code: "23514", message: message) }
    static func forbidden(_ message: String) -> Self { Self(status: 403, code: "42501", message: message) }
    static func invalid(_ message: String) -> Self { Self(status: 400, code: "22P02", message: message) }
    /// Something the on-device store does not do. Never sent anywhere else.
    static func unsupported(_ what: String) -> Self {
        Self(status: 404, code: "AKIFI_LOCAL", message: "not available on this device: \(what)")
    }
}

// MARK: - Time

/// Postgres' `timestamptz` text as PostgREST returns it: UTC, microseconds
/// only when there are any. One form everywhere makes text order time order.
enum LocalTimestamp {
    static func string(_ date: Date) -> String {
        let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
        return string(micros: micros)
    }

    /// Any form the app sends — a day, a local time without a zone (UTC, as
    /// the server reads it), `Z`, `+03:00`, fractions — in that one form.
    static func normalize(_ text: String) -> String? {
        micros(text).map(string(micros:))
    }

    /// The day part of a date or a timestamp.
    static func day(_ text: String) -> String? {
        let day = String(text.prefix(10))
        return days(day) == nil ? nil : day
    }

    static func string(micros: Int64) -> String {
        let seconds = Int64((Double(micros) / 1_000_000).rounded(.down))
        let fraction = micros - seconds * 1_000_000
        let days = Int((Double(seconds) / 86_400).rounded(.down))
        let rest = Int(seconds) - days * 86_400
        let (y, m, d) = civil(days)
        var text = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", y, m, d, rest / 3600, rest / 60 % 60, rest % 60)
        if fraction > 0 {
            var digits = String(format: "%06d", fraction)
            while digits.hasSuffix("0") { digits.removeLast() }
            text += "." + digits
        }
        return text + "+00:00"
    }

    static func micros(_ raw: String) -> Int64? {
        let text = Array(raw.utf8)
        guard text.count >= 10, let day = days(String(decoding: text[0..<10], as: UTF8.self)) else { return nil }
        var micros = Int64(day) * 86_400_000_000
        guard text.count > 10 else { return micros }
        guard text[10] == UInt8(ascii: "T") || text[10] == UInt8(ascii: " ") else { return nil }

        func number(_ at: Int) -> Int64? {
            guard at + 1 < text.count, let a = digit(text[at]), let b = digit(text[at + 1]) else { return nil }
            return a * 10 + b
        }
        guard let h = number(11), text.count > 13, text[13] == UInt8(ascii: ":"), let min = number(14) else { return nil }
        micros += (h * 3600 + min * 60) * 1_000_000
        var i = 16
        if i < text.count, text[i] == UInt8(ascii: ":") {
            guard let s = number(17) else { return nil }
            micros += s * 1_000_000
            i = 19
        }
        if i < text.count, text[i] == UInt8(ascii: ".") || text[i] == UInt8(ascii: ",") {
            i += 1
            var scale: Int64 = 100_000
            while i < text.count, let value = digit(text[i]) {
                micros += value * scale
                scale /= 10
                i += 1
            }
        }
        guard i < text.count else { return micros }
        switch text[i] {
        case UInt8(ascii: "Z"), UInt8(ascii: "z"):
            return micros
        case UInt8(ascii: "+"), UInt8(ascii: "-"):
            let sign: Int64 = text[i] == UInt8(ascii: "+") ? 1 : -1
            guard let hours = number(i + 1) else { return nil }
            var minutes: Int64 = 0
            let next = i + 3
            if next < text.count {
                guard let value = number(text[next] == UInt8(ascii: ":") ? next + 1 : next) else { return nil }
                minutes = value
            }
            return micros - sign * (hours * 3600 + minutes * 60) * 1_000_000
        default:
            return nil
        }
    }

    private static func digit(_ byte: UInt8) -> Int64? {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) ? Int64(byte - UInt8(ascii: "0")) : nil
    }

    /// Days since 1970 of `yyyy-MM-dd`, nil when it is not a real day.
    static func days(_ text: String) -> Int? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let year = m <= 2 ? y - 1 : y
        let era = (year >= 0 ? year : year - 399) / 400
        let yoe = year - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        let back = civil(days)
        return back == (y, m, d) ? days : nil
    }

    private static func civil(_ days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}
