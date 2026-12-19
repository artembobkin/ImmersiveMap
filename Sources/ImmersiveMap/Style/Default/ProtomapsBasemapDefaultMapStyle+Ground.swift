// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Mvt
import simd

/// The ground: the land cover of the overview zooms, the land use of the
/// street zooms, the rivers and the administrative boundaries drawn on it.
///
/// Polygon draw order is by ascending key. The built-up tints
/// (industrial 8, residential 9) are lowered while all greenery goes
/// above them (11-18), otherwise a park lying inside a residential polygon
/// would be covered and look like bare ground. Greenery stays below water
/// (key 30) and roads. Each colour gets its own key (the first-wins
/// `styles[key]` would otherwise collapse every fill of a tile into the
/// first polygon's colour, producing seams at tile borders).
///
/// At the overview zooms (through `BiomeStyles.maximumTileZoom`) the
/// engine's overview lays its biomes into the tiles (`OverviewTileSource`)
/// and the biomes paint the land in place of the land cover and the land
/// use, which take the keys the hidden fills leave free, 3 to 7, 9, 11 to
/// 16, 18 and 19, one per biome as above: a tile carries either the biomes
/// or the land cover, never both, and the rules read the one zoom
/// (`overviewPaintsLand`). Over the biomes, from
/// `BiomeStyles.coverMinimumTileZoom`, the tiles' own land cover draws its
/// forests, fields, bare ground, ice and cities in the block 20 to 24 and
/// the land use its woods, fields, bare ground, wetlands and ice in the
/// block 25 to 29, both under the water: what the biomes say of the
/// climate, the cover says of the ground, and the holes between the
/// raster-derived blobs show the biome instead of bare land. The two
/// blocks part at the end of the overview: the biomes and the land cover
/// fade out over camera zoom 7 to 8, the land use, the same OSM polygons
/// the z8 tiles carry, stays.
extension ProtomapsBasemapDefaultMapStyle {
    /// The water fill's key: over every painted ground, under the
    /// waterway lines, the ferries and the bridge decks.
    static let waterKey: UInt8 = 30

    /// The land's key: the full-tile background and the basemap's `earth`
    /// polygon, one colour and no fade, so they share it.
    static let landKey: UInt8 = 1

    /// The built-up tints of the land use, each its own key: a key is one
    /// colour of a tile's style table, and the first feature under a key
    /// gives it its colour, so the industrial ground under the residential
    /// key took the residential tone in some tiles and kept its own in
    /// others. Under the greenery, so a park inside a district shows, over
    /// the protected areas (7) and the land cover (2 to 6), and apart from
    /// the land cover's cities (10), which fade out with it.
    static let industrialKey: UInt8 = 8
    static let residentialKey: UInt8 = 9

    /// Whether the tile's land cover and land use give way to the
    /// overview's biomes: the tile zooms through
    /// `BiomeStyles.maximumTileZoom`, where the overview lays its biomes
    /// into the tiles (`OverviewTileSource`). The overview is laid in by a
    /// setting (`TileSettings.OverviewSettings`), and a map that has it off
    /// shows the land cover at these zooms the way it did before: the
    /// style cannot see the setting, so the land cover rules take the same
    /// turn whether the biomes arrived or not, and with the overview off
    /// the land under the hidden cover is the earth polygon's land tone.
    func overviewPaintsLand(tileZoom: Int) -> Bool {
        tileZoom <= theme.layers.biomes.maximumTileZoom
    }

    /// Whether the overview's road network stands in for the tiles' own
    /// roads at a tile zoom (`OverviewRoadStyles.maximumTileZoom`): through
    /// it the Natural Earth network draws and the basemap's roads, the
    /// motorways alone at those zooms, are hidden.
    func overviewRoadNetworkDraws(tileZoom: Int) -> Bool {
        overviewPaintsLand(tileZoom: tileZoom) && tileZoom <= theme.layers.overviewRoads.maximumTileZoom
    }

