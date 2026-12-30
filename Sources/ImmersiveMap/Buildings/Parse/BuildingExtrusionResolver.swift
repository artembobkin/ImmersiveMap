// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// Decides which of a tile's building candidates are extruded, once every
/// footprint of the tile is known: duplicates go, a part nested inside a
/// taller part of the same building goes, an outline that ground-standing
/// parts already cover goes, a ground outline that engulfs the
/// articulated parts of other buildings is clamped down to a pedestal, and
/// a volume hidden inside the volumes kept around it goes. Last, a wall that
/// stands in the place of another volume's wall over its whole height is
/// left out (`markCoveredWalls`).
enum BuildingExtrusionResolver {
    /// Wraps a candidate with its footprint bbox and area, both computed exactly
    /// once. The passes below compare O(n^2) candidate pairs; recomputing these
    /// per pair (instead of per candidate) used to dominate tile-parse CPU time.
    private struct MeasuredCandidate {
        let candidate: BuildingExtrusionCandidate
        let bounds: FootprintBounds
        let area: Float
    }

    static func resolveExterior(_ candidates: [BuildingExtrusionCandidate]) -> [BuildingExtrusionCandidate] {
        guard candidates.count > 1 else { return candidates }

        let measuredCandidates = candidates.map { candidate in
            MeasuredCandidate(candidate: candidate,
                              bounds: footprintBounds(candidate.clippedExterior),
                              area: polygonAreaMagnitude(candidate.clippedExterior))
        }

        var filtered: [MeasuredCandidate] = []
        filtered.reserveCapacity(measuredCandidates.count)

        // The buildings in the tile's order, each where its first candidate
        // stands. A dictionary's own order changes from launch to launch,
        // and the passes below go by the order they are given: which of
        // two volumes of one height keeps a shared wall, and the order of
        // the mesh.
        var groupedByBuilding: [UInt64: [MeasuredCandidate]] = [:]
        var buildingOrder: [UInt64] = []
        for measured in measuredCandidates {
            let id = measured.candidate.buildingId
            if groupedByBuilding[id] == nil {
                buildingOrder.append(id)
            }
            groupedByBuilding[id, default: []].append(measured)
        }
        for id in buildingOrder {
            let uniqueCandidates = deduplicate(groupedByBuilding[id] ?? [])
            filtered.append(contentsOf: suppressNested(uniqueCandidates))
        }

        let clamped = clampEnvelopes(dropOutlinesCoveredByParts(filtered))
        return markCoveredWalls(dropVolumesHiddenInsideOthers(clamped)).map(\.candidate)
    }

    /// How far a point may lie off a wall's line and still stand in it, in
    /// tile units: a few centimetres of the ground at the zooms the
    /// buildings have.
    private static let sharedWallDistance: Float = 0.05

    /// Where `point` stands along the edge from `a` to `b`, 0 to 1, nil for
    /// a point off the edge's line or past its ends.
    private static func position(of point: SIMD2<Float>, alongEdgeFrom a: SIMD2<Float>, to b: SIMD2<Float>) -> Float? {
        let ab = b - a
        let lengthSquared = simd_dot(ab, ab)
        guard lengthSquared > 0 else { return nil }
        let ap = point - a
        let length = lengthSquared.squareRoot()
        guard abs(ab.x * ap.y - ab.y * ap.x) <= sharedWallDistance * length else { return nil }
        let position = simd_dot(ap, ab) / lengthSquared
        let slack = sharedWallDistance / length
        return position >= -slack && position <= 1 + slack ? position : nil
    }

    /// A ring of a footprint with the side its building's material lies on.
    private struct WallRing {
        let points: [SIMD2<Float>]
        /// Whether the material is to the left of an edge walked in the
        /// ring's order.
        let materialOnLeft: Bool

        init(_ points: [SIMD2<Float>], isHole: Bool) {
            self.points = points
            materialOnLeft = (BuildingExtrusionMeshBuilder.ringArea(points) > 0) != isHole
        }
    }

