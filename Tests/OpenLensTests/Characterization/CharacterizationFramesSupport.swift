import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import Metal

/// Helpers of the K6 frame generator (clement-software/camcam#9): a JSON
/// writer with a fixed member order, the synthetic inputs, plane read-back,
/// hashing and gzip.
///
/// Every input is computed from integers only, so that the formula written
/// next to it in `frames.json` rebuilds the same bytes in any language.
enum CharacterizationFrames {}

// MARK: - JSON

extension CharacterizationFrames {
    /// JSON with members in the order written, numbers as integers or as
    /// IEEE 754 bit patterns, and every non-ASCII UTF-16 unit escaped.
    indirect enum JSON {
        case null
        case bool(Bool)
        case int(Int)
        case string(String)
        case array([JSON])
        case object([(String, JSON)])

        static func f64(_ value: Double) -> JSON {
            .object([("f64", .string(hex(value.bitPattern, digits: 16))), ("dec", .string("\(value)"))])
        }

        static func f32(_ value: Float) -> JSON {
            .object([
                ("f32", .string(hex(UInt64(value.bitPattern), digits: 8))), ("dec", .string("\(value)")),
            ])
        }

        static func rect(_ rect: CGRect) -> JSON {
            .object([
                ("x", .f64(rect.origin.x)), ("y", .f64(rect.origin.y)),
                ("w", .f64(rect.size.width)), ("h", .f64(rect.size.height)),
            ])
        }

        static func size(_ size: CGSize) -> JSON {
            .object([("w", .f64(size.width)), ("h", .f64(size.height))])
        }

        static func point(_ point: CGPoint) -> JSON {
            .object([("x", .f64(point.x)), ("y", .f64(point.y))])
        }

        static func strings(_ values: [String]) -> JSON {
            .array(values.map(JSON.string))
        }

        static func ints(_ values: [Int]) -> JSON {
            .array(values.map(JSON.int))
        }

        /// Two-space indentation; a value whose one-line form fits in 100
        /// columns stays on one line.
        func serialized() -> Data {
            var out = ""
            write(into: &out, indent: 0)
            out += "\n"
            return Data(out.utf8)
        }

        private func compact() -> String {
            switch self {
            case .null: return "null"
            case .bool(let value): return value ? "true" : "false"
            case .int(let value): return String(value)
            case .string(let value): return JSON.quoted(value)
            case .array(let values):
                return "[" + values.map { $0.compact() }.joined(separator: ", ") + "]"
            case .object(let members):
                return "{"
                    + members.map { JSON.quoted($0.0) + ": " + $0.1.compact() }.joined(separator: ", ")
                    + "}"
            }
        }

        private func write(into out: inout String, indent: Int) {
            let oneLine = compact()
            if indent + oneLine.count <= 100 {
                out += oneLine
                return
            }
            let pad = String(repeating: " ", count: indent + 2)
            switch self {
            case .array(let values):
                out += "[\n"
                for (index, value) in values.enumerated() {
                    out += pad
                    value.write(into: &out, indent: indent + 2)
                    out += index == values.count - 1 ? "\n" : ",\n"
                }
                out += String(repeating: " ", count: indent) + "]"
            case .object(let members):
                out += "{\n"
                for (index, member) in members.enumerated() {
                    out += pad + JSON.quoted(member.0) + ": "
                    member.1.write(into: &out, indent: indent + 2)
                    out += index == members.count - 1 ? "\n" : ",\n"
                }
                out += String(repeating: " ", count: indent) + "}"
            default:
                out += oneLine
            }
        }

        static func quoted(_ text: String) -> String {
            var out = "\""
            for unit in text.utf16 {
                switch unit {
                case 0x22: out += "\\\""
                case 0x5C: out += "\\\\"
                case 0x0A: out += "\\n"
                case 0x0D: out += "\\r"
                case 0x09: out += "\\t"
                case 0x20...0x7E: out += String(UnicodeScalar(UInt8(unit)))
                default: out += "\\u" + hex(UInt64(unit), digits: 4)
                }
            }
            return out + "\""
        }
    }

