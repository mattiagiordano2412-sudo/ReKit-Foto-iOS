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
        func segment(_ a: Double, _ b: Double) -> SurveyWall {
            SurveyWall(x1: x1 + (x2 - x1) * (a / size), z1: z1 + (z2 - z1) * (a / size),
                       x2: x1 + (x2 - x1) * (b / size), z2: z1 + (z2 - z1) * (b / size))
        }
        var pieces: [SurveyWall] = []
        var position = 0.0
        for interval in intervals {
            if interval.start - position > 0.001 { pieces.append(segment(position, interval.start)) }
            position = max(position, interval.end)
        }
        if size - position > 0.001 { pieces.append(segment(position, size)) }
        return pieces
    }
}

struct SurveyFurniture: Codable, Identifiable {
    let id: UUID
    let name: String
    var roomIndex: Int
    var outline: [SurveyWall]

    func transformed(scale: Double = 1, originX: Double = 0, originZ: Double = 0) -> SurveyFurniture {
        var copy = self
        copy.outline = outline.map { $0.transformed(scale: scale, originX: originX, originZ: originZ) }
        return copy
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

struct SurveyDraft: Identifiable {
    let id = UUID()
    let walls: [SurveyWall]
    let openings: [SurveyWall]
    let area: Double?
    let method: String
    var rooms: [SurveySpace] = []
    var furniture: [SurveyFurniture] = []
    var merged: SurveyGeometry?
    var videos: [SurveyClip] = []
    var temporaryVideoFolder: URL?
}

struct SurveyClip: Codable, Identifiable {
    let id: String
    let room: String
    var fileName: String { id + ".mp4" }
}

struct SurveySpace: Codable {
    let name: String
    let wallStart: Int
    let wallCount: Int
    let method: String
    let areaM2: Double?
    var openingStart: Int?
    var openingCount: Int?

    func scaled(_ factor: Double) -> SurveySpace {
        SurveySpace(name: name, wallStart: wallStart, wallCount: wallCount, method: method,
                    areaM2: areaM2.map { $0 * factor * factor }, openingStart: openingStart, openingCount: openingCount)
    }

    func center(in walls: [SurveyWall]) -> (Double, Double)? {
        guard wallStart >= 0, wallCount > 0, wallStart <= walls.count, wallCount <= walls.count - wallStart else { return nil }
        let slice = walls[wallStart..<(wallStart + wallCount)]
        let x = slice.reduce(0.0) { $0 + ($1.x1 + $1.x2) / 2 } / Double(wallCount)
        let z = slice.reduce(0.0) { $0 + ($1.z1 + $1.z2) / 2 } / Double(wallCount)
        return (x, z)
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

    func drawing(room index: Int?, excluding: Set<UUID>) throws -> SurveyDrawing {
        let visible = (furniture ?? []).filter { !excluding.contains($0.id) }
        guard let index else {
            return SurveyDrawing(name: name, geometry: merged ?? SurveyGeometry(walls: walls, openings: openings),
                                 labels: (rooms ?? []).compactMap(label), furniture: visible,
                                 symbols: (specifiedOpenings ?? []).compactMap { $0.symbol(in: walls) })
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
                             symbols: (specifiedOpenings ?? []).filter { (room.wallStart..<(room.wallStart + room.wallCount)).contains($0.wallIndex) }.compactMap { $0.symbol(in: walls) })
    }

    func appending(_ source: SurveyRecord, includeVideos: Bool) -> SurveyRecord {
        var result = self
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
                        areaM2: room.areaM2, openingStart: room.openingStart.map { $0 + openingShift }, openingCount: room.openingCount)
        }
        result.rooms = (rooms ?? []) + newRooms
        result.furniture = (furniture ?? []) + (source.furniture ?? []).map { item in
            var moved = item.transformed(originX: -dx)
            moved.roomIndex += roomShift
            return moved
        }
        result.excludedFurniture = (excludedFurniture ?? []).union(source.excludedFurniture ?? [])
        result.specifiedOpenings = (specifiedOpenings ?? []) + (source.specifiedOpenings ?? []).map { opening in
            var moved = opening
            moved.id = UUID()
            moved.wallIndex += wallShift
            return moved
        }
        if let areaM2, let extra = source.areaM2 { result.areaM2 = areaM2 + extra }
        else { result.areaM2 = nil }
        if includeVideos { result.videos = (videos ?? []) + (source.videos ?? []) }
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

struct SurveyDrawing {
    let name: String
    let geometry: SurveyGeometry
    let labels: [SurveyLabel]
    let furniture: [SurveyFurniture]
    var symbols: [SurveyOpeningSymbol] = []

    func exportDXF() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ReKit-Planimetrie", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sanitized = name.replacingOccurrences(of: "[^A-Za-z0-9_-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let label = sanitized.isEmpty ? "Planimetria" : String(sanitized.prefix(45))
        let file = dir.appendingPathComponent("ReKit-\(label)-\(UUID().uuidString.prefix(8)).dxf")
        try dxf().write(to: file, atomically: true, encoding: .ascii)
        return file
    }

    func dxf() -> String {
        var entries: [String] = []
        func pair(_ code: Int, _ value: String) { entries.append(String(code)); entries.append(value) }
        func point(_ x: Double, _ z: Double, _ offset: Int = 0) {
            pair(10 + offset, String(x * 1000)); pair(20 + offset, String(-z * 1000)); pair(30 + offset, "0")
        }
        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1015"); pair(9, "$INSUNITS"); pair(70, "4"); pair(0, "ENDSEC")
        let layers = [("MURI", "7"), ("TESTI", "1"), ("APERTURE", "4"), ("ARREDI", "8"), ("PORTE", "5"), ("FINESTRE", "5"), ("PORTE_FINESTRE", "5"), ("PORTE_SCORREVOLI", "5")]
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
        lines(geometry.walls.flatMap { $0.cut(at: geometry.openings) }, layer: "MURI")
        lines(geometry.openings.filter { opening in !symbols.contains { $0.cut.openingInterval(opening) != nil && abs($0.cut.length - opening.length) < 0.001 } }, layer: "APERTURE")
        for symbol in symbols { lines(symbol.geometry, layer: symbol.layer) }
        lines(furniture.flatMap(\.outline), layer: "ARREDI")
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

struct SurveyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
