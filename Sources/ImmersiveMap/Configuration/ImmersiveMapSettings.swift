// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

// The `Configuration` folder: the public settings and the small planner that
// classifies a settings change into the domains it touches. It describes
// intent and performs no runtime side effect: no controllers mutating render,
// tile, camera or UI state, no networking or secrets, no Metal, no tile
// parsing or label decisions. It holds no values of its own: every value
// comes from a style file, and the modifiers change it in place.

public struct ImmersiveMapSettings: Equatable, Sendable {
    /// The language the map's names are shown in, by its code (`"en"`,
    /// `"pl"`, `"pt-BR"`). The tiles' names are looked up by the code's
    /// whole first (`zh-hant`), then by its language part (`zh`, `pt` of
    /// `pt-BR`).
    ///
    /// The presets are the languages the built-in tile service's basemap
    /// carries names in (`presets`), and any other code is a language
    /// too: `LabelLanguage("ka")` shows the names a tile source has under
    /// `name:ka`. A feature with no name in the language falls back as
    /// `LabelFallbackPolicy` says.
    ///
    /// The system's glyphs draw every one of them
    /// (`ImmersiveMapTextGlyphs.system`). The baked ones hold Latin and
    /// Cyrillic letters only, so with them a name in another alphabet
    /// (Japanese, Chinese, Arabic, Greek and the rest) cannot be drawn
    /// and falls back too.
    ///
    /// The engine's style files have `system`, the language of the person using the map.
    public struct LabelLanguage: Hashable, Codable, Sendable {
        public let code: String

        public init(_ code: String) {
            let normalized = code
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: "-")
                .lowercased()
            self.code = normalized.isEmpty ? Self.english.code : normalized
        }

        public var nameFieldSuffix: String {
            code.split(separator: "-").first.map(String.init) ?? Self.english.code
        }

        public var preparedTileCacheNamespaceKey: String {
            String(code.unicodeScalars.map { scalar in
                switch scalar.value {
                case 45, 48...57, 97...122:
                    return Character(scalar)
                default:
                    return "_"
                }
            })
        }

        /// The language of the person using the map: the first of the
        /// system's preferred languages, which is the app's own language
        /// where the person chose one for the app. A style file that names
        /// no language asks for this one. Set a language explicitly for a map that reads the
        /// same for everyone.
        public static var system: LabelLanguage {
            LabelLanguage(systemLanguage: Locale.preferredLanguages.first ?? english.code)
        }

        /// The map's language for one of the system's (`"ru-RU"`,
        /// `"zh-Hant-TW"`, `"nb"`): its language part alone, since the
        /// tiles name a place by language and not by region. Chinese keeps
        /// its script, the one the region writes in when the identifier
        /// names none, and the two written Norwegians are the tiles' one.
        init(systemLanguage identifier: String) {
            let language = Locale.Language(identifier: identifier)
            guard let code = language.languageCode?.identifier.lowercased(), !code.isEmpty else {
                self = Self.english
                return
            }
            switch code {
            case "zh":
                let script = language.script ?? Locale.Language(identifier: language.maximalIdentifier).script
                self = script == .hanTraditional ? Self.chineseTraditional : Self.chineseSimplified
            case "nb", "nn":
                self = Self.norwegian
            default:
                self.init(code)
            }
        }

        public static let arabic = LabelLanguage("ar")
        public static let bulgarian = LabelLanguage("bg")
        /// Chinese in simplified characters, as written in mainland China.
        public static let chineseSimplified = LabelLanguage("zh-Hans")
        /// Chinese in traditional characters, as written in Taiwan and
        /// Hong Kong.
        public static let chineseTraditional = LabelLanguage("zh-Hant")
        public static let croatian = LabelLanguage("hr")
        public static let czech = LabelLanguage("cs")
        public static let danish = LabelLanguage("da")
        public static let dutch = LabelLanguage("nl")
        public static let english = LabelLanguage("en")
        public static let estonian = LabelLanguage("et")
        public static let finnish = LabelLanguage("fi")
        public static let french = LabelLanguage("fr")
        public static let german = LabelLanguage("de")
        public static let greek = LabelLanguage("el")
        public static let hebrew = LabelLanguage("he")
        public static let hindi = LabelLanguage("hi")
        public static let hungarian = LabelLanguage("hu")
        public static let indonesian = LabelLanguage("id")
        public static let irish = LabelLanguage("ga")
        public static let italian = LabelLanguage("it")
        public static let japanese = LabelLanguage("ja")
        public static let korean = LabelLanguage("ko")
        public static let latvian = LabelLanguage("lv")
        public static let lithuanian = LabelLanguage("lt")
        public static let maltese = LabelLanguage("mt")
        public static let marathi = LabelLanguage("mr")
        public static let nepali = LabelLanguage("ne")
        public static let norwegian = LabelLanguage("no")
        public static let persian = LabelLanguage("fa")
        public static let polish = LabelLanguage("pl")
        public static let portuguese = LabelLanguage("pt")
        public static let romanian = LabelLanguage("ro")
        public static let russian = LabelLanguage("ru")
        public static let slovak = LabelLanguage("sk")
        public static let slovenian = LabelLanguage("sl")
        public static let spanish = LabelLanguage("es")
        public static let swedish = LabelLanguage("sv")
        public static let turkish = LabelLanguage("tr")
        public static let ukrainian = LabelLanguage("uk")
        public static let urdu = LabelLanguage("ur")
        public static let vietnamese = LabelLanguage("vi")

        /// Every preset, in the order of their English names: what a
        /// language picker lists.
        public static let presets: [LabelLanguage] = [
            .arabic, .bulgarian, .chineseSimplified, .chineseTraditional, .croatian, .czech, .danish, .dutch,
            .english, .estonian, .finnish, .french, .german, .greek, .hebrew, .hindi, .hungarian, .indonesian,
            .irish, .italian, .japanese, .korean, .latvian, .lithuanian, .maltese, .marathi, .nepali,
            .norwegian, .persian, .polish, .portuguese, .romanian, .russian, .slovak, .slovenian, .spanish,
            .swedish, .turkish, .ukrainian, .urdu, .vietnamese
        ]