    static func hex(_ value: UInt64, digits: Int) -> String {
        let text = String(value, radix: 16)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { hex(UInt64($0), digits: 2) }.joined()
    }
}

// MARK: - Planes

extension CharacterizationFrames {
    /// One plane, rows packed with no padding.
    struct Plane {
        let name: String
        let width: Int
        let height: Int
        let bytesPerPixel: Int
        var bytes: Data
    }

    /// The planes of a pixel buffer, copied row by row without the padding
    /// CoreVideo may add, with the row stride CoreVideo reported.
    static func readPlanes(_ buffer: CVPixelBuffer) -> [(plane: Plane, bytesPerRow: Int)] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let layout = planeLayout(format)
        var planes: [(plane: Plane, bytesPerRow: Int)] = []
        for (index, entry) in layout.enumerated() {
            let isPlanar = CVPixelBufferIsPlanar(buffer)
            let width = isPlanar ? CVPixelBufferGetWidthOfPlane(buffer, index) : CVPixelBufferGetWidth(buffer)
            let height =
                isPlanar ? CVPixelBufferGetHeightOfPlane(buffer, index) : CVPixelBufferGetHeight(buffer)
            let stride =
                isPlanar
                ? CVPixelBufferGetBytesPerRowOfPlane(buffer, index) : CVPixelBufferGetBytesPerRow(buffer)
            let base =
                isPlanar
                ? CVPixelBufferGetBaseAddressOfPlane(buffer, index) : CVPixelBufferGetBaseAddress(buffer)
            let rowBytes = width * entry.bytesPerPixel
            var data = Data(count: rowBytes * height)
            if let base {
                data.withUnsafeMutableBytes { target in
                    for row in 0..<height {
                        memcpy(target.baseAddress! + row * rowBytes, base + row * stride, rowBytes)
                    }
                }
            }
            let plane = Plane(
                name: entry.name, width: width, height: height, bytesPerPixel: entry.bytesPerPixel,
                bytes: data
            )
            planes.append((plane, stride))
        }
        return planes
    }

    static func planeLayout(_ format: OSType) -> [(name: String, bytesPerPixel: Int)] {
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            return [("Y", 1), ("CbCr", 2)]
        case kCVPixelFormatType_32BGRA: return [("BGRA", 4)]
        case kCVPixelFormatType_OneComponent8: return [("L", 1)]
        default: return []
        }
    }

    static func fourCC(_ format: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((format >> UInt32($0)) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        return "0x" + hex(UInt64(format), digits: 8)
    }

    /// A buffer the renderer can wrap as a texture, filled with `planes`.
    static func makePixelBuffer(format: OSType, width: Int, height: Int, planes: [Plane]) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        guard
            CVPixelBufferCreate(
                kCFAllocatorDefault, width, height, format, attributes as CFDictionary, &buffer)
                == kCVReturnSuccess, let buffer
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let isPlanar = CVPixelBufferIsPlanar(buffer)
        for (index, plane) in planes.enumerated() {
            let stride =
                isPlanar
                ? CVPixelBufferGetBytesPerRowOfPlane(buffer, index) : CVPixelBufferGetBytesPerRow(buffer)
            guard
                let base = isPlanar
                    ? CVPixelBufferGetBaseAddressOfPlane(buffer, index) : CVPixelBufferGetBaseAddress(buffer)
            else { return nil }
            let rowBytes = plane.width * plane.bytesPerPixel
            plane.bytes.withUnsafeBytes { source in
                for row in 0..<plane.height {
                    memcpy(base + row * stride, source.baseAddress! + row * rowBytes, rowBytes)
                }
            }
        }
        return buffer
    }

    /// An `rgba8Unorm`, shared, shader-read texture: what `OverlayLoader`
    /// uploads after decoding an image.
    static func makeTexture(device: MTLDevice, plane: Plane) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: plane.width, height: plane.height, mipmapped: false
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        plane.bytes.withUnsafeBytes { bytes in
            texture.replace(
                region: MTLRegionMake2D(0, 0, plane.width, plane.height),
                mipmapLevel: 0,
                withBytes: bytes.baseAddress!,
                bytesPerRow: plane.width * 4
            )
        }
        return texture
    }

    /// Largest absolute difference per component between two NV12 renders.
    static func difference(_ first: [Plane], _ second: [Plane]) -> JSON {
        var maxima = [0, 0, 0]
        var differing = 0
        for (index, pair) in zip(first, second).enumerated() where pair.0.bytes != pair.1.bytes {
            pair.0.bytes.withUnsafeBytes { left in
                pair.1.bytes.withUnsafeBytes { right in
                    let a = left.bindMemory(to: UInt8.self)
                    let b = right.bindMemory(to: UInt8.self)
                    for offset in 0..<min(a.count, b.count) where a[offset] != b[offset] {
                        differing += 1
                        let delta = abs(Int(a[offset]) - Int(b[offset]))
                        let component = index == 0 ? 0 : 1 + offset % 2
                        maxima[component] = max(maxima[component], delta)
                    }
                }
            }
        }
        return .object([
            ("identical", .bool(differing == 0)),
            ("differing_bytes", .int(differing)),
            (
                "max_abs_diff",
                .object([("Y", .int(maxima[0])), ("Cb", .int(maxima[1])), ("Cr", .int(maxima[2]))])
            ),
        ])
    }
}

