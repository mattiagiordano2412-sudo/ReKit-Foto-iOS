import SwiftUI
import CoreImage
import simd
import RoomPlan
import ARKit
import AVFoundation
import UIKit
import SceneKit

struct RoomSurveysView: View {
    let root: URL
    let projectId: String
    let roomName: String
    @State private var records: [SurveyRecord] = []
    @State private var recordDates: [String: Date] = [:]
    @State private var selectingRecords = false
    @State private var selectedRecords: Set<String> = []
    @State private var confirmRecordDeletion = false
    @StateObject private var disto = DistoConnection()
    private enum CaptureMode: String, Identifiable {
        case guided, lidar
        #if DEBUG && targetEnvironment(simulator)
        case sample
        #endif
        var id: Self { self }
    }

    @State private var capture: CaptureMode?
    @State private var recordVideos = false
    @AppStorage("surveyUseUltraWide") private var useUltraWide = false
    @State private var sketch = false
    @State private var wideVideo = false
    @State private var recordedWideVideo: URL?
    @State private var wideVideoExport = false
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
                if ProcessInfo.processInfo.environment["REKIT_UI_FIXTURE"] == "saved-lidar" {
                    Button("Salva rilievo LiDAR campione", action: saveSimulatedLegacySurvey)
                        .accessibilityIdentifier("saveLegacyLidarFixture")
                }
                #endif
                Toggle("Registra anche il video", isOn: $recordVideos).accessibilityIdentifier("surveyVideo")
                Toggle("Grandangolo 0,5×", isOn: $useUltraWide)
                    .accessibilityIdentifier("surveyUltraWide")
                if useUltraWide && SurveyCameraController.ultraWideFormat == nil {
                    Text("Il rilievo su questo iPhone usa la fotocamera standard. Per un video a 0,5× usa Ripresa grandangolare.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil {
                    Button { wideVideo = true } label: {
                        Label("Ripresa grandangolare 0,5×", systemImage: "video")
                    }
                }
                Text("Per inserire aperture e arredi in automatico, usa la scansione LiDAR. Puoi salvare anche il video.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !records.isEmpty {
                Section("Rilievi salvati") {
                    ForEach(records) { record in
                        savedRecordRow(record)
                    }
                }
            }
        }
        .navigationTitle("Disegna rilievo")
        .toolbar {
            if selectingRecords {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla", action: endRecordSelection)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Elimina", role: .destructive) { confirmRecordDeletion = true }
                        .disabled(selectedRecords.isEmpty)
                }
            } else if !records.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Seleziona") { selectingRecords = true }
                }
            }
        }
        .confirmationDialog("Eliminare i rilievi selezionati?", isPresented: $confirmRecordDeletion,
                            titleVisibility: .visible) {
            Button("Elimina (\(selectedRecords.count))", role: .destructive, action: deleteSelectedRecords)
        } message: {
            Text("Eliminerai i rilievi selezionati, inclusi tutti i loro locali, le foto delle pareti e i video associati.")
        }
        .onAppear(perform: reload)
        .sheet(isPresented: $sketch) {
            SurveySketchView(project: projectId, roomName: roomName, showPlanName: true, sharedDisto: disto) { record in
                try saveEditedRecord(record)
                newlySaved = record
            }
        }
        .navigationDestination(isPresented: Binding(get: { newlySaved != nil }, set: { if !$0 { newlySaved = nil } })) {
            if let newlySaved { detail(newlySaved) }
        }
        .fullScreenCover(isPresented: $wideVideo, onDismiss: {
            if recordedWideVideo != nil { wideVideoExport = true }
        }) {
            SurveyWideVideo { result in
                wideVideo = false
                switch result {
                case .success(let url): recordedWideVideo = url
                case .failure(let error): pendingCaptureError = error.localizedDescription
                }
            } close: { wideVideo = false }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $wideVideoExport, onDismiss: {
            if let recordedWideVideo { try? FileManager.default.removeItem(at: recordedWideVideo) }
            recordedWideVideo = nil
        }) {
            if let recordedWideVideo { SurveyWideVideoShare(url: recordedWideVideo) }
        }
        .fullScreenCover(item: $capture, onDismiss: finishPresentation) { mode in
            SurveyCaptureFlow(firstRoomName: roomName, projectId: projectId, recordVideos: recordVideos, useUltraWide: useUltraWide,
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

    @ViewBuilder private func savedRecordRow(_ record: SurveyRecord) -> some View {
        let title = record.isDraft == true ? "Riprendi bozza · " + record.name : record.name
        let checked = selectedRecords.contains(record.id)
        let label = VStack(alignment: .leading, spacing: 3) {
            Text(title)
            if let date = recordDates[record.id] {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if selectingRecords {
            Button {
                if checked { selectedRecords.remove(record.id) }
                else { selectedRecords.insert(record.id) }
            } label: {
                HStack {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    label
                    Spacer()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(checked ? .isSelected : [])
        } else {
            NavigationLink { detail(record) } label: { label }
                .accessibilityIdentifier("savedSurvey-\(record.name)")
                .highPriorityGesture(LongPressGesture().onEnded { _ in
                    selectedRecords.insert(record.id)
                    selectingRecords = true
                })
        }
    }

    private func endRecordSelection() {
        selectedRecords.removeAll()
        selectingRecords = false
    }

    private func deleteSelectedRecords() {
        let manager = FileManager.default
        var failed: [String] = []
        var cleanupFailed = false
        for record in records where selectedRecords.contains(record.id) {
            guard !record.id.isEmpty, record.id != ".", record.id != "..",
                  !record.id.contains("/"), !record.id.contains("\\") else {
                failed.append(record.name)
                continue
            }
            let survey = folder.appendingPathComponent(record.id + ".json", isDirectory: false)
            let media = videoFolder(record.id)
            let stagedMedia = folder.appendingPathComponent(".eliminato-" + UUID().uuidString, isDirectory: true)
            do {
                if manager.fileExists(atPath: media.path) {
                    try manager.moveItem(at: media, to: stagedMedia)
                }
                do {
                    try manager.removeItem(at: survey)
                } catch {
                    if manager.fileExists(atPath: stagedMedia.path) {
                        do { try manager.moveItem(at: stagedMedia, to: media) }
                        catch { cleanupFailed = true }
                    }
                    throw error
                }
                if manager.fileExists(atPath: stagedMedia.path) {
                    do { try manager.removeItem(at: stagedMedia) }
                    catch { cleanupFailed = true }
                }
            } catch {
                failed.append(record.name)
            }
        }
        endRecordSelection()
        reload()
        var issues: [String] = []
        if !failed.isEmpty { issues.append("Impossibile eliminare i rilievi " + failed.joined(separator: ", ") + ".") }
        if cleanupFailed { issues.append("Impossibile completare la rimozione dei video associati.") }
        problem = issues.joined(separator: "\n")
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
    private func saveSimulatedLegacySurvey() {
        func footprint(x: Double, z: Double, width: Double, depth: Double) -> [SurveyWall] {
            let points = SurveySketch.rectangle(width: width, depth: depth)
            return points.indices.map { index in
                let a = points[index], b = points[(index + 1) % points.count]
                return SurveyWall(x1: a.x + x, z1: a.z + z, x2: b.x + x, z2: b.z + z)
            }
        }
        let first = footprint(x: 0, z: 0, width: 4, depth: 1.45)
        let second = footprint(x: 3.846, z: 0.08, width: 3, depth: 1.41)
        let displaced = SurveyRoomPlacement.Pose(angle: 0.02, x: -3.2, z: 0.45)
        let doors = [
            SurveyOpening(wallIndex: 1, kind: .door, offset: 0.29, width: 0.91),
            SurveyOpening(wallIndex: 7, kind: .door, offset: 0.26, width: 0.87)
        ]
        let walls = first + second.map(displaced.wall)
        let rooms: [SurveySpace] = [
            .init(name: "Locale", wallStart: 0, wallCount: 4, method: "roomplan-lidar", areaM2: 5.8,
                  openingStart: 0, openingCount: 1),
            .init(name: "Disimpegno", wallStart: 4, wallCount: 4, method: "roomplan-lidar", areaM2: 4.23,
                  openingStart: 1, openingCount: 1)
        ]
        let record = SurveyRecord(version: 1, id: "legacy-lidar", projectId: projectId, name: "Rilievo LiDAR salvato",
            walls: walls, openings: doors.compactMap { $0.symbol(in: walls)?.cut },
            areaM2: 10.03, method: "roomplan-lidar-house", calibration: nil, rooms: rooms,
            merged: .init(walls: first + second, openings: doors.prefix(1).compactMap { $0.symbol(in: first)?.cut }),
            specifiedOpenings: doors)
        do { try saveEditedRecord(record) }
        catch { problem = error.localizedDescription }
    }

    private static func simulatedScan() -> SurveyDraft {
        let points = SurveySketch.rectangle(width: 4, depth: 3)
        let walls = points.indices.map { index in
            let a = points[index], b = points[(index + 1) % points.count]
            return SurveyWall(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
        }
        var objects = [
            SurveyObjectPlacement.make(name: "Divano", group: .furniture, confidence: "Alta", roomIndex: 0,
                center: .init(x: 2, z: 1.5), width: 1.8, depth: 0.8, angle: 0, height: 0.9),
            SurveyObjectPlacement.make(name: "Lavabo", group: .fixtures, confidence: "Media", roomIndex: 0,
                center: .init(x: 3, z: 0.75), width: 0.6, depth: 0.4, angle: 0, height: 0.8)
        ].compactMap { $0 }
        if ProcessInfo.processInfo.environment["REKIT_UI_FURNITURE_EDIT"] == "1",
           let chair = SurveyObjectPlacement.make(name: "Poltrona", group: .furniture, confidence: "Alta", roomIndex: 0,
                center: .init(x: 0.65, z: 2.25), width: 0.81, depth: 0.78, angle: 0, height: 0.84) {
            objects.append(chair)
        }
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
                     } : nil, sharedDisto: disto)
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
        let entries = files.filter { $0.pathExtension == "json" }.compactMap { url -> (SurveyRecord, Date?)? in
            guard let bytes = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(SurveyRecord.self, from: bytes),
                  url.lastPathComponent == record.id + ".json" else { return nil }
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return (record, date)
        }.sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
        records = entries.map { $0.0 }
        recordDates = [:]
        for (record, date) in entries { recordDates[record.id] = date }
    }
}

private struct SurveyCaptureFlow<Detail: View>: View {
    @State private var draft: SurveyDraft?
    @State private var completedPlan: SurveyRecord?
    let firstRoomName: String
    let projectId: String
    let recordVideos: Bool
    let useUltraWide: Bool
    let useGuided: Bool
    let save: (SurveyRecord, SurveyDraft) throws -> SurveyRecord
    let detail: (SurveyRecord) -> Detail
    let close: () -> Void
    let failed: (Error) -> Void

    init(firstRoomName: String, projectId: String, recordVideos: Bool, useUltraWide: Bool, useGuided: Bool, initialDraft: SurveyDraft?,
         save: @escaping (SurveyRecord, SurveyDraft) throws -> SurveyRecord, detail: @escaping (SurveyRecord) -> Detail,
         close: @escaping () -> Void, failed: @escaping (Error) -> Void) {
        self.firstRoomName = firstRoomName
        self.projectId = projectId
        self.recordVideos = recordVideos
        self.useUltraWide = useUltraWide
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
                NativeRoomScanner(firstRoomName: firstRoomName, recordVideos: recordVideos, useUltraWide: useUltraWide, useGuided: useGuided) { outcome in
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
    private var displayedSymbols: [SurveyOpeningSymbol] {
        if !showReference, let merged = draft.merged {
            guard draft.mergedRoomPlacementVerified == true else { return [] }
            return SurveyOpening.symbols(draft.specifiedOpenings, in: draft.walls, projectedOn: merged.walls)
        }
        return draft.specifiedOpenings.compactMap { $0.symbol(in: draft.walls) }
    }
    private var visibleFurniture: [SurveyFurniture] {
        draft.furniture.filter { !excluded.contains($0.id) }.map { $0.transformed(scale: factor) }
    }

    var body: some View {
        NavigationStack {
            Form {
                SurveyFurnitureControls(furniture: draft.furniture, excluded: $excluded)
                SurveyCanvas(walls: (showReference ? draft.walls : drawing.walls).map { $0.transformed(scale: factor) },
                             openings: (showReference ? draft.openings : drawing.openings).map { $0.transformed(scale: factor) },
                             furniture: visibleFurniture,
                             reference: showReference ? index : nil,
                             wallPicked: showReference ? { index = $0 } : nil,
                             openingSymbols: displayedSymbols.flatMap(\.geometry)
                                .map { $0.transformed(scale: factor) }).frame(height: 250)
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
                specifiedOpenings: draft.specifiedOpenings.map { $0.scaled(factor) }, isDraft: asDraft,
                measuredWallHeights: draft.measuredWallHeights?.mapValues { $0 * factor },
                meshes: draft.meshes?.map { $0.transformed(scale: factor) },
                floorTextures: draft.floorTextures?.mapValues { .init(image: $0.image, tileMeters: $0.tileMeters * factor) },
                mergedRoomPlacementVerified: draft.mergedRoomPlacementVerified))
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

enum SurveyEditGlyph: Shape {
    case move, rotate, align, corner, extend

    static let touchSize: CGFloat = 48

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 12) * unit, y: rect.midY + (y - 12) * unit)
        }
        var path = Path()
        func line(_ points: [(CGFloat, CGFloat)]) {
            guard let first = points.first else { return }
            path.move(to: point(first.0, first.1))
            for (x, y) in points.dropFirst() { path.addLine(to: point(x, y)) }
        }
        switch self {
        case .move:
            line([(12, 4), (12, 9)])
            line([(9, 6), (12, 3), (15, 6)])
            line([(12, 15), (12, 20)])
            line([(9, 18), (12, 21), (15, 18)])
            line([(4, 12), (9, 12)])
            line([(6, 9), (3, 12), (6, 15)])
            line([(15, 12), (20, 12)])
            line([(18, 9), (21, 12), (18, 15)])
            line([(12, 10), (14, 12), (12, 14), (10, 12), (12, 10)])
        case .rotate:
            path.move(to: point(5, 9))
            path.addQuadCurve(to: point(6, 18), control: point(2, 14))
            path.addQuadCurve(to: point(18, 19), control: point(11, 23))
            path.addQuadCurve(to: point(19, 7), control: point(24, 14))
            line([(14, 8), (19, 6), (21, 11)])
            path.addEllipse(in: CGRect(origin: point(11, 12), size: CGSize(width: 2 * unit, height: 2 * unit)))
        case .align:
            line([(5, 3), (5, 21)])
            line([(11, 8), (21, 8)])
            line([(12, 5), (9, 8), (12, 11)])
            line([(11, 16), (18, 16)])
            line([(12, 13), (9, 16), (12, 19)])
        case .corner:
            line([(3, 8), (16, 8), (16, 21)])
            line([(16, 3), (16, 5)])
            line([(19, 8), (21, 8)])
            line([(12, 12), (12, 16)])
            line([(8, 12), (12, 12)])
        case .extend:
            line([(3, 13), (11, 13)])
            line([(12.5, 13), (17.5, 13)])
            line([(15, 10), (18, 13), (15, 16)])
            line([(21, 5), (21, 21)])
        }
        return path
    }

    func icon(size: CGFloat = 22) -> some View {
        stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SurveyEditTouchLabel: View {
    let title: String
    let pressed: Bool
    var badge = true
    @State private var recentlyPressed = false

    var body: some View {
        Group {
            if badge {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(rekitBlue, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(title).foregroundStyle(.primary)
            }
        }
        .opacity(pressed || recentlyPressed ? 1 : 0)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onChange(of: pressed) { if $0 { recentlyPressed = true } }
        .task(id: pressed) {
            guard !pressed, recentlyPressed else { return }
            do { try await Task.sleep(nanoseconds: 1_250_000_000) } catch { return }
            recentlyPressed = false
        }
    }
}

struct SurveyEditButtonStyle: ButtonStyle {
    let title: String
    var fillsRow = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
                .foregroundStyle(isEnabled ? rekitBlue : Color.secondary)
                .frame(width: SurveyEditGlyph.touchSize, height: SurveyEditGlyph.touchSize)
                .background(rekitBlue.opacity(configuration.isPressed ? 0.24 : 0.10),
                            in: RoundedRectangle(cornerRadius: 12))
            if fillsRow {
                SurveyEditTouchLabel(title: title, pressed: configuration.isPressed, badge: false)
            }
        }
        .frame(maxWidth: fillsRow ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .top) {
            if !fillsRow {
                SurveyEditTouchLabel(title: title, pressed: configuration.isPressed)
                    .alignmentGuide(.top) { $0.height + 6 }
            }
        }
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
    var onElementDrag: ((Target, SurveyPoint) -> Void)?
    var dragAllowed: ((Target) -> Bool)?
    var targetPicked: ((Target) -> Void)?
    var prioritize: Target.Kind = .dimension
    var roomPolygons: [Int: [SurveyPoint]] = [:]
    var roomLabels: [Int: String] = [:]
    var selectedRoom: Int?
    var selectedObjects: Set<UUID> = []
    var wallFaces: [SurveyWallFace] = []
    var wallPresentation: SurveyWallPresentation? = nil

    enum Target {
        enum Kind { case dimension, wall, opening, furniture, room }
        case dimension(Int), diagonal(SurveyWall), wall(Int), opening(SurveyOpening), furniture(SurveyFurniture), room(Int)

        var kind: Kind {
            switch self {
            case .dimension, .diagonal: return .dimension
            case .wall: return .wall
            case .opening: return .opening
            case .furniture: return .furniture
            case .room: return .room
            }
        }
    }
    var interactiveViewport = false
    var singleFingerViewportPan = true
    var viewportReset = 0
    var showDimensions = true
    var diagonalLines: [SurveyWall] = []
    var wallDepths: [Double] = []
    var selectableOpenings: [SurveyOpening] = []
    var openingPicked: ((SurveyOpening) -> Void)?
    var activeOpening: SurveyOpening?
    var offsetPicked: ((Bool) -> Void)?
    var wallQuotes: [SurveyWallQuote] = []
    var wallQuotePicked: ((SurveyWallQuote) -> Void)?
    var openingWidthPicked: ((SurveyOpening) -> Void)?
    var dimensionOffsets: [String: Double] = [:]
    var dimensionMoved: ((String, Double) -> Void)?
    var rotationCenter: SurveyPoint?
    var roomRotated: ((Double) -> Void)?
    var preservesRoomViewport = false
    var roomPressEnabled = false
    var alignmentWalls: [Int]? = nil
    var alignmentSelection: Int? = nil
    var alignmentWallPicked: ((Int) -> Void)?
    var wallSnapPoints: [SurveyPoint]?
    var wallSketchStart: SurveyPoint?
    var wallSketchFreeEnd = false
    var wallSketchPicked: ((SurveyPoint) -> Void)?
    var wallJoinPicked: ((Int, SurveyPoint) -> Void)?
    @GestureState private var roomRotation: Double? = nil
    @GestureState private var roomHandleDrag: CGSize? = nil
    @State private var roomHandleTitle = "Sposta locale"
    @State private var dimensionDrag: (key: String, direction: CGVector)?
    @State private var drag: CGSize = .zero
    @State private var pan: CGSize = .zero
    @State private var scale = 1.0
    @State private var movingRoom: Int?
    @State private var dragTarget: Target?
    @State private var dragSession: (start: CGPoint, fingers: Int, roomPress: Bool)?
    @State private var roomViewportWalls: [SurveyWall]?
    @State private var panning = false

    private var faces: [SurveyWallFace] {
        wallFaces.count == walls.count ? wallFaces : SurveyWallFace.build(walls: walls, depths: wallDepths)
    }

    private func fit(_ size: CGSize) -> Projection? {
        let frameWalls = roomViewportWalls ?? walls
        return Projection(walls: frameWalls, size: size,
                          angle: interactiveViewport ? Projection.angle(frameWalls, size: size) : 0,
                          zoom: scale, pan: CGSize(width: pan.width + (panning ? drag.width : 0),
                                                   height: pan.height + (panning ? drag.height : 0)))
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard let projection = fit(size) else { return }
                let point = projection.point
                let wallFaces = faces
                let roomOffset = roomHandleDrag ?? (movingRoom != nil ? drag : .zero)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                projection.drawGrid(context, size: size)
                if let selectedRoom, let polygon = roomPolygons[selectedRoom], let first = polygon.first {
                    func vertex(_ pointOnPlan: SurveyPoint) -> CGPoint {
                        let screen = point(pointOnPlan.x, pointOnPlan.z)
                        return CGPoint(x: screen.x + roomOffset.width, y: screen.y + roomOffset.height)
                    }
                    var fill = Path()
                    fill.move(to: vertex(first))
                    for pointOnPlan in polygon.dropFirst() { fill.addLine(to: vertex(pointOnPlan)) }
                    fill.closeSubpath()
                    context.fill(fill, with: .color(rekitBlue.opacity(0.14)))
                }
                if let roomRotation, abs(roomRotation) > 0.001, let draggingWalls, let center = rotationCenter {
                    let preview = Path { path in
                        func rotated(_ x: Double, _ z: Double) -> CGPoint {
                            let dx = x - center.x, dz = z - center.z
                            return point(center.x + dx * cos(roomRotation) - dz * sin(roomRotation),
                                         center.z + dx * sin(roomRotation) + dz * cos(roomRotation))
                        }
                        for index in draggingWalls {
                            let wall = walls[index]
                            path.move(to: rotated(wall.x1, wall.z1))
                            path.addLine(to: rotated(wall.x2, wall.z2))
                        }
                    }
                    context.stroke(preview, with: .color(rekitBlue), lineWidth: 3)
                }
                if roomOffset != .zero, let draggingWalls {
                    var moving = Path()
                    for index in draggingWalls where walls.indices.contains(index) {
                        let wall = walls[index]
                        let a = point(wall.x1, wall.z1), b = point(wall.x2, wall.z2)
                        moving.move(to: CGPoint(x: a.x + roomOffset.width, y: a.y + roomOffset.height))
                        moving.addLine(to: CGPoint(x: b.x + roomOffset.width, y: b.y + roomOffset.height))
                    }
                    context.stroke(moving, with: .color(rekitBlue), lineWidth: 4)
                }
                for original in furniture {
                    let item: SurveyFurniture
                    if case .furniture(let moving)? = dragTarget,
                       original.id == moving.id || (selectedObjects.contains(moving.id) && selectedObjects.contains(original.id)) {
                        let a = projection.world(.zero)
                        let b = projection.world(CGPoint(x: drag.width, y: drag.height))
                        item = original.transformed(originX: a.x - b.x, originZ: a.z - b.z)
                    } else { item = original }
                    var path = Path()
                    if let first = item.footprint.first { path.move(to: point(first.x1, first.z1)) }
                    for border in item.footprint { path.addLine(to: point(border.x2, border.z2)) }
                    path.closeSubpath()
                    let selected = selectedObjects.contains(item.id)
                    if selected { context.fill(path, with: .color(rekitBlue.opacity(0.20))) }
                    context.stroke(path, with: .color(selected ? rekitBlue : Color(white: 0.40)),
                                   style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected ? [] : [4, 2]))
                    var details = Path()
                    for edge in item.planDetails {
                        details.move(to: point(edge.x1, edge.z1))
                        details.addLine(to: point(edge.x2, edge.z2))
                    }
                    context.stroke(details, with: .color(selected ? rekitBlue : Color(white: 0.5)), lineWidth: 0.65)
                }
                var wallOutline = Path()
                for (index, edge) in walls.enumerated() {
                    for wall in wallPresentation?.pieces(for: index) ?? edge.cut(at: openings) {
                        var path = Path()
                        let corners = wallFaces[index].corners(of: wall)
                        path.move(to: point(corners[0].x, corners[0].z))
                        for corner in corners.dropFirst() { path.addLine(to: point(corner.x, corner.z)) }
                        path.closeSubpath()
                        context.fill(path, with: .color(Color(white: 0.81)))
                        for border in wallPresentation?.outline(of: wall, on: index) ?? wallFaces[index].outline(of: wall) {
                            wallOutline.move(to: point(border.x1, border.z1))
                            wallOutline.addLine(to: point(border.x2, border.z2))
                        }
                    }
                }
                context.stroke(wallOutline, with: .color(.black), lineWidth: 1)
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
                for (index, polygon) in roomPolygons where polygon.count >= 3 {
                    guard let title = roomLabels[index] else { continue }
                    let count = Double(polygon.count)
                    let center = point(polygon.reduce(0) { $0 + $1.x } / count,
                                       polygon.reduce(0) { $0 + $1.z } / count)
                    context.draw(Text(title).font(.caption.weight(.semibold)).foregroundColor(rekitBlue), at: center)
                }
                if showDimensions {
                    drawDiagonals(context, projection: projection)
                    if let entry = activeOpening { drawOpeningDimensions(entry, context, projection: projection) }
                }
                for (index, wall) in walls.enumerated() where showDimensions {
                    if index != reference && wallPresentation?.hasVisibleSpan(index) == false { continue }
                    if index != reference && walls.count > 12 && wall.length * projection.scale < 54 { continue }
                    let a = point(wall.x1, wall.z1), b = point(wall.x2, wall.z2)
                    guard let line = wallDimension(index, projection: projection) else { continue }
                    let color: Color = .black
                    SurveyDimension.draw(context, a: a, b: b, offset: line.offset,
                                         label: Self.measure(wall.length), color: color)
                }
            }
            .overlay {
                if interactiveViewport || targetPicked != nil || wallPicked != nil || openingPicked != nil {
                    SurveyCanvasGestures(
                        allowsSingleFingerPan: singleFingerViewportPan,
                        canPressRoom: { roomToPress(at: $0, size: proxy.size) != nil },
                        tap: { pick(at: $0, size: proxy.size) },
                        drag: { start, translation, state, fingers in
                            move(start: start, translation: translation, state: state, fingers: fingers, size: proxy.size)
                        },
                        roomDrag: { start, translation, state in
                            move(start: start, translation: translation, state: state, fingers: 1,
                                 size: proxy.size, roomPress: true)
                        },
                        zoom: { value, location in
                            guard interactiveViewport, value.isFinite, value > 0 else { return }
                            let next = min(9, max(0.65, scale * value))
                            let ratio = next / scale
                            pan.width += (location.x - proxy.size.width / 2 - pan.width - (panning ? drag.width : 0)) * (1 - ratio)
                            pan.height += (location.y - proxy.size.height / 2 - pan.height - (panning ? drag.height : 0)) * (1 - ratio)
                            scale = next
                        })
                }
            }
            .overlay {
                if let projection = fit(proxy.size) {
                    ForEach(wallQuotes) { quote in
                        let start = projection.point(quote.pivot.x, quote.pivot.z)
                        let end = projection.point(quote.label.x, quote.label.z)
                        if quote.kind == .angle {
                            let radius = hypot(end.x - start.x, end.y - start.y) * 0.66
                            let middle = atan2(end.y - start.y, end.x - start.x)
                            let sweep = quote.value * .pi / 180
                            Path { path in
                                for step in 0...24 {
                                    let angle = middle + (Double(step) / 24 - 0.5) * sweep
                                    let p = CGPoint(x: start.x + radius * cos(angle), y: start.y + radius * sin(angle))
                                    if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
                                }
                            }.stroke(rekitBlue, lineWidth: 1).allowsHitTesting(false)
                        } else {
                            Path { path in
                                path.move(to: start)
                                path.addLine(to: end)
                                if let anchor = quote.wallAnchor {
                                    path.move(to: projection.point(anchor.x, anchor.z))
                                    path.addLine(to: start)
                                }
                                if let anchor = quote.referenceAnchor {
                                    path.move(to: projection.point(anchor.x, anchor.z))
                                    path.addLine(to: end)
                                }
                                let angle = atan2(end.y - start.y, end.x - start.x)
                                for point in [start, end] {
                                    let dx = 5 * sin(angle), dy = 5 * cos(angle)
                                    path.move(to: CGPoint(x: point.x - dx, y: point.y + dy))
                                    path.addLine(to: CGPoint(x: point.x + dx, y: point.y - dy))
                                }
                            }.stroke(rekitBlue, style: StrokeStyle(lineWidth: 1, dash: [4, 2]))
                                .allowsHitTesting(false)
                        }
                        Button { wallQuotePicked?(quote) } label: {
                            Text(quote.kind == .angle
                                 ? quote.value.formatted(.number.precision(.fractionLength(0...1))) + "°"
                                 : Self.measure(quote.value))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 5).padding(.vertical, 4)
                                .background(.white, in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(rekitBlue)
                        .accessibilityHint("Tocca per modificare la quota")
                        .position(quote.kind == .angle ? end : CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2))
                    }
                }
            }
            .overlay {
                if let projection = fit(proxy.size), let points = wallSnapPoints {
                    Canvas { context, _ in
                        for point in points {
                            let center = projection.point(point.x, point.z)
                            let selected = point == wallSketchStart
                            let radius: CGFloat = selected ? 6 : 3.5
                            let shape = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                               width: radius * 2, height: radius * 2))
                            context.fill(shape, with: .color(selected ? .orange : .white))
                            context.stroke(shape, with: .color(selected ? .orange : rekitBlue), lineWidth: 1.5)
                        }
                    }.allowsHitTesting(false)
                }
            }
            .overlay {
                if let projection = fit(proxy.size), let alignmentWalls {
                    Canvas { context, _ in
                        func stroke(_ index: Int, color: Color, width: CGFloat) {
                            guard walls.indices.contains(index) else { return }
                            let wall = walls[index]
                            let line = Path { path in
                                path.move(to: projection.point(wall.x1, wall.z1))
                                path.addLine(to: projection.point(wall.x2, wall.z2))
                            }
                            context.stroke(line, with: .color(color), lineWidth: width)
                        }
                        for index in alignmentWalls {
                            stroke(index, color: rekitBlue.opacity(0.65), width: 4)
                        }
                        if let alignmentSelection { stroke(alignmentSelection, color: .orange, width: 5) }
                    }.allowsHitTesting(false)
                }
            }
            .overlay {
                if let projection = fit(proxy.size), let center = rotationCenter,
                   alignmentWalls == nil, movingRoom == nil,
                   let selectedRoom, let polygon = roomPolygons[selectedRoom] {
                    roomHandles(room: selectedRoom, center: center, polygon: polygon, projection: projection, size: proxy.size)
                }
            }
            .onAppear { if preservesRoomViewport { roomViewportWalls = walls } }
            .onChange(of: preservesRoomViewport) { keep in roomViewportWalls = keep ? walls : nil }
            .onChange(of: viewportReset) { _ in
                scale = 1
                pan = .zero
                if preservesRoomViewport { roomViewportWalls = walls }
            }
        }.frame(minHeight: 250).accessibilityLabel("Planimetria quotata")
    }

    private func roomHandles(room: Int, center: SurveyPoint, polygon: [SurveyPoint],
                             projection: Projection, size: CGSize) -> some View {
        let pivot = projection.point(center.x, center.z)
        let top = polygon.map { projection.point($0.x, $0.z).y }.min() ?? pivot.y
        let half = SurveyEditGlyph.touchSize / 2
        let spacing = SurveyEditGlyph.touchSize + 8
        let groupX = min(size.width - half - spacing / 2 - 4, max(half + spacing / 2 + 4, pivot.x))
        let y = min(size.height - half - 46, max(half + 4, top - half - 9))
        let moveHandle = CGPoint(x: groupX - spacing / 2, y: y)
        let rotateHandle = CGPoint(x: groupX + spacing / 2, y: y)
        let arm = CGVector(dx: rotateHandle.x - pivot.x, dy: rotateHandle.y - pivot.y)
        func angle(_ translation: CGSize) -> Double {
            let change = atan2(arm.dy + translation.height, arm.dx + translation.width) - atan2(arm.dy, arm.dx)
            return Double(atan2(sin(change), cos(change)))
        }
        func move(_ translation: CGSize) {
            let a = projection.world(.zero)
            let b = projection.world(CGPoint(x: translation.width, y: translation.height))
            onElementDrag?(.room(room), .init(x: b.x - a.x, z: b.z - a.z))
        }
        return ZStack {
            roomHandle(.move)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($roomHandleDrag) { value, state, _ in state = value.translation }
                    .onEnded {
                        if hypot($0.translation.width, $0.translation.height) >= 4 { move($0.translation) }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sposta locale")
                .accessibilityHint("Trascina per spostare il locale selezionato.")
                .accessibilityAction(named: Text("Sposta a sinistra")) { move(CGSize(width: -12, height: 0)) }
                .accessibilityAction(named: Text("Sposta a destra")) { move(CGSize(width: 12, height: 0)) }
                .accessibilityAction(named: Text("Sposta in alto")) { move(CGSize(width: 0, height: -12)) }
                .accessibilityAction(named: Text("Sposta in basso")) { move(CGSize(width: 0, height: 12)) }
                .position(moveHandle)
            roomHandle(.rotate)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($roomRotation) { value, state, _ in state = angle(value.translation) }
                    .onEnded {
                        if hypot($0.translation.width, $0.translation.height) >= 4 { roomRotated?(angle($0.translation)) }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Ruota locale")
                .accessibilityHint("Trascina per ruotare il locale selezionato.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: roomRotated?(.pi / 36)
                    case .decrement: roomRotated?(-.pi / 36)
                    @unknown default: break
                    }
                }
                .position(rotateHandle)
            SurveyEditTouchLabel(title: roomHandleTitle, pressed: roomHandleDrag != nil || roomRotation != nil)
                .position(x: groupX, y: y + half + 20)
                .allowsHitTesting(false)
        }
        .onChange(of: roomHandleDrag != nil) { if $0 { roomHandleTitle = "Sposta locale" } }
        .onChange(of: roomRotation != nil) { if $0 { roomHandleTitle = "Ruota locale" } }
    }

    private func roomHandle(_ glyph: SurveyEditGlyph) -> some View {
        glyph.icon(size: 26)
            .foregroundStyle(.white)
            .frame(width: SurveyEditGlyph.touchSize, height: SurveyEditGlyph.touchSize)
            .background(rekitBlue, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
    }

    private func roomToPress(at location: CGPoint, size: CGSize) -> Target? {
        guard roomPressEnabled, let projection = fit(size),
              let room = roomHit(at: projection.world(location)), dragAllowed?(.room(room)) == true else { return nil }
        return .room(room)
    }

    private func move(start: CGPoint, translation: CGPoint, state: UIGestureRecognizer.State, fingers: Int,
                      size: CGSize, roomPress: Bool = false) {
        if state == .began {
            guard dragSession == nil, let projection = fit(size) else { return }
            let pressedRoom = roomPress ? roomToPress(at: start, size: size) : nil
            if roomPress, pressedRoom == nil { return }
            dragSession = (start, fingers, roomPress)
            dimensionDrag = !roomPress && fingers == 1 && dimensionMoved != nil
                ? dimensionHandle(at: start, projection: projection) : nil
            if dimensionDrag != nil { return }
            let hit = roomPress ? pressedRoom : (fingers == 1 && !roomPressEnabled && alignmentWalls == nil
                ? target(at: start, projection: projection, forDrag: true) : nil)
            dragTarget = hit.flatMap { dragAllowed?($0) == true ? $0 : nil }
            if case .room(let index)? = dragTarget { movingRoom = index; targetPicked?(.room(index)) }
            panning = dragTarget == nil && interactiveViewport
        }
        guard let session = dragSession, session.roomPress == roomPress, session.fingers == fingers else { return }
        drag = CGSize(width: translation.x, height: translation.y)
        guard state == .ended || state == .cancelled || state == .failed else { return }
        let origin = session.start
        let target = dragTarget, shouldPan = panning, dimension = dimensionDrag
        drag = .zero; dragTarget = nil; movingRoom = nil; dragSession = nil; panning = false; dimensionDrag = nil
        guard state == .ended else { return }
        if let dimension, let projection = fit(size) {
            let delta = (translation.x * dimension.direction.dx + translation.y * dimension.direction.dy) / projection.scale
            let offset = max(-100, min(100, (dimensionOffsets[dimension.key] ?? 0) + delta))
            if abs(delta) > 0.001 { dimensionMoved?(dimension.key, offset) }
        } else if shouldPan {
            pan.width += translation.x; pan.height += translation.y
        } else if let target, let projection = fit(size) {
            if roomPress, hypot(translation.x, translation.y) < 3 { return }
            let a = projection.world(origin)
            let b = projection.world(CGPoint(x: origin.x + translation.x, y: origin.y + translation.y))
            onElementDrag?(target, .init(x: b.x - a.x, z: b.z - a.z))
        }
    }

    private func pick(at location: CGPoint, size: CGSize) {
        guard let projection = fit(size) else { return }
        if let alignmentWalls {
            let target = alignmentWalls.filter { walls.indices.contains($0) }.map { index in
                let wall = walls[index]
                return (index, Self.gap(location, projection.point(wall.x1, wall.z1), projection.point(wall.x2, wall.z2)))
            }.min { $0.1 < $1.1 }
            if let target, target.1 <= 18 { alignmentWallPicked?(target.0) }
            return
        }
        if let wallJoinPicked {
            let target = walls.indices.map { index -> (Int, CGFloat) in
                let wall = walls[index]
                let a = projection.point(wall.x1, wall.z1), b = projection.point(wall.x2, wall.z2)
                return (index, Self.gap(location, a, b))
            }.min { $0.1 < $1.1 }
            if let target, target.1 <= 18 { wallJoinPicked(target.0, projection.world(location)) }
            return
        }
        if let candidates = wallSnapPoints {
            if wallSketchFreeEnd {
                wallSketchPicked?(projection.world(location))
                return
            }
            let nearest = candidates.map { point -> (SurveyPoint, CGFloat) in
                let screen = projection.point(point.x, point.z)
                return (point, hypot(screen.x - location.x, screen.y - location.y))
            }.min { $0.1 < $1.1 }
            if let nearest, nearest.1 <= 18 { wallSketchPicked?(nearest.0) }
            return
        }
        if let entry = activeOpening, showDimensions {
            for (index, line) in openingDimensions(entry, projection: projection).enumerated() {
                let center = CGPoint(x: (line.a.x + line.b.x) / 2 + line.offset.dx,
                                     y: (line.a.y + line.b.y) / 2 + line.offset.dy)
                if hypot(center.x - location.x, center.y - location.y) < 17 {
                    if index == 1 { openingWidthPicked?(entry) }
                    else { offsetPicked?(index == 2) }
                    return
                }
            }
        }
        guard let target = target(at: location, projection: projection) else { return }
        if let targetPicked { targetPicked(target) }
        else {
            switch target {
            case .wall(let index), .dimension(let index): wallPicked?(index)
            case .opening(let entry): openingPicked?(entry)
            default: break
            }
        }
    }

    private func target(at location: CGPoint, projection: Projection, forDrag: Bool = false) -> Target? {
        let world = projection.world(location)
        func gap(_ wall: SurveyWall) -> CGFloat {
            Self.gap(location, projection.point(wall.x1, wall.z1), projection.point(wall.x2, wall.z2))
        }
        var candidates: [(Target, CGFloat)] = []
        for (index, edge) in walls.enumerated() {
            let a = projection.point(edge.x1, edge.z1), b = projection.point(edge.x2, edge.z2)
            let wallGap = gap(edge)
            let face = facesForHit(index)
            if wallGap < 13 || face.map({ SurveyOutline.contains(world, in: $0.corners(of: edge)) }) == true {
                candidates.append((.wall(index), wallGap))
            }
            if showDimensions, index == reference || wallPresentation?.hasVisibleSpan(index) != false,
               index == reference || walls.count <= 12 || edge.length * projection.scale >= 54,
               let label = wallDimension(index, projection: projection)?.label {
                let distance = hypot(label.x - location.x, label.y - location.y)
                if distance < 19 { candidates.append((.dimension(index), distance)) }
            }
        }
        for (index, line) in diagonalLines.enumerated() where showDimensions {
            if let label = diagonalLabel(line, index: index, projection: projection) {
                let distance = hypot(label.x - location.x, label.y - location.y)
                if distance < 15 { candidates.append((.diagonal(line), distance)) }
            }
        }
        for displayed in wallPresentation?.entries ?? selectableOpenings {
            guard let entry = selectableOpenings.first(where: { $0.id == displayed.id }),
                  let cut = displayed.symbol(in: walls)?.cut, gap(cut) < 15 else { continue }
            candidates.append((.opening(entry), gap(cut)))
        }
        for item in furniture {
            let footprint = item.footprint
            if SurveyOutline.contains(world, in: footprint.map({ .init(x: $0.x1, z: $0.z1) })) {
                candidates.append((.furniture(item), 0))
            }
        }
        if let id = roomHit(at: world) {
            candidates.append((.room(id), 0))
        }
        let fallback: [Target.Kind] = [.dimension, .opening, .furniture, .wall, .room]
        for kind in [prioritize] + fallback {
            if let match = candidates.filter({ $0.0.kind == kind && (!forDrag || dragAllowed?($0.0) == true) }).min(by: { $0.1 < $1.1 }) { return match.0 }
        }
        return nil
    }

    private func roomHit(at point: SurveyPoint) -> Int? {
        if let selectedRoom, let polygon = roomPolygons[selectedRoom], SurveyOutline.contains(point, in: polygon) {
            return selectedRoom
        }
        return roomPolygons.keys.sorted().first { index in
            roomPolygons[index].map { SurveyOutline.contains(point, in: $0) } ?? false
        }
    }

    private func facesForHit(_ index: Int) -> SurveyWallFace? {
        wallFaces.indices.contains(index) ? wallFaces[index] : nil
    }

    private static func gap(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, squared = dx * dx + dy * dy
        guard squared > 0 else { return .infinity }
        let x = point.x - a.x, y = point.y - a.y
        let t = max(0, min(1, (x * dx + y * dy) / squared))
        return hypot(x - t * dx, y - t * dy)
    }

    private func drawDiagonals(_ context: GraphicsContext, projection: Projection) {
        for (index, line) in diagonalLines.enumerated() {
            let a = projection.point(line.x1, line.z1), b = projection.point(line.x2, line.z2)
            guard hypot(b.x - a.x, b.y - a.y) > 44 else { continue }
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            context.stroke(path, with: .color(.black.opacity(0.58)), style: StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
            if let label = diagonalLabel(line, index: index, projection: projection) {
                SurveyDimension.label(context, text: Self.measure(line.length), at: label, color: .black)
            }
        }
    }

    private func diagonalLabel(_ line: SurveyWall, index: Int, projection: Projection) -> CGPoint? {
        let t = index.isMultiple(of: 2) ? 0.39 : 0.64
        guard line.length * projection.scale > 44 else { return nil }
        return projection.point(line.x1 + (line.x2 - line.x1) * t, line.z1 + (line.z2 - line.z1) * t)
    }

    private func wallDimension(_ index: Int, projection: Projection) -> (offset: CGVector, label: CGPoint)? {
        let wall = walls[index]
        let a = projection.point(wall.x1, wall.z1), b = projection.point(wall.x2, wall.z2)
        guard let base = Self.dimensionLine(a, b, outside: projection.center) else { return nil }
        let offset = positionOffset(base.offset, key: "wall:\(index)", projection: projection)
        return (offset, CGPoint(x: (a.x + b.x) / 2 + offset.dx, y: (a.y + b.y) / 2 + offset.dy))
    }

    private func openingDimensionKey(_ entry: SurveyOpening, index: Int) -> String {
        "opening:\(entry.id.uuidString):\(index)"
    }

    private func positionOffset(_ base: CGVector, key: String, projection: Projection) -> CGVector {
        let length = hypot(base.dx, base.dy)
        guard length > 0 else { return base }
        let dx = base.dx / length, dy = base.dy / length
        let active = dimensionDrag?.key == key ? drag.width * dx + drag.height * dy : 0
        let value = length + (dimensionOffsets[key] ?? 0) * projection.scale + active
        let gap = abs(value) < 9 ? (value < 0 ? -9.0 : 9.0) : value
        return CGVector(dx: dx * gap, dy: dy * gap)
    }

    private func dimensionHandle(at location: CGPoint, projection: Projection) -> (key: String, direction: CGVector)? {
        guard showDimensions else { return nil }
        var candidates: [(key: String, direction: CGVector, distance: CGFloat)] = []
        func add(_ key: String, normal: CGVector, label: CGPoint) {
            let distance = hypot(label.x - location.x, label.y - location.y)
            let length = hypot(normal.dx, normal.dy)
            if distance < 19, length > 0 {
                candidates.append((key, CGVector(dx: normal.dx / length, dy: normal.dy / length), distance))
            }
        }
        for (index, wall) in walls.enumerated() {
            guard index == reference || walls.count <= 12 || wall.length * projection.scale >= 54,
                  let display = wallDimension(index, projection: projection),
                  let base = Self.dimensionLine(projection.point(wall.x1, wall.z1), projection.point(wall.x2, wall.z2),
                                                outside: projection.center) else { continue }
            add("wall:\(index)", normal: base.offset, label: display.label)
        }
        if let entry = activeOpening, walls.indices.contains(entry.wallIndex) {
            let wall = walls[entry.wallIndex]
            if let base = Self.dimensionLine(projection.point(wall.x1, wall.z1), projection.point(wall.x2, wall.z2),
                                             outside: projection.center) {
                for (index, line) in openingDimensions(entry, projection: projection).enumerated() {
                    let label = CGPoint(x: (line.a.x + line.b.x) / 2 + line.offset.dx, y: (line.a.y + line.b.y) / 2 + line.offset.dy)
                    add(openingDimensionKey(entry, index: index), normal: base.offset, label: label)
                }
            }
        }
        return candidates.min { $0.distance < $1.distance }.map { ($0.key, $0.direction) }
    }

    private func openingDimensions(_ entry: SurveyOpening, projection: Projection)
        -> [(a: CGPoint, b: CGPoint, offset: CGVector, meters: Double)] {
        guard let cut = entry.symbol(in: walls)?.cut else { return [] }
        let wall = walls[entry.wallIndex]
        let a = projection.point(wall.x1, wall.z1), b = projection.point(wall.x2, wall.z2)
        let x = projection.point(cut.x1, cut.z1), y = projection.point(cut.x2, cut.z2)
        guard let outer = Self.dimensionLine(a, b, outside: projection.center) else { return [] }
        let base = CGVector(dx: outer.offset.dx * 2, dy: outer.offset.dy * 2)
        let segments = [(a, x, entry.offset), (x, y, entry.width),
                        (y, b, max(0, wall.length - entry.offset - entry.width))]
        return segments.enumerated().map { index, segment in
            (segment.0, segment.1, positionOffset(base, key: openingDimensionKey(entry, index: index),
                                                 projection: projection), segment.2)
        }
    }

    private func drawOpeningDimensions(_ entry: SurveyOpening, _ context: GraphicsContext, projection: Projection) {
        let lines = openingDimensions(entry, projection: projection)
        for (index, segment) in lines.enumerated() {
            if segment.meters > 0.005 {
                SurveyDimension.draw(context, a: segment.a, b: segment.b, offset: segment.offset,
                                     label: Self.measure(segment.meters), color: index == 1 ? .black : rekitBlue)
            } else if index != 1 {
                let reference = Path { path in
                    path.move(to: segment.a)
                    path.addLine(to: CGPoint(x: segment.a.x + segment.offset.dx, y: segment.a.y + segment.offset.dy))
                }
                context.stroke(reference, with: .color(rekitBlue), lineWidth: 0.8)
                SurveyDimension.label(context, text: Self.measure(0),
                                      at: CGPoint(x: segment.a.x + segment.offset.dx,
                                                  y: segment.a.y + segment.offset.dy), color: rekitBlue)
            }
        }
        guard lines.count == 3 else { return }
        var highlight = Path()
        highlight.move(to: lines[1].a)
        highlight.addLine(to: lines[1].b)
        context.stroke(highlight, with: .color(rekitBlue), lineWidth: 6)
    }

    static func measure(_ length: Double) -> String {
        length.formatted(.number.precision(.fractionLength(2))) + " m"
    }

    private static func dimensionLine(_ a: CGPoint, _ b: CGPoint, outside center: CGPoint)
        -> (offset: CGVector, label: CGPoint)? {
        let span = hypot(b.x - a.x, b.y - a.y)
        guard span > 12 else { return nil }
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let nx = -(b.y - a.y) / span, ny = (b.x - a.x) / span
        let sign: CGFloat = nx * (mid.x - center.x) + ny * (mid.y - center.y) >= 0 ? 1 : -1
        let offset = CGVector(dx: 24 * nx * sign, dy: 24 * ny * sign)
        return (offset, CGPoint(x: mid.x + offset.dx, y: mid.y + offset.dy))
    }

    private struct Projection {
        let rotatedX: Double
        let rotatedZ: Double
        let center: CGPoint
        let scale: Double
        let c: Double
        let s: Double

        static func angle(_ walls: [SurveyWall], size: CGSize) -> Double {
            let longest = walls.map(\.length).max() ?? 0
            guard longest > 0, let edge = walls.filter({ $0.length > longest * 0.25 }).max(by: {
                ($0.z1 + $0.z2) < ($1.z1 + $1.z2)
            }) else { return 0 }
            var rotation = -atan2(edge.z2 - edge.z1, edge.x2 - edge.x1)
            if size.width > size.height { rotation += .pi / 2 }
            let z = (edge.z1 + edge.z2) / 2, x = (edge.x1 + edge.x2) / 2
            let cx = walls.reduce(0.0) { $0 + ($1.x1 + $1.x2) / 2 } / Double(walls.count)
            let cz = walls.reduce(0.0) { $0 + ($1.z1 + $1.z2) / 2 } / Double(walls.count)
            let lateral = (x - cx) * cos(rotation) - (z - cz) * sin(rotation)
            let vertical = (x - cx) * sin(rotation) + (z - cz) * cos(rotation)
            if (size.width > size.height ? lateral : vertical) < 0 { rotation += .pi }
            return rotation
        }

        init?(walls: [SurveyWall], size: CGSize, angle: Double, zoom: Double, pan: CGSize) {
            let c = cos(angle), s = sin(angle)
            let points = walls.flatMap { [($0.x1, $0.z1), ($0.x2, $0.z2)] }
            let xs = points.map { $0.0 * c - $0.1 * s }, zs = points.map { $0.0 * s + $0.1 * c }
            guard let loX = xs.min(), let hiX = xs.max(), let loZ = zs.min(), let hiZ = zs.max() else { return nil }
            let unit = min((Double(size.width) - 90) / max(hiX - loX, 0.1),
                           (Double(size.height) - 90) / max(hiZ - loZ, 0.1)) * zoom
            guard unit.isFinite, unit > 0 else { return nil }
            rotatedX = (loX + hiX) / 2
            rotatedZ = (loZ + hiZ) / 2
            center = CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height)
            scale = unit
            self.c = c
            self.s = s
        }

        func drawGrid(_ context: GraphicsContext, size: CGSize) {
            let step = scale >= 500 ? 0.01 : scale >= 110 ? 0.10 : scale >= 35 ? 0.25 : 0.50
            let spacing = scale * step
            let subdivisions = Int((1 / step).rounded())
            var minor = Path(), major = Path()
            func vertical(_ x: Double, in path: inout Path) {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            func horizontal(_ y: Double, in path: inout Path) {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            let originX = center.x - rotatedX * scale, originY = center.y - rotatedZ * scale
            let firstX = Int(floor(-originX / spacing)), lastX = Int(ceil((size.width - originX) / spacing))
            let firstY = Int(floor(-originY / spacing)), lastY = Int(ceil((size.height - originY) / spacing))
            for i in firstX...lastX {
                let x = originX + Double(i) * spacing
                if i.isMultiple(of: subdivisions) { vertical(x, in: &major) } else { vertical(x, in: &minor) }
            }
            for i in firstY...lastY {
                let y = originY + Double(i) * spacing
                if i.isMultiple(of: subdivisions) { horizontal(y, in: &major) } else { horizontal(y, in: &minor) }
            }
            context.stroke(minor, with: .color(Color(white: 0.93)), lineWidth: 0.45)
            context.stroke(major, with: .color(Color(white: 0.86)), lineWidth: 0.65)
        }

        func world(_ point: CGPoint) -> SurveyPoint {
            let x = rotatedX + (Double(point.x) - center.x) / scale
            let z = rotatedZ + (Double(point.y) - center.y) / scale
            return .init(x: x * c + z * s, z: -x * s + z * c)
        }

        func point(_ x: Double, _ z: Double) -> CGPoint {
            CGPoint(x: center.x + (x * c - z * s - rotatedX) * scale,
                    y: center.y + (x * s + z * c - rotatedZ) * scale)
        }
    }
}

private struct SurveyCanvasGestures: UIViewRepresentable {
    let allowsSingleFingerPan: Bool
    var canPressRoom: (CGPoint) -> Bool
    var tap: (CGPoint) -> Void
    var drag: (CGPoint, CGPoint, UIGestureRecognizer.State, Int) -> Void
    var roomDrag: (CGPoint, CGPoint, UIGestureRecognizer.State) -> Void
    var zoom: (CGFloat, CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let surface = UIView()
        surface.backgroundColor = .clear
        let coordinator = context.coordinator
        let single = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan(_:)))
        single.maximumNumberOfTouches = 1
        let double = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.pan(_:)))
        double.minimumNumberOfTouches = 2
        double.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinch(_:)))
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 8
        single.require(toFail: hold)
        tap.require(toFail: hold)
        let gestures: [UIGestureRecognizer] = allowsSingleFingerPan
            ? [single, double, pinch, tap, hold] : [double, pinch, tap, hold]
        for gesture in gestures {
            gesture.delegate = coordinator
            surface.addGestureRecognizer(gesture)
        }
        return surface
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.callbacks = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var callbacks: SurveyCanvasGestures
        private var heldRoomOrigin: CGPoint?
        private var heldRoomTranslation = CGPoint.zero

        init(_ callbacks: SurveyCanvasGestures) { self.callbacks = callbacks }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer is UILongPressGestureRecognizer {
                return callbacks.canPressRoom(touch.location(in: gestureRecognizer.view))
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            let gestures = [gestureRecognizer, other]
            return gestures.contains { $0 is UIPinchGestureRecognizer } &&
                gestures.contains { ($0 as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2 }
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            callbacks.tap(gesture.location(in: gesture.view))
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed else { return }
            callbacks.zoom(gesture.scale, gesture.location(in: gesture.view))
            gesture.scale = 1
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            let delta = gesture.translation(in: gesture.view), location = gesture.location(in: gesture.view)
            let start = CGPoint(x: location.x - delta.x, y: location.y - delta.y)
            callbacks.drag(start, delta, gesture.state, gesture.minimumNumberOfTouches)
        }

        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            let location = gesture.location(in: gesture.view)
            switch gesture.state {
            case .began:
                guard callbacks.canPressRoom(location) else { return }
                heldRoomOrigin = location
                heldRoomTranslation = .zero
                UISelectionFeedbackGenerator().selectionChanged()
                callbacks.roomDrag(location, .zero, .began)
            case .changed, .ended, .cancelled, .failed:
                guard let start = heldRoomOrigin else { return }
                if gesture.numberOfTouches > 0 {
                    heldRoomTranslation = CGPoint(x: location.x - start.x, y: location.y - start.y)
                }
                if gesture.state != .changed { heldRoomOrigin = nil }
                callbacks.roomDrag(start, heldRoomTranslation, gesture.state)
            default: break
            }
        }
    }
}

