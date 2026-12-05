import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import Metal
import XCTest

private typealias JSON = CharacterizationFrames.JSON
private typealias Plane = CharacterizationFrames.Plane

/// Generates the reference frames of clement-software/camcam#9 (K6): fixed
/// synthetic inputs rendered by the real Swift Metal engine, and the NV12
/// planes it wrote, for the Rust engine that compiles the same Shaders.metal.
///
/// It records and never judges. Skipped unless
/// `TEST_RUNNER_CHARACTERIZATION_FRAMES_OUT` names an empty output folder;
/// `TEST_RUNNER_CHARACTERIZATION_SWIFT_COMMIT` gives the commit and
/// `TEST_RUNNER_CHARACTERIZATION_FRAMES_METAL_BUILD` a text file holding the
/// `metal` command lines of the build, which the manifest quotes.
///
/// No camera, no app, no Vision, no AVPlayer: the person mask and the video
/// background frame are synthetic inputs, like the camera frames.
final class CharacterizationFramesTests: XCTestCase {
    func testGenerateFrameFixtures() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let outPath = environment["CHARACTERIZATION_FRAMES_OUT"], !outPath.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_CHARACTERIZATION_FRAMES_OUT to generate the K6 frames.")
        }
        let commit = try XCTUnwrap(
            environment["CHARACTERIZATION_SWIFT_COMMIT"],
            "Set TEST_RUNNER_CHARACTERIZATION_SWIFT_COMMIT to the commit the frames come from."
        )
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice(), "No Metal device")
        let metalBuild = environment["CHARACTERIZATION_FRAMES_METAL_BUILD"].flatMap { path in
            try? String(contentsOfFile: path, encoding: .utf8)
        }
        // An incremental build does not recompile Shaders.metal, so its log has
        // no metal command: the manifest would silently lose the options.
        if let metalBuild {
            XCTAssertTrue(
                metalBuild.contains("$(METAL) -c "),
                "The metal build file has no compile command: build into an empty derived data folder."
            )
        }
        let out = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let generator = try FrameGenerator(folder: out, device: device)
        try generator.generate(commit: commit, metalBuild: metalBuild)
    }
}

// MARK: - Case descriptions

private struct SourceSpec {
    let id: String
    let format: OSType
    let width: Int
    let height: Int

    var aspect: CGFloat { CGFloat(width) / CGFloat(height) }
}

private struct OverlaySpec {
    let rect: CGRect
    let opacity: CGFloat
}

private enum BackgroundSpec {
    case image
    case videoFrame
}

private enum MaskSpec {
    case soft
    case full
}

private struct FrameCase {
    let id: String
    let group: String
    let note: String
    let source: SourceSpec
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var cropState: CropState?
    var mirror = false
    var overlay: OverlaySpec?
    var adjustments = ImageAdjustments.neutral
    var background: BackgroundSpec?
    var personScale: Double?
    var mask: MaskSpec?
    var matte = MatteSettings.standard
    var blur = false

    init(_ id: String, _ group: String, _ source: SourceSpec, _ note: String) {
        self.id = id
        self.group = group
        self.source = source
        self.note = note
    }

    /// The crop the app computes for this zoom and centre (FramePipeline.process).
    func zoomed(_ zoom: CGFloat, centre: CGPoint) -> FrameCase {
        var copy = self
        let state = CropState(center: centre, zoom: zoom)
        copy.cropState = state
        copy.crop = CropGeometry.rect(
            for: state, sourceAspect: source.aspect, outputAspect: CGFloat(OpenLensOutput.aspectRatio)
        )
        return copy
    }

    func with(_ change: (inout FrameCase) -> Void) -> FrameCase {
        var copy = self
        change(&copy)
        return copy
    }
}

private enum Sources {
    static let v1080 = SourceSpec(
        id: "source-420v-1920x1080", format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, width: 1920,
        height: 1080)
    static let f1080 = SourceSpec(
        id: "source-420f-1920x1080", format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, width: 1920,
        height: 1080)
    static let bgra1080 = SourceSpec(
        id: "source-bgra-1920x1080", format: kCVPixelFormatType_32BGRA, width: 1920, height: 1080)
    static let v720 = SourceSpec(
        id: "source-420v-1280x720", format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, width: 1280,
        height: 720)
    static let bgra720 = SourceSpec(
        id: "source-bgra-1280x720", format: kCVPixelFormatType_32BGRA, width: 1280, height: 720)
    static let vPortrait = SourceSpec(
        id: "source-420v-1080x1920", format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, width: 1080,
        height: 1920)
    static let f2160 = SourceSpec(
        id: "source-420f-3840x2160", format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, width: 3840,
        height: 2160)

    static let all = [v1080, f1080, bgra1080, v720, bgra720, vPortrait, f2160]
}

private let overlayPixels = (width: 480, height: 270)
private let maskPixels = (width: 256, height: 192)
private let backgroundPixels = (width: 640, height: 480)
private let videoFramePixels = (width: 1920, height: 800)

private let combinedAdjustments = ImageAdjustments(
    exposure: 0.5, blackPoint: 0.3, whitePoint: -0.2, midtones: 0.4, contrast: 0.6, saturation: -0.3,
    temperature: 0.5, tint: -0.4, shadowWarmth: -0.7, highlightWarmth: 0.8
)
private let extremeAdjustments = ImageAdjustments(
    exposure: -2, blackPoint: 1, whitePoint: 1, midtones: -1, contrast: 1, saturation: 1,
    temperature: -1, tint: 1, shadowWarmth: 1, highlightWarmth: -1
)

/// Each adjustment alone, at both ends of its slider.
private func singleAdjustments() -> [(String, ImageAdjustments)] {
    var list: [(String, ImageAdjustments)] = []
    let controls: [(String, WritableKeyPath<ImageAdjustments, Double>)] = [
        ("exposure", \.exposure), ("blackPoint", \.blackPoint), ("whitePoint", \.whitePoint),
        ("midtones", \.midtones), ("contrast", \.contrast), ("saturation", \.saturation),
        ("temperature", \.temperature), ("tint", \.tint), ("shadowWarmth", \.shadowWarmth),
        ("highlightWarmth", \.highlightWarmth),
    ]
    for (name, path) in controls {
        for value in [1.0, -1.0] {
            var adjustments = ImageAdjustments.neutral
            adjustments[keyPath: path] = value
            list.append(("\(name)\(value > 0 ? "+1" : "-1")", adjustments))
        }
    }
    return list
}

