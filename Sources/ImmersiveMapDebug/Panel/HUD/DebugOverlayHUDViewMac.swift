// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#if os(macOS)

import ImmersiveMap
import AppKit
import simd

/// AppKit port of the debug HUD: a full-height panel flush against the left
/// edge of the map, whose groups are stacked vertically inside one scroll view.
///
/// A strip of category tabs under the header (`DebugOverlayPanelCategory`)
/// narrows the column to one category's groups. The first tab, All, lays
/// out every group at once: debugging a frame often means watching two
/// groups together (the stats while a control is toggled, the tile list
/// while the shadow settings move), which a tab alone would hide. The panel
/// takes the full window height and what does not fit is scrolled to. The
/// one group whose height follows the data, the tile list, is last, so a
/// tile arriving cannot shove a control the pointer is aimed at.
///
/// Layout is manual and top-down (the container and the scrolled content are
/// both flipped): one cursor walks the groups in order, which is why adding a
/// group is a matter of appending to `layoutGroups` rather than of rebalancing
/// a tree of frames.
final class DebugOverlayHUDView: NSView {
    private enum Layout {
        static let coordinateFontScale: CGFloat = 0.56
        static let diagnosticsFontScale: CGFloat = 0.50
        static let contentInset: CGFloat = 10.0
        static let headerHeight: CGFloat = 30.0
        static let groupHeaderHeight: CGFloat = 24.0
        static let controlRowHeight: CGFloat = 28.0
        /// The sun picker's views, each a square of this side at most.
        static let sunPickerSide: CGFloat = 200.0
        static let controlSpacing: CGFloat = 6.0
        static let groupSpacing: CGFloat = 16.0
        /// A ring rule's card: the rows of one rule on a lighter plate with
        /// the rule's name over them, so the rules read as separate
        /// things in the column rather than one run of rows.
        static let ruleCardInset: CGFloat = 8.0
        static let ruleCardCornerRadius: CGFloat = 8.0
        static let ruleCardSpacing: CGFloat = 8.0
        static let ruleCardTitleHeight: CGFloat = 20.0
        static let ruleCardAlpha: CGFloat = 0.06
        static let traceStatusHeight: CGFloat = 24.0
        /// A zoom curve's graph and the title over it: tall enough that a
        /// value is aimed at in hundredths of its range.
        static let graphHeight: CGFloat = 96.0
        static let graphTitleHeight: CGFloat = 18.0
        static let hintRowHeight: CGFloat = 14.0
        /// The strip of category tabs under the header.
        static let tabBarHeight: CGFloat = 34.0
        static let tabHeight: CGFloat = 24.0
        static let tabPadding: CGFloat = 20.0
        /// Nearly opaque: the panel is read while the map moves under it, and
        /// a translucent one turned every label and building edge behind it
        /// into noise across the text.
        static let backgroundAlpha: CGFloat = 0.9
        /// The panel is a fixed-width rail, not a card that grows with its
        /// text: a width that followed the longest diagnostics line moved the
        /// map every time a number gained a digit. Wide enough that a
        /// diagnostics line does not wrap and a slider has travel worth
        /// aiming with.
        static let panelWidth: CGFloat = 600.0
        static let collapsedWidth: CGFloat = 170.0
        /// Fraction of a control row given to its name; the control takes the
        /// rest.
        static let controlLabelFraction: CGFloat = 0.46
        /// Kept clear on the right for the vertical scroller. An overlay
        /// scroller floats over the content and a legacy one takes width out
        /// of it, and which of the two AppKit uses is a system setting and the
        /// kind of pointing device, not something the panel decides. Reserving
        /// the strip is what keeps a switch from ending up under either.
        static let scrollerGutter: CGFloat = 18.0
    }

    private let containerView = DebugOverlayFlippedView()
    private let titleLabel = NSTextField(labelWithString: "Debug")
    private let collapseButton = NSButton()
    private let scrollView = NSScrollView()
    private let contentView = DebugOverlayFlippedView()
    /// The category tabs under the header, scrolled sideways when the panel
    /// is too narrow for all of them.
    private let tabScrollView = NSScrollView()
    private let tabStripView = DebugOverlayFlippedView()
    private var tabButtons: [NSButton] = []
    private var selectedCategory: DebugOverlayPanelCategory = .all

    private let statsGroupLabel = NSTextField(labelWithString: "Stats")
    private let zoomLabel = NSTextField(wrappingLabelWithString: "")
    private let latLonLabel = NSTextField(wrappingLabelWithString: "")
    private let diagnosticsLabel = NSTextField(wrappingLabelWithString: "")

    private let tilesGroupLabel = NSTextField(labelWithString: "Tiles")
    private let tileTraceButton = NSButton()
    private let tileTraceStatusLabel = NSTextField(labelWithString: "")
    /// Copies the last trace's path to the pasteboard: the status shows it
    /// shortened, and a path is for pasting, not for reading off a shot.
    private let tileTraceCopyButton = NSButton()
    private let tilesStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// No scroll view of its own any more: the tile list is one group of the
    /// scrolled column, and a scroll view inside a scroll view takes the wheel
    /// away from whichever one the pointer is not over.
    private let tilesStatusListView = DebugOverlayTilesStatusListView()
    private let tileCoverageView = DebugOverlayTileCoverageView()

    /// The relief tab, a group per matter (`GroundReliefStatusSnapshot`):
    /// the frame on the terrain, the terrain loads, the terrain in memory,
    /// the country around the camera, and the terrain tiles from above
    /// and as cards, as the tiles' tab shows the map tiles.
    private let reliefGroupLabel = NSTextField(labelWithString: "Relief")
    private let reliefStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let reliefLoadingGroupLabel = NSTextField(labelWithString: "Terrain loading")
    private let reliefLoadingLabel = NSTextField(wrappingLabelWithString: "")
    private let reliefMemoryGroupLabel = NSTextField(labelWithString: "Terrain memory")
    private let reliefMemoryLabel = NSTextField(wrappingLabelWithString: "")
    private let reliefTilesGroupLabel = NSTextField(labelWithString: "Terrain tiles")
    private let reliefTilesCountLabel = NSTextField(wrappingLabelWithString: "")
    private let reliefCoverageView = DebugOverlayReliefCoverageView()
    private let reliefListView = DebugOverlayTilesStatusListView()
    /// The Relief tab's Surroundings group: the reading of the country
    /// around the camera as mountains or a plain
    /// (`GroundReliefStatusSnapshot.surroundings`) over the sliders of how
    /// it is read (`TerrainSurroundingsSettings`).
    private let surroundingsGroupLabel = NSTextField(labelWithString: "Surroundings")
    private let surroundingsStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let surroundingsRadiusLabel = NSTextField(labelWithString: "")
    private let surroundingsRadiusSlider = NSSlider()
    private let surroundingsPlainLabel = NSTextField(labelWithString: "")
    private let surroundingsPlainSlider = NSSlider()
    private let surroundingsMountainsLabel = NSTextField(labelWithString: "")
    private let surroundingsMountainsSlider = NSSlider()
    private let surroundingsSmoothingLabel = NSTextField(labelWithString: "")
    private let surroundingsSmoothingSlider = NSSlider()

    private let baseLabelsGroupLabel = NSTextField(labelWithString: "Base labels")
    private let baseLabelTraceButton = NSButton()
    private let baseLabelTraceStatusLabel = NSTextField(labelWithString: "")
    private let roadLabelTilesLabel = NSTextField(labelWithString: "")
    private let roadLabelTilesSwitch = NSSwitch()
    private let baseLabelBoundsLabel = NSTextField(labelWithString: "")
    private let baseLabelBoundsSwitch = NSSwitch()
    private let roadLabelBoundsLabel = NSTextField(labelWithString: "")
    private let roadLabelBoundsSwitch = NSSwitch()
    private let localLabelDistanceLabel = NSTextField(labelWithString: "")
    private let localLabelDistanceSlider = NSSlider()
    private let labelMinimumScaleLabel = NSTextField(labelWithString: "")
    private let labelMinimumScaleSlider = NSSlider()
    /// The names' and the POIs' opacity over the zoom
    /// (`ImmersiveMapLabelOpacity`), each on a graph of its own.
    private let labelNamesOpacityLabel = NSTextField(labelWithString: "")
    private let labelNamesOpacityGraph = DebugOverlayZoomCurveView()
    private let labelPoisOpacityLabel = NSTextField(labelWithString: "")
    private let labelPoisOpacityGraph = DebugOverlayZoomCurveView()
    private var labelOpacity: ImmersiveMapLabelOpacity

    /// How far a distant label may shrink, as a fraction of its size.
    private static let labelMinimumScaleRange: ClosedRange<Double> = 0.3...1
    /// The local detail's reach from the camera, in metres.
    private static let localLabelDistanceRange: ClosedRange<Double> = 25...2000

    private let lightGroupLabel = NSTextField(labelWithString: "Light")
    private let shadowsGroupLabel = NSTextField(labelWithString: "Shadows")
    private let hillshadeGroupLabel = NSTextField(labelWithString: "Hillshade")
    private let shadowsEnabledLabel = NSTextField(labelWithString: "")
    private let shadowsEnabledSwitch = NSSwitch()
    /// The strength and the two coverages over the zoom, on graphs
    /// (`DebugOverlayZoomCurveView`), the titles carrying the value at the
    /// camera's zoom.
    private let shadowGraphHint = NSTextField(labelWithString: "")
    private let shadowStrengthLabel = NSTextField(labelWithString: "")
    private let shadowStrengthGraph = DebugOverlayZoomCurveView()
    private let shadowMapResolutionLabel = NSTextField(labelWithString: "")
    private let shadowMapResolutionControl = NSSegmentedControl(
        labels: DebugOverlayShadowSettingsPlanner.mapResolutionTitles,
        trackingMode: .selectOne,
        target: nil,
        action: nil)
    private let shadowCoverageLabel = NSTextField(labelWithString: "")
    private let shadowCoverageGraph = DebugOverlayZoomCurveView()
    private let shadowFarCoverageLabel = NSTextField(labelWithString: "")
    private let shadowFarCoverageGraph = DebugOverlayZoomCurveView()
    private let shadowNormalOffsetLabel = NSTextField(labelWithString: "")
    private let shadowNormalOffsetSlider = NSSlider()
    private let shadowCasterHeightLabel = NSTextField(labelWithString: "")
    private let shadowCasterHeightSlider = NSSlider()
    private let shadowSoftnessLabel = NSTextField(labelWithString: "")
    private let shadowSoftnessSlider = NSSlider()
    private let sunAzimuthLabel = NSTextField(labelWithString: "")
    private let sunElevationLabel = NSTextField(labelWithString: "")
    /// The sun picked on the sky from above, turned with the view, and on
    /// its quarter circle from the side (`DebugOverlaySunDial`).
    private let sunDialView = DebugOverlaySunDialView()
    private let sunElevationView = DebugOverlaySunElevationView()
    /// The mountains' shadows (`GroundReliefSettings.castsShadows`).
    private let reliefShadowsLabel = NSTextField(labelWithString: "")
    private let reliefShadowsSwitch = NSSwitch()
    /// The occlusion of the sky by the terrain (`ImmersiveMapTerrainOcclusion`):
    /// on or off, its strength and radius, the directions and the
    /// resolution it is computed with, the view of it alone, and how the
    /// computing goes.
    private let occlusionGroupLabel = NSTextField(labelWithString: "Ambient occlusion")
    private let occlusionEnabledLabel = NSTextField(labelWithString: "")
    private let occlusionEnabledSwitch = NSSwitch()
    private let occlusionStrengthLabel = NSTextField(labelWithString: "")
    private let occlusionStrengthSlider = NSSlider()
    private let occlusionRadiusLabel = NSTextField(labelWithString: "")
    private let occlusionRadiusSlider = NSSlider()
    private let occlusionDirectionsLabel = NSTextField(labelWithString: "")
    private let occlusionDirectionsControl = NSSegmentedControl(
        labels: DebugOverlayOcclusionPlanner.directionsOptions.map(String.init),
        trackingMode: .selectOne,
        target: nil,
        action: nil)
    private let occlusionResolutionLabel = NSTextField(labelWithString: "")
    private let occlusionResolutionControl = NSSegmentedControl(
        labels: DebugOverlayOcclusionPlanner.resolutionOptions.map(String.init),
        trackingMode: .selectOne,
        target: nil,
        action: nil)
    private let occlusionDebugViewLabel = NSTextField(labelWithString: "")
    private let occlusionDebugViewSwitch = NSSwitch()
    private let occlusionStatusLabel = NSTextField(wrappingLabelWithString: "")
    private var terrainOcclusion: ImmersiveMapTerrainOcclusion
    /// The hillshade's fade, metres from the eye by the zoom, on two graphs
    /// (`GroundReliefHillshade.Fade`): where it starts and where it is out.
    private let hillshadeFadeStartLabel = NSTextField(labelWithString: "")
    private let hillshadeFadeStartGraph = DebugOverlayZoomCurveView()
    private let hillshadeFadeEndLabel = NSTextField(labelWithString: "")
    private let hillshadeFadeEndGraph = DebugOverlayZoomCurveView()
    private var hillshadeFade: GroundReliefHillshade.Fade
    /// The style's hillshade, and the amounts dragged over it, nil before
    /// any drag.
    private var hillshadeStyle: ImmersiveMapHillshade
    private var hillshadeAmounts: GroundReliefHillshade.Amounts?
    /// The hillshade's amounts (`GroundReliefHillshade.Amounts`): the
    /// intensity, and how far a slope goes toward the shadow colour and
    /// toward the highlight colour, each 0 to 1.
    private let hillshadeIntensityLabel = NSTextField(labelWithString: "")
    private let hillshadeIntensitySlider = NSSlider()
    private let hillshadeShadowLabel = NSTextField(labelWithString: "")
    private let hillshadeShadowSlider = NSSlider()
    private let hillshadeHighlightLabel = NSTextField(labelWithString: "")
    private let hillshadeHighlightSlider = NSSlider()
    private static let hillshadeAmountRange: ClosedRange<Double> = 0...1

    private let fogGroupLabel = NSTextField(labelWithString: "Horizon")
    private let fogEnabledLabel = NSTextField(labelWithString: "")
    private let fogEnabledSwitch = NSSwitch()
    private let fogSkyColorLabel = NSTextField(labelWithString: "")
    private let fogSkyColorWell = NSColorWell(style: .default)
    private let fogHorizonColorLabel = NSTextField(labelWithString: "")
    private let fogHorizonColorWell = NSColorWell(style: .default)

    private let groundFogGroupLabel = NSTextField(labelWithString: "Air")
    private let groundFogEnabledLabel = NSTextField(labelWithString: "")
    private let groundFogEnabledSwitch = NSSwitch()
    /// The air over the mountains (`SceneSettings.mountainGroundFog`): on,
    /// drawn by how mountainous the country reads, or off, and which of the
    /// two airs the group's controls edit.
    private let groundFogMountainLabel = NSTextField(labelWithString: "")
    private let groundFogMountainSwitch = NSSwitch()
    private let groundFogAirControl = NSSegmentedControl(labels: ["Plain air", "Mountain air"],
                                                         trackingMode: .selectOne, target: nil, action: nil)
    private let groundFogBuildingsLabel = NSTextField(labelWithString: "")
    private let groundFogBuildingsSwitch = NSSwitch()
    private let groundFogSkyColorLabel = NSTextField(labelWithString: "")
    private let groundFogSkyColorSwitch = NSSwitch()
    /// The air's heights on the relief (`GroundFogSettings.heightsFromSeaLevel`,
    /// `baseAltitudeMeters`).
    private let groundFogSeaLevelLabel = NSTextField(labelWithString: "")
    private let groundFogSeaLevelSwitch = NSSwitch()
    private let groundFogBaseAltitudeLabel = NSTextField(labelWithString: "")
    private let groundFogBaseAltitudeSlider = NSSlider()
    // Every value of the fog but the colour is a curve over the zoom, each
    // on a graph of its own under its title.
    private let groundFogDensityLabel = NSTextField(labelWithString: "")
    private let groundFogDensityGraph = DebugOverlayZoomCurveView()
    private let groundFogHeightLabel = NSTextField(labelWithString: "")
    private let groundFogHeightGraph = DebugOverlayZoomCurveView()
    private let groundFogStartLabel = NSTextField(labelWithString: "")
    private let groundFogStartGraph = DebugOverlayZoomCurveView()
    private let groundFogSoftnessLabel = NSTextField(labelWithString: "")
    private let groundFogSoftnessGraph = DebugOverlayZoomCurveView()
    private let groundFogOpacityLabel = NSTextField(labelWithString: "")
    private let groundFogOpacityGraph = DebugOverlayZoomCurveView()
    private let groundFogGraphHint = NSTextField(labelWithString: "")
    private let groundFogColorLabel = NSTextField(labelWithString: "")
    private let groundFogColorWell = NSColorWell(style: .default)
    private let groundFogResetButton = NSButton()
    /// The mountain air preset (`DebugOverlayGroundFogSettingsPlanner.mountainAirPreset(from:)`).
    private let groundFogMountainPresetButton = NSButton()

    /// The Export tab: the tuned values written to a file as the modifiers
    /// that set them (`DebugOverlaySettingsExport`), the file's path copied.
    private let exportGroupLabel = NSTextField(labelWithString: "Export")
    private let exportButton = NSButton()
    private let exportStatusLabel = NSTextField(wrappingLabelWithString: "")

    /// The Globe tab: the sun on the globe (`GlobeLightSettings`).
    private let globeLightGroupLabel = NSTextField(labelWithString: "Globe light")
    private let globeLightEnabledLabel = NSTextField(labelWithString: "")
    private let globeLightEnabledSwitch = NSSwitch()
    private let globeLightLatitudeLabel = NSTextField(labelWithString: "")
    private let globeLightLatitudeSlider = NSSlider()
    private let globeLightLongitudeLabel = NSTextField(labelWithString: "")
    private let globeLightLongitudeSlider = NSSlider()
    private let globeLightStrengthLabel = NSTextField(labelWithString: "")
    private let globeLightStrengthGraph = DebugOverlayZoomCurveView()
    private let globeLightSoftnessLabel = NSTextField(labelWithString: "")
    private let globeLightSoftnessSlider = NSSlider()
    private let globeLightNightColorLabel = NSTextField(labelWithString: "")
    private let globeLightNightColorWell = NSColorWell(style: .default)
    /// The 3D buildings tab: the depth bias of the buildings' models from
    /// the model tiles, over the zoom (`ModelArchiveSettings.depthBias`),
    /// and how dark it is for them (`ModelLightingSettings.darkness`, which
    /// a darkness controller of the app's holds over), a note in their
    /// place on a map without a source of them.
    private let modelsGroupLabel = NSTextField(labelWithString: "3D building models")
    /// The same tab's building tiles (`DebugOverlayBuildingTiles`): the
    /// frame's triangles, the tiles from above, and a card a tile.
    private let buildingGeometryGroupLabel = NSTextField(labelWithString: "Building geometry")
    private let buildingGeometryLabel = NSTextField(wrappingLabelWithString: "")
    /// How many tiles of each zoom deeper than the map's draw
    /// (`DebugOverlayControlState.nearBuildingTileCounts`).
    private let nearBuildingTilesLabel = NSTextField(labelWithString: "Tiles of each zoom past the map's")
    private let nearBuildingTilesControl = NSSegmentedControl(labels: DebugOverlayControlState.nearBuildingTileCounts.map(String.init),
                                                              trackingMode: .selectOne,
                                                              target: nil,
                                                              action: nil)
    private let buildingCoverageView = DebugOverlayTileCoverageView()
    private let buildingTilesGroupLabel = NSTextField(labelWithString: "Building tiles")
    private let buildingListView = DebugOverlayTilesStatusListView()
    private let modelDepthBiasLabel = NSTextField(labelWithString: "")
    private let modelDepthBiasGraph = DebugOverlayZoomCurveView()
    private let modelDarknessLabel = NSTextField(labelWithString: "")
    private let modelDarknessSlider = NSSlider()
    private let modelsAbsentLabel = NSTextField(labelWithString: "No building models on this map")

    private let atmosphereGroupLabel = NSTextField(labelWithString: "Atmosphere")
    private let atmosphereEnabledLabel = NSTextField(labelWithString: "")
    private let atmosphereEnabledSwitch = NSSwitch()
    private let atmosphereColorLabel = NSTextField(labelWithString: "")
    private let atmosphereColorWell = NSColorWell(style: .default)
    private let atmosphereIntensityLabel = NSTextField(labelWithString: "")
    private let atmosphereIntensitySlider = NSSlider()
    private let atmosphereThicknessLabel = NSTextField(labelWithString: "")
    /// The halo's width over the zoom, on a graph like the air's curves.
    private let atmosphereThicknessGraph = DebugOverlayZoomCurveView()
    private let atmosphereSunInfluenceLabel = NSTextField(labelWithString: "")
    private let atmosphereSunInfluenceSlider = NSSlider()