enum SurveyDimension {
    static func draw(_ context: GraphicsContext, a: CGPoint, b: CGPoint, offset: CGVector,
                     label: String, color: Color = .primary) {
        let start = CGPoint(x: a.x + offset.dx, y: a.y + offset.dy)
        let end = CGPoint(x: b.x + offset.dx, y: b.y + offset.dy)
        let length = max(hypot(offset.dx, offset.dy), 1)
        let ux = offset.dx / length, uy = offset.dy / length
        let direction = hypot(b.x - a.x, b.y - a.y)
        guard direction > 1 else { return }
        let tx = (b.x - a.x) / direction, ty = (b.y - a.y) / direction
        var path = Path()
        for (origin, mark) in [(a, start), (b, end)] {
            path.move(to: CGPoint(x: origin.x + ux * 4, y: origin.y + uy * 4))
            path.addLine(to: CGPoint(x: mark.x + ux * 5, y: mark.y + uy * 5))
            path.move(to: CGPoint(x: mark.x - (tx + ux) * 3, y: mark.y - (ty + uy) * 3))
            path.addLine(to: CGPoint(x: mark.x + (tx + ux) * 3, y: mark.y + (ty + uy) * 3))
        }
        path.move(to: start)
        path.addLine(to: end)
        context.stroke(path, with: .color(color), lineWidth: 0.8)
        let center = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        Self.label(context, text: label, at: center, color: color)
    }