private func frameCases() -> [FrameCase] {
    var cases: [FrameCase] = []
    let mid = CGPoint(x: 0.5, y: 0.5)

    // Source formats and sizes, at the app's zoom 1 crop.
    cases += [
        FrameCase("format-420v-1920x1080", "format", Sources.v1080, "Video-range biplanar source, zoom 1.")
            .zoomed(1, centre: mid),
        FrameCase("format-420f-1920x1080", "format", Sources.f1080, "Full-range biplanar source, zoom 1.")
            .zoomed(1, centre: mid),
        FrameCase("format-bgra-1920x1080", "format", Sources.bgra1080, "BGRA source, zoom 1.")
            .zoomed(1, centre: mid),
        FrameCase("scale-420v-1280x720", "scale", Sources.v720, "Smaller source, upscaled.")
            .zoomed(1, centre: mid),
        FrameCase("scale-bgra-1280x720", "scale", Sources.bgra720, "Smaller BGRA source, upscaled.")
            .zoomed(1, centre: mid),
        FrameCase("scale-420f-3840x2160", "scale", Sources.f2160, "4K source, downscaled (no mipmaps).")
            .zoomed(1, centre: mid),
        FrameCase(
            "scale-420v-1080x1920-app-crop", "scale", Sources.vPortrait,
            "Portrait source: the app's zoom-1 crop, the widest 16:9 band, centred."
        ).zoomed(1, centre: mid),
        FrameCase(
            "scale-420v-1080x1920-whole-source", "scale", Sources.vPortrait,
            "Portrait source with crop (0,0,1,1): stretched. The app never sends this crop; the renderer takes it."
        ),
    ]

    // Crops the app computes from a zoom and a centre.
    cases += [
        FrameCase("crop-420v-zoom2-centre", "crop", Sources.v1080, "Zoom 2, centred.")
            .zoomed(2, centre: mid),
        FrameCase("crop-420v-zoom4-offcentre", "crop", Sources.v1080, "Zoom 4 around (0.2, 0.7).")
            .zoomed(4, centre: CGPoint(x: 0.2, y: 0.7)),
        FrameCase(
            "crop-420v-zoom8-corner-clamped", "crop", Sources.v1080,
            "Zoom 8 asked around (0.99, 0.01): CropGeometry clamps the centre into the source."
        ).zoomed(8, centre: CGPoint(x: 0.99, y: 0.01)),
        FrameCase(
            "crop-420v-zoom1.37-subpixel", "crop", Sources.v1080,
            "Zoom 1.37 around (0.413, 0.587): crop edges between source pixels."
        ).zoomed(1.37, centre: CGPoint(x: 0.413, y: 0.587)),
        FrameCase(
            "crop-420f-zoom2-offcentre", "crop", Sources.f1080, "Full range, zoom 2 around (0.3, 0.35)."
        )
        .zoomed(2, centre: CGPoint(x: 0.3, y: 0.35)),
        FrameCase("crop-bgra-zoom3", "crop", Sources.bgra1080, "BGRA, zoom 3 around (0.6, 0.4).")
            .zoomed(3, centre: CGPoint(x: 0.6, y: 0.4)),
        FrameCase(
            "crop-420v-1280x720-zoom2.5", "crop", Sources.v720, "Small source, zoom 2.5 around (0.45, 0.55)."
        )
        .zoomed(2.5, centre: CGPoint(x: 0.45, y: 0.55)),
        FrameCase(
            "crop-420v-1080x1920-zoom2", "crop", Sources.vPortrait,
            "Portrait source, zoom 2 around (0.5, 0.3)."
        )
        .zoomed(2, centre: CGPoint(x: 0.5, y: 0.3)),
    ]

    // Mirror.
    cases += [
        FrameCase("mirror-420v", "mirror", Sources.v1080, "Mirrored, zoom 1.").zoomed(1, centre: mid)
            .with { $0.mirror = true },
        FrameCase(
            "mirror-420v-zoom2-offcentre", "mirror", Sources.v1080,
            "Mirrored inside an off-centre crop: the crop is in unmirrored source space."
        ).zoomed(2, centre: CGPoint(x: 0.3, y: 0.35)).with { $0.mirror = true },
        FrameCase("mirror-420f", "mirror", Sources.f1080, "Full range, mirrored.").zoomed(1, centre: mid)
            .with { $0.mirror = true },
        FrameCase("mirror-bgra", "mirror", Sources.bgra1080, "BGRA, mirrored.").zoomed(1, centre: mid)
            .with { $0.mirror = true },
    ]

    // Overlay and opacity.
    let corner = CGRect(x: 0.05, y: 0.05, width: 0.4, height: 0.4)
    cases += [
        FrameCase(
            "overlay-420v-opacity1", "overlay", Sources.v1080, "Overlay in the top-left corner, opacity 1."
        )
        .zoomed(1, centre: mid).with { $0.overlay = OverlaySpec(rect: corner, opacity: 1) },
        FrameCase("overlay-420v-opacity0.5", "overlay", Sources.v1080, "Same overlay, opacity 0.5.")
            .zoomed(1, centre: mid).with { $0.overlay = OverlaySpec(rect: corner, opacity: 0.5) },
        FrameCase(
            "overlay-420v-opacity0", "overlay", Sources.v1080,
            "Same overlay, opacity 0: overlay_texel returns 0 before sampling."
        ).zoomed(1, centre: mid).with { $0.overlay = OverlaySpec(rect: corner, opacity: 0) },
        FrameCase(
            "overlay-bgra-full-frame-opacity1", "overlay", Sources.bgra1080, "Overlay over the whole frame."
        )
        .zoomed(1, centre: mid)
        .with { $0.overlay = OverlaySpec(rect: CGRect(x: 0, y: 0, width: 1, height: 1), opacity: 1) },
        FrameCase(
            "overlay-bgra-opacity0.25", "overlay", Sources.bgra1080, "Overlay at the top right, opacity 0.25."
        )
        .zoomed(1, centre: mid)
        .with {
            $0.overlay = OverlaySpec(rect: CGRect(x: 0.55, y: 0.1, width: 0.4, height: 0.4), opacity: 0.25)
        },
        FrameCase(
            "overlay-420f-mirror-overhanging-opacity0.75", "overlay", Sources.f1080,
            "Overlay running off the bottom-right edge, opacity 0.75, over a mirrored picture: never mirrored."
        ).zoomed(1, centre: mid).with {
            $0.mirror = true
            $0.overlay = OverlaySpec(rect: CGRect(x: 0.7, y: 0.6, width: 0.4, height: 0.5), opacity: 0.75)
        },
    ]

    // Each image adjustment alone, then combined.
    for (name, adjustments) in singleAdjustments() {
        cases.append(
            FrameCase(
                "adjust-420v-\(name)", "adjust", Sources.v1080, "\(name) alone, every other slider at 0."
            )
            .zoomed(1, centre: mid).with { $0.adjustments = adjustments }
        )
    }
    for (name, adjustments) in singleAdjustments() where name.hasSuffix("+1") {
        cases.append(
            FrameCase(
                "adjust-bgra-\(name)", "adjust", Sources.bgra1080, "BGRA: \(name) alone (adjust_rgb path)."
            )
            .zoomed(1, centre: mid).with { $0.adjustments = adjustments }
        )
    }
    for source in [Sources.v1080, Sources.f1080, Sources.bgra1080] {
        let tag = CharacterizationFrames.fourCC(source.format).lowercased()
        cases.append(
            FrameCase("adjust-\(tag)-combined", "adjust", source, "Every slider moved at once.")
                .zoomed(1, centre: mid).with { $0.adjustments = combinedAdjustments }
        )
    }
    cases.append(
        FrameCase("adjust-420v-extreme", "adjust", Sources.v1080, "Every slider at an end of its range.")
            .zoomed(1, centre: mid).with { $0.adjustments = extremeAdjustments }
    )

    // Background, with and without a mask (the mask covers the crop, as in the app).
    func background(_ id: String, _ source: SourceSpec, _ note: String) -> FrameCase {
        FrameCase(id, "background", source, note).zoomed(1, centre: mid).with {
            $0.background = .image
            $0.personScale = 1
        }
    }
    cases += [
        background("background-420v-no-mask", Sources.v1080, "No mask: the image covers the whole frame."),
        background("background-420v-mask", Sources.v1080, "Soft mask over the whole source.")
            .with { $0.mask = .soft },
        background("background-420f-mask", Sources.f1080, "Full range, soft mask.").with { $0.mask = .soft },
        background("background-bgra-mask", Sources.bgra1080, "BGRA, soft mask.").with { $0.mask = .soft },
        background("background-bgra-1280x720-mask", Sources.bgra720, "Small BGRA source, soft mask.")
            .with { $0.mask = .soft },
        background(
            "background-420v-mask-mirror-zoom2", Sources.v1080,
            "Mirrored zoom-2 crop; the mask covers the crop and follows the mirror."
        ).zoomed(2, centre: CGPoint(x: 0.4, y: 0.45)).with {
            $0.mirror = true
            $0.mask = .soft
        },
        background(
            "background-420v-mask-edge0-soft1", Sources.v1080, "Matte edge detail 0, softness 1."
        ).with {
            $0.mask = .soft
            $0.matte.edgeDetail = 0
            $0.matte.softness = 1
        },
        background(
            "background-420v-mask-edge1-shrink0.5", Sources.v1080,
            "Matte edge detail 1, softness 0, shrink 0.5."
        ).with {
            $0.mask = .soft
            $0.matte.edgeDetail = 1
            $0.matte.softness = 0
            $0.matte.shrink = 0.5
        },
        background(
            "background-420v-video-frame-no-mask", Sources.v1080,
            "A playing video's BGRA frame as the background (pixel-buffer path), no mask."
        ).with { $0.background = .videoFrame },
        background(
            "background-420v-video-frame-mask", Sources.v1080, "Video frame background, soft mask."
        ).with {
            $0.background = .videoFrame
            $0.mask = .soft
        },
        background(
            "background-420v-mask-graded-overlay", Sources.v1080,
            "Soft mask, combined adjustments and an overlay: the image is not graded, the overlay goes on top."
        ).with {
            $0.mask = .soft
            $0.adjustments = combinedAdjustments
            $0.overlay = OverlaySpec(rect: CGRect(x: 0.6, y: 0.05, width: 0.35, height: 0.35), opacity: 0.8)
        },
    ]

    // Blur at both ends of its slider, with and without a mask.
    func blurred(_ id: String, _ source: SourceSpec, blur: Double, _ note: String) -> FrameCase {
        FrameCase(id, "blur", source, note).zoomed(1, centre: mid).with {
            $0.blur = true
            $0.matte.blur = blur
        }
    }
    cases += [
        blurred("blur0-420v-no-mask", Sources.v1080, blur: 0, "Blur 0 (sigma 1/192 of the width), no mask."),
        blurred("blur1-420v-no-mask", Sources.v1080, blur: 1, "Blur 1 (sigma 10/192 of the width), no mask."),
        blurred("blur1-420v-mask", Sources.v1080, blur: 1, "Blur 1, soft mask: the person stays sharp.")
            .with { $0.mask = .soft },
        blurred("blur0-bgra-mask", Sources.bgra1080, blur: 0, "BGRA, blur 0, soft mask.")
            .with { $0.mask = .soft },
        blurred("blur1-bgra-no-mask", Sources.bgra1080, blur: 1, "BGRA, blur 1, no mask."),
        blurred(
            "blur-default-420f-zoom2-mask", Sources.f1080, blur: 1.0 / 3,
            "Full range, default blur 1/3, zoom-2 crop, soft mask over the crop."
        ).zoomed(2, centre: CGPoint(x: 0.55, y: 0.5)).with { $0.mask = .soft },
        blurred(
            "blur1-420v-1080x1920-app-crop-no-mask", Sources.vPortrait, blur: 1,
            "Portrait source at its zoom-1 crop, blur 1: the blur shrinks only the visible band."
        ),
        blurred(
            "blur1-background-420v-mask", Sources.v1080, blur: 1,
            "Blur and background together, soft mask. The app never enables both; the renderer accepts it."
        ).with {
            $0.mask = .soft
            $0.background = .image
        },
    ]

    // Person size, in front of the image.
    cases += [
        background(
            "person0.5-420v-full-mask", Sources.v1080, "Person size 0.5, mask 255 everywhere."
        ).with {
            $0.personScale = 0.5
            $0.mask = .full
        },
        background(
            "person0.5-bgra-full-mask", Sources.bgra1080, "BGRA, person size 0.5, mask 255 everywhere."
        ).with {
            $0.personScale = 0.5
            $0.mask = .full
        },
        background(
            "person0.5-420v-soft-mask-mirror", Sources.v1080, "Person size 0.5, soft mask, mirrored."
        ).with {
            $0.personScale = 0.5
            $0.mask = .soft
            $0.mirror = true
        },
        background(
            "person0.2-420v-soft-mask", Sources.v1080,
            "Person size 0.2 asked: BackgroundImage.cameraRect clamps it to 0.3."
        ).with {
            $0.personScale = 0.2
            $0.mask = .soft
        },
    ]
    return cases
}

