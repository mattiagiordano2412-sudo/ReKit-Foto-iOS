import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AVKit
import SceneKit
import PhotosUI
import ImageIO

struct SurveyDetail: View {
    @State private var record: SurveyRecord
    let videoFolder: URL
    let saveEdits: ((SurveyRecord) throws -> Void)?
    let otherPlans: [SurveyRecord]
    let onScan: ((SurveyRecord) -> Void)?
    @State private var choosePlan = false
    @State private var sketchRoom = false
    @State private var edit = false
    @State private var elevations = false
    @State private var showFurniture3D = true
    @State private var opacity3D = 1.0
    @State private var showLiDARMesh = true
    @State private var showCeiling = false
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

    private var exportRooms: [SurveySpace] {
        let rooms = record.rooms ?? []
        if let roomIndex, rooms.indices.contains(roomIndex) { return [rooms[roomIndex]] }
        return rooms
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

    private var scanFrames: [Data] {
        (record.meshes ?? []).filter { roomIndex == nil || $0.roomIndex == roomIndex }.flatMap { $0.referenceFrames ?? [] }
    }

    private var meshParts: [SurveyMesh.Part] {
        (record.meshes ?? []).filter { roomIndex == nil || $0.roomIndex == roomIndex }
            .flatMap(\.parts).filter { $0.valid && !($0.objectID.map(excluded.contains) ?? false) }
    }

    var body: some View {
        Form {
            SurveyFurnitureControls(furniture: localFurniture, excluded: furnitureVisibility)
            if let drawing {
                SurveyCanvas(walls: drawing.geometry.walls, openings: drawing.geometry.openings,
                             furniture: drawing.furniture, openingSymbols: drawing.symbols.flatMap(\.geometry)).frame(height: 260)
                Button { sheet = .model } label: { Label("Apri modello 3D", systemImage: "cube.transparent") }
                    .accessibilityIdentifier("survey3D")
                Button { elevations = true } label: { Label("Prospetti quotati", systemImage: "rectangle.portrait") }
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
                Button { sheet = .documentation } label: {
                    Label("Note e preventivo", systemImage: "list.clipboard")
                }.accessibilityIdentifier("surveyDocumentation")
                Button { edit = true } label: { Label("Modifica rilievo", systemImage: "pencil.and.ruler") }.accessibilityIdentifier("editPlan")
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
            if let calibration = record.calibration {
                Section("Scala DISTO") {
                    LabeledContent("Misura LiDAR", value: calibration.capturedMeters.formatted(.number.precision(.fractionLength(3))) + " m")
                    LabeledContent("Misura DISTO", value: calibration.meters.formatted(.number.precision(.fractionLength(3))) + " m")
                }
            }
            if !meshParts.isEmpty {
                Button(action: exportMesh) { Label("Esporta mesh LiDAR PLY", systemImage: "square.and.arrow.up") }
            }
            if !scanFrames.isEmpty {
                Button { sheet = .frames } label: { Label("Fotogrammi della scansione", systemImage: "photo.on.rectangle") }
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
            Section("Esporta planimetria") {
                ForEach(SurveyPlanFormat.allCases) { format in
                    Button {
                        export(format) { sheet = .share($0) }
                    } label: {
                        Label(format.title, systemImage: format.icon)
                    }.accessibilityIdentifier("surveyExport-\(format.rawValue)")
                }
                Button {
                    exportModel()
                } label: { Label("Modello 3D OBJ", systemImage: "cube") }
            }.disabled(drawing == nil)
            Section("Esporta DXF") {
                Button {
                    export { sheet = .share($0) }
                } label: { Label("Email o Google Drive", systemImage: "square.and.arrow.up") }
                Button {
                    export { sheet = .save($0) }
                } label: { Label("Salva su iPhone o Drive", systemImage: "folder") }
            }.disabled(drawing == nil)
            Section("Esporta per Revit") {
                Button { exportRevit { sheet = .share($0) } } label: {
                    Label("Condividi pacchetto Revit", systemImage: "shippingbox")
                }
                Button { exportRevit(deliver) } label: {
                    Label("Invia alla cartella Revit", systemImage: "arrow.up.doc")
                }
                Button("Imposta cartella Revit") { sheet = .folder(nil) }
            }.disabled(delivering || drawing == nil)
            if delivering { ProgressView("Invio del pacchetto Revit") }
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
        .fullScreenCover(isPresented: $edit) {
            SurveyPlanEditor(initial: record) { updated in
                try saveEdits?(updated)
                record = updated
                edit = false
            }
        }
        .sheet(isPresented: $elevations) {
            SurveyElevationView(record: record, initialWall: exportRooms.first?.wallStart ?? 0, showPhotos: true,
                                savePhoto: saveEdits == nil ? nil : changeWallPhoto)
        }
        .sheet(item: $sheet) { presentation in
            switch presentation {
            case .documentation:
                SurveyDocumentationView(plan: record) { updated in
                    try saveEdits?(updated)
                    record = updated
                    sheet = nil
                }
            case .model:
                NavigationStack {
                    VStack(spacing: 0) {
                        if !meshParts.isEmpty {
                            Picker("Vista 3D", selection: $showLiDARMesh) {
                                Text("Mesh LiDAR").tag(true)
                                Text("Modello tecnico").tag(false)
                            }.pickerStyle(.segmented).padding(.horizontal)
                        }
                        if showLiDARMesh, !meshParts.isEmpty, let drawing {
                            SurveyMeshView(parts: meshParts, walls: drawing.geometry.walls,
                                           furnitureOpacity: showFurniture3D ? opacity3D : 0, showCeiling: showCeiling)
                            if meshParts.contains(where: { $0.surface == .ceiling }) {
                                Toggle("Mostra soffitto", isOn: $showCeiling).padding(.horizontal)
                            }
                        } else {
                            SurveyModelView(record: record, room: roomIndex, excluding: excluded,
                                            furnitureOpacity: showFurniture3D ? opacity3D : 0)
                        }
                        let meshActive = showLiDARMesh && !meshParts.isEmpty
                        if meshActive ? meshParts.contains(where: { $0.surface == .furniture }) : !localFurniture.isEmpty {
                            VStack {
                                Toggle("Mostra arredo", isOn: $showFurniture3D)
                                if showFurniture3D {
                                    HStack {
                                        Text("Trasparenza")
                                        Slider(value: Binding(get: { 1 - opacity3D }, set: { opacity3D = 1 - $0 }))
                                            .accessibilityLabel("Trasparenza arredo")
                                        Text((1 - opacity3D).formatted(.percent.precision(.fractionLength(0))))
                                            .monospacedDigit()
                                    }
                                }
                            }.padding()
                        }
                    }
                        .navigationTitle("Modello 3D")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Chiudi") { sheet = nil } }
                }
            case .frames:
                NavigationStack {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(scanFrames.indices, id: \.self) { index in
                                if let image = UIImage(data: scanFrames[index]) {
                                    Image(uiImage: image).resizable().scaledToFit()
                                        .accessibilityLabel("Fotogramma \(index + 1)")
                                }
                            }
                        }.padding()
                    }.navigationTitle("Fotogrammi LiDAR")
                        .toolbar { Button("Chiudi") { sheet = nil } }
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
        .alert("Rilievo", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") { problem = "" }
        } message: { Text(problem) }
    }

    private func changeWallPhoto(_ index: Int, _ photo: Data?) {
        var updated = record
        if updated.wallPhotos == nil { updated.wallPhotos = [:] }
        updated.wallPhotos?[index] = photo
        saveRecord(updated)
    }

    private func saveRecord(_ updated: SurveyRecord) {
        do { try saveEdits?(updated); record = updated }
        catch { problem = error.localizedDescription }
    }

    private enum Presentation: Identifiable {
        case model, documentation, frames, video(URL), share(URL), save(URL), folder(URL?)
        var id: String {
            switch self {
            case .model: return "model"
            case .documentation: return "documentation"
            case .frames: return "frames"
            case .video(let file): return file.lastPathComponent
            case .share: return "share"
            case .save: return "save"
            case .folder: return "folder"
            }
        }
    }

    private func export(_ format: SurveyPlanFormat? = nil, _ send: (URL) -> Void) {
        status = ""
        do {
            let drawing = try record.drawing(room: roomIndex, excluding: excluded)
            if let format {
                send(try format.export(drawing, rooms: exportRooms, area: roomArea))
            } else {
                send(try drawing.exportDXF())
            }
        } catch { problem = error.localizedDescription }
    }

    private func exportRevit(_ send: (URL) -> Void) {
        guard let drawing else { return }
        do { send(try SurveyRevitPackage.write(drawing, planId: record.id, room: roomIndex)) }
        catch { problem = error.localizedDescription }
    }

    private func exportMesh() {
        guard let drawing else { return }
        do {
            let url = try drawing.exportURL(extension: "ply")
            try SurveyMesh.ply(meshParts).write(to: url, options: .atomic)
            sheet = .share(url)
        } catch { problem = error.localizedDescription }
    }

    private func exportModel() {
        guard let drawing else { return }
        do {
            let boxes = SurveyModelView(record: record, room: roomIndex, excluding: excluded).model().boxes
            guard !boxes.isEmpty else { throw SurveyError(message: "Il modello non contiene elementi esportabili.") }
            let url = try drawing.exportURL(extension: "obj")
            try SurveyDrawing.obj(boxes).write(to: url, atomically: true, encoding: .utf8)
            sheet = .share(url)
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
                case .success: status = "Pacchetto salvato nella cartella Revit."
                case .failure:
                    problem = "La cartella Revit non è raggiungibile. Impostala di nuovo da Esporta per Revit."
                }
            }
        }
    }
}

private enum SurveyPlanFormat: String, CaseIterable, Identifiable {
    case pdf, png, jpg, svg, csv
    var id: Self { self }

    var title: String {
        switch self {
        case .pdf: return "Planimetria PDF"
        case .png: return "Immagine PNG"
        case .jpg: return "Immagine JPG"
        case .svg: return "Disegno vettoriale SVG"
        case .csv: return "Tabella misure CSV"
        }
    }

    var icon: String {
        switch self {
        case .png, .jpg: return "photo"
        case .csv: return "tablecells"
        default: return "doc"
        }
    }

    func export(_ drawing: SurveyDrawing, rooms: [SurveySpace], area: Double?) throws -> URL {
        let file = try drawing.exportURL(extension: rawValue)
        switch self {
        case .csv:
            try drawing.measurementsCSV(rooms: rooms, total: area).write(to: file, atomically: true, encoding: .utf8)
        case .svg:
            try drawing.svg().write(to: file, atomically: true, encoding: .utf8)
        case .pdf:
            let bounds = CGRect(x: 0, y: 0, width: 842, height: 595)
            try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: file) { renderer in
                renderer.beginPage()
                draw(drawing, area: area, in: bounds, context: renderer.cgContext)
            }
        case .png, .jpg:
            let bounds = CGRect(x: 0, y: 0, width: 1200, height: 850)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { renderer in
                draw(drawing, area: area, in: bounds, context: renderer.cgContext)
            }
            guard let data = self == .png ? image.pngData() : image.jpegData(compressionQuality: 0.9) else {
                throw SurveyError(message: "Non è stato possibile creare l’immagine.")
            }
            try data.write(to: file, options: .atomic)
        }
        return file
    }

    private func draw(_ drawing: SurveyDrawing, area: Double?, in bounds: CGRect, context: CGContext) {
        UIColor.white.setFill()
        context.fill(bounds)
        func label(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false) {
            (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .foregroundColor: UIColor(red: 0.10, green: 0.17, blue: 0.20, alpha: 1),
                .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
            ])
        }
        label(drawing.name, x: 44, y: 26, size: 24, bold: true)
        if let area {
            label("Superficie \(area.formatted(.number.precision(.fractionLength(2)))) m²", x: 44, y: 60, size: 13)
        }
        let layers = drawing.planLayers
        let segments = layers.flatMap(\.segments)
        guard let minX = segments.flatMap({ [$0.x1, $0.x2] }).min(),
              let maxX = segments.flatMap({ [$0.x1, $0.x2] }).max(),
              let minZ = segments.flatMap({ [$0.z1, $0.z2] }).min(),
              let maxZ = segments.flatMap({ [$0.z1, $0.z2] }).max(),
              [minX, maxX, minZ, maxZ].allSatisfy(\.isFinite) else { return }
        let width = CGFloat(maxX - minX), height = CGFloat(maxZ - minZ)
        let scale = min((bounds.width - 112) / max(width, 0.1), (bounds.height - 180) / max(height, 0.1))
        let left = (bounds.width - width * scale) / 2
        let top = 84 + (bounds.height - 160 - height * scale) / 2
        func point(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: left + CGFloat(x - minX) * scale, y: top + CGFloat(z - minZ) * scale)
        }
        let colors: [UIColor] = [.black, .systemTeal, .systemBlue, .darkGray]
        for (index, layer) in layers.enumerated() {
            context.setStrokeColor(colors[index].cgColor)
            context.setLineWidth(index == 0 ? 2.5 : 1.3)
            for line in layer.segments {
                context.move(to: point(line.x1, line.z1))
                context.addLine(to: point(line.x2, line.z2))
            }
            context.strokePath()
        }
        for room in drawing.labels {
            let location = point(room.x, room.z)
            label(room.name, x: location.x, y: location.y, size: 11, bold: true)
        }
        let bar = [10.0, 5, 2, 1, 0.5, 0.2, 0.1].first { CGFloat($0) * scale <= 130 } ?? 0.1
        let y = bounds.height - 42
        let barWidth = CGFloat(bar) * scale
        context.setStrokeColor(UIColor.darkGray.cgColor)
        context.setLineWidth(2)
        context.move(to: CGPoint(x: 44, y: y))
        context.addLine(to: CGPoint(x: 44 + barWidth, y: y))
        context.strokePath()
        label("\(bar.formatted()) m", x: 44, y: y + 5, size: 10)
    }
}

