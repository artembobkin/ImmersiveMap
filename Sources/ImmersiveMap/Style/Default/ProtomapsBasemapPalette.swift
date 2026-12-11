// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Every colour the built-in style draws its fills, lines and buildings in:
/// one place of the palette (`ImmersiveMapPalette`) each, worked out from
/// the theme on the CPU when the palette is read, never by the rules. A
/// colour the rules used to derive from the theme (a tunnel's tone, a
/// casing, the vegetation's blend toward the shared green of the globe,
/// the softened borders, a road's globe look) is a place of its own here,
/// so the rules name a place and the frame reads the colour.
///
/// The places follow `all`, whatever the theme: a theme recoloured keeps
/// every place, so the prepared tiles keep naming the right colours.
enum ProtomapsBasemapColor: Hashable, Sendable {
    case land
    case water
    /// A culverted waterway: the water at the tunnel opacity.
    case waterTunnel
    /// A ferry route: the water, without the globe's own water.
    case ferry
    case sand
    case ice
    case residential
    case industrial
    case wood
    case grass
    case farmland
    case wetland
    case aeroway
    /// A runway or a taxiway line: the aeroway, without the globe's own.
    case aerowayLine
    /// The faint green of a protected area over the land.
    case protectedArea
    /// A class of the raster-derived land cover, blended toward the grass
    /// by a step of `vegetationBlendAmounts`.
    case vegetation(Vegetation, step: Int)
    case biome(Biome)
    /// The overview's road network, the main roads or the rest, under the
    /// globe's veil.
    case overviewNetwork(major: Bool)
    case boundary(Boundary)
    case building
    /// A road of the overview era: the class's asphalt on the plane, the
    /// overview network's tone under the veil on the globe and up to the
    /// roads' look switch.
    case overviewRoad(ProtomapsBasemapTheme.RoadClass, tunnel: Bool)
    /// A road of the street era: its asphalt, its tunnel and its casing.
    case road(ProtomapsBasemapTheme.RoadClass)
    case roadTunnel(ProtomapsBasemapTheme.RoadClass)
    case roadCasing(ProtomapsBasemapTheme.RoadClass)
    case roadMarking
    case rail
    case railTunnel
    /// A slot of the theme's labels, its letters or its halo, with the
    /// globe's labels' as its look on the globe.
    case label(LabelSlot, LabelPart)
    /// A house number's letters (`LabelStyles.addressFillColor`).
    case address
    /// The plate of a category of POIs and the colour of their names
    /// (`PoiCategoryColors`).
    case poiPlate(PoiPlate)
    /// A colour of a route sign of the theme (`RouteShields`), by the sign's
    /// place: a rule's index, or the rules' count for the fallback. The
    /// signs follow the fixed colours in the palette, four colours a sign
    /// (`shieldPartCount`), so their count is the theme's rules'.
    case shield(slot: Int, ShieldPart)

    enum LabelSlot: Hashable, Sendable, CaseIterable {
        case city
        case town
        case district
        case country
        case region
        case poi
        case water
        case road

        var keyPath: KeyPath<ProtomapsBasemapTheme.LabelStyles, ProtomapsBasemapTheme.LabelAppearance> {
            switch self {
            case .city: return \.city
            case .town: return \.town
            case .district: return \.district
            case .country: return \.country
            case .region: return \.region
            case .poi: return \.poi
            case .water: return \.water
            case .road: return \.road
            }
        }
    }

    enum LabelPart: Hashable, Sendable, CaseIterable {
        case fill
        case stroke
    }

    enum PoiPlate: Hashable, Sendable, CaseIterable {
        case food
        case coffee
        case bar
        case shop
        case hotel
        case health
        case education
        case culture
        case leisure
        case transport
        case civic
        case worship

        func color(in plates: ProtomapsBasemapTheme.PoiCategoryColors) -> SIMD3<Float> {
            switch self {
            case .food: return plates.food
            case .coffee: return plates.coffee
            case .bar: return plates.bar
            case .shop: return plates.shop
            case .hotel: return plates.hotel
            case .health: return plates.health
            case .education: return plates.education
            case .culture: return plates.culture
            case .leisure: return plates.leisure
            case .transport: return plates.transport
            case .civic: return plates.civic
            case .worship: return plates.worship
            }
        }
    }

