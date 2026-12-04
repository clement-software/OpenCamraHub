import AVFoundation
import CoreGraphics
import Foundation
import Network

private typealias J = CharacterizationVectors.JSON
private typealias File = CharacterizationVectors.File

extension CharacterizationVectors {
    /// The vectors, one file per domain. Every input is a value the Swift code
    /// was really called with, and every output is what it returned: nothing
    /// here computes an expected value of its own.
    enum Domains {
        @MainActor
        static func all() -> [CharacterizationVectors.File] {
            [
                cropGeometry(), cropAnimator(), overlayGeometry(), imageAdjustments(), keyLightState(),
                numberFieldValue(), releaseCheck(), pipelineGating(), backgroundGeometry(), matteSettings(),
                blendRow(), nalUnits(), keyLightAddress(), discoveryRetry(), captureFormat(),
            ]
        }
    }
}

// MARK: - Shared helpers

extension CharacterizationVectors.Domains {
    private static func crop(_ x: CGFloat, _ y: CGFloat, _ zoom: CGFloat) -> CropState {
        CropState(center: CGPoint(x: x, y: y), zoom: zoom)
    }

    private static func state(_ state: CropState) -> J {
        .object([("center", .point(state.center)), ("zoom", .cg(state.zoom))])
    }

    private static func range(_ range: ClosedRange<Double>) -> J {
        .object([("lower", .f64(range.lowerBound)), ("upper", .f64(range.upperBound))])
    }

    private static func range(_ range: ClosedRange<Int>) -> J {
        .object([("lower", .int(range.lowerBound)), ("upper", .int(range.upperBound))])
    }

    /// Deterministic pseudo-random numbers, so generated inputs are the same
    /// on every run without being written by hand.
    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }
}

// MARK: - CropGeometry

extension CharacterizationVectors.Domains {
    private static func cropGeometry() -> File {
        let source = "Sources/OpenLensShared/CropGeometry.swift"
        let wide: CGFloat = 16.0 / 9
        let aspects: [CGFloat] = [
            -1, -0.0, 0, 1e-300, 0.5, 9.0 / 16, 0.75, 1, 4.0 / 3, 1.6, 16.0 / 9, 2, 21.0 / 9, 32.0 / 9, 1e300,
            .infinity, .nan,
        ]
        var baseSize: [J] = []
        for sourceAspect in aspects {
            for outputAspect in aspects {
                let size = CropGeometry.baseSize(sourceAspect: sourceAspect, outputAspect: outputAspect)
                baseSize.append(
                    .vector(
                        [("sourceAspect", .cg(sourceAspect)), ("outputAspect", .cg(outputAspect))],
                        .size(size)))
            }
        }

        let centers = [
            CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.25, y: 0.75),
            CGPoint(x: 0.1, y: 0.9), CGPoint(x: -0.5, y: 1.5), CGPoint(x: 0.5, y: 0),
            CGPoint(x: .nan, y: 0.5),
            CGPoint(x: 0.5, y: CGFloat.infinity),
        ]
        let zooms: [CGFloat] = [-1, 0, 0.5, 1, 1.5, 2, 4, 8, 8.5, 100, .infinity, .nan]
        let rectAspects: [(CGFloat, CGFloat)] = [
            (wide, wide), (4.0 / 3, wide), (21.0 / 9, wide), (9.0 / 16, wide), (0, wide), (wide, .nan),
        ]
        var rects: [J] = []
        for (sourceAspect, outputAspect) in rectAspects {
            for center in centers {
                for zoom in zooms {
                    let input = CropState(center: center, zoom: zoom)
                    let rect = CropGeometry.rect(
                        for: input, sourceAspect: sourceAspect, outputAspect: outputAspect)
                    rects.append(
                        .vector(
                            [
                                ("state", state(input)), ("sourceAspect", .cg(sourceAspect)),
                                ("outputAspect", .cg(outputAspect)),
                            ],
                            .rect(rect)
                        ))
                }
            }
        }

        let zoomValues: [CGFloat] = [
            -.infinity, -1, -0.0, 0, 0.5, CGFloat(1).nextDown, 1, CGFloat(1).nextUp, 2, 7.999,
            CGFloat(8).nextDown, 8,
            CGFloat(8).nextUp, 100, .infinity, .nan,
        ]
        let clampZoom = zoomValues.map { J.vector([("zoom", .cg($0))], .cg(CropGeometry.clampZoom($0))) }

        let points = [
            CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.1, y: 0.95),
            CGPoint(x: -1, y: 2), CGPoint(x: CGFloat.nan, y: .nan),
            CGPoint(x: CGFloat.infinity, y: -.infinity),
        ]
        let sizes = [
            CGSize(width: 0, height: 0), CGSize(width: 0.25, height: 0.5), CGSize(width: 0.5625, height: 1),
            CGSize(width: 1, height: 0.5625), CGSize(width: CGFloat(1).nextDown, height: CGFloat(1).nextUp),
            CGSize(width: 2, height: 3), CGSize(width: -0.5, height: -0.5),
            CGSize(width: CGFloat.nan, height: 0.5),
            CGSize(width: 0.5, height: CGFloat.infinity),
        ]
        var clampCenter: [J] = []
        for size in sizes {
            for point in points {
                clampCenter.append(
                    .vector(
                        [("center", .point(point)), ("size", .size(size))],
                        .point(CropGeometry.clampCenter(point, size: size))))
            }
        }

        let states = [
            CropState.identity, crop(0.3, 0.6, 2), crop(0.1, 0.1, 4), crop(0.9, 0.5, 8), crop(0.5, 0.5, 0),
            crop(0.5, 0.5, .nan),
        ]
        let newZooms: [CGFloat] = [0.5, 1, 1.25, 4, 8, 16, .nan]
        let anchors = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.2, y: 0.8), CGPoint(x: -0.1, y: 1.2),
        ]
        // The last pair underflows the base width to 0, the only way to reach
        // the zero-size fallback in `zooming`.
        let zoomingAspects: [(CGFloat, CGFloat)] = [(wide, wide), (4.0 / 3, wide), (1e305, 1e-20)]
        var zooming: [J] = []
        for (sourceAspect, outputAspect) in zoomingAspects {
            for input in states {
                for newZoom in newZooms {
                    for anchor in anchors {
                        let result = CropGeometry.zooming(
                            input, to: newZoom, anchor: anchor, sourceAspect: sourceAspect,
                            outputAspect: outputAspect)
                        zooming.append(
                            .vector(
                                [
                                    ("state", state(input)), ("newZoom", .cg(newZoom)),
                                    ("anchor", .point(anchor)),
                                    ("sourceAspect", .cg(sourceAspect)), ("outputAspect", .cg(outputAspect)),
                                ],
                                state(result)
                            ))
                    }
                }
            }
        }

        let deltas = [
            CGSize(width: 0, height: 0), CGSize(width: 0.1, height: -0.1), CGSize(width: -1, height: 1),
            CGSize(width: 0.0001, height: 0), CGSize(width: CGFloat.nan, height: 0),
            CGSize(width: CGFloat.infinity, height: 0),
        ]
        var panning: [J] = []
        for (sourceAspect, outputAspect) in [(wide, wide), (4.0 / 3, wide), (9.0 / 16, wide)] {
            for input in states {
                for delta in deltas {
                    let result = CropGeometry.panning(
                        input, by: delta, sourceAspect: sourceAspect, outputAspect: outputAspect)
                    panning.append(
                        .vector(
                            [
                                ("state", state(input)), ("delta", .size(delta)),
                                ("sourceAspect", .cg(sourceAspect)),
                                ("outputAspect", .cg(outputAspect)),
                            ],
                            state(result)
                        ))
                }
            }
        }

        let sourcePixels = [
            CGSize(width: 3840, height: 2160), CGSize(width: 1920, height: 1080),
            CGSize(width: 1280, height: 720),
            CGSize(width: 4096, height: 2160), CGSize(width: 1440, height: 1080),
            CGSize(width: 640, height: 480),
            CGSize(width: 1080, height: 1920), CGSize(width: 4032, height: 3024), CGSize(width: 1, height: 1),
            CGSize(width: 0, height: 1080), CGSize(width: -1, height: 1),
            CGSize(width: CGFloat.nan, height: 1080),
            CGSize(width: CGFloat.infinity, height: 1080),
        ]
        let outputPixels = [
            CGSize(width: 1920, height: 1080), CGSize(width: 1280, height: 720),
            CGSize(width: 1080, height: 1080),
            CGSize(width: 1080, height: 1920), CGSize(width: 0, height: 0),
        ]
        var lossless: [J] = []
        for output in outputPixels {
            for sourceSize in sourcePixels {
                let limit = CropGeometry.losslessZoomLimit(
                    sourcePixelSize: sourceSize, outputPixelSize: output)
                lossless.append(
                    .vector(
                        [("sourcePixelSize", .size(sourceSize)), ("outputPixelSize", .size(output))],
                        .cg(limit)))
            }
        }

        let froms = [CropState.identity, crop(0.2, 0.8, 2), crop(0.5, 0.5, 0), crop(0.5, 0.5, -2)]
        let tos = [CropState.identity, crop(0.8, 0.2, 8), crop(0.5, 0.5, 0), crop(0.3, 0.3, .infinity)]
        let ts: [CGFloat] = [-1, -0.0, 0, 0.25, 0.5, 1, 2, .nan]
        var interpolate: [J] = []
        for from in froms {
            for to in tos {
                for t in ts {
                    let result = CropGeometry.interpolate(from: from, to: to, t: t)
                    interpolate.append(
                        .vector([("from", state(from)), ("to", state(to)), ("t", .cg(t))], state(result)))
                }
            }
        }

        return File(
            name: "crop-geometry.json",
            notes: [
                "CropState is {center: CGPoint, zoom}. Normalised source space, origin top-left, y down.",
                "Cases are the Cartesian product of the listed inputs, outer loop first as written in the generator.",
            ],
            constants: [
                ("minZoom", .cg(CropGeometry.minZoom)), ("maxZoom", .cg(CropGeometry.maxZoom)),
                ("identity", state(.identity)), ("defaultInit", state(CropState())),
            ],
            functions: [
                .function(
                    "CropGeometry.baseSize(sourceAspect:outputAspect:)", source: "\(source):36-44",
                    cases: baseSize),
                .function(
                    "CropGeometry.rect(for:sourceAspect:outputAspect:)", source: "\(source):47-62",
                    cases: rects),
                .function("CropGeometry.clampZoom(_:)", source: "\(source):64-66", cases: clampZoom),
                .function("CropGeometry.clampCenter(_:size:)", source: "\(source):73-79", cases: clampCenter),
                .function(
                    "CropGeometry.zooming(_:to:anchor:sourceAspect:outputAspect:)",
                    source: "\(source):83-108",
                    cases: zooming),
                .function(
                    "CropGeometry.panning(_:by:sourceAspect:outputAspect:)", source: "\(source):111-122",
                    cases: panning),
                .function(
                    "CropGeometry.losslessZoomLimit(sourcePixelSize:outputPixelSize:)",
                    source: "\(source):128-140",
                    cases: lossless),
                .function(
                    "CropGeometry.interpolate(from:to:t:)", source: "\(source):144-154", cases: interpolate),
            ]
        )
    }
}

