import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AVKit
import SceneKit

struct SurveyDetail: View {
    @State private var record: SurveyRecord
    let videoFolder: URL
    let saveEdits: ((SurveyRecord) throws -> Void)?
    let otherPlans: [SurveyRecord]
    let onScan: ((SurveyRecord) -> Void)?
    @State private var choosePlan = false
    @State private var sketchRoom = false
    @State private var room = -1

    @State private var sheet: Presentation?
    @State private var problem = ""
    @State private var status = ""
    @State private var delivering = false

    init(record: SurveyRecord, videoFolder: URL, saveEdits: ((SurveyRecord) throws -> Void)? = nil,
         otherPlans: [SurveyRecord] = [], onScan: ((SurveyRecord) -> Void)? = nil) {
        _record = State(initialValue: record)
        self.saveEdits = saveEdits
        self.otherPlans = otherPlans
        self.onScan = onScan
        self.videoFolder = videoFolder

    }

    private var availablePlans: [SurveyRecord] {
        otherPlans.filter { candidate in
            !(record.includedSources ?? []).contains(candidate.id)
                && !(candidate.includedSources ?? []).contains(record.id)
        }
    }
    private var roomIndex: Int? { room < 0 ? nil : room }
    private var drawing: SurveyDrawing? { try? record.drawing(room: roomIndex, excluding: excluded) }
    private var bookmarkKey: String { "revitSurveyFolder." + record.projectId }
    private var roomArea: Double? {
        if let roomIndex, let rooms = record.rooms, rooms.indices.contains(roomIndex) { return rooms[roomIndex].areaM2 }
        return record.areaM2
    }
    private var excluded: Set<UUID> { record.excludedFurniture ?? [] }

    private var furnitureVisibility: Binding<Set<UUID>> {
        Binding(get: { excluded }, set: { newValue in
            var updated = record
            updated.excludedFurniture = newValue
            saveRecord(updated)
        })
    }

    private var localFurniture: [SurveyFurniture] {
        (record.furniture ?? []).filter { room < 0 || $0.roomIndex == room }
    }

