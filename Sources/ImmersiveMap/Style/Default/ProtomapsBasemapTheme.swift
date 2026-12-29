// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The look of the built-in style (the Protomaps basemap) as plain values:
/// the colour of every layer and road class, the building fill, the label
/// appearances and which labels show, and the route signs. The values are
/// a style file's (`mapStyle.theme`), the engine holds none of its own. An
/// app recolours the map by changing a field of the file's theme and never
/// touches the layer logic:
///
/// ```swift
/// ImmersiveMapView()
///     .mapTheme { theme in
///         theme.layers.water = [0.2, 0.4, 0.8, 1]
///         theme.layers.roads.motorway = [0.95, 0.6, 0.2, 1]
///     }
/// ```
///
/// Colours are RGBA in 0...1, each a curve of the camera zoom
/// (`ImmersiveMapRGBACurve`): one colour at every zoom, or stops it runs
/// between. They follow the zoom alone and know nothing of the globe, so a
/// theme that should look another way on the globe's zooms gives its
/// colours stops there:
///
/// ```swift
/// theme.layers.water = [6.7: [0.6, 0.78, 0.95, 1], 6.9: [0.07, 0.13, 0.2, 1]]
/// theme.labels.city.fillColor = .init([0: [0, 0, 0], 5: [1, 1, 1], 7: [0.5, 0, 0.5]],
///                                     interpolation: .step)
/// ```
///
/// Every colour is the style's palette (`ImmersiveMapPalette`), which the
/// frame reads: the fills, the lines and the buildings (`layers`,
/// `FeatureStyles.buildingFillColor`), the labels (`labels`) and the route
/// signs (`routeShields`). A change of them recolours an open map at once, with
/// no tile prepared again, unless it makes a colour opaque or translucent.
/// The hillshade, the terrain's occlusion, the trees' colours and the
/// labels' opacity are read by the frame as well. Every other value feeds
/// the cache fingerprint, so a change rebakes the prepared tiles by itself.
public struct ProtomapsBasemapTheme: Equatable, Sendable {
    public struct LabelAppearance: Equatable, Sendable {
        public var fillColor: ImmersiveMapRGBCurve
        public var strokeColor: ImmersiveMapRGBCurve
        /// Halo width as a fraction of the em, so it tracks the text size.
        public var haloEm: Float
        /// Em size in layout points, not device pixels: the engine multiplies by
        /// the display's pixels-per-point at render time, so a value here reads
        /// at the same physical size on a 2x desktop display and a 3x phone.
        public var sizePoints: Float
        public var weight: LabelFontWeight
        /// Whether the label is set in capitals.
        public var uppercased: Bool
        /// How far the letters are grown past the font's outline, in layout
        /// points (`LabelTextStyle.emboldenPoints`).
        public var emboldenPoints: Float
        /// Extra room after every letter, in ems
        /// (`LabelTextStyle.letterSpacingEm`): the tracking of a name spaced
        /// out over the land it names.
        public var letterSpacingEm: Float
        /// The opacity of the label, fill and halo alike
        /// (`LabelTextStyle.opacity`): 1 solid, less lets the map show
        /// through a name laid over it.
        public var opacity: Float
        /// How softly the halo ends (`LabelTextStyle.haloSoftness`): the
        /// share of its width over which it fades out into the map, 0 a
        /// halo solid to its edge.
        public var haloSoftness: Float

        public init(fillColor: ImmersiveMapRGBCurve,
                    strokeColor: ImmersiveMapRGBCurve,
                    haloEm: Float,
                    sizePoints: Float,
                    weight: LabelFontWeight,
                    uppercased: Bool,
                    emboldenPoints: Float,
                    letterSpacingEm: Float,
                    opacity: Float,
                    haloSoftness: Float) {
            self.fillColor = fillColor
            self.strokeColor = strokeColor
            self.haloEm = haloEm
            self.sizePoints = sizePoints
            self.weight = weight
            self.uppercased = uppercased
            self.emboldenPoints = emboldenPoints
            self.letterSpacingEm = letterSpacingEm
            self.opacity = opacity
            self.haloSoftness = haloSoftness
        }
    }

    public struct LabelStyles: Equatable, Sendable {
        public var city: LabelAppearance
        public var town: LabelAppearance
        /// The districts of a city: its neighbourhoods and the larger
        /// quarters they make up, and the places smaller than a town (a
        /// village, a hamlet, a named square).
        public var district: LabelAppearance
        /// A country's name: the name of a land, not of a point, so in
        /// the engine's style files it is set apart from the places in it, in spaced
        /// capitals above every city's size.
        public var country: LabelAppearance
        /// A region's name (a state, a province, a land): under the
        /// country's, in the same manner, above a city's.
        public var region: LabelAppearance
        public var poi: LabelAppearance
        public var water: LabelAppearance
        public var road: LabelAppearance
        /// The plates of the POI icons, one colour per category of place
        /// (`PoiCategoryColors`). A POI of no category wears `poi`'s fill.
        public var poiCategories: PoiCategoryColors
        /// The fill of a house number: `poi`'s appearance otherwise, two
        /// points smaller and thin, in this grey, so a number reads as a
        /// detail of the street and not as a place.
        public var addressFillColor: ImmersiveMapRGBCurve

        public init(city: LabelAppearance,
                    town: LabelAppearance,
                    district: LabelAppearance,
                    country: LabelAppearance,
                    region: LabelAppearance,
                    poi: LabelAppearance,
                    water: LabelAppearance,
                    road: LabelAppearance,
                    poiCategories: PoiCategoryColors,
                    addressFillColor: ImmersiveMapRGBCurve) {
            self.city = city
            self.town = town
            self.district = district
            self.country = country
            self.region = region
            self.poi = poi
            self.water = water
            self.road = road
            self.poiCategories = poiCategories
            self.addressFillColor = addressFillColor
        }
    }