    /// The overview's `road` layer: the Natural Earth network, one stroke
    /// per road in points, the main roads by rank in the theme's highway
    /// yellow and the rest thinner and paler, round-joined like the
    /// basemap's overview strokes. A ground line among the ground lines,
    /// the main roads over the minor ones, both under the borders.
    func overviewRoadNetworkStyle(rank: Int?, tileZoom: Int) -> FeatureStyle {
        guard overviewRoadNetworkDraws(tileZoom: tileZoom) else {
            return hiddenStyle
        }
        let network = theme.layers.overviewRoads
        let isMajor = (rank ?? Int.max) <= network.majorMaximumRank
        let widthPoints = isMajor ? network.majorWidthPoints : network.minorWidthPoints
        let pass = LinePass(key: isMajor ? 45 : 44,
                            color: color(.overviewNetwork(major: isMajor)),
                            zoomFade: Self.roadZoomFade,
                            lineWidthPoints: widthPoints,
                            lineGeometry: LineGeometryStyle(
                                lineWidth: Double(widthPoints) * FeatureStyle.pointLockedRibbonUnitsPerPoint,
                                lineCapRound: true,
                                lineJoinRound: true))
        return .line(LineStyle(pass: pass, fillsAreas: false))
    }

    /// The overview's `biome`: one fill per biome, each in the atlas tone
    /// the theme gives it (`BiomeStyles`), on the tiles of the overview
    /// zooms and hidden past them, where the land is the earth polygon
    /// under the land use. The biomes tile the land without overlapping,
    /// so their order among themselves is nothing. A kind the style does
    /// not name draws in the temperate grassland tone rather than not at
    /// all. The biomes fade out with the land cover over camera zoom 6.7
    /// to 7.1 (`landcoverZoomFade`), with the globe's unroll and the roads'
    /// switch to their own look.
    func biomeStyle(kind: String?, tileZoom: Int) -> FeatureStyle {
        guard overviewPaintsLand(tileZoom: tileZoom) else {
            return hiddenStyle
        }
        let key: UInt8
        let biome: ProtomapsBasemapColor.Biome
        switch kind {
        case "tundra": (key, biome) = (3, .tundra)
        case "desert": (key, biome) = (4, .desert)
        case "montane_grassland": (key, biome) = (6, .montaneGrassland)
        case "tropical_grassland": (key, biome) = (7, .tropicalGrassland)
        case "mediterranean_scrub": (key, biome) = (9, .mediterraneanScrub)
        case "flooded_grassland": (key, biome) = (11, .floodedGrassland)
        case "mangrove": (key, biome) = (12, .mangrove)
        case "boreal_forest": (key, biome) = (13, .borealForest)
        case "temperate_conifer_forest": (key, biome) = (14, .temperateConiferForest)
        case "temperate_broadleaf_forest": (key, biome) = (15, .temperateBroadleafForest)
        case "tropical_conifer_forest": (key, biome) = (16, .tropicalConiferForest)
        case "tropical_dry_forest": (key, biome) = (18, .tropicalDryForest)
        case "tropical_moist_forest": (key, biome) = (19, .tropicalMoistForest)
        default: (key, biome) = (5, .temperateGrassland)
        }
        return polygon(key: key, color: .biome(biome), zoomFade: Self.landcoverZoomFade)
    }

    /// The overview's `lake`, the lakes of tile zoom 0, where the basemap
    /// ships none: the water fill, under the same key as the basemap's.
    func overviewLakeStyle(tileZoom: Int) -> FeatureStyle {
        guard overviewPaintsLand(tileZoom: tileZoom) else {
            return hiddenStyle
        }
        return polygon(key: Self.waterKey, color: .water)
    }