    private static func wallRings(of candidate: BuildingExtrusionCandidate) -> [WallRing] {
        [WallRing(candidate.clippedExterior, isHole: false)]
            + candidate.clippedInteriors.map { WallRing($0, isHole: true) }
    }

    /// Leaves out the walls that stand in the place of another volume's
    /// wall. A building that comes as an outline and its parts keeps the
    /// outline where the parts do not cover enough of it
    /// (`partCoverageToDropOutline`), and a wall of the outline then lies in
    /// the plane of a part's wall: two faces of one depth and two colours,
    /// which flicker as the camera moves.
    ///
    /// A wall goes where a volume that starts no higher and ends no lower
    /// has an edge along it. Facing the same way, the other volume's wall is
    /// drawn there (of two volumes of one height the earlier keeps its
    /// wall). Facing the other way, the wall looks into the other volume. A
    /// ring takes the other volume's corners that stand on its edges as
    /// points of its own, so an edge is covered whole or not at all, and the
    /// covered ones are named in `coveredEdges` for the mesh builder. The
    /// rule is the core's (`mark_covered_walls` in its resolver).
    private static func markCoveredWalls(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        guard candidates.count > 1 else { return candidates }
        let heightEpsilon: Float = 0.01
        var grid = BoundsGrid()
        for (index, measured) in candidates.enumerated() {
            grid.insert(index, bounds: measured.bounds)
        }
        // A volume's rings are made once, for itself and for every
        // neighbour that asks for them.
        var ringsByCandidate = [[WallRing]?](repeating: nil, count: candidates.count)
        func rings(of index: Int) -> [WallRing] {
            if let made = ringsByCandidate[index] {
                return made
            }
            let made = wallRings(of: candidates[index].candidate)
            ringsByCandidate[index] = made
            return made
        }
        // A point stands on an edge within `sharedWallDistance` of it, so
        // one farther than this from the edge's box is on no edge, and is
        // told so without the line test.
        let reach = 4 * sharedWallDistance
        func box(around a: SIMD2<Float>, _ b: SIMD2<Float>) -> FootprintBounds {
            FootprintBounds(minX: min(a.x, b.x) - reach, minY: min(a.y, b.y) - reach,
                            maxX: max(a.x, b.x) + reach, maxY: max(a.y, b.y) + reach)
        }
        return candidates.indices.map { index in
            let measured = candidates[index]
            let base = measured.candidate.baseHeight
            let top = measured.candidate.topHeight
            // The volumes whose walls span this one's, and whether each is
            // the one to keep a wall both have.
            var covers: [(rings: [WallRing], keepsShared: Bool, bounds: FootprintBounds)] = []
            for other in grid.indices(near: measured.bounds) where other != index {
                let coverBase = candidates[other].candidate.baseHeight
                let coverTop = candidates[other].candidate.topHeight
                guard coverBase <= base + heightEpsilon,
                      coverTop >= top - heightEpsilon else { continue }
                let isSameSpan = coverBase >= base - heightEpsilon
                    && coverTop <= top + heightEpsilon
                covers.append((rings(of: other), isSameSpan == false || other < index, candidates[other].bounds))
            }
            guard covers.isEmpty == false else { return measured }

            var coveredEdges: [BuildingWallEdge] = []
            var splitRings: [[SIMD2<Float>]] = []
            for ring in rings(of: index) {
                let points = ring.points
                var split: [SIMD2<Float>] = []
                split.reserveCapacity(points.count)
                for edge in points.indices {
                    let a = points[edge]
                    let b = points[(edge + 1) % points.count]
                    split.append(a)
                    // The other volumes' corners inside the edge, in its order.
                    var inside: [(position: Float, corner: SIMD2<Float>)] = []
                    let edgeBox = box(around: a, b)
                    for cover in covers where cover.bounds.intersects(edgeBox) {
                        for other in cover.rings {
                            for corner in other.points where edgeBox.contains(corner) && corner != a && corner != b {
                                if let position = position(of: corner, alongEdgeFrom: a, to: b),
                                   position > 0, position < 1 {
                                    inside.append((position, corner))
                                }
                            }
                        }
                    }
                    inside.sort { $0.position < $1.position }
                    for (_, corner) in inside where split.last != corner {
                        split.append(corner)
                    }
                }
                for edge in split.indices {
                    let a = split[edge]
                    let b = split[(edge + 1) % split.count]
                    guard a != b else { continue }
                    let edgeBox = box(around: a, b)
                    let isCovered = covers.contains { cover in
                        cover.bounds.intersects(edgeBox) && cover.rings.contains { other in
                            other.points.indices.contains { start in
                                let p = other.points[start]
                                let q = other.points[(start + 1) % other.points.count]
                                guard box(around: p, q).contains(a),
                                      position(of: a, alongEdgeFrom: p, to: q) != nil,
                                      position(of: b, alongEdgeFrom: p, to: q) != nil else { return false }
                                let runsAlong = simd_dot(b - a, q - p) > 0
                                let facesTheSameWay = runsAlong == (ring.materialOnLeft == other.materialOnLeft)
                                return facesTheSameWay == false || cover.keepsShared
                            }
                        }
                    }
                    if isCovered {
                        coveredEdges.append(BuildingWallEdge(a: a, b: b))
                    }
                }
                splitRings.append(split)
            }
            guard coveredEdges.isEmpty == false else { return measured }
            var candidate = measured.candidate
            candidate.clippedExterior = splitRings[0]
            candidate.clippedInteriors = Array(splitRings.dropFirst())
            candidate.coveredEdges = coveredEdges
            return MeasuredCandidate(candidate: candidate, bounds: measured.bounds, area: measured.area)
        }
    }