    /// The colours of the POI icons' plates, one per category of place,
    /// RGB in `0...1`: the icon stands white on the plate, and the POI's
    /// name is set in the same colour. The categories are the built-in
    /// style's reading of the basemap's POI kinds
    /// (`ProtomapsBasemapDefaultMapStyle.poiCategoryColor`).
    public struct PoiCategoryColors: Equatable, Sendable {
        /// Restaurants and fast food.
        public var food: ImmersiveMapRGBCurve
        /// Cafés and bakeries.
        public var coffee: ImmersiveMapRGBCurve
        /// Bars, pubs and clubs.
        public var bar: ImmersiveMapRGBCurve
        /// Shops and markets.
        public var shop: ImmersiveMapRGBCurve
        /// Hotels and hostels.
        public var hotel: ImmersiveMapRGBCurve
        /// Hospitals, pharmacies and clinics.
        public var health: ImmersiveMapRGBCurve
        /// Schools, universities and libraries.
        public var education: ImmersiveMapRGBCurve
        /// Museums, theatres and attractions.
        public var culture: ImmersiveMapRGBCurve
        /// Parks, gardens and sports grounds.
        public var leisure: ImmersiveMapRGBCurve
        /// Stations, stops, fuel and parking.
        public var transport: ImmersiveMapRGBCurve
        /// Offices and public services.
        public var civic: ImmersiveMapRGBCurve
        /// Places of worship.
        public var worship: ImmersiveMapRGBCurve

        public init(food: ImmersiveMapRGBCurve,
                    coffee: ImmersiveMapRGBCurve,
                    bar: ImmersiveMapRGBCurve,
                    shop: ImmersiveMapRGBCurve,
                    hotel: ImmersiveMapRGBCurve,
                    health: ImmersiveMapRGBCurve,
                    education: ImmersiveMapRGBCurve,
                    culture: ImmersiveMapRGBCurve,
                    leisure: ImmersiveMapRGBCurve,
                    transport: ImmersiveMapRGBCurve,
                    civic: ImmersiveMapRGBCurve,
                    worship: ImmersiveMapRGBCurve) {
            self.food = food
            self.coffee = coffee
            self.bar = bar
            self.shop = shop
            self.hotel = hotel
            self.health = health
            self.education = education
            self.culture = culture
            self.leisure = leisure
            self.transport = transport
            self.civic = civic
            self.worship = worship
        }

        /// Every plate, in the order declared.
        public var colors: [ImmersiveMapRGBCurve] {
            [food, coffee, bar, shop, hotel, health, education, culture, leisure, transport, civic, worship]
        }

        /// The plates with `change` applied to each, the way a theme
        /// sinks them into a night.
        public func map(_ change: (ImmersiveMapRGBCurve) -> ImmersiveMapRGBCurve) -> PoiCategoryColors {
            PoiCategoryColors(food: change(food), coffee: change(coffee), bar: change(bar), shop: change(shop),
                              hotel: change(hotel), health: change(health), education: change(education),
                              culture: change(culture), leisure: change(leisure), transport: change(transport),
                              civic: change(civic), worship: change(worship))
        }
    }

    /// Zoom thresholds that decide whether a label class is drawn at all (as
    /// opposed to `LabelStyles`, which only decides how a drawn label looks).
    ///
    /// The engine's style files have a density curve, not a filter: a city centre reads at
    /// every zoom instead of drowning in names. A POI shows from the zoom the
    /// basemap ranks it at (its `min_zoom`), so the landmarks, the parks and
    /// the metro lead at z13 and z14, and the restaurants, cafés and shops
    /// come in at z16 and z17. On top of that, the categories that help only
    /// someone standing in the street (post offices, cash machines, clinics,
    /// schools, stops and entrances, parking, named plots without a symbol)
    /// wait for the street zooms, and so do the house numbers and the
    /// longest names.
    public struct LabelVisibility: Equatable, Sendable {
        /// The zoom a POI category waits for, whatever the basemap ranks
        /// the POI at. The categories not named here follow the basemap
        /// alone.
        public struct PoiCategoryZooms: Equatable, Sendable {
            /// Universities, colleges and institutes: many, large and named
            /// at length, so they would crowd out the landmarks at z13.
            public var campus: Int
            /// Shops, other than malls, department stores and markets.
            public var shop: Int
            /// The street-level services: post and parcel offices, banks and
            /// cash machines, pharmacies, clinics and doctors, schools and
            /// kindergartens, offices of the state, embassies, police and
            /// fire stations, public toilets, fuel and charging.
            public var service: Int
            /// The pieces of transit: stops, platforms, metro entrances,
            /// taxi ranks, parking and bike docks. The stations themselves
            /// follow the basemap.
            public var transitDetail: Int

            public init(campus: Int,
                        shop: Int,
                        service: Int,
                        transitDetail: Int) {
                self.campus = campus
                self.shop = shop
                self.service = service
                self.transitDetail = transitDetail
            }
        }

        /// Whether a POI needs an icon to be labelled at all.
        ///
        /// A category the icon set does not recognize (an office, a company, a
        /// monument, a named building) has nothing to draw but its name, and
        /// those names are the bulk of a city centre's POIs: bare text over the
        /// buildings, in the type size of a landmark, saying nothing about what
        /// the place is. The engine's style files draw their names alone, without an
        /// icon, from `poiIconlessMinimumZoom` on. Set to `true` to leave them
        /// out altogether.
        public var poiRequiresIcon: Bool

        /// Minimum camera zoom from which icon-less POIs (offices, companies, and
        /// other categories outside the set of recognized icons) are drawn. POIs
        /// with an icon draw from the regular threshold, so overview zooms keep
        /// only icon POIs while the dense scatter of text-only labels kicks in
        /// deeper. Read only when `poiRequiresIcon` is `false`, since otherwise
        /// icon-less POIs are not drawn at any zoom.
        public var poiIconlessMinimumZoom: Int

        /// Minimum camera zoom from which any POI label (icon or icon-less) is
        /// drawn, applied on top of the rank-derived thresholds. The 0 of the engine's style files
        /// keeps the rank behavior; a value above the camera's maximum zoom
        /// hides POIs entirely (useful for clean cinematic footage).
        public var poiMinimumZoom: Int

        /// Whether a POI waits for the zoom the basemap ranks it at, its
        /// `min_zoom`. Off, every POI a tile ships competes from the tile's
        /// own zoom, and only the collisions thin them out.
        public var poiFollowsSourceMinimumZoom: Bool