// MARK: - CropAnimator

extension CharacterizationVectors.Domains {
    private static func cropAnimator() -> File {
        let source = "Sources/OpenLensShared/CropAnimator.swift"
        let standard = CropAnimator()
        let sixty = 1.0 / 60
        let thirty = 1.0 / 30
        let target = crop(0.3, 0.6, 4)
        let runs: [(name: String, from: CropState, to: CropState, timeConstant: Double, steps: [Double])] = [
            ("glide at 60 fps", .identity, target, 0.09, Array(repeating: sixty, count: 90)),
            ("glide at 30 fps", .identity, target, 0.09, Array(repeating: thirty, count: 45)),
            ("zoom out and pan", crop(0.8, 0.2, 8), .identity, 0.09, Array(repeating: sixty, count: 60)),
            (
                "irregular frame times", .identity, crop(0.7, 0.4, 2.5), 0.09,
                [0.016, 0.033, 0.001, 0.25, 0.008, 0.1, 1, 0.016, 0.5, 0.016]
            ),
            ("non-positive and NaN dt", .identity, target, 0.09, [0, -0.016, -0.0, -.infinity, .nan, sixty]),
            ("infinite dt", .identity, target, 0.09, [.infinity, sixty]),
            ("huge dt", .identity, target, 0.09, [1e308, sixty]),
            ("smallest dt", .identity, target, 0.09, [.leastNonzeroMagnitude, sixty]),
            ("time constant 0", .identity, target, 0, Array(repeating: sixty, count: 5)),
            ("time constant negative", .identity, target, -1, Array(repeating: sixty, count: 3)),
            ("time constant below the floor", .identity, target, 0.0005, Array(repeating: sixty, count: 3)),
            ("time constant at the floor", .identity, target, 0.001, Array(repeating: sixty, count: 3)),
            ("time constant NaN", .identity, target, .nan, Array(repeating: sixty, count: 3)),
            ("time constant infinite", .identity, target, .infinity, Array(repeating: sixty, count: 3)),
            ("time constant 1 s", .identity, target, 1, Array(repeating: thirty, count: 30)),
            ("target within epsilon in x", .identity, crop(0.5001, 0.5, 1), 0.09, [sixty, sixty]),
            ("target 0.0002 away in x", .identity, crop(0.5 + 0.0002, 0.5, 1), 0.09, [sixty, sixty, sixty]),
            ("target 0.00021 away in x", .identity, crop(0.50021, 0.5, 1), 0.09, [sixty, sixty, sixty]),
            (
                "target exp(0.0002) away in zoom", .identity, crop(0.5, 0.5, CGFloat(exp(Double(0.0002)))),
                0.09,
                [sixty, sixty, sixty]
            ),
            ("current zoom 0", crop(0.5, 0.5, 0), .identity, 0.09, [sixty, sixty, sixty]),
            ("target zoom 0", .identity, crop(0.5, 0.5, 0), 0.09, [sixty, sixty, sixty]),
            ("target x NaN", .identity, crop(.nan, 0.5, 1), 0.09, [sixty, sixty]),
            ("already settled", target, target, 0.09, [sixty, sixty]),
        ]
        var advance: [J] = []
        for run in runs {
            var animator = CropAnimator(state: run.from, timeConstant: run.timeConstant)
            animator.target = run.to
            let settledBefore = animator.isSettled
            var trace: [J] = []
            for deltaTime in run.steps {
                let returned = animator.advance(deltaTime: deltaTime)
                trace.append(
                    .object([
                        ("returned", state(returned)), ("current", state(animator.current)),
                        ("settled", .bool(animator.isSettled)),
                    ]))
            }
            advance.append(
                .vector(
                    [
                        ("name", .string(run.name)), ("state", state(run.from)), ("target", state(run.to)),
                        ("timeConstant", .f64(run.timeConstant)),
                        ("deltaTimes", .array(run.steps.map(J.f64))),
                    ],
                    .object([("settledBefore", .bool(settledBefore)), ("steps", .array(trace))])
                ))
        }

        let pairs: [(CropState, CropState)] = [
            (.identity, .identity),
            (.identity, crop(0.5001, 0.5, 1)),
            (.identity, crop(0.5 + 0.0002, 0.5, 1)),
            (.identity, crop(0.50019, 0.5, 1)),
            (.identity, crop(0.50021, 0.5, 1)),
            (.identity, crop(0.5, 0.4999, 1)),
            (.identity, crop(0.5, 0.5 - 0.0002, 1)),
            (.identity, crop(0.5, 0.5, 1.0001)),
            (.identity, crop(0.5, 0.5, CGFloat(exp(Double(0.0002))))),
            (.identity, crop(0.5, 0.5, CGFloat(exp(Double(0.00019))))),
            (.identity, crop(0.5, 0.5, CGFloat(exp(Double(-0.00021))))),
            (.identity, crop(0.5, 0.5, 0)),
            (.identity, crop(0.5, 0.5, -1)),
            (.identity, crop(.nan, 0.5, 1)),
            (.identity, crop(0.5, 0.5, .infinity)),
            (crop(0.5, 0.5, 0), crop(0.5, 0.5, 0)),
            (crop(0.2, 0.2, 8), crop(0.2, 0.2, 8)),
            (crop(0.2, 0.2, 8), crop(0.2, 0.2, 8.001)),
            (crop(0.2, 0.2, 8), crop(0.2, 0.2, 8.0016)),
        ]
        let settled = pairs.map { current, target -> J in
            var animator = CropAnimator(state: current)
            animator.target = target
            return .vector(
                [("current", state(current)), ("target", state(target))], .bool(animator.isSettled))
        }

        var snapping = CropAnimator(state: .identity)
        snapping.target = target
        let snapTo = crop(0.6, 0.4, 2)
        snapping.snap(to: snapTo)
        let afterSnap = J.object([
            ("current", state(snapping.current)), ("target", state(snapping.target)),
            ("settled", .bool(snapping.isSettled)),
            ("advancedOneFrame", state(snapping.advance(deltaTime: sixty))),
        ])
        let snap = J.vector(
            [("state", state(.identity)), ("target", state(target)), ("snapTo", state(snapTo))], afterSnap)

        return File(
            name: "crop-animator.json",
            notes: [
                "advance: each run builds CropAnimator(state:timeConstant:), sets target, then calls"
                    + " advance(deltaTime:) once per entry of deltaTimes, recording the returned state, current"
                    + " and isSettled after each call.",
                "isSettled: CropAnimator(state: current) with target assigned afterwards.",
                "The epsilon (0.0002) is private: it is observable only through isSettled.",
            ],
            constants: [
                ("defaultTimeConstant", .f64(standard.timeConstant)),
                ("defaultState", state(standard.current)),
                ("defaultTarget", state(standard.target)),
            ],
            functions: [
                .function("CropAnimator.advance(deltaTime:)", source: "\(source):39-49", cases: advance),
                .function("CropAnimator.isSettled", source: "\(source):27-31", cases: settled),
                .function("CropAnimator.snap(to:)", source: "\(source):34-37", cases: [snap]),
            ]
        )
    }
}