// MARK: - Generator

private final class FrameGenerator {
    let folder: URL
    let device: MTLDevice
    var stored: [CharacterizationFrames.StoredFile] = []
    var inputs: [JSON] = []
    var buffers: [String: CVPixelBuffer] = [:]
    var overlayTexture: MTLTexture?
    var backgroundTexture: MTLTexture?
    var softMask: CVPixelBuffer?
    var fullMask: CVPixelBuffer?
    var videoFrame: CVPixelBuffer?

    init(folder: URL, device: MTLDevice) throws {
        self.folder = folder
        self.device = device
    }

    func generate(commit: String, metalBuild: String?) throws {
        try makeInputs()
        let cases = frameCases()

        // First renderer: every case twice in a row.
        let first = try VideoRenderer()
        var renders: [[Plane]] = []
        var outputs: [JSON] = []
        var repeats: [JSON] = []
        for spec in cases {
            let (planes, output) = try render(spec, with: first)
            let (again, _) = try render(spec, with: first)
            repeats.append(CharacterizationFrames.difference(planes, again))
            renders.append(planes)
            outputs.append(output)
        }

        // Second renderer, created afresh: every case once, in reverse order.
        let second = try VideoRenderer()
        var fresh = [JSON](repeating: .null, count: cases.count)
        for index in cases.indices.reversed() {
            let (planes, _) = try render(cases[index], with: second)
            fresh[index] = CharacterizationFrames.difference(renders[index], planes)
        }

        var caseJSON: [JSON] = []
        var exact = 0
        for (index, spec) in cases.enumerated() {
            var planeJSON: [JSON] = []
            for plane in renders[index] {
                let name = "planes/\(spec.id).\(plane.name == "Y" ? "y" : "cbcr")"
                let (json, file) = try CharacterizationFrames.storeGzip(plane, name: name, in: folder)
                planeJSON.append(json)
                stored.append(file)
            }
            let isExact = isIdentical(repeats[index]) && isIdentical(fresh[index])
            exact += isExact ? 1 : 0
            caseJSON.append(
                caseDescription(
                    spec, output: outputs[index], planes: planeJSON,
                    determinism: .object([
                        ("byte_exact", .bool(isExact)),
                        ("repeat_same_renderer", repeats[index]),
                        ("fresh_renderer_reverse_order", fresh[index]),
                    ])
                )
            )
        }
        let specials = try specialCases()
        caseJSON += specials.cases
        exact += specials.exact

        let document = JSON.object([
            ("format", .string("camcam-frames/1")),
            ("issue", .string("clement-software/camcam#9 (K6)")),
            ("swift_commit", .string(commit)),
            ("reference_commit", .string(referenceCommit)),
            ("generator", .strings(generatorFiles)),
            ("conventions", .strings(conventions)),
            ("renderer", rendererDescription()),
            ("inputs", .array(inputs)),
            ("cases", .array(caseJSON)),
        ])
        let data = document.serialized()
        try data.write(to: folder.appendingPathComponent("frames.json"))
        stored.append(.init(name: "frames.json", data: data))

        let manifest = manifestJSON(
            commit: commit, metalBuild: metalBuild, caseCount: caseJSON.count, exact: exact
        )
        try manifest.serialized().write(to: folder.appendingPathComponent("MANIFEST.json"))
    }

    private func isIdentical(_ json: JSON) -> Bool {
        guard case .object(let members) = json, case .bool(let value)? = members.first?.1 else {
            return false
        }
        return value
    }

    // MARK: Inputs

