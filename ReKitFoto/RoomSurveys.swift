import SwiftUI
import RoomPlan
import ARKit
import AVFoundation
import UIKit
import simd

struct RoomSurveysView: View {
    let root: URL
    let projectId: String
    let roomName: String
    @State private var records: [SurveyRecord] = []
    private enum CaptureMode: String, Identifiable {
        case guided, lidar
        #if DEBUG && targetEnvironment(simulator)
        case sample
        #endif
        var id: Self { self }
    }

    @State private var capture: CaptureMode?
    @State private var recordVideos = false
    @State private var sketch = false
    @State private var newlySaved: SurveyRecord?
    @State private var appendTarget: SurveyRecord?
    @State private var pendingCaptureError: String?
    @State private var problem = ""

    private var folder: URL {
        root.appendingPathComponent("rilievi", isDirectory: true).appendingPathComponent(projectId, isDirectory: true)
    }

    var body: some View {
        List {
            Section {
                Button { sketch = true } label: {
                    Label("Disegna un locale in pianta", systemImage: "square.dashed")
                }.accessibilityIdentifier("drawRoom")
                Button {
                    appendTarget = nil; capture = .guided
                } label: {
                    Label("Scansiona la casa · Segna gli angoli", systemImage: "viewfinder")
                }.accessibilityIdentifier("guidedSurvey")
                if SurveyCameraController.canScanAutomatically {
                    Button {
                        appendTarget = nil; capture = .lidar
                    } label: {
                        Label("Scansione LiDAR · Rileva aperture e arredi", systemImage: "cube")
                    }.accessibilityIdentifier("lidarSurvey")
                }
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["REKIT_UI_FIXTURE"] == "scan" {
                    Button("Verifica scansione campione") {
                        capture = .sample
                    }.accessibilityIdentifier("surveyScanFixture")
                }
                #endif
                Toggle("Registra anche il video", isOn: $recordVideos).accessibilityIdentifier("surveyVideo")
                Text("Per inserire aperture e arredi in automatico, usa la scansione LiDAR. Puoi salvare anche il video.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(records) { record in
                NavigationLink(record.isDraft == true ? "Riprendi bozza · " + record.name : record.name) {
                    detail(record)
                }.accessibilityIdentifier("savedSurvey-\(record.name)")
            }
        }
        .navigationTitle("Disegna rilievo")
        .onAppear(perform: reload)
        .sheet(isPresented: $sketch) {
            SurveySketchView(project: projectId, roomName: roomName, showPlanName: true) { record in
                try saveEditedRecord(record)
                newlySaved = record
            }
        }
        .navigationDestination(isPresented: Binding(get: { newlySaved != nil }, set: { if !$0 { newlySaved = nil } })) {
            if let newlySaved { detail(newlySaved) }
        }
        .fullScreenCover(item: $capture, onDismiss: finishPresentation) { mode in
            SurveyCaptureFlow(firstRoomName: roomName, projectId: projectId, recordVideos: recordVideos,
                useGuided: mode == .guided, initialDraft: initialDraft(mode), save: { record, draft in
                    var destination = appendTarget?.appending(record, includeVideos: true) ?? record
                    if record.isDraft == true { destination.isDraft = true }
                    try save(destination, from: draft)
                    return destination
                }, detail: { detail($0, canScan: false) }, close: { capture = nil }, failed: {
                    pendingCaptureError = $0.localizedDescription
                    capture = nil
                })
        }
        .alert("Disegna rilievo", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") { problem = "" }
        } message: { Text(problem) }
    }

    private func initialDraft(_ mode: CaptureMode) -> SurveyDraft? {
        #if DEBUG && targetEnvironment(simulator)
        if mode == .sample { return Self.simulatedScan() }
        #endif
        return nil
    }

    private func finishPresentation() {
        appendTarget = nil
        if let pendingCaptureError {
            problem = pendingCaptureError
            self.pendingCaptureError = nil
        }
        reload()
    }

    #if DEBUG && targetEnvironment(simulator)
    private static func simulatedScan() -> SurveyDraft {
        let points = SurveySketch.rectangle(width: 4, depth: 3)
        let walls = points.indices.map { index in
            let a = points[index], b = points[(index + 1) % points.count]
            return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        let objects = [
            SurveyObjectPlacement.make(name: "Divano", group: .furniture, confidence: "Alta", roomIndex: 0,
                center: .init(x: 2, z: 1.5), width: 1.8, depth: 0.8, angle: 0, height: 0.9),
            SurveyObjectPlacement.make(name: "Lavabo", group: .fixtures, confidence: "Media", roomIndex: 0,
                center: .init(x: 3, z: 0.75), width: 0.6, depth: 0.4, angle: 0, height: 0.8)
        ].compactMap { $0 }
        let opening = SurveyOpening(wallIndex: 0, kind: .french, offset: 1, width: 1.2)
        let cuts = [opening.symbol(in: walls)?.cut].compactMap { $0 }
        return .init(walls: walls, openings: cuts, area: 12, method: "roomplan-lidar-house",
                     rooms: [.init(name: "Soggiorno", wallStart: 0, wallCount: 4, method: "roomplan-lidar", areaM2: 12)],
                     furniture: objects, specifiedOpenings: [opening])
    }
    #endif

    private func detail(_ record: SurveyRecord, canScan: Bool = true) -> some View {
        SurveyDetail(record: record, videoFolder: videoFolder(record.id), saveEdits: saveEditedRecord,
                     otherPlans: records.filter { $0.id != record.id }, onScan: canScan ? { target in
                         appendTarget = target
                         capture = SurveyCameraController.canScanAutomatically ? .lidar : .guided
                     } : nil)
    }

    private func videoFolder(_ recordId: String) -> URL {
        folder.appendingPathComponent(recordId, isDirectory: true)
    }

    private func save(_ record: SurveyRecord, from draft: SurveyDraft) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = videoFolder(record.id)
        var copiedVideos: [URL] = []
        do {
            if !draft.videos.isEmpty, let source = draft.temporaryVideoFolder {
                try manager.createDirectory(at: destination, withIntermediateDirectories: true)
                for clip in draft.videos {
                    let target = destination.appendingPathComponent(clip.fileName)
                    try manager.copyItem(at: source.appendingPathComponent(clip.fileName), to: target)
                    copiedVideos.append(target)
                }
            }
            try JSONEncoder().encode(record).write(to: folder.appendingPathComponent(record.id + ".json"), options: .atomic)
        } catch {
            for url in copiedVideos { try? manager.removeItem(at: url) }
            throw error
        }
    }

    private func saveEditedRecord(_ record: SurveyRecord) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent(record.id + ".json"), options: .atomic)
        reload()
    }

    private func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        records = files.filter { $0.pathExtension == "json" }.sorted {
            let first = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let second = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return first > second
        }.compactMap {
            guard let bytes = try? Data(contentsOf: $0) else { return nil }
            return try? JSONDecoder().decode(SurveyRecord.self, from: bytes)
        }
    }
}