// MARK: - OverlayGeometry

extension CharacterizationVectors.Domains {
    private static func hitName(_ hit: OverlayHit) -> String {
        switch hit {
        case .none: return "none"
        case .body: return "body"
        case .corner(let corner): return "corner.\(corner)"
        }
    }

    /// Coordinates on and one ULP either side of every edge and every corner
    /// radius boundary, plus the middle and a point well outside.
    private static func probes(_ low: CGFloat, _ high: CGFloat, _ radius: CGFloat) -> [CGFloat] {
        var values: [CGFloat] = [low - 0.1, (low + high) / 2, high + 0.1]
        for edge in [low, high] {
            for offset in [-radius, 0, radius] {
                let value = edge + offset
                values += [value.nextDown, value, value.nextUp]
            }
        }
        var seen = Set<UInt64>()
        return values.sorted().filter { seen.insert(Double($0).bitPattern).inserted }
    }

    private static func overlayGeometry() -> File {
        let source = "Sources/OpenLens/Model/OverlayGeometry.swift"
        let dyadic = CGRect(x: 0.5, y: 0.25, width: 0.25, height: 0.125)
        let flipped = CGRect(x: 0.75, y: 0.375, width: -0.25, height: -0.125)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

        let hitConfigurations: [(CGRect, CGSize)] = [
            (dyadic, CGSize(width: 0.03125, height: 0.0625)),
            (CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2), CGSize(width: 0.02, height: 0.03)),
            (CGRect(x: 0.5, y: 0.5, width: 0.02, height: 0.01), CGSize(width: 0.03, height: 0.03)),
            (CGRect(x: 0.5, y: 0.5, width: 0, height: 0), CGSize(width: 0, height: 0)),
            (flipped, CGSize(width: 0.03125, height: 0.0625)),
        ]
        var hits: [J] = []
        for (rect, radius) in hitConfigurations {
            var points: [CGPoint] = []
            for y in probes(rect.minY, rect.maxY, radius.height) {
                for x in probes(rect.minX, rect.maxX, radius.width) {
                    points.append(CGPoint(x: x, y: y))
                }
            }
            hits.append(hitCase(rect: rect, radius: radius, points: points))
        }
        let negativeRadiusPoints = [
            CGPoint(x: 0.5, y: 0.25), CGPoint(x: 0.75, y: 0.375), CGPoint(x: 0.625, y: 0.3125),
            CGPoint(x: 0.4, y: 0.1),
        ]
        hits.append(
            hitCase(rect: dyadic, radius: CGSize(width: -0.01, height: -0.01), points: negativeRadiusPoints))

        var positions: [J] = []
        for rect in [dyadic, flipped, unit] {
            for corner in OverlayCorner.allCases {
                positions.append(
                    .vector(
                        [("corner", .string("\(corner)")), ("rect", .rect(rect))],
                        .point(OverlayGeometry.position(of: corner, in: rect))))
            }
        }
        let opposite = OverlayCorner.allCases.map {
            J.vector([("corner", .string("\($0)"))], .string("\(OverlayGeometry.opposite($0))"))
        }

        let movedRects = [
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2), CGRect(x: 0.7, y: 0.8, width: 0.3, height: 0.2),
            unit,
            CGRect(x: 0, y: 0, width: 1.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: -0.2, height: -0.2),
            CGRect(x: 0.2, y: 0.2, width: 0, height: 0),
        ]
        let deltas = [
            CGSize(width: 0, height: 0), CGSize(width: 0.05, height: -0.05), CGSize(width: 1, height: 1),
            CGSize(width: -1, height: -1), CGSize(width: 0.6, height: 0),
            CGSize(width: CGFloat.nan, height: 0),
            CGSize(width: CGFloat.infinity, height: -.infinity),
        ]
        var moved: [J] = []
        for rect in movedRects {
            for delta in deltas {
                moved.append(
                    .vector(
                        [("rect", .rect(rect)), ("delta", .size(delta))],
                        .rect(OverlayGeometry.moved(rect, by: delta))))
            }
        }

        let resizeRects = [
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2), dyadic,
            CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2),
            CGRect(x: 0.1, y: 0.1, width: 0.04, height: 0.0225),
            CGRect(x: 0.2, y: 0.2, width: 0, height: 0.1),
            CGRect(x: 0.3, y: 0.3, width: -0.2, height: -0.1),
        ]
        let targets = [
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.95, y: 0.05),
            CGPoint(x: 0.05, y: 0.95), CGPoint(x: 0.41, y: 0.31), CGPoint(x: -1, y: 2),
            CGPoint(x: CGFloat.nan, y: 0.5),
        ]
        var resized: [J] = []
        for rect in resizeRects {
            for corner in OverlayCorner.allCases {
                for point in targets {
                    resized.append(
                        .vector(
                            [
                                ("rect", .rect(rect)), ("corner", .string("\(corner)")),
                                ("point", .point(point)),
                            ],
                            .rect(OverlayGeometry.resized(rect, corner: corner, to: point))))
                }
            }
        }

        let scaleRects = [
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2), CGRect(x: 0.8, y: 0.8, width: 0.2, height: 0.1),
            unit,
            CGRect(x: 0.2, y: 0.2, width: 0, height: 0.1), CGRect(x: 0.3, y: 0.3, width: -0.2, height: -0.1),
        ]
        let widths: [CGFloat] = [0, 0.01, 0.04, 0.0399, 0.1, 0.5, 1, 2, .nan, -1, .infinity]
        var scaled: [J] = []
        for rect in scaleRects {
            for width in widths {
                scaled.append(
                    .vector(
                        [("rect", .rect(rect)), ("width", .cg(width))],
                        .rect(OverlayGeometry.scaled(rect, toWidth: width))))
            }
        }

        let fitRects = [
            CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2),
            CGRect(x: 0.4, y: 0.4, width: 0.01, height: 0.01), unit,
            CGRect(x: 0.7, y: 0.7, width: 0.5, height: 0.5),
        ]
        let pixelSizes = [
            CGSize(width: 100, height: 100), CGSize(width: 1920, height: 1080),
            CGSize(width: 1080, height: 1920),
            CGSize(width: 4000, height: 100), CGSize(width: 100, height: 4000), CGSize(width: 0, height: 100),
            CGSize(width: -1, height: 1), CGSize(width: CGFloat.nan, height: 1),
        ]
        let outputAspects: [CGFloat] = [16.0 / 9, 1, 0, -1, .nan]
        var fitted: [J] = []
        for rect in fitRects {
            for pixelSize in pixelSizes {
                for outputAspect in outputAspects {
                    fitted.append(
                        .vector(
                            [
                                ("rect", .rect(rect)), ("pixelSize", .size(pixelSize)),
                                ("outputAspect", .cg(outputAspect)),
                            ],
                            .rect(
                                OverlayGeometry.fitted(rect, pixelSize: pixelSize, outputAspect: outputAspect)
                            )))
                }
            }
        }

        return File(
            name: "overlay-geometry.json",
            notes: [
                "Normalised output space, origin top-left. OverlayHit is written as none, body or corner.<name>.",
                "hit: one case per rect and radius; out[i] is the hit for in.points[i]. Points sit on, and one ULP"
                    + " either side of, every edge and every edge +/- radius.",
                "CGRect.minX/maxX/width are CoreGraphics' standardised values: the flipped rects record what"
                    + " that does to a negative size.",
            ],
            constants: [
                ("minimumWidth", .cg(OverlayGeometry.minimumWidth)),
                ("cornerOrder", .array(OverlayCorner.allCases.map { .string("\($0)") })),
            ],
            functions: [
                .function(
                    "OverlayGeometry.hit(point:in:cornerRadius:)", source: "\(source):33-43", cases: hits),
                .function("OverlayGeometry.position(of:in:)", source: "\(source):45-52", cases: positions),
                .function("OverlayGeometry.opposite(_:)", source: "\(source):55-62", cases: opposite),
                .function("OverlayGeometry.moved(_:by:)", source: "\(source):69-74", cases: moved),
                .function(
                    "OverlayGeometry.resized(_:corner:to:)", source: "\(source):84-105", cases: resized),
                .function("OverlayGeometry.scaled(_:toWidth:)", source: "\(source):108-120", cases: scaled),
                .function(
                    "OverlayGeometry.fitted(_:pixelSize:outputAspect:)", source: "\(source):130-143",
                    cases: fitted),
            ]
        )
    }

    private static func hitCase(rect: CGRect, radius: CGSize, points: [CGPoint]) -> J {
        .vector(
            [
                ("rect", .rect(rect)), ("cornerRadius", .size(radius)),
                ("points", .array(points.map(J.point))),
            ],
            .array(
                points.map {
                    J.string(hitName(OverlayGeometry.hit(point: $0, in: rect, cornerRadius: radius)))
                })
        )
    }
}