        /// The zooms whole POI categories wait for.
        public var poiCategoryMinimumZoom: PoiCategoryZooms

        /// A POI whose name runs past `poiLongNameCharacterCount` characters
        /// waits for this zoom: a name that wraps to three lines is a block of
        /// text, not a label, until the map has room for it.
        public var poiLongNameMinimumZoom: Int
        public var poiLongNameCharacterCount: Int

        /// Minimum camera zoom of the house numbers.
        public var addressMinimumZoom: Int

        /// The camera zoom a country's name goes away at: shown below it,
        /// hidden from it on. The basemap ships the names of the countries
        /// into the street zooms, where a name that stands for the whole
        /// land reads as one more town among the towns. The engine's style files keep
        /// it to the views that hold a country, up to zoom 7.
        public var countryMaximumZoom: Int
        /// The camera zoom a region's name goes away at, as
        /// `countryMaximumZoom`: a state or a province is read a couple of
        /// zooms deeper than its country.
        public var regionMaximumZoom: Int

        /// Whether the local detail, the icon-less POIs (a memorial, an
        /// office, a ticket window) and the house numbers, shows only near
        /// the camera (`PointLabelStyle.isLocal`): in the three by three
        /// tiles around the look-at tile, and there within
        /// `BaseSettings.localDetailMaximumDistanceMeters` of the camera.
        /// They are what one reads standing next to them, and on a tilted
        /// map the street beyond would fill with small text saying nothing
        /// at that distance.
        /// Off, they show wherever their zoom lets them. Baked into the
        /// prepared tiles, so a change re-parses them.
        public var localDetailInLookAtTileOnly: Bool

        public init(poiIconlessMinimumZoom: Int,
                    poiMinimumZoom: Int,
                    poiRequiresIcon: Bool,
                    poiFollowsSourceMinimumZoom: Bool,
                    poiCategoryMinimumZoom: PoiCategoryZooms,
                    poiLongNameMinimumZoom: Int,
                    poiLongNameCharacterCount: Int,
                    addressMinimumZoom: Int,
                    countryMaximumZoom: Int,
                    regionMaximumZoom: Int,
                    localDetailInLookAtTileOnly: Bool) {
            self.poiIconlessMinimumZoom = poiIconlessMinimumZoom
            self.poiMinimumZoom = poiMinimumZoom
            self.poiRequiresIcon = poiRequiresIcon
            self.poiFollowsSourceMinimumZoom = poiFollowsSourceMinimumZoom
            self.poiCategoryMinimumZoom = poiCategoryMinimumZoom
            self.poiLongNameMinimumZoom = poiLongNameMinimumZoom
            self.poiLongNameCharacterCount = poiLongNameCharacterCount
            self.addressMinimumZoom = addressMinimumZoom
            self.countryMaximumZoom = countryMaximumZoom
            self.regionMaximumZoom = regionMaximumZoom
            self.localDetailInLookAtTileOnly = localDetailInLookAtTileOnly
        }
    }

    /// The road classes the style draws, the tiers it folds the Protomaps
    /// `roads` layer's `kind` and `kind_detail` into: a `highway` is a
    /// motorway, a `major_road` is a trunk, primary, secondary or tertiary
    /// by its detail, a `minor_road` is minor or service, a `path` is a
    /// path. `other` stands for every road the style draws without naming
    /// its class.
    public enum RoadClass: CaseIterable, Sendable {
        case motorway
        case trunk
        case primary
        case secondary
        case tertiary
        case minor
        case service
        case path
        case other
    }

    /// One colour per road class, plus the rail, the casing and the paint
    /// on the asphalt.
    public struct RoadLayerStyles: Equatable, Sendable {
        public var motorway: ImmersiveMapRGBACurve
        public var trunk: ImmersiveMapRGBACurve
        public var primary: ImmersiveMapRGBACurve
        public var secondary: ImmersiveMapRGBACurve
        public var tertiary: ImmersiveMapRGBACurve
        public var minor: ImmersiveMapRGBACurve
        public var service: ImmersiveMapRGBACurve
        public var path: ImmersiveMapRGBACurve
        public var rail: ImmersiveMapRGBACurve
        /// The paint on the asphalt: the arrows of a one-way street. Fully
        /// opaque, since two overlapping quads of a translucent colour
        /// composite twice and stamp a denser patch.
        public var marking: ImmersiveMapRGBACurve

        public init(motorway: ImmersiveMapRGBACurve,
                    trunk: ImmersiveMapRGBACurve,
                    primary: ImmersiveMapRGBACurve,
                    secondary: ImmersiveMapRGBACurve,
                    tertiary: ImmersiveMapRGBACurve,
                    minor: ImmersiveMapRGBACurve,
                    service: ImmersiveMapRGBACurve,
                    path: ImmersiveMapRGBACurve,
                    rail: ImmersiveMapRGBACurve,
                    marking: ImmersiveMapRGBACurve) {
            self.motorway = motorway
            self.trunk = trunk
            self.primary = primary
            self.secondary = secondary
            self.tertiary = tertiary
            self.minor = minor
            self.service = service
            self.path = path
            self.rail = rail
            self.marking = marking
        }
    }

    /// One value per road class (`RoadClass`), `other` standing for every
    /// road the style draws without naming its class.
    public struct RoadClassValues<Value: Equatable & Sendable>: Equatable, Sendable {
        public var motorway: Value
        public var trunk: Value
        public var primary: Value
        public var secondary: Value
        public var tertiary: Value
        public var minor: Value
        public var service: Value
        public var path: Value
        public var other: Value

        public init(motorway: Value,
                    trunk: Value,
                    primary: Value,
                    secondary: Value,
                    tertiary: Value,
                    minor: Value,
                    service: Value,
                    path: Value,
                    other: Value) {
            self.motorway = motorway
            self.trunk = trunk
            self.primary = primary
            self.secondary = secondary
            self.tertiary = tertiary
            self.minor = minor
            self.service = service
            self.path = path
            self.other = other
        }