    /// The basemap's `landcover`: the continuous Daylight land cover it
    /// ships through z7, raster-derived blobs whose classes blend toward
    /// one shared tone over the globe and release to the unmixed palette
    /// by the country zooms. Each class wears the colour of what replaces
    /// it from z8 (a landcover forest the wood, farmland the farmland,
    /// barren the sand, a glacier the ice), so the swap changes the
    /// geometry source and never the colour. Grassland and scrub have no
    /// land use counterpart: from z8 open country is the bare `earth`
    /// polygon, so they release to the land tone. Painting them in the
    /// full grass green turned every z7 plain green and the step to z8
    /// into a jump from green to cream.
    ///
    /// The land cover draws on every tile that ships it, under the land
    /// use of the same tile, and a class the style does not name draws in
    /// the grassland tone rather than not at all. It fades out over camera
    /// zoom 6.7 to 7.1 (`landcoverZoomFade`), with the camera instead of
    /// popping off with the tile level.
    func landcoverStyle(kind: String?, tileZoom: Int) -> FeatureStyle {
        let fade = Self.landcoverZoomFade
        if overviewPaintsLand(tileZoom: tileZoom) {
            // The biomes paint the land. On the globe (under
            // `coverMinimumTileZoom`) the raster-derived classes give way
            // to them whole, but the ice, which the biomes do not paint,
            // stays over every biome, and the cities stay, the one thing a
            // region view exists to show. From the cover zoom the forests,
            // the fields and the bare ground draw over the biomes in the
            // cover tones, a step off the biomes', and their holes show
            // the biome. Grassland and scrub never draw: the biome is
            // their tone. (Painted in the fields' tone the grassland filled
            // the holes between the fields and took the biome's tone out of
            // the temperate zone, two tones where three read better, and
            // the woods got no finer for it.) One key per cover tone, the
            // land use of the same ground in its own block over this one
            // (`landuseStyle`): the land cover leaves with the biomes, the
            // land use does not, so they cannot share a fill.
            let biomes = theme.layers.biomes
            let coverDrawn = tileZoom >= biomes.coverMinimumTileZoom
            // The cover comes in with the camera over the first cover
            // zooms (`coverFadeIn`), and leaves with the biomes.
            let coverFade = coverFadeIn(tileZoom: tileZoom) ?? fade
            switch kind {
            case "forest" where coverDrawn:
                return polygon(key: 20, color: .biome(.forestCover), zoomFade: coverFade)
            case "farmland" where coverDrawn:
                return polygon(key: 21, color: .biome(.farmlandCover), zoomFade: coverFade)
            case "barren" where coverDrawn:
                return polygon(key: 22, color: .biome(.barrenCover), zoomFade: coverFade)
            case "glacier":
                return polygon(key: 23, color: .ice, zoomFade: fade)
            case "urban_area":
                return polygon(key: 24, color: .residential, zoomFade: fade)
            default:
                return hiddenStyle
            }
        }
        // The vegetation classes blend toward the shared green of the globe
        // by the tile's zoom, each step a colour of the palette
        // (`ProtomapsBasemapColor.vegetationStep`).
        let step = ProtomapsBasemapColor.vegetationStep(tileZoom: tileZoom)
        switch kind {
        case "barren":
            return polygon(key: 3, color: .sand, zoomFade: fade)
        case "grassland", "scrub", nil:
            return polygon(key: 4, color: .vegetation(.grassland, step: step), zoomFade: fade)
        case "farmland":
            return polygon(key: 5, color: .vegetation(.farmland, step: step), zoomFade: fade)
        case "forest":
            return polygon(key: 6, color: .vegetation(.forest, step: step), zoomFade: fade)
        case "glacier":
            // Under the other classes, which never overlap it: the land
            // cover's classes are one partition of the ground. Key 8 is the
            // land use's built ground.
            return polygon(key: 2, color: .ice, zoomFade: fade)
        case "urban_area":
            // Cities are the one thing a region view exists to show: the
            // residential tone, clearly apart from the greens, the same the
            // street map's residential land use wears from z8.
            return polygon(key: 10, color: .residential, zoomFade: fade)
        default:
            return landcoverStyle(kind: nil, tileZoom: tileZoom)
        }
    }

    /// The fade the cover over the biomes comes in with on a tile of the
    /// first cover zooms (`BiomeStyles.coverFadeInZooms`): from the cover
    /// zoom, in full `coverFadeInZooms` camera zooms later, on every tile
    /// whose zoom the camera is within that span at. Nil on a deeper tile,
    /// or with no span: the cover shows whole there.
    func coverFadeIn(tileZoom: Int) -> ImmersiveMapZoomFade? {
        let biomes = theme.layers.biomes
        let span = Double(biomes.coverFadeInZooms)
        let from = Double(biomes.coverMinimumTileZoom)
        guard span > 0, tileZoom >= biomes.coverMinimumTileZoom, Double(tileZoom) < from + span else {
            return nil
        }
        return .fadeIn(from: from, to: from + span)
    }