// MARK: - ImageAdjustments

extension CharacterizationVectors.Domains {
    private static func coefficients(_ value: ImageAdjustments) -> J {
        .object([
            ("exposureGain", .f64(value.exposureGain)), ("blackLevel", .f64(value.blackLevel)),
            ("whiteLevel", .f64(value.whiteLevel)), ("levelsGain", .f64(value.levelsGain)),
            ("midtoneExponent", .f64(value.midtoneExponent)), ("contrastAmount", .f64(value.contrastAmount)),
            ("saturationGain", .f64(value.saturationGain)),
            ("temperatureShift", .f64(value.temperatureShift)),
            ("tintShift", .f64(value.tintShift)), ("shadowShift", .f64(value.shadowShift)),
            ("highlightShift", .f64(value.highlightShift)), ("isNeutral", .bool(value.isNeutral)),
        ])
    }

    private static func imageAdjustments() -> File {
        let source = "Sources/OpenLensShared/ImageAdjustments.swift"
        let fields: [(String, WritableKeyPath<ImageAdjustments, Double>)] = [
            ("exposure", \.exposure), ("blackPoint", \.blackPoint), ("whitePoint", \.whitePoint),
            ("midtones", \.midtones), ("contrast", \.contrast), ("saturation", \.saturation),
            ("temperature", \.temperature), ("tint", \.tint), ("shadowWarmth", \.shadowWarmth),
            ("highlightWarmth", \.highlightWarmth),
        ]
        let values: [Double] = [
            -.infinity, -1e308, -10, -2.5, -2, -1, -0.5, -1.0 / 3, -0.0, 0, 1e-300, 0.1, 0.5, 1, 2, 2.5, 10,
            1e308,
            .infinity, .nan,
        ]
        var single: [J] = []
        for (name, keyPath) in fields {
            for value in values {
                var adjustments = ImageAdjustments()
                adjustments[keyPath: keyPath] = value
                single.append(.vector([(name, .f64(value))], coefficients(adjustments)))
            }
        }

        let levels: [Double] = [-2, -1, 0, 0.5, 1, 2, 2.375, 2.75, 3.75, 4.75, 5, .nan]
        var levelGrid: [J] = []
        for blackPoint in levels {
            for whitePoint in levels {
                let adjustments = ImageAdjustments(blackPoint: blackPoint, whitePoint: whitePoint)
                levelGrid.append(
                    .vector(
                        [("blackPoint", .f64(blackPoint)), ("whitePoint", .f64(whitePoint))],
                        coefficients(adjustments)))
            }
        }

        let combined = [
            ImageAdjustments(
                exposure: 0.5, blackPoint: 0.1, whitePoint: -0.2, midtones: 0.3, contrast: -0.4,
                saturation: 0.6,
                temperature: -0.7, tint: 0.8, shadowWarmth: -0.9, highlightWarmth: 1),
            ImageAdjustments(
                exposure: -2, blackPoint: -1, whitePoint: -1, midtones: -1, contrast: -1, saturation: -1,
                temperature: -1, tint: -1, shadowWarmth: -1, highlightWarmth: -1),
            ImageAdjustments(
                exposure: 2, blackPoint: 1, whitePoint: 1, midtones: 1, contrast: 1, saturation: 1,
                temperature: 1,
                tint: 1, shadowWarmth: 1, highlightWarmth: 1),
        ]
        let all = combined.map { adjustments in
            J.vector(fields.map { ($0.0, .f64(adjustments[keyPath: $0.1])) }, coefficients(adjustments))
        }

        return File(
            name: "image-adjustments.json",
            notes: [
                "Every field missing from a case's in is 0 (the initialiser's default).",
                "out holds every public coefficient and isNeutral for that ImageAdjustments value.",
                "endPointTravel (0.20) is private: it is observable only through blackLevel and whiteLevel.",
                "Encoding and decoding (the scene format) are not covered here.",
            ],
            constants: [
                ("exposureRange", range(ImageAdjustments.exposureRange)),
                ("unitRange", range(ImageAdjustments.unitRange)),
                ("neutral", coefficients(.neutral)),
            ],
            functions: [
                .function(
                    "ImageAdjustments coefficients, one field set", source: "\(source):103-176", cases: single
                ),
                .function(
                    "ImageAdjustments coefficients, blackPoint x whitePoint", source: "\(source):121-128",
                    cases: levelGrid),
                .function(
                    "ImageAdjustments coefficients, every field set", source: "\(source):103-176", cases: all),
            ]
        )
    }
}

// MARK: - KeyLightState

extension CharacterizationVectors.Domains {
    private static func light(_ state: KeyLightState) -> J {
        .object([
            ("isOn", .bool(state.isOn)), ("brightness", .int(state.brightness)), ("mired", .int(state.mired)),
            ("kelvin", .int(state.kelvin)),
        ])
    }

