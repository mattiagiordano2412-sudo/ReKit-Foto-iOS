import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AVKit

struct SurveyDetail: View {
    @State private var record: SurveyRecord
    let videoFolder: URL
    let saveEdits: ((SurveyRecord) throws -> Void)?
    let otherPlans: [SurveyRecord]
    let onScan: ((SurveyRecord) -> Void)?
    @State private var choosePlan = false
    @State private var sketchRoom = false
    @State private var room = -1
    @State private var excluded: Set<UUID>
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
        _excluded = State(initialValue: record.excludedFurniture ?? [])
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
    private var localFurniture: [SurveyFurniture] {
        (record.furniture ?? []).filter { room < 0 || $0.roomIndex == room }
    }

    var body: some View {
        Form {
            if let drawing {
                SurveyCanvas(walls: drawing.geometry.walls, openings: drawing.geometry.openings,
                             furniture: drawing.furniture, openingSymbols: drawing.symbols.flatMap(\.geometry)).frame(height: 260)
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
                Button { sheet = .edit } label: { Label("Modifica rilievo", systemImage: "pencil.and.ruler") }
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
            SurveyFurnitureControls(furniture: localFurniture, excluded: $excluded)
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
            case .edit:
                SurveyPlanEditor(initial: record) { updated in
                    try saveEdits?(updated)
                    record = updated
                    excluded = updated.excludedFurniture ?? []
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
        do { try saveEdits?(updated); record = updated; excluded = updated.excludedFurniture ?? [] }
        catch { problem = error.localizedDescription }
    }

    private enum Presentation: Identifiable {
        case edit, video(URL), share(URL), save(URL), folder(URL?)
        var id: String {
            switch self {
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
            Section("Arredi rilevati") {
                Toggle("Mostra tutti", isOn: Binding(
                    get: { furniture.allSatisfy { !excluded.contains($0.id) } },
                    set: { shown in
                        for item in furniture {
                            if shown { excluded.remove(item.id) } else { excluded.insert(item.id) }
                        }
                    }))
                DisclosureGroup("Scegli gli arredi") {
                    ForEach(furniture.indices, id: \.self) { index in
                        let item = furniture[index]
                        Toggle("\(item.name) \(index + 1)", isOn: Binding(get: { !excluded.contains(item.id) },
                            set: { shown in
                                if shown { excluded.remove(item.id) } else { excluded.insert(item.id) }
                            }))
                    }
                }
            }
        }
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
