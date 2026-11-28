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
    var category: SurveyObjectGroup { group ?? .furniture }

    func transformed(scale: Double = 1, originX: Double = 0, originZ: Double = 0) -> SurveyFurniture {
        var copy = self
        copy.heightM = heightM.map { $0 * scale }
        copy.baseM = baseM.map { $0 * scale }
        copy.outline = outline.map { $0.transformed(scale: scale, originX: originX, originZ: originZ) }
        return copy
    }
}

enum SurveyFixture: String, Codable, CaseIterable, Identifiable {
    case wc = "WC", bidet = "Bidet", basin = "Lavabo", shower = "Box doccia"
    var id: Self { self }
    var size: (Double, Double, Double) {
        switch self {
        case .wc: return (0.38, 0.68, 0.80)
        case .bidet: return (0.36, 0.55, 0.42)
        case .basin: return (0.60, 0.48, 0.85)
        case .shower: return (0.90, 0.90, 2.00)
        }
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

struct SurveyDraft: Identifiable {
    let id = UUID()
    let walls: [SurveyWall]
    let openings: [SurveyWall]
    let area: Double?
    let method: String
    var rooms: [SurveySpace] = []
    var furniture: [SurveyFurniture] = []
    var merged: SurveyGeometry?
    var specifiedOpenings: [SurveyOpening] = []
    var measuredWallHeights: [Int: Double]?
    var meshes: [SurveyMesh]?
    var videos: [SurveyClip] = []
    var temporaryVideoFolder: URL?
}

struct SurveyMesh: Codable {
    var colorFrameCount: Int?
    var referenceFrames: [Data]?
    var roomIndex: Int
    var parts: [Part]

    enum Surface: String, Codable, Hashable {
        case shell, furniture, ceiling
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
    let name: String
    let wallStart: Int
    let wallCount: Int
    let method: String
    let areaM2: Double?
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

    func wallHeight(_ index: Int) -> Double? {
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
        result.specifiedOpenings = (specifiedOpenings ?? []) + (source.specifiedOpenings ?? []).map { opening in
            var moved = opening
            moved.id = UUID()
            moved.wallIndex += wallShift
            return moved
        }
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
        if let sourceMeshes = source.meshes, !sourceMeshes.isEmpty {
            result.meshes = (meshes ?? []) + sourceMeshes.map { original in
                var mesh = original.transformed(to: (dx, 0, 0))
                mesh.roomIndex += roomShift
                return mesh
            }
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
                        y: -item.outline.reduce(0.0) { $0 + $1.z1 } / 4, base: item.baseM ?? 0,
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
            ("Muri", geometry.walls.flatMap { $0.cut(at: cuts) }),
            ("Aperture", geometry.openings),
            ("Porte e finestre", symbols.flatMap(\.geometry)),
            ("Oggetti", furniture.flatMap(\.outline))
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
        lines(geometry.walls.flatMap { $0.cut(at: cuts) }, layer: "MURI")
        lines(generic, layer: "APERTURE")
        for symbol in symbols { lines(symbol.geometry, layer: symbol.layer) }
        if includeObjects {
            let objectLayers: [(SurveyObjectGroup, String)] = [
                (.furniture, "ARREDI"), (.fixtures, "SANITARI"), (.appliances, "ELETTRODOMESTICI"),
                (.other, "ALTRI_OGGETTI")
            ]
            for (group, layer) in objectLayers {
                lines(furniture.filter { $0.category == group }.flatMap(\.outline), layer: layer)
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

enum SurveyOpeningKind: String, Codable, CaseIterable, Identifiable {
    case door = "Porta", window = "Finestra", sliding = "Porta scorrevole", french = "Portafinestra"
    var id: Self { self }
    var glazed: Bool { self == .window || self == .french }
    var layer: String {
        switch self {
        case .door: return "PORTE"
        case .window: return "FINESTRE"
        case .sliding: return "PORTE_SCORREVOLI"
        case .french: return "PORTE_FINESTRE"
        }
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
    var leafCount: Int { min(max(leaves, 1), 5) }
    var level: Double { kind == .window ? sill : 0 }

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
        if kind == .window {
            geometry += [-0.04, 0, 0.04].map { line(point(start, $0), point(end, $0)) }
            for i in 1..<leafCount {
                let divider = start + width * Double(i) / Double(leafCount)
                geometry.append(line(point(divider, -0.05), point(divider, 0.05)))
            }
        } else if kind == .sliding {
            geometry += [line(point(start, 0.035), point(start + width * 0.6, 0.035)),
                         line(point(start + width * 0.4, -0.035), point(end, -0.035))]
        } else {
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

    func placed(in walls: [SurveyWall]) -> SurveyOpening? {
        let length = span.length
        guard length.isFinite, length >= 0.25, height.isFinite, (0.2...5).contains(height) else { return nil }
        let threshold = 0.14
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
            guard distance <= threshold else { continue }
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
