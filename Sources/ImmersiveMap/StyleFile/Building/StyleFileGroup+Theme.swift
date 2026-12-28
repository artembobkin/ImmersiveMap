// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The theme of the built-in style built from a file's, in the groups of
/// `settings.proto`'s `ProtomapsBasemapTheme`.
extension StyleFileGroup {
    func themeLabelAppearance() throws -> ProtomapsBasemapTheme.LabelAppearance {
        ProtomapsBasemapTheme.LabelAppearance(fillColor: try value("fillColor"),
                                              strokeColor: try value("strokeColor"),
                                              haloEm: try value("haloEm"),
                                              sizePoints: try value("sizePoints"),
                                              weight: try value("weight"),
                                              uppercased: try value("uppercased"),
                                              emboldenPoints: try value("emboldenPoints"),
                                              letterSpacingEm: try value("letterSpacingEm"),
                                              opacity: try value("opacity"),
                                              haloSoftness: try value("haloSoftness"))
    }

    func themeLabelStyles() throws -> ProtomapsBasemapTheme.LabelStyles {
        ProtomapsBasemapTheme.LabelStyles(city: try group("city") { try $0.themeLabelAppearance() },
                                          town: try group("town") { try $0.themeLabelAppearance() },
                                          district: try group("district") { try $0.themeLabelAppearance() },
                                          country: try group("country") { try $0.themeLabelAppearance() },
                                          region: try group("region") { try $0.themeLabelAppearance() },
                                          poi: try group("poi") { try $0.themeLabelAppearance() },
                                          water: try group("water") { try $0.themeLabelAppearance() },
                                          road: try group("road") { try $0.themeLabelAppearance() },
                                          poiCategories: try group("poiCategories") { try $0.themePoiCategoryColors() },
                                          addressFillColor: try value("addressFillColor"))
    }

    func themePoiCategoryColors() throws -> ProtomapsBasemapTheme.PoiCategoryColors {
        ProtomapsBasemapTheme.PoiCategoryColors(food: try value("food"),
                                                coffee: try value("coffee"),
                                                bar: try value("bar"),
                                                shop: try value("shop"),
                                                hotel: try value("hotel"),
                                                health: try value("health"),
                                                education: try value("education"),
                                                culture: try value("culture"),
                                                leisure: try value("leisure"),
                                                transport: try value("transport"),
                                                civic: try value("civic"),
                                                worship: try value("worship"))
    }

    func themeLabelVisibilityPoiCategoryZooms() throws -> ProtomapsBasemapTheme.LabelVisibility.PoiCategoryZooms {
        ProtomapsBasemapTheme.LabelVisibility.PoiCategoryZooms(campus: try value("campus"),
                                                               shop: try value("shop"),
                                                               service: try value("service"),
                                                               transitDetail: try value("transitDetail"))
    }

    func themeLabelVisibility() throws -> ProtomapsBasemapTheme.LabelVisibility {
        ProtomapsBasemapTheme.LabelVisibility(poiIconlessMinimumZoom: try value("poiIconlessMinimumZoom"),
                                              poiMinimumZoom: try value("poiMinimumZoom"),
                                              poiRequiresIcon: try value("poiRequiresIcon"),
                                              poiFollowsSourceMinimumZoom: try value("poiFollowsSourceMinimumZoom"),
                                              poiCategoryMinimumZoom: try group("poiCategoryMinimumZoom") { try $0.themeLabelVisibilityPoiCategoryZooms() },
                                              poiLongNameMinimumZoom: try value("poiLongNameMinimumZoom"),
                                              poiLongNameCharacterCount: try value("poiLongNameCharacterCount"),
                                              addressMinimumZoom: try value("addressMinimumZoom"),
                                              countryMaximumZoom: try value("countryMaximumZoom"),
                                              regionMaximumZoom: try value("regionMaximumZoom"),
                                              localDetailInLookAtTileOnly: try value("localDetailInLookAtTileOnly"))
    }

    func themeRoadLayerStyles() throws -> ProtomapsBasemapTheme.RoadLayerStyles {
        ProtomapsBasemapTheme.RoadLayerStyles(motorway: try value("motorway"),
                                              trunk: try value("trunk"),
                                              primary: try value("primary"),
                                              secondary: try value("secondary"),
                                              tertiary: try value("tertiary"),
                                              minor: try value("minor"),
                                              service: try value("service"),
                                              path: try value("path"),
                                              rail: try value("rail"),
                                              marking: try value("marking"))
    }

    func themeRoadClassValues<Value: StyleFileScalar & Equatable & Sendable>() throws -> ProtomapsBasemapTheme.RoadClassValues<Value> {
        ProtomapsBasemapTheme.RoadClassValues(motorway: try value("motorway"),
                                              trunk: try value("trunk"),
                                              primary: try value("primary"),
                                              secondary: try value("secondary"),
                                              tertiary: try value("tertiary"),
                                              minor: try value("minor"),
                                              service: try value("service"),
                                              path: try value("path"),
                                              other: try value("other"))
    }

