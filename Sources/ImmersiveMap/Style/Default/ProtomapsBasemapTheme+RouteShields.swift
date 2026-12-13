// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

extension ProtomapsBasemapTheme {
    /// The route signs: which networks are signed and on what sign, how
    /// large the numbers are, how often a road repeats them, and from which
    /// tile zoom each road class carries them.
    ///
    /// A route is matched against `rules` in order, and the first rule whose
    /// network pattern matches decides its sign. The same order is the order
    /// the signs stand in on a road that carries several routes, so the
    /// rules list the national networks before the European one: a road
    /// signed `М-9` and `E22` reads `М-9` first. A route no rule matches
    /// (and a route of no network, a bare `ref`) takes `fallback`.
    public struct RouteShields: Equatable, Sendable {
        public struct Rule: Equatable, Sendable {
            /// The network pattern, compared without regard to case, one
            /// segment per colon. `*` stands for any one segment, and as
            /// the last segment for one or more: `US:*` matches `US:CA` and
            /// `US:NJ:CR`, `US:*:*` only the second.
            public var network: String
            /// The sign, nil for a network that is not signed at all.
            public var appearance: RouteShieldLook?

            public init(network: String, appearance: RouteShieldLook?) {
                self.network = network
                self.appearance = appearance
            }

            func matches(_ network: String) -> Bool {
                let pattern = self.network.lowercased().split(separator: ":", omittingEmptySubsequences: false)
                let segments = network.lowercased().split(separator: ":", omittingEmptySubsequences: false)
                for (index, part) in pattern.enumerated() {
                    guard index < segments.count else {
                        return false
                    }
                    if part == "*" {
                        if index == pattern.count - 1 {
                            return true
                        }
                        continue
                    }
                    if part != segments[index] {
                        return false
                    }
                }
                return segments.count == pattern.count
            }
        }

        public var rules: [Rule]
        /// The sign of a route no rule matches, nil to leave such routes
        /// unsigned.
        public var fallback: RouteShieldLook?
        /// The em size of the numbers in layout points.
        public var sizePoints: Float
        public var weight: LabelFontWeight
        /// The least distance between two copies of a road's signs, in
        /// layout points at the tile's zoom.
        public var spacingPoints: Float
        /// The most signs one road carries side by side.
        public var maximumCount: Int
        /// The tile zoom a road class first carries its signs at.
        public var minimumTileZoom: RoadClassValues<Int>

        public init(rules: [Rule],
                    fallback: RouteShieldLook?,
                    sizePoints: Float,
                    weight: LabelFontWeight,
                    spacingPoints: Float,
                    maximumCount: Int,
                    minimumTileZoom: RoadClassValues<Int>) {
            self.rules = rules
            self.fallback = fallback
            self.sizePoints = sizePoints
            self.weight = weight
            self.spacingPoints = spacingPoints
            self.maximumCount = maximumCount
            self.minimumTileZoom = minimumTileZoom
        }

        /// The signs of a road's routes: each route on the sign its network
        /// is given, in the rules' order (a route the fallback signs after
        /// every ruled one), the same number never twice, at most
        /// `maximumCount`.
        public func shields(for routes: [ImmersiveMapRouteFacts]) -> [RouteShield] {
            var ranked: [(order: Int, shield: RouteShield)] = []
            for route in routes where route.text.isEmpty == false {
                let order: Int
                let look: RouteShieldLook?
                if let index = rules.firstIndex(where: { $0.matches(route.network) }) {
                    order = index
                    look = rules[index].appearance
                } else {
                    order = rules.count
                    look = fallback
                }
                guard let look,
                      ranked.contains(where: { $0.shield.text == route.text }) == false else {
                    continue
                }
                // The sign's colours are the palette's places of its slot,
                // the rule's index or the rules' count for the fallback.
                ranked.append((order, RouteShield(text: route.text, appearance: look.appearance(slot: order))))
            }
            // A stable sort: two routes of one rule keep the source's order.
            let ordered = ranked.enumerated().sorted { lhs, rhs in
                lhs.element.order != rhs.element.order
                    ? lhs.element.order < rhs.element.order
                    : lhs.offset < rhs.offset
            }
            return ordered.prefix(max(0, maximumCount)).map(\.element.shield)
        }