        /// The language's name in the language itself ("中文 (简体)",
        /// "Deutsch"), as the system spells it: what a language picker
        /// shows for it.
        public var localizedName: String {
            let locale = Locale(identifier: code)
            return locale.localizedString(forIdentifier: code) ?? code
        }
    }

    /// What a label shows when the feature has no name in the map's
    /// language.
    public enum LabelFallbackPolicy: String, Codable, Sendable {
        /// The English name, then the local name. When the map's language is
        /// written in Latin letters, a local name in Cyrillic, Greek,
        /// Armenian or Georgian is romanized to plain ASCII first, so the map
        /// shows one alphabet ("Georgiyevskiy Lane" for "Георгиевский
        /// переулок" on an English map). A local name in another script is
        /// shown as it is. When the map's language is written in Cyrillic,
        /// Greek, Armenian or Georgian, a local name in that alphabet comes
        /// before the English one ("Охотный Ряд", not "Okhotny Ryad", on a
        /// Russian map).
        case international
        /// The local name as the place spells it, then the English name.
        case localFirst
    }

    public struct RenderLoopSettings: Equatable, Sendable {
        public var forceContinuousRendering: Bool
        /// Requested frame rate while the map is interacting or animating, and
        /// whenever `forceContinuousRendering` keeps the loop running. On
        /// ProMotion displays the link is offered a range from this value up
        /// to 120 Hz, so supporting iPhone, iPad, and MacBook Pro panels
        /// animate at 120; on iPhone that additionally requires the host app
        /// to declare `CADisableMinimumFrameDurationOnPhone` in its
        /// Info.plist. Displays that cannot reach the requested rate clamp to
        /// their own maximum, and thermal pressure or Low Power Mode may cap
        /// the effective rate below this value
        /// (`RenderLoopPacing.PowerConstraintState`).
        public var interactionFramesPerSecond: Int
        /// Low-power cadence for label fades and animated post-processing
        /// such as weather. These get no ProMotion headroom.
        public var labelFadeFramesPerSecond: Int

        public init(forceContinuousRendering: Bool,
                    interactionFramesPerSecond: Int,
                    labelFadeFramesPerSecond: Int) {
            self.forceContinuousRendering = forceContinuousRendering
            self.interactionFramesPerSecond = interactionFramesPerSecond
            self.labelFadeFramesPerSecond = labelFadeFramesPerSecond
        }
    }

    public struct CameraSettings: Equatable, Sendable {
        /// The invisible drag zones in the bottom corners that let one thumb drive
        /// the camera: pitch in the bottom leading corner, zoom in the bottom
        /// trailing one. Both are off in the engine's style files: a zone
        /// captures the drags that would otherwise pan the map there, and
        /// nothing on screen announces it. Turn a zone on
        /// (`cameraControlZones(pitch:zoom:)`) to drive a map on a phone with
        /// one hand.
        /// Touch platforms only; ignored on macOS.
        public struct ControlZoneSettings: Equatable, Sendable {
            public var isPitchZoneEnabled: Bool
            public var isZoomZoneEnabled: Bool

            public init(isPitchZoneEnabled: Bool,
                        isZoomZoneEnabled: Bool) {
                self.isPitchZoneEnabled = isPitchZoneEnabled
                self.isZoomZoneEnabled = isZoomZoneEnabled
            }
        }

        /// A zoom-dependent rotation window for the globe: at zoom 0 the camera
        /// may turn at most `minimumAbsoluteBearing` away from north, and the
        /// window opens linearly to the full `maximumAbsoluteBearing` (or the
        /// half turn) at `unlockZoom`. Off unless an app sets one.
        public struct GlobeBearingLimit: Equatable, Sendable {
            public var minimumAbsoluteBearing: Float
            public var unlockZoom: Double

            public init(minimumAbsoluteBearing: Float, unlockZoom: Double) {
                self.minimumAbsoluteBearing = minimumAbsoluteBearing
                self.unlockZoom = unlockZoom
            }
        }

        /// Keeps a zoomed-out globe upright, north up and seen from straight
        /// above, so the planet is never left lying on its side. Across
        /// `zoomRange` the bearing and the pitch the camera may rest at close
        /// in linearly, from the camera's own limits at the upper bound to
        /// north up and the pitch floor at the lower bound and below it.
        ///
        /// It is a pull, not a wall. A camera outside what its zoom allows is
        /// eased back on every frame, during a gesture too, so zooming out of
        /// a turned and tilted view straightens the globe on the way, and a
        /// rotation past the allowed bearing springs back when the fingers
        /// let go. A tilt stops at the allowed pitch. A flight or a path
        /// follow owns the camera, and the pull waits for it to finish.
        /// The globe only: the flat map is never pulled.
        public struct GlobeUprightPull: Equatable, Sendable {
            /// The zooms over which the globe is straightened: upright at the
            /// lower bound and below it, free from the upper bound on.
            public var zoomRange: ClosedRange<Double>
            /// The seconds in which the pull closes half of what is left of
            /// the way back. Zero straightens at once.
            public var halfLife: Double

            public init(zoomRange: ClosedRange<Double>,
                        halfLife: Double) {
                self.zoomRange = zoomRange
                self.halfLife = halfLife
            }
        }

        /// A geographic region the camera is held to. Below the pull's zoom
        /// range the whole world is open, so a zoomed-out globe turns freely.
        /// Across the range the area the map center belongs in closes in on
        /// the region, following `pullCurve`, and from its upper bound it is
        /// the region itself. `edgeBehavior` says whether the edge of that
        /// area is a wall or an elastic band.
        public struct Bounds: Equatable, Sendable {
            /// What happens at the edge of the area the map center belongs in.
            public enum EdgeBehavior: Equatable, Sendable {
                /// The center cannot leave the area. Zooming in far from the
                /// region draws the center toward it as the area closes in.
                case hard
                /// The center may leave the area, and a pull draws it back on
                /// every frame, during gestures too, so a drag out of the
                /// area works against it and a pinch toward an unreachable
                /// point glides to the region as the zoom grows.
                ///
                /// The pull is gentle at the edge and grows with the distance:
                /// at `d` screen points out it closes half the gap every
                /// `pullHalfLife / (1 + d / maximumStretch)^pullProgression`
                /// seconds, and never faster than a sixteenth of
                /// `pullHalfLife`. A `pullProgression` of 0 pulls at the same
                /// rate at any distance, a larger one keeps the edge soft and
                /// the far field steep. A drag itself is also damped past the
                /// edge, the center stopping about `maximumStretch` points
                /// out however far the finger goes.
                case elastic(maximumStretch: Double,
                             pullHalfLife: Double,
                             pullProgression: Double)
            }


            /// How far the pull has closed across its zoom range: a cubic
            /// Bezier from (0, 0) to (1, 1) with two control points, as in CSS
            /// `cubic-bezier()`. The x axis is the progress through the zoom
            /// range, the y axis the share of the way the reachable area has
            /// closed in on the region, 0 for the whole world and 1 for the
            /// region alone. A y outside 0...1 is clamped.
            public struct PullCurve: Equatable, Sendable {
                public var x1: Double
                public var y1: Double
                public var x2: Double
                public var y2: Double

                /// The control points' x values are clamped to 0...1, so the
                /// curve stays a function of the zoom.
                public init(x1: Double, y1: Double, x2: Double, y2: Double) {
                    self.x1 = min(max(x1, 0), 1)
                    self.y1 = y1
                    self.x2 = min(max(x2, 0), 1)
                    self.y2 = y2
                }

                /// Closes at a constant rate across the range.
                public static let linear = PullCurve(x1: 0, y1: 0, x2: 1, y2: 1)
                /// Starts gently and closes fastest at the upper bound.
                public static let easeIn = PullCurve(x1: 0.42, y1: 0, x2: 1, y2: 1)
                /// Closes fastest at the lower bound and settles onto the region.
                public static let easeOut = PullCurve(x1: 0, y1: 0, x2: 0.58, y2: 1)
                /// Gentle at both bounds, fastest in the middle.
                public static let easeInOut = PullCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
            }

            /// The south-west corner, in degrees.
            public var southWest: GeoCoordinate
            /// The north-east corner, in degrees. A longitude west of the
            /// south-west one spans the antimeridian.
            public var northEast: GeoCoordinate
            /// The zooms over which the camera is drawn into the region: the
            /// whole world is open up to the lower bound, and the center is
            /// inside the region from the upper bound on. Equal bounds switch
            /// from one to the other at that zoom.
            public var pullZoomRange: ClosedRange<Double>
            /// How the pull runs across `pullZoomRange`.
            public var pullCurve: PullCurve
            /// A wall or an elastic band at the edge of the area, elastic in
            /// the engine's style files.
            public var edgeBehavior: EdgeBehavior

            public init(southWest: GeoCoordinate,
                        northEast: GeoCoordinate,
                        pullZoomRange: ClosedRange<Double>,
                        pullCurve: PullCurve,
                        edgeBehavior: EdgeBehavior) {
                self.southWest = southWest
                self.northEast = northEast
                self.pullZoomRange = pullZoomRange
                self.pullCurve = pullCurve
                self.edgeBehavior = edgeBehavior
            }
        }

        /// The highest pitch the camera can reach, in radians from straight
        /// down: 85 degrees in the engine's style files.
        public var maximumPitch: Float
        /// The lowest pitch the camera can reach, in radians from straight down.
        /// Zero (as in the engine's style files) allows the top-down view. A floor above the
        /// ceiling yields to it.
        public var minimumPitch: Float
        /// The lowest zoom the camera can reach. Gestures, zoom commands and
        /// camera flights are all clamped to it, so raising it keeps the map from
        /// ever showing the whole globe.
        public var minimumZoom: Double
        public var maximumZoom: Double
        /// How far the camera may rotate away from north, in radians, symmetric
        /// around it; `nil` (as in the engine's style files) leaves rotation unbounded. The cap
        /// applies on both surfaces. With a `globeBearingLimit` the globe's
        /// window opens with zoom, and the cap becomes the widest that window
        /// opens instead of the full half turn.
        public var maximumAbsoluteBearing: Float?
        /// The globe's zoom-dependent rotation window, `nil` (as in the engine's style files)
        /// for none: the globe then turns as freely as the flat map.
        public var globeBearingLimit: GlobeBearingLimit?
        /// The pull that keeps a zoomed-out globe upright, off (nil) in the engine's style files.
        /// `nil` turns it off: the globe then keeps any bearing and pitch at
        /// every zoom.
        public var globeUprightPull: GlobeUprightPull?
        /// The region the camera is held to, `nil` (as in the engine's style files) for the
        /// whole world.
        public var bounds: Bounds?
        /// The part of the map view the camera leaves out when it
        /// centres, in points (`ImmersiveMapCameraPadding`), none in
        /// the engine's style files: the point the camera looks at is the centre of the
        /// view inset by it. Set it for a map under a sheet or a panel,
        /// or to place the globe off the middle of the view. A change
        /// applies at once. A flight of the camera controller animates it
        /// (`ImmersiveMapCameraController.fly(to:padding:options:completion:)`),
        /// and the padding a controller has set stays until this one
        /// changes.
        public var padding: ImmersiveMapCameraPadding
        public var highZoomPitchExtension: Float
        public var highZoomPitchExtensionStartZoom: Double
        public var highZoomPitchExtensionEndZoom: Double
        public var extraHighZoomPitchExtension: Float
        public var extraHighZoomPitchExtensionStartZoom: Double
        public var extraHighZoomPitchExtensionEndZoom: Double
        public var gesturePanTranslationScale: Double
        public var worldPanSensitivity: Double
        public var worldPanSpeed: Double
        public var pinchZoomFactor: Double
        public var pinchZoomVelocityFactor: Double
        public var pinchZoomVelocityLimit: Double
        /// How strongly zoom is anchored to the gesture point (cursor, pinch center, double tap):
        /// 1 keeps the world point under the cursor put, 0 zooms toward the screen center.
        public var zoomAnchorFactor: Double
        public var dragZoomFactor: Double
        public var dragZoomVelocityFactor: Double
        public var dragZoomVelocityLimit: Double
        /// How fast the two-finger rotation turns the map, and which way: the
        /// radians of bearing per radian the fingers turn. Applies to the
        /// rotation gesture on touch screens and on the macOS trackpad.
        /// Positive turns the map with the fingers, as the system maps do,
        /// negative inverts it, and zero leaves the gesture without effect.
        /// The engine's style files have 0.6.
        public var rotationGestureSensitivity: Float
        /// Whether a double tap (a double click on macOS) zooms the map in
        /// by one level toward the point. On in the engine's style files. While it is on, a
        /// single tap is not known to be single until the system's double
        /// tap interval has passed, so everything a tap does (a pin, a
        /// shape of a layer, a tile of the tile grid) answers that much
        /// later, and two quick taps on one place are the zoom and not two
        /// taps. Turn it off where a tap must act at once and a second tap
        /// on the same place must count, as when the user picks tiles on
        /// the grid. The map still zooms by the pinch, the scroll and the
        /// zoom control.
        public var isDoubleTapZoomEnabled: Bool
        /// How far the cursor may move between the press and the release
        /// of a mouse button and still make a click, in points, on macOS.
        /// A drag of the map begins only past it. A hand that clicks moves
        /// the mouse a point or two, and without a tolerance such a click
        /// is taken for a drag: the map shifts and nothing is picked. The
        /// second click of a double click may land three times as far
        /// from the first. 4 in the engine's style files. Raise it for a mouse that slips
        /// under a click, lower it for a drag that answers sooner. Touch
        /// screens use the system's own tolerance.
        public var tapMovementTolerancePoints: Float
        /// How fast a tilt drag tilts: the multiple of the full pitch range
        /// that a drag across the whole view height sweeps. Applies to the
        /// two-finger vertical drag on touch platforms and to the tilt drag
        /// (right button, or Option-drag) on macOS; 1 makes a full-height
        /// drag exactly span the range, 2, the value of the engine's style files, reaches it in half.
        /// Dragging down tilts further and up levels off; a negative value
        /// inverts the direction, so -2 tilts on the way up at the same speed.
        public var tiltGestureSensitivity: Float
        public var globePanInertiaEnabled: Bool
        public var globePanInertiaHalfLife: Double
        public var globePanInertiaActivationVelocity: Double
        public var globePanInertiaStopVelocity: Double
        public var globePanInertiaMaxInitialVelocity: Double
        public var pitchFollowEnabled: Bool
        public var pitchFollowHalfLife: Double
        public var bearingFollowEnabled: Bool
        public var bearingFollowHalfLife: Double
        /// The seconds in which the animated zoom closes half of what is
        /// left of its way to the camera's zoom. The camera's zoom is the
        /// fact of a frame, and the tiles, the rings and the camera's pose
        /// read it as it is. What dresses the frame by the zoom (the
        /// styles' zoom fades, the labels' reach) reads the
        /// animated one instead, and the relief's collapse a zoom held through
        /// a drag and then followed the same way, so a zoom that jumps in
        /// one frame, as it does over a relief when the point the camera
        /// looks at drops off a ridge onto the plain below, dresses the
        /// frame over a few frames rather than at once. A camera set
        /// outright snaps it. Zero makes the two one. Raise it for a
        /// slower settle, lower it for a quicker one.
        public var animatedZoomHalfLife: Double
        public var controlZones: ControlZoneSettings

        public init(maximumPitch: Float,
                    minimumPitch: Float,
                    minimumZoom: Double,
                    maximumZoom: Double,
                    maximumAbsoluteBearing: Float?,
                    globeBearingLimit: GlobeBearingLimit?,
                    globeUprightPull: GlobeUprightPull?,
                    bounds: Bounds?,
                    padding: ImmersiveMapCameraPadding,
                    highZoomPitchExtension: Float,
                    highZoomPitchExtensionStartZoom: Double,
                    highZoomPitchExtensionEndZoom: Double,
                    extraHighZoomPitchExtension: Float,
                    extraHighZoomPitchExtensionStartZoom: Double,
                    extraHighZoomPitchExtensionEndZoom: Double,
                    gesturePanTranslationScale: Double,
                    worldPanSensitivity: Double,
                    worldPanSpeed: Double,
                    pinchZoomFactor: Double,
                    pinchZoomVelocityFactor: Double,
                    pinchZoomVelocityLimit: Double,
                    zoomAnchorFactor: Double,
                    dragZoomFactor: Double,
                    dragZoomVelocityFactor: Double,
                    dragZoomVelocityLimit: Double,
                    rotationGestureSensitivity: Float,
                    isDoubleTapZoomEnabled: Bool,
                    tapMovementTolerancePoints: Float,
                    tiltGestureSensitivity: Float,
                    globePanInertiaEnabled: Bool,
                    globePanInertiaHalfLife: Double,
                    globePanInertiaActivationVelocity: Double,
                    globePanInertiaStopVelocity: Double,
                    globePanInertiaMaxInitialVelocity: Double,
                    pitchFollowEnabled: Bool,
                    pitchFollowHalfLife: Double,
                    bearingFollowEnabled: Bool,
                    bearingFollowHalfLife: Double,
                    animatedZoomHalfLife: Double,
                    controlZones: ControlZoneSettings) {
            self.maximumPitch = maximumPitch
            self.minimumPitch = minimumPitch
            self.minimumZoom = minimumZoom
            self.maximumZoom = maximumZoom
            self.maximumAbsoluteBearing = maximumAbsoluteBearing
            self.globeBearingLimit = globeBearingLimit
            self.globeUprightPull = globeUprightPull
            self.bounds = bounds
            self.padding = padding
            self.highZoomPitchExtension = highZoomPitchExtension
            self.highZoomPitchExtensionStartZoom = highZoomPitchExtensionStartZoom
            self.highZoomPitchExtensionEndZoom = highZoomPitchExtensionEndZoom
            self.extraHighZoomPitchExtension = extraHighZoomPitchExtension
            self.extraHighZoomPitchExtensionStartZoom = extraHighZoomPitchExtensionStartZoom
            self.extraHighZoomPitchExtensionEndZoom = extraHighZoomPitchExtensionEndZoom
            self.gesturePanTranslationScale = gesturePanTranslationScale
            self.worldPanSensitivity = worldPanSensitivity
            self.worldPanSpeed = worldPanSpeed
            self.pinchZoomFactor = pinchZoomFactor
            self.pinchZoomVelocityFactor = pinchZoomVelocityFactor
            self.pinchZoomVelocityLimit = pinchZoomVelocityLimit
            self.zoomAnchorFactor = zoomAnchorFactor
            self.dragZoomFactor = dragZoomFactor
            self.dragZoomVelocityFactor = dragZoomVelocityFactor
            self.dragZoomVelocityLimit = dragZoomVelocityLimit
            self.rotationGestureSensitivity = rotationGestureSensitivity
            self.isDoubleTapZoomEnabled = isDoubleTapZoomEnabled
            self.tapMovementTolerancePoints = tapMovementTolerancePoints
            self.tiltGestureSensitivity = tiltGestureSensitivity
            self.globePanInertiaEnabled = globePanInertiaEnabled
            self.globePanInertiaHalfLife = globePanInertiaHalfLife
            self.globePanInertiaActivationVelocity = globePanInertiaActivationVelocity
            self.globePanInertiaStopVelocity = globePanInertiaStopVelocity
            self.globePanInertiaMaxInitialVelocity = globePanInertiaMaxInitialVelocity
            self.pitchFollowEnabled = pitchFollowEnabled
            self.pitchFollowHalfLife = pitchFollowHalfLife
            self.bearingFollowEnabled = bearingFollowEnabled
            self.bearingFollowHalfLife = bearingFollowHalfLife
            self.animatedZoomHalfLife = animatedZoomHalfLife
            self.controlZones = controlZones
        }

        /// Clamps a zoom level to the configured range. Negative minimums are
        /// treated as zero (the whole world already fits at zoom 0), and an
        /// inverted range collapses to `maximumZoom`.
        func clampZoom(_ zoom: Double) -> Double {
            let lowerBound = max(minimumZoom, 0)
            guard lowerBound <= maximumZoom else {
                return maximumZoom
            }

            return min(max(zoom, lowerBound), maximumZoom)
        }

        func pitchExtension(at zoom: Double) -> Float {
            interpolatedPitchExtension(at: zoom,
                                       extensionAngle: highZoomPitchExtension,
                                       startZoom: highZoomPitchExtensionStartZoom,
                                       endZoom: highZoomPitchExtensionEndZoom)
            + interpolatedPitchExtension(at: zoom,
                                         extensionAngle: extraHighZoomPitchExtension,
                                         startZoom: extraHighZoomPitchExtensionStartZoom,
                                         endZoom: extraHighZoomPitchExtensionEndZoom)
        }

        func maximumReachablePitch(at zoom: Double) -> Float {
            max(maximumPitch, 0) + pitchExtension(at: zoom)
        }

        /// The pitch floor in force at a zoom: the configured minimum, but never
        /// above the ceiling that applies there, so an inverted range collapses
        /// to the ceiling instead of deadlocking the camera.
        func minimumReachablePitch(at zoom: Double) -> Float {
            min(max(minimumPitch, 0), maximumReachablePitch(at: zoom))
        }

        /// Clamps a pitch to the configured range at a zoom.
        func clampPitch(_ pitch: Float, at zoom: Double) -> Float {
            min(max(pitch, minimumReachablePitch(at: zoom)), maximumReachablePitch(at: zoom))
        }

        private func interpolatedPitchExtension(at zoom: Double,
                                                extensionAngle: Float,
                                                startZoom: Double,
                                                endZoom: Double) -> Float {
            let clampedExtensionAngle = max(extensionAngle, 0)
            guard clampedExtensionAngle > 0 else {
                return 0
            }

            let clampedEndZoom = max(endZoom, startZoom)
            guard clampedEndZoom - startZoom > Double.leastNonzeroMagnitude else {
                return zoom >= startZoom ? clampedExtensionAngle : 0
            }

            let progress = min(max((zoom - startZoom) / (clampedEndZoom - startZoom), 0), 1)
            return clampedExtensionAngle * Float(progress)
        }
    }

    /// Reuse of dismantled map views. When a SwiftUI screen with an
    /// `ImmersiveMapView` goes away, its platform view (renderer, GPU tile
    /// cache, text atlases) is parked for `parkedTimeToLive` seconds instead of
    /// being destroyed, and the next `ImmersiveMapView` adopts it warm. New
    /// settings are reconciled on adoption through the regular settings-apply
    /// path, so adopting with a different configuration is safe. An adopted
    /// view keeps its previous camera unless the new view provides an explicit
    /// camera position or an attached camera controller.
    /// What is drawn over the map for the person at it to work it by: the
    /// debug panel (`DebugSettings.enableDebugPanel`), the camera's
    /// on-screen controls and the control zones at the screen's edges
    /// (`CameraSettings.controlZones`).
    public struct ControlsSettings: Equatable, Sendable {
        /// Whether every control is hidden at once, for a clean frame: a
        /// screenshot, a recording, a look at the map alone. Each control
        /// keeps its configuration and the debug panel the values dragged
        /// in it, so showing them again brings them back as they were, and
        /// the renderer is not rebuilt either way. The hidden debug panel
        /// costs the frame nothing. The attribution stays: the map data's
        /// license requires it on screen (`AttributionSettings`). False in
        /// the engine's style files.
        public var isHidden: Bool

        public init(isHidden: Bool) {
            self.isHidden = isHidden
        }
    }

    public struct ViewReuseSettings: Equatable, Sendable {
        public var isEnabled: Bool
        public var parkedTimeToLive: TimeInterval

        public init(isEnabled: Bool,
                    parkedTimeToLive: TimeInterval) {
            self.isEnabled = isEnabled
            self.parkedTimeToLive = parkedTimeToLive
        }
    }

    public struct PresentationSettings: Equatable, Sendable {
        public var automaticTransitionStartZoom: Double
        public var automaticTransitionSpan: Double
        public var globeRadiusScale: Double
        /// Whether the map is a globe at low zoom. On (as in the engine's style files), the
        /// world is a sphere until the camera zooms into the transition
        /// window and unrolls it into the plane. Off, the world is the
        /// Mercator plane at every zoom: no sphere, no morph, no stars, the
        /// flat map's sky and ground fog from zoom 0 up. Applies live.
        public var isGlobeEnabled: Bool
        /// Where in the globe's unroll into the plane, as a fraction
        /// `0...1` of the transition window, the globe's air starts giving
        /// way to the plane's. Up to here the atmosphere rides the unrolling
        /// surface's edge as it does on the resting globe, over space and
        /// the stars. From here to `airHandoverEnd` the halo and the limb's
        /// glow fade out while the flat map's sky fades in over them, the
        /// halo's colour turns into the sky's colour at the horizon, space
        /// behind the stars brightens into the map's colour, and the world
        /// tile is laid under the far ground as the plane's horizon
        /// backdrop. 0.7 in the engine's style files. Applies live.
        public var airHandoverStart: Float
        /// Where the handover is complete, as a fraction `0...1` of the
        /// transition window, at or past `airHandoverStart`. From here to
        /// the end of the window the sphere's path draws exactly the
        /// plane's air, so the switch of surfaces at the end changes
        /// nothing on screen. 0.9 in the engine's style files, where the unroll's geometry
        /// is a finished plane. Applies live.
        public var airHandoverEnd: Float

        public init(automaticTransitionStartZoom: Double,
                    automaticTransitionSpan: Double,
                    globeRadiusScale: Double,
                    isGlobeEnabled: Bool,
                    airHandoverStart: Float,
                    airHandoverEnd: Float) {
            self.automaticTransitionStartZoom = automaticTransitionStartZoom
            self.automaticTransitionSpan = automaticTransitionSpan
            self.globeRadiusScale = globeRadiusScale
            self.isGlobeEnabled = isGlobeEnabled
            self.airHandoverStart = airHandoverStart
            self.airHandoverEnd = airHandoverEnd
        }

        /// How far the globe's air has given way to the plane's at a point
        /// of the transition, `0...1`: 0 up to `airHandoverStart`, a
        /// smoothstep to 1 at `airHandoverEnd`, 1 from there on. A window
        /// of no width is a step at its start.
        public func airHandover(atTransition transition: Float) -> Float {
            let start = min(max(airHandoverStart, 0), 1)
            let end = min(max(airHandoverEnd, start), 1)
            return smoothstep((transition - start) / max(end - start, 1e-6))
        }
    }

    public struct TileSettings: Equatable, Sendable {
        public struct CoverageSettings: Equatable, Sendable {
            /// The deepest tile zoom the map asks the tile source for, at
            /// most: nil, as in the engine's style files, takes the source's own depth, the
            /// deepest zoom an archive's header names or an address was
            /// given with. A cap under it leaves the source's
            /// deepest zooms unread. Past the deepest zoom the camera keeps
            /// zooming and the deepest tiles are stretched.
            public var maximumZoomLevel: Int?
            /// The tile source's own depth, an archive's read from its
            /// header by the map (`TileArchiveDepths`), nil while it was
            /// never read. Not the
            /// app's to set: `resolvingArchiveDepth()` fills it in.
            var archiveMaximumZoomLevel: Int?
            /// How far past the visible ground the flat map's texture bands
            /// (the ring rules with a `rasterSize`) ask for their tiles, as
            /// a share of the footprint's reach from the camera: 0.25 in
            /// the engine's style files, a quarter of the way further out on every side, 0
            /// for the visible ground alone. A far band's tile has no
            /// resident stand-in when it comes into view (its ancestors are
            /// the world cover, which nothing goes down to), so a turn of
            /// the camera that brings one in shows a hole in the far ground
            /// for the frames its load takes. With the margin the tile is
            /// asked for before it is in view, and it is in by the time it
            /// is. The geometry bands take no margin: their stand-ins cover
            /// a loading tile, and their tiles cost far more.
            public var rasterBandMarginShare: Float

            public init(maximumZoomLevel: Int?, rasterBandMarginShare: Float) {
                self.maximumZoomLevel = maximumZoomLevel
                self.rasterBandMarginShare = rasterBandMarginShare
            }

            /// The depth a map plans by before its archive's header was ever
            /// read: the hosted archive's.
            static let provisionalMaximumZoomLevel = ImmersiveMapTilesService.maximumTileZoomLevel

            /// The deepest tile zoom the map asks for: the archive's depth,
            /// under the cap when there is one. Before the archive's depth
            /// is known, the cap, or the provisional depth without one.
            var resolvedMaximumZoomLevel: Int {
                guard let archiveMaximumZoomLevel else {
                    return maximumZoomLevel ?? Self.provisionalMaximumZoomLevel
                }
                return min(maximumZoomLevel ?? archiveMaximumZoomLevel, archiveMaximumZoomLevel)
            }
        }

        public struct NetworkSettings: Equatable, Sendable {
            public var maxConcurrentFetches: Int
            public var pendingRequestQueueCapacity: Int
            /// The tile source: tiles by address, the hosted ones in the
            /// style files the engine ships, or a PMTiles archive
            /// (`ImmersiveMapTileSource`).
            public var tileSource: ImmersiveMapTileSource
            /// HTTP header fields added to every tile request. This is how
            /// header-based credentials travel, e.g. `["Authorization": "Bearer xxx"]`.
            public var tileRequestHeaders: [String: String]

            /// The archive the map reads its tiles from, nil for a map that
            /// reads them by address.
            public var tileArchiveURL: URL? {
                guard case .archive(let url) = tileSource else {
                    return nil
                }
                return url
            }

            public init(maxConcurrentFetches: Int,
                        pendingRequestQueueCapacity: Int,
                        tileSource: ImmersiveMapTileSource,
                        tileRequestHeaders: [String: String]) {
                self.maxConcurrentFetches = maxConcurrentFetches
                self.pendingRequestQueueCapacity = pendingRequestQueueCapacity
                self.tileSource = tileSource
                self.tileRequestHeaders = tileRequestHeaders
            }

            /// The settings of a map that reads its tiles from an archive.
            public init(maxConcurrentFetches: Int,
                        pendingRequestQueueCapacity: Int,
                        tileArchiveURL: URL,
                        tileRequestHeaders: [String: String]) {
                self.init(maxConcurrentFetches: maxConcurrentFetches,
                          pendingRequestQueueCapacity: pendingRequestQueueCapacity,
                          tileSource: .archive(tileArchiveURL),
                          tileRequestHeaders: tileRequestHeaders)
            }
        }

        public struct CacheSettings: Equatable, Sendable {
            public var clearDiskCachesOnLaunch: Bool
            /// On-disk cache of parsed/tessellated tiles: the layer every tile
            /// the camera has already looked at comes back from, without the
            /// network. When false, tiles are re-parsed from the raw bytes on
            /// every load.
            public var preparedTileCacheEnabled: Bool
            /// LZFSE compression of prepared tiles before they hit the disk cache.
            /// When false, entries are written uncompressed: larger cache files in
            /// exchange for less CPU (and battery) burned while exploring new areas.
            /// Both variants stay readable regardless of this flag.
            public var preparedDiskCompressionEnabled: Bool
            public var preparedDiskTimeToLive: TimeInterval
            /// Root-wide byte quota for all prepared-tile format/style namespaces
            /// (2 GiB in the engine's style files). The most recently initialized map/cache
            /// instance makes its quota the active root-wide policy. Tiles stay
            /// in GPU memory only while a frame draws them, so this quota
            /// decides how much of a revisited area comes back without a
            /// re-download and re-parse.
            public var preparedDiskCacheSizeInBytes: Int

            public init(clearDiskCachesOnLaunch: Bool,
                        preparedTileCacheEnabled: Bool,
                        preparedDiskCompressionEnabled: Bool,
                        preparedDiskTimeToLive: TimeInterval,
                        preparedDiskCacheSizeInBytes: Int) {
                self.clearDiskCachesOnLaunch = clearDiskCachesOnLaunch
                self.preparedTileCacheEnabled = preparedTileCacheEnabled
                self.preparedDiskCompressionEnabled = preparedDiskCompressionEnabled
                self.preparedDiskTimeToLive = preparedDiskTimeToLive
                self.preparedDiskCacheSizeInBytes = preparedDiskCacheSizeInBytes
            }
        }

        public struct ParsingSettings: Equatable, Sendable {
            public var addTestBorders: Bool
            /// How many tiles are parsed at once, at least one. A parse runs
            /// at utility priority on the efficiency cores and holds its
            /// slot until the tile is in the GPU's buffers and saved. More
            /// slots land a burst of tiles sooner and take the cores the
            /// frame and the rest of the app share with them, fewer keep a
            /// fast zoom from crowding the device. 4 in the engine's style files.
            public var maximumConcurrentParses: Int

            public init(addTestBorders: Bool,
                        maximumConcurrentParses: Int) {
                self.addTestBorders = addTestBorders
                self.maximumConcurrentParses = maximumConcurrentParses
            }
        }

        /// The flattened ground: the tiles of the deep zooms, which the
        /// camera blows up to many screens, carry their ground fills as
        /// one layer of triangles that do not overlap (`GroundFlattening`)
        /// instead of the layers a coarser tile stacks. Every pixel of such
        /// a tile's ground is one fill, so nothing has to be ordered in
        /// depth, which is what keeps the near ground whole at a street
        /// tilt, and no triangle crosses a cell of the grid, which keeps
        /// the mesh ready for a heightmap. Baked into the prepared tiles,
        /// so a change re-parses them.
        public struct GroundFlatteningSettings: Equatable, Sendable {
            /// The cells a side a grid may have. The ceiling is the heights
            /// a terrain tile has a side (`GroundReliefStore
            /// .nominalTerrainTileSize`): a tile raised by the terrain of
            /// its own zoom then has a vertex per height, and more cells
            /// would show nothing new.
            static let gridRange = 1 ... GroundReliefStore.nominalTerrainTileSize

            /// Whether the ground is flattened at all. Off, every tile keeps
            /// its layers at every zoom.
            public var isEnabled: Bool
            /// The tile zoom the ground is flattened from: a tile of this
            /// zoom or deeper is flattened whatever the camera's zoom, a
            /// coarser one keeps its layers. Nil, as in the engine's style files, is the
            /// tileset's deepest zoom (`CoverageSettings.maximumZoomLevel`,
            /// `tileMaximumZoomLevel(_:)`): only the tiles the camera blows
            /// up to many screens are flattened, whatever depth the archive
            /// is built to. With the ground relief on, the relief's zoom
            /// stands in for this one (`GroundReliefSettings.appearZoom`).
            public var fromTileZoom: Int?
            /// The grid a flattened tile's triangles keep to, cells a side:
            /// no triangle crosses a cell. More cells, more triangles.
            /// Clamped to `1...512`. With the ground relief on, the relief
            /// is as fine as the grid: a cell of a coarse tile covers far
            /// more ground than a cell of a deep one, so `gridByTileZoom`
            /// gives the coarse zooms more cells.
            public var grid: Int
            /// The grid of a tile zoom, over `grid` for the zooms it names.
            /// In the engine's style files the zooms the relief is drawn at
            /// (`GroundReliefSettings.appearZoom`, `collapseZoom`) take a
            /// cell of about the same ground, 75 m at the Alps' latitude
            /// from zoom 12 on and at most 256 cells above it: 256 at zooms
            /// 9 to 11 (9 for a relief that appears there), 128 at 12,
            /// 64 at 13 and 32 at 14. A tile of 256 cells is some 130
            /// thousand triangles, so the overrides cost memory and
            /// parsing where the relief is drawn, and nothing without the
            /// relief, whose zooms are not flattened at all
            /// (`fromTileZoom`). The globe's zooms, should the relief be
            /// set to flatten them (`GroundReliefSettings.appearZoom`),
            /// take the grid the sphere is split by otherwise
            /// (`GroundGeometrySubdivider`): 64 cells at zooms 0 and 1, 32
            /// at 2 and 3, so the limb and the chords of the fills' edges
            /// stay as round as they are. The relief's zooms take 128 cells
            /// at zooms 9 to 12 and 64 at 13, 33 thousand triangles a tile
            /// at most: a vertex per height of the zoom 10 map the ground
            /// rises by (`GroundReliefSettings.displacementMaximumZoom`)
            /// from zoom 12 on, every second height at 11, every fourth at
            /// 10, which the eye does not tell apart from the near ring's
            /// 53 m, the slopes' shading being per pixel and finer. A finer
            /// displacement wants these raised with it, up to 512 cells, a
            /// vertex per height of the terrain of the tile's own zoom: some
            /// 520 thousand triangles a tile, for a close look at lidar
            /// terrain and not for a map that has to stay light. Clamped
            /// as `grid` is.
            public var gridByTileZoom: [Int: Int]

            public init(isEnabled: Bool,
                        fromTileZoom: Int?,
                        grid: Int,
                        gridByTileZoom: [Int: Int]) {
                self.isEnabled = isEnabled
                self.fromTileZoom = fromTileZoom
                self.grid = grid
                self.gridByTileZoom = gridByTileZoom
            }

            /// The grid of a tile of `tileZoom`, inside the range a tile is
            /// cut to, so what is drawn over the ground takes its lines.
            public func grid(forTileZoom tileZoom: Int) -> Int {
                let cells = gridByTileZoom[tileZoom] ?? grid
                return min(max(cells, Self.gridRange.lowerBound), Self.gridRange.upperBound)
            }
        }

        /// The flattened ground raised by a heightmap: each flattened tile
        /// (`GroundFlatteningSettings`) takes its heights from a terrain
        /// tile over it, of the zoom the relief's detail picks (`detail`),
        /// or, where the terrain source has none that deep, from the
        /// deepest one over it. The vertices of the ground rise, so the
        /// relief is as fine as the flattening's grid. A tile is
        /// shown with its terrain or not at all: until both are in, what
        /// stood on its ground stands on (`TilePlacementPlanner`).
        ///
        /// A first step of the terrain: only the ground's fills rise. The
        /// roads, the ground lines, the buildings, the models, the labels
        /// and the ground's shadows stay on the plane, so a hill covers the
        /// roads that cross it. Read at draw time, not baked into the
        /// prepared tiles. Off in the engine's style files, the map lying flat and the tiles
        /// flattened from the flattening's own zoom, not from the relief's
        /// (`appearZoom`): `groundRelief(isEnabled: true)` raises the ground
        /// on the terrain of `source`, Mapterhorn's open terrain in the engine's style files.
        public struct GroundReliefSettings: Equatable, Sendable {
            /// Whether the flattened ground rises. False in the engine's style files.
            public var isEnabled: Bool
            /// Where the heights come from (`ImmersiveMapTerrainSource`):
            /// Mapterhorn's open global terrain in the engine's style files.
            /// Set with `ImmersiveMapView.terrain(_:)`.
            public var source: ImmersiveMapTerrainSource
            /// How much taller than the ground's real heights the relief is
            /// drawn: 1 is true scale, 2 doubles every height. Raise it to
            /// see a gentle relief.
            public var exaggeration: Float
            /// The camera zoom the relief rises out of the plane at: below
            /// it the map is flat, no terrain is read or loaded and the
            /// camera stands on the plane, and the rise is a short
            /// animation in time (`transitionSeconds`) once the zoom
            /// crosses it, not a scaling with the zoom. 10 in the engine's style files. 0
            /// draws the relief from the plane's first frame. Read at the
            /// zoom a drag over the terrain began with, held through the
            /// drag, as `collapseZoom` is.
            ///
            /// It is also the tile zoom the ground is flattened from
            /// (`tileZoom(deepestTileZoom:)`): only a flattened tile rises
            /// as geometry, and the tiles drawn as geometry on the relief
            /// are the frame's own, of the relief's zooms. A coarser tile
            /// is on the relief only in a far ring, drawn from a texture on
            /// a raised grid (`RasterTileRenderSubsystem`), or for a moment
            /// as a stand-in, drawn the same way or, when it was on the
            /// screen as geometry the frame before, as it was until the
            /// slot's own tile lands (`TileWorkingSetSubsystem
            /// .drawingOnTheRelief`), so it is parsed in layers as off the
            /// relief, its fills, its roads and its memory spared the
            /// flattening.
            public var appearZoom: Double
            /// The camera zoom the relief collapses into the plane at: from
            /// this zoom on the map is flat, and the collapse is a short
            /// animation in time (`transitionSeconds`), not a scaling with
            /// the zoom, so a zoom crossing it drops the mountains at once
            /// and a zoom crossing back raises them again. The terrain
            /// sources are 30 m cells over most of the world, with the
            /// buildings and the forests in them, and close up those cells
            /// read as hills where there are none, so a street-level view
            /// stands on the plane the way the big map services draw it.
            /// 13.7 in the engine's style files. A zoom past the deepest keeps the relief at
            /// every zoom. Once collapsed no terrain is read or loaded and
            /// the camera stands on the plane. Read at the camera's zoom as
            /// a drag over the terrain began with it, held through the
            /// drag, and followed over a few frames once it ends
            /// (`CameraSettings.animatedZoomHalfLife`): a drag slides the
            /// point the camera looks at up and down the slopes, the zoom
            /// with it, and a threshold read at the zoom of the moment
            /// would drop and raise the mountains with every slope. The
            /// relief is never scaled with the zoom, for the same reason.
            public var collapseZoom: Double
            /// Whether the relief collapses where the terrain source has no
            /// tile at the zoom the near ring reads it, under the point the
            /// camera looks at. True in the engine's style files. A missing tile is no hole:
            /// the ring draws the finest ancestor the source has, and past
            /// the ancestor's own zoom its cells, 30 m over most of the
            /// world, read as hills where there are none, which is what
            /// `collapseZoom` guards against. With this on the guard reads
            /// the data: Mapterhorn has lidar past zoom 12 only where a
            /// country publishes it, so there the relief stands to
            /// `collapseZoom`, and elsewhere it collapses at the first zoom
            /// whose terrain tile the source does not have, 13, and rises
            /// again as the zoom crosses back. Decided by the source's
            /// answer (an HTTP 404, remembered for good), so the relief
            /// stands on the ancestor for the frames the first answer takes.
            /// False keeps the relief standing on the ancestor up to
            /// `collapseZoom`, for a source whose coarser tiles are wanted
            /// past their zoom.
            public var collapsesWhereTerrainIsMissing: Bool
            /// How long the relief takes to rise out of the plane and to
            /// collapse back into it, in seconds, when the zoom crosses
            /// `appearZoom` or `collapseZoom`: 0.3 in the engine's style files. 0 switches
            /// at once.
            public var transitionSeconds: TimeInterval
            /// The coarsest terrain zoom a tile falls back to when the
            /// source has no terrain tile at its own zoom. Mapterhorn
            /// covers the whole world to zoom 12.
            public var minimumSourceZoom: Int
            /// The zoom of the terrain tiles the camera flies over, 10 in
            /// the engine's style files: one map at every zoom, the map the point the camera
            /// looks at lies on and its height over the ground is kept by.
            /// The ground is drawn by its rings' own terrain, which the
            /// ring rules pick (`FlatRingRule.terrainZoomDrop`, the debug
            /// panel's Tiles tab) and may be a finer map near the camera
            /// than this one, disagreeing with it by their grids'
            /// difference, metres on a ridge. One map for the camera,
            /// because a camera that read the map of the zoom it has
            /// answers in a loop where a ray grazes a ridge: one zoom's map
            /// says ridge, the arm shortens, the zoom crosses a level, the
            /// next map says plain, the zoom crosses back, and the camera
            /// shakes between the two. Raise it for a camera that hugs the
            /// drawn ground more closely at the street zooms, at the cost
            /// of more terrain tiles read under the camera.
            public var cameraTerrainZoom: Int
            /// The finest terrain zoom the ground's vertices rise by, 10 in
            /// the engine's style files: a ring whose terrain is finer than this (`FlatRingRule
            /// .terrainZoomDrop`, zoom 13 at the near ring of a zoom 13
            /// frame) still shades its slopes by that terrain, pixel by
            /// pixel, but displaces its grid by this zoom's tile over it, one
            /// height every 53 m at zoom 10 on the Alps' latitude. The grid
            /// then needs a vertex per height of this map, 64 cells on a zoom
            /// 13 tile instead of 256, a sixteenth of the triangles, and the
            /// fine terrain is spent where the eye reads it, on the shading:
            /// the folds and ridges of a mountain are the light on its
            /// slopes, the silhouette only its outline. Raise it for sharper
            /// summits and silhouettes at the price of denser grids
            /// (`GroundFlatteningSettings.gridByTileZoom` has to follow), lower
            /// it for a lighter frame.
            public var displacementMaximumZoom: Int
            /// How many terrain tiles load at once, at least one. The frame
            /// asks for the terrain it needs nearest first
            /// (`GroundReliefStore.request(tiles:)`), and the loads take
            /// that order. More slots fill a fresh view sooner over a fast
            /// network, fewer leave the network and the decoding cores to
            /// the map's tiles. 4 in the engine's style files.
            public var maximumConcurrentLoads: Int
            /// How many bytes of terrain tiles the frame has stopped reading
            /// are kept for a frame that reads them again, the most recently
            /// released kept: a zoom out below the relief's zoom and back,
            /// or a pan away and back, finds its terrain without a load or
            /// a decode. The frame's own terrain is never counted against
            /// it, it is kept for as long as the frame reads it. 50 MB in
            /// the engine's style files, about fifty tiles. 0 keeps nothing: every terrain
            /// the frame stops reading is loaded again when it is read
            /// again. Lower it on a device short of memory.
            public var releasedCacheBytes: Int
            /// The height in metres the camera keeps over a ridge under it,
            /// the terrain between the eye and the point it looks at that
            /// rises over that point. Zero in the engine's style files: the camera flies
            /// right up to the ridge and is held only from going under
            /// its surface. Set, the margin grows with the ridge's rise,
            /// from nothing over ground level with the point to this over
            /// a ridge this much higher, so over level ground nothing ever
            /// holds the camera off the point it looks at: the zoom goes
            /// to its own limit. Set it if the near ground cuts into the
            /// view on a slope.
            public var cameraClearanceMetres: Float
            /// Whether the mountains cast their shadows: the relief drawn
            /// into the shadow map (`ShadowSettings`) as the buildings are,
            /// so a ridge darkens the valley behind it from the scene's sun
            /// (`SceneLightSettings.direction`), and the ground, its
            /// buildings and its labels' ground take the shadow. Within the
            /// shadow map's windows only (`ShadowSettings.coverageCameraDistances`,
            /// `farCoverageCameraDistances`), fading at their rim, only with
            /// the shadows on and from the shadows' zoom
            /// (`ShadowSettings.minimumZoom`, 14 in the engine's style files, past the zoom the
            /// relief collapses at, so the mountains cast only where that zoom
            /// is set lower, and the hillshade carries them otherwise). The slopes' own
            /// shading is the hillshade's (`ImmersiveMapHillshade`).
            /// True in the engine's style files. The shadow map is drawn again when the
            /// terrain under it changes, so a camera at rest costs nothing.
            public var castsShadows: Bool
            /// How the country around the point the camera looks at is read
            /// as mountains or a plain (`TerrainSurroundingsSettings`), the
            /// reading `ImmersiveMapView.onTerrainSurroundingsChange` reports.
            public var surroundings: TerrainSurroundingsSettings

            public init(isEnabled: Bool,
                        source: ImmersiveMapTerrainSource,
                        exaggeration: Float,
                        appearZoom: Double,
                        collapseZoom: Double,
                        collapsesWhereTerrainIsMissing: Bool,
                        transitionSeconds: TimeInterval,
                        minimumSourceZoom: Int,
                        cameraTerrainZoom: Int,
                        displacementMaximumZoom: Int,
                        maximumConcurrentLoads: Int,
                        releasedCacheBytes: Int,
                        cameraClearanceMetres: Float,
                        castsShadows: Bool,
                        surroundings: TerrainSurroundingsSettings) {
                self.isEnabled = isEnabled
                self.source = source
                self.exaggeration = exaggeration
                self.appearZoom = appearZoom
                self.collapseZoom = collapseZoom
                self.collapsesWhereTerrainIsMissing = collapsesWhereTerrainIsMissing
                self.transitionSeconds = transitionSeconds
                self.minimumSourceZoom = minimumSourceZoom
                self.cameraTerrainZoom = cameraTerrainZoom
                self.displacementMaximumZoom = displacementMaximumZoom
                self.maximumConcurrentLoads = maximumConcurrentLoads
                self.releasedCacheBytes = releasedCacheBytes
                self.cameraClearanceMetres = cameraClearanceMetres
                self.castsShadows = castsShadows
                self.surroundings = surroundings
            }

            /// The tile zoom of `appearZoom`: the zoom of the frame's tiles
            /// when the relief rises, the tiles drawn as geometry on it, and
            /// the zoom the ground is flattened from and a frame is on the
            /// terrain from. A tileset stopping short of it is flattened
            /// from its deepest zoom (`deepestTileZoom`), which stands in
            /// for every zoom past it.
            func tileZoom(deepestTileZoom: Int) -> Int {
                let zoom = appearZoom.isFinite ? Int(max(appearZoom, 0).rounded(.down)) : 0
                return max(0, min(zoom, deepestTileZoom))
            }

            /// The credit of the terrain's source, laid on the attribution
            /// line after the overview's while the relief is on
            /// (`ImmersiveMapSettings.resolvedAttribution`), at the camera
            /// zooms the relief stands out of the plane at, from
            /// `appearZoom` up to `collapseZoom`: below and past them no
            /// terrain is read and the map draws none of it. Nil when the
            /// relief is off, never rises, or its source states no credit.
            var credit: ImmersiveMapAttribution.Credit? {
                guard isEnabled,
                      let text = source.credit,
                      appearZoom < collapseZoom else {
                    return nil
                }
                return ImmersiveMapAttribution.Credit(text, zoomRange: appearZoom..<collapseZoom)
            }
        }

        /// How the country around the point the camera looks at is read as
        /// mountains or a plain (`GroundReliefSettings.surroundings`,
        /// `ImmersiveMapTerrainSurroundings`): the relief's heights are
        /// read on the CPU over a disc around the point, and the span of
        /// them, the highest less the lowest, says how mountainous the
        /// country is. Read only while the frame is on the terrain. Tune it
        /// on the debug panel's Relief tab, which shows the reading live.
        public struct TerrainSurroundingsSettings: Equatable, Sendable {
            /// The radius of the disc the heights are read over, in metres,
            /// 4000 in the engine's style files. Wider reads the region, so a town at the foot
            /// of a range counts as mountains sooner, narrower reads the
            /// ground at hand, so a wide valley floor counts as a plain.
            public var sampleRadiusMetres: Float
            /// The span of heights under which the country is a plain, in
            /// metres, 150 in the engine's style files: the mountainousness is 0 there, and
            /// the kind falls back to `.plain` once the span is under it.
            public var plainBelowMetres: Float
            /// The span of heights from which the country is mountains, in
            /// metres, 600 in the engine's style files: the mountainousness is 1 there, and
            /// the kind rises to `.mountains` once the span reaches it. The
            /// band between the two thresholds is the kind's hysteresis.
            public var mountainsAboveMetres: Float
            /// How long the span takes to go half the way to a new reading,
            /// in seconds, 0.5 in the engine's style files: a pan into the mountains fades
            /// the reading in rather than steps it. 0 follows at once.
            public var smoothingHalfLife: TimeInterval

            public init(sampleRadiusMetres: Float,
                        plainBelowMetres: Float,
                        mountainsAboveMetres: Float,
                        smoothingHalfLife: TimeInterval) {
                self.sampleRadiusMetres = max(sampleRadiusMetres, 1)
                self.plainBelowMetres = max(plainBelowMetres, 0)
                self.mountainsAboveMetres = max(mountainsAboveMetres, 0)
                self.smoothingHalfLife = max(smoothingHalfLife, 0)
            }
        }

        /// How a pixel of a terrain tile holds its height in metres
        /// (`ImmersiveMapTerrainSource.encoding`). Both are RGB images, PNG or
        /// WebP, and differ only in the arithmetic.
        public enum GroundReliefEncoding: String, CaseIterable, Equatable, Sendable {
            /// Red × 256 + green + blue / 256 − 32768: Mapterhorn, AWS
            /// Terrain Tiles and most open sources.
            case terrarium
            /// (Red × 65536 + green × 256 + blue) × 0.1 − 10000: Mapbox
            /// Terrain-DEM and Terrain-RGB, and MapTiler's terrain.
            case mapbox
        }

        /// The tiles drawn from a texture: a ring rule that names a raster
        /// size draws its tiles' ground through a texture of their fills,
        /// drawn from the tile each frame and shown with its mipmaps
        /// (`RasterTileRenderSubsystem`), so the far ground is as smooth
        /// as a texture and as current as the geometry. These are how the
        /// textures are sampled. The size is the rule's, and every tile
        /// of a raster ring is drawn into its texture every frame, so a
        /// rule's size is a cost of the frame: 256 texels is plenty for
        /// a far ring.
        public struct RasterizationSettings: Equatable, Sendable {
            /// The anisotropic filtering of the textures, 1 to 16 samples.
            /// The far rings are seen almost edge on, where a texture
            /// without it blurs along the view. Lower it only on a GPU short
            /// of bandwidth.
            public var maximumAnisotropy: Int
            /// Added to the mip level the GPU picks: above 0 the far ground
            /// is softer and quieter, below 0 sharper and busier.
            public var mipLevelBias: Float

            public init(maximumAnisotropy: Int,
                        mipLevelBias: Float) {
                self.maximumAnisotropy = maximumAnisotropy
                self.mipLevelBias = mipLevelBias
            }
        }

        /// The overview of the globe the engine ships (`OverviewTileSource`):
        /// hand-drawn biomes laid into the tiles of zooms 0 to 7 under the
        /// tile source's raster-derived land cover, which the built-in
        /// style paints and draws the land cover over
        /// (`ProtomapsBasemapTheme.BiomeStyles`, where the zooms are set).
        public struct OverviewSettings: Equatable, Sendable {
            /// Whether the overview's layers are laid into the tiles. On in
            /// the engine's style files. Off, the overview zooms draw the tile source's own
            /// land cover alone: for a source in another schema whose style
            /// has no use for the layers, or to see the source's land cover
            /// on the globe. Part of the prepared tiles' identity, so a
            /// change re-parses them.
            public var isEnabled: Bool

            /// The camera zoom the overview's credit (the biomes' license
            /// asks for one, `OverviewTileSource.credit`) stays on the
            /// attribution line up to: from there on the map draws none of
            /// the overview and the credit goes. 8 in the engine's style files, where the
            /// built-in style has faded the biomes out (the fade from tile
            /// zoom `ProtomapsBasemapTheme.BiomeStyles.maximumTileZoom` to
            /// the next). Raise or lower it with a theme that keeps the
            /// biomes to another zoom. A change applies live, without a
            /// re-parse.
            public var creditMaximumZoom: Double

            /// Where the overview's tiles come from
            /// (`ImmersiveMapOverviewSource`): the archive the engine ships
            /// in the engine's style files, or a PMTiles archive of the map's own, for a map
            /// that paints its overview zooms with other data. Part of the
            /// prepared tiles' identity, so a change prepares them again,
            /// behind the tiles on screen.
            public var source: ImmersiveMapOverviewSource

            public init(isEnabled: Bool,
                        creditMaximumZoom: Double,
                        source: ImmersiveMapOverviewSource) {
                self.isEnabled = isEnabled
                self.creditMaximumZoom = creditMaximumZoom
                self.source = source
            }
        }

        public var coverage: CoverageSettings
        public var network: NetworkSettings
        public var cache: CacheSettings
        public var parsing: ParsingSettings
        public var groundFlattening: GroundFlatteningSettings
        public var groundRelief: GroundReliefSettings
        public var rasterization: RasterizationSettings
        public var overview: OverviewSettings

        public init(coverage: CoverageSettings,
                    network: NetworkSettings,
                    cache: CacheSettings,
                    parsing: ParsingSettings,
                    groundFlattening: GroundFlatteningSettings,
                    groundRelief: GroundReliefSettings,
                    rasterization: RasterizationSettings,
                    overview: OverviewSettings) {
            self.coverage = coverage
            self.network = network
            self.cache = cache
            self.parsing = parsing
            self.groundFlattening = groundFlattening
            self.groundRelief = groundRelief
            self.rasterization = rasterization
            self.overview = overview
        }

        /// The tile zoom the ground is flattened from, with the relief in:
        /// the relief's (`GroundReliefSettings.appearZoom`), the zoom of the
        /// frame's own tiles when the relief rises, the tiles drawn as
        /// geometry on it. Else the flattening's own, the tileset's deepest
        /// zoom when it names none, and nil when the flattening is off.
        /// Every reader of the flattening's zoom reads this.
        var resolvedGroundFlatteningFromTileZoom: Int? {
            if groundRelief.isEnabled {
                return groundRelief.tileZoom(deepestTileZoom: coverage.resolvedMaximumZoomLevel)
            }
            guard groundFlattening.isEnabled else { return nil }
            return groundFlattening.fromTileZoom ?? coverage.resolvedMaximumZoomLevel
        }

        func resolvedCoverageZoomLevel(forCameraZoom cameraZoom: Double) -> Int {
            TileCoverageZoomPolicy.resolve(cameraZoom: cameraZoom,
                                           renderSurfaceMode: .flat,
                                           maximumZoomLevel: coverage.resolvedMaximumZoomLevel).baseZoom
        }
    }

    public struct LabelSettings: Equatable, Sendable {
        public struct BaseSettings: Equatable, Sendable {
            /// Collision grid cell in layout points. In points rather than device
            /// pixels so that label density per unit of perceived screen area is
            /// the same on every display: in pixels, a 3x phone would pack 2.25
            /// times as many labels into a physically smaller screen.
            public var gridCellSizePoints: Float
            public var fadeInSeconds: TimeInterval
            public var fadeOutSeconds: TimeInterval
            /// The least clear space between two point labels, in layout
            /// points: a label is kept only where its box, grown by half of
            /// this on every side, meets no other. At zero the labels pack
            /// edge to edge and a busy street reads as one block of text.
            public var collisionSpacingPoints: Float
            /// How small a point label gets with distance on a tilted map,
            /// as a fraction of its size. A label keeps its size at the
            /// point the camera looks at and nearer, and shrinks with its
            /// distance beyond it (twice as far, half as big) down to this,
            /// so the labels toward the horizon recede with the map instead
            /// of lying over it like stickers. The collisions measure the
            /// shrunk labels. 1 keeps every label at its size. Read once,
            /// when the map is created, like the fades; the debug panel can
            /// move it while the map runs.
            public var perspectiveMinimumScale: Float
            /// How near the camera, in metres, the local detail shows: the
            /// labels the style marks local (`PointLabelStyle.isLocal`: the
            /// house numbers, the plaques, the offices), which also keep to
            /// the three by three tiles around the one the camera looks at.
            /// Measured from the camera to the label's anchor, so on a tilted
            /// map the detail at the foot of the frame shows and the detail
            /// up the street does not, whatever the zoom. On the flat map;
            /// on the globe the tiles alone decide. The debug panel can move
            /// it while the map runs.
            public var localDetailMaximumDistanceMeters: Float

            public init(gridCellSizePoints: Float,
                        fadeInSeconds: TimeInterval,
                        fadeOutSeconds: TimeInterval,
                        collisionSpacingPoints: Float,
                        perspectiveMinimumScale: Float,
                        localDetailMaximumDistanceMeters: Float) {
                self.gridCellSizePoints = gridCellSizePoints
                self.fadeInSeconds = fadeInSeconds
                self.fadeOutSeconds = fadeOutSeconds
                self.collisionSpacingPoints = collisionSpacingPoints
                self.perspectiveMinimumScale = perspectiveMinimumScale
                self.localDetailMaximumDistanceMeters = localDetailMaximumDistanceMeters
            }
        }

        public struct RoadSettings: Equatable, Sendable {
            public var maxGlyphTurnRadians: Float
            /// The camera zoom from which the extruded buildings and the scene
            /// models paint over the road names behind them, pixel by pixel,
            /// like any other thing behind a wall. Each letter stands where it
            /// touches its road: a wall behind the road leaves it whole, one in
            /// front of it cuts it. The names keep their place in the
            /// collisions and their fades. On the flat map only, and the frames
            /// that do it keep the world's depth for the label pass, one more
            /// full-screen depth texture. Nil never paints over a road
            /// name. Read once, when the map is created, like the fades.
            public var hidesBehindBuildingsFromZoom: Float?

            public init(maxGlyphTurnRadians: Float,
                        hidesBehindBuildingsFromZoom: Float?) {
                self.maxGlyphTurnRadians = maxGlyphTurnRadians
                self.hidesBehindBuildingsFromZoom = hidesBehindBuildingsFromZoom
            }
        }

        /// Whether the labels show: place names, points of interest,
        /// house numbers and road names alike. Off, they fade out and the
        /// label layer and the per-frame placement and collision work
        /// behind it are skipped, while the tiles keep their text, so on
        /// brings the labels back in place. Read every frame: a change
        /// re-prepares no tile and keeps the renderer. A map that never
        /// shows a label turns `isPrepared` off instead. On in the engine's style files.
        public var isEnabled: Bool
        /// Whether the tiles are prepared with their labels. Off, the
        /// parser bakes no text into the prepared tiles (no name
        /// resolution, no shaping, no glyph runs on the GPU), so the map
        /// has no labels whatever `isEnabled` says, and loads its tiles
        /// for less. Turn it off for a map that never shows a label, and
        /// leave it on where the labels are only hidden for a while.
        /// Baked at parse time: a change re-prepares the tiles, like any
        /// other label setting but `isEnabled`. On in the engine's style files.
        public var isPrepared: Bool
        /// Where the glyphs of the labels come from. `.system` draws them
        /// with the system's fonts, in every script the system has a font
        /// for, and is the one in the engine's style files. A product that brings another source
        /// adds its value to `ImmersiveMapTextGlyphs`:
        /// `ImmersiveMapBakedText` brings `.baked`, an atlas shipped with
        /// the app, the same on every system, of Latin and Cyrillic
        /// alone. Baked at parse time: a change re-prepares the tiles.
        public var glyphs: ImmersiveMapTextGlyphs
        public var language: LabelLanguage
        public var fallbackPolicy: LabelFallbackPolicy
        public var base: BaseSettings
        public var road: RoadSettings

        public init(isEnabled: Bool,
                    isPrepared: Bool,
                    glyphs: ImmersiveMapTextGlyphs,
                    language: LabelLanguage,
                    fallbackPolicy: LabelFallbackPolicy,
                    base: BaseSettings,
                    road: RoadSettings) {
            self.isEnabled = isEnabled
            self.isPrepared = isPrepared
            self.glyphs = glyphs
            self.language = language
            self.fallbackPolicy = fallbackPolicy
            self.base = base
            self.road = road
        }
    }

    public struct SpaceSettings: Equatable, Sendable {
        public var clearColor: ImmersiveMapRGBACurve
        /// Leaves everything outside the globe unpainted, so whatever the app
        /// puts behind the map shows through: the frame is cleared to a fully
        /// transparent pixel and the starfield layer (space background, stars
        /// and the visible Sun) is not drawn at all. `clearColor` is ignored.
        /// The globe surface itself stays opaque, and the map of the flat
        /// presentation still covers the viewport with the style's map
        /// colour (`ImmersiveMapBaseColors.map`).
        public var isTransparent: Bool

        public init(clearColor: ImmersiveMapRGBACurve,
                    isTransparent: Bool) {
            self.clearColor = clearColor
            self.isTransparent = isTransparent
        }
    }

    public struct StarfieldSettings: Equatable, Sendable {
        public var starCount: Int
        public var sizeMin: Float
        public var sizeMax: Float
        public var brightnessMin: Float
        public var brightnessMax: Float
        public var near: Float
        public var far: Float
        public var radiusScale: Float

        public init(starCount: Int,
                    sizeMin: Float,
                    sizeMax: Float,
                    brightnessMin: Float,
                    brightnessMax: Float,
                    near: Float,
                    far: Float,
                    radiusScale: Float) {
            self.starCount = starCount
            self.sizeMin = sizeMin
            self.sizeMax = sizeMax
            self.brightnessMin = brightnessMin
            self.brightnessMax = brightnessMax
            self.near = near
            self.far = far
            self.radiusScale = radiusScale
        }
    }

    /// The static sun of the flat presentation: its direction defines where
    /// buildings and scene models cast their shadow-map shadows (there is no
    /// analytic surface shading; faces darken only via the shadow map).
    public struct SceneLightSettings: Equatable, Sendable {
        /// World-space direction pointing **towards** the light in the flat
        /// basis (+X east, +Y north, +Z up). Normalized before use.
        public var direction: SIMD3<Float>

        public init(direction: SIMD3<Float>) {
            self.direction = direction
        }
    }

    /// Directional shadows cast by extruded buildings and scene models onto
    /// the flat map, other buildings and models. Flat presentation only.
    public struct ShadowSettings: Equatable, Sendable {
        public var isEnabled: Bool
        /// How dark the shadows are, 0 to 1, by the camera zoom: nothing
        /// up to zoom 12.5, and 0.22 from zoom 13 on in the engine's style
        /// files. The shadow strength rises between the two stops so the
        /// shadows never appear at one frame. Where the curve is zero no shadow pass
        /// runs. From an overview the shadows of the mountains and the
        /// buildings read as stains on the map, and the hillshade carries
        /// the relief on its own. Put the first stop lower for a map that
        /// wants the mountains' shadows from afar (the relief draws from
        /// `GroundReliefSettings.appearZoom`, 10 in the engine's style files), higher for
        /// shadows in street views alone. Read at the animated zoom, so a
        /// zoom gesture plays the change.
        public var strength: ImmersiveMapZoomCurve
        /// Square shadow map side in pixels. Clamped to `256...4096` at render time.
        public var mapResolution: Int
        /// Coverage radius of the shadow map's near window, in metres on
        /// the ground around the point the camera looks at, by the camera
        /// zoom: 24 km at zoom 12, 6 km at 14, 1.5 km at 16 and 500 m at
        /// 18 in the engine's style files, halving with every zoom between the stops as the
        /// map's scale does (the files' curve runs `geometric`). One slice of
        /// the map is stretched over the radius, so raising it coarsens
        /// every shadow in the window in proportion, and `mapResolution` is
        /// what buys the density back. The window is fitted to the visible
        /// ground inside the radius, so metres the camera cannot see cost
        /// nothing. Clamped to `5...1_000_000` m. Over the outer quarter of
        /// the radius the near window hands over to the far one
        /// (`farCoverageMeters`), or the shadows fade out without it, so
        /// the window's edge is never visible as a circle at any coverage.
        /// A few metres are a debugging aid: they wind the window down onto
        /// the point the camera looks at, which is how the shadow map's
        /// texel grid is looked at up close. In metres rather than camera
        /// distances, like the ground fog's lengths, so the same curve
        /// means the same ground on every screen and at every pitch.
        public var nearCoverageMeters: ImmersiveMapZoomCurve
        /// Coverage radius of the shadow map's far window, in the same
        /// metres by the zoom: the second slice of the map, as many texels
        /// over a wider disc and so coarser, for the shadows beyond the
        /// near window, the mountains casting across a valley from
        /// kilometres away. Four times the near coverage in the engine's style files (96 km
        /// at zoom 12 down to 1.5 km at 18). A receiver reads the near
        /// window where it reaches and the far one past it, and the shadows
        /// fade out over the outer quarter of this radius. The far window
        /// is fitted only when its fade band starts where the near window
        /// ends or beyond, at four thirds of the near coverage or more:
        /// under that the setting is off at that zoom, the frame has the
        /// near window alone and pays for one. Raise it to shadow farther
        /// ground, lower it for sharper far shadows, and set it under the
        /// near coverage for the one window of a city map without a relief.
        public var farCoverageMeters: ImmersiveMapZoomCurve
        /// Tallest building the shadow window is fitted for, in meters.
        /// Expected range: `10...500`, clamped at render time.
        ///
        /// The window has to reach beyond its own disc by
        /// `height * |L.xy| / L.z`, which is how far a caster of that height
        /// throws its shadow into the disc: under a midday sun about 0.72 of
        /// the height. That margin is added to the window whether or not a
        /// building that tall is anywhere in sight, and it is spent on texels.
        /// At a street camera with a 1000 m limit it was three quarters of the
        /// window, which is why coverage seemed to do nothing to the sharpness
        /// of a shadow's edge: it was moving the other quarter.
        ///
        /// Set it to the tallest building actually around, and the texels go
        /// to the shadows on screen. Set it too low and a building above it
        /// stops casting into the window at all.
        ///
        /// The engine's style files have the range's ceiling: every building casts its whole
        /// shadow into the window, a tower at the edge of the visible ground
        /// included, and the texels it costs are paid back by the 4K shadow
        /// map and the window's floor in meters (`minimumCoverageMeters`).
        /// A map of low buildings can lower it to the tallest one around for
        /// sharper shadows in a street view, where the margin is pure cost:
        /// the window is fitted to the visible ground anyway, and a taller
        /// limit only widens the rim that a caster standing at the window's
        /// edge would need.
        public var maxCasterHeightMeters: Float
        /// How far a receiver's shadow lookup steps off its own surface, along
        /// the surface normal, measured in shadow-map texels. Expected range:
        /// `0...8`, clamped at render time.
        ///
        /// This is the only defence against shadow acne (the striped
        /// self-shadowing on walls turned away from the sun), and it is a
        /// two-sided trade. Too little and grazing walls stripe; too much and
        /// the lookup steps out past real occluders, so a wall stops being
        /// shadowed by anything closer to it than the offset, which is what
        /// makes narrow alleys and light wells lose their shadows as the
        /// camera pulls back. The offset is stated in texels rather than in
        /// meters on purpose: the amount of acne to cover is proportional to
        /// how coarse the map is, so a texel-relative offset stays correct at
        /// every zoom and coverage.
        public var normalOffsetTexels: Float
        /// How soft the edge of a shadow is: the factor the sampling kernel's
        /// four taps are pushed out by. Expected range: `1...2.5`, clamped at
        /// render time. `1` is the plain 3x3 tent, and every step up widens
        /// the ramp in proportion.
        ///
        /// The value of the engine's style files sits a step above the plain tent, which is where a
        /// shadow's edge stops reading as a hard cut without the contact under
        /// a building going soft.
        ///
        /// It costs nothing: the kernel is the same four hardware compares at
        /// any softness. And it cannot move a shadow, because the kernel stays
        /// symmetric about the point being shaded, which puts the half-lit
        /// contour on the true edge whatever the width; only the ramp around
        /// it gets longer.
        ///
        /// The far window's shadows on the walls, the roofs and the models
        /// take one compare and none of this softness: a texel of that
        /// window is a pixel or two of the screen there. The ground has it in
        /// both windows.
        ///
        /// What it is not is a way to sharpen a stepped edge. The steps in a
        /// shadow's outline are one texel of the shadow map, and a wider
        /// kernel rounds their corners rather than removing them; the texel is
        /// what `mapResolution`, `coverageCameraDistances` and
        /// `maxCasterHeightMeters` decide between them. Raising softness far
        /// also softens the contact where a building meets the ground, which
        /// is what makes it read as standing on it.
        public var softness: ImmersiveMapZoomCurve
        /// The cast of the shadowed light, as an RGB multiplier applied on top
        /// of `strength` where a surface is fully in shadow: white keeps the
        /// neutral darkening, and the cool tint of the engine's style files gives shadows the
        /// bluish cast of light arriving only from the sky, which is what
        /// keeps a shadowed street reading as daylight rather than as a grey
        /// stain. Components run `0...1`; a partially shadowed fragment takes
        /// on the tint in proportion.
        public var tint: ImmersiveMapRGBCurve
        /// The longest shadow a caster throws over level ground, in its own
        /// heights. A sun near the horizon would throw a tower's shadow
        /// across whole neighbourhoods, and the shadow map's window would
        /// have to reach as far. The shadows keep the sun's azimuth and
        /// stop growing with its lowering: up to three quarters of this
        /// reach they are the sun's own, and past it they ease toward the
        /// reach and never pass it. The materials are lit by the sun itself
        /// whatever the reach. 1 in the engine's style files. A large value
        /// (1000) leaves the shadows as long as the sun makes them.
        public var maximumReach: Float
        /// How much of the soft shadow the flat ground takes near the eye,
        /// `0...1`. At 0 the ground's shadow is the shadow map's plain
        /// compare, the same darkness under a kerb and under a tower. At 1
        /// a caster far overhead leaves a paler shadow than one standing on
        /// the ground, the shadows of the far window are a share of the
        /// full ones, and the lit ground at a wall's foot takes a soft
        /// contact shade. 1 in the engine's style files.
        public var groundSoftness: Float
        /// How dark the flat ground is next to what stands on it, `0...1`,
        /// whatever the sun does: the buildings and the models around the
        /// camera are drawn once from straight above, and the ground reads
        /// how much of the sky their roofs block. At 0 none of it is drawn
        /// and it costs nothing. Never over the ground relief. 0 in the
        /// engine's style files.
        public var groundShadeStrength: Float
        /// The width the widest band of the ground shade is blurred to,
        /// in metres, `1...500`. 30 in the engine's style files.
        public var groundShadeReachMeters: Float
        /// How much the band of the ground shade at the wall weighs,
        /// `0...8`. 0.9 in the engine's style files.
        public var groundShadeContact: Float
        /// How much the close band of the ground shade weighs, `0...8`.
        /// 1.3 in the engine's style files.
        public var groundShadeClose: Float
        /// How much the wide band of the ground shade weighs, `0...8`.
        /// 1.4 in the engine's style files.
        public var groundShadeWide: Float

        public init(isEnabled: Bool,
                    strength: ImmersiveMapZoomCurve,
                    mapResolution: Int,
                    nearCoverageMeters: ImmersiveMapZoomCurve,
                    farCoverageMeters: ImmersiveMapZoomCurve,
                    maxCasterHeightMeters: Float,
                    normalOffsetTexels: Float,
                    softness: ImmersiveMapZoomCurve,
                    tint: ImmersiveMapRGBCurve,
                    maximumReach: Float,
                    groundSoftness: Float,
                    groundShadeStrength: Float,
                    groundShadeReachMeters: Float,
                    groundShadeContact: Float,
                    groundShadeClose: Float,
                    groundShadeWide: Float) {
            self.maximumReach = maximumReach
            self.groundSoftness = groundSoftness
            self.groundShadeStrength = groundShadeStrength
            self.groundShadeReachMeters = groundShadeReachMeters
            self.groundShadeContact = groundShadeContact
            self.groundShadeClose = groundShadeClose
            self.groundShadeWide = groundShadeWide
            self.isEnabled = isEnabled
            self.strength = strength
            self.mapResolution = mapResolution
            self.nearCoverageMeters = nearCoverageMeters
            self.farCoverageMeters = farCoverageMeters
            self.maxCasterHeightMeters = maxCasterHeightMeters
            self.normalOffsetTexels = normalOffsetTexels
            self.softness = softness
            self.tint = tint
        }

        /// The strength at a camera zoom, 0 to 1.
        package func strength(atZoom zoom: Double) -> Float {
            min(max(strength.value(atZoom: zoom), 0), 1)
        }

        /// The near window's coverage at a camera zoom, in metres.
        func nearCoverageMeters(atZoom zoom: Double) -> Float {
            nearCoverageMeters.value(atZoom: zoom)
        }

        /// The far window's coverage at a camera zoom, in metres.
        func farCoverageMeters(atZoom zoom: Double) -> Float {
            farCoverageMeters.value(atZoom: zoom)
        }
    }

    /// The globe's atmosphere: a halo of scattered light around the
    /// planet's limb and a matching glow on the surface toward it. The
    /// globe's, on the resting sphere and along the edge of the unrolling
    /// surface alike. Over the last stretch of the globe-to-flat morph
    /// (`PresentationSettings.airHandoverStart` to `airHandoverEnd`) it
    /// hands over to the flat map's sky (`FogSettings`), and the flat map
    /// has no atmosphere.
    /// A thin glow at the limb that hides the tile mesh's edge stays even
    /// with the atmosphere off.
    public struct AtmosphereSettings: Equatable, Sendable {
        public var isEnabled: Bool
        /// The color of the scattered light, RGB in `0...1`. A deep blue in
        /// the engine's style files; the very edge of the halo whitens toward the limb on
        /// its own.
        public var color: ImmersiveMapRGBCurve
        /// Brightness multiplier of the halo and of the surface glow. Expected
        /// range: `0...2`; 1 is the designed look, 0 leaves the sphere bare
        /// while keeping the layer on.
        public var intensity: ImmersiveMapZoomCurve
        /// Width multiplier of the halo, relative to the globe radius, by
        /// the camera zoom (`ImmersiveMapZoomCurve`): 1 is the full shell,
        /// 0.25 a thin bright ring hugging the limb, 3 three times the full
        /// shell. The halo scales with the globe on screen, so at one zoom
        /// it looks the same from every side, and the curve lets it be a
        /// wide glow around the whole planet from afar and a thin ring as
        /// the camera comes down to the surface. In the engine's style files 3 up to zoom 2,
        /// down to 0.25 by zoom 6, where the globe unrolls. A single value
        /// states the same at every zoom.
        public var thickness: ImmersiveMapZoomCurve
        /// How much the scene light (`SceneLightSettings.direction`, the sun
        /// the buildings cast their shadows from) shapes the halo, `0...1`:
        /// at 1 the halo is full where the limb faces the light and dims to
        /// a residual glow opposite it; at 0 it is the same brightness all
        /// the way around.
        public var sunInfluence: ImmersiveMapZoomCurve

        public init(isEnabled: Bool,
                    color: ImmersiveMapRGBCurve,
                    intensity: ImmersiveMapZoomCurve,
                    thickness: ImmersiveMapZoomCurve,
                    sunInfluence: ImmersiveMapZoomCurve) {
            self.isEnabled = isEnabled
            self.color = color
            self.intensity = intensity
            self.thickness = thickness
            self.sunInfluence = sunInfluence
        }
    }

    /// The sky of the flat presentation: above the horizon line the sky, a
    /// short pale glow at the line that gives way to the sky colour within
    /// a few degrees. On in the engine's style files. Off, nothing is painted above the
    /// line (the sky is the map's clear colour). Nothing is painted on the
    /// ground under the line: the far ground is veiled by the ground fog
    /// (`GroundFogSettings`), by its distance,
    /// which takes its colour from `horizonColor`. The globe has its own
    /// treatment, `AtmosphereSettings`. Over the last stretch of the
    /// globe-to-flat morph (`PresentationSettings.airHandoverStart` to
    /// `airHandoverEnd`) the atmosphere hands over to this.
    public struct FogSettings: Equatable, Sendable {
        public var isEnabled: Bool
        /// The sky's colour away from the horizon, RGB in `0...1`.
        public var skyColor: ImmersiveMapRGBCurve
        /// The colour at the horizon: the glow the sky brightens into over
        /// its last degrees coming down and, unless it states its own, the
        /// ground fog, so the two meet at the line in one colour. White in
        /// the engine's style files, the way a hazy day's sky whitens toward the ground.
        public var horizonColor: ImmersiveMapRGBCurve

        public init(isEnabled: Bool,
                    skyColor: ImmersiveMapRGBCurve,
                    horizonColor: ImmersiveMapRGBCurve) {
            self.isEnabled = isEnabled
            self.skyColor = skyColor
            self.horizonColor = horizonColor
        }
    }

    /// When the extruded buildings and the models of the model tiles
    /// stand up out of the flat map.
    public struct ExtrusionSettings: Equatable, Sendable {
        /// The camera zoom the extruded buildings draw from. Below it the
        /// map is flat, and reaching it they rise out of the ground. The
        /// buildings' tiles begin at zoom 11, so a zoom below that raises
        /// none sooner. 11 in the engine's style files.
        public var buildingsMinimumZoom: Double
        /// How long a layer takes to rise out of the ground when the
        /// camera reaches its zoom. Zero stands it up at once, as the
        /// engine's style files do. Leaving the zoom, the layer is gone at once. The extruded buildings grow
        /// from the ground to their height, the models of the model tiles
        /// come up out of it whole, from `ModelArchiveSettings.minimumZoom`.
        public var riseSeconds: TimeInterval
        /// How many zooms coarser the buildings' tiles are for each doubling
        /// of their distance from the camera's eye, counted from the
        /// camera's zoom at the point it looks at. 1, as in the engine's
        /// style files, keeps the detail the same size on the screen. More
        /// drops it sooner, where far buildings shimmer or cost too much,
        /// less keeps it farther, and 0 leaves the zooms of the map's rings.
        /// No tile is finer than the rings', and none is coarser than
        /// the zoom the buildings begin to stand at
        /// (`buildingsMinimumZoom`). Applies live.
        public var buildingsDistanceZoomDrop: Double
        /// The colours the extruded buildings take by the height of their
        /// roofs, each a height and the colour a building of that height
        /// is mixed with by the colour's alpha. A building between two
        /// heights is between their colours, one lower than the first
        /// fades to its own colour at the ground, and one taller than the
        /// last takes the last. Empty, as in the engine's style files,
        /// leaves every building the style's colour, and the buildings
        /// are drawn as they are without it. Applies live.
        public var buildingHeightColors: [BuildingHeightColor]

        public init(buildingsMinimumZoom: Double,
                    riseSeconds: TimeInterval,
                    buildingsDistanceZoomDrop: Double,
                    buildingHeightColors: [BuildingHeightColor]) {
            self.buildingsMinimumZoom = buildingsMinimumZoom
            self.riseSeconds = riseSeconds
            self.buildingsDistanceZoomDrop = buildingsDistanceZoomDrop
            self.buildingHeightColors = buildingHeightColors
        }
    }

    /// A colour of the buildings of a height
    /// (`ExtrusionSettings.buildingHeightColors`).
    public struct BuildingHeightColor: Equatable, Sendable {
        /// The height of the roof the colour is for, in metres.
        public var heightMeters: Double
        /// The colour, RGB in `0...1`, and in the alpha how much of it a
        /// building of this height takes.
        public var color: SIMD4<Float>

        public init(heightMeters: Double, color: SIMD4<Float>) {
            self.heightMeters = heightMeters
            self.color = color
        }
    }

    /// The daylight of a city on the flat map: every plain extruded
    /// building a tone of its own, the roofs lighter and the walls tinted
    /// by the side they face. Each strength is a curve over the camera
    /// zoom, and with all three at zero the buildings are drawn as they
    /// are without it, at no cost. Never over the ground relief. All
    /// zero in the engine's style files. Applies live.
    public struct CityLightingSettings: Equatable, Sendable {
        /// How far the tones of the buildings are apart, `0...0.1`, by the
        /// camera zoom. The tones are the tiles' own
        /// (`ProtomapsBasemapTheme.FeatureStyles.buildingTones`): without
        /// them every building is of one tone whatever this says.
        public var buildingVariation: ImmersiveMapZoomCurve
        /// The colour the tones move along: the lightest tone is the
        /// building's colour times one plus this times the variation.
        public var buildingVariationTint: SIMD3<Float>
        /// How much lighter a roof is than its walls' top, `0...0.1`, by
        /// the camera zoom.
        public var roofLight: ImmersiveMapZoomCurve
        /// How much a wall is tinted by the side it faces, `0...0.1`, by
        /// the camera zoom: toward the sun one way, away from it the other.
        public var wallTint: ImmersiveMapZoomCurve
        /// The colour a wall facing the sun is tinted toward, and one
        /// facing away from it tinted against.
        public var wallTintAxis: SIMD3<Float>

        public init(buildingVariation: ImmersiveMapZoomCurve,
                    buildingVariationTint: SIMD3<Float>,
                    roofLight: ImmersiveMapZoomCurve,
                    wallTint: ImmersiveMapZoomCurve,
                    wallTintAxis: SIMD3<Float>) {
            self.buildingVariation = buildingVariation
            self.buildingVariationTint = buildingVariationTint
            self.roofLight = roofLight
            self.wallTint = wallTint
            self.wallTintAxis = wallTintAxis
        }
    }

    /// The evening and the night of the models of the model tiles
    /// (`ModelArchiveSettings`): their walls darken evenly with `darkness`,
    /// and the lights in their windows and signs switch on and off at
    /// thresholds of it. Only those models: the extruded buildings, the
    /// ground, the roads and the app's own scene models take the colours
    /// of the style and do not follow it, so a map that turns to night
    /// changes its style as well. Applies live, with nothing loaded or
    /// prepared again.
    public struct ModelLightingSettings: Equatable, Sendable {
        /// The codes a model's texture can name, and so the most lights
        /// that are read. A row past them has no code.
        public static let maximumLightCount = 24

        /// How dark it is, 0 for the day and 1 for the night, the evening
        /// about 0.4. A value outside the range is held to it, and one
        /// that is not a number is refused. 0 in the engine's day file and
        /// 1 in its night file. To change it while the map runs, attach an
        /// `ImmersiveMapDarknessController`, whose value holds over this
        /// one.
        public var darkness: Double {
            didSet { darkness = Self.clampedDarkness(darkness) ?? oldValue }
        }
        /// What a model's colour is multiplied by at `darkness` 1, RGB in
        /// `0...1`. At 0 the colour is the texture's own, and between the
        /// two the factor runs evenly. A window that is lit does not take
        /// it. Lower it for a blacker night, raise it to keep the models
        /// readable.
        public var nightTint: ImmersiveMapRGBCurve
        /// The lights the models' textures name by their place here, the
        /// first for the code 0 (`ModelTileContents`). A code with no row
        /// never lights.
        public var lights: [ModelLight]
        /// How much of the sky the glass of a curtain wall reflects by day,
        /// `0...1`: a gradient from the horizon's colour to the sky's
        /// (`FogSettings`), most at grazing angles, and the sun's glint
        /// where the pane mirrors it. At 0 the glass is its own colour
        /// alone. It fades with the darkness and is gone at night. 1 in the
        /// engine's style files.
        public var glassReflection: Float

        public init(darkness: Double,
                    nightTint: ImmersiveMapRGBCurve,
                    lights: [ModelLight],
                    glassReflection: Float) {
            self.glassReflection = glassReflection
            self.darkness = Self.clampedDarkness(darkness) ?? 0
            self.nightTint = nightTint
            self.lights = lights
        }

        /// A darkness held to `0...1`, nil for one that is not a finite
        /// number.
        static func clampedDarkness(_ darkness: Double) -> Double? {
            darkness.isFinite ? min(max(darkness, 0), 1) : nil
        }
    }

    /// A light of the models' windows or signs (`ModelLightingSettings`).
    /// It burns at its full brightness from `on` to `off`, with no fade at
    /// either end, and neither a shadow nor the night's tint darkens it.
    /// The ground fog veils it.
    public struct ModelLight: Equatable, Sendable {
        /// The darkness the light switches on at, itself included.
        public var on: Double
        /// The darkness the light switches off at, itself included. Nil
        /// for a light that burns to the end of the night.
        public var off: Double?
        /// The light's colour, RGB in `0...1`. Nil for the texture's own
        /// colour, as a sign has.
        public var color: SIMD3<Float>?
        /// What the light's colour is multiplied by.
        public var brightness: Float

        public init(on: Double, off: Double?, color: SIMD3<Float>?, brightness: Float) {
            self.on = on
            self.off = off
            self.color = color
            self.brightness = brightness
        }

        /// Whether the light burns at a darkness.
        public func isLit(atDarkness darkness: Double) -> Bool {
            darkness >= on && off.map { darkness < $0 } ?? true
        }
    }

    /// The trees that stand on the woods and the parks of the flat map.
    /// Which fills grow them, how far apart and how tall is the style's
    /// (`TreeFillStyle`, `ProtomapsBasemapTheme.TreeStyles`): this is when
    /// and how many. The trees come with the map's own tiles, stand on no
    /// ground a drawn building covers, and rise out of the ground as the
    /// buildings do (`ExtrusionSettings.riseSeconds`). They stand on the plane, since
    /// at their zooms the ground relief is not drawn. Each throws the
    /// shadow of its kind's shape on the ground, trunk and crown, with the
    /// darkening of `ShadowSettings` and none while the shadows
    /// are off. On in the engine's style files.
    public struct TreeSettings: Equatable, Sendable {
        public var isEnabled: Bool
        /// The camera zoom the trees draw from. Below it there are none.
        /// Read per frame: the tiles carry their trees from the buildings'
        /// zoom on, never under zoom 14, whatever this says
        /// (`TreeCoveragePlanner`). 14 in the engine's style files.
        public var minimumZoom: Double
        /// The camera zoom from which every tree of a tile draws. Below it
        /// the trees thin out, halving with every zoom away from it, so a
        /// wood at the first zoom is a scattering that fills in as the
        /// camera comes closer, and the trees a far zoom shows are among
        /// the ones a near zoom shows. 14 in the engine's style files, the trees' own
        /// zoom, so every tree draws from the first: raise it on a map
        /// whose woods cost too much at the far zooms.
        public var fullDensityZoom: Double
        /// The camera zoom from which the trees draw in their near detail
        /// (the model's first level), the far level below it. 16.5 in
        /// the engine's style files.
        public var nearDetailZoom: Double
        /// The most trees a tile keeps, the first by priority, so a dense
        /// wood never costs more than this many per tile. Part of the
        /// prepared tiles' identity. 4000 in the engine's style files.
        public var maximumPerTile: Int
        /// How tall on the screen a tree must be to draw as its model, as a
        /// share of the view's height. A tree lower than this draws as a
        /// flat picture of its model turned to the camera, four vertices for
        /// the model's hundreds, so a wood far from the camera costs little.
        /// 0 draws every tree as its model. 0.02 in the engine's style
        /// files: raise it on a map whose woods cost too much, lower it
        /// where the change from the picture to the model shows.
        public var spriteScreenHeight: Double
        /// Over how many camera zooms the trees a finer tile adds to its
        /// parent's grow to their size, `0...4`: where the map goes from
        /// the trees' first tiles to the next, the new trees come up
        /// small and reach their height this many zooms on. 0 stands
        /// them whole at once. 0.3 in the engine's style files.
        public var infillGrowthZooms: Double

        public init(isEnabled: Bool,
                    minimumZoom: Double,
                    fullDensityZoom: Double,
                    nearDetailZoom: Double,
                    maximumPerTile: Int,
                    spriteScreenHeight: Double,
                    infillGrowthZooms: Double) {
            self.infillGrowthZooms = min(max(infillGrowthZooms, 0), 4)
            self.isEnabled = isEnabled
            self.minimumZoom = minimumZoom
            self.fullDensityZoom = fullDensityZoom
            self.nearDetailZoom = nearDetailZoom
            self.maximumPerTile = max(maximumPerTile, 0)
            self.spriteScreenHeight = min(max(spriteScreenHeight, 0), 1)
        }
    }

    /// The fog that lies on the ground of the flat map and thins upward:
    /// thickest at the ground, its density falling by a factor of e every
    /// `heightMeters`, gathered along each view ray past
    /// `startDistanceMeters` from the camera. A far point low on the ground
    /// sinks in it, the near ground and everything high stays clear, and a
    /// tall building rises out of it. It veils the ground, the roads, the
    /// labels painted on the map, the buildings and the models
    /// (`veilsBuildings`), so it hides the far detail and its shimmer and
    /// draws the eye to the near ground. On in the engine's style files. The horizon's sky
    /// (`FogSettings`) is the horizon's own: either can be on without the
    /// other. The globe has none.
    ///
    /// Every length is in meters on the ground, so a fog layer 60 m high is
    /// 60 m high at every zoom, and a fog that begins 400 m from the camera
    /// begins there however close the camera is.
    ///
    /// Every value but the colour follows the camera zoom
    /// (`ImmersiveMapZoomCurve`), so the fog changes as the camera zooms
    /// rather than at a step. The files' lengths and density run between
    /// their stops `geometric`, the same ratio for every step of zoom, the way
    /// the map's own scale changes, so two stops a few zooms apart follow
    /// the map in between. A curve holds its first stop's value below it,
    /// so a fog meant to keep its look while the camera pulls away needs a
    /// stop at the lowest zoom it shows at, its lengths there scaled by two
    /// per zoom. The engine's style files: no fog up to zoom 8, coming in by zoom 10.
    /// From zoom 7 to 12 the zoom 12 look at the map's scale: at zoom 12 a
    /// thin haze from 40 km out, complete only toward the horizon some
    /// 200 km away, so the view still reaches far, and at zoom 7, 32 times
    /// as far, the same haze. At zoom 16 a fog from 400 m that is complete by
    /// 1.2 km, at the edge past which the buildings are drawn flat, 150 m
    /// high so the near towers rise out of it. At zoom 22, at the camera's
    /// feet, a low layer from 250 m, 60 m high: the street ahead is clear
    /// and the far bases sink softly into it. A single value states the same
    /// at every zoom.
    ///
    /// On a map with the globe the fog comes in over a tenth of the
    /// transition span (`PresentationSettings.automaticTransitionSpan`)
    /// past the zoom the globe's morph into the plane ends at, so it never
    /// appears at one frame. Applies live.
    ///
    /// On the ground relief the fog is the air over the mountains: its
    /// height is measured from sea level (`heightsFromSeaLevel`), so a
    /// valley lies deeper in it than the summit over it, and the far
    /// ridges stand out of the hazed valleys behind them, each lighter
    /// than the one before. `baseAltitudeMeters` is the altitude the
    /// density is stated at. The debug panel's Air tab drags all of it.
    public struct GroundFogSettings: Equatable, Sendable {
        /// The zooms the overview's stops of the shipping curves sit at,
        /// the relief's zooms and below.
        package static let overviewStopZooms: ClosedRange<Double> = 0...13

        /// `curve` with every stop up to zoom 13 dropped and one value put
        /// at zooms 7 and 12 in their place: the overview reads it, and the
        /// stops past it are the curve's own.
        package static func replacingOverviewStops(of curve: ImmersiveMapZoomCurve, with value: Float) -> ImmersiveMapZoomCurve {
            let kept = curve.stops.filter { overviewStopZooms.contains($0.zoom) == false }
            return ImmersiveMapZoomCurve(stops: kept + [ImmersiveMapZoomCurve.Stop(zoom: 7, value: value),
                                                        ImmersiveMapZoomCurve.Stop(zoom: 12, value: value)],
                                         interpolation: curve.interpolation)
        }

        public var isEnabled: Bool
        /// How thick the fog is at the ground, per kilometer: the share of
        /// light it takes over one kilometer there is about
        /// `1 - e^-density`. Raise it for a thicker fog, lower it for a
        /// veil. Past the start's softness the fog is complete within about
        /// `3 / density` kilometers along the ground.
        public var densityPerKilometer: ImmersiveMapZoomCurve
        /// How high the fog rises, in meters: its density falls by a factor
        /// of e every this many meters above the ground. Low, a layer the
        /// buildings stand out of. High, a haze that fills the view.
        public var heightMeters: ImmersiveMapZoomCurve
        /// How far from the camera the fog begins, in meters: nearer than
        /// this the view is clear.
        public var startDistanceMeters: ImmersiveMapZoomCurve
        /// How far past `startDistanceMeters` the fog takes to come in, in
        /// meters: its density rises smoothly from nothing to full over this
        /// stretch, so the veil has no edge where it begins. 0 starts it at
        /// full density at once. Widen it for a softer, longer transition
        /// from the clear near ground into the fog.
        public var startSoftnessMeters: ImmersiveMapZoomCurve
        /// The fog's colour, RGB in `0...1`. Nil takes the horizon's colour
        /// (`FogSettings.horizonColor`), so the fog meets the sky at the
        /// line in one colour.
        public var color: ImmersiveMapRGBCurve?
        /// The most the fog veils anything, `0...1`: under 1 the farthest
        /// ground still shows through, and at 0 there is no fog. The value
        /// to bring the fog in or out with the zoom.
        public var maximumOpacity: ImmersiveMapZoomCurve
        /// Whether the fog veils the extruded buildings and the models with
        /// the ground. On (as in the engine's style files) a far building sinks into the fog
        /// from its base up, standing in it as the ground does. Off they
        /// draw in their own colour, crisp, and seem to float over the
        /// fogged ground at their feet.
        public var veilsBuildings: Bool
        /// Whether the fog takes the sky's colour above the horizon line,
        /// in the direction of the view, where the horizon paints a sky
        /// (`FogSettings.isEnabled`). Off (as in the engine's style files) the fog is one
        /// colour everywhere, and a far building fades toward it as into a
        /// haze. On, a building veiled in full is the sky behind it, which
        /// reads as the building turning see-through.
        public var takesSkyColor: Bool
        /// On the ground relief, whether the fog's height is measured from
        /// sea level, the terrain's own metres (on, as in the engine's style files), or from
        /// the plane the ground is drawn from, the terrain under the point
        /// the camera looks at. From sea level, the density falls with the
        /// altitude of the ground itself: the floor of a valley at 1500 m
        /// is in denser air than a ridge at 3000 m whatever the camera
        /// looks at, which is what layers the ridges. From the plane, the
        /// ground under the camera's point is always at the full density,
        /// and the fog follows the camera up and down the slopes. Off the
        /// relief the two are one and the same.
        public var heightsFromSeaLevel: Bool
        /// The altitude the density is stated at, in meters: at and below
        /// it the fog is `densityPerKilometer` thick, above it the density
        /// falls by a factor of e every `heightMeters`. 0 in the engine's style files, sea
        /// level. Raise it to the valleys' floor for mountains whose air is
        /// meant to be thick in the valleys and thin on the summits, at a
        /// smaller `heightMeters`. Read only with `heightsFromSeaLevel`.
        public var baseAltitudeMeters: Float

        public init(isEnabled: Bool,
                    densityPerKilometer: ImmersiveMapZoomCurve,
                    heightMeters: ImmersiveMapZoomCurve,
                    startDistanceMeters: ImmersiveMapZoomCurve,
                    startSoftnessMeters: ImmersiveMapZoomCurve,
                    color: ImmersiveMapRGBCurve?,
                    maximumOpacity: ImmersiveMapZoomCurve,
                    veilsBuildings: Bool,
                    takesSkyColor: Bool,
                    heightsFromSeaLevel: Bool,
                    baseAltitudeMeters: Float) {
            self.isEnabled = isEnabled
            self.densityPerKilometer = densityPerKilometer
            self.heightMeters = heightMeters
            self.startDistanceMeters = startDistanceMeters
            self.startSoftnessMeters = startSoftnessMeters
            self.color = color
            self.maximumOpacity = maximumOpacity
            self.veilsBuildings = veilsBuildings
            self.takesSkyColor = takesSkyColor
            self.heightsFromSeaLevel = heightsFromSeaLevel
            self.baseAltitudeMeters = baseAltitudeMeters
        }
    }

    /// The sun on the globe: the planet's surface shaded by the sphere's
    /// normal against a sun fixed to the Earth, over the subsolar point
    /// (`subsolarLatitudeDegrees`, `subsolarLongitudeDegrees`), the day
    /// side as the style paints it and the night side drawn toward a night
    /// colour, with a soft terminator between. The terminator lies on one
    /// part of the planet whichever way the globe is turned, and the
    /// atmosphere's halo brightens toward the same sun. Without it the
    /// sphere is lit the same all over and reads flat. Globe presentation
    /// only: through the morph into the plane the shading fades out with
    /// the atmosphere, and the flat map has its own static sun
    /// (`SceneLightSettings.direction`), the hillshade and the shadows.
    public struct GlobeLightSettings: Equatable, Sendable {
        public var isEnabled: Bool
        /// Where the sun stands overhead, in degrees: the latitude north
        /// positive, the longitude east positive. Over the Atlantic off
        /// West Africa in the engine's style files (10, -15), which lights Europe and Africa
        /// from the south-west and puts the night over Asia and the
        /// Pacific. The sun stays there as the globe turns.
        public var subsolarLatitudeDegrees: Float
        public var subsolarLongitudeDegrees: Float
        /// How far the night side goes toward `nightColor`, 0 to 1, by the
        /// camera zoom (`ImmersiveMapZoomCurve`): 1 draws the night side in
        /// the night colour outright, 0 leaves the surface as it is. In
        /// the engine's style files 0.6 at zoom 0, gone by zoom 1: the terminator shows on
        /// the whole planet, and past it the shading would only darken the
        /// map in view. A single value states the same at every zoom.
        public var strength: ImmersiveMapZoomCurve
        /// The width of the terminator, as the cosine of the sun's angle to
        /// the surface: the shading runs from day to night over
        /// `-terminatorSoftness...terminatorSoftness` of it. 0.25 in
        /// the engine's style files, the halo's own dusk. Smaller is a sharper line, 1 a
        /// dusk over the whole lit half.
        public var terminatorSoftness: ImmersiveMapZoomCurve
        /// The colour the night side is drawn toward, RGB in `0...1`: a
        /// deep blue in the engine's style files, the planet's night under a blue sky.
        public var nightColor: ImmersiveMapRGBCurve

        public init(isEnabled: Bool,
                    subsolarLatitudeDegrees: Float,
                    subsolarLongitudeDegrees: Float,
                    strength: ImmersiveMapZoomCurve,
                    terminatorSoftness: ImmersiveMapZoomCurve,
                    nightColor: ImmersiveMapRGBCurve) {
            self.isEnabled = isEnabled
            self.subsolarLatitudeDegrees = subsolarLatitudeDegrees
            self.subsolarLongitudeDegrees = subsolarLongitudeDegrees
            self.strength = strength
            self.terminatorSoftness = terminatorSoftness
            self.nightColor = nightColor
        }
    }

    public struct SceneSettings: Equatable, Sendable {
        public var space: SpaceSettings
        public var starfield: StarfieldSettings
        public var light: SceneLightSettings
        public var shadows: ShadowSettings
        public var atmosphere: AtmosphereSettings
        public var globeLight: GlobeLightSettings
        public var fog: FogSettings
        /// The air over the flat map, and over a plain where
        /// `mountainGroundFog` is set.
        public var groundFog: GroundFogSettings
        /// The air over the mountains: a second air the style file states,
        /// nil for one air everywhere. Set, the frame draws the air
        /// between this and `groundFog` by how
        /// mountainous the country around the camera reads
        /// (`ImmersiveMapTerrainSurroundings.mountainousness`, tuned with
        /// `TerrainSurroundingsSettings`): every value of the two airs is
        /// read at the zoom and mixed, so a pan from a plain into a range
        /// fades one air into the other. Read only with the relief on and
        /// the frame on the terrain, where the country can be read: off it
        /// the air is `groundFog`.
        public var mountainGroundFog: GroundFogSettings?
        public var extrusion: ExtrusionSettings
        /// The trees of the woods and the parks (`TreeSettings`).
        public var trees: TreeSettings
        /// How the models of the model tiles look in the evening and at
        /// night (`ModelLightingSettings`).
        public var modelLighting: ModelLightingSettings
        /// The daylight of a city on the flat map (`CityLightingSettings`).
        public var cityLighting: CityLightingSettings

        public init(space: SpaceSettings,
                    starfield: StarfieldSettings,
                    light: SceneLightSettings,
                    shadows: ShadowSettings,
                    atmosphere: AtmosphereSettings,
                    globeLight: GlobeLightSettings,
                    fog: FogSettings,
                    groundFog: GroundFogSettings,
                    mountainGroundFog: GroundFogSettings?,
                    extrusion: ExtrusionSettings,
                    trees: TreeSettings,
                    modelLighting: ModelLightingSettings,
                    cityLighting: CityLightingSettings) {
            self.cityLighting = cityLighting
            self.space = space
            self.starfield = starfield
            self.light = light
            self.shadows = shadows
            self.atmosphere = atmosphere
            self.globeLight = globeLight
            self.fog = fog
            self.groundFog = groundFog
            self.mountainGroundFog = mountainGroundFog
            self.extrusion = extrusion
            self.trees = trees
            self.modelLighting = modelLighting
        }
    }

    public struct DebugSettings: Equatable, Sendable {
        public var enableDebugPanel: Bool
        /// Whether the debug panel shows the zoom badge in the map's top
        /// trailing corner: the camera's zoom and the planning zoom, large,
        /// to read at a glance while a gesture is under way. On in the engine's style files,
        /// shown only with the panel.
        public var showsZoomBadge: Bool
        public var coordinateScale: Float
        public var diagnosticsScale: Float
        public var leftPadding: Float
        public var topPadding: Float
        public var sectionSpacing: Float
        public var textColor: SIMD3<Float>

        public init(enableDebugPanel: Bool,
                    coordinateScale: Float,
                    diagnosticsScale: Float,
                    leftPadding: Float,
                    topPadding: Float,
                    sectionSpacing: Float,
                    textColor: SIMD3<Float>,
                    showsZoomBadge: Bool) {
            self.enableDebugPanel = enableDebugPanel
            self.showsZoomBadge = showsZoomBadge
            self.coordinateScale = coordinateScale
            self.diagnosticsScale = diagnosticsScale
            self.leftPadding = leftPadding
            self.topPadding = topPadding
            self.sectionSpacing = sectionSpacing
            self.textColor = textColor
        }
    }

    public struct PostProcessingSettings: Equatable, Sendable {
        /// Camera-projected precipitation on the flat map, under labels and pins.
        public enum Weather: String, CaseIterable, Sendable {
            case clear
            case rain
            case snow
        }

        /// The master switch of the post-processing: the effects applied to
        /// the finished world before the labels and the pins are drawn over
        /// it (FXAA, the glow, clouds and precipitation). When off, the world
        /// is drawn straight into the frame regardless of the effect settings. The
        /// post-processing holds no texture and runs no pass. On, each
        /// effect runs by its own switch. It does not touch
        /// `multisampleCount`, which is part of the world pass. Turn it off
        /// to compare a frame with and without its effects, or to take
        /// their whole cost away at once.
        public var isEnabled: Bool
        /// FXAA smooths geometry silhouettes, most visibly building edges.
        /// Both bundled styles enable it over the finished world, before
        /// weather, labels and pins. A cached scene keeps the smoothed image.
        public var fxaaEnabled: Bool
        /// Multisampling of the world pass: 1 (as in the engine's style files) renders one
        /// sample per pixel, 4 is MSAA 4x. The device decides what it can
        /// do; a count it does not support falls back to the largest one
        /// under it that it does. Unlike FXAA this is not a pass over the
        /// finished frame but four depth and colour samples per pixel of
        /// the whole world pass, which cleans geometry silhouettes
        /// (buildings, models) while the tile shaders still run once per
        /// pixel; the frame costs more in memory bandwidth and the overlay
        /// (labels, pins) takes its own pass over the resolved image.
        /// Every pipeline state depends on it, so changing it recreates the
        /// renderer.
        public var multisampleCount: Int
        /// A glow around the bright parts of the world: lit windows, lamps,
        /// illuminated spires. Off in the engine's style files. The pixels
        /// brighter than `bloomThreshold` are blurred at a quarter, an
        /// eighth and a sixteenth of the frame and added back over the
        /// world, under the labels, which stay sharp. It costs five passes
        /// over those small textures and one over the whole frame, which
        /// FXAA shares when both are on.
        public var bloomEnabled: Bool
        /// How bright a pixel must be to glow, by its brightest channel,
        /// 0 to 1: nothing glows at the threshold, and a pixel of full
        /// brightness glows with its whole colour. Lower it and more of the
        /// map glows, the pale roads and roofs of a day included.
        public var bloomThreshold: Double
        /// How much of the glow is added to the frame: 0 adds none, 1 the
        /// blurred brightness as it is.
        public var bloomIntensity: Double
        /// How far the glow spreads, 0 to 1: the share of each wider blur
        /// in the mix with the narrower one under it. 0 keeps a tight halo
        /// around each light, 1 only the widest haze.
        public var bloomScatter: Double
        /// Live weather chosen by the app. Loading a style starts with clear skies.
        public var weather: Weather
        /// Precipitation density from 0 to 1. Zero also stops the animation.
        public var weatherIntensity: Double
        /// Drift along the map's east-west axis, from -1 (west) to 1 (east).
        /// At zero, rain falls vertically and snow drifts gently.
        public var weatherWind: Double
        /// Drifting clouds from the archived NASA Blue Marble composite.
        /// Off by default and independent of precipitation. The layer
        /// fades out before the globe unrolls.
        public var cloudsEnabled: Bool
        /// Cloud cover from 0 (clear) to 1 (densest). Defaults to 0.5.
        public var cloudCoverage: Double

        public init(isEnabled: Bool,
                    fxaaEnabled: Bool,
                    multisampleCount: Int,
                    bloomEnabled: Bool,
                    bloomThreshold: Double,
                    bloomIntensity: Double,
                    bloomScatter: Double,
                    weather: Weather = .clear,
                    weatherIntensity: Double = 0.7,
                    weatherWind: Double = 0.25,
                    cloudsEnabled: Bool = false,
                    cloudCoverage: Double = 0.5) {
            self.isEnabled = isEnabled
            self.fxaaEnabled = fxaaEnabled
            self.multisampleCount = multisampleCount
            self.bloomEnabled = bloomEnabled
            self.bloomThreshold = bloomThreshold
            self.bloomIntensity = bloomIntensity
            self.bloomScatter = bloomScatter
            self.weather = weather
            self.weatherIntensity = weatherIntensity
            self.weatherWind = weatherWind
            self.cloudsEnabled = cloudsEnabled
            self.cloudCoverage = cloudCoverage
        }
    }

    /// Attribution badge settings. The default text comes from the tile source:
    /// we credit whoever's data we display. Overriding it makes sense only when
    /// the app shows the source attribution elsewhere (its own "About" screen,
    /// a custom overlay) and the source's license permits that.
    public struct AttributionSettings: Equatable, Sendable {
        /// Badge size preset. Scales fonts, paddings and the maximum badge
        /// width coherently; the concrete metrics live in the UI layer.
        public enum Size: String, CaseIterable, Equatable, Sendable {
            case small
            case regular
            case large
        }

        /// Where the badge sits inside the map view, inset by the safe area
        /// (the bottom one only with `respectsBottomSafeArea`).
        /// Leading/trailing follow the view's layout direction.
        public enum Position: String, CaseIterable, Equatable, Sendable {
            case bottomTrailing
            case bottomLeading
            case topTrailing
            case topLeading
            case bottomCenter
            case topCenter
        }

        public var isVisible: Bool
        public var size: Size
        public var position: Position
        /// Distance in points between the badge and the view edges (applied
        /// after the safe area). 0, as in the engine's style files, pins the badge tightly into
        /// its corner; raise it to float the badge over the map.
        public var margin: Double
        /// Whether a badge at the bottom stays above the view's bottom safe
        /// area, the home indicator's on an iPhone. Off, as in the engine's style files, it sits
        /// at the map view's bottom edge: the very bottom of the screen for a
        /// map that runs under the safe area (`.ignoresSafeArea()`), moved in
        /// from the sides by the bottom safe area's height so the screen's
        /// rounded corners do not cut the line. A map inside the safe area
        /// has no bottom inset, and the badge sits where it always did. Turn
        /// it on to keep the line clear of the home indicator. The top and
        /// side safe areas are always kept.
        public var respectsBottomSafeArea: Bool
        /// Badge text color as RGBA in `0...1` (same convention as
        /// `PinSettings.borderColor`); `nil` keeps the badge's own white.
        /// The line renders at the given alpha, so a translucent badge is
        /// a colour with an alpha under 1.
        public var textColor: SIMD4<Float>?
        /// Whether the first credit on the line leads: bold at the colour's
        /// alpha, the rest of the line at 76% of it. The first is the
        /// engine's own while `showsEngineCredit` holds, and the tile
        /// source's otherwise. Off, as in the engine's style files, every credit is set the
        /// same way, as one list.
        public var emphasizesLeadingCredit: Bool
        /// The app declares that it shows the data credit itself (its own
        /// overlay, an about screen). Suppresses the hidden-attribution
        /// warning; it does not change what the badge draws.
        public var isProvidedExternally: Bool
        /// Whether the engine's own credit, "Powered by ImmersiveMap",
        /// opens the badge's line (`ImmersiveMapAttribution.engineCredit`).
        /// On in the engine's style files. A courtesy, not a license term: off leaves the
        /// data's credits alone.
        public var showsEngineCredit: Bool
        /// Whether a line wider than the map view scrolls along the edge
        /// to show every credit, a marquee: it runs from its start to its
        /// end and back, resting at each (`scrollPauseSeconds`), at
        /// `scrollSpeed`, with its ends fading out at the badge's edges.
        /// On in the engine's style files, since the credits at the end of a line are ones
        /// the data's licences ask to show. A line that fits never moves.
        /// Off, or with Reduce Motion on in the system's accessibility
        /// settings, a line that does not fit is shrunk a little and then
        /// cut with an ellipsis.
        public var scrollsWhenOverflowing: Bool
        /// How fast an overflowing line scrolls, in points a second. 30 in
        /// the engine's style files, slow enough to read. Zero or less leaves the line
        /// still, as `scrollsWhenOverflowing` off does.
        public var scrollSpeed: Double
        /// How long an overflowing line rests at its start and at its end
        /// before it turns back, in seconds. 2 in the engine's style files.
        public var scrollPauseSeconds: Double
        public var attributionOverride: ImmersiveMapAttribution?

        public init(isVisible: Bool,
                    size: Size,
                    position: Position,
                    margin: Double,
                    respectsBottomSafeArea: Bool,
                    textColor: SIMD4<Float>?,
                    emphasizesLeadingCredit: Bool,
                    isProvidedExternally: Bool,
                    showsEngineCredit: Bool,
                    scrollsWhenOverflowing: Bool,
                    scrollSpeed: Double,
                    scrollPauseSeconds: Double,
                    attributionOverride: ImmersiveMapAttribution?) {
            self.isVisible = isVisible
            self.size = size
            self.position = position
            self.margin = margin
            self.respectsBottomSafeArea = respectsBottomSafeArea
            self.textColor = textColor
            self.emphasizesLeadingCredit = emphasizesLeadingCredit
            self.isProvidedExternally = isProvidedExternally
            self.showsEngineCredit = showsEngineCredit
            self.scrollsWhenOverflowing = scrollsWhenOverflowing
            self.scrollSpeed = scrollSpeed
            self.scrollPauseSeconds = scrollPauseSeconds
            self.attributionOverride = attributionOverride
        }
    }

    public struct PinSettings: Equatable, Sendable {
        public enum Size: Int, Equatable, Sendable {
            case px64 = 64
            case px128 = 128
            case px256 = 256
            case px512 = 512
            case px1024 = 1024
            case px2048 = 2048
        }

        public var size: Size
        public var sizeScale: Float
        public var compressedScale: Float
        public var atlasSizePx: Int
        public var atlasPagesMax: Int
        /// The shape of the frame every pin is drawn in: a built-in one
        /// (`.bubble`, `.circle`, `.roundedRectangle(cornerRadius:tail:)`),
        /// one of the app's own, from a picture of it
        /// (`.mask(_:anchor:pictureArea:)`) or from a path
        /// (`.path(_:anchor:pictureArea:)`), or no frame at all
        /// (`.picture(anchor:)`). The bubble in the engine's style files.
        public var shape: PinShape
        /// The width of the frame's outline, in pixels. Zero draws no
        /// outline.
        public var borderWidthPx: Float
        /// The color of the frame's outline. A pin's own `borderColor`
        /// takes its place for that pin.
        public var borderColor: SIMD4<Float>
        /// The color of the frame under and around the picture. It shows in
        /// the band between the outline and the picture, and through the
        /// transparent parts of a picture. White in the engine's style files.
        public var fillColor: SIMD4<Float>
        /// How far the picture is set in from the frame's edge, as a part of
        /// the pin's size. The picture never reaches into the outline. Zero
        /// lays the picture right up to the outline.
        public var contentInset: Float
        /// The color of the beam, the cone of light that runs from a pin
        /// pushed off its place to the point on the map it belongs to. The
        /// beam is densest at the pin and dissolves toward the point, and
        /// the alpha sets how dense it is at the pin.
        public var beamColor: SIMD4<Float>
        public var collisionPaddingPx: Float
        public var groupingThreshold: Int
        public var maxOffsetPx: Float
        public var collisionIterations: Int
        public var springK: Float
        public var smoothing: Float
        /// Whether pins that would overlap push each other apart. A pin
        /// pushed off its place stays tied to it by a beam, like a pin on
        /// a rubber band, and comes back when there is room. Off, every
        /// pin stands exactly on its coordinate and pins may cover each
        /// other. On in the engine's style files. Turn it off for pins whose exact place
        /// matters more than being seen whole.
        public var spreadsApart: Bool

        public init(size: Size,
                    sizeScale: Float,
                    compressedScale: Float,
                    atlasSizePx: Int,
                    atlasPagesMax: Int,
                    borderWidthPx: Float,
                    borderColor: SIMD4<Float>,
                    beamColor: SIMD4<Float>,
                    collisionPaddingPx: Float,
                    groupingThreshold: Int,
                    maxOffsetPx: Float,
                    collisionIterations: Int,
                    springK: Float,
                    smoothing: Float,
                    spreadsApart: Bool,
                    shape: PinShape,
                    fillColor: SIMD4<Float>,
                    contentInset: Float) {
            self.size = size
            self.sizeScale = sizeScale
            self.compressedScale = compressedScale
            self.atlasSizePx = atlasSizePx
            self.atlasPagesMax = atlasPagesMax
            self.borderWidthPx = borderWidthPx
            self.borderColor = borderColor
            self.beamColor = beamColor
            self.collisionPaddingPx = collisionPaddingPx
            self.groupingThreshold = groupingThreshold
            self.maxOffsetPx = maxOffsetPx
            self.collisionIterations = collisionIterations
            self.springK = springK
            self.smoothing = smoothing
            self.spreadsApart = spreadsApart
            self.shape = shape
            self.fillColor = fillColor
            self.contentInset = contentInset
        }
    }

    /// Where the 3D models of the map's buildings come from: tiles of
    /// models, read by address (`tileURLTemplate`) or out of one archive
    /// (`archiveURL`), tile by tile as the camera moves. With neither named
    /// the map draws no models.
    ///
    /// A tile holds models and not map data: it carries every model whose
    /// origin lies in it, merged into one mesh ready for the GPU (the
    /// format is `ModelTileContents`), so a tile of models is one draw. The
    /// tiles are requested on their own, apart from the map's tiles: the models of the tiles in view
    /// are loaded, each stands in for the building that names it
    /// (`BuildingTilesSettings`) once it is loaded, and the models of the tiles left behind are released when
    /// the memory budget is passed.
    ///
    /// There are model tiles at zooms 12 to 17, lighter in the coarser
    /// ones. The models follow the map's rings, as the
    /// buildings do: ground the map shows in tiles of a zoom shows the
    /// models of the model tiles of that zoom, or of a coarser one far
    /// from the camera (`distanceZoomDrop`), so they get lighter
    /// toward the horizon and end where the rings pass zoom 12. A camera
    /// closer than zoom 17 sees the zoom 17 tiles. No zoom shows another's
    /// tiles: where a zoom has no tile there are no models. While a tile
    /// is on its way, the models that stood on its ground stay.
    public struct ModelArchiveSettings: Equatable, Sendable {
        public static let maximumDepthBias: Float = 0.25

        /// The tiles by address: a URL over HTTP(S) with `{z}`, `{x}` and
        /// `{y}` in it, in the XYZ scheme, asked for at zooms 12 to 17, nil
        /// for none. Read unless `archiveURL` names an archive. HTTP 204 is
        /// a tile with no models. A tile may change under its address, and
        /// its ETag changes with it. A query string is sent as written, so a
        /// key can live there. The hosted tiles in the engine's style files
        /// (`ImmersiveMapTilesService.modelTileURLTemplate`).
        public var tileURLTemplate: String?
        /// The tiles as one PMTiles v3 archive, over HTTP(S) range requests
        /// or from disk for a file URL, in place of tiles by address. A
        /// query string is sent as written, so a key can live there. Nil,
        /// for none, in the engine's style files.
        public var archiveURL: URL?
        /// HTTP header fields added to every request, for a tile by address
        /// or for the archive, for credentials that travel as headers.
        public var requestHeaders: [String: String]
        /// The GPU memory the loaded model tiles may hold. The tiles in view
        /// stay whatever they cost. The ones left behind stay too, for a
        /// quick return, until the total passes this budget, and then the
        /// longest unused go first.
        public var memoryBudgetInBytes: Int
        /// The byte quota of the model tiles kept on disk, where a tile
        /// seen before comes back from without the network.
        public var diskCacheSizeInBytes: Int
        /// How much nearer in depth than it stands a model is drawn, as a
        /// share of its distance from the camera, by the camera zoom
        /// (`ImmersiveMapZoomCurve`): 0.05 draws a model two kilometres
        /// away as if it were a hundred metres closer. Its place on the
        /// screen does not change, only what it covers and is covered by.
        ///
        /// The building a model stands in for is not drawn while the model
        /// is (`BuildingTilesSettings`), so the engine's style files have
        /// zero: a model is drawn where it stands. A share above zero puts
        /// a model over a building that names no model and reaches a little
        /// into it. A building standing well in front of the model still
        /// covers it. The cost of a larger share is a model showing over a
        /// neighbour that stands right before it, a tree in front of a wall
        /// among them. Every stop is kept within 0...`maximumDepthBias`.
        /// Applies live.
        public var depthBias: ImmersiveMapZoomCurve {
            didSet { depthBias = Self.clampedDepthBias(depthBias) }
        }
        /// The camera zoom the models draw from. Below it they are not
        /// drawn and stand in for no building, and reaching it they rise out
        /// of the ground (`ExtrusionSettings.riseSeconds`). There are no
        /// model tiles below zoom 12. The bundled styles use 12, one zoom
        /// above the first blocks. Applies live.
        public var minimumZoom: Double
        /// How many zooms coarser the models' tiles are for each doubling
        /// of their distance from the camera's eye, counted from the
        /// camera's zoom at the point it looks at. 1, as in the engine's
        /// style files, keeps the detail the same size on the screen. More
        /// drops it sooner, where far models shimmer or cost too much,
        /// less keeps it farther, and 0 leaves the zooms of the map's rings.
        /// No tile is finer than the rings', and the coarsest is zoom 12.
        /// Applies live.
        public var distanceZoomDrop: Double

        public init(tileURLTemplate: String?,
                    archiveURL: URL?,
                    requestHeaders: [String: String],
                    memoryBudgetInBytes: Int,
                    diskCacheSizeInBytes: Int,
                    depthBias: ImmersiveMapZoomCurve,
                    minimumZoom: Double,
                    distanceZoomDrop: Double) {
            self.tileURLTemplate = tileURLTemplate
            self.archiveURL = archiveURL
            self.requestHeaders = requestHeaders
            self.memoryBudgetInBytes = memoryBudgetInBytes
            self.diskCacheSizeInBytes = diskCacheSizeInBytes
            self.depthBias = Self.clampedDepthBias(depthBias)
            self.minimumZoom = minimumZoom
            self.distanceZoomDrop = distanceZoomDrop
        }

        /// Whether the map has models at all: tiles by address or an archive.
        package var hasSource: Bool {
            tileURLTemplate != nil || archiveURL != nil
        }

        /// The bias at a camera zoom, within its range.
        public func depthBias(atZoom zoom: Double) -> Float {
            Self.clampedDepthBias(depthBias.value(atZoom: zoom))
        }

        private static func clampedDepthBias(_ value: Float) -> Float {
            value.isFinite ? min(max(value, 0), maximumDepthBias) : 0
        }

        private static func clampedDepthBias(_ curve: ImmersiveMapZoomCurve) -> ImmersiveMapZoomCurve {
            curve.map { clampedDepthBias($0) }
        }

        /// The settings drawing as `other` does: its bias, its zoom and the
        /// fall of its detail with the distance, which a frame reads from the settings. What tells a change of
        /// those alone, applied live, from a change of the source or its
        /// budgets, which makes the models' store again in place
        /// (`RenderPersistentContext.applySettings`).
        func withDrawing(of other: ModelArchiveSettings) -> ModelArchiveSettings {
            var settings = self
            settings.depthBias = other.depthBias
            settings.minimumZoom = other.minimumZoom
            settings.distanceZoomDrop = other.distanceZoomDrop
            return settings
        }
    }

    /// Where the map's buildings come from: tiles of their own, zooms 11 to
    /// 17, which can also carry the models at zooms 12 and up.
    /// From zoom 11 on the buildings of the map's
    /// own tiles are never drawn, so a map with no source here stands no
    /// building there. Under zoom 11 the map's tiles still paint theirs
    /// flat.
    ///
    /// A building may name the model that stands in for it. While that
    /// model is drawn the building is not, and in every other case it is
    /// drawn as any other.
    public struct BuildingTilesSettings: Equatable, Sendable {
        /// The tiles, nil for a map without buildings from zoom 11 on.
        public var source: ImmersiveMapBuildingTileSource?
        /// HTTP header fields added to every request, for credentials that
        /// travel as headers.
        public var requestHeaders: [String: String]
        /// The GPU memory the loaded building tiles may hold. The tiles in
        /// view stay whatever they cost. The ones left behind stay too,
        /// for a quick return, until the total passes this budget, and
        /// then the longest unused go first.
        public var memoryBudgetInBytes: Int
        /// The byte quota of the building tiles kept on disk, where a tile
        /// seen before comes back from without the network.
        public var diskCacheSizeInBytes: Int
        /// How much of the modelled parts of a tile's houses the engine
        /// takes.
        public var partLimits: ModelPartLimits

        public init(source: ImmersiveMapBuildingTileSource?,
                    requestHeaders: [String: String],
                    memoryBudgetInBytes: Int,
                    diskCacheSizeInBytes: Int,
                    partLimits: ModelPartLimits) {
            self.source = source
            self.requestHeaders = requestHeaders
            self.memoryBudgetInBytes = memoryBudgetInBytes
            self.diskCacheSizeInBytes = diskCacheSizeInBytes
            self.partLimits = partLimits
        }

        /// The settings loading as `other` does by the frame: its limits of
        /// a frame, which every frame reads from the settings. What tells a
        /// change of those alone, applied live, from a change of the source,
        /// its budgets or a tile's limits, which makes the buildings' store
        /// again in place (`BuildingTileStore.servesAlike`).
        func withFrameLimits(of other: BuildingTilesSettings) -> BuildingTilesSettings {
            var settings = self
            settings.partLimits.frameTriangles = other.partLimits.frameTriangles
            settings.partLimits.framePlacements = other.partLimits.framePlacements
            settings.partLimits.frameDrawCalls = other.partLimits.frameDrawCalls
            return settings
        }
    }

    /// How much of the modelled parts the engine takes. A building tile may
    /// carry the parts its generated houses repeat (a window's surround, a
    /// rail, a fire escape), each shape once with the places it stands at,
    /// and a house without its parts is drawn by its painted walls.
    ///
    /// The limits of a tile are checked when the tile loads, and a tile
    /// over one of them draws every house of its own painted. The limits of
    /// a frame are counted over the tiles drawn with parts, the nearest in
    /// view first, and the tiles past one of them keep their houses as the
    /// buildings' boxes for that frame. A caster of shadows counts twice,
    /// once more for the shadow pass.
    ///
    /// The hosted tiles keep a tile's triangles and placements under limits
    /// of their maker's own (122,880 triangles at the most), so a tile
    /// limit under those turns published tiles to their painted walls.
    /// Lower the frame's limits for a device that drops frames over a dense
    /// street, and raise them where far houses stay boxes on a device with
    /// room to spare.
    public struct ModelPartLimits: Equatable, Sendable {
        /// The triangles the parts of one tile may draw, every placement of
        /// a shape counted. A change loads the tiles again.
        public var tileTriangles: Int
        /// The placements one tile may hold. A change loads the tiles again.
        public var tilePlacements: Int
        /// The distinct shapes one tile may hold. A change loads the tiles
        /// again.
        public var tileShapes: Int
        /// The bytes the shapes and the placements of one tile may take. A
        /// change loads the tiles again.
        public var tileBytes: Int
        /// The triangles the parts may draw in one frame. Applies live.
        public var frameTriangles: Int
        /// The placements the parts may draw in one frame. Applies live.
        public var framePlacements: Int
        /// The draw calls the parts may take in one frame. Applies live.
        public var frameDrawCalls: Int

        public init(tileTriangles: Int,
                    tilePlacements: Int,
                    tileShapes: Int,
                    tileBytes: Int,
                    frameTriangles: Int,
                    framePlacements: Int,
                    frameDrawCalls: Int) {
            self.tileTriangles = tileTriangles
            self.tilePlacements = tilePlacements
            self.tileShapes = tileShapes
            self.tileBytes = tileBytes
            self.frameTriangles = frameTriangles
            self.framePlacements = framePlacements
            self.frameDrawCalls = frameDrawCalls
        }
    }

    /// The tile grid: the borders of the XYZ tiles drawn over the map, the
    /// buildings and the names included, with each tile's numbers written
    /// inside it, for an app whose user
    /// picks tiles on the map. The grid shows only while an
    /// `ImmersiveMapTileGridController` is attached
    /// (`ImmersiveMapView.tileGrid(_:)`), and these settings say which
    /// tiles it shows, how it looks and what a tap may select.
    public struct TileGridSettings: Equatable, Sendable {
        /// What is written inside a tile.
        public enum LabelFormat: String, CaseIterable, Equatable, Sendable {
            /// `zoom/x/y`, the order of a tile URL.
            case zxy
            /// `x/y/zoom`.
            case xyz
            /// No text, the borders alone.
            case hidden
        }

        /// The gesture that selects and deselects a tile.
        public enum SelectionGesture: String, CaseIterable, Equatable, Sendable {
            /// A tap, a click of the main button on macOS. The tile
            /// answers at once only with the double tap zoom off
            /// (`CameraSettings.isDoubleTapZoomEnabled`): with it on, a
            /// tap waits to learn that it is not a double tap.
            case tap
            /// A double tap, a double click on macOS. While the grid takes
            /// it, the double tap does not zoom the map, whatever
            /// `CameraSettings.isDoubleTapZoomEnabled` says, and a single
            /// tap stays what it is for the pins and the rest of the map.
            case doubleTap
            /// A click of the secondary (right) button on macOS, a long
            /// press on a touch screen. The other gestures keep their
            /// meaning: a tap for the pins, a double tap for the zoom, a
            /// drag of the secondary button for the tilt.
            case secondaryTap
        }

        /// How many tiles the gesture may hold selected.
        public enum SelectionMode: String, CaseIterable, Equatable, Sendable {
            /// Any number: the gesture adds a tile to the selection, or
            /// takes a selected one out of it.
            case multiple
            /// One: the gesture on another tile moves the selection to it,
            /// and on the selected tile takes the selection away.
            /// `selectionLimit` has nothing to limit.
            case single
        }

        /// The zooms whose tiles the grid shows. The grid shows the tiles
        /// of the camera's zoom, clamped into this range: `12...15` follows
        /// the camera between those zooms and stays at 12 above and at 15
        /// below, and `15...15` shows the zoom 15 tiles alone, whatever the
        /// camera's zoom. Every zoom in the engine's style files.
        public var zoomRange: ClosedRange<Int>
        /// The grid hides while a tile is narrower on screen than this, in
        /// points, so a deep zoom seen from far above is not a mesh of
        /// lines. Under a tilted camera the far tiles fade by the same
        /// width. Lower it to see the grid from farther, at the price of
        /// more tiles drawn.
        public var minimumTileScreenPoints: Float
        /// The texts hide while a tile is narrower on screen than this, in
        /// points: below it the numbers are too small to read.
        public var labelMinimumTileScreenPoints: Float
        /// The most tiles the grid draws in a frame, those nearest to
        /// where the camera looks first. It bounds the work of a frame
        /// under a camera tilted to the horizon.
        public var maximumDrawnTiles: Int
        /// The color of the borders.
        public var lineColor: SIMD4<Float>
        /// The width of a border, in points, the same at every zoom.
        public var lineWidthPoints: Float
        /// The color of the text.
        public var labelColor: SIMD4<Float>
        /// The color of the outline round the text, which keeps it
        /// readable over any ground.
        public var labelHaloColor: SIMD4<Float>
        /// The width of the outline round the text, in points, 0 for none.
        public var labelHaloWidthPoints: Float
        /// The color laid over a selected tile.
        public var selectedFillColor: SIMD4<Float>
        /// What is written inside a tile. A
        /// `ImmersiveMapTileGridController.labelProvider` takes its place.
        public var labelFormat: LabelFormat
        /// The widest the text may be, as a share of the tile's width. The
        /// text is sized to the tile, so it grows and shrinks with it.
        public var labelMaximumWidthShare: Float
        /// The tallest the text may be, as a share of the tile's height.
        public var labelMaximumHeightShare: Float
        /// Whether the user can select and deselect tiles on the map, by
        /// `selectionGesture`. Turn it off to show the grid and a
        /// selection made from code without letting the user change it.
        public var isTapSelectionEnabled: Bool
        /// The gesture that selects and deselects a tile, a tap in
        /// the engine's style files. Change it when the tap or the double tap is wanted
        /// for something else, or to keep a stray tap from changing the
        /// selection.
        public var selectionGesture: SelectionGesture
        /// Whether the gesture may hold many tiles selected or one,
        /// many in the engine's style files. A selection made from code is not held to it.
        public var selectionMode: SelectionMode
        /// The most tiles taps may select, nil for no limit. A tap past
        /// the limit selects nothing and is reported through
        /// `ImmersiveMapTileGridController.onTapRejected`. A selection made
        /// from code is not checked against it.
        public var selectionLimit: Int?
        /// The area a tap may select tiles in, nil for the whole map: a
        /// tile is selectable when it shares an area with the box. A
        /// selection made from code is not checked against it.
        public var selectableBounds: ImmersiveMapGeoBounds?

        public init(zoomRange: ClosedRange<Int>,
                    minimumTileScreenPoints: Float,
                    labelMinimumTileScreenPoints: Float,
                    maximumDrawnTiles: Int,
                    lineColor: SIMD4<Float>,
                    lineWidthPoints: Float,
                    labelColor: SIMD4<Float>,
                    labelHaloColor: SIMD4<Float>,
                    labelHaloWidthPoints: Float,
                    selectedFillColor: SIMD4<Float>,
                    labelFormat: LabelFormat,
                    labelMaximumWidthShare: Float,
                    labelMaximumHeightShare: Float,
                    isTapSelectionEnabled: Bool,
                    selectionGesture: SelectionGesture,
                    selectionMode: SelectionMode,
                    selectionLimit: Int?,
                    selectableBounds: ImmersiveMapGeoBounds?) {
            self.zoomRange = Self.clamped(zoomRange)
            self.minimumTileScreenPoints = minimumTileScreenPoints
            self.labelMinimumTileScreenPoints = labelMinimumTileScreenPoints
            self.maximumDrawnTiles = maximumDrawnTiles
            self.lineColor = lineColor
            self.lineWidthPoints = lineWidthPoints
            self.labelColor = labelColor
            self.labelHaloColor = labelHaloColor
            self.labelHaloWidthPoints = labelHaloWidthPoints
            self.selectedFillColor = selectedFillColor
            self.labelFormat = labelFormat
            self.labelMaximumWidthShare = labelMaximumWidthShare
            self.labelMaximumHeightShare = labelMaximumHeightShare
            self.isTapSelectionEnabled = isTapSelectionEnabled
            self.selectionGesture = selectionGesture
            self.selectionMode = selectionMode
            self.selectionLimit = selectionLimit
            self.selectableBounds = selectableBounds
        }

        /// A range within the zooms a tile is named at.
        static func clamped(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
            let lower = min(max(range.lowerBound, 0), ImmersiveMapTileID.maximumZoom)
            let upper = min(max(range.upperBound, lower), ImmersiveMapTileID.maximumZoom)
            return lower ... upper
        }
    }

    /// The roads drawn as meshes, with their markings, out of road tiles
    /// (the core's `road-tile`): bridges, flyovers and the streets under
    /// them, apart from the map's own tiles, by address or out of a PMTiles
    /// file of their own, which takes the place of the addresses. The style
    /// file carries these settings for every engine.
    ///
    /// The tiles are of zooms 13 to 16 and draw on the flat map, under the
    /// light and the shadows the buildings draw under. While a road tile of
    /// zooms 14 to 16 is drawn the map draws none of its own flat roads
    /// inside its square, and a tile not loaded yet, or missing, leaves
    /// them drawn. A tile of zoom 13 holds the bridges alone, and the flat
    /// roads draw under it. A map with
    /// no source here, as the engine's style files are, draws its own roads
    /// everywhere.
    public struct RoadArchiveSettings: Equatable, Sendable {
        /// The colour of each material of a road tile, RGB in `0...1`.
        public struct Materials: Equatable, Sendable {
            public var asphalt: SIMD3<Float>
            public var concreteDeck: SIMD3<Float>
            public var boards: SIMD3<Float>
            public var cycleLane: SIMD3<Float>
            public var body: SIMD3<Float>
            public var rail: SIMD3<Float>
            public var pier: SIMD3<Float>
            public var steel: SIMD3<Float>
            public var stone: SIMD3<Float>
            public var cable: SIMD3<Float>
            public var tunnel: SIMD3<Float>

            public init(asphalt: SIMD3<Float>,
                        concreteDeck: SIMD3<Float>,
                        boards: SIMD3<Float>,
                        cycleLane: SIMD3<Float>,
                        body: SIMD3<Float>,
                        rail: SIMD3<Float>,
                        pier: SIMD3<Float>,
                        steel: SIMD3<Float>,
                        stone: SIMD3<Float>,
                        cable: SIMD3<Float>,
                        tunnel: SIMD3<Float>) {
                self.asphalt = asphalt
                self.concreteDeck = concreteDeck
                self.boards = boards
                self.cycleLane = cycleLane
                self.body = body
                self.rail = rail
                self.pier = pier
                self.steel = steel
                self.stone = stone
                self.cable = cable
                self.tunnel = tunnel
            }
        }

        /// The colour of each paint of the markings, RGB in `0...1`.
        public struct Paints: Equatable, Sendable {
            public var white: SIMD3<Float>
            public var yellow: SIMD3<Float>

            public init(white: SIMD3<Float>, yellow: SIMD3<Float>) {
                self.white = white
                self.yellow = yellow
            }
        }

        /// The archive the road tiles are read out of, nil for none.
        public var archiveURL: URL?
        /// The tiles by address, with `{z}`, `{x}` and `{y}` in it, nil for
        /// none. An archive takes its place.
        public var tileURLTemplate: String?
        /// The headers every request for a road tile carries.
        public var requestHeaders: [String: String]
        /// The most bytes of road tiles held on the GPU.
        public var memoryBudgetInBytes: Int
        /// The most bytes of road tiles kept on disk.
        public var diskCacheSizeInBytes: Int
        /// Whether the road tiles draw. Off, the map draws its own roads.
        public var isEnabled: Bool
        /// The camera zoom the road tiles draw from.
        public var minimumZoom: Double
        /// How many zooms coarser the tiles far from the eye are.
        public var distanceZoomDrop: Double
        public var materials: Materials
        public var paints: Paints

        public init(archiveURL: URL?,
                    tileURLTemplate: String?,
                    requestHeaders: [String: String],
                    memoryBudgetInBytes: Int,
                    diskCacheSizeInBytes: Int,
                    isEnabled: Bool,
                    minimumZoom: Double,
                    distanceZoomDrop: Double,
                    materials: Materials,
                    paints: Paints) {
            self.archiveURL = archiveURL
            self.tileURLTemplate = tileURLTemplate
            self.requestHeaders = requestHeaders
            self.memoryBudgetInBytes = memoryBudgetInBytes
            self.diskCacheSizeInBytes = diskCacheSizeInBytes
            self.isEnabled = isEnabled
            self.minimumZoom = minimumZoom
            self.distanceZoomDrop = distanceZoomDrop
            self.materials = materials
            self.paints = paints
        }

        /// The settings drawing as `other` does: its zoom, the fall of its
        /// detail with the distance and its colours, which a frame reads
        /// from the settings. What tells a change of those alone, applied
        /// live, from a change of the source, its budgets or whether the
        /// roads draw at all, which makes the roads' store again in place
        /// (`RenderPersistentContext.applySettings`).
        func withDrawing(of other: RoadArchiveSettings) -> RoadArchiveSettings {
            var settings = self
            settings.minimumZoom = other.minimumZoom
            settings.distanceZoomDrop = other.distanceZoomDrop
            settings.materials = other.materials
            settings.paints = other.paints
            return settings
        }
    }

    public var renderLoop: RenderLoopSettings
    public var camera: CameraSettings
    public var presentation: PresentationSettings
    public var mapStyle: AnyImmersiveMapMapStyle
    public var tiles: TileSettings
    public var labels: LabelSettings
    public var scene: SceneSettings
    public var pins: PinSettings
    public var attribution: AttributionSettings
    public var postProcessing: PostProcessingSettings
    public var viewReuse: ViewReuseSettings
    public var debug: DebugSettings
    /// The controls drawn over the map, see `ControlsSettings`.
    public var controls: ControlsSettings
    /// The tiles the map's building models come from, and how the models
    /// load and draw. The hosted tiles in the engine's style files
    /// (`ModelArchiveSettings.tileURLTemplate`). With no source named the
    /// map draws no models. See `ModelArchiveSettings`.
    public var modelArchive: ModelArchiveSettings
    /// The grid of tiles an app's user picks tiles on, shown while an
    /// `ImmersiveMapTileGridController` is attached. See
    /// `TileGridSettings`.
    public var tileGrid: TileGridSettings
    /// The tiles the map's buildings come from at zoom 11 and deeper, and
    /// how they load. See `BuildingTilesSettings`.
    public var buildingTiles: BuildingTilesSettings
    /// The tiles the roads drawn as meshes come from, and their colours.
    /// See `RoadArchiveSettings`.
    public var roadArchive: RoadArchiveSettings

    public init(renderLoop: RenderLoopSettings,
                camera: CameraSettings,
                presentation: PresentationSettings,
                mapStyle: AnyImmersiveMapMapStyle,
                tiles: TileSettings,
                labels: LabelSettings,
                scene: SceneSettings,
                pins: PinSettings,
                attribution: AttributionSettings,
                postProcessing: PostProcessingSettings,
                viewReuse: ViewReuseSettings,
                debug: DebugSettings,
                controls: ControlsSettings,
                modelArchive: ModelArchiveSettings,
                tileGrid: TileGridSettings,
                buildingTiles: BuildingTilesSettings,
                roadArchive: RoadArchiveSettings) {
        self.roadArchive = roadArchive
        self.renderLoop = renderLoop
        self.camera = camera
        self.presentation = presentation
        self.mapStyle = mapStyle
        self.tiles = tiles
        self.labels = labels
        self.scene = scene
        self.pins = pins
        self.attribution = attribution
        self.postProcessing = postProcessing
        self.viewReuse = viewReuse
        self.debug = debug
        self.controls = controls
        self.modelArchive = modelArchive
        self.tileGrid = tileGrid
        self.buildingTiles = buildingTiles
    }
}