    /// Share of a volume's footprint that must lie inside kept volumes, each
    /// starting no higher and reaching no lower, for the volume to go.
    private static let hiddenVolumeCoverage: Float = 0.95

    /// A volume that sits wholly inside the volumes kept around it is never
    /// seen, except where its lid lies in the plane of theirs: there the two
    /// triangulations flicker through each other. Only such volumes are
    /// measured: one hidden under taller volumes costs nothing to keep. Sources ship such volumes
    /// on their own (two outlines of one building mapped twice, a part inside
    /// its outline at the outline's height, two parts at one height over the
    /// same ground), so a candidate whose footprint lies, to
    /// `hiddenVolumeCoverage`, inside kept candidates that start at or below
    /// its base and reach at least its top is left out. The candidates are
    /// visited from the largest footprint down (the taller, then the lower
    /// based, then the lower building id first on a tie), so of two
    /// identical volumes one stays, the same one on every parse.
    private static func dropVolumesHiddenInsideOthers(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        guard candidates.count > 1 else { return candidates }
        let heightEpsilon: Float = 0.01
        // The candidates are named by their place in `candidates` throughout:
        // a candidate is a dozen references, and a copy of each neighbour
        // for every volume cost more than the geometry did.
        let ordered = candidates.indices.sorted { lhs, rhs in
            let left = candidates[lhs], right = candidates[rhs]
            if left.area != right.area {
                return left.area > right.area
            }
            if left.candidate.topHeight != right.candidate.topHeight {
                return left.candidate.topHeight > right.candidate.topHeight
            }
            if left.candidate.baseHeight != right.candidate.baseHeight {
                return left.candidate.baseHeight < right.candidate.baseHeight
            }
            if left.candidate.buildingId != right.candidate.buildingId {
                return left.candidate.buildingId < right.candidate.buildingId
            }
            return lhs < rhs
        }
        var keptOffsets: [Int] = []
        keptOffsets.reserveCapacity(candidates.count)
        var keptGrid = BoundsGrid()
        var enclosing: [Int] = []
        for offset in ordered {
            let bounds = candidates[offset].bounds
            let base = candidates[offset].candidate.baseHeight
            let top = candidates[offset].candidate.topHeight
            enclosing.removeAll(keepingCapacity: true)
            // Only a lid in the plane of another lid flickers. A volume hidden
            // under taller ones is not seen either way, so it is not worth a
            // coverage measurement.
            var sharesLidPlane = false
            for other in keptGrid.indices(near: bounds) {
                let otherTop = candidates[other].candidate.topHeight
                guard candidates[other].candidate.baseHeight <= base + heightEpsilon,
                      otherTop >= top - heightEpsilon else { continue }
                enclosing.append(other)
                if abs(otherTop - top) <= heightEpsilon {
                    sharesLidPlane = true
                }
            }
            if sharesLidPlane == false
                || isCovered(candidates[offset], by: enclosing, of: candidates, atLeast: hiddenVolumeCoverage) == false {
                keptGrid.insert(offset, bounds: bounds)
                keptOffsets.append(offset)
            }
        }
        // Back to the tile's order, so the mesh order does not depend on
        // which volumes went.
        keptOffsets.sort()
        return keptOffsets.map { candidates[$0] }
    }

