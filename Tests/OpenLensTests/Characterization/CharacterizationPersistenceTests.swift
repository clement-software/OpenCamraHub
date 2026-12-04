import CoreGraphics
import CryptoKit
import Foundation
import XCTest

/// Generates the persistence fixtures of clement-software/camcam#8 (K4): what
/// the Swift code reads and writes for scenes, known lights and the cut-out
/// settings, as vectors the Rust port replays.
///
/// It records and never judges: nothing here asserts how the app should
/// behave, only how it did. Skipped unless
/// `TEST_RUNNER_CHARACTERIZATION_PERSISTENCE_OUT` names an output folder, so
/// the ordinary suite stays untouched. Every `UserDefaults` used is a
/// throwaway suite with a unique name, removed afterwards.
@MainActor
final class CharacterizationPersistenceTests: XCTestCase {
    func testGeneratePersistenceFixtures() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let outPath = environment["CHARACTERIZATION_PERSISTENCE_OUT"], !outPath.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_CHARACTERIZATION_PERSISTENCE_OUT to generate the K4 fixtures.")
        }
        let commit = try XCTUnwrap(
            environment["CHARACTERIZATION_SWIFT_COMMIT"],
            "Set TEST_RUNNER_CHARACTERIZATION_SWIFT_COMMIT to the commit the fixtures come from."
        )
        let out = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let files: [(String, [FixtureValue])] = [
            ("scenes.json", sceneCodingCases()),
            ("scene-store.json", try sceneStoreCases()),
            ("key-lights.json", try keyLightCases()),
            ("matte.json", try matteCases()),
            ("geometry.json", geometryCases()),
        ]

        var manifestFiles: [(String, FixtureValue)] = []
        for (name, cases) in files {
            let document = FixtureValue.object(
                [
                    ("fixture", .string(name)),
                    ("swift_commit", .string(commit)),
                    ("reference_commit", .string(referenceCommit)),
                    ("generator", .string(generatorPath)),
                    ("conventions", .array(conventions.map(FixtureValue.string))),
                    ("cases", .array(cases)),
                ]
            )
            let data = document.serialized()
            try data.write(to: out.appendingPathComponent(name))
            manifestFiles.append(
                (name, .object([("sha256", .string(sha256(data))), ("cases", .int(cases.count))]))
            )
        }

        let info = Bundle(for: Self.self).infoDictionary ?? [:]
        func infoValue(_ key: String) -> FixtureValue {
            (info[key] as? String).map(FixtureValue.string) ?? .null
        }
        let manifest = FixtureValue.object([
            ("issue", .string("clement-software/camcam#8 (K4)")),
            ("swift_repository", .string("OpenCamraHub")),
            ("swift_branch", .string("characterization-k4")),
            ("swift_commit", .string(commit)),
            ("reference_commit", .string(referenceCommit)),
            ("generator", .string(generatorPath)),
            ("macos", .string(macOSVersion())),
            ("error_message_language", .string(Locale.preferredLanguages.first ?? "")),
            (
                "xcode",
                .object([
                    ("DTXcode", infoValue("DTXcode")),
                    ("DTXcodeBuild", infoValue("DTXcodeBuild")),
                    ("DTSDKName", infoValue("DTSDKName")),
                    ("DTSDKBuild", infoValue("DTSDKBuild")),
                ])
            ),
            ("regenerate", .array(regenerateCommands.map(FixtureValue.string))),
            ("conventions", .array(conventions.map(FixtureValue.string))),
            ("files", .object(manifestFiles)),
        ])
        try manifest.serialized().write(to: out.appendingPathComponent("MANIFEST.json"))
    }
}

// MARK: - Provenance

/// `26.6.2 (25G83)`: unlike `operatingSystemVersionString`, not localised.
private func macOSVersion() -> String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    var size = 0
    sysctlbyname("kern.osversion", nil, &size, nil, 0)
    var build = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("kern.osversion", &build, &size, nil, 0)
    let buildText = String(decoding: build.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(buildText))"
}

private let referenceCommit = "7679183f8322955e546339a03a7a5fa9b5398924"
private let generatorPath =
    "Tests/OpenLensTests/Characterization/CharacterizationPersistenceTests.swift"

private let regenerateCommands = [
    "git -C <OpenCamraHub> worktree add <worktree> <swift_commit>",
    "cd <worktree> && xcodegen generate",
    "TEST_RUNNER_CHARACTERIZATION_PERSISTENCE_OUT=<empty output folder> "
        + "TEST_RUNNER_CHARACTERIZATION_SWIFT_COMMIT=$(git rev-parse HEAD) "
        + "xcodebuild test -project OpenLens.xcodeproj -scheme OpenLens "
        + "-destination 'platform=macOS' -derivedDataPath <derived data> CODE_SIGNING_ALLOWED=NO "
        + "-only-testing:OpenLensTests/CharacterizationPersistenceTests",
]

private let conventions = [
    "Bytes are given as {length, text, hex}: hex is authoritative, text is the UTF-8 reading "
        + "(null when not UTF-8). Fixture files escape every non-ASCII character as \\u.",
    "JSONEncoder() without .sortedKeys emits object members in an order that changes from one "
        + "process to the next (Swift's per-process hash seed). Swift output is therefore recorded "
        + "as `canonical`: the exact bytes Swift wrote with every object's members sorted by the "
        + "bytes between the quotes of their key literal (escapes as written), and nothing else "
        + "changed (no whitespace added or removed, scalars byte for byte). `raw_length` is the "
        + "length of what Swift actually wrote.",
    "`keys` lists the member names of the top-level object, or of each element of a top-level "
        + "array, sorted.",
    "Doubles are {repr, bits}: bits is the IEEE 754 bit pattern, repr is Swift's description.",
    "Inputs are written by hand with whitespace. JSONEncoder never writes whitespace, so a stored "
        + "value reported identical_to_seed was provably not rewritten.",
    "UserDefaults values are read back from the suite's persistent domain with their property "
        + "list type. Date values are wall-clock times and only their type is recorded.",
    "Store cases: `seed` lists, in order, what the case wrote to its throwaway suite itself; each "
        + "step records the object's state and the whole suite after that operation.",
    "KeyLightState cases: `designated_init_with_same_values` is KeyLightState(isOn:brightness:mired:) "
        + "called with the decoded values, for contrast with decoding, which does not clamp.",
    "Errors record the DecodingError or EncodingError case, its coding path (stringValue of each "
        + "key, so array positions read \"Index n\"), debugDescription, the underlying NSError "
        + "domain, code and NSDebugDescription, and localizedDescription, which follows the "
        + "system language of the machine that generated the fixtures.",
]

// MARK: - Fixed identities

private enum SceneIDs {
    /// The identifier the existing scene tests already use.
    static let desk = "6C7A1D9E-4B2F-4A1E-9C3D-5E8F0A1B2C3D"
    static let studio = "0D3E5F70-1A2B-4C5D-8E9F-A0B1C2D3E4F5"
    static let couch = "F1E2D3C4-B5A6-4978-8695-A4B3C2D1E0F9"
}

private func uuid(_ text: String) -> UUID {
    UUID(uuidString: text)!
}

private func quoted(_ text: String) -> String {
    "\"\(text)\""
}

// MARK: - Hand-written scene inputs

/// A scene written by hand, field by field, so each case states exactly which
/// keys it carries.
private struct SceneLiteral {
    var fields: [(key: String, literal: String)]

    func setting(_ key: String, _ literal: String) -> SceneLiteral {
        var copy = self
        if let index = copy.fields.firstIndex(where: { $0.key == key }) {
            copy.fields[index].literal = literal
        } else {
            copy.fields.append((key, literal))
        }
        return copy
    }

    func removing(_ key: String) -> SceneLiteral {
        var copy = self
        copy.fields.removeAll { $0.key == key }
        return copy
    }

    var text: String {
        let body = fields.map { "    \(quoted($0.key)): \($0.literal)" }.joined(separator: ",\n")
        return "{\n\(body)\n  }"
    }

    static func array(_ scenes: [SceneLiteral]) -> String {
        guard !scenes.isEmpty else { return "[ ]\n" }
        return "[\n  " + scenes.map(\.text).joined(separator: ",\n  ") + "\n]\n"
    }

