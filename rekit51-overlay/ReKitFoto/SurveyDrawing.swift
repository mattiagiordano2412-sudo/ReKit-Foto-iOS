import Foundation

struct SurveyWall: Codable {
    var x1: Double
    var z1: Double
    var x2: Double
    var z2: Double

    var length: Double { hypot(x2 - x1, z2 - z1) }

    func transformed(scale: Double = 1, originX: Double = 0, originZ: Double = 0) -> SurveyWall {
        SurveyWall(x1: (x1 - originX) * scale, z1: (z1 - originZ) * scale,
                   x2: (x2 - originX) * scale, z2: (z2 - originZ) * scale)
    }

    func portion(_ start: Double, _ end: Double) -> SurveyWall {
        let length = max(0.000001, self.length)
        let ux = (x2 - x1) / length, uz = (z2 - z1) / length
        return .init(x1: x1 + ux * start, z1: z1 + uz * start, x2: x1 + ux * end, z2: z1 + uz * end)
    }

    func projection(of point: SurveyPoint) -> Double {
        ((point.x - x1) * (x2 - x1) + (point.z - z1) * (z2 - z1)) / max(0.000001, length)
    }

    func openingInterval(_ opening: SurveyWall) -> (start: Double, end: Double)? {
        let size = length
        guard size > 0.001 else { return nil }
        let dx = (x2 - x1) / size, dz = (z2 - z1) / size
        let ax = opening.x1 - x1, az = opening.z1 - z1
        let bx = opening.x2 - x1, bz = opening.z2 - z1
        guard abs(ax * dz - az * dx) <= 0.08, abs(bx * dz - bz * dx) <= 0.08 else { return nil }
        let a = ax * dx + az * dz, b = bx * dx + bz * dz
        guard abs(a - b) >= max(0.04, opening.length * 0.95) else { return nil }
        let start = max(0, min(a, b)), end = min(size, max(a, b))
        return end - start > 0.001 ? (start, end) : nil
    }

    func cut(at openings: [SurveyWall]) -> [SurveyWall] {
        let intervals = openings.compactMap(openingInterval).sorted { $0.start < $1.start }
        guard !intervals.isEmpty else { return [self] }
        let size = length
        var pieces: [SurveyWall] = []
        var position = 0.0
        for interval in intervals {
            if interval.start - position > 0.001 { pieces.append(portion(position, interval.start)) }
            position = max(position, interval.end)
        }
        if size - position > 0.001 { pieces.append(portion(position, size)) }
        return pieces
    }
}

extension SurveyWall {
    func perpendicularEnd(from start: SurveyPoint, toward point: SurveyPoint) -> SurveyPoint? {
        let size = length
        guard size.isFinite, size >= 0.09 else { return nil }
        let nx = -(z2 - z1) / size, nz = (x2 - x1) / size
        let distance = (point.x - start.x) * nx + (point.z - start.z) * nz
        return .init(x: start.x + nx * distance, z: start.z + nz * distance)
    }

    static func cornerJoin(_ a: SurveyWall, keepA: SurveyPoint, _ b: SurveyWall,
                           keepB: SurveyPoint) -> (SurveyWall, SurveyWall)? {
        let al = a.length, bl = b.length
        guard al >= 0.09, bl >= 0.09 else { return nil }
        let ax = (a.x2 - a.x1) / al, az = (a.z2 - a.z1) / al
        let bx = (b.x2 - b.x1) / bl, bz = (b.z2 - b.z1) / bl
        let determinant = ax * bz - az * bx
        guard abs(determinant) > 0.05 else { return nil }
        let t = ((b.x1 - a.x1) * bz - (b.z1 - a.z1) * bx) / determinant
        let x = a.x1 + t * ax, z = a.z1 + t * az

        func joined(_ wall: SurveyWall, keep: SurveyPoint, ux: Double, uz: Double) -> SurveyWall? {
            let fromCorner = (keep.x - x) * ux + (keep.z - z) * uz
            let length = wall.length
            let corner = (x - wall.x1) * ux + (z - wall.z1) * uz
            var result = wall
            if corner <= 0 || (corner < length && fromCorner > 0) {
                guard max(0, -corner) <= 100 else { return nil }
                result.x1 = x
                result.z1 = z
            } else {
                guard max(0, corner - length) <= 100 else { return nil }
                result.x2 = x
                result.z2 = z
            }
            return result.length >= 0.09 ? result : nil
        }
        guard let first = joined(a, keep: keepA, ux: ax, uz: az),
              let second = joined(b, keep: keepB, ux: bx, uz: bz) else { return nil }
        return (first, second)
    }

    static func alignment(on fixed: SurveyWall, moving: SurveyWall)
        -> (angle: Double, origin: SurveyPoint, destination: SurveyPoint)? {
        guard fixed.length > 0.09, moving.length > 0.09 else { return nil }
        let ux = (fixed.x2 - fixed.x1) / fixed.length, uz = (fixed.z2 - fixed.z1) / fixed.length
        let delta = atan2(uz, ux) - atan2(moving.z2 - moving.z1, moving.x2 - moving.x1)
        let angle = atan2(sin(2 * delta), cos(2 * delta)) / 2
        let origin = SurveyPoint(x: (moving.x1 + moving.x2) / 2, z: (moving.z1 + moving.z2) / 2)
        let along = (origin.x - fixed.x1) * ux + (origin.z - fixed.z1) * uz
        let destination = SurveyPoint(x: fixed.x1 + ux * along, z: fixed.z1 + uz * along)
        return (angle, origin, destination)
    }
}

struct SurveyWallFace {
    let interior: SurveyWall
    let outward: SurveyPoint
    let depth: Double
    var jointStart: SurveyPoint? = nil
    var jointEnd: SurveyPoint? = nil
    var closesStart = false
    var closesEnd = false

    func center(of piece: SurveyWall) -> SurveyPoint {
        .init(x: (piece.x1 + piece.x2) / 2 + outward.x * depth / 2,
              z: (piece.z1 + piece.z2) / 2 + outward.z * depth / 2)
    }

    func corners(of piece: SurveyWall) -> [SurveyPoint] {
        let a = SurveyPoint(x: piece.x1, z: piece.z1), b = SurveyPoint(x: piece.x2, z: piece.z2)
        func outer(_ point: SurveyPoint) -> SurveyPoint {
            .init(x: point.x + outward.x * depth, z: point.z + outward.z * depth)
        }
        let first = a.distance(to: .init(x: interior.x1, z: interior.z1)) < 0.001 ? jointStart : nil
        let last = b.distance(to: .init(x: interior.x2, z: interior.z2)) < 0.001 ? jointEnd : nil
        return [a, b, last ?? outer(b), first ?? outer(a)]
    }

    func outline(of piece: SurveyWall, hideStart: Bool = false, hideEnd: Bool = false) -> [SurveyWall] {
        let c = corners(of: piece)
        func edge(_ a: Int, _ b: Int) -> SurveyWall {
            .init(x1: c[a].x, z1: c[a].z, x2: c[b].x, z2: c[b].z)
        }
        var result = [edge(0, 1), edge(2, 3)]
        if !hideEnd && (!closesEnd || c[1].distance(to: .init(x: interior.x2, z: interior.z2)) >= 0.001) {
            result.append(edge(1, 2))
        }
        if !hideStart && (!closesStart || c[0].distance(to: .init(x: interior.x1, z: interior.z1)) >= 0.001) {
            result.append(edge(3, 0))
        }
        return result
    }

    static func build(walls: [SurveyWall], depths: [Double], sections: [Range<Int>] = [],
                      scannedAreas: [Int: Double] = [:]) -> [SurveyWallFace] {
        let count = walls.count
        let valid = sections.filter { $0.lowerBound >= 0 && $0.upperBound <= count && !$0.isEmpty }
        let ranges = valid.isEmpty ? [0..<count] : valid
        var faces = walls.enumerated().map { index, wall in
            let length = max(0.000001, wall.length)
            return SurveyWallFace(interior: wall,
                outward: .init(x: -(wall.z2 - wall.z1) / length, z: (wall.x2 - wall.x1) / length),
                depth: depths.indices.contains(index) ? depths[index] : 0.15)
        }
        for range in ranges {
            let edges = Array(walls[range])
            let polygon = scannedAreas[range.lowerBound].map { SurveyOutline.scannedRoomCorners(edges, area: $0) }
                ?? SurveyOutline.corners(edges)
            let points = polygon.isEmpty ? edges.flatMap { [SurveyPoint(x: $0.x1, z: $0.z1), SurveyPoint(x: $0.x2, z: $0.z2)] } : polygon
            let centerX = points.reduce(0.0) { $0 + $1.x } / Double(max(1, points.count))
            let centerZ = points.reduce(0.0) { $0 + $1.z } / Double(max(1, points.count))
            for index in range {
                let wall = walls[index], face = faces[index]
                let nx = face.outward.x, nz = face.outward.z
                let x = (wall.x1 + wall.x2) / 2, z = (wall.z1 + wall.z2) / 2
                let probe = min(0.08, wall.length / 8)
                let plus = SurveyOutline.contains(.init(x: x + nx * probe, z: z + nz * probe), in: polygon)
                let minus = SurveyOutline.contains(.init(x: x - nx * probe, z: z - nz * probe), in: polygon)
                if plus != minus ? plus : nx * (centerX - x) + nz * (centerZ - z) > 0 {
                    faces[index] = .init(interior: wall, outward: .init(x: -nx, z: -nz), depth: face.depth)
                }
            }
        }
        let owners = Dictionary(ranges.enumerated().flatMap { owner, range in range.map { ($0, owner) } },
                                uniquingKeysWith: { first, _ in first })
        func nearestEnd(of wall: SurveyWall, to point: SurveyPoint) -> SurveyPoint {
            let a = SurveyPoint(x: wall.x1, z: wall.z1), b = SurveyPoint(x: wall.x2, z: wall.z2)
            return a.distance(to: point) <= b.distance(to: point) ? a : b
        }
        func neighbors(at point: SurveyPoint, of index: Int) -> [Int] {
            let adjacent = walls.indices.filter { other in
                other != index && nearestEnd(of: walls[other], to: point).distance(to: point)
                    < (owners[index] == owners[other] ? 0.04 : 0.001)
            }
            let sameRoom = adjacent.filter { owners[$0] == owners[index] }
            return sameRoom.isEmpty ? adjacent : sameRoom
        }
        for index in walls.indices {
            let face = faces[index], wall = face.interior
            func joint(_ x: Double, _ z: Double) -> (point: SurveyPoint, closed: Bool)? {
                let point = SurveyPoint(x: x, z: z)
                let candidates = neighbors(at: point, of: index)
                guard candidates.count == 1, let other = candidates.first else { return nil }
                let neighbor = faces[other]
                let a = face.outward, b = neighbor.outward
                let determinant = a.x * b.z - a.z * b.x
                guard abs(determinant) > 0.05 else { return nil }
                let neighborDepth = neighbor.depth + (neighbor.interior.x1 - x) * b.x + (neighbor.interior.z1 - z) * b.z
                let deltaX = (face.depth * b.z - neighborDepth * a.z) / determinant
                let deltaZ = (a.x * neighborDepth - b.x * face.depth) / determinant
                guard hypot(deltaX, deltaZ) <= 3 * max(face.depth, neighbor.depth) else { return nil }
                let endpoint = nearestEnd(of: neighbor.interior, to: point)
                let closed = point.distance(to: endpoint) < 0.001 && neighbors(at: endpoint, of: other) == [index]
                return (.init(x: x + deltaX, z: z + deltaZ), closed)
            }
            let start = joint(wall.x1, wall.z1), end = joint(wall.x2, wall.z2)
            faces[index].jointStart = start?.point
            faces[index].jointEnd = end?.point
            faces[index].closesStart = start?.closed == true
            faces[index].closesEnd = end?.closed == true
        }
        return faces
    }
}

struct SurveySharedWall {
    let first: Int
    let second: Int
    let firstSpan: ClosedRange<Double>
    let secondSpan: ClosedRange<Double>
    var coincident = false

    func other(than index: Int) -> Int? {
        if index == first { return second }
        return index == second ? first : nil
    }

    static func placement(moving: SurveyWallFace, fixed: SurveyWallFace, thickness: Double,
                          movingDoors: [SurveyWall], fixedDoors: [SurveyWall],
                          preservePositionAlongWall: Bool = false) -> (angle: Double, from: SurveyPoint, to: SurveyPoint) {
        let a = moving.outward, b = fixed.outward
        let angle = atan2(a.z * b.x - a.x * b.z, -a.x * b.x - a.z * b.z)
        func midpoint(_ wall: SurveyWall) -> SurveyPoint {
            .init(x: (wall.x1 + wall.x2) / 2, z: (wall.z1 + wall.z2) / 2)
        }
        let from = midpoint(moving.interior)
        let ux = (fixed.interior.x2 - fixed.interior.x1) / fixed.interior.length
        let uz = (fixed.interior.z2 - fixed.interior.z1) / fixed.interior.length
        let shift = fixed.interior.projection(of: from)
        let target = preservePositionAlongWall
            ? SurveyPoint(x: fixed.interior.x1 + ux * shift, z: fixed.interior.z1 + uz * shift)
            : midpoint(fixed.interior)
        let rotation = SurveyRoomPlacement.Pose(angle: angle, x: 0, z: 0)
        func offsets(_ doors: [SurveyWall], from origin: SurveyPoint, rotating: Bool) -> [(position: Double, width: Double)] {
            doors.map { door in
                let center = midpoint(door)
                let local = SurveyPoint(x: center.x - origin.x, z: center.z - origin.z)
                let point = rotating ? rotation.point(local) : local
                return (point.x * ux + point.z * uz, door.length)
            }
        }
        let source = offsets(movingDoors, from: from, rotating: true)
        let reference = offsets(fixedDoors, from: target, rotating: false)
        func compatible(_ a: Double, _ b: Double) -> Bool { min(a, b) >= 0.65 * max(a, b) }
        let proposals = source.flatMap { a in
            reference.filter { compatible(a.width, $0.width) }.map { $0.position - a.position }
        }
        var longitudinal = 0.0
        if source.count == 1, reference.count == 1 {
            longitudinal = proposals.first ?? 0
        } else {
            var best = 0
            for shift in proposals {
                var used = Set<Int>()
                for door in source {
                    if let neighbor = reference.indices.filter({
                        !used.contains($0) && compatible(door.width, reference[$0].width)
                            && abs(door.position + shift - reference[$0].position) <= 0.15
                    }).min(by: {
                        abs(door.position + shift - reference[$0].position) < abs(door.position + shift - reference[$1].position)
                    }) { used.insert(neighbor) }
                }
                if used.count > best || (used.count == best && abs(shift) < abs(longitudinal)) {
                    best = used.count
                    longitudinal = shift
                }
            }
            if best < 2 && abs(longitudinal) > 0.30 { longitudinal = 0 }
        }
        return (angle, from, .init(x: target.x + b.x * thickness + ux * longitudinal,
                                    z: target.z + b.z * thickness + uz * longitudinal))
    }

    static func find(in faces: [SurveyWallFace], sections: [Range<Int>], heights: [Double] = [],
                     scannedSections: Set<Int> = [], editedThickness: Set<Int> = [],
                     forRegistration: Bool = false) -> [Self] {
        guard sections.count > 1 else { return [] }
        let owners = Dictionary(sections.enumerated().flatMap { owner, range in range.map { ($0, owner) } },
                                uniquingKeysWith: { first, _ in first })
        var result: [Self] = []
        for i in faces.indices {
            guard let owner = owners[i] else { continue }
            let a = faces[i], wall = a.interior
            for j in faces.indices.dropFirst(i + 1) {
                guard let other = owners[j], owner != other else { continue }
                let b = faces[j], peer = b.interior
                let opposed = a.outward.x * b.outward.x + a.outward.z * b.outward.z
                guard opposed < -0.985, let span = overlap(of: peer, on: wall),
                      let peerSpan = overlap(of: wall, on: peer) else { continue }
                let distance = (peer.x1 - wall.x1) * a.outward.x + (peer.z1 - wall.z1) * a.outward.z
                let farDistance = (peer.x2 - wall.x1) * a.outward.x + (peer.z2 - wall.z1) * a.outward.z
                let scannedPair = scannedSections.contains(sections[owner].lowerBound)
                    && scannedSections.contains(sections[other].lowerBound)
                let physicalJoin = !scannedPair || (editedThickness.contains(i) && editedThickness.contains(j))
                let exact = physicalJoin && opposed < -0.999 && abs(a.depth - b.depth) <= 0.008 && distance > 0.005
                    && abs(distance - a.depth) <= 0.008 && abs(farDistance - a.depth) <= 0.008
                let onSameLine = opposed < -0.99999 && max(abs(distance), abs(farDistance)) <= 0.002
                if !exact && !onSameLine {
                    guard scannedPair && forRegistration else { continue }
                    let length = min(wall.length, peer.length)
                    let coverage = min(span.upperBound - span.lowerBound, peerSpan.upperBound - peerSpan.lowerBound)
                    let near = distance + (farDistance - distance) * peerSpan.lowerBound / peer.length
                    let far = distance + (farDistance - distance) * peerSpan.upperBound / peer.length
                    guard coverage >= max(0.18, length * 0.5), abs(far - near) <= 0.10,
                          (-0.20...0.22).contains(near), (-0.20...0.22).contains(far) else { continue }
                }
                let heightA = heights.indices.contains(i) ? heights[i] : 0
                let heightB = heights.indices.contains(j) ? heights[j] : 0
                let keepPeer = exact ? heightB > heightA + 0.001 : peer.length > wall.length
                if keepPeer {
                    result.append(.init(first: j, second: i, firstSpan: peerSpan,
                                        secondSpan: span, coincident: !exact))
                } else {
                    result.append(.init(first: i, second: j, firstSpan: span,
                                        secondSpan: peerSpan, coincident: !exact))
                }
            }
        }
        return result
    }

    private static func overlap(of edge: SurveyWall, on axis: SurveyWall) -> ClosedRange<Double>? {
        let a = axis.projection(of: .init(x: edge.x1, z: edge.z1))
        let b = axis.projection(of: .init(x: edge.x2, z: edge.z2))
        let start = max(0, min(a, b)), end = min(axis.length, max(a, b))
        return end - start >= 0.05 ? start...end : nil
    }
}

struct SurveyWallPresentation {
    let faces: [SurveyWallFace]
    let shared: [SurveySharedWall]
    let openings: [SurveyWall]
    let entries: [SurveyOpening]
    let doorCopies: [UUID: Set<UUID>]