        /// The value of a road class.
        public func value(for roadClass: RoadClass) -> Value {
            switch roadClass {
            case .motorway: return motorway
            case .trunk: return trunk
            case .primary: return primary
            case .secondary: return secondary
            case .tertiary: return tertiary
            case .minor: return minor
            case .service: return service
            case .path: return path
            case .other: return other
            }
        }

        var all: [Value] {
            [motorway, trunk, primary, secondary, tertiary, minor, service, path, other]
        }
    }

    /// How wide the roads of the street era draw and from where, as opposed
    /// to `RoadLayerStyles`, which is only their colours.
    public struct RoadMetrics: Equatable, Sendable {
        /// The width of a class as a symbol, in points: what it draws at on
        /// screen from `symbolZoom` up to `worldLockZoom`.
        public var symbolWidthPoints: RoadClassValues<Float>

        /// The width of a class over a country view, in points: what it
        /// draws at up to `overviewZoom`. Between `overviewZoom` and
        /// `symbolZoom` the width grows from this to `symbolWidthPoints` by
        /// the same ratio per zoom level, continuous in camera zoom, so a
        /// road never steps in width, neither with the camera nor when the
        /// engine swaps the tile level serving it.
        public var overviewWidthPoints: RoadClassValues<Float>

        /// The camera zoom up to which a road is its overview stroke.
        public var overviewZoom: Float

        /// The camera zoom from which a road is its full symbol.
        public var symbolZoom: Float

        /// The opacity of the overview stroke. It grows to one along with
        /// the width, by `symbolZoom`. One in the engine's style files: a road is opaque at
        /// every zoom, which is what lets the engine shade each of its
        /// pixels once, with no blending. Below one the stroke is a veil
        /// that lets the ground colours stay the picture over a country
        /// view, and the roads blend until `symbolZoom`.
        public var overviewOpacity: Float

        /// The camera zoom from which a road's width is fixed on the ground
        /// instead of on screen. Up to it a road is a symbol of
        /// `symbolWidthPoints`. Past it the road keeps the ground width the
        /// symbol had at this zoom, so it doubles on screen with every zoom
        /// level, like the blocks and the buildings around it, and never
        /// thins into a hairline at street level. The handover is continuous
        /// in camera zoom. Zero keeps every road a symbol at every zoom.
        public var worldLockZoom: Float

        /// Whether the automobile roads wear a casing: an outline a point
        /// wide on each side of a road's symbol that eases in at street
        /// zoom, and the kerb of a measured junction surface. Off in
        /// the engine's style files: the roads read as one sheet of asphalt against the
        /// ground, and an outline around every street turns the sheet back
        /// into separate ribbons.
        public var drawsCasing: Bool

        /// The tile zoom a class first draws at. The style draws what the
        /// tiles carry from this zoom on. The engine's style files have 0 for every class,
        /// so a road shows from the first tile the Protomaps basemap ships it
        /// in (motorways from z4, trunks from z6, primaries from z7,
        /// secondaries from z10, the minor network from z12).
        public var minimumTileZoom: RoadClassValues<Int>

        public init(symbolWidthPoints: RoadClassValues<Float>,
                    overviewWidthPoints: RoadClassValues<Float>,
                    overviewZoom: Float,
                    symbolZoom: Float,
                    overviewOpacity: Float,
                    worldLockZoom: Float,
                    drawsCasing: Bool,
                    minimumTileZoom: RoadClassValues<Int>) {
            self.symbolWidthPoints = symbolWidthPoints
            self.overviewWidthPoints = overviewWidthPoints
            self.overviewZoom = overviewZoom
            self.symbolZoom = symbolZoom
            self.overviewOpacity = overviewOpacity
            self.worldLockZoom = worldLockZoom
            self.drawsCasing = drawsCasing
            self.minimumTileZoom = minimumTileZoom
        }
    }