    /// The shape of CameraSceneCodingTests.legacyJSON: before colour
    /// correction, lighting and background replacement.
    static let legacy = SceneLiteral(fields: [
        ("id", quoted(SceneIDs.desk)),
        ("name", #""Desk""#),
        ("deviceID", #""cam-link-4k""#),
        ("deviceName", #""Cam Link 4K""#),
        ("crop", #"{ "center": [0.5, 0.5], "zoom": 1.4 }"#),
        ("mirrored", "true"),
        ("quality", #""losslessZoom""#),
        ("overlayEnabled", "false"),
        ("overlayRect", "[[0.72, 0.72], [0.24, 0.24]]"),
        ("overlayOpacity", "1"),
    ])

    static let adjustments046 =
        "{ "
        + [
            #""exposure": 0.4"#, #""blackPoint": 0"#, #""whitePoint": 0"#, #""midtones": 0"#,
            #""contrast": 0.2"#, #""saturation": -0.6"#, #""temperature": 0.3"#, #""tint": 0"#,
            #""shadowWarmth": 0"#, #""highlightWarmth": 0"#,
        ].joined(separator: ", ") + " }"

    static let lighting046 =
        #"{ "isEnabled": true, "lights": { "CW31L1A00160": "#
        + #"{ "isOn": true, "brightness": 25, "mired": 154 } } }"#

    static let lightingTwoLamps =
        #"{ "isEnabled": true, "lights": { "#
        + #""CW41L1A01234": { "isOn": false, "brightness": 80, "mired": 160 }, "#
        + #""CW31L1A00160": { "isOn": true, "brightness": 40, "mired": 250 } } }"#

    /// What 0.4.6 (790d8a1) writes: adjustments and lighting, no background keys.
    static let v046 =
        legacy
        .setting("adjustments", adjustments046)
        .setting("lighting", lighting046)

    /// What 7679183 writes for a scene made by its initialiser.
    static let current =
        v046
        .setting("lighting", lightingTwoLamps)
        .setting("backgroundEnabled", "false")
        .setting("backgroundBlurEnabled", "true")
        .setting("cameraScale", "0.6")
}

// MARK: - scenes.json

private func sceneCodingCases() -> [FixtureValue] {
    let legacy = SceneLiteral.legacy
    let v046 = SceneLiteral.v046
    let current = SceneLiteral.current
    let studio046 = v046.setting("id", quoted(SceneIDs.studio)).setting("name", #""Studio""#)
    let couchCurrent = current.setting("id", quoted(SceneIDs.couch)).setting("name", #""Couch""#)
    let invalid = SceneLiteral(fields: [("id", #""not-a-uuid""#), ("name", #""Desk""#)])

    func scenes(_ name: String, _ note: String, _ input: String) -> FixtureValue {
        decodeCase(name, note, input, as: [CameraScene].self) { .array($0.map(sceneValue)) }
    }

    var cases: [FixtureValue] = [
        scenes(
            "legacy", "Before adjustments, lighting and background: the CameraSceneCodingTests shape.",
            SceneLiteral.array([legacy])),
        scenes(
            "v046", "0.4.6 shape: adjustments and lighting present, the three background keys absent.",
            SceneLiteral.array([v046])),
        scenes(
            "current", "7679183 shape: every key, two lamps in lighting.",
            SceneLiteral.array([current])),
        scenes(
            "three_generations", "One array holding a legacy, a 0.4.6 and a current scene.",
            SceneLiteral.array([legacy, studio046, couchCurrent])),
        scenes(
            "empty_array", "An empty scene list.",
            SceneLiteral.array([])),
        scenes(
            "v046_partial_adjustments", "adjustments carrying only exposure.",
            SceneLiteral.array([v046.setting("adjustments", #"{ "exposure": 0.5 }"#)])),
        scenes(
            "adjustments_null_member", "One adjustments member is null.",
            SceneLiteral.array([v046.setting("adjustments", #"{ "exposure": null, "contrast": 0.2 }"#)])),
        scenes(
            "adjustments_empty_object", "adjustments is {}.",
            SceneLiteral.array([v046.setting("adjustments", "{ }")])),
        scenes(
            "optionals_null", "Every optional key present with the value null.",
            SceneLiteral.array([
                legacy
                    .setting("adjustments", "null")
                    .setting("lighting", "null")
                    .setting("backgroundEnabled", "null")
                    .setting("backgroundBlurEnabled", "null")
                    .setting("cameraScale", "null")
            ])),
        scenes(
            "background_keys_without_046_keys", "Background keys present, adjustments and lighting absent.",
            SceneLiteral.array([
                legacy
                    .setting("backgroundEnabled", "true")
                    .setting("backgroundBlurEnabled", "false")
                    .setting("cameraScale", "1")
            ])),
        scenes(
            "lighting_flag_disagrees_with_lamps",
            "isEnabled false with one lamp, and isEnabled true with none.",
            SceneLiteral.array([
                v046.setting(
                    "lighting",
                    #"{ "isEnabled": false, "lights": { "AB1": { "isOn": true, "brightness": 40, "mired": 250 } } }"#
                ),
                studio046.setting("lighting", #"{ "isEnabled": true, "lights": { } }"#),
            ])),
        scenes(
            "lighting_state_out_of_range", "A lamp state outside 0...100 and 143...344.",
            SceneLiteral.array([
                v046.setting(
                    "lighting",
                    #"{ "isEnabled": true, "lights": { "AB1": { "isOn": true, "brightness": 150, "mired": 1000 } } }"#
                )
            ])),
        scenes(
            "unknown_keys", "Keys no version writes, including the private property names.",
            SceneLiteral.array([
                v046
                    .setting("futureKey", #"{ "nested": [1, 2] }"#)
                    .setting("storedLighting", "42")
                    .setting("storedCameraScale", "0.5")
            ])),
        scenes(
            "lowercase_uuid", "The id in lower case.",
            SceneLiteral.array([legacy.setting("id", quoted(SceneIDs.desk.lowercased()))])),
        scenes(
            "number_spellings", "Equal values spelled differently.",
            SceneLiteral.array([
                current
                    .setting("crop", #"{ "center": [5e-1, 0.50], "zoom": 1.40 }"#)
                    .setting("overlayRect", "[[7.2E-1, 0.720], [0.24e0, 24e-2]]")
                    .setting("overlayOpacity", "1.0")
                    .setting("cameraScale", "1e0")
            ])),
        scenes(
            "number_extremes", "Values no control produces: none is range-checked on decode.",
            SceneLiteral.array([
                current
                    .setting("crop", #"{ "center": [1e-7, 1e21], "zoom": 0 }"#)
                    .setting("overlayRect", "[[-0.1, 1.5], [-0.24, 0]]")
                    .setting("overlayOpacity", "-0.0")
                    .setting("cameraScale", "5"),
                couchCurrent
                    .setting(
                        "crop", #"{ "center": [0.1, 0.30000000000000004], "zoom": 12345678901234567890 }"#
                    )
                    .setting("overlayRect", "[[5e-324, 1.7976931348623157e308], [0.3333333333333333, 1e16]]")
                    .setting("overlayOpacity", "100")
                    .setting("cameraScale", "-0.3"),
            ])),
        scenes(
            "string_escaping", "Names with characters JSON may escape.",
            SceneLiteral.array([
                legacy
                    .setting(
                        "name",
                        #""Desk \/ \"Main\" \\ caf\u00e9 \u2615 \ud83c\udfa5 \n\t\r\b\f\u0001\u001f \u2028 \u007f end""#
                    )
                    .setting("deviceID", #""usb:/dev/video0?x=1&y=<2>""#)
                    .setting("deviceName", #""""#)
            ])),
        scenes(
            "array_with_invalid_scene",
            "A valid scene followed by one that cannot decode: the store's unreadable path.",
            SceneLiteral.array([legacy, invalid])),
        scenes(
            "missing_device_name", "A required key missing.",
            SceneLiteral.array([v046.removing("deviceName")])),
        scenes(
            "missing_id", "The id missing.",
            SceneLiteral.array([v046.removing("id")])),
        scenes(
            "quality_unknown", "A quality no version has.",
            SceneLiteral.array([v046.setting("quality", #""ultra""#)])),
        scenes(
            "quality_wrong_case", "A quality in the wrong case.",
            SceneLiteral.array([v046.setting("quality", #""LosslessZoom""#)])),
        scenes(
            "rect_dictionary_form", "overlayRect as {origin, size}.",
            SceneLiteral.array([
                v046.setting(
                    "overlayRect",
                    #"{ "origin": { "x": 0.72, "y": 0.72 }, "size": { "width": 0.24, "height": 0.24 } }"#
                )
            ])),
        scenes(
            "rect_flat_array", "overlayRect as four numbers.",
            SceneLiteral.array([v046.setting("overlayRect", "[0.72, 0.72, 0.24, 0.24]")])),
        scenes(
            "rect_short_size", "overlayRect size with one number.",
            SceneLiteral.array([v046.setting("overlayRect", "[[0.72, 0.72], [0.24]]")])),
        scenes(
            "rect_extra_elements", "overlayRect with an extra pair and extra numbers.",
            SceneLiteral.array([v046.setting("overlayRect", "[[0.72, 0.72, 9], [0.24, 0.24, 9], [1, 1]]")])),
        scenes(
            "point_extra_element", "crop.center with three numbers.",
            SceneLiteral.array([v046.setting("crop", #"{ "center": [0.5, 0.5, 0.9], "zoom": 1.4 }"#)])),
        scenes(
            "crop_missing_zoom", "crop without zoom.",
            SceneLiteral.array([v046.setting("crop", #"{ "center": [0.5, 0.5] }"#)])),
        scenes(
            "number_as_string", "overlayOpacity as a string.",
            SceneLiteral.array([v046.setting("overlayOpacity", #""1""#)])),
        scenes(
            "bool_as_number", "mirrored as 1.",
            SceneLiteral.array([v046.setting("mirrored", "1")])),
        scenes(
            "required_null", "name is null.",
            SceneLiteral.array([v046.setting("name", "null")])),
        scenes(
            "lighting_missing_is_enabled", "lighting without isEnabled.",
            SceneLiteral.array([v046.setting("lighting", #"{ "lights": { } }"#)])),
        scenes(
            "lighting_state_missing_mired", "A lamp state without mired.",
            SceneLiteral.array([
                v046.setting(
                    "lighting",
                    #"{ "isEnabled": true, "lights": { "AB1": { "isOn": true, "brightness": 40 } } }"#)
            ])),
        scenes(
            "lighting_state_fractional", "A lamp brightness of 25.5.",
            SceneLiteral.array([
                v046.setting(
                    "lighting",
                    #"{ "isEnabled": true, "lights": { "AB1": { "isOn": true, "brightness": 25.5, "mired": 154 } } }"#
                )
            ])),
        scenes(
            "adjustments_wrong_type", "An adjustments member as a string.",
            SceneLiteral.array([v046.setting("adjustments", #"{ "exposure": "0.5" }"#)])),
        scenes(
            "background_wrong_type", "backgroundEnabled as 1.",
            SceneLiteral.array([v046.setting("backgroundEnabled", "1")])),
        scenes(
            "nan_literal", "overlayOpacity spelled NaN.",
            SceneLiteral.array([v046.setting("overlayOpacity", "NaN")])),
        scenes(
            "top_level_object", "One scene not wrapped in an array.",
            v046.text + "\n"),
        scenes(
            "not_json", "Bytes that are not JSON.",
            "garbage\n"),
    ]

    func encoded(_ name: String, _ note: String, _ value: [CameraScene]) -> FixtureValue {
        encodeCase(name, note, value) { .array($0.map(sceneValue)) }
    }

    let initDefaults = CameraScene(
        id: uuid(SceneIDs.desk), name: "Desk", deviceID: "cam", deviceName: "Cam")
    let everyField = CameraScene(
        id: uuid(SceneIDs.studio),
        name: "Desk",
        deviceID: "cam-link-4k",
        deviceName: "Cam Link 4K",
        crop: CropState(center: CGPoint(x: 0.4, y: 0.6), zoom: 1.8),
        mirrored: true,
        quality: .matchOutput,
        overlayEnabled: true,
        overlayRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
        overlayOpacity: 0.59,
        backgroundEnabled: true,
        backgroundBlurEnabled: true,
        cameraScale: 0.6,
        adjustments: ImageAdjustments(exposure: 0.5, contrast: 0.2),
        lighting: SceneLighting(
            isEnabled: true, lights: ["ABC": KeyLightState(isOn: true, brightness: 25, mired: 178)])
    )
    var withNaN = initDefaults
    withNaN.overlayOpacity = .nan
    var withInfinity = initDefaults
    withInfinity.cameraScale = .infinity

    cases += [
        encoded(
            "init_defaults", "CameraScene(id:name:deviceID:deviceName:) with every default.", [initDefaults]),
        encoded("init_every_field", "Every field away from its default.", [everyField]),
        encoded("encode_nan_opacity", "overlayOpacity = .nan.", [withNaN]),
        encoded("encode_infinite_camera_scale", "cameraScale = .infinity.", [withInfinity]),
    ]

    // A legacy scene read back, then one accessor set: which keys appear.
    if let decoded = try? JSONDecoder().decode(
        [CameraScene].self, from: Data(SceneLiteral.array([legacy]).utf8)),
        let scene = decoded.first
    {
        var background = scene
        background.backgroundEnabled = false
        var adjustments = scene
        adjustments.adjustments = .neutral
        var lighting = scene
        lighting.lighting = .off
        var renamed = scene
        renamed.name = "Desk 2"
        cases += [
            encoded(
                "legacy_set_background_enabled_false", "Decoded legacy, then backgroundEnabled = false.",
                [background]),
            encoded(
                "legacy_set_adjustments_neutral", "Decoded legacy, then adjustments = .neutral.",
                [adjustments]),
            encoded("legacy_set_lighting_off", "Decoded legacy, then lighting = .off.", [lighting]),
            encoded("legacy_renamed", "Decoded legacy, then name changed.", [renamed]),
        ]
    }
    return cases
}

// MARK: - scene-store.json

@MainActor
private func sceneStoreCases() throws -> [FixtureValue] {
    let legacy = SceneLiteral.legacy
    let v046 = SceneLiteral.v046
    let studio046 = v046.setting("id", quoted(SceneIDs.studio)).setting("name", #""Studio""#)
    let invalid = SceneLiteral(fields: [("id", #""not-a-uuid""#), ("name", #""Desk""#)])
    let couch = CameraScene(id: uuid(SceneIDs.couch), name: "Couch", deviceID: "cam", deviceName: "Cam")
    var cases: [FixtureValue] = []

    cases.append(
        try storeCase("first_launch", "No stored scenes; a scene list set and saved, then a selection.") {
            recorder in
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            store.scenes = [couch]
            store.save()
            recorder.step("scenes = [couch]; save()", store)
            store.select(couch)
            recorder.step("select(couch)", store)
            recorder.step("SceneStore(defaults:) again", SceneStore(defaults: recorder.suite.defaults))
        })

    cases.append(
        try storeCase("legacy_resave", "A legacy scene loaded and saved without any change.") { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([legacy]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store, scenes: true)
            store.save()
            recorder.step("save()", store)
        })

    cases.append(
        try storeCase(
            "v046_resave_without_touching_background",
            "Two 0.4.6 scenes, the second selected; one renamed, which saves the list."
        ) { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([v046, studio046]))
            recorder.seed("scenes.selected.v1", string: SceneIDs.studio)
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store, scenes: true)
            store.rename(id: uuid(SceneIDs.desk), to: "Desk renamed")
            recorder.step("rename(id: desk, to: \"Desk renamed\")", store)
            store.save()
            recorder.step("save()", store)
            recorder.step(
                "SceneStore(defaults:) again", SceneStore(defaults: recorder.suite.defaults), scenes: true)
        })

    cases.append(
        try storeCase(
            "v046_background_touched_once",
            "A 0.4.6 scene whose backgroundBlurEnabled is set to its default value, then saved."
        ) { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([v046]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            store.mutateSelected { $0.backgroundBlurEnabled = false }
            recorder.step("mutateSelected { backgroundBlurEnabled = false }", store)
            store.save()
            recorder.step("save()", store)
        })

    cases.append(
        try storeCase("current_resave", "A current scene loaded and saved without any change.") { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([SceneLiteral.current]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store, scenes: true)
            store.save()
            recorder.step("save()", store)
        })

    cases.append(
        try storeCase(
            "array_with_invalid_scene",
            "A valid scene and an undecodable one, the valid one selected: quarantine and write refusal."
        ) { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([legacy, invalid]))
            recorder.seed("scenes.selected.v1", string: SceneIDs.desk)
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            recorder.step(
                "quarantinedScenes", store,
                extra: [("quarantinedScenes", store.quarantinedScenes.map(bytes) ?? .null)])
            store.save()
            recorder.step("save()", store)
            store.rename(id: uuid(SceneIDs.desk), to: "Renamed")
            recorder.step("rename(id: desk, to: \"Renamed\")", store)
            store.select(couch)
            recorder.step("select(couch) while unreadable", store)
            store.startFresh()
            recorder.step("startFresh()", store)
            store.scenes = [couch]
            store.save()
            recorder.step("scenes = [couch]; save()", store)
            recorder.step("SceneStore(defaults:) again", SceneStore(defaults: recorder.suite.defaults))
        })

    cases.append(
        try storeCase("not_json_bytes", "scenes.v1 holds bytes that are not JSON nor UTF-8.") { recorder in
            recorder.seed("scenes.v1", data: Data([0xFF, 0x00]) + Data("garbage".utf8))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
        })

    cases.append(
        try storeCase("scenes_stored_as_string", "scenes.v1 holds the legacy JSON as a string, not data.") {
            recorder in
            recorder.seed("scenes.v1", string: SceneLiteral.array([legacy]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            store.save()
            recorder.step("save()", store)
        })

    cases.append(
        try storeCase("empty_array_seed", "scenes.v1 holds an empty JSON array.") { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            store.save()
            recorder.step("save()", store)
        })

    cases.append(
        try storeCase(
            "nan_in_memory_save_dropped",
            "A loaded scene given overlayOpacity = .nan, then saved and renamed."
        ) { recorder in
            recorder.seed("scenes.v1", text: SceneLiteral.array([legacy]))
            let store = SceneStore(defaults: recorder.suite.defaults)
            recorder.step("SceneStore(defaults:)", store)
            store.mutateSelected { $0.overlayOpacity = .nan }
            store.save()
            recorder.step("mutateSelected { overlayOpacity = .nan }; save()", store)
            store.rename(id: uuid(SceneIDs.desk), to: "Renamed")
            recorder.step("rename(id: desk, to: \"Renamed\")", store)
        })

    let selections: [(String, String, @MainActor (Recorder) -> Void)] = [
        ("selection_absent", "No selection stored.", { _ in }),
        (
            "selection_lowercase", "The second scene's id in lower case.",
            { $0.seed("scenes.selected.v1", string: SceneIDs.studio.lowercased()) }
        ),
        (
            "selection_unknown", "An id no scene has.",
            { $0.seed("scenes.selected.v1", string: SceneIDs.couch) }
        ),
        (
            "selection_not_uuid", "A string that is not a UUID.",
            { $0.seed("scenes.selected.v1", string: "Studio") }
        ),
        (
            "selection_stored_as_data", "The second scene's id as UTF-8 data rather than a string.",
            { $0.seed("scenes.selected.v1", data: Data(SceneIDs.studio.utf8)) }
        ),
    ]
    for (name, note, seedSelection) in selections {
        cases.append(
            try storeCase(name, "Two 0.4.6 scenes. " + note + " Then save().") { recorder in
                recorder.seed("scenes.v1", text: SceneLiteral.array([v046, studio046]))
                seedSelection(recorder)
                let store = SceneStore(defaults: recorder.suite.defaults)
                recorder.step("SceneStore(defaults:)", store)
                store.save()
                recorder.step("save()", store)
            })
    }
    return cases
}

@MainActor
private func storeCase(
    _ name: String, _ note: String, _ body: (Recorder) throws -> Void
) throws -> FixtureValue {
    let recorder = try Recorder()
    defer { recorder.suite.destroy() }
    try body(recorder)
    return recorder.result(name: name, note: note)
}

/// Seeds a throwaway suite and records, after each step, the state of the
/// object under test and everything stored in the suite.
@MainActor
private final class Recorder {
    let suite: ThrowawaySuite
    private var seedBytes: [String: Data] = [:]
    private var seeds: [FixtureValue] = []
    private var steps: [FixtureValue] = []

    init() throws {
        suite = try ThrowawaySuite()
    }

    func seed(_ key: String, text: String) {
        seed(key, data: Data(text.utf8))
    }

    func seed(_ key: String, data: Data) {
        suite.defaults.set(data, forKey: key)
        seedBytes[key] = data
        seeds.append(
            .object([("key", .string(key)), ("plist_type", .string("data")), ("bytes", bytes(data))]))
    }

    func seed(_ key: String, string: String) {
        suite.defaults.set(string, forKey: key)
        seeds.append(
            .object([("key", .string(key)), ("plist_type", .string("string")), ("value", .string(string))]))
    }

    func step(
        _ description: String, _ store: SceneStore, scenes: Bool = false,
        extra: [(String, FixtureValue)] = []
    ) {
        record(description, [("store", storeValue(store, scenes: scenes))] + extra)
    }

    func step(_ description: String, _ controller: LightController) {
        record(description, [("lights", lightsValue(controller))])
    }

    func step(_ description: String, extra: [(String, FixtureValue)] = []) {
        record(description, extra)
    }

    private func record(_ description: String, _ fields: [(String, FixtureValue)]) {
        steps.append(
            .object([("step", .string(description))] + fields + [("defaults", suite.dump(seeds: seedBytes))])
        )
    }

    func result(name: String, note: String) -> FixtureValue {
        .object([
            ("name", .string(name)),
            ("note", .string(note)),
            ("seed", .array(seeds)),
            ("steps", .array(steps)),
        ])
    }
}

/// A `UserDefaults` suite nobody else uses, never the standard one and never
/// the app's domain.
private final class ThrowawaySuite {
    let name = "openlens.tests.characterization.k4.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func destroy() {
        defaults.removePersistentDomain(forName: name)
    }

    func dump(seeds: [String: Data]) -> FixtureValue {
        let domain = defaults.persistentDomain(forName: name) ?? [:]
        return .object(
            domain.keys.sorted().map { key in (key, storedValue(domain[key] as Any, seeds: seeds)) }
        )
    }
}

private func storedValue(_ value: Any, seeds: [String: Data]) -> FixtureValue {
    switch value {
    case let data as Data:
        let match = seeds.keys.sorted().first { seeds[$0] == data }
        var fields: [(String, FixtureValue)] = [
            ("plist_type", .string("data")),
            ("identical_to_seed", match.map(FixtureValue.string) ?? .null),
        ]
        // A seed's bytes are fixed; anything else was written by JSONEncoder.
        fields.append(match == nil ? ("swift_json", swiftJSON(data)) : ("bytes", bytes(data)))
        return .object(fields)
    case let string as String:
        return .object([("plist_type", .string("string")), ("value", .string(string))])
    case is Date:
        return .object([("plist_type", .string("date"))])
    case let number as NSNumber:
        if CFGetTypeID(number) == CFBooleanGetTypeID() {
            return .object([("plist_type", .string("boolean")), ("value", .bool(number.boolValue))])
        }
        if CFNumberIsFloatType(number) {
            return .object([("plist_type", .string("real")), ("value", doubleValue(number.doubleValue))])
        }
        return .object([("plist_type", .string("integer")), ("value", .int(number.intValue))])
    default:
        return .object([("plist_type", .string("other: \(type(of: value))"))])
    }
}

@MainActor
private func storeValue(_ store: SceneStore, scenes: Bool) -> FixtureValue {
    let readability: FixtureValue
    switch store.readability {
    case .empty:
        readability = .object([("case", .string("empty"))])
    case .loaded:
        readability = .object([("case", .string("loaded"))])
    case .unreadable(let message):
        readability = .object([("case", .string("unreadable")), ("message", .string(message))])
    }
    var fields: [(String, FixtureValue)] = [
        ("readability", readability),
        ("isUnreadable", .bool(store.isUnreadable)),
        (
            "scene_ids",
            .array(store.scenes.map { FixtureValue.string($0.id.uuidString) })
        ),
        ("scene_names", .array(store.scenes.map { FixtureValue.string($0.name) })),
        ("selectedSceneID", store.selectedSceneID.map { FixtureValue.string($0.uuidString) } ?? .null),
    ]
    if scenes {
        fields.append(("scenes", .array(store.scenes.map(sceneValue))))
    }
    return .object(fields)
}

// MARK: - key-lights.json

@MainActor
private func keyLightCases() throws -> [FixtureValue] {
    var cases: [FixtureValue] = []

    func devices(_ name: String, _ note: String, _ input: String) -> FixtureValue {
        decodeCase(name, note, input, as: [KeyLightDevice].self) { .array($0.map(deviceValue)) }
    }

    let right =
        #"{ "serialNumber": "CW41L1A01234", "displayName": "Right", "productName": "Elgato Key Light", "#
        + #""host": "192.168.2.75", "port": 9123, "isManual": false }"#
    let left =
        #"{ "serialNumber": "CW31L1A00160", "displayName": "Left", "productName": "Elgato Key Light Air", "#
        + #""host": "fe80::1%en0", "port": 9124, "isManual": true }"#
    let knownLights = "[\n  \(right),\n  \(left)\n]\n"

    cases += [
        devices("known_lights", "Two devices, the first not alphabetically first.", knownLights),
        devices("empty", "No devices.", "[ ]\n"),
        devices(
            "missing_port", "A device without port.",
            #"[ { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "isManual": false } ]"#
        ),
        devices(
            "missing_is_manual", "A device without isManual.",
            #"[ { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "port": 9123 } ]"#
        ),
        devices(
            "missing_product_name", "A device without productName.",
            #"[ { "serialNumber": "A", "displayName": "B", "host": "h", "port": 9123, "isManual": false } ]"#),
        devices(
            "extra_id_key", "A device carrying an id key, which is computed and not stored.",
            #"[ { "id": "X", "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "#
                + #""port": 9123, "isManual": false } ]"#),
        devices(
            "port_spellings", "port as 9123.0, 70000, -1 and 0.",
            "[\n"
                + [
                    #"{ "serialNumber": "A", "displayName": "", "productName": "", "host": "", "port": 9123.0, "#
                        + #""isManual": false }"#,
                    #"{ "serialNumber": "B", "displayName": "", "productName": "", "host": "", "port": 70000, "#
                        + #""isManual": false }"#,
                    #"{ "serialNumber": "C", "displayName": "", "productName": "", "host": "", "port": -1, "#
                        + #""isManual": false }"#,
                    #"{ "serialNumber": "", "displayName": "", "productName": "", "host": "", "port": 0, "#
                        + #""isManual": false }"#,
                ].joined(separator: ",\n") + "\n]\n"),
        devices(
            "port_fractional", "port as 9123.5.",
            #"[ { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "port": 9123.5, "#
                + #""isManual": false } ]"#),
        devices(
            "port_as_string", "port as a string.",
            #"[ { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "port": "9123", "#
                + #""isManual": false } ]"#),
        devices(
            "is_manual_as_number", "isManual as 0.",
            #"[ { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "port": 9123, "#
                + #""isManual": 0 } ]"#),
    ]

    func encodedDevices(_ name: String, _ note: String, _ value: [KeyLightDevice]) -> FixtureValue {
        encodeCase(name, note, value) { .array($0.map(deviceValue)) }
    }
    var manual = KeyLightDevice(
        serialNumber: "CW31L1A00160", displayName: "Studio links", host: "fe80::1%en0", port: 9124)
    manual.isManual = true
    cases += [
        encodedDevices(
            "init_defaults", "KeyLightDevice(serialNumber:displayName:host:) with every default.",
            [KeyLightDevice(serialNumber: "ABC", displayName: "Left", host: "192.168.2.75")]),
        encodedDevices("manual_ipv6", "A manual device on an IPv6 link-local address.", [manual]),
        encodedDevices(
            "escaping", "Strings JSONEncoder may escape.",
            [
                KeyLightDevice(
                    serialNumber: "A/B", displayName: "Licht \u{201C}links\u{201D} \u{1F4A1}",
                    productName: "Elgato Key Light", host: "http://192.0.2.1/x", port: 1)
            ]),
    ]

    func state(_ name: String, _ note: String, _ input: String) -> FixtureValue {
        decodeCase(name, note, input, as: KeyLightState.self) { value in
            .object([
                ("decoded", stateValue(value)),
                (
                    "designated_init_with_same_values",
                    stateValue(
                        KeyLightState(isOn: value.isOn, brightness: value.brightness, mired: value.mired))
                ),
            ])
        }
    }
    let stateInputs: [(String, String, String)] = [
        (
            "in_range", "Defaults of the designated initialiser.",
            #"{ "isOn": true, "brightness": 20, "mired": 213 }"#
        ),
        ("lower_bounds", "brightness 0, mired 143.", #"{ "isOn": false, "brightness": 0, "mired": 143 }"#),
        ("upper_bounds", "brightness 100, mired 344.", #"{ "isOn": true, "brightness": 100, "mired": 344 }"#),
        ("just_below", "brightness -1, mired 142.", #"{ "isOn": true, "brightness": -1, "mired": 142 }"#),
        ("just_above", "brightness 101, mired 345.", #"{ "isOn": true, "brightness": 101, "mired": 345 }"#),
        ("far_out", "brightness 150, mired 1000.", #"{ "isOn": true, "brightness": 150, "mired": 1000 }"#),
        (
            "zero_and_negative", "brightness -50, mired 0.",
            #"{ "isOn": true, "brightness": -50, "mired": 0 }"#
        ),
        (
            "int_extremes", "Int.min and Int.max.",
            #"{ "isOn": true, "brightness": -9223372036854775808, "mired": 9223372036854775807 }"#
        ),
        (
            "int_overflow", "One past Int.max.",
            #"{ "isOn": true, "brightness": 9223372036854775808, "mired": 213 }"#
        ),
        ("integral_double", "brightness 25.0.", #"{ "isOn": true, "brightness": 25.0, "mired": 213 }"#),
        ("exponent", "brightness 2.5e1, mired 1E2.", #"{ "isOn": true, "brightness": 2.5e1, "mired": 1E2 }"#),
        ("fractional", "brightness 25.5.", #"{ "isOn": true, "brightness": 25.5, "mired": 213 }"#),
        ("negative_zero", "brightness -0.", #"{ "isOn": true, "brightness": -0, "mired": 213 }"#),
        ("string_number", "brightness as a string.", #"{ "isOn": true, "brightness": "25", "mired": 213 }"#),
        ("is_on_as_number", "isOn as 1.", #"{ "isOn": 1, "brightness": 25, "mired": 213 }"#),
        ("missing_mired", "mired missing.", #"{ "isOn": true, "brightness": 25 }"#),
        ("null_brightness", "brightness null.", #"{ "isOn": true, "brightness": null, "mired": 213 }"#),
    ]
    cases += stateInputs.map { state($0.0, $0.1, $0.2) }

    // The real load and save path: LightController against a throwaway suite.
    // The client refuses every request, and nothing here starts discovery.
    func controller(_ recorder: Recorder) -> LightController {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingURLProtocol.self]
        return LightController(
            client: KeyLightClient(session: URLSession(configuration: configuration)),
            defaults: recorder.suite.defaults,
            debounce: .milliseconds(1)
        )
    }

    cases.append(
        try storeCase(
            "controller_known_lights", "Two stored devices loaded, then forgotten one by one."
        ) { recorder in
            recorder.seed("lights.known.v1", text: knownLights)
            let lights = controller(recorder)
            recorder.step("LightController(client:defaults:debounce:)", lights)
            lights.forget("UNKNOWN")
            recorder.step("forget(\"UNKNOWN\")", lights)
            lights.forget("CW41L1A01234")
            recorder.step("forget(\"CW41L1A01234\")", lights)
            lights.forget("CW31L1A00160")
            recorder.step("forget(\"CW31L1A00160\")", lights)
        })
    cases.append(
        try storeCase(
            "controller_duplicates_and_odd_ports", "Two devices sharing a serial, odd ports; one forgotten."
        ) { recorder in
            let input =
                "[\n"
                + [
                    #"{ "serialNumber": "DUP", "displayName": "B", "productName": "", "host": "h1", "port": 70000, "#
                        + #""isManual": false }"#,
                    #"{ "serialNumber": "DUP", "displayName": "A", "productName": "", "host": "h2", "port": -1, "#
                        + #""isManual": true }"#,
                    #"{ "serialNumber": "", "displayName": "", "productName": "", "host": "", "port": 0, "#
                        + #""isManual": false }"#,
                ].joined(separator: ",\n") + "\n]\n"
            recorder.seed("lights.known.v1", text: input)
            let lights = controller(recorder)
            recorder.step("LightController(client:defaults:debounce:)", lights)
            lights.forget("UNKNOWN")
            recorder.step("forget(\"UNKNOWN\")", lights)
            lights.forget("DUP")
            recorder.step("forget(\"DUP\")", lights)
        })
    cases.append(
        try storeCase(
            "controller_undecodable", "One stored device lacks port; then forget is called."
        ) { recorder in
            recorder.seed(
                "lights.known.v1",
                text: "[\n  \(right),\n"
                    + #"  { "serialNumber": "A", "displayName": "B", "productName": "C", "host": "h", "#
                    + #""isManual": false }"# + "\n]\n")
            let lights = controller(recorder)
            recorder.step("LightController(client:defaults:debounce:)", lights)
            lights.forget("UNKNOWN")
            recorder.step("forget(\"UNKNOWN\")", lights)
        })
    cases.append(
        try storeCase("controller_absent", "Nothing stored; then forget is called.") { recorder in
            let lights = controller(recorder)
            recorder.step("LightController(client:defaults:debounce:)", lights)
            lights.forget("UNKNOWN")
            recorder.step("forget(\"UNKNOWN\")", lights)
        })
    cases.append(
        try storeCase(
            "controller_stored_as_string", "lights.known.v1 holds the JSON as a string; then forget."
        ) { recorder in
            recorder.seed("lights.known.v1", string: knownLights)
            let lights = controller(recorder)
            recorder.step("LightController(client:defaults:debounce:)", lights)
            lights.forget("UNKNOWN")
            recorder.step("forget(\"UNKNOWN\")", lights)
        })
    return cases
}

/// Fails every request, so a load or save path that unexpectedly reached for
/// the network could not touch a real lamp.
private final class RefusingURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor
private func lightsValue(_ controller: LightController) -> FixtureValue {
    .array(
        controller.lights.map { entry in
            .object([
                ("device", deviceValue(entry.device)),
                ("state", stateValue(entry.state)),
                ("isReachable", entry.isReachable.map(FixtureValue.bool) ?? .null),
                ("lastError", entry.lastError.map(FixtureValue.string) ?? .null),
            ])
        })
}

// MARK: - matte.json

@MainActor
private func matteCases() throws -> [FixtureValue] {
    var cases: [FixtureValue] = []

    func matte(_ name: String, _ note: String, _ input: String) -> FixtureValue {
        decodeCase(name, note, input, as: MatteSettings.self, describe: matteValue)
    }
    func members(_ list: [String]) -> String {
        "{\n  " + list.joined(separator: ",\n  ") + "\n}\n"
    }
    let complete = [
        #""quality": "fast""#, #""edgeDetail": 0.5"#, #""softness": 0.3"#, #""stability": 0.2"#,
        #""shrink": 0"#, #""blur": 0.3333333333333333"#,
    ]
    func without(_ key: String) -> [String] {
        complete.filter { !$0.hasPrefix(quoted(key)) }
    }

    cases += [
        matte("complete_standard", "Every key, the standard values.", members(complete)),
        matte(
            "complete_custom", "Every key, other values.",
            members([
                #""quality": "accurate""#, #""edgeDetail": 1"#, #""softness": 0"#, #""stability": 0.9"#,
                #""shrink": 0.5"#, #""blur": 1"#,
            ])),
        matte(
            "incomplete_no_blur", "Without blur, the shape of the unreleased bd97083.",
            members(without("blur"))),
        matte("incomplete_no_quality", "Without quality.", members(without("quality"))),
        matte("incomplete_no_edge_detail", "Without edgeDetail.", members(without("edgeDetail"))),
        matte("empty_object", "{}.", "{ }\n"),
        matte("null_member", "shrink is null.", members(without("shrink") + [#""shrink": null"#])),
        matte("extra_key", "Every key plus one no version writes.", members(complete + [#""feather": 2"#])),
        matte(
            "quality_wrong_case", "quality \"Fast\".",
            members(without("quality") + [#""quality": "Fast""#])),
        matte(
            "quality_unknown", "quality \"ultra\".",
            members(without("quality") + [#""quality": "ultra""#])),
        matte(
            "out_of_range", "stability 5, shrink -1, edgeDetail 2, blur 1e3: not range-checked.",
            members([
                #""quality": "balanced""#, #""edgeDetail": 2"#, #""softness": -0.5"#, #""stability": 5"#,
                #""shrink": -1"#, #""blur": 1e3"#,
            ])),
        matte(
            "number_as_string", "softness as a string.",
            members(without("softness") + [#""softness": "0.3""#])),
        matte("top_level_array", "An array instead of an object.", "[ ]\n"),
    ]

    func encodedMatte(_ name: String, _ note: String, _ value: MatteSettings) -> FixtureValue {
        encodeCase(name, note, value, describe: matteValue)
    }
    var nanBlur = MatteSettings.standard
    nanBlur.blur = .nan
    var infiniteShrink = MatteSettings.standard
    infiniteShrink.shrink = -.infinity
    cases += [
        encodedMatte("standard", "MatteSettings.standard.", .standard),
        encodedMatte(
            "balanced_custom", "quality .balanced, other values.",
            MatteSettings(
                quality: .balanced, edgeDetail: 0.25, softness: 0.75, stability: 0.9, shrink: 0.5, blur: 0.1)),
        encodedMatte(
            "accurate_zeros", "quality .accurate, every number 0.",
            MatteSettings(
                quality: .accurate, edgeDetail: 0, softness: 0, stability: 0, shrink: 0, blur: 0)),
        encodedMatte("encode_nan_blur", "blur = .nan.", nanBlur),
        encodedMatte("encode_negative_infinite_shrink", "shrink = -.infinity.", infiniteShrink),
    ]

    // AppModel owns this key but is not compiled into the test target and is
    // hard-wired to UserDefaults.standard, so its two statements are replayed
    // verbatim against a throwaway suite instead.
    let matteKey = "background.matte.v1"
    cases.append(
        try storeCase(
            "appmodel_replica",
            "Replica of AppModel.swift:44 (write) and :89-93 (read), not the real path: AppModel is "
                + "outside the test target and uses UserDefaults.standard."
        ) { recorder in
            let defaults = recorder.suite.defaults
            func read() -> FixtureValue {
                if let data = defaults.data(forKey: matteKey),
                    let saved = try? JSONDecoder().decode(MatteSettings.self, from: data)
                {
                    return .object([("result", .string("decoded")), ("value", matteValue(saved))])
                }
                return .object([("result", .string("nil: AppModel keeps MatteSettings.standard"))])
            }
            var custom = MatteSettings.standard
            custom.quality = .accurate
            custom.shrink = 0.25
            defaults.set(try? JSONEncoder().encode(custom), forKey: matteKey)
            recorder.step("write custom", extra: [("read_back", read())])
            defaults.set(try? JSONEncoder().encode(nanBlur), forKey: matteKey)
            recorder.step("write blur = .nan", extra: [("read_back", read())])
            recorder.seed(matteKey, text: members(without("blur")))
            recorder.step("stored without blur", extra: [("read_back", read())])
            recorder.seed(matteKey, string: members(complete))
            recorder.step("stored as a string", extra: [("read_back", read())])
        })
    return cases
}

// MARK: - geometry.json

private func geometryCases() -> [FixtureValue] {
    var cases: [FixtureValue] = []

    func encoded<Value: Encodable>(
        _ name: String, _ value: Value, _ describe: (Value) -> FixtureValue
    ) -> FixtureValue {
        encodeCase(name, "", value, describe: describe)
    }
    cases += [
        encoded("point_half", CGPoint(x: 0.5, y: 0.5), pointValue),
        encoded("point_zero", CGPoint.zero, pointValue),
        encoded("point_negative_zero_and_tiny", CGPoint(x: -0.0, y: 1e-7), pointValue),
        encoded("point_large", CGPoint(x: 1e21, y: 1e16), pointValue),
        encoded("point_unrounded", CGPoint(x: 0.1 + 0.2, y: 1.0 / 3), pointValue),
        encoded("point_extremes", CGPoint(x: 5e-324, y: CGFloat.greatestFiniteMagnitude), pointValue),
        encoded("point_nan", CGPoint(x: CGFloat.nan, y: 0), pointValue),
        encoded("rect_overlay_default", CGRect(x: 0.72, y: 0.72, width: 0.24, height: 0.24), rectValue),
        encoded("rect_zero", CGRect.zero, rectValue),
        encoded("rect_negative_size", CGRect(x: 0.5, y: 0.5, width: -0.2, height: 0.3), rectValue),
        encoded("rect_null", CGRect.null, rectValue),
        encoded("rect_infinite", CGRect.infinite, rectValue),
        encoded("size_hd", CGSize(width: 1920, height: 1080), sizeValue),
        encoded("crop_identity", CropState.identity, cropValue),
        encoded("crop_custom", CropState(center: CGPoint(x: 0.4, y: 0.6), zoom: 1.8), cropValue),
        encoded("cgfloat_one", CGFloat(1), { numberValue($0) }),
        encoded("double_one", 1.0, { doubleValue($0) }),
    ]

    func point(_ name: String, _ input: String) -> FixtureValue {
        decodeCase(name, "", input, as: CGPoint.self, describe: pointValue)
    }
    func rect(_ name: String, _ input: String) -> FixtureValue {
        decodeCase(name, "", input, as: CGRect.self, describe: rectValue)
    }
    cases += [
        point("decode_point_pair", "[0.5, 0.5]"),
        point("decode_point_integers", "[1, 0]"),
        point("decode_point_negative_zero", "[-0.0, -0]"),
        point("decode_point_three_elements", "[0.5, 0.5, 0.9]"),
        point("decode_point_one_element", "[0.5]"),
        point("decode_point_empty", "[ ]"),
        point("decode_point_object", #"{ "x": 0.5, "y": 0.5 }"#),
        point("decode_point_strings", #"[ "0.5", "0.5" ]"#),
        point("decode_point_null_member", "[null, 0.5]"),
        point("decode_point_overflow", "[1e400, 0]"),
        point("decode_point_underflow", "[1e-400, 0]"),
        rect("decode_rect_nested", "[[0.72, 0.72], [0.24, 0.24]]"),
        rect("decode_rect_negative_size", "[[0.5, 0.5], [-0.2, 0.3]]"),
        rect("decode_rect_three_pairs", "[[0.72, 0.72], [0.24, 0.24], [1, 1]]"),
        rect("decode_rect_flat", "[0.72, 0.72, 0.24, 0.24]"),
        rect(
            "decode_rect_object",
            #"{ "origin": { "x": 0.72, "y": 0.72 }, "size": { "width": 0.24, "height": 0.24 } }"#),
        decodeCase("decode_size_pair", "", "[1920, 1080]", as: CGSize.self, describe: sizeValue),
        decodeCase(
            "decode_crop", "", #"{ "center": [0.5, 0.5], "zoom": 1 }"#, as: CropState.self,
            describe: cropValue),
        decodeCase(
            "decode_crop_zoom_null", "", #"{ "center": [0.5, 0.5], "zoom": null }"#, as: CropState.self,
            describe: cropValue),
    ]
    return cases
}

// MARK: - Case builders

private func decodeCase<Value: Codable>(
    _ name: String, _ note: String, _ input: String, as type: Value.Type,
    describe: (Value) -> FixtureValue
) -> FixtureValue {
    let data = Data(input.utf8)
    var fields: [(String, FixtureValue)] = [
        ("name", .string(name)),
        ("note", .string(note)),
        ("type", .string(String(describing: type))),
        ("input", bytes(data)),
    ]
    do {
        let value = try JSONDecoder().decode(type, from: data)
        fields.append(("decode", .object([("result", .string("ok")), ("value", describe(value))])))
        fields.append(("reencode", encoding { try JSONEncoder().encode(value) }))
    } catch {
        fields.append(("decode", failure(error)))
    }
    return .object(fields)
}

private func encodeCase<Value: Encodable>(
    _ name: String, _ note: String, _ value: Value, describe: (Value) -> FixtureValue
) -> FixtureValue {
    .object([
        ("name", .string(name)),
        ("note", .string(note)),
        ("type", .string(String(describing: Value.self))),
        ("value", describe(value)),
        ("encode", encoding { try JSONEncoder().encode(value) }),
    ])
}

private func encoding(_ body: () throws -> Data) -> FixtureValue {
    do {
        return .object([("result", .string("ok")), ("output", swiftJSON(try body()))])
    } catch {
        return failure(error)
    }
}

private func failure(_ error: Error) -> FixtureValue {
    .object([("result", .string("error")), ("error", errorValue(error))])
}

// MARK: - Value descriptions

private func sceneValue(_ scene: CameraScene) -> FixtureValue {
    .object([
        ("id", .string(scene.id.uuidString)),
        ("name", .string(scene.name)),
        ("deviceID", .string(scene.deviceID)),
        ("deviceName", .string(scene.deviceName)),
        ("crop", cropValue(scene.crop)),
        ("mirrored", .bool(scene.mirrored)),
        ("quality", .string(scene.quality.rawValue)),
        ("overlayEnabled", .bool(scene.overlayEnabled)),
        ("overlayRect", rectValue(scene.overlayRect)),
        ("overlayOpacity", doubleValue(scene.overlayOpacity)),
        ("backgroundEnabled", .bool(scene.backgroundEnabled)),
        ("backgroundBlurEnabled", .bool(scene.backgroundBlurEnabled)),
        ("cameraScale", doubleValue(scene.cameraScale)),
        ("adjustments", adjustmentsValue(scene.adjustments)),
        ("lighting", lightingValue(scene.lighting)),
    ])
}

private func adjustmentsValue(_ value: ImageAdjustments) -> FixtureValue {
    .object([
        ("exposure", doubleValue(value.exposure)),
        ("blackPoint", doubleValue(value.blackPoint)),
        ("whitePoint", doubleValue(value.whitePoint)),
        ("midtones", doubleValue(value.midtones)),
        ("contrast", doubleValue(value.contrast)),
        ("saturation", doubleValue(value.saturation)),
        ("temperature", doubleValue(value.temperature)),
        ("tint", doubleValue(value.tint)),
        ("shadowWarmth", doubleValue(value.shadowWarmth)),
        ("highlightWarmth", doubleValue(value.highlightWarmth)),
    ])
}

private func lightingValue(_ value: SceneLighting) -> FixtureValue {
    .object([
        ("isEnabled", .bool(value.isEnabled)),
        ("lights", .object(value.lights.keys.sorted().map { ($0, stateValue(value.lights[$0]!)) })),
    ])
}

private func stateValue(_ value: KeyLightState) -> FixtureValue {
    .object([
        ("isOn", .bool(value.isOn)),
        ("brightness", .int(value.brightness)),
        ("mired", .int(value.mired)),
    ])
}

private func deviceValue(_ value: KeyLightDevice) -> FixtureValue {
    .object([
        ("serialNumber", .string(value.serialNumber)),
        ("displayName", .string(value.displayName)),
        ("productName", .string(value.productName)),
        ("host", .string(value.host)),
        ("port", .int(value.port)),
        ("isManual", .bool(value.isManual)),
    ])
}

private func matteValue(_ value: MatteSettings) -> FixtureValue {
    .object([
        ("quality", .string(value.quality.rawValue)),
        ("edgeDetail", doubleValue(value.edgeDetail)),
        ("softness", doubleValue(value.softness)),
        ("stability", doubleValue(value.stability)),
        ("shrink", doubleValue(value.shrink)),
        ("blur", doubleValue(value.blur)),
    ])
}

private func cropValue(_ value: CropState) -> FixtureValue {
    .object([("center", pointValue(value.center)), ("zoom", numberValue(value.zoom))])
}

private func pointValue(_ value: CGPoint) -> FixtureValue {
    .object([("x", numberValue(value.x)), ("y", numberValue(value.y))])
}

private func sizeValue(_ value: CGSize) -> FixtureValue {
    .object([("width", numberValue(value.width)), ("height", numberValue(value.height))])
}

/// Origin and size as stored, not `minX` and friends, which standardise.
private func rectValue(_ value: CGRect) -> FixtureValue {
    .object([("origin", pointValue(value.origin)), ("size", sizeValue(value.size))])
}

private func numberValue(_ value: CGFloat) -> FixtureValue {
    doubleValue(Double(value))
}

private func doubleValue(_ value: Double) -> FixtureValue {
    let hex = String(value.bitPattern, radix: 16)
    return .object([
        ("repr", .string(value.description)),
        ("bits", .string("0x" + String(repeating: "0", count: 16 - hex.count) + hex)),
    ])
}

private func errorValue(_ error: Error) -> FixtureValue {
    var fields: [(String, FixtureValue)]
    switch error {
    case DecodingError.typeMismatch(let type, let context):
        fields = [("kind", .string("DecodingError.typeMismatch")), ("type", .string("\(type)"))]
        fields += contextValue(context.codingPath, context.debugDescription, context.underlyingError)
    case DecodingError.valueNotFound(let type, let context):
        fields = [("kind", .string("DecodingError.valueNotFound")), ("type", .string("\(type)"))]
        fields += contextValue(context.codingPath, context.debugDescription, context.underlyingError)
    case DecodingError.keyNotFound(let key, let context):
        fields = [("kind", .string("DecodingError.keyNotFound")), ("key", .string(key.stringValue))]
        fields += contextValue(context.codingPath, context.debugDescription, context.underlyingError)
    case DecodingError.dataCorrupted(let context):
        fields = [("kind", .string("DecodingError.dataCorrupted"))]
        fields += contextValue(context.codingPath, context.debugDescription, context.underlyingError)
    case EncodingError.invalidValue(let value, let context):
        fields = [("kind", .string("EncodingError.invalidValue")), ("value", .string("\(value)"))]
        fields += contextValue(context.codingPath, context.debugDescription, context.underlyingError)
    default:
        fields = [("kind", .string("\(type(of: error))"))]
    }
    fields.append(("localizedDescription", .string(error.localizedDescription)))
    return .object(fields)
}

private func contextValue(
    _ codingPath: [CodingKey], _ debugDescription: String, _ underlying: Error?
) -> [(String, FixtureValue)] {
    var underlyingValue = FixtureValue.null
    if let underlying {
        let error = underlying as NSError
        underlyingValue = .object([
            ("domain", .string(error.domain)),
            ("code", .int(error.code)),
            (
                "NSDebugDescription",
                (error.userInfo[NSDebugDescriptionErrorKey] as? String).map(FixtureValue.string) ?? .null
            ),
        ])
    }
    return [
        ("codingPath", .array(codingPath.map { FixtureValue.string($0.stringValue) })),
        ("debugDescription", .string(debugDescription)),
        ("underlyingError", underlyingValue),
    ]
}

// MARK: - Bytes

private func bytes(_ data: Data) -> FixtureValue {
    .object([
        ("length", .int(data.count)),
        ("text", String(data: data, encoding: .utf8).map(FixtureValue.string) ?? .null),
        ("hex", .string(hexString(data))),
    ])
}

/// Swift's output with its member order made canonical; see `conventions`.
private func swiftJSON(_ data: Data) -> FixtureValue {
    guard let raw = try? RawJSONParser.parse(data) else {
        return .object([("raw_length", .int(data.count)), ("unparsed", bytes(data))])
    }
    return .object([
        ("raw_length", .int(data.count)),
        ("canonical", bytes(Data(raw.canonicalBytes))),
        ("keys", raw.memberKeys),
    ])
}

private func hexString(_ data: Data) -> String {
    let digits = Array("0123456789abcdef")
    var out = ""
    out.reserveCapacity(data.count * 2)
    for byte in data {
        out.append(digits[Int(byte >> 4)])
        out.append(digits[Int(byte & 0x0F)])
    }
    return out
}

private func sha256(_ data: Data) -> String {
    hexString(Data(SHA256.hash(data: data)))
}

// MARK: - Canonical member order

/// JSON kept as written: scalars are the exact bytes of their literal, so
/// reordering members changes nothing else.
private indirect enum RawJSON {
    case scalar([UInt8])
    case array([RawJSON])
    case object([(key: [UInt8], value: RawJSON)])

    var canonicalBytes: [UInt8] {
        switch self {
        case .scalar(let literal):
            return literal
        case .array(let items):
            return [UInt8(ascii: "[")]
                + Array(items.map(\.canonicalBytes).joined(separator: [UInt8(ascii: ",")]))
                + [UInt8(ascii: "]")]
        case .object(let members):
            // By the bytes between the quotes, as written.
            let sorted = members.sorted {
                $0.key.dropFirst().dropLast().lexicographicallyPrecedes($1.key.dropFirst().dropLast())
            }
            let parts = sorted.map { $0.key + [UInt8(ascii: ":")] + $0.value.canonicalBytes }
            return [UInt8(ascii: "{")] + Array(parts.joined(separator: [UInt8(ascii: ",")]))
                + [UInt8(ascii: "}")]
        }
    }

    var memberKeys: FixtureValue {
        switch self {
        case .scalar:
            return .null
        case .array(let items):
            return .array(items.map(\.memberKeys))
        case .object(let members):
            let names = members.map { $0.key.dropFirst().dropLast() }
                .sorted { $0.lexicographicallyPrecedes($1) }
                .map { FixtureValue.string(String(decoding: $0, as: UTF8.self)) }
            return .array(names)
        }
    }
}

private struct RawJSONParser {
    struct Failure: Error {
        let offset: Int
    }

    private let bytes: [UInt8]
    private var index = 0

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    static func parse(_ data: Data) throws -> RawJSON {
        var parser = RawJSONParser(bytes: Array(data))
        parser.skipWhitespace()
        let value = try parser.parseValue()
        parser.skipWhitespace()
        guard parser.index == parser.bytes.count else { throw Failure(offset: parser.index) }
        return value
    }

    private static let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    private static let numberBytes = Set("-+.0123456789eE".utf8)
    private static let words: Set<[UInt8]> = [Array("true".utf8), Array("false".utf8), Array("null".utf8)]

    private var current: UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func skipWhitespace() {
        while let byte = current, Self.whitespace.contains(byte) {
            index += 1
        }
    }

    private mutating func expect(_ byte: Unicode.Scalar) throws {
        guard current == UInt8(ascii: byte) else { throw Failure(offset: index) }
        index += 1
    }

    private mutating func parseValue() throws -> RawJSON {
        switch current {
        case UInt8(ascii: "{"):
            return try parseObject()
        case UInt8(ascii: "["):
            return try parseArray()
        case UInt8(ascii: "\""):
            return .scalar(try parseString())
        case .some:
            return .scalar(try parseBare())
        case .none:
            throw Failure(offset: index)
        }
    }

    private mutating func parseString() throws -> [UInt8] {
        let start = index
        index += 1
        while let byte = current {
            if byte == UInt8(ascii: "\\") {
                index += 2
            } else if byte == UInt8(ascii: "\"") {
                index += 1
                return Array(bytes[start..<index])
            } else {
                index += 1
            }
        }
        throw Failure(offset: start)
    }

    private mutating func parseBare() throws -> [UInt8] {
        let start = index
        while let byte = current, Self.numberBytes.contains(byte) || (0x61...0x7A).contains(byte) {
            index += 1
        }
        let literal = Array(bytes[start..<index])
        let isNumber = !literal.isEmpty && literal.allSatisfy { Self.numberBytes.contains($0) }
        guard isNumber || Self.words.contains(literal) else { throw Failure(offset: start) }
        return literal
    }

    private mutating func parseArray() throws -> RawJSON {
        try expect("[")
        var items: [RawJSON] = []
        skipWhitespace()
        if current == UInt8(ascii: "]") {
            index += 1
            return .array(items)
        }
        while true {
            skipWhitespace()
            items.append(try parseValue())
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
            } else {
                try expect("]")
                return .array(items)
            }
        }
    }

    private mutating func parseObject() throws -> RawJSON {
        try expect("{")
        var members: [(key: [UInt8], value: RawJSON)] = []
        skipWhitespace()
        if current == UInt8(ascii: "}") {
            index += 1
            return .object(members)
        }
        while true {
            skipWhitespace()
            guard current == UInt8(ascii: "\"") else { throw Failure(offset: index) }
            let key = try parseString()
            skipWhitespace()
            try expect(":")
            skipWhitespace()
            members.append((key, try parseValue()))
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
            } else {
                try expect("}")
                return .object(members)
            }
        }
    }
}

// MARK: - Fixture writer

/// A JSON value written in a fixed order with fixed formatting, so two runs
/// produce the same bytes. No floating-point case: doubles go through
/// `doubleValue`.
private indirect enum FixtureValue {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([FixtureValue])
    case object([(String, FixtureValue)])

    func serialized() -> Data {
        var out = ""
        write(into: &out, indent: 0)
        out += "\n"
        return Data(out.utf8)
    }

    private func write(into out: inout String, indent: Int) {
        let padding = String(repeating: " ", count: indent + 2)
        switch self {
        case .null:
            out += "null"
        case .bool(let value):
            out += value ? "true" : "false"
        case .int(let value):
            out += String(value)
        case .string(let value):
            out += Self.literal(value)
        case .array(let items):
            guard !items.isEmpty else {
                out += "[]"
                return
            }
            out += "[\n"
            for (offset, item) in items.enumerated() {
                out += padding
                item.write(into: &out, indent: indent + 2)
                out += offset == items.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: indent) + "]"
        case .object(let members):
            guard !members.isEmpty else {
                out += "{}"
                return
            }
            out += "{\n"
            for (offset, member) in members.enumerated() {
                out += padding + Self.literal(member.0) + ": "
                member.1.write(into: &out, indent: indent + 2)
                out += offset == members.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: indent) + "}"
        }
    }

    /// ASCII only: everything outside printable ASCII becomes `\u` escapes.
    private static func literal(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"":
                out += "\\\""
            case "\\":
                out += "\\\\"
            case "\n":
                out += "\\n"
            case "\t":
                out += "\\t"
            case "\r":
                out += "\\r"
            default:
                if scalar.value >= 0x20 && scalar.value < 0x7F {
                    out.unicodeScalars.append(scalar)
                } else {
                    for unit in String(scalar).utf16 {
                        let hex = String(unit, radix: 16)
                        out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                    }
                }
            }
        }
        return out + "\""
    }
}