    private func makeInputs() throws {
        for source in Sources.all {
            let planes: [Plane]
            let formula: [String]
            var table: JSON = .null
            switch source.format {
            case kCVPixelFormatType_32BGRA:
                planes = [CharacterizationFrames.testCardBGRA(width: source.width, height: source.height)]
                formula = CharacterizationFrames.testCardBGRAFormula
                table = .array(
                    CharacterizationFrames.barColours.map { bar in
                        .object([
                            ("name", .string(bar.name)),
                            ("rgb", .ints([255 * bar.rgb.0, 255 * bar.rgb.1, 255 * bar.rgb.2])),
                        ])
                    })
            default:
                let levels =
                    source.format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                    ? CharacterizationFrames.Levels.full : CharacterizationFrames.Levels.video
                planes = CharacterizationFrames.testCardBiplanar(
                    width: source.width, height: source.height, levels: levels
                )
                formula = CharacterizationFrames.testCardBiplanarFormula(levels: levels)
                table = .array(
                    zip(CharacterizationFrames.barColours, levels.barCodes).map { bar, codes in
                        .object([
                            ("name", .string(bar.name)), ("y", .int(codes.y)), ("cb", .int(codes.cb)),
                            ("cr", .int(codes.cr)),
                        ])
                    })
            }
            let buffer = try XCTUnwrap(
                CharacterizationFrames.makePixelBuffer(
                    format: source.format, width: source.width, height: source.height, planes: planes
                )
            )
            buffers[source.id] = buffer
            try addInput(
                id: source.id, kind: "CVPixelBuffer", format: CharacterizationFrames.fourCC(source.format),
                width: source.width, height: source.height,
                pattern: .object([
                    ("name", .string("test-card")),
                    ("bands", .ints([bands(source.height).0, bands(source.height).1])),
                    ("bars", table), ("formula", .strings(formula)),
                ]),
                planes: planes, buffer: buffer
            )
        }

        let overlay = CharacterizationFrames.overlayImage(
            width: overlayPixels.width, height: overlayPixels.height)
        overlayTexture = try XCTUnwrap(CharacterizationFrames.makeTexture(device: device, plane: overlay))
        try addInput(
            id: "overlay-480x270", kind: "MTLTexture rgba8Unorm, shared, shaderRead, no mipmaps",
            format: "RGBA8 premultiplied", width: overlay.width, height: overlay.height,
            pattern: .object([
                ("name", .string("overlay")), ("formula", .strings(CharacterizationFrames.overlayFormula)),
            ]),
            planes: [overlay], buffer: nil
        )

        let image = CharacterizationFrames.backgroundImage(
            width: backgroundPixels.width, height: backgroundPixels.height
        )
        backgroundTexture = try XCTUnwrap(CharacterizationFrames.makeTexture(device: device, plane: image))
        try addInput(
            id: "background-640x480", kind: "MTLTexture rgba8Unorm, shared, shaderRead, no mipmaps",
            format: "RGBA8", width: image.width, height: image.height,
            pattern: .object([
                ("name", .string("background")),
                ("formula", .strings(CharacterizationFrames.backgroundFormula)),
            ]),
            planes: [image], buffer: nil
        )

        let video = CharacterizationFrames.videoFrame(
            width: videoFramePixels.width, height: videoFramePixels.height)
        videoFrame = try XCTUnwrap(
            CharacterizationFrames.makePixelBuffer(
                format: kCVPixelFormatType_32BGRA, width: video.width, height: video.height, planes: [video]
            )
        )
        try addInput(
            id: "video-frame-1920x800", kind: "CVPixelBuffer", format: "BGRA", width: video.width,
            height: video.height,
            pattern: .object([
                ("name", .string("video-frame")),
                ("formula", .strings(CharacterizationFrames.videoFrameFormula)),
            ]),
            planes: [video], buffer: videoFrame
        )

        let soft = CharacterizationFrames.softMask(width: maskPixels.width, height: maskPixels.height)
        softMask = try XCTUnwrap(
            CharacterizationFrames.makePixelBuffer(
                format: kCVPixelFormatType_OneComponent8, width: soft.width, height: soft.height,
                planes: [soft]
            )
        )
        try addInput(
            id: "mask-soft-256x192", kind: "CVPixelBuffer", format: "L008", width: soft.width,
            height: soft.height,
            pattern: .object([
                ("name", .string("soft-person")),
                ("formula", .strings(CharacterizationFrames.softMaskFormula)),
            ]),
            planes: [soft], buffer: softMask
        )

        let full = CharacterizationFrames.filledMask(
            width: maskPixels.width, height: maskPixels.height, value: 255)
        fullMask = try XCTUnwrap(
            CharacterizationFrames.makePixelBuffer(
                format: kCVPixelFormatType_OneComponent8, width: full.width, height: full.height,
                planes: [full]
            )
        )
        try addInput(
            id: "mask-full-256x192", kind: "CVPixelBuffer", format: "L008", width: full.width,
            height: full.height,
            pattern: .object([("name", .string("filled")), ("formula", .strings(["Every byte is 255."]))]),
            planes: [full], buffer: fullMask
        )
    }

    private func bands(_ height: Int) -> (Int, Int) {
        CharacterizationFrames.bands(height: height)
    }

    /// Records an input, its stored bytes and, for a pixel buffer, checks
    /// that CoreVideo holds exactly the bytes the formula produced.
    private func addInput(
        id: String, kind: String, format: String, width: Int, height: Int, pattern: JSON, planes: [Plane],
        buffer: CVPixelBuffer?
    ) throws {
        var planeJSON: [JSON] = []
        for plane in planes {
            let (json, file) = try CharacterizationFrames.storeGzip(
                plane, name: "inputs/\(id).\(plane.name.lowercased())", in: folder
            )
            planeJSON.append(json)
            stored.append(file)
        }
        var strides: JSON = .null
        if let buffer {
            let readBack = CharacterizationFrames.readPlanes(buffer)
            XCTAssertEqual(
                readBack.map(\.plane.bytes), planes.map(\.bytes), "input \(id) read back differently")
            strides = .ints(readBack.map(\.bytesPerRow))
        }
        inputs.append(
            .object([
                ("id", .string(id)),
                ("kind", .string(kind)),
                ("format", .string(format)),
                ("width", .int(width)),
                ("height", .int(height)),
                ("bytes_per_row_in_corevideo", strides),
                ("attachments", buffer.map(attachments) ?? .null),
                ("pattern", pattern),
                ("planes", .array(planeJSON)),
            ])
        )
    }

    // MARK: Rendering

    private func makeFrame(_ spec: FrameCase) throws -> VideoRenderer.Frame {
        var frame = VideoRenderer.Frame(
            pixelBuffer: try XCTUnwrap(buffers[spec.source.id]),
            crop: spec.crop,
            mirror: spec.mirror,
            overlay: nil
        )
        if let overlay = spec.overlay {
            frame.overlay = OverlayTexture(
                texture: try XCTUnwrap(overlayTexture),
                rect: overlay.rect,
                opacity: overlay.opacity,
                pixelSize: CGSize(width: overlayPixels.width, height: overlayPixels.height)
            )
        }
        frame.adjustments = spec.adjustments
        switch spec.background {
        case .image:
            frame.background = BackgroundImage(
                texture: try XCTUnwrap(backgroundTexture),
                pixelSize: CGSize(width: backgroundPixels.width, height: backgroundPixels.height),
                outputAspect: CGFloat(OpenLensOutput.aspectRatio)
            )
        case .videoFrame:
            frame.background = BackgroundImage(
                pixelBuffer: try XCTUnwrap(videoFrame), outputAspect: CGFloat(OpenLensOutput.aspectRatio)
            )
        case nil:
            break
        }
        if let scale = spec.personScale {
            frame.cameraRect = BackgroundImage.cameraRect(scale: scale)
        }
        switch spec.mask {
        case .soft: frame.personMask = PersonMask(buffer: try XCTUnwrap(softMask), region: spec.crop)
        case .full: frame.personMask = PersonMask(buffer: try XCTUnwrap(fullMask), region: spec.crop)
        case nil: break
        }
        frame.matte = spec.matte
        frame.blurBackground = spec.blur
        return frame
    }

    private func render(_ spec: FrameCase, with renderer: VideoRenderer) throws -> ([Plane], JSON) {
        let frame = try makeFrame(spec)
        let output = try XCTUnwrap(renderer.renderToOutputBuffer(frame), "\(spec.id) did not render")
        renderer.waitUntilIdle()
        return capture(output)
    }