    init(faces: [SurveyWallFace], shared: [SurveySharedWall], openings: [SurveyWall], entries: [SurveyOpening]) {
        self.faces = faces
        self.shared = shared
        guard !shared.isEmpty else {
            self.openings = openings
            self.entries = entries
            self.doorCopies = [:]
            return
        }
        let walls = faces.map(\.interior)
        func primary(for cut: SurveyWall, on index: Int) -> Int {
            var current = index
            var visited: Set<Int> = [index]
            while let target = shared.first(where: { link in
                guard link.second == current, !visited.contains(link.first) else { return false }
                let wall = walls[current]
                let a = wall.projection(of: .init(x: cut.x1, z: cut.z1))
                let b = wall.projection(of: .init(x: cut.x2, z: cut.z2))
                let tolerance = 0.002
                return min(a, b) >= link.secondSpan.lowerBound - tolerance
                    && max(a, b) <= link.secondSpan.upperBound + tolerance
                    && link.secondSpan.contains((a + b) / 2)
            })?.first {
                visited.insert(target)
                current = target
            }
            return current
        }
        func midpointError(_ cut: SurveyWall, wall: SurveyWall) -> Double {
            let length = wall.length
            return abs(((cut.x1 + cut.x2) / 2 - wall.x1) * (wall.z2 - wall.z1)
                    - ((cut.z1 + cut.z2) / 2 - wall.z1) * (wall.x2 - wall.x1)) / max(0.000001, length)
        }
        func sameDoor(_ a: SurveyOpening, _ b: SurveyOpening) -> Bool {
            guard a.wallIndex == b.wallIndex, a.kind.isDoor, b.kind.isDoor else { return false }
            let shorter = min(a.width, b.width)
            return shorter >= 0.65 * max(a.width, b.width)
                && abs(a.offset + a.width / 2 - b.offset - b.width / 2) <= min(0.30, shorter * 0.34)
        }
        let symbols = entries.compactMap { entry in entry.symbol(in: walls).map { (entry, $0.cut) } }
        var rendered: [(entry: SurveyOpening, original: Int)] = []
        var copies: [UUID: Set<UUID>] = [:]
        // Keep the host-side door when both scans created a door at the same passage.
        let placed = symbols.map { entry, cut in (entry, cut, primary(for: cut, on: entry.wallIndex)) }
        for (entry, cut, target) in placed.sorted(by: {
            let a = $0.0.wallIndex, b = $1.0.wallIndex
            let keepsA = a == $0.2, keepsB = b == $1.2
            if keepsA != keepsB { return keepsA }
            return a == b ? $0.0.offset < $1.0.offset : a < b
        }) {
            var displayed = entry
            if target != entry.wallIndex {
                let wall = walls[target]
                let a = wall.projection(of: .init(x: cut.x1, z: cut.z1))
                let b = wall.projection(of: .init(x: cut.x2, z: cut.z2))
                displayed.wallIndex = target
                displayed.offset = max(0, min(a, b))
                displayed.width = min(wall.length, max(a, b)) - displayed.offset
                if a > b {
                    displayed.reverseHinge.toggle()
                    displayed.reverseSwing.toggle()
                }
            }
            if let index = rendered.firstIndex(where: { $0.original != entry.wallIndex && sameDoor($0.entry, displayed) }) {
                copies[rendered[index].entry.id, default: []].insert(entry.id)
                if rendered[index].entry.model == nil, let model = displayed.model, model.kind.isDoor {
                    model.apply(to: &rendered[index].entry, sill: nil)
                }
            } else {
                rendered.append((displayed, entry.wallIndex))
            }
        }
        let displayedEntries = rendered.map(\.entry)
        self.entries = displayedEntries
        self.doorCopies = copies
        let typedCuts = displayedEntries.compactMap { $0.symbol(in: walls)?.cut }
        let generic = openings.filter { cut in
            !symbols.contains { _, typed in
                midpointError(cut, wall: typed) < 0.005 && SurveyOpeningDetection.sameAperture(typed, cut)
            }
        }
        var projected: [SurveyWall] = []
        for cut in generic {
            let host = walls.indices.filter { walls[$0].openingInterval(cut) != nil }
                .min { midpointError(cut, wall: walls[$0]) < midpointError(cut, wall: walls[$1]) }
            var display = cut
            if let host {
                let target = primary(for: cut, on: host)
                if target != host {
                    let wall = walls[target]
                    let a = wall.projection(of: .init(x: cut.x1, z: cut.z1))
                    let b = wall.projection(of: .init(x: cut.x2, z: cut.z2))
                    display = wall.portion(max(0, min(a, b)), min(wall.length, max(a, b)))
                }
            }
            if !typedCuts.contains(where: { SurveyOpeningDetection.sameAperture($0, display) }),
               !projected.contains(where: { SurveyOpeningDetection.sameAperture($0, display) }) {
                projected.append(display)
            }
        }
        self.openings = projected + typedCuts
    }

    func openingIDs(includingCopiesOf ids: Set<UUID>) -> Set<UUID> {
        var result = ids
        for (primary, copies) in doorCopies where ids.contains(primary) || !ids.isDisjoint(with: copies) {
            result.insert(primary)
            result.formUnion(copies)
        }
        return result
    }

    func pieces(for index: Int, cuts: [SurveyWall]? = nil) -> [SurveyWall] {
        let wall = faces[index].interior
        return wall.cut(at: (cuts ?? openings) + hiddenSpans(on: index))
    }

    func hasVisibleSpan(_ index: Int) -> Bool {
        !pieces(for: index, cuts: []).isEmpty
    }

    private func hiddenSpans(on index: Int) -> [SurveyWall] {
        let wall = faces[index].interior
        return shared.filter { $0.second == index }.map { wall.portion($0.secondSpan.lowerBound, $0.secondSpan.upperBound) }
    }

    func outline(of piece: SurveyWall, on index: Int) -> [SurveyWall] {
        let face = faces[index]
        func continues(at point: SurveyPoint, sign: Double) -> Bool {
            let a = face.interior
            let position = a.projection(of: point)
            for link in shared {
                guard let other = link.other(than: index) else { continue }
                let span = index == link.first ? link.firstSpan : link.secondSpan
                guard abs(position - span.lowerBound) <= 0.002 || abs(position - span.upperBound) <= 0.002 else { continue }
                let test = a.portion(position + sign * 0.003, position + sign * 0.003)
                let b = faces[other].interior
                let projected = b.projection(of: .init(x: test.x1, z: test.z1))
                if projected > 0, projected < b.length { return true }
            }
            return false
        }
        return face.outline(of: piece, hideStart: continues(at: .init(x: piece.x1, z: piece.z1), sign: -1),
                            hideEnd: continues(at: .init(x: piece.x2, z: piece.z2), sign: 1))
    }
}

enum SurveyObjectGroup: String, Codable, CaseIterable, Identifiable {
    case furniture, fixtures, appliances, other
    var id: Self { self }
    var title: String {
        switch self {
        case .furniture: return "Arredi"
        case .fixtures: return "Sanitari"
        case .appliances: return "Elettrodomestici"
        case .other: return "Altri oggetti"
        }
    }
}

struct SurveyWallQuote: Identifiable {
    enum Kind: Hashable { case angle, distance }
    let kind: Kind
    let wall: Int
    let reference: Int
    let pivot: SurveyPoint
    let label: SurveyPoint
    let value: Double
    let direction: Double
    var wallAnchor: SurveyPoint? = nil
    var referenceAnchor: SurveyPoint? = nil
    var id: String { "\(kind)-\(wall)-\(reference)" }

    static func angles(walls: [SurveyWall], sections: [Range<Int>], selected: Int?,
                       faces: [SurveyWallFace] = []) -> [Self] {
        let covered = Set(sections.flatMap { $0 })
        let hasUnassigned = walls.indices.contains { !covered.contains($0) }
        let ranges = sections.isEmpty ? [walls.indices] : sections + (hasUnassigned ? [walls.indices] : [])
        var quotes: [Self] = []
        for (index, range) in ranges.enumerated() {
            let supplemental = !sections.isEmpty && index >= sections.count
            let polygon = supplemental ? [] : SurveyOutline.corners(Array(walls[range]))
            for i in range where selected == nil || selected == i {
                let a = walls[i]
                guard a.length > 0.05 else { continue }
                for j in range where j != i && (selected != nil || j > i) {
                    if supplemental && covered.contains(i) && covered.contains(j) { continue }
                    let b = walls[j]
                    guard b.length > 0.05 else { continue }
                    let ends = [SurveyPoint(x: a.x1, z: a.z1), SurveyPoint(x: a.x2, z: a.z2)]
                    let other = [SurveyPoint(x: b.x1, z: b.z1), SurveyPoint(x: b.x2, z: b.z2)]
                    let aCorners = faces.indices.contains(i) ? faces[i].corners(of: a) : []
                    let bCorners = faces.indices.contains(j) ? faces[j].corners(of: b) : []
                    func touches(_ k: Int, _ l: Int) -> Bool {
                        if ends[k].distance(to: other[l]) < 0.08 { return true }
                        guard supplemental || sections.isEmpty else { return false }
                        return (bCorners.count == 4 && ends[k].distance(to: bCorners[3 - l]) < 0.004)
                            || (aCorners.count == 4 && other[l].distance(to: aCorners[3 - k]) < 0.004)
                    }
                    guard let k = ends.indices.first(where: { k in other.indices.contains { touches(k, $0) } }),
                          let l = other.indices.first(where: { touches(k, $0) }) else { continue }
                    let p = ends[k], q = ends[1 - k], r = other[1 - l], o = other[l]
                    let start = atan2(r.z - o.z, r.x - o.x)
                    let delta = atan2(q.z - p.z, q.x - p.x) - start
                    var sweep = atan2(sin(delta), cos(delta))
                    guard abs(sweep) > 0.017, abs(sweep) < .pi - 0.017 else { continue }
                    let radius = min(0.42, min(a.length, b.length) * 0.28)
                    func label(_ angle: Double) -> SurveyPoint {
                        .init(x: p.x + radius * cos(angle), z: p.z + radius * sin(angle))
                    }
                    if polygon.count >= 3, !SurveyOutline.contains(label(start + sweep / 2), in: polygon) {
                        sweep -= sweep > 0 ? 2 * .pi : -2 * .pi
                    }
                    quotes.append(.init(kind: .angle, wall: i, reference: j, pivot: p,
                                        label: label(start + sweep / 2), value: abs(sweep) * 180 / .pi,
                                        direction: sweep > 0 ? 1 : -1))
                }
            }
        }
        return quotes
    }

    static func distances(walls: [SurveyWall], selected: Int, range: Range<Int>,
                          movingRoomCenter: SurveyPoint? = nil) -> [Self] {
        let wall = walls[selected]
        guard wall.length > 0.09 else { return [] }
        let ux = (wall.x2 - wall.x1) / wall.length, uz = (wall.z2 - wall.z1) / wall.length
        var quotes: [Self] = []
        for j in range where j != selected {
            let reference = walls[j]
            let dx = reference.x2 - reference.x1, dz = reference.z2 - reference.z1
            guard reference.length > 0.09, abs(ux * dz - uz * dx) / reference.length < 0.035 else { continue }
            let along = (reference.x1 - wall.x1) * ux + (reference.z1 - wall.z1) * uz
            let end = along + dx * ux + dz * uz
            let lo = max(0, min(along, end)), hi = min(wall.length, max(along, end))
            guard hi - lo > 0.09 || movingRoomCenter != nil else { continue }
            let t = (lo + hi) / 2
            let pivot = SurveyPoint(x: wall.x1 + t * ux, z: wall.z1 + t * uz)
            let fraction = (t - along) / (end - along)
            let fixed = SurveyPoint(x: reference.x1 + fraction * dx, z: reference.z1 + fraction * dz)
            let gap = (fixed.x - pivot.x) * -uz + (fixed.z - pivot.z) * ux
            guard abs(gap) > 0.08 || movingRoomCenter != nil else { continue }
            let interior = movingRoomCenter.map { ($0.x - pivot.x) * -uz + ($0.z - pivot.z) * ux } ?? 0
            let side: Double = abs(gap) > 0.001 ? (gap > 0 ? 1 : -1) : (interior >= 0 ? -1 : 1)
            var quote = Self(kind: .distance, wall: selected, reference: j, pivot: pivot,
                             label: fixed, value: abs(gap), direction: side)
            if hi < lo {
                let edge = min(wall.length, max(0, t))
                let ref = min(1, max(0, fraction))
                quote.wallAnchor = .init(x: wall.x1 + edge * ux, z: wall.z1 + edge * uz)
                quote.referenceAnchor = .init(x: reference.x1 + ref * dx, z: reference.z1 + ref * dz)
            }
            quotes.append(quote)
        }
        return quotes
    }
}

struct SurveyFurniture: Codable, Identifiable {
    let id: UUID
    let name: String
    var roomIndex: Int
    var outline: [SurveyWall]
    var heightM: Double?
    var group: SurveyObjectGroup?
    var confidence: String?
    var fixture: SurveyFixture?
    var facePhotos: [String: Data]?
    var baseM: Double?
    var libraryModel: SurveyFurnitureModel?
    var personalModelID: UUID?
    var importedModelID: UUID? = nil
    var modelFileID: UUID? { importedModelID ?? personalModelID }
    var bundledModel: SurveyBundledFurniture? = nil
    var mirrored: Bool? = nil

    var center: SurveyPoint {
        let count = Double(max(1, outline.count))
        return .init(x: outline.reduce(0) { $0 + $1.x1 } / count, z: outline.reduce(0) { $0 + $1.z1 } / count)
    }

    var angle: Double {
        outline.first.map { atan2($0.z2 - $0.z1, $0.x2 - $0.x1) } ?? 0
    }