    /// The biomes of the globe's overview (`OverviewTileSource`): the
    /// colour of each of the fourteen biomes of RESOLVE Ecoregions 2017 the
    /// engine lays into the tiles of the overview zooms, the tones the
    /// tiles' own land cover draws over them in, and the zooms of both. A
    /// biome is a region of one climate and vegetation, so the palette is a
    /// physical atlas's: the forests in the greens, deepest in the tropics
    /// and bluest in the taiga, the grasslands and the savannas in the pale
    /// yellow-greens, the deserts alone in the sand, the tundra in a
    /// grey-green a step off the ice. Everything that grows is a green, so
    /// a cream on the map is dry ground and nothing else. The colours are
    /// the palette's, read by the frame. The zooms are baked into the
    /// prepared tiles, so a change of them re-parses them.
    public struct BiomeStyles: Equatable, Sendable {
        /// `tropical_moist_forest`: the Amazon, the Congo, Southeast Asia.
        public var tropicalMoistForest: ImmersiveMapRGBACurve
        /// `tropical_dry_forest`: the deciduous forests of India, Mexico, the Chaco.
        public var tropicalDryForest: ImmersiveMapRGBACurve
        /// `tropical_conifer_forest`: the pine forests of Mexico and the Caribbean.
        public var tropicalConiferForest: ImmersiveMapRGBACurve
        /// `temperate_broadleaf_forest`: Europe, the eastern United States, East Asia.
        public var temperateBroadleafForest: ImmersiveMapRGBACurve
        /// `temperate_conifer_forest`: the Rockies, the Cascades, the Alps, Siberia's south.
        public var temperateConiferForest: ImmersiveMapRGBACurve
        /// `boreal_forest`: the taiga of Canada, Scandinavia and Siberia.
        public var borealForest: ImmersiveMapRGBACurve
        /// `tropical_grassland`: the savannas of Africa, the Cerrado, northern Australia.
        public var tropicalGrassland: ImmersiveMapRGBACurve
        /// `temperate_grassland`: the prairies, the pampas, the steppes.
        public var temperateGrassland: ImmersiveMapRGBACurve
        /// `flooded_grassland`: the Pantanal, the Sudd, the Okavango.
        public var floodedGrassland: ImmersiveMapRGBACurve
        /// `montane_grassland`: the Tibetan plateau, the Andean puna, the Ethiopian highlands.
        public var montaneGrassland: ImmersiveMapRGBACurve
        /// `tundra`: the Arctic coasts, the Antarctic shore, the high north.
        public var tundra: ImmersiveMapRGBACurve
        /// `mediterranean_scrub`: the Mediterranean, California, the Cape, southwest Australia.
        public var mediterraneanScrub: ImmersiveMapRGBACurve
        /// `desert`: the Sahara, Arabia, Central Asia, the Australian outback.
        public var desert: ImmersiveMapRGBACurve
        /// `mangrove`: the tropical tidal forests.
        public var mangrove: ImmersiveMapRGBACurve
        /// The forests of the tiles' own land cover and land use drawn over
        /// the biomes, from `coverMinimumTileZoom`: a step darker than the
        /// forest biomes, so a wood reads on them.
        public var forestCover: ImmersiveMapRGBACurve
        /// The fields drawn over the biomes: the hue of the temperate
        /// forest biomes they mostly lie on, a shade lighter (the same hue
        /// and chroma, the lightness up by a twentieth), so a plain reads
        /// as open land on a wooded biome and the greens layer in one tone,
        /// the biome, the fields on it, the woods on both. Not a
        /// wheat, which stood in one row with the deserts and made France
        /// read as the Sahara, and not a yellower green, which cut the
        /// fields out of the map instead of laying them on it.
        public var farmlandCover: ImmersiveMapRGBACurve
        /// The bare ground (the basemap's `barren`, the sand and the rock
        /// of the land use) drawn over the biomes: the sand.
        public var barrenCover: ImmersiveMapRGBACurve
        /// The deepest tile zoom the biomes draw at, 7 in the engine's style files, the last
        /// zoom the basemap ships its land cover for. Through it the biomes
        /// paint the land in place of the tiles' own land cover and land
        /// use, which draw over them from `coverMinimumTileZoom`, and the
        /// biomes fade out with the land cover over camera zoom 7 to 8,
        /// where the street map's land tone and land use take over. The
        /// overview archive goes to tile zoom 7, so a deeper zoom draws no
        /// biomes. A lower zoom hands the land to the source's land cover
        /// earlier, and a negative zoom never draws the biomes.
        public var maximumTileZoom: Int
        /// The tile zoom from which the tiles' own forests, fields, bare
        /// ground, wetlands and ice draw over the biomes, in the cover tones
        /// above, 2 in the engine's style files. Under it the globe is the biomes alone, with
        /// the ice and the cities: a region of one climate in one tone. From
        /// it the cover gives the ground its structure, the fields against
        /// the woods, and the holes between the land cover's raster-derived
        /// blobs show the biome instead of bare land.
        public var coverMinimumTileZoom: Int
        /// How many camera zooms the cover takes to come in over the
        /// biomes from `coverMinimumTileZoom`, 1 in the engine's style files: the forests,
        /// the fields and the bare ground of the first cover tiles fade in
        /// with the camera over that span rather than appearing whole at
        /// the zoom, a fixed fade by the camera's zoom, not an animation.
        /// Zero shows them whole from the zoom. A span longer than one
        /// zoom fades the tiles of the next zooms too, while the camera is
        /// within it.
        public var coverFadeInZooms: Float

        public init(tropicalMoistForest: ImmersiveMapRGBACurve,
                    tropicalDryForest: ImmersiveMapRGBACurve,
                    tropicalConiferForest: ImmersiveMapRGBACurve,
                    temperateBroadleafForest: ImmersiveMapRGBACurve,
                    temperateConiferForest: ImmersiveMapRGBACurve,
                    borealForest: ImmersiveMapRGBACurve,
                    tropicalGrassland: ImmersiveMapRGBACurve,
                    temperateGrassland: ImmersiveMapRGBACurve,
                    floodedGrassland: ImmersiveMapRGBACurve,
                    montaneGrassland: ImmersiveMapRGBACurve,
                    tundra: ImmersiveMapRGBACurve,
                    mediterraneanScrub: ImmersiveMapRGBACurve,
                    desert: ImmersiveMapRGBACurve,
                    mangrove: ImmersiveMapRGBACurve,
                    forestCover: ImmersiveMapRGBACurve,
                    farmlandCover: ImmersiveMapRGBACurve,
                    barrenCover: ImmersiveMapRGBACurve,
                    maximumTileZoom: Int,
                    coverMinimumTileZoom: Int,
                    coverFadeInZooms: Float) {
            self.tropicalMoistForest = tropicalMoistForest
            self.tropicalDryForest = tropicalDryForest
            self.tropicalConiferForest = tropicalConiferForest
            self.temperateBroadleafForest = temperateBroadleafForest
            self.temperateConiferForest = temperateConiferForest
            self.borealForest = borealForest
            self.tropicalGrassland = tropicalGrassland
            self.temperateGrassland = temperateGrassland
            self.floodedGrassland = floodedGrassland
            self.montaneGrassland = montaneGrassland
            self.tundra = tundra
            self.mediterraneanScrub = mediterraneanScrub
            self.desert = desert
            self.mangrove = mangrove
            self.forestCover = forestCover
            self.farmlandCover = farmlandCover
            self.barrenCover = barrenCover
            self.maximumTileZoom = maximumTileZoom
            self.coverMinimumTileZoom = coverMinimumTileZoom
            self.coverFadeInZooms = coverFadeInZooms
        }

        /// The colours in a fixed order, for the fingerprint.
        var colors: [ImmersiveMapRGBACurve] {
            [tropicalMoistForest, tropicalDryForest, tropicalConiferForest, temperateBroadleafForest,
             temperateConiferForest, borealForest, tropicalGrassland, temperateGrassland,
             floodedGrassland, montaneGrassland, tundra, mediterraneanScrub, desert, mangrove,
             forestCover, farmlandCover, barrenCover]
        }
    }