    /// The planes and what the buffer says about itself.
    private func capture(_ output: CVPixelBuffer) -> ([Plane], JSON) {
        let planes = CharacterizationFrames.readPlanes(output)
        let json = JSON.object([
            ("pixel_format", .string(CharacterizationFrames.fourCC(CVPixelBufferGetPixelFormatType(output)))),
            ("width", .int(CVPixelBufferGetWidth(output))),
            ("height", .int(CVPixelBufferGetHeight(output))),
            ("plane_count", .int(CVPixelBufferGetPlaneCount(output))),
            ("bytes_per_row_in_corevideo", .ints(planes.map(\.bytesPerRow))),
            ("iosurface_backed", .bool(CVPixelBufferGetIOSurface(output) != nil)),
            ("attachments", attachments(output)),
        ])
        return (planes.map(\.plane), json)
    }

    // MARK: Special cases

    private func specialCases() throws -> (cases: [JSON], exact: Int) {
        var cases: [JSON] = []
        var exact = 0
        let producers: [(String, String, String, () -> CVPixelBuffer?, JSON)] = [
            (
                "idle-card", "idle-card", "IdleFrameRenderer.makePlaceholder()",
                IdleFrameRenderer.makePlaceholder, idleCardDescription()
            ),
            (
                "black-output-buffer", "black", "VideoRenderer.makeBlackOutputBuffer()",
                VideoRenderer.makeBlackOutputBuffer,
                .object([("note", .string("Static, self-allocating; luma 16 and chroma 128 by memset."))])
            ),
        ]
        for (id, group, call, produce, details) in producers {
            let (planes, output) = capture(try XCTUnwrap(produce(), "\(id) returned nil"))
            let (again, _) = capture(try XCTUnwrap(produce(), "\(id) returned nil"))
            let repeated = CharacterizationFrames.difference(planes, again)
            var planeJSON: [JSON] = []
            for plane in planes {
                let name = "planes/\(id).\(plane.name == "Y" ? "y" : "cbcr")"
                let (json, file) = try CharacterizationFrames.storeGzip(plane, name: name, in: folder)
                planeJSON.append(json)
                stored.append(file)
            }
            exact += isIdentical(repeated) ? 1 : 0
            cases.append(
                .object([
                    ("id", .string(id)),
                    ("group", .string(group)),
                    ("call", .string(call)),
                    ("details", details),
                    ("output", output),
                    ("planes", .array(planeJSON)),
                    (
                        "determinism",
                        .object([("byte_exact", .bool(isIdentical(repeated))), ("repeat_call", repeated)])
                    ),
                ])
            )
        }
        return (cases, exact)
    }

    /// The card's texts as IdleFrameRenderer.swift:62-91 draws them (read,
    /// not called: `draw` is private), and the font CoreText resolves for
    /// them on this machine, by the same calls.
    private func idleCardDescription() -> JSON {
        let lines: [(String, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            ("OpenCamraHub", 96, 0.3, 0.92, 20),
            ("Open the app to start your camera", 36, 0, 0.45, -70),
            ("trsdn.github.io/OpenCamraHub", 22, 0, 0.3, -130),
        ]
        var texts: [JSON] = []
        for (text, size, weight, gray, offset) in lines {
            let uiFont = CTFontCreateUIFontForLanguage(.system, size, nil)
            let font = uiFont ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let kern = size * 0.01 * (1 + weight)
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: CGColor(red: gray, green: gray, blue: gray, alpha: 1),
                kCTKernAttributeName: kern,
            ]
            var bounds = CGRect.zero
            if let attributed = CFAttributedStringCreate(
                kCFAllocatorDefault, text as CFString, attributes as CFDictionary
            ) {
                bounds = CTLineGetBoundsWithOptions(
                    CTLineCreateWithAttributedString(attributed), .useOpticalBounds
                )
            }
            let fontURL = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
            texts.append(
                .object([
                    ("text", .string(text)),
                    ("font_size", .f64(size)),
                    ("weight_argument", .f64(weight)),
                    ("kern", .f64(kern)),
                    ("gray", .f64(gray)),
                    ("baseline_y_from_bottom", .f64(CGFloat(OpenLensOutput.height) / 2 + offset)),
                    ("ui_font_resolved", .bool(uiFont != nil)),
                    ("font_postscript_name", .string(CTFontCopyPostScriptName(font) as String)),
                    ("font_family", .string(CTFontCopyFamilyName(font) as String)),
                    ("font_version", .string((CTFontCopyName(font, kCTFontVersionNameKey) as String?) ?? "")),
                    ("font_file", .string(fontURL?.lastPathComponent ?? "")),
                    ("optical_bounds", .rect(bounds)),
                    ("text_x", .f64((CGFloat(OpenLensOutput.width) - bounds.width) / 2 - bounds.minX)),
                ])
            )
        }
        return .object([
            ("background_rgb", .array([.f64(0.06), .f64(0.06), .f64(0.08)])),
            (
                "drawing",
                .strings([
                    "32BGRA CVPixelBuffer 1920x1080, CGContext sRGB, noneSkipFirst | byteOrder32Little, y up.",
                    "Font: CTFontCreateUIFontForLanguage(.system, size, nil), else Helvetica. Attributes: font, "
                        + "foreground grey, kern = size*0.01*(1+weight). x = (1920 - bounds.width)/2 - bounds.minX "
                        + "with optical bounds; CTLineDraw at (x, baseline).",
                    "Then converted on the CPU: Y = round((0.299R+0.587G+0.114B)*219+16) per pixel; Cb, Cr from "
                        + "the 2x2 box average: round((B-Y)/1.772*255+128), round((R-Y)/1.402*255+128); clamped.",
                ])
            ),
            ("texts", .array(texts)),
        ])
    }

    // MARK: Descriptions

    private func caseDescription(_ spec: FrameCase, output: JSON, planes: [JSON], determinism: JSON) -> JSON {
        .object([
            ("id", .string(spec.id)),
            ("group", .string(spec.group)),
            ("note", .string(spec.note)),
            ("call", .string("VideoRenderer().renderToOutputBuffer(frame), then waitUntilIdle()")),
            ("frame", frameDescription(spec)),
            ("derived", derivedDescription(spec)),
            ("output", output),
            ("planes", .array(planes)),
            ("determinism", determinism),
        ])
    }

    private func frameDescription(_ spec: FrameCase) -> JSON {
        let aspect = CGFloat(OpenLensOutput.aspectRatio)
        var members: [(String, JSON)] = [
            ("source", .string(spec.source.id)),
            ("crop", .rect(spec.crop)),
        ]
        if let state = spec.cropState {
            members.append(
                (
                    "crop_from",
                    .object([
                        ("function", .string("CropGeometry.rect(for:sourceAspect:outputAspect:)")),
                        ("center", .point(state.center)),
                        ("zoom", .f64(state.zoom)),
                        ("source_aspect", .f64(spec.source.aspect)),
                        ("output_aspect", .f64(aspect)),
                    ])
                ))
        }
        members.append(("mirror", .bool(spec.mirror)))
        members.append(
            (
                "overlay",
                spec.overlay.map { overlay in
                    .object([
                        ("texture", .string("overlay-480x270")),
                        ("rect", .rect(overlay.rect)),
                        ("opacity", .f64(overlay.opacity)),
                        (
                            "pixel_size",
                            .size(CGSize(width: overlayPixels.width, height: overlayPixels.height))
                        ),
                    ])
                } ?? .null
            ))
        members.append(("adjustments", adjustmentsDescription(spec.adjustments)))
        members.append(("background", backgroundDescription(spec)))
        let cameraRect =
            spec.personScale.map(BackgroundImage.cameraRect(scale:))
            ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        members.append(("camera_rect", .rect(cameraRect)))
        members.append(
            (
                "camera_rect_from",
                spec.personScale.map { scale in
                    .object([
                        ("function", .string("BackgroundImage.cameraRect(scale:)")), ("scale", .f64(scale)),
                    ])
                } ?? .null
            ))
        members.append(
            (
                "person_mask",
                spec.mask.map { mask in
                    .object([
                        ("buffer", .string(mask == .soft ? "mask-soft-256x192" : "mask-full-256x192")),
                        ("region", .rect(spec.crop)),
                    ])
                } ?? .null
            ))
        members.append(("matte", matteDescription(spec.matte)))
        members.append(("blur_background", .bool(spec.blur)))
        return .object(members)
    }