    /// Share of an outline's footprint that ground-standing parts must cover
    /// for the outline to go.
    private static let partCoverageToDropOutline: Float = 0.9
    /// Samples thrown over a footprint's bounds to measure coverage, and the
    /// denser set used when too few would land inside a thin or holed
    /// footprint. The samples follow the R2 low-discrepancy sequence rather
    /// than a regular grid: a grid of 12 by 12 read a courtyard block 95
    /// percent covered as 84 percent, its lines falling in step with the
    /// walls, while R2 points never line up with a straight wall and hold
    /// the estimate within a few percent from a couple of hundred samples.
    /// Only footprints that overlap a possible cover are sampled at all.
    private static let coverageSampleCount = 256
    private static let denseCoverageSampleCount = 1024
    private static let minimumCoverageSamples = 64
    /// The R2 sequence's steps: the inverse plastic number and its square.
    private static let r2StepX: Float = 0.754_877_67
    private static let r2StepY: Float = 0.569_840_29
    /// How far, as a share of its larger side, a footprint may reach out of
    /// the box around its covers and still be tested: parts often trace an
    /// outline a few units inside it.
    private static let coverageBoundsMargin: Float = 0.03

    /// Simple 3D Buildings: once a building is modelled with parts, its
    /// outline is not drawn, the parts are. A source that names which
    /// outline owns which part lets the reader drop the outline by identity
    /// (`BuildingFeatureReader.partInfo`), and an outline that repeats a part
    /// ring for ring goes by its footprint signature. A source with neither
    /// (the Protomaps basemap ships no building id) still ships the outline
    /// next to parts that trace it with a vertex more or less and a
    /// differently drawn courtyard. Extruded together, the outline and the
    /// part that reaches the same height put two lids in one plane, and
    /// their different triangulations flicker through each other as stray
    /// triangles. So an outline whose footprint is covered, to
    /// `partCoverageToDropOutline`, by parts standing on the ground is left
    /// out. Parts that float (a roof slab, a lantern) never count: they do
    /// not replace the walls below them.
    private static func dropOutlinesCoveredByParts(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        let baseEpsilon: Float = 0.5
        var groundParts = BoundsGrid()
        for (index, measured) in candidates.enumerated()
        where measured.candidate.isPart && measured.candidate.baseHeight <= baseEpsilon {
            groundParts.insert(index, bounds: measured.bounds)
        }
        guard groundParts.isEmpty == false else { return candidates }

        return candidates.filter { measured in
            guard measured.candidate.isPart == false else { return true }
            let overlapping = groundParts.indices(near: measured.bounds)
            guard overlapping.isEmpty == false else { return true }
            return isCovered(measured, by: overlapping, of: candidates, atLeast: partCoverageToDropOutline) == false
        }
    }