private struct SurveyDocumentationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notes: [SurveyNote]
    @State private var items: [SurveyEstimateItem]
    @State private var note = ""
    @State private var room = -1
    @State private var description = ""
    @State private var unit = "m²"
    @State private var quantity = "1"
    @State private var price = ""
    @State private var error = ""
    @State private var export: Export?
    @State private var editing: UUID?
    let plan: SurveyRecord
    let save: (SurveyRecord) throws -> Void

    private struct Export: Identifiable {
        let url: URL
        var id: URL { url }
    }

    init(plan: SurveyRecord, save: @escaping (SurveyRecord) throws -> Void) {
        self.plan = plan; self.save = save
        _notes = State(initialValue: plan.notes ?? [])
        _items = State(initialValue: plan.estimate ?? [])
    }

    private var rooms: [SurveySpace] { plan.rooms ?? [] }
    private var total: Decimal { items.reduce(.zero) { $0 + $1.subtotal } }
    private var drawing: SurveyDrawing? { try? plan.drawing(room: nil, excluding: plan.excludedFurniture ?? []) }

    var body: some View {
        NavigationStack {
            Form {
                notesSection
                estimateSection
                Section("Esporta documentazione") {
                    Button("Report PDF") { shareReport() }.disabled(drawing == nil)
                    Button("Preventivo CSV") { shareEstimate() }.disabled(items.isEmpty || drawing == nil)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Note e preventivo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        do {
                            var updated = plan
                            updated.notes = notes
                            updated.estimate = items
                            try save(updated)
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .sheet(item: $export) { file in SurveyShareSheet(file: file.url) { export = nil } }
        }
    }

    private var notesSection: some View {
        Section("Note del rilievo") {
            if !rooms.isEmpty {
                Picker("Riferimento", selection: $room) {
                    Text("Intera planimetria").tag(-1)
                    ForEach(rooms.indices, id: \.self) { Text(rooms[$0].name).tag($0) }
                }
            }
            TextField("Nuova nota", text: $note, axis: .vertical).accessibilityIdentifier("surveyNote")
            Button("Aggiungi nota") {
                let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                notes.append(.init(roomIndex: room < 0 ? nil : room, text: text))
                note = ""
            }.disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(notes) { item in
                VStack(alignment: .leading) {
                    Text(roomName(item)).font(.caption).foregroundStyle(.secondary)
                    Text(item.text)
                }
            }.onDelete { notes.remove(atOffsets: $0) }
        }
    }

    private var estimateSection: some View {
        Section("Preventivo") {
            ForEach(items) { item in
                Button {
                    editing = item.id
                    description = item.description
                    unit = item.unit
                    quantity = String(describing: item.quantity)
                    price = String(describing: item.unitPrice)
                } label: {
                    LabeledContent(item.description, value: item.subtotal.formatted(.currency(code: "EUR")))
                }
            }.onDelete { offsets in
                if offsets.contains(where: { items[$0].id == editing }) { resetLine() }
                items.remove(atOffsets: offsets)
            }
            TextField("Descrizione della voce", text: $description).accessibilityIdentifier("estimateDescription")
            TextField("Unità di misura", text: $unit)
            TextField("Quantità", text: $quantity).keyboardType(.decimalPad)
            TextField("Prezzo unitario (€)", text: $price).keyboardType(.decimalPad)
            if let area = plan.areaM2, area > 0 {
                Button("Usa la superficie della pianta") {
                    unit = "m²"
                    quantity = SurveyDrawing.metric(area)
                }
            }
            Button(editing == nil ? "Aggiungi voce" : "Aggiorna voce", action: addLine)
            if editing != nil { Button("Annulla modifica", action: resetLine) }
            LabeledContent("Totale", value: total.formatted(.currency(code: "EUR")))
        }
    }

    private func resetLine() {
        description = ""; unit = "m²"; quantity = "1"; price = ""; editing = nil
    }

    private func addLine() {
        func decimal(_ text: String) -> Decimal? {
            let plain = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard plain.range(of: #"^[0-9]{1,8}(\.[0-9]{1,5})?$"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX"))
        }
        let label = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let measure = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !measure.isEmpty, let count = decimal(quantity), count > 0, let rate = decimal(price) else {
            error = "Inserisci descrizione, unità, quantità positiva e prezzo in euro."
            return
        }
        let line = SurveyEstimateItem(id: editing ?? UUID(), description: label, unit: measure, quantity: count, unitPrice: rate)
        if let index = items.firstIndex(where: { $0.id == line.id }) { items[index] = line }
        else { items.append(line) }
        resetLine()
        error = ""
    }

    private func roomName(_ note: SurveyNote) -> String {
        guard let index = note.roomIndex, rooms.indices.contains(index) else { return "Intera planimetria" }
        return rooms[index].name
    }

    private func shareEstimate() {
        guard let drawing else { return }
        do {
            let url = try drawing.exportURL(extension: "csv")
            try SurveyDrawing.estimateCSV(items).write(to: url, atomically: true, encoding: .utf8)
            export = Export(url: url)
        } catch { self.error = error.localizedDescription }
    }

    private func shareReport() {
        guard let drawing else { return }
        do {
            let url = try drawing.exportURL(extension: "pdf")
            let page = CGRect(x: 0, y: 0, width: 595, height: 842)
            try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { renderer in
                renderer.beginPage()
                var y: CGFloat = 44
                func paragraph(_ text: String, size: CGFloat = 12, bold: Bool = false) {
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
                        .foregroundColor: UIColor.black
                    ]
                    var tail = text[...]
                    while !tail.isEmpty {
                        let end = tail.index(tail.startIndex, offsetBy: 360, limitedBy: tail.endIndex) ?? tail.endIndex
                        let block = String(tail[..<end]) as NSString
                        let maxWidth = page.width - 88
                        let height = ceil(block.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil).height)
                        if y + height > page.height - 44 { renderer.beginPage(); y = 44 }
                        block.draw(with: CGRect(x: 44, y: y, width: maxWidth, height: height + 2),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes, context: nil)
                        y += height + 8
                        tail = tail[end...]
                    }
                }
                paragraph(plan.name, size: 23, bold: true)
                if let area = plan.areaM2 { paragraph("Superficie: \(area.formatted(.number.precision(.fractionLength(2)))) m²") }
                if !notes.isEmpty { paragraph("Note del rilievo", size: 15, bold: true) }
                for note in notes { paragraph("\(roomName(note)): \(note.text)") }
                if !items.isEmpty {
                    paragraph("Preventivo", size: 15, bold: true)
                    for item in items {
                        paragraph("\(item.description) · \(item.quantity) \(item.unit) × \(item.unitPrice.formatted(.currency(code: "EUR"))) = \(item.subtotal.formatted(.currency(code: "EUR")))")
                    }
                    paragraph("Totale \(total.formatted(.currency(code: "EUR")))", bold: true)
                }
            }
            export = Export(url: url)
        } catch { self.error = error.localizedDescription }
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
                Text("\(furniture.filter { !excluded.contains($0.id) }.count) / \(furniture.count) visibili in pianta")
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
struct SurveyElevationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var wall: Int
    @State private var library: PhotosPickerItem?
    @State private var camera = false
    @State private var photos: [Int: Data]
    @State private var problem = ""
    let record: SurveyRecord
    let showPhotos: Bool
    var savePhoto: ((Int, Data?) -> Void)?

    init(record: SurveyRecord, initialWall: Int, showPhotos: Bool, savePhoto: ((Int, Data?) -> Void)? = nil) {
        self.record = record
        self.showPhotos = showPhotos
        self.savePhoto = savePhoto
        _wall = State(initialValue: record.walls.indices.contains(initialWall) ? initialWall : 0)
        _photos = State(initialValue: record.wallPhotos ?? [:])
    }

    var body: some View {
        NavigationStack {
            Form {
                if record.walls.indices.contains(wall) {
                    Picker("Parete", selection: $wall) {
                        ForEach(record.walls.indices, id: \.self) { Text("Parete \($0 + 1)").tag($0) }
                    }
                    let measured = record.wallHeight(wall)
                    let height = measured ?? 2.7
                    let width = record.walls[wall].length
                    drawing(width: width, height: height)
                        .frame(height: 270).listRowInsets(EdgeInsets())
                        .accessibilityLabel("Prospetto quotato della parete \(wall + 1)")
                    LabeledContent("Larghezza", value: SurveyCanvas.measure(width))
                    LabeledContent(measured == nil ? "Altezza indicativa" : "Altezza", value: SurveyCanvas.measure(height))
                    if showPhotos {
                        Section("Foto della parete") {
                            if let data = photos[wall], let image = UIImage(data: data) {
                                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Foto della parete")
                            }
                            if savePhoto != nil {
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    Button { camera = true } label: {
                                        Label("Scatta foto", systemImage: "camera")
                                    }
                                }
                                PhotosPicker(selection: $library, matching: .images) {
                                    Label("Scegli dalla galleria", systemImage: "photo.on.rectangle")
                                }
                                if photos[wall] != nil {
                                    Button("Rimuovi foto", role: .destructive) { setPhoto(nil, wall: wall) }
                                }
                                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Prospetti")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .fullScreenCover(isPresented: $camera) {
                Camera { image in
                    camera = false
                    if let image, let data = image.jpegData(compressionQuality: 0.75) { importPhoto(data, wall: wall) }
                }.ignoresSafeArea()
            }
            .onChange(of: library) { item in
                guard let item else { return }
                let target = wall
                Task { @MainActor in
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else {
                            problem = "Impossibile leggere la foto."
                            return
                        }
                        importPhoto(data, wall: target)
                    } catch { problem = error.localizedDescription }
                    library = nil
                }
            }
        }
    }

    private func importPhoto(_ data: Data, wall: Int) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.82) else {
            problem = "Formato della foto non leggibile."
            return
        }
        setPhoto(jpeg, wall: wall)
    }

    private func setPhoto(_ photo: Data?, wall: Int) {
        photos[wall] = photo
        problem = ""
        savePhoto?(wall, photo)
    }

    private func drawing(width: Double, height: Double) -> some View {
        Canvas { context, size in
            guard width > 0, height > 0, size.width > 86, size.height > 75 else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let unit = min((size.width - 86) / width, (size.height - 75) / height)
            let x = (size.width - width * unit) / 2 + 9
            let y = (size.height - height * unit) / 2 - 4
            let rect = CGRect(x: x, y: y, width: width * unit, height: height * unit)
            context.fill(Path(rect), with: .color(.secondary.opacity(0.09)))
            context.stroke(Path(rect), with: .color(.black), lineWidth: 1.4)
            for entry in (record.specifiedOpenings ?? []) where entry.wallIndex == wall {
                guard entry.symbol(in: record.walls) != nil else { continue }
                let bottom = max(0, min(height, entry.level)), top = min(height, bottom + entry.height)
                guard top > bottom else { continue }
                let frame = CGRect(x: x + entry.offset * unit, y: rect.maxY - top * unit,
                                   width: entry.width * unit, height: (top - bottom) * unit)
                context.fill(Path(frame), with: .color(entry.kind.glazed ? .cyan.opacity(0.18) : .white))
                context.stroke(Path(frame), with: .color(.black), lineWidth: 1)
                for i in 1..<entry.leafCount {
                    let sx = frame.minX + frame.width * Double(i) / Double(entry.leafCount)
                    var divider = Path()
                    divider.move(to: CGPoint(x: sx, y: frame.minY))
                    divider.addLine(to: CGPoint(x: sx, y: frame.maxY))
                    context.stroke(divider, with: .color(.black), lineWidth: 0.7)
                }
            }
            SurveyDimension.draw(context, a: CGPoint(x: rect.minX, y: rect.maxY), b: CGPoint(x: rect.maxX, y: rect.maxY),
                                 offset: CGVector(dx: 0, dy: 24), label: SurveyCanvas.measure(width), color: .black)
            SurveyDimension.draw(context, a: CGPoint(x: rect.minX, y: rect.minY), b: CGPoint(x: rect.minX, y: rect.maxY),
                                 offset: CGVector(dx: -24, dy: 0), label: SurveyCanvas.measure(height), color: .black)
        }
    }
}

private struct SurveyMeshView: UIViewRepresentable {
    let parts: [SurveyMesh.Part]
    let walls: [SurveyWall]
    let furnitureOpacity: Double
    let showCeiling: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling2X
        view.backgroundColor = UIColor(red: 0.88, green: 0.91, blue: 0.93, alpha: 1)
        view.accessibilityIdentifier = "surveyMeshScene"
        let scene = SCNScene()
        let ceiling = SCNNode(), furniture = SCNNode(), shell = SCNNode()
        ceiling.name = "Soffitto"
        furniture.name = "Arredi"
        for group in [ceiling, furniture, shell] { scene.rootNode.addChildNode(group) }
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = UIColor.white
        material.isDoubleSided = true
        for part in parts where part.valid {
            func source(_ data: Data, _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
                SCNGeometrySource(data: data, semantic: semantic, vectorCount: part.vertexCount, usesFloatComponents: true,
                                  componentsPerVector: components, bytesPerComponent: 4, dataOffset: 0,
                                  dataStride: components * 4)
            }
            let geometry = SCNGeometry(sources: [
                source(part.vertices, .vertex, 3), source(part.normals, .normal, 3), source(part.colors, .color, 4)
            ], elements: [SCNGeometryElement(data: part.indices, primitiveType: .triangles,
                                              primitiveCount: part.triangleCount, bytesPerIndex: 4)])
            geometry.materials = [material]
            let group = part.surface == .ceiling ? ceiling : part.surface == .furniture ? furniture : shell
            group.addChildNode(SCNNode(geometry: geometry))
        }
        let xs = walls.flatMap { [$0.x1, $0.x2] }
        let zs = walls.flatMap { [$0.z1, $0.z2] }
        let x = ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2
        let z = ((zs.min() ?? 0) + (zs.max() ?? 0)) / 2
        let span = max(3, (xs.max() ?? 0) - (xs.min() ?? 0), (zs.max() ?? 0) - (zs.min() ?? 0))
        let center = SCNVector3(x, 0.8, z)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 55
        camera.camera?.zFar = max(100, span * 8)
        camera.position = SCNVector3(x + span * 0.8, span * 1.05 + 1, z + span * 0.92)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 900
        scene.rootNode.addChildNode(ambient)
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .directional
        light.light?.intensity = 420
        light.position = camera.position
        light.look(at: center)
        scene.rootNode.addChildNode(light)
        view.scene = scene
        view.pointOfView = camera
        view.defaultCameraController.target = center
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let root = view.scene?.rootNode
        root?.childNode(withName: "Soffitto", recursively: false)?.isHidden = !showCeiling
        if let furniture = root?.childNode(withName: "Arredi", recursively: false) {
            furniture.isHidden = furnitureOpacity <= 0
            furniture.opacity = CGFloat(furnitureOpacity)
        }
    }
}

private struct SurveyModelView: UIViewRepresentable {
    let record: SurveyRecord
    let room: Int?
    let excluding: Set<UUID>
    var furnitureOpacity = 1.0

    func makeUIView(context: Context) -> SCNView {
        let preview = SCNView()
        preview.scene = makeScene()
        preview.allowsCameraControl = true
        preview.autoenablesDefaultLighting = false
        preview.antialiasingMode = .multisampling4X
        preview.backgroundColor = UIColor(red: 0.89, green: 0.92, blue: 0.94, alpha: 1)
        preview.accessibilityIdentifier = "surveyModelScene"
        return preview
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if let furniture = view.scene?.rootNode.childNode(withName: "Arredi", recursively: false) {
            furniture.isHidden = furnitureOpacity <= 0
            furniture.opacity = CGFloat(furnitureOpacity)
        }
    }

    func model() -> (walls: [SurveyWall], boxes: [SurveyModelBox]) {
        var boxes: [SurveyModelBox] = []
        let rooms = record.rooms ?? []
        let selected = rooms.indices.filter { room == nil || room == $0 }
        var walls: [SurveyWall] = []
        let openings = record.specifiedOpenings ?? []
        func addWall(_ edge: SurveyWall, bottom: Double, top: Double, depth: Double, label: String = "Parete") {
            guard edge.length > 0.001, top - bottom > 0.001 else { return }
            boxes.append(.init(width: edge.length, height: top - bottom, depth: depth,
                x: (edge.x1 + edge.x2) / 2, y: (bottom + top) / 2, z: (edge.z1 + edge.z2) / 2,
                angle: atan2(edge.z2 - edge.z1, edge.x2 - edge.x1), label: label))
        }
        for i in selected {
            let item = rooms[i]
            guard item.wallStart >= 0, item.wallCount > 0, item.wallStart + item.wallCount <= record.walls.count else { continue }
            let range = item.wallStart..<(item.wallStart + item.wallCount)
            let depth = item.wallThicknessM ?? 0.15
            for index in range {
                let wall = record.walls[index]
                let height = record.wallHeight(index) ?? 2.7
                walls.append(wall)
                let typed = openings.filter { $0.wallIndex == index }
                for segment in wall.cut(at: record.openings) {
                    addWall(segment, bottom: 0, top: height, depth: depth)
                }
                for item in typed {
                    guard let cut = item.symbol(in: record.walls)?.cut else { continue }
                    let sill = min(height, max(0, item.level))
                    let header = min(height, sill + item.height)
                    addWall(cut, bottom: 0, top: sill, depth: depth)
                    addWall(cut, bottom: header, top: height, depth: depth)
                    if item.kind.glazed {
                        addWall(cut, bottom: sill, top: header, depth: depth * 0.12, label: "Vetro")
                    }
                }
            }
        }
        if walls.isEmpty {
            walls = record.walls
            for wall in walls.flatMap({ $0.cut(at: record.openings) }) {
                addWall(wall, bottom: 0, top: 2.7, depth: 0.15)
            }
        }
        let furniture = (record.furniture ?? []).filter { !excluding.contains($0.id) && (room == nil || room == $0.roomIndex) }
        for item in furniture {
            guard item.outline.count == 4, let front = item.outline.first,
                  front.length > 0.01, item.outline[1].length > 0.01 else { continue }
            let x = item.outline.reduce(0.0) { $0 + $1.x1 } / 4
            let z = item.outline.reduce(0.0) { $0 + $1.z1 } / 4
            let height = item.heightM ?? 0.8
            boxes.append(.init(width: front.length, height: height, depth: item.outline[1].length,
                x: x, y: (item.baseM ?? 0) + height / 2, z: z, angle: atan2(front.z2 - front.z1, front.x2 - front.x1),
                label: "Oggetto_" + item.name))
        }
        return (walls, boxes)
    }

    private func makeScene() -> SCNScene {
        let scene = SCNScene()
        let (walls, boxes) = model()
        let furnishing = SCNNode()
        furnishing.name = "Arredi"
        scene.rootNode.addChildNode(furnishing)
        for box in boxes where box.label == "Parete" {
            let material = SurveyMaterials.surface(UIColor(red: 0.85, green: 0.82, blue: 0.77, alpha: 1), roughness: 0.86)
            let node = SurveyMaterials.box(box.width, box.height, box.depth, material, bevel: 0.002)
            node.position = SCNVector3(box.x, box.y, box.z)
            node.eulerAngles.y = Float(-box.angle)
            scene.rootNode.addChildNode(node)
        }
        for entry in record.specifiedOpenings ?? [] {
            if let room, let rooms = record.rooms, rooms.indices.contains(room) {
                let section = rooms[room]
                guard entry.wallIndex >= section.wallStart,
                      entry.wallIndex - section.wallStart < section.wallCount else { continue }
            }
            guard let cut = entry.symbol(in: record.walls)?.cut else { continue }
            let node = SurveyMaterials.opening(entry, available: (record.wallHeight(entry.wallIndex) ?? 2.7) - entry.level)
            node.position = SCNVector3((cut.x1 + cut.x2) / 2, entry.level, (cut.z1 + cut.z2) / 2)
            node.eulerAngles.y = Float(-atan2(cut.z2 - cut.z1, cut.x2 - cut.x1))
            scene.rootNode.addChildNode(node)
        }
        for item in record.furniture ?? [] where (room == nil || room == item.roomIndex) && !excluding.contains(item.id) {
            guard item.outline.count == 4, let front = item.outline.first,
                  front.length > 0.01, item.outline[1].length > 0.01 else { continue }
            let width = front.length, depth = item.outline[1].length, height = item.heightM ?? 0.8
            let node = SurveyMaterials.furnishing(item, width: width, depth: depth, height: height)
            node.position = SCNVector3(item.outline.reduce(0.0) { $0 + $1.x1 } / 4, (item.baseM ?? 0) + height / 2,
                                       item.outline.reduce(0.0) { $0 + $1.z1 } / 4)
            node.eulerAngles.y = Float(-atan2(front.z2 - front.z1, front.x2 - front.x1))
            furnishing.addChildNode(node)
        }
        let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
        let loX = xs.min() ?? 0, hiX = xs.max() ?? 1, loZ = zs.min() ?? 0, hiZ = zs.max() ?? 1
        let x = (loX + hiX) / 2, z = (loZ + hiZ) / 2
        let span = max(4, hiX - loX, hiZ - loZ)
        let floor = SCNFloor()
        floor.materials = [SurveyMaterials.surface(UIColor(red: 0.68, green: 0.64, blue: 0.57, alpha: 1), roughness: 0.76)]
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
        SurveyMaterials.light(scene, center: SCNVector3(x, 1, z), span: span)
        return scene
    }
}

struct SurveyOpeningPreview: UIViewRepresentable {
    let opening: SurveyOpening

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor.secondarySystemBackground
        view.accessibilityLabel = "Anteprima 3D del serramento"
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let scene = SCNScene()
        let model = SurveyMaterials.opening(opening, available: opening.height)
        scene.rootNode.addChildNode(model)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        let height = opening.height, span = max(opening.width * 1.3, height)
        let mid = SCNVector3(0, height / 2, 0)
        camera.position = SCNVector3(span * 0.65, height / 2 + span * 0.32, span * 2.2)
        camera.look(at: mid)
        scene.rootNode.addChildNode(camera)
        SurveyMaterials.light(scene, center: mid, span: span)
        view.scene = scene
        view.pointOfView = camera
    }
}