private struct SurveyCaptureFlow<Detail: View>: View {
    @State private var draft: SurveyDraft?
    @State private var completedPlan: SurveyRecord?
    let firstRoomName: String
    let projectId: String
    let recordVideos: Bool
    let useGuided: Bool
    let save: (SurveyRecord, SurveyDraft) throws -> SurveyRecord
    let detail: (SurveyRecord) -> Detail
    let close: () -> Void
    let failed: (Error) -> Void

    init(firstRoomName: String, projectId: String, recordVideos: Bool, useGuided: Bool, initialDraft: SurveyDraft?,
         save: @escaping (SurveyRecord, SurveyDraft) throws -> SurveyRecord, detail: @escaping (SurveyRecord) -> Detail,
         close: @escaping () -> Void, failed: @escaping (Error) -> Void) {
        self.firstRoomName = firstRoomName
        self.projectId = projectId
        self.recordVideos = recordVideos
        self.useGuided = useGuided
        self.save = save
        self.detail = detail
        self.close = close
        self.failed = failed
        _draft = State(initialValue: initialDraft)
    }

    var body: some View {
        ZStack {
            if let completedPlan {
                NavigationStack {
                    detail(completedPlan).toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Chiudi", action: close).accessibilityIdentifier("closeSavedScan")
                        }
                    }
                }
            } else if let draft {
                SurveyReview(draft: draft, projectId: projectId) { record in
                    completedPlan = try save(record, draft)
                    discardDraft()
                } cancel: {
                    discardDraft()
                    close()
                }
            } else {
                NativeRoomScanner(firstRoomName: firstRoomName, recordVideos: recordVideos, useGuided: useGuided) { outcome in
                    switch outcome {
                    case .success(let measured): draft = measured
                    case .failure(let error): failed(error)
                    }
                } cancelled: { close() }.ignoresSafeArea()
            }
        }.onDisappear(perform: discardDraft)
    }

    private func discardDraft() {
        if let temporaryFolder = draft?.temporaryVideoFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
        draft = nil
    }
}

private struct SurveyReview: View {
    let draft: SurveyDraft
    let projectId: String
    let save: (SurveyRecord) throws -> Void
    let cancel: () -> Void
    @State private var name: String
    @State private var index = 0
    @State private var measured = ""
    @StateObject private var disto = DistoConnection()
    @State private var calibration: SurveyRecord.Calibration?
    @State private var showReference = false
    @State private var error = ""
    @State private var excluded: Set<UUID> = []

    init(draft: SurveyDraft, projectId: String, save: @escaping (SurveyRecord) throws -> Void,
         cancel: @escaping () -> Void) {
        self.draft = draft
        self.projectId = projectId
        self.save = save
        self.cancel = cancel
        _name = State(initialValue: "Piano terra")
    }

