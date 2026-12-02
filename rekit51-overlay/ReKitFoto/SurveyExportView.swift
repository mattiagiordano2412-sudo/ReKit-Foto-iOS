import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AVKit
import SceneKit
import SceneKit.ModelIO
import ModelIO
import PhotosUI
import ImageIO
import CoreImage

struct SurveyPersonalModel: Codable, Identifiable {
    var id: UUID
    var name: String
    var width: Double
    var depth: Double
    var height: Double
    var kind: SurveyCatalogItem?

    func make(room: Int, center: SurveyPoint, angle: Double = 0) -> SurveyFurniture? {
        var group = SurveyObjectGroup.furniture
        var fixture: SurveyFixture?
        if case .fixture(let type)? = kind {
            group = .fixtures
            fixture = type
        }
        guard var item = SurveyObjectPlacement.make(name: name, group: group, roomIndex: room, center: center,
                 width: width, depth: depth, angle: angle, height: height) else { return nil }
        item.fixture = fixture
        item.personalModelID = id
        return item
    }
}

enum SurveyPersonalLibrary {
    struct BundledModel: Decodable {
        let model: SurveyPersonalModel
        let file: String
        let author: String
        let originalTitle: String
        let source: URL
        let license: String
        let licenseURL: URL
        let turned: Bool?
    }

    private static let bundledDirectory = Bundle.main.resourceURL?
        .appendingPathComponent("SurveyAssets/Library", isDirectory: true)

    private static let catalog: [BundledModel] = {
        guard let url = bundledDirectory?.appendingPathComponent("Catalog.json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([BundledModel].self, from: data)) ?? []
    }()

    private static let directory = URL.applicationSupportDirectory
        .appendingPathComponent("ReKitFoto/ModelliPersonali", isDirectory: true)

    static func bundledModel(_ id: UUID) -> BundledModel? { catalog.first { $0.model.id == id } }

    static func modelURL(_ id: UUID) -> URL {
        if let bundle = bundledDirectory, let entry = bundledModel(id) {
            return bundle.appendingPathComponent(entry.file)
        }
        return directory.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("modello.usdz")
    }

    static func models() -> [SurveyPersonalModel] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        let personal = folders.compactMap { folder -> SurveyPersonalModel? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("modello.json")),
                  let model = try? JSONDecoder().decode(SurveyPersonalModel.self, from: data),
                  folder.lastPathComponent == model.id.uuidString,
                  FileManager.default.fileExists(atPath: modelURL(model.id).path) else { return nil }
            return model
        }
        let ready = catalog.map(\.model).filter { FileManager.default.fileExists(atPath: modelURL($0.id).path) }
        return (ready + personal).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func setKind(_ kind: SurveyCatalogItem?, for model: SurveyPersonalModel) throws {
        var updated = model
        updated.kind = kind
        let metadata = modelURL(model.id).deletingLastPathComponent().appendingPathComponent("modello.json")
        try JSONEncoder().encode(updated).write(to: metadata, options: .atomic)
    }

    static func bestMatch(_ kind: SurveyCatalogItem, size: SIMD3<Float>, in models: [SurveyPersonalModel]) -> UUID? {
        func distance(_ model: SurveyPersonalModel) -> Double {
            abs(log(model.width / Double(size.x))) + abs(log(model.height / Double(size.y)))
                + abs(log(model.depth / Double(size.z)))
        }
        let matches = models.filter { $0.kind == kind }
        guard size.x > 0, size.y > 0, size.z > 0 else { return matches.first?.id }
        return matches.min { distance($0) < distance($1) }?.id
    }

    private static func inferredKind(_ name: String) -> SurveyCatalogItem? {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let kinds: [String: SurveyCatalogItem] = [
            "wc": .fixture(.wc), "toilet": .fixture(.wc), "bidet": .fixture(.bidet),
            "lavabo": .fixture(.basin), "basin": .fixture(.basin), "vanity": .fixture(.basin),
            "vasca": .fixture(.tub), "bathtub": .fixture(.tub), "tub": .fixture(.tub),
            "doccia": .fixture(.shower), "shower": .fixture(.shower),
            "sofa": .furniture(.sofa), "divano": .furniture(.sofa),
            "chaise": .furniture(.sectional), "sectional": .furniture(.sectional), "penisola": .furniture(.sectional),
            "table": .furniture(.table), "tavolo": .furniture(.table),
            "chair": .furniture(.chair), "sedia": .furniture(.chair),
            "radiator": .furniture(.radiator), "radiatore": .furniture(.radiator), "tesi": .furniture(.radiator)
        ]
        let candidates = words.compactMap { kinds[String($0)] }
        if candidates.first == .furniture(.sofa), candidates.contains(.furniture(.sectional)) { return .furniture(.sectional) }
        return candidates.first
    }

    static func add(_ source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard source.pathExtension.lowercased() == "usdz" else { throw InvalidModel() }

        let id = UUID()
        let files = FileManager.default
        let staging = directory.appendingPathComponent("." + id.uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("modello.usdz")
        try files.copyItem(at: source, to: copy)
        let name = source.deletingPathExtension().lastPathComponent
        if models().contains(where: { files.contentsEqual(atPath: modelURL($0.id).path, andPath: copy.path) }) {
            return
        }
        guard let asset = loadAsset(copy) else { throw InvalidModel() }
        let model = SurveyPersonalModel(id: id, name: name, width: asset.width, depth: asset.depth,
                                        height: asset.height, kind: inferredKind(name))
        try JSONEncoder().encode(model).write(to: staging.appendingPathComponent("modello.json"), options: .atomic)
        try files.moveItem(at: staging, to: modelURL(id).deletingLastPathComponent())
    }

    static func loadAsset(_ url: URL) -> (node: SCNNode, width: Double, depth: Double, height: Double)? {
        guard let scene = try? SCNScene(url: url, options: [.flattenScene: false, .convertToYUp: true]) else { return nil }
        let asset = SCNNode()
        for node in scene.rootNode.childNodes { asset.addChildNode(node.clone()) }
        asset.enumerateChildNodes { node, _ in
            node.camera = nil
            node.light = nil
        }
        let bounds = asset.boundingBox
        let width = Double(bounds.max.x - bounds.min.x)
        let height = Double(bounds.max.y - bounds.min.y)
        let depth = Double(bounds.max.z - bounds.min.z)
        guard [width, height, depth].allSatisfy({ $0.isFinite && $0 > 0.0001 }) else { return nil }
        asset.position = SCNVector3(-Double(bounds.min.x + bounds.max.x) / 2,
                                    -Double(bounds.min.y + bounds.max.y) / 2,
                                    -Double(bounds.min.z + bounds.max.z) / 2)
        return (asset, width, depth, height)
    }

    private struct InvalidModel: LocalizedError {
        var errorDescription: String? { "Il file non contiene un modello USDZ valido." }
    }
}

struct SurveyImportedModel: Identifiable {
    private static let supportedExtensions = ["usdz", "obj"]
    static let contentTypes = supportedExtensions.compactMap { UTType(filenameExtension: $0) }
    let id: UUID
    let url: URL
    var title: String? = nil

    var name: String { title ?? url.deletingPathExtension().lastPathComponent }

    private static var directory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ImportedFurniture", isDirectory: true)
    }

    static func file(for id: UUID) -> URL? {
        let existing = SurveyPersonalLibrary.modelURL(id)
        if FileManager.default.fileExists(atPath: existing.path) { return existing }
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        if let usdz = files.first(where: { $0.pathExtension.lowercased() == "usdz" }) { return usdz }
        return files.first { $0.pathExtension.lowercased() == "obj" }
    }

    static func list() -> [Self] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let imported = folders.compactMap { folder -> Self? in
            guard let id = UUID(uuidString: folder.lastPathComponent), let url = file(for: id) else { return nil }
            return Self(id: id, url: convertedOBJ(url))
        }
        let existing = SurveyPersonalLibrary.models().map {
            Self(id: $0.id, url: SurveyPersonalLibrary.modelURL($0.id), title: $0.name)
        }
        return (imported + existing).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func importFile(_ source: URL) throws -> (Self, Size) {
        guard supportedExtensions.contains(source.pathExtension.lowercased()) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(source.lastPathComponent)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try manager.copyItem(at: source, to: url)
            let modelURL = convertedOBJ(url)
            guard let (_, _, size) = geometry(at: modelURL) else { throw CocoaError(.fileReadCorruptFile) }
            return (Self(id: id, url: modelURL), size)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    static func bundledURL(_ model: SurveyBundledFurniture) -> URL? {
        Bundle.main.url(forResource: model.rawValue, withExtension: "usdz", subdirectory: "SurveyAssets/Furniture")
    }

    private static func convertedOBJ(_ url: URL) -> URL {
        guard url.pathExtension.lowercased() == "obj" else { return url }
        let destination = url.deletingPathExtension().appendingPathExtension("usdz")
        if MDLAsset.canExportFileExtension("usdz") {
            let asset = MDLAsset(url: url)
            if asset.count > 0 {
                asset.loadTextures()
                try? asset.export(to: destination)
            }
        }
        if geometry(at: destination) != nil { return destination }
        try? FileManager.default.removeItem(at: destination)
        if let file = try? Data(contentsOf: url), let source = String(data: file, encoding: .utf8),
           let layer = SurveyOBJPackage.layer(source) {
            try? StoredZIP.write([("Furniture.usda", layer)], to: destination, usdAlignment: true)
            if geometry(at: destination) != nil { return destination }
            try? FileManager.default.removeItem(at: destination)
        }
        return url
    }

    typealias Size = (width: Double, height: Double, depth: Double)

    static func geometry(at url: URL, convertUnits: Bool = true) -> (SCNNode, (min: SCNVector3, max: SCNVector3), Size)? {
        var options: [SCNSceneSource.LoadingOption: Any] = [.flattenScene: false]
        options[.convertToYUp] = true
        if convertUnits {
            options[.convertUnitsToMeters] = 1.0
        }
        let scene: SCNScene
        if url.pathExtension.lowercased() == "obj" {
            let model = MDLAsset(url: url)
            guard model.count > 0 else { return nil }
            model.loadTextures()
            scene = SCNScene(mdlAsset: model)
        } else {
            guard let loaded = try? SCNScene(url: url, options: options) else { return nil }
            scene = loaded
        }
        let asset = SCNNode()
        for node in scene.rootNode.childNodes { asset.addChildNode(node.clone()) }
        asset.enumerateChildNodes { node, _ in
            node.camera = nil
            node.light = nil
        }
        let bounds = asset.boundingBox
        let size: Size = (Double(bounds.max.x - bounds.min.x), Double(bounds.max.y - bounds.min.y),
                          Double(bounds.max.z - bounds.min.z))
        guard [size.width, size.height, size.depth].allSatisfy({ $0.isFinite && $0 > 0.0001 }) else { return nil }
        return (asset, bounds, size)
    }
}

struct SurveyImportedPreview: View {
    let url: URL
    @State private var scene: SCNScene?
    @State private var camera: SCNNode?