    /// The basemap's `landuse`: the OSM land use and the natural cover,
    /// one kind per feature, on every tile that ships it. It lies over the
    /// land cover of the coarse tiles that carry both. A kind the style
    /// does not name draws in the muted built tone rather than not at all.
    func landuseStyle(kind: String?, tileZoom: Int) -> FeatureStyle {
        let trees = theme.layers.trees
        let fade = ImmersiveMapZoomFade.none
        if overviewPaintsLand(tileZoom: tileZoom) {
            // The biomes paint the land, and the land use draws over them
            // what the land cover does, in the cover tones, in its own
            // block of keys over the land cover's: the woods, the fields,
            // the bare ground, the wetlands and the ice, from the cover
            // zoom, the ice alone before it. The parks, the reserves and
            // the built ground of the coarse tiles are hidden: they would
            // lie as blotches on the painting. The land use does not fade:
            // it is the same OSM polygons the z8 tiles carry, so while the
            // biomes and the raster-derived land cover fade out under it
            // over camera zoom 7 to 8, the woods and the fields stand
            // through to the street map and the z8 tiles take them over in
            // place, with no cover to appear from nowhere. It comes in with
            // the land cover over the first cover zooms (`coverFadeIn`).
            let biomes = theme.layers.biomes
            guard tileZoom >= biomes.coverMinimumTileZoom else {
                return kind == "glacier" ? polygon(key: 29, color: .ice) : hiddenStyle
            }
            let coverFade = coverFadeIn(tileZoom: tileZoom) ?? .none
            switch kind {
            case "forest", "wood":
                return polygon(key: 25, color: .biome(.forestCover), zoomFade: coverFade)
            case "farmland", "orchard", "allotments", "vineyard", "plant_nursery":
                return polygon(key: 26, color: .biome(.farmlandCover), zoomFade: coverFade)
            case "sand", "beach", "bare_rock", "quarry", "scree", "shingle":
                return polygon(key: 27, color: .biome(.barrenCover), zoomFade: coverFade)
            case "wetland":
                return polygon(key: 28, color: .wetland, zoomFade: coverFade)
            case "glacier":
                return polygon(key: 29, color: .ice)
            default:
                return hiddenStyle
            }
        }
        switch kind {
        case "residential", "neighbourhood", "farmyard":
            return polygon(key: Self.residentialKey, color: .residential, zoomFade: fade)
        case "protected_area":
            // A protected area blankets whole regions and city centres: a
            // faint green over the land, under the built-up tints and every
            // other fill, so it shows only where nothing else is.
            return polygon(key: 7, color: .protectedArea, zoomFade: fade)
        case "commercial", "industrial", "railway", "military",
             "hospital", "school", "university", "college":
            // Schools and hospitals are the muted built tone, not a green:
            // their grounds are courtyards and car parks, not parks.
            return polygon(key: Self.industrialKey, color: .industrial, zoomFade: fade)
        case "forest", "wood":
            return polygon(key: 11, color: .wood, zoomFade: fade, trees: trees.wood)
        case "park", "garden", "recreation_ground", "cemetery", "zoo",
             "national_park", "nature_reserve", "scrub", "heath",
             "village_green", "camp_site", "picnic_site":
            // One green for all urban greenery, so no two-tone seam where a
            // park meets the pitch inside it. The parks grow the scattered
            // trees of a park, the open grass of the next case none, and
            // keeps the park's trees off itself: a pitch in a park is a
            // pitch.
            return polygon(key: 12, color: .grass, zoomFade: fade, trees: trees.park)
        case "grass", "meadow", "golf_course", "pitch", "playground", "dog_park", "grassland":
            return polygon(key: 12, color: .grass, zoomFade: fade, excludesTrees: true)
        case "farmland", "orchard", "allotments", "vineyard", "plant_nursery":
            return polygon(key: 13, color: .farmland, zoomFade: fade)
        case "wetland":
            return polygon(key: 14, color: .wetland, zoomFade: fade)
        case "glacier":
            return polygon(key: 17, color: .ice, zoomFade: fade)
        case "sand", "beach", "bare_rock", "quarry", "scree", "shingle":
            return polygon(key: 18, color: .sand, zoomFade: fade)
        case "aerodrome", "airfield", "runway", "taxiway", "apron", "helipad":
            return polygon(key: 19, color: .aeroway, zoomFade: fade)
        case "pedestrian", "pier":
            // The basemap ships a bridge's deck (`man_made=bridge`) as a
            // `pedestrian` area, the same kind as a paved square. The deck
            // lies over the river, so it draws above the water, its
            // waterway lines and the ferry routes, in the land tone, under
            // the roads it carries. A square on land in the land tone reads
            // as the ground it is.
            return .fill(FillStyle(key: Self.bridgeDeckKey,
                                   color: color(.land),
                                   drawsAmongGroundLines: true))
        default:
            // Everything else the basemap ships (retail, construction, a
            // platform, a kindergarten, a stadium, a marina, `other`) is
            // built or managed ground: the muted built tone marks where it
            // is without a colour of its own.
            return polygon(key: Self.industrialKey, color: .industrial, zoomFade: fade)
        }
    }

    /// The deck's place among the ground lines: above the waterway lines
    /// (31 and 32) and the ferry routes (33), below the aeroway lines and
    /// the borders.
    static let bridgeDeckKey: UInt8 = 34