    func themeRoadMetrics() throws -> ProtomapsBasemapTheme.RoadMetrics {
        ProtomapsBasemapTheme.RoadMetrics(symbolWidthPoints: try group("symbolWidthPoints") { try $0.themeRoadClassValues() },
                                          overviewWidthPoints: try group("overviewWidthPoints") { try $0.themeRoadClassValues() },
                                          overviewZoom: try value("overviewZoom"),
                                          symbolZoom: try value("symbolZoom"),
                                          overviewOpacity: try value("overviewOpacity"),
                                          worldLockZoom: try value("worldLockZoom"),
                                          drawsCasing: try value("drawsCasing"),
                                          minimumTileZoom: try group("minimumTileZoom") { try $0.themeRoadClassValues() })
    }

    func themeBiomeStyles() throws -> ProtomapsBasemapTheme.BiomeStyles {
        ProtomapsBasemapTheme.BiomeStyles(tropicalMoistForest: try value("tropicalMoistForest"),
                                          tropicalDryForest: try value("tropicalDryForest"),
                                          tropicalConiferForest: try value("tropicalConiferForest"),
                                          temperateBroadleafForest: try value("temperateBroadleafForest"),
                                          temperateConiferForest: try value("temperateConiferForest"),
                                          borealForest: try value("borealForest"),
                                          tropicalGrassland: try value("tropicalGrassland"),
                                          temperateGrassland: try value("temperateGrassland"),
                                          floodedGrassland: try value("floodedGrassland"),
                                          montaneGrassland: try value("montaneGrassland"),
                                          tundra: try value("tundra"),
                                          mediterraneanScrub: try value("mediterraneanScrub"),
                                          desert: try value("desert"),
                                          mangrove: try value("mangrove"),
                                          forestCover: try value("forestCover"),
                                          farmlandCover: try value("farmlandCover"),
                                          barrenCover: try value("barrenCover"),
                                          maximumTileZoom: try value("maximumTileZoom"),
                                          coverMinimumTileZoom: try value("coverMinimumTileZoom"),
                                          coverFadeInZooms: try value("coverFadeInZooms"))
    }

    func themeOverviewRoadStyles() throws -> ProtomapsBasemapTheme.OverviewRoadStyles {
        ProtomapsBasemapTheme.OverviewRoadStyles(major: try value("major"),
                                                 minor: try value("minor"),
                                                 majorWidthPoints: try value("majorWidthPoints"),
                                                 minorWidthPoints: try value("minorWidthPoints"),
                                                 majorMaximumRank: try value("majorMaximumRank"),
                                                 maximumTileZoom: try value("maximumTileZoom"))
    }

    func themeTreeStyles() throws -> ProtomapsBasemapTheme.TreeStyles {
        ProtomapsBasemapTheme.TreeStyles(wood: try optionalGroup("wood") { try $0.treeFill() },
                                         park: try optionalGroup("park") { try $0.treeFill() },
                                         mapped: try optionalGroup("mapped") { try $0.treePoint() },
                                         palette: try group("palette") { try $0.treePalette() },
                                         palmPalette: try group("palmPalette") { try $0.treePalette() },
                                         coniferPalette: try group("coniferPalette") { try $0.treePalette() },
                                         umbrellaPinePalette: try group("umbrellaPinePalette") { try $0.treePalette() },
                                         acaciaPalette: try group("acaciaPalette") { try $0.treePalette() })
    }

    func themeLayerStyles() throws -> ProtomapsBasemapTheme.LayerStyles {
        ProtomapsBasemapTheme.LayerStyles(land: try value("land"),
                                          water: try value("water"),
                                          wood: try value("wood"),
                                          grass: try value("grass"),
                                          farmland: try value("farmland"),
                                          ice: try value("ice"),
                                          sand: try value("sand"),
                                          wetland: try value("wetland"),
                                          residential: try value("residential"),
                                          industrial: try value("industrial"),
                                          boundary: try value("boundary"),
                                          aeroway: try value("aeroway"),
                                          roads: try group("roads") { try $0.themeRoadLayerStyles() },
                                          biomes: try group("biomes") { try $0.themeBiomeStyles() },
                                          overviewRoads: try group("overviewRoads") { try $0.themeOverviewRoadStyles() },
                                          trees: try group("trees") { try $0.themeTreeStyles() })
    }