    static func label(_ context: GraphicsContext, text label: String, at center: CGPoint, color: Color) {
        let text = context.resolve(Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(color))
        let bounds = text.measure(in: CGSize(width: 160, height: 36))
        context.fill(Path(roundedRect: CGRect(x: center.x - bounds.width / 2 - 3, y: center.y - bounds.height / 2 - 1,
                     width: bounds.width + 6, height: bounds.height + 2), cornerRadius: 2),
                     with: .color(.white))
        context.draw(text, at: center)
    }
}

private struct SurveyWideVideoShare: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SurveyWideVideo: UIViewControllerRepresentable {
    let finished: (Result<URL, Error>) -> Void
    let close: () -> Void

    func makeUIViewController(context: Context) -> SurveyWideVideoController {
        SurveyWideVideoController(finished: finished, close: close)
    }

    func updateUIViewController(_ controller: SurveyWideVideoController, context: Context) {}
}

private final class SurveyWideVideoController: UIViewController, AVCaptureFileOutputRecordingDelegate {
    private let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let captureQueue = DispatchQueue(label: "it.rekit.ultrawide-video")
    private let preview = AVCaptureVideoPreviewLayer()
    private let recordButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let finished: (Result<URL, Error>) -> Void
    private let close: () -> Void

    init(finished: @escaping (Result<URL, Error>) -> Void, close: @escaping () -> Void) {
        self.finished = finished
        self.close = close
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.session = session
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)