    func rotated(by radians: Double) -> SurveyFurniture {
        let pivot = center
        let c = cos(radians), s = sin(radians)
        func rotate(_ x: Double, _ z: Double) -> SurveyPoint {
            .init(x: pivot.x + (x - pivot.x) * c - (z - pivot.z) * s,
                  z: pivot.z + (x - pivot.x) * s + (z - pivot.z) * c)
        }
        var copy = self
        copy.outline = outline.map { wall in
            let a = rotate(wall.x1, wall.z1), b = rotate(wall.x2, wall.z2)
            return .init(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        return copy
    }

    var planDetails: [SurveyWall] {
        guard modelFileID == nil, bundledModel == nil, outline.count == 4, let front = outline.first else { return [] }
        let w = front.length, d = outline[1].length, c = cos(angle), s = sin(angle)
        let middle = center
        var traces: [[SurveyPoint]] = []
        func point(_ x: Double, _ z: Double) -> SurveyPoint { .init(x: x, z: z) }
        func square(_ x: Double, _ z: Double, _ otherX: Double, _ otherZ: Double) -> [SurveyPoint] {
            [point(x, z), point(otherX, z), point(otherX, otherZ), point(x, otherZ), point(x, z)]
        }
        func oval(_ x: Double, _ z: Double, _ rx: Double, _ rz: Double) -> [SurveyPoint] {
            (0...20).map { step in
                let t = Double(step) * .pi / 10
                return point(x + cos(t) * rx, z + sin(t) * rz)
            }
        }
        if let fixture = fixture ?? (category == .fixtures ? SurveyFixture.allCases.first {
            name.localizedCaseInsensitiveContains($0.rawValue)
        } : nil) {
            switch fixture {
            case .wc: traces = [square(-0.42, -0.44, 0.42, -0.21), oval(0, 0.12, 0.35, 0.30)]
            case .bidet, .basin: traces = [oval(0, 0.06, 0.36, 0.31), oval(0, -0.34, 0.045, 0.04)]
            case .tub: traces = [oval(0, 0, 0.42, 0.36), oval(-0.28, 0, 0.022, 0.045)]
            case .shower: traces = [square(-0.43, -0.43, 0.43, 0.43), oval(0.16, -0.19, 0.06, 0.06)]
            }
        } else if let model = libraryModel ?? SurveyFurnitureModel.match(name) {
            switch model {
            case .bed: traces = [square(-0.41, -0.43, -0.04, -0.24), square(0.04, -0.43, 0.41, -0.24),
                                 [point(-0.46, -0.12), point(0.46, -0.12)]]
            case .sofa, .armchair, .sectional:
                let front = model == .sectional ? -0.02 : 0.40
                traces = [square(-0.35, -0.30, 0.35, front)]
                if model == .sectional { traces.append(square(0.17, 0.04, 0.46, 0.44)) }
            case .chair: traces = [[point(-0.45, -0.31), point(0.45, -0.31)]]
            case .radiator, .towelRail:
                traces = (1..<8).map { step in
                    let x = Double(step) / 8 - 0.5
                    return [point(x, -0.42), point(x, 0.42)]
                }
            case .desk: traces = [square(0.18, -0.43, 0.42, 0.41)]
            case .nightstand, .bookcase, .cabinet: traces = [[point(-0.42, 0.36), point(0.42, 0.36)]]
            case .table, .bench: break
            }
        }
        return traces.flatMap { trace in
            let points = trace.map {
                let x = $0.x * w * (mirrored == true ? -1 : 1), z = $0.z * d
                return SurveyPoint(x: middle.x + x * c - z * s, z: middle.z + x * s + z * c)
            }
            return zip(points, points.dropFirst()).map {
                SurveyWall(x1: $0.0.x, z1: $0.0.z, x2: $0.1.x, z2: $0.1.z)
            }
        }
    }

    var footprint: [SurveyWall] {
        guard modelFileID == nil, bundledModel == nil, (libraryModel ?? SurveyFurnitureModel.match(name)) == .sectional,
              outline.count == 4 else { return outline }
        let front = outline[0], width = front.length, depth = outline[1].length
        let pivot = center, c = cos(angle), s = sin(angle)
        let points = [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (0.14, 0.5), (0.14, 0.02), (-0.5, 0.02)].map {
            let x = $0.0 * width * (mirrored == true ? -1 : 1), z = $0.1 * depth
            return SurveyPoint(x: pivot.x + x * c - z * s, z: pivot.z + x * s + z * c)
        }
        return points.indices.map { index in
            let a = points[index], b = points[(index + 1) % points.count]
            return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
    }
    var category: SurveyObjectGroup { group ?? .furniture }

    func transformed(scale: Double = 1, originX: Double = 0, originZ: Double = 0) -> SurveyFurniture {
        var copy = self
        copy.heightM = heightM.map { $0 * scale }
        copy.baseM = baseM.map { $0 * scale }
        copy.outline = outline.map { $0.transformed(scale: scale, originX: originX, originZ: originZ) }
        return copy
    }
}

enum SurveyFurnitureModel: String, Codable, CaseIterable, Identifiable {
    case table = "Tavolo", chair = "Sedia", sofa = "Divano", desk = "Scrivania", bed = "Letto"
    case armchair = "Poltrona", sectional = "Divano con penisola"
    case nightstand = "Comodino", bookcase = "Libreria", bench = "Panca"
    case radiator = "Termosifone", towelRail = "Termoarredo", cabinet = "Mobile"
    var id: Self { self }

    var size: (width: Double, depth: Double, height: Double) {
        switch self {
        case .table: return (1.60, 0.85, 0.75)
        case .chair: return (0.48, 0.55, 0.90)
        case .armchair: return (0.85, 0.90, 0.84)
        case .sofa: return (2.10, 0.92, 0.86)
        case .sectional: return (2.65, 1.68, 0.88)
        case .desk: return (1.40, 0.65, 0.75)
        case .bed: return (1.65, 2.10, 0.65)
        case .radiator: return (0.82, 0.12, 0.60)
        case .towelRail: return (0.48, 0.11, 1.20)
        case .cabinet: return (1.20, 0.55, 1.90)
        case .nightstand: return (0.52, 0.42, 0.53)
        case .bookcase: return (0.90, 0.31, 1.82)
        case .bench: return (1.24, 0.40, 0.46)
        }
    }

    static func match(_ name: String) -> SurveyFurnitureModel? {
        let value = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let keywords: [(Self, [String])] = [
            (.towelRail, ["termoarred", "scaldasalviette"]), (.radiator, ["termosifon", "radiator", "calorifer"]),
            (.desk, ["scrivani", "desk"]), (.table, ["tavol", "table"]), (.armchair, ["poltron", "armchair"]), (.chair, ["sedi", "chair"]),
            (.sectional, ["penisola", "chaise", "sectional"]), (.sofa, ["divan", "sofa"]), (.bed, ["lett", "bed"]), (.nightstand, ["comodin", "nightstand"]), (.bookcase, ["librer", "bookcase"]),
            (.bench, ["panca", "bench"]), (.cabinet, ["mobil", "armadi", "cabinet"])
        ]
        return keywords.first { _, terms in terms.contains { value.contains($0) } }?.0
    }
}

enum SurveyFixture: String, Codable, CaseIterable, Identifiable {
    case wc = "WC", bidet = "Bidet", basin = "Lavabo", shower = "Box doccia", tub = "Vasca"
    var id: Self { self }
    var size: (Double, Double, Double) {
        switch self {
        case .wc: return (0.38, 0.68, 0.80)
        case .bidet: return (0.36, 0.55, 0.42)
        case .basin: return (0.60, 0.48, 0.85)
        case .shower: return (0.90, 0.90, 2.00)
        case .tub: return (1.68, 0.76, 0.56)
        }
    }
}

enum SurveyBundledFurniture: String, Codable, CaseIterable, Identifiable {
    case desk
    case chairDesk
    case tableRound
    case chair
    case loungeSofa
    case loungeChair
    case bedDouble
    case bedSingle
    case sideTableDrawers
    case bookcaseOpen
    case cabinetTelevision
    case kitchenFridge
    case kitchenStove
    case bathroomSink
    case bathtub
    case toilet
    case shower

    var id: Self { self }

    var details: (name: String, size: (Double, Double, Double)) {
        switch self {
        case .desk: return ("Scrivania in legno", (1.4, 0.72, 0.75))
        case .chairDesk: return ("Sedia da ufficio", (0.63, 0.61, 1.05))
        case .tableRound: return ("Tavolo rotondo", (1.15, 1.15, 0.75))
        case .chair: return ("Sedia in legno", (0.46, 0.5, 0.88))
        case .loungeSofa: return ("Divano a tre posti", (2.18, 0.9, 0.9))
        case .loungeChair: return ("Poltrona imbottita", (0.9, 0.85, 0.9))
        case .bedDouble: return ("Letto matrimoniale", (1.7, 2.1, 0.95))
        case .bedSingle: return ("Letto singolo", (0.95, 2.05, 0.95))
        case .sideTableDrawers: return ("Comodino con cassetti", (0.58, 0.4, 0.55))
        case .bookcaseOpen: return ("Libreria a giorno", (0.8, 0.35, 1.85))
        case .cabinetTelevision: return ("Mobile TV basso", (1.55, 0.45, 0.56))
        case .kitchenFridge: return ("Frigorifero", (0.6, 0.65, 1.85))
        case .kitchenStove: return ("Cucina con forno", (0.6, 0.6, 0.9))
        case .bathroomSink: return ("Lavabo con colonna", (0.6, 0.48, 0.85))
        case .bathtub: return ("Vasca rettangolare", (1.7, 0.75, 0.56))
        case .toilet: return ("WC con cassetta", (0.39, 0.66, 0.8))
        case .shower: return ("Box doccia quadrato", (0.9, 0.9, 2.05))
        }
    }

    var category: String {
        switch self {
        case .bathroomSink, .bathtub, .toilet, .shower: return "Sanitari e docce"
        case .kitchenFridge, .kitchenStove: return "Cucina"
        default: return "Arredi"
        }
    }
}

enum SurveyCatalogItem: Codable, Hashable, Identifiable {
    case furniture(SurveyFurnitureModel), fixture(SurveyFixture), bundled(SurveyBundledFurniture)
    var id: Self { self }
    var name: String {
        switch self {
        case .furniture(let model): return model.rawValue
        case .fixture(let model): return model.rawValue
        case .bundled(let model): return model.details.name
        }
    }
    var category: String {
        switch self {
        case .fixture: return "Sanitari e docce"
        case .bundled(let model): return model.category
        case .furniture(.radiator), .furniture(.towelRail): return "Riscaldamento"
        default: return "Arredi"
        }
    }
    var size: (Double, Double, Double) {
        switch self {
        case .furniture(let model): return model.size
        case .fixture(let model): return model.size
        case .bundled(let model): return model.details.size
        }
    }

    static let sections = ["Arredi", "Cucina", "Sanitari e docce", "Riscaldamento"]
    static let all = SurveyFurnitureModel.allCases.map(Self.furniture) + SurveyFixture.allCases.map(Self.fixture)
        + SurveyBundledFurniture.allCases.map(Self.bundled)

    func make(room: Int, center: SurveyPoint, angle: Double = 0) -> SurveyFurniture? {
        guard var item = SurveyObjectPlacement.make(name: name, group: category == "Sanitari e docce" ? .fixtures : .furniture,
                  roomIndex: room, center: center, width: size.0, depth: size.1, angle: angle, height: size.2) else { return nil }
        switch self {
        case .furniture(let model): item.libraryModel = model
        case .fixture(let model): item.fixture = model
        case .bundled(let model): item.bundledModel = model
        }
        return item
    }
}

enum SurveyObjectPlacement {
    static func make(id: UUID = UUID(), name: String, group: SurveyObjectGroup, confidence: String? = nil,
                     roomIndex: Int, center: SurveyPoint, width: Double, depth: Double,
                     angle: Double, height: Double?) -> SurveyFurniture? {
        guard center.x.isFinite, center.z.isFinite, angle.isFinite,
              width.isFinite, depth.isFinite, width > 0.03, depth > 0.03 else { return nil }
        let corners = SurveySketch.rectangle(width: width, depth: depth).map { point in
            let x = point.x - width / 2, z = point.z - depth / 2
            return SurveyPoint(x: center.x + x * cos(angle) - z * sin(angle),
                               z: center.z + x * sin(angle) + z * cos(angle))
        }
        let outline = corners.indices.map { index in
            let a = corners[index], b = corners[(index + 1) % corners.count]
            return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        return .init(id: id, name: name, roomIndex: roomIndex, outline: outline,
                     heightM: height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                     group: group, confidence: confidence)
    }
}

struct SurveyGeometry: Codable {
    let walls: [SurveyWall]
    let openings: [SurveyWall]

    func transformed(scale: Double = 1, originX: Double = 0, originZ: Double = 0) -> SurveyGeometry {
        SurveyGeometry(
            walls: walls.map { $0.transformed(scale: scale, originX: originX, originZ: originZ) },
            openings: openings.map { $0.transformed(scale: scale, originX: originX, originZ: originZ) })
    }
}

struct SurveyRoomPlacement {
    let wallRange: Range<Int>
    let openingRange: Range<Int>
    let pose: Pose

    struct Pose {
        let angle: Double
        let x: Double
        let z: Double
        private let c: Double
        private let s: Double

        static let identity = Self(angle: 0, x: 0, z: 0)

        init(angle: Double, x: Double, z: Double) {
            self.angle = angle
            self.x = x
            self.z = z
            c = cos(angle)
            s = sin(angle)
        }

        var isIdentity: Bool { angle == 0 && x == 0 && z == 0 }

        func point(_ position: SurveyPoint) -> SurveyPoint {
            .init(x: c * position.x - s * position.z + x, z: s * position.x + c * position.z + z)
        }

        func wall(_ wall: SurveyWall) -> SurveyWall {
            let a = point(.init(x: wall.x1, z: wall.z1)), b = point(.init(x: wall.x2, z: wall.z2))
            return .init(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }

        func followed(by next: Self) -> Self {
            let origin = next.point(.init(x: x, z: z))
            return .init(angle: angle + next.angle, x: origin.x, z: origin.z)
        }
    }

    private struct Guide {
        let x: Double
        let z: Double
        let ux: Double
        let uz: Double
        let length: Double
        let heading: Double

        init?(_ wall: SurveyWall) {
            let length = wall.length
            guard length.isFinite, length >= 0.09 else { return nil }
            x = wall.x1
            z = wall.z1
            ux = (wall.x2 - x) / length
            uz = (wall.z2 - z) / length
            heading = atan2(uz, ux)
            self.length = length
        }

        func squaredGap(to point: SurveyPoint) -> Double {
            let dx = point.x - x, dz = point.z - z
            let along = min(length, max(0, dx * ux + dz * uz))
            let u = dx - along * ux, v = dz - along * uz
            return u * u + v * v
        }

        func isAcross(_ other: Guide) -> Bool {
            abs(ux * other.ux + uz * other.uz) < 0.55
        }
    }

    // Fit each room's rigid pose against the fused plan. Apertures help distinguish similarly shaped rooms.
    static func recover(walls: [SurveyWall], openings: [SurveyWall], rooms: [SurveySpace],
                        reference: SurveyGeometry) -> [Self]? {
        guard rooms.count > 1, reference.walls.count >= 4 else { return nil }
        let guides = reference.walls.compactMap(Guide.init)
        let apertures = reference.openings.compactMap(Guide.init)
        let anchors = Array(guides.filter { $0.length >= 0.60 }.sorted { $0.length > $1.length }.prefix(36))
        var wallStart = 0, openingStart = 0
        var placements: [Self] = []
        var footprints: [[SurveyPoint]] = []
        let identity = Pose.identity
        for room in rooms {
            guard room.wallStart == wallStart, room.wallCount >= 3, room.wallCount <= walls.count - wallStart,
                  room.openingStart == openingStart, let count = room.openingCount,
                  count >= 0, count <= openings.count - openingStart
            else { return nil }
            let wallRange = wallStart..<(wallStart + room.wallCount)
            let openingRange = openingStart..<(openingStart + count)
            let local = Array(walls[wallRange])
            let localGuides = local.compactMap(Guide.init)
            let localOpenings = openings[openingRange].compactMap(Guide.init)
            let pose: Pose
            if fit(localGuides, to: guides, using: identity, tolerance: 0.23) >= 0.82 {
                pose = identity
            } else {
                guard let match = recoveredPose(localGuides, localOpenings, anchors: anchors,
                                                guides: guides, openings: apertures)
                else { return nil }
                pose = match
            }
            let outline = SurveyOutline.scannedRoomCorners(local, area: room.areaM2)
            if !outline.isEmpty {
                let footprint = outline.map(pose.point)
                guard !footprints.contains(where: { overlaps(footprint, $0) }) else { return nil }
                footprints.append(footprint)
            }
            placements.append(.init(wallRange: wallRange, openingRange: openingRange, pose: pose))
            wallStart = wallRange.upperBound
            openingStart = openingRange.upperBound
        }
        guard wallStart == walls.count, openingStart == openings.count else { return nil }
        return placements
    }

    private static func recoveredPose(_ local: [Guide], _ localOpenings: [Guide], anchors: [Guide],
                                      guides: [Guide], openings: [Guide]) -> Pose? {
        struct Key: Hashable { let angle: Int; let x: Int; let z: Int }
        let longest = Array(local.filter { $0.length >= 0.60 }.sorted { $0.length > $1.length }.prefix(6))
        let hasOpenings = !localOpenings.isEmpty && !openings.isEmpty
        var tested: Set<Key> = []
        var candidates: [(pose: Pose, score: Double)] = []
        for (index, first) in longest.enumerated() {
            for second in longest.dropFirst(index + 1) where first.isAcross(second) {
                for a in anchors {
                    let delta = a.heading - first.heading
                    let angle = atan2(sin(2 * delta), cos(2 * delta)) / 2
                    guard abs(angle) <= 0.28 else { continue }
                    let rotation = Pose(angle: angle, x: 0, z: 0)
                    let p = rotation.point(.init(x: first.x, z: first.z))
                    let q = rotation.point(.init(x: second.x, z: second.z))
                    for b in anchors where a.isAcross(b) && abs(cos(b.heading - second.heading - angle)) >= 0.96 {
                        let u = -(a.x - p.x) * a.uz + (a.z - p.z) * a.ux
                        let v = -(b.x - q.x) * b.uz + (b.z - q.z) * b.ux
                        let determinant = a.ux * b.uz - a.uz * b.ux
                        let x = (u * b.ux - a.ux * v) / determinant
                        let z = (b.uz * u - a.uz * v) / determinant
                        guard abs(x) < 1000, abs(z) < 1000 else { continue }
                        let key = Key(angle: Int((angle * 500).rounded()), x: Int((x * 100).rounded()),
                                      z: Int((z * 100).rounded()))
                        guard tested.insert(key).inserted else { continue }
                        let pose = Pose(angle: angle, x: x, z: z)
                        let walls = fit(local, to: guides, using: pose, tolerance: 0.23)
                        guard walls >= 0.68 else { continue }
                        let score = hasOpenings
                            ? walls * 0.85 + fit(localOpenings, to: openings, using: pose, tolerance: 0.43) * 0.15
                            : walls
                        candidates.append((pose, score))
                    }
                }
            }
        }
        guard let best = candidates.max(by: { $0.score < $1.score }), best.score >= 0.76,
              let localCenter = local.first.map({ SurveyPoint(x: $0.x, z: $0.z) })
        else { return nil }
        let destination = best.pose.point(localCenter)
        guard !candidates.contains(where: {
            $0.score > best.score - 0.085 && $0.pose.point(localCenter).distance(to: destination) > 0.60
        }) else { return nil }
        return best.pose
    }

    private static func fit(_ local: [Guide], to reference: [Guide], using pose: Pose, tolerance: Double) -> Double {
        var score = 0.0, total = 0.0
        for edge in local {
            let near = reference.filter { abs(cos($0.heading - edge.heading - pose.angle)) >= 0.96 }
            total += edge.length
            for t in [0.1, 0.3, 0.5, 0.7, 0.9] {
                let point = pose.point(.init(x: edge.x + edge.ux * edge.length * t, z: edge.z + edge.uz * edge.length * t))
                let error = near.reduce(Double.infinity) { min($0, $1.squaredGap(to: point)) }
                score += exp(-error / (tolerance * tolerance)) * edge.length
            }
        }
        return total > 0 ? score / (5 * total) : 0
    }

    private static func overlaps(_ a: [SurveyPoint], _ b: [SurveyPoint]) -> Bool {
        func extent(_ polygon: [SurveyPoint]) -> (x: ClosedRange<Double>, z: ClosedRange<Double>, area: Double) {
            let x = polygon.map(\.x), z = polygon.map(\.z)
            let area = abs(polygon.indices.reduce(0.0) { sum, index in
                let next = (index + 1) % polygon.count
                return sum + x[index] * z[next] - x[next] * z[index]
            }) / 2
            return ((x.min() ?? 0)...(x.max() ?? 0), (z.min() ?? 0)...(z.max() ?? 0), area)
        }
        let first = extent(a), second = extent(b)
        let x = max(first.x.lowerBound, second.x.lowerBound), z = max(first.z.lowerBound, second.z.lowerBound)
        let width = min(first.x.upperBound, second.x.upperBound) - x
        let depth = min(first.z.upperBound, second.z.upperBound) - z
        guard width > 0, depth > 0, width * depth > 0.15 * min(first.area, second.area) else { return false }
        let grid = 10
        var hits = 0
        for i in 0..<grid {
            for j in 0..<grid {
                let p = SurveyPoint(x: x + (Double(i) + 0.5) * width / Double(grid),
                                    z: z + (Double(j) + 0.5) * depth / Double(grid))
                if SurveyOutline.contains(p, in: a) && SurveyOutline.contains(p, in: b) { hits += 1 }
            }
        }
        return Double(hits) * width * depth / Double(grid * grid) > 0.15 * min(first.area, second.area)
    }

    static func registeringSharedWalls(faces: [SurveyWallFace], sections: [Range<Int>],
                                       rooms: [SurveySpace], doors: [SurveyOpening], editedThickness: Set<Int>) -> [Pose]? {
        guard rooms.count == sections.count else { return nil }
        let walls = faces.map(\.interior)
        let scanned = Set(rooms.filter { $0.method == "roomplan-lidar" }.map(\.wallStart))
        let candidates = SurveySharedWall.find(in: faces, sections: sections, scannedSections: scanned,
                                               editedThickness: editedThickness, forRegistration: true)
        guard !candidates.isEmpty else { return nil }
        let owners = Dictionary(sections.enumerated().flatMap { owner, range in range.map { ($0, owner) } },
                                uniquingKeysWith: { first, _ in first })
        let cuts = Dictionary(grouping: doors.filter { $0.kind.isDoor }, by: \.wallIndex)
            .mapValues { $0.compactMap { $0.symbol(in: walls)?.cut } }
        let footprints = zip(rooms, sections).map { SurveyOutline.scannedRoomCorners(Array(walls[$1]), area: $0.areaM2) }
        func center(_ wall: SurveyWall) -> SurveyPoint {
            .init(x: (wall.x1 + wall.x2) / 2, z: (wall.z1 + wall.z2) / 2)
        }
        struct Connection {
            let wall: SurveySharedWall
            let a: Int
            let b: Int
            let doors: (SurveyWall, SurveyWall)?
            let coverage: Double
        }
        let connections = candidates.compactMap { wall -> Connection? in
            guard let a = owners[wall.first], let b = owners[wall.second] else { return nil }
            let matches = (cuts[wall.first] ?? []).flatMap { first in
                (cuts[wall.second] ?? []).filter { second in
                    min(first.length, second.length) >= 0.65 * max(first.length, second.length)
                        && center(first).distance(to: center(second)) <= 0.35
                }.map { (first, $0) }
            }
            let doors = matches.min { center($0.0).distance(to: center($0.1)) < center($1.0).distance(to: center($1.1)) }
            return .init(wall: wall, a: a, b: b, doors: doors,
                         coverage: wall.firstSpan.upperBound - wall.firstSpan.lowerBound)
        }.sorted {
            if $0.wall.coincident != $1.wall.coincident { return !$0.wall.coincident }
            if ($0.doors != nil) != ($1.doors != nil) { return $0.doors != nil }
            return $0.coverage > $1.coverage
        }
        let degree = Dictionary(grouping: connections.flatMap { [$0.a, $0.b] }, by: { $0 })
        var poses: [Int: Pose] = [:]
        var placed: [Int: [SurveyPoint]] = [:]
        var applied = false
        for root in rooms.indices.sorted(by: {
            let a = degree[$0]?.count ?? 0, b = degree[$1]?.count ?? 0
            return a == b ? $0 < $1 : a > b
        }) where poses[root] == nil {
            poses[root] = .identity
            placed[root] = footprints[root]
            while let next = connections.lazy.compactMap({ link -> (Int, Pose, [SurveyPoint])? in
                let keepFirst = poses[link.a] != nil
                guard keepFirst != (poses[link.b] != nil) else { return nil }
                let fixed = keepFirst ? link.a : link.b, moving = keepFirst ? link.b : link.a
                guard let reference = poses[fixed] else { return nil }
                var pose = reference
                if link.wall.coincident {
                    let a = keepFirst ? link.wall.first : link.wall.second
                    let b = keepFirst ? link.wall.second : link.wall.first
                    let doorA = link.doors.map { keepFirst ? $0.0 : $0.1 }
                    let doorB = link.doors.map { keepFirst ? $0.1 : $0.0 }
                    let join = SurveySharedWall.placement(moving: faces[b], fixed: faces[a], thickness: 0,
                        movingDoors: doorB.map { [$0] } ?? [], fixedDoors: doorA.map { [$0] } ?? [],
                        preservePositionAlongWall: true)
                    let origin = Pose(angle: join.angle, x: 0, z: 0).point(join.from)
                    pose = Pose(angle: join.angle, x: join.to.x - origin.x, z: join.to.z - origin.z).followed(by: reference)
                    guard abs(pose.angle) <= 0.21, pose.point(join.from).distance(to: join.from) <= 0.45 else { return nil }
                }
                let footprint = footprints[moving].map(pose.point)
                guard footprint.isEmpty || !placed.values.contains(where: { !$0.isEmpty && overlaps(footprint, $0) })
                else { return nil }
                return (moving, pose, footprint)
            }).first {
                poses[next.0] = next.1
                placed[next.0] = next.2
                applied = true
            }
        }
        return applied ? rooms.indices.map { poses[$0] ?? .identity } : nil
    }

    static func apply(_ placements: [Self], walls: inout [SurveyWall], openings: inout [SurveyWall],
                      furniture: inout [SurveyFurniture], meshes: inout [SurveyMesh]) {
        for (index, placement) in placements.enumerated() where !placement.pose.isIdentity {
            let pose = placement.pose
            for i in placement.wallRange { walls[i] = pose.wall(walls[i]) }
            for i in placement.openingRange { openings[i] = pose.wall(openings[i]) }
            for i in furniture.indices where furniture[i].roomIndex == index {
                furniture[i].outline = furniture[i].outline.map(pose.wall)
            }
            for i in meshes.indices where meshes[i].roomIndex == index {
                meshes[i] = meshes[i].transformed(to: (pose.x, 0, pose.z), angle: pose.angle)
            }
        }
    }
}

struct SurveyDraft: Identifiable {
    let id = UUID()
    let walls: [SurveyWall]
    var openings: [SurveyWall]
    let area: Double?
    let method: String
    var rooms: [SurveySpace] = []
    var furniture: [SurveyFurniture] = []
    var merged: SurveyGeometry?
    var specifiedOpenings: [SurveyOpening] = []
    var measuredWallHeights: [Int: Double]?
    var meshes: [SurveyMesh]?
    var floorTextures: [Int: SurveyFloorTexture]?
    var videos: [SurveyClip] = []
    var recoveredOpeningCount: Int? = nil
    var temporaryVideoFolder: URL?
    var mergedRoomPlacementVerified: Bool? = nil
}

struct SurveyFloorTexture: Codable {
    let image: Data
    let tileMeters: Double
}

enum SurveyFloorFinish: String, Codable, CaseIterable, Identifiable {
    case scanned, wood, marble

    var id: Self { self }

    var title: String {
        switch self {
        case .scanned: return "Pavimento rilevato"
        case .wood: return "Parquet"
        case .marble: return "Marmo"
        }
    }
}

enum SurveyLiveSoffits {
    struct Sample {
        let point: SIMD3<Float>
        let area: Float
    }

    struct Riser {
        let center: SIMD3<Float>
        let bottom: Float
        let top: Float
        var normal: SIMD3<Float>? = nil
    }

    struct Edge {
        let start: SIMD3<Float>
        let end: SIMD3<Float>
    }

    struct Result {
        let ceiling: Float?
        let profiles: Int
        let edges: [Edge]
        let cells: [[SIMD3<Float>]]
        let junctions: [Edge]
        let volumes: [SurveySoffit]
        fileprivate let undersideLevels: [Cell: [Float]]
        fileprivate let riserFaces: [Cell: [RiserFace]]
        fileprivate let angle: Float
        static let empty = Self(ceiling: nil, profiles: 0, edges: [], cells: [], junctions: [], volumes: [],
                                undersideLevels: [:], riserFaces: [:], angle: 0)

        func containsRiser(_ point: SIMD3<Float>, normal: SIMD3<Float>) -> Bool {
            guard abs(point.x) < 500, abs(point.z) < 500 else { return false }
            let point = SurveyLiveSoffits.rotated(point, by: -angle)
            let normal = SurveyLiveSoffits.rotated(normal, by: -angle)
            let key = SurveyLiveSoffits.cell(at: point)
            return riserFaces[key]?.contains(where: { face in
                guard point.y >= face.low - 0.035, point.y <= face.high + 0.035 else { return false }
                let horizontal = face.b - face.a
                let lengthSquared = horizontal.x * horizontal.x + horizontal.z * horizontal.z
                guard lengthSquared > 0 else { return false }
                let dot = abs(horizontal.z * normal.x - horizontal.x * normal.z) / sqrt(lengthSquared)
                guard dot >= 0.64 else { return false }
                let offset = point - face.a
                let t = min(1, max(0, (offset.x * horizontal.x + offset.z * horizontal.z) / lengthSquared))
                return hypot(offset.x - t * horizontal.x, offset.z - t * horizontal.z) <= 0.10
            }) == true
        }

        func containsUnderside(_ point: SIMD3<Float>) -> Bool {
            guard abs(point.x) < 500, abs(point.z) < 500 else { return false }
            let key = SurveyLiveSoffits.cell(at: SurveyLiveSoffits.rotated(point, by: -angle))
            return undersideLevels[key]?.contains(where: { abs($0 - point.y) < 0.075 }) == true
        }
    }

    fileprivate struct RiserFace {
        let a: SIMD3<Float>
        let b: SIMD3<Float>
        let low: Float
        let high: Float
    }

    fileprivate struct Cell: Hashable {
        let x: Int
        let z: Int
    }

    private static let horizontalStep: Float = 0.16

    private static func cell(at p: SIMD3<Float>) -> Cell {
        Cell(x: Int(floor(p.x / horizontalStep)), z: Int(floor(p.z / horizontalStep)))
    }

    private static func rotated(_ p: SIMD3<Float>, by angle: Float) -> SIMD3<Float> {
        let c = cos(angle), s = sin(angle)
        return SIMD3(p.x * c - p.z * s, p.y, p.x * s + p.z * c)
    }

    static func detect(_ samples: [Sample], risers: [Riser] = [], minimumHeight: Float, ceiling: Float?,
                       angle: Float = 0) -> Result {
        let verticalStep: Float = 0.065
        let candidates = samples.map { Sample(point: rotated($0.point, by: -angle), area: $0.area) }.filter {
            let p = $0.point
            return p.x.isFinite && p.y.isFinite && p.z.isFinite && abs(p.x) < 500 && abs(p.y) < 500 && abs(p.z) < 500
                && p.y >= minimumHeight && p.y < minimumHeight + 5 && $0.area.isFinite && $0.area > 0
        }
        let levels = Dictionary(grouping: candidates) { Int(($0.point.y / verticalStep).rounded()) }
        let supported = levels.keys.filter { level in
            guard let band = levels[level] else { return false }
            return band.count >= 5 && band.reduce(Float.zero) { $0 + $1.area } >= 0.24
        }
        let measured = supported.max().map { Float($0) * verticalStep }
        let top = [ceiling, measured].compactMap { $0 }.filter(\.isFinite).max()
        let horizontal = Dictionary(grouping: candidates, by: { cell(at: $0.point) })
        let vertical = Dictionary(grouping: risers.map {
            Riser(center: rotated($0.center, by: -angle), bottom: $0.bottom, top: $0.top,
                  normal: $0.normal.map { rotated($0, by: -angle) })
        }.filter {
            $0.center.x.isFinite && $0.center.z.isFinite && abs($0.center.x) < 500 && abs($0.center.z) < 500
        }, by: { cell(at: $0.center) })
        var edges: [Edge] = []
        var faces: [[SIMD3<Float>]] = []
        var junctions: [Edge] = []
        var volumes: [SurveySoffit] = []
        var undersideLevels: [Cell: [Float]] = [:]
        var riserFaces: [Cell: [RiserFace]] = [:]
        var profiles = 0
        var remaining = candidates

        // Seed each layer from its densest height band, joining samples across bin boundaries.
        while let seed = Dictionary(grouping: remaining, by: { Int(($0.point.y / verticalStep).rounded()) })
            .max(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }) {
            let level = Float(seed.key) * verticalStep
            let band = remaining.filter { abs($0.point.y - level) <= 0.048 }
            remaining.removeAll { abs($0.point.y - level) <= 0.048 }
            let cells = Dictionary(grouping: band, by: { cell(at: $0.point) })
            var unseen = Set(cells.keys)
            let sides = [(1, 0), (0, 1), (-1, 0), (0, -1)]
            for first in cells.keys.sorted(by: { ($0.x, $0.z) < ($1.x, $1.z) })
                where unseen.remove(first) != nil {
                var component = [first]
                var cursor = 0
                while cursor < component.count {
                    let cell = component[cursor]
                    cursor += 1
                    for (dx, dz) in sides {
                        let other = Cell(x: cell.x + dx, z: cell.z + dz)
                        if unseen.remove(other) != nil { component.append(other) }
                    }
                }
                let points = component.flatMap { cells[$0] ?? [] }
                let area = points.reduce(Float.zero) { $0 + $1.area }
                guard component.count >= 2, points.count >= 4, area >= 0.045 else { continue }
                let y = points.reduce(Float.zero) { $0 + $1.point.y } / Float(points.count)
                struct SideEvidence {
                    let bottom: Float
                    let sampledTop: Float
                    let ceiling: Float
                    let plane: Float
                }
                var confirmed: [Cell: [Int: SideEvidence]] = [:]
                for cell in component {
                    for (index, side) in sides.enumerated() {
                        let outside = Cell(x: cell.x + side.0, z: cell.z + side.1)
                        guard cells[outside] == nil else { continue }
                        let further = Cell(x: outside.x + side.0, z: outside.z + side.1)
                        let neighbors = (horizontal[outside] ?? []) + (horizontal[further] ?? [])
                        let upper = neighbors.filter { (0.060...0.95).contains($0.point.y - y) }
                        guard upper.count >= 2, upper.reduce(Float.zero, { $0 + $1.area }) >= 0.045 else { continue }
                        let upperY = upper.map { $0.point.y }.sorted()[upper.count / 2]
                        let risers = (vertical[cell] ?? []) + (vertical[outside] ?? [])
                        let observed = risers.filter { riser in
                            let normalMatch = riser.normal.map {
                                abs($0.x * Float(side.0) + $0.z * Float(side.1)) >= 0.63
                            } ?? true
                            return normalMatch && riser.bottom <= y + 0.09 && riser.bottom >= y - 0.14
                                && riser.top >= y + 0.035 && riser.top <= upperY + 0.12
                        }
                        guard let lowest = observed.map(\.bottom).min(), let highest = observed.map(\.top).max() else { continue }
                        let low = max(y - 0.04, lowest)
                        let high = min(upperY, highest)
                        guard high - low >= 0.03 else { continue }
                        let coordinates = observed.map { side.0 == 0 ? $0.center.z : $0.center.x }.sorted()
                        let plane = coordinates[coordinates.count / 2]
                        confirmed[cell, default: [:]][index] = SideEvidence(bottom: low, sampledTop: high,
                            ceiling: upperY, plane: plane)
                    }
                }
                guard confirmed.count >= 2 else { continue }
                // A riser must be supported along a run, rather than by one isolated vertical patch.
                let visible = Set(component.filter { cell in
                    (-2...2).contains { dx in
                        (-2...2).contains { dz in confirmed[Cell(x: cell.x + dx, z: cell.z + dz)] != nil }
                    }
                })
                let heights = confirmed.values.flatMap { $0.values.map(\.ceiling) }.sorted()
                if let volume = volume(for: visible, bottom: y, top: heights[heights.count / 2],
                                       angle: angle, level: seed.key, first: first) {
                    volumes.append(volume)
                }
                profiles += 1
                for cell in component where visible.contains(cell) {
                    undersideLevels[cell, default: []].append(y)
                    let x = Float(cell.x) * horizontalStep, z = Float(cell.z) * horizontalStep
                    let corners = [SIMD3(x + horizontalStep, y, z), SIMD3(x + horizontalStep, y, z + horizontalStep),
                                   SIMD3(x, y, z + horizontalStep), SIMD3(x, y, z)]
                    faces.append(corners)
                    for (index, side) in sides.enumerated() {
                        guard !visible.contains(Cell(x: cell.x + side.0, z: cell.z + side.1)) else { continue }
                        let a = corners[index], b = corners[(index + 1) % 4]
                        edges.append(.init(start: a, end: b))
                        if let evidence = confirmed[cell]?[index] {
                            func onSide(_ p: SIMD3<Float>, height: Float) -> SIMD3<Float> {
                                side.0 == 0 ? SIMD3(p.x, height, evidence.plane)
                                    : SIMD3(evidence.plane, height, p.z)
                            }
                            let lowerA = onSide(a, height: evidence.bottom), lowerB = onSide(b, height: evidence.bottom)
                            let upperA = onSide(a, height: evidence.ceiling), upperB = onSide(b, height: evidence.ceiling)
                            faces.append([lowerA, lowerB, upperB, upperA])
                            junctions.append(.init(start: upperA, end: upperB))
                            let face = RiserFace(a: lowerA, b: lowerB, low: evidence.bottom, high: evidence.sampledTop)
                            for dx in -1...1 {
                                for dz in -1...1 {
                                    riserFaces[Cell(x: cell.x + dx, z: cell.z + dz), default: []].append(face)
                                }
                            }
                        }
                    }
                }
            }
        }
        return .init(ceiling: top, profiles: profiles,
                     edges: edges.map { Edge(start: rotated($0.start, by: angle), end: rotated($0.end, by: angle)) },
                     cells: faces.map { $0.map { rotated($0, by: angle) } },
                     junctions: mergeJunctions(junctions).map { Edge(start: rotated($0.start, by: angle),
                                                                    end: rotated($0.end, by: angle)) },
                     volumes: volumes, undersideLevels: undersideLevels, riserFaces: riserFaces, angle: angle)
    }

    private static func volume(for occupied: Set<Cell>, bottom: Float, top: Float, angle: Float,
                               level: Int, first: Cell) -> SurveySoffit? {
        guard top - bottom >= 0.045, occupied.count >= 2,
              let x0 = occupied.map(\.x).min(), let x1 = occupied.map(\.x).max(),
              let z0 = occupied.map(\.z).min(), let z1 = occupied.map(\.z).max() else { return nil }
        func piece(_ left: Int, _ right: Int, _ front: Int, _ back: Int) -> SurveySoffit.FootprintPiece {
            let x = Float(left + right + 1) * horizontalStep / 2
            let z = Float(front + back + 1) * horizontalStep / 2
            let center = rotated(SIMD3(x, 0, z), by: angle)
            return .init(center: .init(x: Double(center.x), z: Double(center.z)),
                         width: Double(right - left + 1) * Double(horizontalStep),
                         depth: Double(back - front + 1) * Double(horizontalStep))
        }

        let bounds = piece(x0, x1, z0, z1)
        var available = occupied
        var pieces: [SurveySoffit.FootprintPiece] = []
        for cell in occupied.sorted(by: { ($0.z, $0.x) < ($1.z, $1.x) }) where available.contains(cell) {
            var right = cell.x, back = cell.z
            while available.contains(Cell(x: right + 1, z: cell.z)) { right += 1 }
            while (cell.x...right).allSatisfy({ available.contains(Cell(x: $0, z: back + 1)) }) { back += 1 }
            for z in cell.z...back {
                for x in cell.x...right { available.remove(Cell(x: x, z: z)) }
            }
            pieces.append(piece(cell.x, right, cell.z, back))
        }
        return SurveySoffit(id: "0:scan:\(level):\(first.x):\(first.z)", room: 0,
                            center: bounds.center, width: bounds.width, depth: bounds.depth,
                            angle: Double(angle), top: Double(top), bottom: Double(bottom), pieces: pieces)
    }

    private static func mergeJunctions(_ edges: [Edge]) -> [Edge] {
        struct Run {
            let horizontal: Bool
            var plane: Float
            var height: Float
            let start: Float
            var end: Float
            var weight: Float
        }
        let runs = edges.map { edge -> Run in
            let horizontal = abs(edge.end.x - edge.start.x) > abs(edge.end.z - edge.start.z)
            let a = horizontal ? edge.start.x : edge.start.z
            let b = horizontal ? edge.end.x : edge.end.z
            return Run(horizontal: horizontal, plane: horizontal ? edge.start.z : edge.start.x,
                       height: edge.start.y, start: min(a, b), end: max(a, b), weight: abs(b - a))
        }.sorted { $0.start < $1.start }
        var merged: [Run] = []
        for run in runs {
            if let index = merged.lastIndex(where: {
                $0.horizontal == run.horizontal && abs($0.plane - run.plane) <= 0.065
                    && abs($0.height - run.height) <= 0.055 && run.start <= $0.end + 0.18
            }) {
                var previous = merged[index]
                let total = previous.weight + run.weight
                previous.plane = (previous.plane * previous.weight + run.plane * run.weight) / total
                previous.height = (previous.height * previous.weight + run.height * run.weight) / total
                previous.weight = total
                previous.end = max(previous.end, run.end)
                merged[index] = previous
            } else { merged.append(run) }
        }
        return merged.map {
            let a = $0.horizontal ? SIMD3($0.start, $0.height, $0.plane) : SIMD3($0.plane, $0.height, $0.start)
            let b = $0.horizontal ? SIMD3($0.end, $0.height, $0.plane) : SIMD3($0.plane, $0.height, $0.end)
            return Edge(start: a, end: b)
        }
    }
}

struct SurveySoffit: Codable, Identifiable {
    let id: String
    let room: Int
    let center: SurveyPoint
    let width: Double
    let depth: Double
    let angle: Double
    let top: Double
    var bottom: Double
    var pieces: [FootprintPiece] = []

    struct FootprintPiece: Codable {
        let center: SurveyPoint
        let width: Double
        let depth: Double
    }

    var footprints: [[SurveyPoint]] {
        (pieces.isEmpty ? [FootprintPiece(center: center, width: width, depth: depth)] : pieces).map { item in
            SurveySketch.rectangle(width: item.width, depth: item.depth).map {
                let u = $0.x - item.width / 2, v = $0.z - item.depth / 2
                return .init(x: item.center.x + u * cos(angle) - v * sin(angle),
                             z: item.center.z + u * sin(angle) + v * cos(angle))
            }
        }
    }

    var footprint: [SurveyPoint] {
        SurveySketch.rectangle(width: width, depth: depth).map {
            let u = $0.x - width / 2, v = $0.z - depth / 2
            return .init(x: center.x + u * cos(angle) - v * sin(angle),
                         z: center.z + u * sin(angle) + v * cos(angle))
        }
    }
}

struct SurveyMesh: Codable {
    var colorFrameCount: Int?
    var referenceFrames: [Data]?
    var roomIndex: Int
    var parts: [Part]
    var soffitAxis: SurveyWall?
    var soffitVolumes: [SurveySoffit]?

    enum Surface: String, Codable, Hashable {
        case shell, furniture, ceiling, soffit, window, door
    }

    struct Part: Codable {
        var surface: Surface
        var objectID: UUID?
        var vertices: Data
        var normals: Data
        var colors: Data
        var indices: Data
        var vertexCount: Int { vertices.count / (3 * MemoryLayout<Float>.size) }
        var triangleCount: Int { indices.count / (3 * MemoryLayout<UInt32>.size) }

        var valid: Bool {
            vertexCount >= 3 && triangleCount >= 1 && vertices.count.isMultiple(of: 12)
                && normals.count == vertices.count && colors.count == vertexCount * 16
                && indices.count.isMultiple(of: 12)
        }

        init(surface: Surface, objectID: UUID? = nil, vertices: [Float], normals: [Float],
             colors: [Float], indices: [UInt32]) {
            self.surface = surface
            self.objectID = objectID
            self.vertices = vertices.withUnsafeBufferPointer { Data(buffer: $0) }
            self.normals = normals.withUnsafeBufferPointer { Data(buffer: $0) }
            self.colors = colors.withUnsafeBufferPointer { Data(buffer: $0) }
            self.indices = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        }

        static func floats(_ data: Data) -> [Float] {
            var values = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
            _ = values.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            return values
        }

        func indexValues() -> [UInt32] {
            var values = [UInt32](repeating: 0, count: indices.count / MemoryLayout<UInt32>.size)
            _ = values.withUnsafeMutableBytes { indices.copyBytes(to: $0) }
            return values
        }
    }

    var triangleCount: Int { parts.reduce(0) { $0 + $1.triangleCount } }

    static func ply(_ parts: [Part]) throws -> Data {
        let valid = parts.filter(\.valid)
        guard !valid.isEmpty else { throw SurveyError(message: "Nessuna mesh disponibile per questa selezione.") }
        let vertexCount = valid.reduce(0) { $0 + $1.vertexCount }
        let triangleCount = valid.reduce(0) { $0 + $1.triangleCount }
        guard vertexCount < Int(UInt32.max) else { throw SurveyError(message: "La mesh è troppo grande da esportare.") }
        let header = [
            "ply", "format binary_little_endian 1.0", "comment Unita metriche",
            "element vertex \(vertexCount)", "property float x", "property float y", "property float z",
            "property uchar red", "property uchar green", "property uchar blue",
            "element face \(triangleCount)", "property list uchar uint vertex_indices", "end_header", ""
        ].joined(separator: "\n")
        var output = Data(header.utf8)
        output.reserveCapacity(output.count + vertexCount * 15 + triangleCount * 13)
        func channel(_ value: Float) -> UInt8 {
            value.isFinite ? UInt8((min(1, max(0, value)) * 255).rounded()) : 0
        }
        for part in valid {
            let colors = Part.floats(part.colors)
            for i in 0..<part.vertexCount {
                output.append(part.vertices[(i * 12)..<(i * 12 + 12)])
                output.append(channel(colors[i * 4]))
                output.append(channel(colors[i * 4 + 1]))
                output.append(channel(colors[i * 4 + 2]))
            }
        }
        var offset: UInt32 = 0
        for part in valid {
            let indices = part.indexValues()
            for base in stride(from: 0, to: indices.count, by: 3) {
                output.append(3)
                for i in base..<(base + 3) {
                    guard Int(indices[i]) < part.vertexCount else { throw SurveyError(message: "Indice della mesh non valido.") }
                    var index = (offset + indices[i]).littleEndian
                    withUnsafeBytes(of: &index) { output.append(contentsOf: $0) }
                }
            }
            offset += UInt32(part.vertexCount)
        }
        return output
    }

    func transformed(scale: Double = 1, from: (Double, Double, Double) = (0, 0, 0),
                     to: (Double, Double, Double) = (0, 0, 0), angle: Double = 0) -> SurveyMesh {
        let c = Float(cos(angle)), s = Float(sin(angle)), factor = Float(scale)
        let origin = (Float(from.0), Float(from.1), Float(from.2))
        let target = (Float(to.0), Float(to.1), Float(to.2))
        var mesh = self
        if let axis = soffitAxis {
            func point(_ x: Double, _ z: Double) -> SurveyPoint {
                let x = x - from.0, z = z - from.2
                return .init(x: (x * cos(angle) - z * sin(angle)) * scale + to.0,
                             z: (x * sin(angle) + z * cos(angle)) * scale + to.2)
            }
            let a = point(axis.x1, axis.z1), b = point(axis.x2, axis.z2)
            mesh.soffitAxis = .init(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        mesh.soffitVolumes = soffitVolumes?.map { volume in
            func point(_ p: SurveyPoint) -> SurveyPoint {
                let x = p.x - from.0, z = p.z - from.2
                return .init(x: (x * cos(angle) - z * sin(angle)) * scale + to.0,
                             z: (x * sin(angle) + z * cos(angle)) * scale + to.2)
            }
            let pieces = volume.pieces.map {
                SurveySoffit.FootprintPiece(center: point($0.center), width: $0.width * scale, depth: $0.depth * scale)
            }
            return SurveySoffit(id: volume.id, room: volume.room, center: point(volume.center),
                width: volume.width * scale, depth: volume.depth * scale, angle: volume.angle + angle,
                top: (volume.top - from.1) * scale + to.1, bottom: (volume.bottom - from.1) * scale + to.1, pieces: pieces)
        }
        for i in mesh.parts.indices where mesh.parts[i].valid {
            var vertices = Part.floats(mesh.parts[i].vertices)
            var normals = Part.floats(mesh.parts[i].normals)
            for j in stride(from: 0, to: vertices.count, by: 3) {
                let x = vertices[j] - origin.0, z = vertices[j + 2] - origin.2
                vertices[j] = (x * c - z * s) * factor + target.0
                vertices[j + 1] = (vertices[j + 1] - origin.1) * factor + target.1
                vertices[j + 2] = (x * s + z * c) * factor + target.2
                let nx = normals[j], nz = normals[j + 2]
                normals[j] = nx * c - nz * s
                normals[j + 2] = nx * s + nz * c
            }
            mesh.parts[i].vertices = vertices.withUnsafeBufferPointer { Data(buffer: $0) }
            mesh.parts[i].normals = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        return mesh
    }
}

struct SurveyClip: Codable, Identifiable {
    let id: String
    let room: String
    var fileName: String { id + ".mp4" }
}

struct SurveySpace: Codable {
    var name: String
    var wallStart: Int
    var wallCount: Int
    let method: String
    var areaM2: Double?
    var openingStart: Int?
    var openingCount: Int?
    var raiTarget: Int?
    var heightM: Double?
    var wallThicknessM: Double?

    func scaled(_ factor: Double) -> SurveySpace {
        SurveySpace(name: name, wallStart: wallStart, wallCount: wallCount, method: method,
                    areaM2: areaM2.map { $0 * factor * factor }, openingStart: openingStart, openingCount: openingCount, raiTarget: raiTarget, heightM: heightM.map { $0 * factor }, wallThicknessM: wallThicknessM.map { $0 * factor })
    }

    func center(in walls: [SurveyWall]) -> (Double, Double)? {
        guard wallStart >= 0, wallCount > 0, wallStart <= walls.count, wallCount <= walls.count - wallStart else { return nil }
        let slice = walls[wallStart..<(wallStart + wallCount)]
        let x = slice.reduce(0.0) { $0 + ($1.x1 + $1.x2) / 2 } / Double(wallCount)
        let z = slice.reduce(0.0) { $0 + ($1.z1 + $1.z2) / 2 } / Double(wallCount)
        return (x, z)
    }
}

struct SurveyNote: Codable, Identifiable {
    var id = UUID()
    var roomIndex: Int?
    var text: String
}

struct SurveyEstimateItem: Codable, Identifiable {
    var id = UUID()
    var description: String
    var unit: String
    var quantity: Decimal
    var unitPrice: Decimal

    var subtotal: Decimal {
        var exact = quantity * unitPrice
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 2, .plain)
        return rounded
    }
}

struct SurveyRecord: Codable, Identifiable {
    struct Calibration: Codable {
        let wall: Int
        let meters: Double
        let capturedMeters: Double
        let factor: Double
    }
    let version: Int
    let id: String
    let projectId: String
    let name: String
    var walls: [SurveyWall]
    var openings: [SurveyWall]
    var areaM2: Double?
    let method: String
    let calibration: Calibration?
    var rooms: [SurveySpace]?
    var furniture: [SurveyFurniture]?
    var excludedFurniture: Set<UUID>?
    var merged: SurveyGeometry?
    var videos: [SurveyClip]?
    var specifiedOpenings: [SurveyOpening]?
    var isDraft: Bool?
    var includedSources: Set<String>?
    var notes: [SurveyNote]?
    var estimate: [SurveyEstimateItem]?
    var wallPhotos: [Int: Data]?
    var measuredWallHeights: [Int: Double]?
    var meshes: [SurveyMesh]?
    var floorTextures: [Int: SurveyFloorTexture]?
    var floorFinishes: [Int: SurveyFloorFinish]?
    var wallThicknesses: [Int: Double]?
    var editedWallHeights: [Int: Double]?
    var sectionHeight: Double?
    var showFullHeight: Bool?
    var dimensionOffsets: [String: Double]?
    var mergedRoomPlacementVerified: Bool? = nil
    var sharedRoomPlacementVerified: Bool? = nil

    func restoringMergedRoomPositions() -> SurveyRecord {
        guard method == "roomplan-lidar-house", let rooms, rooms.count > 1 else { return self }
        var result = self
        if mergedRoomPlacementVerified != true {
            guard let merged,
                  let positions = SurveyRoomPlacement.recover(walls: walls, openings: openings, rooms: rooms, reference: merged)
            else { return self }
            result.applyRoomPlacements(positions)
            result.mergedRoomPlacementVerified = true
        }
        if result.sharedRoomPlacementVerified != true {
            result.registerSharedWalls(rooms: rooms)
            result.sharedRoomPlacementVerified = true
        }
        return result
    }

    private mutating func applyRoomPlacements(_ placements: [SurveyRoomPlacement]) {
        var objects = furniture ?? [], roomMeshes = meshes ?? []
        SurveyRoomPlacement.apply(placements, walls: &walls, openings: &openings,
                                  furniture: &objects, meshes: &roomMeshes)
        if furniture != nil { furniture = objects }
        if meshes != nil { meshes = roomMeshes }
    }

    private mutating func registerSharedWalls(rooms: [SurveySpace]) {
        let sections = wallSections
        guard let poses = SurveyRoomPlacement.registeringSharedWalls(faces: wallFaces, sections: sections,
            rooms: rooms, doors: specifiedOpenings ?? [], editedThickness: Set((wallThicknesses ?? [:]).keys))
        else { return }
        let assigned = rooms.map { room -> Range<Int>? in
            guard let start = room.openingStart, let count = room.openingCount,
                  (0...openings.count).contains(start), (0...(openings.count - start)).contains(count) else { return nil }
            return start..<(start + count)
        }
        for index in openings.indices {
            let cut = openings[index]
            let owner = assigned.firstIndex { $0?.contains(index) == true } ?? sections.indices
                .compactMap { room -> (Int, Double)? in
                    let scores = sections[room].compactMap { wall -> Double? in
                        let host = walls[wall]
                        guard host.openingInterval(cut) != nil else { return nil }
                        let x = (cut.x1 + cut.x2) / 2 - host.x1, z = (cut.z1 + cut.z2) / 2 - host.z1
                        return abs(x * (host.z2 - host.z1) - z * (host.x2 - host.x1)) / host.length
                    }
                    return scores.min().map { (room, $0) }
                }.min { $0.1 < $1.1 }?.0
            if let owner { openings[index] = poses[owner].wall(cut) }
        }
        applyRoomPlacements(zip(sections, poses).map {
            .init(wallRange: $0, openingRange: 0..<0, pose: $1)
        })
        merged = nil
    }

    func wallDepth(_ index: Int) -> Double {
        if let value = wallThicknesses?[index], (0.02...2).contains(value) { return value }
        return rooms?.first { $0.wallStart >= 0 && $0.wallStart <= index && index - $0.wallStart < $0.wallCount }?.wallThicknessM ?? 0.15
    }

    var soffitHeights: [String: Double]?

    func soffits(in room: Int? = nil) -> [SurveySoffit] {
        struct Cell: Hashable {
            let u: Int
            let v: Int
            let level: Int
        }
        let grid = 0.16
        let byRoom = Dictionary(grouping: (meshes ?? []).filter { room == nil || $0.roomIndex == room }, by: \.roomIndex)
        return byRoom.keys.sorted().flatMap { roomIndex -> [SurveySoffit] in
            let spaces = rooms ?? []
            let indices: Range<Int>
            if spaces.indices.contains(roomIndex) {
                let space = spaces[roomIndex]
                guard space.wallStart >= 0, space.wallCount > 0, space.wallStart <= walls.count,
                      space.wallCount <= walls.count - space.wallStart else { return [] }
                indices = space.wallStart..<(space.wallStart + space.wallCount)
            } else {
                indices = walls.indices
            }
            guard let axisIndex = indices.max(by: { walls[$0].length < walls[$1].length }) else { return [] }
            let roomMeshes = byRoom[roomIndex] ?? []
            let measured = roomMeshes.compactMap(\.soffitVolumes)
            if !measured.isEmpty {
                return measured.flatMap { $0 }.map { volume in
                    let source = volume.id.split(separator: ":", maxSplits: 1)
                    let id = "\(roomIndex):\(source.last ?? "scan")"
                    return SurveySoffit(id: id, room: roomIndex, center: volume.center, width: volume.width,
                        depth: volume.depth, angle: volume.angle, top: volume.top,
                        bottom: min(volume.top - 0.03, max(0, soffitHeights?[id] ?? volume.bottom)), pieces: volume.pieces)
                }
            }
            let axis = roomMeshes.compactMap(\.soffitAxis).first ?? walls[axisIndex]
            let angle = atan2(axis.z2 - axis.z1, axis.x2 - axis.x1)
            let c = cos(angle), s = sin(angle)
            let parts = roomMeshes.flatMap(\.parts)
            var ceiling: [Double] = []
            for part in parts where part.surface == .ceiling && part.valid {
                let vertices = SurveyMesh.Part.floats(part.vertices)
                for i in stride(from: 1, to: vertices.count, by: 24) where vertices[i].isFinite {
                    ceiling.append(Double(vertices[i]))
                }
            }
            ceiling.sort()
            let top = ceiling.isEmpty ? (indices.compactMap(wallHeight).max() ?? 2.7) : ceiling[ceiling.count / 2]
            var cells: [Cell: [Double]] = [:]
            var sideTops: [Cell: [Double]] = [:]
            for part in parts where part.surface == .soffit && part.valid {
                let vertices = SurveyMesh.Part.floats(part.vertices)
                let ids = part.indexValues()
                for i in stride(from: 0, to: ids.count, by: 3) {
                    let a = Int(ids[i]) * 3, b = Int(ids[i + 1]) * 3, d = Int(ids[i + 2]) * 3
                    guard max(a, max(b, d)) + 2 < vertices.count else { continue }
                    let levels = [vertices[a + 1], vertices[b + 1], vertices[d + 1]]
                    guard levels.allSatisfy(\.isFinite), let lo = levels.min(), let hi = levels.max() else { continue }
                    let y = Double(levels.reduce(0, +) / 3)
                    guard y >= 1.75, y < top + 0.12 else { continue }
                    let x = Double((vertices[a] + vertices[b] + vertices[d]) / 3) - axis.x1
                    let z = Double((vertices[a + 2] + vertices[b + 2] + vertices[d + 2]) / 3) - axis.z1
                    guard x.isFinite, z.isFinite, abs(x) < 1000, abs(z) < 1000 else { continue }
                    let key = Cell(u: Int(floor((x * c + z * s) / grid + 0.00001)), v: Int(floor((-x * s + z * c) / grid + 0.00001)),
                                   level: Int((y / 0.12).rounded()))
                    if hi - lo >= 0.04 {
                        let side = Cell(u: key.u, v: key.v, level: 0)
                        sideTops[side, default: []].append(Double(hi))
                    } else if y < top - 0.04 {
                        cells[key, default: []].append(y)
                    }
                }
            }
            // Close one missed cell only when scans agree on both sides at the same height.
            let sampledCells = cells
            for (cell, first) in sampledCells {
                for (du, dv) in [(1, 0), (0, 1)] {
                    let middle = Cell(u: cell.u + du, v: cell.v + dv, level: cell.level)
                    let far = Cell(u: cell.u + du * 2, v: cell.v + dv * 2, level: cell.level)
                    guard cells[middle] == nil, let last = sampledCells[far], let a = first.first, let b = last.first,
                          abs(a - b) < 0.045 else { continue }
                    cells[middle] = [(a + b) / 2]
                }
            }
            var remaining = Set(cells.keys)
            var volumes: [SurveySoffit] = []
            let ordered = cells.keys.sorted { ($0.level, $0.u, $0.v) < ($1.level, $1.u, $1.v) }
            for first in ordered where remaining.remove(first) != nil {
                var queue = [first], cursor = 0
                while cursor < queue.count {
                    let next = queue[cursor]
                    cursor += 1
                    for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        for level in (next.level - 1)...(next.level + 1) {
                            let adjacent = Cell(u: next.u + du, v: next.v + dv, level: level)
                            if remaining.remove(adjacent) != nil { queue.append(adjacent) }
                        }
                    }
                }
                let us = queue.map(\.u), vs = queue.map(\.v)
                let occupied = Set(queue.map { Cell(u: $0.u, v: $0.v, level: 0) })
                guard occupied.count >= 2, let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max() else { continue }
                let heights = queue.flatMap { sampledCells[$0] ?? [] }.sorted()
                guard heights.count >= 3 else { continue }
                let u = Double(u0 + u1 + 1) * grid / 2, v = Double(v0 + v1 + 1) * grid / 2
                let id = "\(roomIndex):\(first.level):\(first.u):\(first.v)"
                let measured = heights[heights.count / 2]
                let recordedTops = occupied.flatMap { tile in
                    (-1...1).flatMap { du in
                        (-1...1).flatMap { dv in
                            sideTops[Cell(u: tile.u + du, v: tile.v + dv, level: 0)] ?? []
                        }
                    }
                }.filter { $0 >= measured + 0.04 && $0 <= top + 0.14 }.sorted()
                let upperSide = recordedTops.isEmpty ? top : recordedTops[(recordedTops.count - 1) * 9 / 10]
                let volumeTop = top - upperSide <= 0.14 ? top : max(measured + 0.04, upperSide)
                let bottom = soffitHeights?[id] ?? measured
                func center(_ left: Int, _ right: Int, _ start: Int, _ end: Int) -> SurveyPoint {
                    let u = Double(left + right + 1) * grid / 2
                    let v = Double(start + end + 1) * grid / 2
                    return .init(x: axis.x1 + u * c - v * s, z: axis.z1 + u * s + v * c)
                }
                var pieces: [SurveySoffit.FootprintPiece] = []
                var available = occupied
                let widthInCells = u1 - u0 + 1, depthInCells = v1 - v0 + 1
                let narrow = min(widthInCells, depthInCells) <= 3
                if narrow && Double(occupied.count) >= Double(widthInCells * depthInCells) * 0.78 {
                    for u in u0...u1 {
                        for v in v0...v1 { available.insert(Cell(u: u, v: v, level: 0)) }
                    }
                }
                let orderedCells = available.sorted { ($0.v, $0.u) < ($1.v, $1.u) }
                for cell in orderedCells where available.contains(cell) {
                    let x0 = cell.u, z0 = cell.v
                    var x1 = x0, z1 = z0
                    while available.contains(Cell(u: x1 + 1, v: z0, level: 0)) { x1 += 1 }
                    while (x0...x1).allSatisfy({ available.contains(Cell(u: $0, v: z1 + 1, level: 0)) }) { z1 += 1 }
                    for z in z0...z1 {
                        for x in x0...x1 { available.remove(Cell(u: x, v: z, level: 0)) }
                    }
                    pieces.append(.init(center: center(x0, x1, z0, z1),
                                        width: Double(x1 - x0 + 1) * grid, depth: Double(z1 - z0 + 1) * grid))
                }
                volumes.append(.init(id: id, room: roomIndex,
                    center: .init(x: axis.x1 + u * c - v * s, z: axis.z1 + u * s + v * c),
                    width: Double(u1 - u0 + 1) * grid, depth: Double(v1 - v0 + 1) * grid,
                    angle: angle, top: volumeTop, bottom: min(volumeTop - 0.03, max(0, bottom)), pieces: pieces))
            }
            return volumes
        }
    }

    var wallSections: [Range<Int>] {
        (rooms ?? []).compactMap { room in
            guard room.wallStart >= 0, room.wallStart <= walls.count, room.wallCount > 0,
                  room.wallCount <= walls.count - room.wallStart else { return nil }
            return room.wallStart..<(room.wallStart + room.wallCount)
        }
    }

    var wallFaces: [SurveyWallFace] {
        let areas = Dictionary(scannedWallRooms.map { ($0.wallStart, $0.areaM2 ?? 0) },
                               uniquingKeysWith: { first, _ in first })
        return SurveyWallFace.build(walls: walls, depths: walls.indices.map(wallDepth), sections: wallSections,
                                    scannedAreas: areas)
    }

    private var scannedWallRooms: [SurveySpace] {
        guard method == "roomplan-lidar-house", mergedRoomPlacementVerified == true else { return [] }
        return (rooms ?? []).filter { $0.method == "roomplan-lidar" }
    }

    var wallPresentation: SurveyWallPresentation {
        let faces = wallFaces
        let heights = walls.indices.map { wallHeight($0) ?? 2.7 }
        let shared = SurveySharedWall.find(in: faces, sections: wallSections, heights: heights,
                                           scannedSections: Set(scannedWallRooms.map(\.wallStart)),
                                           editedThickness: Set((wallThicknesses ?? [:]).keys))
        return SurveyWallPresentation(faces: faces, shared: shared, openings: openings,
                                      entries: specifiedOpenings ?? [])
    }

    var diagonalDimensions: [SurveyWall] {
        let rooms = self.rooms ?? []
        if rooms.isEmpty { return SurveyOutline.diagonals(walls) }
        return rooms.flatMap { room in
            guard room.wallStart >= 0, room.wallStart < walls.count,
                  room.wallCount <= walls.count - room.wallStart, room.wallCount >= 4 else { return [] as [SurveyWall] }
            return SurveyOutline.diagonals(Array(walls[room.wallStart..<(room.wallStart + room.wallCount)]))
        }
    }

    func wallHeight(_ index: Int) -> Double? {
        if let height = editedWallHeights?[index], height.isFinite, height > 0 { return height }
        let roomHeight = rooms?.first { $0.wallStart >= 0 && $0.wallStart <= index && index - $0.wallStart < $0.wallCount }?.heightM
        if let roomHeight, roomHeight.isFinite, roomHeight > 0 { return roomHeight }
        guard let height = measuredWallHeights?[index], height.isFinite, height > 0 else { return nil }
        return height
    }

    static func meters(_ input: String) -> Double? {
        Double(input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            .flatMap { $0.isFinite ? $0 : nil }
    }

    func drawing(room index: Int?, excluding: Set<UUID>) throws -> SurveyDrawing {
        let visible = (furniture ?? []).filter { !excluding.contains($0.id) }
        guard let index else {
            let symbols = specifiedOpenings ?? []
            if let merged {
                let depths = merged.walls.map { guide in
                    walls.firstIndex { $0.openingInterval(guide) != nil || guide.openingInterval($0) != nil }
                        .map(wallDepth) ?? 0.15
                }
                return SurveyDrawing(name: name, geometry: merged, labels: (rooms ?? []).compactMap(label),
                    furniture: visible, symbols: mergedRoomPlacementVerified == true
                        ? SurveyOpening.symbols(symbols, in: walls, projectedOn: merged.walls) : [],
                    wallFaces: SurveyWallFace.build(walls: merged.walls, depths: depths))
            }
            let presentation = wallPresentation
            return SurveyDrawing(name: name, geometry: SurveyGeometry(walls: walls, openings: presentation.openings),
                                 labels: (rooms ?? []).compactMap(label), furniture: visible,
                                 symbols: presentation.entries.compactMap { $0.symbol(in: walls) },
                                 wallFaces: presentation.faces, presentation: presentation)
        }
        guard let rooms, rooms.indices.contains(index) else { throw SurveyError(message: "Locale non disponibile.") }
        let room = rooms[index]
        guard room.wallStart >= 0, room.wallStart <= walls.count, room.wallCount > 0,
              room.wallCount <= walls.count - room.wallStart else {
            throw SurveyError(message: "Contorno del locale non disponibile.")
        }
        let local = Array(walls[room.wallStart..<(room.wallStart + room.wallCount)])
        let localOpenings: [SurveyWall]
        if let start = room.openingStart, let count = room.openingCount, start >= 0, start <= openings.count,
           count >= 0, count <= openings.count - start {
            localOpenings = Array(openings[start..<(start + count)])
        } else {
            localOpenings = openings.filter { opening in local.contains { $0.openingInterval(opening) != nil } }
        }
        return SurveyDrawing(name: room.name, geometry: SurveyGeometry(walls: local, openings: localOpenings),
                             labels: [label(room)].compactMap { $0 }, furniture: visible.filter { $0.roomIndex == index },
                             symbols: (specifiedOpenings ?? []).filter { (room.wallStart..<(room.wallStart + room.wallCount)).contains($0.wallIndex) }.compactMap { $0.symbol(in: walls) },
                             wallFaces: Array(wallFaces[room.wallStart..<(room.wallStart + room.wallCount)]))
    }

    func appending(_ source: SurveyRecord, includeVideos: Bool) -> SurveyRecord {
        var result = self
        result.includedSources = (includedSources ?? []).union([source.id]).union(source.includedSources ?? [])
        let wallShift = walls.count
        let roomShift = rooms?.count ?? 0
        let openingShift = openings.count
        let right = walls.flatMap { [$0.x1, $0.x2] }.max() ?? 0
        let left = source.walls.flatMap { [$0.x1, $0.x2] }.min() ?? 0
        let dx = right - left + 0.5
        result.walls += source.walls.map { $0.transformed(originX: -dx) }
        result.openings += source.openings.map { $0.transformed(originX: -dx) }
        let newRooms = (source.rooms ?? []).map { room in
            SurveySpace(name: room.name, wallStart: room.wallStart + wallShift, wallCount: room.wallCount, method: room.method,
                        areaM2: room.areaM2, openingStart: room.openingStart.map { $0 + openingShift }, openingCount: room.openingCount, raiTarget: room.raiTarget, heightM: room.heightM, wallThicknessM: room.wallThicknessM)
        }
        result.rooms = (rooms ?? []) + newRooms
        result.furniture = (furniture ?? []) + (source.furniture ?? []).map { item in
            var moved = item.transformed(originX: -dx)
            moved.roomIndex += roomShift
            return moved
        }
        result.excludedFurniture = (excludedFurniture ?? []).union(source.excludedFurniture ?? [])
        if let sourceNotes = source.notes, !sourceNotes.isEmpty {
            result.notes = (notes ?? []) + sourceNotes.map { note in
                SurveyNote(roomIndex: note.roomIndex.map { $0 + roomShift }, text: note.text)
            }
        }
        var identifiers: [String: String] = [:]
        result.specifiedOpenings = (specifiedOpenings ?? []) + (source.specifiedOpenings ?? []).map { opening in
            var moved = opening
            moved.id = UUID()
            identifiers[opening.id.uuidString] = moved.id.uuidString
            moved.wallIndex += wallShift
            return moved
        }
        var quoteOffsets = dimensionOffsets ?? [:]
        for (key, value) in source.dimensionOffsets ?? [:] {
            let parts = key.split(separator: ":", maxSplits: 2).map(String.init)
            if parts.count == 2, parts[0] == "wall", let index = Int(parts[1]), source.walls.indices.contains(index) {
                quoteOffsets["wall:\(index + wallShift)"] = value
            } else if parts.count == 3, let id = identifiers[parts[1]] {
                quoteOffsets["\(parts[0]):\(id):\(parts[2])"] = value
            }
        }
        result.dimensionOffsets = quoteOffsets.isEmpty ? nil : quoteOffsets
        if let areaM2, let extra = source.areaM2 { result.areaM2 = areaM2 + extra }
        else { result.areaM2 = nil }
        if includeVideos { result.videos = (videos ?? []) + (source.videos ?? []) }
        for (index, photo) in source.wallPhotos ?? [:] {
            if result.wallPhotos == nil { result.wallPhotos = [:] }
            result.wallPhotos?[index + wallShift] = photo
        }
        for (index, height) in source.measuredWallHeights ?? [:] {
            if result.measuredWallHeights == nil { result.measuredWallHeights = [:] }
            result.measuredWallHeights?[index + wallShift] = height
        }
        for (key, value) in source.soffitHeights ?? [:] {
            let parts = key.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let room = Int(parts[0]) else { continue }
            if result.soffitHeights == nil { result.soffitHeights = [:] }
            result.soffitHeights?["\(room + roomShift):\(parts[1])"] = value
        }
        if let sourceMeshes = source.meshes, !sourceMeshes.isEmpty {
            result.meshes = (meshes ?? []) + sourceMeshes.map { original in
                var mesh = original.transformed(to: (dx, 0, 0))
                mesh.roomIndex += roomShift
                return mesh
            }
        }
        for (index, height) in source.editedWallHeights ?? [:] {
            if result.editedWallHeights == nil { result.editedWallHeights = [:] }
            result.editedWallHeights?[index + wallShift] = height
        }
        if let finishes = source.floorFinishes {
            for (index, finish) in finishes {
                if result.floorFinishes == nil { result.floorFinishes = [:] }
                result.floorFinishes?[index + roomShift] = finish
            }
        }
        if let textures = source.floorTextures {
            if result.floorTextures == nil { result.floorTextures = [:] }
            for (index, texture) in textures { result.floorTextures?[index + roomShift] = texture }
        }
        if let depths = source.wallThicknesses {
            if result.wallThicknesses == nil { result.wallThicknesses = [:] }
            for (index, depth) in depths { result.wallThicknesses?[index + wallShift] = depth }
        }
        result.merged = nil
        return result
    }

    private func label(_ room: SurveySpace) -> SurveyLabel? {
        guard let (x, z) = room.center(in: walls) else { return nil }
        return SurveyLabel(name: room.name, x: x, z: z)
    }
}

struct SurveyLabel {
    let name: String
    let x: Double
    let z: Double
}

struct SurveyModelBox {
    let width: Double
    let height: Double
    let depth: Double
    let x: Double
    let y: Double
    let z: Double
    let angle: Double
    let label: String

    func objVertices() -> [String] {
        let w = width / 2, h = height / 2, d = depth / 2
        let bottom = [(-w, -d), (w, -d), (w, d), (-w, d)]
        return [-h, h].flatMap { offset in
            bottom.map { px, pz in
                let worldX = x + px * cos(angle) - pz * sin(angle)
                let worldZ = z + px * sin(angle) + pz * cos(angle)
                return "v \(SurveyDrawing.metric(worldX)) \(SurveyDrawing.metric(y + offset)) \(SurveyDrawing.metric(worldZ))"
            }
        }
    }
}

struct SurveyRevitPackage: Codable {
    struct Item: Codable {
        let id: UUID
        let name: String
        let category: String
        let x: Double
        let y: Double
        let base: Double
        let width: Double
        let depth: Double
        let height: Double
        let rotation: Double
    }

    let version: Int
    let planId: String
    let scope: String
    let objects: [Item]

    static func write(_ drawing: SurveyDrawing, planId: String, room: Int?) throws -> URL {
        let objects: [Item] = drawing.furniture.compactMap { item in
            guard item.outline.count == 4, let first = item.outline.first else { return nil }
            let width = first.length, depth = item.outline[1].length, height = item.heightM ?? 0.8
            guard width.isFinite, depth.isFinite, height.isFinite, min(width, depth, height) > 0.03 else { return nil }
            let category: String
            switch item.category {
            case .furniture: category = "Furniture"
            case .fixtures: category = "PlumbingFixtures"
            case .appliances, .other: category = "GenericModel"
            }
            return Item(id: item.id, name: item.name, category: category,
                        x: item.outline.reduce(0.0) { $0 + $1.x1 } / 4,
                        y: -item.outline.reduce(0.0) { $0 + $1.z1 } / 4, base: 0,
                        width: width, depth: depth, height: height,
                        rotation: -atan2(first.z2 - first.z1, first.x2 - first.x1))
        }
        let manifest = SurveyRevitPackage(version: 1, planId: planId, scope: room.map { "room-\($0)" } ?? "all", objects: objects)
        let file = try drawing.exportURL(extension: "zip")
        try StoredZIP.write([
            ("ReKit-Revit.json", try JSONEncoder().encode(manifest)),
            ("Planimetria.dxf", Data(drawing.dxf(includeObjects: false).utf8))
        ], to: file)
        return file
    }
}

struct SurveyDrawing {
    let name: String
    let geometry: SurveyGeometry
    let labels: [SurveyLabel]
    let furniture: [SurveyFurniture]
    var symbols: [SurveyOpeningSymbol] = []
    var wallFaces: [SurveyWallFace] = []
    var presentation: SurveyWallPresentation? = nil

    func wallSegments(cuts: [SurveyWall]) -> [SurveyWall] {
        if let presentation {
            return presentation.faces.indices.flatMap { index in
                presentation.pieces(for: index, cuts: cuts).flatMap { presentation.outline(of: $0, on: index) }
            }
        }
        if wallFaces.count == geometry.walls.count {
            return wallFaces.flatMap { face in
                face.interior.cut(at: cuts).flatMap { face.outline(of: $0) }
            }
        }
        return geometry.walls.flatMap { $0.cut(at: cuts) }
    }

    func exportDXF() throws -> URL {
        let file = try exportURL(extension: "dxf")
        try dxf().write(to: file, atomically: true, encoding: .ascii)
        return file
    }

    func exportURL(extension suffix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ReKit-Planimetrie", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sanitized = name.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let label = sanitized.isEmpty ? "Planimetria" : String(sanitized.prefix(45))
        return dir.appendingPathComponent("ReKit-\(label)-\(UUID().uuidString.prefix(8)).\(suffix)")
    }

    var planLayers: [(name: String, segments: [SurveyWall])] {
        let cuts = geometry.openings + symbols.map(\.cut)
        return [
            ("Muri", wallSegments(cuts: cuts)),
            ("Aperture", geometry.openings),
            ("Porte e finestre", symbols.flatMap(\.geometry)),
            ("Oggetti", furniture.flatMap { $0.footprint + $0.planDetails })
        ]
    }

    func measurementsCSV(rooms: [SurveySpace], total: Double?) -> String {
        let areas = rooms.map { ["Locale", $0.name, $0.areaM2.map { Self.metric($0) } ?? "", "m²"] }
        let lengths = geometry.walls.enumerated().map { ["Parete", String($0.offset + 1), Self.metric($0.element.length), "m"] }
        let objects = furniture.map { ["Oggetto", $0.name, "", ""] }
        return Self.csv([["Tipo", "Nome", "Valore", "Unità"], ["Pianta", name, total.map { Self.metric($0) } ?? "", "m²"]]
            + areas + lengths + objects)
    }

    static func estimateCSV(_ items: [SurveyEstimateItem]) -> String {
        let rows = items.map { item in
            [item.description, item.unit, String(describing: item.quantity), String(describing: item.unitPrice),
             String(describing: item.subtotal)]
        }
        let total = items.reduce(Decimal(0)) { $0 + $1.subtotal }
        return csv([["Voce", "Unità", "Quantità", "Prezzo unitario EUR", "Importo EUR"]]
            + rows + [["Totale EUR", "", "", "", String(describing: total)]])
    }

    private static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { cell in
                let head = cell.trimmingCharacters(in: .whitespacesAndNewlines).first
                let escaped = head.map { "=+-@".contains($0) } == true ? "'" + cell : cell
                return "\"" + escaped.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    static func metric(_ value: Double) -> String {
        String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static func obj(_ boxes: [SurveyModelBox]) -> String {
        var rows = ["# ReKit Foto | metres; Y axis up"]
        let outwardFaces = [[1, 2, 3, 4], [8, 7, 6, 5], [5, 6, 2, 1], [6, 7, 3, 2], [7, 8, 4, 3], [8, 5, 1, 4]]
        for (index, box) in boxes.enumerated() {
            let safe = box.label.replacingOccurrences(of: "[^A-Za-z0-9_]+", with: "_", options: .regularExpression)
            rows.append("o \(safe)_\(index + 1)")
            rows += box.objVertices()
            rows += outwardFaces.map { face in "f " + face.map { String(index * 8 + $0) }.joined(separator: " ") }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    func svg() throws -> String {
        let points = planLayers.flatMap(\.segments).flatMap { [SurveyPoint(x: $0.x1, z: $0.z1), SurveyPoint(x: $0.x2, z: $0.z2)] }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minZ = points.map(\.z).min(), let maxZ = points.map(\.z).max(),
              [minX, maxX, minZ, maxZ].allSatisfy(\.isFinite) else { throw SurveyError(message: "La pianta è vuota.") }
        let f = Self.metric
        let width = maxX - minX + 0.8, height = maxZ - minZ + 0.8
        let colors = ["#17252D", "#118378", "#2463A0", "#65747D"]
        func escape(_ text: String) -> String {
            text.unicodeScalars.filter { $0.value >= 32 }.map(String.init).joined()
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        var parts = ["<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(f(minX - 0.4)) \(f(minZ - 0.4)) \(f(width)) \(f(height))\" width=\"\(f(width * 100))px\" height=\"\(f(height * 100))px\">",
                     "<title>\(escape(name))</title>"]
        for (index, layer) in planLayers.enumerated() {
            parts.append("<g fill=\"none\" stroke=\"\(colors[index])\" stroke-width=\"0.025\">")
            parts += layer.segments.map { "<line x1=\"\(f($0.x1))\" y1=\"\(f($0.z1))\" x2=\"\(f($0.x2))\" y2=\"\(f($0.z2))\"/>" }
            parts.append("</g>")
        }
        parts += labels.map { "<text x=\"\(f($0.x))\" y=\"\(f($0.z))\" font-size=\"0.15\" text-anchor=\"middle\">\(escape($0.name))</text>" }
        return (parts + ["</svg>"]).joined(separator: "\n")
    }

    func dxf(includeObjects: Bool = true) -> String {
        var entries: [String] = []
        func pair(_ code: Int, _ value: String) { entries.append(String(code)); entries.append(value) }
        func point(_ x: Double, _ z: Double, _ offset: Int = 0) {
            pair(10 + offset, String(x * 1000)); pair(20 + offset, String(-z * 1000)); pair(30 + offset, "0")
        }
        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1015"); pair(9, "$INSUNITS"); pair(70, "4"); pair(0, "ENDSEC")
        let layers = [("MURI", "7"), ("TESTI", "1"), ("APERTURE", "4"), ("ARREDI", "8"), ("SANITARI", "3"), ("ELETTRODOMESTICI", "6"), ("ALTRI_OGGETTI", "9"), ("PORTE", "5"), ("FINESTRE", "5"), ("PORTE_FINESTRE", "5"), ("PORTE_SCORREVOLI", "5")]
        pair(0, "SECTION"); pair(2, "TABLES"); pair(0, "TABLE"); pair(2, "LAYER")
        pair(100, "AcDbSymbolTable"); pair(70, String(layers.count))
        for (layer, color) in layers {
            pair(0, "LAYER"); pair(100, "AcDbSymbolTableRecord"); pair(100, "AcDbLayerTableRecord")
            pair(2, layer); pair(70, "0"); pair(62, color); pair(6, "CONTINUOUS")
        }
        pair(0, "ENDTAB"); pair(0, "ENDSEC"); pair(0, "SECTION"); pair(2, "ENTITIES")
        func lines(_ walls: [SurveyWall], layer: String) {
            var emitted = Set<String>()
            for wall in walls where wall.length > 0.001 && wall.length.isFinite {
                let a = "\((wall.x1 * 1000).rounded()),\((wall.z1 * 1000).rounded())"
                let b = "\((wall.x2 * 1000).rounded()),\((wall.z2 * 1000).rounded())"
                guard emitted.insert(a < b ? "\(a):\(b)" : "\(b):\(a)").inserted else { continue }
                pair(0, "LINE"); pair(100, "AcDbEntity"); pair(8, layer); pair(100, "AcDbLine")
                point(wall.x1, wall.z1); point(wall.x2, wall.z2, 1)
            }
        }
        let generic = geometry.openings.filter { opening in
            !symbols.contains { SurveyOpeningDetection.sameAperture($0.cut, opening) }
        }
        let cuts = generic + symbols.map(\.cut)
        lines(wallSegments(cuts: cuts), layer: "MURI")
        lines(generic, layer: "APERTURE")
        for symbol in symbols { lines(symbol.geometry, layer: symbol.layer) }
        if includeObjects {
            let objectLayers: [(SurveyObjectGroup, String)] = [
                (.furniture, "ARREDI"), (.fixtures, "SANITARI"), (.appliances, "ELETTRODOMESTICI"),
                (.other, "ALTRI_OGGETTI")
            ]
            for (group, layer) in objectLayers {
                lines(furniture.filter { $0.category == group }.flatMap { $0.footprint + $0.planDetails }, layer: layer)
            }
        }
        for label in labels {
            let encoded = label.name.utf16.map { unit -> String in
                if unit < 32 || unit == 127 { return " " }
                if unit > 126 || unit == 37 || unit == 92 { return String(format: "\\U+%04X", Int(unit)) }
                return String(UnicodeScalar(unit)!)
            }.joined()
            pair(0, "TEXT"); pair(100, "AcDbEntity"); pair(8, "TESTI"); pair(100, "AcDbText")
            point(label.x, label.z); pair(40, "150"); pair(1, encoded); pair(100, "AcDbText")
        }
        pair(0, "ENDSEC"); pair(0, "EOF")
        return entries.joined(separator: "\n") + "\n"
    }
}

enum SurveyOpeningStyle: String, Codable, CaseIterable, Identifiable {
    case oak = "Rovere liscio", panels = "Legno a pannelli", lacquer = "Laccato bianco"
    case slim = "Alluminio sottile", classic = "Telaio con traversi", wide = "Telaio largo"
    var id: Self { self }

    static func choices(for kind: SurveyOpeningKind) -> [Self] {
        kind.glazed ? [.slim, .classic, .wide] : [.oak, .panels, .lacquer]
    }
}

enum SurveyOpeningKind: String, Codable, CaseIterable, Identifiable {
    case door = "Porta", window = "Finestra", sliding = "Porta scorrevole", french = "Portafinestra"
    case fixed = "Vetrata fissa", void = "Vano libero"
    var id: Self { self }
    var glazed: Bool { self == .window || self == .french || self == .fixed }
    var isDoor: Bool { self == .door || self == .sliding || self == .french }
    var hasSill: Bool { self == .window || self == .fixed || self == .void }
    var layer: String {
        switch self {
        case .door: return "PORTE"
        case .window: return "FINESTRE"
        case .sliding: return "PORTE_SCORREVOLI"
        case .french: return "PORTE_FINESTRE"
        case .fixed: return "FINESTRE"
        case .void: return "APERTURE"
        }
    }
}

enum SurveyOpeningModel: String, Codable, CaseIterable {
    case swing = "Porta a battente"
    case doubleSwing = "Porta a battente a due ante"
    case pocket = "Porta scorrevole a scomparsa"
    case bypassGlass = "Porta scorrevole in vetro"
    case french = "Portafinestra a due ante"
    case window = "Finestra a battente"
    case doubleWindow = "Finestra a due ante"
    case slidingWindow = "Finestra scorrevole"
    case fixed = "Vetrata fissa"
    case passage = "Vano libero"

    var kind: SurveyOpeningKind {
        switch self {
        case .swing, .doubleSwing: return .door
        case .pocket, .bypassGlass: return .sliding
        case .french: return .french
        case .window, .doubleWindow, .slidingWindow: return .window
        case .fixed: return .fixed
        case .passage: return .void
        }
    }

    func apply(to opening: inout SurveyOpening, sill: Double?) {
        opening.model = self
        opening.kind = kind
        opening.leaves = [.doubleSwing, .bypassGlass, .french, .doubleWindow, .slidingWindow].contains(self) ? 2 : 1
        opening.sill = kind.hasSill ? (sill ?? (self == .passage ? 0 : 0.9)) : 0
    }
}

struct SurveyOpening: Codable, Identifiable {
    var id = UUID()
    var wallIndex: Int
    var kind = SurveyOpeningKind.door
    var offset = 0.0
    var width = 0.8
    var height = 2.1
    var sill = 0.0
    var reverseHinge = false
    var reverseSwing = false
    var leaves = 1
    var model: SurveyOpeningModel?
    var libraryStyle: SurveyOpeningStyle?
    var profile: [SurveyPoint]?
    var isGlazed: Bool { kind.glazed || model == .bypassGlass }
    var isSliding: Bool { kind == .sliding || model == .slidingWindow }
    var style: SurveyOpeningStyle {
        let options = SurveyOpeningStyle.choices(for: kind)
        if let libraryStyle, options.contains(libraryStyle) { return libraryStyle }
        return kind.glazed ? .slim : .panels
    }
    var leafCount: Int { min(max(leaves, 1), 5) }
    var level: Double { kind.hasSill ? sill : 0 }

    var profilePoints: [SurveyPoint] {
        let normalized = profile ?? [.init(x: 0, z: 0), .init(x: 1, z: 0), .init(x: 1, z: 1), .init(x: 0, z: 1)]
        return normalized.map { .init(x: $0.x * width, z: level + $0.z * height) }
    }

    func clearance(_ edge: SurveyClearance, wallWidth: Double, ceiling: Double) -> Double {
        switch edge {
        case .left: return offset
        case .right: return max(0, wallWidth - offset - width)
        case .floor: return level
        case .ceiling: return max(0, ceiling - level - height)
        }
    }

    func resized(width: Double, height: Double, horizontal: Double, vertical: Double,
                 fromRight: Bool, fromCeiling: Bool, wallLength: Double, wallHeight: Double?) throws -> SurveyOpening {
        let tolerance = 0.00025
        guard width.isFinite, width >= 0.09, wallLength.isFinite, wallLength >= 0.09 else {
            throw SurveyError(message: "Inserisci una larghezza di almeno 9 cm e scegli una parete valida.")
        }
        guard height.isFinite, (0.09...15).contains(height) else {
            throw SurveyError(message: "Inserisci un’altezza tra 9 cm e 15 m.")
        }
        guard horizontal.isFinite, horizontal >= 0, horizontal + width <= wallLength + tolerance else {
            throw SurveyError(message: "Larghezza e distanza laterale superano la lunghezza della parete.")
        }
        let ceiling = wallHeight ?? (fromCeiling && kind.hasSill ? 2.7 : 15)
        let clearance = kind.hasSill ? vertical : 0
        guard clearance.isFinite, clearance >= 0, clearance + height <= ceiling + 0.001 else {
            throw SurveyError(message: "Altezza e distanza verticale superano la quota del soffitto.")
        }
        var item = self
        item.width = min(width, wallLength)
        item.height = height
        let available = max(0, wallLength - item.width)
        item.offset = fromRight ? max(0, available - horizontal) : min(horizontal, available)
        item.sill = kind.hasSill ? (fromCeiling ? max(0, ceiling - height - clearance) : clearance) : 0
        return item
    }

    func placed(clearance edge: SurveyClearance, value: Double, wallWidth: Double, ceiling: Double) throws -> SurveyOpening {
        guard value.isFinite, value >= 0 else { throw SurveyError(message: "Inserisci una quota maggiore o uguale a zero.") }
        var item = self
        switch edge {
        case .left: item.offset = value
        case .right: item.offset = wallWidth - width - value
        case .floor: item.sill = value
        case .ceiling: item.sill = ceiling - height - value
        }
        guard item.offset >= -0.0001, item.offset + width <= wallWidth + 0.0001,
              item.sill >= -0.0001, item.level + height <= ceiling + 0.0001,
              kind.hasSill || abs(item.sill) < 0.0001 else {
            throw SurveyError(message: "La quota sposterebbe il serramento fuori dalla parete o dalla soglia.")
        }
        item.offset = max(0, item.offset)
        item.sill = max(0, item.sill)
        return item
    }

    func scaled(_ factor: Double) -> SurveyOpening {
        var item = self
        item.offset *= factor
        item.width *= factor
        item.height *= factor
        item.sill *= factor
        return item
    }

    func symbol(in walls: [SurveyWall]) -> SurveyOpeningSymbol? {
        guard walls.indices.contains(wallIndex), walls[wallIndex].length > 0.001 else { return nil }
        let wall = walls[wallIndex], length = wall.length
        guard offset.isFinite, width.isFinite, offset >= 0, width > 0, (offset + width) <= length + 0.0001 else { return nil }
        let ux = (wall.x2 - wall.x1) / length, uz = (wall.z2 - wall.z1) / length
        func point(_ along: Double, _ across: Double) -> (Double, Double) {
            (wall.x1 + along * ux - across * uz, wall.z1 + along * uz + across * ux)
        }
        func line(_ a: (Double, Double), _ b: (Double, Double)) -> SurveyWall {
            .init(x1: a.0, z1: a.1, x2: b.0, z2: b.1)
        }
        let start = offset, end = offset + width
        let cut = line(point(start, 0), point(end, 0))
        var geometry = [line(point(start, -0.05), point(start, 0.05)), line(point(end, -0.05), point(end, 0.05))]
        if kind == .window || kind == .fixed {
            geometry += [-0.04, 0, 0.04].map { line(point(start, $0), point(end, $0)) }
            for i in 1..<(kind == .fixed ? 1 : leafCount) {
                let divider = start + width * Double(i) / Double(leafCount)
                geometry.append(line(point(divider, -0.05), point(divider, 0.05)))
            }
        } else if kind == .sliding {
            geometry += [line(point(start, 0.035), point(start + width * 0.6, 0.035)),
                         line(point(start + width * 0.4, -0.035), point(end, -0.035))]
        } else if kind != .void {
            let radius = width / Double(leafCount)
            let hinges = (0..<leafCount).map { index -> (Double, Double, Double) in
                let right = index.isMultiple(of: 2) == reverseHinge
                return (start + Double(index + (right ? 1 : 0)) * radius, right ? -1 : 1, radius)
            }
            let side = reverseSwing ? -1.0 : 1.0
            for (hinge, direction, radius) in hinges {
                geometry.append(line(point(hinge, 0), point(hinge, side * radius)))
                let arc = (0...12).map { step in
                    let angle = Double(step) * .pi / 24
                    return point(hinge + direction * radius * cos(angle), side * radius * sin(angle))
                }
                geometry += zip(arc, arc.dropFirst()).map { line($0.0, $0.1) }
            }
        }
        return SurveyOpeningSymbol(cut: cut, geometry: geometry, layer: kind.layer)
    }
}

extension SurveyRecord {
    func replacingOpening(_ item: SurveyOpening) throws -> SurveyRecord {
        guard let cut = item.symbol(in: walls)?.cut else { throw SurveyError(message: "L’apertura esce dalla parete.") }
        if item.profile != nil || item.kind == .fixed || item.kind == .void {
            let ceiling = wallHeight(item.wallIndex) ?? 15
            guard item.height.isFinite, item.height >= 0.09, item.level.isFinite, item.level >= 0,
                  item.level + item.height <= ceiling + 0.001 else {
                throw SurveyError(message: "Il profilo supera l'altezza del prospetto.")
            }
        }
        let allEntries = specifiedOpenings ?? []
        let aliases = allEntries.contains(where: { $0.id == item.id })
            ? wallPresentation.openingIDs(includingCopiesOf: [item.id]).subtracting([item.id]) : []
        let typed = allEntries.filter { !aliases.contains($0.id) }
        let previous = typed.first(where: { $0.id == item.id }).flatMap { $0.symbol(in: walls)?.cut }
        let wall = walls[item.wallIndex]
        func same(_ a: SurveyWall, _ b: SurveyWall) -> Bool {
            abs(a.length - b.length) < 0.002 && hypot(a.x1 + a.x2 - b.x1 - b.x2, a.z1 + a.z2 - b.z1 - b.z2) < 0.004
        }
        let duplicateCuts = allEntries.filter { aliases.contains($0.id) }.compactMap { $0.symbol(in: walls)?.cut }
        let originalCuts = openings.filter { opening in !duplicateCuts.contains { same(opening, $0) } }
        let candidate = wall.openingInterval(cut)
        let replaced = originalCuts.firstIndex { existing in
            if let previous { return same(existing, previous) }
            guard let a = candidate, let b = wall.openingInterval(existing) else { return false }
            return min(a.end, b.end) - max(a.start, b.start) > 0.8 * min(a.end - a.start, b.end - b.start)
                && !typed.contains { $0.symbol(in: walls).map { same($0.cut, existing) } ?? false }
        }
        let existingOnWall = typed.first { $0.id == item.id && $0.wallIndex == item.wallIndex }
        let previousInterval = previous.flatMap { wall.openingInterval($0) }
        if let a = candidate {
            for index in originalCuts.indices where index != replaced {
                guard let b = wall.openingInterval(originalCuts[index]) else { continue }
                let overlap = min(a.end, b.end) - max(a.start, b.start)
                let priorOverlap = existingOnWall == nil ? 0 : previousInterval.map {
                    max(0, min($0.end, b.end) - max($0.start, b.start))
                } ?? 0
                if overlap > priorOverlap + 0.002 {
                    throw SurveyError(message: "L’apertura si sovrappone a un’altra apertura sulla parete.")
                }
            }
        }
        var plan = self
        plan.openings = originalCuts
        if let replaced { plan.openings[replaced] = cut } else { plan.openings.append(cut) }
        var updated = typed
        if let index = updated.firstIndex(where: { $0.id == item.id }) { updated[index] = item }
        else { updated.append(item) }
        plan.specifiedOpenings = updated
        for index in (plan.rooms ?? []).indices {
            plan.rooms?[index].openingStart = nil
            plan.rooms?[index].openingCount = nil
        }
        plan.merged = nil
        return plan
    }
}

enum SurveyClearance: String, CaseIterable, Identifiable {
    case left = "Sinistra", right = "Destra", floor = "Pavimento", ceiling = "Soffitto"
    var id: Self { self }
}

enum SurveyOpeningProfile {
    static func make(_ vertices: [SurveyPoint], kind: SurveyOpeningKind, wall: Int,
                     width: Double, ceiling: Double) throws -> SurveyOpening {
        guard (3...32).contains(vertices.count), vertices.allSatisfy({
            (0...width).contains($0.x) && (0...ceiling).contains($0.z)
        }) else { throw SurveyError(message: "Disegna da 3 a 32 vertici all'interno del prospetto.") }
        let pairs = Array(zip(vertices, vertices.dropFirst() + [vertices[0]]))
        let edges = pairs.map { SurveyWall(x1: $0.0.x, z1: $0.0.z, x2: $0.1.x, z2: $0.1.z) }
        let twiceArea = pairs.reduce(0.0) { $0 + $1.0.x * $1.1.z - $1.1.x * $1.0.z }
        guard abs(twiceArea) >= 0.012, edges.allSatisfy({ $0.length >= 0.025 }) else {
            throw SurveyError(message: "Il contorno è troppo piccolo o contiene punti troppo vicini.")
        }
        for i in edges.indices {
            for j in edges.indices where j > i + 1 && !(i == 0 && j == edges.count - 1) {
                guard !SurveySketch.crosses(edges[i], edges[j]) else {
                    throw SurveyError(message: "Correggi il contorno: i lati non possono incrociarsi.")
                }
            }
        }
        guard let left = vertices.map(\.x).min(), let right = vertices.map(\.x).max(),
              let bottom = vertices.map(\.z).min(), let top = vertices.map(\.z).max(),
              right - left >= 0.09, top - bottom >= 0.09 else {
            throw SurveyError(message: "Larghezza e altezza devono essere di almeno 9 cm.")
        }
        var item = SurveyOpening(wallIndex: wall, kind: kind, offset: left, width: right - left,
                                 height: top - bottom, sill: bottom)
        item.profile = vertices.map { .init(x: ($0.x - left) / item.width, z: ($0.z - bottom) / item.height) }
        return item
    }

    static func panels(_ item: SurveyOpening, ceiling: Double, inside: Bool) -> [[SurveyPoint]] {
        guard ceiling > 0, item.width > 0 else { return [] }
        let points = item.profilePoints
        guard points.count >= 3 else { return [] }
        let edges = Array(zip(points, points.dropFirst() + [points[0]]))
        var stops = points.map(\.x) + [0, item.width]
        for (a, b) in edges where (a.z < ceiling) != (b.z < ceiling) {
            stops.append(a.x + (b.x - a.x) * (ceiling - a.z) / (b.z - a.z))
        }
        let divisions = Array(Set(stops)).sorted()
        var panels: [[SurveyPoint]] = []
        for (left, right) in zip(divisions, divisions.dropFirst()) where right - left > 0.00001 {
            let mid = (left + right) / 2
            func z(_ edge: (SurveyPoint, SurveyPoint), _ x: Double) -> Double {
                edge.0.z + (edge.1.z - edge.0.z) * (x - edge.0.x) / (edge.1.x - edge.0.x)
            }
            let crossings = edges.filter { (min($0.0.x, $0.1.x)..<max($0.0.x, $0.1.x)).contains(mid) }
                .sorted { z($0, mid) < z($1, mid) }
            guard crossings.count.isMultiple(of: 2) else { continue }
            func clamp(_ z: Double) -> Double { min(ceiling, max(0, z)) }
            var borders = inside ? [] : [(0.0, 0.0)]
            borders += crossings.map { (clamp(z($0, left)), clamp(z($0, right))) }
            if !inside { borders.append((ceiling, ceiling)) }
            for i in stride(from: 0, to: borders.count, by: 2) {
                let low = borders[i], high = borders[i + 1]
                guard max(high.0 - low.0, high.1 - low.1) > 0.00001 else { continue }
                let a = SurveyPoint(x: left, z: low.0), b = SurveyPoint(x: right, z: low.1)
                let c = SurveyPoint(x: right, z: high.1), d = SurveyPoint(x: left, z: high.0)
                panels.append([a, b, c, d])
            }
        }
        return panels
    }
}

enum SurveyOutline {
    struct ClosedCycle {
        let indices: [Int]
        let corners: [SurveyPoint]
        let area: Double
    }

    static func closedCycle(walls: [SurveyWall], required: [Int], available: [Int],
                            faces: [SurveyWallFace] = [], joiningScanOverlaps: Bool = false) -> ClosedCycle? {
        guard let first = required.first ?? available.first else { return nil }
        let mandatory = Set(required)
        let candidates = required + available
        guard candidates.count >= 3 else { return nil }

        func end(_ wall: Int, _ side: Int) -> SurveyPoint {
            let item = walls[wall]
            return side == 0 ? .init(x: item.x1, z: item.z1) : .init(x: item.x2, z: item.z2)
        }
        let faceCorners = faces.map { $0.corners(of: $0.interior) }
        func connected(_ lhs: Int, _ lhsSide: Int, _ rhs: Int, _ rhsSide: Int) -> Bool {
            let a = end(lhs, lhsSide), b = end(rhs, rhsSide)
            let gap = a.distance(to: b)
            if gap < 0.10 { return true }
            if joiningScanOverlaps, gap <= 0.36 {
                let c = end(lhs, 1 - lhsSide), d = end(rhs, 1 - rhsSide)
                let length = a.distance(to: c), otherLength = b.distance(to: d)
                if min(length, otherLength) > gap {
                    let ux = (c.x - a.x) / length, uz = (c.z - a.z) / length
                    let vx = (d.x - b.x) / otherLength, vz = (d.z - b.z) / otherLength
                    let dx = b.x - a.x, dz = b.z - a.z
                    if ux * vx + uz * vz < -0.97, dx * ux + dz * uz > 0,
                       abs(dx * uz - dz * ux) < 0.06 { return true }
                }
            }
            guard gap < 0.20, faceCorners.indices.contains(lhs), faceCorners.indices.contains(rhs) else { return false }
            return a.distance(to: faceCorners[rhs][3 - rhsSide]) < 0.004
                || b.distance(to: faceCorners[lhs][3 - lhsSide]) < 0.004
        }
        func midpoint(_ a: SurveyPoint, _ b: SurveyPoint) -> SurveyPoint {
            .init(x: (a.x + b.x) / 2, z: (a.z + b.z) / 2)
        }
        func validated(_ points: [SurveyPoint]) -> Double? {
            let edges = points.indices.map { index in
                let a = points[index], b = points[(index + 1) % points.count]
                return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
            }
            guard edges.allSatisfy({ $0.length >= 0.05 }) else { return nil }
            for i in edges.indices {
                for j in edges.indices where j > i + 1 && !(i == 0 && j == edges.count - 1) {
                    if SurveySketch.crosses(edges[i], edges[j]) { return nil }
                }
            }
            let area = abs(edges.reduce(0.0) { $0 + $1.x1 * $1.z2 - $1.x2 * $1.z1 }) / 2
            return area >= 0.1 ? area : nil
        }

        var path = [first]
        var used: Set<Int> = [first]
        var joints: [SurveyPoint] = []
        var best: ClosedCycle?
        var visits = 0
        func search(from tail: Int, side: Int) {
            visits += 1
            guard visits <= 8_192, path.count <= 256, path.count < (best?.indices.count ?? .max) else { return }
            if path.count >= 3, mandatory.isSubset(of: used), connected(tail, side, first, 0) {
                let points = [midpoint(end(tail, side), end(first, 0))] + joints
                if let area = validated(points) {
                    best = .init(indices: path, corners: points, area: area)
                    return
                }
            }
            for next in candidates where !used.contains(next) && walls[next].length >= 0.05 {
                for entry in 0...1 where connected(tail, side, next, entry) {
                    used.insert(next)
                    path.append(next)
                    joints.append(midpoint(end(tail, side), end(next, entry)))
                    search(from: next, side: 1 - entry)
                    joints.removeLast()
                    path.removeLast()
                    used.remove(next)
                }
            }
        }
        guard walls[first].length >= 0.05 else { return nil }
        search(from: first, side: 1)
        return best
    }

    static func scannedRoomCorners(_ walls: [SurveyWall], area: Double?) -> [SurveyPoint] {
        let direct = corners(walls)
        if !direct.isEmpty { return direct }
        guard let longest = walls.indices.max(by: { walls[$0].length < walls[$1].length }),
              let cycle = closedCycle(walls: walls, required: [longest],
                                      available: walls.indices.filter { $0 != longest }, joiningScanOverlaps: true)
        else { return [] }
        if let area, area > 0, !(0.65...1.35).contains(cycle.area / area) { return [] }
        return cycle.corners
    }

    static func corners(_ walls: [SurveyWall]) -> [SurveyPoint] {
        guard let first = walls.first else { return [] }
        let start = SurveyPoint(x: first.x1, z: first.z1)
        var result = [start]
        var tail = SurveyPoint(x: first.x2, z: first.z2)
        var available = Array(walls.dropFirst())
        while !available.isEmpty {
            let nearest = available.indices.min { gap(available[$0], tail) < gap(available[$1], tail) }
            guard let nearest, gap(available[nearest], tail) < 0.20 else { return [] }
            let edge = available.remove(at: nearest)
            let a = SurveyPoint(x: edge.x1, z: edge.z1), b = SurveyPoint(x: edge.x2, z: edge.z2)
            let forward = tail.distance(to: a) < tail.distance(to: b)
            let meet = forward ? a : b
            result.append(.init(x: (tail.x + meet.x) / 2, z: (tail.z + meet.z) / 2))
            tail = forward ? b : a
        }
        guard result.count >= 3, tail.distance(to: start) < 0.20 else { return [] }
        result[0] = .init(x: (tail.x + start.x) / 2, z: (tail.z + start.z) / 2)
        return result
    }

    private static func gap(_ wall: SurveyWall, _ point: SurveyPoint) -> Double {
        min(hypot(wall.x1 - point.x, wall.z1 - point.z), hypot(wall.x2 - point.x, wall.z2 - point.z))
    }

    static func contains(_ p: SurveyPoint, in polygon: [SurveyPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.z > p.z) != (b.z > p.z), p.x < a.x + (p.z - a.z) * (b.x - a.x) / (b.z - a.z) { inside.toggle() }
        }
        return inside
    }

    static func diagonals(_ walls: [SurveyWall]) -> [SurveyWall] {
        let corners = corners(walls)
        guard corners.count >= 4 else { return [] }
        var lines: [SurveyWall] = []
        for i in 0..<(corners.count - 2) {
            for j in (i + 2)..<corners.count where i != 0 || j != corners.count - 1 {
                let a = corners[i], b = corners[j]
                let staysInside = [0.2, 0.4, 0.6, 0.8].allSatisfy { t in
                    contains(.init(x: a.x + (b.x - a.x) * t, z: a.z + (b.z - a.z) * t), in: corners)
                }
                if staysInside { lines.append(.init(x1: a.x, z1: a.z, x2: b.x, z2: b.z)) }
            }
        }
        return Array(lines.sorted { $0.length > $1.length }.prefix(4))
    }
}

struct SurveyOpeningSymbol {
    let cut: SurveyWall
    let geometry: [SurveyWall]
    let layer: String
}

struct SurveyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
struct SurveyPoint: Codable, Equatable {
    var x: Double
    var z: Double

    func distance(to point: SurveyPoint) -> Double { hypot(point.x - x, point.z - z) }
}

enum SurveySketch {
    static func rectangle(width: Double, depth: Double) -> [SurveyPoint] {
        [.init(x: 0, z: 0), .init(x: width, z: 0), .init(x: width, z: depth), .init(x: 0, z: depth)]
    }

    static func room(_ points: [SurveyPoint], name: String, project: String, planName: String) throws -> SurveyRecord {
        guard (3...120).contains(points.count), points.allSatisfy({ $0.x.isFinite && $0.z.isFinite }) else {
            throw SurveyError(message: "Segna almeno tre angoli per chiudere il locale.")
        }
        let walls = points.indices.map { index in
            let a = points[index], b = points[(index + 1) % points.count]
            return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        guard walls.allSatisfy({ $0.length >= 0.09 }) else {
            throw SurveyError(message: "Due angoli sono troppo vicini.")
        }
        for i in walls.indices {
            for j in walls.indices where j > i + 1 && !(i == 0 && j == walls.count - 1) {
                if crosses(walls[i], walls[j]) {
                    throw SurveyError(message: "Il perimetro si incrocia. Correggi gli angoli prima di chiuderlo.")
                }
            }
        }
        let area = abs(walls.reduce(0.0) { $0 + $1.x1 * $1.z2 - $1.x2 * $1.z1 }) / 2
        guard area >= 0.10 else { throw SurveyError(message: "L’area del locale è troppo piccola.") }
        let room = SurveySpace(name: name, wallStart: 0, wallCount: walls.count, method: "sketch",
                               areaM2: area, openingStart: 0, openingCount: 0)
        return SurveyRecord(version: 1, id: UUID().uuidString, projectId: project, name: planName,
                            walls: walls, openings: [], areaM2: area, method: "sketch", calibration: nil,
                            rooms: [room], isDraft: true)
    }

    static func crosses(_ a: SurveyWall, _ b: SurveyWall) -> Bool {
        let tolerance = 0.000001
        func orientation(_ line: SurveyWall, _ x: Double, _ z: Double) -> Double {
            (line.x2 - line.x1) * (z - line.z1) - (line.z2 - line.z1) * (x - line.x1)
        }
        func contains(_ wall: SurveyWall, _ x: Double, _ z: Double) -> Bool {
            x >= min(wall.x1, wall.x2) - tolerance && x <= max(wall.x1, wall.x2) + tolerance
                && z >= min(wall.z1, wall.z2) - tolerance && z <= max(wall.z1, wall.z2) + tolerance
        }
        let a1 = orientation(a, b.x1, b.z1), a2 = orientation(a, b.x2, b.z2)
        let b1 = orientation(b, a.x1, a.z1), b2 = orientation(b, a.x2, a.z2)
        if a1 * a2 < -tolerance && b1 * b2 < -tolerance { return true }
        return (abs(a1) < tolerance && contains(a, b.x1, b.z1))
            || (abs(a2) < tolerance && contains(a, b.x2, b.z2))
            || (abs(b1) < tolerance && contains(b, a.x1, a.z1))
            || (abs(b2) < tolerance && contains(b, a.x2, a.z2))
    }
}
extension SurveySketch {
    static func snappedOffset(moving: [SurveyWall], fixed: [SurveyWall], offset: SurveyPoint,
                              spacing: Double, maximumCorrection: Double = 0.22) -> SurveyPoint {
        var best = maximumCorrection
        var adjusted = offset
        for a in moving where a.length >= 0.3 {
            let ax = (a.x2 - a.x1) / a.length, az = (a.z2 - a.z1) / a.length
            for b in fixed where b.length >= 0.3 {
                let ux = (b.x2 - b.x1) / b.length, uz = (b.z2 - b.z1) / b.length
                guard abs(ax * uz - az * ux) <= 0.025 else { continue }
                let nx = -uz, nz = ux
                let x1 = a.x1 + offset.x - b.x1, z1 = a.z1 + offset.z - b.z1
                let x2 = a.x2 + offset.x - b.x1, z2 = a.z2 + offset.z - b.z1
                let t1 = x1 * ux + z1 * uz, t2 = x2 * ux + z2 * uz
                let shared = min(b.length, max(t1, t2)) - max(0, min(t1, t2))
                guard shared >= min(0.55, min(a.length, b.length) * 0.5) else { continue }
                let gap = (x1 + x2) * nx / 2 + (z1 + z2) * nz / 2
                let correction = (gap >= 0 ? spacing : -spacing) - gap
                guard abs(correction) < best else { continue }
                best = abs(correction)
                adjusted = .init(x: offset.x + nx * correction, z: offset.z + nz * correction)
            }
        }
        return adjusted
    }
}
extension SurveySketch {
    static func rectangularOffsetCorners(wall: SurveyWall, within neighbours: [SurveyWall]) -> [SurveyPoint] {
        let end = SurveyPoint(x: wall.x2, z: wall.z2)
        guard neighbours.count == 4, wall.length > 0.1 else { return [end] }
        let start = SurveyPoint(x: wall.x1, z: wall.z1)
        let ux = (end.x - start.x) / wall.length, uz = (end.z - start.z) / wall.length
        func otherEnd(_ candidate: SurveyWall, at point: SurveyPoint) -> SurveyPoint? {
            let a = SurveyPoint(x: candidate.x1, z: candidate.z1), b = SurveyPoint(x: candidate.x2, z: candidate.z2)
            if a.distance(to: point) < 0.025 && b.distance(to: point) >= 0.09 { return b }
            if b.distance(to: point) < 0.025 && a.distance(to: point) >= 0.09 { return a }
            return nil
        }
        func adjacent(companionTo point: SurveyPoint) -> SurveyPoint? {
            neighbours.compactMap { otherEnd($0, at: point) }.first {
                let dx = $0.x - point.x, dz = $0.z - point.z
                return abs(dx * ux + dz * uz) <= hypot(dx, dz) * 0.02
            }
        }
        guard let farAtEnd = adjacent(companionTo: end), let farAtStart = adjacent(companionTo: start),
              abs((farAtEnd.x - end.x) - (farAtStart.x - start.x)) < 0.03,
              abs((farAtEnd.z - end.z) - (farAtStart.z - start.z)) < 0.03,
              neighbours.contains(where: {
                  (otherEnd($0, at: farAtEnd)?.distance(to: farAtStart) ?? 100) < 0.025
              }) else { return [end] }
        return [end, farAtEnd]
    }
}
struct SurveyOpeningDetection {
    enum Category { case door, window }
    let span: SurveyWall
    let height: Double
    let floorOffset: Double?
    let category: Category

    func placed(in walls: [SurveyWall], tolerance: Double = 0.14) -> SurveyOpening? {
        let length = span.length
        guard length.isFinite, length >= 0.25, height.isFinite, (0.2...5).contains(height) else { return nil }
        let vx = (span.x2 - span.x1) / length
        let vz = (span.z2 - span.z1) / length
        var best: (index: Int, score: Double, start: Double, end: Double)?
        for (index, wall) in walls.enumerated() where wall.length.isFinite && wall.length > 0.1 {
            let ux = (wall.x2 - wall.x1) / wall.length
            let uz = (wall.z2 - wall.z1) / wall.length
            guard abs(vx * uz - vz * ux) < 0.18 else { continue }
            let ax = span.x1 - wall.x1, az = span.z1 - wall.z1
            let bx = span.x2 - wall.x1, bz = span.z2 - wall.z1
            let distance = max(abs(ax * uz - az * ux), abs(bx * uz - bz * ux))
            guard distance <= tolerance else { continue }
            let a = ax * ux + az * uz, b = bx * ux + bz * uz
            let start = max(0, min(a, b)), end = min(wall.length, max(a, b))
            let coverage = (end - start) / length
            guard coverage >= 0.78 else { continue }
            let score = distance + max(0, 1 - coverage) * 0.2
            if score < (best?.score ?? .infinity) { best = (index, score, start, end) }
        }
        guard let best else { return nil }
        let sill = floorOffset.flatMap { $0.isFinite ? max(0, $0) : nil }
        let kind: SurveyOpeningKind
        switch category {
        case .door: kind = .door
        case .window:
            kind = height >= 1.75 && sill.map { $0 <= 0.18 } == true ? .french : .window
        }
        return SurveyOpening(wallIndex: best.index, kind: kind, offset: best.start, width: best.end - best.start,
                             height: height, sill: kind.glazed ? (sill ?? 0.9) : 0)
    }

    static func sameAperture(_ lhs: SurveyWall, _ rhs: SurveyWall) -> Bool {
        let length = lhs.length
        guard length > 0.1, rhs.length > 0.1 else { return false }
        let ux = (lhs.x2 - lhs.x1) / length, uz = (lhs.z2 - lhs.z1) / length
        let ax = rhs.x1 - lhs.x1, az = rhs.z1 - lhs.z1
        let bx = rhs.x2 - lhs.x1, bz = rhs.z2 - lhs.z1
        guard max(abs(ax * uz - az * ux), abs(bx * uz - bz * ux)) < 0.12 else { return false }
        let a = ax * ux + az * uz, b = bx * ux + bz * uz
        let overlap = min(length, max(a, b)) - max(0, min(a, b))
        return overlap >= max(length, rhs.length) * 0.73
    }
}

extension SurveyOpening {
    static func symbols(_ entries: [Self], in localWalls: [SurveyWall],
                        projectedOn reference: [SurveyWall]) -> [SurveyOpeningSymbol] {
        var result: [SurveyOpeningSymbol] = []
        for entry in entries {
            guard let cut = entry.symbol(in: localWalls)?.cut,
                  let fitted = SurveyOpeningDetection(span: cut, height: entry.height, floorOffset: entry.sill,
                    category: entry.kind.glazed ? .window : .door).placed(in: reference, tolerance: 0.24)
            else { continue }
            var projected = entry
            projected.wallIndex = fitted.wallIndex
            projected.offset = fitted.offset
            projected.width = fitted.width
            let wall = reference[fitted.wallIndex]
            if (cut.x2 - cut.x1) * (wall.x2 - wall.x1) + (cut.z2 - cut.z1) * (wall.z2 - wall.z1) < 0 {
                projected.reverseHinge.toggle()
                projected.reverseSwing.toggle()
            }
            if let symbol = projected.symbol(in: reference),
               !result.contains(where: { SurveyOpeningDetection.sameAperture($0.cut, symbol.cut) }) {
                result.append(symbol)
            }
        }
        return result
    }
}
