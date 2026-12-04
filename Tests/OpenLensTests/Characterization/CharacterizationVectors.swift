import CoreGraphics
import CryptoKit
import Foundation
import XCTest

/// Writes the inputs and the real outputs of the app's pure functions as JSON,
/// so that the Rust port can replay them (CamCam issue #6, K2).
///
/// Skipped unless the environment names an output folder: pass
/// `TEST_RUNNER_CAMCAM_K2_VECTORS_DIR=<folder>` to `xcodebuild test`, which
/// hands it to this process as `CAMCAM_K2_VECTORS_DIR`. The normal suite
/// therefore writes nothing.
///
/// Nothing written depends on the time, the machine's paths or a random seed,
/// so two runs on the same commit give byte-identical files.
@MainActor
final class CharacterizationVectorsTests: XCTestCase {
    static let environmentKey = "CAMCAM_K2_VECTORS_DIR"
    static let referenceCommit = "7679183f8322955e546339a03a7a5fa9b5398924"
    static let generator: [CharacterizationVectors.JSON] = [
        .string("Tests/OpenLensTests/Characterization/CharacterizationVectors.swift"),
        .string("Tests/OpenLensTests/Characterization/CharacterizationVectorsDomains.swift"),
    ]
    static let notCovered = [
        "The capture format score: nested inside CaptureEngine.bestFormat(for:maxPixelCount:) and taking"
            + " AVCaptureDevice.Format, which has no public initialiser. See capture-format.json.",
        "AndroidStream's 4-byte length fold, its 1...8 << 20 bound and the NAL type switch: inline in the"
            + " connection and decoder code, not pure functions. See nal-units.json.",
        "PersonSegmenter.blendRow with a stability below 0, above 1 or NaN: traps by reading, not executed.",
        "Every Codable format (scenes, lamps, MatteSettings, ImageAdjustments) and the control protocol codec:"
            + " other issues.",
    ]
    static let regenerate =
        "xcodegen generate && TEST_RUNNER_CAMCAM_K2_VECTORS_DIR=<out-dir> xcodebuild test"
        + " -project OpenLens.xcodeproj -scheme OpenLens -destination 'platform=macOS'"
        + " -derivedDataPath <derived-data> CODE_SIGNING_ALLOWED=NO"
        + " -only-testing:OpenLensTests/CharacterizationVectorsTests"

    func testWriteVectors() throws {
        guard let path = ProcessInfo.processInfo.environment[Self.environmentKey], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_\(Self.environmentKey) to write the vectors.")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let source = try CharacterizationVectors.Source.current()
        var written: [(name: String, data: Data)] = []
        for file in CharacterizationVectors.Domains.all() {
            let document = CharacterizationVectors.JSON.object([
                ("format", .string(CharacterizationVectors.JSON.formatName)),
                ("file", .string(file.name)),
                ("swift_commit", .string(source.commit)),
                ("swift_tree_clean", .bool(source.isClean)),
                ("reference_commit", .string(Self.referenceCommit)),
                ("generator", .array(Self.generator)),
                ("notes", .array(file.notes.map(CharacterizationVectors.JSON.string))),
                ("constants", .object(file.constants)),
                ("functions", .array(file.functions)),
            ])
            let data = Data(document.rendered().utf8)
            try data.write(to: folder.appendingPathComponent(file.name), options: .atomic)
            written.append((file.name, data))
        }

        let manifest = Self.manifest(source: source, files: written)
        try Data(manifest.rendered().utf8)
            .write(to: folder.appendingPathComponent("MANIFEST.json"), options: .atomic)
        XCTAssertFalse(written.isEmpty)
    }