        recordButton.setTitle("Registra 0,5×", for: .normal)
        recordButton.isEnabled = false
        recordButton.addAction(UIAction { [weak self] _ in self?.toggleRecording() }, for: .touchUpInside)
        closeButton.setTitle("Chiudi", for: .normal)
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [closeButton, recordButton])
        buttons.distribution = .fillEqually
        buttons.backgroundColor = .black.withAlphaComponent(0.8)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        for button in [closeButton, recordButton] { button.tintColor = .white }
        view.addSubview(buttons)
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            buttons.heightAnchor.constraint(equalToConstant: 56)
        ])
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            if allowed { self.captureQueue.async { self.configure() } }
            else {
                DispatchQueue.main.async { self.finished(.failure(SurveyError(message: "Abilita l’accesso alla fotocamera."))) }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        if let connection = preview.connection { applyVideoOrientation(to: connection) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        captureQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() {
        do {
            guard let device = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) else {
                throw SurveyError(message: "Questo iPhone non dispone della fotocamera 0,5×.")
            }
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input), session.canAddOutput(movie) else {
                throw SurveyError(message: "Impossibile avviare la ripresa grandangolare.")
            }
            session.beginConfiguration()
            session.addInput(input)
            session.addOutput(movie)
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async { self.recordButton.isEnabled = self.viewIfLoaded?.window != nil }
        } catch {
            DispatchQueue.main.async { self.finished(.failure(error)) }
        }
    }

    private func applyVideoOrientation(to connection: AVCaptureConnection) {
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        if #available(iOS 17.0, *) {
            let angle: CGFloat
            switch orientation {
            case .portraitUpsideDown: angle = 270
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        } else if connection.isVideoOrientationSupported {
            switch orientation {
            case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
            case .landscapeLeft: connection.videoOrientation = .landscapeLeft
            case .landscapeRight: connection.videoOrientation = .landscapeRight
            default: connection.videoOrientation = .portrait
            }
        }
    }

    private func toggleRecording() {
        if movie.isRecording {
            recordButton.isEnabled = false
            movie.stopRecording()
            return
        }
        if let connection = movie.connection(with: .video) { applyVideoOrientation(to: connection) }
        closeButton.isEnabled = false
        recordButton.setTitle("Termina", for: .normal)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReKit-Grandangolo-" + UUID().uuidString + ".mov")
        movie.startRecording(to: url, recordingDelegate: self)
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                try? FileManager.default.removeItem(at: url)
                self.finished(.failure(error))
            } else { self.finished(.success(url)) }
        }
    }
}

private struct SurveyScannedRooms: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var confirmDeletion = false
    let entries: [(id: UUID, name: String)]
    let remove: (Set<UUID>) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries.indices, id: \.self) { index in
                    let entry = entries[index]
                    Button {
                        if selected.contains(entry.id) { selected.remove(entry.id) }
                        else { selected.insert(entry.id) }
                    } label: {
                        Label(entry.name, systemImage: selected.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                    }
                    .accessibilityAddTraits(selected.contains(entry.id) ? .isSelected : [])
                }
            }
            .navigationTitle("Locali scansionati")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Elimina", role: .destructive) { confirmDeletion = true }.disabled(selected.isEmpty)
                }
            }
            .confirmationDialog("Eliminare i locali selezionati?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Elimina \(selected.count) locali", role: .destructive) {
                    remove(selected)
                    dismiss()
                }
            }
        }
    }
}

private struct NativeRoomScanner: UIViewControllerRepresentable {
    let firstRoomName: String
    let recordVideos: Bool
    let useUltraWide: Bool
    let useGuided: Bool
    let finished: (Result<SurveyDraft, Error>) -> Void
    let cancelled: () -> Void
    func makeUIViewController(context: Context) -> SurveyCameraController {
        SurveyCameraController(firstRoomName: firstRoomName, recordVideos: recordVideos, useUltraWide: useUltraWide, useGuided: useGuided,
                               finished: finished, cancelled: cancelled)
    }
    func updateUIViewController(_ controller: SurveyCameraController, context: Context) {}
    static func dismantleUIViewController(_ controller: SurveyCameraController, coordinator: ()) { controller.stop() }
}

struct SurveyWallRescan: View {
    private enum Step {
        case surface, firstCorner, secondCorner, height, review

        var instruction: String {
            switch self {
            case .surface: return "Inquadra la parete e muovi lentamente l’iPhone. Poi punta il mirino al centro della parete."
            case .firstCorner: return "Punta il mirino al primo spigolo, alla base della parete."
            case .secondCorner: return "Punta il mirino all’altro spigolo, alla base della stessa parete."
            case .height: return "Per rilevare l’altezza, punta il mirino al soffitto sopra il primo spigolo."
            case .review: return "Controlla le misure prima di aggiornare la parete."
            }
        }