    private let controlsGroupLabel = NSTextField(labelWithString: "Controls")
    private let axesLabel = NSTextField(labelWithString: "")
    private let axesSwitch = NSSwitch()
    private let tileLayersLabel = NSTextField(labelWithString: "")
    private let tileLayersSwitch = NSSwitch()
    private let tileGridLabel = NSTextField(labelWithString: "")
    private let tileGridSwitch = NSSwitch()
    private let tileGridDensityControl = NSSegmentedControl(labels: DebugOverlayHUDTextComposer.tileGridDensityTitles,
                                                            trackingMode: .selectOne,
                                                            target: nil,
                                                            action: nil)
    private let wireframeLabel = NSTextField(labelWithString: "")
    private let wireframeSwitch = NSSwitch()
    private let ringRulesGroupLabel = NSTextField(labelWithString: "Ring rules")
    /// One ring rule's editor: a card with the rule's name, and on it the
    /// drop picker, the distance slider, the line switch, the label switch,
    /// the raster picker and the terrain picker, each with its named row.
    /// Rebuilt when the number of rules changes.
    private struct RingRuleRow {
        let card: NSView
        let titleLabel: NSTextField
        let dropLabel: NSTextField
        let dropControl: NSSegmentedControl
        let distanceLabel: NSTextField
        let distanceSlider: NSSlider
        let linesLabel: NSTextField
        let linesSwitch: NSSwitch
        let labelsLabel: NSTextField
        let labelsSwitch: NSSwitch
        let rasterLabel: NSTextField
        let rasterControl: NSSegmentedControl
        /// The terrain the band's ground reads on the relief, so many
        /// zooms under its tiles (`FlatRingRule.terrainZoomDrop`).
        let terrainLabel: NSTextField
        let terrainControl: NSSegmentedControl
        /// The card first, so it is added under the rows.
        var views: [NSView] {
            [card, titleLabel, dropLabel, dropControl, distanceLabel, distanceSlider, linesLabel, linesSwitch, labelsLabel, labelsSwitch,
             rasterLabel, rasterControl, terrainLabel, terrainControl]
        }
    }
    private var ringRuleRows: [RingRuleRow] = []
    private let ringRulesAddButton = NSButton()
    private let ringRulesRemoveButton = NSButton()
    /// The rule sets by target zoom (`RingRuleSets`): the picker names
    /// each set by its zooms and chooses the one the rule rows edit, the
    /// slider moves the chosen set's first zoom between its neighbours.
    private let ringRuleSetControl = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let ringRuleSetFirstZoomLabel = NSTextField(labelWithString: "")
    private let ringRuleSetFirstZoomSlider = NSSlider()

    private let ringRuleSetsAddButton = NSButton()
    private let ringRuleSetsRemoveButton = NSButton()
    /// The sets as the editor shows them: any moved control emits the
    /// whole list.
    private var ringRuleSets = RingRuleSets.default
    private var selectedRingRuleSetIndex = 0

    /// The labels' reach by camera zoom (`LabelDistanceRules`), a group of
    /// its own: the picker names each rule by its zooms, and the rows
    /// below it edit the chosen rule.
    private let labelDistanceGroupLabel = NSTextField(labelWithString: "Label distance")
    private let labelDistanceRuleControl = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let labelDistanceRuleFirstZoomLabel = NSTextField(labelWithString: "")
    private let labelDistanceRuleFirstZoomSlider = NSSlider()
    private let labelDistanceRuleScaleLabel = NSTextField(labelWithString: "")
    private let labelDistanceRuleScaleSlider = NSSlider()
    private let labelDistanceRulesAddButton = NSButton()
    private let labelDistanceRulesRemoveButton = NSButton()
    private var labelDistanceRules = LabelDistanceRules.default
    private var selectedLabelDistanceRuleIndex = 0
    /// In multiples of the camera's distance to the point it looks at.
    /// The top of the range stands for no limit.
    private static let labelDistanceScaleRange: ClosedRange<Double> = 1...10
    /// The rules of the chosen set, which the rule rows edit.
    private var flatRingRules: FlatRingRules {
        get { ringRuleSets.sets[min(selectedRingRuleSetIndex, ringRuleSets.sets.count - 1)].rules }
        set { ringRuleSets.sets[min(selectedRingRuleSetIndex, ringRuleSets.sets.count - 1)].rules = newValue }
    }
    private let surfaceModeButton = NSButton()

    private var snapshot: DebugOverlayHUDSnapshot?
    private var isPanelEnabled = false
    /// The panel opens collapsed, its header alone over the map.
    private var isCollapsed = true
    private var shadowSettings: ImmersiveMapSettings.ShadowSettings
    private var sunDirection: SIMD3<Float>
    private var fogSettings: ImmersiveMapSettings.FogSettings
    private var atmosphereSettings: ImmersiveMapSettings.AtmosphereSettings
    private var globeLightSettings: ImmersiveMapSettings.GlobeLightSettings
    /// The models' depth bias as the map's settings have it, which the
    /// graph shows greyed on a map without a source of models.
    private var configuredModelDepthBias: ImmersiveMapZoomCurve
    /// The models' depth bias, nil on a map without a source of
    /// them.
    private var modelDepthBias: ImmersiveMapZoomCurve?
    /// How dark it is for the models.
    private var modelDarkness: Double
    private var plainGroundFogSettings: ImmersiveMapSettings.GroundFogSettings
    private var mountainGroundFogSettings: ImmersiveMapSettings.GroundFogSettings?
    /// Which air the Air group's controls show and edit: the mountains'
    /// while it is on and chosen, else the plain's.
    private var editsMountainAir = false
    /// The air the group edits (`editsMountainAir`), read and written by
    /// every control of the group.
    private var groundFogSettings: ImmersiveMapSettings.GroundFogSettings {
        get {
            editsMountainAir ? (mountainGroundFogSettings ?? plainGroundFogSettings) : plainGroundFogSettings
        }
        set {
            if editsMountainAir, mountainGroundFogSettings != nil {
                mountainGroundFogSettings = newValue
            } else {
                plainGroundFogSettings = newValue
            }
        }
    }
    private var groundFogHorizonColor: ImmersiveMapRGBCurve
    private var terrainSurroundingsSettings: ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings
    /// The camera zoom the fog's curves are read and edited at, from the
    /// frame snapshot.
    private var groundFogCameraZoom: Double = 0
    /// The host view's top safe-area inset; on macOS with a regular window title bar this is 0.
    var safeAreaTopInset: CGFloat = 0 {
        didSet {
            guard safeAreaTopInset != oldValue else { return }
            needsLayout = true
        }
    }
    private var tileTraceSnapshot = TileTraceRecorderSnapshot(isRecording: false, fileURL: nil)
    private var baseLabelTraceSnapshot = BaseLabelTraceRecorderSnapshot(isRecording: false, fileURL: nil)

    var onAxesEnabledChanged: ((Bool) -> Void)?
    var onTileLayersEnabledChanged: ((Bool) -> Void)?
    var onTileGridEnabledChanged: ((Bool) -> Void)?
    var onTileGridDensityChanged: ((Int) -> Void)?
    var onNearBuildingTileCountChanged: ((Int) -> Void)?
    var onWireframeEnabledChanged: ((Bool) -> Void)?
    /// The plane's ring rules, whole, on every edit.
    var onRingRuleSetsChanged: ((RingRuleSets) -> Void)?
    /// The content the selected tab shows, for the frame to build only
    /// that (`DebugOverlayHUDContentRequest`).
    var onShownContentChanged: ((DebugOverlayHUDContentRequest) -> Void)?

    var shownContent: DebugOverlayHUDContentRequest {
        switch selectedCategory {
        // A folded panel shows no building tile, and none is counted.
        case .all: isCollapsed ? DebugOverlayHUDContentRequest.all.subtracting(.buildings) : .all
        case .buildingModels: isCollapsed ? [] : .buildings
        case .stats: .stats
        case .tiles: .tiles
        case .relief, .occlusion: .relief
        case .labels, .light, .shadows, .sky, .globe, .air, .map, .export: []
        }
    }
    /// The labels' reach by camera zoom, on every edit.
    var onLabelDistanceRulesChanged: ((LabelDistanceRules) -> Void)?
    /// The building level of detail thresholds: the cut and the fade, in pixels.
    var onRoadLabelTilesEnabledChanged: ((Bool) -> Void)?
    var onBaseLabelBoundsEnabledChanged: ((Bool) -> Void)?
    var onRoadLabelBoundsEnabledChanged: ((Bool) -> Void)?
    /// The local detail's reach from the camera, in metres, on every drag.
    var onLocalLabelDistanceChanged: ((Float) -> Void)?
    /// The labels' shrink floor, on every drag.
    var onLabelMinimumScaleChanged: ((Float) -> Void)?
    /// The names' and the POIs' opacity curves, on every drag.
    var onLabelOpacityChanged: ((ImmersiveMapLabelOpacity) -> Void)?
    /// The hillshade's fade dragged to, metres from the eye by the zoom.
    var onHillshadeFadeChanged: ((GroundReliefHillshade.Fade) -> Void)?
    /// The hillshade's amounts dragged to.
    var onHillshadeAmountsChanged: ((GroundReliefHillshade.Amounts) -> Void)?
    /// The mountains' shadows switched on or off.
    var onReliefShadowsChanged: ((Bool) -> Void)?
    /// The occlusion of the sky as dragged, whole, on every edit.
    var onTerrainOcclusionChanged: ((ImmersiveMapTerrainOcclusion) -> Void)?
    /// Whether the map shows the occlusion alone.
    var onTerrainOcclusionDebugViewChanged: ((Bool) -> Void)?

    var onSurfaceModeSwitchRequested: (() -> Void)?
    var onTileTraceRecordingToggle: (() -> Void)?
    var onBaseLabelTraceRecordingToggle: (() -> Void)?
    var onShadowSettingsChanged: ((ImmersiveMapSettings.ShadowSettings) -> Void)?
    var onSunDirectionChanged: ((SIMD3<Float>) -> Void)?
    var onFogSettingsChanged: ((ImmersiveMapSettings.FogSettings) -> Void)?
    var onAtmosphereSettingsChanged: ((ImmersiveMapSettings.AtmosphereSettings) -> Void)?
    var onGlobeLightSettingsChanged: ((ImmersiveMapSettings.GlobeLightSettings) -> Void)?
    /// The models' depth bias dragged to.
    var onModelDepthBiasChanged: ((ImmersiveMapZoomCurve) -> Void)?
    /// The models' darkness dragged to.
    var onModelDarknessChanged: ((Double) -> Void)?
    var onGroundFogSettingsChanged: ((ImmersiveMapSettings.GroundFogSettings) -> Void)?
    /// The air over the mountains dragged to, nil when switched off.
    var onMountainGroundFogSettingsChanged: ((ImmersiveMapSettings.GroundFogSettings?) -> Void)?
    /// The Surroundings group dragged to.
    var onTerrainSurroundingsSettingsChanged: ((ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings) -> Void)?
    /// The ground fog group's reset: back to the values the app gave.
    var onGroundFogResetRequested: (() -> Void)?
    /// The Export tab's button: write the settings to a file.
    var onExportSettingsRequested: (() -> Void)?

    override var isFlipped: Bool { true }