    private static func keyLightState() -> File {
        let source = "Sources/OpenLensShared/KeyLight.swift"
        let miredInputs = [
            Int.min, -1_000_000, -1, 0, 1, 2, 64, 128, 142, 143, 144, 213, 343, 344, 345, 640, 3200, 16_000,
            80_000,
            400_000, 999_999, 1_000_000, 1_000_001, 1_999_999, 2_000_000, 2_000_001, 2_999_999, 3_000_000,
            Int.max,
        ]
        var kelvinFromMired = miredInputs.map {
            J.vector([("mired", .int($0))], .int(KeyLightState.kelvin(fromMired: $0)))
        }
        let miredSweep = 0...1100
        kelvinFromMired.append(
            .vector(
                [("miredFrom", .int(miredSweep.lowerBound)), ("miredTo", .int(miredSweep.upperBound))],
                .array(miredSweep.map { .int(KeyLightState.kelvin(fromMired: $0)) })))

        let kelvinInputs = [
            Int.min, -1, 0, 1, 2, 128, 640, 2906, 2907, 2908, 3200, 4695, 5000, 6992, 6993, 6994, 6995, 7000,
            7004,
            16_000, 80_000, 400_000, 1_000_000, 2_000_000, 3_000_000, Int.max,
        ]
        var miredFromKelvin = kelvinInputs.map {
            J.vector([("kelvin", .int($0))], .int(KeyLightState.mired(fromKelvin: $0)))
        }
        let kelvinSweep = 0...12_000
        miredFromKelvin.append(
            .vector(
                [("kelvinFrom", .int(kelvinSweep.lowerBound)), ("kelvinTo", .int(kelvinSweep.upperBound))],
                .array(kelvinSweep.map { .int(KeyLightState.mired(fromKelvin: $0)) })))

        let clampBrightness = [Int.min, -1, 0, 1, 50, 99, 100, 101, Int.max].map {
            J.vector([("value", .int($0))], .int(KeyLightState.clampBrightness($0)))
        }
        let clampMired = [Int.min, 0, 142, 143, 144, 213, 343, 344, 345, Int.max].map {
            J.vector([("value", .int($0))], .int(KeyLightState.clampMired($0)))
        }

        var initialiser: [J] = []
        for isOn in [true, false] {
            for brightness in [-5, 0, 20, 100, 150] {
                for mired in [100, 143, 213, 344, 400] {
                    initialiser.append(
                        .vector(
                            [
                                ("isOn", .bool(isOn)), ("brightness", .int(brightness)),
                                ("mired", .int(mired)),
                            ],
                            light(KeyLightState(isOn: isOn, brightness: brightness, mired: mired))))
                }
            }
        }

        let setKelvin = [
            Int.min, -1, 0, 1, 2000, 2906, 2907, 2908, 4695, 5000, 6993, 6994, 7000, 10_000, Int.max,
        ].map { kelvin -> J in
            var state = KeyLightState()
            state.kelvin = kelvin
            return .vector([("kelvin", .int(kelvin))], light(state))
        }
        let getKelvin = [Int.min, -5, 0, 50, 1000, Int.max].map { mired -> J in
            var state = KeyLightState()
            state.mired = mired
            return .vector([("mired", .int(mired))], light(state))
        }

        let device = KeyLightDevice(serialNumber: "", displayName: "", host: "")
        return File(
            name: "key-light-state.json",
            notes: [
                "Sweeps record out[i] for the input from + i.",
                "The kelvin setter cases start from KeyLightState() and assign kelvin; the getter cases assign mired"
                    + " directly, which bypasses the initialiser's clamp.",
                "Codable (the lamp and scene formats) is not covered here.",
            ],
            constants: [
                ("brightnessRange", range(KeyLightState.brightnessRange)),
                ("miredRange", range(KeyLightState.miredRange)),
                ("kelvinRange", range(KeyLightState.kelvinRange)),
                ("defaultState", light(KeyLightState())),
                ("deviceDefaultPort", .int(KeyLightDevice.defaultPort)),
                ("deviceBonjourServiceType", .string(KeyLightDevice.bonjourServiceType)),
                ("deviceDefaultProductName", .string(device.productName)),
                ("deviceDefaultIsManual", .bool(device.isManual)),
            ],
            functions: [
                .function(
                    "KeyLightState.kelvin(fromMired:)", source: "\(source):49-52", cases: kelvinFromMired),
                .function(
                    "KeyLightState.mired(fromKelvin:)", source: "\(source):54-57", cases: miredFromKelvin),
                .function(
                    "KeyLightState.clampBrightness(_:)", source: "\(source):73-75", cases: clampBrightness),
                .function("KeyLightState.clampMired(_:)", source: "\(source):77-79", cases: clampMired),
                .function(
                    "KeyLightState.init(isOn:brightness:mired:)", source: "\(source):16-20",
                    cases: initialiser),
                .function("KeyLightState.kelvin (set)", source: "\(source):66-69", cases: setKelvin),
                .function("KeyLightState.kelvin (get)", source: "\(source):66-69", cases: getKelvin),
            ]
        )
    }
}

// MARK: - NumberFieldValue

extension CharacterizationVectors.Domains {
    private static func numberFieldValue() -> File {
        let source = "Sources/OpenLensShared/NumberFieldValue.swift"
        let texts = [
            "", " ", "\t", "\n", "0", "-0", "+0", "1", "-1", "+1", "42", " 42", "42 ", "\t42\t",
            "\u{00A0}42\u{00A0}",
            "\u{3000}42", "\u{2003}42", "\u{200B}42", "\n42", "42\n", "\r42", "1.5", "1,5", "-1,5", ",5",
            "5,", ".5",
            "5.", ".", ",", "-", "+", "1,000.5", "1.000,5", "1,,5", "1e3", "1E3", "1e+3", "1e-3", "1,5e2",
            "1e", "e3",
            "1e400", "-1e400", "1e-400", "4.9e-324", "2.4e-324", "2.5e-324", "1.7976931348623157e308",
            "1.7976931348623159e308", "0.1", "0,1", "100", "-100", "150", "0x10", "0x1p3", "0X1P-2",
            "0x1.8p1", "0x",
            "inf", "-inf", "+inf", "Inf", "INF", "infinity", "Infinity", "-Infinity", "infinit", "nan", "NaN",
            "NAN",
            "-nan", "+nan", "nan(0x1)", "nan(123)", "snan", "1_000", "\u{FF11}\u{FF12}", "\u{0663}", "1 000",
            "1'000", "12abc", "abc", "0.1.2", "00012", "-.5", "+.5e1", "  -0  ", "1e3.5",
            "99999999999999999999",
            "0.30000000000000004", "1/2", "\u{00BD}", "\u{2212}5",
        ]
        let parse = texts.map { text in
            J.vector([("text", .string(text))], NumberFieldValue.parse(text).map(J.f64) ?? .null)
        }

        let typed: [Double] = [
            -.infinity, -1e308, -150, -100, -50, -1, -0.0, 0, 0.5, 1, 50, 100, 150, .infinity, .nan,
        ]
        let scales: [Double] = [100, 1, 0.01, 0, -1]
        let ranges: [ClosedRange<Double>] = [
            -1...1, -2...2, 0...0.9, 1...1, -Double.infinity...Double.infinity,
        ]
        var clamp: [J] = []
        for range in ranges {
            for scale in scales {
                for value in typed {
                    let result = NumberFieldValue.clamp(value, displayScale: scale, range: range)
                    clamp.append(
                        .vector(
                            [
                                ("typed", .f64(value)), ("displayScale", .f64(scale)),
                                ("range", Self.range(range)),
                            ],
                            .f64(result)))
                }
            }
        }

        return File(
            name: "number-field-value.json",
            notes: ["parse: out is null when Swift returned nil."],
            functions: [
                .function("NumberFieldValue.parse(_:)", source: "\(source):17-21", cases: parse),
                .function(
                    "NumberFieldValue.clamp(_:displayScale:range:)", source: "\(source):25-31", cases: clamp),
            ]
        )
    }
}

// MARK: - ReleaseCheck

extension CharacterizationVectors.Domains {
    private static func releasePayload(
        tag: String? = "\"v0.5.0\"",
        html: String? = "\"https://example.com/releases/tag/v0.5.0\"",
        draft: String? = "false",
        prerelease: String? = "false",
        assets: String? = "[]",
        extra: [String] = []
    ) -> String {
        let members: [(String, String?)] = [
            ("tag_name", tag), ("html_url", html), ("draft", draft), ("prerelease", prerelease),
            ("assets", assets),
        ]
        let written = members.compactMap { key, value in value.map { "\"\(key)\":\($0)" } } + extra
        return "{" + written.joined(separator: ",") + "}"
    }