        var fingerprintComponents: [Float] {
            var out: [Float] = [sizePoints, Float(weight.rawValue), spacingPoints, Float(maximumCount)]
            out.append(contentsOf: minimumTileZoom.all.map(Float.init))
            // The colours are the palette's, read by the frame. Whether a
            // sign has a band is its shape.
            func add(_ appearance: RouteShieldLook?) {
                guard let appearance else {
                    out.append(-1)
                    return
                }
                out.append(Float(appearance.shape.rawValue))
                out.append(appearance.headerColor == nil ? 0 : 1)
                out.append(contentsOf: [appearance.borderEm, appearance.cornerRadiusEm,
                                        appearance.paddingEm, appearance.headerFraction])
            }
            for rule in rules {
                out.append(contentsOf: rule.network.utf8.map(Float.init))
                add(rule.appearance)
            }
            add(fallback)
            return out
        }
    }
}

extension ProtomapsBasemapTheme {
    /// A route sign as the theme states it: the outline and its colours,
    /// RGB in `0...1`, each a curve of the camera zoom. The style puts the colours in its palette, each
    /// sign of a rule in four places of its own, and the sign a road
    /// carries names them (`RouteShieldAppearance`), so a recolour of the
    /// signs draws from the tiles already prepared.
    public struct RouteShieldLook: Equatable, Sendable {
        public var shape: RouteShieldAppearance.Shape
        public var fillColor: ImmersiveMapRGBCurve
        public var textColor: ImmersiveMapRGBCurve
        public var borderColor: ImmersiveMapRGBCurve
        /// See `RouteShieldAppearance.borderEm`.
        public var borderEm: Float
        /// See `RouteShieldAppearance.cornerRadiusEm`.
        public var cornerRadiusEm: Float
        /// See `RouteShieldAppearance.paddingEm`.
        public var paddingEm: Float
        /// The band across the top, nil for a sign in one colour. See
        /// `RouteShieldAppearance.headerColor`.
        public var headerColor: ImmersiveMapRGBCurve?
        /// See `RouteShieldAppearance.headerFraction`.
        public var headerFraction: Float

        public init(shape: RouteShieldAppearance.Shape,
                    fillColor: ImmersiveMapRGBCurve,
                    textColor: ImmersiveMapRGBCurve,
                    borderColor: ImmersiveMapRGBCurve?,
                    borderEm: Float,
                    cornerRadiusEm: Float,
                    paddingEm: Float,
                    headerColor: ImmersiveMapRGBCurve?,
                    headerFraction: Float) {
            self.shape = shape
            self.fillColor = fillColor
            self.textColor = textColor
            self.borderColor = borderColor ?? fillColor
            self.borderEm = max(0, borderEm)
            self.cornerRadiusEm = max(0, cornerRadiusEm)
            self.paddingEm = max(0, paddingEm)
            self.headerColor = headerColor
            self.headerFraction = min(max(headerFraction, 0), 0.5)
        }

        /// The sign as a road carries it, naming the palette's colours of
        /// the sign's slot (`ProtomapsBasemapColor.shield`).
        func appearance(slot: Int) -> RouteShieldAppearance {
            RouteShieldAppearance(shape: shape,
                                  fillColor: ProtomapsBasemapColor.shield(slot: slot, .fill).id,
                                  textColor: ProtomapsBasemapColor.shield(slot: slot, .text).id,
                                  borderColor: ProtomapsBasemapColor.shield(slot: slot, .border).id,
                                  borderEm: borderEm,
                                  cornerRadiusEm: cornerRadiusEm,
                                  paddingEm: paddingEm,
                                  headerColor: headerColor == nil ? nil : ProtomapsBasemapColor.shield(slot: slot, .header).id,
                                  headerFraction: headerFraction)
        }
    }
}

public extension ProtomapsBasemapTheme.RouteShields {
}