        var action: String {
            switch self {
            case .surface: return "Seleziona superficie"
            case .firstCorner: return "Segna primo spigolo"
            case .secondCorner: return "Segna secondo spigolo"
            case .height: return "Segna altezza"
            case .review: return "Applica alla parete"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera: ARSCNView?
    @State private var unavailable: String?
    @State private var step = Step.surface
    @State private var planeID: UUID?
    @State private var firstCorner = SIMD3<Float>.zero
    @State private var length = 0.0
    @State private var height: Double?
    @State private var message = ""

    let wallNumber: Int
    let previousLength: Double
    let previousHeight: Double?
    let apply: (Double, Double?) throws -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                if step == .review {
                    Form {
                        Section("Misure attuali") {
                            LabeledContent("Lunghezza", value: meters(previousLength))
                            if let previousHeight { LabeledContent("Altezza", value: meters(previousHeight)) }
                        }
                        Section("Misure rilevate") {
                            LabeledContent("Lunghezza", value: meters(length))
                            if let height { LabeledContent("Altezza", value: meters(height)) }
                        }
                        Section {
                            Text(step.instruction)
                            if !message.isEmpty { Text(message).foregroundStyle(.red) }
                            Button(step.action, action: confirm)
                            Button("Ripeti scansione", action: reset)
                        }
                    }.accessibilityIdentifier("wallRescanReview")
                } else if let camera {
                    SurveyWallCamera(camera: camera)
                        .overlay {
                            Image(systemName: "plus").font(.system(size: 32, weight: .medium))
                                .foregroundStyle(.white).shadow(color: .black, radius: 3)
                                .accessibilityHidden(true)
                        }
                        .ignoresSafeArea(edges: .bottom)
                    VStack {
                        Text(step.instruction).padding(12)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        Spacer()
                        VStack(spacing: 8) {
                            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.red) }
                            Button(step.action, action: mark).buttonStyle(.borderedProminent)
                            if step == .height {
                                Button("Usa solo la lunghezza", action: review)
                            }
                            if step != .surface { Button("Ricomincia", action: reset) }
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }.padding()
                } else if let unavailable {
                    Text(unavailable).padding().multilineTextAlignment(.center)
                        .accessibilityIdentifier("wallRescanUnavailable")
                } else {
                    ProgressView("Avvio fotocamera")
                }
            }
            .navigationTitle("Riscansiona parete \(wallNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }.accessibilityIdentifier("cancelWallRescan")
                }
            }
        }
        .task { await start() }
        .onDisappear { camera?.session.pause() }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                camera?.session.pause()
                if step != .review { reset() }
            } else if phase == .active, let camera, step != .review {
                run(camera)
            }
        }
    }

    private func meters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2...3))) + " m"
    }

    @MainActor private func start() async {
        guard ARWorldTrackingConfiguration.isSupported else {
            unavailable = "La scansione della parete richiede un iPhone o iPad compatibile con ARKit."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            unavailable = "Consenti a ReKit di usare la fotocamera nelle impostazioni del dispositivo."
            return
        }
        guard !Task.isCancelled else { return }
        let view = ARSCNView(frame: .zero)
        camera = view
        run(view)
    }

    private func run(_ camera: ARSCNView) {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = .vertical
        camera.session.run(configuration)
    }

    private func reset() {
        planeID = nil
        height = nil
        message = ""
        step = .surface
        if let camera, scenePhase == .active { run(camera) }
    }

    private func mark() {
        guard let camera, let frame = camera.session.currentFrame, case .normal = frame.camera.trackingState else {
            message = "Attendi il rilevamento e muovi lentamente l’iPhone."
            return
        }
        let center = CGPoint(x: camera.bounds.midX, y: camera.bounds.midY)
        let target: ARRaycastQuery.Target = planeID == nil ? .existingPlaneGeometry : .existingPlaneInfinite
        guard let query = camera.raycastQuery(from: center, allowing: target, alignment: .vertical),
              let hit = camera.session.raycast(query).first(where: { result in
                  guard let anchor = result.anchor as? ARPlaneAnchor else { return false }
                  return planeID == nil || anchor.identifier == planeID
              }), let anchor = hit.anchor else {
            message = planeID == nil ? "Superficie non rilevata. Inquadra una parte libera della parete e riprova."
                : "Punta sulla superficie selezionata. Se l’hai persa, ricomincia."
            return
        }
        message = ""
        let transform = hit.worldTransform.columns.3
        let point = SIMD3(transform.x, transform.y, transform.z)
        switch step {
        case .surface:
            planeID = anchor.identifier
            step = .firstCorner
        case .firstCorner:
            firstCorner = point
            step = .secondCorner
        case .secondCorner:
            let distance = hypot(Double(point.x - firstCorner.x), Double(point.z - firstCorner.z))
            guard (0.09...100).contains(distance) else {
                message = "Segna l’altro spigolo della parete."
                return
            }
            length = distance
            step = .height
        case .height:
            let distance = Double(point.y - firstCorner.y)
            guard (0.3...30).contains(distance) else {
                message = "Punta al punto in cui la parete incontra il soffitto."
                return
            }
            height = distance
            review()
        case .review: break
        }
    }

    private func review() {
        message = ""
        step = .review
        camera?.session.pause()
    }

    private func confirm() {
        do {
            try apply(length, height)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct SurveyWallCamera: UIViewRepresentable {
    let camera: ARSCNView
    func makeUIView(context: Context) -> ARSCNView { camera }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

private final class SurveyScanPreview: UIView {
    var room: CapturedRoom? { didSet { setNeedsDisplay() } }
    var isThreeDimensional = false { didSet { setNeedsDisplay() } }
    var cameraPosition: CGPoint? { didSet { setNeedsDisplay() } }
    var cameraDirection: CGVector = .zero

    override func draw(_ rect: CGRect) {
        guard let room, let context = UIGraphicsGetCurrentContext() else { return }
        func project(_ point: SIMD4<Float>) -> CGPoint {
            if isThreeDimensional {
                return CGPoint(x: CGFloat(point.x - point.z),
                               y: CGFloat((point.x + point.z) * 0.48 - point.y * 1.15))
            }
            return CGPoint(x: CGFloat(point.x), y: CGFloat(point.z))
        }
        func face(_ surface: CapturedRoom.Surface) -> [CGPoint] {
            let x = surface.dimensions.x / 2, y = surface.dimensions.y / 2
            let top = isThreeDimensional ? y : -y
            return [SIMD4(-x, -y, 0, 1), SIMD4(x, -y, 0, 1), SIMD4(x, top, 0, 1), SIMD4(-x, top, 0, 1)]
                .map { project(surface.transform * $0) }
        }
        let walls = room.walls.map(face).filter { $0.allSatisfy { $0.x.isFinite && $0.y.isFinite } }
        let points = walls.flatMap { $0 }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return }
        let area = bounds.insetBy(dx: 10, dy: 10)
        let scale = min(area.width / max(0.5, maxX - minX), area.height / max(0.5, maxY - minY))
        func fitted(_ point: CGPoint) -> CGPoint {
            CGPoint(x: area.midX + (point.x - (minX + maxX) / 2) * scale,
                    y: area.midY + (point.y - (minY + maxY) / 2) * scale)
        }
        func shape(_ points: [CGPoint], color: UIColor, fill: Bool) {
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
            context.beginPath()
            context.addLines(between: points.map(fitted))
            context.setStrokeColor(color.cgColor)
            if fill {
                context.closePath()
                context.setFillColor(color.withAlphaComponent(0.20).cgColor)
                context.drawPath(using: .fillStroke)
            } else {
                context.strokePath()
            }
        }
        context.setLineCap(.round)
        context.setLineWidth(isThreeDimensional ? 1 : 2)
        for wall in walls { shape(wall, color: .white, fill: isThreeDimensional) }
        for surface in room.openings + room.doors + room.windows {
            shape(face(surface), color: .systemTeal, fill: isThreeDimensional)
        }
        if isThreeDimensional {
            for object in room.objects {
                let x = object.dimensions.x / 2, y = object.dimensions.y / 2, z = object.dimensions.z / 2
                let top = [SIMD4(-x, y, -z, 1), SIMD4(x, y, -z, 1), SIMD4(x, y, z, 1), SIMD4(-x, y, z, 1)]
                let bottom = top.map { SIMD4($0.x, -y, $0.z, $0.w) }
                for index in top.indices {
                    let next = (index + 1) % top.count
                    shape([top[index], bottom[index], bottom[next], top[next]].map { project(object.transform * $0) },
                          color: .systemGray2, fill: true)
                }
                shape(top.map { project(object.transform * $0) }, color: .systemGray2, fill: true)
            }
        } else if let cameraPosition, cameraPosition.x.isFinite, cameraPosition.y.isFinite {
            let origin = fitted(cameraPosition)
            let length = hypot(cameraDirection.dx, cameraDirection.dy)
            if length > 0.01 {
                let dx = cameraDirection.dx / length, dy = cameraDirection.dy / length
                context.beginPath()
                context.addLines(between: [CGPoint(x: origin.x + 10 * dx, y: origin.y + 10 * dy),
                    CGPoint(x: origin.x - 4 * dx + 4 * dy, y: origin.y - 4 * dy - 4 * dx),
                    CGPoint(x: origin.x - 4 * dx - 4 * dy, y: origin.y - 4 * dy + 4 * dx)])
                context.closePath()
                context.setFillColor(UIColor.systemGreen.cgColor)
                context.fillPath()
            }
        }
    }
}

private final class SurveyRoomCaptureObserver: RoomCaptureSessionDelegate {
    private weak var original: (any RoomCaptureSessionDelegate)?
    private let update: (CapturedRoom) -> Void
    private let finish: (CapturedRoomData, Error?) -> Void

    init(session: RoomCaptureSession, update: @escaping (CapturedRoom) -> Void,
         finish: @escaping (CapturedRoomData, Error?) -> Void) {
        original = session.delegate
        self.update = update
        self.finish = finish
        session.delegate = self
    }

    func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        original?.captureSession(session, didStartWith: configuration)
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        original?.captureSession(session, didUpdate: room)
        update(room)
    }

    func captureSession(_ session: RoomCaptureSession, didAdd room: CapturedRoom) {
        original?.captureSession(session, didAdd: room)
    }

    func captureSession(_ session: RoomCaptureSession, didChange room: CapturedRoom) {
        original?.captureSession(session, didChange: room)
    }

    func captureSession(_ session: RoomCaptureSession, didRemove room: CapturedRoom) {
        original?.captureSession(session, didRemove: room)
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        original?.captureSession(session, didProvide: instruction)
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        if let original { original.captureSession(session, didEndWith: data, error: error) }
        else { finish(data, error) }
    }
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
    private let useUltraWide: Bool
    private let useGuided: Bool
    static var ultraWideFormat: ARConfiguration.VideoFormat? {
        ARWorldTrackingConfiguration.supportedVideoFormats.first {
            $0.captureDevicePosition == .back && $0.captureDeviceType == .builtInUltraWideCamera
        }
    }

    private let worldSession = ARSession()
    private let soffitOverlay = CAShapeLayer()
    private let soffitJunction = CAShapeLayer()
    private let soffitHatch = CAShapeLayer()
    private let soffitHatchMask = CAShapeLayer()
    private var captureControls: UIStackView?
    private var liveSoffits = SurveyLiveSoffits.Result.empty
    private var capturedSoffits = SurveyLiveSoffits.Result.empty
    private let recordingFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReKit-LiDAR-" + UUID().uuidString, isDirectory: true)
    private var video: LiDARVideoRecorder?
    private var videoTimer: CADisplayLink?
    private var firstVideoTimestamp: TimeInterval?
    private var meshAnchors: [ARMeshAnchor] = []
    private var textureFrames: [SurveyTextureFrame] = []
    private var samplesSeen = 0
    private var textureTimestamp: TimeInterval = -.infinity
    private var lastProgressUpdate: TimeInterval = -.infinity
    private var lidarRuns = 0
    private var needsTrackingRecovery = false
    private var waitingForTracking = false
    private var lastWorldMap: ARWorldMap?
    private var automaticStart: Task<Void, Never>?
    private var startupTimeout: Task<Void, Never>?
    private let textureContext = CIContext(options: [.cacheIntermediates: false])
    private var transferredVideos = false
    private var lidar: RoomCaptureView?
    private var captureObserver: SurveyRoomCaptureObserver?
    private let livePlan = SurveyScanPreview()
    private let livePlanMode = UISegmentedControl(items: ["2D", "3D"])
    private let openingButton = UIButton(type: .system)
    private let openingHighlight = CAShapeLayer()
    private var liveOpenings: [CapturedRoom.Surface] = []
    private var focusedOpening: UUID?
    private var openingModels: [UUID: (surface: CapturedRoom.Surface, model: SurveyOpeningModel)] = [:]
    private var openingModelOrder: [UUID] = []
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

    init(firstRoomName: String, recordVideos: Bool, useUltraWide: Bool, useGuided: Bool, finished: @escaping (Result<SurveyDraft, Error>) -> Void,
         cancelled: @escaping () -> Void) {
        self.firstRoomName = firstRoomName
        self.recordVideos = recordVideos
        self.useUltraWide = useUltraWide
        self.useGuided = useGuided
        self.finished = finished
        self.cancelled = cancelled
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        if !useGuided, Self.canScanAutomatically {
            controls(text: "Apertura della fotocamera e avvio del LiDAR…", actions: [])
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
        guard !started, !completed, (!useGuided && Self.canScanAutomatically) || guided != nil else { return }
        started = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.viewIfLoaded?.window != nil, !self.completed, !self.active else { return }
                guard allowed else {
                    self.finish(.failure(SurveyError(message: "Abilita l’accesso alla fotocamera per fare il rilievo.")))
                    return
                }
                if #available(iOS 17.0, *), !self.useGuided, Self.canScanAutomatically {
                    self.worldSession.run(self.meshConfiguration())
                    let capture = RoomCaptureView(frame: self.view.bounds, arSession: self.worldSession)
                    capture.delegate = self
                    capture.isModelEnabled = true
                    self.lidar = capture
                    self.addCamera(capture, aboveControls: true)
                    self.installLiveScanControls(over: capture)
                    self.captureObserver = SurveyRoomCaptureObserver(session: capture.captureSession, update: { [weak self] room in
                        DispatchQueue.main.async { self?.updateLiveScan(room) }
                    }, finish: { [weak self] data, error in
                        DispatchQueue.main.async { _ = self?.captureView(shouldPresent: data, error: error) }
                    })
                    self.soffitOverlay.fillColor = UIColor.clear.cgColor
                    self.soffitOverlay.strokeColor = UIColor.systemOrange.cgColor
                    self.soffitOverlay.lineWidth = 3
                    self.soffitOverlay.lineCap = .round
                    self.soffitOverlay.shadowColor = UIColor.black.cgColor
                    self.soffitOverlay.shadowOpacity = 0.9
                    self.soffitOverlay.shadowRadius = 2
                    self.soffitOverlay.shadowOffset = .zero
                    self.soffitHatch.strokeColor = UIColor.systemOrange.withAlphaComponent(0.90).cgColor
                    self.soffitHatch.lineWidth = 2
                    self.soffitHatch.fillColor = nil
                    self.soffitHatchMask.fillColor = UIColor.white.cgColor
                    self.soffitHatch.mask = self.soffitHatchMask
                    capture.layer.addSublayer(self.soffitHatch)
                    capture.layer.addSublayer(self.soffitOverlay)
                    self.soffitJunction.strokeColor = UIColor.systemOrange.cgColor
                    self.soffitJunction.fillColor = nil
                    self.soffitJunction.lineWidth = 3.5
                    self.soffitJunction.lineCap = .round
                    self.soffitJunction.shadowColor = UIColor.black.cgColor
                    self.soffitJunction.shadowOpacity = 0.85
                    self.soffitJunction.shadowRadius = 2
                    self.soffitJunction.shadowOffset = .zero
                    capture.layer.addSublayer(self.soffitJunction)
                    self.view.layoutIfNeeded()
                    self.refreshCaptureButton()
                    self.beginLiDARWhenReady()
                } else if let camera = self.guided {
                    let config = ARWorldTrackingConfiguration()
                    config.planeDetection = [.horizontal]
                    self.selectLens(config)
                    camera.session.run(config)
                    self.refreshCaptureButton()
                }
            }
        }
    }

    private func addCamera(_ camera: UIView, aboveControls: Bool = false) {
        camera.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(camera, at: 0)
        let bottom = aboveControls ? (captureControls?.topAnchor ?? view.bottomAnchor) : view.bottomAnchor
        NSLayoutConstraint.activate([camera.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            camera.trailingAnchor.constraint(equalTo: view.trailingAnchor), camera.topAnchor.constraint(equalTo: view.topAnchor),
            camera.bottomAnchor.constraint(equalTo: bottom)])
    }

    private func installLiveScanControls(over camera: UIView) {
        openingHighlight.strokeColor = UIColor.systemTeal.cgColor
        openingHighlight.fillColor = UIColor.systemTeal.withAlphaComponent(0.16).cgColor
        openingHighlight.lineWidth = 3
        camera.layer.addSublayer(openingHighlight)

        livePlan.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        livePlan.layer.cornerRadius = 12
        livePlan.clipsToBounds = true
        livePlan.isHidden = true
        livePlanMode.selectedSegmentIndex = 0
        livePlanMode.accessibilityLabel = "Vista del rilievo in corso"
        livePlanMode.backgroundColor = .secondarySystemBackground
        livePlanMode.isHidden = true
        livePlanMode.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.livePlan.isThreeDimensional = self.livePlanMode.selectedSegmentIndex == 1
        }, for: .valueChanged)
        openingButton.configuration = .filled()
        openingButton.configuration?.baseBackgroundColor = UIColor(red: 0, green: 0.427, blue: 0.553, alpha: 1)
        openingButton.showsMenuAsPrimaryAction = true
        openingButton.accessibilityIdentifier = "liveOpeningType"
        openingButton.isHidden = true
        for overlay in [livePlan, livePlanMode, openingButton] as [UIView] {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(overlay)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            livePlan.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            livePlan.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            livePlan.widthAnchor.constraint(equalToConstant: 146),
            livePlan.heightAnchor.constraint(equalToConstant: 123),
            livePlanMode.leadingAnchor.constraint(equalTo: livePlan.leadingAnchor),
            livePlanMode.trailingAnchor.constraint(equalTo: livePlan.trailingAnchor),
            livePlanMode.topAnchor.constraint(equalTo: livePlan.bottomAnchor, constant: 5),
            openingButton.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            openingButton.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            openingButton.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
            openingButton.bottomAnchor.constraint(equalTo: camera.bottomAnchor, constant: -10),
            openingButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    private func updateLiveScan(_ room: CapturedRoom) {
        guard active, !completed else { return }
        livePlan.room = room
        liveOpenings = room.doors + room.windows + room.openings
        for surface in liveOpenings {
            if let choice = openingModels[surface.identifier] {
                openingModels[surface.identifier] = (surface, choice.model)
            }
        }
    }

    private func updateLiveScanOverlay(_ frame: ARFrame, in size: CGSize) {
        guard size.width > 0, size.height > 0,
              let orientation = view.window?.windowScene?.interfaceOrientation else { return }
        let camera = frame.camera
        let position = camera.transform.columns.3, direction = -camera.transform.columns.2
        livePlan.cameraDirection = CGVector(dx: CGFloat(direction.x), dy: CGFloat(direction.z))
        livePlan.cameraPosition = CGPoint(x: CGFloat(position.x), y: CGFloat(position.z))
        let inverse = simd_inverse(camera.transform)
        let aim = CGPoint(x: size.width / 2, y: size.height / 2)
        let candidate = liveOpenings.compactMap { surface -> (CapturedRoom.Surface, [CGPoint], CGFloat)? in
            let width = surface.dimensions.x / 2, height = surface.dimensions.y / 2
            guard width >= 0.125, height >= 0.1 else { return nil }
            let corners = [SIMD4(-width, -height, 0, 1), SIMD4(width, -height, 0, 1),
                           SIMD4(width, height, 0, 1), SIMD4(-width, height, 0, 1)]
            var points: [CGPoint] = []
            for corner in corners {
                let point = surface.transform * corner
                guard (inverse * point).z < -0.15 else { return nil }
                let projected = camera.projectPoint(SIMD3(point.x, point.y, point.z),
                                                    orientation: orientation, viewportSize: size)
                guard projected.x.isFinite, projected.y.isFinite else { return nil }
                points.append(projected)
            }
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            guard path.contains(aim) else { return nil }
            let depth = -(inverse * surface.transform.columns.3).z
            return (surface, points, CGFloat(depth))
        }.min { $0.2 < $1.2 }
        guard let (surface, points, _) = candidate else {
            openingHighlight.path = nil
            openingButton.isHidden = true
            focusedOpening = nil
            return
        }
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        openingHighlight.path = path
        openingButton.isHidden = false
        if focusedOpening != surface.identifier {
            focusedOpening = surface.identifier
            updateOpeningMenu(for: surface)
        }
    }

    private func updateOpeningMenu(for surface: CapturedRoom.Surface) {
        let selected = openingModels[surface.identifier]?.model
        openingButton.configuration?.title = selected?.rawValue ?? "Classifica apertura"
        openingButton.configuration?.image = UIImage(systemName: "door.left.hand.open")
        openingButton.configuration?.imagePadding = 7
        func action(_ model: SurveyOpeningModel) -> UIAction {
            UIAction(title: model.rawValue, state: selected == model ? .on : .off) { [weak self] _ in
                guard let self, self.active else { return }
                let current = self.liveOpenings.first { $0.identifier == surface.identifier } ?? surface
                self.openingModels[surface.identifier] = (current, model)
                self.openingModelOrder.removeAll { $0 == surface.identifier }
                self.openingModelOrder.append(surface.identifier)
                if self.focusedOpening == surface.identifier { self.updateOpeningMenu(for: current) }
            }
        }
        let doors: [SurveyOpeningModel] = [.swing, .doubleSwing, .pocket, .bypassGlass, .french]
        let windows: [SurveyOpeningModel] = [.window, .doubleWindow, .slidingWindow, .fixed]
        openingButton.menu = UIMenu(title: "Tipo di apertura", children: [
            UIMenu(title: "Porta", image: UIImage(systemName: "door.left.hand.open"), children: doors.map(action)),
            UIMenu(title: "Finestra", image: UIImage(systemName: "rectangle.split.2x1"), children: windows.map(action)),
            action(.passage)
        ])
    }

    private func controls(text: String, actions: [(String, () -> Void)]) {
        let stack = UIStackView()
        stack.axis = .vertical
        let automatic = guided == nil && !useGuided && Self.canScanAutomatically
        stack.spacing = automatic ? 2 : 5
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: automatic ? 6 : 12, left: 15, bottom: automatic ? 3 : 12, right: 15)
        stack.backgroundColor = UIColor.black.withAlphaComponent(0.78)
        stack.translatesAutoresizingMaskIntoConstraints = false
        prompt.text = text
        prompt.textColor = .white
        prompt.font = .preferredFont(forTextStyle: .subheadline)
        prompt.numberOfLines = automatic ? 3 : 0
        if automatic {
            prompt.heightAnchor.constraint(equalToConstant: ceil(prompt.font.lineHeight * 3)).isActive = true
        }
        stack.addArrangedSubview(prompt)
        if (!useGuided && Self.canScanAutomatically) || guided != nil {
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
            ("Gestisci locali", { [weak self] in self?.manageScannedRooms() })]
        let exit: (String, () -> Void) = ("Esci", { [weak self] in self?.stop(); self?.cancelled() })
        if automatic { addRow(closing + [exit]) }
        else {
            if guided != nil { addRow(closing) }
            stack.addArrangedSubview(makeButton(exit.0, exit.1))
        }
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
        captureControls = stack
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor), stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor)])
    }

    func stop() {
        completed = true
        automaticStart?.cancel()
        startupTimeout?.cancel()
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

    private func selectLens(_ config: ARWorldTrackingConfiguration) {
        if useUltraWide, let format = Self.ultraWideFormat { config.videoFormat = format }
    }

    private func meshConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        selectLens(configuration)
        configuration.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            configuration.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            configuration.sceneReconstruction = .mesh
        }
        return configuration
    }

    private func beginLiDARWhenReady(after previousTimestamp: TimeInterval? = nil) {
        automaticStart?.cancel()
        automaticStart = Task { @MainActor [weak self] in
            for _ in 0..<60 {
                guard !Task.isCancelled, let self, !self.completed, !self.active else { return }
                if let frame = self.worldSession.currentFrame, frame.timestamp > (previousTimestamp ?? -.infinity),
                   case .normal = frame.camera.trackingState {
                    self.waitingForTracking = false
                    self.startLiDAR()
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.waitingForTracking = false
            if previousTimestamp != nil { self.needsTrackingRecovery = true }
            self.prompt.text = "Tracciamento in attesa. Inquadra una parete con dettagli e muovi lentamente l’iPhone."
            self.refreshCaptureButton()
        }
    }

    private func startLiDAR() {
        guard let lidar, started, !active, !processing, !completed,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        if needsTrackingRecovery {
            if !scanned.isEmpty && lastWorldMap == nil {
                prompt.text = "Tracciamento perso. Usa Verifica pianta del piano per conservare i locali già acquisiti."
                return
            }
            let configuration = meshConfiguration()
            if !scanned.isEmpty { configuration.initialWorldMap = lastWorldMap }
            let previousTimestamp = worldSession.currentFrame?.timestamp ?? -.infinity
            worldSession.run(configuration, options: [.resetTracking, .removeExistingAnchors, .resetSceneReconstruction])
            needsTrackingRecovery = false
            waitingForTracking = true
            lidarRuns = 0
            prompt.text = scanned.isEmpty ? "Ripristino del tracciamento LiDAR…"
                : "Riallineamento del rilievo. Inquadra un’area già scansionata."
            refreshCaptureButton()
            beginLiDARWhenReady(after: previousTimestamp)
            return
        }
        guard let frame = worldSession.currentFrame, case .normal = frame.camera.trackingState else {
            waitingForTracking = true
            prompt.text = "Attendo il tracciamento. Inquadra una parete con dettagli."
            refreshCaptureButton()
            beginLiDARWhenReady()
            return
        }
        active = true
        liveOpenings.removeAll()
        openingModels.removeAll()
        openingModelOrder.removeAll()
        livePlan.room = nil
        livePlan.cameraPosition = nil
        livePlan.isHidden = false
        livePlanMode.isHidden = false
        prompt.text = recordVideos ? "Video e mesh LiDAR in corso. Riprendi gli oggetti da più lati."
            : "Scansione LiDAR in corso. Riprendi gli oggetti da più lati."
        refreshCaptureButton()
        textureFrames.removeAll(keepingCapacity: true)
        meshAnchors.removeAll(keepingCapacity: true)
        liveSoffits = .empty
        capturedSoffits = .empty
        textureTimestamp = -.infinity
        samplesSeen = 0
        lastProgressUpdate = -.infinity
        if lidarRuns > 0 {
            worldSession.run(meshConfiguration(), options: [.resetSceneReconstruction])
        }
        lidarRuns += 1
        let run = lidarRuns
        lidar.captureSession.run(configuration: RoomCaptureSession.Configuration())
        startVideo(session: worldSession)
        startupTimeout?.cancel()
        startupTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self, self.active, self.lidarRuns == run,
                  self.lastProgressUpdate == -.infinity else { return }
            self.prompt.text = "Attendo le immagini della fotocamera. Muovi lentamente l’iPhone verso una parete ben illuminata."
        }
    }

    private func finishLiDAR() {
        guard active, let lidar else { return }
        if let frame = worldSession.currentFrame, case .normal = frame.camera.trackingState { updateMesh(from: frame) }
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
        if let lidar { updateLiveScanOverlay(frame, in: lidar.bounds.size) }
        if lidar != nil, frame.timestamp - lastProgressUpdate >= 1.5 {
            if case .normal = frame.camera.trackingState { updateMesh(from: frame) }
            else {
                lastProgressUpdate = frame.timestamp
                prompt.text = "Tracciamento limitato. Inquadra una parete con dettagli e muovi lentamente l’iPhone."
                drawSoffitProfiles(frame)
                return
            }
            lastProgressUpdate = frame.timestamp
            let isUltraWide = source.configuration?.videoFormat.captureDeviceType == .builtInUltraWideCamera
            let lens = isUltraWide ? "0,5× · " : (useUltraWide ? "1× (0,5× LiDAR non disponibile) · " : "1× · ")
            if liveSoffits.profiles > 0 {
                prompt.text = lens + "Profili ribassati rilevati: \(liveSoffits.profiles) · Contorno arancione."
            } else if meshAnchors.isEmpty {
                prompt.text = lens + "Ricerca superfici LiDAR. Inquadra pareti e soffitto."
            } else {
                prompt.text = lens + "Inquadra il soffitto, poi il fianco e la faccia inferiore della veletta."
            }
        }
        if lidar != nil { drawSoffitProfiles(frame) }
        if lidar != nil, frame.timestamp - textureTimestamp >= 0.75,
           case .normal = frame.camera.trackingState,
           let sample = SurveyTextureFrame(frame: frame, context: textureContext) {
            textureTimestamp = frame.timestamp
            samplesSeen += 1
            if textureFrames.count < 36 {
                textureFrames.append(sample)
            } else {
                let slot = Int.random(in: 0..<samplesSeen)
                if slot < textureFrames.count { textureFrames[slot] = sample }
            }
        }
    }

    private func updateMesh(from frame: ARFrame) {
        let captured = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard !captured.isEmpty else { return }
        meshAnchors = captured
        let planes = frame.anchors.compactMap { $0 as? ARPlaneAnchor }
        if #available(iOS 17.0, *) {
            liveSoffits = SurveyMeshCapture.liveSoffits(anchors: captured, planes: planes,
                cameraHeight: frame.camera.transform.columns.3.y, previousCeiling: liveSoffits.ceiling)
            if liveSoffits.volumes.count > capturedSoffits.volumes.count
                || (liveSoffits.volumes.count == capturedSoffits.volumes.count
                    && liveSoffits.cells.count >= capturedSoffits.cells.count) {
                capturedSoffits = liveSoffits
            }
        }
    }

    private func drawSoffitProfiles(_ frame: ARFrame) {
        guard let capture = lidar, let orientation = view.window?.windowScene?.interfaceOrientation,
              case .normal = frame.camera.trackingState else {
            soffitOverlay.path = nil
            soffitJunction.path = nil
            soffitHatchMask.path = nil
            return
        }
        let size = capture.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let inverse = simd_inverse(frame.camera.transform)
        let path = CGMutablePath()
        func screen(_ point: SIMD3<Float>) -> CGPoint? {
            let cameraPoint = inverse * SIMD4(point.x, point.y, point.z, 1)
            guard cameraPoint.z < -0.12 else { return nil }
            let projected = frame.camera.projectPoint(point, orientation: orientation, viewportSize: size)
            guard projected.x.isFinite, projected.y.isFinite,
                  abs(projected.x) < size.width * 5, abs(projected.y) < size.height * 5 else { return nil }
            return projected
        }
        for edge in liveSoffits.edges {
            guard let a = screen(edge.start), let b = screen(edge.end) else { continue }
            path.move(to: a); path.addLine(to: b)
        }
        let joints = CGMutablePath()
        func cameraZ(_ point: SIMD3<Float>) -> Float {
            (inverse * SIMD4(point.x, point.y, point.z, 1)).z
        }
        for edge in liveSoffits.junctions {
            let aZ = cameraZ(edge.start), bZ = cameraZ(edge.end)
            let clip: Float = -0.15
            guard min(aZ, bZ) < clip else { continue }
            let delta = edge.end - edge.start
            let a = aZ < clip ? edge.start : edge.start + delta * ((clip - aZ) / (bZ - aZ))
            let b = bZ < clip ? edge.end : edge.start + delta * ((clip - aZ) / (bZ - aZ))
            guard let start = screen(a), let end = screen(b) else { continue }
            joints.move(to: start)
            joints.addLine(to: end)
        }
        let mask = CGMutablePath()
        for cell in liveSoffits.cells {
            let vertices = cell.compactMap(screen)
            guard vertices.count == cell.count, let first = vertices.first else { continue }
            mask.move(to: first)
            mask.addLines(between: vertices)
            mask.closeSubpath()
        }
        let hatch = CGMutablePath()
        if !mask.isEmpty {
            for x in stride(from: -size.height, through: size.width, by: 9) {
                hatch.move(to: CGPoint(x: x, y: size.height))
                hatch.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        soffitHatch.frame = capture.bounds
        soffitHatchMask.frame = soffitHatch.bounds
        soffitHatchMask.path = mask
        soffitHatch.path = hatch
        soffitOverlay.frame = capture.bounds
        soffitOverlay.path = path
        soffitJunction.frame = capture.bounds
        soffitJunction.path = joints
        CATransaction.commit()
    }

    private func startVideo(session: ARSession) {
        guard recordVideos || lidar != nil else { return }
        firstVideoTimestamp = session.currentFrame?.timestamp
        if recordVideos {
            video = LiDARVideoRecorder(folder: recordingFolder, orientation: view.window?.windowScene?.interfaceOrientation ?? .portrait)
        }
        let timer = CADisplayLink(target: self, selector: #selector(recordVideoFrame))
        timer.preferredFramesPerSecond = 15
        timer.add(to: .main, forMode: .common)
        videoTimer = timer
        recordingIndicator.isHidden = !recordVideos
    }

    private func stopVideoTimer() {
        startupTimeout?.cancel()
        startupTimeout = nil
        recordingIndicator.isHidden = true
        soffitOverlay.path = nil
        soffitJunction.path = nil
        soffitHatchMask.path = nil
        openingHighlight.path = nil
        openingButton.isHidden = true
        focusedOpening = nil
        livePlan.isHidden = true
        livePlanMode.isHidden = true
        videoTimer?.invalidate()
        videoTimer = nil
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        guard !completed, active || processing else { return false }
        if let error {
            if (error as? RoomCaptureSession.CaptureError) == .worldTrackingFailure
                || (error as? ARError)?.code == .worldTrackingFailed
                || error.localizedDescription.localizedCaseInsensitiveContains("world tracking") {
                needsTrackingRecovery = true
                let message = !scanned.isEmpty && lastWorldMap == nil
                    ? "Tracciamento perso. Usa Verifica pianta del piano per conservare i locali già acquisiti."
                    : "Tracciamento perso. Tocca Avvia scansione LiDAR per riprovare."
                reportCaptureError(message)
            } else {
                reportCaptureError(error.localizedDescription)
            }
            return false
        }
        if active, let frame = worldSession.currentFrame { updateMesh(from: frame) }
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
                let samples = self.textureFrames
                self.textureFrames.removeAll(keepingCapacity: true)
                var draft = self.makeDraft(room, samples: samples)
                let anchors = self.meshAnchors
                self.meshAnchors.removeAll(keepingCapacity: true)
                if #available(iOS 17.0, *), var mesh = SurveyMeshCapture.make(anchors: anchors, room: room, walls: draft.walls,
                    frames: samples, soffits: self.capturedSoffits) {
                    mesh.colorFrameCount = samples.count
                    let step = max(1, (samples.count + 5) / 6)
                    mesh.referenceFrames = stride(from: 0, to: samples.count, by: step).compactMap { index in
                        UIImage(cgImage: samples[index].image).jpegData(compressionQuality: 0.65)
                    }
                    draft.meshes = [mesh]
                    SurveyMeshCapture.recoverOpenings(from: mesh, into: &draft, room: room)
                }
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

    private func makeDraft(_ capture: CapturedRoom, samples: [SurveyTextureFrame] = []) -> SurveyDraft {
        var walls: [SurveyWall] = []
        var wallHeights: [Int: Double] = [:]
        for surface in capture.walls {
            let wall = segment(surface)
            guard wall.length.isFinite, wall.length >= 0.09 else { continue }
            let height = Double(surface.dimensions.y)
            if height.isFinite, height > 0 { wallHeights[walls.count] = height }
            walls.append(wall)
        }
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
        applyOpeningModels(in: capture, walls: walls, floor: floor, typed: &typed, cuts: &cuts)
        var area = closedArea(walls)
        if #available(iOS 17.0, *) {
            let measuredArea = capture.floors.reduce(0.0) { $0 + floorArea($1) }
            if measuredArea.isFinite, measuredArea > 0 { area = measuredArea }
        }
        let personalModels = SurveyPersonalLibrary.models()
        let objects: [SurveyFurniture] = capture.objects.compactMap { object in
            guard var item = furniture(object) else { return nil }
            item.baseM = 0
            let category = String(describing: object.category).prefix { $0 != "(" }
            switch category {
            case "sink": item.fixture = .basin
            case "toilet": item.fixture = .wc; item.baseM = 0
            case "bathtub", "sofa", "chair", "table", "bed": item.baseM = 0
            default: break
            }
            if let kind = detectedCatalogItem(object, in: capture, roomName: ""),
               let id = SurveyPersonalLibrary.bestMatch(kind, size: object.dimensions, in: personalModels) {
                item.personalModelID = id
                return item
            }
            let photos = SurveyTextureFrame.faces(of: object, from: samples, context: textureContext)
            if !photos.isEmpty { item.facePhotos = photos }
            return item
        }
        var draft = SurveyDraft(walls: walls, openings: cuts, area: area, method: "roomplan-lidar",
                                furniture: objects, specifiedOpenings: typed, measuredWallHeights: wallHeights)
        if let floor, let texture = SurveyTextureFrame.floorMaterial(walls: walls, elevation: floor,
                                                                      furniture: objects, samples: samples, context: textureContext) {
            draft.floorTextures = [0: texture]
        }
        return draft
    }

    private func applyOpeningModels(in room: CapturedRoom, walls: [SurveyWall], floor: Double?,
                                    typed: inout [SurveyOpening], cuts: inout [SurveyWall]) {
        guard !openingModels.isEmpty else { return }
        let surfaces = room.doors + room.windows + room.openings
        let choices = openingModelOrder.reversed().compactMap { openingModels[$0] }
        var classified: [SurveyWall] = []
        func distance(_ a: CapturedRoom.Surface, _ b: CapturedRoom.Surface) -> Float {
            simd_distance(a.transform.columns.3, b.transform.columns.3)
        }
        for choice in choices {
            let previous = segment(choice.surface)
            let current = surfaces.first { $0.identifier == choice.surface.identifier } ??
                surfaces.filter { candidate in
                    distance(choice.surface, candidate) < 0.35 &&
                    SurveyOpeningDetection.sameAperture(previous, segment(candidate))
                }.min { distance(choice.surface, $0) < distance(choice.surface, $1) }
            let surface = current ?? choice.surface
            let line = segment(surface), height = Double(surface.dimensions.y)
            let bottom = Double(surface.transform.columns.3.y) - height / 2
            let sill = floor.flatMap { (bottom - $0).isFinite ? max(0, bottom - $0) : nil }
            let detection = SurveyOpeningDetection(span: line, height: height, floorOffset: sill,
                                                   category: choice.model.kind.hasSill ? .window : .door)
            guard var opening = detection.placed(in: walls, tolerance: 0.20),
                  let cut = opening.symbol(in: walls)?.cut,
                  !classified.contains(where: { SurveyOpeningDetection.sameAperture($0, cut) }) else { continue }
            if let existing = typed.first(where: { entry in
                entry.wallIndex == opening.wallIndex && entry.symbol(in: walls).map {
                    SurveyOpeningDetection.sameAperture($0.cut, cut)
                } == true
            }) {
                opening.id = existing.id
            }
            choice.model.apply(to: &opening, sill: sill)
            typed.removeAll { entry in
                entry.wallIndex == opening.wallIndex && entry.symbol(in: walls).map {
                    SurveyOpeningDetection.sameAperture($0.cut, cut)
                } == true
            }
            typed.append(opening)
            cuts.removeAll { SurveyOpeningDetection.sameAperture($0, cut) }
            cuts.append(cut)
            classified.append(cut)
        }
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
        let widthAxis = object.transform.columns.0
        let depthAxis = object.transform.columns.2
        // Fit an upright heading to both projected axes of the RoomPlan box.
        let heading = atan2(Double(widthAxis.z - depthAxis.x), Double(widthAxis.x + depthAxis.z))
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
        return SurveyObjectPlacement.make(id: object.identifier, name: names[String(category)] ?? "Oggetto", group: group,
            confidence: confidence, roomIndex: 0, center: .init(x: Double(center.x), z: Double(center.z)),
            width: Double(object.dimensions.x), depth: Double(object.dimensions.z),
            angle: heading, height: Double(object.dimensions.y))
    }

    private func detectedCatalogItem(_ object: CapturedRoom.Object, in capture: CapturedRoom,
                                     roomName: String) -> SurveyCatalogItem? {
        switch object.category {
        case .toilet: return .fixture(.wc)
        case .bathtub: return .fixture(.tub)
        case .sink:
            let name = roomName.lowercased()
            if name.contains("bagno") || name.contains("bathroom") || name == "wc" { return .fixture(.basin) }
            if #available(iOS 17.0, *) {
                let center = object.transform.columns.3
                func distance(_ section: CapturedRoom.Section) -> Float {
                    let dx = section.center.x - center.x, dz = section.center.z - center.z
                    return dx * dx + dz * dz
                }
                if let near = capture.sections.filter({ $0.label != .unidentified }).min(by: { distance($0) < distance($1) }) {
                    return near.label == .bathroom ? .fixture(.basin) : nil
                }
            }
            return capture.objects.contains { $0.category == .toilet || $0.category == .bathtub } ? .fixture(.basin) : nil
        case .sofa:
            if #available(iOS 17.0, *), object.attributes.contains(where: { ($0 as? SofaType) == .lShaped }) {
                return .furniture(.sectional)
            }
            return .furniture(.sofa)
        case .table: return .furniture(.table)
        case .chair: return .furniture(.chair)
        default: return nil
        }
    }

    private func reportCaptureError(_ message: String) {
        active = false
        processing = false
        waitingForTracking = false
        stopVideoTimer()
        liveSoffits = .empty
        meshAnchors.removeAll(keepingCapacity: true)
        textureFrames.removeAll(keepingCapacity: true)
        video?.cancel()
        video = nil
        prompt.text = message
        refreshCaptureButton()
    }

    private func refreshCaptureButton() {
        let finish = !recordVideos ? "Chiudi contorno" : "Chiudi contorno e termina ripresa"
        let start = guided == nil ? "Avvia scansione LiDAR" : (recordVideos ? "Inizia ripresa del locale" : "Inizia rilievo del locale")
        let activeTitle = guided != nil ? finish : "Termina scansione"
        captureButton?.setTitle(active ? activeTitle : start, for: .normal)
        captureButton?.isEnabled = started && (lidar != nil || guided != nil) && !processing && !waitingForTracking && !completed &&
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
            if let count = room.recoveredOpeningCount, count > 0 {
                details.append("Serramenti stimati dalla mesh: \(count). Verifica le quote nei prospetti.")
            }
            if let mesh = room.meshes?.first {
                let vertices = mesh.parts.reduce(0) { $0 + $1.vertexCount }
                details.append("Mesh LiDAR: \(vertices.formatted()) vertici, \(mesh.triangleCount.formatted()) triangoli")
                if let count = mesh.soffitVolumes?.count, count > 0 {
                    details.append("Volumi di velette e controsoffitti: \(count).")
                }
                if let count = mesh.colorFrameCount { details.append("Fotogrammi colore: \(count)") }
            } else {
                details.append("Nessuna mesh LiDAR acquisita per questo locale.")
            }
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
            if capture != nil {
                self.worldSession.getCurrentWorldMap { [weak self] map, _ in
                    guard let map else { return }
                    DispatchQueue.main.async { self?.lastWorldMap = map }
                }
            }
            self.planFloorY = self.planFloorY ?? elevation
            self.clearGuide()
            self.processing = false
            self.refreshCaptureButton()
            self.prompt.text = "\(self.scanned.count) locali acquisiti. Passa attraverso la porta e entra nel prossimo locale."
        })
        present(dialog, animated: true)
    }

    private func manageScannedRooms() {
        guard !processing, !active else {
            prompt.text = "Termina la scansione corrente per gestire i locali acquisiti."
            return
        }
        guard !scanned.isEmpty else { prompt.text = "Nessun locale acquisito."; return }
        let entries = scanned.map { (id: $0.draft.id, name: $0.name) }
        let controller = UIHostingController(rootView: SurveyScannedRooms(entries: entries) { [weak self] selected in
            self?.removeScannedRooms(selected)
        })
        controller.modalPresentationStyle = .formSheet
        present(controller, animated: true)
    }

    private func removeScannedRooms(_ ids: Set<UUID>) {
        guard !processing, !active else { return }
        for item in scanned where ids.contains(item.draft.id) {
            if let clip = item.video { try? FileManager.default.removeItem(at: clip) }
        }
        scanned.removeAll { ids.contains($0.draft.id) }
        if scanned.isEmpty {
            planFloorY = nil
            lastWorldMap = nil
        }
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
        var meshes: [SurveyMesh] = []
        var floorTextures: [Int: SurveyFloorTexture] = [:]
        var wallHeights: [Int: Double] = [:]
        var objects: [SurveyFurniture] = [], typed: [SurveyOpening] = []
        for (index, item) in scanned.enumerated() {
            var draft = item.draft
            if let capture = item.capture, let adjusted = refined[capture.identifier] {
                var revised = makeDraft(adjusted)
                if revised.walls.count >= 3 {
                    for index in revised.furniture.indices {
                        let id = revised.furniture[index].id
                        revised.furniture[index].facePhotos = draft.furniture.first { $0.id == id }?.facePhotos
                    }
                    revised.meshes = draft.meshes
                    revised.floorTextures = draft.floorTextures
                    draft = revised
                }
            }
            rooms.append(SurveySpace(name: item.name, wallStart: walls.count, wallCount: draft.walls.count,
                method: draft.method, areaM2: draft.area, openingStart: openings.count, openingCount: draft.openings.count))
            for original in draft.meshes ?? [] {
                var mesh = original.transformed(from: (origin.x1, Double(planFloorY ?? 0), origin.z1))
                mesh.roomIndex = index
                meshes.append(mesh)
            }
            floorTextures[index] = draft.floorTextures?[0]
            let wallOffset = walls.count
            for (wall, height) in draft.measuredWallHeights ?? [:] { wallHeights[wall + wallOffset] = height }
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
        let reference = merged?.transformed(originX: origin.x1, originZ: origin.z1)
        let positions = reference.flatMap {
            SurveyRoomPlacement.recover(walls: walls, openings: openings, rooms: rooms, reference: $0)
        }
        if let positions {
            SurveyRoomPlacement.apply(positions, walls: &walls, openings: &openings, furniture: &objects, meshes: &meshes)
        }
        let area = rooms.allSatisfy { $0.areaM2 != nil } ? rooms.reduce(0.0) { $0 + ($1.areaM2 ?? 0) } : nil
        let clips = scanned.compactMap { item -> SurveyClip? in
            guard let file = item.video else { return nil }
            return SurveyClip(id: file.deletingPathExtension().lastPathComponent, room: item.name)
        }
        return SurveyDraft(walls: walls, openings: openings, area: area,
            method: lidar == nil ? "arkit-house" : "roomplan-lidar-house", rooms: rooms, furniture: objects,
            merged: reference,
            specifiedOpenings: typed, measuredWallHeights: wallHeights, meshes: meshes.isEmpty ? nil : meshes,
            floorTextures: floorTextures.isEmpty ? nil : floorTextures, videos: clips,
            temporaryVideoFolder: clips.isEmpty ? nil : recordingFolder,
            mergedRoomPlacementVerified: positions == nil ? nil : true)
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

private struct SurveyTextureFrame {
    let image: CGImage
    let worldToCamera: simd_float4x4
    let position: SIMD3<Float>
    let intrinsics: simd_float3x3
    let sensorSize: CGSize

    init?(frame: ARFrame, context: CIContext) {
        let camera = frame.camera
        let source = CIImage(cvPixelBuffer: frame.capturedImage)
        guard source.extent.width > 0, camera.imageResolution.width > 0, camera.imageResolution.height > 0 else { return nil }
        let scale = min(1, 768 / source.extent.width)
        let reduced = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let image = context.createCGImage(reduced, from: reduced.extent.integral) else { return nil }
        self.image = image
        worldToCamera = camera.transform.inverse
        let t = camera.transform.columns.3
        position = SIMD3(t.x, t.y, t.z)
        intrinsics = camera.intrinsics
        sensorSize = camera.imageResolution
    }

    fileprivate func point(_ world: SIMD3<Float>) -> CGPoint? {
        let local = worldToCamera * SIMD4(world.x, world.y, world.z, 1)
        let depth = -local.z
        guard depth > 0.08 else { return nil }
        let x = CGFloat(intrinsics.columns.0.x * local.x / depth + intrinsics.columns.2.x)
        let y = CGFloat(intrinsics.columns.2.y - intrinsics.columns.1.y * local.y / depth)
        let pixel = CGPoint(x: x * CGFloat(image.width) / sensorSize.width,
                            y: CGFloat(image.height) - y * CGFloat(image.height) / sensorSize.height)
        guard pixel.x.isFinite, pixel.y.isFinite,
              pixel.x > 2, pixel.x < CGFloat(image.width) - 2,
              pixel.y > 2, pixel.y < CGFloat(image.height) - 2 else { return nil }
        return pixel
    }

    static func floorMaterial(walls: [SurveyWall], elevation: Double, furniture: [SurveyFurniture],
                              samples: [SurveyTextureFrame], context: CIContext) -> SurveyFloorTexture? {
        let polygon = SurveyOutline.corners(walls)
        guard !samples.isEmpty, let lx = polygon.map(\.x).min(), let rx = polygon.map(\.x).max(),
              let lz = polygon.map(\.z).min(), let rz = polygon.map(\.z).max() else { return nil }
        let objects = furniture.filter { ($0.baseM ?? 0) < 0.40 }.map { SurveyOutline.corners($0.outline) }
        var best: (SurveyTextureFrame, [CGPoint], Double, Double)?
        for meters in [1.05, 0.72, 0.46] {
            let half = meters / 2
            let xStep = max(0.28, (rx - lx) / 12), zStep = max(0.28, (rz - lz) / 12)
            for x in stride(from: lx + half, to: rx - half, by: xStep) {
                for z in stride(from: lz + half, to: rz - half, by: zStep) {
                    let quad = [SurveyPoint(x: x - half, z: z - half), .init(x: x + half, z: z - half),
                                .init(x: x + half, z: z + half), .init(x: x - half, z: z + half)]
                    guard (quad + [.init(x: x, z: z)]).allSatisfy({ p in
                        SurveyOutline.contains(p, in: polygon) && !objects.contains { SurveyOutline.contains(p, in: $0) }
                    }) else { continue }
                    for sample in samples {
                        let points = quad.compactMap { sample.point(SIMD3(Float($0.x), Float(elevation), Float($0.z))) }
                        guard points.count == 4 else { continue }
                        let area = abs((0..<4).reduce(CGFloat.zero) { sum, index in
                            let a = points[index], b = points[(index + 1) % 4]
                            return sum + a.x * b.y - b.x * a.y
                        }) / 2
                        let side = min(hypot(points[0].x - points[1].x, points[0].y - points[1].y),
                                       hypot(points[1].x - points[2].x, points[1].y - points[2].y))
                        let score = Double(area) * Double(min(1, side / 90)) * meters
                        if score > 2600, best.map({ score > $0.3 }) ?? true { best = (sample, points, meters, score) }
                    }
                }
            }
            if best != nil { break }
        }
        guard let (sample, points, meters, _) = best else { return nil }
        let crop = CIImage(cgImage: sample.image).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": CIVector(cgPoint: points[0]), "inputTopRight": CIVector(cgPoint: points[1]),
            "inputBottomRight": CIVector(cgPoint: points[2]), "inputBottomLeft": CIVector(cgPoint: points[3])
        ])
        guard !crop.extent.isEmpty, !crop.extent.isInfinite, crop.extent.width >= 2, crop.extent.height >= 2 else { return nil }
        let corrected = crop.transformed(by: CGAffineTransform(scaleX: 512 / crop.extent.width, y: 512 / crop.extent.height))
        guard let image = context.createCGImage(corrected, from: corrected.extent.integral),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { return nil }
        return .init(image: jpeg, tileMeters: meters)
    }

    static func faces(of object: CapturedRoom.Object, from samples: [SurveyTextureFrame], context: CIContext) -> [String: Data] {
        guard !samples.isEmpty, object.dimensions.x > 0.05, object.dimensions.y > 0.05,
              object.dimensions.z > 0.05 else { return [:] }
        let x = object.dimensions.x / 2, y = object.dimensions.y / 2, z = object.dimensions.z / 2
        // Each face's quad is ordered top left, top right, bottom right, bottom left as seen from outside.
        let faces: [(String, SIMD3<Float>, [SIMD3<Float>])] = [
            ("front", SIMD3(0, 0, 1), [SIMD3(-x, y, z), SIMD3(x, y, z), SIMD3(x, -y, z), SIMD3(-x, -y, z)]),
            ("right", SIMD3(1, 0, 0), [SIMD3(x, y, z), SIMD3(x, y, -z), SIMD3(x, -y, -z), SIMD3(x, -y, z)]),
            ("back", SIMD3(0, 0, -1), [SIMD3(x, y, -z), SIMD3(-x, y, -z), SIMD3(-x, -y, -z), SIMD3(x, -y, -z)]),
            ("left", SIMD3(-1, 0, 0), [SIMD3(-x, y, -z), SIMD3(-x, y, z), SIMD3(-x, -y, z), SIMD3(-x, -y, -z)]),
            ("top", SIMD3(0, 1, 0), [SIMD3(-x, y, -z), SIMD3(x, y, -z), SIMD3(x, y, z), SIMD3(-x, y, z)])
        ]
        func world(_ vector: SIMD3<Float>, w: Float) -> SIMD3<Float> {
            let value = object.transform * SIMD4(vector.x, vector.y, vector.z, w)
            return SIMD3(value.x, value.y, value.z)
        }
        var result: [String: Data] = [:]
        for (name, normal, vertices) in faces {
            let quad = vertices.map { world($0, w: 1) }
            let center = quad.reduce(SIMD3<Float>.zero, +) / 4
            let direction = simd_normalize(world(normal, w: 0))
            var best: (frame: SurveyTextureFrame, corners: [CGPoint], score: CGFloat)?
            for sample in samples {
                let view = sample.position - center
                let distance = simd_length(view)
                guard distance > 0.15, distance < 5 else { continue }
                let facing = simd_dot(view / distance, direction)
                guard facing > 0.57 else { continue }
                let corners = quad.compactMap(sample.point)
                guard corners.count == 4 else { continue }
                let area = abs(corners.indices.reduce(CGFloat.zero) { sum, i in
                    let a = corners[i], b = corners[(i + 1) % 4]
                    return sum + a.x * b.y - b.x * a.y
                }) / 2
                guard area > 600 else { continue }
                let score = area * CGFloat(facing * facing)
                if best.map({ score > $0.score }) ?? true { best = (sample, corners, score) }
            }
            guard let best else { continue }
            let source = CIImage(cgImage: best.frame.image)
            let points = best.corners.map { CIVector(cgPoint: $0) }
            let crop = source.applyingFilter("CIPerspectiveCorrection", parameters: [
                "inputTopLeft": points[0], "inputTopRight": points[1],
                "inputBottomRight": points[2], "inputBottomLeft": points[3]
            ])
            let extent = crop.extent
            guard !extent.isInfinite, !extent.isEmpty, extent.width > 1, extent.height > 1 else { continue }
            let scale = min(1, 400 / max(extent.width, extent.height))
            let small = crop.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let output = context.createCGImage(small, from: small.extent.integral),
                  let jpeg = UIImage(cgImage: output).jpegData(compressionQuality: 0.70) else { continue }
            result[name] = jpeg
        }
        return result
    }
}

