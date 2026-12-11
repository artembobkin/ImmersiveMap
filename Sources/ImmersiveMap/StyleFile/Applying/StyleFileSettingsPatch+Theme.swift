// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The theme of the built-in style laid over the settings' theme, in the
/// order of `settings.proto`'s `ProtomapsBasemapTheme`.
extension StyleFileGroup {
    func applyTheme(to theme: inout ProtomapsBasemapTheme) {
        group("labels", &theme.labels) { g, labels in g.applyLabelStyles(to: &labels) }
        // A globe of its own starts from the plane's, then the file's whole.
        let planeLabels = theme.labels
        optionalGroup("globeLabels", &theme.globeLabels, whole: planeLabels) { g, labels in g.applyLabelStyles(to: &labels) }
        group("labelVisibility", &theme.labelVisibility) { g, visibility in
            g.set("poiRequiresIcon", &visibility.poiRequiresIcon)
            g.set("poiIconlessMinimumZoom", &visibility.poiIconlessMinimumZoom)
            g.set("poiMinimumZoom", &visibility.poiMinimumZoom)
            g.set("poiFollowsSourceMinimumZoom", &visibility.poiFollowsSourceMinimumZoom)
            g.group("poiCategoryMinimumZoom", &visibility.poiCategoryMinimumZoom) { g, zooms in
                g.set("campus", &zooms.campus)
                g.set("shop", &zooms.shop)
                g.set("service", &zooms.service)
                g.set("transitDetail", &zooms.transitDetail)
            }
            g.set("poiLongNameMinimumZoom", &visibility.poiLongNameMinimumZoom)
            g.set("poiLongNameCharacterCount", &visibility.poiLongNameCharacterCount)
            g.set("addressMinimumZoom", &visibility.addressMinimumZoom)
            g.set("countryMaximumZoom", &visibility.countryMaximumZoom)
            g.set("regionMaximumZoom", &visibility.regionMaximumZoom)
            g.set("localDetailInLookAtTileOnly", &visibility.localDetailInLookAtTileOnly)
        }
        group("layers", &theme.layers) { g, layers in g.applyLayerStyles(to: &layers) }
        let planeLayers = theme.layers
        optionalGroup("globeLayers", &theme.globeLayers, whole: planeLayers) { g, layers in g.applyLayerStyles(to: &layers) }
        group("features", &theme.features) { g, features in
            g.set("buildingFillColor", &features.buildingFillColor)
            g.set("buildingExtrusion", &features.buildingExtrusion)
            g.set("labelsStandOnRoofs", &features.labelsStandOnRoofs)
            g.set("buildingEdgeRadius", &features.buildingEdgeRadius)
        }
        group("roadMetrics", &theme.roadMetrics) { g, metrics in
            g.group("symbolWidthPoints", &metrics.symbolWidthPoints) { g, values in g.applyRoadClassValues(to: &values) }
            g.group("overviewWidthPoints", &metrics.overviewWidthPoints) { g, values in g.applyRoadClassValues(to: &values) }
            g.set("overviewZoom", &metrics.overviewZoom)
            g.set("symbolZoom", &metrics.symbolZoom)
            g.set("overviewOpacity", &metrics.overviewOpacity)
            g.set("globeOpacity", &metrics.globeOpacity)
            g.set("worldLockZoom", &metrics.worldLockZoom)
            g.set("drawsCasing", &metrics.drawsCasing)
            g.group("minimumTileZoom", &metrics.minimumTileZoom) { g, values in g.applyRoadClassValues(to: &values) }
        }
        group("routeShields", &theme.routeShields) { g, shields in
            g.list("rules", &shields.rules,
                   whole: { ProtomapsBasemapTheme.RouteShields.Rule(network: "", appearance: nil) }) { g, rule in
                g.set("network", &rule.network)
                g.optionalGroup("appearance", &rule.appearance, whole: Self.blankShield) { g, look in g.applyShieldLook(to: &look) }
            }
            g.optionalGroup("fallback", &shields.fallback, whole: Self.blankShield) { g, look in g.applyShieldLook(to: &look) }
            g.set("sizePoints", &shields.sizePoints)
            g.set("weight", &shields.weight)
            g.set("spacingPoints", &shields.spacingPoints)
            g.set("maximumCount", &shields.maximumCount)
            g.group("minimumTileZoom", &shields.minimumTileZoom) { g, values in g.applyRoadClassValues(to: &values) }
        }
        group("hillshade", &theme.hillshade) { g, hillshade in
            g.set("intensity", &hillshade.intensity)
            g.set("shadowColor", &hillshade.shadowColor)
            g.set("highlightColor", &hillshade.highlightColor)
            g.set("fadeStartMeters", &hillshade.fadeStartMeters)
            g.set("fadeEndMeters", &hillshade.fadeEndMeters)
        }
        group("terrainOcclusion", &theme.terrainOcclusion) { g, occlusion in
            g.set("isEnabled", &occlusion.isEnabled)
            g.set("strength", &occlusion.strength)
            g.set("radiusMeters", &occlusion.radiusMeters)
            g.set("directions", &occlusion.directions)
            g.set("resolution", &occlusion.resolution)
        }
        group("labelOpacity", &theme.labelOpacity) { g, opacity in
            g.set("names", &opacity.names)
            g.set("pois", &opacity.pois)
        }
    }