    /// A river, a canal or a stream: the lines of the `water` layer. The
    /// basemap spells the waterway kind on `kind` for a line and on
    /// `kind_detail` for a body, so both are read.
    ///
    /// A culverted waterway (a negative `layer`, or a `tunnel` tag) still
    /// draws, at the tunnel opacity of a road, so the network stays joined
    /// and reads as underground.
    func waterwayStyle(kind: String?, kindDetail: String?, props: [String: MvtValue]) -> FeatureStyle {
        let tunnelTag = props["tunnel"]?.stringValue?.lowercased()
        let isCulvert = (parseIntValue(props["layer"]) ?? 0) < 0
            || (tunnelTag.map { $0.isEmpty == false && $0 != "no" } ?? false)
        // The basemap ships major rivers from z9; without a floor their
        // 2.5-unit width is sub-pixel over a region view and the
        // antialiasing correctly dims them to near-invisibility, so a point
        // floor keeps them readable threads from the first tile they appear
        // in. World growth takes over at street zoom as with roads.
        let width: Double
        let minimumWidthPoints: Float
        switch kindDetail ?? kind {
        case "river", "canal":
            width = 2.5
            minimumWidthPoints = 0.7
        case "stream":
            width = 1.4
            minimumWidthPoints = 0.5
        default:
            width = 1.0
            minimumWidthPoints = 0.5
        }
        let key: UInt8 = isCulvert ? 31 : 32
        // The name runs along the water in the water names' own ink. A
        // river led under the ground is called nothing: the streets over
        // it are what the eye sees there.
        let label = isCulvert ? nil : labelTextStyle(key: Int(key), appearance: theme.labels.water, colors: .slot(.water))
        return line(key: key,
                    color: isCulvert ? .waterTunnel : .water,
                    width: width,
                    minimumWidthPoints: minimumWidthPoints,
                    label: label)
    }

    /// The `boundaries` layer: every level the tile ships. A national
    /// border is the one solid line, the convention of the atlas: the
    /// regions and the finer levels (a county, a municipality, a map unit)
    /// draw dashed, thinner and lighter, and a line the basemap marks as
    /// no recognised border (a disputed claim, an unrecognised country,
    /// the limit of a sea overlay) takes the short dash of a disputed
    /// border.
    func boundaryStyle(kind: String?, props: [String: MvtValue], tileZoom: Int) -> FeatureStyle {
        enum Level { case country, region, local }
        let level: Level
        var disputed = parseBoolValue(props["disputed"])
        switch kind {
        case "country":
            level = .country
        case "unrecognized_country", "disputed":
            level = .country
            disputed = true
        case "region", "map_unit":
            level = .region
        case "overlay_limit":
            level = .local
            disputed = true
        default:
            level = .local
        }
        // Borders draw through the point-locked line factory (see
        // FeatureStyle.pointLockedLine, which documents the principle they
        // originated): width and dash pattern in layout points, opaque, butt
        // ends, ribbon provisioned to host the width. One key per colour.
        let key: UInt8
        let widthPoints: Float
        // The tone of each level is the palette's, the border's softened
        // toward white and made translucent by its own amounts, over the
        // globe and a country apart (`ProtomapsBasemapColor.Boundary`).
        let tone: ProtomapsBasemapColor.Boundary
        switch level {
        case .country:
            key = 103
            widthPoints = 1.0
            tone = tileZoom <= 6 ? .countryOverview : .country
        case .region:
            key = 100
            widthPoints = 1.1
            tone = tileZoom <= 6 ? .regionOverview : .region
        case .local:
            key = 98
            widthPoints = 0.7
            tone = .local
        }
        // Borders are drawn as lines only: the point-locked mode fills no
        // areas, so a boundary that arrives as a polygon is never a blob.
        // The dash is part of the baked style, so a disputed line takes
        // the key under its level's. A recognised national border is
        // solid, the regions and below dash.
        let dashLengthPoints: Float
        let dashGapPoints: Float
        if disputed {
            (dashLengthPoints, dashGapPoints) = (3.0, 3.0)
        } else if level == .country {
            (dashLengthPoints, dashGapPoints) = (0, 0)
        } else {
            (dashLengthPoints, dashGapPoints) = (7.0, 3.5)
        }
        return FeatureStyle.pointLockedLine(
            key: disputed ? key - 1 : key,
            color: color(.boundary(tone)),
            widthPoints: widthPoints,
            dashLengthPoints: dashLengthPoints,
            dashGapPoints: dashGapPoints
        )
    }
}