@available(iOS 17.0, *)
private enum SurveyMeshCapture {
    private struct Group: Hashable {
        let surface: SurveyMesh.Surface
        let objectID: UUID?
    }

    private struct ObjectBounds {
        let id: UUID
        let inverse: simd_float4x4
        let half: SIMD3<Float>

        func distance(to point: SIMD3<Float>) -> Float? {
            let p = inverse * SIMD4(point.x, point.y, point.z, 1)
            guard abs(p.x) <= half.x, abs(p.y) <= half.y, abs(p.z) <= half.z else { return nil }
            return simd_length_squared(SIMD3(p.x, p.y, p.z))
        }
    }

    private struct Buffer {
        var vertices: [Float] = []
        var normals: [Float] = []
        var colors: [Float] = []
        var indices: [UInt32] = []
        var remap: [Int: UInt32] = [:]

        mutating func append(_ sourceIndex: Int, position: SIMD3<Float>, normal: SIMD3<Float>,
                             photos: [MeshPhoto], surface: SurveyMesh.Surface) {
            if let index = remap[sourceIndex] {
                indices.append(index)
                return
            }
            let index = UInt32(vertices.count / 3)
            remap[sourceIndex] = index
            vertices += [position.x, position.y, position.z]
            normals += [normal.x, normal.y, normal.z]
            let color = MeshPhoto.color(at: position, normal: normal, photos: photos)
                ?? (surface == .furniture ? SIMD3<Float>(0.60, 0.57, 0.52) : SIMD3<Float>(0.76, 0.75, 0.72))
            colors += [color.x, color.y, color.z, 1]
            indices.append(index)
        }
    }