    private static var blankShield: ProtomapsBasemapTheme.RouteShieldLook {
        ProtomapsBasemapTheme.RouteShieldLook(fillColor: .zero, textColor: .zero)
    }

    private func applyLabelStyles(to labels: inout ProtomapsBasemapTheme.LabelStyles) {
        group("city", &labels.city) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("town", &labels.town) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("district", &labels.district) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("country", &labels.country) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("region", &labels.region) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("poi", &labels.poi) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("water", &labels.water) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("road", &labels.road) { g, appearance in g.applyLabelAppearance(to: &appearance) }
        group("poiCategories", &labels.poiCategories) { g, colors in
            g.set("food", &colors.food)
            g.set("coffee", &colors.coffee)
            g.set("bar", &colors.bar)
            g.set("shop", &colors.shop)
            g.set("hotel", &colors.hotel)
            g.set("health", &colors.health)
            g.set("education", &colors.education)
            g.set("culture", &colors.culture)
            g.set("leisure", &colors.leisure)
            g.set("transport", &colors.transport)
            g.set("civic", &colors.civic)
            g.set("worship", &colors.worship)
        }
        set("addressFillColor", &labels.addressFillColor)
    }

    private func applyLabelAppearance(to appearance: inout ProtomapsBasemapTheme.LabelAppearance) {
        set("fillColor", &appearance.fillColor)
        set("strokeColor", &appearance.strokeColor)
        set("haloEm", &appearance.haloEm)
        set("sizePoints", &appearance.sizePoints)
        set("weight", &appearance.weight)
        set("uppercased", &appearance.uppercased)
        set("emboldenPoints", &appearance.emboldenPoints)
        set("letterSpacingEm", &appearance.letterSpacingEm)
        set("opacity", &appearance.opacity)
        set("haloSoftness", &appearance.haloSoftness)
    }