    enum ShieldPart: Int, Hashable, Sendable, CaseIterable {
        case fill = 0
        case text = 1
        case border = 2
        /// The band across the top, the plate's fill for a sign with none.
        case header = 3
    }

    static let shieldPartCount = ShieldPart.allCases.count

    /// The three classes of the land cover that blend toward the grass.
    enum Vegetation: Hashable, Sendable, CaseIterable {
        case grassland
        case farmland
        case forest
    }

    /// The biomes of the overview, and the cover tones over them.
    enum Biome: Hashable, Sendable, CaseIterable {
        case tropicalMoistForest
        case tropicalDryForest
        case tropicalConiferForest
        case temperateBroadleafForest
        case temperateConiferForest
        case borealForest
        case tropicalGrassland
        case temperateGrassland
        case floodedGrassland
        case montaneGrassland
        case tundra
        case mediterraneanScrub
        case desert
        case mangrove
        case forestCover
        case farmlandCover
        case barrenCover

        func color(in biomes: ProtomapsBasemapTheme.BiomeStyles) -> SIMD4<Float> {
            switch self {
            case .tropicalMoistForest: return biomes.tropicalMoistForest
            case .tropicalDryForest: return biomes.tropicalDryForest
            case .tropicalConiferForest: return biomes.tropicalConiferForest
            case .temperateBroadleafForest: return biomes.temperateBroadleafForest
            case .temperateConiferForest: return biomes.temperateConiferForest
            case .borealForest: return biomes.borealForest
            case .tropicalGrassland: return biomes.tropicalGrassland
            case .temperateGrassland: return biomes.temperateGrassland
            case .floodedGrassland: return biomes.floodedGrassland
            case .montaneGrassland: return biomes.montaneGrassland
            case .tundra: return biomes.tundra
            case .mediterraneanScrub: return biomes.mediterraneanScrub
            case .desert: return biomes.desert
            case .mangrove: return biomes.mangrove
            case .forestCover: return biomes.forestCover
            case .farmlandCover: return biomes.farmlandCover
            case .barrenCover: return biomes.barrenCover
            }
        }
    }

    /// The borders by level, each softened toward white and made
    /// translucent by its own amounts, the country and the region apart
    /// over the globe and a country (tile zoom 6 and under). A national
    /// border is a reference line, not the subject of the map: it draws
    /// through the fills, half transparent, and over a country or the
    /// globe it lightens a little. Still the strongest line of the family
    /// at every zoom, so it stands apart from the regional borders by
    /// colour as well as by being the one solid line among them. Regional
    /// borders are a step lighter and more transparent than the national
    /// ones at every zoom, and over a country or the globe, where the lines
    /// are the one cold hue in the frame and a full purple reads as
    /// scribble, they lighten further.
    enum Boundary: Hashable, Sendable, CaseIterable {
        case countryOverview
        case country
        case regionOverview
        case region
        case local

        /// How far toward white and how opaque the border's tone is.
        var softening: (towardWhite: Float, alpha: Float) {
            switch self {
            case .countryOverview: return (0.15, 0.55)
            case .country: return (0, 0.65)
            case .regionOverview: return (0.45, 0.45)
            case .region: return (0.2, 0.6)
            case .local: return (0.45, 0.55)
            }
        }
    }

    /// How far the vegetation classes blend toward the grass, by step: the
    /// full merge of the globe's tiles (zoom 2 and under) first, the
    /// unmixed palette (zoom 8 and over) last.
    static let vegetationBlendAmounts: [Float] = [1.0, 0.5, 0.3, 0.15, 0.08, 0.04, 0.0]

    /// The blend step of a tile zoom: the full merge exists for the globe
    /// (z0-2), where raster blobs must disappear into one green mass. It
    /// releases fast below that: a half blend held into the country zooms
    /// kept every class the same green family while leaving the blob edges
    /// visible, which read as camouflage blotches over a plain that is
    /// two-thirds cropland. By z5 the ground and the fields are back to
    /// their own near-cream tones and forests are the one green left on
    /// them.
    static func vegetationStep(tileZoom: Int) -> Int {
        min(max(tileZoom - 2, 0), vegetationBlendAmounts.count - 1)
    }