    static func make(anchors: [ARMeshAnchor], room: CapturedRoom,
                     walls: [SurveyWall], frames: [SurveyTextureFrame], soffits: SurveyLiveSoffits.Result) -> SurveyMesh? {
        guard !anchors.isEmpty, let region = SurveyMeshRegion(room: room, walls: walls, ceiling: soffits.ceiling) else { return nil }
        let objects = room.objects.map {
            ObjectBounds(id: $0.identifier, inverse: $0.transform.inverse,
                         half: $0.dimensions / 2 + SIMD3<Float>(repeating: 0.10))
        }
        let skip = max(1, (frames.count + 23) / 24)
        let photos = stride(from: 0, to: frames.count, by: skip).compactMap { MeshPhoto(frames[$0]) }
        let limit = 420_000
        let faces = anchors.reduce(0) { $0 + $1.geometry.faces.count }
        let fraction = faces > limit ? Double(limit) / Double(faces) : 1
        var parts: [SurveyMesh.Part] = []
        for (anchorIndex, anchor) in anchors.enumerated() {
            let geometry = anchor.geometry
            guard geometry.faces.indexCountPerPrimitive == 3,
                  geometry.faces.bytesPerIndex == 2 || geometry.faces.bytesPerIndex == 4,
                  geometry.normals.count == geometry.vertices.count else { continue }
            let faceBytes = geometry.faces.buffer.contents()
            let indexStride = geometry.faces.bytesPerIndex
            guard geometry.faces.count <= geometry.faces.buffer.length / (3 * indexStride) else { continue }
            func index(_ offset: Int) -> Int {
                let address = faceBytes.advanced(by: offset * indexStride)
                return indexStride == 2 ? Int(address.loadUnaligned(as: UInt16.self))
                    : Int(address.loadUnaligned(as: UInt32.self))
            }
            var grouped: [Group: Buffer] = [:]
            let count = geometry.faces.count
            let kept = min(count, max(1, Int(Double(count) * fraction)))
            for sample in 0..<kept {
                let face = kept == count ? sample : (sample * count + anchorIndex % count) / kept % count
                let ids = [index(face * 3), index(face * 3 + 1), index(face * 3 + 2)]
                let points = ids.compactMap { vector(at: $0, in: geometry.vertices, transform: anchor.transform, w: 1) }
                guard points.count == 3, region.contains((points[0] + points[1] + points[2]) / 3) else { continue }
                let cross = simd_cross(points[1] - points[0], points[2] - points[0])
                guard simd_length_squared(cross) > 0.00000001 else { continue }
                let normal = simd_normalize(cross)
                let midpoint = (points[0] + points[1] + points[2]) / 3
                let kind = group(classification(of: face, in: geometry), point: midpoint, normal: normal,
                                 region: region, objects: objects, soffits: soffits)
                for i in 0..<3 {
                    let measured = vector(at: ids[i], in: geometry.normals, transform: anchor.transform, w: 0)
                    let direction = measured.flatMap { simd_length_squared($0) > 0.01 ? simd_normalize($0) : nil } ?? normal
                    grouped[kind, default: Buffer()].append(ids[i], position: points[i], normal: direction,
                                                           photos: photos, surface: kind.surface)
                }
            }
            parts += grouped.map { key, value in
                SurveyMesh.Part(surface: key.surface, objectID: key.objectID, vertices: value.vertices,
                                normals: value.normals, colors: value.colors, indices: value.indices)
            }
        }
        let volumes = soffits.volumes.filter { volume in
            volume.footprints.contains { footprint in
                footprint.contains {
                    region.contains(SIMD3(Float($0.x), Float(volume.bottom), Float($0.z)))
                }
            }
        }
        return parts.isEmpty && volumes.isEmpty ? nil : SurveyMesh(roomIndex: 0, parts: parts,
            soffitAxis: walls.max(by: { $0.length < $1.length }), soffitVolumes: volumes.isEmpty ? nil : volumes)
    }