    private var factor: Double { calibration?.factor ?? 1 }
    private var laserInput: String { measured.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var drawing: SurveyGeometry { draft.merged ?? SurveyGeometry(walls: draft.walls, openings: draft.openings) }
    private var visibleFurniture: [SurveyFurniture] {
        draft.furniture.filter { !excluded.contains($0.id) }.map { $0.transformed(scale: factor) }
    }

    var body: some View {
        NavigationStack {
            Form {
                SurveyFurnitureControls(furniture: draft.furniture, excluded: $excluded)
                SurveyCanvas(walls: (showReference ? draft.walls : drawing.walls).map { $0.transformed(scale: factor) },
                             openings: drawing.openings.map { $0.transformed(scale: factor) },
                             furniture: visibleFurniture,
                             reference: showReference ? index : nil,
                             wallPicked: showReference ? { index = $0 } : nil,
                             openingSymbols: draft.specifiedOpenings.compactMap { $0.symbol(in: draft.walls) }
                                .flatMap(\.geometry).map { $0.transformed(scale: factor) }).frame(height: 250)
                if let area = draft.area {
                    Text("Superficie stimata \((area * factor * factor).formatted(.number.precision(.fractionLength(2)))) m²")
                } else {
                    Text("Superficie non disponibile per tutti i locali.").foregroundStyle(.secondary)
                }
                TextField("Nome del piano", text: $name)
                Button("Salva bozza") { commit(asDraft: true) }.disabled(!canSave)
                if !draft.specifiedOpenings.isEmpty {
                    Section("Aperture rilevate") {
                        ForEach(SurveyOpeningKind.allCases.filter { kind in
                            draft.specifiedOpenings.contains { $0.kind == kind }
                        }) { kind in
                            LabeledContent(kind.rawValue, value: String(draft.specifiedOpenings.filter { $0.kind == kind }.count))
                        }
                    }
                }
                if !draft.videos.isEmpty {
                    Label("\(draft.videos.count) video dei locali", systemImage: "video")
                }
                Section {
                    Button {
                        showReference.toggle()
                    } label: {
                        Label("Riferimento laser", systemImage: "ruler")
                    }
                    if showReference {
                        Text("Scegli una parete. Misura con il DISTO la distanza tra gli stessi due estremi indicati in pianta.")
                            .font(.footnote)
                        Picker("Parete", selection: $index) {
                            ForEach(draft.walls.indices, id: \.self) { number in
                                let room = draft.rooms.first { number >= $0.wallStart && number < $0.wallStart + $0.wallCount }
                                Text("\(room?.name ?? "Parete") \(number + 1) · \(draft.walls[number].length.formatted(.number.precision(.fractionLength(2)))) m")
                                    .tag(number)
                            }
                        }
                        TextField("Lunghezza DISTO in metri", text: $measured).keyboardType(.decimalPad)
                        DistoControls(connection: disto) { measured = String($0) }
                        Button("Calibra il rilievo") { apply() }
                    }
                    if let calibration {
                        let scanned = calibration.capturedMeters.formatted(.number.precision(.fractionLength(3)))
                        let laser = calibration.meters.formatted(.number.precision(.fractionLength(3)))
                        let delta = ((calibration.meters - calibration.capturedMeters) * 100)
                            .formatted(.number.precision(.fractionLength(1)))
                        Text("Parete \(calibration.wall) · Scansione \(scanned) m · DISTO \(laser) m")
                        Text("Differenza \(delta) cm · Scala \(calibration.factor.formatted(.percent.precision(.fractionLength(2))))")
                            .font(.footnote)
                        Button("Rimuovi calibrazione") { self.calibration = nil; measured = "" }
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Verifica pianta del piano")
            .onDisappear { disto.stop() }
            .onChange(of: index) { _ in calibration = nil; measured = ""; error = "" }
            .onChange(of: measured) { _ in calibration = nil; error = "" }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") { commit(asDraft: false) }.disabled(!canSave)
                        .accessibilityIdentifier("commitScan")
                }
            }
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (laserInput.isEmpty || calibration != nil)
    }

    private func commit(asDraft: Bool) {
        do {
            try save(SurveyRecord(version: 1, id: draft.id.uuidString, projectId: projectId,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                walls: draft.walls.map { $0.transformed(scale: factor) },
                openings: draft.openings.map { $0.transformed(scale: factor) },
                areaM2: draft.area.map { $0 * factor * factor }, method: draft.method, calibration: calibration,
                rooms: draft.rooms.map { $0.scaled(factor) },
                furniture: draft.furniture.map { $0.transformed(scale: factor) },
                excludedFurniture: excluded, merged: draft.merged?.transformed(scale: factor),
                videos: draft.videos.isEmpty ? nil : draft.videos,
                specifiedOpenings: draft.specifiedOpenings.map { $0.scaled(factor) }, isDraft: asDraft))
        } catch { self.error = error.localizedDescription }
    }

    private func apply() {
        guard let meters = Double(laserInput.replacingOccurrences(of: ",", with: ".")),
              meters.isFinite, (0.09...100).contains(meters), draft.walls.indices.contains(index),
              draft.walls[index].length >= 0.09 else {
            error = "Inserisci una misura in metri, per esempio 3,84."
            return
        }
        let original = draft.walls[index].length
        calibration = .init(wall: index + 1, meters: meters, capturedMeters: original, factor: meters / original)
        error = ""
    }
}

struct SurveyCanvas: View {
    let walls: [SurveyWall]
    let openings: [SurveyWall]
    var furniture: [SurveyFurniture] = []
    var reference: Int? = nil
    var wallPicked: ((Int) -> Void)?
    var openingSymbols: [SurveyWall] = []
    var draggingWalls: Range<Int>?
    var onDrag: ((SurveyPoint) -> Void)?
    var onElementDrag: ((SurveyPoint, SurveyPoint) -> Void)?
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard let projection = Projection(walls: walls, size: size) else { return }
                let point = projection.point
                if let draggingWalls {
                    var moving = Path()
                    for index in draggingWalls where walls.indices.contains(index) {
                        let wall = walls[index]
                        let a = point(wall.x1, wall.z1), b = point(wall.x2, wall.z2)
                        moving.move(to: CGPoint(x: a.x + drag.width, y: a.y + drag.height))
                        moving.addLine(to: CGPoint(x: b.x + drag.width, y: b.y + drag.height))
                    }
                    context.stroke(moving, with: .color(rekitBlue), lineWidth: 4)
                }
                for item in furniture {
                    var path = Path()
                    for border in item.outline {
                        path.move(to: point(border.x1, border.z1))
                        path.addLine(to: point(border.x2, border.z2))
                    }
                    context.stroke(path, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 2]))
                }
                for wall in walls.flatMap({ $0.cut(at: openings) }) {
                    var path = Path()
                    path.move(to: point(wall.x1, wall.z1))
                    path.addLine(to: point(wall.x2, wall.z2))
                    context.stroke(path, with: .color(.primary), lineWidth: 2)
                }
                for opening in openings {
                    var path = Path()
                    path.move(to: point(opening.x1, opening.z1))
                    path.addLine(to: point(opening.x2, opening.z2))
                    context.stroke(path, with: .color(.teal), lineWidth: 4)
                }
                for symbol in openingSymbols {
                    var path = Path()
                    path.move(to: point(symbol.x1, symbol.z1))
                    path.addLine(to: point(symbol.x2, symbol.z2))
                    context.stroke(path, with: .color(.blue), lineWidth: 1.5)
                }
                if let reference, walls.indices.contains(reference) {
                    let wall = walls[reference]
                    let start = point(wall.x1, wall.z1), end = point(wall.x2, wall.z2)
                    var path = Path()
                    path.move(to: start)
                    path.addLine(to: end)
                    context.stroke(path, with: .color(.blue), lineWidth: 4)
                    for endpoint in [start, end] {
                        context.fill(Path(ellipseIn: CGRect(x: endpoint.x - 3, y: endpoint.y - 3, width: 6, height: 6)),
                                     with: .color(.blue))
                    }
                }
                for (index, wall) in walls.enumerated() {
                    if index != reference && walls.count > 12 && wall.length * projection.scale < 54 { continue }
                    let label = "\(index + 1) · \(wall.length.formatted(.number.precision(.fractionLength(2)))) m"
                    let center = point((wall.x1 + wall.x2) / 2, (wall.z1 + wall.z2) / 2)
                    let text = context.resolve(Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(.primary))
                    let bounds = text.measure(in: size)
                    context.fill(Path(roundedRect: CGRect(x: center.x - bounds.width / 2 - 3,
                        y: center.y - bounds.height / 2 - 2, width: bounds.width + 6, height: bounds.height + 4), cornerRadius: 3),
                        with: .color(Color(uiColor: .secondarySystemBackground)))
                    context.draw(text, at: center)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { drag = $0.translation }
                .onEnded { event in
                    drag = .zero
                    guard let projection = Projection(walls: walls, size: proxy.size) else { return }
                    let offset = SurveyPoint(x: Double(event.translation.width) / projection.scale,
                                             z: Double(event.translation.height) / projection.scale)
                    onDrag?(offset)
                    onElementDrag?(projection.world(event.startLocation), offset)
                }, including: onDrag == nil && onElementDrag == nil ? .none : .gesture)
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                guard let wallPicked, let projection = Projection(walls: walls, size: proxy.size) else { return }
                var distance: CGFloat = 22
                var selected: Int?
                for (index, wall) in walls.enumerated() {
                    let a = projection.point(wall.x1, wall.z1), b = projection.point(wall.x2, wall.z2)
                    let dx = b.x - a.x, dy = b.y - a.y, lengthSquared = dx * dx + dy * dy
                    guard lengthSquared > 0 else { continue }
                    let x = event.location.x - a.x, y = event.location.y - a.y
                    let t = max(0, min(1, (x * dx + y * dy) / lengthSquared))
                    let gap = hypot(x - t * dx, y - t * dy)
                    if gap < distance { distance = gap; selected = index }
                }
                if let selected { wallPicked(selected) }
            }, including: wallPicked == nil || onDrag != nil || onElementDrag != nil ? .none : .gesture)
        }.frame(minHeight: 250).accessibilityLabel("Planimetria quotata")
    }

    private struct Projection {
        let minX: Double
        let minZ: Double
        let left: Double
        let top: Double
        let scale: Double

        init?(walls: [SurveyWall], size: CGSize) {
            let xs = walls.flatMap { [$0.x1, $0.x2] }, zs = walls.flatMap { [$0.z1, $0.z2] }
            guard let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(), let maxZ = zs.max() else { return nil }
            let width = maxX - minX, height = maxZ - minZ
            let scale = min((Double(size.width) - 62) / max(width, 0.1), (Double(size.height) - 62) / max(height, 0.1))
            guard scale.isFinite, scale > 0 else { return nil }
            self.minX = minX
            self.minZ = minZ
            self.scale = scale
            left = (Double(size.width) - width * scale) / 2
            top = (Double(size.height) - height * scale) / 2
        }

        func world(_ point: CGPoint) -> SurveyPoint {
            .init(x: minX + (Double(point.x) - left) / scale, z: minZ + (Double(point.y) - top) / scale)
        }

        func point(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: left + (x - minX) * scale, y: top + (z - minZ) * scale)
        }
    }
}