    private func applyLayerStyles(to layers: inout ProtomapsBasemapTheme.LayerStyles) {
        set("land", &layers.land)
        set("water", &layers.water)
        set("wood", &layers.wood)
        set("grass", &layers.grass)
        set("farmland", &layers.farmland)
        set("ice", &layers.ice)
        set("sand", &layers.sand)
        set("wetland", &layers.wetland)
        set("residential", &layers.residential)
        set("industrial", &layers.industrial)
        set("boundary", &layers.boundary)
        set("aeroway", &layers.aeroway)
        group("roads", &layers.roads) { g, roads in
            g.set("motorway", &roads.motorway)
            g.set("trunk", &roads.trunk)
            g.set("primary", &roads.primary)
            g.set("secondary", &roads.secondary)
            g.set("tertiary", &roads.tertiary)
            g.set("minor", &roads.minor)
            g.set("service", &roads.service)
            g.set("path", &roads.path)
            g.set("rail", &roads.rail)
            g.set("marking", &roads.marking)
        }
        group("biomes", &layers.biomes) { g, biomes in
            g.set("tropicalMoistForest", &biomes.tropicalMoistForest)
            g.set("tropicalDryForest", &biomes.tropicalDryForest)
            g.set("tropicalConiferForest", &biomes.tropicalConiferForest)
            g.set("temperateBroadleafForest", &biomes.temperateBroadleafForest)
            g.set("temperateConiferForest", &biomes.temperateConiferForest)
            g.set("borealForest", &biomes.borealForest)
            g.set("tropicalGrassland", &biomes.tropicalGrassland)
            g.set("temperateGrassland", &biomes.temperateGrassland)
            g.set("floodedGrassland", &biomes.floodedGrassland)
            g.set("montaneGrassland", &biomes.montaneGrassland)
            g.set("tundra", &biomes.tundra)
            g.set("mediterraneanScrub", &biomes.mediterraneanScrub)
            g.set("desert", &biomes.desert)
            g.set("mangrove", &biomes.mangrove)
            g.set("forestCover", &biomes.forestCover)
            g.set("farmlandCover", &biomes.farmlandCover)
            g.set("barrenCover", &biomes.barrenCover)
            g.set("maximumTileZoom", &biomes.maximumTileZoom)
            g.set("coverMinimumTileZoom", &biomes.coverMinimumTileZoom)
            g.set("coverFadeInZooms", &biomes.coverFadeInZooms)
        }
        group("overviewRoads", &layers.overviewRoads) { g, roads in
            g.set("major", &roads.major)
            g.set("minor", &roads.minor)
            g.set("majorWidthPoints", &roads.majorWidthPoints)
            g.set("minorWidthPoints", &roads.minorWidthPoints)
            g.set("majorMaximumRank", &roads.majorMaximumRank)
            g.set("maximumTileZoom", &roads.maximumTileZoom)
        }
        group("trees", &layers.trees) { g, trees in
            g.optionalGroup("wood", &trees.wood, whole: Self.blankTreeFill) { g, fill in g.applyTreeFill(to: &fill) }
            g.optionalGroup("park", &trees.park, whole: Self.blankTreeFill) { g, fill in g.applyTreeFill(to: &fill) }
            g.optionalGroup("mapped", &trees.mapped, whole: TreePointStyle(heightMetres: 0...0)) { g, point in
                g.set("minimumHeightMetres", &point.minimumHeightMetres)
                g.set("maximumHeightMetres", &point.maximumHeightMetres)
                g.set("crownClearanceMetres", &point.crownClearanceMetres)
            }
            g.group("palette", &trees.palette) { g, palette in
                g.set("crownColor", &palette.crownColor)
                g.set("crownShadeColor", &palette.crownShadeColor)
                g.set("trunkColor", &palette.trunkColor)
            }
        }
    }

    private static var blankTreeFill: TreeFillStyle {
        TreeFillStyle(spacingMetres: 0, heightMetres: 0...0)
    }

    private func applyTreeFill(to fill: inout TreeFillStyle) {
        set("spacingMetres", &fill.spacingMetres)
        set("minimumHeightMetres", &fill.minimumHeightMetres)
        set("maximumHeightMetres", &fill.maximumHeightMetres)
        set("roadClearanceMetres", &fill.roadClearanceMetres)
    }

    private func applyRoadClassValues<Value: StyleFileScalar>(to values: inout ProtomapsBasemapTheme.RoadClassValues<Value>) {
        set("motorway", &values.motorway)
        set("trunk", &values.trunk)
        set("primary", &values.primary)
        set("secondary", &values.secondary)
        set("tertiary", &values.tertiary)
        set("minor", &values.minor)
        set("service", &values.service)
        set("path", &values.path)
        set("other", &values.other)
    }

    private func applyShieldLook(to look: inout ProtomapsBasemapTheme.RouteShieldLook) {
        set("shape", &look.shape)
        set("fillColor", &look.fillColor)
        set("textColor", &look.textColor)
        set("borderColor", &look.borderColor)
        set("borderEm", &look.borderEm)
        set("cornerRadiusEm", &look.cornerRadiusEm)
        set("paddingEm", &look.paddingEm)
        set("headerColor", &look.headerColor)
        set("headerFraction", &look.headerFraction)
    }
}