private enum SurveyMaterials {
    static func surface(_ color: UIColor, roughness: Double, metal: Double = 0) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = NSNumber(value: roughness)
        material.metalness.contents = NSNumber(value: metal)
        return material
    }

    static func box(_ w: Double, _ h: Double, _ d: Double, _ material: SCNMaterial, bevel: Double = 0) -> SCNNode {
        let shape = SCNBox(width: w, height: h, length: d, chamferRadius: min(bevel, w / 3, h / 3, d / 3))
        shape.materials = [material]
        return SCNNode(geometry: shape)
    }

    static func light(_ scene: SCNScene, center: SCNVector3, span: Double) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 470
        ambient.light?.color = UIColor(red: 0.88, green: 0.93, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 1250
        key.light?.color = UIColor(red: 1, green: 0.95, blue: 0.84, alpha: 1)
        key.light?.castsShadow = true
        key.light?.shadowRadius = 3
        key.light?.shadowSampleCount = 8
        key.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.position = SCNVector3(Double(center.x) + span, Double(center.y) + 2 * span, Double(center.z) + span * 0.45)
        key.look(at: center)
        scene.rootNode.addChildNode(key)
    }

    static func opening(_ opening: SurveyOpening, available: Double) -> SCNNode {
        let result = SCNNode()
        result.name = opening.kind.rawValue
        let w = opening.width, h = min(opening.height, available)
        guard w.isFinite, h.isFinite, w > 0.05, h > 0.05 else { return result }
        let glazed = opening.kind.glazed
        let frame = surface(glazed ? UIColor(white: 0.23, alpha: 1) : UIColor(red: 0.22, green: 0.13, blue: 0.08, alpha: 1),
                            roughness: 0.36, metal: glazed ? 0.48 : 0)
        let panel = surface(UIColor(red: 0.58, green: 0.36, blue: 0.21, alpha: 1), roughness: 0.44)
        let inset = surface(UIColor(red: 0.47, green: 0.28, blue: 0.16, alpha: 1), roughness: 0.46)
        let metal = surface(UIColor(white: 0.72, alpha: 1), roughness: 0.23, metal: 0.7)
        let glass = glazing()
        func part(_ width: Double, _ height: Double, _ depth: Double, _ x: Double, _ y: Double,
                  _ z: Double, _ material: SCNMaterial) {
            guard width > 0.002, height > 0.002 else { return }
            let node = box(width, height, depth, material, bevel: 0.003)
            node.position = SCNVector3(x, y, z)
            result.addChildNode(node)
        }
        let stile = min(0.055, w / 5, h / 5)
        part(stile, h, 0.095, -w / 2 + stile / 2, h / 2, 0, frame)
        part(stile, h, 0.095, w / 2 - stile / 2, h / 2, 0, frame)
        part(w, stile, 0.095, 0, h - stile / 2, 0, frame)
        let bottom = opening.kind == .window ? stile : opening.kind == .french ? 0.013 : 0.009
        if glazed { part(w, bottom, 0.095, 0, bottom / 2, 0, frame) }
        let cell = (w - 2 * stile) / Double(opening.leafCount)
        let freeHeight = h - stile - bottom
        let section = min(0.035, cell / 5, freeHeight / 5)
        for index in 0..<opening.leafCount {
            let x = -w / 2 + stile + (Double(index) + 0.5) * cell
            let z = opening.kind == .sliding && index.isMultiple(of: 2) ? -0.024 : 0
            let leafWidth = cell - 0.006, leafHeight = freeHeight - 0.008, middle = bottom + freeHeight / 2
            guard leafWidth > 0.02, leafHeight > 0.02 else { continue }
            if glazed {
                part(leafWidth - 2 * section, leafHeight - 2 * section, 0.009, x, middle, z, glass)
                for direction in [-1.0, 1.0] {
                    part(section, leafHeight, 0.052, x + direction * (leafWidth - section) / 2, middle, z, frame)
                    part(leafWidth, section, 0.052, x, middle + direction * (leafHeight - section) / 2, z, frame)
                }
            } else {
                part(leafWidth, leafHeight, 0.044, x, middle, z, panel)
                if leafWidth > 0.15 {
                    for face in [-1.0, 1.0] {
                        part(leafWidth * 0.72, leafHeight * 0.56, 0.004, x, middle + leafHeight * 0.11, z + face * 0.022, inset)
                        part(leafWidth * 0.72, leafHeight * 0.16, 0.004, x, middle - leafHeight * 0.31, z + face * 0.022, inset)
                    }
                }
            }
            if cell > 0.13 {
                let hand = index.isMultiple(of: 2) != opening.reverseHinge ? 1.0 : -1.0
                let handleX = x + hand * (cell / 2 - min(0.055, cell * 0.18))
                let handleY = bottom + leafHeight * 0.46
                for face in [-1.0, 1.0] {
                    part(0.020, 0.085, 0.009, handleX, handleY, z + face * 0.030, metal)
                    part(min(cell * 0.32, 0.087), 0.014, 0.022, handleX - hand * min(cell * 0.10, 0.025),
                         handleY + 0.018, z + face * 0.046, metal)
                }
            }
        }
        return result
    }

    private static func glazing() -> SCNMaterial {
        let glass = surface(UIColor(red: 0.66, green: 0.83, blue: 0.88, alpha: 1), roughness: 0.12)
        glass.transparency = 0.37
        glass.isDoubleSided = true
        glass.writesToDepthBuffer = false
        return glass
    }

    static func furnishing(_ item: SurveyFurniture, width w: Double, depth d: Double, height h: Double) -> SCNNode {
        let neutral = surface(UIColor(red: 0.53, green: 0.55, blue: 0.52, alpha: 1), roughness: 0.74)
        if let images = item.facePhotos, !images.isEmpty {
            let node = box(w, h, d, neutral)
            node.geometry?.materials = ["front", "right", "back", "left", "top", "bottom"].map { face in
                guard let data = images[face], let texture = UIImage(data: data) else { return neutral }
                let material = surface(.white, roughness: 0.83)
                material.diffuse.contents = texture
                return material
            }
            return node
        }
        guard let fixture = item.fixture else { return box(w, h, d, neutral, bevel: 0.025) }
        let root = SCNNode()
        let ceramic = surface(UIColor(white: 0.94, alpha: 1), roughness: 0.22)
        let inside = surface(UIColor(white: 0.78, alpha: 1), roughness: 0.28)
        let chrome = surface(UIColor(white: 0.66, alpha: 1), roughness: 0.24, metal: 0.73)
        func part(_ width: Double, _ height: Double, _ depth: Double, _ x: Double, _ y: Double, _ z: Double,
                  _ material: SCNMaterial, _ radius: Double) {
            let node = box(width, height, depth, material, bevel: radius)
            node.position = SCNVector3(x, y - h / 2, z)
            root.addChildNode(node)
        }
        if fixture == .shower {
            part(w, h * 0.055, d, 0, h * 0.0275, 0, ceramic, 0.014)
            let glass = glazing()
            let thickness = min(w, d, h) * 0.021
            part(w, h * 0.945, thickness, 0, h * 0.5275, d / 2 - thickness / 2, glass, 0)
            part(thickness, h * 0.945, d, -w / 2 + thickness / 2, h * 0.5275, 0, glass, 0)
            for x in [-w / 2 + thickness, w / 2 - thickness] {
                part(thickness, h * 0.945, thickness, x, h * 0.5275, d / 2, chrome, 0)
            }
            part(w, thickness, thickness, 0, h - thickness / 2, d / 2, chrome, 0)
        } else {
            let bowl = fixture == .wc ? 0.57 : 0.86
            part(w * 0.48, h * bowl * 0.86, d * 0.47, 0, h * bowl * 0.43, 0, ceramic, 0.058)
            part(w, h * 0.22, d * 0.80, 0, h * bowl, d * 0.075, ceramic, 0.09)
            part(w * 0.73, h * 0.023, d * 0.56, 0, h * (bowl + 0.109), d * 0.09, inside, 0.050)
            if fixture == .wc {
                part(w * 0.9, h * 0.43, d * 0.23, 0, h * 0.785, -d * 0.365, ceramic, 0.029)
            } else {
                part(w * 0.055, h * 0.16, d * 0.07, 0, h * 0.92, -d * 0.25, chrome, 0.012)
                part(w * 0.054, h * 0.035, d * 0.16, 0, h * 0.98, -d * 0.20, chrome, 0.010)
            }
        }
        return root
    }
}