private struct NativeRoomScanner: UIViewControllerRepresentable {
    let firstRoomName: String
    let recordVideos: Bool
    let useGuided: Bool
    let finished: (Result<SurveyDraft, Error>) -> Void
    let cancelled: () -> Void
    func makeUIViewController(context: Context) -> SurveyCameraController {
        SurveyCameraController(firstRoomName: firstRoomName, recordVideos: recordVideos, useGuided: useGuided,
                               finished: finished, cancelled: cancelled)
    }
    func updateUIViewController(_ controller: SurveyCameraController, context: Context) {}
    static func dismantleUIViewController(_ controller: SurveyCameraController, coordinator: ()) { controller.stop() }
}

private final class SurveyCameraController: UIViewController, RoomCaptureViewDelegate, ARSCNViewDelegate {
    static var canScanAutomatically: Bool {
        if #available(iOS 17.0, *) { return RoomCaptureSession.isSupported }
        return false
    }
    private let finished: (Result<SurveyDraft, Error>) -> Void
    private let cancelled: () -> Void
    private let firstRoomName: String
    private let recordVideos: Bool
    private let useGuided: Bool
    private let worldSession = ARSession()
    private let recordingFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReKit-LiDAR-" + UUID().uuidString, isDirectory: true)
    private var video: LiDARVideoRecorder?
    private var videoTimer: CADisplayLink?
    private var firstVideoTimestamp: TimeInterval?
    private var transferredVideos = false
    private var lidar: RoomCaptureView?
    private var guided: ARSCNView?
    private var corners: [ARAnchor] = []
    private var floorY: Float?
    private let guideLines = SCNNode()
    private let recordingIndicator = UILabel()
    private let miniMap = LiveSurveyMap()
    private var planFloorY: Float?
    private var scanned: [(name: String, draft: SurveyDraft, capture: CapturedRoom?, video: URL?)] = []
    private var active = false
    private var started = false
    private var processing = false
    private var completed = false
    private let prompt = UILabel()
    private var captureButton: UIButton?

    init(firstRoomName: String, recordVideos: Bool, useGuided: Bool, finished: @escaping (Result<SurveyDraft, Error>) -> Void,
         cancelled: @escaping () -> Void) {
        self.firstRoomName = firstRoomName
        self.recordVideos = recordVideos
        self.useGuided = useGuided
        self.finished = finished
        self.cancelled = cancelled
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        if #available(iOS 17.0, *), !useGuided, Self.canScanAutomatically {
            let capture = RoomCaptureView(frame: view.bounds, arSession: worldSession)
            capture.delegate = self
            lidar = capture
            addCamera(capture)
            controls(text: "Inizia la ripresa e inquadra pavimento, pareti e aperture.", actions: [])
        } else if ARWorldTrackingConfiguration.isSupported {
            let camera = ARSCNView(frame: view.bounds)
            guided = camera
            camera.delegate = self
            camera.scene.rootNode.addChildNode(guideLines)
            addCamera(camera)
            miniMap.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(miniMap)
            NSLayoutConstraint.activate([
                miniMap.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                miniMap.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
                miniMap.widthAnchor.constraint(equalToConstant: 150),
                miniMap.heightAnchor.constraint(equalToConstant: 145)
            ])
            let reticle = UILabel()
            reticle.text = "+"
            reticle.font = .systemFont(ofSize: 30, weight: .bold)
            reticle.textColor = .white
            reticle.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(reticle)
            NSLayoutConstraint.activate([reticle.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                         reticle.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
            controls(text: "Avvia il rilievo, poi inquadra il pavimento.", actions: [
                ("Inquadra pavimento", { [weak self] in self?.lockFloor() }),
                ("Segna angolo", { [weak self] in self?.mark() }),
                ("Annulla angolo", { [weak self] in self?.undo() }),
                ("Chiudi contorno", { [weak self] in self?.finishGuided() })
            ])
        } else {
            controls(text: "La fotocamera AR richiede un iPhone compatibile.", actions: [])
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started, !completed, lidar != nil || guided != nil else { return }
        started = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.viewIfLoaded?.window != nil, !self.completed, !self.active else { return }
                guard allowed else {
                    self.finish(.failure(SurveyError(message: "Abilita l’accesso alla fotocamera per fare il rilievo.")))
                    return
                }
                if self.lidar != nil {
                    self.refreshCaptureButton()
                } else if let camera = self.guided {
                    let config = ARWorldTrackingConfiguration()
                    config.planeDetection = [.horizontal]
                    camera.session.run(config)
                    self.refreshCaptureButton()
                }
            }
        }
    }