    var body: some View {
        Form {
            if let drawing {
                SurveyCanvas(walls: drawing.geometry.walls, openings: drawing.geometry.openings,
                             furniture: drawing.furniture, openingSymbols: drawing.symbols.flatMap(\.geometry)).frame(height: 260)
                Button { sheet = .model } label: { Label("Apri modello 3D", systemImage: "cube.transparent") }
                    .accessibilityIdentifier("survey3D")
            }
            if let roomArea {
                Text("Superficie \((roomArea).formatted(.number.precision(.fractionLength(2)))) m²")
            }
            if let rooms = record.rooms, rooms.count > 1 {
                Picker("Disegno", selection: $room) {
                    Text("Planimetria intera").tag(-1)
                    ForEach(rooms.indices, id: \.self) { index in Text(rooms[index].name).tag(index) }
                }
            }
            if saveEdits != nil {
                Button { sheet = .edit } label: { Label("Modifica rilievo", systemImage: "pencil.and.ruler") }.accessibilityIdentifier("editPlan")
                Button("Disegna un altro locale") { sketchRoom = true }.accessibilityIdentifier("addDrawingRoom")
                if let onScan { Button("Rileva un nuovo locale") { onScan(record) } }
                if !availablePlans.isEmpty { Button("Aggiungi da un’altra bozza o rilievo") { choosePlan = true } }
                if record.isDraft == true {
                    Button("Salva come rilievo") {
                        var updated = record
                        updated.isDraft = false
                        saveRecord(updated)
                    }
                }
            }
            SurveyFurnitureControls(furniture: localFurniture, excluded: furnitureVisibility)
            if let calibration = record.calibration {
                Section("Scala DISTO") {
                    LabeledContent("Misura LiDAR", value: calibration.capturedMeters.formatted(.number.precision(.fractionLength(3))) + " m")
                    LabeledContent("Misura DISTO", value: calibration.meters.formatted(.number.precision(.fractionLength(3))) + " m")
                }
            }
            if let clips = record.videos, !clips.isEmpty {
                Section("Video dei locali") {
                    ForEach(clips) { clip in
                        if UUID(uuidString: clip.id) != nil {
                            Button {
                                sheet = .video(videoFolder.appendingPathComponent(clip.fileName))
                            } label: {
                                Label(clip.room, systemImage: "play.rectangle")
                            }
                        }
                    }
                }
            }
            Section("Esporta DXF") {
                Button {
                    export { sheet = .share($0) }
                } label: { Label("Email o Google Drive", systemImage: "square.and.arrow.up") }
                Button {
                    export { sheet = .save($0) }
                } label: { Label("Salva su iPhone o Drive", systemImage: "folder") }
                Button {
                    export { deliver($0) }
                } label: { Label("Invia alla cartella Revit", systemImage: "arrow.up.doc") }
                Button("Imposta cartella Revit") { sheet = .folder(nil) }
            }.disabled(delivering || drawing == nil)
            if delivering { ProgressView("Invio del DXF") }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle(record.name)
        .confirmationDialog("Aggiungi locali dal rilievo", isPresented: $choosePlan, titleVisibility: .visible) {
            ForEach(availablePlans) { other in
                Button(other.name) { saveRecord(record.appending(other, includeVideos: false)) }
            }
        }
        .sheet(isPresented: $sketchRoom) {
            SurveySketchView(project: record.projectId, planName: record.name,
                             roomName: "Locale " + String((record.rooms?.count ?? 0) + 1),
                             showPlanName: false) { addition in
                let updated = record.appending(addition, includeVideos: false)
                try saveEdits?(updated)
                record = updated
            }
        }
        .sheet(item: $sheet) { presentation in
            switch presentation {
            case .model:
                NavigationStack {
                    SurveyModelView(record: record, room: roomIndex, excluding: excluded)
                        .navigationTitle("Modello 3D")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Chiudi") { sheet = nil } }
                }
            case .edit:
                SurveyPlanEditor(initial: record) { updated in
                    try saveEdits?(updated)
                    record = updated
                    sheet = nil
                }
            case .video(let file): SurveyVideoView(file: file) { sheet = nil }
            case .share(let file): SurveyShareSheet(file: file) { sheet = nil }
            case .save(let file):
                SurveyDocumentPicker(destination: .export(file), picked: { _ in
                    sheet = nil
                    status = "Disegno DXF salvato."
                }, cancelled: { sheet = nil })
            case .folder(let pending):
                SurveyDocumentPicker(destination: .folder, picked: { folder in
                    sheet = nil
                    setFolder(folder, pending: pending)
                }, cancelled: { sheet = nil })
            }
        }
        .alert("Esportazione DXF", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") { problem = "" }
        } message: { Text(problem) }
    }

    private func saveRecord(_ updated: SurveyRecord) {
        do { try saveEdits?(updated); record = updated }
        catch { problem = error.localizedDescription }
    }

    private enum Presentation: Identifiable {
        case model, edit, video(URL), share(URL), save(URL), folder(URL?)
        var id: String {
            switch self {
            case .model: return "model"
            case .edit: return "edit"
            case .video(let file): return file.lastPathComponent
            case .share: return "share"
            case .save: return "save"
            case .folder: return "folder"
            }
        }
    }

    private func export(_ send: (URL) -> Void) {
        status = ""
        do {
            let drawing = try record.drawing(room: roomIndex, excluding: excluded)
            send(try drawing.exportDXF())
        } catch { problem = error.localizedDescription }
    }

    private func setFolder(_ url: URL, pending: URL?) {
        guard url.startAccessingSecurityScopedResource() else {
            problem = "File non ha concesso accesso a questa cartella."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            if let pending { deliver(pending) }
            else { status = "Cartella Revit collegata." }
        } catch { problem = error.localizedDescription }
    }

    private func deliver(_ file: URL) {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else {
            sheet = .folder(file)
            return
        }
        delivering = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try SurveyRevitFolder.write(file, bookmark: bookmark) }
            DispatchQueue.main.async {
                delivering = false
                switch result {
                case .success: status = "DXF salvato nella cartella Revit."
                case .failure:
                    problem = "La cartella Revit non è raggiungibile. Impostala di nuovo da Esporta DXF."
                }
            }
        }
    }
}