    /// Whether at least `share` of the candidate's footprint (exterior minus
    /// courtyards) lies inside the covers, measured on low-discrepancy
    /// samples over its bounds. The walk stops once the misses rule the
    /// answer out, so a volume that plainly stands out of its neighbours
    /// costs a handful of samples. The covers are named by their places in
    /// `pool`, so none is copied to be asked.
    private static func isCovered(_ candidate: MeasuredCandidate,
                                  by covers: [Int],
                                  of pool: [MeasuredCandidate],
                                  atLeast share: Float) -> Bool {
        let bounds = candidate.bounds
        let width = bounds.maxX - bounds.minX
        let height = bounds.maxY - bounds.minY
        guard width > 0, height > 0, candidate.area > 0, covers.isEmpty == false else { return false }
        // The common case needs no samples: a footprint standing wholly
        // inside one cover (a rooftop part in its building's outline).
        if covers.contains(where: { isWhollyInside(candidate, pool[$0]) }) {
            return true
        }
        // Cheap rejection first: a footprint mostly inside the covers lies,
        // up to a thin margin, inside the box around them. A neighbour whose
        // box merely touches this one fails here without a single sample.
        let margin = coverageBoundsMargin * max(width, height)
        let coverBounds = covers.dropFirst().reduce(pool[covers[0]].bounds) { $0.union(pool[$1].bounds) }
        guard bounds.minX >= coverBounds.minX - margin, bounds.maxX <= coverBounds.maxX + margin,
              bounds.minY >= coverBounds.minY - margin, bounds.maxY <= coverBounds.maxY + margin else {
            return false
        }
        // The expected number of samples inside the footprint sets how many
        // misses the share allows. A thin or holed footprint gets the finer
        // grid, so the estimate rests on enough samples.
        let fillRatio = min(1, candidate.area / (width * height))
        var total = coverageSampleCount
        if fillRatio * Float(total) < Float(minimumCoverageSamples) {
            total = denseCoverageSampleCount
        }
        let allowedMisses = Int(((1 - share) * fillRatio * Float(total)).rounded(.up))
        // Every prefix of the R2 sequence is spread over the whole box, so an
        // uncovered corner shows up in the first samples.
        var unitX: Float = 0.5
        var unitY: Float = 0.5
        var inside = 0
        var misses = 0
        for _ in 0..<total {
            unitX += r2StepX
            unitY += r2StepY
            unitX -= unitX.rounded(.down)
            unitY -= unitY.rounded(.down)
            let point = SIMD2<Float>(bounds.minX + unitX * width, bounds.minY + unitY * height)
            guard isInFootprint(point, of: candidate.candidate) else { continue }
            inside += 1
            // A cover's box first: most samples lie outside most covers,
            // and a ring is walked only for the ones they may be in.
            let isInACover = covers.contains {
                pool[$0].bounds.contains(point, margin: coverBoxMargin) && isInFootprint(point, of: pool[$0].candidate)
            }
            if isInACover == false {
                misses += 1
                if misses > allowedMisses {
                    return false
                }
            }
        }
        guard inside > 0 else { return false }
        return Float(inside - misses) >= share * Float(inside)
    }

    /// How far outside a cover's box a sample is still tested against its
    /// ring: `pointInRing` takes a point on an edge as inside, within a
    /// tolerance that grows as the edge gets shorter.
    private static let coverBoxMargin: Float = 1

    /// Every vertex of the candidate's exterior inside the cover's footprint
    /// (its exterior and none of its courtyards), and no courtyard of the
    /// cover reaching into the candidate. Exact for the convex and the
    /// gently concave footprints buildings have, and it only ever answers
    /// yes for a footprint that is inside.
    private static func isWhollyInside(_ candidate: MeasuredCandidate, _ cover: MeasuredCandidate) -> Bool {
        guard candidate.bounds.isInsideOrEqual(to: cover.bounds) else { return false }
        let exterior = candidate.candidate.clippedExterior
        guard exterior.allSatisfy({ isInFootprint($0, of: cover.candidate) }) else { return false }
        return cover.candidate.clippedInteriors.allSatisfy { courtyard in
            courtyard.contains { pointInRing($0, ring: exterior) } == false
        }
    }