// MARK: - Files

extension CharacterizationFrames {
    struct StoredFile {
        let name: String
        let data: Data
    }

    /// Writes `plane` to `folder/name.gz` with `/usr/bin/gzip -n -9`, which
    /// stores neither the file name nor a time, and returns the description
    /// of both the raw bytes and the compressed file.
    static func storeGzip(_ plane: Plane, name: String, in folder: URL) throws -> (JSON, StoredFile) {
        let raw = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: raw.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try plane.bytes.write(to: raw)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-n", "-9", "-f", raw.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "gzip", code: Int(process.terminationStatus))
        }
        let gzipName = name + ".gz"
        let compressed = try Data(contentsOf: folder.appendingPathComponent(gzipName))
        let json = JSON.object([
            ("name", .string(plane.name)),
            ("width", .int(plane.width)),
            ("height", .int(plane.height)),
            ("bytes_per_pixel", .int(plane.bytesPerPixel)),
            ("bytes", .int(plane.bytes.count)),
            ("sha256", .string(sha256(plane.bytes))),
            ("file", .string(gzipName)),
            ("file_bytes", .int(compressed.count)),
            ("file_sha256", .string(sha256(compressed))),
        ])
        return (json, StoredFile(name: gzipName, data: compressed))
    }

    static func run(_ executable: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sysctlString(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return "" }
        return String(decoding: value.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// `26.6.2 (25G83)`: not localised, unlike `operatingSystemVersionString`.
    static func macOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            + " (\(sysctlString("kern.osversion")))"
    }
}

// MARK: - Synthetic inputs

extension CharacterizationFrames {
    /// The eight 100 % colour bars, left to right, as 0/1 RGB.
    static let barColours: [(name: String, rgb: (Int, Int, Int))] = [
        ("white", (1, 1, 1)), ("yellow", (1, 1, 0)), ("cyan", (0, 1, 1)), ("green", (0, 1, 0)),
        ("magenta", (1, 0, 1)), ("red", (1, 0, 0)), ("blue", (0, 0, 1)), ("black", (0, 0, 0)),
    ]

    /// Code values of one range: luma black, white and mid grey, and the
    /// chroma span of the sweep.
    struct Levels {
        let lumaLow: Int
        let lumaHigh: Int
        let lumaMid: Int
        let chromaLow: Int
        let chromaHigh: Int
        let chromaSpan: Double

