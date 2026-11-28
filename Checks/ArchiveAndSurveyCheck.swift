import Foundation

@main enum ArchiveAndSurveyCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = root.appendingPathComponent("catalogue.json")
        try Data("""
          {"version":1,"projectId":"rekit-qa","projectName":"Cantiere","rooms":[],"works":[]}
          """.utf8).write(to: catalog)
        let archive = PhotoArchive(root: root.appendingPathComponent("app"))
        let project = try archive.importCatalog(from: catalog)
        let id = UUID().uuidString
        let capture = Capture(id: id, projectId: project.id, capturedAt: "2026-11-28T15:00:00Z",
            roomId: "a", room: "Bagno", roomLevel: "P0", stage: "Durante", note: "Prima parete",
            workId: "", workGroup: "", workNumber: "", workCode: "", work: "", image: "images/\(id).jpg",
            constructionPhase: "Demolizione")
        try archive.add(capture, jpeg: Data(repeating: 1, count: 128))
        let audioContext = Capture(id: UUID().uuidString, projectId: project.id, capturedAt: capture.capturedAt,
            roomId: capture.roomId, room: capture.room, roomLevel: capture.roomLevel, stage: capture.stage,
            note: "", workId: "", workGroup: "", workNumber: "", workCode: "", work: "", image: "")
        var voice = VoiceCapture(from: audioContext)
        voice.title = "Parete sud"
        try archive.prepareVoiceFolder()
        try Data(repeating: 2, count: 200).write(to: archive.voiceURL(voice))
        try archive.saveVoice(voice)
        let pack = try archive.bundle(project: project, selection: [id])
        let manifest = try unzip(pack, "manifest.json")
        let data = try JSONSerialization.jsonObject(with: manifest) as? [String: Any]
        let photos = data?["photos"] as? [[String: Any]]
        let voices = data?["voiceNotes"] as? [[String: Any]]
        precondition(data?["version"] as? Int == 2)
        precondition(photos?.first?["constructionPhase"] as? String == "Demolizione")
        precondition(voices?.first?["title"] as? String == "Parete sud")
        let audio = try unzip(pack, voice.file)
        precondition(audio.count == 200)
        try archive.deletePhotos(projectId: project.id, selection: [id])
        precondition(archive.captures().isEmpty)
        precondition(archive.voiceNotes(project.id).count == 1)

        let wall = SurveyWall(x1: 0, z1: 0, x2: 4, z2: 0)
        let opening = SurveyOpening(wallIndex: 0, kind: .french, offset: 1, width: 2, leaves: 2)
        guard let symbol = opening.symbol(in: [wall]) else { fatalError("Missing opening symbol") }
        precondition(wall.cut(at: [symbol.cut]).map(\.length) == [1, 1])
        let room = SurveySpace(name: "Camera", wallStart: 0, wallCount: 1, method: "test", areaM2: 10)
        let first = SurveyRecord(version: 1, id: "a", projectId: "rekit-qa", name: "P0",
            walls: [wall], openings: [symbol.cut], areaM2: 10, method: "test", calibration: nil, rooms: [room],
            specifiedOpenings: [opening])
        let draftOpening = SurveyOpening(wallIndex: 0, kind: .french, offset: 1, width: 2, sill: 0.10, leaves: 5)
        precondition(draftOpening.level == 0 && draftOpening.leafCount == 5)
        precondition(draftOpening.symbol(in: [wall])?.geometry.count == 67)
        precondition(SurveyRecord.meters(" 0,95 ") == 0.95 && SurveyRecord.meters("nan") == nil)
        let legacy = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(first))
        precondition(legacy.wallPhotos == nil && legacy.wallHeight(0) == nil)
        var photographed = first
        photographed.wallPhotos = [0: Data([1, 2, 3])]
        photographed.measuredWallHeights = [0: 2.74]
        let combined = first.appending(photographed, includeVideos: false)
        precondition(combined.wallPhotos?[1] == Data([1, 2, 3]) && combined.wallHeight(1) == 2.74)
        let second = first.appending(first, includeVideos: false)
        precondition(second.rooms?.last?.wallStart == 1 && second.areaM2 == 20)
        precondition(second.specifiedOpenings?.last?.wallIndex == 1)
        let reloaded = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(second))
        let plan = try reloaded.drawing(room: 1, excluding: [])
        precondition(plan.symbols.count == 1 && plan.dxf().contains("PORTE_FINESTRE"))
        let rectangle = SurveySketch.rectangle(width: 4, depth: 3)
        let roomFromSketch = try SurveySketch.room(rectangle, name: "Bagno", project: project.id, planName: "P0")
        precondition(roomFromSketch.areaM2 == 12 && roomFromSketch.walls.count == 4)
        let movingCorners = SurveySketch.rectangularOffsetCorners(wall: roomFromSketch.walls[0], within: roomFromSketch.walls)
        precondition(movingCorners == [rectangle[1], rectangle[2]])
        let bowTie = [rectangle[0], rectangle[2], rectangle[1], rectangle[3]]
        precondition((try? SurveySketch.room(bowTie, name: "Errore", project: project.id, planName: "P0")) == nil)
        let scannedWall = SurveyWall(x1: 0, z1: 0, x2: 6, z2: 0)
        let measuredSpan = SurveyWall(x1: 1, z1: 0.11, x2: 2.4, z2: 0.11)
        let linked = SurveyOpeningDetection(span: measuredSpan, height: 2.1, floorOffset: 0.05, category: .window)
        let curtain = SurveyOpeningDetection(span: measuredSpan, height: 1.1, floorOffset: 0.9, category: .window)
        let doorDetection = SurveyOpeningDetection(span: measuredSpan, height: 2.1, floorOffset: 0, category: .door)
        let placed = [linked, curtain, doorDetection].compactMap { $0.placed(in: [scannedWall]) }
        precondition(placed.map(\.kind) == [.french, .window, .door])
        precondition(placed.allSatisfy { abs($0.width - 1.4) < 0.0001 })
        let shiftedWall = scannedWall.transformed(originZ: -0.4)
        let shiftedCut = placed[0].symbol(in: [shiftedWall])?.cut
        precondition(shiftedCut?.z1 == 0.4 && shiftedCut?.x1 == 1)
        var movedOpening = placed[0]
        movedOpening.offset = 2
        movedOpening.wallIndex = 1
        precondition(movedOpening.symbol(in: [scannedWall, shiftedWall])?.cut.x1 == 2)
        precondition(movedOpening.symbol(in: [scannedWall, shiftedWall])?.cut.z1 == 0.4)
        let furniture = SurveyObjectPlacement.make(name: "Divano", group: .furniture, confidence: "Alta",
            roomIndex: 0, center: .init(x: 2, z: 3), width: 2, depth: 1, angle: .pi / 2, height: 0.8)!
        let sink = SurveyObjectPlacement.make(name: "Lavabo", group: .fixtures,
            roomIndex: 0, center: .init(x: 1, z: 1), width: 0.6, depth: 0.4, angle: 0, height: 0.8)!
        precondition(abs(furniture.outline[0].x1 - 2.5) < 0.0001)
        precondition(abs(furniture.outline[0].z1 - 2) < 0.0001)
        var withFurniture = first
        withFurniture.furniture = [furniture, sink]
        withFurniture.excludedFurniture = [sink.id]
        let loadedFurniture = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(withFurniture))
        let visible = try loadedFurniture.drawing(room: nil, excluding: loadedFurniture.excludedFurniture ?? [])
        precondition(visible.furniture.map(\.id) == [furniture.id] && visible.dxf().contains("ARREDI"))
        precondition(visible.furniture.first?.confidence == "Alta" && visible.furniture.first?.category == .furniture)
        let allObjects = try loadedFurniture.drawing(room: nil, excluding: [])
        precondition(allObjects.dxf().contains("8\nSANITARI\n") && allObjects.dxf().contains("8\nARREDI\n"))
        precondition(!allObjects.dxf(includeObjects: false).contains("8\nSANITARI\n"))
        let revitFile = try SurveyRevitPackage.write(allObjects, planId: UUID().uuidString, room: nil)
        let revit = try JSONDecoder().decode(SurveyRevitPackage.self, from: unzip(revitFile, "ReKit-Revit.json"))
        precondition(revit.objects.map(\.category) == ["Furniture", "PlumbingFixtures"])
        precondition(abs(revit.objects[0].rotation + .pi / 2) < 0.001)
        let part = SurveyMesh.Part(surface: .furniture, objectID: furniture.id,
            vertices: [0, 0, 0, 1, 0, 0, 0, 0, 1], normals: [0, 1, 0, 0, 1, 0, 0, 1, 0],
            colors: [1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1], indices: [0, 1, 2])
        let sampleMesh = SurveyMesh(roomIndex: 0, parts: [part])
        let movedMesh = sampleMesh.transformed(scale: 2, to: (3, 0, 0))
        precondition(SurveyMesh.Part.floats(movedMesh.parts[0].vertices)[3] == 5)
        let ply = try SurveyMesh.ply([part])
        let ending = Data("end_header\n".utf8)
        let headerEnd = ply.range(of: ending)!.upperBound
        precondition(ply.count - headerEnd == 3 * 15 + 13)
        precondition(Array(ply[(headerEnd + 12)..<(headerEnd + 15)]) == [255, 0, 0])
        let svg = try visible.svg()
        precondition(svg.contains("<svg") && svg.contains("<line"))
        let csv = visible.measurementsCSV(rooms: [room], total: 10)
        precondition(csv.contains("Divano") && !csv.contains("Lavabo"))
        let line = SurveyEstimateItem(description: "Imbiancatura", unit: "m²", quantity: Decimal(string: "2.5")!,
                                      unitPrice: Decimal(string: "1.25")!)
        precondition(line.subtotal == Decimal(string: "3.13"))
        precondition(SurveyDrawing.estimateCSV([line]).contains("\"3.13\""))
        let cube = SurveyModelBox(width: 1, height: 1, depth: 1, x: 0, y: 0.5, z: 0, angle: 0, label: "Parete")
        let mesh = SurveyDrawing.obj([cube, cube])
        precondition(mesh.split(separator: "\n").filter { $0.hasPrefix("v ") }.count == 16)
        precondition(mesh.contains("o Parete_2") && mesh.contains("f 9 10 11 12"))
        let left = SurveyWall(x1: 0, z1: 0, x2: 4, z2: 0)
        let aligned = SurveySketch.snappedOffset(moving: [left], fixed: [left],
            offset: .init(x: 0.2, z: 0.28), spacing: 0.15)
        precondition(abs(aligned.z - 0.15) < 0.0001 && aligned.x == 0.2)
        print("Photo archive, Revit manifest, manual sketch, snapping and multiroom DXF passed")
    }

    private static func unzip(_ file: URL, _ entry: String) throws -> Data {
        let task = Process()
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = ["-p", file.path, entry]
        task.standardOutput = output
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
        return data
    }
}
