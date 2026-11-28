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

    var body: some View {
        Form {
            SurveyFurnitureControls(furniture: localFurniture, excluded: furnitureVisibility)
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
                Button { sheet = .documentation } label: {
                    Label("Note e preventivo", systemImage: "list.clipboard")
                }.accessibilityIdentifier("surveyDocumentation")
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
            case .documentation:
                SurveyDocumentationView(plan: record) { updated in
                    try saveEdits?(updated)
                    record = updated
                    sheet = nil
                }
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
        .alert("Rilievo", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") { problem = "" }
        } message: { Text(problem) }
    }

    private func saveRecord(_ updated: SurveyRecord) {
        do { try saveEdits?(updated); record = updated }
        catch { problem = error.localizedDescription }
    }

    private enum Presentation: Identifiable {
        case model, edit, documentation, video(URL), share(URL), save(URL), folder(URL?)
        var id: String {
            switch self {
            case .model: return "model"
            case .edit: return "edit"
            case .documentation: return "documentation"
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
                case .success: status = "DXF salvato nella cartella Revit."
                case .failure:
                    problem = "La cartella Revit non è raggiungibile. Impostala di nuovo da Esporta DXF."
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
            let height = item.heightM ?? 2.7, depth = item.wallThicknessM ?? 0.15
            for index in range {
                let wall = record.walls[index]
                walls.append(wall)
                let typed = openings.filter { $0.wallIndex == index }
                for segment in wall.cut(at: record.openings) {
                    addWall(segment, bottom: 0, top: height, depth: depth)
                }
                for item in typed {
                    guard let cut = item.symbol(in: record.walls)?.cut else { continue }
                    let sill = min(height, max(0, item.sill))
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
                x: x, y: height / 2, z: z, angle: atan2(front.z2 - front.z1, front.x2 - front.x1),
                label: "Oggetto_" + item.name))
        }
        return (walls, boxes)
    }

    private func makeScene() -> SCNScene {
        let scene = SCNScene()
        let (walls, boxes) = model()
        for box in boxes {
            let object = box.label.hasPrefix("Oggetto_")
            let shape = SCNBox(width: box.width, height: box.height, length: box.depth, chamferRadius: object ? 0.015 : 0)
            let color: UIColor
            switch box.label {
            case "Vetro": color = UIColor.systemTeal.withAlphaComponent(0.34)
            case "Parete": color = .systemGray5
            default: color = UIColor(red: 0.61, green: 0.72, blue: 0.74, alpha: 1)
            }
            shape.firstMaterial?.diffuse.contents = color
            let node = SCNNode(geometry: shape)
            node.position = SCNVector3(box.x, box.y, box.z)
            node.eulerAngles.y = Float(-box.angle)
            node.name = box.label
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