    private func backgroundDescription(_ spec: FrameCase) -> JSON {
        let aspect = CGFloat(OpenLensOutput.aspectRatio)
        switch spec.background {
        case .image:
            let size = CGSize(width: backgroundPixels.width, height: backgroundPixels.height)
            return .object([
                ("init", .string("BackgroundImage(texture:pixelSize:outputAspect:)")),
                ("texture", .string("background-640x480")),
                ("pixel_size", .size(size)),
                ("output_aspect", .f64(aspect)),
                ("visible_rect", .rect(BackgroundImage.visibleRect(pixelSize: size, outputAspect: aspect))),
            ])
        case .videoFrame:
            let size = CGSize(width: videoFramePixels.width, height: videoFramePixels.height)
            return .object([
                ("init", .string("BackgroundImage(pixelBuffer:outputAspect:)")),
                ("pixel_buffer", .string("video-frame-1920x800")),
                ("pixel_size", .size(size)),
                ("output_aspect", .f64(aspect)),
                ("visible_rect", .rect(BackgroundImage.visibleRect(pixelSize: size, outputAspect: aspect))),
            ])
        case nil:
            return .null
        }
    }

    private func adjustmentsDescription(_ value: ImageAdjustments) -> JSON {
        .object([
            ("exposure", .f64(value.exposure)),
            ("blackPoint", .f64(value.blackPoint)),
            ("whitePoint", .f64(value.whitePoint)),
            ("midtones", .f64(value.midtones)),
            ("contrast", .f64(value.contrast)),
            ("saturation", .f64(value.saturation)),
            ("temperature", .f64(value.temperature)),
            ("tint", .f64(value.tint)),
            ("shadowWarmth", .f64(value.shadowWarmth)),
            ("highlightWarmth", .f64(value.highlightWarmth)),
        ])
    }

    private func matteDescription(_ value: MatteSettings) -> JSON {
        .object([
            ("quality", .string(value.quality.rawValue)),
            ("edgeDetail", .f64(value.edgeDetail)),
            ("softness", .f64(value.softness)),
            ("stability", .f64(value.stability)),
            ("shrink", .f64(value.shrink)),
            ("blur", .f64(value.blur)),
        ])
    }

    /// What `VideoRenderer.encode` (VideoRenderer.swift:341-469) computes from
    /// the frame, written out by this generator from a reading of that code:
    /// it is not read back from the renderer.
    private func derivedDescription(_ spec: FrameCase) -> JSON {
        let frame = try? makeFrame(spec)
        let format = spec.source.format
        let isBiplanar = format != kCVPixelFormatType_32BGRA
        let isFullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        func vector(_ rect: CGRect) -> JSON {
            .object([
                ("x", .f32(Float(rect.origin.x))), ("y", .f32(Float(rect.origin.y))),
                ("z", .f32(Float(rect.width))), ("w", .f32(Float(rect.height))),
            ])
        }
        let zero = vector(.zero)
        let adjustments = spec.adjustments
        let lumaOffset: Float = isFullRange ? 0.0 : 16.0 / 255.0
        let lumaScale: Float = isFullRange ? 1.0 : 255.0 / 219.0
        let chromaOffset: Float = 128.0 / 255.0
        let chromaScale: Float = isFullRange ? 1.0 : 255.0 / 224.0
        let uniforms: [(String, JSON)] = [
            ("cropRect", vector(spec.crop)),
            ("overlayRect", spec.overlay.map { vector($0.rect) } ?? zero),
            ("backgroundRect", frame?.background.map { vector($0.visibleRect) } ?? zero),
            ("maskRect", spec.mask == nil ? zero : vector(spec.crop)),
            ("cameraRect", vector(frame?.cameraRect ?? .zero)),
            ("overlayOpacity", .f32(Float(spec.overlay?.opacity ?? 0))),
            ("mirror", .f32(spec.mirror ? 1 : 0)),
            ("lumaOffset", .f32(lumaOffset)),
            ("lumaScale", .f32(lumaScale)),
            ("chromaOffset", .f32(chromaOffset)),
            ("chromaScale", .f32(chromaScale)),
            ("exposureGain", .f32(Float(adjustments.exposureGain))),
            ("blackLevel", .f32(Float(adjustments.blackLevel))),
            ("levelsGain", .f32(Float(adjustments.levelsGain))),
            ("midtoneExponent", .f32(Float(adjustments.midtoneExponent))),
            ("contrastAmount", .f32(Float(adjustments.contrastAmount))),
            ("saturationGain", .f32(Float(adjustments.saturationGain))),
            ("temperatureShift", .f32(Float(adjustments.temperatureShift))),
            ("tintShift", .f32(Float(adjustments.tintShift))),
            ("shadowShift", .f32(Float(adjustments.shadowShift))),
            ("highlightShift", .f32(Float(adjustments.highlightShift))),
            ("maskSpatialFactor", .f32(spec.matte.spatialFactor)),
            ("maskRangeFactor", .f32(spec.matte.rangeFactor)),
            ("maskShrink", .f32(Float(spec.matte.shrink))),
            ("blurBackground", .f32(spec.blur ? 1 : 0)),
        ]
        let blank = "blankOverlay (1x1 rgba8Unorm, all bytes 0)"
        var textures: [JSON] = []
        if isBiplanar {
            textures += [.string("0: source plane 0 as r8Unorm"), .string("1: source plane 1 as rg8Unorm")]
        } else {
            textures.append(.string("0: source as bgra8Unorm"))
        }
        textures.append(.string("2: " + (spec.overlay == nil ? blank : "overlay texture")))
        let backgroundSlot: String
        switch spec.background {
        case .image: backgroundSlot = "background texture"
        case .videoFrame: backgroundSlot = "background pixel buffer as bgra8Unorm"
        case nil: backgroundSlot = blank
        }
        textures.append(.string("3: " + backgroundSlot))
        textures.append(.string("4: " + (spec.mask == nil ? blank : "mask plane 0 as r8Unorm")))
        let blurSlots = isBiplanar ? ["luma", "chroma"] : ["source"]
        for (index, name) in blurSlots.enumerated() {
            textures.append(.string("\(5 + index): " + (spec.blur ? "\(name) blur plane" : blank)))
        }
        let suffix = isBiplanar ? "biplanar" : "bgra"
        return .object([
            (
                "written_by",
                .string("generator, from a reading of VideoRenderer.encode; not read from the renderer")
            ),
            (
                "pipelines",
                .object([
                    ("vertex", .string("openlens_vertex")),
                    ("luma", .string("openlens_fragment_luma_\(suffix) into plane 0 (r8Unorm)")),
                    ("chroma", .string("openlens_fragment_chroma_\(suffix) into plane 1 (rg8Unorm)")),
                ])
            ),
            ("fragment_textures", .array(textures)),
            ("uniforms_bound_to_buffer_0_of_both_stages", .object(uniforms)),
            ("blur", spec.blur ? blurDescription(spec) : .null),
        ])
    }