        static let video = Levels(
            lumaLow: 16, lumaHigh: 235, lumaMid: 126, chromaLow: 16, chromaHigh: 240, chromaSpan: 224
        )
        static let full = Levels(
            lumaLow: 0, lumaHigh: 255, lumaMid: 128, chromaLow: 0, chromaHigh: 255, chromaSpan: 255
        )

        /// BT.601 codes of each bar, rounded half away from zero and clamped
        /// to 0...255. The table, not this formula, is what `frames.json`
        /// gives as the definition.
        var barCodes: [(y: Int, cb: Int, cr: Int)] {
            barColours.map { bar in
                let (r, g, b) = (Double(bar.rgb.0), Double(bar.rgb.1), Double(bar.rgb.2))
                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                func clamp(_ value: Double) -> Int { min(max(Int(value.rounded()), 0), 255) }
                return (
                    clamp(Double(lumaLow) + Double(lumaHigh - lumaLow) * luma),
                    clamp(128 + chromaSpan * (b - luma) / 1.772),
                    clamp(128 + chromaSpan * (r - luma) / 1.402)
                )
            }
        }
    }

    /// Bands of the test card: colour bars above `b1`, a grey ramp down to
    /// `b2`, then a checkerboard on the left half and a colour sweep on the
    /// right half.
    static func bands(height: Int) -> (b1: Int, b2: Int) {
        (2 * (height / 6), 2 * (height / 3))
    }

    static let testCardFormulaCommon = [
        "All arithmetic is on non-negative integers; / is integer division (truncation). W and H are the "
            + "source width and height, both multiples of 4 here. b1 = 2*(H/6), b2 = 2*(H/3).",
        "Rows y < b1: colour bars. Bar index i = (8*x)/W for luma (or BGRA) column x; a chroma sample at "
            + "column cx uses i = (8*(2*cx))/W. Order: white, yellow, cyan, green, magenta, red, blue, black.",
        "Rows b1 <= y < b2: grey ramp across the width.",
        "Rows y >= b2, x < W/2: checkerboard of 16x16 pixels, ((x/16)+(y/16)) % 2 == 0 is the light square.",
        "Rows y >= b2, x >= W/2: colour sweep, horizontal on one axis and vertical on the other.",
        "A chroma sample at (cx, cy) belongs to the band of luma row 2*cy and luma column 2*cx.",
    ]