    func themeFeatureStyles() throws -> ProtomapsBasemapTheme.FeatureStyles {
        ProtomapsBasemapTheme.FeatureStyles(buildingFillColor: try value("buildingFillColor"),
                                            buildingExtrusion: try value("buildingExtrusion"),
                                            labelsStandOnRoofs: try value("labelsStandOnRoofs"),
                                            buildingEdgeRadius: try value("buildingEdgeRadius"),
                                            buildingEdgeDetailByTileZoom: try value("buildingEdgeDetailByTileZoom"),
                                            buildingTones: try value("buildingTones"))
    }

    func theme() throws -> ProtomapsBasemapTheme {
        ProtomapsBasemapTheme(labels: try group("labels") { try $0.themeLabelStyles() },
                              labelVisibility: try group("labelVisibility") { try $0.themeLabelVisibility() },
                              layers: try group("layers") { try $0.themeLayerStyles() },
                              features: try group("features") { try $0.themeFeatureStyles() },
                              roadMetrics: try group("roadMetrics") { try $0.themeRoadMetrics() },
                              routeShields: try group("routeShields") { try $0.themeRouteShields() },
                              hillshade: try group("hillshade") { try $0.hillshade() },
                              terrainOcclusion: try group("terrainOcclusion") { try $0.terrainOcclusion() },
                              labelOpacity: try group("labelOpacity") { try $0.labelOpacity() })
    }

    func themeRouteShieldsRule() throws -> ProtomapsBasemapTheme.RouteShields.Rule {
        ProtomapsBasemapTheme.RouteShields.Rule(network: try value("network"),
                                                appearance: try optionalGroup("appearance") { try $0.themeRouteShieldLook() })
    }

    func themeRouteShields() throws -> ProtomapsBasemapTheme.RouteShields {
        ProtomapsBasemapTheme.RouteShields(rules: try list("rules") { try $0.themeRouteShieldsRule() },
                                           fallback: try optionalGroup("fallback") { try $0.themeRouteShieldLook() },
                                           sizePoints: try value("sizePoints"),
                                           weight: try value("weight"),
                                           spacingPoints: try value("spacingPoints"),
                                           maximumCount: try value("maximumCount"),
                                           minimumTileZoom: try group("minimumTileZoom") { try $0.themeRoadClassValues() })
    }

    func themeRouteShieldLook() throws -> ProtomapsBasemapTheme.RouteShieldLook {
        ProtomapsBasemapTheme.RouteShieldLook(shape: try value("shape"),
                                              fillColor: try value("fillColor"),
                                              textColor: try value("textColor"),
                                              borderColor: try nullable("borderColor"),
                                              borderEm: try value("borderEm"),
                                              cornerRadiusEm: try value("cornerRadiusEm"),
                                              paddingEm: try value("paddingEm"),
                                              headerColor: try nullable("headerColor"),
                                              headerFraction: try value("headerFraction"))
    }

    private func treeFill() throws -> TreeFillStyle {
        let minimum: Float = try value("minimumHeightMetres")
        let maximum: Float = try value("maximumHeightMetres")
        guard minimum <= maximum else {
            throw problem(path, "the lowest tree is above the tallest")
        }
        return TreeFillStyle(spacingMetres: try value("spacingMetres"),
                             heightMetres: minimum...maximum,
                             roadClearanceMetres: try value("roadClearanceMetres"))
    }

    private func treePoint() throws -> TreePointStyle {
        let minimum: Float = try value("minimumHeightMetres")
        let maximum: Float = try value("maximumHeightMetres")
        guard minimum <= maximum else {
            throw problem(path, "the lowest tree is above the tallest")
        }
        return TreePointStyle(heightMetres: minimum...maximum,
                              crownClearanceMetres: try value("crownClearanceMetres"))
    }

    private func treePalette() throws -> ImmersiveMapTreePalette {
        ImmersiveMapTreePalette(crownColor: try value("crownColor"),
                                crownShadeColor: try value("crownShadeColor"),
                                trunkColor: try value("trunkColor"))
    }

    private func hillshade() throws -> ImmersiveMapHillshade {
        ImmersiveMapHillshade(intensity: try value("intensity"),
                              shadowColor: try value("shadowColor"),
                              highlightColor: try value("highlightColor"),
                              fadeStartMeters: try value("fadeStartMeters"),
                              fadeEndMeters: try value("fadeEndMeters"))
    }

    private func terrainOcclusion() throws -> ImmersiveMapTerrainOcclusion {
        ImmersiveMapTerrainOcclusion(isEnabled: try value("isEnabled"),
                                     strength: try value("strength"),
                                     radiusMeters: try value("radiusMeters"),
                                     directions: try value("directions"),
                                     resolution: try value("resolution"))
    }

    private func labelOpacity() throws -> ImmersiveMapLabelOpacity {
        ImmersiveMapLabelOpacity(names: try value("names"), pois: try value("pois"))
    }
}
