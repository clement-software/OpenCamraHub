import Foundation

// Plumbing for the codec characterization generators (CamCam issue #7, K3).
// Nothing in this file is under test: it only writes down what the code under
// test does.

/// A JSON tree for the fixture files.
///
/// Written by hand rather than with `JSONEncoder` so that the files do not
/// depend on the encoder they measure, and so that object keys keep the order
/// given here.
enum CharacterizationCodecJSON {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([CharacterizationCodecJSON])
    case object([(String, CharacterizationCodecJSON)])

    /// The document, indented by two spaces, ending with a newline.
    var rendered: String {
        var out = ""
        write(into: &out, indent: "")
        out += "\n"
        return out
    }

    /// Arrays and objects whose one-line form fits in this many bytes are
    /// written on one line.
    private static let inlineLimit = 100

    private func write(into out: inout String, indent: String) {
        if let inline = inlineForm(budget: Self.inlineLimit) {
            out += inline
            return
        }
        switch self {
        case .array(let items):
            writeArray(items, into: &out, indent: indent)
        case .object(let fields):
            writeObject(fields, into: &out, indent: indent)
        default:
            preconditionFailure("a scalar always has an inline form")
        }
    }

    /// The one-line form, or nil once it would exceed `budget` bytes. Scalars
    /// always have one.
    private func inlineForm(budget: Int) -> String? {
        var out = ""
        switch self {
        case .null:
            return "null"
        case .bool(let value):
            return value ? "true" : "false"
        case .int(let value):
            return String(value)
        case .string(let value):
            Self.writeString(value, into: &out)
            return out
        case .array(let items):
            out += "["
            for (index, item) in items.enumerated() {
                if index > 0 { out += ", " }
                guard let inline = item.inlineForm(budget: budget - out.utf8.count) else { return nil }
                out += inline
                if out.utf8.count > budget { return nil }
            }
            out += "]"
        case .object(let fields):
            out += "{"
            for (index, field) in fields.enumerated() {
                if index > 0 { out += ", " }
                Self.writeString(field.0, into: &out)
                out += ": "
                guard let inline = field.1.inlineForm(budget: budget - out.utf8.count) else { return nil }
                out += inline
                if out.utf8.count > budget { return nil }
            }
            out += "}"
        }
        return out.utf8.count <= budget ? out : nil
    }

    private func writeArray(_ items: [Self], into out: inout String, indent: String) {
        if items.isEmpty {
            out += "[]"
        } else {
            let inner = indent + "  "
            out += "[\n"
            for (index, item) in items.enumerated() {
                out += inner
                item.write(into: &out, indent: inner)
                out += index == items.count - 1 ? "\n" : ",\n"
            }
            out += indent + "]"
        }
    }

    private func writeObject(_ fields: [(String, Self)], into out: inout String, indent: String) {
        if fields.isEmpty {
            out += "{}"
            return
        }
        let inner = indent + "  "
        out += "{\n"
        for (index, field) in fields.enumerated() {
            out += inner
            Self.writeString(field.0, into: &out)
            out += ": "
            field.1.write(into: &out, indent: inner)
            out += index == fields.count - 1 ? "\n" : ",\n"
        }
        out += indent + "}"
    }