private struct SurveyVideoView: View {
    let file: URL
    let close: () -> Void
    @State private var player: AVPlayer

    init(file: URL, close: @escaping () -> Void) {
        self.file = file
        self.close = close
        _player = State(initialValue: AVPlayer(url: file))
    }

    var body: some View {
        NavigationStack {
            VideoPlayer(player: player)
                .navigationTitle("Video del locale")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Chiudi", action: close) }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: file) { Label("Condividi MP4", systemImage: "square.and.arrow.up") }
                    }
                }
        }
        .onDisappear { player.pause() }
    }
}

struct SurveyFurnitureControls: View {
    let furniture: [SurveyFurniture]
    @Binding var excluded: Set<UUID>

    var body: some View {
        if !furniture.isEmpty {
            Section("Oggetti rilevati") {
                LabeledContent("Visibili in pianta", value: "\(furniture.filter { !excluded.contains($0.id) }.count) / \(furniture.count)")
                    .accessibilityIdentifier("surveyObjectCount")
                ForEach(SurveyObjectGroup.allCases) { group in
                    let items = furniture.filter { $0.category == group }
                    if !items.isEmpty {
                        Toggle("\(group.title) (\(items.count))", isOn: visibility(items))
                            .accessibilityIdentifier("surveyGroup-\(group.rawValue)")
                    }
                }
                DisclosureGroup("Scegli singoli oggetti") {
                    ForEach(furniture) { item in
                        Toggle(isOn: visibility([item])) {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                if let confidence = item.confidence {
                                    Text("Affidabilità: " + confidence).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func visibility(_ items: [SurveyFurniture]) -> Binding<Bool> {
        Binding(get: { items.allSatisfy { !excluded.contains($0.id) } }, set: { shown in
            let ids = Set(items.map(\.id))
            excluded = shown ? excluded.subtracting(ids) : excluded.union(ids)
        })
    }
}

enum SurveyRevitFolder {
    static func write(_ file: URL, bookmark: Data) throws {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        guard !stale, folder.startAccessingSecurityScopedResource() else {
            throw SurveyError(message: "Cartella Revit non disponibile.")
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        let location = folder.appendingPathComponent(file.lastPathComponent)
        let coordinator = NSFileCoordinator()
        var coordinateError: NSError?
        var writeError: Error?
        coordinator.coordinate(writingItemAt: location, options: [], error: &coordinateError) { target in
            do { try Data(contentsOf: file).write(to: target, options: .atomic) }
            catch { writeError = error }
        }
        if let coordinateError { throw coordinateError }
        if let writeError { throw writeError }
    }
}

struct SurveyShareSheet: UIViewControllerRepresentable {
    let file: URL
    let dismiss: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in dismiss() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SurveyDocumentPicker: UIViewControllerRepresentable {
    enum Destination { case export(URL), folder }
    let destination: Destination
    let picked: (URL) -> Void
    let cancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(picked: picked, cancelled: cancelled) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller: UIDocumentPickerViewController
        switch destination {
        case .export(let file): controller = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        case .folder: controller = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        }
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        let cancelled: () -> Void
        init(picked: @escaping (URL) -> Void, cancelled: @escaping () -> Void) {
            self.picked = picked
            self.cancelled = cancelled
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { picked(url) }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancelled() }
    }
}
private struct SurveyModelView: UIViewRepresentable {
    let record: SurveyRecord
    let room: Int?
    let excluding: Set<UUID>

    func makeUIView(context: Context) -> SCNView {
        let preview = SCNView()
        preview.scene = makeScene()
        preview.allowsCameraControl = true
        preview.autoenablesDefaultLighting = true
        preview.antialiasingMode = .multisampling4X
        preview.backgroundColor = UIColor(red: 0.89, green: 0.92, blue: 0.94, alpha: 1)
        preview.accessibilityIdentifier = "surveyModelScene"
        return preview
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    private func makeScene() -> SCNScene {
        let scene = SCNScene()
        let rooms = record.rooms ?? []
        let selected = rooms.indices.filter { room == nil || room == $0 }
        var walls: [SurveyWall] = []
        let openings = record.specifiedOpenings ?? []
        func addWall(_ edge: SurveyWall, bottom: Double, top: Double, depth: Double, color: UIColor) {
            guard edge.length > 0.001, top - bottom > 0.001 else { return }
            let block = SCNBox(width: edge.length, height: top - bottom, length: depth, chamferRadius: 0)
            block.firstMaterial?.diffuse.contents = color
            let node = SCNNode(geometry: block)
            node.position = SCNVector3((edge.x1 + edge.x2) / 2, (bottom + top) / 2, (edge.z1 + edge.z2) / 2)
            node.eulerAngles.y = Float(-atan2(edge.z2 - edge.z1, edge.x2 - edge.x1))
            scene.rootNode.addChildNode(node)
        }
        for i in selected {
            let item = rooms[i]
            guard item.wallStart >= 0, item.wallCount > 0, item.wallStart + item.wallCount <= record.walls.count else { continue }
            let range = item.wallStart..<(item.wallStart + item.wallCount)
            let height = item.heightM ?? 2.7, depth = item.wallThicknessM ?? 0.15
            for index in range {
                let wall = record.walls[index]
                walls.append(wall)
                let typed = openings.filter { $0.wallIndex == index }
                for segment in wall.cut(at: record.openings) {
                    addWall(segment, bottom: 0, top: height, depth: depth, color: .systemGray5)
                }
                for item in typed {
                    guard let cut = item.symbol(in: record.walls)?.cut else { continue }
                    let sill = min(height, max(0, item.sill))
                    let header = min(height, sill + item.height)
                    addWall(cut, bottom: 0, top: sill, depth: depth, color: .systemGray5)
                    addWall(cut, bottom: header, top: height, depth: depth, color: .systemGray5)
                    if item.kind.glazed {
                        addWall(cut, bottom: sill, top: header, depth: depth * 0.12, color: UIColor.systemTeal.withAlphaComponent(0.34))
                    }
                }
            }
        }
        if walls.isEmpty {
            walls = record.walls
            for wall in walls.flatMap({ $0.cut(at: record.openings) }) {
                addWall(wall, bottom: 0, top: 2.7, depth: 0.15, color: .systemGray5)
            }
        }
        let furniture = (record.furniture ?? []).filter { !excluding.contains($0.id) && (room == nil || room == $0.roomIndex) }
        for item in furniture {
            guard item.outline.count == 4, let front = item.outline.first,
                  front.length > 0.01, item.outline[1].length > 0.01 else { continue }
            let geometry = SCNBox(width: front.length, height: item.heightM ?? 0.8,
                                  length: item.outline[1].length, chamferRadius: 0.015)
            geometry.firstMaterial?.diffuse.contents = UIColor(red: 0.61, green: 0.72, blue: 0.74, alpha: 1)
            let node = SCNNode(geometry: geometry)
            let x = item.outline.reduce(0.0) { $0 + $1.x1 } / 4
            let z = item.outline.reduce(0.0) { $0 + $1.z1 } / 4
            node.position = SCNVector3(x, (item.heightM ?? 0.8) / 2, z)
            node.eulerAngles.y = Float(-atan2(front.z2 - front.z1, front.x2 - front.x1))
            node.name = item.name
            scene.rootNode.addChildNode(node)
        }
        let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
        let loX = xs.min() ?? 0, hiX = xs.max() ?? 1, loZ = zs.min() ?? 0, hiZ = zs.max() ?? 1
        let x = (loX + hiX) / 2, z = (loZ + hiZ) / 2
        let span = max(4, hiX - loX, hiZ - loZ)
        let floor = SCNFloor()
        floor.firstMaterial?.diffuse.contents = UIColor(red: 0.89, green: 0.92, blue: 0.94, alpha: 1)
        floor.reflectivity = 0
        scene.rootNode.addChildNode(SCNNode(geometry: floor))
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.projectionDirection = .horizontal
        camera.camera?.fieldOfView = 43
        camera.camera?.zFar = max(100, span * 8)
        camera.position = SCNVector3(x + span * 0.9, span * 1.1 + 2, z + span * 1.05)
        camera.look(at: SCNVector3(x, 0.8, z))
        scene.rootNode.addChildNode(camera)
        return scene
    }
}
