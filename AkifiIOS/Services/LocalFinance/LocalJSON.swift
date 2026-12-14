import Foundation

/// A JSON reader that keeps a number as it is written. `JSONSerialization`
/// hands it over as a `Double`, and 8.37 ₽ comes back as 8.369999999999999.
struct LocalJSON {
    struct Malformed: Error { let position: Int }

    static func parse(_ data: Data) throws -> LocalValue {
        try data.withUnsafeBytes { raw in
            var reader = LocalJSON(bytes: raw.bindMemory(to: UInt8.self))
            let value = try reader.value(depth: 0)
            reader.skipSpace()
            guard reader.at == reader.bytes.count else { throw reader.malformed }
            return value
        }
    }

    private let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0

    private init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private var malformed: Malformed { Malformed(position: at) }
    private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

    private mutating func skipSpace() {
        while let byte = next, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { at += 1 }
    }

    private mutating func take(_ byte: UInt8) -> Bool {
        guard next == byte else { return false }
        at += 1
        return true
    }

    private mutating func expect(_ word: StaticString) throws {
        for offset in 0..<word.utf8CodeUnitCount {
            guard take(word.utf8Start[offset]) else { throw malformed }
        }
    }

    private mutating func value(depth: Int) throws -> LocalValue {
        guard depth < 64 else { throw malformed }
        skipSpace()
        switch next {
        case UInt8(ascii: "{"):
            at += 1
            var fields: [String: LocalValue] = [:]
            skipSpace()
            if take(UInt8(ascii: "}")) { return .object(fields) }
            repeat {
                skipSpace()
                let key = try string()
                skipSpace()
                guard take(UInt8(ascii: ":")) else { throw malformed }
                fields[key] = try value(depth: depth + 1)
                skipSpace()
            } while take(UInt8(ascii: ","))
            guard take(UInt8(ascii: "}")) else { throw malformed }
            return .object(fields)
        case UInt8(ascii: "["):
            at += 1
            var items: [LocalValue] = []
            skipSpace()
            if take(UInt8(ascii: "]")) { return .array(items) }
            repeat {
                items.append(try value(depth: depth + 1))
                skipSpace()
            } while take(UInt8(ascii: ","))
            guard take(UInt8(ascii: "]")) else { throw malformed }
            return .array(items)
        case UInt8(ascii: "\""):
            return .string(try string())
        case UInt8(ascii: "t"):
            try expect("true")
            return .bool(true)
        case UInt8(ascii: "f"):
            try expect("false")
            return .bool(false)
        case UInt8(ascii: "n"):
            try expect("null")
            return .null
        default:
            return .number(try number())
        }
    }

    private mutating func number() throws -> String {
        let start = at
        func isDigit(_ byte: UInt8?) -> Bool { byte.map { $0 >= 0x30 && $0 <= 0x39 } ?? false }
        func digits(_ reader: inout LocalJSON) throws {
            guard isDigit(reader.next) else { throw reader.malformed }
            while isDigit(reader.next) { reader.at += 1 }
        }
        _ = take(UInt8(ascii: "-"))
        try digits(&self)
        if take(UInt8(ascii: ".")) { try digits(&self) }
        if take(UInt8(ascii: "e")) || take(UInt8(ascii: "E")) {
            if !take(UInt8(ascii: "+")) { _ = take(UInt8(ascii: "-")) }
            try digits(&self)
        }
        return String(decoding: bytes[start..<at], as: UTF8.self)
    }

    private mutating func string() throws -> String {
        guard take(UInt8(ascii: "\"")) else { throw malformed }
        let start = at
        while let byte = next, byte != UInt8(ascii: "\""), byte != UInt8(ascii: "\\") { at += 1 }
        if take(UInt8(ascii: "\"")) { return String(decoding: bytes[start..<(at - 1)], as: UTF8.self) }

        var text = Array(bytes[start..<at])
        while let byte = next {
            at += 1
            if byte == UInt8(ascii: "\"") { return String(decoding: text, as: UTF8.self) }
            guard byte == UInt8(ascii: "\\") else { text.append(byte); continue }
            guard let escape = next else { break }
            at += 1
            switch escape {
            case UInt8(ascii: "n"): text.append(0x0A)
            case UInt8(ascii: "r"): text.append(0x0D)
            case UInt8(ascii: "t"): text.append(0x09)
            case UInt8(ascii: "b"): text.append(0x08)
            case UInt8(ascii: "f"): text.append(0x0C)
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): text.append(escape)
            case UInt8(ascii: "u"):
                var units = [try codeUnit()]
                if UTF16.isLeadSurrogate(units[0]), take(UInt8(ascii: "\\")) {
                    guard take(UInt8(ascii: "u")) else { throw malformed }
                    units.append(try codeUnit())
                }
                text.append(contentsOf: String(decoding: units, as: UTF16.self).utf8)
            default: throw malformed
            }
        }
        throw malformed
    }

    private mutating func codeUnit() throws -> UInt16 {
        guard at + 4 <= bytes.count,
              let unit = UInt16(String(decoding: bytes[at..<(at + 4)], as: UTF8.self), radix: 16) else { throw malformed }
        at += 4
        return unit
    }
}