    private static func vector(at index: Int, in source: ARGeometrySource, transform: simd_float4x4,
                               w: Float) -> SIMD3<Float>? {
        guard index >= 0, index < source.count, source.stride >= 12 else { return nil }
        let offset = source.offset + source.stride * index
        guard offset >= 0, offset <= source.buffer.length - 12 else { return nil }
        let data = source.buffer.contents().advanced(by: offset)
        let point = transform * SIMD4(data.loadUnaligned(as: Float.self),
                                       data.loadUnaligned(fromByteOffset: 4, as: Float.self),
                                       data.loadUnaligned(fromByteOffset: 8, as: Float.self), w)
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { return nil }
        return SIMD3(point.x, point.y, point.z)
    }

    static func liveSoffits(anchors: [ARMeshAnchor], planes: [ARPlaneAnchor], cameraHeight: Float,
                            previousCeiling: Float?) -> SurveyLiveSoffits.Result {
        let floors = planes.filter { $0.classification == .floor }.map { $0.transform.columns.3.y }.sorted()
        let minimum = floors.isEmpty ? cameraHeight + 0.18 : floors[floors.count / 2] + 1.75
        let wall = planes.filter { $0.alignment == .vertical && $0.classification == .wall }
            .max { $0.planeExtent.width * $0.planeExtent.height < $1.planeExtent.width * $1.planeExtent.height }
        let axis = wall?.transform.columns.0
        let angle = axis.map { atan2($0.z, $0.x) } ?? 0
        let ceilings = planes.filter { $0.classification == .ceiling }
            .map { $0.transform.columns.3.y }.filter { $0 > minimum && $0 < minimum + 5 }
        let ceiling = [ceilings.max(), previousCeiling].compactMap { $0 }.max()
        var samples: [SurveyLiveSoffits.Sample] = []
        var risers: [SurveyLiveSoffits.Riser] = []
        let faceLimit = 24_000
        let totalFaces = anchors.reduce(0) { $0 + $1.geometry.faces.count }
        let step = max(1, (totalFaces + faceLimit - 1) / faceLimit)
        for (index, anchor) in anchors.enumerated() {
            let mesh = anchor.geometry
            let faces = mesh.faces
            guard faces.indexCountPerPrimitive == 3, faces.bytesPerIndex == 2 || faces.bytesPerIndex == 4,
                  faces.count <= faces.buffer.length / (3 * faces.bytesPerIndex) else { continue }
            let start = index % step
            guard start < faces.count else { continue }
            let buffer = faces.buffer.contents()
            func vertex(_ index: Int) -> SIMD3<Float>? {
                let ptr = buffer.advanced(by: index * faces.bytesPerIndex)
                let id = faces.bytesPerIndex == 2 ? Int(ptr.loadUnaligned(as: UInt16.self))
                    : Int(ptr.loadUnaligned(as: UInt32.self))
                return vector(at: id, in: mesh.vertices, transform: anchor.transform, w: 1)
            }
            for face in stride(from: start, to: faces.count, by: step) {
                guard let a = vertex(face * 3), let b = vertex(face * 3 + 1), let c = vertex(face * 3 + 2) else { continue }
                let cross = simd_cross(b - a, c - a), length = simd_length(cross)
                guard length > 0.00001 else { continue }
                let kind = classification(of: face, in: mesh)
                let flat = abs(cross.y) >= length * 0.94
                let center = (a + b + c) / 3
                if center.y >= minimum && (kind == .none || kind == .ceiling || kind == .wall) {
                    if flat {
                        samples.append(.init(point: center, area: length * 0.5 * Float(step)))
                    } else if abs(cross.y) < length * 0.42 {
                        risers.append(.init(center: center, bottom: min(a.y, b.y, c.y), top: max(a.y, b.y, c.y),
                                            normal: cross / length))
                    }
                }
            }
        }
        return SurveyLiveSoffits.detect(samples, risers: risers, minimumHeight: minimum, ceiling: ceiling, angle: angle)
    }

    static func recoverOpenings(from mesh: SurveyMesh, into draft: inout SurveyDraft, room: CapturedRoom) {
        guard let region = SurveyMeshRegion(room: room, walls: draft.walls) else { return }
        struct Key: Hashable {
            let wall: Int
            let surface: SurveyMesh.Surface
        }
        var samples: [Key: [SurveyPoint]] = [:]
        for part in mesh.parts where part.valid && (part.surface == .door || part.surface == .window) {
            let vertices = SurveyMesh.Part.floats(part.vertices)
            for i in stride(from: 0, to: vertices.count, by: 3) {
                let x = Double(vertices[i]), y = Double(vertices[i + 1] - region.floor), z = Double(vertices[i + 2])
                guard x.isFinite, y.isFinite, z.isFinite, y >= -0.10, y <= Double(region.top - region.floor) + 0.05 else { continue }
                var best: (index: Int, along: Double, gap: Double)?
                for (index, wall) in draft.walls.enumerated() where wall.length > 0.25 {
                    let ux = (wall.x2 - wall.x1) / wall.length, uz = (wall.z2 - wall.z1) / wall.length
                    let dx = x - wall.x1, dz = z - wall.z1
                    let along = dx * ux + dz * uz, gap = abs(dz * ux - dx * uz)
                    if (0...wall.length).contains(along), gap < (best?.gap ?? 0.20) {
                        best = (index, along, gap)
                    }
                }
                if let best {
                    samples[Key(wall: best.index, surface: part.surface), default: []].append(.init(x: best.along, z: y))
                }
            }
        }
        var count = 0
        for key in samples.keys.sorted(by: { ($0.wall, $0.surface.rawValue) < ($1.wall, $1.surface.rawValue) }) {
            guard let points = samples[key]?.sorted(by: { $0.x < $1.x }) else { continue }
            var clusters: [[SurveyPoint]] = []
            for point in points {
                if let last = clusters.last?.last, point.x - last.x <= 0.20 {
                    clusters[clusters.count - 1].append(point)
                } else { clusters.append([point]) }
            }
            for cluster in clusters {
                guard cluster.count >= 12, let start = cluster.first?.x, let end = cluster.last?.x,
                      (0.35...4).contains(end - start) else { continue }
                let levels = cluster.map(\.z).sorted()
                let bottom = max(0, levels[levels.count / 20]), top = levels[levels.count * 19 / 20]
                let height = top - bottom
                let isDoor = key.surface == .door
                let plausibleHeight = isDoor ? bottom <= 0.25 && (1.7...2.8).contains(top) : (0.35...2.8).contains(height)
                guard plausibleHeight, !draft.specifiedOpenings.contains(where: {
                          $0.wallIndex == key.wall && min(end, $0.offset + $0.width) - max(start, $0.offset) > 0.08
                      }) else { continue }
                let kind: SurveyOpeningKind = isDoor ? .door : (height >= 1.75 && bottom <= 0.18 ? .french : .window)
                let opening = SurveyOpening(wallIndex: key.wall, kind: kind, offset: start, width: end - start,
                                            height: isDoor ? top : height, sill: isDoor ? 0 : bottom)
                guard let cut = opening.symbol(in: draft.walls)?.cut else { continue }
                draft.specifiedOpenings.append(opening)
                draft.openings.removeAll { SurveyOpeningDetection.sameAperture($0, cut) }
                draft.openings.append(cut)
                count += 1
            }
        }
        draft.recoveredOpeningCount = count
    }

    private static func classification(of face: Int, in geometry: ARMeshGeometry) -> ARMeshClassification {
        guard let source = geometry.classification, face < source.count else { return .none }
        let offset = source.offset + face * source.stride
        guard offset >= 0, offset < source.buffer.length else { return .none }
        let value = source.buffer.contents().load(fromByteOffset: offset, as: UInt8.self)
        return ARMeshClassification(rawValue: Int(value)) ?? .none
    }

    private static func group(_ classification: ARMeshClassification, point: SIMD3<Float>, normal: SIMD3<Float>,
                              region: SurveyMeshRegion, objects: [ObjectBounds], soffits: SurveyLiveSoffits.Result) -> Group {
        if classification == .none || classification == .ceiling || classification == .wall {
            let underside = abs(normal.y) > 0.85 && soffits.containsUnderside(point)
            let riser = abs(normal.y) < 0.45 && soffits.containsRiser(point, normal: normal)
            if underside || riser { return Group(surface: .soffit, objectID: nil) }
        }
        switch classification {
        case .ceiling: return Group(surface: .ceiling, objectID: nil)
        case .wall: return Group(surface: .shell, objectID: nil)
        case .window: return Group(surface: .window, objectID: nil)
        case .door: return Group(surface: .door, objectID: nil)
        case .floor: return Group(surface: .shell, objectID: nil)
        default: break
        }
        if abs(normal.y) > 0.65 {
            if point.y > region.top - 0.11 { return Group(surface: .ceiling, objectID: nil) }
            if point.y < region.floor + 0.055 { return Group(surface: .shell, objectID: nil) }
        }
        var best: (UUID, Float)?
        for object in objects {
            if let distance = object.distance(to: point), best.map({ distance < $0.1 }) ?? true {
                best = (object.id, distance)
            }
        }
        if best != nil || classification == .seat || classification == .table {
            return Group(surface: .furniture, objectID: best?.0)
        }
        return Group(surface: .shell, objectID: nil)
    }
}

@available(iOS 17.0, *)
private struct SurveyMeshRegion {
    let outline: [[SIMD2<Float>]]
    let boundaries: [SurveyWall]
    let low: SIMD2<Float>
    let high: SIMD2<Float>
    let floor: Float
    let top: Float

    init?(room: CapturedRoom, walls: [SurveyWall], ceiling: Float? = nil) {
        let xs = walls.flatMap { [Float($0.x1), Float($0.x2)] }
        let zs = walls.flatMap { [Float($0.z1), Float($0.z2)] }
        let lower = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.filter(\.isFinite).sorted()
        let upper = room.walls.map { $0.transform.columns.3.y + $0.dimensions.y / 2 }.filter(\.isFinite).sorted()
        guard let x0 = xs.min(), let x1 = xs.max(), let z0 = zs.min(), let z1 = zs.max(),
              !lower.isEmpty, !upper.isEmpty else { return nil }
        boundaries = walls
        low = SIMD2(x0 - 0.20, z0 - 0.20)
        high = SIMD2(x1 + 0.20, z1 + 0.20)
        floor = lower[lower.count / 2]
        // Nearby bulkheads can shorten several detected walls. Use the upper supported wall level.
        let wallTop = upper[(upper.count - 1) * 3 / 4]
        top = ceiling.flatMap { $0.isFinite && $0 >= wallTop - 0.18 && $0 <= wallTop + 1.15 ? $0 : nil } ?? wallTop
        outline = room.floors.map { surface in
            surface.polygonCorners.map {
                let p = surface.transform * SIMD4($0.x, $0.y, $0.z, 1)
                return SIMD2(p.x, p.z)
            }
        }.filter { polygon in
            guard polygon.count >= 3 else { return false }
            let area = polygon.indices.reduce(Float.zero) { sum, i in
                let a = polygon[i], b = polygon[(i + 1) % polygon.count]
                return sum + a.x * b.y - b.x * a.y
            }
            return abs(area) > 0.1
        }
    }

    func nearWall(_ point: SIMD3<Float>, tolerance: Double) -> Bool {
        let x = Double(point.x), z = Double(point.z)
        return boundaries.contains { wall in
            let dx = wall.x2 - wall.x1, dz = wall.z2 - wall.z1, squared = dx * dx + dz * dz
            guard squared > 0.001 else { return false }
            let t = min(1, max(0, ((x - wall.x1) * dx + (z - wall.z1) * dz) / squared))
            return hypot(x - wall.x1 - t * dx, z - wall.z1 - t * dz) < tolerance
        }
    }

    func contains(_ point: SIMD3<Float>) -> Bool {
        guard point.y >= floor - 0.20, point.y <= top + 0.25,
              point.x >= low.x, point.x <= high.x, point.z >= low.y, point.z <= high.y else { return false }
        if outline.isEmpty { return true }
        let p = SIMD2(point.x, point.z)
        return outline.contains { polygon in
            var inside = false
            for i in polygon.indices {
                let a = polygon[i], b = polygon[(i + 1) % polygon.count]
                let segment = b - a, size = simd_length_squared(segment)
                if size > 0.0001 {
                    let along = min(1, max(0, simd_dot(p - a, segment) / size))
                    if simd_length_squared(p - (a + along * segment)) < 0.0324 { return true }
                }
                if (a.y > p.y) != (b.y > p.y),
                   p.x < a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y) { inside.toggle() }
            }
            return inside
        }
    }
}

private struct MeshPhoto {
    let frame: SurveyTextureFrame
    let rgba: Data
    let width: Int
    let height: Int

    init?(_ frame: SurveyTextureFrame) {
        let w = frame.image.width, h = frame.image.height
        var pixels = Data(count: w * h * 4)
        let converted = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let address = buffer.baseAddress,
                  let context = CGContext(data: address, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(frame.image, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
            return true
        }
        guard converted else { return nil }
        self.frame = frame
        rgba = pixels
        width = w
        height = h
    }

    static func color(at world: SIMD3<Float>, normal: SIMD3<Float>, photos: [MeshPhoto]) -> SIMD3<Float>? {
        var best: (index: Int, pixel: CGPoint, score: Float)?
        for i in photos.indices {
            let photo = photos[i]
            let ray = photo.frame.position - world
            let distance = simd_length_squared(ray)
            guard distance > 0.03, distance < 36, let pixel = photo.frame.point(world) else { continue }
            let facing = abs(simd_dot(ray / sqrt(distance), normal))
            guard facing > 0.30 else { continue }
            let score = facing * facing / max(0.40, distance)
            if best.map({ score > $0.score }) ?? true { best = (i, pixel, score) }
        }
        guard let best else { return nil }
        let photo = photos[best.index]
        let x = Int(best.pixel.x), y = photo.height - 1 - Int(best.pixel.y)
        guard (0..<photo.width).contains(x), (0..<photo.height).contains(y) else { return nil }
        let pixel = (y * photo.width + x) * 4
        return photo.rgba.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            SIMD3(Float(bytes[pixel]), Float(bytes[pixel + 1]), Float(bytes[pixel + 2])) / 255
        }
    }
}