    private func blurDescription(_ spec: FrameCase) -> JSON {
        let source = spec.source
        let planes: [(String, Int, Int, String)] =
            source.format == kCVPixelFormatType_32BGRA
            ? [("BGRA", source.width, source.height, "rgba8Unorm")]
            : [
                ("Y", source.width, source.height, "r8Unorm"),
                ("CbCr", source.width / 2, source.height / 2, "rg8Unorm"),
            ]
        let crop = spec.crop
        var list: [JSON] = []
        for (name, width, height, format) in planes {
            let blurWidth = VideoRenderer.blurWidth * width / max(planes[0].1, 1)
            let blurHeight = blurWidth * OpenLensOutput.height / OpenLensOutput.width
            let scaleX = Double(blurWidth) / (crop.width * Double(width))
            let scaleY = Double(blurHeight) / (crop.height * Double(height))
            list.append(
                .object([
                    ("source_plane", .string(name)),
                    ("format", .string(format + ", private storage")),
                    ("width", .int(blurWidth)),
                    ("height", .int(blurHeight)),
                    (
                        "lanczos_scale_transform",
                        .object([
                            ("scaleX", .f64(scaleX)), ("scaleY", .f64(scaleY)),
                            ("translateX", .f64(-crop.minX * Double(width) * scaleX)),
                            ("translateY", .f64(-crop.minY * Double(height) * scaleY)),
                        ])
                    ),
                    ("gaussian_sigma", .f32(Float(spec.matte.blurFraction * Double(blurWidth)))),
                ])
            )
        }
        return .object([
            ("kernels", .string("MPSImageLanczosScale then MPSImageGaussianBlur, both edgeMode .clamp")),
            ("blur_fraction", .f64(spec.matte.blurFraction)),
            ("planes", .array(list)),
        ])
    }

    private func rendererDescription() -> JSON {
        .object([
            ("output_pixel_format", .string(CharacterizationFrames.fourCC(OpenLensOutput.pixelFormat))),
            ("output_width", .int(OpenLensOutput.width)),
            ("output_height", .int(OpenLensOutput.height)),
            ("render_uniforms_stride", .int(MemoryLayout<RenderUniforms>.stride)),
            ("render_uniforms_size", .int(MemoryLayout<RenderUniforms>.size)),
            ("blur_width", .int(VideoRenderer.blurWidth)),
            ("metal_device", .string(device.name)),
            ("attachments_of_untouched_buffers", untouchedAttachments()),
        ])
    }

    /// Control for the output attachments: what CoreVideo puts on a 420v
    /// buffer before anyone sets anything, made the way the renderer's pool
    /// (VideoRenderer.pool) and makeBlackOutputBuffer make theirs.
    private func untouchedAttachments() -> JSON {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: OpenLensOutput.pixelFormat,
            kCVPixelBufferWidthKey: OpenLensOutput.width,
            kCVPixelBufferHeightKey: OpenLensOutput.height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var created: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, OpenLensOutput.width, OpenLensOutput.height, OpenLensOutput.pixelFormat,
            attributes as CFDictionary, &created
        )
        var pool: CVPixelBufferPool?
        var pooled: CVPixelBuffer?
        let poolAttributes: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: 4]
        CVPixelBufferPoolCreate(
            kCFAllocatorDefault, poolAttributes as CFDictionary, attributes as CFDictionary, &pool)
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pooled)
        }
        return .object([
            ("CVPixelBufferCreate", created.map(attachments) ?? .null),
            ("CVPixelBufferPoolCreatePixelBuffer", pooled.map(attachments) ?? .null),
        ])
    }

    // MARK: Attachments

    private static let checkedKeys: [CFString] = [
        kCVImageBufferYCbCrMatrixKey, kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey,
        kCVImageBufferGammaLevelKey, kCVImageBufferICCProfileKey, kCVImageBufferCGColorSpaceKey,
        kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocationBottomFieldKey,
        kCVImageBufferChromaSubsamplingKey, kCVImageBufferFieldCountKey, kCVImageBufferPixelAspectRatioKey,
        kCVImageBufferCleanApertureKey, kCVImageBufferDisplayDimensionsKey,
        kCVImageBufferContentLightLevelInfoKey, kCVImageBufferMasteringDisplayColorVolumeKey,
        kCVImageBufferAlphaChannelModeKey,
    ]

    private func attachments(_ buffer: CVPixelBuffer) -> JSON {
        let propagated = CVBufferCopyAttachments(buffer, .shouldPropagate) as? [String: Any] ?? [:]
        let local = CVBufferCopyAttachments(buffer, .shouldNotPropagate) as? [String: Any] ?? [:]
        func dictionary(_ values: [String: Any]) -> JSON {
            .object(values.keys.sorted().map { ($0, .string(describe(values[$0] as Any))) })
        }
        let checked: [(String, JSON)] = Self.checkedKeys.map { key in
            let name = key as String
            if let found = propagated[name] {
                return (name, .string("present, propagated: \(describe(found))"))
            }
            if let found = local[name] {
                return (name, .string("present, not propagated: \(describe(found))"))
            }
            return (name, .string("absent"))
        }
        let colorSpace = CVImageBufferGetColorSpace(buffer)?.takeUnretainedValue()
        return .object([
            ("should_propagate", dictionary(propagated)),
            ("should_not_propagate", dictionary(local)),
            ("checked_keys", .object(checked)),
            (
                "CVImageBufferGetColorSpace",
                colorSpace.map { .string(($0.name as String?) ?? "unnamed colour space") } ?? .null
            ),
        ])
    }

    private func describe(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return "number \(number)" }
        if let data = value as? Data {
            return "data \(data.count) bytes sha256 \(CharacterizationFrames.sha256(data))"
        }
        if let dictionary = value as? [String: Any] {
            return "{"
                + dictionary.keys.sorted().map { "\($0): \(describe(dictionary[$0] as Any))" }
                .joined(separator: ", ") + "}"
        }
        return "\(type(of: value))"
    }

    // MARK: Manifest

    private func manifestJSON(commit: String, metalBuild: String?, caseCount: Int, exact: Int) -> JSON {
        let info = Bundle(for: Self.self).infoDictionary ?? [:]
        func infoValue(_ key: String) -> JSON {
            (info[key] as? String).map(JSON.string) ?? .null
        }
        let sorted = stored.sorted { $0.name < $1.name }
        let planeBytes = sorted.filter { $0.name.hasPrefix("planes/") }.reduce(0) { $0 + $1.data.count }
        let inputBytes = sorted.filter { $0.name.hasPrefix("inputs/") }.reduce(0) { $0 + $1.data.count }
        let total = sorted.reduce(0) { $0 + $1.data.count }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let hashedSources = [
            "Sources/OpenLens/Rendering/Shaders.metal", "Sources/OpenLens/Rendering/VideoRenderer.swift",
            "Sources/OpenLens/Rendering/IdleFrameRenderer.swift",
            "Sources/OpenLens/Rendering/BackgroundReplacement.swift",
            "Sources/OpenLens/Rendering/OverlayTexture.swift",
            "Sources/OpenLensShared/ImageAdjustments.swift",
            "Sources/OpenLensShared/CropGeometry.swift",
        ]
        return .object([
            ("format", .string("camcam-frames/1")),
            ("issue", .string("clement-software/camcam#9 (K6)")),
            ("swift_repository", .string("OpenCamraHub")),
            ("swift_branch", .string("characterization-k6")),
            ("swift_commit", .string(commit)),
            ("reference_commit", .string(referenceCommit)),
            ("generator", .strings(generatorFiles)),
            ("test", .string("OpenLensTests/CharacterizationFramesTests/testGenerateFrameFixtures")),
            ("regenerate", .strings(regenerateCommands)),
            (
                "machine",
                .object([
                    ("hw_model", .string(CharacterizationFrames.sysctlString("hw.model"))),
                    ("chip", .string(CharacterizationFrames.sysctlString("machdep.cpu.brand_string"))),
                    ("gpu_mtldevice_name", .string(device.name)),
                    ("gpu_unified_memory", .bool(device.hasUnifiedMemory)),
                    ("architecture", .string(CharacterizationFrames.run("/usr/bin/uname", ["-m"]))),
                ])
            ),
            ("macos", .string(CharacterizationFrames.macOSVersion())),
            (
                "xcode",
                .object([
                    ("DTXcode", infoValue("DTXcode")),
                    ("DTXcodeBuild", infoValue("DTXcodeBuild")),
                    ("DTSDKName", infoValue("DTSDKName")),
                    ("DTSDKBuild", infoValue("DTSDKBuild")),
                    ("DTCompiler", infoValue("DTCompiler")),
                ])
            ),
            (
                "metal_build",
                metalBuild.map { text in
                    .strings(text.split(separator: "\n").map(String.init))
                } ?? .string("not given: TEST_RUNNER_CHARACTERIZATION_FRAMES_METAL_BUILD was not set")
            ),
            ("metal_build_notes", .strings(metalBuildNotes)),
            (
                "source_sha256",
                .object(
                    hashedSources.map { path in
                        let data = try? Data(contentsOf: root.appendingPathComponent(path))
                        return (path, .string(data.map(CharacterizationFrames.sha256) ?? "unreadable"))
                    })
            ),
            (
                "gzip",
                .object([
                    ("command", .string("/usr/bin/gzip -n -9")),
                    ("version", .string(CharacterizationFrames.run("/usr/bin/gzip", ["--version"]))),
                ])
            ),
            (
                "summary",
                .object([
                    ("cases", .int(caseCount)),
                    ("byte_exact_cases", .int(exact)),
                    ("not_byte_exact_cases", .int(caseCount - exact)),
                    ("files", .int(sorted.count + 1)),
                    ("plane_gz_bytes", .int(planeBytes)),
                    ("input_gz_bytes", .int(inputBytes)),
                    ("bytes_without_manifest", .int(total)),
                ])
            ),
            ("not_covered", .strings(notCovered)),
            (
                "files",
                .array(
                    sorted.map { file in
                        .object([
                            ("name", .string(file.name)),
                            ("bytes", .int(file.data.count)),
                            ("sha256", .string(CharacterizationFrames.sha256(file.data))),
                        ])
                    })
            ),
        ])
    }
}