    private static func releaseAssets(_ names: [String], url: String? = nil) -> String {
        let entries = names.map { name in
            "{\"name\":\"\(name)\",\"browser_download_url\":\(url ?? "\"https://example.com/download/\(name)\"")}"
        }
        return "[" + entries.joined(separator: ",") + "]"
    }

    private static func decodingErrorKind(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound: return "keyNotFound"
        case DecodingError.typeMismatch: return "typeMismatch"
        case DecodingError.valueNotFound: return "valueNotFound"
        case DecodingError.dataCorrupted: return "dataCorrupted"
        default: return "other"
        }
    }

    private static func releaseCheck() -> File {
        let source = "Sources/OpenLens/Update/ReleaseCheck.swift"
        let versions = [
            "", ".", "0", "1", "2", "10", "0.0.0", "0.4.6", "0.5.0", "0.9.3", "0.10.0", "1.0", "1.0.0",
            "1.0.0.0.1",
            "1.", ".1", "1..0", "+1", "-1", " 1", "1 ", "01", "1.10", "1.9", "v1.0", "0.5.0-beta", "1_000",
            "0x10",
            "9223372036854775807", "9223372036854775808", "\u{0661}",
        ]
        var newer: [J] = []
        for candidate in versions {
            for current in versions {
                newer.append(
                    .vector(
                        [("candidate", .string(candidate)), ("current", .string(current))],
                        .bool(ReleaseCheck.isVersion(candidate, newerThan: current))))
            }
        }

        let primary = "OpenLens-v0.5.0-macOS-arm64.dmg"
        let legacy = "OpenLens-0.5.0.dmg"
        let zip = "OpenLens-v0.5.0-macOS-arm64.zip"
        let valid = releasePayload(assets: releaseAssets([legacy, primary, zip]))
        let payloads: [(String, String, String)] = [
            ("primary, legacy and zip", valid, "0.4.6"),
            ("legacy only", releasePayload(assets: releaseAssets([legacy])), "0.4.6"),
            ("zip only", releasePayload(assets: releaseAssets([zip])), "0.4.6"),
            ("no assets", releasePayload(), "0.4.6"),
            ("primary after legacy", releasePayload(assets: releaseAssets([legacy, primary])), "0.4.6"),
            (
                "two primary assets",
                releasePayload(
                    assets:
                        "[{\"name\":\"\(primary)\",\"browser_download_url\":\"https://example.com/first\"},"
                        + "{\"name\":\"\(primary)\",\"browser_download_url\":\"https://example.com/second\"}]"
                ),
                "0.4.6"
            ),
            (
                "asset name in lower case", releasePayload(assets: releaseAssets([primary.lowercased()])),
                "0.4.6"
            ),
            (
                "tag without v", releasePayload(tag: "\"0.5.0\"", assets: releaseAssets([primary, legacy])),
                "0.4.6"
            ),
            (
                "tag with upper-case V", releasePayload(tag: "\"V0.5.0\"", assets: releaseAssets([primary])),
                "0.4.6"
            ),
            ("tag with two v", releasePayload(tag: "\"vv0.5.0\""), "0.4.6"),
            ("tag v alone", releasePayload(tag: "\"v\""), "0.4.6"),
            (
                "tag v+1",
                releasePayload(tag: "\"v+1\"", assets: releaseAssets(["OpenLens-v+1-macOS-arm64.dmg"])), "0"
            ),
            ("draft", releasePayload(draft: "true", assets: releaseAssets([primary])), "0.4.6"),
            ("prerelease", releasePayload(prerelease: "true", assets: releaseAssets([primary])), "0.4.6"),
            ("same version", valid, "0.5.0"),
            ("older release", valid, "0.6.0"),
            ("current version not numeric", valid, "0.4.6-beta"),
            ("current version empty", valid, ""),
            ("0.10.0 against 0.9.3", releasePayload(tag: "\"v0.10.0\""), "0.9.3"),
            (
                "v1 against 0.9.9",
                releasePayload(tag: "\"v1\"", assets: releaseAssets(["OpenLens-v1-macOS-arm64.dmg"])), "0.9.9"
            ),
            ("extra component", releasePayload(tag: "\"v0.4.6.1\""), "0.4.6"),
            ("shorter but equal", releasePayload(tag: "\"v0.5\""), "0.5.0"),
            ("empty object", "{}", "0.4.6"),
            ("top-level array", "[]", "0.4.6"),
            ("not JSON", "nope", "0.4.6"),
            ("empty", "", "0.4.6"),
            ("empty html_url", releasePayload(html: "\"\""), "0.4.6"),
            ("html_url with a space", releasePayload(html: "\"https://example.com/a b\""), "0.4.6"),
            ("html_url not a URL", releasePayload(html: "\"not a url\""), "0.4.6"),
            ("relative html_url", releasePayload(html: "\"releases/tag/v0.5.0\""), "0.4.6"),
            (
                "html_url with escaped slashes", releasePayload(html: "\"https:\\/\\/example.com\\/tag\""),
                "0.4.6"
            ),
            ("html_url non-ASCII", releasePayload(html: "\"https://example.com/caf\u{00E9}\""), "0.4.6"),
            ("empty download URL", releasePayload(assets: releaseAssets([primary], url: "\"\"")), "0.4.6"),
            ("draft as a string", releasePayload(draft: "\"false\""), "0.4.6"),
            ("draft null", releasePayload(draft: "null"), "0.4.6"),
            ("draft as 0", releasePayload(draft: "0"), "0.4.6"),
            ("assets null", releasePayload(assets: "null"), "0.4.6"),
            ("prerelease missing", releasePayload(prerelease: nil), "0.4.6"),
            ("tag_name a number", releasePayload(tag: "5"), "0.4.6"),
            ("unknown fields", releasePayload(extra: ["\"name\":\"x\"", "\"body\":null"]), "0.4.6"),
            ("tag_name v0.5.0 then v0.1.0", releasePayload(extra: ["\"tag_name\":\"v0.1.0\""]), "0.4.6"),
            (
                "tag_name v0.1.0 then v0.5.0", "{\"tag_name\":\"v0.1.0\"," + releasePayload().dropFirst(),
                "0.4.6"
            ),
            ("byte order mark", "\u{FEFF}" + valid, "0.4.6"),
        ]
        let update = payloads.map { name, payload, current -> J in
            let output: J
            do {
                if let found = try ReleaseCheck.update(
                    fromLatestRelease: Data(payload.utf8), currentVersion: current)
                {
                    output = .object([
                        ("result", .string("update")), ("version", .string(found.version)),
                        ("downloadURL", .string(found.downloadURL.absoluteString)),
                        ("releaseURL", .string(found.releaseURL.absoluteString)),
                    ])
                } else {
                    output = .object([("result", .string("none"))])
                }
            } catch {
                output = .object([
                    ("result", .string("throws")), ("error", .string(decodingErrorKind(error))),
                ])
            }
            return .vector(
                [
                    ("name", .string(name)), ("payload", .string(payload)),
                    ("currentVersion", .string(current)),
                ],
                output)
        }

        return File(
            name: "release-check.json",
            notes: [
                "update: payload is passed as its UTF-8 bytes. out.result is update, none (nil) or throws; error is"
                    + " the DecodingError case, informative only.",
                "URLs are written as URL.absoluteString after JSONDecoder's URL decoding.",
            ],
            constants: [("latestReleaseURL", .string(ReleaseCheck.latestReleaseURL.absoluteString))],
            functions: [
                .function("ReleaseCheck.isVersion(_:newerThan:)", source: "\(source):40-54", cases: newer),
                .function(
                    "ReleaseCheck.update(fromLatestRelease:currentVersion:)", source: "\(source):21-36",
                    cases: update),
            ]
        )
    }
}

// MARK: - PipelineGating

extension CharacterizationVectors.Domains {
    private static func pipelineGating() -> File {
        let source = "Sources/OpenLens/Model/PipelineGating.swift"
        var needsCamera: [J] = []
        for isPaused in [false, true] {
            for isStreaming in [false, true] {
                for previewWanted in [false, true] {
                    let result = PipelineGating.needsCamera(
                        isPaused: isPaused, isStreaming: isStreaming, previewWanted: previewWanted)
                    needsCamera.append(
                        .vector(
                            [
                                ("isPaused", .bool(isPaused)), ("isStreaming", .bool(isStreaming)),
                                ("previewWanted", .bool(previewWanted)),
                            ],
                            .bool(result)))
                }
            }
        }
        let lighting = [false, true].map {
            J.vector([("isPaused", .bool($0))], .bool(PipelineGating.shouldApplyLighting(isPaused: $0)))
        }
        return File(
            name: "pipeline-gating.json",
            functions: [
                .function(
                    "PipelineGating.needsCamera(isPaused:isStreaming:previewWanted:)",
                    source: "\(source):9-11",
                    cases: needsCamera),
                .function(
                    "PipelineGating.shouldApplyLighting(isPaused:)", source: "\(source):15-17",
                    cases: lighting),
            ]
        )
    }
}

// MARK: - Background rectangles and MatteSettings

extension CharacterizationVectors.Domains {
    private static func backgroundGeometry() -> File {
        let source = "Sources/OpenLens/Rendering/BackgroundReplacement.swift"
        let pixelSizes = [
            CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160),
            CGSize(width: 32, height: 9),
            CGSize(width: 4, height: 3), CGSize(width: 1, height: 1), CGSize(width: 1080, height: 1920),
            CGSize(width: 1000, height: 562), CGSize(width: 1000, height: 563), CGSize(width: 0, height: 100),
            CGSize(width: 100, height: 0), CGSize(width: -1, height: 1),
            CGSize(width: CGFloat.nan, height: 1),
            CGSize(width: CGFloat.infinity, height: 1),
        ]
        let aspects: [CGFloat] = [16.0 / 9, 4.0 / 3, 1, 0, -1, .nan, .infinity]
        var visible: [J] = []
        for aspect in aspects {
            for pixelSize in pixelSizes {
                visible.append(
                    .vector(
                        [("pixelSize", .size(pixelSize)), ("outputAspect", .cg(aspect))],
                        .rect(BackgroundImage.visibleRect(pixelSize: pixelSize, outputAspect: aspect))))
            }
        }

