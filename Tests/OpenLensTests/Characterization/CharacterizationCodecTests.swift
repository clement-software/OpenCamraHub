import Foundation
import XCTest

/// Generators of the codec vectors that the Rust rewrite replays (CamCam
/// issue #7, K3). They write down what the Swift code does, right or wrong,
/// and assert nothing about it.
///
/// Skipped unless `CHARACTERIZATION_CODEC_OUT` names an output directory; pass
/// it to `xcodebuild` as `TEST_RUNNER_CHARACTERIZATION_CODEC_OUT`.
final class CharacterizationCodecTests: XCTestCase {
    private typealias JSON = CharacterizationCodecJSON
    private typealias Support = CharacterizationCodecSupport

    private func outputDirectory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["CHARACTERIZATION_CODEC_OUT"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_CHARACTERIZATION_CODEC_OUT to generate the codec vectors")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ document: JSON, named name: String, in directory: URL) throws {
        try Data(document.rendered.utf8).write(to: directory.appendingPathComponent(name))
    }

    private static func utf8(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    // MARK: - One million doubles

    /// `doubles.txt`: one line per value, `<bits> <token>`, where the token is
    /// what the encoder wrote in the `id` slot of `{"id":…,"ok":true}`, or `!`
    /// and the error name when it threw. `doubles-roundtrip.json`: each token
    /// decoded back through `ControlCodec.decode`. `stringvalue-doubles.txt`:
    /// the same line format for `ControlValue.number(v).stringValue`.
    func testGenerateDoubleVectors() throws {
        let directory = try outputDirectory()
        let values = CharacterizationCodecDoubles.million()

        var lines: [UInt8] = []
        lines.reserveCapacity(40 * values.count)
        var mismatches: [JSON] = []
        var mismatchCount = 0
        var checked = 0
        var thrown = 0
        for value in values {
            lines += Self.utf8(Support.bits(value))
            lines.append(0x20)
            do {
                let token = try Support.idToken(.number(value))
                lines += Support.lineToken(token)
                checked += 1
                if let mismatch = Self.roundTripMismatch(value, token) {
                    mismatchCount += 1
                    if mismatches.count < 10_000 { mismatches.append(mismatch) }
                }
            } catch let error as CharacterizationCodecUnexpectedShape {
                XCTFail("Unexpected encoder output \(Support.hex(error.bytes))")
                return
            } catch {
                thrown += 1
                lines += Self.utf8("!" + Support.errorName(error))
            }
            lines.append(0x0A)
        }
        try Data(lines).write(to: directory.appendingPathComponent("doubles.txt"))

        try write(
            .object([
                ("values", .int(values.count)),
                ("encoded", .int(checked)),
                ("encode_threw", .int(thrown)),
                ("roundtrip_mismatch_count", .int(mismatchCount)),
                ("roundtrip_mismatches_first_10000", .array(mismatches)),
            ]),
            named: "doubles-roundtrip.json", in: directory)

        var stringLines: [UInt8] = []
        for value in CharacterizationCodecDoubles.stringValueSample(million: values) {
            stringLines += Self.utf8(Support.bits(value))
            stringLines.append(0x20)
            if let text = ControlValue.number(value).stringValue {
                stringLines += Support.lineToken(Self.utf8(text))
            } else {
                stringLines += Self.utf8("!nil")
            }
            stringLines.append(0x0A)
        }
        try Data(stringLines).write(to: directory.appendingPathComponent("stringvalue-doubles.txt"))
    }

    private static func roundTripMismatch(_ value: Double, _ token: [UInt8]) -> JSON? {
        let line = utf8(#"{"id":"#) + token + utf8(#","command":"x"}"#)
        do {
            let request = try ControlCodec.decode(Data(line))
            if case .number(let decoded) = request.id, decoded.bitPattern == value.bitPattern {
                return nil
            }
            return .object([
                ("bits", .string(Support.bits(value))), ("token", Support.bytes(token)),
                ("decoded_id", Support.optionalValue(request.id)),
            ])
        } catch {
            return .object([
                ("bits", .string(Support.bits(value))), ("token", Support.bytes(token)),
                ("decode_error", Support.decodingError(error)),
            ])
        }
    }

    // MARK: - Coercions

    private static let coercionStrings: [String] = [
        "", " ", "true", "TRUE", "True", "tRuE", " true", "true ", "true\n", "yes", "YES", "Yes", "on", "ON",
        "On", "1", "false", "FALSE", "False", "no", "NO", "No", "off", "OFF", "Off", "0", "00", "01", "10",
        "-1",
        "1.0", "0.0", "-0", "+1", "+0", "t", "f", "y", "n", "nil", "null", "\u{FF54}\u{FF52}\u{FF55}\u{FF45}",
        "yes\u{0}", "1.", ".5", "-.5", "5.", "1e3", "1E3", "1e+3", "1e-3", "1e", "e1", "1e400", "-1e400",
        "1e-400", "4.9e-324", "2e-324", "2.4703282292062328e-324", "inf", "-inf", "+inf", "INF", "Inf",
        "infinity", "Infinity", "INFINITY", "-Infinity", "infinit", "infinityx", "nan", "NaN", "NAN", "-nan",
        "+nan", "nan(0x123)", "nan()", "nan(123)", "nan(abc)", "snan", "-snan", "0x10", "0X10", "-0x10",
        "0x1p3", "0x1.8p1", "0x1p-1074", "0x1P+3", "0x", "0x.8", "0xg", "0b101", "0o17", "1_000", "1,5",
        "1 000", " 1", "1 ", "\t1", "1\n", "\u{00A0}1", "\u{0661}", "\u{FF11}", "2.5", "2.6", "-2.5", "3.5",
        "0.5", "-0.5", "2.4999999999999996", "999999999999999.5", "1e15", "9007199254740993",
        "9223372036854775807", "9223372036854775808", "-9223372036854775808", "-9223372036854775809",
        "1e18", "1e19", "0.1", "1" + String(repeating: "0", count: 400),
        "0." + String(repeating: "0", count: 400) + "1", "2.2250738585072011e-308",
        "1." + String(repeating: "0", count: 800) + "1",
    ]

    private static var coercionInputs: [(String, ControlValue)] {
        var inputs: [(String, ControlValue)] = [
            ("null", .null), ("bool true", .bool(true)), ("bool false", .bool(false)),
        ]
        for (label, value) in CharacterizationCodecDoubles.named {
            inputs.append(("number " + label, .number(value)))
        }
        for string in coercionStrings {
            inputs.append(("string " + String(reflecting: string), .string(string)))
        }
        inputs += [
            ("array []", .array([])), ("array [1]", .array([.number(1)])),
            ("array [\"1\"]", .array([.string("1")])),
            ("array [[]]", .array([.array([])])), ("object {}", .object([:])),
            ("object {\"a\":1}", .object(["a": .number(1)])),
            ("object {\"value\":\"2\"}", .object(["value": .string("2")])),
        ]
        return inputs
    }

    /// `coercions.json`: every accessor on every input; `subscript` and
    /// `param` on objects and non-objects; `string(orNull:)`.
    func testGenerateCoercionVectors() throws {
        let directory = try outputDirectory()

        let accessors = Self.coercionInputs.map { label, value -> JSON in
            .object([
                ("label", .string(label)),
                ("value", Support.value(value)),
                ("boolValue", value.boolValue.map { JSON.bool($0) } ?? .null),
                ("doubleValue", value.doubleValue.map { Support.number($0) } ?? .null),
                ("intValue", value.intValue.map { JSON.string(String($0)) } ?? .null),
                ("stringValue", value.stringValue.map { Support.text($0) } ?? .null),
                ("arrayValue", value.arrayValue.map { Support.value(.array($0)) } ?? .null),
            ])
        }

        let object = ControlValue.object([
            "a": .number(1), "n": .null, "A": .number(2), "": .number(3), "\u{E9}": .number(4),
            "x/y": .number(5),
        ])
        let nfdObject = ControlValue.object(["e\u{301}": .number(6)])
        let receivers: [(String, ControlValue)] = [
            ("object", object), ("object with an NFD key", nfdObject), ("null", .null), ("bool", .bool(true)),
            ("number", .number(1)), ("string \"a\"", .string("a")), ("array [\"a\"]", .array([.string("a")])),
            ("empty object", .object([:])),
        ]
        let keys = ["a", "A", "n", "", "missing", "\u{E9}", "e\u{301}", "x/y", "0", " a"]
        var subscripts: [JSON] = []
        for (label, receiver) in receivers {
            for key in keys {
                subscripts.append(
                    .object([
                        ("receiver", .string(label)), ("value", Support.value(receiver)),
                        ("key", Support.text(key)),
                        ("result", Support.optionalValue(receiver[key])),
                    ]))
            }
        }

        let paramsCases: [(String, ControlValue?)] = [
            ("params absent", nil), ("params null", .null), ("params object", object),
            ("params array", .array([.number(1)])), ("params string", .string("a")),
            ("params number", .number(1)),
        ]
        var params: [JSON] = []
        for (label, value) in paramsCases {
            let request = ControlRequest(command: "x", params: value)
            for key in ["a", "n", "missing", "\u{E9}", "e\u{301}"] {
                params.append(
                    .object([
                        ("label", .string(label)), ("params", Support.optionalValue(value)),
                        ("key", Support.text(key)),
                        ("result", Support.optionalValue(request.param(key))),
                    ]))
            }
        }

        let orNull: [JSON] = [nil, "", "x", "e\u{301}"].map { (input: String?) -> JSON in
            .object([
                ("input", input.map { Support.text($0) } ?? .null),
                ("result", Support.value(ControlValue.string(orNull: input))),
            ])
        }

        try write(
            .object([
                ("accessors", .array(accessors)),
                ("subscript", .array(subscripts)),
                ("param", .array(params)),
                ("string_or_null", .array(orNull)),
            ]),
            named: "coercions.json", in: directory)
    }

    // MARK: - Encoder output

    private static func numberPositions(_ value: Double) -> [(String, JSON)] {
        let shapes: [(String, () throws -> [UInt8])] = [
            ("id", { try Support.idToken(.number(value)) }),
            (
                "array_item",
                {
                    let line = Array(try ControlCodec.encode(.success(id: nil, .array([.number(value)]))))
                    return try Support.between(
                        line, prefix: Self.utf8(#"{"ok":true,"result":["#), suffix: Self.utf8("]}\n"))
                }
            ),
            (
                "object_value",
                {
                    let line = Array(
                        try ControlCodec.encode(.success(id: nil, .object(["v": .number(value)]))))
                    return try Support.between(
                        line, prefix: Self.utf8(#"{"ok":true,"result":{"v":"#), suffix: Self.utf8("}}\n"))
                }
            ),
            (
                "event_state",
                {
                    let line = Array(try ControlCodec.encode(ControlEvent(state: .number(value))))
                    return try Support.between(
                        line, prefix: Self.utf8(#"{"event":"state","state":"#), suffix: Self.utf8("}\n"))
                }
            ),
        ]
        return shapes.map { name, produce in
            do {
                return (name, .object([("token", Support.bytes(try produce()))]))
            } catch {
                return (name, .object([("threw", Support.encodingError(error))]))
            }
        }
    }

    private static let idCases: [(String, ControlValue?)] = [
        ("absent", nil), ("null", .null), ("true", .bool(true)), ("false", .bool(false)),
        ("number 1", .number(1)),
        ("number 1.5", .number(1.5)), ("number -0", .number(-0.0)), ("number 1e300", .number(1e300)),
        ("ControlValue(Int.max)", ControlValue(Int.max)), ("ControlValue(Int.min)", ControlValue(Int.min)),
        ("ControlValue(9007199254740993)", ControlValue(9_007_199_254_740_993)),
        ("number nan", .number(.nan)), ("string abc", .string("abc")), ("string empty", .string("")),
        ("string a/b", .string("a/b")), ("string \u{E9}", .string("\u{E9}")), ("array empty", .array([])),
        ("array mixed", .array([.number(1), .string("a"), .null, .bool(true), .object([:])])),
        ("object empty", .object([:])), ("object b a", .object(["b": .number(1), "a": .number(2)])),
        ("object nested", .object(["nested": .object(["z": .array([.number(0.1)])])])),
    ]

    private static func nestedArrays(_ depth: Int) -> ControlValue {
        var nested = ControlValue.array([])
        for _ in 1..<depth { nested = .array([nested]) }
        return nested
    }

    private static func nestedObjects(_ depth: Int) -> ControlValue {
        var nested = ControlValue.object([:])
        for _ in 1..<depth { nested = .object(["a": nested]) }
        return nested
    }

    /// Where the encoder's nesting limit sits, counted as containers inside
    /// `result` (the response object itself is one more level).
    private static var depthCases: [(String, () throws -> Data)] {
        var cases: [(String, () throws -> Data)] = []
        for depth in [509, 510, 511, 512, 513, 600] {
            cases.append(
                (
                    "success(id: nil, \(depth) nested arrays)",
                    { try ControlCodec.encode(.success(id: nil, Self.nestedArrays(depth))) }
                )
            )
        }
        for depth in [510, 511, 512] {
            cases.append(
                (
                    "success(id: nil, \(depth) nested objects)",
                    { try ControlCodec.encode(.success(id: nil, Self.nestedObjects(depth))) }
                )
            )
            cases.append(
                (
                    "ControlEvent(state: \(depth) nested arrays)",
                    { try ControlCodec.encode(ControlEvent(state: Self.nestedArrays(depth))) }
                )
            )
        }
        return cases
    }

    private static var envelopeCases: [(String, () throws -> Data)] {
        let state = realisticState
        return depthCases + [
            ("success(id: nil)", { try ControlCodec.encode(.success(id: nil)) }),
            ("success(id: nil, .null)", { try ControlCodec.encode(.success(id: nil, .null)) }),
            (
                "success(id: 1, {zoom: 2})",
                { try ControlCodec.encode(.success(id: .number(1), .object(["zoom": .number(2)]))) }
            ),
            ("failure(id: nil, msg)", { try ControlCodec.encode(.failure(id: nil, "No scene named `x`")) }),
            ("failure(id: \"abc\", msg)", { try ControlCodec.encode(.failure(id: .string("abc"), "msg")) }),
            ("failure(id: nil, empty)", { try ControlCodec.encode(.failure(id: nil, "")) }),
            ("ControlResponse(ok: true)", { try ControlCodec.encode(ControlResponse(ok: true)) }),
            ("ControlResponse(ok: false)", { try ControlCodec.encode(ControlResponse(ok: false)) }),
            (
                "ControlResponse(all four fields)",
                {
                    try ControlCodec.encode(
                        ControlResponse(id: .null, ok: false, result: .array([.null]), error: "e"))
                }
            ),
            ("ControlEvent(state: {})", { try ControlCodec.encode(ControlEvent(state: .object([:]))) }),
            ("ControlEvent(state: null)", { try ControlCodec.encode(ControlEvent(state: .null)) }),
            (
                "ControlEvent(event: custom, state: [])",
                { try ControlCodec.encode(ControlEvent(event: "custom", state: .array([]))) }
            ),
            ("ControlEvent(realistic state)", { try ControlCodec.encode(ControlEvent(state: state)) }),
            ("success(id: 3, realistic state)", { try ControlCodec.encode(.success(id: .number(3), state)) }),
            (
                "success(id: nil, [nan])",
                { try ControlCodec.encode(.success(id: nil, .array([.number(.nan)]))) }
            ),
            (
                "ControlEvent(state: {zoom: infinity})",
                { try ControlCodec.encode(ControlEvent(state: .object(["zoom": .number(.infinity)]))) }
            ),
        ]
    }

    /// Shaped like `ControlCommands.state()` (`ControlCommands.swift:493-587`);
    /// the values are made up.
    private static var realisticState: ControlValue {
        let adjustments = ControlValue.object([
            "exposure": .number(0), "blackPoint": .number(0), "whitePoint": .number(1),
            "midtones": .number(0),
            "contrast": .number(1.1), "saturation": .number(1), "temperature": .number(-0.25),
            "tint": .number(0),
            "shadowWarmth": .number(0.05), "highlightWarmth": .number(-0.05),
        ])
        let scene = ControlValue.object([
            "id": .string("6F9619FF-8B86-D011-B42D-00C04FC964FF"), "index": ControlValue(1),
            "name": .string("Desk / B\u{FC}ro"), "isSelected": .bool(true),
            "deviceID": .string("0x1100000046d0825"),
            "deviceName": .string("FaceTime HD Camera"), "zoom": .number(1.5), "mirrored": .bool(false),
            "quality": .string("high"), "overlayEnabled": .bool(false), "overlayOpacity": .number(0.35),
            "adjustments": adjustments,
            "lighting": .object(["enabled": .bool(true), "serialNumbers": .array([.string("CW12K1A00001")])]),
        ])
        let light = ControlValue.object([
            "serialNumber": .string("CW12K1A00001"), "name": .string("Key Light"), "on": .bool(true),
            "brightness": ControlValue(20), "kelvin": ControlValue(2_900), "reachable": .null,
            "inScene": .bool(true), "error": .null,
        ])
        return .object([
            "paused": .bool(false), "streaming": .bool(true), "receivingFrames": .bool(true),
            "previewEnabled": .bool(true), "cameraAuthorized": .bool(true),
            "source": .string("FaceTime HD Camera"),
            "error": .string(orNull: nil),
            "framing": .object([
                "zoom": .number(1.5), "losslessZoomLimit": .number(1.333_333_333_333_333_3),
                "isSoft": .bool(true),
                "crop": .object([
                    "x": .number(0.166_666_666_666_666_66), "y": .number(0.166_666_666_666_666_66),
                    "width": .number(0.666_666_666_666_666_7), "height": .number(0.666_666_666_666_666_7),
                ]),
            ]),
            "selectedScene": scene, "scenes": .array([scene]),
            "devices": .array([
                .object([
                    "id": .string("0x1100000046d0825"), "name": .string("FaceTime HD Camera"),
                    "isBuiltIn": .bool(true),
                ])
            ]),
            "lights": .array([light]),
        ])
    }

    /// Key sets of every object the command surface builds
    /// (`OpenCamraHub@7679183:Sources/OpenLens/Control/ControlCommands.swift`),
    /// then sets built to tell the candidate orders apart.
    private static let keySets: [(String, [String])] = [
        (
            "summary (:460-469)",
            ["paused", "streaming", "receivingFrames", "previewEnabled", "zoom", "scene", "scenes", "lights"]
        ),
        ("scene summary (:474-479)", ["id", "index", "name", "isSelected"]),
        ("light summary (:483-490)", ["serialNumber", "name", "on", "brightness", "kelvin", "inScene"]),
        (
            "state (:494-507)",
            [
                "paused", "streaming", "receivingFrames", "previewEnabled", "cameraAuthorized", "source",
                "error",
                "framing", "selectedScene", "scenes", "devices", "lights",
            ]
        ),
        ("framing (:512-524)", ["zoom", "losslessZoomLimit", "isSoft", "crop"]),
        ("crop (:518-523)", ["x", "y", "width", "height"]),
        (
            "scene (:529-543)",
            [
                "id", "index", "name", "isSelected", "deviceID", "deviceName", "zoom", "mirrored", "quality",
                "overlayEnabled", "overlayOpacity", "adjustments", "lighting",
            ]
        ),
        ("device (:547-551)", ["id", "name", "isBuiltIn"]),
        (
            "light (:555-564)",
            ["serialNumber", "name", "on", "brightness", "kelvin", "reachable", "inScene", "error"]
        ),
        (
            "adjustments (:437-448)",
            [
                "exposure", "blackPoint", "whitePoint", "midtones", "contrast", "saturation", "temperature",
                "tint",
                "shadowWarmth", "highlightWarmth",
            ]
        ),
        ("scene lighting (:576-579)", ["enabled", "serialNumbers"]),
        ("light.setInScene result (:583-586)", ["lighting", "lights"]),
        ("response envelope as a dictionary", ["id", "ok", "result", "error"]),
        ("event envelope as a dictionary", ["event", "state"]),
        ("case", ["a", "B", "c", "A", "b", "C"]),
        ("digits", ["a10", "a9", "a2", "a1", "a01", "a001", "a"]),
        ("inScene and index", ["index", "inScene", "isSelected", "id", "isBuiltIn"]),
        ("symbols", ["x", "X", "Zeta", "zeta", "_", "-", "0", "9", "10", "~", "a"]),
        ("prefixes", ["", " ", "a", "aa", "ab", "a b", "a-b", "a_b", "a.b", "abc", "abC", "aB"]),
        (
            "non-ASCII",
            [
                "e", "\u{E9}", "f", "z", "\u{E4}", "\u{C4}", "\u{DF}", "ss", "\u{65E5}\u{672C}", "\u{1F600}",
                "\u{FB01}", "fi", "\u{FF21}", "\u{131}", "\u{130}", "i", "I", "\u{3A9}", "\u{3C9}",
            ]
        ),
        ("NFD key", ["e\u{301}", "f", "e", "d"]),
        ("escapes", ["\u{1}", "\t", "\n", "\"", "\\", "/", "\u{7F}", "a", "\u{2028}"]),
        ("numeric-looking", ["1", "10", "2", "01", "1.5", "-1", "+1", "1e3"]),
        ("common prefix", ["serialNumber", "serialNumbers", "serial", "Serial"]),
        ("UTF-8 versus UTF-16 order", ["\u{FFFD}", "\u{10000}", "\u{FF5E}", "\u{E000}", "\u{1F600}"]),
    ]

    private static func codePointLabel(_ code: UInt32) -> String {
        let digits = String(code, radix: 16, uppercase: true)
        return "U+" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    private static var stringCases: [(String, String)] {
        var cases: [(String, String)] = (0..<0x80).map { code -> (String, String) in
            (codePointLabel(UInt32(code)), String(Character(Unicode.Scalar(UInt8(code)))))
        }
        let others: [UInt32] = [
            0x80, 0x9F, 0xA0, 0xAD, 0xE9, 0xFF, 0x100, 0x61C, 0x200B, 0x200E, 0x2028, 0x2029, 0x2060, 0xFEFF,
            0xFFFD, 0xFFFE, 0xFFFF, 0x10000, 0x1F600, 0x10FFFF,
        ]
        for code in others {
            if let scalar = Unicode.Scalar(code) {
                cases.append((codePointLabel(code), String(Character(scalar))))
            }
        }
        cases += [
            ("NFD e + U+0301", "e\u{301}"), ("CRLF", "\r\n"), ("</script>", "</script>"), ("a/b", "a/b"),
            ("backslash slash", "\\/"), ("quote", "\""), ("empty", ""),
            ("all ASCII", String(String.UnicodeScalarView((0..<0x80).map { Unicode.Scalar(UInt8($0)) }))),
            ("flag", "\u{1F1EB}\u{1F1F7}"), ("family ZWJ", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"),
        ]
        return cases
    }

    /// `encoding.json`: named doubles in four positions, `id` of every JSON
    /// type, every envelope shape, key order, and string escaping.
    func testGenerateEncodingVectors() throws {
        let directory = try outputDirectory()

        let doubles = CharacterizationCodecDoubles.named.map { label, value -> JSON in
            .object(
                [("label", .string(label)), ("bits", .string(Support.bits(value)))]
                    + Self.numberPositions(value))
        }

        let ids = Self.idCases.map { label, id -> JSON in
            .object([
                ("label", .string(label)),
                ("id", Support.optionalValue(id)),
                ("success", Self.encoded { try ControlCodec.encode(.success(id: id)) }),
                ("failure", Self.encoded { try ControlCodec.encode(.failure(id: id, "m")) }),
            ])
        }

        let envelopes = Self.envelopeCases.map { label, produce -> JSON in
            .object([("label", .string(label)), ("emitted", Self.encoded(produce))])
        }

        let keyOrder = try Self.keySets.map { label, keys -> JSON in
            try Self.keyOrderVector(label: label, keys: keys)
        }

        let strings = try Self.stringCases.map { label, string -> JSON in
            let line = Array(try ControlCodec.encode(.success(id: nil, .object([string: .null]))))
            let asKey = try Support.between(
                line, prefix: Self.utf8(#"{"ok":true,"result":{"#), suffix: Self.utf8(":null}}\n"))
            return .object([
                ("label", .string(label)),
                ("value", Support.text(string)),
                ("as_value", Support.bytes(try Support.idToken(.string(string)))),
                ("as_key", Support.bytes(asKey)),
            ])
        }

        try write(
            .object([
                ("doubles", .array(doubles)),
                ("ids", .array(ids)),
                ("envelopes", .array(envelopes)),
                ("key_order", .array(keyOrder)),
                ("strings", .array(strings)),
            ]),
            named: "encoding.json", in: directory)
    }

    private static func encoded(_ produce: () throws -> Data) -> JSON {
        do {
            return .object([("bytes", Support.bytes(try produce()))])
        } catch {
            return .object([("threw", Support.encodingError(error))])
        }
    }

    private static func keyOrderVector(label: String, keys: [String]) throws -> JSON {
        var fields: [String: ControlValue] = [:]
        for key in keys {
            fields[key] = .null
        }
        XCTAssertEqual(fields.count, keys.count, "keys of \(label) collide")
        let line = Array(try ControlCodec.encode(.success(id: nil, .object(fields))))
        let object = try Support.between(line, prefix: utf8(#"{"ok":true,"result":"#), suffix: utf8("}\n"))
        let keyTokens = try keys.map { try Support.idToken(.string($0)) }
        let observed: [Int]? = nullObjectKeyTokens(object).map { tokens in
            tokens.map { token in keyTokens.firstIndex(of: token) ?? -1 }
        }

        let indices = Array(keys.indices)
        let candidates: [(String, [Int])] = [
            (
                "utf8_bytes",
                indices.sorted { Array(keys[$0].utf8).lexicographicallyPrecedes(Array(keys[$1].utf8)) }
            ),
            (
                "utf16_units",
                indices.sorted { Array(keys[$0].utf16).lexicographicallyPrecedes(Array(keys[$1].utf16)) }
            ),
            ("swift_string_less", indices.sorted { keys[$0] < keys[$1] }),
            (
                "nsstring_numeric_caseinsensitive_forced",
                indices.sorted {
                    keys[$0].compare(keys[$1], options: [.numeric, .caseInsensitive, .forcedOrdering])
                        == .orderedAscending
                }
            ),
        ]
        var matches: [(String, JSON)] = []
        for (name, order) in candidates {
            matches.append(
                (
                    name,
                    .object([
                        ("order", .array(order.map { JSON.int($0) })), ("matches", .bool(order == observed)),
                    ])
                ))
        }
        return .object([
            ("label", .string(label)),
            ("keys", .array(keys.map { Support.text($0) })),
            ("emitted_object", Support.bytes(object)),
            ("observed_order", observed.map { JSON.array($0.map { JSON.int($0) }) } ?? .null),
            ("candidates", .object(matches)),
        ])
    }

    /// Splits `{"k":null,…}` into the raw bytes of each key token, quotes
    /// included; nil when the bytes have any other shape.
    private static func nullObjectKeyTokens(_ bytes: [UInt8]) -> [[UInt8]]? {
        let quote = UInt8(ascii: "\"")
        let backslash = UInt8(ascii: "\\")
        let null = utf8(":null")
        guard bytes.first == UInt8(ascii: "{"), bytes.last == UInt8(ascii: "}") else { return nil }
        var tokens: [[UInt8]] = []
        var index = 1
        if bytes.count == 2 { return tokens }
        while index < bytes.count {
            guard bytes[index] == quote else { return nil }
            var end = index + 1
            while end < bytes.count, bytes[end] != quote {
                end += bytes[end] == backslash ? 2 : 1
            }
            guard end < bytes.count else { return nil }
            tokens.append(Array(bytes[index...end]))
            index = end + 1
            guard index + null.count < bytes.count, Array(bytes[index..<(index + null.count)]) == null else {
                return nil
            }
            index += null.count
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
            } else if bytes[index] == UInt8(ascii: "}"), index == bytes.count - 1 {
                return tokens
            } else {
                return nil
            }
        }
        return nil
    }

    // MARK: - Decoder and "Malformed request"

    private static func withCommand(id: String) -> [UInt8] {
        utf8(#"{"id":"# + id + #","command":"x"}"#)
    }

    private static func nested(_ depth: Int) -> [UInt8] {
        utf8(#"{"command":"x","params":"#) + [UInt8](repeating: UInt8(ascii: "["), count: depth)
            + [UInt8](repeating: UInt8(ascii: "]"), count: depth) + utf8("}")
    }

    private static func utf16(_ text: String, bigEndian: Bool, bom: Bool) -> [UInt8] {
        var bytes: [UInt8] = bom ? (bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]) : []
        for unit in text.utf16 {
            let pair = [UInt8(unit >> 8), UInt8(unit & 0xFF)]
            bytes += bigEndian ? pair : Array(pair.reversed())
        }
        return bytes
    }

    private static var decodingLines: [(String, [UInt8])] {
        var lines: [(String, [UInt8])] = [
            ("minimal", utf8(#"{"command":"state.get"}"#)),
            ("unknown keys ignored", utf8(#"{"command":"x","extra":[1,2],"Command":"y"}"#)),
            ("key order irrelevant", utf8(#"{"params":{"a":1},"command":"x","id":7}"#)),
            (
                "stringified params",
                utf8(#"{"id":1,"command":"zoom.set","params":{"value":"2.5","paused":"true"}}"#)
            ),
            ("spaces around", utf8(#"  {"command":"x"}  "#)),
            ("spaces inside", utf8(#"{ "command" : "x" }"#)),
            ("tab before, CR after", utf8("\t{\"command\":\"x\"}\r")),
            ("trailing CR (CRLF client)", utf8("{\"command\":\"x\"}\r")),
            ("leading CR", utf8("\r{\"command\":\"x\"}")),
            ("UTF-8 BOM", [0xEF, 0xBB, 0xBF] + utf8(#"{"command":"x"}"#)),
            ("UTF-16LE with BOM", utf16(#"{"command":"x"}"#, bigEndian: false, bom: true)),
            ("UTF-16BE with BOM", utf16(#"{"command":"x"}"#, bigEndian: true, bom: true)),
            ("UTF-16LE without BOM", utf16(#"{"command":"x"}"#, bigEndian: false, bom: false)),
            ("UTF-16BE without BOM", utf16(#"{"command":"x"}"#, bigEndian: true, bom: false)),
            ("duplicate command", utf8(#"{"command":"a","command":"b"}"#)),
            ("duplicate id", utf8(#"{"id":1,"id":2,"command":"x"}"#)),
            ("duplicate id, last null", utf8(#"{"id":1,"command":"x","id":null}"#)),
            ("params null", utf8(#"{"command":"x","params":null}"#)),
            ("params array", utf8(#"{"command":"x","params":[1]}"#)),
            ("params string", utf8(#"{"command":"x","params":"a"}"#)),
            ("params number", utf8(#"{"command":"x","params":1}"#)),
            ("params bool", utf8(#"{"command":"x","params":true}"#)),
            ("params duplicate keys", utf8(#"{"command":"x","params":{"a":1,"a":2}}"#)),
            ("params NFC then NFD key", utf8(#"{"command":"x","params":{"é":1,"é":2}}"#)),
            ("params NFD then NFC key", utf8(#"{"command":"x","params":{"é":1,"é":2}}"#)),
            (
                "params raw NFC then raw NFD key",
                utf8("{\"command\":\"x\",\"params\":{\"\u{E9}\":1,\"e\u{301}\":2}}")
            ),
            ("params explicit null value", utf8(#"{"command":"scene.select","params":{"index":null}}"#)),
        ]
        let ids: [String] = [
            "null", "true", "false", "0", "1", "-1", "1.0", "1.5", "-0", "-0.0", "0.0", "0e0", "-0e0", "1e0",
            "1E2",
            "1e+2", "1E+0", "1e-0", "1e-2", "0.1", "0.30000000000000004", "100e-2", "1.0e1",
            "12345678901234567890",
            "9007199254740993", "9007199254740995", "123456789012345678901234567890", "1e15", "1e16", "1e21",
            "1e22", "1e308", "1.7976931348623157e308", "1.7976931348623158e308", "1.7976931348623159e308",
            "1e309",
            "-1e309", "1e400", "5e-324", "4.9406564584124654e-324", "2.4703282292062328e-324",
            "2.4703282292062327e-324", "2e-324", "1e-400", "2.2250738585072011e-308",
            "0.1000000000000000055511151231257827021181583404541015625",
            "1.00000000000000011102230246251565404236316680908203125",
            "1.00000000000000011102230246251565404236316680908203126",
            "1" + String(repeating: "0", count: 400), "0." + String(repeating: "0", count: 400) + "1",
            #""""#, #""abc""#, #""a\"b\\c\/d""#, #""é""#, "\"\u{E9}\"", #""  ""#, #""\u0000""#,
            #""\u001f""#, #""\u007f""#, #""😀""#, #""😀""#, #""\ud800""#, #""\udc00""#,
            #""\ud800A""#, #""\ude00\ud83d""#, "\"\u{1F600}\"", #""\b\f\n\r\t""#, #""/""#,
            #""é""#, "[]", #"[1,"a",null,true,{}]"#, "[[[]]]", "{}", #"{"b":1,"a":2}"#, #"{"a":1,"a":2}"#,
        ]
        for id in ids {
            lines.append(("id " + id.prefix(60), withCommand(id: id)))
        }
        lines += [
            ("missing command: {}", utf8("{}")),
            ("missing command: id only", utf8(#"{"id":1}"#)),
            ("command wrong case", utf8(#"{"Command":"x"}"#)),
            ("command null", utf8(#"{"command":null}"#)),
            ("command number", utf8(#"{"command":1}"#)),
            ("command bool", utf8(#"{"command":true}"#)),
            ("command array", utf8(#"{"command":["x"]}"#)),
            ("command object", utf8(#"{"command":{}}"#)),
            ("id ok, command missing", utf8(#"{"id":"abc","params":{}}"#)),
            ("top-level array", utf8("[]")),
            ("top-level array of request", utf8(#"[{"command":"x"}]"#)),
            ("top-level string", utf8(#""x""#)),
            ("top-level number", utf8("1")),
            ("top-level null", utf8("null")),
            ("top-level true", utf8("true")),
            ("lone {", utf8("{")),
            ("lone }", utf8("}")),
            ("unterminated object", utf8(#"{"command":"x""#)),
            ("trailing comma", utf8(#"{"command":"x",}"#)),
            ("single quotes", utf8(#"{"command":'x'}"#)),
            ("unquoted key", utf8(#"{command:"x"}"#)),
            ("two objects with a space", utf8(#"{"command":"x"} {}"#)),
            ("two objects", utf8(#"{"command":"x"}{"command":"y"}"#)),
            ("trailing garbage", utf8(#"{"command":"x"}x"#)),
            ("trailing NUL", utf8(#"{"command":"x"}"#) + [0x00]),
            ("invalid escape \\x", utf8(#"{"command":"\x"}"#)),
            ("short \\u escape", utf8(#"{"command":"\u12"}"#)),
            ("bad hex in \\u escape", utf8(#"{"command":"\u12G4"}"#)),
            ("raw tab in string", utf8("{\"command\":\"a\tb\"}")),
            ("raw U+0001 in string", utf8("{\"command\":\"a\u{1}b\"}")),
            ("raw DEL in string", utf8("{\"command\":\"a\u{7F}b\"}")),
            ("raw U+2028 in string", utf8("{\"command\":\"a\u{2028}b\"}")),
            ("line comment", utf8(#"{"command":"x"}//c"#)),
            ("block comment", utf8(#"/*c*/{"command":"x"}"#)),
            ("id 01", withCommand(id: "01")),
            ("id -01", withCommand(id: "-01")),
            ("id .5", withCommand(id: ".5")),
            ("id 1.", withCommand(id: "1.")),
            ("id +1", withCommand(id: "+1")),
            ("id -", withCommand(id: "-")),
            ("id 1e", withCommand(id: "1e")),
            ("id 1e+", withCommand(id: "1e+")),
            ("id 1.5e3.2", withCommand(id: "1.5e3.2")),
            ("id NaN", withCommand(id: "NaN")),
            ("id Infinity", withCommand(id: "Infinity")),
            ("id -Infinity", withCommand(id: "-Infinity")),
            ("id 0x10", withCommand(id: "0x10")),
            ("id tru", withCommand(id: "tru")),
            ("id True", withCommand(id: "True")),
            ("id nul", withCommand(id: "nul")),
            ("invalid UTF-8 FF in string", utf8(#"{"command":""#) + [0xFF] + utf8(#""}"#)),
            ("overlong C0 AF in string", utf8(#"{"command":""#) + [0xC0, 0xAF] + utf8(#""}"#)),
            ("truncated C3 in string", utf8(#"{"command":""#) + [0xC3] + utf8(#""}"#)),
            ("surrogate ED A0 80 in string", utf8(#"{"command":""#) + [0xED, 0xA0, 0x80] + utf8(#""}"#)),
            ("beyond U+10FFFF in string", utf8(#"{"command":""#) + [0xF4, 0x90, 0x80, 0x80] + utf8(#""}"#)),
            ("lone continuation 80 in string", utf8(#"{"command":""#) + [0x80] + utf8(#""}"#)),
            ("invalid UTF-8 FF before object", [0xFF] + utf8(#"{"command":"x"}"#)),
            ("empty line", []),
            ("single space", utf8(" ")),
            ("single CR", utf8("\r")),
            ("single tab", utf8("\t")),
            ("single NUL", [0x00]),
            ("trailing comma in params object", utf8(#"{"command":"x","params":{"a":1,}}"#)),
            ("trailing comma in params array", utf8(#"{"command":"x","params":[1,]}"#)),
            ("trailing comma in id array", withCommand(id: "[1,]")),
            ("two trailing commas", utf8(#"{"command":"x",,}"#)),
            ("leading comma", utf8(#"{,"command":"x"}"#)),
            ("comma only object in params", utf8(#"{"command":"x","params":{,}}"#)),
            ("comma only array in params", utf8(#"{"command":"x","params":[,]}"#)),
            ("double comma in array", utf8(#"{"command":"x","params":[1,,2]}"#)),
            ("missing colon", utf8(#"{"command" "x"}"#)),
            ("id 1. then 800 zeros then 1", withCommand(id: "1." + String(repeating: "0", count: 800) + "1")),
            ("id 00", withCommand(id: "00")),
            ("id -00", withCommand(id: "-00")),
            ("id 0.0e-0", withCommand(id: "0.0e-0")),
            ("id 1E-7", withCommand(id: "1E-7")),
        ]
        for depth in [510, 511, 512, 513] {
            lines.append(("params nested \(depth) arrays deep", nested(depth)))
        }
        for depth in [510, 511] {
            let id = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
            lines.append(("id nested \(depth) arrays deep", withCommand(id: id)))
        }
        return lines
    }

    /// `decoding.json`: request lines through `ControlCodec.decode`, with the
    /// echo of a decoded `id`, or the decoding error, its
    /// `localizedDescription`, and the exact reply line the server sends for
    /// it (`"Malformed request: \(error.localizedDescription)"`, id null).
    func testGenerateDecodingVectors() throws {
        let directory = try outputDirectory()

        let vectors = Self.decodingLines.map { label, line -> JSON in
            XCTAssertFalse(line.contains(0x0A), "\(label) holds a newline the framer would split on")
            var fields: [(String, JSON)] = [("label", .string(label)), ("line", Support.bytes(line))]
            do {
                let request = try ControlCodec.decode(Data(line))
                fields += [
                    ("decoded", .bool(true)),
                    ("id", Support.optionalValue(request.id)),
                    ("command", Support.text(request.command)),
                    ("params", Support.optionalValue(request.params)),
                    ("echo", Self.encoded { try ControlCodec.encode(.success(id: request.id)) }),
                ]
            } catch {
                fields += [("decoded", .bool(false)), ("error", Support.decodingError(error))]
            }
            return .object(fields)
        }

        let environment: JSON = .object([
            ("preferred_languages", .array(Locale.preferredLanguages.map { JSON.string($0) })),
            ("current_locale", .string(Locale.current.identifier)),
            (
                "main_bundle_preferred_localizations",
                .array(Bundle.main.preferredLocalizations.map { JSON.string($0) })
            ),
        ])

        try write(
            .object([("environment", environment), ("vectors", .array(vectors))]),
            named: "decoding.json", in: directory)
    }

    // MARK: - LineFramer

    /// A run of bytes: `bytes` repeated `count` times.
    private typealias Segment = (bytes: [UInt8], count: Int)

    private static func literal(_ text: String) -> Segment {
        (utf8(text), 1)
    }

    private static func raw(_ bytes: [UInt8]) -> Segment {
        (bytes, 1)
    }

    private static func fill(_ byte: UInt8, _ count: Int) -> Segment {
        ([byte], count)
    }

    private static let limit = LineFramer.maximumLineLength

    private static var framerCases: [(String, [[Segment]])] {
        let chunk64k = [fill(0x20, 65_536)]
        return [
            ("one line", [[literal("a\n")]]),
            ("line then newline", [[literal("a")], [literal("\n")]]),
            ("lone newline", [[literal("\n")]]),
            ("three newlines", [[literal("\n\n\n")]]),
            ("blank lines between", [[literal("\na\n\nb\n\n")]]),
            ("CRLF", [[literal("a\r\nb\r\n")]]),
            ("CRLF alone", [[literal("\r\n")]]),
            ("CR then LF in next read", [[literal("\r")], [literal("\n")]]),
            ("CR only", [[literal("a\rb\r")]]),
            ("e acute split", [[raw([0x61, 0xC3])], [raw([0xA9, 0x0A])]]),
            ("emoji split in four", [[raw([0xF0])], [raw([0x9F])], [raw([0x98])], [raw([0x80, 0x0A])]]),
            ("invalid UTF-8 kept", [[raw([0xFF, 0xFE, 0x0A])]]),
            ("NUL bytes kept", [[raw([0x00, 0x00, 0x0A])]]),
            ("empty read first", [[], [literal("a\n")]]),
            ("partial then empty read", [[literal("a")], [], [literal("\n")]]),
            ("several lines and a partial", [[literal("a\nb\nc")], [literal("d\n")]]),
            ("newline inside a JSON string", [[literal("{\"a\":\"x\ny\"}\n")]]),
            (
                "thousand lines in one read",
                [[fill(0x0A, 1)] + Array(repeating: literal("a\n"), count: 1_000)]
            ),
            ("limit - 1 bytes", [[fill(0x20, limit - 1)]]),
            ("limit bytes", [[fill(0x20, limit)]]),
            ("limit + 1 bytes", [[fill(0x20, limit + 1)]]),
            (
                "limit bytes, then one more, then newline",
                [[fill(0x20, limit)], [literal("x")], [literal("\n")]]
            ),
            ("limit bytes and newline in one read", [[fill(0x20, limit), literal("\n")]]),
            ("limit + 1 bytes and newline in one read", [[fill(0x20, limit + 1), literal("\n")]]),
            ("line then limit bytes", [[literal("x\n"), fill(0x20, limit)], [literal("y")]]),
            (
                "seventeen 64 KiB reads",
                Array(repeating: chunk64k, count: 16) + [[literal("z")]]
            ),
            (
                "complete line over the limit then a short partial",
                [[fill(0x20, limit + 1), literal("\nab")]]
            ),
            (
                "limit bytes, newline, limit + 1 bytes",
                [[fill(0x20, limit), literal("\n"), fill(0x21, limit + 1)]]
            ),
            (
                "multi-byte character at the limit",
                [[fill(0x20, limit - 1), raw([0xC3])], [raw([0xA9, 0x0A])]]
            ),
        ]
    }

    private static func segments(_ bytes: [UInt8]) -> JSON {
        var out: [JSON] = []
        var literalBytes: [UInt8] = []
        var index = 0
        func flush() {
            if !literalBytes.isEmpty {
                out.append(.object([("hex", .string(Support.hex(literalBytes))), ("repeat", .int(1))]))
                literalBytes = []
            }
        }
        while index < bytes.count {
            var end = index
            while end < bytes.count, bytes[end] == bytes[index] { end += 1 }
            if end - index >= 16 {
                flush()
                out.append(
                    .object([("hex", .string(Support.hex([bytes[index]]))), ("repeat", .int(end - index))]))
            } else {
                literalBytes += bytes[index..<end]
            }
            index = end
        }
        flush()
        return .array(out)
    }

    /// `framer.json`: reads fed to one `LineFramer`, and after each read the
    /// lines it returned and `isOverflowing`. Bytes are written as segments,
    /// `hex` repeated `repeat` times.
    func testGenerateFramerVectors() throws {
        let directory = try outputDirectory()

        let cases = Self.framerCases.map { label, reads -> JSON in
            var framer = LineFramer()
            let steps = reads.map { read -> JSON in
                var chunk: [UInt8] = []
                for segment in read {
                    for _ in 0..<segment.count where segment.bytes.count != 1 { chunk += segment.bytes }
                    if segment.bytes.count == 1 {
                        chunk += repeatElement(segment.bytes[0], count: segment.count)
                    }
                }
                let lines = framer.append(Data(chunk))
                return .object([
                    ("read", Self.segments(chunk)),
                    ("read_length", .int(chunk.count)),
                    (
                        "lines",
                        .array(
                            lines.map { line -> JSON in
                                .object([
                                    ("length", .int(line.count)), ("segments", Self.segments(Array(line))),
                                ])
                            })
                    ),
                    ("is_overflowing", .bool(framer.isOverflowing)),
                ])
            }
            return .object([("label", .string(label)), ("steps", .array(steps))])
        }

        try write(
            .object([
                ("maximum_line_length", .int(LineFramer.maximumLineLength)),
                ("cases", .array(cases)),
            ]),
            named: "framer.json", in: directory)
    }
}