    private static func isInFootprint(_ point: SIMD2<Float>, of candidate: BuildingExtrusionCandidate) -> Bool {
        pointInRing(point, ring: candidate.clippedExterior)
            && candidate.clippedInteriors.contains { pointInRing(point, ring: $0) } == false
    }

    /// Some sources (e.g. OpenMapTiles for St. Basil's Cathedral) emit a tall
    /// ground-level OUTER OUTLINE of a parts-modeled building without the usual
    /// `hide_3d` flag. Extruded as-is it becomes one solid box that engulfs the
    /// individually-heighted towers/domes inside it. Detect such an envelope - a
    /// base-0 candidate whose footprint encloses many stacked (base>0) parts from
    /// OTHER buildings - and clamp its top down, leaving a solid pedestal while
    /// the parts articulate everything above.
    ///
    /// Two kinds of buildings meet that footprint test, and only one may be
    /// clamped. A parts-modeled landmark (St. Basil's, the Kremlin towers) is a
    /// hull: its stacked parts top out AT its declared height - the outline's top
    /// IS the tallest part's tip. A real solid building decorated with rooftop
    /// parts (Moscow's Four Seasons block) is the opposite: its roof slabs and
    /// lanterns sit entirely ABOVE the outline's top. So a significant part
    /// wholly above the top vetoes the clamp, and otherwise the clamp level
    /// descends from the highest significant part down a chain of
    /// height-overlapping parts, stopping at the first vertical gap - a stray
    /// low canopy disconnected from the chain cannot drag the building down to
    /// its base. Tiny parts (chimneys, crosses, dormers) are ignored throughout:
    /// a footprint below `envelopeClampSignificanceRatio` of the envelope can
    /// neither veto nor stand in for removed walls.
    private static let envelopeClampSignificanceRatio: Float = 0.02
    /// Largest vertical gap allowed between parts of the chain, as a fraction of
    /// the envelope height: it smooths over height quantization in the data
    /// without letting the chain jump across a real void.
    private static let envelopeClampChainGapRatio: Float = 0.05

    private static func clampEnvelopes(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        let minEnclosedParts = 4
        guard candidates.count > minEnclosedParts else { return candidates }

        let baseEpsilon: Float = 0.5
        // Only stacked (base>0) parts can witness an envelope; base-0 candidates
        // never enclose themselves because the outer pass skips base>0 entries.
        let stackedIndices = candidates.indices.filter { candidates[$0].candidate.baseHeight > baseEpsilon }
        guard stackedIndices.count >= minEnclosedParts else { return candidates }

        return candidates.map { measured in
            let candidate = measured.candidate
            guard candidate.baseHeight <= baseEpsilon else { return measured }

            let chainTolerance = max(envelopeClampChainGapRatio * candidate.topHeight, 1)
            var enclosedSpans: [(base: Float, top: Float)] = []
            var hasSignificantPartAboveTop = false
            for other in stackedIndices {
                let part = candidates[other]
                guard part.candidate.buildingId != candidate.buildingId,
                      part.area >= envelopeClampSignificanceRatio * measured.area,
                      part.bounds.isInsideOrEqual(to: measured.bounds),
                      isRingContained(part.candidate.clippedExterior, in: candidate.clippedExterior) else {
                    continue
                }
                if part.candidate.baseHeight >= candidate.topHeight - chainTolerance {
                    hasSignificantPartAboveTop = true
                    break
                }
                enclosedSpans.append((part.candidate.baseHeight, part.candidate.topHeight))
            }

            guard hasSignificantPartAboveTop == false,
                  enclosedSpans.count >= minEnclosedParts,
                  var level = enclosedSpans.map(\.top).max() else { return measured }

            var descended = true
            while descended {
                descended = false
                for span in enclosedSpans where span.base < level && span.top + chainTolerance >= level {
                    level = span.base
                    descended = true
                }
            }

            let clampedTop = max(candidate.baseHeight, level)
            guard clampedTop < candidate.topHeight else { return measured }

            // A copy, so that everything else the candidate says stays: its
            // model, its tone, its quarter.
            var clamped = candidate
            clamped.topHeight = clampedTop
            return MeasuredCandidate(candidate: clamped,
                                     bounds: measured.bounds,
                                     area: measured.area)
        }
    }