    /// The road network of the globe's overview: the Natural Earth 1:10m
    /// roads the engine lays into the tiles of the overview zooms
    /// (`OverviewTileSource`, layer `road`) in place of the basemap's own
    /// roads, which at those zooms are the motorways alone, a few pieces
    /// in most of the world, since the trunks arrive at tile zoom 6. The
    /// network is one continuous line per road, ranked 3 (continental) to
    /// 7 (regional), and draws through `maximumTileZoom`, where the
    /// basemap's trunks take over. The roads of the map's own tiles are
    /// hidden through that zoom. The same tones are what the basemap's own
    /// overview strokes wear on the globe past the network's zoom, through
    /// the unroll into the plane, where the asphalt arrives. The colours
    /// are the palette's, read by the frame. The widths, the rank and the
    /// zoom are baked into the prepared tiles, so a change of them
    /// re-parses them.
    public struct OverviewRoadStyles: Equatable, Sendable {
        /// The main roads, rank up to `majorMaximumRank`: the yellow of an
        /// atlas's highways over the painted land.
        public var major: ImmersiveMapRGBACurve
        /// The rest of the network, thinner and paler.
        public var minor: ImmersiveMapRGBACurve
        public var majorWidthPoints: Float
        public var minorWidthPoints: Float
        /// The last rank that draws as a main road, 4 in the engine's style files: the
        /// continental routes and the first regional ones.
        public var majorMaximumRank: Int
        /// The last tile zoom the network draws at, 5 in the engine's style files, the zoom
        /// before the basemap ships its trunks. The archive carries the
        /// roads through tile zoom 5, so a higher value shows nothing more.
        public var maximumTileZoom: Int

        public init(major: ImmersiveMapRGBACurve,
                    minor: ImmersiveMapRGBACurve,
                    majorWidthPoints: Float,
                    minorWidthPoints: Float,
                    majorMaximumRank: Int,
                    maximumTileZoom: Int) {
            self.major = major
            self.minor = minor
            self.majorWidthPoints = majorWidthPoints
            self.minorWidthPoints = minorWidthPoints
            self.majorMaximumRank = majorMaximumRank
            self.maximumTileZoom = maximumTileZoom
        }
    }

    /// The trees the street zooms' greenery grows (`TreeFillStyle`): the
    /// engine's tree model stood over the fills, each kind at its own
    /// spacing and height, nil for a kind that grows none. When they draw
    /// is the settings' (`ImmersiveMapSettings.TreeSettings`). Baked into
    /// the prepared tiles, so a change re-parses them.
    public struct TreeStyles: Equatable, Sendable {
        /// The trees of a wood or a forest (`landuse` forest and wood): a
        /// close stand, the crowns touching.
        public var wood: TreeFillStyle?
        /// The trees of the parks, the gardens, the cemeteries and the
        /// reserves: scattered, with lawn between them.
        public var park: TreeFillStyle?
        /// The trees the data maps one by one, at their points (the
        /// basemap's `pois` of kind `tree`, OpenStreetMap's `natural=tree`):
        /// the street trees, the trees of a square. Nil plants none.
        public var mapped: TreePointStyle?
        /// The colours of the broadleaf tree (`ImmersiveMapTreePalette`), the
        /// tree of the temperate lands. Drawn at frame time, as the other
        /// trees' are: a change needs no re-parse.
        public var palette: ImmersiveMapTreePalette
        /// The colours of the palm, the tree of the deserts and, among
        /// broadleaf trees, of the tropics.
        public var palmPalette: ImmersiveMapTreePalette
        /// The colours of the conifer, the tree of the northern and the
        /// mountain forests.
        public var coniferPalette: ImmersiveMapTreePalette
        /// The colours of the umbrella pine, the tree of the Mediterranean
        /// lands.
        public var umbrellaPinePalette: ImmersiveMapTreePalette
        /// The colours of the acacia, the tree of the savannas.
        public var acaciaPalette: ImmersiveMapTreePalette

        public init(wood: TreeFillStyle?,
                    park: TreeFillStyle?,
                    mapped: TreePointStyle?,
                    palette: ImmersiveMapTreePalette,
                    palmPalette: ImmersiveMapTreePalette,
                    coniferPalette: ImmersiveMapTreePalette,
                    umbrellaPinePalette: ImmersiveMapTreePalette,
                    acaciaPalette: ImmersiveMapTreePalette) {
            self.wood = wood
            self.park = park
            self.mapped = mapped
            self.palette = palette
            self.palmPalette = palmPalette
            self.coniferPalette = coniferPalette
            self.umbrellaPinePalette = umbrellaPinePalette
            self.acaciaPalette = acaciaPalette
        }

        /// Every baked value in a fixed order, for the fingerprint: a
        /// kind that grows none contributes zeros. The palettes are not
        /// among them.
        var fingerprintComponents: [Float] {
            let fills = [wood, park].flatMap { style -> [Float] in
                guard let style else { return [0, 0, 0, 0] }
                return [style.spacingMetres, style.minimumHeightMetres, style.maximumHeightMetres,
                        style.roadClearanceMetres]
            }
            guard let mapped else { return fills + [0, 0, 0] }
            return fills + [mapped.minimumHeightMetres, mapped.maximumHeightMetres, mapped.crownClearanceMetres]
        }
    }

    public struct LayerStyles: Equatable, Sendable {
        public var land: ImmersiveMapRGBACurve
        public var water: ImmersiveMapRGBACurve
        public var wood: ImmersiveMapRGBACurve
        public var grass: ImmersiveMapRGBACurve
        public var farmland: ImmersiveMapRGBACurve
        public var ice: ImmersiveMapRGBACurve
        public var sand: ImmersiveMapRGBACurve
        public var wetland: ImmersiveMapRGBACurve
        public var residential: ImmersiveMapRGBACurve
        public var industrial: ImmersiveMapRGBACurve
        public var boundary: ImmersiveMapRGBACurve
        public var aeroway: ImmersiveMapRGBACurve
        public var roads: RoadLayerStyles
        /// The biomes of the globe's overview, over the land of the
        /// overview zooms in place of the land cover (`BiomeStyles`).
        public var biomes: BiomeStyles
        /// The road network of the globe's overview (`OverviewRoadStyles`).
        public var overviewRoads: OverviewRoadStyles
        /// The trees of the street zooms' woods and parks (`TreeStyles`).
        public var trees: TreeStyles