    /// RFC 8259 escaping, plus `\u` for DEL, U+2028 and U+2029 so that the
    /// files read the same in any viewer. Everything else is raw UTF-8.
    private static func writeString(_ value: String, into out: inout String) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x2028
                    || scalar.value == 0x2029
                {
                    let digits = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

/// Raised when the encoder's output does not have the shape a vector assumes.
struct CharacterizationCodecUnexpectedShape: Error {
    let bytes: [UInt8]
}

enum CharacterizationCodecSupport {
    typealias JSON = CharacterizationCodecJSON

    // MARK: Byte and number notation

    static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// The IEEE 754 bit pattern as 16 lowercase hexadecimal digits.
    static func bits(_ value: Double) -> String {
        let digits = String(value.bitPattern, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    /// The bytes as text when they are valid UTF-8, else nil.
    static func utf8Text(_ bytes: [UInt8]) -> String? {
        let text = String(decoding: bytes, as: UTF8.self)
        return Array(text.utf8) == bytes ? text : nil
    }

    /// `hex` is authoritative; `text` is only a reading aid, null when the bytes
    /// are not valid UTF-8.
    static func bytes(_ bytes: [UInt8]) -> JSON {
        .object([
            ("hex", .string(hex(bytes))),
            ("text", utf8Text(bytes).map { JSON.string($0) } ?? .null),
        ])
    }

    static func bytes(_ data: Data) -> JSON {
        bytes(Array(data))
    }

    static func text(_ string: String) -> JSON {
        bytes(Array(string.utf8))
    }

    /// `bits` is authoritative; `approx` is Swift's `description`, a reading aid.
    static func number(_ value: Double) -> JSON {
        .object([("bits", .string(bits(value))), ("approx", .string(value.description))])
    }

    /// A chain of single-item arrays ending in `[]` is summarised past this
    /// depth, so that the fixtures stay within the default nesting limits of
    /// JSON readers (128 for `serde_json`).
    static let summaryDepth = 16

    /// The number of arrays in `[[…[]…]]`, or nil for any other shape.
    static func emptyArrayChainDepth(_ value: ControlValue) -> Int? {
        var depth = 0
        var current = value
        while case .array(let items) = current {
            depth += 1
            guard let first = items.first else { return depth }
            guard items.count == 1 else { return nil }
            current = first
        }
        return nil
    }

    /// A `ControlValue` as a tagged tree. Object entries are listed in UTF-8
    /// byte order of their keys, which is only a stable listing order for the
    /// fixture: a Swift dictionary has none.
    static func value(_ value: ControlValue) -> JSON {
        if let depth = emptyArrayChainDepth(value), depth > summaryDepth {
            return .object([("t", .string("nested_empty_arrays")), ("depth", .int(depth))])
        }
        switch value {
        case .null:
            return .object([("t", .string("null"))])
        case .bool(let flag):
            return .object([("t", .string("bool")), ("v", .bool(flag))])
        case .number(let number):
            return .object([
                ("t", .string("number")), ("bits", .string(bits(number))),
                ("approx", .string(number.description)),
            ])
        case .string(let string):
            return .object([
                ("t", .string("string")), ("hex", .string(hex(string.utf8))), ("text", .string(string)),
            ])
        case .array(let items):
            return .object([("t", .string("array")), ("items", .array(items.map { Self.value($0) }))])
        case .object(let fields):
            let sorted = fields.sorted {
                Array($0.key.utf8).lexicographicallyPrecedes(Array($1.key.utf8))
            }
            let entries = sorted.map { entry -> JSON in
                .object([
                    ("key_hex", .string(hex(entry.key.utf8))), ("key", .string(entry.key)),
                    ("value", Self.value(entry.value)),
                ])
            }
            return .object([("t", .string("object")), ("entries", .array(entries))])
        }
    }

    static func optionalValue(_ value: ControlValue?) -> JSON {
        value.map { Self.value($0) } ?? .null
    }

    // MARK: Encoder output

    static let idPrefix = Array(#"{"id":"#.utf8)
    static let idSuffix = Array(#","ok":true}"#.utf8) + [0x0A]

    /// The bytes the protocol encoder writes for `value` in the `id` slot of a
    /// response, which is where an echoed numeric id lands.
    static func idToken(_ value: ControlValue) throws -> [UInt8] {
        let line = Array(try ControlCodec.encode(ControlResponse(id: value, ok: true)))
        return try between(line, prefix: idPrefix, suffix: idSuffix)
    }

    static func between(_ line: [UInt8], prefix: [UInt8], suffix: [UInt8]) throws -> [UInt8] {
        guard line.count >= prefix.count + suffix.count, line.starts(with: prefix),
            Array(line.suffix(suffix.count)) == suffix
        else {
            throw CharacterizationCodecUnexpectedShape(bytes: line)
        }
        return Array(line[prefix.count..<(line.count - suffix.count)])
    }

    /// A token for the one-value-per-line files: the bytes themselves when they
    /// are printable ASCII without a space, else `x:` and their hexadecimal.
    static func lineToken(_ bytes: [UInt8]) -> [UInt8] {
        if !bytes.isEmpty, bytes.allSatisfy({ $0 > 0x20 && $0 < 0x7F }), !bytes.starts(with: [0x78, 0x3A]),
            bytes.first != 0x21
        {
            return bytes
        }
        return Array(("x:" + hex(bytes)).utf8)
    }

    /// Names the error an encode threw, for the `!` lines.
    static func errorName(_ error: Error) -> String {
        if let encodingError = error as? EncodingError {
            switch encodingError {
            case .invalidValue: return "invalidValue"
            @unknown default: return "unknownEncodingError"
            }
        }
        return "other"
    }

    static func encodingError(_ error: Error) -> JSON {
        var fields: [(String, JSON)] = [("case", .string(errorName(error)))]
        if let encodingError = error as? EncodingError {
            switch encodingError {
            case .invalidValue(_, let context):
                fields.append(("coding_path", .array(context.codingPath.map { JSON.string($0.stringValue) })))
                fields.append(("debug_description", .string(context.debugDescription)))
            @unknown default:
                break
            }
        }
        return .object(fields)
    }

    /// What the decoder threw, and the line the server sends back for it
    /// (`ControlServer.swift:225`, rebuilt here because that file is not in
    /// the test target).
    static func decodingError(_ error: Error) -> JSON {
        var fields: [(String, JSON)] = []
        if let decodingError = error as? DecodingError {
            let name: String
            var detail: (String, JSON)?
            let context: DecodingError.Context?
            switch decodingError {
            case .typeMismatch(let type, let errorContext):
                name = "typeMismatch"
                detail = ("type", .string(String(describing: type)))
                context = errorContext
            case .valueNotFound(let type, let errorContext):
                name = "valueNotFound"
                detail = ("type", .string(String(describing: type)))
                context = errorContext
            case .keyNotFound(let key, let errorContext):
                name = "keyNotFound"
                detail = ("key", .string(key.stringValue))
                context = errorContext
            case .dataCorrupted(let errorContext):
                name = "dataCorrupted"
                context = errorContext
            @unknown default:
                name = "unknownDecodingError"
                context = nil
            }
            fields.append(("case", .string(name)))
            if let detail { fields.append(detail) }
            if let context {
                fields.append(("coding_path", .array(context.codingPath.map { JSON.string($0.stringValue) })))
                fields.append(("debug_description", .string(context.debugDescription)))
            }
        } else {
            fields.append(("case", .string("other")))
        }
        let nsError = error as NSError
        fields.append(("ns_domain", .string(nsError.domain)))
        fields.append(("ns_code", .int(nsError.code)))
        fields.append(("localized_description", text(error.localizedDescription)))
        let reply = malformedReply(error)
        fields.append(("server_reply", reply.map { bytes($0) } ?? .null))
        return .object(fields)
    }

    static func malformedReply(_ error: Error) -> Data? {
        try? ControlCodec.encode(.failure(id: nil, "Malformed request: \(error.localizedDescription)"))
    }
}

/// SplitMix64 (Steele, Lea and Flood, 2014; the `splitmix64.c` of Vigna):
/// `state += 0x9E3779B97F4A7C15`, then two xor-shift-multiply rounds.
struct CharacterizationCodecRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// `next() % bound`: slightly biased, which does not matter here because
    /// every generated value is written out with its bit pattern.
    mutating func below(_ bound: UInt64) -> UInt64 {
        next() % bound
    }

    mutating func coin() -> Bool {
        next() & 1 == 1
    }
}

/// The doubles fed to the encoder: named values, a systematic sweep, then
/// pseudo-random blocks from SplitMix64, one million in all.
enum CharacterizationCodecDoubles {
    static let seed: UInt64 = 0x4B33
    static let count = 1_000_000

    private static func parse(_ text: String) -> Double {
        guard let value = Double(text) else { preconditionFailure("not a double: \(text)") }
        return value
    }

    static let twoTo53 = Double(sign: .plus, exponent: 53, significand: 1)
    static let twoTo63 = Double(sign: .plus, exponent: 63, significand: 1)
    static let twoTo64 = Double(sign: .plus, exponent: 64, significand: 1)

    /// Values worth a name, shared with the coercion vectors.
    static let named: [(String, Double)] = [
        ("+0", 0.0), ("-0", -0.0), ("1", 1), ("-1", -1), ("2", 2), ("10", 10), ("100", 100),
        ("1000", 1_000), ("0.5", 0.5), ("-0.5", -0.5), ("0.1", 0.1), ("0.2", 0.2), ("0.3", 0.3),
        ("0.1 + 0.2", 0.1 + 0.2), ("1 / 3", 1.0 / 3.0), ("2 / 3", 2.0 / 3.0), ("1.5", 1.5), ("-1.5", -1.5),
        ("2.5", 2.5), ("-2.5", -2.5), ("2.6", 2.6), ("2.4", 2.4), ("3.5", 3.5), ("-3.5", -3.5),
        ("0.5.nextDown", (0.5).nextDown), ("0.5.nextUp", (0.5).nextUp), ("2.5.nextDown", (2.5).nextDown),
        ("2.5.nextUp", (2.5).nextUp), ("-0.5.nextUp", (-0.5).nextUp), ("1.23", 1.23), ("1.005", 1.005),
        ("123.456", 123.456), ("0.001", 0.001), ("1e-4", 1e-4), ("1e-4.nextDown", (1e-4).nextDown),
        ("1e-5", 1e-5), ("1e-6", 1e-6), ("1e-7", 1e-7), ("0.00012345", 0.000_123_45),
        ("1e15", 1e15), ("-1e15", -1e15), ("1e15.nextDown", (1e15).nextDown), ("1e15.nextUp", (1e15).nextUp),
        ("1e15 - 1", 1e15 - 1), ("1e15 + 1", 1e15 + 1), ("1e15 - 0.5", 1e15 - 0.5),
        ("-(1e15 - 1)", -(1e15 - 1)), ("2^53 - 1", twoTo53 - 1), ("2^53", twoTo53), ("2^53 + 2", twoTo53 + 2),
        ("-2^53", -twoTo53), ("1e16", 1e16), ("1e16.nextDown", (1e16).nextDown), ("1e17", 1e17),
        ("123456789012345678", parse("123456789012345678")), ("1e18", 1e18), ("1e20", 1e20), ("1e21", 1e21),
        ("1e21.nextDown", (1e21).nextDown), ("1e22", 1e22), ("1e23", 1e23),
        ("9.999999999999999e22", parse("9.999999999999999e22")), ("2^63", twoTo63),
        ("2^63.nextDown", twoTo63.nextDown), ("-2^63", -twoTo63), ("-2^63.nextDown", (-twoTo63).nextDown),
        ("2^64", twoTo64), ("1e100", 1e100), ("-1e100", -1e100), ("1e300", 1e300), ("1e308", 1e308),
        ("greatestFiniteMagnitude", .greatestFiniteMagnitude),
        ("-greatestFiniteMagnitude", -.greatestFiniteMagnitude),
        ("leastNormalMagnitude", .leastNormalMagnitude),
        ("largest subnormal", Double.leastNormalMagnitude.nextDown),
        ("leastNonzeroMagnitude", .leastNonzeroMagnitude),
        ("-leastNonzeroMagnitude", -.leastNonzeroMagnitude),
        ("1e-300", 1e-300), ("1e-320", parse("1e-320")), ("ulpOfOne", .ulpOfOne), ("1.nextUp", (1.0).nextUp),
        ("1.nextDown", (1.0).nextDown), ("pi", .pi), ("e", parse("2.718281828459045")),
        ("Double(Float(0.1))", Double(Float(0.1))), ("Double(Float(1.1))", Double(Float(1.1))),
        ("Int32.max", Double(Int32.max)), ("Int32.min", Double(Int32.min)),
        ("UInt32.max", Double(UInt32.max)),
        ("kelvin 2900", 2_900), ("brightness 20", 20),
        ("zoom (1.234 * 100).rounded() / 100", (1.234 * 100).rounded() / 100),
        ("overlayOpacity 0.35", 0.35), ("+infinity", .infinity), ("-infinity", -.infinity), ("nan", .nan),
        ("-nan", -Double.nan), ("signalingNaN", .signalingNaN),
        ("nan payload 0x123", Double(nan: 0x123, signaling: false)),
        ("nan all ones", Double(bitPattern: 0x7FFF_FFFF_FFFF_FFFF)),
    ]

    /// Integers, powers of two and ten with their neighbours, short decimals,
    /// and runs around the thresholds where the text changes form.
    static func systematic() -> [Double] {
        var values: [Double] = []
        for integer in -1_000...1_000 {
            values.append(Double(integer))
        }
        for exponent in -1_074...1_023 {
            let power = Double(sign: .plus, exponent: exponent, significand: 1)
            values += [power, -power, power.nextUp, power.nextDown]
        }
        for exponent in -323...308 {
            let power = parse("1e\(exponent)")
            values += [power, -power, power.nextUp, power.nextDown]
        }
        for numerator in -1_000...1_000 {
            let value = Double(numerator)
            values += [value / 10, value / 100, value / 1_000]
        }
        for mantissa in 1...99 {
            for exponent in 0...22 {
                values.append(parse("\(mantissa)e\(exponent)"))
            }
        }
        for anchor in [1e15, 1e16, 1e17, twoTo53, 1e21, 1e22, twoTo63] {
            var up = anchor
            var down = anchor
            for _ in 0..<16 {
                up = up.nextUp
                down = down.nextDown
                values += [up, down, -up, -down]
            }
        }
        for offset in -64...64 {
            values += [1e15 + Double(offset), twoTo53 + 2 * Double(offset)]
        }
        return values
    }

    private static let powersOfTen: [UInt64] = (0...19).map { exponent in
        (0..<exponent).reduce(UInt64(1)) { product, _ in product * 10 }
    }

    /// The million: `named`, `systematic()`, then the random blocks in this
    /// order, all drawn from one SplitMix64 stream seeded with `seed`.
    static func million() -> [Double] {
        var values = named.map { $0.1 } + systematic()
        var random = CharacterizationCodecRandom(seed: seed)

        // 1. Raw 64-bit patterns: every exponent, NaN and infinities included.
        for _ in 0..<250_000 {
            values.append(Double(bitPattern: random.next()))
        }
        // 2. Integers of every magnitude up to 2^64, rounded by the conversion.
        for _ in 0..<150_000 {
            let shift = random.below(64)
            let magnitude = Double(random.next() >> shift)
            values.append(random.coin() ? -magnitude : magnitude)
        }
        // 3. Short decimals: 1 to 17 digits times 10^-30 ... 10^30, parsed.
        for _ in 0..<200_000 {
            let digits = Int(random.below(17)) + 1
            let mantissa = random.below(powersOfTen[digits])
            let exponent = Int(random.below(61)) - 30
            let sign = random.coin() ? "-" : ""
            values.append(parse("\(sign)\(mantissa)e\(exponent)"))
        }
        // 4. Full-precision values with binary exponents -60 ... 70.
        for _ in 0..<150_000 {
            let exponent = Int(random.below(131)) - 60
            let significand = random.next() & 0x000F_FFFF_FFFF_FFFF
            let sign: FloatingPointSign = random.coin() ? .minus : .plus
            values.append(
                Double(
                    sign: sign, exponentBitPattern: UInt(1_023 + exponent),
                    significandBitPattern: significand))
        }
        // 5. Near integers below 2^53: n, its neighbours, n + 0.5, n + a fraction.
        for _ in 0..<100_000 {
            let shift = 11 + random.below(53)
            let base = Double(random.next() >> shift)
            let variant = random.below(5)
            let fraction = Double(random.next() >> 11) / twoTo53
            let negative = random.coin()
            let value: Double
            switch variant {
            case 0: value = base
            case 1: value = base.nextUp
            case 2: value = base.nextDown
            case 3: value = base + 0.5
            default: value = base + fraction
            }
            values.append(negative ? -value : value)
        }
        // 6. Subnormals (and the odd zero).
        for _ in 0..<30_000 {
            values.append(Double(bitPattern: random.next() & 0x800F_FFFF_FFFF_FFFF))
        }
        // 7. Within 8 ulps of a power of ten 1e-30 ... 1e30.
        for _ in 0..<30_000 {
            let exponent = Int(random.below(61)) - 30
            let steps = Int(random.below(17)) - 8
            var value = parse("1e\(exponent)")
            for _ in 0..<abs(steps) {
                value = steps > 0 ? value.nextUp : value.nextDown
            }
            values.append(random.coin() ? -value : value)
        }
        // 8. The rest: Float bit patterns widened to Double.
        while values.count < count {
            values.append(Double(Float(bitPattern: UInt32(truncatingIfNeeded: random.next()))))
        }
        precondition(values.count == count)
        return values
    }

    /// The `stringValue` sample: `named`, runs around ±1e15 and 2^53, then
    /// every tenth value of the million.
    static func stringValueSample(million: [Double]) -> [Double] {
        var values = named.map { $0.1 }
        for offset in -2_000...2_000 {
            let value = 1e15 + Double(offset)
            values += [value, -value]
        }
        for anchor in [1e15, -1e15, twoTo53, -twoTo53, 1e16] {
            var up = anchor
            var down = anchor
            for _ in 0..<64 {
                up = up.nextUp
                down = down.nextDown
                values += [up, down]
            }
        }
        for fraction in [0.5, 0.25, 0.125, 0.875] {
            values += [1e15 - fraction, 1e15 + fraction, -1e15 + fraction, -1e15 - fraction]
        }
        for (index, value) in million.enumerated() where index % 10 == 0 {
            values.append(value)
        }
        return values
    }
}