    private static func deduplicate(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        var seen = Set<CandidateKey>()
        var unique: [MeasuredCandidate] = []
        unique.reserveCapacity(candidates.count)

        for measured in candidates {
            let key = CandidateKey(candidate: measured.candidate)
            if seen.insert(key).inserted {
                unique.append(measured)
            }
        }

        return unique
    }

    private static func suppressNested(_ candidates: [MeasuredCandidate]) -> [MeasuredCandidate] {
        guard candidates.count > 1 else { return candidates }

        let sortedCandidates = candidates.sorted { lhs, rhs in
            if lhs.area != rhs.area {
                return lhs.area > rhs.area
            }
            if lhs.candidate.baseHeight != rhs.candidate.baseHeight {
                return lhs.candidate.baseHeight < rhs.candidate.baseHeight
            }
            return lhs.candidate.topHeight > rhs.candidate.topHeight
        }

        var kept: [MeasuredCandidate] = []
        kept.reserveCapacity(sortedCandidates.count)

        for measured in sortedCandidates {
            let isNested = kept.contains { container in
                measured.candidate.baseHeight >= container.candidate.baseHeight
                    && measured.candidate.topHeight <= container.candidate.topHeight
                    && measured.bounds.isInsideOrEqual(to: container.bounds)
                    && isRingContained(measured.candidate.clippedExterior, in: container.candidate.clippedExterior)
            }
            if isNested == false {
                kept.append(measured)
            }
        }

        return kept
    }

    private static func polygonAreaMagnitude(_ ring: [SIMD2<Float>]) -> Float {
        guard ring.count >= 3 else { return 0 }
        var sum: Float = 0
        for index in 0..<ring.count {
            let next = (index + 1) % ring.count
            sum += ring[index].x * ring[next].y - ring[next].x * ring[index].y
        }
        return abs(sum) * 0.5
    }

    private static func isRingContained(_ ring: [SIMD2<Float>], in container: [SIMD2<Float>]) -> Bool {
        guard ring.isEmpty == false, container.count >= 3 else {
            return false
        }

        return ring.allSatisfy { point in
            pointInRing(point, ring: container)
        }
    }

    static func pointInRing(_ point: SIMD2<Float>, ring: [SIMD2<Float>]) -> Bool {
        guard ring.count >= 3 else { return false }

        let epsilon: Float = 0.001
        var isInside = false
        var previous = ring[ring.count - 1]
        for current in ring {
            if pointOnSegment(point, a: previous, b: current, epsilon: epsilon) {
                return true
            }

            // The crossing guard above already rejects edges with
            // previous.y == current.y, so the division is safe; clamping the
            // denominator would flip its sign for downward edges and turn the
            // whole test into a coin flip on concave rings.
            let intersects = ((current.y > point.y) != (previous.y > point.y))
                && (point.x < (previous.x - current.x) * (point.y - current.y) / (previous.y - current.y) + current.x)
            if intersects {
                isInside.toggle()
            }
            previous = current
        }

        return isInside
    }

    private static func pointOnSegment(_ point: SIMD2<Float>,
                                       a: SIMD2<Float>,
                                       b: SIMD2<Float>,
                                       epsilon: Float) -> Bool {
        let ab = b - a
        let ap = point - a
        let cross = abs(ab.x * ap.y - ab.y * ap.x)
        if cross > epsilon {
            return false
        }

        let dot = simd_dot(ap, ab)
        if dot < -epsilon {
            return false
        }

        let lengthSquared = simd_dot(ab, ab)
        if dot - lengthSquared > epsilon {
            return false
        }

        return true
    }