    private static func manifest(source: CharacterizationVectors.Source, files: [(name: String, data: Data)])
        -> CharacterizationVectors.JSON
    {
        let info = Bundle(for: CharacterizationVectorsTests.self).infoDictionary ?? [:]
        func infoString(_ key: String) -> CharacterizationVectors.JSON {
            (info[key] as? String).map(CharacterizationVectors.JSON.string) ?? .null
        }
        #if arch(arm64)
            let architecture = "arm64"
        #elseif arch(x86_64)
            let architecture = "x86_64"
        #else
            let architecture = "unknown"
        #endif
        let entries = files.sorted { $0.name < $1.name }.map { file in
            CharacterizationVectors.JSON.object([
                ("name", .string(file.name)),
                ("bytes", .int(file.data.count)),
                (
                    "sha256",
                    .string(
                        SHA256.hash(data: file.data).map {
                            CharacterizationVectors.JSON.hex(UInt64($0), digits: 2)
                        }.joined())
                ),
            ])
        }
        return .object([
            ("format", .string(CharacterizationVectors.JSON.formatName)),
            ("issue", .string("clement-software/camcam#6 (K2)")),
            ("swift_repository", .string("OpenCamraHub")),
            ("swift_branch", .string(source.branch)),
            ("swift_commit", .string(source.commit)),
            ("swift_tree_clean", .bool(source.isClean)),
            ("reference_commit", .string(referenceCommit)),
            ("generator", .array(generator)),
            ("test", .string("OpenLensTests/CharacterizationVectorsTests/testWriteVectors")),
            ("regenerate", .string(regenerate)),
            ("macos", .string(Self.macOSVersion())),
            ("architecture", .string(architecture)),
            ("xcode", infoString("DTXcode")),
            ("xcode_build", infoString("DTXcodeBuild")),
            ("sdk", infoString("DTSDKName")),
            (
                "encoding",
                .array(CharacterizationVectors.JSON.encodingNotes.map(CharacterizationVectors.JSON.string))
            ),
            ("not_covered", .array(notCovered.map(CharacterizationVectors.JSON.string))),
            ("files", .array(entries)),
        ])
    }

    /// `26.6.2 (25G83)`. Not `operatingSystemVersionString`, which is
    /// localised ("Build" reads "assemblage" in French).
    private static func macOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var build = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &build, &size, nil, 0)
        return
            "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(String(cString: build)))"
    }
}

/// Namespace for the generator's helpers, so that they cannot collide with
/// another test file's in the shared test module.
enum CharacterizationVectors {}

extension CharacterizationVectors {
    /// The commit the vectors were generated from, read from the working tree
    /// this file sits in. Only the hash is written, never the path.
    struct Source {
        let commit: String
        let branch: String
        /// False when `Sources`, `Tests` or `project.yml` differ from the commit,
        /// in which case the commit does not describe the code that ran.
        let isClean: Bool

        static func current(filePath: String = #filePath) throws -> Source {
            var root = URL(fileURLWithPath: filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let status = try git(
                ["status", "--porcelain", "--", "Sources", "Tests", "project.yml"], in: root)
            return Source(
                commit: try git(["rev-parse", "HEAD"], in: root),
                branch: try git(["rev-parse", "--abbrev-ref", "HEAD"], in: root),
                isClean: status.isEmpty
            )
        }

        private static func git(_ arguments: [String], in root: URL) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root.path] + arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(
                    .executableLoad, userInfo: [NSLocalizedDescriptionKey: "git \(arguments) failed"])
            }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// One output file: a domain's constants and its function vectors.
    struct File {
        let name: String
        var notes: [String] = []
        var constants: [(String, CharacterizationVectors.JSON)] = []
        var functions: [CharacterizationVectors.JSON] = []
    }

    /// A JSON value written in a fixed order, so the files are byte-stable.
    ///
    /// Foundation's encoders are not used: their number formatting is not
    /// specified, and every float has to reach Rust bit for bit.
    enum JSON {
        case null
        case bool(Bool)
        case int(Int)
        case string(String)
        case array([CharacterizationVectors.JSON])
        case object([(String, CharacterizationVectors.JSON)])

        static let formatName = "camcam-vectors/1"
        static let lineWidth = 120

        static let encodingNotes = [
            "A binary64 value is {\"f64\": 16 lowercase hex digits of its IEEE-754 bit pattern, \"dec\": Swift's"
                + " description}. The bit pattern is authoritative; dec is for reading only.",
            "A binary32 value (Swift Float) is {\"f32\": 8 hex digits, \"dec\": ...} in the same way.",
            "CGFloat is binary64 on this platform. CGPoint is {x, y}, CGSize {w, h}, CGRect {x, y, w, h} with the raw,"
                + " unstandardized origin and size.",
            "Bytes are a lowercase hex string. Strings are JSON with every non-ASCII UTF-16 unit escaped as \\uXXXX.",
            "Each case is {\"in\": the arguments, \"out\": what the Swift code returned}. Objects keep the order"
                + " written; nothing is sorted except where stated.",
        ]

        static func f64(_ value: Double) -> CharacterizationVectors.JSON {
            .object([
                ("f64", .string(hex(value.bitPattern, digits: 16))), ("dec", .string(value.description)),
            ])
        }