        public init(land: ImmersiveMapRGBACurve,
                    water: ImmersiveMapRGBACurve,
                    wood: ImmersiveMapRGBACurve,
                    grass: ImmersiveMapRGBACurve,
                    farmland: ImmersiveMapRGBACurve,
                    ice: ImmersiveMapRGBACurve,
                    sand: ImmersiveMapRGBACurve,
                    wetland: ImmersiveMapRGBACurve,
                    residential: ImmersiveMapRGBACurve,
                    industrial: ImmersiveMapRGBACurve,
                    boundary: ImmersiveMapRGBACurve,
                    aeroway: ImmersiveMapRGBACurve,
                    roads: RoadLayerStyles,
                    biomes: BiomeStyles,
                    overviewRoads: OverviewRoadStyles,
                    trees: TreeStyles) {
            self.land = land
            self.water = water
            self.wood = wood
            self.grass = grass
            self.farmland = farmland
            self.ice = ice
            self.sand = sand
            self.wetland = wetland
            self.residential = residential
            self.industrial = industrial
            self.boundary = boundary
            self.aeroway = aeroway
            self.roads = roads
            self.biomes = biomes
            self.overviewRoads = overviewRoads
            self.trees = trees
        }
    }

    public struct FeatureStyles: Equatable, Sendable {
        /// The buildings' colour, the palette's, read by the frame.
        public var buildingFillColor: ImmersiveMapRGBACurve
        /// Whether buildings rise out of their footprints on the flat map.
        /// Off, every footprint stays a flat fill in the building colour,
        /// the way buildings draw on the globe. Baked into the prepared
        /// tiles, so a change re-parses them, like any other theme change.
        public var buildingExtrusion: Bool
        /// Whether the POIs and the house numbers inside an extruded
        /// building belong to it: the POI naming the building itself (a
        /// hotel, a mall, the same OSM element as the building) stands on
        /// its roof, the way a skyscraper's name sits on its top, and the
        /// places inside it stay on the ground but are never hidden by the
        /// building they are in, only by the buildings in front of it. Off,
        /// every label stays on the ground and any building can hide it.
        /// Baked into the prepared tiles, so a change re-parses them.
        public var labelsStandOnRoofs: Bool
        /// The radius, in metres, an extruded building's edges are rounded
        /// by (`ExtrusionStyle.edgeRadius`): the corners of its footprint
        /// and the rim of its roof, so the blocks read soft rather than as
        /// sharp boxes. Zero keeps the boxes. Baked into the prepared
        /// tiles, so a change re-parses them.
        public var buildingEdgeRadius: Float
        /// The tile zooms an extruded building's edges are rounded at, and
        /// how much of the rounding a tile of each zoom is built with
        /// (`ExtrusionStyle.edgeDetailByTileZoom`). A building's tiles are
        /// of zooms 11 to 17, the finest under the eye and a zoom coarser
        /// for each doubling of the distance, so the rounding can be kept
        /// for the near buildings, where it is seen, and left out of the
        /// far ones, where it is most of their triangles. The detail of a
        /// zoom is 1, the rim of the roof alone (about 4 triangles to a
        /// footprint edge, where a sharp box has 2), or 2, the rim and a bevel
        /// down every corner (about 7). A greater number is 2: the style
        /// files' 3 was a step that is no more. A zoom left out keeps
        /// the sharp boxes, and so does a detail of 0. Baked into the
        /// prepared tiles, so a change re-parses them.
        public var buildingEdgeDetailByTileZoom: [Int: Int]
        /// Whether each plain extruded building takes one of eight tones by
        /// its own identity (`ExtrusionStyle.variesByBuilding`), which the
        /// frame's city lighting draws
        /// (`ImmersiveMapSettings.CityLightingSettings.buildingVariation`).
        /// Off, the tiles are as they are without it. Baked into the
        /// prepared tiles, so a change re-parses them.
        public var buildingTones: Bool

        public init(buildingFillColor: ImmersiveMapRGBACurve,
                    buildingExtrusion: Bool,
                    labelsStandOnRoofs: Bool,
                    buildingEdgeRadius: Float,
                    buildingEdgeDetailByTileZoom: [Int: Int],
                    buildingTones: Bool) {
            self.buildingTones = buildingTones
            self.buildingFillColor = buildingFillColor
            self.buildingExtrusion = buildingExtrusion
            self.labelsStandOnRoofs = labelsStandOnRoofs
            self.buildingEdgeRadius = buildingEdgeRadius
            self.buildingEdgeDetailByTileZoom = buildingEdgeDetailByTileZoom
        }
    }

    public var labels: LabelStyles
    public var labelVisibility: LabelVisibility
    public var layers: LayerStyles
    public var features: FeatureStyles
    public var roadMetrics: RoadMetrics
    public var routeShields: RouteShields
    /// How the slopes are shaded where the ground relief stands
    /// (`ImmersiveMapHillshade`).
    public var hillshade: ImmersiveMapHillshade
    /// How the ground is darkened where the terrain hides the sky, where
    /// the ground relief stands (`ImmersiveMapTerrainOcclusion`).
    public var terrainOcclusion: ImmersiveMapTerrainOcclusion
    /// How opaque the names and the POIs are by the zoom, a factor over
    /// each label's own opacity (`ImmersiveMapLabelOpacity`). Drawn at frame
    /// time, so a change re-parses nothing.
    public var labelOpacity: ImmersiveMapLabelOpacity

    /// The colours of a kind of tree (`TreeStyles`).
    public func treePalette(of kind: ImmersiveMapTreeKind) -> ImmersiveMapTreePalette {
        switch kind {
        case .broadleaf: return layers.trees.palette
        case .palm: return layers.trees.palmPalette
        case .conifer: return layers.trees.coniferPalette
        case .umbrellaPine: return layers.trees.umbrellaPinePalette
        case .acacia: return layers.trees.acaciaPalette
        }
    }

    public init(labels: LabelStyles,
                labelVisibility: LabelVisibility,
                layers: LayerStyles,
                features: FeatureStyles,
                roadMetrics: RoadMetrics,
                routeShields: RouteShields,
                hillshade: ImmersiveMapHillshade,
                terrainOcclusion: ImmersiveMapTerrainOcclusion,
                labelOpacity: ImmersiveMapLabelOpacity) {
        self.labels = labels
        self.labelVisibility = labelVisibility
        self.layers = layers
        self.features = features
        self.roadMetrics = roadMetrics
        self.routeShields = routeShields
        self.hillshade = hillshade
        self.terrainOcclusion = terrainOcclusion
        self.labelOpacity = labelOpacity
    }