    /// The panel over a map that runs with `settings`: every control
    /// starts from the map's own value, and the runtime hands over each
    /// change after that (`apply`).
    init(settings: ImmersiveMapSettings) {
        let style = settings.mapStyle.vectorTileStyle
        labelOpacity = style.labelOpacity
        terrainOcclusion = style.terrainOcclusion
        hillshadeFade = GroundReliefHillshade.Fade(style: style.hillshade)
        hillshadeStyle = style.hillshade
        shadowSettings = settings.scene.shadows
        sunDirection = settings.scene.light.direction
        fogSettings = settings.scene.fog
        atmosphereSettings = settings.scene.atmosphere
        globeLightSettings = settings.scene.globeLight
        configuredModelDepthBias = settings.modelArchive.depthBias
        modelDarkness = settings.scene.modelLighting.darkness
        plainGroundFogSettings = settings.scene.groundFog
        groundFogHorizonColor = settings.scene.fog.horizonColor
        terrainSurroundingsSettings = settings.tiles.groundRelief.surroundings
        super.init(frame: .zero)
        isHidden = true

        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.black.withAlphaComponent(Layout.backgroundAlpha).cgColor
        // Square corners: the panel is a rail attached to the window edge, and
        // a rounded corner there reads as a card that missed its margin.
        // masksToBounds stays, it is what keeps the scrolled column inside.
        containerView.layer?.masksToBounds = true
        addSubview(containerView)

        titleLabel.textColor = .white
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        containerView.addSubview(titleLabel)

        configureBorderlessButton(collapseButton)
        collapseButton.contentTintColor = .white
        collapseButton.target = self
        collapseButton.action = #selector(toggleCollapsed)
        containerView.addSubview(collapseButton)

        configureScrollView(scrollView, documentView: contentView)
        containerView.addSubview(scrollView)

        tabScrollView.drawsBackground = false
        tabScrollView.hasVerticalScroller = false
        tabScrollView.hasHorizontalScroller = false
        tabScrollView.horizontalScrollElasticity = .none
        tabScrollView.verticalScrollElasticity = .none
        tabScrollView.documentView = tabStripView
        containerView.addSubview(tabScrollView)
        tabButtons = DebugOverlayPanelCategory.allCases.map { category in
            let button = NSButton()
            configureActionButton(button, title: category.title, symbolName: nil, action: #selector(tabButtonTapped(_:)))
            button.tag = category.rawValue
            tabStripView.addSubview(button)
            return button
        }
        updateTabButtons()

        [statsGroupLabel, tilesGroupLabel, reliefGroupLabel, reliefLoadingGroupLabel, reliefMemoryGroupLabel, reliefTilesGroupLabel,
         surroundingsGroupLabel, baseLabelsGroupLabel, labelDistanceGroupLabel,
         lightGroupLabel, shadowsGroupLabel, hillshadeGroupLabel, occlusionGroupLabel, fogGroupLabel, groundFogGroupLabel,
         atmosphereGroupLabel, globeLightGroupLabel, modelsGroupLabel, buildingGeometryGroupLabel, buildingTilesGroupLabel,
         controlsGroupLabel, ringRulesGroupLabel,
         exportGroupLabel].forEach(configureGroupLabel)

        configureControlLabel(axesLabel, text: "Axes")
        configureControlLabel(tileLayersLabel, text: "Tile layers")
        configureControlLabel(tileGridLabel, text: "Tile grid")
        configureControlLabel(wireframeLabel, text: "Wireframe")
        configureControlLabel(roadLabelTilesLabel, text: "Road label tiles")
        configureControlLabel(baseLabelBoundsLabel, text: "Base label boxes")
        configureControlLabel(roadLabelBoundsLabel, text: "Road label boxes")
        configureControlLabel(localLabelDistanceLabel, text: "")
        configureControlLabel(labelMinimumScaleLabel, text: "")

        configureSlider(labelMinimumScaleSlider,
                        range: Self.labelMinimumScaleRange,
                        action: #selector(labelMinimumScaleSliderChanged))
        configureControlLabel(labelNamesOpacityLabel, text: "")
        configureControlLabel(labelPoisOpacityLabel, text: "")
        configureLabelOpacityGraph(labelNamesOpacityGraph, keyPath: \.names)
        configureLabelOpacityGraph(labelPoisOpacityGraph, keyPath: \.pois)
        configureSlider(localLabelDistanceSlider,
                        range: Self.localLabelDistanceRange,
                        action: #selector(localLabelDistanceSliderChanged))
        configureControlLabel(shadowsEnabledLabel, text: "Enabled")
        configureControlLabel(shadowStrengthLabel, text: "")
        configureControlLabel(shadowGraphHint,
                              text: "Click to add a point, drag to move it, double-click to remove it")
        shadowGraphHint.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        shadowGraphHint.textColor = NSColor.white.withAlphaComponent(0.55)
        configureControlLabel(shadowMapResolutionLabel, text: "Map px")
        configureControlLabel(shadowCoverageLabel, text: "")
        configureControlLabel(shadowFarCoverageLabel, text: "")
        configureControlLabel(shadowNormalOffsetLabel, text: "")
        configureControlLabel(shadowCasterHeightLabel, text: "")
        configureControlLabel(shadowSoftnessLabel, text: "")
        configureControlLabel(sunAzimuthLabel, text: "")
        configureControlLabel(sunElevationLabel, text: "")
        configureControlLabel(hillshadeFadeStartLabel, text: "")
        configureControlLabel(hillshadeFadeEndLabel, text: "")
        configureHillshadeFadeGraph(hillshadeFadeStartGraph, keyPath: \.startMeters)
        configureHillshadeFadeGraph(hillshadeFadeEndGraph, keyPath: \.endMeters)
        configureControlLabel(reliefShadowsLabel, text: "Mountain shadows")
        configureSwitch(reliefShadowsSwitch, action: #selector(reliefShadowsSwitchChanged))
        configureControlLabel(occlusionEnabledLabel, text: "Enabled")
        configureSwitch(occlusionEnabledSwitch, action: #selector(occlusionControlChanged))
        configureControlLabel(occlusionStrengthLabel, text: "")
        configureSlider(occlusionStrengthSlider, range: 0...1, action: #selector(occlusionStrengthSliderChanged))
        configureControlLabel(occlusionRadiusLabel, text: "")
        configureSlider(occlusionRadiusSlider, range: 0...1, action: #selector(occlusionControlChanged))
        configureControlLabel(occlusionDirectionsLabel, text: "Directions")
        configureControlLabel(occlusionResolutionLabel, text: "Resolution")
        for control in [occlusionDirectionsControl, occlusionResolutionControl] {
            control.controlSize = .small
            control.target = self
            control.action = #selector(occlusionControlChanged)
            refuseFocus(control)
        }
        configureControlLabel(occlusionDebugViewLabel, text: "Show AO only")
        configureSwitch(occlusionDebugViewSwitch, action: #selector(occlusionDebugViewSwitchChanged))
        updateOcclusionControls()
        configureControlLabel(hillshadeIntensityLabel, text: "")
        configureControlLabel(hillshadeShadowLabel, text: "")
        configureControlLabel(hillshadeHighlightLabel, text: "")
        for slider in [hillshadeIntensitySlider, hillshadeShadowSlider, hillshadeHighlightSlider] {
            configureSlider(slider, range: Self.hillshadeAmountRange, action: #selector(hillshadeAmountSliderChanged))
        }
        sunDialView.elevationRange = DebugOverlayShadowSettingsPlanner.elevationRange
        sunElevationView.elevationRange = DebugOverlayShadowSettingsPlanner.elevationRange
        sunDialView.onChange = { [weak self] azimuth, elevation in
            self?.publishSunDirection(azimuthDegrees: azimuth, elevationDegrees: elevation)
        }
        sunElevationView.onChange = { [weak self] elevation in
            guard let self else { return }
            publishSunDirection(azimuthDegrees: DebugOverlaySunAngles.angles(direction: sunDirection).azimuthDegrees,
                                elevationDegrees: elevation)
        }
        configureControlLabel(fogEnabledLabel, text: "Enabled")
        configureControlLabel(fogSkyColorLabel, text: "Sky colour")
        configureControlLabel(fogHorizonColorLabel, text: "Horizon colour")
        configureControlLabel(groundFogEnabledLabel, text: "Enabled")
        configureControlLabel(groundFogBuildingsLabel, text: "Veil buildings")
        configureControlLabel(groundFogSkyColorLabel, text: "Sky colour above the line")
        configureControlLabel(groundFogSeaLevelLabel, text: "Heights from sea level")
        configureControlLabel(groundFogBaseAltitudeLabel, text: "")
        configureControlLabel(groundFogDensityLabel, text: "")
        configureControlLabel(groundFogHeightLabel, text: "")
        configureControlLabel(groundFogStartLabel, text: "")
        configureControlLabel(groundFogSoftnessLabel, text: "")
        configureControlLabel(groundFogOpacityLabel, text: "")
        configureControlLabel(groundFogColorLabel, text: "Colour")
        configureControlLabel(globeLightEnabledLabel, text: "Enabled")
        configureControlLabel(globeLightLatitudeLabel, text: "")
        configureControlLabel(globeLightLongitudeLabel, text: "")
        configureSlider(globeLightLatitudeSlider,
                        range: DebugOverlayGlobeLightSettingsPlanner.subsolarLatitudeRange,
                        action: #selector(globeLightLatitudeSliderChanged))
        configureSlider(globeLightLongitudeSlider,
                        range: DebugOverlayGlobeLightSettingsPlanner.subsolarLongitudeRange,
                        action: #selector(globeLightLongitudeSliderChanged))
        configureControlLabel(globeLightStrengthLabel, text: "")
        configureControlLabel(globeLightSoftnessLabel, text: "")
        configureControlLabel(globeLightNightColorLabel, text: "Night colour")
        configureSwitch(globeLightEnabledSwitch, action: #selector(globeLightEnabledSwitchChanged))
        globeLightStrengthGraph.axes = DebugOverlayGlobeLightSettingsPlanner.strengthAxes
        globeLightStrengthGraph.valueText = DebugOverlayGlobeLightSettingsPlanner.strengthText
        globeLightStrengthGraph.onChange = { [weak self] curve in
            guard let self else { return }
            var settings = globeLightSettings
            settings.strength = curve
            publish(globeLightSettings: settings)
        }
        configureSlider(globeLightSoftnessSlider,
                        range: DebugOverlayGlobeLightSettingsPlanner.softnessRange,
                        action: #selector(globeLightSoftnessSliderChanged))
        configureColorWell(globeLightNightColorWell, action: #selector(globeLightNightColorWellChanged))
        configureControlLabel(modelDepthBiasLabel, text: "")
        configureControlLabel(modelsAbsentLabel, text: "No building models on this map")
        modelDepthBiasGraph.axes = DebugOverlayModelArchiveSettingsPlanner.depthBiasAxes
        modelDepthBiasGraph.valueText = DebugOverlayModelArchiveSettingsPlanner.depthBiasText
        modelDepthBiasGraph.onChange = { [weak self] curve in
            self?.publish(modelDepthBias: curve)
        }
        configureControlLabel(modelDarknessLabel, text: "")
        configureSlider(modelDarknessSlider,
                        range: DebugOverlayModelArchiveSettingsPlanner.darknessRange,
                        action: #selector(modelDarknessSliderChanged))
        configureControlLabel(atmosphereEnabledLabel, text: "Enabled")
        configureControlLabel(atmosphereColorLabel, text: "Colour")
        configureControlLabel(atmosphereIntensityLabel, text: "")
        configureControlLabel(atmosphereThicknessLabel, text: "")
        configureControlLabel(atmosphereSunInfluenceLabel, text: "")
        configureControlLabel(surroundingsRadiusLabel, text: "")
        configureControlLabel(surroundingsPlainLabel, text: "")
        configureControlLabel(surroundingsMountainsLabel, text: "")
        configureControlLabel(surroundingsSmoothingLabel, text: "")
        configureSlider(surroundingsRadiusSlider,
                        range: DebugOverlayTerrainSurroundingsSettingsPlanner.sampleRadiusRange,
                        action: #selector(surroundingsSliderChanged))
        configureSlider(surroundingsPlainSlider,
                        range: DebugOverlayTerrainSurroundingsSettingsPlanner.plainBelowRange,
                        action: #selector(surroundingsSliderChanged))
        configureSlider(surroundingsMountainsSlider,
                        range: DebugOverlayTerrainSurroundingsSettingsPlanner.mountainsAboveRange,
                        action: #selector(surroundingsSliderChanged))
        configureSlider(surroundingsSmoothingSlider,
                        range: DebugOverlayTerrainSurroundingsSettingsPlanner.smoothingHalfLifeRange,
                        action: #selector(surroundingsSliderChanged))

        configureSwitch(axesSwitch, action: #selector(axesSwitchChanged))
        configureSwitch(tileLayersSwitch, action: #selector(tileLayersSwitchChanged))
        configureSwitch(tileGridSwitch, action: #selector(tileGridSwitchChanged))
        configureSwitch(wireframeSwitch, action: #selector(wireframeSwitchChanged))
        configureSwitch(roadLabelTilesSwitch, action: #selector(roadLabelTilesSwitchChanged))
        configureSwitch(baseLabelBoundsSwitch, action: #selector(baseLabelBoundsSwitchChanged))
        configureSwitch(roadLabelBoundsSwitch, action: #selector(roadLabelBoundsSwitchChanged))
        configureSwitch(shadowsEnabledSwitch, action: #selector(shadowsEnabledSwitchChanged))
        configureSwitch(fogEnabledSwitch, action: #selector(fogEnabledSwitchChanged))
        configureSwitch(atmosphereEnabledSwitch, action: #selector(atmosphereEnabledSwitchChanged))
        configureSwitch(groundFogEnabledSwitch, action: #selector(groundFogEnabledSwitchChanged))
        configureControlLabel(groundFogMountainLabel, text: "Mountain air by terrain")
        configureSwitch(groundFogMountainSwitch, action: #selector(groundFogMountainSwitchChanged))
        refuseFocus(groundFogAirControl)
        groundFogAirControl.target = self
        groundFogAirControl.action = #selector(groundFogAirControlChanged)
        configureSwitch(groundFogBuildingsSwitch, action: #selector(groundFogBuildingsSwitchChanged))
        configureSwitch(groundFogSkyColorSwitch, action: #selector(groundFogSkyColorSwitchChanged))
        configureSwitch(groundFogSeaLevelSwitch, action: #selector(groundFogSeaLevelSwitchChanged))
        configureSlider(groundFogBaseAltitudeSlider,
                        range: DebugOverlayGroundFogSettingsPlanner.baseAltitudeRange,
                        action: #selector(groundFogBaseAltitudeSliderChanged))
        typealias FogPlanner = DebugOverlayGroundFogSettingsPlanner
        configureGroundFogGraph(groundFogDensityGraph,
                                axes: FogPlanner.densityAxes,
                                valueText: FogPlanner.densityText,
                                keyPath: \.densityPerKilometer)
        configureGroundFogGraph(groundFogHeightGraph,
                                axes: FogPlanner.heightAxes,
                                valueText: FogPlanner.metersText,
                                keyPath: \.heightMeters)
        configureGroundFogGraph(groundFogStartGraph,
                                axes: FogPlanner.startDistanceAxes,
                                valueText: FogPlanner.metersText,
                                keyPath: \.startDistanceMeters)
        configureGroundFogGraph(groundFogSoftnessGraph,
                                axes: FogPlanner.startSoftnessAxes,
                                valueText: FogPlanner.metersText,
                                keyPath: \.startSoftnessMeters)
        configureGroundFogGraph(groundFogOpacityGraph,
                                axes: FogPlanner.maximumOpacityAxes,
                                valueText: { String(format: "%.2f", $0) },
                                keyPath: \.maximumOpacity)
        configureControlLabel(groundFogGraphHint,
                              text: "Click to add a point, drag to move it, double-click to remove it")
        groundFogGraphHint.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        groundFogGraphHint.textColor = NSColor.white.withAlphaComponent(0.55)
        configureColorWell(groundFogColorWell, action: #selector(groundFogColorWellChanged))
        configureActionButton(groundFogResetButton,
                              title: "Reset to the app's values",
                              symbolName: "arrow.uturn.backward",
                              action: #selector(groundFogResetButtonTapped))
        configureActionButton(groundFogMountainPresetButton,
                              title: "Mountain air preset",
                              symbolName: "mountain.2",
                              action: #selector(groundFogMountainPresetButtonTapped))
        configureActionButton(exportButton,
                              title: "Export settings to a file",
                              symbolName: "square.and.arrow.up",
                              action: #selector(exportButtonTapped))
        configureControlLabel(exportStatusLabel,
                              text: "Writes the sky, fog, light, shadows and atmosphere as modifiers "
                                  + "and copies the file's path")
        exportStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        exportStatusLabel.textColor = NSColor.white.withAlphaComponent(0.7)
        exportStatusLabel.lineBreakMode = .byCharWrapping

        typealias ShadowPlanner = DebugOverlayShadowSettingsPlanner
        configureShadowGraph(shadowStrengthGraph,
                             axes: ShadowPlanner.strengthAxes,
                             valueText: { String(format: "%.2f", $0) },
                             keyPath: \.strength)
        configureShadowGraph(shadowCoverageGraph,
                             axes: ShadowPlanner.coverageAxes,
                             valueText: DebugOverlayValueText.meters,
                             keyPath: \.nearCoverageMeters)
        configureShadowGraph(shadowFarCoverageGraph,
                             axes: ShadowPlanner.coverageAxes,
                             valueText: DebugOverlayValueText.meters,
                             keyPath: \.farCoverageMeters)
        configureSlider(shadowNormalOffsetSlider,
                        range: DebugOverlayShadowSettingsPlanner.normalOffsetRange,
                        action: #selector(shadowNormalOffsetSliderChanged))
        configureSlider(shadowCasterHeightSlider,
                        range: DebugOverlayShadowSettingsPlanner.casterHeightRange,
                        action: #selector(shadowCasterHeightSliderChanged))
        configureSlider(shadowSoftnessSlider,
                        range: DebugOverlayShadowSettingsPlanner.softnessRange,
                        action: #selector(shadowSoftnessSliderChanged))
        configureColorWell(fogSkyColorWell, action: #selector(fogSkyColorWellChanged))
        configureColorWell(fogHorizonColorWell, action: #selector(fogHorizonColorWellChanged))
        configureSlider(atmosphereIntensitySlider,
                        range: DebugOverlayAtmosphereSettingsPlanner.intensityRange,
                        action: #selector(atmosphereIntensitySliderChanged))
        atmosphereThicknessGraph.axes = DebugOverlayAtmosphereSettingsPlanner.thicknessAxes
        atmosphereThicknessGraph.valueText = DebugOverlayAtmosphereSettingsPlanner.thicknessText
        atmosphereThicknessGraph.onChange = { [weak self] curve in
            guard let self else { return }
            var settings = atmosphereSettings
            settings.thickness = curve
            publish(atmosphereSettings: settings)
        }
        configureSlider(atmosphereSunInfluenceSlider,
                        range: DebugOverlayAtmosphereSettingsPlanner.sunInfluenceRange,
                        action: #selector(atmosphereSunInfluenceSliderChanged))
        configureColorWell(atmosphereColorWell, action: #selector(atmosphereColorWellChanged))

        refuseFocus(tileGridDensityControl)
        refuseFocus(nearBuildingTilesControl)
        configureControlLabel(nearBuildingTilesLabel, text: "Tiles of each zoom past the map's")
        nearBuildingTilesControl.target = self
        nearBuildingTilesControl.action = #selector(nearBuildingTilesControlChanged)
        refuseFocus(shadowMapResolutionControl)
        tileGridDensityControl.target = self
        tileGridDensityControl.action = #selector(tileGridDensityControlChanged)
        tileGridDensityControl.selectedSegment = DebugOverlayHUDTextComposer.tileGridDensityIndex(for: DebugTileGridDensity.standard)
        shadowMapResolutionControl.target = self
        shadowMapResolutionControl.action = #selector(shadowMapResolutionControlChanged)

        configureActionButton(surfaceModeButton,
                              title: "Switch globe / flat",
                              symbolName: "arrow.triangle.2.circlepath",
                              action: #selector(surfaceModeButtonTapped))
        ringRuleSetControl.segmentStyle = .rounded
        ringRuleSetControl.target = self
        ringRuleSetControl.action = #selector(ringRuleSetControlChanged)
        configureControlLabel(ringRuleSetFirstZoomLabel, text: "")
        configureSlider(ringRuleSetFirstZoomSlider,
                        range: Double(RingRuleSets.zoomRange.lowerBound) ... Double(RingRuleSets.zoomRange.upperBound),
                        action: #selector(ringRuleSetFirstZoomSliderChanged))
        configureControlLabel(labelDistanceRuleFirstZoomLabel, text: "")
        configureSlider(labelDistanceRuleFirstZoomSlider,
                        range: Double(LabelDistanceRules.zoomRange.lowerBound) ... Double(LabelDistanceRules.zoomRange.upperBound),
                        action: #selector(labelDistanceRuleFirstZoomSliderChanged))
        configureControlLabel(labelDistanceRuleScaleLabel, text: "")
        configureSlider(labelDistanceRuleScaleSlider,
                        range: Self.labelDistanceScaleRange,
                        action: #selector(labelDistanceRuleScaleSliderChanged))
        labelDistanceRuleControl.segmentStyle = .rounded
        labelDistanceRuleControl.target = self
        labelDistanceRuleControl.action = #selector(labelDistanceRuleControlChanged)
        configureActionButton(labelDistanceRulesAddButton,
                              title: "Split the label distance rule at a zoom",
                              symbolName: "plus.square.on.square",
                              action: #selector(labelDistanceRulesAddButtonTapped))
        configureActionButton(labelDistanceRulesRemoveButton,
                              title: "Remove this label distance rule",
                              symbolName: "minus.square",
                              action: #selector(labelDistanceRulesRemoveButtonTapped))
        configureActionButton(ringRuleSetsAddButton,
                              title: "Split the rule set at a zoom",
                              symbolName: "plus.square.on.square",
                              action: #selector(ringRuleSetsAddButtonTapped))
        configureActionButton(ringRuleSetsRemoveButton,
                              title: "Remove this rule set",
                              symbolName: "minus.square",
                              action: #selector(ringRuleSetsRemoveButtonTapped))
        configureActionButton(ringRulesAddButton,
                              title: "Add ring rule",
                              symbolName: "plus.circle",
                              action: #selector(ringRulesAddButtonTapped))
        configureActionButton(ringRulesRemoveButton,
                              title: "Remove last ring rule",
                              symbolName: "minus.circle",
                              action: #selector(ringRulesRemoveButtonTapped))
        configureActionButton(tileTraceButton,
                              title: "",
                              symbolName: nil,
                              action: #selector(tileTraceButtonTapped))
        configureStatusLabel(tileTraceStatusLabel)
        configureActionButton(tileTraceCopyButton,
                              title: "Copy path",
                              symbolName: "doc.on.doc",
                              action: #selector(tileTraceCopyButtonTapped))
        configureActionButton(baseLabelTraceButton,
                              title: "",
                              symbolName: nil,
                              action: #selector(baseLabelTraceButtonTapped))
        configureStatusLabel(baseLabelTraceStatusLabel)

        [zoomLabel, latLonLabel, diagnosticsLabel, tilesStatusLabel, reliefStatusLabel,
         reliefLoadingLabel, reliefMemoryLabel, reliefTilesCountLabel, surroundingsStatusLabel,
         occlusionStatusLabel, buildingGeometryLabel].forEach { label in
            label.textColor = .white
        }

        scrolledSubviews.forEach(contentView.addSubview)
        rebuildRingRuleRows()

        updateCollapseButtonImage()
        updateTileTraceControl()
        updateBaseLabelTraceControl()
        updateShadowControls()
        updateFogControls()
        updateGroundFogControls()
        updateAtmosphereControls()
        updateTerrainSurroundingsControls()
        updateVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Everything that scrolls, in the order it is laid out.
    private var scrolledSubviews: [NSView] {
        [statsGroupLabel, zoomLabel, latLonLabel, diagnosticsLabel,
         baseLabelsGroupLabel, baseLabelTraceButton, baseLabelTraceStatusLabel,
         roadLabelTilesLabel, roadLabelTilesSwitch,
         baseLabelBoundsLabel, baseLabelBoundsSwitch,
         roadLabelBoundsLabel, roadLabelBoundsSwitch,
         localLabelDistanceLabel, localLabelDistanceSlider,
         labelMinimumScaleLabel, labelMinimumScaleSlider,
         labelNamesOpacityLabel, labelNamesOpacityGraph,
         labelPoisOpacityLabel, labelPoisOpacityGraph,
         shadowsGroupLabel, shadowsEnabledLabel, shadowsEnabledSwitch,
         shadowGraphHint,
         shadowStrengthLabel, shadowStrengthGraph,
         shadowMapResolutionLabel, shadowMapResolutionControl,
         shadowCoverageLabel, shadowCoverageGraph,
         shadowFarCoverageLabel, shadowFarCoverageGraph,
         shadowNormalOffsetLabel, shadowNormalOffsetSlider,
         shadowCasterHeightLabel, shadowCasterHeightSlider,
         shadowSoftnessLabel, shadowSoftnessSlider,
         hillshadeGroupLabel,
         lightGroupLabel,
         sunDialView, sunElevationView,
         sunAzimuthLabel, sunElevationLabel,
         hillshadeFadeStartLabel, hillshadeFadeStartGraph,
         hillshadeFadeEndLabel, hillshadeFadeEndGraph,
         hillshadeIntensityLabel, hillshadeIntensitySlider,
         hillshadeShadowLabel, hillshadeShadowSlider,
         hillshadeHighlightLabel, hillshadeHighlightSlider,
         reliefShadowsLabel, reliefShadowsSwitch,
         occlusionGroupLabel, occlusionEnabledLabel, occlusionEnabledSwitch,
         occlusionStrengthLabel, occlusionStrengthSlider,
         occlusionRadiusLabel, occlusionRadiusSlider,
         occlusionDirectionsLabel, occlusionDirectionsControl,
         occlusionResolutionLabel, occlusionResolutionControl,
         occlusionDebugViewLabel, occlusionDebugViewSwitch, occlusionStatusLabel,
         fogGroupLabel, fogEnabledLabel, fogEnabledSwitch,
         fogSkyColorLabel, fogSkyColorWell,
         fogHorizonColorLabel, fogHorizonColorWell,
         groundFogGroupLabel, groundFogEnabledLabel, groundFogEnabledSwitch,
         groundFogMountainLabel, groundFogMountainSwitch, groundFogAirControl,
         groundFogBuildingsLabel, groundFogBuildingsSwitch,
         groundFogSkyColorLabel, groundFogSkyColorSwitch,
         groundFogSeaLevelLabel, groundFogSeaLevelSwitch,
         groundFogBaseAltitudeLabel, groundFogBaseAltitudeSlider,
         groundFogGraphHint,
         groundFogDensityLabel, groundFogDensityGraph,
         groundFogHeightLabel, groundFogHeightGraph,
         groundFogStartLabel, groundFogStartGraph,
         groundFogSoftnessLabel, groundFogSoftnessGraph,
         groundFogOpacityLabel, groundFogOpacityGraph,
         groundFogColorLabel, groundFogColorWell,
         groundFogMountainPresetButton,
         groundFogResetButton,
         exportGroupLabel, exportButton, exportStatusLabel,
         globeLightGroupLabel, globeLightEnabledLabel, globeLightEnabledSwitch,
         globeLightLatitudeLabel, globeLightLatitudeSlider,
         globeLightLongitudeLabel, globeLightLongitudeSlider,
         globeLightStrengthLabel, globeLightStrengthGraph,
         globeLightSoftnessLabel, globeLightSoftnessSlider,
         globeLightNightColorLabel, globeLightNightColorWell,
         modelsGroupLabel, modelDepthBiasLabel, modelDepthBiasGraph,
         modelDarknessLabel, modelDarknessSlider, modelsAbsentLabel,
         atmosphereGroupLabel, atmosphereEnabledLabel, atmosphereEnabledSwitch,
         atmosphereColorLabel, atmosphereColorWell,
         atmosphereIntensityLabel, atmosphereIntensitySlider,
         atmosphereThicknessLabel, atmosphereThicknessGraph,
         atmosphereSunInfluenceLabel, atmosphereSunInfluenceSlider,
         controlsGroupLabel, axesLabel, axesSwitch, tileLayersLabel, tileLayersSwitch,
         tileGridLabel, tileGridSwitch, tileGridDensityControl,
         wireframeLabel, wireframeSwitch,
         ringRulesGroupLabel, ringRuleSetControl, ringRuleSetFirstZoomLabel, ringRuleSetFirstZoomSlider,
         labelDistanceGroupLabel, labelDistanceRuleControl,
         labelDistanceRuleFirstZoomLabel, labelDistanceRuleFirstZoomSlider,
         labelDistanceRuleScaleLabel, labelDistanceRuleScaleSlider,
         labelDistanceRulesAddButton, labelDistanceRulesRemoveButton,
         ringRuleSetsAddButton, ringRuleSetsRemoveButton,
         ringRulesAddButton, ringRulesRemoveButton,
         surfaceModeButton,
         buildingGeometryGroupLabel, buildingGeometryLabel, nearBuildingTilesLabel, nearBuildingTilesControl, buildingCoverageView, buildingTilesGroupLabel, buildingListView,
         reliefGroupLabel, reliefStatusLabel,
         reliefLoadingGroupLabel, reliefLoadingLabel,
         reliefMemoryGroupLabel, reliefMemoryLabel,
         reliefTilesGroupLabel, reliefTilesCountLabel, reliefCoverageView, reliefListView,
         surroundingsGroupLabel, surroundingsStatusLabel, surroundingsRadiusLabel, surroundingsRadiusSlider,
         surroundingsPlainLabel, surroundingsPlainSlider,
         surroundingsMountainsLabel, surroundingsMountainsSlider,
         surroundingsSmoothingLabel, surroundingsSmoothingSlider,
         tilesGroupLabel, tileTraceButton, tileTraceCopyButton, tileTraceStatusLabel, tilesStatusLabel, tileCoverageView,
         tilesStatusListView]
    }

    // MARK: - Public API (matches the UIKit version)

    func apply(snapshot: DebugOverlayHUDSnapshot?) {
        guard self.snapshot != snapshot else {
            return
        }

        self.snapshot = snapshot
        if let viewAzimuth = snapshot?.viewAzimuthDegrees {
            // The sky from above turns with the view.
            sunDialView.viewAzimuthDegrees = viewAzimuth
        }
        if let zoom = snapshot?.cameraZoom, zoom != groundFogCameraZoom {
            // The graphs mark the camera's zoom, and the titles, the
            // sliders and the colour wells read the curves there: the
            // air's, the sky's, the atmosphere's, the globe light's, the
            // shadows', the hillshade's and the occlusion's.
            groundFogCameraZoom = zoom
            updateGroundFogControls()
            updateFogControls()
            updateAtmosphereControls()
            updateGlobeLightControls()
            updateModelControls()
            updateShadowControls()
            updateHillshadeFadeControls()
            updateHillshadeAmountControls()
            updateOcclusionControls()
            updateLabelOpacityControls()
        }
        updateText()
        updateVisibility()
        needsLayout = true
    }

    func apply(isDebugPanelEnabled: Bool,
               controls: DebugOverlayControlSnapshot) {
        isPanelEnabled = isDebugPanelEnabled
        axesSwitch.state = controls.axesEnabled ? .on : .off
        tileLayersSwitch.state = controls.tileLayersEnabled ? .on : .off
        tileGridSwitch.state = controls.tileGridEnabled ? .on : .off
        tileGridDensityControl.selectedSegment = DebugOverlayHUDTextComposer.tileGridDensityIndex(for: controls.tileGridDensity)
        nearBuildingTilesControl.selectedSegment = DebugOverlayControlState.nearBuildingTileCounts.firstIndex(of: controls.nearBuildingTileCount) ?? -1
        wireframeSwitch.state = controls.wireframeEnabled ? .on : .off
        ringRuleSets = controls.ringRuleSets
        selectedRingRuleSetIndex = min(selectedRingRuleSetIndex, ringRuleSets.sets.count - 1)
        updateRingRuleSetControls()
        if ringRuleRows.count != flatRingRules.rules.count {
            rebuildRingRuleRows()
        }
        updateRingRuleRows()
        labelDistanceRules = controls.labelDistanceRules
        selectedLabelDistanceRuleIndex = min(selectedLabelDistanceRuleIndex, labelDistanceRules.rules.count - 1)
        updateLabelDistanceRuleControls()
        roadLabelTilesSwitch.state = controls.roadLabelTilesEnabled ? .on : .off
        baseLabelBoundsSwitch.state = controls.baseLabelBoundsEnabled ? .on : .off
        roadLabelBoundsSwitch.state = controls.roadLabelBoundsEnabled ? .on : .off
        updateVisibility()
        needsLayout = true
    }

    // MARK: - Ring rules

    /// One editor row per rule, in the scrolled content next to the other
    /// controls. The old rows leave the view; the values follow in
    /// `updateRingRuleRows`.
    private func rebuildRingRuleRows() {
        for row in ringRuleRows {
            row.views.forEach { $0.removeFromSuperview() }
        }
        ringRuleRows = flatRingRules.rules.indices.map { _ in
            let card = NSView()
            card.wantsLayer = true
            card.layer?.backgroundColor = NSColor.white.withAlphaComponent(Layout.ruleCardAlpha).cgColor
            card.layer?.cornerRadius = Layout.ruleCardCornerRadius
            let titleLabel = NSTextField(labelWithString: "")
            configureRuleCardTitle(titleLabel)
            let dropLabel = NSTextField(labelWithString: "")
            configureControlLabel(dropLabel, text: "")
            let dropControl = NSSegmentedControl(labels: FlatRingRules.zoomDropRange.map(String.init),
                                                 trackingMode: .selectOne,
                                                 target: self,
                                                 action: #selector(ringRuleDropControlChanged(_:)))
            refuseFocus(dropControl)
            let distanceLabel = NSTextField(labelWithString: "")
            configureControlLabel(distanceLabel, text: "")
            let distanceSlider = NSSlider()
            configureSlider(distanceSlider, range: Self.ringRuleSliderRange, action: #selector(ringRuleDistanceSliderChanged(_:)))
            let linesLabel = NSTextField(labelWithString: "")
            configureControlLabel(linesLabel, text: "")
            let linesSwitch = NSSwitch()
            linesSwitch.target = self
            linesSwitch.action = #selector(ringRuleLinesSwitchChanged(_:))
            refuseFocus(linesSwitch)
            let labelsLabel = NSTextField(labelWithString: "")
            configureControlLabel(labelsLabel, text: "")
            let labelsSwitch = NSSwitch()
            labelsSwitch.target = self
            labelsSwitch.action = #selector(ringRuleLabelsSwitchChanged(_:))
            refuseFocus(labelsSwitch)
            let rasterLabel = NSTextField(labelWithString: "")
            configureControlLabel(rasterLabel, text: "")
            let rasterControl = NSSegmentedControl(labels: Self.ringRuleRasterChoiceTitles,
                                                   trackingMode: .selectOne,
                                                   target: self,
                                                   action: #selector(ringRuleRasterControlChanged(_:)))
            refuseFocus(rasterControl)
            let terrainLabel = NSTextField(labelWithString: "")
            configureControlLabel(terrainLabel, text: "")
            let terrainControl = NSSegmentedControl(labels: FlatRingRules.terrainZoomDropRange.map(String.init),
                                                    trackingMode: .selectOne,
                                                    target: self,
                                                    action: #selector(ringRuleTerrainControlChanged(_:)))
            refuseFocus(terrainControl)
            return RingRuleRow(card: card, titleLabel: titleLabel,
                                dropLabel: dropLabel, dropControl: dropControl,
                                distanceLabel: distanceLabel, distanceSlider: distanceSlider,
                                linesLabel: linesLabel, linesSwitch: linesSwitch,
                                labelsLabel: labelsLabel, labelsSwitch: labelsSwitch,
                                rasterLabel: rasterLabel, rasterControl: rasterControl,
                                terrainLabel: terrainLabel, terrainControl: terrainControl)
        }
        for row in ringRuleRows {
            row.views.forEach(contentView.addSubview)
        }
        needsLayout = true
    }

    private func updateRingRuleRows() {
        for (index, (row, rule)) in zip(ringRuleRows, flatRingRules.rules).enumerated() {
            row.titleLabel.stringValue = Self.ringRuleCardTitle(index: index)
            row.dropLabel.stringValue = Self.ringRuleDropTitle
            row.dropControl.selectedSegment = rule.zoomDrop - FlatRingRules.zoomDropRange.lowerBound
            row.distanceSlider.doubleValue = Self.ringRuleSliderValue(distance: rule.distance)
            row.distanceLabel.stringValue = Self.ringRuleDistanceTitle(distance: rule.distance)
            row.linesLabel.stringValue = Self.ringRuleLinesTitle
            row.linesSwitch.state = rule.drawsLines ? .on : .off
            row.labelsLabel.stringValue = Self.ringRuleLabelsTitle
            row.labelsSwitch.state = rule.drawsLabels ? .on : .off
            row.rasterLabel.stringValue = Self.ringRuleRasterTitle
            row.rasterControl.selectedSegment = Self.ringRuleRasterChoiceIndex(rasterSize: rule.rasterSize)
            row.terrainLabel.stringValue = Self.ringRuleTerrainTitle(drop: rule.terrainZoomDrop)
            row.terrainControl.selectedSegment = rule.terrainZoomDrop - FlatRingRules.terrainZoomDropRange.lowerBound
        }
        ringRulesRemoveButton.isEnabled = flatRingRules.rules.count > 1
    }

    /// The card's name: the rule's number, the rows under it name no rule.
    static func ringRuleCardTitle(index: Int) -> String {
        "Rule \(index + 1)"
    }

    static let ringRuleDropTitle = "Zoom drop"

    static func ringRuleDistanceTitle(distance: Int) -> String {
        "To ring \(distance) from the look-at tile"
    }

    /// The distance slider runs on the square root of the ring number, so
    /// the first rings, where one step matters, take most of its travel.
    static let ringRuleSliderRange: ClosedRange<Double> = 0 ... Double(FlatRingRules.distanceRange.upperBound).squareRoot()

    static func ringRuleSliderValue(distance: Int) -> Double {
        Double(max(distance, 0)).squareRoot()
    }

    static func ringRuleDistance(sliderValue: Double) -> Int {
        let distance = Int((sliderValue * sliderValue).rounded())
        return min(max(distance, FlatRingRules.distanceRange.lowerBound), FlatRingRules.distanceRange.upperBound)
    }

    static let ringRuleLinesTitle = "Draw lines"

    @objc private func ringRuleLinesSwitchChanged(_ sender: NSSwitch) {
        guard let index = ringRuleRows.firstIndex(where: { $0.linesSwitch === sender }),
              index < flatRingRules.rules.count else { return }
        flatRingRules.rules[index].drawsLines = sender.state == .on
        onRingRuleSetsChanged?(ringRuleSets)
    }

    static let ringRuleLabelsTitle = "Draw labels"

    @objc private func ringRuleLabelsSwitchChanged(_ sender: NSSwitch) {
        guard let index = ringRuleRows.firstIndex(where: { $0.labelsSwitch === sender }),
              index < flatRingRules.rules.count else { return }
        flatRingRules.rules[index].drawsLabels = sender.state == .on
        onRingRuleSetsChanged?(ringRuleSets)
    }

    static let ringRuleRasterTitle = "Ground from a texture"

    /// The raster picker's choices: geometry, then every texture edge
    /// (`FlatRingRules.rasterSizes`).
    static let ringRuleRasterChoiceTitles = ["Off"] + FlatRingRules.rasterSizes.map(String.init)

    static func ringRuleRasterChoiceIndex(rasterSize: Int?) -> Int {
        guard let rasterSize, let index = FlatRingRules.rasterSizes.firstIndex(of: rasterSize) else { return 0 }
        return index + 1
    }

    static func ringRuleRasterSize(choiceIndex: Int) -> Int? {
        FlatRingRules.rasterSizes.indices.contains(choiceIndex - 1) ? FlatRingRules.rasterSizes[choiceIndex - 1] : nil
    }

    @objc private func ringRuleRasterControlChanged(_ sender: NSSegmentedControl) {
        guard let index = ringRuleRows.firstIndex(where: { $0.rasterControl === sender }),
              index < flatRingRules.rules.count else { return }
        flatRingRules.rules[index].rasterSize = Self.ringRuleRasterSize(choiceIndex: sender.selectedSegment)
        onRingRuleSetsChanged?(ringRuleSets)
    }

    /// The terrain's title names the zooms under the band's tiles: 0 is
    /// the tiles' own terrain, the finest the source has.
    static func ringRuleTerrainTitle(drop: Int) -> String {
        drop == 0 ? "Terrain of the tiles' own zoom" : "Terrain \(drop) zooms coarser"
    }

    @objc private func ringRuleTerrainControlChanged(_ sender: NSSegmentedControl) {
        guard let index = ringRuleRows.firstIndex(where: { $0.terrainControl === sender }),
              index < flatRingRules.rules.count else { return }
        flatRingRules.rules[index].terrainZoomDrop = sender.selectedSegment + FlatRingRules.terrainZoomDropRange.lowerBound
        ringRuleRows[index].terrainLabel.stringValue = Self.ringRuleTerrainTitle(drop: flatRingRules.rules[index].terrainZoomDrop)
        onRingRuleSetsChanged?(ringRuleSets)
    }

    @objc private func ringRuleDropControlChanged(_ sender: NSSegmentedControl) {
        guard let index = ringRuleRows.firstIndex(where: { $0.dropControl === sender }),
              index < flatRingRules.rules.count else { return }
        flatRingRules.rules[index].zoomDrop = sender.selectedSegment + FlatRingRules.zoomDropRange.lowerBound
        onRingRuleSetsChanged?(ringRuleSets)
    }

    @objc private func ringRuleDistanceSliderChanged(_ sender: NSSlider) {
        guard let index = ringRuleRows.firstIndex(where: { $0.distanceSlider === sender }),
              index < flatRingRules.rules.count else { return }
        let distance = Self.ringRuleDistance(sliderValue: sender.doubleValue)
        guard flatRingRules.rules[index].distance != distance else { return }
        flatRingRules.rules[index].distance = distance
        ringRuleRows[index].distanceLabel.stringValue = Self.ringRuleDistanceTitle(distance: distance)
        onRingRuleSetsChanged?(ringRuleSets)
    }

    // MARK: - Rule sets

    /// A set's name in the picker: its zooms.
    static func ringRuleSetTitle(sets: RingRuleSets, index: Int) -> String {
        let first = sets.sets[index].firstZoom
        guard let last = sets.lastZoom(ofSetAt: index) else { return "z\(first)+" }
        return last == first ? "z\(first)" : "z\(first)\u{2013}\(last)"
    }

    static func ringRuleSetFirstZoomTitle(firstZoom: Int) -> String {
        "Rule set: starts at zoom \(firstZoom)"
    }

    /// The first zooms the set at `index` can take without passing a
    /// neighbour. The first set always starts at zoom 0.
    static func ringRuleSetFirstZoomLimits(sets: RingRuleSets, index: Int) -> ClosedRange<Int>? {
        guard index > 0, sets.sets.indices.contains(index) else { return nil }
        let lower = sets.sets[index - 1].firstZoom + 1
        let upper = sets.sets.indices.contains(index + 1) ? sets.sets[index + 1].firstZoom - 1 : RingRuleSets.zoomRange.upperBound
        return lower <= upper ? lower ... upper : nil
    }

    private func updateRingRuleSetControls() {
        ringRuleSetControl.segmentCount = ringRuleSets.sets.count
        for index in ringRuleSets.sets.indices {
            ringRuleSetControl.setLabel(Self.ringRuleSetTitle(sets: ringRuleSets, index: index), forSegment: index)
        }
        ringRuleSetControl.selectedSegment = selectedRingRuleSetIndex
        let firstZoom = ringRuleSets.sets[selectedRingRuleSetIndex].firstZoom
        ringRuleSetFirstZoomSlider.doubleValue = Double(firstZoom)
        ringRuleSetFirstZoomSlider.isEnabled = Self.ringRuleSetFirstZoomLimits(sets: ringRuleSets, index: selectedRingRuleSetIndex) != nil
        ringRuleSetFirstZoomLabel.stringValue = Self.ringRuleSetFirstZoomTitle(firstZoom: firstZoom)
        ringRuleSetsRemoveButton.isEnabled = ringRuleSets.sets.count > 1
        needsLayout = true
    }

    private func showSelectedRingRuleSet() {
        updateRingRuleSetControls()
        if ringRuleRows.count != flatRingRules.rules.count {
            rebuildRingRuleRows()
        }
        updateRingRuleRows()
    }

    @objc private func ringRuleSetControlChanged() {
        guard ringRuleSets.sets.indices.contains(ringRuleSetControl.selectedSegment) else { return }
        selectedRingRuleSetIndex = ringRuleSetControl.selectedSegment
        showSelectedRingRuleSet()
    }

    @objc private func ringRuleSetFirstZoomSliderChanged() {
        guard let limits = Self.ringRuleSetFirstZoomLimits(sets: ringRuleSets, index: selectedRingRuleSetIndex) else {
            updateRingRuleSetControls()
            return
        }
        let wanted = Int(ringRuleSetFirstZoomSlider.doubleValue.rounded())
        let firstZoom = min(max(wanted, limits.lowerBound), limits.upperBound)
        guard ringRuleSets.sets[selectedRingRuleSetIndex].firstZoom != firstZoom else {
            updateRingRuleSetControls()
            return
        }
        ringRuleSets.sets[selectedRingRuleSetIndex].firstZoom = firstZoom
        updateRingRuleSetControls()
        onRingRuleSetsChanged?(ringRuleSets)
    }

    // MARK: - Label distance rules

    static func labelDistanceRuleTitle(rules: LabelDistanceRules, index: Int) -> String {
        let first = rules.rules[index].firstZoom
        guard let last = rules.lastZoom(ofRuleAt: index) else { return "z\(first)+" }
        return last == first ? "z\(first)" : "z\(first)\u{2013}\(last)"
    }

    /// The first zooms the rule at `index` can take without passing a
    /// neighbour. The first rule always starts at zoom 0.
    static func labelDistanceRuleFirstZoomLimits(rules: LabelDistanceRules, index: Int) -> ClosedRange<Int>? {
        guard index > 0, rules.rules.indices.contains(index) else { return nil }
        let lower = rules.rules[index - 1].firstZoom + 1
        let upper = rules.rules.indices.contains(index + 1) ? rules.rules[index + 1].firstZoom - 1
                                                             : LabelDistanceRules.zoomRange.upperBound
        return lower <= upper ? lower ... upper : nil
    }

    private static func labelDistanceScaleTitle(_ scale: Float) -> String {
        scale.isFinite ? "Distance \(String(format: "%.2f", scale))x" : "Distance off"
    }

    private func updateLabelDistanceRuleControls() {
        labelDistanceRuleControl.segmentCount = labelDistanceRules.rules.count
        for index in labelDistanceRules.rules.indices {
            labelDistanceRuleControl.setLabel(Self.labelDistanceRuleTitle(rules: labelDistanceRules, index: index),
                                              forSegment: index)
        }
        labelDistanceRuleControl.selectedSegment = selectedLabelDistanceRuleIndex
        let rule = labelDistanceRules.rules[selectedLabelDistanceRuleIndex]
        labelDistanceRuleFirstZoomSlider.doubleValue = Double(rule.firstZoom)
        labelDistanceRuleFirstZoomSlider.isEnabled = Self.labelDistanceRuleFirstZoomLimits(rules: labelDistanceRules,
                                                                                           index: selectedLabelDistanceRuleIndex) != nil
        labelDistanceRuleFirstZoomLabel.stringValue = "Rule: starts at zoom \(rule.firstZoom)"
        let range = Self.labelDistanceScaleRange
        labelDistanceRuleScaleSlider.doubleValue = rule.scale.isFinite
            ? min(max(Double(rule.scale), range.lowerBound), range.upperBound)
            : range.upperBound
        labelDistanceRuleScaleLabel.stringValue = Self.labelDistanceScaleTitle(rule.scale)
        labelDistanceRulesRemoveButton.isEnabled = labelDistanceRules.rules.count > 1
        needsLayout = true
    }

    @objc private func labelDistanceRuleControlChanged() {
        guard labelDistanceRules.rules.indices.contains(labelDistanceRuleControl.selectedSegment) else { return }
        selectedLabelDistanceRuleIndex = labelDistanceRuleControl.selectedSegment
        updateLabelDistanceRuleControls()
    }

    @objc private func labelDistanceRuleFirstZoomSliderChanged() {
        guard let limits = Self.labelDistanceRuleFirstZoomLimits(rules: labelDistanceRules,
                                                                 index: selectedLabelDistanceRuleIndex) else {
            updateLabelDistanceRuleControls()
            return
        }
        let wanted = Int(labelDistanceRuleFirstZoomSlider.doubleValue.rounded())
        let firstZoom = min(max(wanted, limits.lowerBound), limits.upperBound)
        guard labelDistanceRules.rules[selectedLabelDistanceRuleIndex].firstZoom != firstZoom else {
            updateLabelDistanceRuleControls()
            return
        }
        labelDistanceRules.rules[selectedLabelDistanceRuleIndex].firstZoom = firstZoom
        updateLabelDistanceRuleControls()
        onLabelDistanceRulesChanged?(labelDistanceRules)
    }

    @objc private func labelDistanceRuleScaleSliderChanged() {
        let value = (labelDistanceRuleScaleSlider.doubleValue * 20).rounded() / 20
        let scale = value >= Self.labelDistanceScaleRange.upperBound ? Float.infinity : Float(value)
        labelDistanceRuleScaleLabel.stringValue = Self.labelDistanceScaleTitle(scale)
        guard labelDistanceRules.rules[selectedLabelDistanceRuleIndex].scale != scale else { return }
        labelDistanceRules.rules[selectedLabelDistanceRuleIndex].scale = scale
        onLabelDistanceRulesChanged?(labelDistanceRules)
    }

    /// Splits the chosen rule: a new rule with the same reach takes the
    /// upper half of its zooms and becomes the chosen one.
    @objc private func labelDistanceRulesAddButtonTapped() {
        let index = selectedLabelDistanceRuleIndex
        let first = labelDistanceRules.rules[index].firstZoom
        let last = labelDistanceRules.lastZoom(ofRuleAt: index) ?? LabelDistanceRules.zoomRange.upperBound
        guard last > first else { return }
        var upper = labelDistanceRules.rules[index]
        upper.firstZoom = first + (last - first + 1) / 2
        labelDistanceRules.rules.insert(upper, at: index + 1)
        selectedLabelDistanceRuleIndex = index + 1
        updateLabelDistanceRuleControls()
        onLabelDistanceRulesChanged?(labelDistanceRules)
    }

    /// Removes the chosen rule: its zooms go to the rule before it, or,
    /// for the first rule, to the one after.
    @objc private func labelDistanceRulesRemoveButtonTapped() {
        guard labelDistanceRules.rules.count > 1 else { return }
        labelDistanceRules.rules.remove(at: selectedLabelDistanceRuleIndex)
        labelDistanceRules.rules[0].firstZoom = LabelDistanceRules.zoomRange.lowerBound
        selectedLabelDistanceRuleIndex = max(selectedLabelDistanceRuleIndex - 1, 0)
        updateLabelDistanceRuleControls()
        onLabelDistanceRulesChanged?(labelDistanceRules)
    }

    /// Splits the chosen set: a new set with the same rules takes the upper
    /// half of its zooms and becomes the chosen one.
    @objc private func ringRuleSetsAddButtonTapped() {
        let index = selectedRingRuleSetIndex
        let first = ringRuleSets.sets[index].firstZoom
        let last = ringRuleSets.lastZoom(ofSetAt: index) ?? RingRuleSets.zoomRange.upperBound
        guard last > first else { return }
        let split = first + (last - first + 1) / 2
        var upper = ringRuleSets.sets[index]
        upper.firstZoom = split
        ringRuleSets.sets.insert(upper, at: index + 1)
        selectedRingRuleSetIndex = index + 1
        showSelectedRingRuleSet()
        onRingRuleSetsChanged?(ringRuleSets)
    }

    /// Removes the chosen set: its zooms go to the set before it, or, for
    /// the first set, to the one after.
    @objc private func ringRuleSetsRemoveButtonTapped() {
        guard ringRuleSets.sets.count > 1 else { return }
        ringRuleSets.sets.remove(at: selectedRingRuleSetIndex)
        ringRuleSets.sets[0].firstZoom = RingRuleSets.zoomRange.lowerBound
        selectedRingRuleSetIndex = max(selectedRingRuleSetIndex - 1, 0)
        showSelectedRingRuleSet()
        onRingRuleSetsChanged?(ringRuleSets)
    }

    /// A new last rule: two levels coarser than the last and reaching
    /// twice as many rings (at least one more), its terrain a zoom
    /// coarser again, inside the ranges.
    @objc private func ringRulesAddButtonTapped() {
        let last = flatRingRules.rules.last ?? FlatRingRules.default.rules[0]
        let rule = FlatRingRule(zoomDrop: min(last.zoomDrop + 2, FlatRingRules.zoomDropRange.upperBound),
                                 distance: min(max(last.distance * 2, last.distance + 1), FlatRingRules.distanceRange.upperBound),
                                 terrainZoomDrop: min(last.terrainZoomDrop + 1, FlatRingRules.terrainZoomDropRange.upperBound))
        guard rule.distance > last.distance else { return }
        flatRingRules.rules.append(rule)
        rebuildRingRuleRows()
        updateRingRuleRows()
        onRingRuleSetsChanged?(ringRuleSets)
    }

    @objc private func ringRulesRemoveButtonTapped() {
        guard flatRingRules.rules.count > 1 else { return }
        flatRingRules.rules.removeLast()
        rebuildRingRuleRows()
        updateRingRuleRows()
        onRingRuleSetsChanged?(ringRuleSets)
    }

    /// The shadow group reflects the live settings, so a change made anywhere
    /// else (a modifier, another panel) shows up here rather than leaving the
    /// sliders lying about what the renderer is doing.
    func apply(shadowSettings: ImmersiveMapSettings.ShadowSettings,
               sunDirection: SIMD3<Float>) {
        guard self.shadowSettings != shadowSettings || self.sunDirection != sunDirection else {
            return
        }

        self.shadowSettings = shadowSettings
        self.sunDirection = sunDirection
        updateShadowControls()
        needsLayout = true
    }

    /// The local detail's reach, as the map runs with it: the panel's own
    /// value once dragged, the setting's before.
    func apply(localLabelDistanceMeters meters: Float) {
        localLabelDistanceSlider.doubleValue = Double(meters)
        localLabelDistanceLabel.stringValue = Self.localLabelDistanceTitle(meters)
    }

    /// The labels' shrink floor, as the map runs with it: the panel's own
    /// value once dragged, the setting's before.
    func apply(labelMinimumScale scale: Float) {
        labelMinimumScaleSlider.doubleValue = Double(scale)
        labelMinimumScaleLabel.stringValue = Self.labelMinimumScaleTitle(scale)
    }

    /// The horizon group reflects the live settings, like the shadow group.
    func apply(fogSettings: ImmersiveMapSettings.FogSettings) {
        guard self.fogSettings != fogSettings else {
            return
        }

        self.fogSettings = fogSettings
        updateFogControls()
        needsLayout = true
    }

    /// The atmosphere group reflects the live settings, like the others.
    /// The ground fog group reflects the live settings, like the others.
    /// The colour well shows the horizon's colour while the fog takes it.
    func apply(groundFogSettings: ImmersiveMapSettings.GroundFogSettings, horizonColor: ImmersiveMapRGBCurve) {
        guard plainGroundFogSettings != groundFogSettings || groundFogHorizonColor != horizonColor else {
            return
        }
        plainGroundFogSettings = groundFogSettings
        groundFogHorizonColor = horizonColor
        updateGroundFogControls()
        needsLayout = true
    }

    /// The air over the mountains as the map runs with it, nil for none.
    /// Switched off while it was being edited, the group goes back to the
    /// plain's air.
    func apply(mountainGroundFogSettings: ImmersiveMapSettings.GroundFogSettings?) {
        guard self.mountainGroundFogSettings != mountainGroundFogSettings else {
            return
        }
        self.mountainGroundFogSettings = mountainGroundFogSettings
        if mountainGroundFogSettings == nil {
            editsMountainAir = false
        }
        updateGroundFogControls()
        needsLayout = true
    }

    /// The globe light group reflects the live settings, like the others.
    func apply(globeLightSettings: ImmersiveMapSettings.GlobeLightSettings) {
        guard self.globeLightSettings != globeLightSettings else {
            return
        }
        self.globeLightSettings = globeLightSettings
        updateGlobeLightControls()
        needsLayout = true
    }

    /// The models group reflects the live depth bias, nil on a map without
    /// a source of models.
    func apply(modelDepthBias: ImmersiveMapZoomCurve?) {
        guard self.modelDepthBias != modelDepthBias else {
            return
        }
        self.modelDepthBias = modelDepthBias
        updateModelControls()
        needsLayout = true
    }

    func apply(modelDarkness: Double) {
        guard self.modelDarkness != modelDarkness else {
            return
        }
        self.modelDarkness = modelDarkness
        updateModelControls()
        needsLayout = true
    }

    func apply(atmosphereSettings: ImmersiveMapSettings.AtmosphereSettings) {
        guard self.atmosphereSettings != atmosphereSettings else {
            return
        }

        self.atmosphereSettings = atmosphereSettings
        updateAtmosphereControls()
        needsLayout = true
    }

    /// How the country around the camera is read, as the map runs with it:
    /// the panel's own once dragged, the app's before.
    func apply(terrainSurroundingsSettings settings: ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings) {
        guard terrainSurroundingsSettings != settings else {
            return
        }
        terrainSurroundingsSettings = settings
        updateTerrainSurroundingsControls()
    }

    func apply(tileTraceSnapshot: TileTraceRecorderSnapshot) {
        self.tileTraceSnapshot = tileTraceSnapshot
        updateTileTraceControl()
        needsLayout = true
    }

    func apply(baseLabelTraceSnapshot: BaseLabelTraceRecorderSnapshot) {
        self.baseLabelTraceSnapshot = baseLabelTraceSnapshot
        updateBaseLabelTraceControl()
        needsLayout = true
    }

    /// Clicks outside the panel go to the map.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isHidden == false, let superview else {
            return nil
        }

        let localPoint = convert(point, from: superview)
        guard containerView.frame.contains(localPoint) else {
            return nil
        }

        return super.hitTest(point)
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        guard snapshot != nil else { return }

        let panelTop = safeAreaTopInset
        let panelWidth = min(Layout.panelWidth, max(bounds.width, Layout.collapsedWidth))

        if isCollapsed {
            containerView.frame = CGRect(x: 0,
                                         y: panelTop,
                                         width: Layout.collapsedWidth,
                                         height: Layout.headerHeight)
            layoutHeader(width: Layout.collapsedWidth)
            scrollView.isHidden = true
            tabScrollView.isHidden = true
            return
        }

        // Flush left, and as tall as the window allows.
        let panelHeight = max(Layout.headerHeight, bounds.height - panelTop)
        containerView.frame = CGRect(x: 0, y: panelTop, width: panelWidth, height: panelHeight)
        layoutHeader(width: panelWidth)
        let tabsHeight = layoutTabs(width: panelWidth)

        let scrollTop = Layout.headerHeight + tabsHeight
        scrollView.isHidden = false
        scrollView.frame = CGRect(x: 0,
                                  y: scrollTop,
                                  width: panelWidth,
                                  height: max(0, panelHeight - scrollTop))

        // The scrolled width is the scroll view's, not the panel's: a legacy
        // scroller takes its width out of the content, and laying out to the
        // panel width instead pushed every switch out past the right edge.
        let scrolledWidth = scrollView.contentSize.width
        let contentWidth = DebugOverlayPanelLayout.scrolledContentWidth(scrollWidth: scrolledWidth,
                                                                        leadingInset: Layout.contentInset,
                                                                        scrollerGutter: Layout.scrollerGutter)
        let contentHeight = layoutGroups(contentWidth: contentWidth)
        contentView.frame = CGRect(x: 0,
                                   y: 0,
                                   width: scrolledWidth,
                                   height: max(contentHeight, scrollView.contentSize.height))
    }

    /// The tab strip under the header: one button per category, as wide as
    /// its title, wrapped onto as many rows as the panel's width needs, so
    /// every tab is in sight and nothing scrolls sideways over them.
    /// Returns the strip's height.
    private func layoutTabs(width: CGFloat) -> CGFloat {
        let margin = (Layout.tabBarHeight - Layout.tabHeight) / 2
        var x = Layout.contentInset
        var y = margin
        for button in tabButtons {
            let buttonWidth = ceil(button.intrinsicContentSize.width) + Layout.tabPadding
            if x > Layout.contentInset, x + buttonWidth > width - Layout.contentInset {
                x = Layout.contentInset
                y += Layout.tabHeight + Layout.controlSpacing
            }
            button.frame = CGRect(x: x, y: y, width: buttonWidth, height: Layout.tabHeight)
            x += buttonWidth + Layout.controlSpacing
        }
        let height = y + Layout.tabHeight + margin
        tabScrollView.isHidden = false
        tabScrollView.frame = CGRect(x: 0, y: Layout.headerHeight, width: width, height: height)
        tabStripView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return height
    }

    /// Walks the groups of the selected tab top-down with one cursor and
    /// returns the total height. Everything in the column starts hidden and
    /// each row laid out shows its views again, so a group left out by the
    /// tab is neither drawn nor hit.
    private func layoutGroups(contentWidth: CGFloat) -> CGFloat {
        let constrainedSize = CGSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
        var cursor = Layout.contentInset
        contentView.subviews.forEach { $0.isHidden = true }
        let tab = selectedCategory

        if tab.shows(.stats) {
            cursor = layoutStatsGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        }
        if tab.shows(.labels) {
            cursor = layoutLabelGroups(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.light) {
            cursor = layoutLightGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.shadows) {
            cursor = layoutShadowsGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.occlusion) {
            cursor = layoutOcclusionGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        }
        if tab.shows(.sky) {
            cursor = layoutSkyGroups(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.globe) {
            cursor = layoutGlobeLightGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.air) {
            cursor = layoutAirGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.map) {
            cursor = layoutControlsGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.buildingModels) {
            cursor = layoutBuildingGeometryGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
            cursor = layoutModelsGroup(at: cursor, contentWidth: contentWidth)
            cursor = layoutBuildingTilesGroup(at: cursor, contentWidth: contentWidth)
        }
        if tab.shows(.export) {
            cursor = layoutExportGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        }
        if tab.shows(.relief) {
            cursor = layoutReliefGroups(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
            cursor = layoutSurroundingsGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
            cursor = layoutReliefTilesGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        }
        if tab.shows(.tiles) {
            cursor = layoutTilesGroup(at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        }
        return cursor + Layout.contentInset
    }

    private func layoutStatsGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        let sectionSpacing = CGFloat(snapshot?.sectionSpacing ?? 8) / backingScale
        var cursor = layoutGroupHeader(statsGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutTextRow(zoomLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor = layoutTextRow(latLonLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor += sectionSpacing
        cursor = layoutTextRow(diagnosticsLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        return cursor + Layout.groupSpacing
    }

    /// The base labels, then the label distance rules: the rule picker
    /// first, everything under it edits the chosen rule.
    private func layoutLabelGroups(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(baseLabelsGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(roadLabelTilesLabel, roadLabelTilesSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(baseLabelBoundsLabel, baseLabelBoundsSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(roadLabelBoundsLabel, roadLabelBoundsSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(localLabelDistanceLabel, localLabelDistanceSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(labelMinimumScaleLabel, labelMinimumScaleSlider, at: cursor, contentWidth: contentWidth)
        for (label, graph) in [(labelNamesOpacityLabel, labelNamesOpacityGraph),
                               (labelPoisOpacityLabel, labelPoisOpacityGraph)] {
            cursor = layoutFullWidthRow(label, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
            cursor = layoutFullWidthRow(graph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        }
        cursor = layoutFullWidthRow(baseLabelTraceButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(baseLabelTraceStatusLabel, at: cursor, contentWidth: contentWidth, height: Layout.traceStatusHeight)
        cursor += Layout.groupSpacing

        cursor = layoutGroupHeader(labelDistanceGroupLabel, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(labelDistanceRuleControl, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutControlRow(labelDistanceRuleFirstZoomLabel, labelDistanceRuleFirstZoomSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(labelDistanceRuleScaleLabel, labelDistanceRuleScaleSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(labelDistanceRulesAddButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(labelDistanceRulesRemoveButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        return cursor + Layout.groupSpacing
    }

    private func layoutShadowsGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(shadowsGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(shadowsEnabledLabel, shadowsEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(shadowGraphHint, at: cursor, contentWidth: contentWidth, height: Layout.hintRowHeight)
        cursor = layoutFullWidthRow(shadowStrengthLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
        cursor = layoutFullWidthRow(shadowStrengthGraph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        cursor = layoutControlRow(shadowMapResolutionLabel, shadowMapResolutionControl, at: cursor, contentWidth: contentWidth)
        for (label, graph) in [(shadowCoverageLabel, shadowCoverageGraph),
                               (shadowFarCoverageLabel, shadowFarCoverageGraph)] {
            cursor = layoutFullWidthRow(label, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
            cursor = layoutFullWidthRow(graph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        }
        cursor = layoutControlRow(shadowNormalOffsetLabel, shadowNormalOffsetSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(shadowCasterHeightLabel, shadowCasterHeightSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(shadowSoftnessLabel, shadowSoftnessSlider, at: cursor, contentWidth: contentWidth)
        cursor += Layout.groupSpacing

        // The relief's shading, a group of its own: the slopes' hillshade,
        // its fade and its amounts, and the mountains' cast shadows in the
        // map.
        cursor = layoutGroupHeader(hillshadeGroupLabel, at: cursor, contentWidth: contentWidth)
        for (label, graph) in [(hillshadeFadeStartLabel, hillshadeFadeStartGraph),
                               (hillshadeFadeEndLabel, hillshadeFadeEndGraph)] {
            cursor = layoutFullWidthRow(label, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
            cursor = layoutFullWidthRow(graph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        }
        cursor = layoutControlRow(hillshadeIntensityLabel, hillshadeIntensitySlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(hillshadeShadowLabel, hillshadeShadowSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(hillshadeHighlightLabel, hillshadeHighlightSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(reliefShadowsLabel, reliefShadowsSwitch, at: cursor, contentWidth: contentWidth)
        return cursor + Layout.groupSpacing
    }

    /// The occlusion of the sky by the terrain: its switches, its sliders
    /// and how the computing goes.
    private func layoutOcclusionGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(occlusionGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(occlusionEnabledLabel, occlusionEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(occlusionStrengthLabel, occlusionStrengthSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(occlusionRadiusLabel, occlusionRadiusSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(occlusionDirectionsLabel, occlusionDirectionsControl, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(occlusionResolutionLabel, occlusionResolutionControl, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(occlusionDebugViewLabel, occlusionDebugViewSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutTextRow(occlusionStatusLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        return cursor + Layout.groupSpacing
    }

    /// The scene's one light, the sun the buildings cast their shadows by
    /// and the relief's slopes are shaded by: live with the shadows off,
    /// since the slopes still take it. The shading itself is on the
    /// Shadows tab, in its Hillshade group (`layoutShadowsGroup`).
    private func layoutLightGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(lightGroupLabel, at: top, contentWidth: contentWidth)
        // The sky from above and from the side, side by side, the angles
        // under each.
        let half = ((contentWidth - Layout.controlSpacing) / 2).rounded(.down)
        let side = min(half, Layout.sunPickerSide)
        sunDialView.isHidden = false
        sunElevationView.isHidden = false
        sunDialView.frame = CGRect(x: Layout.contentInset, y: cursor, width: side, height: side)
        sunElevationView.frame = CGRect(x: Layout.contentInset + half + Layout.controlSpacing, y: cursor, width: side, height: side)
        cursor += side + Layout.controlSpacing
        sunAzimuthLabel.isHidden = false
        sunElevationLabel.isHidden = false
        sunAzimuthLabel.frame = CGRect(x: Layout.contentInset, y: cursor, width: half, height: Layout.controlRowHeight)
        sunElevationLabel.frame = CGRect(x: Layout.contentInset + half + Layout.controlSpacing, y: cursor,
                                         width: half, height: Layout.controlRowHeight)
        cursor += Layout.controlRowHeight + Layout.controlSpacing
        return cursor + Layout.groupSpacing
    }

    /// The horizon and the globe's atmosphere.
    private func layoutSkyGroups(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(fogGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(fogEnabledLabel, fogEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(fogSkyColorLabel, fogSkyColorWell, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(fogHorizonColorLabel, fogHorizonColorWell, at: cursor, contentWidth: contentWidth)
        cursor += Layout.groupSpacing

        cursor = layoutGroupHeader(atmosphereGroupLabel, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(atmosphereEnabledLabel, atmosphereEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(atmosphereColorLabel, atmosphereColorWell, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(atmosphereIntensityLabel, atmosphereIntensitySlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(atmosphereThicknessLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
        cursor = layoutFullWidthRow(atmosphereThicknessGraph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        cursor = layoutControlRow(atmosphereSunInfluenceLabel, atmosphereSunInfluenceSlider, at: cursor, contentWidth: contentWidth)
        return cursor + Layout.groupSpacing
    }

    /// The sun on the globe: its switch, its strength over the zoom on a
    /// graph, the terminator's softness and the night colour.
    private func layoutGlobeLightGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(globeLightGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(globeLightEnabledLabel, globeLightEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(globeLightLatitudeLabel, globeLightLatitudeSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(globeLightLongitudeLabel, globeLightLongitudeSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(globeLightStrengthLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
        cursor = layoutFullWidthRow(globeLightStrengthGraph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        cursor = layoutControlRow(globeLightSoftnessLabel, globeLightSoftnessSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(globeLightNightColorLabel, globeLightNightColorWell, at: cursor, contentWidth: contentWidth)
        return cursor + Layout.groupSpacing
    }

    /// The buildings' 3D models from the model tiles: their depth bias
    /// on a graph over the zoom and their darkness on a slider, or a note
    /// on a map without a source of them.
    private func layoutModelsGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(modelsGroupLabel, at: top, contentWidth: contentWidth)
        if modelDepthBias == nil {
            cursor = layoutFullWidthRow(modelsAbsentLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
        } else {
            cursor = layoutFullWidthRow(modelDepthBiasLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
            cursor = layoutFullWidthRow(modelDepthBiasGraph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
            cursor = layoutControlRow(modelDarknessLabel, modelDarknessSlider, at: cursor, contentWidth: contentWidth)
        }
        return cursor + Layout.groupSpacing
    }

    /// The air over the flat map: the ground fog's switches, its heights on
    /// the relief, and a graph per zoom curve.
    private func layoutAirGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(groundFogGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(groundFogMountainLabel, groundFogMountainSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(groundFogAirControl, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutSwitchRow(groundFogEnabledLabel, groundFogEnabledSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(groundFogBuildingsLabel, groundFogBuildingsSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(groundFogSkyColorLabel, groundFogSkyColorSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(groundFogSeaLevelLabel, groundFogSeaLevelSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(groundFogBaseAltitudeLabel, groundFogBaseAltitudeSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(groundFogGraphHint, at: cursor, contentWidth: contentWidth, height: Layout.hintRowHeight)
        for (label, graph) in [(groundFogDensityLabel, groundFogDensityGraph),
                               (groundFogHeightLabel, groundFogHeightGraph),
                               (groundFogStartLabel, groundFogStartGraph),
                               (groundFogSoftnessLabel, groundFogSoftnessGraph),
                               (groundFogOpacityLabel, groundFogOpacityGraph)] {
            cursor = layoutFullWidthRow(label, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
            cursor = layoutFullWidthRow(graph, at: cursor, contentWidth: contentWidth, height: Layout.graphHeight)
        }
        cursor = layoutControlRow(groundFogColorLabel, groundFogColorWell, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(groundFogMountainPresetButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(groundFogResetButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        return cursor + Layout.groupSpacing
    }

    private func layoutControlsGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(controlsGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutSwitchRow(axesLabel, axesSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(tileLayersLabel, tileLayersSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutSwitchRow(tileGridLabel, tileGridSwitch, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(tileGridDensityControl, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutSwitchRow(wireframeLabel, wireframeSwitch, at: cursor, contentWidth: contentWidth)
        cursor += Layout.groupSpacing

        // The rule set picker first: everything from here to the rule cards
        // edits the chosen set.
        cursor = layoutGroupHeader(ringRulesGroupLabel, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(ringRuleSetControl, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutControlRow(ringRuleSetFirstZoomLabel, ringRuleSetFirstZoomSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(ringRuleSetsAddButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(ringRuleSetsRemoveButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        for row in ringRuleRows {
            cursor = layoutRingRuleCard(row, at: cursor, contentWidth: contentWidth)
        }
        cursor = layoutFullWidthRow(ringRulesAddButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(ringRulesRemoveButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(surfaceModeButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        return cursor + Layout.groupSpacing
    }

    private func layoutExportGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(exportGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(exportButton, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutTextRow(exportStatusLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        return cursor + Layout.groupSpacing
    }

    /// Tiles last, and deliberately so: the list is the only thing in the
    /// panel whose height follows the data (seventeen tiles while a zoom
    /// settles, three once it has), and anything under it was shoved up and
    /// down every time a tile arrived. Nothing is under it now.
    private func layoutTilesGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(tilesGroupLabel, at: top, contentWidth: contentWidth)
        // The record button and the copy button share the row.
        let copyWidth: CGFloat = 110
        tileTraceButton.isHidden = false
        tileTraceButton.frame = CGRect(x: Layout.contentInset, y: cursor,
                                       width: contentWidth - copyWidth - Layout.controlSpacing, height: Layout.controlRowHeight)
        tileTraceCopyButton.isHidden = tileTraceSnapshot.fileURL == nil
        tileTraceCopyButton.frame = CGRect(x: Layout.contentInset + contentWidth - copyWidth, y: cursor,
                                           width: copyWidth, height: Layout.controlRowHeight)
        cursor += Layout.controlRowHeight + Layout.controlSpacing
        cursor = layoutFullWidthRow(tileTraceStatusLabel, at: cursor, contentWidth: contentWidth, height: Layout.traceStatusHeight)
        cursor = layoutTextRow(tilesStatusLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor += Layout.controlSpacing
        // The coverage map, square, as wide as the column allows.
        cursor = layoutFullWidthRow(tileCoverageView,
                                    at: cursor,
                                    contentWidth: contentWidth,
                                    height: min(DebugOverlayTileCoverageLayout.side, contentWidth))
        tileCoverageView.frame.size.width = tileCoverageView.frame.height
        return layoutFullWidthRow(tilesStatusListView,
                                  at: cursor,
                                  contentWidth: contentWidth,
                                  height: tilesStatusListView.preferredHeight(forWidth: contentWidth))
    }

    /// The relief tab's first three groups, a text each: the frame on the
    /// terrain, the terrain loads, the terrain in memory.
    private func layoutReliefGroups(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = top
        for (header, label) in [(reliefGroupLabel, reliefStatusLabel),
                                (reliefLoadingGroupLabel, reliefLoadingLabel),
                                (reliefMemoryGroupLabel, reliefMemoryLabel)] {
            cursor = layoutGroupHeader(header, at: cursor, contentWidth: contentWidth)
            cursor = layoutTextRow(label, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
            cursor += Layout.controlSpacing
        }
        return cursor
    }

    /// The relief tab's last group, laid out as the tiles' tab: the count,
    /// the map, the cards.
    private func layoutReliefTilesGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(reliefTilesGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutTextRow(reliefTilesCountLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor += Layout.controlSpacing
        cursor = layoutFullWidthRow(reliefCoverageView,
                                    at: cursor,
                                    contentWidth: contentWidth,
                                    height: min(DebugOverlayTileCoverageLayout.side, contentWidth))
        reliefCoverageView.frame.size.width = reliefCoverageView.frame.height
        cursor = layoutFullWidthRow(reliefListView,
                                    at: cursor,
                                    contentWidth: contentWidth,
                                    height: reliefListView.preferredHeight(forWidth: contentWidth))
        return cursor + Layout.controlSpacing
    }

    /// The buildings' geometry: the summary and the tiles from above.
    private func layoutBuildingGeometryGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(buildingGeometryGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutTextRow(buildingGeometryLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor += Layout.controlSpacing
        cursor = layoutFullWidthRow(nearBuildingTilesLabel, at: cursor, contentWidth: contentWidth, height: Layout.graphTitleHeight)
        cursor = layoutFullWidthRow(nearBuildingTilesControl, at: cursor, contentWidth: contentWidth, height: Layout.controlRowHeight)
        cursor = layoutFullWidthRow(buildingCoverageView,
                                    at: cursor,
                                    contentWidth: contentWidth,
                                    height: min(DebugOverlayTileCoverageLayout.side, contentWidth))
        buildingCoverageView.frame.size.width = buildingCoverageView.frame.height
        return cursor + Layout.groupSpacing
    }

    /// A card a building tile, the last group of its tab.
    private func layoutBuildingTilesGroup(at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        var cursor = layoutGroupHeader(buildingTilesGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutFullWidthRow(buildingListView,
                                    at: cursor,
                                    contentWidth: contentWidth,
                                    height: buildingListView.preferredHeight(forWidth: contentWidth))
        return cursor + Layout.groupSpacing
    }

    /// The Surroundings group: the reading, then the four sliders of
    /// `TerrainSurroundingsSettings`.
    private func layoutSurroundingsGroup(at top: CGFloat, contentWidth: CGFloat, constrainedSize: CGSize) -> CGFloat {
        var cursor = layoutGroupHeader(surroundingsGroupLabel, at: top, contentWidth: contentWidth)
        cursor = layoutTextRow(surroundingsStatusLabel, at: cursor, contentWidth: contentWidth, constrainedSize: constrainedSize)
        cursor += Layout.controlSpacing
        cursor = layoutControlRow(surroundingsRadiusLabel, surroundingsRadiusSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(surroundingsPlainLabel, surroundingsPlainSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(surroundingsMountainsLabel, surroundingsMountainsSlider, at: cursor, contentWidth: contentWidth)
        cursor = layoutControlRow(surroundingsSmoothingLabel, surroundingsSmoothingSlider, at: cursor, contentWidth: contentWidth)
        return cursor + Layout.controlSpacing
    }

    /// One rule's card: the name, then the rows inset from the card's edge,
    /// and the plate sized to what they took. Returns the cursor under the
    /// card and its spacing.
    private func layoutRingRuleCard(_ row: RingRuleRow, at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        let x = Layout.contentInset + Layout.ruleCardInset
        let width = max(0, contentWidth - Layout.ruleCardInset * 2)
        var cursor = layoutFullWidthRow(row.titleLabel, at: top + Layout.ruleCardInset, contentWidth: width, height: Layout.ruleCardTitleHeight, x: x)
        cursor = layoutControlRow(row.dropLabel, row.dropControl, at: cursor, contentWidth: width, x: x)
        cursor = layoutControlRow(row.distanceLabel, row.distanceSlider, at: cursor, contentWidth: width, x: x)
        cursor = layoutSwitchRow(row.linesLabel, row.linesSwitch, at: cursor, contentWidth: width, x: x)
        cursor = layoutSwitchRow(row.labelsLabel, row.labelsSwitch, at: cursor, contentWidth: width, x: x)
        cursor = layoutControlRow(row.rasterLabel, row.rasterControl, at: cursor, contentWidth: width, x: x)
        cursor = layoutControlRow(row.terrainLabel, row.terrainControl, at: cursor, contentWidth: width, x: x)
        // The last row's spacing is swapped for the card's inset.
        let bottom = cursor - Layout.controlSpacing + Layout.ruleCardInset
        row.card.isHidden = false
        row.card.frame = CGRect(x: Layout.contentInset, y: top, width: contentWidth, height: bottom - top)
        return bottom + Layout.ruleCardSpacing
    }

    private func layoutGroupHeader(_ label: NSTextField, at top: CGFloat, contentWidth: CGFloat) -> CGFloat {
        label.isHidden = false
        label.frame = CGRect(x: Layout.contentInset,
                             y: top,
                             width: contentWidth,
                             height: Layout.groupHeaderHeight)
        return top + Layout.groupHeaderHeight + Layout.controlSpacing
    }

    private func layoutTextRow(_ label: NSTextField,
                               at top: CGFloat,
                               contentWidth: CGFloat,
                               constrainedSize: CGSize) -> CGFloat {
        let height = label.sizeThatFits(constrainedSize).height
        label.isHidden = false
        label.frame = CGRect(x: Layout.contentInset, y: top, width: contentWidth, height: height)
        return top + height
    }

    private func layoutFullWidthRow(_ view: NSView,
                                    at top: CGFloat,
                                    contentWidth: CGFloat,
                                    height: CGFloat,
                                    x: CGFloat = Layout.contentInset) -> CGFloat {
        view.isHidden = false
        view.frame = CGRect(x: x, y: top, width: contentWidth, height: height)
        return top + height + Layout.controlSpacing
    }

    private func layoutSwitchRow(_ label: NSTextField,
                                 _ control: NSSwitch,
                                 at top: CGFloat,
                                 contentWidth: CGFloat,
                                 x: CGFloat = Layout.contentInset) -> CGFloat {
        let switchSize = control.intrinsicContentSize
        label.isHidden = false
        control.isHidden = false
        label.frame = CGRect(x: x,
                             y: top,
                             width: max(0, contentWidth - switchSize.width - Layout.controlSpacing),
                             height: Layout.controlRowHeight)
        control.frame = CGRect(x: x + contentWidth - switchSize.width,
                               y: top + (Layout.controlRowHeight - switchSize.height) / 2,
                               width: switchSize.width,
                               height: switchSize.height)
        return top + Layout.controlRowHeight + Layout.controlSpacing
    }

    /// A named row whose control (a slider, a segmented picker) takes the
    /// right-hand side. The name carries the current value, so no third column
    /// of numbers is needed and the row stays one line tall. `x` is the
    /// row's left edge, the column's inset unless the row sits on a card.
    private func layoutControlRow(_ label: NSTextField,
                                  _ control: NSView,
                                  at top: CGFloat,
                                  contentWidth: CGFloat,
                                  x: CGFloat = Layout.contentInset) -> CGFloat {
        let labelWidth = (contentWidth * Layout.controlLabelFraction).rounded()
        let controlWidth = max(0, contentWidth - labelWidth - Layout.controlSpacing)
        label.isHidden = false
        control.isHidden = false
        label.frame = CGRect(x: x,
                             y: top,
                             width: labelWidth,
                             height: Layout.controlRowHeight)
        control.frame = CGRect(x: x + labelWidth + Layout.controlSpacing,
                               y: top,
                               width: controlWidth,
                               height: Layout.controlRowHeight)
        return top + Layout.controlRowHeight + Layout.controlSpacing
    }

    private func layoutHeader(width: CGFloat) {
        let buttonSide = Layout.headerHeight
        titleLabel.frame = CGRect(x: Layout.contentInset,
                                  y: (Layout.headerHeight - titleLabel.intrinsicContentSize.height) / 2,
                                  width: width - Layout.contentInset * 2 - buttonSide,
                                  height: titleLabel.intrinsicContentSize.height)
        collapseButton.frame = CGRect(x: width - Layout.contentInset - buttonSide,
                                      y: 0,
                                      width: buttonSide,
                                      height: buttonSide)
    }

    private var backingScale: CGFloat {
        max(window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0, 1.0)
    }

    // MARK: - Content

    private func updateText() {
        guard let snapshot else {
            zoomLabel.attributedStringValue = NSAttributedString(string: "")
            latLonLabel.attributedStringValue = NSAttributedString(string: "")
            diagnosticsLabel.attributedStringValue = NSAttributedString(string: "")
            tilesStatusLabel.attributedStringValue = NSAttributedString(string: "")
            tileCoverageView.apply(coverage: nil)
            applyTiles([])
            [reliefStatusLabel, reliefLoadingLabel, reliefMemoryLabel, reliefTilesCountLabel, surroundingsStatusLabel,
             occlusionStatusLabel, buildingGeometryLabel].forEach {
                $0.attributedStringValue = NSAttributedString(string: "")
            }
            reliefCoverageView.apply(coverage: nil)
            applyRelief(nil)
            buildingCoverageView.apply(coverage: nil)
            applyBuildings(nil)
            return
        }

        let scale = backingScale
        let coordinateFontSize = max(1, CGFloat(snapshot.coordinateScale) * Layout.coordinateFontScale / scale)
        let diagnosticsFontSize = max(1, CGFloat(snapshot.diagnosticsScale) * Layout.diagnosticsFontScale / scale)
        let color = NSColor.white

        zoomLabel.attributedStringValue = attributedText(snapshot.coordinateLines.zoom,
                                                         fontSize: coordinateFontSize,
                                                         color: color)
        latLonLabel.attributedStringValue = attributedText(snapshot.coordinateLines.latLon,
                                                           fontSize: coordinateFontSize,
                                                           color: color)
        diagnosticsLabel.attributedStringValue = diagnosticsAttributedText(snapshot.diagnosticsLines.joined(separator: "\n"),
                                                                           fontSize: diagnosticsFontSize,
                                                                           color: color)
        let tilesStatusText = NSMutableAttributedString(
            attributedString: attributedText(DebugOverlayHUDTextComposer.tilesStatusText(lines: snapshot.tileLoadingStatusLines),
                                             fontSize: diagnosticsFontSize,
                                             color: color)
        )
        tilesStatusText.append(attributedText("\n" + DebugOverlayHUDTextComposer.tilesTotalText(count: snapshot.tileLoadingStatusTiles.count),
                                              fontSize: diagnosticsFontSize,
                                              color: .systemYellow))
        tilesStatusLabel.attributedStringValue = tilesStatusText
        tileCoverageView.apply(coverage: snapshot.tileCoverage)
        applyTiles(snapshot.tileLoadingStatusTiles)

        // A group a text. Without a relief the first group says so and the
        // rest stay empty.
        let status = snapshot.reliefStatus
        let groupText = { (lines: [String]) in
            self.attributedText(lines.joined(separator: "\n"), fontSize: diagnosticsFontSize, color: color)
        }
        reliefStatusLabel.attributedStringValue = groupText(status?.stateLines ?? ["relief: off"])
        reliefLoadingLabel.attributedStringValue = groupText(status?.loadingLines ?? [])
        reliefMemoryLabel.attributedStringValue = groupText(status?.memoryLines ?? [])
        occlusionStatusLabel.attributedStringValue = groupText(status?.occlusionLines ?? ["relief: off"])
        surroundingsStatusLabel.attributedStringValue = groupText(status?.surroundingsLines ?? ["around: off the terrain"])
        reliefTilesCountLabel.attributedStringValue = attributedText("terrain tiles: \(status?.tiles.count ?? 0)",
                                                                     fontSize: diagnosticsFontSize,
                                                                     color: .systemYellow)
        reliefCoverageView.apply(coverage: snapshot.reliefCoverage)
        applyRelief(status)

        buildingGeometryLabel.attributedStringValue = groupText(snapshot.buildingTiles?.lines ?? ["buildings: off"])
        buildingCoverageView.apply(coverage: snapshot.buildingTiles?.coverage)
        applyBuildings(snapshot.buildingTiles)
    }

    /// The building tiles' cards, laid out again when their count changes.
    private func applyBuildings(_ tiles: DebugOverlayBuildingTiles?) {
        let countBefore = buildingListView.rowCount
        buildingListView.apply(cards: tiles.map(DebugOverlayTileCard.buildingCards(for:)) ?? [])
        if buildingListView.rowCount != countBefore {
            needsLayout = true
        }
    }

    /// The terrain cards, laid out again when their count changes.
    private func applyRelief(_ status: GroundReliefStatusSnapshot?) {
        let countBefore = reliefListView.rowCount
        reliefListView.apply(cards: status.map(DebugOverlayTileCard.reliefCards(for:)) ?? [])
        if reliefListView.rowCount != countBefore {
            needsLayout = true
        }
    }

    /// The list's height follows its cards: a tile arriving or leaving
    /// lays the tab out again.
    private func applyTiles(_ tiles: [TileLoadingStatusTileSnapshot]) {
        let countBefore = tilesStatusListView.rowCount
        tilesStatusListView.apply(tiles: tiles)
        if tilesStatusListView.rowCount != countBefore {
            needsLayout = true
        }
    }

    private func updateVisibility() {
        isHidden = isPanelEnabled == false || snapshot == nil
        scrollView.isHidden = isCollapsed
        tabScrollView.isHidden = isCollapsed
    }

    private func updateShadowControls() {
        shadowsEnabledSwitch.state = shadowSettings.isEnabled ? .on : .off
        let zoom = groundFogCameraZoom
        shadowStrengthLabel.stringValue = DebugOverlayShadowSettingsPlanner.strengthTitle(shadowSettings.strength, cameraZoom: zoom)
        shadowMapResolutionControl.selectedSegment =
            DebugOverlayShadowSettingsPlanner.mapResolutionIndex(for: shadowSettings.mapResolution)
        shadowCoverageLabel.stringValue = DebugOverlayShadowSettingsPlanner.nearCoverageTitle(shadowSettings.nearCoverageMeters,
                                                                                            cameraZoom: zoom)
        shadowFarCoverageLabel.stringValue = DebugOverlayShadowSettingsPlanner.farCoverageTitle(shadowSettings.farCoverageMeters,
                                                                                              nearCoverage: shadowSettings.nearCoverageMeters,
                                                                                              cameraZoom: zoom)
        for (graph, curve) in [(shadowStrengthGraph, shadowSettings.strength),
                               (shadowCoverageGraph, shadowSettings.nearCoverageMeters),
                               (shadowFarCoverageGraph, shadowSettings.farCoverageMeters)] {
            graph.curve = curve
            graph.cameraZoom = zoom
            graph.isEnabled = shadowSettings.isEnabled
        }
        shadowNormalOffsetSlider.doubleValue = Double(shadowSettings.normalOffsetTexels)
        shadowNormalOffsetLabel.stringValue = DebugOverlayShadowSettingsPlanner.normalOffsetTitle(shadowSettings.normalOffsetTexels)
        shadowCasterHeightSlider.doubleValue = Double(shadowSettings.maxCasterHeightMeters)
        shadowCasterHeightLabel.stringValue = DebugOverlayShadowSettingsPlanner.casterHeightTitle(shadowSettings.maxCasterHeightMeters)
        let softness = shadowSettings.softness.value(atZoom: zoom)
        shadowSoftnessSlider.doubleValue = Double(softness)
        shadowSoftnessLabel.stringValue = DebugOverlayShadowSettingsPlanner.softnessTitle(softness)

        let angles = DebugOverlaySunAngles.angles(direction: sunDirection)
        sunDialView.azimuthDegrees = angles.azimuthDegrees
        sunDialView.elevationDegrees = angles.elevationDegrees
        sunElevationView.elevationDegrees = angles.elevationDegrees
        sunAzimuthLabel.stringValue = DebugOverlayShadowSettingsPlanner.azimuthTitle(angles.azimuthDegrees)
        sunElevationLabel.stringValue = DebugOverlayShadowSettingsPlanner.elevationTitle(angles.elevationDegrees)

        // Everything below the switch only means something with shadows
        // on. The light is the slopes' too, so it stays live.
        [shadowMapResolutionControl, shadowNormalOffsetSlider, shadowCasterHeightSlider,
         shadowSoftnessSlider].forEach { $0.isEnabled = shadowSettings.isEnabled }
    }

    private func configureShadowGraph(_ graph: DebugOverlayZoomCurveView,
                                      axes: DebugOverlayZoomCurveAxes,
                                      valueText: @escaping (Double) -> String,
                                      keyPath: WritableKeyPath<ImmersiveMapSettings.ShadowSettings, ImmersiveMapZoomCurve>) {
        graph.axes = axes
        graph.valueText = valueText
        graph.onChange = { [weak self] curve in
            guard let self else { return }
            var settings = shadowSettings
            settings[keyPath: keyPath] = curve
            publish(shadowSettings: settings)
        }
    }

    private func configureLabelOpacityGraph(_ graph: DebugOverlayZoomCurveView,
                                            keyPath: WritableKeyPath<ImmersiveMapLabelOpacity, ImmersiveMapZoomCurve>) {
        graph.axes = DebugOverlayLabelOpacitySettingsPlanner.opacityAxes
        graph.valueText = DebugOverlayLabelOpacitySettingsPlanner.opacityText
        graph.onChange = { [weak self] curve in
            guard let self else { return }
            var opacity = labelOpacity
            opacity[keyPath: keyPath] = curve
            labelOpacity = opacity
            updateLabelOpacityControls()
            onLabelOpacityChanged?(opacity)
        }
    }

    private func updateLabelOpacityControls() {
        let zoom = groundFogCameraZoom
        labelNamesOpacityLabel.stringValue = DebugOverlayLabelOpacitySettingsPlanner.namesTitle(labelOpacity.names,
                                                                                                cameraZoom: zoom)
        labelPoisOpacityLabel.stringValue = DebugOverlayLabelOpacitySettingsPlanner.poisTitle(labelOpacity.pois,
                                                                                              cameraZoom: zoom)
        for (graph, curve) in [(labelNamesOpacityGraph, labelOpacity.names),
                               (labelPoisOpacityGraph, labelOpacity.pois)] {
            graph.curve = curve
            graph.cameraZoom = zoom
        }
    }

    private func configureHillshadeFadeGraph(_ graph: DebugOverlayZoomCurveView,
                                             keyPath: WritableKeyPath<GroundReliefHillshade.Fade, ImmersiveMapZoomCurve>) {
        graph.axes = DebugOverlayShadowSettingsPlanner.hillshadeFadeAxes
        graph.valueText = DebugOverlayValueText.meters
        graph.onChange = { [weak self] curve in
            guard let self else { return }
            var fade = hillshadeFade
            fade[keyPath: keyPath] = curve
            hillshadeFade = fade
            updateHillshadeFadeControls()
            onHillshadeFadeChanged?(fade)
        }
    }

    private func updateHillshadeFadeControls() {
        let zoom = groundFogCameraZoom
        hillshadeFadeStartLabel.stringValue = DebugOverlayShadowSettingsPlanner.hillshadeFadeStartTitle(hillshadeFade.startMeters,
                                                                                                        cameraZoom: zoom)
        hillshadeFadeEndLabel.stringValue = DebugOverlayShadowSettingsPlanner.hillshadeFadeEndTitle(hillshadeFade.endMeters,
                                                                                                    cameraZoom: zoom)
        for (graph, curve) in [(hillshadeFadeStartGraph, hillshadeFade.startMeters),
                               (hillshadeFadeEndGraph, hillshadeFade.endMeters)] {
            graph.curve = curve
            graph.cameraZoom = zoom
        }
    }

    // MARK: - Configuration

    private func updateFogControls() {
        fogEnabledSwitch.state = fogSettings.isEnabled ? .on : .off
        fogSkyColorWell.color = Self.color(fogSettings.skyColor.value(atZoom: groundFogCameraZoom))
        fogHorizonColorWell.color = Self.color(fogSettings.horizonColor.value(atZoom: groundFogCameraZoom))

        // Everything below the switch only means something with the fog on.
        [fogSkyColorWell, fogHorizonColorWell]
            .forEach { $0.isEnabled = fogSettings.isEnabled }
    }

    private func updateGroundFogControls() {
        let hasMountainAir = mountainGroundFogSettings != nil
        groundFogMountainSwitch.state = hasMountainAir ? .on : .off
        groundFogAirControl.isEnabled = hasMountainAir
        groundFogAirControl.selectedSegment = editsMountainAir && hasMountainAir ? 1 : 0
        let fog = groundFogSettings
        let zoom = groundFogCameraZoom
        typealias Planner = DebugOverlayGroundFogSettingsPlanner
        groundFogEnabledSwitch.state = fog.isEnabled ? .on : .off
        groundFogBuildingsSwitch.state = fog.veilsBuildings ? .on : .off
        groundFogBuildingsSwitch.isEnabled = fog.isEnabled
        groundFogSkyColorSwitch.state = fog.takesSkyColor ? .on : .off
        groundFogSkyColorSwitch.isEnabled = fog.isEnabled
        groundFogSeaLevelSwitch.state = fog.heightsFromSeaLevel ? .on : .off
        groundFogSeaLevelSwitch.isEnabled = fog.isEnabled
        groundFogBaseAltitudeSlider.doubleValue = Double(fog.baseAltitudeMeters)
        groundFogBaseAltitudeSlider.isEnabled = fog.isEnabled && fog.heightsFromSeaLevel
        groundFogBaseAltitudeLabel.stringValue = Planner.baseAltitudeTitle(fog.baseAltitudeMeters)
        groundFogDensityLabel.stringValue = Planner.densityTitle(fog.densityPerKilometer, cameraZoom: zoom)
        groundFogHeightLabel.stringValue = Planner.heightTitle(fog.heightMeters, cameraZoom: zoom)
        groundFogStartLabel.stringValue = Planner.startDistanceTitle(fog.startDistanceMeters, cameraZoom: zoom)
        groundFogSoftnessLabel.stringValue = Planner.startSoftnessTitle(fog.startSoftnessMeters, cameraZoom: zoom)
        groundFogOpacityLabel.stringValue = Planner.maximumOpacityTitle(fog.maximumOpacity, cameraZoom: zoom)
        for (graph, curve) in [(groundFogDensityGraph, fog.densityPerKilometer),
                               (groundFogHeightGraph, fog.heightMeters),
                               (groundFogStartGraph, fog.startDistanceMeters),
                               (groundFogSoftnessGraph, fog.startSoftnessMeters),
                               (groundFogOpacityGraph, fog.maximumOpacity)] {
            graph.curve = curve
            graph.cameraZoom = zoom
            graph.isEnabled = fog.isEnabled
        }
        groundFogColorWell.color = Self.color((fog.color ?? groundFogHorizonColor).value(atZoom: zoom))
        groundFogColorWell.isEnabled = fog.isEnabled
    }

    private func configureGroundFogGraph(_ graph: DebugOverlayZoomCurveView,
                                         axes: DebugOverlayZoomCurveAxes,
                                         valueText: @escaping (Double) -> String,
                                         keyPath: WritableKeyPath<ImmersiveMapSettings.GroundFogSettings, ImmersiveMapZoomCurve>) {
        graph.axes = axes
        graph.valueText = valueText
        graph.onChange = { [weak self] curve in
            guard let self else { return }
            var settings = groundFogSettings
            settings[keyPath: keyPath] = curve
            publish(groundFogSettings: settings)
        }
    }

    private func updateGlobeLightControls() {
        let light = globeLightSettings
        globeLightEnabledSwitch.state = light.isEnabled ? .on : .off
        globeLightLatitudeSlider.doubleValue = Double(light.subsolarLatitudeDegrees)
        globeLightLatitudeSlider.isEnabled = light.isEnabled
        globeLightLatitudeLabel.stringValue = DebugOverlayGlobeLightSettingsPlanner.subsolarLatitudeTitle(light.subsolarLatitudeDegrees)
        globeLightLongitudeSlider.doubleValue = Double(light.subsolarLongitudeDegrees)
        globeLightLongitudeSlider.isEnabled = light.isEnabled
        globeLightLongitudeLabel.stringValue = DebugOverlayGlobeLightSettingsPlanner.subsolarLongitudeTitle(light.subsolarLongitudeDegrees)
        globeLightStrengthGraph.curve = light.strength
        globeLightStrengthGraph.cameraZoom = groundFogCameraZoom
        globeLightStrengthGraph.isEnabled = light.isEnabled
        globeLightStrengthLabel.stringValue = DebugOverlayGlobeLightSettingsPlanner.strengthTitle(light.strength,
                                                                                                 cameraZoom: groundFogCameraZoom)
        let softness = light.terminatorSoftness.value(atZoom: groundFogCameraZoom)
        globeLightSoftnessSlider.doubleValue = Double(softness)
        globeLightSoftnessSlider.isEnabled = light.isEnabled
        globeLightSoftnessLabel.stringValue = DebugOverlayGlobeLightSettingsPlanner.softnessTitle(softness)
        globeLightNightColorWell.color = Self.color(light.nightColor.value(atZoom: groundFogCameraZoom))
        globeLightNightColorWell.isEnabled = light.isEnabled
    }

    private func updateModelControls() {
        let depthBias = modelDepthBias ?? configuredModelDepthBias
        modelDepthBiasGraph.curve = depthBias
        modelDepthBiasGraph.cameraZoom = groundFogCameraZoom
        modelDepthBiasGraph.isEnabled = modelDepthBias != nil
        modelDarknessSlider.doubleValue = modelDarkness
        modelDarknessLabel.stringValue = DebugOverlayModelArchiveSettingsPlanner.darknessTitle(modelDarkness)
        modelDepthBiasLabel.stringValue = DebugOverlayModelArchiveSettingsPlanner.depthBiasTitle(depthBias,
                                                                                               cameraZoom: groundFogCameraZoom)
    }

    private func updateTerrainSurroundingsControls() {
        let settings = terrainSurroundingsSettings
        surroundingsRadiusSlider.doubleValue = Double(settings.sampleRadiusMetres)
        surroundingsRadiusLabel.stringValue = DebugOverlayTerrainSurroundingsSettingsPlanner.sampleRadiusTitle(settings.sampleRadiusMetres)
        surroundingsPlainSlider.doubleValue = Double(settings.plainBelowMetres)
        surroundingsPlainLabel.stringValue = DebugOverlayTerrainSurroundingsSettingsPlanner.plainBelowTitle(settings.plainBelowMetres)
        surroundingsMountainsSlider.doubleValue = Double(settings.mountainsAboveMetres)
        surroundingsMountainsLabel.stringValue = DebugOverlayTerrainSurroundingsSettingsPlanner.mountainsAboveTitle(settings.mountainsAboveMetres)
        surroundingsSmoothingSlider.doubleValue = settings.smoothingHalfLife
        surroundingsSmoothingLabel.stringValue = DebugOverlayTerrainSurroundingsSettingsPlanner.smoothingHalfLifeTitle(settings.smoothingHalfLife)
    }

    private func updateAtmosphereControls() {
        atmosphereEnabledSwitch.state = atmosphereSettings.isEnabled ? .on : .off
        let zoom = groundFogCameraZoom
        atmosphereColorWell.color = Self.color(atmosphereSettings.color.value(atZoom: zoom))
        let intensity = atmosphereSettings.intensity.value(atZoom: zoom)
        atmosphereIntensitySlider.doubleValue = Double(intensity)
        atmosphereIntensityLabel.stringValue = DebugOverlayAtmosphereSettingsPlanner.intensityTitle(intensity)
        atmosphereThicknessGraph.curve = atmosphereSettings.thickness
        atmosphereThicknessGraph.cameraZoom = zoom
        atmosphereThicknessLabel.stringValue = DebugOverlayAtmosphereSettingsPlanner.thicknessTitle(atmosphereSettings.thickness,
                                                                                                    cameraZoom: groundFogCameraZoom)
        let sunInfluence = atmosphereSettings.sunInfluence.value(atZoom: zoom)
        atmosphereSunInfluenceSlider.doubleValue = Double(sunInfluence)
        atmosphereSunInfluenceLabel.stringValue = DebugOverlayAtmosphereSettingsPlanner.sunInfluenceTitle(sunInfluence)

        // Off keeps only the limb feather; the rest means nothing then.
        [atmosphereColorWell, atmosphereIntensitySlider, atmosphereSunInfluenceSlider]
            .forEach { $0.isEnabled = atmosphereSettings.isEnabled }
        atmosphereThicknessGraph.isEnabled = atmosphereSettings.isEnabled
    }

    /// The settings state their colours in sRGB; the well shows and hands
    /// back the same.
    private static func color(_ rgb: SIMD3<Float>) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }

    private static func rgb(_ color: NSColor) -> SIMD3<Float>? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        return SIMD3<Float>(Float(srgb.redComponent), Float(srgb.greenComponent), Float(srgb.blueComponent))
    }

    /// A colour well in the default style: a click opens the shared
    /// colour panel, the wheel, the sliders and the hex field, so any
    /// colour can be picked, not one of a palette's swatches, and every
    /// change in the panel reaches the map as it is made.
    private func configureColorWell(_ well: NSColorWell, action: Selector) {
        well.target = self
        well.action = action
        well.isContinuous = true
        refuseFocus(well)
    }

    private func configureGroupLabel(_ label: NSTextField) {
        label.textColor = NSColor.white.withAlphaComponent(0.62)
        label.font = NSFont.systemFont(ofSize: 11, weight: .heavy)
        label.stringValue = label.stringValue.uppercased()
    }

    /// A rule card's name: brighter than a group header, bolder than a row.
    private func configureRuleCardTitle(_ label: NSTextField) {
        label.textColor = NSColor.white.withAlphaComponent(0.85)
        label.font = NSFont.systemFont(ofSize: 12, weight: .bold)
    }

    private func configureControlLabel(_ label: NSTextField, text: String) {
        label.stringValue = text
        label.textColor = .white
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
    }

    private func configureStatusLabel(_ label: NSTextField) {
        label.textColor = .white
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
    }

    private func configureSwitch(_ switchControl: NSSwitch, action: Selector) {
        switchControl.target = self
        switchControl.action = action
        switchControl.controlSize = .small
        refuseFocus(switchControl)
    }

    /// Keeps a control out of the responder chain.
    ///
    /// AppKit reveals whatever just became first responder by scrolling its
    /// enclosing scroll view, so clicking a switch halfway down the column
    /// scrolled the panel under the pointer. Nothing here is driven by the
    /// keyboard, and the map must keep key focus anyway, so no control in the
    /// panel accepts it.
    private func refuseFocus(_ control: NSControl) {
        control.refusesFirstResponder = true
    }

    private func configureSlider(_ slider: NSSlider,
                                 range: ClosedRange<Double>,
                                 action: Selector) {
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = action
        refuseFocus(slider)
    }

    private func configureBorderlessButton(_ button: NSButton) {
        refuseFocus(button)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.title = ""
    }

    private func configureActionButton(_ button: NSButton,
                                       title: String,
                                       symbolName: String?,
                                       action: Selector) {
        refuseFocus(button)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        button.layer?.cornerRadius = 6
        button.layer?.masksToBounds = true
        button.contentTintColor = .white
        button.imagePosition = .imageLeading
        button.target = self
        button.action = action
        applyActionButtonTitle(button,
                               title: title,
                               symbolName: symbolName)
    }

    private func applyActionButtonTitle(_ button: NSButton,
                                        title: String,
                                        symbolName: String?) {
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        if let symbolName {
            button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        } else {
            button.image = nil
        }
    }

    private func configureScrollView(_ scrollView: NSScrollView,
                                     documentView: NSView) {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        scrollView.documentView = documentView
    }

    private func updateTileTraceControl() {
        let title = DebugOverlayHUDTextComposer.traceButtonTitle(isRecording: tileTraceSnapshot.isRecording)
        applyActionButtonTitle(tileTraceButton,
                               title: title,
                               symbolName: DebugOverlayHUDTextComposer.traceButtonImageName(isRecording: tileTraceSnapshot.isRecording))
        tileTraceButton.layer?.backgroundColor = tileTraceSnapshot.isRecording
            ? NSColor.systemRed.withAlphaComponent(0.35).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor
        tileTraceStatusLabel.stringValue = DebugOverlayHUDTextComposer.tileTraceStatusText(tileTraceSnapshot)
    }

    private func updateBaseLabelTraceControl() {
        let title = DebugOverlayHUDTextComposer.traceButtonTitle(isRecording: baseLabelTraceSnapshot.isRecording)
        applyActionButtonTitle(baseLabelTraceButton,
                               title: title,
                               symbolName: DebugOverlayHUDTextComposer.traceButtonImageName(isRecording: baseLabelTraceSnapshot.isRecording))
        baseLabelTraceButton.layer?.backgroundColor = baseLabelTraceSnapshot.isRecording
            ? NSColor.systemRed.withAlphaComponent(0.35).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor
        baseLabelTraceStatusLabel.stringValue = DebugOverlayHUDTextComposer.baseLabelTraceStatusText(baseLabelTraceSnapshot)
    }

    private func updateCollapseButtonImage() {
        let imageName = isCollapsed ? "chevron.down" : "chevron.up"
        collapseButton.image = NSImage(systemSymbolName: imageName,
                                       accessibilityDescription: isCollapsed ? "Expand debug panel" : "Collapse debug panel")
    }

    // MARK: - Actions

    @objc private func toggleCollapsed() {
        isCollapsed.toggle()
        onShownContentChanged?(shownContent)
        updateCollapseButtonImage()
        scrollView.isHidden = isCollapsed
        tabScrollView.isHidden = isCollapsed
        needsLayout = true
    }

    @objc private func axesSwitchChanged() {
        onAxesEnabledChanged?(axesSwitch.state == .on)
    }

    @objc private func tileGridSwitchChanged() {
        onTileGridEnabledChanged?(tileGridSwitch.state == .on)
    }

    @objc private func tileGridDensityControlChanged() {
        onTileGridDensityChanged?(DebugOverlayHUDTextComposer.tileGridDensity(atIndex: tileGridDensityControl.selectedSegment))
    }

    @objc private func nearBuildingTilesControlChanged() {
        let counts = DebugOverlayControlState.nearBuildingTileCounts
        guard counts.indices.contains(nearBuildingTilesControl.selectedSegment) else { return }
        onNearBuildingTileCountChanged?(counts[nearBuildingTilesControl.selectedSegment])
    }

    @objc private func tileLayersSwitchChanged() {
        onTileLayersEnabledChanged?(tileLayersSwitch.state == .on)
    }



    @objc private func wireframeSwitchChanged() {
        onWireframeEnabledChanged?(wireframeSwitch.state == .on)
    }

    @objc private func roadLabelTilesSwitchChanged() {
        onRoadLabelTilesEnabledChanged?(roadLabelTilesSwitch.state == .on)
    }

    @objc private func baseLabelBoundsSwitchChanged() {
        onBaseLabelBoundsEnabledChanged?(baseLabelBoundsSwitch.state == .on)
    }

    @objc private func roadLabelBoundsSwitchChanged() {
        onRoadLabelBoundsEnabledChanged?(roadLabelBoundsSwitch.state == .on)
    }

    @objc private func localLabelDistanceSliderChanged() {
        let meters = Float(localLabelDistanceSlider.doubleValue.rounded())
        localLabelDistanceLabel.stringValue = Self.localLabelDistanceTitle(meters)
        onLocalLabelDistanceChanged?(meters)
    }

    /// The hillshade's fade, as the map runs with it: the panel's own once
    /// dragged, the style's before.
    /// The names' and the POIs' opacity curves, the panel's drag or the
    /// style's.
    func apply(labelOpacity opacity: ImmersiveMapLabelOpacity) {
        guard opacity != labelOpacity else { return }
        labelOpacity = opacity
        updateLabelOpacityControls()
    }

    func apply(hillshadeFade fade: GroundReliefHillshade.Fade) {
        guard fade != hillshadeFade else { return }
        hillshadeFade = fade
        updateHillshadeFadeControls()
    }

    /// The mountains' shadows as the map runs with them: the panel's own
    /// once switched, the setting's before.
    func apply(reliefCastsShadows: Bool) {
        reliefShadowsSwitch.state = reliefCastsShadows ? .on : .off
    }

    @objc private func reliefShadowsSwitchChanged() {
        onReliefShadowsChanged?(reliefShadowsSwitch.state == .on)
    }

    /// The occlusion of the sky, as the map runs with it: the panel's own
    /// once dragged, the style's before.
    func apply(terrainOcclusion occlusion: ImmersiveMapTerrainOcclusion) {
        terrainOcclusion = occlusion
        updateOcclusionControls()
    }

    func apply(terrainOcclusionDebugView isEnabled: Bool) {
        occlusionDebugViewSwitch.state = isEnabled ? .on : .off
    }

    private func updateOcclusionControls() {
        occlusionEnabledSwitch.state = terrainOcclusion.isEnabled ? .on : .off
        let strength = terrainOcclusion.strength.value(atZoom: groundFogCameraZoom)
        occlusionStrengthSlider.doubleValue = Double(strength)
        occlusionStrengthLabel.stringValue = DebugOverlayOcclusionPlanner.strengthTitle(strength)
        occlusionRadiusSlider.doubleValue = DebugOverlayOcclusionPlanner.sliderValue(radiusMetres: terrainOcclusion.radiusMeters)
        occlusionRadiusLabel.stringValue = DebugOverlayOcclusionPlanner.radiusTitle(terrainOcclusion.radiusMeters)
        occlusionDirectionsControl.selectedSegment = DebugOverlayOcclusionPlanner.directionsIndex(for: terrainOcclusion.directions)
        occlusionResolutionControl.selectedSegment = DebugOverlayOcclusionPlanner.resolutionIndex(for: terrainOcclusion.resolution)
        for control in [occlusionStrengthSlider, occlusionRadiusSlider, occlusionDirectionsControl, occlusionResolutionControl] {
            control.isEnabled = terrainOcclusion.isEnabled
        }
    }

    /// The strength at the camera's zoom, to a hundredth.
    @objc private func occlusionStrengthSliderChanged() {
        var occlusion = terrainOcclusion
        occlusion.strength.set(Float((occlusionStrengthSlider.doubleValue * 100).rounded() / 100), nearZoom: groundFogCameraZoom)
        publish(terrainOcclusion: occlusion)
    }

    /// The other controls as one: an edit of any of them sends the whole.
    @objc private func occlusionControlChanged() {
        var occlusion = terrainOcclusion
        occlusion.isEnabled = occlusionEnabledSwitch.state == .on
        occlusion.radiusMeters = DebugOverlayOcclusionPlanner.radiusMetres(sliderValue: occlusionRadiusSlider.doubleValue)
        let directions = DebugOverlayOcclusionPlanner.directionsOptions
        let resolutions = DebugOverlayOcclusionPlanner.resolutionOptions
        occlusion.directions = directions[min(max(occlusionDirectionsControl.selectedSegment, 0), directions.count - 1)]
        occlusion.resolution = resolutions[min(max(occlusionResolutionControl.selectedSegment, 0), resolutions.count - 1)]
        publish(terrainOcclusion: occlusion)
    }

    private func publish(terrainOcclusion occlusion: ImmersiveMapTerrainOcclusion) {
        terrainOcclusion = occlusion
        updateOcclusionControls()
        onTerrainOcclusionChanged?(occlusion)
    }

    @objc private func occlusionDebugViewSwitchChanged() {
        onTerrainOcclusionDebugViewChanged?(occlusionDebugViewSwitch.state == .on)
    }

    /// The hillshade's amounts, as the map runs with them: the panel's own
    /// once dragged, the style's at the camera's zoom before.
    func apply(hillshadeAmounts amounts: GroundReliefHillshade.Amounts?, style: ImmersiveMapHillshade) {
        hillshadeAmounts = amounts
        hillshadeStyle = style
        updateHillshadeAmountControls()
    }

    private func updateHillshadeAmountControls() {
        let amounts = hillshadeAmounts ?? GroundReliefHillshade.Amounts(style: hillshadeStyle, zoom: groundFogCameraZoom)
        hillshadeIntensitySlider.doubleValue = Double(amounts.intensity)
        hillshadeShadowSlider.doubleValue = Double(amounts.shadow)
        hillshadeHighlightSlider.doubleValue = Double(amounts.highlight)
        updateHillshadeAmountLabels(amounts)
    }

    /// The three sliders as one: a drag of any of them sends them all.
    @objc private func hillshadeAmountSliderChanged() {
        func rounded(_ slider: NSSlider) -> Float {
            Float((slider.doubleValue * 100).rounded() / 100)
        }
        let amounts = GroundReliefHillshade.Amounts(intensity: rounded(hillshadeIntensitySlider),
                                                    shadow: rounded(hillshadeShadowSlider),
                                                    highlight: rounded(hillshadeHighlightSlider))
        hillshadeAmounts = amounts
        updateHillshadeAmountLabels(amounts)
        onHillshadeAmountsChanged?(amounts)
    }

    private func updateHillshadeAmountLabels(_ amounts: GroundReliefHillshade.Amounts) {
        hillshadeIntensityLabel.stringValue = "Hillshade intensity \(String(format: "%.2f", amounts.intensity))"
        hillshadeShadowLabel.stringValue = "Slope shadow \(String(format: "%.2f", amounts.shadow))"
        hillshadeHighlightLabel.stringValue = "Slope highlight \(String(format: "%.2f", amounts.highlight))"
    }

    @objc private func labelMinimumScaleSliderChanged() {
        let scale = Float((labelMinimumScaleSlider.doubleValue * 100).rounded() / 100)
        labelMinimumScaleLabel.stringValue = Self.labelMinimumScaleTitle(scale)
        onLabelMinimumScaleChanged?(scale)
    }

    private static func labelMinimumScaleTitle(_ scale: Float) -> String {
        "Label min scale \(String(format: "%.2f", scale))"
    }

    private static func localLabelDistanceTitle(_ meters: Float) -> String {
        "Local labels \(Int(meters.rounded())) m"
    }

    @objc private func surfaceModeButtonTapped() {
        onSurfaceModeSwitchRequested?()
    }

    @objc private func tileTraceButtonTapped() {
        onTileTraceRecordingToggle?()
    }

    @objc private func tileTraceCopyButtonTapped() {
        guard let url = tileTraceSnapshot.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        tileTraceStatusLabel.stringValue = "Path copied: \(url.lastPathComponent)"
    }

    @objc private func baseLabelTraceButtonTapped() {
        onBaseLabelTraceRecordingToggle?()
    }

    @objc private func shadowsEnabledSwitchChanged() {
        var settings = shadowSettings
        settings.isEnabled = shadowsEnabledSwitch.state == .on
        publish(shadowSettings: settings)
    }

    @objc private func shadowMapResolutionControlChanged() {
        var settings = shadowSettings
        settings.mapResolution = DebugOverlayShadowSettingsPlanner.mapResolution(atIndex: shadowMapResolutionControl.selectedSegment)
        publish(shadowSettings: settings)
    }

    @objc private func shadowNormalOffsetSliderChanged() {
        var settings = shadowSettings
        settings.normalOffsetTexels = Float(shadowNormalOffsetSlider.doubleValue)
        publish(shadowSettings: settings)
    }

    @objc private func shadowCasterHeightSliderChanged() {
        var settings = shadowSettings
        settings.maxCasterHeightMeters = Float(shadowCasterHeightSlider.doubleValue)
        publish(shadowSettings: settings)
    }

    @objc private func shadowSoftnessSliderChanged() {
        var settings = shadowSettings
        settings.softness.set(Float(shadowSoftnessSlider.doubleValue), nearZoom: groundFogCameraZoom)
        publish(shadowSettings: settings)
    }

    @objc private func fogEnabledSwitchChanged() {
        var settings = fogSettings
        settings.isEnabled = fogEnabledSwitch.state == .on
        publish(fogSettings: settings)
    }

    @objc private func fogSkyColorWellChanged() {
        guard let rgb = Self.rgb(fogSkyColorWell.color) else { return }
        var settings = fogSettings
        settings.skyColor.set(rgb, nearZoom: groundFogCameraZoom)
        publish(fogSettings: settings)
    }

    @objc private func fogHorizonColorWellChanged() {
        guard let rgb = Self.rgb(fogHorizonColorWell.color) else { return }
        var settings = fogSettings
        settings.horizonColor.set(rgb, nearZoom: groundFogCameraZoom)
        publish(fogSettings: settings)
    }

    private func publish(fogSettings settings: ImmersiveMapSettings.FogSettings) {
        fogSettings = settings
        updateFogControls()
        needsLayout = true
        onFogSettingsChanged?(settings)
    }

    @objc private func groundFogBuildingsSwitchChanged() {
        var settings = groundFogSettings
        settings.veilsBuildings = groundFogBuildingsSwitch.state == .on
        publish(groundFogSettings: settings)
    }

    @objc private func groundFogSkyColorSwitchChanged() {
        var settings = groundFogSettings
        settings.takesSkyColor = groundFogSkyColorSwitch.state == .on
        publish(groundFogSettings: settings)
    }

    @objc private func groundFogEnabledSwitchChanged() {
        var settings = groundFogSettings
        settings.isEnabled = groundFogEnabledSwitch.state == .on
        publish(groundFogSettings: settings)
    }

    @objc private func groundFogResetButtonTapped() {
        onGroundFogResetRequested?()
    }

    /// The preset goes to the air being edited: the mountains' once it is
    /// on and chosen, else the plain's.
    @objc private func groundFogMountainPresetButtonTapped() {
        publish(groundFogSettings: DebugOverlayGroundFogSettingsPlanner.mountainAirPreset(from: groundFogSettings))
    }

    /// On, the mountains' air starts as the preset from the plain's and the
    /// group turns to editing it. Off, there is one air again.
    @objc private func groundFogMountainSwitchChanged() {
        if groundFogMountainSwitch.state == .on {
            mountainGroundFogSettings = DebugOverlayGroundFogSettingsPlanner.mountainAirPreset(from: plainGroundFogSettings)
            editsMountainAir = true
        } else {
            mountainGroundFogSettings = nil
            editsMountainAir = false
        }
        updateGroundFogControls()
        needsLayout = true
        onMountainGroundFogSettingsChanged?(mountainGroundFogSettings)
    }

    @objc private func groundFogAirControlChanged() {
        editsMountainAir = groundFogAirControl.selectedSegment == 1 && mountainGroundFogSettings != nil
        updateGroundFogControls()
        needsLayout = true
    }

    @objc private func groundFogSeaLevelSwitchChanged() {
        var settings = groundFogSettings
        settings.heightsFromSeaLevel = groundFogSeaLevelSwitch.state == .on
        publish(groundFogSettings: settings)
    }

    @objc private func groundFogBaseAltitudeSliderChanged() {
        var settings = groundFogSettings
        settings.baseAltitudeMeters = Float((groundFogBaseAltitudeSlider.doubleValue / 50).rounded() * 50)
        publish(groundFogSettings: settings)
    }

    @objc private func exportButtonTapped() {
        onExportSettingsRequested?()
    }

    /// What the last export did: the file's path, or why it failed.
    func apply(exportStatus: String) {
        exportStatusLabel.stringValue = exportStatus
        needsLayout = true
    }

    // MARK: - Tabs

    @objc private func tabButtonTapped(_ sender: NSButton) {
        guard let category = DebugOverlayPanelCategory(rawValue: sender.tag), category != selectedCategory else {
            return
        }
        selectedCategory = category
        updateTabButtons()
        onShownContentChanged?(shownContent)
        // A new tab starts at its top, not wherever the last one was scrolled.
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        needsLayout = true
    }

    /// The selected tab filled, the others as faint as the panel's buttons.
    private func updateTabButtons() {
        for button in tabButtons {
            let isSelected = button.tag == selectedCategory.rawValue
            button.layer?.backgroundColor = NSColor.white.withAlphaComponent(isSelected ? 0.3 : 0.08).cgColor
            button.contentTintColor = isSelected ? .white : NSColor.white.withAlphaComponent(0.7)
        }
    }

    @objc private func groundFogColorWellChanged() {
        guard let rgb = Self.rgb(groundFogColorWell.color) else { return }
        var settings = groundFogSettings
        var color = settings.color ?? ImmersiveMapRGBCurve(rgb)
        color.set(rgb, nearZoom: groundFogCameraZoom)
        settings.color = color
        publish(groundFogSettings: settings)
    }

    /// The edited air, to whichever of the two it is.
    private func publish(groundFogSettings settings: ImmersiveMapSettings.GroundFogSettings) {
        groundFogSettings = settings
        updateGroundFogControls()
        needsLayout = true
        if editsMountainAir, mountainGroundFogSettings != nil {
            onMountainGroundFogSettingsChanged?(settings)
        } else {
            onGroundFogSettingsChanged?(settings)
        }
    }

    @objc private func atmosphereEnabledSwitchChanged() {
        var settings = atmosphereSettings
        settings.isEnabled = atmosphereEnabledSwitch.state == .on
        publish(atmosphereSettings: settings)
    }

    @objc private func atmosphereColorWellChanged() {
        guard let rgb = Self.rgb(atmosphereColorWell.color) else { return }
        var settings = atmosphereSettings
        settings.color.set(rgb, nearZoom: groundFogCameraZoom)
        publish(atmosphereSettings: settings)
    }

    @objc private func atmosphereIntensitySliderChanged() {
        var settings = atmosphereSettings
        settings.intensity.set(Float(atmosphereIntensitySlider.doubleValue), nearZoom: groundFogCameraZoom)
        publish(atmosphereSettings: settings)
    }

    @objc private func atmosphereSunInfluenceSliderChanged() {
        var settings = atmosphereSettings
        settings.sunInfluence.set(Float(atmosphereSunInfluenceSlider.doubleValue), nearZoom: groundFogCameraZoom)
        publish(atmosphereSettings: settings)
    }

    /// One action for the four sliders: the group is read as a whole, in
    /// round metres and hundredths of a second.
    @objc private func surroundingsSliderChanged() {
        let settings = ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings(
            sampleRadiusMetres: Float(surroundingsRadiusSlider.doubleValue.rounded()),
            plainBelowMetres: Float(surroundingsPlainSlider.doubleValue.rounded()),
            mountainsAboveMetres: Float(surroundingsMountainsSlider.doubleValue.rounded()),
            smoothingHalfLife: (surroundingsSmoothingSlider.doubleValue * 100).rounded() / 100)
        terrainSurroundingsSettings = settings
        updateTerrainSurroundingsControls()
        onTerrainSurroundingsSettingsChanged?(settings)
    }

    @objc private func globeLightEnabledSwitchChanged() {
        var settings = globeLightSettings
        settings.isEnabled = globeLightEnabledSwitch.state == .on
        publish(globeLightSettings: settings)
    }

    @objc private func globeLightLatitudeSliderChanged() {
        var settings = globeLightSettings
        settings.subsolarLatitudeDegrees = Float(globeLightLatitudeSlider.doubleValue.rounded())
        publish(globeLightSettings: settings)
    }

    @objc private func globeLightLongitudeSliderChanged() {
        var settings = globeLightSettings
        settings.subsolarLongitudeDegrees = Float(globeLightLongitudeSlider.doubleValue.rounded())
        publish(globeLightSettings: settings)
    }

    @objc private func globeLightSoftnessSliderChanged() {
        var settings = globeLightSettings
        settings.terminatorSoftness.set(Float((globeLightSoftnessSlider.doubleValue * 100).rounded() / 100),
                                        nearZoom: groundFogCameraZoom)
        publish(globeLightSettings: settings)
    }

    @objc private func globeLightNightColorWellChanged() {
        guard let rgb = Self.rgb(globeLightNightColorWell.color) else { return }
        var settings = globeLightSettings
        settings.nightColor.set(rgb, nearZoom: groundFogCameraZoom)
        publish(globeLightSettings: settings)
    }

    private func publish(globeLightSettings settings: ImmersiveMapSettings.GlobeLightSettings) {
        globeLightSettings = settings
        updateGlobeLightControls()
        needsLayout = true
        onGlobeLightSettingsChanged?(settings)
    }

    private func publish(modelDepthBias curve: ImmersiveMapZoomCurve) {
        guard modelDepthBias != nil else { return }
        modelDepthBias = curve
        updateModelControls()
        needsLayout = true
        onModelDepthBiasChanged?(curve)
    }

    @objc private func modelDarknessSliderChanged() {
        modelDarkness = modelDarknessSlider.doubleValue
        updateModelControls()
        needsLayout = true
        onModelDarknessChanged?(modelDarkness)
    }

    private func publish(atmosphereSettings settings: ImmersiveMapSettings.AtmosphereSettings) {
        atmosphereSettings = settings
        updateAtmosphereControls()
        needsLayout = true
        onAtmosphereSettingsChanged?(settings)
    }

    /// The panel owns the value while a slider is dragged: the labels update
    /// immediately, and the settings round trip back through
    /// `apply(shadowSettings:sunDirection:)` on the next frame, which is a
    /// no-op when nothing else changed it.
    private func publish(shadowSettings settings: ImmersiveMapSettings.ShadowSettings) {
        shadowSettings = settings
        updateShadowControls()
        needsLayout = true
        onShadowSettingsChanged?(settings)
    }

    private func publishSunDirection(azimuthDegrees: Double, elevationDegrees: Double) {
        let direction = DebugOverlaySunAngles.direction(azimuthDegrees: azimuthDegrees,
                                                        elevationDegrees: elevationDegrees)
        sunDirection = direction
        updateShadowControls()
        onSunDirectionChanged?(direction)
    }

    // MARK: - Text styling

    private func attributedText(_ text: String,
                                fontSize: CGFloat,
                                color: NSColor) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: color
            ]
        )
    }

    private func diagnosticsAttributedText(_ text: String,
                                           fontSize: CGFloat,
                                           color: NSColor) -> NSAttributedString {
        let attributedText = NSMutableAttributedString(attributedString: attributedText(text,
                                                                                        fontSize: fontSize,
                                                                                        color: color))
        for run in DebugOverlayDiagnosticsTextStylePlanner.makeRuns(for: text) {
            attributedText.addAttribute(.foregroundColor,
                                        value: diagnosticsColor(for: run.style),
                                        range: run.range)
        }
        return attributedText
    }

    private func diagnosticsColor(for style: DebugOverlayDiagnosticsTextStyle) -> NSColor {
        switch style {
        case let .section(title):
            return diagnosticsSectionColor(title: title)
        case .key:
            return NSColor.white.withAlphaComponent(0.58)
        case .warningValue:
            return NSColor.systemOrange
        }
    }

    private func diagnosticsSectionColor(title: String) -> NSColor {
        switch title {
        case "Camera":
            return NSColor.systemCyan
        case "Frame":
            return NSColor.systemGreen
        case "Tiles":
            return NSColor.systemYellow
        case "Labels":
            return NSColor.systemPurple
        case "Resources":
            return NSColor.systemBlue
        case "Globe culling":
            return NSColor.systemOrange
        case "Skip":
            return NSColor.systemRed
        default:
            return NSColor.white.withAlphaComponent(0.82)
        }
    }
}

/// Empty flipped container: subviews lay out top-down, as in UIKit.
private final class DebugOverlayFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class DebugOverlayTilesStatusListView: NSView {
    private typealias CardLayout = DebugOverlayTileCardLayout

    private var cards: [DebugOverlayTileCard] = []

    override var isFlipped: Bool { true }

    var rowCount: Int {
        cards.count
    }

    func apply(tiles: [TileLoadingStatusTileSnapshot]) {
        apply(cards: DebugOverlayTileCard.cards(for: tiles))
    }

    /// The relief tab's cards, already in their order.
    func apply(cards: [DebugOverlayTileCard]) {
        guard self.cards != cards else { return }
        self.cards = cards
        needsDisplay = true
    }

    /// The grid's height, every card in: the list is the last group of its
    /// tab, so a list that grows pushes nothing under it, and the tab's
    /// scroll view scrolls it with the rest of the tab.
    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        DebugOverlayPanelLayout.cardGridHeight(cardCount: cards.count,
                                               columns: Self.columns(forWidth: width),
                                               cardHeight: CardLayout.height,
                                               spacing: CardLayout.spacing)
    }

    private static func columns(forWidth width: CGFloat) -> Int {
        DebugOverlayPanelLayout.cardColumnCount(width: width,
                                                minimumCardWidth: CardLayout.minimumWidth,
                                                spacing: CardLayout.spacing)
    }

    override func draw(_: NSRect) {
        guard cards.isEmpty == false else {
            return
        }
        let columns = Self.columns(forWidth: bounds.width)
        for (index, card) in cards.enumerated() {
            draw(card: card,
                 in: DebugOverlayPanelLayout.cardFrame(index: index,
                                                       columns: columns,
                                                       width: bounds.width,
                                                       cardHeight: CardLayout.height,
                                                       spacing: CardLayout.spacing))
        }
    }

    private func draw(card: DebugOverlayTileCard, in frame: CGRect) {
        let color = Self.statusColor(card.status)
        let shape = NSBezierPath(roundedRect: frame, xRadius: CardLayout.cornerRadius, yRadius: CardLayout.cornerRadius)
        NSColor.black.withAlphaComponent(CardLayout.backgroundAlpha).setFill()
        shape.fill()
        color.withAlphaComponent(CardLayout.tintAlpha).setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        color.setFill()
        CardLayout.stripeRect(in: frame).fill()
        NSGraphicsContext.restoreGraphicsState()

        let radius = CardLayout.progressHeight * 0.5
        NSColor.black.withAlphaComponent(CardLayout.progressTrackAlpha).setFill()
        NSBezierPath(roundedRect: CardLayout.progressTrackRect(in: frame), xRadius: radius, yRadius: radius).fill()
        color.withAlphaComponent(CardLayout.progressAlpha).setFill()
        NSBezierPath(roundedRect: CardLayout.progressRect(in: frame, progress: card.progress), xRadius: radius, yRadius: radius).fill()

        let titleFont = NSFont.monospacedSystemFont(ofSize: CardLayout.titleFontSize, weight: .heavy)
        let detailFont = NSFont.monospacedSystemFont(ofSize: CardLayout.detailFontSize, weight: .bold)
        let titleLineHeight = Self.lineHeight(of: titleFont)
        let detailLineHeight = Self.lineHeight(of: detailFont)
        let statusAttributes = Self.attributes(font: detailFont, color: color)
        let statusWidth = (card.statusText as NSString).size(withAttributes: statusAttributes).width
        // The title in its zoom's colour, the one the tile's outline and
        // label on the map take (`DebugTileZoomPalette`).
        let zoomColor = DebugTileZoomPalette.color(forZoom: card.tile.z)
        card.title.draw(in: CardLayout.titleRect(in: frame, lineHeight: titleLineHeight, statusWidth: statusWidth),
                        withAttributes: Self.attributes(font: titleFont,
                                                        color: NSColor(red: CGFloat(zoomColor.x), green: CGFloat(zoomColor.y),
                                                                       blue: CGFloat(zoomColor.z), alpha: 1)))
        card.statusText.draw(in: CardLayout.statusRect(in: frame,
                                                       titleLineHeight: titleLineHeight,
                                                       lineHeight: detailLineHeight,
                                                       width: statusWidth),
                             withAttributes: statusAttributes)
        card.stagesText.draw(in: CardLayout.stagesRect(in: frame, lineHeight: detailLineHeight),
                             withAttributes: Self.attributes(font: detailFont, color: NSColor.white.withAlphaComponent(0.86)))
        card.layersText.draw(in: CardLayout.layersRect(in: frame, lineHeight: detailLineHeight),
                             withAttributes: Self.attributes(font: detailFont, color: NSColor.white.withAlphaComponent(0.66)))
    }

    /// One line, cut with an ellipsis where the card is too narrow for it.
    private static func attributes(font: NSFont, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private static func lineHeight(of font: NSFont) -> CGFloat {
        font.ascender - font.descender + font.leading
    }

    private static func statusColor(_ status: TileLoadingTileStatus) -> NSColor {
        switch status {
        case .ready:
            return NSColor.systemGreen
        case .failed:
            return NSColor.systemRed
        case .queued, .loading, .parsing:
            return NSColor.systemYellow
        }
    }
}

/// The coverage map of the Tiles tab: the frame's placements from above
/// (`DebugOverlayTileCoverage`), each slot a square filled and outlined
/// in its zoom's colour, the coarse ones under the fine, the view's
/// ground footprint in white over them, a cross at the point the camera
/// looks at and a dot at the eye. North up, nothing stretched.
private final class DebugOverlayTileCoverageView: NSView {
    private typealias CoverageLayout = DebugOverlayTileCoverageLayout

    private var coverage: DebugOverlayTileCoverage?

    override var isFlipped: Bool { true }

    func apply(coverage: DebugOverlayTileCoverage?) {
        guard self.coverage != coverage else { return }
        self.coverage = coverage
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: CoverageLayout.cornerRadius, yRadius: CoverageLayout.cornerRadius)
        NSColor.black.withAlphaComponent(0.45).setFill()
        shape.fill()
        guard let coverage else { return }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let window = CoverageLayout.window(for: coverage)
        let side = bounds.width
        let font = NSFont.monospacedSystemFont(ofSize: CoverageLayout.labelFontSize, weight: .bold)
        for placement in CoverageLayout.drawingOrder(coverage.placements) {
            let rect = CoverageLayout.rect(placement.square, window: window, side: side)
            let color = Self.color(DebugTileZoomPalette.color(forZoom: placement.slot.z))
            color.withAlphaComponent(CoverageLayout.tileFillAlpha).setFill()
            rect.fill(using: .sourceOver)
            color.setStroke()
            let outline = NSBezierPath(rect: rect.insetBy(dx: CoverageLayout.tileLineWidth / 2, dy: CoverageLayout.tileLineWidth / 2))
            outline.lineWidth = CoverageLayout.tileLineWidth
            outline.stroke()
            guard rect.width >= CoverageLayout.labelledSquareSide else { continue }
            var lines = [(text: "\(placement.slot.x)/\(placement.slot.y)/\(placement.slot.z)", color: color)]
            if placement.isStandIn, rect.width >= CoverageLayout.sourceLabelledSquareSide {
                lines.append((text: "src \(placement.source.x)/\(placement.source.y)/\(placement.source.z)",
                              color: Self.color(DebugTileZoomPalette.color(forZoom: placement.source.z))))
            }
            let lineHeight = font.ascender - font.descender + font.leading
            var top = rect.minY + 3
            for line in lines {
                line.text.draw(in: CGRect(x: rect.minX + 4, y: top, width: rect.width - 8, height: lineHeight),
                               withAttributes: [.font: font, .foregroundColor: line.color,
                                                .strokeColor: NSColor.black.withAlphaComponent(0.8), .strokeWidth: -2.5])
                top += lineHeight
            }
        }
        if coverage.footprint.count >= 3 {
            let path = NSBezierPath()
            for (index, vertex) in coverage.footprint.enumerated() {
                let point = CoverageLayout.point(vertex, window: window, side: side)
                if index == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            NSColor.white.withAlphaComponent(CoverageLayout.footprintFillAlpha).setFill()
            path.fill()
            NSColor.white.setStroke()
            path.lineWidth = CoverageLayout.footprintLineWidth
            path.stroke()
        }
        let center = CoverageLayout.point(coverage.center, window: window, side: side)
        let cross = NSBezierPath()
        let arm = CoverageLayout.markerRadius * 1.6
        cross.move(to: CGPoint(x: center.x - arm, y: center.y))
        cross.line(to: CGPoint(x: center.x + arm, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: center.y - arm))
        cross.line(to: CGPoint(x: center.x, y: center.y + arm))
        cross.lineWidth = 1.5
        NSColor.white.setStroke()
        cross.stroke()
        if let eye = coverage.eye {
            let point = CoverageLayout.point(eye, window: window, side: side)
            let radius = CoverageLayout.markerRadius
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func color(_ rgb: SIMD3<Float>) -> NSColor {
        NSColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }
}

/// The relief tab's map (`DebugOverlayReliefCoverage`): each terrain tile
/// as its square in its zoom's colour, filled once it is in, outlined in
/// yellow while it loads, in grey while it waits for a slot and in red
/// after a failure, the frame's wanted tiles strong and the ones kept from
/// earlier frames faint, under the view's footprint, the point the camera
/// looks at and the eye, as the tiles' map draws them.
private final class DebugOverlayReliefCoverageView: NSView {
    private typealias CoverageLayout = DebugOverlayTileCoverageLayout

    private var coverage: DebugOverlayReliefCoverage?

    override var isFlipped: Bool { true }

    func apply(coverage: DebugOverlayReliefCoverage?) {
        guard self.coverage != coverage else { return }
        self.coverage = coverage
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds, xRadius: CoverageLayout.cornerRadius, yRadius: CoverageLayout.cornerRadius)
        NSColor.black.withAlphaComponent(0.45).setFill()
        shape.fill()
        guard let coverage else { return }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let window = coverage.window
        let side = bounds.width
        let font = NSFont.monospacedSystemFont(ofSize: CoverageLayout.labelFontSize, weight: .bold)
        for square in coverage.drawingOrder {
            let rect = CoverageLayout.rect(square.square, window: window, side: side)
            let zoomColor = Self.color(DebugTileZoomPalette.color(forZoom: square.tile.z))
            let strength: CGFloat = square.isWanted ? 1 : 0.35
            let stroke: NSColor
            switch square.state {
            case .resident:
                zoomColor.withAlphaComponent(CoverageLayout.tileFillAlpha * strength).setFill()
                rect.fill(using: .sourceOver)
                stroke = zoomColor
            case .loading:
                stroke = .systemYellow
            case .queued:
                stroke = .systemGray
            case .failed:
                NSColor.systemRed.withAlphaComponent(0.2 * strength).setFill()
                rect.fill(using: .sourceOver)
                stroke = .systemRed
            }
            stroke.withAlphaComponent(strength).setStroke()
            let outline = NSBezierPath(rect: rect.insetBy(dx: CoverageLayout.tileLineWidth / 2, dy: CoverageLayout.tileLineWidth / 2))
            outline.lineWidth = CoverageLayout.tileLineWidth
            outline.stroke()
            guard square.isWanted, rect.width >= CoverageLayout.labelledSquareSide else { continue }
            let lineHeight = font.ascender - font.descender + font.leading
            "\(square.tile.x)/\(square.tile.y)/\(square.tile.z)".draw(
                in: CGRect(x: rect.minX + 4, y: rect.minY + 3, width: rect.width - 8, height: lineHeight),
                withAttributes: [.font: font, .foregroundColor: zoomColor,
                                 .strokeColor: NSColor.black.withAlphaComponent(0.8), .strokeWidth: -2.5])
        }
        if coverage.footprint.count >= 3 {
            let path = NSBezierPath()
            for (index, vertex) in coverage.footprint.enumerated() {
                let point = CoverageLayout.point(vertex, window: window, side: side)
                if index == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            NSColor.white.withAlphaComponent(CoverageLayout.footprintFillAlpha).setFill()
            path.fill()
            NSColor.white.setStroke()
            path.lineWidth = CoverageLayout.footprintLineWidth
            path.stroke()
        }
        let center = CoverageLayout.point(coverage.center, window: window, side: side)
        let cross = NSBezierPath()
        let arm = CoverageLayout.markerRadius * 1.6
        cross.move(to: CGPoint(x: center.x - arm, y: center.y))
        cross.line(to: CGPoint(x: center.x + arm, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: center.y - arm))
        cross.line(to: CGPoint(x: center.x, y: center.y + arm))
        cross.lineWidth = 1.5
        NSColor.white.setStroke()
        cross.stroke()
        if let eye = coverage.eye {
            let point = CoverageLayout.point(eye, window: window, side: side)
            let radius = CoverageLayout.markerRadius
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func color(_ rgb: SIMD3<Float>) -> NSColor {
        NSColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }
}

#endif