// MARK: - Constants

private let referenceCommit = "7679183f8322955e546339a03a7a5fa9b5398924"

private let generatorFiles = [
    "Tests/OpenLensTests/Characterization/CharacterizationFramesTests.swift",
    "Tests/OpenLensTests/Characterization/CharacterizationFramesSupport.swift",
]

private let regenerateCommands = [
    "git -C <OpenCamraHub> worktree add <worktree> <swift_commit>; cd <worktree>",
    "xcodebuild build-for-testing -project OpenLens.xcodeproj -scheme OpenLens -destination 'platform=macOS' "
        + "-derivedDataPath <derived data, a new empty folder so that Shaders.metal is compiled and logged> "
        + "CODE_SIGNING_ALLOWED=NO > <build.log>",
    "awk '/^(CompileMetalFile|MetalLink) .*in target .OpenLensTests./ { getline; getline; print }' <build.log> "
        + "| sed -E -e 's#^ +##' -e 's#[^ ]*/Metal[.]xctoolchain/usr/bin/metal#$(METAL)#g' "
        + "-e 's#(-[IF])?/[^ ]*/(Build|Index[.]noindex)/#\\1$(DERIVED_DATA)/\\2/#g' "
        + "-e 's#/[^ ]*/SDKs/#$(SDKS)/#g' -e 's#/[^ ]*/Sources/#$(SRCROOT)/Sources/#g' > <metal-build.txt>; "
        + "{ xcrun metal --version | head -1; xcrun --find metal | grep -oE 'MetalToolchain-v[0-9]+([.][0-9]+)*'; } "
        + ">> <metal-build.txt>",
    "TEST_RUNNER_CHARACTERIZATION_FRAMES_OUT=<empty folder> TEST_RUNNER_CHARACTERIZATION_SWIFT_COMMIT=$(git rev-parse "
        + "HEAD) TEST_RUNNER_CHARACTERIZATION_FRAMES_METAL_BUILD=<metal-build.txt> xcodebuild test-without-building "
        + "-project OpenLens.xcodeproj -scheme OpenLens -destination 'platform=macOS' -derivedDataPath <derived data> "
        + "CODE_SIGNING_ALLOWED=NO -only-testing:OpenLensTests/CharacterizationFramesTests",
]

private let metalBuildNotes = [
    "The frames are rendered by the test bundle's default.metallib (VideoRenderer resolves the library from "
        + "the bundle that owns the class), built by the OpenLens scheme's test action in the Debug "
        + "configuration: MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE (-gline-tables-only -frecord-sources) and "
        + "MTL_FAST_MATH = YES (-fmetal-math-mode=fast -fmetal-math-fp32-functions=fast).",
    "The Release configuration, which the app ships with, has MTL_ENABLE_DEBUG_INFO = NO and MTL_FAST_MATH = "
        + "YES (xcodebuild -showBuildSettings); it was not rendered here.",
    "metal_build lists the compile then link command of target OpenLensTests, with machine paths replaced by "
        + "$(METAL), $(DERIVED_DATA), $(SDKS) and $(SRCROOT), then `metal --version` and the toolchain asset.",
    "No hash of default.metallib is recorded: with -frecord-sources and debug info it embeds the derived data "
        + "and source paths, so two clean builds in different folders give different metallib bytes. Two such "
        + "builds gave identical planes.",
]

private let conventions = [
    "Integers are JSON numbers. A binary64 value is {\"f64\": 16 hex digits of its IEEE 754 bit pattern, \"dec\": "
        + "Swift's description}; a binary32 value (Swift Float, what the shader receives) is {\"f32\": 8 hex "
        + "digits, \"dec\"}. The bit pattern is authoritative. CGRect is {x, y, w, h} in binary64; a float4 "
        + "uniform is {x, y, z, w} in binary32.",
    "Every plane, input or output, is stored with its rows packed (width * bytes_per_pixel bytes per row, "
        + "CoreVideo's padding dropped), compressed with /usr/bin/gzip -n -9. `sha256` is the SHA-256 of the "
        + "packed bytes, `file_sha256` that of the .gz file.",
    "Output plane Y: 1920x1080, 1 byte per pixel. Output plane CbCr: 960x540, 2 bytes per sample, Cb then Cr. "
        + "Both are the planes of the 420v buffer the renderer returned.",
    "Normalised rectangles have a top-left origin, x right, y down (CropGeometry, OverlayTexture, BackgroundImage).",
    "Each case's `frame` is the complete input of VideoRenderer.Frame; `derived` is what the generator computed "
        + "from it by reading VideoRenderer.encode, for convenience. Nothing in `derived` was read back from the "
        + "renderer.",
    "Each input lists its formula; the stored bytes are the authority when the two disagree, and the generator "
        + "checks that CoreVideo holds exactly these bytes before rendering. Input pixel buffers are made with "
        + "CVPixelBufferCreate (IOSurface-backed, Metal-compatible) and the generator sets no attachment on them.",
    "determinism.repeat_same_renderer compares the case rendered twice in a row by one VideoRenderer. "
        + "determinism.fresh_renderer_reverse_order compares it with a second VideoRenderer created afterwards that "
        + "renders every case in reverse order. byte_exact is true when both are identical. Two processes are "
        + "compared outside the generator by the SHA-256 of two runs.",
    "Attachments are listed as CVBufferCopyAttachments returns them for each mode, values described as text; "
        + "checked_keys gives, for each CVImageBuffer colour or geometry key, whether it is present.",
]

private let notCovered = [
    "The preview path (renderToDrawable, openlens_fragment_biplanar and openlens_fragment_bgra into a "
        + "CAMetalDrawable): needs a CAMetalLayer drawable; only the NV12 output path is rendered.",
    "Vision segmentation (PersonSegmenter.mask) and AVPlayer decoding (BackgroundVideo): out of scope; the mask "
        + "and the video frame are synthetic inputs.",
    "OverlayLoader's CGImage decode: the overlay and background textures are uploaded from the stored bytes "
        + "with MTLTexture.replace, as OverlayLoader does after decoding.",
    "The camera extension's copy of IdleFrameRenderer: not compiled into the test target (only the app's copy is).",
    "The Release metallib: the test bundle is built in Debug.",
]