    var body: some View {
        Group {
            if let scene, let camera {
                SceneView(scene: scene, pointOfView: camera, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                    .accessibilityLabel("Anteprima 3D del modello")
            } else {
                Text("Anteprima 3D non disponibile").foregroundStyle(.secondary)
            }
        }.task(id: url) {
            scene = nil
            camera = nil
            guard let (asset, bounds, size) = SurveyImportedModel.geometry(at: url) else { return }
            let preview = SCNScene()
            let extent = max(size.width, max(size.height, size.depth))
            asset.scale = SCNVector3(1 / extent, 1 / extent, 1 / extent)
            asset.position = SCNVector3(-Double(bounds.min.x + bounds.max.x) / (2 * extent),
                                        -Double(bounds.min.y + bounds.max.y) / (2 * extent),
                                        -Double(bounds.min.z + bounds.max.z) / (2 * extent))
            preview.rootNode.addChildNode(asset)
            let eye = SCNNode()
            eye.camera = SCNCamera()
            eye.position = SCNVector3(1.6, 1.1, 2)
            preview.rootNode.addChildNode(eye)
            eye.look(at: SCNVector3Zero)
            scene = preview
            camera = eye
        }
    }
}

struct SurveyFurnitureLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @State private var models: [SurveyImportedModel] = []
    @State private var showingImporter = false
    @State private var importProblem = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showingImporter = true } label: {
                        Label("Importa modelli 3D", systemImage: "plus")
                    }.accessibilityIdentifier("importFurnitureModels")
                } footer: {
                    Text("Seleziona file USDZ o OBJ. Gli arredi importati sono disponibili in tutti i rilievi di questo dispositivo.")
                }
                Section("Modelli personali") {
                    if models.isEmpty {
                        Text("Nessun modello importato").foregroundStyle(.secondary)
                    }
                    ForEach(models) { model in
                        NavigationLink {
                            SurveyImportedPreview(url: model.url).navigationTitle(model.name)
                        } label: {
                            LabeledContent(model.name, value: model.url.pathExtension.uppercased())
                        }
                    }
                }
                ForEach(SurveyCatalogItem.sections, id: \.self) { category in
                    let entries = SurveyBundledFurniture.allCases.filter { $0.category == category }
                    if !entries.isEmpty {
                        Section(category) {
                            ForEach(entries) { model in
                                if let url = SurveyImportedModel.bundledURL(model) {
                                    NavigationLink {
                                        SurveyImportedPreview(url: url).navigationTitle(model.details.name)
                                    } label: {
                                        LabeledContent(model.details.name, value: "USDZ")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Libreria arredi")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
            }
            .onAppear { models = SurveyImportedModel.list() }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: SurveyImportedModel.contentTypes,
                          allowsMultipleSelection: true, onCompletion: importModels)
            .alert("Importazione arredi", isPresented: Binding(get: { !importProblem.isEmpty },
                                                            set: { if !$0 { importProblem = "" } })) {
                Button("OK") { importProblem = "" }
            } message: {
                Text(importProblem)
            }
        }
    }

    private func importModels(_ result: Result<[URL], Error>) {
        do {
            var failures: [String] = []
            for url in try result.get() {
                do { _ = try SurveyImportedModel.importFile(url) }
                catch { failures.append(url.lastPathComponent) }
            }
            models = SurveyImportedModel.list()
            if !failures.isEmpty {
                importProblem = "Impossibile leggere i seguenti file.\n" + failures.joined(separator: "\n")
            }
        } catch {
            importProblem = error.localizedDescription
        }
    }
}

struct SurveyDetail: View {
    @State private var record: SurveyRecord
    @StateObject private var disto: DistoConnection
    let videoFolder: URL
    let saveEdits: ((SurveyRecord) throws -> Void)?
    let otherPlans: [SurveyRecord]
    let onScan: ((SurveyRecord) -> Void)?
    @State private var choosePlan = false
    @State private var sketchRoom = false
    @State private var edit = false
    @State private var elevations = false
    @State private var verticalSections = false
    @State private var showFurniture3D = true
    @State private var opacity3D = 1.0
    @State private var showLiDARMesh = false
    @State private var showCeiling = false
    @State private var showSoffits = true
    @State private var edit3DOpening: SurveyOpening?
    @State private var modelRevision = 0
    @State private var showDollhouse = false
    @State private var cameraReset = 0
    @State private var geometryRevision = 0
    @State private var selected3DFurniture: UUID?
    @State private var edit3DFurniture: SurveyFurniture?
    @State private var sectionSettings = false
    @State private var sectionInput = ""
    @State private var sectionEnabled = true
    @State private var floorSelection: FloorSelection?
    @State private var floorSaveError = ""
    private struct FloorSelection: Identifiable {
        let id: Int
    }
    @AppStorage("surveyShowPlanDimensions") private var showPlanDimensions = true
    @AppStorage("surveyShowColoredDimensions") private var showColoredDimensions = false
    @State private var room = -1

    @State private var sheet: Presentation?
    @State private var problem = ""
    @State private var status = ""
    @State private var delivering = false
    @State private var checkedMergedRoomPositions = false

    init(record: SurveyRecord, videoFolder: URL, saveEdits: ((SurveyRecord) throws -> Void)? = nil,
         otherPlans: [SurveyRecord] = [], onScan: ((SurveyRecord) -> Void)? = nil,
         sharedDisto: DistoConnection? = nil) {
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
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
                if saveEdits != nil {
                    Button { edit = true } label: {
                        Label("Modifica rilievo", systemImage: "pencil.and.ruler")
                    }.accessibilityIdentifier("editPlan")
                }
                SurveyCanvas(walls: drawing.geometry.walls, openings: drawing.geometry.openings,
                             furniture: drawing.furniture, openingSymbols: drawing.symbols.flatMap(\.geometry),
                             wallFaces: drawing.wallFaces, wallPresentation: drawing.presentation,
                             interactiveViewport: true, singleFingerViewportPan: false,
                             showDimensions: showPlanDimensions,
                             wallDepths: drawWallDepths(drawing),
                             dimensionOffsets: displayedDimensionOffsets).frame(height: 260)
                Toggle("Mostra quote in pianta", isOn: $showPlanDimensions)
                Button { sheet = .model } label: { Label("Apri modello 3D", systemImage: "cube.transparent") }
                    .accessibilityIdentifier("survey3D")
                Button { showDollhouse = true } label: { Label("Apri planimetria 3D", systemImage: "cube.fill") }
                    .accessibilityIdentifier("surveyColoredPlan")
                Button { elevations = true } label: { Label("Prospetti quotati", systemImage: "rectangle.portrait") }
                    .accessibilityIdentifier("openSurveyElevations")
                Button { verticalSections = true } label: {
                    Label("Sezioni verticali", systemImage: "square.split.2x1")
                }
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
        .onAppear {
            guard !checkedMergedRoomPositions else { return }
            checkedMergedRoomPositions = true
            record = record.restoringMergedRoomPositions()
        }
        .confirmationDialog("Aggiungi locali dal rilievo", isPresented: $choosePlan, titleVisibility: .visible) {
            ForEach(availablePlans) { other in
                Button(other.name) { saveRecord(record.appending(other, includeVideos: false)) }
            }
        }
        .sheet(isPresented: $sketchRoom) {
            SurveySketchView(project: record.projectId, planName: record.name,
                             roomName: "Locale " + String((record.rooms?.count ?? 0) + 1),
                             showPlanName: false, sharedDisto: disto) { addition in
                let updated = record.appending(addition, includeVideos: false)
                try saveEdits?(updated)
                record = updated
            }
        }
        .fullScreenCover(isPresented: $edit) {
            SurveyPlanEditor(initial: record, sharedDisto: disto) { updated in
                try saveEdits?(updated)
                record = updated
                edit = false
            }
        }
        .sheet(isPresented: $verticalSections) {
            SurveyVerticalSectionView(record: record, initialWall: exportRooms.first?.wallStart ?? 0,
                                      saveGeometry: saveEdits == nil ? nil : replaceGeometry, sharedDisto: disto)
        }
        .sheet(isPresented: $elevations) {
            SurveyElevationView(record: record, initialWall: exportRooms.first?.wallStart ?? 0, showPhotos: true,
                                savePhoto: saveEdits == nil ? nil : changeWallPhoto, saveGeometry: saveEdits == nil ? nil : replaceGeometry, sharedDisto: disto)
        }
        .fullScreenCover(isPresented: $showDollhouse) {
            SurveyModelView(record: record, room: roomIndex, excluding: excluded,
                            furnitureOpacity: showFurniture3D ? opacity3D : 0,
                            coloredPlan: true, showPlanDimensions: showColoredDimensions,
                            onFloorPicked: saveEdits == nil ? nil : { floorSelection = .init(id: $0) },
                            sectionHeight: record.showFullHeight == true ? nil : (record.sectionHeight ?? 1.02),
                            selectedFurniture: showFurniture3D ? selected3DFurniture : nil,
                            furniturePicked: { selected3DFurniture = $0 }, revision: geometryRevision)
                .id(cameraReset)
                .ignoresSafeArea()
                .overlay(alignment: .top) {
                    HStack {
                        Button { showDollhouse = false } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                                .accessibilityLabel("Chiudi")
                        }.accessibilityIdentifier("closeSurveyDollhouse").background(.regularMaterial, in: Circle())
                        Text("Planimetria 3D").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(.regularMaterial, in: Capsule())
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { cameraReset += 1 } label: {
                            Image(systemName: "viewfinder").frame(width: 44, height: 44)
                                .accessibilityLabel("Inquadra dall’alto")
                        }.background(.regularMaterial, in: Circle())
                        Menu {
                            Toggle("Mostra quote", isOn: $showColoredDimensions)
                            Toggle("Mostra arredi", isOn: $showFurniture3D)
                            Button {
                                sectionEnabled = record.showFullHeight != true
                                sectionInput = (record.sectionHeight ?? 1.02).formatted(.number.grouping(.never))
                                sectionSettings = true
                            } label: { Label("Quota di sezione", systemImage: "square.split.2x1") }
                                .accessibilityIdentifier("surveySection")
                            if selected3DFurniture != nil { Button("Deseleziona arredo") { selected3DFurniture = nil } }
                            if saveEdits != nil {
                                ForEach((record.rooms ?? []).indices.filter { roomIndex == nil || roomIndex == $0 }, id: \.self) { index in
                                    Button("Pavimento — " + (record.rooms?[index].name ?? "Locale")) {
                                        floorSelection = .init(id: index)
                                    }
                                }
                            }
                            if Bundle.main.url(forResource: "Credits", withExtension: "json", subdirectory: "SurveyAssets") != nil {
                                Link("Asset 3D Poly Haven (CC0)", destination: URL(string: "https://polyhaven.com/license")!)
                            }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                .accessibilityLabel("Opzioni planimetria 3D")
                        }.background(.regularMaterial, in: Circle())
                    }.foregroundStyle(.primary).padding(.horizontal, 14).padding(.top, 4)
                }
                .overlay(alignment: .bottom) { selectedFurnitureBar }
                .sheet(item: $floorSelection) { selection in floorPicker(selection.id) }
                .sheet(isPresented: $sectionSettings) { sectionForm }
                .sheet(item: $edit3DFurniture) { item in
                    SurveyObjectEditor(item: item, rooms: record.rooms ?? [], sharedDisto: disto) { replacement in
                        var updated = record
                        guard let index = updated.furniture?.firstIndex(where: { $0.id == replacement.id }) else { return }
                        updated.furniture?[index] = replacement
                        do { try replaceGeometry(updated); edit3DFurniture = nil }
                        catch { problem = error.localizedDescription; edit3DFurniture = nil }
                    }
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
                    VStack(spacing: 0) {
                        if !meshParts.isEmpty {
                            Picker("Vista 3D", selection: $showLiDARMesh) {
                                Text("Mesh LiDAR").tag(true)
                                Text("Modello tecnico").tag(false)
                            }.pickerStyle(.segmented).padding(.horizontal)
                        }
                        let soffitVolumes = record.soffits(in: roomIndex)
                        if showLiDARMesh, !meshParts.isEmpty, let drawing {
                            SurveyMeshView(parts: meshParts, walls: drawing.geometry.walls, volumes: soffitVolumes,
                                           furnitureOpacity: showFurniture3D ? opacity3D : 0,
                                           showCeiling: showCeiling, showSoffits: showSoffits)
                                .id(modelRevision)
                            if meshParts.contains(where: { $0.surface == .ceiling }) {
                                Toggle("Mostra soffitto", isOn: $showCeiling).padding(.horizontal)
                            }
                        } else {
                            SurveyModelView(record: record, room: roomIndex, excluding: excluded,
                                            furnitureOpacity: showFurniture3D ? opacity3D : 0,
                                            onOpeningPicked: saveEdits == nil ? nil : pick3DOpening,
                                            showSoffitVolumes: showSoffits)
                                .id(modelRevision)
                        }
                        if !soffitVolumes.isEmpty || (showLiDARMesh && meshParts.contains { $0.surface == .soffit }) {
                            Toggle("Controsoffitti", isOn: $showSoffits)
                                .accessibilityIdentifier("surveySoffitLayer").padding(.horizontal)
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
                        .sheet(item: $edit3DOpening) { entry in
                            OpeningEditor(entry: entry, record: record, sharedDisto: disto) { replacement in
                                let updated = try record.replacingOpening(replacement)
                                try saveEdits?(updated)
                                record = updated
                                edit3DOpening = nil
                                modelRevision += 1
                            }
                        }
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

    private var sectionForm: some View {
        NavigationStack {
            Form {
                Toggle("Sezione orizzontale", isOn: $sectionEnabled)
                if sectionEnabled {
                    DistoDistanceField(title: "Quota dal pavimento (m)", text: $sectionInput, connection: disto,
                                       identifier: "sectionHeightMetres")
                }
            }
            .navigationTitle("Quota di sezione")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { sectionSettings = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Applica sezione") {
                        var updated = record
                        updated.showFullHeight = !sectionEnabled
                        if sectionEnabled { updated.sectionHeight = SurveyRecord.meters(sectionInput) }
                        do { try replaceGeometry(updated); sectionSettings = false }
                        catch { problem = error.localizedDescription; sectionSettings = false }
                    }.disabled(sectionEnabled && !(SurveyRecord.meters(sectionInput).map { (0.05...15).contains($0) } ?? false))
                }
            }
        }.presentationDetents([.medium])
    }

    @ViewBuilder private var selectedFurnitureBar: some View {
        if showFurniture3D, let selected3DFurniture,
           let item = record.furniture?.first(where: { $0.id == selected3DFurniture }),
           !excluded.contains(item.id) {
            HStack(spacing: 12) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("selected3DFurnitureName")
                if saveEdits != nil { Button("Modifica") { edit3DFurniture = item } }
                Button { self.selected3DFurniture = nil } label: {
                    Image(systemName: "xmark.circle").accessibilityLabel("Deseleziona arredo")
                }
            }.padding(.horizontal, 14).frame(minHeight: 44)
                .background(.regularMaterial, in: Capsule()).padding(.bottom, 14)
        }
    }

    private func replaceGeometry(_ updated: SurveyRecord) throws {
        try saveEdits?(updated)
        record = updated
        geometryRevision += 1
        modelRevision += 1
    }

    private var displayedDimensionOffsets: [String: Double] {
        guard let offsets = record.dimensionOffsets else { return [:] }
        if let roomIndex, let rooms = record.rooms, rooms.indices.contains(roomIndex) {
            let room = rooms[roomIndex]
            var local: [String: Double] = [:]
            for index in 0..<max(0, room.wallCount) {
                local["wall:\(index)"] = offsets["wall:\(room.wallStart + index)"]
            }
            return local
        }
        return record.merged == nil ? offsets : [:]
    }

    private func drawWallDepths(_ drawing: SurveyDrawing) -> [Double] {
        if let roomIndex, let rooms = record.rooms, rooms.indices.contains(roomIndex) {
            return drawing.geometry.walls.indices.map { record.wallDepth(rooms[roomIndex].wallStart + $0) }
        }
        if record.merged == nil { return record.walls.indices.map(record.wallDepth) }
        return drawing.geometry.walls.map { edge in
            let index = record.walls.firstIndex {
                ($0.openingInterval(edge) != nil) || edge.openingInterval($0) != nil
            }
            return index.map(record.wallDepth) ?? 0.15
        }
    }

    private func pick3DOpening(_ id: UUID) {
        edit3DOpening = record.specifiedOpenings?.first { $0.id == id }
    }

    private func changeWallPhoto(_ index: Int, _ photo: Data?) {
        var updated = record
        if updated.wallPhotos == nil { updated.wallPhotos = [:] }
        updated.wallPhotos?[index] = photo
        saveRecord(updated)
    }

    private func floorPicker(_ index: Int) -> some View {
        let rooms = record.rooms ?? []
        let roomName = rooms.indices.contains(index) ? rooms[index].name : "Planimetria"
        let finish = record.floorFinishes?[index] ?? .scanned
        return NavigationStack {
            List {
                ForEach(SurveyFloorFinish.allCases) { choice in
                    Button {
                        do {
                            var updated = record
                            if updated.floorFinishes == nil { updated.floorFinishes = [:] }
                            if choice == .scanned { updated.floorFinishes?.removeValue(forKey: index) }
                            else { updated.floorFinishes?[index] = choice }
                            try saveEdits?(updated)
                            record = updated
                            floorSelection = nil
                            floorSaveError = ""
                        } catch { floorSaveError = error.localizedDescription }
                    } label: {
                        HStack {
                            floorSwatch(choice, index: index)
                            VStack(alignment: .leading) {
                                Text(choice.title)
                                if choice == .scanned && record.floorTextures?[index] == nil {
                                    Text("Materiale predefinito per questo locale").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if choice == finish { Image(systemName: "checkmark").accessibilityLabel("Selezionato") }
                        }.padding(.vertical, 4)
                    }.accessibilityIdentifier("floorFinish-\(choice.rawValue)")
                }
                if !floorSaveError.isEmpty { Text(floorSaveError).foregroundStyle(.red) }
            }
            .navigationTitle("Pavimento · " + roomName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Chiudi") { floorSelection = nil; floorSaveError = "" } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func floorSwatch(_ finish: SurveyFloorFinish, index: Int) -> some View {
        let measured = (record.floorTextures?[index]).flatMap { UIImage(data: $0.image) }
        let image = finish == .scanned ? measured : UIImage(named: finish == .wood ? "SurveyWood" : "SurveyMarble")
        if let image {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 43)
                .clipped().clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.15)).frame(width: 52, height: 43)
        }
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
    @State private var showSection = false
    @State private var editSoffit: SurveySoffit?
    @State private var library: PhotosPickerItem?
    @State private var camera = false
    @State private var problem = ""
    @State private var record: SurveyRecord
    @State private var vertices: [SurveyPoint] = []
    @State private var selectedID: UUID?
    @State private var drawMode: DrawMode?
    @State private var kind: SurveyOpeningKind = .fixed
    @State private var profileEditor: SurveyOpening?
    @State private var editingDistance: Distance?
    @State private var distance = ""
    @State private var distanceError = ""
    @StateObject private var disto: DistoConnection
    private let ownsDisto: Bool
    let showPhotos: Bool
    let savePhoto: ((Int, Data?) -> Void)?
    let saveGeometry: ((SurveyRecord) throws -> Void)?

    private enum DrawMode { case rectangle, polygon }
    @State private var elevationZoom = 1.0
    @State private var elevationPan = CGSize.zero
    @GestureState private var pinchScale = 1.0
    @GestureState private var panDelta = CGSize.zero
    @State private var editedProfile: SurveyOpening?
    private enum Distance: Identifiable {
        case height, clearance(SurveyClearance)
        var title: String {
            switch self {
            case .height: return "Altezza parete"
            case .clearance(let edge): return edge.rawValue
            }
        }
        var id: String { title }
    }

    init(record: SurveyRecord, initialWall: Int, showPhotos: Bool, savePhoto: ((Int, Data?) -> Void)? = nil,
         saveGeometry: ((SurveyRecord) throws -> Void)? = nil, sharedDisto: DistoConnection? = nil) {
        self.showPhotos = showPhotos
        self.savePhoto = savePhoto
        self.saveGeometry = saveGeometry
        ownsDisto = sharedDisto == nil
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
        _record = State(initialValue: record)
        _wall = State(initialValue: record.walls.indices.contains(initialWall) ? initialWall : 0)
    }

    private var wallSoffits: [(volume: SurveySoffit, lo: Double, hi: Double)] {
        guard record.walls.indices.contains(wall), wallWidth > 0.05 else { return [] }
        let edge = record.walls[wall]
        let room = record.rooms?.firstIndex { $0.wallStart <= wall && wall - $0.wallStart < $0.wallCount }
        let ux = (edge.x2 - edge.x1) / wallWidth, uz = (edge.z2 - edge.z1) / wallWidth
        return record.soffits(in: room).compactMap { volume in
            let footprint = volume.footprints.flatMap { $0 }
            let lateral = footprint.map { -uz * ($0.x - edge.x1) + ux * ($0.z - edge.z1) }
            guard let near = lateral.min(), let far = lateral.max(), near < 0.65, far > -0.65 else { return nil }
            let runs = footprint.map { ux * ($0.x - edge.x1) + uz * ($0.z - edge.z1) }
            let lo = max(0, runs.min() ?? 0), hi = min(wallWidth, runs.max() ?? 0)
            return hi > lo ? (volume, lo, hi) : nil
        }
    }

    private var wallWidth: Double { record.walls.indices.contains(wall) ? record.walls[wall].length : 0 }
    private var wallHeight: Double { record.wallHeight(wall) ?? 2.7 }
    private var entries: [SurveyOpening] { (record.specifiedOpenings ?? []).filter { $0.wallIndex == wall } }
    private var selection: SurveyOpening? { entries.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            Form {
                if record.walls.indices.contains(wall) {
                    Picker("Parete", selection: $wall) {
                        ForEach(record.walls.indices, id: \.self) { Text("Parete \($0 + 1)").tag($0) }
                    }
                    let soffits = wallSoffits
                    drawing(soffits: soffits).frame(height: 310).listRowInsets(EdgeInsets())
                    elevationZoomControls
                    Button { showSection = true } label: {
                        Label("Sezioni longitudinali e trasversali", systemImage: "square.split.2x1")
                    }
                    if !soffits.isEmpty {
                        Section("Quote velette e controsoffitti") {
                            ForEach(soffits.map { $0.volume }) { volume in
                                if saveGeometry != nil {
                                    Button { editSoffit = volume } label: { SurveySoffitHeightLabel(volume: volume) }
                                } else { SurveySoffitHeightLabel(volume: volume) }
                            }
                        }
                    }
                    if saveGeometry != nil { profileControls }
                    LabeledContent("Larghezza", value: SurveyCanvas.measure(wallWidth))
                    if saveGeometry != nil {
                        Button { edit(.height) } label: {
                            LabeledContent(record.wallHeight(wall) == nil ? "Altezza indicativa" : "Altezza",
                                           value: SurveyCanvas.measure(wallHeight))
                        }
                    } else { LabeledContent("Altezza", value: SurveyCanvas.measure(wallHeight)) }
                    if showPhotos {
                        Section("Foto della parete") {
                            if let data = record.wallPhotos?[wall], let image = UIImage(data: data) {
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
                                if record.wallPhotos?[wall] != nil {
                                    Button("Rimuovi foto", role: .destructive) { setPhoto(nil, wall: wall) }
                                }
                            }
                        }
                    }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Prospetti")
            .onChange(of: wall) { _ in
                vertices = []; drawMode = nil; selectedID = nil; editedProfile = nil; problem = ""
                changeZoom(1)
            }
            .onDisappear { if ownsDisto { disto.stop() } }
            .sheet(isPresented: $showSection) {
                SurveyVerticalSectionView(record: record, initialWall: wall, saveGeometry: saveGeometry == nil ? nil : saveSoffitRecord,
                                          sharedDisto: disto)
            }
            .sheet(item: $editSoffit) { volume in
                SurveySoffitHeightEditor(volume: volume, record: record, disto: disto, save: saveSoffitRecord)
            }
            .sheet(item: $editingDistance) { target in distanceForm(target) }
            .sheet(item: $profileEditor) { entry in
                OpeningEditor(entry: entry, record: record, sharedDisto: disto) { replacement in
                    try saveOpening(replacement)
                    profileEditor = nil
                }
            }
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

    private func saveSoffitRecord(_ updated: SurveyRecord) throws {
        try saveGeometry?(updated)
        record = updated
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
        if record.wallPhotos == nil { record.wallPhotos = [:] }
        record.wallPhotos?[wall] = photo
        problem = ""
        savePhoto?(wall, photo)
    }

    @ViewBuilder private var profileControls: some View {
        if let drawMode {
            if editedProfile == nil {
                Picker("Tipo serramento", selection: $kind) {
                    Text(SurveyOpeningKind.fixed.rawValue).tag(SurveyOpeningKind.fixed)
                    Text(SurveyOpeningKind.void.rawValue).tag(SurveyOpeningKind.void)
                }
            }
            Text(drawMode == .rectangle
                 ? "Tocca due angoli opposti nel prospetto. Trascina i punti blu per correggerli."
                 : "Tocca per aggiungere un vertice. Trascina un punto blu per spostarlo.")
                .font(.footnote)
            HStack {
                Button("Annulla vertice") { if !vertices.isEmpty { vertices.removeLast() }; problem = "" }
                    .disabled(vertices.isEmpty).buttonStyle(.borderless)
                Spacer()
                Button("Annulla disegno") {
                    selectedID = editedProfile?.id
                    self.drawMode = nil
                    vertices = []
                    editedProfile = nil
                    problem = ""
                }.buttonStyle(.borderless)
            }
            Button("Salva contorno", action: finishProfile)
                .disabled(profileVertices.count < 3).accessibilityIdentifier("commitElevationProfile")
        } else {
            Menu {
                Button("Rettangolo") { begin(.rectangle) }.accessibilityIdentifier("drawRectangularProfile")
                Button("Contorno a vertici") { begin(.polygon) }.accessibilityIdentifier("drawPolygonProfile")
            } label: { Label("Disegna sul prospetto", systemImage: "pencil.and.outline") }
                .accessibilityIdentifier("drawElevationProfile")
            if let entry = selection {
                Section(entry.kind.rawValue) {
                    ForEach(SurveyClearance.allCases.filter { entry.kind.hasSill || $0 == .left || $0 == .right }) { edge in
                        Button { edit(.clearance(edge)) } label: {
                            LabeledContent(edge.rawValue,
                                value: SurveyCanvas.measure(entry.clearance(edge, wallWidth: wallWidth, ceiling: wallHeight)))
                        }.accessibilityIdentifier("elevationClearance-" + edge.rawValue)
                    }
                    if entry.profile != nil {
                        Button("Modifica vertici") {
                            begin(.polygon)
                            editedProfile = entry
                            vertices = wallPoints(entry)
                        }
                    }
                    Button("Misure e profilo") { profileEditor = entry }
                }
            }
        }
    }

    private func begin(_ mode: DrawMode) {
        drawMode = mode
        editedProfile = nil
        vertices = []
        selectedID = nil
        problem = ""
    }

    private var profileVertices: [SurveyPoint] {
        guard drawMode == .rectangle, vertices.count == 2 else { return vertices }
        let a = vertices[0], b = vertices[1]
        return [a, .init(x: b.x, z: a.z), b, .init(x: a.x, z: b.z)]
    }

    private func finishProfile() {
        do {
            let profile = try SurveyOpeningProfile.make(profileVertices, kind: editedProfile?.kind ?? kind, wall: wall,
                                                        width: wallWidth, ceiling: wallHeight)
            var entry = editedProfile ?? profile
            if !entry.kind.hasSill && profile.sill > 0 {
                throw SurveyError(message: "Il serramento deve toccare il pavimento.")
            }
            entry.offset = profile.offset
            entry.width = profile.width
            entry.height = profile.height
            entry.sill = profile.sill
            entry.profile = profile.profile
            try saveOpening(entry)
            editedProfile = nil
            drawMode = nil
            vertices = []
            problem = ""
        } catch { problem = error.localizedDescription }
    }

    private func saveOpening(_ entry: SurveyOpening) throws {
        let updated = try record.replacingOpening(entry)
        try saveGeometry?(updated)
        record = updated
        selectedID = entry.id
    }

    private func edit(_ target: Distance) {
        let value: Double
        switch target {
        case .height: value = wallHeight
        case .clearance(let edge):
            guard let selection else { return }
            value = selection.clearance(edge, wallWidth: wallWidth, ceiling: wallHeight)
        }
        distance = value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
        distanceError = ""
        editingDistance = target
    }

    private func distanceForm(_ target: Distance) -> some View {
        NavigationStack {
            Form {
                DistoDistanceField(title: "Metri", text: $distance, connection: disto,
                                   identifier: "elevationDistanceValue")
                if !distanceError.isEmpty { Text(distanceError).foregroundStyle(.red) }
            }
            .navigationTitle(target.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { editingDistance = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Applica quota") { applyDistance(target) } }
            }
        }.presentationDetents([.medium, .large])
    }

    private func applyDistance(_ target: Distance) {
        guard let value = SurveyRecord.meters(distance) else { distanceError = "Inserisci una misura in metri."; return }
        do {
            switch target {
            case .height:
                guard (0.5...15).contains(value), entries.allSatisfy({ $0.level + $0.height <= value + 0.001 }) else {
                    distanceError = "L'altezza deve contenere tutti i serramenti del prospetto."
                    return
                }
                var updated = record
                if updated.editedWallHeights == nil { updated.editedWallHeights = [:] }
                updated.editedWallHeights?[wall] = value
                try saveGeometry?(updated)
                record = updated
            case .clearance(let edge):
                guard let selection else { return }
                try saveOpening(selection.placed(clearance: edge, value: value, wallWidth: wallWidth, ceiling: wallHeight))
            }
            editingDistance = nil
            problem = ""
        } catch { distanceError = error.localizedDescription }
    }

    private struct Prospetto {
        let rect: CGRect
        let scale: Double
        init?(size: CGSize, width: Double, height: Double, zoom: Double, pan: CGSize) {
            guard width > 0, height > 0, size.width > 108, size.height > 90 else { return nil }
            scale = min((size.width - 108) / width, (size.height - 90) / height) * zoom
            let w = width * scale, h = height * scale
            rect = CGRect(x: (size.width - w) / 2 + pan.width, y: (size.height - h) / 2 + pan.height, width: w, height: h)
        }
        func screen(_ p: SurveyPoint) -> CGPoint { .init(x: rect.minX + p.x * scale, y: rect.maxY - p.z * scale) }
        func local(_ p: CGPoint) -> SurveyPoint { .init(x: (p.x - rect.minX) / scale, z: (rect.maxY - p.y) / scale) }
    }

    private var elevationZoomControls: some View {
        HStack {
            Button { changeZoom(elevationZoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Riduci zoom").disabled(elevationZoom <= 1)
            Spacer()
            Button { changeZoom(1) } label: { Text(elevationZoom, format: .percent.precision(.fractionLength(0))) }
                .accessibilityLabel("Ripristina zoom").disabled(elevationZoom <= 1)
            Spacer()
            Button { changeZoom(elevationZoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Aumenta zoom").disabled(elevationZoom >= 6)
        }.buttonStyle(.borderless)
    }

    private func boundedPan(_ offset: CGSize, size: CGSize, zoom: Double) -> CGSize {
        let maxX = size.width * (zoom - 1) / 2
        let maxY = size.height * (zoom - 1) / 2
        return CGSize(width: min(maxX, max(-maxX, offset.width)),
                      height: min(maxY, max(-maxY, offset.height)))
    }

    private func changeZoom(_ zoom: Double) {
        elevationZoom = min(6, max(1, zoom))
        elevationPan = boundedPan(elevationPan, size: drawingSize, zoom: elevationZoom)
    }

    private func projection(_ size: CGSize) -> Prospetto? {
        let zoom = min(6, max(1, elevationZoom * pinchScale))
        let offset = CGSize(width: elevationPan.width + panDelta.width, height: elevationPan.height + panDelta.height)
        return Prospetto(size: size, width: wallWidth, height: wallHeight, zoom: zoom,
                         pan: boundedPan(offset, size: size, zoom: zoom))
    }

    @State private var movingQuote: SurveyClearance?
    @State private var quoteTranslation: CGSize = .zero

    private func elevationQuoteKey(_ edge: SurveyClearance, opening: UUID) -> String {
        "elevation:\(opening.uuidString):\(edge.rawValue)"
    }

    private struct Quote {
        let edge: SurveyClearance
        let a: CGPoint
        let b: CGPoint
        let offset: CGVector
        let metres: Double
        var center: CGPoint { .init(x: (a.x + b.x) / 2 + offset.dx, y: (a.y + b.y) / 2 + offset.dy) }
    }

    private func quotes(for points: [SurveyPoint], in view: Prospetto) -> [Quote] {
        guard let x1 = points.map(\.x).min(), let x2 = points.map(\.x).max(),
              let z1 = points.map(\.z).min(), let z2 = points.map(\.z).max() else { return [] }
        let x = (x1 + x2) / 2, z = (z1 + z2) / 2
        let p = view.screen
        let quotes: [Quote] = [
            .init(edge: .left, a: p(.init(x: 0, z: z2)), b: p(.init(x: x1, z: z2)), offset: .init(dx: 0, dy: -19), metres: x1),
            .init(edge: .right, a: p(.init(x: x2, z: z2)), b: p(.init(x: wallWidth, z: z2)), offset: .init(dx: 0, dy: -19), metres: wallWidth - x2),
            .init(edge: .floor, a: p(.init(x: x, z: 0)), b: p(.init(x: x, z: z1)), offset: .init(dx: 29, dy: 0), metres: z1),
            .init(edge: .ceiling, a: p(.init(x: x, z: z2)), b: p(.init(x: x, z: wallHeight)), offset: .init(dx: 29, dy: 0), metres: wallHeight - z2)
        ]
        guard drawMode == nil, let selectedID else { return quotes }
        return quotes.map { quote in
            let length = hypot(quote.offset.dx, quote.offset.dy)
            let x = quote.offset.dx / length, y = quote.offset.dy / length
            let key = elevationQuoteKey(quote.edge, opening: selectedID)
            let translation = movingQuote == quote.edge ? quoteTranslation.width * x + quoteTranslation.height * y : 0
            let distance = length + (record.dimensionOffsets?[key] ?? 0) * view.scale + translation
            let gap = abs(distance) < 9 ? (distance < 0 ? -9.0 : 9.0) : distance
            return Quote(edge: quote.edge, a: quote.a, b: quote.b, offset: .init(dx: x * gap, dy: y * gap),
                         metres: quote.metres)
        }
    }

    private func wallPoints(_ entry: SurveyOpening) -> [SurveyPoint] {
        entry.profilePoints.map { .init(x: $0.x + entry.offset, z: $0.z) }
    }

    private func drawing(soffits: [(volume: SurveySoffit, lo: Double, hi: Double)]) -> some View {
        Canvas { context, size in
            guard let view = projection(size) else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            context.fill(Path(view.rect), with: .color(.secondary.opacity(0.09)))
            context.stroke(Path(view.rect), with: .color(.black), lineWidth: 1.3)
            for entry in entries where entry.id != editedProfile?.id { drawFrame(entry, in: view, context: context) }
            for item in soffits {
                guard item.volume.bottom < wallHeight else { continue }
                let a = view.screen(.init(x: item.lo, z: min(wallHeight, item.volume.top)))
                let b = view.screen(.init(x: item.hi, z: item.volume.bottom))
                let path = Path(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
                context.fill(path, with: .color(.orange.opacity(0.25)))
                context.stroke(path, with: .color(.orange), lineWidth: 1.3)
                SurveyDimension.label(context, text: SurveyCanvas.measure(item.volume.bottom),
                                      at: CGPoint(x: (a.x + b.x) / 2, y: b.y + 11), color: .orange)
            }
            if !vertices.isEmpty {
                let points = profileVertices
                let path = polygon(points, view: view, closed: points.count >= 3)
                context.stroke(path, with: .color(.blue), style: .init(lineWidth: 1.4, dash: [4, 3]))
            }
            let active = drawMode == nil ? selection.map(wallPoints) ?? [] : profileVertices
            for quote in quotes(for: active, in: view) {
                let value = String(quote.edge.rawValue.prefix(2)) + " " + SurveyCanvas.measure(max(0, quote.metres))
                if hypot(quote.b.x - quote.a.x, quote.b.y - quote.a.y) > 1 {
                    SurveyDimension.draw(context, a: quote.a, b: quote.b, offset: quote.offset, label: value, color: .blue)
                } else { SurveyDimension.label(context, text: value, at: quote.center, color: .blue) }
            }
        }.contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in tapProspetto(value.location) })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($panDelta) { value, offset, _ in offset = value.translation }
                .onEnded { value in
                    let offset = CGSize(width: elevationPan.width + value.translation.width,
                                        height: elevationPan.height + value.translation.height)
                    elevationPan = boundedPan(offset, size: drawingSize, zoom: elevationZoom)
                }, including: elevationZoom > 1 ? .all : .none)
            .overlay {
                GeometryReader { proxy in
                    if drawMode != nil, let view = projection(proxy.size) {
                        ForEach(vertices.indices, id: \.self) { index in
                            let point = view.screen(vertices[index])
                            if CGRect(origin: .zero, size: proxy.size).contains(point) {
                                Circle().fill(.blue).frame(width: 10, height: 10)
                                    .frame(width: 32, height: 32).contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("elevationViewport"))
                                        .onChanged { value in
                                            guard vertices.indices.contains(index) else { return }
                                            let location = CGPoint(
                                                x: min(max(1, value.location.x), proxy.size.width - 1),
                                                y: min(max(1, value.location.y), proxy.size.height - 1)
                                            )
                                            vertices[index] = snapped(view.local(location))
                                            problem = ""
                                        })
                                    .position(point)
                            }
                        }
                    }
                    if saveGeometry != nil, drawMode == nil, let item = selection,
                       let view = projection(proxy.size) {
                        let labels = quotes(for: wallPoints(item), in: view).filter {
                            item.kind.hasSill || $0.edge == .left || $0.edge == .right
                        }
                        ForEach(labels, id: \.edge) { quote in
                            Rectangle().fill(.clear).frame(width: 44, height: 24).contentShape(Rectangle())
                                .onTapGesture { edit(.clearance(quote.edge)) }
                                .gesture(DragGesture(minimumDistance: 6)
                                    .onChanged { value in
                                        movingQuote = quote.edge
                                        quoteTranslation = value.translation
                                    }
                                    .onEnded { value in
                                        movingQuote = nil
                                        quoteTranslation = .zero
                                        moveElevationQuote(quote.edge, opening: item.id,
                                                           translation: value.translation, scale: view.scale)
                                    })
                                .position(quote.center)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .overlay { GeometryReader { proxy in Color.clear.onAppear { drawingSize = proxy.size }
                .onChange(of: proxy.size) { drawingSize = $0 }.allowsHitTesting(false) } }
            .simultaneousGesture(MagnificationGesture()
                .updating($pinchScale) { scale, value, _ in value = Double(scale) }
                .onEnded { changeZoom(elevationZoom * Double($0)) })
            .coordinateSpace(name: "elevationViewport")
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Prospetto quotato").accessibilityIdentifier("surveyElevationCanvas")
    }

    private func moveElevationQuote(_ edge: SurveyClearance, opening: UUID, translation: CGSize, scale: Double) {
        let delta = (edge == .left || edge == .right ? -translation.height : translation.width) / scale
        guard abs(delta) > 0.001 else { return }
        var updated = record
        let key = elevationQuoteKey(edge, opening: opening)
        var offsets = updated.dimensionOffsets ?? [:]
        offsets[key] = max(-100, min(100, (offsets[key] ?? 0) + delta))
        updated.dimensionOffsets = offsets
        do {
            try saveGeometry?(updated)
            record = updated
            problem = ""
        } catch { problem = error.localizedDescription }
    }

    @State private var drawingSize = CGSize.zero

    private func snapped(_ point: SurveyPoint) -> SurveyPoint {
        func snap(_ value: Double, at maximum: Double) -> Double {
            if value < 0.04 { return 0 }
            if maximum - value < 0.04 { return maximum }
            return min(maximum, max(0, (value * 100).rounded() / 100))
        }
        return .init(x: snap(point.x, at: wallWidth), z: snap(point.z, at: wallHeight))
    }

    private func tapProspetto(_ location: CGPoint) {
        guard let view = projection(drawingSize) else { return }
        if let mode = drawMode {
            guard view.rect.insetBy(dx: -8, dy: -8).contains(location) else { return }
            let point = snapped(view.local(location))
            if mode == .rectangle && vertices.count == 2 { vertices = [] }
            if vertices.count < 32, (vertices.last?.distance(to: point) ?? 1) >= 0.025 { vertices.append(point) }
            problem = ""
            return
        }
        if saveGeometry != nil, let selection {
            let candidates = quotes(for: wallPoints(selection), in: view).filter {
                selection.kind.hasSill || $0.edge == .left || $0.edge == .right
            }
            if let quote = candidates.min(by: { hypot($0.center.x - location.x, $0.center.y - location.y) <
                                               hypot($1.center.x - location.x, $1.center.y - location.y) }),
               hypot(quote.center.x - location.x, quote.center.y - location.y) < 23 {
                edit(.clearance(quote.edge))
                return
            }
        }
        let world = view.local(location)
        selectedID = entries.last(where: { SurveyOutline.contains(world, in: wallPoints($0)) })?.id
    }

    private func polygon(_ points: [SurveyPoint], view: Prospetto, closed: Bool = true) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: view.screen(first))
        for point in points.dropFirst() { path.addLine(to: view.screen(point)) }
        if closed { path.closeSubpath() }
        return path
    }

    private func drawFrame(_ entry: SurveyOpening, in view: Prospetto, context: GraphicsContext) {
        let outline = polygon(wallPoints(entry), view: view)
        let color: Color = selectedID == entry.id ? .blue : .black
        context.fill(outline, with: .color(entry.isGlazed ? .cyan.opacity(0.18) : .white))
        context.stroke(outline, with: .color(color), lineWidth: entry.kind == .void ? 1 : 2)
        guard entry.kind != .void else { return }
        let inner = wallPoints(entry).map {
            let midX = entry.offset + entry.width / 2, midZ = entry.level + entry.height / 2
            return SurveyPoint(x: midX + ($0.x - midX) * max(0.1, 1 - 0.06 / entry.width),
                               z: midZ + ($0.z - midZ) * max(0.1, 1 - 0.06 / entry.height))
        }
        context.stroke(polygon(inner, view: view), with: .color(color), lineWidth: 0.75)
        if entry.profile == nil && entry.kind != .fixed {
            for i in 1..<entry.leafCount {
                let x = entry.offset + entry.width * Double(i) / Double(entry.leafCount)
                context.stroke(polygon([.init(x: x, z: entry.level), .init(x: x, z: entry.level + entry.height)],
                                       view: view, closed: false), with: .color(color), lineWidth: 0.9)
            }
        }
    }
}

private struct SurveySoffitHeightLabel: View {
    let volume: SurveySoffit
    var body: some View {
        LabeledContent("Filo inferiore · \(SurveyCanvas.measure(volume.width)) × \(SurveyCanvas.measure(volume.depth))",
                       value: SurveyCanvas.measure(volume.bottom))
    }
}

private struct SurveySoffitHeightEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var input: String
    @State private var problem = ""
    let volume: SurveySoffit
    let record: SurveyRecord
    let disto: DistoConnection
    let save: (SurveyRecord) throws -> Void

    init(volume: SurveySoffit, record: SurveyRecord, disto: DistoConnection, save: @escaping (SurveyRecord) throws -> Void) {
        self.volume = volume
        self.record = record
        self.disto = disto
        self.save = save
        _input = State(initialValue: volume.bottom.formatted(.number.grouping(.never).precision(.fractionLength(0...3))))
    }

    var body: some View {
        NavigationStack {
            Form {
                DistoDistanceField(title: "Altezza da pavimento (m)", text: $input, connection: disto)
                LabeledContent("Quota superiore", value: SurveyCanvas.measure(volume.top))
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Altezza filo inferiore")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Applica", action: apply) }
            }
        }.presentationDetents([.medium, .large])
    }

    private func apply() {
        guard let value = SurveyRecord.meters(input), value > 0, value <= volume.top - 0.03 else {
            problem = "Inserisci un’altezza positiva almeno 3 cm sotto la quota superiore."
            return
        }
        var updated = record
        var heights = record.soffitHeights ?? [:]
        heights[volume.id] = value
        updated.soffitHeights = heights
        do { try save(updated); dismiss() }
        catch { problem = error.localizedDescription }
    }
}

struct SurveyVerticalSectionView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var record: SurveyRecord
    @StateObject private var disto: DistoConnection
    @State private var selectedRoom: Int?
    @State private var transverse = false
    @State private var position = 0.5
    @State private var editSoffit: SurveySoffit?
    let initialWall: Int
    let saveGeometry: ((SurveyRecord) throws -> Void)?

    init(record: SurveyRecord, initialWall: Int, saveGeometry: ((SurveyRecord) throws -> Void)? = nil,
         sharedDisto: DistoConnection? = nil) {
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
        _record = State(initialValue: record)
        self.initialWall = initialWall
        _selectedRoom = State(initialValue: record.rooms?.firstIndex {
            $0.wallStart <= initialWall && initialWall - $0.wallStart < $0.wallCount
        })
        self.saveGeometry = saveGeometry
    }

    private var walls: Range<Int> {
        if let selectedRoom, let rooms = record.rooms, rooms.indices.contains(selectedRoom),
           let range = record.wallSections.first(where: { $0.lowerBound == rooms[selectedRoom].wallStart }) {
            return range
        }
        return record.wallSections.first { $0.contains(initialWall) } ?? record.walls.indices
    }

    private struct Cut {
        let c: Double
        let s: Double
        let u: ClosedRange<Double>
        let v: ClosedRange<Double>
        let at: Double

        func local(_ point: SurveyPoint) -> SurveyPoint {
            .init(x: c * point.x + s * point.z, z: -s * point.x + c * point.z)
        }

        func crossing(_ a: SurveyPoint, _ b: SurveyPoint) -> (x: Double, fraction: Double)? {
            let a = local(a), b = local(b)
            guard min(a.z, b.z) <= at, at < max(a.z, b.z) else { return nil }
            let t = (at - a.z) / (b.z - a.z)
            return (a.x + (b.x - a.x) * t, t)
        }

        func span(_ polygon: [SurveyPoint]) -> ClosedRange<Double>? {
            let hits = polygon.indices.compactMap { crossing(polygon[$0], polygon[($0 + 1) % polygon.count])?.x }
            guard let lo = hits.min(), let hi = hits.max(), hi > lo else { return nil }
            return lo...hi
        }
    }

    private func spans(for volume: SurveySoffit, cut: Cut) -> [ClosedRange<Double>] {
        var merged: [ClosedRange<Double>] = []
        let ranges = volume.footprints.compactMap(cut.span).sorted { $0.lowerBound < $1.lowerBound }
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound + 0.001 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private var ceilingHeight: Double {
        let parts = (record.meshes ?? []).filter { selectedRoom == nil || $0.roomIndex == selectedRoom }
            .flatMap(\.parts).filter { $0.surface == .ceiling && $0.valid }
        var heights: [Double] = []
        for part in parts {
            let vertices = SurveyMesh.Part.floats(part.vertices)
            heights += stride(from: 1, to: vertices.count, by: 24).compactMap {
                let value = Double(vertices[$0])
                return (1.2...20).contains(value) ? value : nil
            }
        }
        let sorted = heights.sorted()
        return sorted.isEmpty ? (walls.compactMap { record.wallHeight($0) }.max() ?? 2.7) : sorted[sorted.count / 2]
    }

    private var cut: Cut? {
        guard let index = walls.max(by: { record.walls[$0].length < record.walls[$1].length }) else { return nil }
        let axis = record.walls[index]
        let angle = atan2(axis.z2 - axis.z1, axis.x2 - axis.x1) + (transverse ? .pi / 2 : 0)
        let c = cos(angle), s = sin(angle)
        let points = walls.flatMap { i -> [SurveyPoint] in
            let wall = record.walls[i]
            return [.init(x: wall.x1, z: wall.z1), .init(x: wall.x2, z: wall.z2)]
        }
        let us = points.map { c * $0.x + s * $0.z }, vs = points.map { -s * $0.x + c * $0.z }
        guard let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max(),
              u1 - u0 > 0.05, v1 - v0 > 0.05 else { return nil }
        return Cut(c: c, s: s, u: u0...u1, v: v0...v1, at: v0 + position * (v1 - v0))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let rooms = record.rooms, rooms.count > 1 {
                    Picker("Locale", selection: $selectedRoom) {
                        if selectedRoom == nil { Text("Locale dal prospetto").tag(nil as Int?) }
                        ForEach(rooms.indices, id: \.self) { index in Text(rooms[index].name).tag(Optional(index)) }
                    }
                }
                Picker("Direzione", selection: $transverse) {
                    Text("Longitudinale").tag(false)
                    Text("Trasversale").tag(true)
                }.pickerStyle(.segmented)
                if let cut {
                    let soffits = record.soffits(in: selectedRoom).filter { !spans(for: $0, cut: cut).isEmpty }
                    plan(cut).frame(height: 145).accessibilityLabel("Posizione della linea di taglio in pianta")
                    Slider(value: $position, in: 0.01...0.99) { Text("Posizione del taglio") }
                    section(cut, soffits: soffits).frame(height: 260).accessibilityLabel("Sezione verticale quotata")
                    if !soffits.isEmpty {
                        Section("Quote velette e controsoffitti") {
                            ForEach(soffits) { volume in
                                if saveGeometry != nil {
                                    Button { editSoffit = volume } label: { SurveySoffitHeightLabel(volume: volume) }
                                } else { SurveySoffitHeightLabel(volume: volume) }
                            }
                        }
                    }
                } else { Text("Il rilievo non contiene un contorno adatto al taglio.") }
            }
            .navigationTitle("Sezioni verticali")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .sheet(item: $editSoffit) { volume in
                SurveySoffitHeightEditor(volume: volume, record: record, disto: disto) { updated in
                    try saveGeometry?(updated)
                    record = updated
                }
            }
        }
    }

    private func plan(_ cut: Cut) -> some View {
        Canvas { context, size in
            let scale = min((size.width - 28) / (cut.u.upperBound - cut.u.lowerBound),
                            (size.height - 28) / (cut.v.upperBound - cut.v.lowerBound))
            guard scale > 0 else { return }
            func point(_ u: Double, _ v: Double) -> CGPoint {
                CGPoint(x: size.width / 2 + (u - (cut.u.lowerBound + cut.u.upperBound) / 2) * scale,
                        y: size.height / 2 + (v - (cut.v.lowerBound + cut.v.upperBound) / 2) * scale)
            }
            for index in walls {
                let wall = record.walls[index]
                let a = cut.local(.init(x: wall.x1, z: wall.z1)), b = cut.local(.init(x: wall.x2, z: wall.z2))
                context.stroke(Path { $0.move(to: point(a.x, a.z)); $0.addLine(to: point(b.x, b.z)) },
                               with: .color(.primary), lineWidth: 2)
            }
            context.stroke(Path {
                $0.move(to: point(cut.u.lowerBound, cut.at))
                $0.addLine(to: point(cut.u.upperBound, cut.at))
            }, with: .color(.blue), style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
        }
    }

    private func section(_ cut: Cut, soffits: [SurveySoffit]) -> some View {
        Canvas { context, size in
            let ceiling = ceilingHeight
            let top = max(ceiling, walls.compactMap { record.wallHeight($0) }.max() ?? 0, soffits.map(\.top).max() ?? 0)
            let scale = min((size.width - 38) / (cut.u.upperBound - cut.u.lowerBound), (size.height - 46) / top)
            guard scale > 0 else { return }
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: size.width / 2 + (x - (cut.u.lowerBound + cut.u.upperBound) / 2) * scale,
                        y: size.height - 22 - y * scale)
            }
            func box(_ lo: Double, _ hi: Double, _ bottom: Double, _ top: Double) -> Path {
                let a = point(lo, top), b = point(hi, bottom)
                return Path(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
            }
            var crossings: [Double] = []
            for index in walls {
                let wall = record.walls[index]
                guard let hit = cut.crossing(.init(x: wall.x1, z: wall.z1), .init(x: wall.x2, z: wall.z2)) else { continue }
                crossings.append(hit.x)
                let height = record.wallHeight(index) ?? 2.7
                let c = (wall.z2 - wall.z1) * cut.c - (wall.x2 - wall.x1) * cut.s
                let half = min(0.30, record.wallDepth(index) * wall.length / (2 * abs(c)))
                let offset = hit.fraction * wall.length
                let entries = (record.specifiedOpenings ?? []).filter {
                    $0.wallIndex == index && $0.offset <= offset && offset <= $0.offset + $0.width
                }
                let opening = entries.first
                let lower = opening?.level ?? height
                if lower > 0 { context.fill(box(hit.x - half, hit.x + half, 0, lower), with: .color(.primary)) }
                if let opening, opening.level + opening.height < height {
                    context.fill(box(hit.x - half, hit.x + half, opening.level + opening.height, height), with: .color(.primary))
                }
            }
            crossings.sort()
            for i in stride(from: 0, to: max(0, crossings.count - 1), by: 2) {
                let a = point(crossings[i], 0), b = point(crossings[i + 1], 0)
                context.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(.primary), lineWidth: 2)
                let upperA = point(crossings[i], ceiling), upperB = point(crossings[i + 1], ceiling)
                context.stroke(Path { $0.move(to: upperA); $0.addLine(to: upperB) }, with: .color(.primary), lineWidth: 2)
                let label = CGPoint(x: (upperA.x + upperB.x) / 2, y: upperA.y - 10)
                SurveyDimension.label(context, text: "Soffitto " + SurveyCanvas.measure(ceiling), at: label, color: .primary)
            }
            for volume in soffits {
                for span in spans(for: volume, cut: cut) {
                    let shape = box(span.lowerBound, span.upperBound, volume.bottom, volume.top)
                    context.fill(shape, with: .color(.orange.opacity(0.20)))
                    context.stroke(shape, with: .color(.orange), lineWidth: 1.3)
                    var clipped = context
                    clipped.clip(to: shape)
                    let bounds = shape.boundingRect
                    let h = bounds.height
                    let hatch = Path { path in
                        for x in stride(from: bounds.minX - h, through: bounds.maxX, by: 7) {
                            path.move(to: CGPoint(x: x, y: bounds.maxY))
                            path.addLine(to: CGPoint(x: x + h, y: bounds.minY))
                        }
                    }
                    clipped.stroke(hatch, with: .color(.orange.opacity(0.8)), lineWidth: 0.8)
                    let label = point((span.lowerBound + span.upperBound) / 2, volume.bottom)
                    SurveyDimension.label(context, text: SurveyCanvas.measure(volume.bottom),
                                          at: CGPoint(x: label.x, y: label.y + 13), color: .orange)
                }
            }
        }
    }
}

private struct SurveyMeshView: UIViewRepresentable {
    let parts: [SurveyMesh.Part]
    let walls: [SurveyWall]
    let volumes: [SurveySoffit]
    let furnitureOpacity: Double
    let showCeiling: Bool
    let showSoffits: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling2X
        view.backgroundColor = UIColor(red: 0.88, green: 0.91, blue: 0.93, alpha: 1)
        view.accessibilityIdentifier = "surveyMeshScene"
        let scene = SCNScene()
        let ceiling = SCNNode(), soffits = SCNNode(), furniture = SCNNode(), shell = SCNNode()
        ceiling.name = "Soffitto"
        soffits.name = "Velette"
        furniture.name = "Arredi"
        for group in [ceiling, soffits, furniture, shell] { scene.rootNode.addChildNode(group) }
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = UIColor.white
        material.isDoubleSided = true
        let volumeMaterial = SurveyMaterials.surface(UIColor(red: 0.91, green: 0.76, blue: 0.55, alpha: 1), roughness: 0.9)
        for volume in volumes {
            for footprint in volume.footprints {
                soffits.addChildNode(SurveyMaterials.slab(footprint, bottom: volume.bottom, top: volume.top,
                                                          material: volumeMaterial))
            }
        }
        for part in parts where part.valid {
            if part.surface == .soffit, !volumes.isEmpty { continue }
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
            let group: SCNNode
            switch part.surface {
            case .ceiling: group = ceiling
            case .soffit: group = soffits
            case .furniture: group = furniture
            case .shell, .window, .door: group = shell
            }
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
        root?.childNode(withName: "Velette", recursively: false)?.isHidden = !showSoffits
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
    var onOpeningPicked: ((UUID) -> Void)? = nil
    var coloredPlan = false
    var showPlanDimensions = true
    var onFloorPicked: ((Int) -> Void)?
    var sectionHeight: Double?
    var selectedFurniture: UUID?
    var furniturePicked: ((UUID?) -> Void)?
    var revision = 0
    var showSoffitVolumes = true

    private static let soffitLayerName = "Controsoffitti"

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let preview: SCNView = coloredPlan ? SurveyTopView(frame: .zero) : SCNView()
        preview.scene = makeScene()
        preview.pointOfView = preview.scene?.rootNode.childNode(withName: "Fotocamera rilievo", recursively: false)
        preview.allowsCameraControl = true
        if coloredPlan {
            preview.defaultCameraController.interactionMode = .orbitTurntable
            preview.defaultCameraController.inertiaEnabled = true
            preview.defaultCameraController.target = cameraTarget()
        }
        preview.autoenablesDefaultLighting = false
        preview.antialiasingMode = .multisampling4X
        preview.backgroundColor = coloredPlan ? UIColor(white: 0.94, alpha: 1)
            : UIColor(red: 0.89, green: 0.92, blue: 0.94, alpha: 1)
        preview.isAccessibilityElement = true
        preview.accessibilityIdentifier = coloredPlan ? "surveyColoredScene" : "surveyModelScene"
        if let plan = preview as? SurveyTopView { plan.configure(walls: displayedWalls) }
        if onFloorPicked != nil || onOpeningPicked != nil || furniturePicked != nil {
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectElement))
            tap.delegate = context.coordinator
            preview.addGestureRecognizer(tap)
        }
        context.coordinator.signature = sceneSignature
        return preview
    }

    struct SceneInputs: Equatable {
        let revision: Int
        let section: Double?
        let room: Int?
        let excluding: Set<UUID>
        let finishes: [Int: SurveyFloorFinish]?
    }

    private var sceneSignature: SceneInputs {
        .init(revision: revision, section: sectionHeight, room: room, excluding: excluding, finishes: record.floorFinishes)
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.picked = onOpeningPicked
        coordinator.floorPicked = onFloorPicked
        coordinator.furniturePicked = furniturePicked
        coordinator.sectionHeight = coloredPlan ? sectionHeight : nil
        let signature = sceneSignature
        if coordinator.signature != signature, let scene = view.scene {
            coordinator.signature = signature
            scene.rootNode.childNode(withName: "Contenuto rilievo", recursively: false)?.removeFromParentNode()
            let content = makeContent()
            scene.rootNode.addChildNode(content)
            coordinator.highlighted = nil
        }
        view.scene?.rootNode.childNode(withName: Self.soffitLayerName, recursively: true)?.isHidden = !showSoffitVolumes
        if let plan = view as? SurveyTopView { plan.showQuotes(showPlanDimensions) }
        if let furniture = view.scene?.rootNode.childNode(withName: "Arredi", recursively: true) {
            furniture.isHidden = furnitureOpacity <= 0
            furniture.opacity = CGFloat(furnitureOpacity)
            if coordinator.highlighted != selectedFurniture {
                furniture.childNodes.forEach { item in
                    item.childNode(withName: "Selection", recursively: false)?.removeFromParentNode()
                }
                if let id = selectedFurniture,
                   let node = furniture.childNode(withName: "Arredo:" + id.uuidString, recursively: false),
                   let item = record.furniture?.first(where: { $0.id == id }) {
                    node.addChildNode(SurveyMaterials.furnitureSelection(item, cutoff: sectionHeight))
                }
                coordinator.highlighted = selectedFurniture
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var picked: ((UUID) -> Void)?
        var floorPicked: ((Int) -> Void)?
        var furniturePicked: ((UUID?) -> Void)?
        var signature: SceneInputs?
        var highlighted: UUID?
        var sectionHeight: Double?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func selectElement(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let view = gesture.view as? SCNView else { return }
            let hits = view.hitTest(gesture.location(in: view), options: [
                .searchMode: SCNHitTestSearchMode.all.rawValue,
                .categoryBitMask: SurveyMaterials.pickable,
                .ignoreHiddenNodes: true
            ])
            for hit in hits {
                if let sectionHeight, Double(hit.worldCoordinates.y) > sectionHeight + 0.001 { continue }
                var node: SCNNode? = hit.node
                while let current = node {
                    let name = current.name ?? ""
                    if name.hasPrefix("Arredo:"), let id = UUID(uuidString: String(name.dropFirst(7))) {
                        furniturePicked?(id)
                        return
                    }
                    if name.hasPrefix("Serramento:"), let id = UUID(uuidString: String(name.dropFirst(11))) {
                        if let picked { picked(id); return }
                        break
                    }
                    if name.hasPrefix("Pavimento:"), let index = Int(name.dropFirst(10)) {
                        if furniturePicked != nil { furniturePicked?(nil) }
                        floorPicked?(index)
                        return
                    }
                    node = current.parent
                }
                // A surface in front of an object blocks taps through it.
                break
            }
            furniturePicked?(nil)
        }
    }

    private var displayedIndices: [Int] {
        if let room, let rooms = record.rooms, rooms.indices.contains(room) {
            let local = rooms[room]
            guard local.wallStart >= 0, local.wallCount >= 0, local.wallStart <= record.walls.count,
                  local.wallCount <= record.walls.count - local.wallStart else { return [] }
            return Array(local.wallStart..<(local.wallStart + local.wallCount))
        }
        return Array(record.walls.indices)
    }

    private var displayedWalls: [SurveyWall] { displayedIndices.map { record.walls[$0] } }

    func model() -> (walls: [SurveyWall], boxes: [SurveyModelBox]) {
        var boxes: [SurveyModelBox] = []
        let rooms = record.rooms ?? []
        let selected = rooms.indices.filter { room == nil || room == $0 }
        var walls: [SurveyWall] = []
        let presentation = room == nil ? record.wallPresentation : nil
        let openings = presentation?.entries ?? record.specifiedOpenings ?? []
        let faces = presentation?.faces ?? record.wallFaces
        func addWall(_ edge: SurveyWall, bottom: Double, top: Double, face: SurveyWallFace, label: String = "Parete") {
            guard edge.length > 0.001, top - bottom > 0.001 else { return }
            let center = face.center(of: edge)
            boxes.append(.init(width: edge.length, height: top - bottom, depth: label == "Vetro" ? face.depth * 0.12 : face.depth,
                x: center.x, y: (bottom + top) / 2, z: center.z,
                angle: atan2(edge.z2 - edge.z1, edge.x2 - edge.x1), label: label))
        }
        for i in selected {
            let item = rooms[i]
            guard item.wallStart >= 0, item.wallCount > 0, item.wallStart + item.wallCount <= record.walls.count else { continue }
            let range = item.wallStart..<(item.wallStart + item.wallCount)
            for index in range {
                let wall = record.walls[index]
                let face = faces[index]
                let height = record.wallHeight(index) ?? 2.7
                walls.append(wall)
                let typed = openings.filter { $0.wallIndex == index }
                for segment in presentation?.pieces(for: index) ?? wall.cut(at: record.openings) {
                    addWall(segment, bottom: 0, top: height, face: face)
                }
                for item in typed {
                    guard let cut = item.symbol(in: record.walls)?.cut else { continue }
                    let sill = min(height, max(0, item.level))
                    let header = min(height, sill + item.height)
                    addWall(cut, bottom: 0, top: sill, face: face)
                    addWall(cut, bottom: header, top: height, face: face)
                    if item.isGlazed {
                        addWall(cut, bottom: sill, top: header, face: face, label: "Vetro")
                    }
                }
            }
        }
        if walls.isEmpty {
            walls = record.walls
            for (index, wall) in walls.enumerated() {
                for piece in wall.cut(at: record.openings) {
                    addWall(piece, bottom: 0, top: record.wallHeight(index) ?? 2.7, face: faces[index])
                }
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
        boxes += record.soffits(in: room).map { volume in
            .init(width: volume.width, height: volume.top - volume.bottom, depth: volume.depth,
                  x: volume.center.x, y: (volume.bottom + volume.top) / 2, z: volume.center.z,
                  angle: volume.angle, label: "Veletta_o_controsoffitto")
        }
        return (walls, boxes)
    }

    private func makeContent() -> SCNNode {
        let content = SCNNode()
        content.name = "Contenuto rilievo"
        let furnishing = SCNNode()
        furnishing.name = "Arredi"
        content.addChildNode(furnishing)
        let ceilingMaterial = SurveyMaterials.surface(UIColor(red: 0.91, green: 0.76, blue: 0.55, alpha: 1), roughness: 0.9)
        let soffitLayer = SCNNode()
        soffitLayer.name = Self.soffitLayerName
        soffitLayer.isHidden = !showSoffitVolumes
        content.addChildNode(soffitLayer)
        for volume in record.soffits(in: room) {
            let top = min(volume.top, coloredPlan ? sectionHeight ?? volume.top : volume.top)
            guard top > volume.bottom else { continue }
            for footprint in volume.footprints {
                let node = SurveyMaterials.slab(footprint, bottom: volume.bottom, top: top, material: ceilingMaterial)
                node.name = "Veletta o controsoffitto"
                soffitLayer.addChildNode(node)
            }
        }
        let plaster = SurveyMaterials.surface(UIColor(red: 0.88, green: 0.85, blue: 0.80, alpha: 1), roughness: 0.88)
        let presentation = room == nil ? record.wallPresentation : nil
        let faces = presentation?.faces ?? record.wallFaces
        let openings = presentation?.entries ?? record.specifiedOpenings ?? []
        for index in displayedIndices {
            let face = faces[index], wall = face.interior
            let height = record.wallHeight(index) ?? 2.7
            let top = min(height, coloredPlan ? sectionHeight ?? height : height)
            let entries = openings.filter { $0.wallIndex == index }
            let cuts = (presentation?.openings ?? record.openings) + entries.compactMap { $0.symbol(in: record.walls)?.cut }
            for piece in presentation?.pieces(for: index, cuts: cuts) ?? wall.cut(at: cuts) {
                let body = SurveyMaterials.slab(face.corners(of: piece), bottom: 0, top: top, material: plaster)
                body.categoryBitMask = 1 | SurveyMaterials.pickable
                content.addChildNode(body)
            }
            for entry in entries {
                guard let cut = entry.symbol(in: record.walls)?.cut else { continue }
                let center = face.center(of: cut)
                let rotation = Float(-atan2(cut.z2 - cut.z1, cut.x2 - cut.x1))
                for panel in SurveyOpeningProfile.panels(entry, ceiling: top, inside: false) {
                    let body = SurveyMaterials.profilePanel(panel, width: entry.width, depth: face.depth, material: plaster)
                    body.position = SCNVector3(center.x, 0, center.z)
                    body.eulerAngles.y = rotation
                    body.categoryBitMask = 1 | SurveyMaterials.pickable
                    content.addChildNode(body)
                }
                if entry.kind == .void { continue }
                let model = SurveyMaterials.opening(entry, available: height - entry.level)
                model.name = "Serramento:" + entry.id.uuidString
                model.position = SCNVector3(center.x, entry.level, center.z)
                model.eulerAngles.y = rotation
                SurveyMaterials.configurePicking(model, cutoff: coloredPlan ? sectionHeight : nil)
                content.addChildNode(model)
            }
        }
        for item in record.furniture ?? [] where (room == nil || room == item.roomIndex) && !excluding.contains(item.id) {
            guard item.outline.count == 4, let front = item.outline.first,
                  front.length > 0.01, item.outline[1].length > 0.01 else { continue }
            let width = front.length, depth = item.outline[1].length, height = item.heightM ?? 0.8
            let shape = SurveyMaterials.furnishing(item, width: width, depth: depth, height: height)
            let node = SCNNode()
            let grounded = SCNNode()
            if item.mirrored == true { shape.scale.x = -abs(shape.scale.x) }
            grounded.addChildNode(shape)
            let bounds = grounded.boundingBox
            grounded.position = SCNVector3(
                -Double(bounds.min.x + bounds.max.x) / 2,
                bounds.min.y.isFinite ? -Double(bounds.min.y) : height / 2,
                -Double(bounds.min.z + bounds.max.z) / 2
            )
            node.addChildNode(grounded)
            node.name = "Arredo:" + item.id.uuidString
            node.position = SCNVector3(item.center.x, 0, item.center.z)
            node.eulerAngles = SCNVector3(0, -item.angle, 0)
            SurveyMaterials.configurePicking(node, cutoff: coloredPlan ? sectionHeight : nil)
            furnishing.addChildNode(node)
        }
        if coloredPlan { addRoomFloors(to: content, fallback: displayedWalls) }
        return content
    }

    private func makeScene() -> SCNScene {
        let scene = SCNScene()
        if let studio = Bundle.main.url(forResource: "studio", withExtension: "hdr", subdirectory: "SurveyAssets"),
           let candidate = CIImage(contentsOf: studio),
           let lighting = CIContext().createCGImage(candidate, from: candidate.extent) {
            scene.lightingEnvironment.contents = lighting
            scene.lightingEnvironment.intensity = 0.85
        }
        scene.rootNode.addChildNode(makeContent())
        let walls = displayedWalls
        let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
        let loX = xs.min() ?? 0, hiX = xs.max() ?? 1, loZ = zs.min() ?? 0, hiZ = zs.max() ?? 1
        let x = (loX + hiX) / 2, z = (loZ + hiZ) / 2
        let span = max(4, hiX - loX, hiZ - loZ)
        let ground = SCNFloor()
        let groundTone = coloredPlan ? UIColor(white: 0.92, alpha: 1)
            : UIColor(red: 0.68, green: 0.64, blue: 0.57, alpha: 1)
        ground.materials = [SurveyMaterials.surface(groundTone, roughness: 0.76)]
        ground.reflectivity = 0
        let groundNode = SCNNode(geometry: ground)
        groundNode.position.y = coloredPlan ? -0.065 : 0
        scene.rootNode.addChildNode(groundNode)
        let camera = SCNNode()
        camera.name = "Fotocamera rilievo"
        camera.camera = SCNCamera()
        camera.camera?.zFar = max(150, span * 12)
        if coloredPlan {
            camera.camera?.usesOrthographicProjection = true
            camera.camera?.projectionDirection = .vertical
            camera.position = SCNVector3(x, span + 10, z + (span + 10) * 0.44)
            camera.look(at: SCNVector3(x, 0.25, z))
        } else {
            camera.camera?.projectionDirection = .horizontal
            camera.camera?.fieldOfView = 43
            camera.position = SCNVector3(x + span * 0.9, span * 1.1 + 2, z + span * 1.05)
            camera.look(at: SCNVector3(x, 0.8, z))
        }
        scene.rootNode.addChildNode(camera)
        SurveyMaterials.light(scene, center: SCNVector3(x, 1, z), span: span)
        return scene
    }
    private func cameraTarget() -> SCNVector3 {
        let walls = displayedWalls
        let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
        let x = ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2
        let z = ((zs.min() ?? 0) + (zs.max() ?? 0)) / 2
        return SCNVector3(x, 0.25, z)
    }

    private func addRoomFloors(to parent: SCNNode, fallback: [SurveyWall]) {
        var floors = 0
        let rooms = record.rooms ?? []
        for (index, item) in rooms.enumerated() where room == nil || room == index {
            guard item.wallStart >= 0, item.wallStart <= record.walls.count,
                  item.wallCount <= record.walls.count - item.wallStart, item.wallCount >= 3 else { continue }
            let points = SurveyOutline.corners(Array(record.walls[item.wallStart..<(item.wallStart + item.wallCount)]))
            guard !points.isEmpty else { continue }
            let tiled = record.furniture?.contains { $0.roomIndex == index && $0.category == .fixtures } ?? false
            addFloor(points, roomIndex: index, tile: tiled, parent: parent)
            floors += 1
        }
        if floors == 0 {
            let points = SurveyOutline.corners(fallback)
            if !points.isEmpty { addFloor(points, roomIndex: room ?? 0, tile: false, parent: parent) }
        }
    }

    private func addFloor(_ corners: [SurveyPoint], roomIndex: Int, tile: Bool, parent: SCNNode) {
        guard let first = corners.first, let left = corners.map(\.x).min(), let top = corners.map(\.z).min(),
              let right = corners.map(\.x).max(), let bottom = corners.map(\.z).max() else { return }
        func point(_ corner: SurveyPoint) -> CGPoint { CGPoint(x: corner.x - left, y: top - corner.z) }
        let path = UIBezierPath()
        path.move(to: point(first))
        for corner in corners.dropFirst() { path.addLine(to: point(corner)) }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: 0.018)
        let choice = record.floorFinishes?[roomIndex] ?? .scanned
        let texture = choice == .scanned ? record.floorTextures?[roomIndex] : nil
        let useTile = choice == .marble || (choice == .scanned && tile)
        let finish = SurveyMaterials.surface(UIColor(red: 0.64, green: 0.49, blue: 0.31, alpha: 1),
                                             roughness: useTile ? 0.42 : 0.71)
        let image = texture.flatMap { UIImage(data: $0.image) } ?? UIImage(named: useTile ? "SurveyMarble" : "SurveyWood")
        if let image {
            let size = max(0.25, texture?.tileMeters ?? (useTile ? 1.5 : 1.7))
            finish.diffuse.contents = image
            finish.diffuse.wrapS = .repeat
            finish.diffuse.wrapT = .repeat
            finish.diffuse.mipFilter = .linear
            finish.diffuse.contentsTransform = SCNMatrix4MakeScale(Float((right - left) / size), Float((bottom - top) / size), 1)
        }
        finish.isDoubleSided = true
        shape.materials = [finish]
        let node = SCNNode(geometry: shape)
        node.name = "Pavimento:\(roomIndex)"
        node.categoryBitMask = 1 | SurveyMaterials.pickable
        node.position = SCNVector3(left, -0.012, top)
        node.eulerAngles.x = -.pi / 2
        parent.addChildNode(node)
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
    static let pickable = 2

    static func configurePicking(_ model: SCNNode, cutoff: Double?) {
        func configure(_ node: SCNNode) {
            node.categoryBitMask = 1 | pickable
            guard let cutoff, let geometry = node.geometry?.copy() as? SCNGeometry else { return }
            // Convert the fragment position from camera space to the survey coordinates.
            geometry.shaderModifiers = [.fragment: """
                #pragma body
                float4 loc = scn_node.modelTransform * scn_node.inverseModelViewTransform * float4(_surface.position, 1.0);
                if (loc.y > \(cutoff)) { discard_fragment(); }
                """]
            node.geometry = geometry
        }
        configure(model)
        model.enumerateChildNodes { node, _ in configure(node) }
    }

    static func furnitureSelection(_ item: SurveyFurniture, cutoff: Double?) -> SCNNode {
        let root = SCNNode()
        root.name = "Selection"
        let face = item.footprint
        let center = item.center, c = cos(item.angle), s = sin(item.angle)
        let height = item.heightM ?? 0.8
        let y = min(height + 0.025, cutoff.map { $0 + 0.01 } ?? .infinity)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.systemBlue
        func point(_ x: Double, _ z: Double) -> (Double, Double) {
            let dx = x - center.x, dz = z - center.z
            return ((dx * c + dz * s) * (item.mirrored == true ? -1 : 1), -dx * s + dz * c)
        }
        for edge in face {
            let a = point(edge.x1, edge.z1), b = point(edge.x2, edge.z2)
            let node = box(edge.length, 0.015, 0.025, material)
            node.position = SCNVector3((a.0 + b.0) / 2, y, (a.1 + b.1) / 2)
            node.eulerAngles.y = Float(-atan2(b.1 - a.1, b.0 - a.0))
            node.categoryBitMask = 1
            root.addChildNode(node)
        }
        return root
    }

    static func profilePanel(_ points: [SurveyPoint], width: Double, depth: Double, material: SCNMaterial) -> SCNNode {
        let path = UIBezierPath()
        guard let first = points.first else { return SCNNode() }
        path.move(to: CGPoint(x: first.x - width / 2, y: first.z))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x - width / 2, y: point.z)) }
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.materials = [material]
        return SCNNode(geometry: shape)
    }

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

    static func slab(_ corners: [SurveyPoint], bottom: Double, top: Double, material: SCNMaterial) -> SCNNode {
        let path = UIBezierPath()
        guard let first = corners.first else { return SCNNode() }
        path.move(to: CGPoint(x: 0, y: 0))
        for point in corners.dropFirst() {
            path.addLine(to: CGPoint(x: point.x - first.x, y: first.z - point.z))
        }
        path.close()
        let geometry = SCNShape(path: path, extrusionDepth: top - bottom)
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3(first.x, (bottom + top) / 2, first.z)
        return node
    }

    static func threshold(width: Double, depth: Double) -> SCNNode {
        box(width, 0.014, depth, surface(UIColor(white: 0.55, alpha: 1), roughness: 0.58), bevel: 0.003)
    }

    static func light(_ scene: SCNScene, center: SCNVector3, span: Double) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = scene.lightingEnvironment.contents == nil ? 460 : 280
        ambient.light?.color = UIColor(red: 0.88, green: 0.93, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = scene.lightingEnvironment.contents == nil ? 1150 : 760
        key.light?.color = UIColor(red: 1, green: 0.95, blue: 0.84, alpha: 1)
        key.light?.castsShadow = true
        key.light?.shadowRadius = 4
        key.light?.shadowColor = UIColor(white: 0.11, alpha: 0.63)
        key.light?.shadowSampleCount = 8
        key.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.position = SCNVector3(Double(center.x) + span, Double(center.y) + 2 * span, Double(center.z) + span * 0.45)
        key.look(at: center)
        scene.rootNode.addChildNode(key)
    }

    static func opening(_ opening: SurveyOpening, available: Double) -> SCNNode {
        let result = SCNNode()
        result.name = opening.model?.rawValue ?? opening.kind.rawValue
        let w = opening.width, h = min(opening.height, available)
        guard w.isFinite, h.isFinite, w > 0.05, h > 0.05 else { return result }
        guard opening.kind != .void else { return result }
        if opening.profile != nil || opening.kind == .fixed { return shapedOpening(opening, available: available) }
        let glazed = opening.isGlazed
        let lacquered = !glazed && opening.style == .lacquer
        let white = UIColor(red: 0.91, green: 0.91, blue: 0.88, alpha: 1)
        let frame = surface(lacquered ? white : glazed ? UIColor(white: 0.23, alpha: 1) : UIColor(red: 0.22, green: 0.13, blue: 0.08, alpha: 1),
                            roughness: 0.36, metal: glazed ? 0.48 : 0)
        let panel = surface(lacquered ? white : UIColor(red: 0.58, green: 0.36, blue: 0.21, alpha: 1),
                            roughness: lacquered ? 0.29 : 0.44)
        if opening.style == .oak, let grain = UIImage(named: "SurveyWood") { panel.diffuse.contents = grain }
        let inset = surface(lacquered ? white : UIColor(red: 0.47, green: 0.28, blue: 0.16, alpha: 1), roughness: 0.46)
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
            let z = opening.isSliding && index.isMultiple(of: 2) ? -0.024 : 0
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
                if leafWidth > 0.15, opening.style == .panels {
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

    private static func shapedOpening(_ opening: SurveyOpening, available: Double) -> SCNNode {
        let model = SCNNode()
        let h = min(available, opening.height)
        let frame = surface(UIColor(white: 0.23, alpha: 1), roughness: 0.36, metal: 0.48)
        let thickness = opening.style == .wide ? 0.070 : opening.style == .classic ? 0.047 : 0.032
        let points = opening.profilePoints
        guard points.count >= 3 else { return model }
        for (a, b) in zip(points, points.dropFirst() + [points[0]]) {
            let length = a.distance(to: b)
            guard length > 0.001 else { continue }
            let node = box(length + thickness * 0.5, thickness, 0.088, frame, bevel: 0.002)
            node.position = SCNVector3((a.x + b.x - opening.width) / 2, (a.z + b.z) / 2 - opening.level, 0)
            node.eulerAngles.z = Float(atan2(b.z - a.z, b.x - a.x))
            model.addChildNode(node)
        }
        if opening.isGlazed {
            for polygon in SurveyOpeningProfile.panels(opening, ceiling: opening.level + h, inside: true) {
                let points = polygon.map { SurveyPoint(x: $0.x, z: $0.z - opening.level) }
                model.addChildNode(profilePanel(points, width: opening.width, depth: 0.009, material: glazing()))
            }
        }
        return model
    }

    private static func glazing() -> SCNMaterial {
        let glass = surface(UIColor(red: 0.66, green: 0.83, blue: 0.88, alpha: 1), roughness: 0.12)
        glass.transparency = 0.37
        glass.isDoubleSided = true
        glass.writesToDepthBuffer = false
        return glass
    }

    private static let upholsteryNormal: UIImage = {
        let size = 64
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { renderer in
            for y in 0..<size {
                for x in 0..<size {
                    let weave = ((x / 2) + (y / 2)).isMultiple(of: 2)
                    let horizontal = (x.isMultiple(of: 2) ? 1.0 : -1.0) * (weave ? 0.12 : 0.04)
                    let vertical = (y.isMultiple(of: 2) ? 1.0 : -1.0) * (weave ? 0.04 : 0.12)
                    UIColor(red: 0.5 + horizontal, green: 0.5 + vertical, blue: 0.98, alpha: 1).setFill()
                    renderer.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()

    private static func libraryFurnishing(_ kind: SurveyFurnitureModel, width w: Double, depth d: Double, height h: Double) -> SCNNode? {
        let root = SCNNode()
        let wood = surface(UIColor(red: 0.40, green: 0.28, blue: 0.19, alpha: 1), roughness: 0.56)
        if let texture = UIImage(named: "SurveyWood") { wood.diffuse.contents = texture }
        let fabric = surface(UIColor(red: 0.78, green: 0.74, blue: 0.66, alpha: 1), roughness: 0.96)
        let neutral = surface(UIColor(white: 0.86, alpha: 1), roughness: 0.52)
        let linen = surface(UIColor(red: 0.86, green: 0.83, blue: 0.76, alpha: 1), roughness: 0.90)
        linen.normal.contents = upholsteryNormal
        linen.normal.wrapS = .repeat
        linen.normal.wrapT = .repeat
        linen.normal.contentsTransform = SCNMatrix4MakeScale(12, 12, 1)
        linen.normal.intensity = 0.40
        let throwFabric = surface(UIColor(red: 0.37, green: 0.43, blue: 0.34, alpha: 1), roughness: 0.90)
        throwFabric.normal.contents = upholsteryNormal
        func part(_ x: Double, _ y: Double, _ z: Double, _ width: Double, _ depth: Double, _ height: Double,
                  _ material: SCNMaterial, _ rounded: Double = 0.01) {
            let node = box(w * width, h * height, d * depth, material,
                           bevel: min(w * width, h * height, d * depth) * rounded)
            node.position = SCNVector3(w * x, h * (y - 0.5), d * z)
            root.addChildNode(node)
        }
        func legs(_ y: Double, _ height: Double, _ material: SCNMaterial) {
            for x in [-0.41, 0.41] {
                for z in [-0.41, 0.41] { part(x, y, z, 0.11, 0.11, height, material) }
            }
        }
        switch kind {
        case .table, .desk:
            legs(0.46, 0.92, wood)
            part(0, 0.96, 0, 1, 1, 0.08, wood, 0.06)
            if kind == .desk { part(0.29, 0.70, 0, 0.34, 0.85, 0.32, wood, 0.02) }
        case .chair:
            legs(0.23, 0.46, wood)
            part(0, 0.47, 0, 1, 1, 0.09, fabric, 0.17)
            part(0, 0.76, -0.43, 0.83, 0.14, 0.48, wood, 0.12)
        case .sofa, .sectional, .armchair:
            let sectional = kind == .sectional
            let front = sectional ? 0.02 : 0.50
            let baseDepth = front + 0.50
            let baseCenter = (front - 0.50) / 2
            let seats = kind == .armchair ? 1 : 3
            part(0, 0.11, baseCenter, 0.92, baseDepth * 0.89, 0.13, wood, 0.12)
            part(0, 0.28, baseCenter, 0.98, baseDepth, 0.29, linen, 0.45)
            part(0, 0.71, -0.43, 0.98, 0.14, 0.54, fabric, 0.38)
            for x in [-0.43, 0.43] {
                part(x, 0.51, baseCenter, 0.14, baseDepth * 0.97, 0.38, linen, 0.45)
            }
            if sectional {
                part(0.32, 0.27, 0.23, 0.36, 0.54, 0.28, linen, 0.42)
                part(0.31, 0.45, 0.21, 0.30, 0.56, 0.15, linen, 0.46)
            }
            for index in 0..<seats {
                let x = (Double(index) + 0.5) * 0.71 / Double(seats) - 0.355
                let width = 0.68 / Double(seats)
                part(x, 0.47, baseCenter + 0.04, width, baseDepth * 0.76, 0.17, linen, 0.44)
                part(x, 0.77, -0.34, width, 0.16, 0.40, linen, 0.45)
            }
            part(-0.28, 0.65, -0.22, kind == .armchair ? 0.32 : 0.19, 0.15, 0.29, throwFabric, 0.47)
        case .radiator, .towelRail:
            for x in [-0.455, 0.455] { part(x, 0.5, 0, 0.09, 0.8, 1, neutral, 0.25) }
            for i in 0..<10 { part(0, 0.05 + Double(i) * 0.10, 0.08, 0.93, 0.84, 0.055, neutral, 0.3) }
        case .bed:
            legs(0.12, 0.24, wood)
            part(0, 0.31, 0, 1, 1, 0.28, wood, 0.24)
            part(0, 0.53, 0, 0.96, 0.96, 0.25, linen, 0.38)
            part(0, 0.59, -0.47, 1, 0.06, 0.82, fabric, 0.23)
            part(0, 0.66, 0.15, 0.98, 0.64, 0.13, throwFabric, 0.46)
            for x in [-0.23, 0.23] { part(x, 0.72, -0.27, 0.40, 0.22, 0.15, linen, 0.50) }
            for x in [-0.31, -0.12, 0.08, 0.25] {
                part(x, 0.724, 0.25, 0.032, 0.40, 0.026, throwFabric, 0.44)
            }
        case .nightstand:
            legs(0.11, 0.22, wood)
            part(0, 0.57, 0, 0.98, 0.96, 0.77, wood, 0.08)
            for y in [0.42, 0.755] {
                part(0, y, 0.48, 0.92, 0.045, 0.30, neutral, 0.20)
                part(0, y, 0.515, 0.20, 0.06, 0.04, wood, 0.30)
            }
        case .bookcase:
            for x in [-0.47, 0.47] { part(x, 0.5, 0, 0.06, 1, 1, wood, 0.15) }
            let bindings = [wood, neutral, throwFabric, fabric]
            for row in 0...4 {
                let y = 0.03 + Double(row) * 0.232
                part(0, y, 0, 0.92, 0.98, 0.033, wood, 0.10)
                if row == 4 { continue }
                for book in 0..<6 {
                    let height = 0.115 + 0.021 * Double((row + book * 3) % 4)
                    let x = -0.38 + Double(book) * 0.13
                    part(x, y + height / 2 + 0.017, 0.05, 0.10, 0.68, height, bindings[(row + book) % 4], 0.10)
                }
            }
        case .bench:
            legs(0.45, 0.90, wood)
            part(0, 0.94, 0, 1, 1, 0.12, wood, 0.16)
        case .cabinet:
            part(0, 0.52, -0.03, 0.99, 0.91, 0.93, wood, 0.06)
            part(0, 0.98, 0, 1, 1, 0.04, wood, 0.12)
            for x in [-0.25, 0.25] {
                part(x, 0.53, 0.47, 0.486, 0.06, 0.86, neutral, 0.11)
                part(x * 0.28, 0.54, 0.515, 0.04, 0.032, 0.12, wood, 0.33)
            }
        }
        return root
    }

    private static func texturedModel(_ kind: SurveyFurnitureModel, width: Double, depth: Double, height: Double) -> SCNNode? {
        let fileNames: [SurveyFurnitureModel: String] = [
            .desk: "desk", .chair: "chair", .armchair: "armchair", .bed: "bed",
            .table: "table", .nightstand: "nightstand", .bench: "bench"
        ]
        guard let name = fileNames[kind],
              let url = Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: "SurveyAssets") else { return nil }
        return scaledFurnishing(url, width: width, depth: depth, height: height, convertUnits: false)
    }

    private static func scaledFurnishing(_ url: URL, width: Double, depth: Double, height: Double, convertUnits: Bool = true) -> SCNNode? {
        guard let (asset, bounds, size) = SurveyImportedModel.geometry(at: url, convertUnits: convertUnits) else { return nil }
        let normalizing = SCNNode()
        let centered = SCNNode()
        centered.position = SCNVector3(-Double(bounds.min.x + bounds.max.x) / 2,
                                       -Double(bounds.min.y + bounds.max.y) / 2,
                                       -Double(bounds.min.z + bounds.max.z) / 2)
        centered.addChildNode(asset)
        normalizing.addChildNode(centered)
        normalizing.scale = SCNVector3(width / size.width, height / size.height, depth / size.depth)
        return normalizing
    }

    static func furnishing(_ item: SurveyFurniture, width w: Double, depth d: Double, height h: Double) -> SCNNode {
        if let id = item.modelFileID, let url = SurveyImportedModel.file(for: id),
           let model = scaledFurnishing(url, width: w, depth: d, height: h) {
            return model
        }
        if let bundled = item.bundledModel,
           let url = SurveyImportedModel.bundledURL(bundled),
           let model = scaledFurnishing(url, width: w, depth: d, height: h) {
            return model
        }
        if let kind = item.libraryModel ?? SurveyFurnitureModel.match(item.name),
           let model = texturedModel(kind, width: w, depth: d, height: h) ?? libraryFurnishing(kind, width: w, depth: d, height: h) {
            return model
        }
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
        let detectedFixture = SurveyFixture.allCases.first { item.name.localizedCaseInsensitiveContains($0.rawValue) }
        guard let fixture = item.fixture ?? (item.category == .fixtures ? detectedFixture : nil) else {
            return box(w, h, d, neutral, bevel: 0.025)
        }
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
        if fixture == .tub {
            let path = UIBezierPath(roundedRect: CGRect(x: -w / 2, y: -d / 2, width: w, height: d), cornerRadius: d * 0.32)
            let inner = UIBezierPath(roundedRect: CGRect(x: -w * 0.45, y: -d * 0.40, width: w * 0.90, height: d * 0.80), cornerRadius: d * 0.29)
            path.append(inner.reversing())
            let rim = SCNShape(path: path, extrusionDepth: h * 0.75)
            rim.materials = [ceramic]
            let enclosure = SCNNode(geometry: rim)
            enclosure.eulerAngles.x = -.pi / 2
            enclosure.position.y = Float(h * 0.10)
            root.addChildNode(enclosure)
            part(w * 0.96, h * 0.24, d * 0.94, 0, h * 0.12, 0, ceramic, d * 0.17)
            part(w * 0.024, h * 0.018, d * 0.049, -w * 0.32, h * 0.25, 0, chrome, 0.006)
        } else if fixture == .shower {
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

private final class SurveyTopView: SCNView {
    let quotes = SurveyPlanQuotesView()
    private var worldWidth = 1.0
    private var worldDepth = 1.0
    private var previousSize: CGSize = .zero
    private var quoteTimer: Timer?

    override init(frame: CGRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        quotes.scene = self
        quotes.isUserInteractionEnabled = false
        quotes.backgroundColor = .clear
        addSubview(quotes)
    }

    required init?(coder: NSCoder) { nil }

    func configure(walls: [SurveyWall]) {
        let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
        worldWidth = max(1, (xs.max() ?? 0) - (xs.min() ?? 0))
        worldDepth = max(1, (zs.max() ?? 0) - (zs.min() ?? 0))
        quotes.walls = walls
        setNeedsLayout()
    }

    func showQuotes(_ visible: Bool) {
        quotes.isHidden = !visible
        if visible, window != nil, quoteTimer == nil {
            quoteTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
                self?.quotes.setNeedsDisplay()
            }
        } else if !visible {
            quoteTimer?.invalidate()
            quoteTimer = nil
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            quoteTimer?.invalidate()
            quoteTimer = nil
        } else {
            showQuotes(!quotes.isHidden)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousSize, bounds.width > 0, bounds.height > 0 {
            previousSize = bounds.size
            let aspect = max(0.1, Double(bounds.width / bounds.height))
            pointOfView?.camera?.orthographicScale = max(worldDepth, worldWidth / aspect) * 0.91
        }
        quotes.frame = bounds
        bringSubviewToFront(quotes)
        quotes.setNeedsDisplay()
    }
}

private final class SurveyPlanQuotesView: UIView {
    weak var scene: SCNView?
    var walls: [SurveyWall] = []

    override func draw(_ rect: CGRect) {
        guard let scene else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: UIColor.black, .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        ]
        var occupied: [CGRect] = []
        for wall in walls where wall.length >= 0.1 {
            let a3 = scene.projectPoint(SCNVector3(wall.x1, 0, wall.z1))
            let b3 = scene.projectPoint(SCNVector3(wall.x2, 0, wall.z2))
            let a = CGPoint(x: Double(a3.x), y: Double(a3.y)), b = CGPoint(x: Double(b3.x), y: Double(b3.y))
            let dx = b.x - a.x, dy = b.y - a.y
            let length = hypot(dx, dy)
            guard length > 27 else { continue }
            let mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2
            let nx = -dy / length, ny = dx / length
            let sign: CGFloat = (mx - bounds.midX) * nx + (my - bounds.midY) * ny > 0 ? 1 : -1
            let label = (wall.length.formatted(.number.precision(.fractionLength(2))) + " m") as NSString
            let size = label.size(withAttributes: attributes)
            for offset in [CGFloat(16), 28, 40] {
                let px = nx * offset * sign, py = ny * offset * sign
                let x = mx + px, y = my + py
                let bounds = CGRect(x: x - size.width / 2 - 2, y: y - size.height / 2 - 2,
                                    width: size.width + 4, height: size.height + 4)
                guard rect.contains(bounds), !occupied.contains(where: { $0.intersects(bounds) }) else { continue }
                occupied.append(bounds)
                let line = UIBezierPath()
                line.move(to: a); line.addLine(to: CGPoint(x: a.x + px, y: a.y + py))
                line.addLine(to: CGPoint(x: b.x + px, y: b.y + py)); line.addLine(to: b)
                UIColor.darkGray.setStroke()
                line.lineWidth = 0.65
                line.stroke()
                UIColor.white.withAlphaComponent(0.93).setFill()
                UIRectFill(bounds)
                label.draw(at: CGPoint(x: x - size.width / 2, y: y - size.height / 2), withAttributes: attributes)
                break
            }
        }
    }
}