    /// The road classes with a tone of their own on the street map: the
    /// `other` class wears the minor road's.
    static let roadClasses: [ProtomapsBasemapTheme.RoadClass] = [
        .motorway, .trunk, .primary, .secondary, .tertiary, .minor, .service, .path
    ]

    /// The road classes of the overview era (`overviewRoadStroke`).
    static let overviewRoadClasses: [ProtomapsBasemapTheme.RoadClass] = [
        .motorway, .trunk, .primary, .secondary, .tertiary
    ]

    /// Every place of the palette, in the order they are laid in it.
    static let all: [ProtomapsBasemapColor] = {
        var colors: [ProtomapsBasemapColor] = [
            .land, .water, .waterTunnel, .ferry, .sand, .ice, .residential, .industrial,
            .wood, .grass, .farmland, .wetland, .aeroway, .aerowayLine, .protectedArea
        ]
        for vegetation in Vegetation.allCases {
            for step in vegetationBlendAmounts.indices {
                colors.append(.vegetation(vegetation, step: step))
            }
        }
        colors += Biome.allCases.map { .biome($0) }
        colors += [.overviewNetwork(major: true), .overviewNetwork(major: false)]
        colors += Boundary.allCases.map { .boundary($0) }
        colors.append(.building)
        for roadClass in overviewRoadClasses {
            colors.append(.overviewRoad(roadClass, tunnel: false))
            colors.append(.overviewRoad(roadClass, tunnel: true))
        }
        for roadClass in roadClasses {
            colors += [.road(roadClass), .roadTunnel(roadClass), .roadCasing(roadClass)]
        }
        colors += [.roadMarking, .rail, .railTunnel]
        for slot in LabelSlot.allCases {
            colors += LabelPart.allCases.map { .label(slot, $0) }
        }
        colors.append(.address)
        colors += PoiPlate.allCases.map { .poiPlate($0) }
        return colors
    }()

    private static let idByColor: [ProtomapsBasemapColor: ImmersiveMapColorID] = {
        var ids: [ProtomapsBasemapColor: ImmersiveMapColorID] = [:]
        for (index, color) in all.enumerated() {
            ids[color] = ImmersiveMapPalette.id(ofStyleColorAt: index)
        }
        return ids
    }()

    /// The place of the colour in the style's palette.
    var id: ImmersiveMapColorID {
        if case .shield(let slot, let part) = self {
            return ImmersiveMapPalette.id(ofStyleColorAt: Self.all.count + slot * Self.shieldPartCount + part.rawValue)
        }
        return Self.idByColor[self.normalized] ?? .transparent
    }

    /// The place a colour shares with another: the `other` road class wears
    /// the minor road's tones.
    private var normalized: ProtomapsBasemapColor {
        switch self {
        case .road(.other): return .road(.minor)
        case .roadTunnel(.other): return .roadTunnel(.minor)
        case .roadCasing(.other): return .roadCasing(.minor)
        default: return self
        }
    }

    /// The palette of a theme, every place of `all` in its colour.
    static func palette(theme: ProtomapsBasemapTheme) -> ImmersiveMapPalette {
        var colors = all.map { $0.paletteColor(theme: theme) }
        // The signs of the rules, then the fallback's, in the order `id`
        // counts them.
        for slot in 0 ... theme.routeShields.rules.count {
            colors += ShieldPart.allCases.map { Self.shield(slot: slot, $0).paletteColor(theme: theme) }
        }
        return ImmersiveMapPalette(colors)
    }

