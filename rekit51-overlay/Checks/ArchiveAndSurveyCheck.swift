import Foundation

@main enum ArchiveAndSurveyCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let obj = "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 1\nf 1/1 2/1 -2/1 -1/1\n"
        guard let layer = SurveyOBJPackage.layer(obj) else { fatalError("OBJ conversion failed") }
        precondition(SurveyOBJPackage.layer(obj + "f 1 2 7") == nil)
        precondition(String(decoding: layer, as: UTF8.self).contains("faceVertexIndices = [0, 1, 2, 3]"))
        let usd = root.appendingPathComponent("Furniture.usdz")
        try StoredZIP.write([("Furniture.usda", layer)], to: usd, usdAlignment: true)
        let package = try Data(contentsOf: usd)
        let payloadOffset = 30 + Int(package[26]) + 256 * Int(package[27])
            + Int(package[28]) + 256 * Int(package[29])
        precondition(payloadOffset.isMultiple(of: 64))
        let unpackedLayer = try unzip(usd, "Furniture.usda")
        precondition(unpackedLayer == layer)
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
        photographed.floorFinishes = [0: .marble]
        photographed.floorTextures = [0: SurveyFloorTexture(image: Data([1, 2, 3]), tileMeters: 0.72)]
        let combined = first.appending(photographed, includeVideos: false)
        let restoredFloor = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(combined))
        precondition(restoredFloor.floorFinishes?[1] == .marble && restoredFloor.floorFinishes?[0] == nil)
        precondition(restoredFloor.floorTextures?[1]?.tileMeters == 0.72)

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
        let angles = SurveyWallQuote.angles(walls: roomFromSketch.walls, sections: roomFromSketch.wallSections, selected: nil)
        precondition(angles.count == 4 && angles.allSatisfy { abs($0.value - 90) < 0.001 })
        let selectedAngles = SurveyWallQuote.angles(walls: roomFromSketch.walls, sections: roomFromSketch.wallSections, selected: 0)
        precondition(selectedAngles.count == 2 && selectedAngles.allSatisfy { $0.wall == 0 })
        let distances = SurveyWallQuote.distances(walls: roomFromSketch.walls, selected: 0, range: roomFromSketch.walls.indices)
        precondition(distances.count == 1 && distances[0].reference == 2 && abs(distances[0].value - 3) < 0.001)
        let steppedWalls = [
            SurveyWall(x1: 0, z1: 0, x2: 0, z2: 7),
            SurveyWall(x1: 4, z1: 0, x2: 4, z2: 3),
            SurveyWall(x1: 6, z1: 7, x2: 6, z2: 3),
            SurveyWall(x1: -2, z1: 8, x2: -2, z2: 10),
            SurveyWall(x1: 0, z1: 7, x2: 6, z2: 7)
        ]
        let steppedQuotes = SurveyWallQuote.distances(walls: steppedWalls, selected: 0, range: steppedWalls.indices)
        precondition(steppedQuotes.map(\.reference) == [1, 2])
        precondition(steppedQuotes.map(\.value) == [4, 6])
        precondition(steppedQuotes.map(\.label) == [.init(x: 4, z: 1.5), .init(x: 6, z: 5)])
        let fixedWall = SurveyWall(x1: 0, z1: 2, x2: 5, z2: 2)
        let corner = SurveyPoint(x: 5, z: 2)
        precondition(fixedWall.perpendicularEnd(from: corner, toward: .init(x: 8, z: 6)) == .init(x: 5, z: 6))
        precondition(fixedWall.perpendicularEnd(from: corner, toward: .init(x: 8, z: -1)) == .init(x: 5, z: -1))
        let tiltedWall = SurveyWall(x1: 8, z1: 4, x2: 11, z2: 8)
        let alignment = SurveyWall.alignment(on: fixedWall, moving: tiltedWall)!
        let dx = tiltedWall.x2 - tiltedWall.x1, dz = tiltedWall.z2 - tiltedWall.z1
        let rotatedX = dx * cos(alignment.angle) - dz * sin(alignment.angle)
        let rotatedZ = dx * sin(alignment.angle) + dz * cos(alignment.angle)
        precondition(abs(rotatedZ) < 0.0001 && abs(rotatedX - tiltedWall.length) < 0.0001)
        precondition(alignment.destination == .init(x: 9.5, z: 2))
        let touching = SurveyWall(x1: 6, z1: 2, x2: 9, z2: 2)
        let roomSpacing = SurveyWallQuote.distances(walls: [fixedWall, touching], selected: 0, range: 1..<2,
                                                  movingRoomCenter: .init(x: 2, z: 3))
        precondition(roomSpacing.count == 1 && roomSpacing[0].value == 0 && roomSpacing[0].direction == -1)
        precondition(roomSpacing[0].wallAnchor == .init(x: 5, z: 2))
        precondition(roomSpacing[0].referenceAnchor == .init(x: 6, z: 2))
        let trimWall = SurveyWall(x1: 0, z1: 0, x2: 5, z2: 0)
        let shortWall = SurveyWall(x1: 3, z1: 1, x2: 3, z2: 4)
        let joined = SurveyWall.cornerJoin(trimWall, keepA: .init(x: 1, z: 0),
                                           shortWall, keepB: .init(x: 3, z: 3))!
        precondition(joined.0.x2 == 3 && joined.0.z2 == 0 && joined.1.x1 == 3 && joined.1.z1 == 0)
        precondition(joined.0.length == 3 && joined.1.length == 4)
        let joinFaces = SurveyWallFace.build(walls: [joined.0, joined.1], depths: [0.11, 0.22])
        guard let outerEnd = joinFaces[0].jointEnd, let outerStart = joinFaces[1].jointStart else {
            fatalError("Missing exterior wall joint")
        }
        precondition(outerEnd.distance(to: outerStart) < 0.0001)
        precondition(abs(outerEnd.x - 3) > 0.21 && abs(outerEnd.z) > 0.10)
        precondition(SurveyWall.cornerJoin(trimWall, keepA: .init(x: 1, z: 0),
                                          trimWall, keepB: .init(x: 3, z: 0)) == nil)
        let angledWall = SurveyWall(x1: 2, z1: 1, x2: 0, z2: 3)
        let angled = SurveyWall.cornerJoin(trimWall, keepA: .init(x: 1, z: 0),
                                            angledWall, keepB: .init(x: 1, z: 2))!
        let angledFaces = SurveyWallFace.build(walls: [angled.0, angled.1], depths: [0.11, 0.22])
        precondition(angledFaces[0].closesEnd && angledFaces[1].closesStart)
        precondition(angledFaces[0].jointEnd!.distance(to: angledFaces[1].jointStart!) < 0.0001)
        precondition(angledFaces[0].outline(of: angled.0).count == 3)
        precondition(angledFaces[1].outline(of: angled.1).count == 3)
        let openingCut = SurveyWall(x1: 1, z1: 0, x2: 2, z2: 0)
        precondition(angled.0.cut(at: [openingCut]).map { angledFaces[0].outline(of: $0).count } == [4, 3])

        func footprint(x: Double, z: Double, width: Double, depth: Double) -> [SurveyWall] {
            [.init(x1: x, z1: z, x2: x + width, z2: z),
             .init(x1: x + width, z1: z, x2: x + width, z2: z + depth),
             .init(x1: x + width, z1: z + depth, x2: x, z2: z + depth),
             .init(x1: x, z1: z + depth, x2: x, z2: z)]
        }
        let fixedRoom = footprint(x: 0, z: 0, width: 4, depth: 3)
        let movingRoom = footprint(x: 8, z: 0.6, width: 2.2, depth: 2.6)
        let twoRooms = fixedRoom + movingRoom
        let partitions = [0..<4, 4..<8]
        let fixedDoor = SurveyOpening(wallIndex: 1, kind: .door, offset: 0.9, width: 0.8)
        let movingDoor = SurveyOpening(wallIndex: 7, kind: .door, offset: 0.6, width: 0.85)
        let sourceFaces = SurveyWallFace.build(walls: twoRooms, depths: [], sections: partitions)
        let join = SurveySharedWall.placement(moving: sourceFaces[7], fixed: sourceFaces[1], thickness: 0.18,
            movingDoors: [movingDoor.symbol(in: twoRooms)!.cut], fixedDoors: [fixedDoor.symbol(in: twoRooms)!.cut])
        let rotatedOrigin = SurveyRoomPlacement.Pose(angle: join.angle, x: 0, z: 0).point(join.from)
        let transform = SurveyRoomPlacement.Pose(angle: join.angle, x: join.to.x - rotatedOrigin.x, z: join.to.z - rotatedOrigin.z)
        let joinedRooms = fixedRoom + movingRoom.map(transform.wall)
        precondition(zip(movingRoom, joinedRooms.suffix(4)).allSatisfy { before, after in
            abs(before.length - after.length) < 0.001
        })
        let depths = Array(repeating: 0.18, count: joinedRooms.count)
        let jointFaces = SurveyWallFace.build(walls: joinedRooms, depths: depths, sections: partitions)
        let shared = SurveySharedWall.find(in: jointFaces, sections: partitions)
        precondition(shared.count == 1 && shared[0].first == 1 && shared[0].second == 7)
        let realCuts = [fixedDoor, movingDoor].compactMap { $0.symbol(in: joinedRooms)?.cut }
        precondition(abs((realCuts[0].z1 + realCuts[0].z2) - (realCuts[1].z1 + realCuts[1].z2)) < 0.001)
        let presentation = SurveyWallPresentation(faces: jointFaces, shared: shared, openings: realCuts,
                                                  entries: [fixedDoor, movingDoor])
        precondition(presentation.entries.count == 1 && presentation.openings.count == 1)
        let oppositeOnly = SurveyWallPresentation(faces: jointFaces, shared: shared, openings: [realCuts[1]], entries: [movingDoor])
        precondition(oppositeOnly.entries.first?.wallIndex == 1)
        precondition((oppositeOnly.openings.first).map { abs($0.x1 - 4.0) < 0.001 } == true)
        let partial = presentation.pieces(for: 7, cuts: [])
        precondition(partial.count == 1 && partial[0].length > 0.05 && partial[0].length < 0.40)
        precondition(presentation.outline(of: partial[0], on: 7).count == 2)

        let fixedRun = SurveyWall(x1: 4, z1: 0, x2: 4, z2: 6)
        let movingRun = SurveyWall(x1: 8, z1: 6, x2: 8, z2: 0)
        let doorPattern = SurveySharedWall.placement(
            moving: .init(interior: movingRun, outward: .init(x: -1, z: 0), depth: 0.15),
            fixed: .init(interior: fixedRun, outward: .init(x: 1, z: 0), depth: 0.15), thickness: 0.20,
            movingDoors: [movingRun.portion(1.0, 1.8), movingRun.portion(3.0, 3.8)],
            fixedDoors: [fixedRun.portion(1.8, 2.6), fixedRun.portion(3.8, 4.6)])
        precondition(abs(doorPattern.to.z - doorPattern.from.z + 0.4) < 0.001)

        let full = fixedRoom + footprint(x: 4.25, z: 0, width: 2, depth: 3)
        let thickerFaces = SurveyWallFace.build(walls: full, depths: Array(repeating: 0.25, count: 8), sections: partitions)
        let thicker = SurveySharedWall.find(in: thickerFaces, sections: partitions)
        let thickPresentation = SurveyWallPresentation(faces: thickerFaces, shared: thicker, openings: [], entries: [])
        precondition(thicker.count == 1 && thickPresentation.hasVisibleSpan(1) && !thickPresentation.hasVisibleSpan(7))
        precondition(SurveySharedWall.find(in: sourceFaces, sections: partitions).isEmpty)
        let touchingRooms = fixedRoom + footprint(x: 4, z: 0, width: 2, depth: 3)
        let touchingFaces = SurveyWallFace.build(walls: touchingRooms, depths: Array(repeating: 0.15, count: 8), sections: partitions)
        precondition(SurveySharedWall.find(in: touchingFaces, sections: partitions).first?.coincident == true)

        let legacyWalls = footprint(x: 0, z: 0, width: 4, depth: 1.45)
            + footprint(x: 3.846, z: 0.08, width: 3, depth: 1.41)
        let legacyDoors = [
            SurveyOpening(wallIndex: 1, kind: .door, offset: 0.29, width: 0.91, height: 2.1, sill: 0),
            SurveyOpening(wallIndex: 7, kind: .door, offset: 0.26, width: 0.87, height: 2.1, sill: 0),
            SurveyOpening(wallIndex: 4, kind: .window, offset: 1.1, width: 0.82, height: 1, sill: 0.9)
        ]
        let legacyRooms: [SurveySpace] = [
            .init(name: "Locale", wallStart: 0, wallCount: 4, method: "roomplan-lidar", areaM2: 5.8),
            .init(name: "Disimpegno", wallStart: 4, wallCount: 4, method: "roomplan-lidar", areaM2: 4.23)
        ]
        var savedLidar = SurveyRecord(version: 1, id: "legacy", projectId: "rekit-qa", name: "Rilievo esistente",
            walls: legacyWalls, openings: legacyDoors.compactMap { $0.symbol(in: legacyWalls)?.cut },
            areaM2: 10.03, method: "roomplan-lidar-house", calibration: nil, rooms: legacyRooms,
            specifiedOpenings: legacyDoors)
        savedLidar.mergedRoomPlacementVerified = true
        let beforeRegistration = savedLidar.wallPresentation
        precondition(beforeRegistration.entries.count == 3 && beforeRegistration.shared.isEmpty)
        precondition(beforeRegistration.hasVisibleSpan(1) && beforeRegistration.hasVisibleSpan(7))
        savedLidar = savedLidar.restoringMergedRoomPositions()
        let reread = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(savedLidar))
        let recoveredPresentation = reread.wallPresentation
        precondition(recoveredPresentation.shared.count == 1 && recoveredPresentation.shared.first?.coincident == true)
        precondition(recoveredPresentation.hasVisibleSpan(1) && !recoveredPresentation.hasVisibleSpan(7))
        precondition(recoveredPresentation.entries.filter { $0.kind.isDoor }.map(\.id) == [legacyDoors[0].id])
        precondition(recoveredPresentation.openings.count == 2)
        var classifiedPlan = reread
        var classifiedDoors = legacyDoors
        SurveyOpeningModel.bypassGlass.apply(to: &classifiedDoors[1], sill: nil)
        classifiedPlan.specifiedOpenings = classifiedDoors
        let displayedDoor = classifiedPlan.wallPresentation.entries.first { $0.kind.isDoor }
        precondition(displayedDoor?.id == legacyDoors[0].id && displayedDoor?.model == .bypassGlass)
        precondition(displayedDoor?.isGlazed == true && displayedDoor?.isSliding == true)
        precondition(abs(reread.walls[7].x1 - 4) < 0.000001 && abs(reread.walls[7].x2 - 4) < 0.000001)
        precondition(abs(reread.walls[4].x2 - legacyWalls[4].x2 - 0.154) < 0.000001)
        for section in partitions {
            for i in section {
                for j in section {
                    let before = hypot(legacyWalls[i].x1 - legacyWalls[j].x1, legacyWalls[i].z1 - legacyWalls[j].z1)
                    let after = hypot(reread.walls[i].x1 - reread.walls[j].x1, reread.walls[i].z1 - reread.walls[j].z1)
                    precondition(abs(before - after) < 0.000001)
                }
            }
        }
        let firstCenter = (reread.openings[0].z1 + reread.openings[0].z2) / 2
        let otherCenter = (reread.openings[1].z1 + reread.openings[1].z2) / 2
        precondition(abs(firstCenter - otherCenter) < 0.000001)
        precondition(abs(reread.openings[1].length - 0.87) < 0.000001)
        let reopened = reread.restoringMergedRoomPositions()
        precondition(abs(reopened.walls[4].x2 - reread.walls[4].x2) < 0.000001)
        precondition(recoveredPresentation.openingIDs(includingCopiesOf: [legacyDoors[0].id])
            == Set(legacyDoors.prefix(2).map(\.id)))
        var movedDoor = legacyDoors[0]
        movedDoor.offset = 0.02
        let editedLegacy = try reread.replacingOpening(movedDoor)
        precondition(editedLegacy.openings.count == 2 && editedLegacy.specifiedOpenings?.count == 2)
        precondition(editedLegacy.wallPresentation.entries.filter { $0.kind.isDoor }.first?.offset == 0.02)
        savedLidar.wallThicknesses = [1: 0.28, 7: 0.28]
        precondition(savedLidar.wallPresentation.faces[1].depth == 0.28 && !savedLidar.wallPresentation.hasVisibleSpan(7))
        for index in 4..<8 { savedLidar.walls[index] = savedLidar.walls[index].transformed(originX: -0.60) }
        precondition(savedLidar.wallPresentation.shared.isEmpty)

        var partialScan = reread
        for index in 4..<8 { partialScan.walls[index] = partialScan.walls[index].transformed(originZ: -0.20) }
        let partialScanView = partialScan.wallPresentation
        precondition(partialScanView.hasVisibleSpan(7) && !partialScanView.shared.isEmpty)
        precondition(abs((partialScanView.pieces(for: 7, cuts: []).first?.length ?? 0) - 0.19) < 0.000001)

        let firstRoom = footprint(x: 0, z: 0, width: 4, depth: 3)
        let shortRoom = footprint(x: 4, z: 0.4, width: 2.2, depth: 2.6)
        let doorway = SurveyWall(x1: 4, z1: 1.15, x2: 4, z2: 2)
        let displaced = SurveyRoomPlacement.Pose(angle: 0.06, x: -3.4, z: 0.5)
        let spaces: [SurveySpace] = [
            .init(name: "Locale 1", wallStart: 0, wallCount: 4, method: "test", areaM2: 12, openingStart: 0, openingCount: 1),
            .init(name: "Locale 2", wallStart: 4, wallCount: 4, method: "test", areaM2: 5.72, openingStart: 1, openingCount: 1)
        ]
        var displacedWalls = firstRoom + shortRoom.map(displaced.wall)
        var displacedOpenings = [doorway, displaced.wall(doorway)]
        var recoveredFurniture: [SurveyFurniture] = []
        var recoveredMeshes: [SurveyMesh] = []
        let preview = SurveyGeometry(walls: firstRoom + shortRoom, openings: [doorway])
        let positions = SurveyRoomPlacement.recover(walls: displacedWalls, openings: displacedOpenings,
                                                   rooms: spaces, reference: preview)!
        SurveyRoomPlacement.apply(positions, walls: &displacedWalls, openings: &displacedOpenings,
                                  furniture: &recoveredFurniture, meshes: &recoveredMeshes)
        precondition(zip(Array(displacedWalls.suffix(4)), shortRoom).allSatisfy { actual, expected in
            abs(actual.length - expected.length) < 0.0001
                && hypot(actual.x1 - expected.x1, actual.z1 - expected.z1) < 0.01
        })
        precondition(SurveyOpeningDetection.sameAperture(displacedOpenings[0], displacedOpenings[1]))
        let window = SurveyOpening(wallIndex: 0, kind: .window, offset: 1, width: 1, height: 1, sill: 0.9)
        let windowHost = firstRoom[0].transformed(originZ: -0.10)
        let projected = SurveyOpening.symbols([window, window], in: [windowHost], projectedOn: firstRoom)
        precondition(projected.count == 1 && projected[0].cut.z1 == 0 && projected[0].cut.z2 == 0)
        let splitScan = [
            SurveyWall(x1: 0, z1: 0, x2: 2.25, z2: 0),
            SurveyWall(x1: 2, z1: 0, x2: 4, z2: 0),
            SurveyWall(x1: 0, z1: 0, x2: -0.5, z2: 0.1)
        ] + Array(firstRoom.dropFirst())
        let scanContour = SurveyOutline.scannedRoomCorners(splitScan, area: 12)
        precondition(scanContour.count == 5 && SurveyOutline.contains(.init(x: 2, z: 1.5), in: scanContour))

        let replacedPerimeter = [
            SurveyWall(x1: 0, z1: 0, x2: 4, z2: 0),
            SurveyWall(x1: 4, z1: 0, x2: 4, z2: 3),
            SurveyWall(x1: 4, z1: 3, x2: 0, z2: 3),
            SurveyWall(x1: 0, z1: 1, x2: 0, z2: 0),
            SurveyWall(x1: 8, z1: 0, x2: 8, z2: 2),
            SurveyWall(x1: 0, z1: 1, x2: 0, z2: 3)
        ]
        let restoredCycle = SurveyOutline.closedCycle(walls: replacedPerimeter, required: [0, 1, 2],
                                                       available: [3, 4, 5])
        precondition(restoredCycle?.indices == [0, 1, 2, 5, 3])
        precondition(restoredCycle?.area == 12)
        precondition(SurveyOutline.closedCycle(walls: replacedPerimeter, required: [0, 1, 2],
                                               available: [3, 4]) == nil)
        precondition(SurveyOutline.closedCycle(walls: replacedPerimeter, required: [4],
                                               available: [0, 1, 2, 3, 5]) == nil)

        var lowered = roomFromSketch
        let triangles: [Float] = [
            0.19, 2.3, 0.19, 0.26, 2.3, 0.19, 0.19, 2.3, 0.26,
            0.36, 2.3, 0.19, 0.43, 2.3, 0.19, 0.36, 2.3, 0.26,
            0.52, 2.3, 0.19, 0.59, 2.3, 0.19, 0.52, 2.3, 0.26
        ]
        let ceiling = SurveyMesh.Part(surface: .soffit, vertices: triangles,
            normals: Array(repeating: 0, count: 27), colors: Array(repeating: 1, count: 36), indices: (0..<9).map(UInt32.init))
        lowered.meshes = [SurveyMesh(roomIndex: 0, parts: [ceiling], soffitAxis: lowered.walls[0])]
        let volume = lowered.soffits().first!
        precondition(abs(volume.bottom - 2.3) < 0.001 && abs(volume.width - 0.48) < 0.001)
        lowered.soffitHeights = [volume.id: 2.1]
        let decoded = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(lowered))
        precondition(decoded.soffits().first?.bottom == 2.1)
        let highMesh = (0..<16).map { index in
            SurveyLiveSoffits.Sample(point: SIMD3(0.02 + Float(index) * 0.04, 2.80, 1.18), area: 0.03)
        }
        let loweredMesh = (0..<12).map { index in
            SurveyLiveSoffits.Sample(point: SIMD3(0.025 + Float(index) * 0.05, 2.47, 1.35), area: 0.02)
        }
        let floorMesh = loweredMesh.map { SurveyLiveSoffits.Sample(point: SIMD3($0.point.x, 0, $0.point.z),
                                                                   area: $0.area) }
        let risers = (0..<8).map { index in
            SurveyLiveSoffits.Riser(center: SIMD3(0.025 + Float(index) * 0.075, 2.56, 1.29),
                                  bottom: 2.47, top: 2.71)
        }
        let live = SurveyLiveSoffits.detect(highMesh + loweredMesh + floorMesh, risers: risers,
                                           minimumHeight: 1.75, ceiling: nil)
        precondition(live.profiles == 1 && live.cells.contains { Set($0.map { $0.y }).count == 2 })
        precondition(live.junctions.contains {
            abs($0.start.y - 2.80) < 0.01 && abs($0.end.y - 2.80) < 0.01
                && abs($0.end.x - $0.start.x) >= 0.45
        })
        precondition(live.containsUnderside(SIMD3(0.25, 2.47, 1.35)))
        precondition(live.containsRiser(SIMD3(0.25, 2.56, 1.29), normal: SIMD3(0, 0, 1)))
        precondition(!live.containsRiser(SIMD3(0.25, 2.20, 1.29), normal: SIMD3(0, 0, 1)))
        precondition(!live.containsRiser(SIMD3(0.25, 2.56, 1.29), normal: SIMD3(1, 0, 0)))
        precondition(!live.containsUnderside(SIMD3(0.25, 2.80, 1.18)))
        precondition(SurveyLiveSoffits.detect(highMesh + loweredMesh, minimumHeight: 1.75, ceiling: 3.4).edges.isEmpty)
        let distantCeiling = highMesh.map { sample in
            SurveyLiveSoffits.Sample(point: SIMD3(sample.point.x + 5, sample.point.y, sample.point.z), area: sample.area)
        }
        precondition(SurveyLiveSoffits.detect(distantCeiling + loweredMesh, risers: risers,
                                             minimumHeight: 1.75, ceiling: 3.4).edges.isEmpty)
        let rotatedSoffit = SurveyLiveSoffits.detect(highMesh.map {
            .init(point: SIMD3(-$0.point.z, $0.point.y, $0.point.x), area: $0.area)
        } + loweredMesh.map {
            .init(point: SIMD3(-$0.point.z, $0.point.y, $0.point.x), area: $0.area)
        }, risers: risers.map {
            .init(center: SIMD3(-$0.center.z, $0.center.y, $0.center.x), bottom: $0.bottom,
                  top: $0.top, normal: SIMD3(-1, 0, 0))
        }, minimumHeight: 1.75, ceiling: nil, angle: .pi / 2)
        precondition(rotatedSoffit.profiles == 1 && rotatedSoffit.containsUnderside(SIMD3(-1.35, 2.47, 0.25)))
        precondition(rotatedSoffit.containsRiser(SIMD3(-1.29, 2.56, 0.25), normal: SIMD3(-1, 0, 0)))
        precondition(live.volumes.count == 1 && !live.volumes[0].footprints.isEmpty)
        var measuredSoffitRecord = roomFromSketch
        let capturedOnly = SurveyMesh(roomIndex: 0, parts: [], soffitVolumes: live.volumes)
        measuredSoffitRecord.meshes = [capturedOnly.transformed(from: (0, 0.10, 0), to: (0.5, 0, 0))]
        let roundTrippedSoffits = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(measuredSoffitRecord))
        let persistedVolume = roundTrippedSoffits.soffits().first!
        precondition(abs(persistedVolume.bottom - 2.37) < 0.01 && abs(persistedVolume.top - 2.70) < 0.01)
        precondition(abs(persistedVolume.center.x - live.volumes[0].center.x - 0.5) < 0.001)
        let distoWindow = SurveyOpening(wallIndex: 0, kind: .window, offset: 1.25, width: 1, height: 1, sill: 0.8)
        let correctedWindow = try distoWindow.resized(width: 1.15, height: 1.23, horizontal: 0.55, vertical: 0.3,
            fromRight: true, fromCeiling: true, wallLength: 4, wallHeight: 2.7)
        precondition(abs(correctedWindow.offset - 2.3) < 0.0001 && abs(correctedWindow.level - 1.17) < 0.0001)
        let legacyWall = try distoWindow.resized(width: 1, height: 2.8, horizontal: 0, vertical: 0,
            fromRight: false, fromCeiling: false, wallLength: 4, wallHeight: nil)
        precondition(legacyWall.height == 2.8)
        precondition((try? distoWindow.resized(width: 4, height: 1, horizontal: 0.01, vertical: 0,
            fromRight: false, fromCeiling: false, wallLength: 4, wallHeight: 2.7)) == nil)
        var quotedRoom = roomFromSketch
        quotedRoom.specifiedOpenings = [distoWindow]
        quotedRoom.dimensionOffsets = ["wall:0": 0.42, "opening:\(distoWindow.id.uuidString):1": -0.25]
        let withMovedQuotes = roomFromSketch.appending(quotedRoom, includeVideos: false)
        let reopenedQuotes = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(withMovedQuotes))
        let movedWindowID = reopenedQuotes.specifiedOpenings!.last!.id.uuidString
        precondition(reopenedQuotes.dimensionOffsets?["wall:4"] == 0.42)
        precondition(reopenedQuotes.dimensionOffsets?["opening:\(movedWindowID):1"] == -0.25)
        precondition(reopenedQuotes.specifiedOpenings?.last?.offset == distoWindow.offset)
        let glazingPoints: [SurveyPoint] = [.init(x: 0.4, z: 0.6), .init(x: 1.8, z: 0.6),
            .init(x: 1.8, z: 1.7), .init(x: 1.3, z: 2.1), .init(x: 0.4, z: 1.8)]
        let glazing = try SurveyOpeningProfile.make(glazingPoints, kind: .fixed, wall: 0, width: 4, ceiling: 2.7)
        precondition(glazing.profile?.count == 5 && abs(glazing.level - 0.6) < 0.00001)
        precondition(abs(glazing.clearance(.right, wallWidth: 4, ceiling: 2.7) - 2.2) < 0.00001)
        let lateral = try glazing.placed(clearance: .right, value: 0.5, wallWidth: 4, ceiling: 2.7)
        let shifted = try lateral.placed(clearance: .ceiling, value: 0.2, wallWidth: 4, ceiling: 2.7)
        precondition(shifted.profile == glazing.profile && shifted.width == glazing.width && shifted.id == glazing.id)
        precondition(abs(shifted.offset - 2.1) < 0.00001 && abs(shifted.level - 1) < 0.00001)
        precondition((try? shifted.placed(clearance: .floor, value: 2, wallWidth: 4, ceiling: 2.7)) == nil)
        let profiled = try roomFromSketch.replacingOpening(glazing).replacingOpening(shifted)
        precondition(profiled.openings.count == 1 && profiled.specifiedOpenings?.first?.id == glazing.id)
        let roundTrip = try JSONDecoder().decode(SurveyRecord.self, from: JSONEncoder().encode(profiled))
        precondition(roundTrip.specifiedOpenings?.first?.profile == glazing.profile)
        func sectionArea(_ faces: [[SurveyPoint]]) -> Double {
            faces.reduce(0) { result, polygon in
                let signed = zip(polygon, Array(polygon.dropFirst()) + [polygon[0]]).reduce(0.0) {
                    $0 + $1.0.x * $1.1.z - $1.1.x * $1.0.z
                }
                return result + abs(signed) / 2
            }
        }
        let top = 1.9
        let panes = SurveyOpeningProfile.panels(glazing, ceiling: top, inside: true)
        let masonry = SurveyOpeningProfile.panels(glazing, ceiling: top, inside: false)
        precondition(!panes.isEmpty && (panes + masonry).flatMap { $0 }.allSatisfy { $0.z <= top })
        precondition(abs(sectionArea(panes + masonry) - top * glazing.width) < 0.0001)
        precondition(SurveyCatalogItem.all.count == 18 + SurveyBundledFurniture.allCases.count)
        let doubleBed = SurveyCatalogItem.bundled(.bedDouble).make(room: 0, center: .init(x: 1, z: 2))
        precondition(doubleBed?.bundledModel == .bedDouble && doubleBed?.outline.count == 4)
        let desk = SurveyCatalogItem.furniture(.desk).make(room: 0, center: .init(x: 1, z: 2))
        let shower = SurveyCatalogItem.fixture(.shower).make(room: 0, center: .init(x: 1, z: 2))
        precondition(desk?.libraryModel == .desk && desk?.outline.count == 4 && (desk?.planDetails.count ?? 0) > 0)
        precondition(shower?.fixture == .shower && shower?.category == .fixtures && (shower?.planDetails.count ?? 0) > 0)
        var lacquer = SurveyOpening(wallIndex: 0)
        lacquer.libraryStyle = .lacquer
        let restoredLacquer = try JSONDecoder().decode(SurveyOpening.self, from: JSONEncoder().encode(lacquer))
        precondition(restoredLacquer.style == .lacquer)
        var thick = roomFromSketch
        thick.wallThicknesses = [0: 0.30]
        let face = thick.wallFaces[0]
        let cut = SurveyWall(x1: 1, z1: 0, x2: 2, z2: 0)
        let pieces = face.interior.cut(at: [cut])
        precondition(thick.areaM2 == 12 && face.interior.length == 4 && pieces.count == 2)
        let start = face.corners(of: pieces[0])
        precondition(start[0] == .init(x: 0, z: 0) && start[1] == .init(x: 1, z: 0))
        precondition(abs(start[2].z + 0.30) < 0.000001 && abs(start[3].x + 0.15) < 0.000001)
        precondition(abs(face.center(of: cut).z + 0.15) < 0.000001)
        var reversed = thick.walls
        reversed[0] = .init(x1: 4, z1: 0, x2: 0, z2: 0)
        precondition(SurveyWallFace.build(walls: reversed, depths: [0.30])[0].outward.z == -1)
        let concave: [SurveyPoint] = [.init(x: 0, z: 0), .init(x: 4, z: 0), .init(x: 4, z: 2),
            .init(x: 2, z: 2), .init(x: 2, z: 4), .init(x: 0, z: 4)]
        let elbow = try SurveySketch.room(concave, name: "Locale a L", project: project.id, planName: "P1")
        precondition(elbow.wallFaces[2].outward.z == 1 && elbow.wallFaces[3].outward.x == 1)
        let savedFaces = try thick.drawing(room: 0, excluding: [])
        precondition(savedFaces.planLayers[0].segments.contains { abs($0.z1 + 0.30) < 0.000001 })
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
        for model in SurveyOpeningModel.allCases {
            var classified = placed[2]
            model.apply(to: &classified, sill: 0.75)
            let saved = try JSONDecoder().decode(SurveyOpening.self, from: JSONEncoder().encode(classified))
            precondition(saved.model == model && saved.kind == model.kind)
            precondition(saved.width == placed[2].width && saved.offset == placed[2].offset && saved.height == placed[2].height)
            precondition(saved.level == (model.kind.hasSill ? 0.75 : 0))
        }
        let legacyOpening = try JSONDecoder().decode(SurveyOpening.self, from: JSONEncoder().encode(placed[2]))
        precondition(legacyOpening.model == nil)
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
        var sectional = SurveyObjectPlacement.make(name: "Divano con penisola", group: .furniture,
            roomIndex: 0, center: .init(x: 2, z: 2), width: 2, depth: 2, angle: 0, height: 0.8)!
        sectional.libraryModel = .sectional
        let chaiseRight = SurveyPoint(x: 2.8, z: 2.8), chaiseLeft = SurveyPoint(x: 1.2, z: 2.8)
        func hits(_ item: SurveyFurniture, _ point: SurveyPoint) -> Bool {
            SurveyOutline.contains(point, in: item.footprint.map { .init(x: $0.x1, z: $0.z1) })
        }
        precondition(hits(sectional, chaiseRight) && !hits(sectional, chaiseLeft))
        sectional.mirrored = true
        precondition(hits(sectional, chaiseLeft) && !hits(sectional, chaiseRight))
        let rotated = sectional.rotated(by: .pi / 2)
        precondition(rotated.center.distance(to: sectional.center) < 0.000001)
        precondition(abs(rotated.angle - .pi / 2) < 0.000001)
        let storedSectional = try JSONDecoder().decode(SurveyFurniture.self, from: JSONEncoder().encode(rotated))
        precondition(storedSectional.mirrored == true && storedSectional.libraryModel == .sectional)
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