        let scales: [Double] = [
            -.infinity, -1, 0, 0.1, 0.29999, 0.3, 0.30001, 0.5, 0.75, 0.999, 1, 1.0001, 2, .infinity, .nan,
        ]
        let cameraRect = scales.map {
            J.vector([("scale", .f64($0))], .rect(BackgroundImage.cameraRect(scale: $0)))
        }

        let regions = [
            CGRect(x: 0, y: 0, width: 0.5, height: 0.25), CGRect(x: 0, y: 0, width: 1, height: 1),
            CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            CGRect(x: 0.5, y: 0.5, width: -0.2, height: -0.2),
        ]
        let frames = [
            CGSize(width: 100, height: 100), CGSize(width: 1920, height: 1080),
            CGSize(width: 3840, height: 2160),
            CGSize(width: 0, height: 0),
        ]
        var coreImage: [J] = []
        for frame in frames {
            for region in regions {
                coreImage.append(
                    .vector(
                        [
                            ("region", .rect(region)), ("width", .cg(frame.width)),
                            ("height", .cg(frame.height)),
                        ],
                        .rect(
                            PersonSegmenter.coreImageRect(
                                for: region, width: frame.width, height: frame.height))))
            }
        }

        return File(
            name: "background-geometry.json",
            notes: [
                "visibleRect is the aspect-fill rect in normalised texture space; cameraRect the person-size rect in"
                    + " normalised output space; coreImageRect the segmented region in Core Image pixels (y up)."
            ],
            constants: [("cameraScaleRange", range(BackgroundImage.cameraScaleRange))],
            functions: [
                .function(
                    "BackgroundImage.visibleRect(pixelSize:outputAspect:)", source: "\(source):34-45",
                    cases: visible),
                .function("BackgroundImage.cameraRect(scale:)", source: "\(source):53-56", cases: cameraRect),
                .function(
                    "PersonSegmenter.coreImageRect(for:width:height:)", source: "\(source):226-233",
                    cases: coreImage),
            ]
        )
    }

    private static func matte(_ settings: MatteSettings) -> J {
        .object([
            ("quality", .string(settings.quality.rawValue)), ("edgeDetail", .f64(settings.edgeDetail)),
            ("softness", .f64(settings.softness)), ("stability", .f64(settings.stability)),
            ("shrink", .f64(settings.shrink)), ("blur", .f64(settings.blur)),
            ("blurFraction", .f64(settings.blurFraction)), ("spatialFactor", .f32(settings.spatialFactor)),
            ("rangeFactor", .f32(settings.rangeFactor)),
        ])
    }

    private static func matteSettings() -> File {
        let source = "Sources/OpenLens/Rendering/BackgroundReplacement.swift"
        let values: [Double] = [
            -.infinity, -1, -0.5, -1.0 / 3, -0.0, 0, 1e-200, 0.03, 0.1, 0.3, 1.0 / 3, 0.5, 1, 2, 1e200, 1e308,
            .infinity,
            .nan,
        ]
        let blurFraction = values.map { value -> J in
            var settings = MatteSettings()
            settings.blur = value
            return .vector([("blur", .f64(value))], .f64(settings.blurFraction))
        }
        let spatialFactor = values.map { value -> J in
            var settings = MatteSettings()
            settings.softness = value
            return .vector([("softness", .f64(value))], .f32(settings.spatialFactor))
        }
        let rangeFactor = values.map { value -> J in
            var settings = MatteSettings()
            settings.edgeDetail = value
            return .vector([("edgeDetail", .f64(value))], .f32(settings.rangeFactor))
        }
        return File(
            name: "matte-settings.json",
            notes: [
                "Each case changes one field of MatteSettings() and reads the factor that depends on it.",
                "spatialFactor and rangeFactor are Float (binary32): the Double result converted by Float(_:).",
                "Encoding and decoding (the background.matte.v1 setting) are not covered here.",
            ],
            constants: [
                ("standard", matte(.standard)),
                ("qualities", .array(MatteSettings.Quality.allCases.map { .string($0.rawValue) })),
                ("stabilityRange", range(MatteSettings.stabilityRange)),
                ("shrinkRange", range(MatteSettings.shrinkRange)),
            ],
            functions: [
                .function("MatteSettings.blurFraction", source: "\(source):148", cases: blurFraction),
                .function("MatteSettings.spatialFactor", source: "\(source):154-157", cases: spatialFactor),
                .function("MatteSettings.rangeFactor", source: "\(source):161-163", cases: rangeFactor),
            ]
        )
    }
}

// MARK: - blendRow

extension CharacterizationVectors.Domains {
    private static func blendRow() -> File {
        let source = "Sources/OpenLens/Rendering/BackgroundReplacement.swift"
        var newBytes: [UInt8] = []
        var earlierBytes: [UInt8] = []
        for new in 0...255 {
            for earlier in 0...255 {
                newBytes.append(UInt8(new))
                earlierBytes.append(UInt8(earlier))
            }
        }
        var grids: [J] = []
        for stability in [0.2, 0.5, 0.9] {
            var output = [UInt8](repeating: 0, count: newBytes.count)
            PersonSegmenter.blendRow(
                newBytes, earlierBytes, into: &output, count: newBytes.count, stability: stability)
            grids.append(
                .vector(
                    [
                        ("stability", .f64(stability)),
                        ("layout", .string("out[i]: new = i / 256, earlier = i % 256")),
                    ],
                    .bytes(output)))
        }

        let spotNew: [UInt8] = [
            0, 0, 1, 0, 255, 255, 128, 127, 200, 100, 254, 255, 1, 2, 10, 250, 64, 192, 128, 0, 51, 204, 17,
            34,
        ]
        let spotEarlier: [UInt8] = [
            0, 1, 0, 255, 0, 255, 127, 128, 100, 200, 255, 254, 2, 1, 250, 10, 192, 64, 0, 128, 204, 51, 34,
            17,
        ]
        var spots: [J] = []
        let spotStabilities: [Double] = [0, .leastNonzeroMagnitude, 0.1, 1.0 / 3, 0.75, 0.9.nextUp, 1]
        for stability in spotStabilities {
            var output = [UInt8](repeating: 0, count: spotNew.count)
            PersonSegmenter.blendRow(
                spotNew, spotEarlier, into: &output, count: spotNew.count, stability: stability)
            spots.append(
                .vector(
                    [
                        ("stability", .f64(stability)), ("new", .bytes(spotNew)),
                        ("earlier", .bytes(spotEarlier)),
                    ],
                    .bytes(output)))
        }

        var partial: [J] = []
        for count in [0, 2] {
            let new: [UInt8] = [10, 20, 30]
            let earlier: [UInt8] = [30, 20, 10]
            var output: [UInt8] = [0xAA, 0xAA, 0xAA]
            PersonSegmenter.blendRow(new, earlier, into: &output, count: count, stability: 0.5)
            partial.append(
                .vector(
                    [
                        ("stability", .f64(0.5)), ("new", .bytes(new)), ("earlier", .bytes(earlier)),
                        ("outputBefore", .bytes([0xAA, 0xAA, 0xAA])), ("count", .int(count)),
                    ],
                    .bytes(output)))
        }

        return File(
            name: "blend-row.json",
            notes: [
                "out is the output row after PersonSegmenter.blendRow(new, earlier, into:, count:, stability:).",
                "The exhaustive grids cover every (new, earlier) byte pair for one stability.",
                "Not recorded: a stability below 0, above 1 or NaN. By reading, UInt8(_:) then traps whenever the"
                    + " rounded value leaves 0...255 (for example stability 2, new 254, earlier 255), which would"
                    + " kill the test process. Not executed.",
            ],
            functions: [
                .function(
                    "PersonSegmenter.blendRow, exhaustive", source: "\(source):272-285", cases: grids),
                .function("PersonSegmenter.blendRow, spot values", source: "\(source):272-285", cases: spots),
                .function("PersonSegmenter.blendRow, count", source: "\(source):272-285", cases: partial),
            ]
        )
    }
}

// MARK: - NAL units