    /// The colour of the place in a theme.
    func paletteColor(theme: ProtomapsBasemapTheme) -> ImmersiveMapPaletteColor {
        let layers = theme.layers
        let globe = theme.globeLayers
        /// A pick from the palette: the plane's from `layers`, the globe's
        /// from `globeLayers` where the theme has one.
        func pick(_ tone: (ProtomapsBasemapTheme.LayerStyles) -> SIMD4<Float>) -> ImmersiveMapPaletteColor {
            ImmersiveMapPaletteColor(tone(layers), globeColor: globe.map { Self.rgb(tone($0)) })
        }
        switch self {
        case .land: return pick(\.land)
        case .water: return pick(\.water)
        case .waterTunnel: return pick { Self.tunnelTone($0.water) }
        case .ferry: return ImmersiveMapPaletteColor(layers.water)
        case .sand: return pick(\.sand)
        case .ice: return pick(\.ice)
        case .residential: return pick(\.residential)
        case .industrial: return pick(\.industrial)
        case .wood: return pick(\.wood)
        case .grass: return pick(\.grass)
        case .farmland: return pick(\.farmland)
        case .wetland: return pick(\.wetland)
        case .aeroway: return pick(\.aeroway)
        case .aerowayLine: return ImmersiveMapPaletteColor(layers.aeroway)
        case .protectedArea: return pick { Self.blend($0.land, toward: $0.grass, amount: 0.25) }
        case .vegetation(let vegetation, let step):
            let amount = Self.vegetationBlendAmounts[min(max(step, 0), Self.vegetationBlendAmounts.count - 1)]
            switch vegetation {
            case .grassland: return pick { Self.blend($0.land, toward: $0.grass, amount: amount) }
            case .farmland: return pick { Self.blend($0.farmland, toward: $0.grass, amount: amount) }
            case .forest: return pick { Self.blend($0.wood, toward: $0.grass, amount: amount * 0.75) }
            }
        case .biome(let biome):
            return pick { biome.color(in: $0.biomes) }
        case .overviewNetwork(let major):
            var color = pick { major ? $0.overviewRoads.major : $0.overviewRoads.minor }
            color.globeAlpha = theme.roadMetrics.globeOpacity
            return color
        case .boundary(let boundary):
            let softening = boundary.softening
            return pick { Self.softenedBoundaryColor($0.boundary, towardWhite: softening.towardWhite, alpha: softening.alpha) }
        case .building:
            return ImmersiveMapPaletteColor(theme.features.buildingFillColor)
        case .overviewRoad(let roadClass, let tunnel):
            let asphalt = Self.overviewRoadColor(roadClass, roads: layers.roads)
            // The highway tones of the globe's palette, where the theme
            // has one, as the overview's own network wears them.
            let network = (globe ?? layers).overviewRoads
            let globeTone = roadClass == .motorway || roadClass == .trunk ? network.major : network.minor
            return ImmersiveMapPaletteColor(tunnel ? Self.tunnelTone(asphalt) : asphalt,
                                            globeColor: Self.rgb(globeTone),
                                            globeAlpha: theme.roadMetrics.globeOpacity,
                                            globeLookUntilZoom: ProtomapsBasemapDefaultMapStyle.roadLookSwitchZoom)
        case .road(let roadClass):
            return ImmersiveMapPaletteColor(Self.streetRoadColor(roadClass, roads: layers.roads))
        case .roadTunnel(let roadClass):
            return ImmersiveMapPaletteColor(Self.tunnelTone(Self.streetRoadColor(roadClass, roads: layers.roads)))
        case .roadCasing(let roadClass):
            return ImmersiveMapPaletteColor(Self.roadCasingColor(from: Self.streetRoadColor(roadClass, roads: layers.roads)))
        case .roadMarking:
            return ImmersiveMapPaletteColor(layers.roads.marking)
        case .rail:
            return ImmersiveMapPaletteColor(layers.roads.rail)
        case .railTunnel:
            return ImmersiveMapPaletteColor(Self.tunnelTone(layers.roads.rail))
        case .label(let slot, let part):
            func tone(_ labels: ProtomapsBasemapTheme.LabelStyles) -> SIMD3<Float> {
                let appearance = labels[keyPath: slot.keyPath]
                return part == .fill ? appearance.fillColor : appearance.strokeColor
            }
            return ImmersiveMapPaletteColor(SIMD4<Float>(tone(theme.labels), 1),
                                            globeColor: theme.globeLabels.map(tone))
        case .address:
            return ImmersiveMapPaletteColor(SIMD4<Float>(theme.labels.addressFillColor, 1))
        case .poiPlate(let plate):
            return ImmersiveMapPaletteColor(SIMD4<Float>(plate.color(in: theme.labels.poiCategories), 1))
        case .shield(let slot, let part):
            let shields = theme.routeShields
            let look = slot < shields.rules.count ? shields.rules[slot].appearance : shields.fallback
            // A rule that signs nothing keeps its four places, in white.
            guard let look else {
                return ImmersiveMapPaletteColor(SIMD4<Float>(1, 1, 1, 1))
            }
            let tone: SIMD3<Float>
            switch part {
            case .fill: tone = look.fillColor
            case .text: tone = look.textColor
            case .border: tone = look.borderColor
            case .header: tone = look.headerColor ?? look.fillColor
            }
            return ImmersiveMapPaletteColor(SIMD4<Float>(tone, 1))
        }
    }