public extension ImmersiveMapSettings {
    func renderLoopSettings(_ renderLoop: RenderLoopSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.renderLoop = renderLoop
        return settings
    }

    func cameraSettings(_ camera: CameraSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.camera = camera
        return settings
    }

    /// The zooms the camera may take. An omitted bound is left as
    /// configured. See `ImmersiveMapView.zoomRange(minimum:maximum:)`.
    func zoomRange(minimum: Double? = nil, maximum: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let minimum { settings.camera.minimumZoom = minimum }
        if let maximum { settings.camera.maximumZoom = maximum }
        return settings
    }

    /// The pitches the camera may take. An omitted bound is left as
    /// configured. See `ImmersiveMapView.pitchRange(minimum:maximum:)`.
    func pitchRange(minimum: Float? = nil, maximum: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let minimum { settings.camera.minimumPitch = minimum }
        if let maximum { settings.camera.maximumPitch = maximum }
        return settings
    }

    /// See `ImmersiveMapView.bearingLimit(_:)`.
    func bearingLimit(_ maximumAbsoluteBearing: Float?) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.maximumAbsoluteBearing = maximumAbsoluteBearing
        return settings
    }

    /// See `ImmersiveMapView.globeBearingLimit(minimum:unlockZoom:)`.
    func globeBearingLimit(minimum: Float, unlockZoom: Double) -> ImmersiveMapSettings {
        globeBearingLimit(CameraSettings.GlobeBearingLimit(minimumAbsoluteBearing: minimum, unlockZoom: unlockZoom))
    }

    func globeBearingLimit(_ limit: CameraSettings.GlobeBearingLimit?) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.globeBearingLimit = limit
        return settings
    }

    /// See `ImmersiveMapView.globeUprightPull(zoomRange:halfLife:)`.
    func globeUprightPull(zoomRange: ClosedRange<Double>? = nil,
                          halfLife: Double? = nil) -> ImmersiveMapSettings {
        guard let zoomRange = zoomRange ?? camera.globeUprightPull?.zoomRange,
              let halfLife = halfLife ?? camera.globeUprightPull?.halfLife else {
            return self
        }
        return globeUprightPull(CameraSettings.GlobeUprightPull(zoomRange: zoomRange, halfLife: halfLife))
    }

    func globeUprightPull(_ pull: CameraSettings.GlobeUprightPull?) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.globeUprightPull = pull
        return settings
    }

    /// See `ImmersiveMapView.cameraBounds(southWest:northEast:pullZoomRange:pullCurve:edgeBehavior:)`.
    func cameraBounds(southWest: GeoCoordinate,
                      northEast: GeoCoordinate,
                      pullZoomRange: ClosedRange<Double>,
                      pullCurve: CameraSettings.Bounds.PullCurve,
                      edgeBehavior: CameraSettings.Bounds.EdgeBehavior) -> ImmersiveMapSettings {
        cameraBounds(CameraSettings.Bounds(southWest: southWest,
                                           northEast: northEast,
                                           pullZoomRange: pullZoomRange,
                                           pullCurve: pullCurve,
                                           edgeBehavior: edgeBehavior))
    }

    func cameraBounds(_ bounds: CameraSettings.Bounds?) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.bounds = bounds
        return settings
    }

    /// See `ImmersiveMapView.cameraPadding(_:)`.
    func cameraPadding(_ padding: ImmersiveMapCameraPadding) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.padding = padding
        return settings
    }

    /// See `ImmersiveMapView.tiltGestureSensitivity(_:)`.
    func tiltGestureSensitivity(_ sensitivity: Float) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.tiltGestureSensitivity = sensitivity
        return settings
    }

    /// See `ImmersiveMapView.rotationGestureSensitivity(_:)`.
    func rotationGestureSensitivity(_ sensitivity: Float) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.rotationGestureSensitivity = sensitivity
        return settings
    }

    /// See `ImmersiveMapView.doubleTapZoom(isEnabled:)`.
    func doubleTapZoom(isEnabled: Bool) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.isDoubleTapZoomEnabled = isEnabled
        return settings
    }

    /// See `ImmersiveMapView.tapMovementTolerance(points:)`.
    func tapMovementTolerance(points: Float) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.tapMovementTolerancePoints = max(points, 0)
        return settings
    }

    /// See `ImmersiveMapView.cameraControlZones(pitch:zoom:)`.
    func cameraControlZones(pitch: Bool = true, zoom: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.controlZones = CameraSettings.ControlZoneSettings(isPitchZoneEnabled: pitch,
                                                                          isZoomZoneEnabled: zoom)
        return settings
    }

    /// The animated zoom's half-life (`CameraSettings.animatedZoomHalfLife`).
    func animatedZoom(halfLife: Double) -> ImmersiveMapSettings {
        var settings = self
        settings.camera.animatedZoomHalfLife = halfLife
        return settings
    }

    func presentationSettings(_ presentation: PresentationSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.presentation = presentation
        return settings
    }

    /// The globe at low zoom on or off; off keeps the map a plane at every
    /// zoom. The handover's bounds are left as configured when omitted.
    func globe(isEnabled: Bool = true,
               airHandoverStart: Float? = nil,
               airHandoverEnd: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.presentation.isGlobeEnabled = isEnabled
        if let airHandoverStart {
            settings.presentation.airHandoverStart = airHandoverStart
        }
        if let airHandoverEnd {
            settings.presentation.airHandoverEnd = airHandoverEnd
        }
        return settings
    }

    func viewReuseSettings(_ viewReuse: ViewReuseSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.viewReuse = viewReuse
        return settings
    }

    /// See `ImmersiveMapView.viewReuse(_:)`.
    func viewReuse(_ isEnabled: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.viewReuse.isEnabled = isEnabled
        return settings
    }

    /// Points the tile loader at a PMTiles archive such as
    /// `https://tiles.example.com/planet.pmtiles`. `headers` are added to
    /// every archive request. The source is just bytes: how they are parsed
    /// and drawn is configured separately through `mapStyle(_:)`, and the
    /// zoom coverage through `tileMaximumZoomLevel(_:)` when the archive is
    /// built to another depth than the style file states.
    func tileArchive(_ archiveURL: URL,
                     headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.network.tileSource = .archive(archiveURL)
        settings.tiles.network.tileRequestHeaders = headers
        return settings
    }

    /// Points the tile loader at tiles by address, such as
    /// `https://tiles.example.com/{z}/{x}/{y}.mvt`, down to `maximumZoom`.
    /// See `ImmersiveMapView.tileURLTemplate(_:maximumZoom:headers:)`.
    func tileURLTemplate(_ template: String,
                         maximumZoom: Int,
                         headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.network.tileSource = .tileURLTemplate(template, maximumZoom: maximumZoom)
        settings.tiles.network.tileRequestHeaders = headers
        return settings
    }

    func mapStyle<S: ImmersiveMapMapStyle>(_ mapStyle: S) -> ImmersiveMapSettings {
        self.mapStyle(AnyImmersiveMapMapStyle(mapStyle))
    }

    /// The built-in style in a theme of the app's own. A concrete
    /// overload, so the built-in style is passed without a type erasure.
    func mapStyle(_ mapStyle: ProtomapsBasemapMapStyle) -> ImmersiveMapSettings {
        self.mapStyle(AnyImmersiveMapMapStyle(mapStyle))
    }

    /// The same settings with the changes the closure makes to the theme
    /// of the built-in style (`ProtomapsBasemapTheme`), which a style file
    /// holds. Settings that draw another style are returned as they are.
    func mapTheme(_ change: (inout ProtomapsBasemapTheme) -> Void) -> ImmersiveMapSettings {
        guard let theme = mapStyle.basemapTheme else { return self }
        return mapStyle(ProtomapsBasemapMapStyle(theme: theme.apply(change)))
    }

    func mapStyle(_ mapStyle: AnyImmersiveMapMapStyle) -> ImmersiveMapSettings {
        var settings = self
        settings.mapStyle = mapStyle
        return settings
    }

    /// Points the map at an archive of model tiles, in place of tiles by
    /// address, nil for no models at all, keeping how the models load and
    /// draw as set. See `ModelArchiveSettings`.
    func modelArchive(_ archiveURL: URL?,
                      headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.modelArchive.tileURLTemplate = nil
        settings.modelArchive.archiveURL = archiveURL
        settings.modelArchive.requestHeaders = headers
        return settings
    }

    /// Points the map at model tiles by address, such as
    /// `https://tiles.example.com/models/{z}/{x}/{y}.tile`, in place of an
    /// archive, keeping how the models load and draw as set. See
    /// `ImmersiveMapView.modelTileURLTemplate(_:headers:)`.
    func modelTileURLTemplate(_ template: String,
                              headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.modelArchive.tileURLTemplate = template
        settings.modelArchive.archiveURL = nil
        settings.modelArchive.requestHeaders = headers
        return settings
    }

    /// Where the models come from and how they load and draw, in full.
    func modelArchiveSettings(_ modelArchive: ModelArchiveSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.modelArchive = modelArchive
        return settings
    }

    /// How the models load and draw, a nil leaving a value as configured.
    /// The fall of the detail with the distance is held to 0...8.
    func modelArchiveSettings(memoryBudgetInBytes: Int? = nil,
                              diskCacheSizeInBytes: Int? = nil,
                              depthBias: ImmersiveMapZoomCurve? = nil,
                              minimumZoom: Double? = nil,
                              distanceZoomDrop: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let memoryBudgetInBytes {
            settings.modelArchive.memoryBudgetInBytes = memoryBudgetInBytes
        }
        if let diskCacheSizeInBytes {
            settings.modelArchive.diskCacheSizeInBytes = diskCacheSizeInBytes
        }
        if let depthBias {
            settings.modelArchive.depthBias = depthBias
        }
        if let minimumZoom {
            settings.modelArchive.minimumZoom = minimumZoom
        }
        if let distanceZoomDrop {
            settings.modelArchive.distanceZoomDrop = min(max(distanceZoomDrop, 0), 8)
        }
        return settings
    }

    /// Points the map at an archive of road tiles, in place of tiles by
    /// address, nil for no road tiles at all, keeping how the roads load
    /// and draw as set. See `RoadArchiveSettings`.
    func roadArchive(_ archiveURL: URL?,
                     headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.roadArchive.tileURLTemplate = nil
        settings.roadArchive.archiveURL = archiveURL
        settings.roadArchive.requestHeaders = headers
        return settings
    }

    /// Points the map at road tiles by address, such as
    /// `https://tiles.example.com/roads/{z}/{x}/{y}.imrd`, in place of an
    /// archive, keeping how the roads load and draw as set.
    func roadTileURLTemplate(_ template: String,
                             headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.roadArchive.tileURLTemplate = template
        settings.roadArchive.archiveURL = nil
        settings.roadArchive.requestHeaders = headers
        return settings
    }

    /// Where the road tiles come from and how they load and draw, in full.
    func roadArchiveSettings(_ roadArchive: RoadArchiveSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.roadArchive = roadArchive
        return settings
    }

    /// How the road tiles load and draw, a nil leaving a value as
    /// configured. The fall of the detail with the distance is held to
    /// 0...8.
    func roadArchiveSettings(isEnabled: Bool? = nil,
                             minimumZoom: Double? = nil,
                             distanceZoomDrop: Double? = nil,
                             memoryBudgetInBytes: Int? = nil,
                             diskCacheSizeInBytes: Int? = nil,
                             materials: RoadArchiveSettings.Materials? = nil,
                             paints: RoadArchiveSettings.Paints? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let isEnabled {
            settings.roadArchive.isEnabled = isEnabled
        }
        if let minimumZoom {
            settings.roadArchive.minimumZoom = minimumZoom
        }
        if let distanceZoomDrop {
            settings.roadArchive.distanceZoomDrop = min(max(distanceZoomDrop, 0), 8)
        }
        if let memoryBudgetInBytes {
            settings.roadArchive.memoryBudgetInBytes = memoryBudgetInBytes
        }
        if let diskCacheSizeInBytes {
            settings.roadArchive.diskCacheSizeInBytes = diskCacheSizeInBytes
        }
        if let materials {
            settings.roadArchive.materials = materials
        }
        if let paints {
            settings.roadArchive.paints = paints
        }
        return settings
    }

    /// Points the map at the tiles its buildings come from, nil for no
    /// buildings from zoom 11 on, keeping how they load as set. See
    /// `BuildingTilesSettings`.
    func buildingTiles(_ source: ImmersiveMapBuildingTileSource?,
                       headers: [String: String] = [:]) -> ImmersiveMapSettings {
        var settings = self
        settings.buildingTiles.source = source
        settings.buildingTiles.requestHeaders = headers
        return settings
    }

    /// The building tiles in full.
    func buildingTilesSettings(_ buildingTiles: BuildingTilesSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.buildingTiles = buildingTiles
        return settings
    }

    /// How the building tiles load, a nil leaving a value as configured.
    func buildingTilesSettings(memoryBudgetInBytes: Int? = nil,
                               diskCacheSizeInBytes: Int? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let memoryBudgetInBytes {
            settings.buildingTiles.memoryBudgetInBytes = memoryBudgetInBytes
        }
        if let diskCacheSizeInBytes {
            settings.buildingTiles.diskCacheSizeInBytes = diskCacheSizeInBytes
        }
        return settings
    }

    /// How much of the modelled parts of the houses the engine takes
    /// (`ModelPartLimits`), a nil leaving a value as configured and a
    /// negative one taken as zero.
    func modelPartLimits(tileTriangles: Int? = nil,
                         tilePlacements: Int? = nil,
                         tileShapes: Int? = nil,
                         tileBytes: Int? = nil,
                         frameTriangles: Int? = nil,
                         framePlacements: Int? = nil,
                         frameDrawCalls: Int? = nil) -> ImmersiveMapSettings {
        var settings = self
        func set(_ path: WritableKeyPath<ModelPartLimits, Int>, _ value: Int?) {
            if let value {
                settings.buildingTiles.partLimits[keyPath: path] = max(value, 0)
            }
        }
        set(\.tileTriangles, tileTriangles)
        set(\.tilePlacements, tilePlacements)
        set(\.tileShapes, tileShapes)
        set(\.tileBytes, tileBytes)
        set(\.frameTriangles, frameTriangles)
        set(\.framePlacements, framePlacements)
        set(\.frameDrawCalls, frameDrawCalls)
        return settings
    }

    func tileSettings(_ tiles: TileSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles = tiles
        return settings
    }

    /// The flattened ground's zoom and grid
    /// (`TileSettings.GroundFlatteningSettings`), a nil leaving a value as
    /// configured.
    func groundFlattening(fromTileZoom: Int? = nil, grid: Int? = nil, gridByTileZoom: [Int: Int]? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let fromTileZoom {
            settings.tiles.groundFlattening.fromTileZoom = fromTileZoom
        }
        if let grid {
            settings.tiles.groundFlattening.grid = grid
        }
        if let gridByTileZoom {
            settings.tiles.groundFlattening.gridByTileZoom = gridByTileZoom
        }
        return settings
    }

    /// The flattened ground raised by a heightmap
    /// (`TileSettings.GroundReliefSettings`), a nil leaving a value as
    /// configured.
    func groundRelief(isEnabled: Bool? = nil,
                      exaggeration: Float? = nil,
                      appearZoom: Double? = nil,
                      collapseZoom: Double? = nil,
                      collapsesWhereTerrainIsMissing: Bool? = nil,
                      transitionSeconds: TimeInterval? = nil,
                      cameraTerrainZoom: Int? = nil,
                      displacementMaximumZoom: Int? = nil,
                      maximumConcurrentLoads: Int? = nil,
                      releasedCacheBytes: Int? = nil,
                      cameraClearanceMetres: Float? = nil,
                      castsShadows: Bool? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let collapsesWhereTerrainIsMissing {
            settings.tiles.groundRelief.collapsesWhereTerrainIsMissing = collapsesWhereTerrainIsMissing
        }
        if let castsShadows {
            settings.tiles.groundRelief.castsShadows = castsShadows
        }
        if let releasedCacheBytes {
            settings.tiles.groundRelief.releasedCacheBytes = max(0, releasedCacheBytes)
        }
        if let maximumConcurrentLoads {
            settings.tiles.groundRelief.maximumConcurrentLoads = max(1, maximumConcurrentLoads)
        }
        if let cameraTerrainZoom {
            settings.tiles.groundRelief.cameraTerrainZoom = max(0, cameraTerrainZoom)
        }
        if let displacementMaximumZoom {
            settings.tiles.groundRelief.displacementMaximumZoom = max(0, displacementMaximumZoom)
        }
        if let appearZoom {
            settings.tiles.groundRelief.appearZoom = appearZoom
        }
        if let collapseZoom {
            settings.tiles.groundRelief.collapseZoom = collapseZoom
        }
        if let transitionSeconds {
            settings.tiles.groundRelief.transitionSeconds = max(transitionSeconds, 0)
        }
        if let isEnabled {
            settings.tiles.groundRelief.isEnabled = isEnabled
        }
        if let exaggeration {
            settings.tiles.groundRelief.exaggeration = exaggeration
        }
        if let cameraClearanceMetres {
            settings.tiles.groundRelief.cameraClearanceMetres = cameraClearanceMetres
        }
        return settings
    }

    /// The terrain the relief reads its heights from.
    func terrain(_ source: ImmersiveMapTerrainSource) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.groundRelief.source = source
        return settings
    }

    /// How the country around the camera is read as mountains or a plain
    /// (`TileSettings.TerrainSurroundingsSettings`), a nil leaving a value
    /// as configured.
    func terrainSurroundings(sampleRadiusMetres: Float? = nil,
                             plainBelowMetres: Float? = nil,
                             mountainsAboveMetres: Float? = nil,
                             smoothingHalfLife: TimeInterval? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let sampleRadiusMetres {
            settings.tiles.groundRelief.surroundings.sampleRadiusMetres = max(sampleRadiusMetres, 1)
        }
        if let plainBelowMetres {
            settings.tiles.groundRelief.surroundings.plainBelowMetres = max(plainBelowMetres, 0)
        }
        if let mountainsAboveMetres {
            settings.tiles.groundRelief.surroundings.mountainsAboveMetres = max(mountainsAboveMetres, 0)
        }
        if let smoothingHalfLife {
            settings.tiles.groundRelief.surroundings.smoothingHalfLife = max(smoothingHalfLife, 0)
        }
        return settings
    }

    /// The tiles drawn from a texture (`TileSettings.RasterizationSettings`),
    /// a nil leaving a value as configured.
    func tileRasterization(maximumAnisotropy: Int? = nil,
                           mipLevelBias: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let maximumAnisotropy {
            settings.tiles.rasterization.maximumAnisotropy = maximumAnisotropy
        }
        if let mipLevelBias {
            settings.tiles.rasterization.mipLevelBias = mipLevelBias
        }
        return settings
    }

    /// The flattened ground on or off. Off, every tile keeps its layers.
    /// On, the zoom it starts from is the configured one.
    func groundFlattening(isEnabled: Bool) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.groundFlattening.isEnabled = isEnabled
        return settings
    }

    /// The overview of the globe laid into the tiles of zooms 0 to 7, or
    /// not, and the camera zoom its credit stays on the attribution line
    /// up to, and the archive it is read from
    /// (`TileSettings.OverviewSettings`). Nil leaves a field unchanged.
    func overviewTiles(isEnabled: Bool? = nil,
                       creditMaximumZoom: Double? = nil,
                       source: ImmersiveMapOverviewSource? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let source {
            settings.tiles.overview.source = source
        }
        if let isEnabled {
            settings.tiles.overview.isEnabled = isEnabled
        }
        if let creditMaximumZoom {
            settings.tiles.overview.creditMaximumZoom = creditMaximumZoom
        }
        return settings
    }

    /// The deepest tile zoom level requested from the source. Past it the
    /// camera keeps zooming and the renderer scales the deepest tiles up.
    /// How many tiles are parsed at once
    /// (`TileSettings.ParsingSettings.maximumConcurrentParses`). An omitted
    /// value is left as configured.
    func tileParsing(maximumConcurrentParses: Int? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let maximumConcurrentParses {
            settings.tiles.parsing.maximumConcurrentParses = max(1, maximumConcurrentParses)
        }
        return settings
    }

    /// The flat map's texture bands' margin past the visible ground
    /// (`TileSettings.CoverageSettings.rasterBandMarginShare`).
    func tileCoverage(rasterBandMarginShare: Float) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.coverage.rasterBandMarginShare = max(rasterBandMarginShare, 0)
        return settings
    }

    func tileMaximumZoomLevel(_ maximumZoomLevel: Int?) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.coverage.maximumZoomLevel = maximumZoomLevel
        return settings
    }

    /// The settings with the tile source's depth, an archive's as last read
    /// from its header (`TileArchiveDepths`), which
    /// `TileSettings.CoverageSettings.resolvedMaximumZoomLevel` plans by. Every path that builds a map
    /// from settings passes them through here.
    internal func resolvingArchiveDepth(_ depths: TileArchiveDepths = .shared) -> ImmersiveMapSettings {
        var settings = self
        switch tiles.network.tileSource {
        case .archive:
            let revision = PreparedTileCacheIdentity.tileSourceRevision(for: tiles.network)
            settings.tiles.coverage.archiveMaximumZoomLevel = depths.maximumZoom(sourceRevision: revision)
        case .tileURLTemplate(_, let maximumZoom):
            settings.tiles.coverage.archiveMaximumZoomLevel = maximumZoom
        }
        return settings
    }

    /// The size of the prepared tile cache on disk: parsed and tessellated
    /// tiles, which is where every tile the camera has already looked at
    /// comes back from. See `ImmersiveMapView.preparedTileDiskCacheSize(_:)`.
    func preparedTileDiskCacheSize(_ size: ImmersiveMapByteCount) -> ImmersiveMapSettings {
        var settings = self
        settings.tiles.cache.preparedDiskCacheSizeInBytes = size.bytes
        return settings
    }

    /// Adjusts only the provided cache fields; nil leaves a field unchanged.
    func tileSettings(clearDiskCachesOnLaunch: Bool? = nil,
                      preparedTileCacheEnabled: Bool? = nil,
                      preparedDiskCompressionEnabled: Bool? = nil,
                      preparedDiskTimeToLive: TimeInterval? = nil,
                      preparedDiskCacheSizeInBytes: Int? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let clearDiskCachesOnLaunch {
            settings.tiles.cache.clearDiskCachesOnLaunch = clearDiskCachesOnLaunch
        }
        if let preparedTileCacheEnabled {
            settings.tiles.cache.preparedTileCacheEnabled = preparedTileCacheEnabled
        }
        if let preparedDiskCompressionEnabled {
            settings.tiles.cache.preparedDiskCompressionEnabled = preparedDiskCompressionEnabled
        }
        if let preparedDiskTimeToLive {
            settings.tiles.cache.preparedDiskTimeToLive = preparedDiskTimeToLive
        }
        if let preparedDiskCacheSizeInBytes {
            settings.tiles.cache.preparedDiskCacheSizeInBytes = preparedDiskCacheSizeInBytes
        }
        return settings
    }

    func labelSettings(_ labels: LabelSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.labels = labels
        return settings
    }

    /// Adjusts only the provided label fields; nil leaves a field unchanged.
    func labelSettings(language: LabelLanguage? = nil,
                       fallbackPolicy: LabelFallbackPolicy? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let language {
            settings.labels.language = language
        }
        if let fallbackPolicy {
            settings.labels.fallbackPolicy = fallbackPolicy
        }
        return settings
    }

    /// See `ImmersiveMapView.labels(isEnabled:isPrepared:glyphs:)`.
    func labels(isEnabled: Bool? = nil,
                isPrepared: Bool? = nil,
                glyphs: ImmersiveMapTextGlyphs? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let isEnabled {
            settings.labels.isEnabled = isEnabled
        }
        if let isPrepared {
            settings.labels.isPrepared = isPrepared
        }
        if let glyphs {
            settings.labels.glyphs = glyphs
        }
        return settings
    }

    func sceneSettings(_ scene: SceneSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene = scene
        return settings
    }

    /// Leaves the area outside the globe unpainted: no space background, no
    /// stars, and a frame that carries its own transparency.
    func transparentSpace(_ isTransparent: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.space.isTransparent = isTransparent
        return settings
    }

    func sceneLight(direction: SIMD3<Float>) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.light.direction = direction
        return settings
    }

    func shadowSettings(_ shadows: ShadowSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.shadows = shadows
        return settings
    }

    func atmosphereSettings(_ atmosphere: AtmosphereSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.atmosphere = atmosphere
        return settings
    }

    /// The sun on the globe (`GlobeLightSettings`), whole.
    func globeLightSettings(_ globeLight: GlobeLightSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.globeLight = globeLight
        return settings
    }

    /// The sun on the globe on or off, and any of its values set in place,
    /// a nil leaving a value as configured.
    func globeLight(isEnabled: Bool = true,
                    subsolarLatitudeDegrees: Float? = nil,
                    subsolarLongitudeDegrees: Float? = nil,
                    strength: ImmersiveMapZoomCurve? = nil,
                    terminatorSoftness: ImmersiveMapZoomCurve? = nil,
                    nightColor: ImmersiveMapRGBCurve? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.globeLight.isEnabled = isEnabled
        if let subsolarLatitudeDegrees {
            settings.scene.globeLight.subsolarLatitudeDegrees = subsolarLatitudeDegrees
        }
        if let subsolarLongitudeDegrees {
            settings.scene.globeLight.subsolarLongitudeDegrees = subsolarLongitudeDegrees
        }
        if let strength {
            settings.scene.globeLight.strength = strength
        }
        if let terminatorSoftness {
            settings.scene.globeLight.terminatorSoftness = terminatorSoftness
        }
        if let nightColor {
            settings.scene.globeLight.nightColor = nightColor
        }
        return settings
    }

    /// The globe's atmosphere: the halo around the planet and the glow on the
    /// surface toward the limb.
    func atmosphere(isEnabled: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.atmosphere.isEnabled = isEnabled
        return settings
    }

    func fogSettings(_ fog: FogSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.fog = fog
        return settings
    }

    /// The flat map's sky on or off. Off leaves the sky the clear colour.
    func fog(isEnabled: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.fog.isEnabled = isEnabled
        return settings
    }

    func groundFogSettings(_ groundFog: GroundFogSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.groundFog = groundFog
        return settings
    }

    /// The fog on the ground of the flat map (`GroundFogSettings`): on or
    /// off, and every value a nil leaves as configured.
    func groundFog(isEnabled: Bool = true,
                   densityPerKilometer: ImmersiveMapZoomCurve? = nil,
                   heightMeters: ImmersiveMapZoomCurve? = nil,
                   startDistanceMeters: ImmersiveMapZoomCurve? = nil,
                   startSoftnessMeters: ImmersiveMapZoomCurve? = nil,
                   color: ImmersiveMapRGBCurve? = nil,
                   maximumOpacity: ImmersiveMapZoomCurve? = nil,
                   veilsBuildings: Bool? = nil,
                   takesSkyColor: Bool? = nil,
                   heightsFromSeaLevel: Bool? = nil,
                   baseAltitudeMeters: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.groundFog.isEnabled = isEnabled
        if let veilsBuildings {
            settings.scene.groundFog.veilsBuildings = veilsBuildings
        }
        if let takesSkyColor {
            settings.scene.groundFog.takesSkyColor = takesSkyColor
        }
        if let heightsFromSeaLevel {
            settings.scene.groundFog.heightsFromSeaLevel = heightsFromSeaLevel
        }
        if let baseAltitudeMeters {
            settings.scene.groundFog.baseAltitudeMeters = baseAltitudeMeters
        }
        if let densityPerKilometer {
            settings.scene.groundFog.densityPerKilometer = densityPerKilometer
        }
        if let heightMeters {
            settings.scene.groundFog.heightMeters = heightMeters
        }
        if let startDistanceMeters {
            settings.scene.groundFog.startDistanceMeters = startDistanceMeters
        }
        if let startSoftnessMeters {
            settings.scene.groundFog.startSoftnessMeters = startSoftnessMeters
        }
        if let color {
            settings.scene.groundFog.color = color
        }
        if let maximumOpacity {
            settings.scene.groundFog.maximumOpacity = maximumOpacity
        }
        return settings
    }

    /// The air over the mountains (`SceneSettings.mountainGroundFog`): the
    /// one set so far, or
    /// a copy of the plain's air to start from where none is set, with the
    /// given values in place. A nil leaves a value as it is.
    func mountainGroundFog(isEnabled: Bool = true,
                           densityPerKilometer: ImmersiveMapZoomCurve? = nil,
                           heightMeters: ImmersiveMapZoomCurve? = nil,
                           startDistanceMeters: ImmersiveMapZoomCurve? = nil,
                           startSoftnessMeters: ImmersiveMapZoomCurve? = nil,
                           color: ImmersiveMapRGBCurve? = nil,
                           maximumOpacity: ImmersiveMapZoomCurve? = nil,
                           veilsBuildings: Bool? = nil,
                           takesSkyColor: Bool? = nil,
                           heightsFromSeaLevel: Bool? = nil,
                           baseAltitudeMeters: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        var fog = scene.mountainGroundFog ?? scene.groundFog
        fog.isEnabled = isEnabled
        if let veilsBuildings {
            fog.veilsBuildings = veilsBuildings
        }
        if let takesSkyColor {
            fog.takesSkyColor = takesSkyColor
        }
        if let heightsFromSeaLevel {
            fog.heightsFromSeaLevel = heightsFromSeaLevel
        }
        if let baseAltitudeMeters {
            fog.baseAltitudeMeters = baseAltitudeMeters
        }
        if let densityPerKilometer {
            fog.densityPerKilometer = densityPerKilometer
        }
        if let heightMeters {
            fog.heightMeters = heightMeters
        }
        if let startDistanceMeters {
            fog.startDistanceMeters = startDistanceMeters
        }
        if let startSoftnessMeters {
            fog.startSoftnessMeters = startSoftnessMeters
        }
        if let color {
            fog.color = color
        }
        if let maximumOpacity {
            fog.maximumOpacity = maximumOpacity
        }
        settings.scene.mountainGroundFog = fog
        return settings
    }

    /// The air over the mountains as a whole, nil for one air everywhere.
    func mountainGroundFog(_ fog: GroundFogSettings?) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.mountainGroundFog = fog
        return settings
    }

    /// The extruded buildings' zoom, the rise out of the ground and the
    /// fall of the buildings' detail with the distance
    /// (`ExtrusionSettings`), a nil leaving a value as configured.
    /// A rise of zero seconds stands a layer up at once. The fall is held
    /// to 0...8.
    func buildingExtrusion(buildingsMinimumZoom: Double? = nil,
                           riseSeconds: TimeInterval? = nil,
                           buildingsDistanceZoomDrop: Double? = nil,
                           buildingHeightColors: [BuildingHeightColor]? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let buildingHeightColors { settings.scene.extrusion.buildingHeightColors = buildingHeightColors }
        if let buildingsMinimumZoom {
            settings.scene.extrusion.buildingsMinimumZoom = buildingsMinimumZoom
        }
        if let riseSeconds {
            settings.scene.extrusion.riseSeconds = max(riseSeconds, 0)
        }
        if let buildingsDistanceZoomDrop {
            settings.scene.extrusion.buildingsDistanceZoomDrop = min(max(buildingsDistanceZoomDrop, 0), 8)
        }
        return settings
    }

    /// The daylight of a city (`CityLightingSettings`), a nil leaving a
    /// value as configured. The strengths are held to 0...0.1.
    func cityLighting(buildingVariation: ImmersiveMapZoomCurve? = nil,
                      buildingVariationTint: SIMD3<Float>? = nil,
                      roofLight: ImmersiveMapZoomCurve? = nil,
                      wallTint: ImmersiveMapZoomCurve? = nil,
                      wallTintAxis: SIMD3<Float>? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let buildingVariation { settings.scene.cityLighting.buildingVariation = buildingVariation }
        if let buildingVariationTint { settings.scene.cityLighting.buildingVariationTint = buildingVariationTint }
        if let roofLight { settings.scene.cityLighting.roofLight = roofLight }
        if let wallTint { settings.scene.cityLighting.wallTint = wallTint }
        if let wallTintAxis { settings.scene.cityLighting.wallTintAxis = wallTintAxis }
        return settings
    }

    /// The evening and the night of the models of the model tiles
    /// (`ModelLightingSettings`), a nil leaving a value as configured.
    func modelLighting(darkness: Double? = nil,
                       nightTint: ImmersiveMapRGBCurve? = nil,
                       lights: [ModelLight]? = nil,
                       glassReflection: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let glassReflection { settings.scene.modelLighting.glassReflection = min(max(glassReflection, 0), 1) }
        if let darkness { settings.scene.modelLighting.darkness = darkness }
        if let nightTint { settings.scene.modelLighting.nightTint = nightTint }
        if let lights { settings.scene.modelLighting.lights = lights }
        return settings
    }

    /// The trees of the woods and the parks (`TreeSettings`), a nil
    /// leaving a value as configured.
    func trees(isEnabled: Bool? = nil,
               minimumZoom: Double? = nil,
               fullDensityZoom: Double? = nil,
               nearDetailZoom: Double? = nil,
               maximumPerTile: Int? = nil,
               spriteScreenHeight: Double? = nil,
               infillGrowthZooms: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let infillGrowthZooms { settings.scene.trees.infillGrowthZooms = min(max(infillGrowthZooms, 0), 4) }
        if let isEnabled { settings.scene.trees.isEnabled = isEnabled }
        if let minimumZoom { settings.scene.trees.minimumZoom = minimumZoom }
        if let fullDensityZoom { settings.scene.trees.fullDensityZoom = fullDensityZoom }
        if let nearDetailZoom { settings.scene.trees.nearDetailZoom = nearDetailZoom }
        if let maximumPerTile { settings.scene.trees.maximumPerTile = max(maximumPerTile, 0) }
        if let spriteScreenHeight { settings.scene.trees.spriteScreenHeight = min(max(spriteScreenHeight, 0), 1) }
        return settings
    }

    /// See `ImmersiveMapView.shadows(isEnabled:strength:...)`. An omitted
    /// value is left as configured.
    func shadows(isEnabled: Bool = true,
                 strength: ImmersiveMapZoomCurve? = nil,
                 mapResolution: Int? = nil,
                 nearCoverageMeters: ImmersiveMapZoomCurve? = nil,
                 farCoverageMeters: ImmersiveMapZoomCurve? = nil,
                 maxCasterHeightMeters: Float? = nil,
                 normalOffsetTexels: Float? = nil,
                 softness: ImmersiveMapZoomCurve? = nil,
                 tint: ImmersiveMapRGBCurve? = nil,
                 maximumReach: Float? = nil,
                 groundSoftness: Float? = nil,
                 groundShadeStrength: Float? = nil,
                 groundShadeReachMeters: Float? = nil,
                 groundShadeContact: Float? = nil,
                 groundShadeClose: Float? = nil,
                 groundShadeWide: Float? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.scene.shadows.isEnabled = isEnabled
        if let groundShadeStrength { settings.scene.shadows.groundShadeStrength = min(max(groundShadeStrength, 0), 1) }
        if let groundShadeReachMeters { settings.scene.shadows.groundShadeReachMeters = min(max(groundShadeReachMeters, 1), 500) }
        if let groundShadeContact { settings.scene.shadows.groundShadeContact = min(max(groundShadeContact, 0), 8) }
        if let groundShadeClose { settings.scene.shadows.groundShadeClose = min(max(groundShadeClose, 0), 8) }
        if let groundShadeWide { settings.scene.shadows.groundShadeWide = min(max(groundShadeWide, 0), 8) }
        if let maximumReach { settings.scene.shadows.maximumReach = maximumReach }
        if let groundSoftness { settings.scene.shadows.groundSoftness = min(max(groundSoftness, 0), 1) }
        if let strength { settings.scene.shadows.strength = strength }
        if let mapResolution { settings.scene.shadows.mapResolution = mapResolution }
        if let nearCoverageMeters { settings.scene.shadows.nearCoverageMeters = nearCoverageMeters }
        if let farCoverageMeters { settings.scene.shadows.farCoverageMeters = farCoverageMeters }
        if let maxCasterHeightMeters { settings.scene.shadows.maxCasterHeightMeters = maxCasterHeightMeters }
        if let normalOffsetTexels { settings.scene.shadows.normalOffsetTexels = normalOffsetTexels }
        if let softness { settings.scene.shadows.softness = softness }
        if let tint { settings.scene.shadows.tint = tint }
        return settings
    }

    func pinSettings(_ pins: PinSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.pins = pins
        return settings
    }

    func pinSettings(shape: PinShape? = nil,
                        size: PinSettings.Size? = nil,
                        sizeScale: Float? = nil,
                        compressedScale: Float? = nil,
                        atlasSizePx: Int? = nil,
                        atlasPagesMax: Int? = nil,
                        borderWidthPx: Float? = nil,
                        borderColor: SIMD4<Float>? = nil,
                        fillColor: SIMD4<Float>? = nil,
                        contentInset: Float? = nil,
                        beamColor: SIMD4<Float>? = nil,
                        collisionPaddingPx: Float? = nil,
                        groupingThreshold: Int? = nil,
                        maxOffsetPx: Float? = nil,
                        collisionIterations: Int? = nil,
                        springK: Float? = nil,
                        smoothing: Float? = nil,
                        spreadsApart: Bool? = nil) -> ImmersiveMapSettings {
        var pins = self.pins
        if let shape {
            pins.shape = shape
        }
        if let fillColor {
            pins.fillColor = fillColor
        }
        if let contentInset {
            pins.contentInset = contentInset
        }
        if let size {
            pins.size = size
        }
        if let sizeScale {
            pins.sizeScale = sizeScale
        }
        if let compressedScale {
            pins.compressedScale = compressedScale
        }
        if let atlasSizePx {
            pins.atlasSizePx = atlasSizePx
        }
        if let atlasPagesMax {
            pins.atlasPagesMax = atlasPagesMax
        }
        if let borderWidthPx {
            pins.borderWidthPx = borderWidthPx
        }
        if let borderColor {
            pins.borderColor = borderColor
        }
        if let beamColor {
            pins.beamColor = beamColor
        }
        if let collisionPaddingPx {
            pins.collisionPaddingPx = collisionPaddingPx
        }
        if let groupingThreshold {
            pins.groupingThreshold = groupingThreshold
        }
        if let maxOffsetPx {
            pins.maxOffsetPx = maxOffsetPx
        }
        if let collisionIterations {
            pins.collisionIterations = collisionIterations
        }
        if let springK {
            pins.springK = springK
        }
        if let smoothing {
            pins.smoothing = smoothing
        }
        if let spreadsApart {
            pins.spreadsApart = spreadsApart
        }
        return pinSettings(pins)
    }

    func tileGridSettings(_ tileGrid: TileGridSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.tileGrid = tileGrid
        return settings
    }

    /// See `ImmersiveMapView.tileGridSettings(zoomRange:...)`. An omitted
    /// value is left as configured.
    func tileGridSettings(zoomRange: ClosedRange<Int>? = nil,
                          minimumTileScreenPoints: Float? = nil,
                          labelMinimumTileScreenPoints: Float? = nil,
                          maximumDrawnTiles: Int? = nil,
                          lineColor: SIMD4<Float>? = nil,
                          lineWidthPoints: Float? = nil,
                          labelColor: SIMD4<Float>? = nil,
                          labelHaloColor: SIMD4<Float>? = nil,
                          labelHaloWidthPoints: Float? = nil,
                          selectedFillColor: SIMD4<Float>? = nil,
                          labelFormat: TileGridSettings.LabelFormat? = nil,
                          labelMaximumWidthShare: Float? = nil,
                          labelMaximumHeightShare: Float? = nil,
                          isTapSelectionEnabled: Bool? = nil,
                          selectionGesture: TileGridSettings.SelectionGesture? = nil,
                          selectionMode: TileGridSettings.SelectionMode? = nil) -> ImmersiveMapSettings {
        var settings = self
        if let zoomRange { settings.tileGrid.zoomRange = TileGridSettings.clamped(zoomRange) }
        if let minimumTileScreenPoints { settings.tileGrid.minimumTileScreenPoints = max(minimumTileScreenPoints, 1) }
        if let labelMinimumTileScreenPoints {
            settings.tileGrid.labelMinimumTileScreenPoints = max(labelMinimumTileScreenPoints, 1)
        }
        if let maximumDrawnTiles { settings.tileGrid.maximumDrawnTiles = max(maximumDrawnTiles, 0) }
        if let lineColor { settings.tileGrid.lineColor = lineColor }
        if let lineWidthPoints { settings.tileGrid.lineWidthPoints = max(lineWidthPoints, 0) }
        if let labelColor { settings.tileGrid.labelColor = labelColor }
        if let labelHaloColor { settings.tileGrid.labelHaloColor = labelHaloColor }
        if let labelHaloWidthPoints { settings.tileGrid.labelHaloWidthPoints = max(labelHaloWidthPoints, 0) }
        if let selectedFillColor { settings.tileGrid.selectedFillColor = selectedFillColor }
        if let labelFormat { settings.tileGrid.labelFormat = labelFormat }
        if let labelMaximumWidthShare {
            settings.tileGrid.labelMaximumWidthShare = min(max(labelMaximumWidthShare, 0), 1)
        }
        if let labelMaximumHeightShare {
            settings.tileGrid.labelMaximumHeightShare = min(max(labelMaximumHeightShare, 0), 1)
        }
        if let isTapSelectionEnabled { settings.tileGrid.isTapSelectionEnabled = isTapSelectionEnabled }
        if let selectionGesture { settings.tileGrid.selectionGesture = selectionGesture }
        if let selectionMode { settings.tileGrid.selectionMode = selectionMode }
        return settings
    }

    /// See `ImmersiveMapView.tileGridSelection(limit:selectableBounds:)`.
    /// Both values are set as given: nil is a value here, no limit and the
    /// whole map.
    func tileGridSelection(limit: Int?, selectableBounds: ImmersiveMapGeoBounds?) -> ImmersiveMapSettings {
        var settings = self
        settings.tileGrid.selectionLimit = limit.map { max($0, 0) }
        settings.tileGrid.selectableBounds = selectableBounds
        return settings
    }

    func attributionSettings(_ attribution: AttributionSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.attribution = attribution
        return settings
    }

    /// Restyles the attribution badge without replacing the whole settings
    /// value: `nil` leaves a field unchanged. Because of that, `textColor`
    /// cannot be reset to `nil` here; pass a full `AttributionSettings`
    /// to `attributionSettings(_:)` instead.
    func attributionSettings(isVisible: Bool? = nil,
                             size: AttributionSettings.Size? = nil,
                             position: AttributionSettings.Position? = nil,
                             margin: Double? = nil,
                             respectsBottomSafeArea: Bool? = nil,
                             textColor: SIMD4<Float>? = nil,
                             emphasizesLeadingCredit: Bool? = nil,
                             isProvidedExternally: Bool? = nil,
                             showsEngineCredit: Bool? = nil,
                             scrollsWhenOverflowing: Bool? = nil,
                             scrollSpeed: Double? = nil,
                             scrollPauseSeconds: Double? = nil) -> ImmersiveMapSettings {
        var attribution = self.attribution
        if let scrollsWhenOverflowing {
            attribution.scrollsWhenOverflowing = scrollsWhenOverflowing
        }
        if let scrollSpeed {
            attribution.scrollSpeed = scrollSpeed
        }
        if let scrollPauseSeconds {
            attribution.scrollPauseSeconds = scrollPauseSeconds
        }
        if let showsEngineCredit {
            attribution.showsEngineCredit = showsEngineCredit
        }
        if let isVisible {
            attribution.isVisible = isVisible
        }
        if let size {
            attribution.size = size
        }
        if let position {
            attribution.position = position
        }
        if let margin {
            attribution.margin = margin
        }
        if let respectsBottomSafeArea {
            attribution.respectsBottomSafeArea = respectsBottomSafeArea
        }
        if let textColor {
            attribution.textColor = textColor
        }
        if let emphasizesLeadingCredit {
            attribution.emphasizesLeadingCredit = emphasizesLeadingCredit
        }
        if let isProvidedExternally {
            attribution.isProvidedExternally = isProvidedExternally
        }
        return attributionSettings(attribution)
    }

    /// Declares that the app shows the data credit itself, so hiding the badge
    /// stops logging the attribution warning. The license obligation stays
    /// with the app.
    func attributionProvidedExternally(_ isProvidedExternally: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.attribution.isProvidedExternally = isProvidedExternally
        return settings
    }

    /// What the badge actually shows: the app override, or, when absent, the
    /// hosted service's credit, which is what the hosted source requires,
    /// and after either the credit of the overview the engine lays into the
    /// tiles while it is on (`OverviewTileSource.credit`, at the zooms up to
    /// `TileSettings.OverviewSettings.creditMaximumZoom`), then the credit
    /// of the terrain's source at the zooms the relief rises at
    /// (`GroundReliefSettings.credit`). An app that points the map at its
    /// own data owns the credit of that data and states it with
    /// `attributionSettings`. An empty override is the app taking the whole
    /// credit, the overview's and the terrain's with it, off the badge: the
    /// badge stays empty and the hidden-attribution warning stands.
    var resolvedAttribution: ImmersiveMapAttribution {
        var resolved = attribution.attributionOverride ?? ImmersiveMapTilesService.attribution
        guard resolved.isEmpty == false else {
            return resolved
        }
        if tiles.overview.isEnabled, tiles.overview.source == .builtIn {
            resolved = resolved.appending(OverviewTileSource.credit(maximumZoom: tiles.overview.creditMaximumZoom))
        }
        if let reliefCredit = tiles.groundRelief.credit {
            resolved = resolved.appending(reliefCredit)
        }
        if attribution.showsEngineCredit {
            resolved.credits.insert(ImmersiveMapAttribution.engineCredit, at: 0)
        }
        return resolved
    }

    func postProcessingSettings(_ postProcessing: PostProcessingSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing = postProcessing
        return settings
    }

    /// The master switch of the post-processing: off, no effect runs
    /// whatever its own switch says. See `PostProcessingSettings.isEnabled`.
    func postProcessing(isEnabled: Bool) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.isEnabled = isEnabled
        return settings
    }

    /// FXAA over the finished world, enabled in both bundled styles.
    /// See `PostProcessingSettings.fxaaEnabled`.
    func fxaa(isEnabled: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.fxaaEnabled = isEnabled
        return settings
    }

    /// A glow around the bright parts of the world, with the values given
    /// and the rest as configured. Off in the engine's style files; see
    /// `PostProcessingSettings.bloomEnabled`.
    func bloom(isEnabled: Bool = true,
               threshold: Double? = nil,
               intensity: Double? = nil,
               scatter: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.bloomEnabled = isEnabled
        if let threshold { settings.postProcessing.bloomThreshold = threshold }
        if let intensity { settings.postProcessing.bloomIntensity = intensity }
        if let scatter { settings.postProcessing.bloomScatter = scatter }
        return settings
    }

    /// Animates an archived satellite image of clouds on the globe.
    /// Off by default. Coverage runs from 0 (clear) to 1 (densest).
    /// Omit it to keep the current value, initially 0.5.
    func clouds(isEnabled: Bool = true, coverage: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.cloudsEnabled = isEnabled
        if let coverage { settings.postProcessing.cloudCoverage = coverage }
        return settings
    }

    /// Precipitation fades in over one zoom level after the globe unrolls.
    /// With the globe disabled it is visible at all zooms. The camera
    /// projects the fall and wind, from -1 (west) to 1 (east). Omitted
    /// values keep their previous settings. Use `.clear` to stop precipitation.
    func weather(_ weather: PostProcessingSettings.Weather,
                 intensity: Double? = nil,
                 wind: Double? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.weather = weather
        if let intensity { settings.postProcessing.weatherIntensity = intensity }
        if let wind { settings.postProcessing.weatherWind = wind }
        return settings
    }

    /// MSAA 4x on the world pass, or back to one sample per pixel; see
    /// `PostProcessingSettings.multisampleCount`.
    func msaa(isEnabled: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.postProcessing.multisampleCount = isEnabled ? 4 : 1
        return settings
    }

    func debugSettings(_ debug: DebugSettings) -> ImmersiveMapSettings {
        var settings = self
        settings.debug = debug
        return settings
    }

    /// The debug panel on or off, and its zoom badge
    /// (`DebugSettings.showsZoomBadge`), a nil leaving it as configured.
    func debugPanel(_ isEnabled: Bool = true, zoomBadge: Bool? = nil) -> ImmersiveMapSettings {
        var settings = self
        settings.debug.enableDebugPanel = isEnabled
        if let zoomBadge {
            settings.debug.showsZoomBadge = zoomBadge
        }
        return settings
    }

    /// Every control drawn over the map hidden, or shown again
    /// (`ControlsSettings.isHidden`).
    func controlsHidden(_ isHidden: Bool = true) -> ImmersiveMapSettings {
        var settings = self
        settings.controls.isHidden = isHidden
        return settings
    }

}