extension CharacterizationVectors.Domains {
    private static func nalUnits() -> File {
        let source = "Sources/OpenLens/Capture/AndroidStream.swift"
        var inputs: [[UInt8]] = [
            [], [1], [0, 0], [0, 1], [0, 0, 1], [0, 0, 0, 1], [0x67, 1, 2], [0, 0, 1, 0x67],
            [0, 0, 1, 0x67, 0, 0],
            [0, 0, 1, 0x67, 0, 0, 0], [0, 0, 1, 0, 0, 1, 0x68], [0, 0, 1, 0, 0, 0, 1, 0x68],
            [0, 0, 1, 0x65, 0, 0, 3, 1, 0, 0, 1, 0x41], [0xAA, 0, 0, 1, 0x67], [0, 0, 1, 0x67, 0, 0, 1],
            [0, 0, 1, 0x67, 0, 1], [0, 0, 0, 0, 0, 1, 0x67], [0, 0, 1, 0, 0, 1, 0, 0, 1],
            [0, 0, 1, 0x67, 0x80, 0], [0, 0, 1, 0, 0x67], [0, 0, 2, 0x67],
            [
                0, 0, 0, 1, 0x67, 0x42, 0, 0x1E, 0, 0, 0, 1, 0x68, 0xCE, 0x3C, 0x80, 0, 0, 1, 0x65, 0x88,
                0x84, 0,
            ],
            [0, 0, 0, 1, 0x09, 0xF0, 0, 0, 0, 1, 0x06, 0x05, 0xFF, 0, 0, 1, 0x41, 0x9A],
            [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 4, 5],
        ]
        // Built from tokens rather than single bytes, so that start codes and
        // runs of zero padding are common instead of vanishingly rare.
        var random = SplitMix64(state: 0x4B32)
        let tokens: [[UInt8]] = [
            [0, 0, 1], [0, 0, 0, 1], [0], [0, 0], [0, 0, 0], [1], [3], [0x65], [0x67], [0x68], [0xFF],
            [0x41, 0x9A],
        ]
        for _ in 0..<200 {
            var bytes: [UInt8] = []
            for _ in 0..<random.next() % 12 {
                bytes += tokens[Int(random.next() % UInt64(tokens.count))]
            }
            inputs.append(bytes)
        }
        let cases = inputs.map { bytes in
            J.vector([("data", .bytes(bytes))], .array(AndroidStream.nalUnits(in: Data(bytes)).map(J.bytes)))
        }
        return File(
            name: "nal-units.json",
            notes: [
                "out is the list of NAL units, each as hex, in order. The first 24 inputs are written by hand; the"
                    + " other 200 are 0 to 11 tokens (start codes, zero runs, payload bytes) drawn from SplitMix64"
                    + " seeded with 0x4B32.",
                "Not covered: the 4-byte length prefix fold, the 1...8 << 20 bound and the NAL type switch (byte0 &"
                    + " 0x1F), which are inline in AndroidStream's connection and decoder code rather than pure"
                    + " functions.",
            ],
            constants: [
                ("maxMessageLength", .int(AndroidStream.maxMessageLength)),
                ("deviceID", .string(AndroidStream.deviceID)),
                ("deviceName", .string(AndroidStream.deviceName)),
                ("port", .int(Int(AndroidStream.port.rawValue))),
            ],
            functions: [.function("AndroidStream.nalUnits(in:)", source: "\(source):246-270", cases: cases)]
        )
    }
}

// MARK: - KeyLightAddress

extension CharacterizationVectors.Domains {
    private static func keyLightAddress() -> File {
        let source = "Sources/OpenLens/Lighting/KeyLightClient.swift"
        let inputs = [
            "192.168.1.20", "  192.168.1.20  ", "\n192.168.1.20\t", "http://192.168.1.20",
            "HTTP://192.168.1.20",
            "Http://192.168.1.20:9123/", "https://192.168.1.20:9123/elgato/lights?x=1#y",
            "http://http://192.168.1.20",
            "http://https://192.168.1.20", "https://http://192.168.1.20", "ftp://192.168.1.20",
            "192.168.1.20:9123",
            "192.168.1.20:", ":9123", "192.168.1.20/path", "192.168.1.20?q", "192.168.1.20#f",
            "keylight.local",
            "Elgato-Key-Light-ABCD.local.", "key_light", "[fe80::1%en0]", "[fe80::1%en0]:9123",
            "http://[fe80::1%en0]:9123/", "[::1]", "[]", "[::1", "::1", "fe80::1%en0", "fe80::1%25en0",
            "2001:db8::1",
            "a:b:c", "host:port:extra", "", "   ", "http://", "https://", "/", "?x", "#", "user@host",
            "host name",
            "h\u{00F4}te.local", "\u{FF48}\u{FF4F}\u{FF53}\u{FF54}", "192.168.1.20\u{00A0}",
            "\u{00A0}192.168.1.20",
            "192.168.1.20 9123", "-", ".", "%", "::", ":", "[::1]extra", "[a b]", "HTTPS://Example.COM:443",
            "http:/192.168.1.20", "localhost", "999.999.999.999", "http://192.168.1.20 ", "\u{2003}host",
            "host\r\n",
            "\u{2167}", "\u{0661}\u{0662}", "host\u{0000}", "e\u{0301}", "\u{1F600}",
        ]
        let cases = inputs.map { input in
            J.vector([("input", .string(input))], KeyLightAddress.normalized(input).map(J.string) ?? .null)
        }
        return File(
            name: "key-light-address.json",
            notes: ["out is null when Swift returned nil."],
            functions: [
                .function("KeyLightAddress.normalized(_:)", source: "\(source):181-204", cases: cases)
            ]
        )
    }
}

// MARK: - Discovery retry delays

extension CharacterizationVectors.Domains {
    @MainActor
    private static func discoveryRetry() -> File {
        let source = "Sources/OpenLens/Lighting/KeyLightDiscovery.swift"
        let inputs: [TimeInterval] = [
            -.infinity, -60, -1, -0.0, 0, .leastNonzeroMagnitude, 1, 2, 4, 16, 29.999999, 30, 30.000001, 31,
            32, 59,
            60, 61, 120, 1e308, .greatestFiniteMagnitude, .infinity, .nan,
        ]
        var cases = inputs.map {
            J.vector([("delay", .f64($0))], .f64(KeyLightDiscovery.nextRetryDelay(after: $0)))
        }
        var delay = KeyLightDiscovery.firstRetryDelay
        var sequence = [J.f64(delay)]
        for _ in 0..<10 {
            delay = KeyLightDiscovery.nextRetryDelay(after: delay)
            sequence.append(.f64(delay))
        }
        cases.append(
            .vector(
                [("from", .string("firstRetryDelay")), ("iterations", .int(10))], .array(sequence)))
        return File(
            name: "discovery-retry.json",
            notes: [
                "The last case chains nextRetryDelay from firstRetryDelay; out starts with firstRetryDelay."
            ],
            constants: [
                ("firstRetryDelay", .f64(KeyLightDiscovery.firstRetryDelay)),
                ("maximumRetryDelay", .f64(KeyLightDiscovery.maximumRetryDelay)),
            ],
            functions: [
                .function("KeyLightDiscovery.nextRetryDelay(after:)", source: "\(source):29-34", cases: cases)
            ]
        )
    }
}

// MARK: - Capture format

extension CharacterizationVectors.Domains {
    private static func captureFormat() -> File {
        let source = "Sources/OpenLens/Capture/CaptureEngine.swift"
        let qualities = CaptureQuality.allCases.map {
            J.object([("rawValue", .string($0.rawValue)), ("maxPixelCount", .int($0.maxPixelCount))])
        }
        let dimensions: [(Int32, Int32)] = [
            (3840, 2160), (1920, 1080), (1280, 720), (960, 540), (640, 480), (352, 288), (2160, 3840),
            (1080, 1920),
            (4096, 2160), (1920, 1088), (1280, 960), (0, 0), (-1920, -1080),
        ]
        let presets = dimensions.map { width, height -> J in
            let preset = CaptureEngine.preset(matching: CMVideoDimensions(width: width, height: height))
            return .vector(
                [("width", .int(Int(width))), ("height", .int(Int(height)))],
                preset.map { .string($0.rawValue) } ?? .null)
        }
        return File(
            name: "capture-format.json",
            notes: [
                "Not covered: the format score itself. It is a function nested inside CaptureEngine.bestFormat(for:"
                    + "maxPixelCount:) (\(source):332-378) and takes AVCaptureDevice.Format, which has no public"
                    + " initialiser, so it cannot be called from the test target without changing Sources/.",
                "Recorded instead: the pixel budget each CaptureQuality feeds to that score, the target frame rate it"
                    + " compares against, and the preset chosen for a format's dimensions (null: no preset).",
            ],
            constants: [
                ("targetFrameRate", .int(OpenLensOutput.frameRate)),
                ("captureQualities", .array(qualities)),
            ],
            functions: [
                .function("CaptureEngine.preset(matching:)", source: "\(source):295-305", cases: presets)
            ]
        )
    }
}
