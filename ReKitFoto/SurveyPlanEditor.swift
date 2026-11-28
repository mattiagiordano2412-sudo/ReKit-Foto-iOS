import SwiftUI
import PhotosUI
import UIKit
import PDFKit
import UniformTypeIdentifiers

struct SurveyPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var record: SurveyRecord
    private enum DragMode: String, CaseIterable {
        case dimensions = "Quote", walls = "Pareti", openings = "Aperture", furniture = "Arredi", rooms = "Locali"
    }

    @State private var history: [SurveyRecord] = []
    @State private var redoHistory: [SurveyRecord] = []
    @State private var dragMode: DragMode = .dimensions
    @State private var objectEditor: SurveyFurniture?
    @State private var selected = 0
    @State private var measure = ""
    @State private var endRotation = ""
    @State private var wallOffset = ""
    @State private var cornerX = ""
    @State private var cornerZ = ""
    @State private var error = ""
    @State private var opening: SurveyOpening?
    @State private var offsetX = ""
    @State private var offsetZ = ""
    @State private var rotation = ""
    @State private var anchor = 0
    @State private var thickness = "0,15"
    @State private var showMove = false
    @State private var roomIndex = 0
    @State private var directMeasure = false
    @State private var inlineMeasure = false
    @FocusState private var measureFocused: Bool
    @State private var showTools = false
    @State private var pendingOpening: SurveyOpening?
    @State private var pendingObject: SurveyFurniture?
    @State private var showElevation = false
    @State private var viewportReset = 0
    @State private var height = ""
    @State private var wallThickness = ""
    @StateObject private var disto = DistoConnection()
    let save: (SurveyRecord) throws -> Void

    init(initial: SurveyRecord, save: @escaping (SurveyRecord) throws -> Void) {
        _record = State(initialValue: initial)
        self.save = save
    }

    private var typed: [SurveyOpening] { record.specifiedOpenings ?? [] }
    private var symbols: [SurveyWall] { typed.compactMap { $0.symbol(in: record.walls) }.flatMap(\.geometry) }
    private var selectedWall: SurveyWall? {
        record.walls.indices.contains(selected) ? record.walls[selected] : nil
    }

    private var visibleObjects: [SurveyFurniture] {
        let hidden = record.excludedFurniture ?? []
        return (record.furniture ?? []).filter { !hidden.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Modifica in pianta", selection: $dragMode) {
                    ForEach(DragMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("surveyDragMode")
                .padding(.horizontal, 10)
                if inlineMeasure, dragMode == .dimensions, let wall = selectedWall {
                    HStack {
                        Text("Parete \(selected + 1)").font(.subheadline.weight(.semibold))
                        TextField(wall.length.formatted(.number.precision(.fractionLength(2))), text: $measure)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .focused($measureFocused).accessibilityLabel("Lunghezza parete in metri")
                            .onSubmit(saveInlineMeasure)
                        Text("m").foregroundStyle(.secondary)
                        Button("Applica", action: saveInlineMeasure).disabled(measure.isEmpty)
                        Button { inlineMeasure = false; measureFocused = false } label: {
                            Image(systemName: "xmark.circle.fill").accessibilityLabel("Chiudi modifica quota")
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                }
                SurveyCanvas(walls: record.walls, openings: record.openings, furniture: visibleObjects,
                             reference: dragMode == .dimensions ? selected : nil,
                             wallPicked: { index in
                                 selected = index
                                 measure = ""
                                 error = ""
                                 inlineMeasure = true
                                 measureFocused = true
                             }, openingSymbols: symbols, draggingWalls: dragMode == .rooms ? activeRange : nil,
                             onDrag: dragMode == .rooms ? placeRoom : nil,
                             onElementDrag: dragMode == .dimensions || dragMode == .rooms ? nil : dragElement,
                             interactiveViewport: true, viewportReset: viewportReset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                if selectedWall != nil {
                    HStack {
                        Button {
                            measure = ""
                            error = ""
                            inlineMeasure = false
                            directMeasure = true
                        } label: {
                            Label("Parete \(selected + 1)", systemImage: "ruler")
                        }.accessibilityIdentifier("selectedWallOptions").buttonStyle(.bordered)
                        Button {
                            showElevation = true
                        } label: {
                            Label("Prospetto", systemImage: "rectangle.portrait")
                        }.buttonStyle(.bordered)
                        Spacer(minLength: 0)
                        Button { viewportReset += 1 } label: {
                            Image(systemName: "viewfinder").accessibilityLabel("Inquadra pianta")
                        }.buttonStyle(.bordered)
                        Menu {
                            Button(action: startOpening) {
                                Label("Porta, finestra o portafinestra", systemImage: "door.left.hand.open")
                            }
                            Button { startObject() } label: {
                                Label("Arredo o altro oggetto", systemImage: "shippingbox")
                            }
                            ForEach(SurveyFixture.allCases) { fixture in
                                Button(fixture.rawValue) { startObject(fixture) }
                            }
                            Button { showTools = true } label: {
                                Label("Strumenti del rilievo", systemImage: "slider.horizontal.3")
                            }
                        } label: {
                            Image(systemName: "plus").accessibilityLabel("Aggiungi alla pianta")
                        }.buttonStyle(.bordered)
                    }.padding(10)
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .sheet(isPresented: $showTools, onDismiss: {
                opening = pendingOpening
                objectEditor = pendingObject
                pendingOpening = nil
                pendingObject = nil
            }) {
                NavigationStack {
                    toolsForm
                        .navigationTitle("Strumenti del rilievo")
                        .toolbar { Button("Chiudi") { showTools = false } }
                }
            }
            .sheet(isPresented: $showElevation) {
                SurveyElevationView(record: record, initialWall: selected, showPhotos: true) { index, photo in
                    update(clearMerged: false) {
                        if $0.wallPhotos == nil { $0.wallPhotos = [:] }
                        $0.wallPhotos?[index] = photo
                    }
                }
            }
            .alert("Modifica rilievo", isPresented: Binding(get: { !error.isEmpty && !directMeasure && !showTools },
                                                            set: { if !$0 { error = "" } })) {
                Button("OK") { error = "" }
            } message: { Text(error) }
            .navigationTitle("Modifica rilievo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Salva") {
                        do { try save(record); dismiss() } catch { self.error = error.localizedDescription }
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Annulla modifica") {
                        guard let previous = history.popLast() else { return }
                        redoHistory.append(record)
                        record = previous
                        error = ""
                    }.disabled(history.isEmpty)
                    Button("Ripristina modifica") {
                        guard let next = redoHistory.popLast() else { return }
                        history.append(record)
                        record = next
                        error = ""
                    }.disabled(redoHistory.isEmpty)
                }
            }
            .onDisappear { disto.stop() }
            .sheet(isPresented: $directMeasure, onDismiss: {
                opening = pendingOpening
                pendingOpening = nil
            }) {
                NavigationStack {
                    Form {
                        if let selectedWall {
                            LabeledContent("Misura attuale", value: selectedWall.length.formatted(.number.precision(.fractionLength(3))) + " m")
                        }
                        TextField("Nuova lunghezza in metri", text: $measure).keyboardType(.decimalPad)
                            .accessibilityIdentifier("wallOptionsLength")
                        DistoControls(connection: disto) { measure = String($0) }
                        Button("Applica quota") {
                            applyLength()
                            if error.isEmpty { directMeasure = false }
                        }.disabled(measure.isEmpty).accessibilityIdentifier("wallOptionsApply")
                        Button("Inserisci porta, finestra o portafinestra") {
                            pendingOpening = newOpening
                            directMeasure = false
                        }
                        if !error.isEmpty { Text(error).foregroundStyle(.red) }
                    }.navigationTitle("Parete " + String(selected + 1))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { directMeasure = false } }
                        }
                }
            }
            .sheet(item: $opening) { entry in
                OpeningEditor(entry: entry, record: record, save: addOpening)
            }
            .sheet(item: $objectEditor) { entry in
                SurveyObjectEditor(item: entry, rooms: record.rooms ?? []) { value in
                    update(clearMerged: false) { plan in
                        var objects = plan.furniture ?? []
                        if let index = objects.firstIndex(where: { $0.id == value.id }) {
                            objects[index] = value
                        } else { objects.append(value) }
                        plan.furniture = objects
                    }
                    objectEditor = nil
                }
            }
        }
    }

    private var toolsForm: some View {
        Form {
            if dragMode == .rooms, let rooms = record.rooms, !rooms.isEmpty {
                Picker("Locale da spostare", selection: $roomIndex) {
                    ForEach(rooms.indices, id: \.self) { Text(rooms[$0].name).tag($0) }
                }
                Text("Avvicina il locale a una parete parallela per agganciarlo.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if dragMode != .dimensions {
                Text("Trascina in pianta l’elemento da spostare. Le aperture si agganciano alle pareti.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !record.walls.isEmpty {
                Section("Quote DISTO") {
                    Picker("Parete", selection: $selected) {
                        ForEach(record.walls.indices, id: \.self) { index in
                            Text("Parete \(index + 1) · \(record.walls[index].length.formatted(.number.precision(.fractionLength(2)))) m").tag(index)
                        }
                    }
                    TextField("Nuova lunghezza in metri", text: $measure).keyboardType(.decimalPad).accessibilityIdentifier("surveyWallLength")
                    DistoControls(connection: disto) { measure = String($0) }
                    Button("Applica alla parete", action: applyLength).accessibilityIdentifier("surveyApplyWallLength").disabled(measure.isEmpty)
                }
                Section("Spostamento parete") {
                    TextField("Spostamento perpendicolare (m)", text: $wallOffset).keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("surveyWallOffset")
                    Button("Sposta parete con aperture", action: moveWall).disabled(wallOffset.isEmpty)
                }
                Section("Angoli e spigoli") {
                    TextField("Ruota la parete attorno all’inizio (°)", text: $endRotation).keyboardType(.numbersAndPunctuation)
                    Button("Applica angolo", action: applyAngle).disabled(endRotation.isEmpty)
                    TextField("Sposta lo spigolo finale su X (m)", text: $cornerX).keyboardType(.numbersAndPunctuation)
                    TextField("Sposta lo spigolo finale su Y (m)", text: $cornerZ).keyboardType(.numbersAndPunctuation)
                    Button("Sposta spigolo", action: moveCorner).disabled(cornerX.isEmpty && cornerZ.isEmpty)
                }
                Section("Porte e finestre") {
                    Button("Aggiungi apertura sulla parete \(selected + 1)") {
                        pendingOpening = newOpening
                        showTools = false
                    }
                    ForEach(typed) { item in
                        Button { pendingOpening = item; showTools = false } label: {
                            LabeledContent("Sposta o modifica " + item.kind.rawValue.lowercased(), value: "Parete \(item.wallIndex + 1) · \(item.width.formatted(.number.precision(.fractionLength(2)))) m")
                        }
                    }.onDelete(perform: deleteOpenings)
                }
                Section("Arredi, sanitari ed elettrodomestici") {
                    Button("Aggiungi oggetto") { pendingObject = newObject(nil); showTools = false }
                        .accessibilityIdentifier("addSurveyObject")
                    ForEach(record.furniture ?? []) { item in
                        Button(item.name) { pendingObject = item; showTools = false }
                                                            .swipeActions {
                                Button("Elimina", role: .destructive) { deleteObject(item.id) }
                            }
                    }
                }
                roomsSection
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }

    private func startObject(_ fixture: SurveyFixture? = nil) {
        objectEditor = newObject(fixture)
    }

    private func newObject(_ fixture: SurveyFixture?) -> SurveyFurniture? {
        let rooms = record.rooms ?? []
        let center = rooms.indices.contains(roomIndex) ? rooms[roomIndex].center(in: record.walls) : nil
        let fallback = selectedWall.map { (($0.x1 + $0.x2) / 2, ($0.z1 + $0.z2) / 2) } ?? (0, 0)
        let position = center ?? fallback
        let size = fixture?.size ?? (1, 0.6, 0.8)
        var object = SurveyObjectPlacement.make(name: fixture?.rawValue ?? "", group: fixture == nil ? .furniture : .fixtures,
            roomIndex: roomIndex, center: .init(x: position.0, z: position.1), width: size.0, depth: size.1,
            angle: 0, height: size.2)
        object?.fixture = fixture
        return object
    }

    private func deleteObject(_ id: UUID) {
        update(clearMerged: false) {
            $0.furniture?.removeAll { $0.id == id }
            $0.excludedFurniture?.remove(id)
        }
    }

    private func dragElement(from start: SurveyPoint, offset: SurveyPoint) {
        func distance(_ wall: SurveyWall, _ point: SurveyPoint) -> (gap: Double, position: Double) {
            let length = wall.length
            guard length > 0.001 else { return (.infinity, 0) }
            let ux = (wall.x2 - wall.x1) / length, uz = (wall.z2 - wall.z1) / length
            let projected = (point.x - wall.x1) * ux + (point.z - wall.z1) * uz
            let position = min(length, max(0, projected))
            return (hypot(point.x - wall.x1 - position * ux, point.z - wall.z1 - position * uz), position)
        }
        switch dragMode {
        case .walls:
            guard let index = record.walls.indices.min(by: { distance(record.walls[$0], start).gap < distance(record.walls[$1], start).gap }),
                  distance(record.walls[index], start).gap <= 0.4 else { return }
            selected = index
            let wall = record.walls[index]
            let normal = (-(wall.z2 - wall.z1) * offset.x + (wall.x2 - wall.x1) * offset.z) / wall.length
            _ = shiftWall(wall, by: normal)
        case .openings:
            let candidates = typed.compactMap { item in item.symbol(in: record.walls).map { (item, $0.cut) } }
            guard let (item, cut) = candidates.min(by: { distance($0.1, start).gap < distance($1.1, start).gap }),
                  distance(cut, start).gap <= 0.4 else { return }
            let end = SurveyPoint(x: (cut.x1 + cut.x2) / 2 + offset.x, z: (cut.z1 + cut.z2) / 2 + offset.z)
            let walls = record.walls.indices.filter { record.walls[$0].length >= item.width }
            guard let target = walls.min(by: { distance(record.walls[$0], end).gap < distance(record.walls[$1], end).gap }) else { return }
            let index = distance(record.walls[target], end).gap <= 0.4 ? target : item.wallIndex
            let wall = record.walls[index]
            var moved = item
            moved.wallIndex = index
            moved.offset = min(wall.length - item.width, max(0, distance(wall, end).position - item.width / 2))
            do { try addOpening(moved) } catch { self.error = error.localizedDescription }
        case .furniture:
            func gap(_ item: SurveyFurniture) -> Double {
                item.outline.map { distance($0, start).gap }.min() ?? .infinity
            }
            guard let object = visibleObjects.min(by: { gap($0) < gap($1) }), gap(object) <= 0.6 else { return }
            update(clearMerged: false) { plan in
                guard let index = plan.furniture?.firstIndex(where: { $0.id == object.id }) else { return }
                plan.furniture?[index] = object.transformed(originX: -offset.x, originZ: -offset.z)
            }
        case .dimensions, .rooms: break
        }
    }

    private func updateRoomDimensions() {
        guard let rooms = record.rooms, rooms.indices.contains(roomIndex) else { return }
        let h = height.isEmpty ? (rooms[roomIndex].heightM ?? 2.7) : number(height)
        let t = wallThickness.isEmpty ? (rooms[roomIndex].wallThicknessM ?? 0.15) : number(wallThickness)
        guard let h, let t, (0.5...15).contains(h), (0.03...1.5).contains(t) else {
            error = "Controlla l’altezza e lo spessore dei muri, in metri."
            return
        }
        update(clearMerged: false) {
            $0.rooms?[roomIndex].heightM = h
            $0.rooms?[roomIndex].wallThicknessM = t
        }
        height = ""
        wallThickness = ""
    }

    private func startOpening() { opening = newOpening }

    private var newOpening: SurveyOpening? {
        guard let wall = selectedWall else { return nil }
        let width = min(0.8, wall.length)
        let intervals = record.openings.compactMap { wall.openingInterval($0) }.sorted { $0.start < $1.start }
        var spaces: [(Double, Double)] = []
        var cursor = 0.0
        for interval in intervals {
            if interval.start > cursor { spaces.append((cursor, interval.start)) }
            cursor = max(cursor, interval.end)
        }
        spaces.append((cursor, wall.length))
        let free = spaces.max { $0.1 - $0.0 < $1.1 - $1.0 } ?? (0, wall.length)
        let usable = min(width, free.1 - free.0)
        guard usable >= 0.1 else { return SurveyOpening(wallIndex: selected, width: width) }
        return SurveyOpening(wallIndex: selected, offset: (free.0 + free.1 - usable) / 2, width: usable)
    }

    private var activeRange: Range<Int>? {
        guard let rooms = record.rooms, rooms.indices.contains(roomIndex) else { return nil }
        let room = rooms[roomIndex]
        guard room.wallStart >= 0, room.wallCount > 0, room.wallStart + room.wallCount <= record.walls.count else { return nil }
        return room.wallStart..<(room.wallStart + room.wallCount)
    }

    private func placeRoom(_ offset: SurveyPoint) {
        guard let local = activeRange else { return }
        let moving = Array(record.walls[local])
        let fixed = record.walls.enumerated().filter { !local.contains($0.offset) }.map(\.element)
        let spacing = min(1, max(0, number(thickness) ?? 0.15))
        let snapped = SurveySketch.snappedOffset(moving: moving, fixed: fixed, offset: offset, spacing: spacing)
        transformRoom(angle: 0, from: (0, 0), to: (snapped.x, snapped.z))
    }

    private var roomsSection: some View {
        Section("Locali e RAI") {
            if let rooms = record.rooms, !rooms.isEmpty {
                Picker("Locale", selection: $roomIndex) {
                    ForEach(rooms.indices, id: \.self) { index in Text(rooms[index].name).tag(index) }
                }
                if rooms.indices.contains(roomIndex) {
                    rai(rooms[roomIndex])
                    Label("Altezza e spessore per l’anteprima 3D", systemImage: "cube")
                    TextField("Altezza (m)", text: $height).keyboardType(.decimalPad)
                    TextField("Spessore muri (m)", text: $wallThickness).keyboardType(.decimalPad)
                    Button("Applica al locale", action: updateRoomDimensions)
                        .disabled(height.isEmpty && wallThickness.isEmpty)
                    Picker("Rapporto minimo RAI", selection: Binding(
                        get: { record.rooms?[roomIndex].raiTarget ?? 8 },
                        set: { value in
                            guard record.rooms?[roomIndex].raiTarget != value else { return }
                            update(clearMerged: false) { $0.rooms?[roomIndex].raiTarget = value }
                        })) {
                        Text("1 / 8").tag(8)
                        Text("1 / 10").tag(10)
                    }.pickerStyle(.segmented)
                }
                DisclosureGroup("Sposta, ruota o unisci locali", isExpanded: $showMove) {
                    TextField("Sposta X (m)", text: $offsetX).keyboardType(.numbersAndPunctuation)
                    TextField("Sposta Y (m)", text: $offsetZ).keyboardType(.numbersAndPunctuation)
                    TextField("Rotazione (°)", text: $rotation).keyboardType(.numbersAndPunctuation)
                    Button("Applica spostamento e rotazione", action: moveRoom)
                    if rooms.count > 1 {
                        Picker("Parete di destinazione", selection: $anchor) {
                            ForEach(record.walls.indices, id: \.self) { Text("Parete \($0 + 1)").tag($0) }
                        }
                        TextField("Spessore tra i locali (m)", text: $thickness).keyboardType(.decimalPad)
                        Button("Unisci alla parete di destinazione", action: joinRooms)
                    }
                }
            }
        }
    }

    private func rai(_ room: SurveySpace) -> some View {
        let indices = room.wallStart..<(room.wallStart + room.wallCount)
        let glazed = typed.filter { $0.kind.glazed && indices.contains($0.wallIndex) }.reduce(0.0) { $0 + $1.width * $1.height }
        let target = room.raiTarget ?? 8
        return VStack(alignment: .leading, spacing: 5) {
            if let area = room.areaM2, area > 0 {
                Text("Pavimento \(area.formatted(.number.precision(.fractionLength(2)))) m²")
                Text("Superficie finestrata inserita \(glazed.formatted(.number.precision(.fractionLength(2)))) m²")
                Text("Rapporto \((glazed / area).formatted(.percent.precision(.fractionLength(1)))) · 1/\(target) \(glazed >= area / Double(target) ? "raggiunto" : "inferiore")")
            } else {
                Text("Superficie del locale non disponibile.")
            }
        }.font(.footnote)
    }
    private func number(_ value: String) -> Double? {
        guard let result = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")), result.isFinite else { return nil }
        return result
    }

    private func update(clearMerged: Bool = true, _ change: (inout SurveyRecord) -> Void) {
        history.append(record)
        redoHistory.removeAll()
        var updated = record
        change(&updated)
        if clearMerged { updated.merged = nil }
        record = updated
        error = ""
    }

    private func saveInlineMeasure() {
        applyLength()
        if error.isEmpty { inlineMeasure = false; measureFocused = false }
    }

    private func applyLength() {
        guard let wall = selectedWall, let length = number(measure), (0.09...100).contains(length), wall.length > 0.001 else {
            error = "Inserisci una lunghezza tra 0,09 e 100 m."; return
        }
        if moveEndpoint(wall, deltaX: (wall.x2 - wall.x1) * (length / wall.length - 1),
                        deltaZ: (wall.z2 - wall.z1) * (length / wall.length - 1), keepRectangle: true) { measure = "" }
    }

    private func moveWall() {
        guard let wall = selectedWall, wall.length > 0.09, let offset = number(wallOffset),
              (-5...5).contains(offset), abs(offset) >= 0.005 else {
            error = "Inserisci uno spostamento tra −5 e 5 m, diverso da zero."; return
        }
        if shiftWall(wall, by: offset) { wallOffset = "" }
    }

    private func shiftWall(_ wall: SurveyWall, by offset: Double) -> Bool {
        guard wall.length > 0.09, abs(offset) >= 0.005, abs(offset) <= 5 else { return false }
        let first = SurveyPoint(x: wall.x1, z: wall.z1)
        let dx = -(wall.z2 - wall.z1) / wall.length * offset
        let dz = (wall.x2 - wall.x1) / wall.length * offset
        return moveEndpoint(wall, deltaX: dx, deltaZ: dz, additionalCorners: [first])
    }

    private func applyAngle() {
        guard let wall = selectedWall, let degrees = number(endRotation), (-180...180).contains(degrees) else {
            error = "Inserisci un angolo tra −180° e 180°."; return
        }
        let angle = degrees * .pi / 180
        let x = wall.x2 - wall.x1, z = wall.z2 - wall.z1
        if moveEndpoint(wall, deltaX: x * cos(angle) - z * sin(angle) - x,
                        deltaZ: x * sin(angle) + z * cos(angle) - z) { endRotation = "" }
    }

    private func moveCorner() {
        guard let wall = selectedWall, let x = number(cornerX.isEmpty ? "0" : cornerX),
              let z = number(cornerZ.isEmpty ? "0" : cornerZ), abs(x) <= 30, abs(z) <= 30 else {
            error = "Controlla lo spostamento dello spigolo."; return
        }
        if moveEndpoint(wall, deltaX: x, deltaZ: z) { cornerX = ""; cornerZ = "" }
    }

    @discardableResult
    private func moveEndpoint(_ wall: SurveyWall, deltaX: Double, deltaZ: Double, keepRectangle: Bool = false, additionalCorners: [SurveyPoint] = []) -> Bool {
        let range = record.rooms?.first { ($0.wallStart..<($0.wallStart + $0.wallCount)).contains(selected) }
            .map { $0.wallStart..<($0.wallStart + $0.wallCount) } ?? record.walls.indices
        let end = [SurveyPoint(x: wall.x2, z: wall.z2)]
        let base = keepRectangle ? SurveySketch.rectangularOffsetCorners(wall: wall, within: Array(record.walls[range])) : end
        let movingCorners = base + additionalCorners
        var updated = record.walls
        for i in range {
            if movingCorners.contains(where: { hypot(updated[i].x1 - $0.x, updated[i].z1 - $0.z) < 0.08 }) {
                updated[i].x1 += deltaX; updated[i].z1 += deltaZ
            }
            if movingCorners.contains(where: { hypot(updated[i].x2 - $0.x, updated[i].z2 - $0.z) < 0.08 }) {
                updated[i].x2 += deltaX; updated[i].z2 += deltaZ
            }
        }
        let previousArea = closedArea(Array(record.walls[range]))
        let nextArea = closedArea(Array(updated[range]))
        guard range.allSatisfy({ updated[$0].length >= 0.05 }),
              previousArea == nil || (nextArea ?? 0) >= 0.10,
              typed.allSatisfy({ $0.symbol(in: updated) != nil }) else {
            error = "Con questa modifica una parete o un’apertura non rientra più nel contorno."
            return false
        }
        update { plan in
            let oldWalls = plan.walls
            let oldCuts = typed.compactMap { $0.symbol(in: oldWalls)?.cut }
            var openings = plan.openings
            for i in openings.indices where !oldCuts.contains(where: { sameCut($0, openings[i]) }) {
                let opening = openings[i]
                guard let wallIndex = range.first(where: { oldWalls[$0].openingInterval(opening) != nil }) else { continue }
                let before = oldWalls[wallIndex], after = updated[wallIndex]
                func reposition(_ x: Double, _ z: Double) -> (Double, Double) {
                    let t = ((x - before.x1) * (before.x2 - before.x1) + (z - before.z1) * (before.z2 - before.z1)) / pow(before.length, 2)
                    return (after.x1 + t * (after.x2 - after.x1), after.z1 + t * (after.z2 - after.z1))
                }
                let a = reposition(opening.x1, opening.z1), b = reposition(opening.x2, opening.z2)
                openings[i] = .init(x1: a.0, z1: a.1, x2: b.0, z2: b.1)
            }
            for (item, old) in zip(typed, oldCuts) {
                if let index = openings.firstIndex(where: { sameCut(old, $0) }),
                   let new = item.symbol(in: updated)?.cut { openings[index] = new }
            }
            plan.openings = openings
            plan.walls = updated
            if let rooms = plan.rooms {
                plan.rooms = rooms.map { room in
                    guard range.contains(room.wallStart), let area = closedArea(Array(updated[room.wallStart..<(room.wallStart + room.wallCount)])) else { return room }
                    return SurveySpace(name: room.name, wallStart: room.wallStart, wallCount: room.wallCount,
                                       method: room.method, areaM2: area, openingStart: room.openingStart, openingCount: room.openingCount, raiTarget: room.raiTarget,
                                       heightM: room.heightM, wallThicknessM: room.wallThicknessM)
                }
                let areas = plan.rooms?.compactMap(\.areaM2) ?? []
                plan.areaM2 = areas.count == rooms.count ? areas.reduce(0, +) : nil
            }
        }
        return true
    }

    private func closedArea(_ edges: [SurveyWall]) -> Double? {
        guard let initial = edges.first, edges.count >= 3 else { return nil }
        var remaining = Array(edges.dropFirst()), x = initial.x2, z = initial.z2
        var ordered = [initial]
        var area = initial.x1 * z - x * initial.z1
        while !remaining.isEmpty {
            guard let index = remaining.firstIndex(where: {
                min(hypot($0.x1 - x, $0.z1 - z), hypot($0.x2 - x, $0.z2 - z)) < 0.10
            }) else { return nil }
            let edge = remaining.remove(at: index)
            let forward = hypot(edge.x1 - x, edge.z1 - z) < 0.10
            let nextX = forward ? edge.x2 : edge.x1, nextZ = forward ? edge.z2 : edge.z1
            ordered.append(.init(x1: x, z1: z, x2: nextX, z2: nextZ))
            area += x * nextZ - nextX * z
            x = nextX
            z = nextZ
        }
        guard hypot(x - initial.x1, z - initial.z1) < 0.10 else { return nil }
        for i in ordered.indices {
            for j in ordered.indices where j > i + 1 && !(i == 0 && j == ordered.count - 1) {
                if SurveySketch.crosses(ordered[i], ordered[j]) { return nil }
            }
        }
        return abs(area) / 2
    }

    private func sameCut(_ a: SurveyWall, _ b: SurveyWall) -> Bool {
        abs(a.length - b.length) < 0.002 && hypot(a.x1 + a.x2 - b.x1 - b.x2, a.z1 + a.z2 - b.z1 - b.z2) < 0.004
    }

    private func addOpening(_ item: SurveyOpening) throws {
        guard let cut = item.symbol(in: record.walls)?.cut else { throw SurveyError(message: "L’apertura esce dalla parete.") }
        let previous = typed.first(where: { $0.id == item.id }).flatMap { $0.symbol(in: record.walls)?.cut }
        let wall = record.walls[item.wallIndex]
        let candidate = wall.openingInterval(cut)
        let replaced = record.openings.first { existing in
            if let previous { return sameCut(existing, previous) }
            guard let a = candidate, let b = wall.openingInterval(existing) else { return false }
            return min(a.end, b.end) - max(a.start, b.start) > 0.8 * min(a.end - a.start, b.end - b.start)
                && !typed.contains { $0.symbol(in: record.walls).map { sameCut($0.cut, existing) } ?? false }
        }
        if let a = candidate, record.openings.contains(where: { existing in
            if let replaced, sameCut(existing, replaced) { return false }
            guard let b = wall.openingInterval(existing) else { return false }
            return min(a.end, b.end) - max(a.start, b.start) > 0.002
        }) { throw SurveyError(message: "L’apertura si sovrappone a un’altra apertura sulla parete.") }
        update { plan in
            if let replaced, let index = plan.openings.firstIndex(where: { sameCut($0, replaced) }) {
                plan.openings[index] = cut
                resetOpeningRanges(&plan)
            } else {
                plan.openings.append(cut)
                resetOpeningRanges(&plan)
            }
            var items = plan.specifiedOpenings ?? []
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
            else { items.append(item) }
            plan.specifiedOpenings = items
        }
        opening = nil
    }

    private func deleteOpenings(_ offsets: IndexSet) {
        let removed = offsets.map { typed[$0] }
        let cuts = removed.compactMap { $0.symbol(in: record.walls)?.cut }
        update { plan in
            plan.specifiedOpenings?.removeAll { item in removed.contains { $0.id == item.id } }
            plan.openings.removeAll { line in cuts.contains { sameCut($0, line) } }
            resetOpeningRanges(&plan)
        }
    }

    private func resetOpeningRanges(_ plan: inout SurveyRecord) {
        for index in (plan.rooms ?? []).indices {
            plan.rooms?[index].openingStart = nil
            plan.rooms?[index].openingCount = nil
        }
    }

    private func moveRoom() {
        guard let rooms = record.rooms, rooms.indices.contains(roomIndex),
              let center = rooms[roomIndex].center(in: record.walls),
              let x = number(offsetX.isEmpty ? "0" : offsetX), let z = number(offsetZ.isEmpty ? "0" : offsetZ),
              let degrees = number(rotation.isEmpty ? "0" : rotation) else { error = "Controlla le coordinate e l’angolo."; return }
        transformRoom(angle: degrees * .pi / 180, from: center, to: (center.0 + x, center.1 + z))
        offsetX = ""; offsetZ = ""; rotation = ""
    }

    private func joinRooms() {
        guard let wall = selectedWall, record.walls.indices.contains(anchor), let rooms = record.rooms, rooms.indices.contains(roomIndex),
              let spacing = number(thickness), (0...2).contains(spacing) else { error = "Controlla pareti e spessore."; return }
        let room = rooms[roomIndex], own = room.wallStart..<(room.wallStart + room.wallCount)
        guard own.contains(selected), !own.contains(anchor),
              let sourceCenter = room.center(in: record.walls),
              let targetRoom = rooms.first(where: { ($0.wallStart..<($0.wallStart + $0.wallCount)).contains(anchor) }),
              let targetCenter = targetRoom.center(in: record.walls) else {
            error = "Scegli una parete del locale attivo e una parete di un altro locale."; return
        }
        let target = record.walls[anchor]
        let a = atan2(wall.z2 - wall.z1, wall.x2 - wall.x1)
        let b = atan2(target.z2 - target.z1, target.x2 - target.x1)
        let origin = ((wall.x1 + wall.x2) / 2, (wall.z1 + wall.z2) / 2)
        let mid = ((target.x1 + target.x2) / 2, (target.z1 + target.z2) / 2)
        let nx = -sin(b), nz = cos(b)
        let outward = (targetCenter.0 - mid.0) * nx + (targetCenter.1 - mid.1) * nz >= 0 ? -1.0 : 1.0
        let side = (sourceCenter.0 - origin.0) * -sin(a) + (sourceCenter.1 - origin.1) * cos(a)
        let turn = (side >= 0) == (outward >= 0) ? 0.0 : Double.pi
        transformRoom(angle: b - a + turn, from: origin, to: (mid.0 + spacing * nx * outward, mid.1 + spacing * nz * outward))
    }

    private func transformRoom(angle: Double, from: (Double, Double), to: (Double, Double)) {
        guard let rooms = record.rooms, rooms.indices.contains(roomIndex) else { return }
        let room = rooms[roomIndex], range = room.wallStart..<(room.wallStart + room.wallCount)
        let localWalls = Array(record.walls[range])
        func point(_ x: Double, _ z: Double) -> (Double, Double) {
            let px = x - from.0, pz = z - from.1
            return (to.0 + px * cos(angle) - pz * sin(angle), to.1 + px * sin(angle) + pz * cos(angle))
        }
        func transform(_ input: SurveyWall) -> SurveyWall {
            let a = point(input.x1, input.z1), b = point(input.x2, input.z2)
            return .init(x1: a.0, z1: a.1, x2: b.0, z2: b.1)
        }
        update { plan in
            for index in range { plan.walls[index] = transform(plan.walls[index]) }
            let exact = room.openingStart.flatMap { start in room.openingCount.map { start..<(start + $0) } }
            for index in plan.openings.indices {
                let opening = plan.openings[index]
                if exact?.contains(index) ?? localWalls.contains(where: { $0.openingInterval(opening) != nil }) {
                    plan.openings[index] = transform(opening)
                }
            }
            for index in (plan.meshes ?? []).indices {
                guard let mesh = plan.meshes?[index], mesh.roomIndex == roomIndex else { continue }
                plan.meshes?[index] = mesh.transformed(from: (from.0, 0, from.1), to: (to.0, 0, to.1), angle: angle)
            }
            for index in (plan.furniture ?? []).indices where plan.furniture?[index].roomIndex == roomIndex {
                let outline = plan.furniture?[index].outline.map(transform) ?? []
                plan.furniture?[index].outline = outline
            }
        }
    }
}
private struct SurveyObjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var group: SurveyObjectGroup
    @State private var fixture: SurveyFixture?
    @State private var room: Int
    @State private var x: String
    @State private var z: String
    @State private var width: String
    @State private var depth: String
    @State private var height: String
    @State private var angle: String
    @State private var problem = ""
    let item: SurveyFurniture
    let rooms: [SurveySpace]
    let save: (SurveyFurniture) -> Void

    init(item: SurveyFurniture, rooms: [SurveySpace], save: @escaping (SurveyFurniture) -> Void) {
        self.item = item; self.rooms = rooms; self.save = save
        _name = State(initialValue: item.name)
        _group = State(initialValue: item.category)
        _fixture = State(initialValue: item.fixture)
        _room = State(initialValue: item.roomIndex)
        let first = item.outline.first
        let count = Double(max(1, item.outline.count))
        _x = State(initialValue: String(item.outline.reduce(0.0) { $0 + $1.x1 } / count))
        _z = State(initialValue: String(item.outline.reduce(0.0) { $0 + $1.z1 } / count))
        _width = State(initialValue: String(first?.length ?? 1))
        _depth = State(initialValue: String(item.outline.dropFirst().first?.length ?? 0.6))
        _height = State(initialValue: item.heightM.map { String($0) } ?? "")
        _angle = State(initialValue: String(first.map { atan2($0.z2 - $0.z1, $0.x2 - $0.x1) * 180 / .pi } ?? 0))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nome", text: $name).accessibilityIdentifier("surveyObjectName")
                Picker("Categoria", selection: $group) {
                    ForEach(SurveyObjectGroup.allCases) { Text($0.title).tag($0) }
                }
                if group == .fixtures {
                    Picker("Modello", selection: $fixture) {
                        Text("Personalizzato").tag(nil as SurveyFixture?)
                        ForEach(SurveyFixture.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    }.onChange(of: fixture) { choice in
                        guard let choice else { return }
                        name = choice.rawValue
                        (width, depth, height) = (String(choice.size.0), String(choice.size.1), String(choice.size.2))
                    }
                }
                if !rooms.isEmpty {
                    Picker("Locale", selection: $room) {
                        ForEach(rooms.indices, id: \.self) { Text(rooms[$0].name).tag($0) }
                    }
                }
                TextField("Posizione X (m)", text: $x).keyboardType(.numbersAndPunctuation)
                TextField("Posizione Y (m)", text: $z).keyboardType(.numbersAndPunctuation)
                TextField("Lunghezza (m)", text: $width).keyboardType(.decimalPad)
                TextField("Larghezza (m)", text: $depth).keyboardType(.decimalPad)
                TextField("Altezza (m)", text: $height).keyboardType(.decimalPad)
                TextField("Rotazione (°)", text: $angle).keyboardType(.numbersAndPunctuation)
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Oggetto in pianta")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Applica", action: confirm).accessibilityIdentifier("applySurveyObject")
                }
            }
        }
    }

    private func confirm() {
        func number(_ value: String) -> Double? {
            Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
                .flatMap { $0.isFinite ? $0 : nil }
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let meters = number(height)
        guard !title.isEmpty, let px = number(x), let pz = number(z), abs(px) <= 10000, abs(pz) <= 10000,
              let w = number(width), let d = number(depth), w <= 100, d <= 100,
              let degrees = number(angle), abs(degrees) <= 360,
              height.isEmpty || meters.map({ (0.03...100).contains($0) }) == true,
              var object = SurveyObjectPlacement.make(id: item.id, name: title, group: group, confidence: item.confidence,
                roomIndex: room, center: .init(x: px, z: pz), width: w, depth: d,
                angle: degrees * .pi / 180, height: meters) else {
            problem = "Controlla nome, coordinate e dimensioni."
            return
        }
        object.fixture = group == .fixtures ? fixture : nil
        object.facePhotos = item.facePhotos
        object.baseM = item.baseM
        save(object)
    }
}

private struct OpeningEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entry: SurveyOpening
    @State private var offset: String
    @State private var width: String
    @State private var height: String
    @State private var sill: String
    @State private var error = ""
    let record: SurveyRecord
    let save: (SurveyOpening) throws -> Void

    init(entry: SurveyOpening, record: SurveyRecord, save: @escaping (SurveyOpening) throws -> Void) {
        self.record = record
        self.save = save
        var value = entry
        value.leaves = value.leafCount
        _entry = State(initialValue: value)
        _offset = State(initialValue: Self.field(entry.offset))
        _width = State(initialValue: Self.field(entry.width))
        _height = State(initialValue: Self.field(entry.height))
        _sill = State(initialValue: Self.field(entry.level))
    }

    private static func field(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
    }

    private var wallLength: Double {
        record.walls.indices.contains(entry.wallIndex) ? record.walls[entry.wallIndex].length : 0
    }

    private var preview: SurveyOpening {
        var value = entry
        value.width = min(8, max(0.1, SurveyRecord.meters(width) ?? entry.width))
        value.height = min(5, max(0.1, SurveyRecord.meters(height) ?? entry.height))
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SurveyOpeningPreview(opening: preview).frame(height: 205)
                        .listRowInsets(EdgeInsets())
                }
                Picker("Parete di destinazione", selection: $entry.wallIndex) {
                    ForEach(record.walls.indices, id: \.self) { index in
                        Text("Parete \(index + 1) · \(SurveyCanvas.measure(record.walls[index].length))").tag(index)
                    }
                }.onChange(of: entry.wallIndex) { _ in
                    offset = Self.field(max(0, min(SurveyRecord.meters(offset) ?? 0,
                        wallLength - (SurveyRecord.meters(width) ?? 0))))
                }
                Picker("Tipo", selection: $entry.kind) {
                    ForEach(SurveyOpeningKind.allCases) { Text($0.rawValue).tag($0) }
                }.onChange(of: entry.kind) { kind in
                    height = kind == .window ? "1,2" : "2,1"
                    sill = kind == .window ? "0,9" : "0"
                }
                dimension("Distanza dall’inizio (m)", value: $offset)
                dimension("Larghezza (m)", value: $width)
                dimension("Altezza (m)", value: $height)
                if entry.kind == .window {
                    dimension("Quota davanzale (m)", value: $sill)
                } else if entry.kind == .french {
                    LabeledContent("Soglia", value: "A quota pavimento (0 m)")
                }
                Stepper("Ante \(entry.leaves)", value: $entry.leaves, in: 1...5)
                if entry.kind == .door || entry.kind == .french {
                    if entry.leaves == 1 { Toggle("Inverti cerniera", isOn: $entry.reverseHinge) }
                    Toggle("Inverti verso di apertura", isOn: $entry.reverseSwing)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Porte e finestre")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", action: confirm) }
            }
        }
    }

    private func confirm() {
        guard let position = SurveyRecord.meters(offset), let w = SurveyRecord.meters(width),
              let h = SurveyRecord.meters(height), let level = entry.kind == .window ? SurveyRecord.meters(sill) : 0,
              position >= 0, w >= 0.1, position + w <= wallLength + 0.0001,
              (0.1...5).contains(h), (0...5).contains(level),
              level + h <= (record.wallHeight(entry.wallIndex) ?? 5) + 0.001 else {
            error = "Controlla che posizione, larghezza, altezza e davanzale rientrino nella parete."
            return
        }
        var value = entry
        value.offset = position
        value.width = w
        value.height = h
        value.sill = level
        do { try save(value) } catch { self.error = error.localizedDescription }
    }

    private func dimension(_ label: String, value: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField("Metri", text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
}

struct SurveySketchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var planName: String
    @State private var roomName: String
    @State private var points: [SurveyPoint] = []
    @State private var rectangle = true
    @State private var orthogonal = true
    @State private var width = "4"
    @State private var depth = "3"
    @State private var zoom = 1.0
    @State private var error = ""
    @State private var measuring: Dimension?
    @State private var photo: PhotosPickerItem?
    @State private var background: UIImage?
    @State private var chooseBackground = false
    @State private var calibrationPoints: [CGPoint] = []
    @State private var reference = ""
    @State private var metersPerImageWidth: Double?
    @StateObject private var disto = DistoConnection()
    let project: String
    let showPlanName: Bool
    let saved: (SurveyRecord) throws -> Void

    private enum Dimension { case width, depth, reference }

    init(project: String, planName: String = "Piano terra", roomName: String,
         showPlanName: Bool, saved: @escaping (SurveyRecord) throws -> Void) {
        self.project = project
        self.showPlanName = showPlanName
        self.saved = saved
        _planName = State(initialValue: planName)
        _roomName = State(initialValue: roomName.isEmpty ? "Locale 1" : roomName)
    }

    private var outline: [SurveyPoint] {
        guard rectangle, let w = number(width), let d = number(depth),
              (0.1...100).contains(w), (0.1...100).contains(d) else { return rectangle ? [] : points }
        return SurveySketch.rectangle(width: w, depth: d)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showPlanName { TextField("Nome del piano", text: $planName).accessibilityIdentifier("sketchPlanName") }
                TextField("Nome del locale", text: $roomName).accessibilityIdentifier("sketchRoomName")
                Picker("Forma", selection: $rectangle) {
                    Text("Rettangolo").tag(true)
                    Text("Forma libera").tag(false)
                }.pickerStyle(.segmented)
                if rectangle {
                    TextField("Larghezza (m)", text: $width).keyboardType(.decimalPad).accessibilityIdentifier("sketchWidth")
                    TextField("Profondità (m)", text: $depth).keyboardType(.decimalPad).accessibilityIdentifier("sketchDepth")
                    distanceMenu
                } else {
                    if background == nil { Toggle("Aggancia a orizzontale e verticale", isOn: $orthogonal) }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Ricalca una planimetria da foto", systemImage: "photo")
                    }.disabled(!points.isEmpty)
                    Button("Importa PDF o immagine da File") { chooseBackground = true }.disabled(!points.isEmpty)
                    if background != nil && metersPerImageWidth == nil {
                        Text("Tocca i due estremi di una misura nota sulla planimetria.")
                        TextField("Distanza reale in metri", text: $reference).keyboardType(.decimalPad)
                        Button("Imposta scala", action: calibrate).disabled(calibrationPoints.count != 2)
                        Button("Leggi distanza con DISTO") { measuring = .reference }
                    }
                }
                canvas
                if !rectangle {
                    HStack {
                        Button("Annulla ultimo punto") {
                            if background != nil && metersPerImageWidth == nil {
                                if !calibrationPoints.isEmpty { calibrationPoints.removeLast() }
                            } else if !points.isEmpty { points.removeLast() }
                        }.buttonStyle(.borderless).disabled(points.isEmpty && calibrationPoints.isEmpty)
                        Spacer()
                        Text("\(points.count) angoli")
                    }
                    if background == nil {
                        Stepper("Zoom griglia", value: $zoom, in: 0.5...2, step: 0.25)
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Disegna locale")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aggiungi", action: addRoom).accessibilityIdentifier("saveSketch")
                }
            }
            .onChange(of: photo) { item in
                guard let item else { return }
                Task {
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self),
                              let image = UIImage(data: data), image.size.width > 0 else {
                            throw SurveyError(message: "Immagine non leggibile.")
                        }
                        installBackground(image)
                    } catch { self.error = error.localizedDescription }
                }
            }
            .fileImporter(isPresented: $chooseBackground, allowedContentTypes: [.pdf, .image]) { result in
                do {
                    let file = try result.get()
                    let access = file.startAccessingSecurityScopedResource()
                    defer { if access { file.stopAccessingSecurityScopedResource() } }
                    if file.pathExtension.lowercased() == "pdf",
                       let pdf = PDFDocument(url: file), let page = pdf.page(at: 0) {
                        let bounds = page.bounds(for: .cropBox)
                        let scale = 1600 / max(1, max(bounds.width, bounds.height))
                        installBackground(page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .cropBox))
                    } else if let image = UIImage(contentsOfFile: file.path) {
                        installBackground(image)
                    } else { throw SurveyError(message: "Impossibile leggere il PDF o l’immagine.") }
                } catch { self.error = error.localizedDescription }
            }
            .sheet(isPresented: Binding(get: { measuring != nil }, set: { if !$0 { measuring = nil } })) {
                NavigationStack {
                    Form {
                        DistoControls(connection: disto) { value in
                            switch measuring {
                            case .width: width = String(value)
                            case .depth: depth = String(value)
                            case .reference: reference = String(value)
                            case nil: break
                            }
                            measuring = nil
                        }
                    }.navigationTitle("Misura con DISTO")
                        .toolbar { Button("Chiudi") { measuring = nil } }
                }.onDisappear { disto.stop() }
            }
        }
    }

    private func installBackground(_ image: UIImage) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        background = image
        calibrationPoints = []
        metersPerImageWidth = nil
        points = []
        error = ""
    }

    private var distanceMenu: some View {
        Menu("Misura con DISTO") {
            Button("Larghezza") { measuring = .width }
            Button("Profondità") { measuring = .depth }
        }
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let viewport = SketchViewport(size: proxy.size, outline: rectangle ? outline : [],
                                          zoom: zoom, image: rectangle ? nil : background,
                                          imageWidthMeters: metersPerImageWidth)
            Canvas { context, size in
                if let image = viewport.image {
                    context.draw(Image(uiImage: image), in: viewport.photoRect)
                } else {
                    var grid = Path()
                    let spacing = viewport.unit
                    for x in stride(from: viewport.origin.x.truncatingRemainder(dividingBy: spacing), to: size.width, by: spacing) {
                        grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: viewport.origin.y.truncatingRemainder(dividingBy: spacing), to: size.height, by: spacing) {
                        grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(.gray.opacity(0.25)))
                }
                var perimeter = Path()
                let plotted = outline.map(viewport.project)
                if let first = plotted.first {
                    perimeter.move(to: first)
                    for point in plotted.dropFirst() { perimeter.addLine(to: point) }
                    if plotted.count >= 3 {
                        perimeter.closeSubpath()
                        context.fill(perimeter, with: .color(rekitBlue.opacity(0.15)))
                    }
                    context.stroke(perimeter, with: .color(rekitBlue), lineWidth: 2)
                }
                for mark in plotted + (metersPerImageWidth == nil ? calibrationPoints.map(viewport.imagePoint) : []) {
                    context.fill(Path(ellipseIn: CGRect(x: mark.x - 4, y: mark.y - 4, width: 8, height: 8)),
                                 with: .color(rekitBlue))
                }
            }.background(Color(uiColor: .secondarySystemBackground))
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { addPoint($0.location, viewport: viewport) })
                .accessibilityIdentifier("sketchGrid")
                .accessibilityLabel("Griglia della planimetria")
        }.frame(height: 270)
    }

    private func addPoint(_ location: CGPoint, viewport: SketchViewport) {
        guard !rectangle else { return }
        if viewport.image != nil && metersPerImageWidth == nil {
            guard viewport.photoRect.contains(location) else { return }
            if calibrationPoints.count == 2 { calibrationPoints = [] }
            calibrationPoints.append(viewport.normalizedImage(location))
            return
        }
        if viewport.image != nil && !viewport.photoRect.contains(location) { return }
        var point = viewport.unproject(location)
        if orthogonal, viewport.image == nil {
            point.x = (point.x * 4).rounded() / 4
            point.z = (point.z * 4).rounded() / 4
            if let last = points.last {
                let dx = abs(point.x - last.x), dz = abs(point.z - last.z)
                if min(dx, dz) < max(dx, dz) * 0.18 {
                    if dx < dz { point.x = last.x } else { point.z = last.z }
                }
            }
        }
        guard points.count < 120 else { return }
        if let first = points.first, points.count >= 3, point.distance(to: first) < 0.18 { addRoom(); return }
        if (points.last?.distance(to: point) ?? 1) >= 0.09 { points.append(point); error = "" }
    }

    private func calibrate() {
        guard let image = background, calibrationPoints.count == 2, let distance = number(reference),
              (0.09...100).contains(distance) else { error = "Inserisci la distanza reale tra i due punti."; return }
        let a = calibrationPoints[0], b = calibrationPoints[1]
        let ratio = image.size.height / image.size.width
        let fractionalDistance = hypot(b.x - a.x, (b.y - a.y) * ratio)
        guard fractionalDistance > 0.01 else { error = "Scegli due punti più distanti sulla foto."; return }
        metersPerImageWidth = distance / fractionalDistance
        error = ""
    }

    private func addRoom() {
        let plan = planName.trimmingCharacters(in: .whitespacesAndNewlines)
        let room = roomName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plan.isEmpty, !room.isEmpty else { error = "Inserisci il nome del piano e del locale."; return }
        do {
            let record = try SurveySketch.room(outline, name: room, project: project, planName: plan)
            try saved(record)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func number(_ value: String) -> Double? {
        guard let result = Double(value.replacingOccurrences(of: ",", with: ".")), result.isFinite else { return nil }
        return result
    }
}

private struct SketchViewport {
    let image: UIImage?
    let photoRect: CGRect
    let unit: Double
    let origin: CGPoint

    init(size: CGSize, outline: [SurveyPoint], zoom: Double, image: UIImage?, imageWidthMeters: Double?) {
        self.image = image
        if let image, image.size.width > 0, image.size.height > 0 {
            let scale = min(size.width / image.size.width, size.height / image.size.height)
            let width = image.size.width * scale, height = image.size.height * scale
            photoRect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
            origin = photoRect.origin
            unit = max(0.01, width / (imageWidthMeters ?? 1))
        } else if let end = outline.dropFirst(2).first {
            photoRect = .zero
            unit = max(0.1, min((size.width - 60) / end.x, (size.height - 60) / end.z))
            origin = CGPoint(x: (size.width - end.x * unit) / 2, y: (size.height - end.z * unit) / 2)
        } else {
            photoRect = .zero
            unit = 34 * zoom
            origin = CGPoint(x: size.width / 2, y: size.height / 2)
        }
    }

    func project(_ point: SurveyPoint) -> CGPoint { CGPoint(x: origin.x + point.x * unit, y: origin.y + point.z * unit) }
    func unproject(_ point: CGPoint) -> SurveyPoint { SurveyPoint(x: (point.x - origin.x) / unit, z: (point.y - origin.y) / unit) }
    func normalizedImage(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - photoRect.minX) / photoRect.width, y: (point.y - photoRect.minY) / photoRect.height)
    }
    func imagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: photoRect.minX + point.x * photoRect.width, y: photoRect.minY + point.y * photoRect.height)
    }
}