    // MARK: - The tones the palette derives

    static func rgb(_ color: SIMD4<Float>) -> SIMD3<Float> {
        SIMD3<Float>(color.x, color.y, color.z)
    }

    static func blend(_ base: SIMD4<Float>, toward target: SIMD4<Float>, amount: Float) -> SIMD4<Float> {
        base + (target - base) * amount
    }

    /// `color` with the tunnel opacity in place of its own alpha.
    static func tunnelTone(_ color: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4<Float>(color.x, color.y, color.z, ProtomapsBasemapDefaultMapStyle.tunnelFillOpacity)
    }

    /// The border tone softened toward white by `amount`, at `alpha` of
    /// its own alpha.
    static func softenedBoundaryColor(_ color: SIMD4<Float>, towardWhite amount: Float, alpha: Float) -> SIMD4<Float> {
        let softened = color + (SIMD4<Float>(1, 1, 1, color.w) - color) * amount
        return SIMD4<Float>(softened.x, softened.y, softened.z, color.w * alpha)
    }

    /// Road border = the fill colour darkened and made fully opaque, a border
    /// of the same hue but darker, never see-through, drawn under the lighter
    /// fill. The step is small and uniform across the channels, so an
    /// asphalt-grey fill keeps its neutral hue in the edge (a channel-biased
    /// step would tint the casing against the fill) and the edge defines the
    /// street without drawing a dark net over the city.
    static func roadCasingColor(from fill: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4<Float>(max(fill.x - 0.13, 0.0),
                     max(fill.y - 0.13, 0.0),
                     max(fill.z - 0.13, 0.0),
                     1.0)
    }

    /// The asphalt of a road class on the street map.
    static func streetRoadColor(_ roadClass: ProtomapsBasemapTheme.RoadClass,
                                roads: ProtomapsBasemapTheme.RoadLayerStyles) -> SIMD4<Float> {
        switch roadClass {
        case .motorway: return roads.motorway
        case .trunk: return roads.trunk
        case .primary: return roads.primary
        case .secondary: return roads.secondary
        case .tertiary: return roads.tertiary
        case .minor, .other: return roads.minor
        case .service: return roads.service
        case .path: return roads.path
        }
    }

    /// The class grey a road of the overview era draws in: the same asphalt
    /// as the street era, so no colour blends or steps on the way down.
    static func overviewRoadColor(_ roadClass: ProtomapsBasemapTheme.RoadClass,
                                  roads: ProtomapsBasemapTheme.RoadLayerStyles) -> SIMD4<Float> {
        switch roadClass {
        case .motorway: return roads.motorway
        case .trunk: return roads.trunk
        case .primary: return roads.primary
        case .secondary: return roads.secondary
        default: return roads.tertiary
        }
    }
}

extension ProtomapsBasemapDefaultMapStyle {
    /// The theme's palette (`ProtomapsBasemapColor`): every colour the
    /// fills, the lines and the buildings draw in.
    public var palette: ImmersiveMapPalette {
        ProtomapsBasemapColor.palette(theme: theme)
    }

    /// The place of a colour of the palette, what a rule names.
    func color(_ color: ProtomapsBasemapColor) -> ImmersiveMapColorID {
        color.id
    }
}