    private func addCamera(_ camera: UIView) {
        camera.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(camera)
        NSLayoutConstraint.activate([camera.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            camera.trailingAnchor.constraint(equalTo: view.trailingAnchor), camera.topAnchor.constraint(equalTo: view.topAnchor),
            camera.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
    }

    private func controls(text: String, actions: [(String, () -> Void)]) {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 5
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 12, left: 15, bottom: 12, right: 15)
        stack.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        stack.translatesAutoresizingMaskIntoConstraints = false
        prompt.text = text
        prompt.textColor = .white
        prompt.numberOfLines = 0
        stack.addArrangedSubview(prompt)
        if lidar != nil || guided != nil {
            let button = UIButton(type: .system)
            button.tintColor = .white
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if self.guided != nil {
                    if self.active { self.finishGuided() } else { self.startGuided() }
                } else {
                    if self.active { self.finishLiDAR() } else { self.startLiDAR() }
                }
            }, for: .touchUpInside)
            button.accessibilityIdentifier = "startRoomRecording"
            button.backgroundColor = UIColor(red: 0, green: 0.427, blue: 0.553, alpha: 1)
            button.layer.cornerRadius = 8
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
            captureButton = button
            refreshCaptureButton()
        }
        func makeButton(_ title: String, _ action: @escaping () -> Void) -> UIButton {
            let button = UIButton(type: .system)
            button.tintColor = .white
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.textAlignment = .center
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
            return button
        }
        func addRow(_ entries: [(String, () -> Void)]) {
            let row = UIStackView(arrangedSubviews: entries.map { makeButton($0.0, $0.1) })
            row.distribution = .fillEqually
            stack.addArrangedSubview(row)
        }
        if let floor = actions.first {
            stack.addArrangedSubview(makeButton(floor.0, floor.1))
            addRow(Array(actions.dropFirst()))
        }
        let closing: [ (String, () -> Void) ] = [
            ("Verifica pianta del piano", { [weak self] in self?.finishFloor() }),
            ("Rimuovi ultimo locale", { [weak self] in self?.removeLastRoom() })]
        if lidar != nil || guided != nil { addRow(closing) }
        stack.addArrangedSubview(makeButton("Esci") { [weak self] in self?.stop(); self?.cancelled() })
        recordingIndicator.text = "  ● REC  "
        recordingIndicator.font = .monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        recordingIndicator.textColor = .white
        recordingIndicator.backgroundColor = .systemRed
        recordingIndicator.layer.cornerRadius = 6
        recordingIndicator.clipsToBounds = true
        recordingIndicator.isHidden = true
        recordingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(recordingIndicator)
        NSLayoutConstraint.activate([
            recordingIndicator.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            recordingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor)])
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor), stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor)])
    }

    func stop() {
        completed = true
        lidar?.delegate = nil
        if active { lidar?.captureSession.stop() }
        if #available(iOS 17.0, *) { lidar?.captureSession.arSession.pause() }
        guided?.session.pause()
        active = false
        stopVideoTimer()
        video?.cancel()
        video = nil
        if !transferredVideos { try? FileManager.default.removeItem(at: recordingFolder) }
    }

    private func startLiDAR() {
        guard let lidar, started, !active, !processing, !completed,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        active = true
        prompt.text = recordVideos ? "Video e scansione LiDAR in corso. Inquadra pavimento, pareti e aperture."
            : "Scansione LiDAR in corso. Inquadra pavimento, pareti e aperture."
        refreshCaptureButton()
        startVideo(session: worldSession)
        lidar.captureSession.run(configuration: RoomCaptureSession.Configuration())
    }

    private func finishLiDAR() {
        guard active, let lidar else { return }
        active = false
        processing = true
        stopVideoTimer()
        prompt.text = "Elaborazione del locale…"
        refreshCaptureButton()
        if #available(iOS 17.0, *) { lidar.captureSession.stop(pauseARSession: false) }
    }

    @objc private func recordVideoFrame() {
        let source = guided?.session ?? worldSession
        guard active, let frame = source.currentFrame,
              frame.timestamp > (firstVideoTimestamp ?? -.infinity) else { return }
        video?.append(frame)
    }

    private func startVideo(session: ARSession) {
        guard recordVideos else { return }
        firstVideoTimestamp = session.currentFrame?.timestamp
        video = LiDARVideoRecorder(folder: recordingFolder, orientation: view.window?.windowScene?.interfaceOrientation ?? .portrait)
        let timer = CADisplayLink(target: self, selector: #selector(recordVideoFrame))
        timer.preferredFramesPerSecond = 15
        timer.add(to: .main, forMode: .common)
        videoTimer = timer
        recordingIndicator.isHidden = false
    }

    private func stopVideoTimer() {
        recordingIndicator.isHidden = true
        videoTimer?.invalidate()
        videoTimer = nil
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        guard !completed, active || processing else { return false }
        if let error {
            reportCaptureError(error.localizedDescription)
            return false
        }
        active = false
        processing = true
        stopVideoTimer()
        prompt.text = "Elaborazione del locale…"
        refreshCaptureButton()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: roomDataForProcessing)
                guard !self.completed else { return }
                let draft = self.makeDraft(room)
                guard draft.walls.count >= 3 else {
                    self.reportCaptureError("Non sono state rilevate abbastanza pareti. Riprendi il contorno e le aperture.")
                    return
                }
                let heights = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.sorted()
                let recorder = self.video
                self.video = nil
                let clip = await recorder?.finish()
                guard !self.completed else { return }
                self.confirm(draft, elevation: heights.isEmpty ? nil : heights[heights.count / 2], capture: room, video: clip)
            } catch {
                if !self.completed { self.reportCaptureError(error.localizedDescription) }
            }
        }
        return false
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {}

    private func makeDraft(_ capture: CapturedRoom) -> SurveyDraft {
        let walls = capture.walls.map(segment).filter { $0.length.isFinite && $0.length >= 0.09 }
        let floorLevels = capture.walls.map { Double($0.transform.columns.3.y - $0.dimensions.y / 2) }.filter(\.isFinite).sorted()
        let floor = floorLevels.isEmpty ? nil : floorLevels[floorLevels.count / 2]
        var typed: [SurveyOpening] = []
        var cuts: [SurveyWall] = []
        for (surfaces, category) in [(capture.doors, SurveyOpeningDetection.Category.door), (capture.windows, .window)] {
            for surface in surfaces {
                let line = segment(surface), height = Double(surface.dimensions.y)
                guard line.length.isFinite, line.length >= 0.1, height.isFinite, height > 0 else { continue }
                let bottom = Double(surface.transform.columns.3.y) - height / 2
                let detection = SurveyOpeningDetection(span: line, height: height,
                                                       floorOffset: floor.map { bottom - $0 }, category: category)
                guard let opening = detection.placed(in: walls), let cut = opening.symbol(in: walls)?.cut else {
                    if !cuts.contains(where: { SurveyOpeningDetection.sameAperture($0, line) }) { cuts.append(line) }
                    continue
                }
                if let index = typed.firstIndex(where: { old in
                    old.wallIndex == opening.wallIndex && old.symbol(in: walls).map {
                        SurveyOpeningDetection.sameAperture($0.cut, cut)
                    } == true
                }) {
                    // A low, tall glazed surface provides a more specific classification than a door.
                    if opening.kind == .french && typed[index].kind == .door {
                        let old = typed[index].symbol(in: walls)?.cut
                        if let old { cuts.removeAll { SurveyOpeningDetection.sameAperture($0, old) } }
                        typed[index] = opening
                        cuts.append(cut)
                    }
                    continue
                }
                typed.append(opening)
                cuts.removeAll { SurveyOpeningDetection.sameAperture($0, cut) }
                cuts.append(cut)
            }
        }
        for line in capture.openings.map(segment) where line.length.isFinite && line.length >= 0.04 {
            if !cuts.contains(where: { SurveyOpeningDetection.sameAperture($0, line) }) { cuts.append(line) }
        }
        var area = closedArea(walls)
        if #available(iOS 17.0, *) {
            let measuredArea = capture.floors.reduce(0.0) { $0 + floorArea($1) }
            if measuredArea.isFinite, measuredArea > 0 { area = measuredArea }
        }
        return SurveyDraft(walls: walls, openings: cuts, area: area, method: "roomplan-lidar",
                           furniture: capture.objects.compactMap(furniture), specifiedOpenings: typed)
    }

    @available(iOS 17.0, *)
    private func floorArea(_ surface: CapturedRoom.Surface) -> Double {
        let vertices = surface.polygonCorners.map { surface.transform * SIMD4<Float>($0.x, $0.y, $0.z, 1) }
        guard vertices.count >= 3 else { return 0 }
        return abs(vertices.indices.reduce(0.0) { sum, index in
            let a = vertices[index], b = vertices[(index + 1) % vertices.count]
            return sum + Double(a.x) * Double(b.z) - Double(b.x) * Double(a.z)
        }) / 2
    }

    private func furniture(_ object: CapturedRoom.Object) -> SurveyFurniture? {
        let center = object.transform.columns.3
        let axis = object.transform.columns.0
        let category = String(describing: object.category).prefix { $0 != "(" }
        let names = [
            "storage": "Mobile", "refrigerator": "Frigorifero", "stove": "Piano cottura",
            "bed": "Letto", "sink": "Lavabo", "washerDryer": "Lavatrice o asciugatrice",
            "toilet": "WC", "bathtub": "Vasca", "oven": "Forno", "dishwasher": "Lavastoviglie",
            "table": "Tavolo", "sofa": "Divano", "chair": "Sedia", "fireplace": "Camino",
            "television": "Televisore", "stairs": "Scala"
        ]
        let group: SurveyObjectGroup
        switch category {
        case "sink", "toilet", "bathtub": group = .fixtures
        case "refrigerator", "stove", "washerDryer", "oven", "dishwasher", "television": group = .appliances
        case "storage", "bed", "table", "sofa", "chair": group = .furniture
        default: group = .other
        }
        let confidence: String
        switch object.confidence {
        case .high: confidence = "Alta"
        case .medium: confidence = "Media"
        case .low: confidence = "Bassa"
        @unknown default: confidence = "Non disponibile"
        }
        return SurveyObjectPlacement.make(name: names[String(category)] ?? "Oggetto", group: group,
            confidence: confidence, roomIndex: 0, center: .init(x: Double(center.x), z: Double(center.z)),
            width: Double(object.dimensions.x), depth: Double(object.dimensions.z),
            angle: atan2(Double(axis.z), Double(axis.x)), height: Double(object.dimensions.y))
    }

    private func reportCaptureError(_ message: String) {
        active = false
        processing = false
        stopVideoTimer()
        video?.cancel()
        video = nil
        prompt.text = message
        refreshCaptureButton()
    }

    private func refreshCaptureButton() {
        let finish = !recordVideos ? "Chiudi contorno" : "Chiudi contorno e termina ripresa"
        let start = recordVideos ? "Inizia ripresa del locale" : "Inizia rilievo del locale"
        let activeTitle = guided != nil ? finish : "Termina scansione"
        captureButton?.setTitle(active ? activeTitle : start, for: .normal)
        captureButton?.isEnabled = started && !processing && !completed &&
            AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    private func segment(_ surface: CapturedRoom.Surface) -> SurveyWall {
        let half = surface.dimensions.x / 2
        let first = surface.transform * SIMD4<Float>(-half, 0, 0, 1)
        let last = surface.transform * SIMD4<Float>(half, 0, 0, 1)
        return SurveyWall(x1: Double(first.x), z1: Double(first.z), x2: Double(last.x), z2: Double(last.z))
    }

    private func startGuided() {
        guard let camera = guided, started, !active, !processing, !completed,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        clearGuide()
        active = true
        prompt.text = "Punta al pavimento e premi Inquadra pavimento."
        startVideo(session: camera.session)
        refreshCaptureButton()
    }

    private func lockFloor() {
        guard active, !processing, let camera = guided else {
            prompt.text = "Avvia prima il rilievo del locale."
            return
        }
        guard corners.isEmpty else {
            prompt.text = "Il pavimento è già acquisito. Segna il prossimo angolo."
            return
        }
        guard let frame = camera.session.currentFrame, case .normal = frame.camera.trackingState,
              let query = camera.raycastQuery(from: CGPoint(x: camera.bounds.midX, y: camera.bounds.midY),
                                              allowing: .existingPlaneGeometry, alignment: .horizontal),
              let hit = camera.session.raycast(query).first(where: {
                  frame.camera.transform.columns.3.y - $0.worldTransform.columns.3.y >= 0.50
              }) else {
            prompt.text = "Muovi lentamente l’iPhone verso il pavimento e riprova."
            return
        }
        let elevation = hit.worldTransform.columns.3.y
        if let planFloorY, abs(planFloorY - elevation) > 0.55 {
            prompt.text = "Salva questa pianta prima di rilevare un altro piano."
            return
        }
        floorY = elevation
        prompt.text = "Pavimento acquisito. Punta al primo angolo e premi Segna angolo."
    }

    private func mark() {
        guard active, !processing, let camera = guided,
              let frame = camera.session.currentFrame, case .normal = frame.camera.trackingState else {
            prompt.text = "Inizia la ripresa e muovi lentamente l’iPhone verso il pavimento."
            return
        }
        guard let floorY else { prompt.text = "Premi Inquadra pavimento prima di segnare gli angoli."; return }
        let cameraPosition = frame.camera.transform.columns.3
        let direction = -frame.camera.transform.columns.2
        guard direction.y < -0.06 else {
            prompt.text = "Inclina l’iPhone verso il pavimento, in direzione dell’angolo."
            return
        }
        let along = (floorY - cameraPosition.y) / direction.y
        guard (0.2...18).contains(along) else {
            prompt.text = "Avvicinati all’angolo o inclina l’iPhone verso il pavimento."
            return
        }
        let hit = cameraPosition + direction * along
        guard corners.allSatisfy({
            let position = $0.transform.columns.3
            return hypot(position.x - hit.x, position.z - hit.z) >= 0.09
        }) else {
            prompt.text = "Questo angolo è già segnato. Se hai completato il giro, premi Chiudi contorno."
            return
        }
        guard corners.count < 36 else { prompt.text = "Hai raggiunto il massimo di 36 angoli."; return }
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(hit.x, floorY, hit.z, 1)
        let corner = ARAnchor(name: "ReKitSurveyCorner", transform: transform)
        corners.append(corner)
        camera.session.add(anchor: corner)
        redrawGuide()
        prompt.text = "\(corners.count) angoli segnati. Procedi lungo il contorno della stanza."
    }

    nonisolated func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        guard anchor.name == "ReKitSurveyCorner" else { return nil }
        let sphere = SCNSphere(radius: 0.037)
        sphere.firstMaterial?.diffuse.contents = UIColor.systemCyan
        sphere.firstMaterial?.lightingModel = .constant
        let node = SCNNode(geometry: sphere)
        node.position.y = 0.04
        return node
    }

    private func redrawGuide() {
        miniMap.rooms = scanned.map { $0.draft.walls }
        miniMap.points = corners.map { anchor in
            let p = anchor.transform.columns.3
            return SurveyPoint(x: Double(p.x), z: Double(p.z))
        }
        miniMap.setNeedsDisplay()
        guideLines.childNodes.forEach { $0.removeFromParentNode() }
        for (a, b) in zip(corners, corners.dropFirst()) {
            let first = a.transform.columns.3, last = b.transform.columns.3
            let dx = last.x - first.x, dz = last.z - first.z
            let cylinder = SCNCylinder(radius: 0.009, height: CGFloat(hypot(dx, dz)))
            cylinder.firstMaterial?.diffuse.contents = UIColor.systemCyan
            cylinder.firstMaterial?.lightingModel = .constant
            let line = SCNNode(geometry: cylinder)
            line.position = SCNVector3((first.x + last.x) / 2, first.y + 0.025, (first.z + last.z) / 2)
            line.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(SIMD3<Float>(dx, 0, dz)))
            guideLines.addChildNode(line)
        }
    }

    private func clearGuide() {
        if let camera = guided { for anchor in corners { camera.session.remove(anchor: anchor) } }
        corners.removeAll()
        floorY = nil
        redrawGuide()
    }

    private func undo() {
        guard active, !processing, let last = corners.popLast() else { return }
        guided?.session.remove(anchor: last)
        redrawGuide()
        prompt.text = "\(corners.count) angoli segnati."
    }

    private func finishGuided() {
        guard active, !processing else { return }
        let positions = corners.map { anchor in
            (guided?.session.currentFrame?.anchors.first { $0.identifier == anchor.identifier } ?? anchor).transform.columns.3
        }
        guard positions.count >= 3 else { prompt.text = "Segna almeno tre angoli."; return }
        let walls = positions.indices.map { index in
            let a = positions[index], b = positions[(index + 1) % positions.count]
            return SurveyWall(x1: Double(a.x), z1: Double(a.z), x2: Double(b.x), z2: Double(b.z))
        }
        guard walls.allSatisfy({ $0.length >= 0.09 }), let area = closedArea(walls), area >= 0.35 else {
            prompt.text = "Controlla gli angoli. Il contorno deve chiudersi senza incroci."
            return
        }
        processing = true
        active = false
        stopVideoTimer()
        refreshCaptureButton()
        let measured = SurveyDraft(walls: walls, openings: [], area: area, method: "arkit-corners")
        let elevation = floorY
        let recorder = video
        video = nil
        Task { @MainActor [weak self] in
            let clip = await recorder?.finish()
            guard let self, !self.completed else {
                if let clip { try? FileManager.default.removeItem(at: clip) }
                return
            }
            self.confirm(measured, elevation: elevation, video: clip)
        }
    }

    private func confirm(_ room: SurveyDraft, elevation: Float?, capture: CapturedRoom? = nil, video: URL? = nil) {
        if let elevation, let planFloorY, abs(elevation-planFloorY) > 0.55 {
            if let video { try? FileManager.default.removeItem(at: video) }
            processing = false
            prompt.text = "Salva questa pianta prima di rilevare un altro piano."
            refreshCaptureButton()
            return
        }
        var details: [String] = []
        if capture != nil {
            details = SurveyObjectGroup.allCases.compactMap { group in
                let count = room.furniture.filter { $0.category == group }.count
                return count > 0 ? "\(group.title): \(count)" : nil
            }
            if details.isEmpty { details = ["RoomPlan non ha rilevato oggetti in questo locale."] }
        }
        if recordVideos && video == nil {
            details.append("Il video del locale non è stato salvato.")
        }
        let dialog = UIAlertController(title: "Aggiungi locale alla pianta",
            message: details.isEmpty ? nil : details.joined(separator: "\n"), preferredStyle: .alert)
        dialog.addTextField { field in
            field.placeholder = "Nome di stanza o corridoio"
            field.text = self.scanned.isEmpty && !self.firstRoomName.isEmpty ? self.firstRoomName : "Locale \(self.scanned.count + 1)"
        }
        dialog.addAction(UIAlertAction(title: "Rifai", style: .cancel) { [weak self] _ in
            if let video { try? FileManager.default.removeItem(at: video) }
            guard let self else { return }
            self.processing = false
            self.clearGuide()
            self.refreshCaptureButton()
            self.prompt.text = "Avvia di nuovo il rilievo del locale."
        })
        dialog.addAction(UIAlertAction(title: "Aggiungi", style: .default) { [weak self, weak dialog] _ in
            guard let self else { return }
            let entered = dialog?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.scanned.append((entered.isEmpty ? "Locale \(self.scanned.count + 1)" : entered, room, capture, video))
            self.planFloorY = self.planFloorY ?? elevation
            self.clearGuide()
            self.processing = false
            self.refreshCaptureButton()
            self.prompt.text = "\(self.scanned.count) locali acquisiti. Passa attraverso la porta e entra nel prossimo locale."
        })
        present(dialog, animated: true)
    }

    private func removeLastRoom() {
        guard !processing, !active, let removed = scanned.popLast() else { return }
        if let clip = removed.video { try? FileManager.default.removeItem(at: clip) }
        if scanned.isEmpty { planFloorY = nil }
        redrawGuide()
        prompt.text = "\(scanned.count) locali nella pianta."
    }

    private func finishFloor() {
        guard !processing, let first = scanned.first?.draft.walls.first else {
            prompt.text = "Aggiungi almeno un locale alla pianta."
            return
        }
        guard !active, corners.isEmpty else {
            prompt.text = "Aggiungi il locale in corso prima di concludere il piano."
            return
        }
        let captures = scanned.compactMap { $0.capture }
        if #available(iOS 17.0, *), captures.count > 1, captures.count == scanned.count {
            processing = true
            refreshCaptureButton()
            prompt.text = "Unione delle scansioni…"
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: captures)
                    guard !self.completed else { return }
                    let walls = structure.walls.map(self.segment).filter { $0.length.isFinite && $0.length >= 0.09 }
                    let openings = (structure.doors + structure.windows + structure.openings).map(self.segment)
                        .filter { $0.length.isFinite && $0.length >= 0.04 }
                    guard !walls.isEmpty else { throw SurveyError(message: "La fusione non contiene pareti.") }
                    let refined = Dictionary(structure.rooms.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
                    let geometry = SurveyGeometry(walls: walls, openings: openings)
                    self.finish(.success(self.floorDraft(origin: first, merged: geometry, refined: refined)))
                } catch {
                    guard !self.completed else { return }
                    self.reportCaptureError("RoomPlan non è riuscito a unire automaticamente le riprese.")
                    let dialog = UIAlertController(title: "Unione delle stanze", message:
                        "Puoi verificare le posizioni rilevate durante la ripresa o riprovare l’unione.",
                        preferredStyle: .alert)
                    dialog.addAction(UIAlertAction(title: "Continua rilievo", style: .cancel))
                    dialog.addAction(UIAlertAction(title: "Verifica posizioni", style: .default) { [weak self] _ in
                        guard let self else { return }
                        self.finish(.success(self.floorDraft(origin: first)))
                    })
                    self.present(dialog, animated: true)
                }
            }
        } else {
            finish(.success(floorDraft(origin: first)))
        }
    }

    private func floorDraft(origin: SurveyWall, merged: SurveyGeometry? = nil,
                            refined: [UUID: CapturedRoom] = [:]) -> SurveyDraft {
        func relative(_ wall: SurveyWall) -> SurveyWall {
            wall.transformed(originX: origin.x1, originZ: origin.z1)
        }
        var walls: [SurveyWall] = [], openings: [SurveyWall] = [], rooms: [SurveySpace] = []
        var objects: [SurveyFurniture] = [], typed: [SurveyOpening] = []
        for (index, item) in scanned.enumerated() {
            var draft = item.draft
            if let capture = item.capture, let adjusted = refined[capture.identifier] {
                let revised = makeDraft(adjusted)
                if revised.walls.count >= 3 { draft = revised }
            }
            rooms.append(SurveySpace(name: item.name, wallStart: walls.count, wallCount: draft.walls.count,
                method: draft.method, areaM2: draft.area, openingStart: openings.count, openingCount: draft.openings.count))
            let wallOffset = walls.count
            typed += draft.specifiedOpenings.map { aperture in
                var shifted = aperture
                shifted.wallIndex += wallOffset
                return shifted
            }
            walls.append(contentsOf: draft.walls.map(relative))
            openings.append(contentsOf: draft.openings.map(relative))
            for object in draft.furniture {
                var placed = object.transformed(originX: origin.x1, originZ: origin.z1)
                placed.roomIndex = index
                objects.append(placed)
            }
        }
        let area = rooms.allSatisfy { $0.areaM2 != nil } ? rooms.reduce(0.0) { $0 + ($1.areaM2 ?? 0) } : nil
        let clips = scanned.compactMap { item -> SurveyClip? in
            guard let file = item.video else { return nil }
            return SurveyClip(id: file.deletingPathExtension().lastPathComponent, room: item.name)
        }
        return SurveyDraft(walls: walls, openings: openings, area: area,
            method: lidar == nil ? "arkit-house" : "roomplan-lidar-house", rooms: rooms, furniture: objects,
            merged: merged?.transformed(originX: origin.x1, originZ: origin.z1),
            specifiedOpenings: typed, videos: clips, temporaryVideoFolder: clips.isEmpty ? nil : recordingFolder)
    }

    private func finish(_ result: Result<SurveyDraft, Error>) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.completed else { return }
            if case .success(let draft) = result { self.transferredVideos = draft.temporaryVideoFolder != nil }
            self.completed = true
            self.finished(result)
        }
    }

    private func closedArea(_ walls: [SurveyWall]) -> Double? {
        guard let first = walls.first else { return nil }
        var rest = Array(walls.dropFirst())
        var points = [SIMD2(first.x1, first.z1), SIMD2(first.x2, first.z2)]
        while !rest.isEmpty, let last = points.last {
            guard let match = rest.indices.min(by: { gap(rest[$0], last) < gap(rest[$1], last) }),
                  gap(rest[match], last) < 0.25 else { return nil }
            let wall = rest.remove(at: match)
            let a = SIMD2(wall.x1, wall.z1), b = SIMD2(wall.x2, wall.z2)
            points.append(simd_distance(last, a) <= simd_distance(last, b) ? b : a)
        }
        guard let last = points.last, simd_distance(points[0], last) < 0.25 else { return nil }
        points.removeLast()
        var signed = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            signed += cross(a, b)
            for j in points.indices where j > i + 1 && !(i == 0 && j == points.count - 1) {
                let c = points[j], d = points[(j + 1) % points.count]
                if cross(b-a,c-a) * cross(b-a,d-a) < 0 && cross(d-c,a-c) * cross(d-c,b-c) < 0 { return nil }
            }
        }
        return abs(signed) / 2

        func gap(_ wall: SurveyWall, _ point: SIMD2<Double>) -> Double {
            min(simd_distance(SIMD2(wall.x1,wall.z1),point), simd_distance(SIMD2(wall.x2,wall.z2),point))
        }
        func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x*b.y - a.y*b.x }
    }
}
private final class LiveSurveyMap: UIView {
    var points: [SurveyPoint] = []
    var rooms: [[SurveyWall]] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.10, alpha: 0.86)
        layer.cornerRadius = 12
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Pianta in tempo reale"
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                                                       .foregroundColor: UIColor.white]
        ("Pianta in tempo reale" as NSString).draw(at: CGPoint(x: 10, y: 8), withAttributes: attributes)
        let completed = rooms.flatMap { $0 }
        let all = points + completed.flatMap { [SurveyPoint(x: $0.x1, z: $0.z1), SurveyPoint(x: $0.x2, z: $0.z2)] }
        guard let first = all.first else { return }
        let xs = all.map(\.x), zs = all.map(\.z)
        let minX = xs.min() ?? first.x, minZ = zs.min() ?? first.z
        let width = (xs.max() ?? minX) - minX, height = (zs.max() ?? minZ) - minZ
        let viewWidth = Double(rect.width), viewHeight = Double(rect.height)
        let scale = min((viewWidth - 22) / max(width, 0.6), (viewHeight - 48) / max(height, 0.6))
        func plot(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: (viewWidth - width * scale) / 2 + (x - minX) * scale,
                    y: (viewHeight - height * scale) / 2 + 9 + (z - minZ) * scale)
        }
        let completedLines = UIBezierPath()
        for wall in completed {
            completedLines.move(to: plot(wall.x1, wall.z1))
            completedLines.addLine(to: plot(wall.x2, wall.z2))
        }
        UIColor.white.withAlphaComponent(0.6).setStroke()
        completedLines.lineWidth = 1.5
        completedLines.stroke()
        guard let start = points.first else { return }
        let current = UIBezierPath()
        current.move(to: plot(start.x, start.z))
        for item in points.dropFirst() { current.addLine(to: plot(item.x, item.z)) }
        UIColor.systemCyan.setStroke()
        UIColor.systemCyan.setFill()
        current.lineWidth = 2
        current.stroke()
        for item in points {
            let p = plot(item.x, item.z)
            UIBezierPath(ovalIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
        }
        accessibilityValue = "\(points.count) angoli segnati"
    }
}