    /// The test card in a 4:2:0 biplanar layout, written directly in codes.
    static func testCardBiplanar(width: Int, height: Int, levels: Levels) -> [Plane] {
        let (b1, b2) = bands(height: height)
        let bars = levels.barCodes
        var luma = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let value: Int
                if y < b1 {
                    value = bars[(8 * x) / width].y
                } else if y < b2 {
                    value = levels.lumaLow + ((levels.lumaHigh - levels.lumaLow) * x) / (width - 1)
                } else if x < width / 2 {
                    value = ((x / 16) + (y / 16)) % 2 == 0 ? levels.lumaHigh : levels.lumaLow
                } else {
                    value = levels.lumaMid
                }
                luma[y * width + x] = UInt8(value)
            }
        }
        let chromaWidth = width / 2
        let chromaHeight = height / 2
        var chroma = [UInt8](repeating: 128, count: chromaWidth * chromaHeight * 2)
        let span = levels.chromaHigh - levels.chromaLow
        for cy in 0..<chromaHeight {
            for cx in 0..<chromaWidth {
                let (x, y) = (2 * cx, 2 * cy)
                var (cb, cr) = (128, 128)
                if y < b1 {
                    let bar = bars[(8 * x) / width]
                    (cb, cr) = (bar.cb, bar.cr)
                } else if y >= b2 && x >= width / 2 {
                    let u = cx - width / 4
                    let v = cy - b2 / 2
                    cb = levels.chromaLow + (span * u) / (chromaWidth - width / 4 - 1)
                    cr = levels.chromaLow + (span * v) / (chromaHeight - b2 / 2 - 1)
                }
                chroma[(cy * chromaWidth + cx) * 2] = UInt8(cb)
                chroma[(cy * chromaWidth + cx) * 2 + 1] = UInt8(cr)
            }
        }
        return [
            Plane(name: "Y", width: width, height: height, bytesPerPixel: 1, bytes: Data(luma)),
            Plane(
                name: "CbCr", width: chromaWidth, height: chromaHeight, bytesPerPixel: 2, bytes: Data(chroma)),
        ]
    }

    static func testCardBiplanarFormula(levels: Levels) -> [String] {
        let lo = levels.lumaLow
        let hi = levels.lumaHigh
        let clo = levels.chromaLow
        let chi = levels.chromaHigh
        return testCardFormulaCommon + [
            "Plane Y (W x H, 1 byte): bars use the table's y; ramp Y = \(lo) + ((\(hi - lo))*x)/(W-1); "
                + "checker light \(hi), dark \(lo); sweep Y = \(levels.lumaMid).",
            "Plane CbCr (W/2 x H/2, bytes Cb then Cr): bars use the table's cb, cr; ramp and checker 128, 128; "
                + "sweep with u = cx - W/4 and v = cy - b2/2: Cb = \(clo) + ((\(chi - clo))*u)/(W/2 - W/4 - 1), "
                + "Cr = \(clo) + ((\(chi - clo))*v)/(H/2 - b2/2 - 1).",
        ]
    }

    /// The same card in 32BGRA, written in RGB.
    static func testCardBGRA(width: Int, height: Int) -> Plane {
        let (b1, b2) = bands(height: height)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var (r, g, b) = (0, 0, 0)
                if y < b1 {
                    let bar = barColours[(8 * x) / width].rgb
                    (r, g, b) = (255 * bar.0, 255 * bar.1, 255 * bar.2)
                } else if y < b2 {
                    let grey = (255 * x) / (width - 1)
                    (r, g, b) = (grey, grey, grey)
                } else if x < width / 2 {
                    let grey = ((x / 16) + (y / 16)) % 2 == 0 ? 255 : 0
                    (r, g, b) = (grey, grey, grey)
                } else {
                    r = (255 * (x - width / 2)) / (width - width / 2 - 1)
                    g = 64
                    b = (255 * (y - b2)) / (height - b2 - 1)
                }
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8(b)
                bytes[offset + 1] = UInt8(g)
                bytes[offset + 2] = UInt8(r)
            }
        }
        return Plane(name: "BGRA", width: width, height: height, bytesPerPixel: 4, bytes: Data(bytes))
    }

    static let testCardBGRAFormula =
        testCardFormulaCommon + [
            "Plane BGRA (W x H, 4 bytes in memory order B, G, R, A; A = 255 everywhere): bars are 255 * the "
                + "bar's 0/1 RGB; ramp R = G = B = (255*x)/(W-1); checker light 255, dark 0; sweep "
                + "R = (255*(x - W/2))/(W - W/2 - 1), G = 64, B = (255*(y - b2))/(H - b2 - 1)."
        ]

    /// A premultiplied RGBA overlay with an opaque white frame, an alpha ramp
    /// in the top half and opaque and transparent squares in the bottom half.
    static func overlayImage(width: Int, height: Int) -> Plane {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var r = (255 * x) / (width - 1)
                var g = (255 * y) / (height - 1)
                var b = 255 - r
                let alpha: Int
                if x < 4 || x >= width - 4 || y < 4 || y >= height - 4 {
                    (r, g, b) = (255, 255, 255)
                    alpha = 255
                } else if y < height / 2 {
                    alpha = (255 * x) / (width - 1)
                } else {
                    alpha = ((x / 30) + (y / 30)) % 2 == 0 ? 255 : 0
                }
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8((r * alpha + 127) / 255)
                bytes[offset + 1] = UInt8((g * alpha + 127) / 255)
                bytes[offset + 2] = UInt8((b * alpha + 127) / 255)
                bytes[offset + 3] = UInt8(alpha)
            }
        }
        return Plane(name: "RGBA", width: width, height: height, bytesPerPixel: 4, bytes: Data(bytes))
    }

    static let overlayFormula = [
        "Plane RGBA (w x h, 4 bytes in memory order R, G, B, A), premultiplied. Integer arithmetic, / truncates.",
        "Straight colour r = (255*x)/(w-1), g = (255*y)/(h-1), b = 255 - r.",
        "Frame: x < 4 or x >= w-4 or y < 4 or y >= h-4 -> straight colour (255, 255, 255), a = 255.",
        "Else y < h/2 -> a = (255*x)/(w-1). Else a = 255 if ((x/30)+(y/30)) % 2 == 0, otherwise 0.",
        "Stored channel = (c*a + 127)/255 for c in r, g, b; stored alpha = a.",
    ]

    /// A soft "person" for the mask: a round head over a widening body.
    static func softMask(width: Int, height: Int) -> Plane {
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let dx = x - 128
                let dy = y - 64
                let head = min(max(((1600 - (dx * dx + dy * dy)) * 255) / 640, 0), 255)
                var body = 0
                if y >= 100 {
                    let half = 50 + (y - 100) / 2
                    body = min(max((half - abs(x - 128)) * 32, 0), 255)
                }
                bytes[y * width + x] = UInt8(max(head, body))
            }
        }
        return Plane(name: "L", width: width, height: height, bytesPerPixel: 1, bytes: Data(bytes))
    }

    static let softMaskFormula = [
        "Plane L (w x h, 1 byte, kCVPixelFormatType_OneComponent8), 255 = person. Integer arithmetic; / "
            + "truncates towards zero; clamp(v) = min(max(v, 0), 255) is applied after the division.",
        "head = clamp(((1600 - ((x-128)^2 + (y-64)^2)) * 255) / 640).",
        "body = 0 for y < 100, else clamp(((50 + (y-100)/2) - |x-128|) * 32).",
        "value = max(head, body).",
    ]

    static func filledMask(width: Int, height: Int, value: UInt8) -> Plane {
        Plane(
            name: "L", width: width, height: height, bytesPerPixel: 1,
            bytes: Data(repeating: value, count: width * height)
        )
    }

    /// An opaque RGBA picture for the background: two ramps under a
    /// checkerboard of 40-pixel squares.
    static func backgroundImage(width: Int, height: Int) -> Plane {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8((255 * x) / (width - 1))
                bytes[offset + 1] = UInt8((255 * y) / (height - 1))
                bytes[offset + 2] = ((x / 40) + (y / 40)) % 2 == 0 ? 224 : 32
            }
        }
        return Plane(name: "RGBA", width: width, height: height, bytesPerPixel: 4, bytes: Data(bytes))
    }

    static let backgroundFormula = [
        "Plane RGBA (w x h, 4 bytes in memory order R, G, B, A). Integer arithmetic, / truncates.",
        "R = (255*x)/(w-1), G = (255*y)/(h-1), B = 224 if ((x/40)+(y/40)) % 2 == 0 else 32, A = 255.",
    ]

    /// A BGRA frame such as `BackgroundVideo` hands over while a video plays.
    static func videoFrame(width: Int, height: Int) -> Plane {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                bytes[offset] = UInt8((255 * y) / (height - 1))
                bytes[offset + 1] = (y / 50) % 2 == 0 ? 200 : 40
                bytes[offset + 2] = UInt8((255 * (width - 1 - x)) / (width - 1))
            }
        }
        return Plane(name: "BGRA", width: width, height: height, bytesPerPixel: 4, bytes: Data(bytes))
    }

    static let videoFrameFormula = [
        "Plane BGRA (w x h, 4 bytes in memory order B, G, R, A). Integer arithmetic, / truncates.",
        "B = (255*y)/(h-1), G = 200 if (y/50) % 2 == 0 else 40, R = (255*(w-1-x))/(w-1), A = 255.",
    ]
}