    /// What no tile paints, from the same palette: the land where no tile
    /// has arrived, the water past the northern rim, the ice past the
    /// southern one.
    public var baseColors: ImmersiveMapBaseColors {
        ImmersiveMapBaseColors(map: layers.land, northCap: layers.water, southCap: layers.ice)
    }

    /// A copy with the changes the closure makes: the way to state a theme
    /// as the one of a style file plus a few differences.
    public func apply(_ change: (inout ProtomapsBasemapTheme) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        change(&copy)
        return copy
    }

    public func labels(_ update: (inout LabelStyles) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.labels)
        return copy
    }

    public func labelVisibility(_ update: (inout LabelVisibility) -> Void)
        -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.labelVisibility)
        return copy
    }

    public func layers(_ update: (inout LayerStyles) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.layers)
        return copy
    }

    public func features(_ update: (inout FeatureStyles) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.features)
        return copy
    }

    public func roadMetrics(_ update: (inout RoadMetrics) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.roadMetrics)
        return copy
    }

    public func routeShields(_ update: (inout RouteShields) -> Void) -> ProtomapsBasemapTheme {
        var copy = self
        update(&copy.routeShields)
        return copy
    }

    /// FNV-1a over everything of the theme the prepared tiles are made by,
    /// so a change of it changes their disk-cache identity. No colour is
    /// part of it: the colours of the fills, the lines, the buildings, the
    /// labels and the route signs are the palette's (`ProtomapsBasemapColor`),
    /// which the frame reads, so a recolour draws from the tiles already
    /// prepared.
    var cacheFingerprint: UInt32 {
        var hash: UInt64 = 1469598103934665603
        for value in fingerprintComponents {
            var bits = value == 0 ? Float(0).bitPattern : value.bitPattern
            withUnsafeBytes(of: &bits) { bytes in
                for byte in bytes {
                    hash ^= UInt64(byte)
                    hash &*= 1099511628211
                }
            }
        }
        let folded = UInt32(truncatingIfNeeded: hash) ^ UInt32(truncatingIfNeeded: hash >> 32)
        return folded == 0 ? 1 : folded
    }

    private var fingerprintComponents: [Float] {
        var out: [Float] = []
        func add(_ a: LabelAppearance) {
            out.append(contentsOf: [a.haloEm, a.sizePoints, Float(a.weight.rawValue), a.uppercased ? 1 : 0,
                                    a.emboldenPoints, a.letterSpacingEm, a.opacity, a.haloSoftness])
        }
        // The zoom the biomes stop at decides which tiles carry them at
        // all, and the cover zoom which tiles draw the cover over them.
        out.append(Float(layers.biomes.maximumTileZoom))
        out.append(Float(layers.biomes.coverMinimumTileZoom))
        out.append(layers.biomes.coverFadeInZooms)
        // The overview's road network, baked into the same tiles.
        out.append(contentsOf: [layers.overviewRoads.majorWidthPoints, layers.overviewRoads.minorWidthPoints,
                                Float(layers.overviewRoads.majorMaximumRank), Float(layers.overviewRoads.maximumTileZoom)])
        // The trees are placed at parse time over the fills that grow
        // them.
        out.append(contentsOf: layers.trees.fingerprintComponents)
        out.append(features.buildingExtrusion ? 1 : 0)
        out.append(features.labelsStandOnRoofs ? 1 : 0)
        out.append(features.buildingEdgeRadius)
        // The count first, so no two tables read as one run of numbers.
        out.append(Float(features.buildingEdgeDetailByTileZoom.count))
        for (zoom, detail) in features.buildingEdgeDetailByTileZoom.sorted(by: { $0.key < $1.key }) {
            out.append(contentsOf: [Float(zoom), Float(detail)])
        }
        out.append(features.buildingTones ? 1 : 0)
        add(labels.city); add(labels.town); add(labels.district); add(labels.country); add(labels.region)
        add(labels.poi); add(labels.water); add(labels.road)
        // The labels' colours, the POIs' plates and the house numbers' are
        // the palette's, read by the frame.
        // Not palette values, but they change which labels are drawn, so they
        // must participate in the disk-cache identity.
        out.append(Float(labelVisibility.poiIconlessMinimumZoom))
        out.append(Float(labelVisibility.poiMinimumZoom))
        out.append(labelVisibility.poiRequiresIcon ? 1 : 0)
        out.append(labelVisibility.poiFollowsSourceMinimumZoom ? 1 : 0)
        out.append(contentsOf: [labelVisibility.poiCategoryMinimumZoom.campus,
                                labelVisibility.poiCategoryMinimumZoom.shop,
                                labelVisibility.poiCategoryMinimumZoom.service,
                                labelVisibility.poiCategoryMinimumZoom.transitDetail,
                                labelVisibility.poiLongNameMinimumZoom,
                                labelVisibility.poiLongNameCharacterCount,
                                labelVisibility.addressMinimumZoom,
                                labelVisibility.countryMaximumZoom,
                                labelVisibility.regionMaximumZoom].map(Float.init))
        out.append(labelVisibility.localDetailInLookAtTileOnly ? 1 : 0)
        // The road metrics are baked into the tiles' line styles and decide
        // which classes a tile carries at all.
        out.append(contentsOf: roadMetrics.symbolWidthPoints.all)
        out.append(contentsOf: roadMetrics.overviewWidthPoints.all)
        out.append(contentsOf: [roadMetrics.overviewZoom, roadMetrics.symbolZoom, roadMetrics.overviewOpacity])
        out.append(roadMetrics.worldLockZoom)
        out.append(roadMetrics.drawsCasing ? 1 : 0)
        out.append(contentsOf: roadMetrics.minimumTileZoom.all.map(Float.init))
        // The route signs are baked into the tiles as labels.
        out.append(contentsOf: routeShields.fingerprintComponents)
        return out
    }
}