    private static func footprintBounds(_ ring: [SIMD2<Float>]) -> FootprintBounds {
        guard let first = ring.first else {
            return FootprintBounds(minX: 0, minY: 0, maxX: 0, maxY: 0)
        }

        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in ring.dropFirst() {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        return FootprintBounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// A uniform grid over tile space that finds the candidates whose boxes
    /// meet a given box, so the coverage passes compare a footprint with
    /// its neighbourhood instead of with every building of the tile.
    private struct BoundsGrid {
        private static let cellSize: Float = 256
        private var cells: [Int64: [(index: Int, bounds: FootprintBounds)]] = [:]

        var isEmpty: Bool {
            cells.isEmpty
        }

        mutating func insert(_ index: Int, bounds: FootprintBounds) {
            forEachCell(of: bounds) { cells[$0, default: []].append((index, bounds)) }
        }

        /// Every index whose box meets `bounds`, each once, in ascending
        /// order when the indices were inserted so. A cell of a city holds
        /// dozens of buildings and a box meets a few of them, so the boxes
        /// are compared here, before anything is sorted or handed back.
        func indices(near bounds: FootprintBounds) -> [Int] {
            var found: [Int] = []
            var cellCount = 0
            forEachCell(of: bounds) { key in
                cellCount += 1
                for stored in cells[key] ?? [] where stored.bounds.intersects(bounds) {
                    found.append(stored.index)
                }
            }
            // One cell holds an index once, in the order it was inserted.
            guard cellCount > 1, found.count > 1 else { return found }
            found.sort()
            var unique: [Int] = []
            unique.reserveCapacity(found.count)
            for index in found where unique.last != index {
                unique.append(index)
            }
            return unique
        }

        private func forEachCell(of bounds: FootprintBounds, _ body: (Int64) -> Void) {
            let minColumn = Int64((bounds.minX / Self.cellSize).rounded(.down))
            let maxColumn = Int64((bounds.maxX / Self.cellSize).rounded(.down))
            let minRow = Int64((bounds.minY / Self.cellSize).rounded(.down))
            let maxRow = Int64((bounds.maxY / Self.cellSize).rounded(.down))
            for row in minRow...maxRow {
                for column in minColumn...maxColumn {
                    body(row &* 1_000_003 &+ column)
                }
            }
        }
    }

    private struct FootprintBounds {
        let minX: Float
        let minY: Float
        let maxX: Float
        let maxY: Float

        func union(_ other: FootprintBounds) -> FootprintBounds {
            FootprintBounds(minX: min(minX, other.minX), minY: min(minY, other.minY),
                            maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
        }

        func intersects(_ other: FootprintBounds) -> Bool {
            minX <= other.maxX && maxX >= other.minX && minY <= other.maxY && maxY >= other.minY
        }

        func contains(_ point: SIMD2<Float>, margin: Float = 0) -> Bool {
            point.x >= minX - margin && point.x <= maxX + margin
                && point.y >= minY - margin && point.y <= maxY + margin
        }

        func isInsideOrEqual(to other: FootprintBounds) -> Bool {
            let epsilon: Float = 0.001
            return minX >= other.minX - epsilon
                && minY >= other.minY - epsilon
                && maxX <= other.maxX + epsilon
                && maxY <= other.maxY + epsilon
        }
    }

    private struct CandidateKey: Hashable {
        let buildingId: UInt64
        let footprintSignature: BuildingFootprintSignature
        let baseHeightBits: UInt32
        let topHeightBits: UInt32

        init(candidate: BuildingExtrusionCandidate) {
            self.buildingId = candidate.buildingId
            self.footprintSignature = candidate.footprintSignature
            self.baseHeightBits = candidate.baseHeight.bitPattern
            self.topHeightBits = candidate.topHeight.bitPattern
        }
    }
}