        static func f32(_ value: Float) -> CharacterizationVectors.JSON {
            .object([
                ("f32", .string(hex(UInt64(value.bitPattern), digits: 8))),
                ("dec", .string(value.description)),
            ])
        }

        static func cg(_ value: CGFloat) -> CharacterizationVectors.JSON {
            f64(Double(value))
        }

        static func point(_ point: CGPoint) -> CharacterizationVectors.JSON {
            .object([("x", cg(point.x)), ("y", cg(point.y))])
        }

        static func size(_ size: CGSize) -> CharacterizationVectors.JSON {
            .object([("w", cg(size.width)), ("h", cg(size.height))])
        }

        static func rect(_ rect: CGRect) -> CharacterizationVectors.JSON {
            .object([
                ("x", cg(rect.origin.x)), ("y", cg(rect.origin.y)),
                ("w", cg(rect.size.width)), ("h", cg(rect.size.height)),
            ])
        }

        static func bytes<S: Sequence>(_ bytes: S) -> CharacterizationVectors.JSON where S.Element == UInt8 {
            let digits = Array("0123456789abcdef".unicodeScalars)
            var text = String.UnicodeScalarView()
            for byte in bytes {
                text.append(digits[Int(byte >> 4)])
                text.append(digits[Int(byte & 0x0F)])
            }
            return .string(String(text))
        }

        static func vector(
            _ input: [(String, CharacterizationVectors.JSON)], _ output: CharacterizationVectors.JSON
        ) -> CharacterizationVectors.JSON {
            .object([("in", .object(input)), ("out", output)])
        }

        static func function(_ name: String, source: String, cases: [CharacterizationVectors.JSON])
            -> CharacterizationVectors.JSON
        {
            .object([("function", .string(name)), ("source", .string(source)), ("cases", .array(cases))])
        }

        static func hex(_ value: UInt64, digits: Int) -> String {
            let text = String(value, radix: 16)
            return String(repeating: "0", count: max(0, digits - text.count)) + text
        }

        // MARK: - Rendering

        func rendered() -> String {
            var text = ""
            write(into: &text, indent: 0, lead: 0, depth: 0)
            return text + "\n"
        }

        /// A case, at depth 4 (file, functions, function, cases), and everything
        /// inside it stays on one line, so that each vector is one line of the
        /// file. Above that, a container that does not fit in `lineWidth` is
        /// split one member per line.
        private func write(into text: inout String, indent: Int, lead: Int, depth: Int) {
            let flat = compact()
            let split = depth < 4 && indent + lead + flat.utf8.count > Self.lineWidth
            switch self {
            case .array(let items) where split && items.contains(where: \.isContainer):
                text += "[\n"
                for (index, item) in items.enumerated() {
                    text += String(repeating: " ", count: indent + 2)
                    item.write(into: &text, indent: indent + 2, lead: 0, depth: depth + 1)
                    text += index == items.count - 1 ? "\n" : ",\n"
                }
                text += String(repeating: " ", count: indent) + "]"
            case .object(let members) where split && members.contains(where: { $0.1.isContainer }):
                text += "{\n"
                for (index, member) in members.enumerated() {
                    let label = Self.quoted(member.0) + ": "
                    text += String(repeating: " ", count: indent + 2) + label
                    member.1.write(into: &text, indent: indent + 2, lead: label.utf8.count, depth: depth + 1)
                    text += index == members.count - 1 ? "\n" : ",\n"
                }
                text += String(repeating: " ", count: indent) + "}"
            default:
                text += flat
            }
        }

        private var isContainer: Bool {
            switch self {
            case .array, .object: return true
            default: return false
            }
        }

        private func compact() -> String {
            switch self {
            case .null: return "null"
            case .bool(let value): return value ? "true" : "false"
            case .int(let value): return String(value)
            case .string(let value): return Self.quoted(value)
            case .array(let items): return "[" + items.map { $0.compact() }.joined(separator: ",") + "]"
            case .object(let members):
                return "{" + members.map { Self.quoted($0.0) + ":" + $0.1.compact() }.joined(separator: ",")
                    + "}"
            }
        }

        private static func quoted(_ string: String) -> String {
            var text = "\""
            for unit in string.utf16 {
                switch unit {
                case 0x22: text += "\\\""
                case 0x5C: text += "\\\\"
                case 0x0A: text += "\\n"
                case 0x0D: text += "\\r"
                case 0x09: text += "\\t"
                case 0x20..<0x7F: text.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
                default: text += "\\u" + hex(UInt64(unit), digits: 4)
                }
            }
            return text + "\""
        }
    }
}
