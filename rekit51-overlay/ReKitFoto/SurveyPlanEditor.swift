import SwiftUI
import PhotosUI
import UIKit
import PDFKit
import UniformTypeIdentifiers

struct SurveyPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var record: SurveyRecord
    private enum DragMode: String, CaseIterable {
        case dimensions = "Quote", pan = "Vista", walls = "Pareti", openings = "Aperture", furniture = "Arredi", rooms = "Locali"
    }

    @State private var history: [SurveyRecord] = []
    @State private var redoHistory: [SurveyRecord] = []
    @State private var dragMode: DragMode = .dimensions
    @State private var objectEditor: SurveyFurniture?
    @State private var selectedObjects: Set<UUID> = []
    @State private var confirmFurnitureDeletion = false
    private enum WallExtension: String, CaseIterable {
        case straight = "In linea", perpendicular = "A 90°", corner = "A uno spigolo"
    }
    private enum RoomAlignment {
        case reference
        case source(referenceWall: Int, referenceRoom: Int)
    }
    @State private var extendingWall = false
    @State private var wallExtension = WallExtension.perpendicular
    @State private var wallToDelete: Int?
    @State private var drawingWall = false
    @State private var joiningWalls = false
    @State private var firstJoinSide: (wall: Int, point: SurveyPoint)?
    @State private var checkedRoomContours = false
    @State private var newWallStart: SurveyPoint?
    @State private var perpendicularWall = false
    @State private var newWallThickness = "0,11"
    @State private var multiSelect = false
    @State private var previewModel: URL?
    @State private var replaceFurniture = false
    @State private var insertFurniture = false
    @State private var activeRoom: Int?
    @State private var adjacentRoom: Int?
    @State private var roomAlignment: RoomAlignment?
    @State private var showRoomAlignment = false
    @State private var alignmentWall = 0
    @State private var alignmentReference = 0
    @State private var openingToDelete: SurveyOpening?
    @State private var activeWall: Int?
    @State private var editRoom = false
    @State private var roomTitle = ""
    @State private var diagonal: SurveyWall?
    @State private var diagonalValue = ""
    @State private var distoTarget: PlanDistoTarget?
    private enum PlanDistoTarget: String, Identifiable {
        case wall = "Quota parete", opening = "Quota temporanea"
        var id: Self { self }
    }
    @State private var selected = 0
    @State private var measure = ""
    @AppStorage("surveyShowWallAngles") private var showWallAngles = true
    @State private var wallQuote: SurveyWallQuote?
    @State private var wallQuoteValue = ""
    @State private var wallQuoteError = ""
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
    @State private var expandedToolSections: Set<String> = []
    @State private var pendingOpening: SurveyOpening?
    @State private var pendingObject: SurveyFurniture?
    @State private var showWallRescan = false
    @State private var showElevation = false
    @State private var viewportReset = 0
    @AppStorage("surveyShowPlanDimensions") private var showDimensions = true
    @AppStorage("surveyShowPlanDiagonals") private var showDiagonals = true
    @State private var activeOpeningID: UUID?
    @State private var leftOffset = ""
    @State private var rightOffset = ""
    @State private var offsetFromEnd = false
    @FocusState private var offsetFocus: Bool?
    @State private var individualThickness = ""

    @State private var height = ""
    @State private var wallThickness = ""
    @StateObject private var disto: DistoConnection
    private let ownsDisto: Bool
    let save: (SurveyRecord) throws -> Void

    init(initial: SurveyRecord, sharedDisto: DistoConnection? = nil, save: @escaping (SurveyRecord) throws -> Void) {
        _record = State(initialValue: initial.restoringMergedRoomPositions())
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
        ownsDisto = sharedDisto == nil
        self.save = save
    }

    private var typed: [SurveyOpening] { record.specifiedOpenings ?? [] }
    private var activeOpening: SurveyOpening? { typed.first { $0.id == activeOpeningID } }
    private var selectedWall: SurveyWall? {
        record.walls.indices.contains(selected) ? record.walls[selected] : nil
    }

    private var visibleObjects: [SurveyFurniture] {
        let hidden = record.excludedFurniture ?? []
        return (record.furniture ?? []).filter { !hidden.contains($0.id) }
    }

    private var selectedFurniture: [SurveyFurniture] { visibleObjects.filter { selectedObjects.contains($0.id) } }

    private var roomPolygons: [Int: [SurveyPoint]] {
        let faces = record.wallFaces
        return (record.rooms ?? []).enumerated().reduce(into: [:]) { result, pair in
            let (index, room) = pair
            guard room.wallStart >= 0, room.wallStart <= record.walls.count, room.wallCount >= 3,
                  room.wallCount <= record.walls.count - room.wallStart else { return }
            let indices = Array(room.wallStart..<(room.wallStart + room.wallCount))
            let walls = indices.map { record.walls[$0] }
            let polygon = record.mergedRoomPlacementVerified == true && room.method == "roomplan-lidar"
                ? SurveyOutline.scannedRoomCorners(walls, area: room.areaM2)
                : SurveyOutline.corners(walls)
            result[index] = polygon.isEmpty
                ? SurveyOutline.closedCycle(walls: record.walls, required: indices, available: [], faces: faces)?.corners
                : polygon
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Modifica in pianta", selection: $dragMode) {
                    ForEach(DragMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).accessibilityLabel(mode == .pan ? "Panoramica" : mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("surveyDragMode")
                .padding(.horizontal, 10)
                if inlineMeasure, let wall = selectedWall {
                    HStack {
                        Text("Parete \(selected + 1)").font(.subheadline.weight(.semibold))
                        TextField(wall.length.formatted(.number.precision(.fractionLength(2))), text: $measure)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .focused($measureFocused).accessibilityLabel("Lunghezza parete in metri")
                            .onSubmit(saveInlineMeasure)
                        Text("m").foregroundStyle(.secondary)
                        Button { measureFocused = false; distoTarget = .wall } label: {
                            Image(systemName: "ruler").accessibilityLabel("Misura parete con DISTO")
                        }
                        Button("Applica", action: saveInlineMeasure).disabled(measure.isEmpty)
                        Button { openWallOptions() } label: {
                            Image(systemName: "rectangle.split.3x1").accessibilityLabel("Spessore parete")
                        }
                        Button { inlineMeasure = false; measureFocused = false } label: {
                            Image(systemName: "xmark.circle.fill").accessibilityLabel("Chiudi modifica quota")
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                }
                if let entry = activeOpening {
                    temporaryOffsets(entry)
                }
                if joiningWalls {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rifila o estendi ad angolo").font(.subheadline.weight(.semibold))
                            Text(firstJoinSide == nil ? "Tocca la parte da conservare sulla prima parete."
                                 : "Tocca la parte da conservare sulla seconda parete.").font(.footnote)
                        }
                        Spacer()
                        Button("Annulla", action: cancelWallDrawing)
                    }.padding(.horizontal, 10).padding(.vertical, 4)
                }
                if drawingWall {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                if extendingWall { Text("Estendi da uno spigolo").font(.subheadline.weight(.semibold)) }
                                Text(wallDrawingPrompt).font(.footnote)
                            }
                            Spacer()
                            Button("Annulla", action: cancelWallDrawing)
                        }
                        if extendingWall {
                            Picker("Tipo di estensione", selection: $wallExtension) {
                                ForEach(WallExtension.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.segmented)
                        } else {
                            Toggle("Perpendicolare alla parete \(selected + 1)", isOn: $perpendicularWall)
                                .onChange(of: perpendicularWall) { _ in newWallStart = nil }
                            DistoDistanceField(title: "Spessore parete (m)", text: $newWallThickness, connection: disto,
                                               identifier: "surveyNewWallThickness")
                        }
                    }.padding(.horizontal, 10).padding(.vertical, 4)
                }
                planCanvas
                if dragMode == .furniture || !selectedFurniture.isEmpty { furnitureActions }
                if dragMode == .rooms {
                    roomPlacementControls
                } else if let activeRoom, let rooms = record.rooms, rooms.indices.contains(activeRoom) {
                    Button {
                        roomIndex = activeRoom
                        roomTitle = rooms[activeRoom].name
                        editRoom = true
                    } label: { Label(rooms[activeRoom].name, systemImage: "pencil") }
                        .buttonStyle(.bordered).padding(.top, 6)
                }
                if selectedWall != nil {
                    HStack {
                        Button {
                            openWallOptions()
                        } label: {
                            Label("Parete \(selected + 1)", systemImage: "ruler")
                        }.accessibilityIdentifier("selectedWallOptions").buttonStyle(.bordered)
                        Button {
                            showElevation = true
                        } label: {
                            Label("Prospetto", systemImage: "rectangle.portrait")
                        }.buttonStyle(.bordered)
                        Spacer(minLength: 0)
                        Menu {
                            Toggle("Mostra quote angolari", isOn: $showWallAngles)
                            Toggle("Mostra quote", isOn: $showDimensions)
                            Toggle("Mostra diagonali", isOn: $showDiagonals).disabled(!showDimensions)
                        } label: {
                            Image(systemName: "ruler").accessibilityLabel("Visibilità delle quote")
                        }.buttonStyle(.bordered)
                        Button { viewportReset += 1 } label: {
                            Image(systemName: "viewfinder").accessibilityLabel("Inquadra pianta")
                        }.buttonStyle(.bordered)
                        Menu {
                            Button(action: beginWallDrawing) {
                                Label("Disegna parete", systemImage: "line.diagonal")
                            }.accessibilityIdentifier("surveyDrawWall")
                            Button(action: startOpening) {
                                Label("Porta, finestra o portafinestra", systemImage: "door.left.hand.open")
                            }
                            Button { insertFurniture = true } label: {
                                Label("Libreria oggetti 3D", systemImage: "books.vertical")
                            }.accessibilityIdentifier("openFurnitureCatalog")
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
                SurveyElevationView(record: record, initialWall: selected, showPhotos: true, savePhoto: { index, photo in
                    update(clearMerged: false) {
                        if $0.wallPhotos == nil { $0.wallPhotos = [:] }
                        $0.wallPhotos?[index] = photo
                    }
                }, saveGeometry: { updated in update(clearMerged: false) { $0 = updated } }, sharedDisto: disto)
            }
            .alert("Modifica rilievo", isPresented: Binding(get: { !error.isEmpty && !directMeasure && !showTools && wallQuote == nil },
                                                            set: { if !$0 { error = "" } })) {
                Button("OK") { error = "" }
            } message: { Text(error) }
            .navigationTitle("Modifica rilievo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Salva") {
                        do { try save(record); dismiss() } catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("saveSurveyPlan")
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { stepHistory(back: true) } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }.accessibilityLabel("Annulla modifica").accessibilityIdentifier("surveyUndo")
                        .disabled(history.isEmpty)
                    Button { stepHistory(back: false) } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }.accessibilityLabel("Ripristina modifica").accessibilityIdentifier("surveyRedo")
                        .disabled(redoHistory.isEmpty)
                    Spacer()
                }
            }
            .onAppear {
                guard !checkedRoomContours else { return }
                checkedRoomContours = true
                var repaired = record
                var changed = false
                while recoverClosedRooms(&repaired) != nil { changed = true }
                if changed { update(clearMerged: false) { $0 = repaired } }
            }
            .onChange(of: dragMode) { _ in
                cancelWallDrawing()
                roomAlignment = nil
                activeOpeningID = nil
                activeWall = nil
                activeRoom = nil
                inlineMeasure = false
                measureFocused = false
            }
            .sheet(isPresented: Binding(get: { diagonal != nil }, set: { if !$0 { diagonal = nil } })) {
                NavigationStack {
                    Form {
                        DistoDistanceField(title: "Nuova misura (m)", text: $diagonalValue, connection: disto)
                        Text("Viene spostato il vertice finale della diagonale.").font(.footnote)
                    }.navigationTitle("Quota diagonale")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Annulla") { diagonal = nil } }
                            ToolbarItem(placement: .confirmationAction) { Button("Applica", action: applyDiagonal) }
                        }
                }.presentationDetents([.medium, .large])
            }
            .confirmationDialog("Eliminare gli arredi selezionati?", isPresented: $confirmFurnitureDeletion,
                                titleVisibility: .visible) {
                Button(selectedFurniture.count == 1 ? "Elimina mobile" : "Elimina arredi", role: .destructive) {
                    deleteObjects(Set(selectedFurniture.map(\.id)))
                }
            }
            .sheet(isPresented: $showRoomAlignment) { roomAlignmentForm }
            .confirmationDialog("Eliminare questa apertura?", isPresented: Binding(
                get: { openingToDelete != nil }, set: { if !$0 { openingToDelete = nil } }),
                titleVisibility: .visible, presenting: openingToDelete) { entry in
                    Button("Elimina " + entry.kind.rawValue.lowercased(), role: .destructive) {
                        deleteOpenings([entry.id])
                        openingToDelete = nil
                    }
            }
            .sheet(item: $wallQuote) { quote in
                NavigationStack {
                    Form {
                        LabeledContent(dragMode == .rooms ? "Parete del locale da spostare" : "Parete da modificare",
                                       value: String(quote.wall + 1))
                        if dragMode == .rooms {
                            Text("La quota sposta l’intero locale.").font(.footnote).foregroundStyle(.secondary)
                        }
                        LabeledContent("Parete di riferimento", value: String(quote.reference + 1))
                        if quote.kind == .angle {
                            TextField("Angolo (°)", text: $wallQuoteValue).keyboardType(.decimalPad)
                        } else {
                            DistoDistanceField(title: "Distanza (m)", text: $wallQuoteValue, connection: disto)
                        }
                        if !wallQuoteError.isEmpty { Text(wallQuoteError).foregroundStyle(.red) }
                    }
                    .navigationTitle(quote.kind == .angle ? "Quota angolare" : "Quota temporanea")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Annulla") { wallQuote = nil } }
                        ToolbarItem(placement: .confirmationAction) { Button("Applica") { applyWallQuote(quote) } }
                    }
                }.presentationDetents([.medium, .large])
            }
            .sheet(item: $distoTarget) { target in
                NavigationStack {
                    Form {
                        if target == .opening {
                            Picker("Riferimento", selection: $offsetFromEnd) {
                                Text("Inizio parete").tag(false)
                                Text("Fine parete").tag(true)
                            }
                        }
                        DistoControls(connection: disto, fillsAutomatically: true) { value in
                            switch target {
                            case .wall: measure = String(value)
                            case .opening:
                                if offsetFromEnd { rightOffset = String(value) }
                                else { leftOffset = String(value) }
                            }
                            distoTarget = nil
                        }
                    }.navigationTitle(target.rawValue)
                        .toolbar { Button("Chiudi") { distoTarget = nil } }
                }.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: Binding(get: { previewModel != nil }, set: { if !$0 { previewModel = nil } })) {
                if let previewModel { SurveyImportedPreview(url: previewModel).padding().presentationDetents([.medium, .large]) }
            }
            .sheet(isPresented: $replaceFurniture) { furnitureCatalog }
            .sheet(isPresented: $insertFurniture) {
                SurveyCatalogView(title: "Inserisci oggetto 3D") { model in
                    let rooms = record.rooms ?? []
                    let room = rooms.indices.contains(roomIndex) ? roomIndex : 0
                    let center = rooms.indices.contains(room) ? rooms[room].center(in: record.walls) : nil
                    guard let item = model.make(room: room, center: .init(x: center?.0 ?? 0, z: center?.1 ?? 0)) else { return }
                    update(clearMerged: false) { $0.furniture = ($0.furniture ?? []) + [item] }
                    selectedObjects = [item.id]
                    insertFurniture = false
                }
            }
            .sheet(isPresented: $editRoom) {
                NavigationStack {
                    Form {
                        TextField("Nome locale", text: $roomTitle)
                        Button("Salva nome") {
                            let name = roomTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            update(clearMerged: false) { $0.rooms?[roomIndex].name = name }
                            editRoom = false
                        }
                        roomsSection
                    }
                    .navigationTitle("Modifica locale")
                    .toolbar { Button("Chiudi") { editRoom = false } }
                }
            }
            .onDisappear { if ownsDisto { disto.stop() } }
            .sheet(isPresented: $directMeasure, onDismiss: {
                opening = pendingOpening
                pendingOpening = nil
            }) {
                NavigationStack {
                    Form {
                        if let selectedWall {
                            LabeledContent("Misura attuale", value: selectedWall.length.formatted(.number.precision(.fractionLength(3))) + " m")
                        }
                            Button { showWallRescan = true } label: {
                                Label("Riscansiona parete", systemImage: "viewfinder")
                            }.accessibilityIdentifier("rescanSelectedWall")
                        DistoDistanceField(title: "Nuova lunghezza in metri", text: $measure, connection: disto,
                                           identifier: "wallOptionsLength")
                        DistoDistanceField(title: "Spessore parete (m)", text: $individualThickness, connection: disto)
                        Button("Applica spessore", action: applyWallThickness).disabled(individualThickness.isEmpty)
                        Button("Applica quota") {
                            applyLength()
                            if error.isEmpty { directMeasure = false }
                        }.disabled(measure.isEmpty).accessibilityIdentifier("wallOptionsApply")
                        DistoDistanceField(title: "Spostamento perpendicolare (m)", text: $wallOffset,
                                           connection: disto, signed: true)
                        Button(action: moveWall) {
                            SurveyEditGlyph.move.icon()
                        }
                        .buttonStyle(SurveyEditButtonStyle(title: "Sposta parete con aperture", fillsRow: true))
                        .accessibilityLabel("Sposta parete con aperture")
                        .disabled(wallOffset.isEmpty)
                        Button {
                            beginWallDrawing()
                            drawingWall = false
                            joiningWalls = true
                            firstJoinSide = nil
                            directMeasure = false
                        } label: {
                            SurveyEditGlyph.corner.icon()
                        }
                        .buttonStyle(SurveyEditButtonStyle(title: "Rifila o estendi ad angolo", fillsRow: true))
                        .accessibilityLabel("Rifila o estendi ad angolo")
                        Button {
                            beginWallDrawing()
                            extendingWall = true
                            wallExtension = .perpendicular
                            directMeasure = false
                        } label: {
                            SurveyEditGlyph.extend.icon()
                        }
                        .buttonStyle(SurveyEditButtonStyle(title: "Estendi da uno spigolo", fillsRow: true))
                        .accessibilityLabel("Estendi da uno spigolo")
                        Button("Elimina parete", role: .destructive) { wallToDelete = selected }
                            .disabled(record.walls.count <= 1)
                            .confirmationDialog("Eliminare la parete e le sue aperture?", isPresented: Binding(
                                get: { wallToDelete != nil }, set: { if !$0 { wallToDelete = nil } }),
                                titleVisibility: .visible, presenting: wallToDelete) { index in
                                    Button("Elimina parete", role: .destructive) {
                                        deleteWall(index)
                                        wallToDelete = nil
                                        directMeasure = false
                                    }
                                } message: { _ in
                                    Text("Se la parete chiude il locale, il suo contorno verrà aperto.")
                                }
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
                .fullScreenCover(isPresented: $showWallRescan) {
                    if let wall = selectedWall {
                        SurveyWallRescan(wallNumber: selected + 1, previousLength: wall.length,
                                         previousHeight: record.wallHeight(selected), apply: applyWallRescan)
                    }
                }
            }
            .sheet(item: $opening) { entry in
                OpeningEditor(entry: entry, record: record, sharedDisto: disto) { value in
                    try addOpening(value)
                    opening = nil
                }
            }
            .sheet(item: $objectEditor) { entry in
                SurveyObjectEditor(item: entry, rooms: record.rooms ?? [], sharedDisto: disto) { value in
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

    private var planCanvas: some View {
        let presentation = record.wallPresentation
        let symbols = presentation.entries.compactMap { $0.symbol(in: record.walls) }.flatMap(\.geometry)
        let canvas = SurveyCanvas(walls: record.walls, openings: presentation.openings, furniture: visibleObjects,
                     reference: activeWall ?? (inlineMeasure ? selected : nil),
                     openingSymbols: symbols, draggingWalls: activeRoom == nil ? nil : activeRange,
                     onElementDrag: dragElement, dragAllowed: canDrag, targetPicked: pick,
                     prioritize: targetPriority, roomPolygons: roomPolygons,
                     roomLabels: Dictionary(uniqueKeysWithValues: (record.rooms ?? []).enumerated().map { ($0.offset, $0.element.name) }),
                     selectedRoom: activeRoom, selectedObjects: selectedObjects, wallFaces: presentation.faces,
                     wallPresentation: presentation,
                     interactiveViewport: true, viewportReset: viewportReset, showDimensions: showDimensions,
                     diagonalLines: showDimensions && showDiagonals ? record.diagonalDimensions : [],
                     selectableOpenings: typed, activeOpening: activeOpening,
                     offsetPicked: { right in if dragMode != .pan { offsetFromEnd = right; offsetFocus = right } },
                     wallQuotes: wallQuotes, wallQuotePicked: openWallQuote,
                     openingWidthPicked: { if dragMode != .pan { opening = $0 } },
                     dimensionOffsets: record.dimensionOffsets ?? [:],
                     dimensionMoved: dragMode == .dimensions && !drawingWall && !joiningWalls ? moveDimension : nil,
                     rotationCenter: roomRotationCenter,
                     roomRotated: rotateActiveRoom,
                     preservesRoomViewport: dragMode == .rooms,
                     roomPressEnabled: dragMode == .rooms && roomAlignment == nil && !drawingWall && !joiningWalls,
                     alignmentWalls: roomAlignmentWalls,
                     alignmentSelection: roomAlignmentReference,
                     alignmentWallPicked: pickRoomAlignmentWall,
                     wallSnapPoints: drawingWall ? wallSnapPoints : nil,
                     wallSketchStart: newWallStart,
                     wallSketchFreeEnd: newWallStart != nil && (extendingWall ? wallExtension != .corner : perpendicularWall),
                     wallSketchPicked: pickWallSketchPoint,
                     wallJoinPicked: joiningWalls ? pickJoinSide : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .accessibilityElement(children: .contain).accessibilityIdentifier("surveyEditorCanvas")
        #if DEBUG && targetEnvironment(simulator)
        let doors = presentation.entries.filter { $0.kind.isDoor }.count
        let hidden = record.walls.indices.filter { !presentation.hasVisibleSpan($0) }.count
        let registered = presentation.shared.filter(\.coincident).count
        return canvas.accessibilityValue("\(hidden) pareti nascoste, \(doors) porte, \(registered) muri coincidenti")
        #else
        return canvas
        #endif
    }

    private func moveDimension(_ key: String, _ offset: Double) {
        update(clearMerged: false) {
            if $0.dimensionOffsets == nil { $0.dimensionOffsets = [:] }
            $0.dimensionOffsets?[key] = offset
        }
    }

    private var wallQuotes: [SurveyWallQuote] {
        guard dragMode != .pan, !drawingWall, !joiningWalls, roomAlignment == nil else { return [] }
        if dragMode == .rooms {
            guard let center = roomRotationCenter, let moving = activeRange,
                  let fixed = wallRange(for: adjacentRoom) else { return [] }
            return moving.flatMap { index in
                SurveyWallQuote.distances(walls: record.walls, selected: index, range: fixed, movingRoomCenter: center)
            }
        }
        var quotes = showWallAngles
            ? SurveyWallQuote.angles(walls: record.walls, sections: record.wallSections, selected: nil, faces: record.wallFaces) : []
        if let activeWall, record.walls.indices.contains(activeWall) {
            if showWallAngles {
                quotes.removeAll { $0.wall == activeWall || $0.reference == activeWall }
                quotes += SurveyWallQuote.angles(walls: record.walls, sections: record.wallSections, selected: activeWall, faces: record.wallFaces)
            }
            quotes += SurveyWallQuote.distances(walls: record.walls, selected: activeWall, range: record.walls.indices)
        }
        return quotes
    }

    private func openWallQuote(_ quote: SurveyWallQuote) {
        if dragMode != .rooms { pickWall(quote.wall) }
        inlineMeasure = false
        measureFocused = false
        wallQuoteValue = quote.value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
        wallQuoteError = ""
        wallQuote = quote
    }

    private func applyWallQuote(_ quote: SurveyWallQuote) {
        let allowed = quote.kind == .angle ? 1.0...359.0 : (dragMode == .rooms ? 0.0...100.0 : 0.09...100.0)
        guard let value = number(wallQuoteValue), allowed.contains(value),
              record.walls.indices.contains(quote.wall) else {
            wallQuoteError = quote.kind == .angle ? "Inserisci un angolo tra 1° e 359°."
                : (dragMode == .rooms ? "Inserisci una distanza tra 0 e 100 m." : "Inserisci una distanza tra 0,09 e 100 m.")
            return
        }
        selected = quote.wall
        let wall = record.walls[selected]
        if abs(value - quote.value) < 0.0001 { wallQuote = nil; return }
        if dragMode == .rooms, quote.kind == .distance {
            guard activeRange?.contains(quote.wall) == true, wall.length > 0.09 else { return }
            let shift = (quote.value - value) * quote.direction
            let dx = -(wall.z2 - wall.z1) / wall.length * shift
            let dz = (wall.x2 - wall.x1) / wall.length * shift
            transformRoom(angle: 0, from: (0, 0), to: (dx, dz))
            wallQuote = nil
            return
        }
        let changed: Bool
        switch quote.kind {
        case .angle:
            let first = SurveyPoint(x: wall.x1, z: wall.z1)
            let last = SurveyPoint(x: wall.x2, z: wall.z2)
            let moving = first.distance(to: quote.pivot) < last.distance(to: quote.pivot) ? last : first
            let angle = (value - quote.value) * quote.direction * .pi / 180
            let x = moving.x - quote.pivot.x, z = moving.z - quote.pivot.z
            let destination = SurveyPoint(x: quote.pivot.x + x * cos(angle) - z * sin(angle),
                                          z: quote.pivot.z + x * sin(angle) + z * cos(angle))
            changed = moveEndpoint(wall, deltaX: 0, deltaZ: 0, endpoint: moving,
                                   destinations: [(moving, destination)])
        case .distance:
            changed = shiftWall(wall, by: (quote.value - value) * quote.direction)
        }
        if changed { wallQuote = nil }
        else {
            wallQuoteError = error.isEmpty
                ? (quote.kind == .angle ? "L’angolo non è applicabile al contorno." : "Sposta la parete da 0,005 a 5 m per modifica.")
                : error
            error = ""
        }
    }

    private var targetPriority: SurveyCanvas.Target.Kind {
        switch dragMode {
        case .dimensions, .pan: return .dimension
        case .walls: return .wall
        case .openings: return .opening
        case .furniture: return .furniture
        case .rooms: return .room
        }
    }

    private func pick(_ target: SurveyCanvas.Target) {
        guard dragMode != .pan else { return }
        if !multiSelect { selectedObjects.removeAll() }
        activeWall = nil
        activeOpeningID = nil
        if target.kind != .room { activeRoom = nil }
        inlineMeasure = false
        measureFocused = false
        switch target {
        case .dimension(let index):
            pickWall(index)
            inlineMeasure = true
            measureFocused = true
        case .diagonal(let line):
            diagonalValue = line.length.formatted(.number.grouping(.never).precision(.fractionLength(3)))
            diagonal = line
        case .wall(let index):
            pickWall(index)
        case .opening(let entry):
            pickOpening(entry)
        case .furniture(let item):
            if multiSelect, selectedObjects.contains(item.id) { selectedObjects.remove(item.id) }
            else { selectedObjects.insert(item.id) }
        case .room(let index):
            selectMovingRoom(index)
        }
    }

    private func canDrag(_ target: SurveyCanvas.Target) -> Bool {
        guard dragMode != .pan, !drawingWall, !joiningWalls else { return false }
        switch target {
        case .wall(let index): return dragMode == .walls || (dragMode != .rooms && activeWall == index)
        case .opening(let entry): return dragMode == .openings || (dragMode != .rooms && activeOpeningID == entry.id)
        case .furniture(let item): return dragMode == .furniture || (dragMode != .rooms && selectedObjects.contains(item.id))
        case .room(let index): return dragMode == .rooms || activeRoom == index
        case .dimension, .diagonal: return false
        }
    }

    private func applyDiagonal() {
        guard let line = diagonal else { return }
        diagonal = nil
        guard let new = number(diagonalValue), (0.05...500).contains(new), line.length > 0.001,
              let section = record.wallSections.first(where: { range in
                  let vertices = SurveyOutline.corners(Array(record.walls[range]))
                  return [SurveyPoint(x: line.x1, z: line.z1), SurveyPoint(x: line.x2, z: line.z2)].allSatisfy { end in
                      vertices.contains { $0.distance(to: end) < 0.08 }
                  }
              }) ?? (record.wallSections.isEmpty ? record.walls.indices : nil),
              let index = section.first else {
            error = "La quota diagonale richiede una misura valida e due vertici del locale."
            return
        }
        selected = index
        let factor = new / line.length - 1
        _ = moveEndpoint(line, deltaX: (line.x2 - line.x1) * factor, deltaZ: (line.z2 - line.z1) * factor)
    }

    private var furnitureActions: some View {
        HStack(spacing: 8) {
            Button {
                multiSelect.toggle()
                if !multiSelect { selectedObjects = Set(selectedFurniture.prefix(1).map(\.id)) }
            } label: {
                Image(systemName: multiSelect ? "checkmark.circle.fill" : "checkmark.circle")
                    .accessibilityLabel("Selezione multipla")
            }.accessibilityIdentifier("surveyMultiSelect")
            if !selectedFurniture.isEmpty {
                Text(selectedFurniture.count == 1 ? selectedFurniture[0].name : "\(selectedFurniture.count) arredi")
                    .lineLimit(1).font(.subheadline)
                Spacer(minLength: 0)
                Button { replaceFurniture = true } label: {
                    Label("Sostituisci", systemImage: "books.vertical")
                }.accessibilityIdentifier("surveyReplaceFurniture")
                if let id = selectedFurniture.count == 1 ? selectedFurniture.first?.modelFileID : nil,
                   let url = SurveyImportedModel.file(for: id) {
                    Button { previewModel = url } label: {
                        Image(systemName: "cube").accessibilityLabel("Anteprima modello 3D")
                    }
                }
                Button(role: .destructive) { confirmFurnitureDeletion = true } label: {
                    Image(systemName: "trash").accessibilityLabel("Elimina arredi selezionati")
                }.accessibilityIdentifier("surveyDeleteSelectedFurniture")
                Menu {
                    if let item = selectedFurniture.first, selectedFurniture.count == 1 {
                        Button("Modifica misure e posizione") { objectEditor = item }
                        Button("Appoggia al pavimento") {
                            changeFurniture { value in
                                var grounded = value
                                grounded.baseM = 0
                                return grounded
                            }
                        }
                    }
                    Button("Ruota di 90°") { changeFurniture { $0.rotated(by: .pi / 2) } }
                    Button("Specchia / inverti penisola") {
                        changeFurniture { item in
                            var item = item
                            item.mirrored = item.mirrored != true
                            return item
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Modifica arredi")
                }.accessibilityIdentifier("surveyFurnitureActions")
            } else {
                Button { insertFurniture = true } label: { Label("Libreria 3D", systemImage: "books.vertical") }
                Spacer(minLength: 0)
            }
        }.buttonStyle(.bordered).padding(.horizontal, 10).padding(.top, 6)
    }

    private var furnitureCatalog: some View {
        SurveyCatalogView(title: "Sostituisci con un oggetto 3D", choose: replaceSelected)
    }

    private func changeFurniture(_ transform: (SurveyFurniture) -> SurveyFurniture) {
        let ids = selectedObjects
        update(clearMerged: false) { plan in
            plan.furniture = plan.furniture?.map { ids.contains($0.id) ? transform($0) : $0 }
        }
    }

    private func replaceSelected(with model: SurveyCatalogChoice) {
        let originals = selectedFurniture
        guard let first = originals.first else { return }
        guard originals.allSatisfy({ $0.roomIndex == first.roomIndex }) else {
            replaceFurniture = false
            error = "Seleziona arredi dello stesso locale per sostituirli con un unico modello."
            return
        }
        let anchor = originals.first { ($0.libraryModel ?? SurveyFurnitureModel.match($0.name)) == .sofa } ?? first
        guard var item = model.make(room: anchor.roomIndex, center: anchor.center, angle: anchor.angle) else { return }
        item.baseM = 0
        let ids = selectedObjects
        update(clearMerged: false) { plan in
            plan.furniture = (plan.furniture ?? []).filter { !ids.contains($0.id) } + [item]
            plan.excludedFurniture?.subtract(ids)
        }
        selectedObjects = [item.id]
        multiSelect = false
        replaceFurniture = false
    }

    private func pickWall(_ index: Int) {
        selected = index
        activeOpeningID = nil
        measure = ""
        error = ""
        activeWall = index
        endRotation = ""
        wallOffset = ""
        cornerX = ""
        cornerZ = ""
    }

    private func openWallOptions() {
        activeWall = selected
        measure = ""
        error = ""
        individualThickness = record.wallDepth(selected).formatted(.number.grouping(.never).precision(.fractionLength(2...3)))
        inlineMeasure = false
        measureFocused = false
        directMeasure = true
    }

    private func applyWallThickness() {
        guard record.walls.indices.contains(selected),
              let value = number(individualThickness), (0.02...2).contains(value) else {
            error = "Inserisci uno spessore tra 0,02 e 2 m."
            return
        }
        let presentation = record.wallPresentation
        let face = presentation.faces[selected]
        let exactLinks = presentation.shared.filter { !$0.coincident }
        let linked = exactLinks.compactMap { $0.other(than: selected) }
        let sharedFaces = presentation.shared.compactMap { $0.other(than: selected) }
        func setDepths(_ plan: inout SurveyRecord) {
            if plan.wallThicknesses == nil { plan.wallThicknesses = [:] }
            for index in [selected] + sharedFaces { plan.wallThicknesses?[index] = value }
        }
        if linked.isEmpty {
            update(clearMerged: false, setDepths)
        } else {
            let rooms = record.rooms ?? []
            func owner(_ wall: Int) -> Int? {
                rooms.indices.first { wallRange(for: $0)?.contains(wall) == true }
            }
            guard let fixed = owner(selected) else { return }
            var moving = Set(linked.compactMap(owner))
            let adjoining = exactLinks.filter { $0.other(than: selected) == nil }
            var count = 0
            while moving.count != count {
                count = moving.count
                for link in adjoining {
                    if let a = owner(link.first), let b = owner(link.second) {
                        if moving.contains(a) { moving.insert(b) }
                        if moving.contains(b) { moving.insert(a) }
                    }
                }
            }
            guard !moving.contains(fixed) else {
                error = "Questi locali sono collegati anche da un altro muro. Separa prima quel collegamento."
                return
            }
            let difference = value - face.depth
            if abs(difference) < 0.000001 { directMeasure = false; return }
            transformRooms(moving.sorted(), angle: 0, from: (0, 0),
                           to: (face.outward.x * difference, face.outward.z * difference), changes: setDepths)
        }
        directMeasure = false
    }

    private func pickOpening(_ entry: SurveyOpening) {
        guard record.walls.indices.contains(entry.wallIndex) else { return }
        selected = entry.wallIndex
        inlineMeasure = false
        measureFocused = false
        activeOpeningID = entry.id
        offsetFromEnd = false
        let formatting = FloatingPointFormatStyle<Double>().grouping(.never).precision(.fractionLength(2...3))
        leftOffset = entry.offset.formatted(formatting)
        rightOffset = max(0, record.walls[entry.wallIndex].length - entry.offset - entry.width).formatted(formatting)
    }

    private func temporaryOffsets(_ entry: SurveyOpening) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(entry.kind.rawValue).font(.subheadline.weight(.semibold))
                Spacer()
                Button("Misure") { opening = entry }
                Button(role: .destructive) { openingToDelete = entry } label: {
                    Image(systemName: "trash").accessibilityLabel("Elimina apertura")
                }
                Button { offsetFocus = nil; distoTarget = .opening } label: {
                    Image(systemName: "ruler").accessibilityLabel("Quota temporanea con DISTO")
                }
                Button { activeOpeningID = nil; offsetFocus = nil } label: {
                    Image(systemName: "xmark.circle.fill").accessibilityLabel("Chiudi quote temporanee")
                }
            }
            HStack {
                temporaryField("Inizio parete", value: $leftOffset, right: false)
                temporaryField("Fine parete", value: $rightOffset, right: true)
                Button("Applica") { moveSelectedOpening(entry) }.buttonStyle(.borderedProminent)
            }
        }.padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func temporaryField(_ title: String, value: Binding<String>, right: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title + " (m)").font(.caption)
            TextField(title, text: Binding(get: { value.wrappedValue }, set: {
                value.wrappedValue = $0
                offsetFromEnd = right
            })).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($offsetFocus, equals: right)
        }
    }

    private func moveSelectedOpening(_ entry: SurveyOpening) {
        guard let distance = number(offsetFromEnd ? rightOffset : leftOffset), distance >= 0 else {
            error = "Inserisci una distanza valida."
            return
        }
        let offset = offsetFromEnd ? record.walls[entry.wallIndex].length - entry.width - distance : distance
        guard offset >= -0.0001 else { error = "L’apertura esce dalla parete."; return }
        var moved = entry
        moved.offset = max(0, offset)
        do {
            try addOpening(moved)
            pickOpening(moved)
            offsetFocus = nil
        } catch { self.error = error.localizedDescription }
    }

    private func toolSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        let expanded = expandedToolSections.contains(title)
        return Section {
            if expanded { content() }
        } header: {
            Button {
                if expanded { expandedToolSections.remove(title) }
                else { expandedToolSections.insert(title) }
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Image(systemName: expanded ? "minus.circle" : "plus.circle")
                        .imageScale(.large)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Espanso" : "Chiuso")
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
            } else if dragMode == .pan {
                Text("Trascina per spostare la vista della planimetria.").font(.footnote).foregroundStyle(.secondary)
            } else if dragMode != .dimensions {
                Text("Trascina in pianta l’elemento da spostare. Le aperture si agganciano alle pareti.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !record.walls.isEmpty {
                toolSection("Quote DISTO") {
                    Picker("Parete", selection: $selected) {
                        ForEach(record.walls.indices, id: \.self) { index in
                            Text("Parete \(index + 1) · \(record.walls[index].length.formatted(.number.precision(.fractionLength(2)))) m").tag(index)
                        }
                    }
                    DistoDistanceField(title: "Nuova lunghezza in metri", text: $measure, connection: disto,
                                       identifier: "surveyWallLength")
                    Button("Applica alla parete", action: applyLength).accessibilityIdentifier("surveyApplyWallLength").disabled(measure.isEmpty)
                }
                toolSection("Spostamento parete") {
                    DistoDistanceField(title: "Spostamento perpendicolare (m)", text: $wallOffset, connection: disto, signed: true)
                        .accessibilityIdentifier("surveyWallOffset")
                    Button("Sposta parete con aperture", action: moveWall).disabled(wallOffset.isEmpty)
                }
                toolSection("Angoli e spigoli") {
                    TextField("Ruota la parete attorno all’inizio (°)", text: $endRotation).keyboardType(.numbersAndPunctuation)
                    Button("Applica angolo", action: applyAngle).disabled(endRotation.isEmpty)
                    DistoDistanceField(title: "Sposta lo spigolo finale su X (m)", text: $cornerX, connection: disto, signed: true)
                    DistoDistanceField(title: "Sposta lo spigolo finale su Y (m)", text: $cornerZ, connection: disto, signed: true)
                    Button("Sposta spigolo", action: moveCorner).disabled(cornerX.isEmpty && cornerZ.isEmpty)
                }
                toolSection("Porte e finestre") {
                    let hiddenIDs = Set(record.wallPresentation.doorCopies.values.flatMap { $0 })
                    let visibleOpenings = typed.filter { !hiddenIDs.contains($0.id) }
                    Button("Aggiungi apertura sulla parete \(selected + 1)") {
                        pendingOpening = newOpening
                        showTools = false
                    }
                    ForEach(visibleOpenings) { item in
                        Button { pendingOpening = item; showTools = false } label: {
                            LabeledContent("Sposta o modifica " + item.kind.rawValue.lowercased(), value: "Parete \(item.wallIndex + 1) · \(item.width.formatted(.number.precision(.fractionLength(2)))) m")
                        }
                    }.onDelete { offsets in
                        deleteOpenings(Set(offsets.map { visibleOpenings[$0].id }))
                    }
                }
                toolSection("Arredi, sanitari ed elettrodomestici") {
                    Button("Aggiungi oggetto") { pendingObject = newObject(nil); showTools = false }
                        .accessibilityIdentifier("addSurveyObject")
                    ForEach(record.furniture ?? []) { item in
                        Button { pendingObject = item; showTools = false } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(item.name, systemImage: selectedObjects.contains(item.id) ? "checkmark.circle.fill" : "shippingbox")
                                Text(furnitureLocation(item)).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .listRowBackground(selectedObjects.contains(item.id) ? Color.accentColor.opacity(0.18) : Color.clear)
                        .accessibilityAddTraits(selectedObjects.contains(item.id) ? .isSelected : [])
                                                            .swipeActions {
                                Button("Elimina", role: .destructive) { deleteObject(item.id) }
                            }
                    }
                }
                toolSection("Locali e RAI") { roomToolFields }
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

    private func furnitureLocation(_ item: SurveyFurniture) -> String {
        let rooms = record.rooms ?? []
        let polygons = roomPolygons
        let actualRoom = rooms.indices.first { index in
            index != item.roomIndex && polygons[index].map { SurveyOutline.contains(item.center, in: $0) } == true
        }
        let storedRoom = rooms.indices.contains(item.roomIndex) ? item.roomIndex : nil
        let inStoredRoom = storedRoom.flatMap { polygons[$0] }.map { SurveyOutline.contains(item.center, in: $0) } ?? false
        let index = inStoredRoom ? storedRoom : (actualRoom ?? storedRoom)
        let name = index.map { rooms[$0].name } ?? "Locale non assegnato"
        let roomWalls = wallRange(for: index)
        let sections = record.wallSections
        let unassigned = record.walls.indices.filter { wall in
            !sections.contains { $0.contains(wall) }
        }
        let candidates = roomWalls.map { Array($0) + unassigned } ?? Array(record.walls.indices)
        let edges = item.footprint
        func gap(_ point: SurveyPoint, to edge: SurveyWall) -> Double {
            let dx = edge.x2 - edge.x1, dz = edge.z2 - edge.z1
            let lengthSquared = dx * dx + dz * dz
            guard lengthSquared > 0 else { return hypot(point.x - edge.x1, point.z - edge.z1) }
            let t = min(1, max(0, ((point.x - edge.x1) * dx + (point.z - edge.z1) * dz) / lengthSquared))
            return hypot(point.x - edge.x1 - t * dx, point.z - edge.z1 - t * dz)
        }
        let nearest = candidates.compactMap { index -> (Int, Double)? in
            let wall = record.walls[index]
            guard wall.length >= 0.09 else { return nil }
            let distance = edges.map { edge -> Double in
                if SurveySketch.crosses(edge, wall) { return 0 }
                return min(
                    gap(.init(x: edge.x1, z: edge.z1), to: wall),
                    gap(.init(x: edge.x2, z: edge.z2), to: wall),
                    gap(.init(x: wall.x1, z: wall.z1), to: edge),
                    gap(.init(x: wall.x2, z: wall.z2), to: edge)
                )
            }.min() ?? gap(item.center, to: wall)
            return (index, distance)
        }.min { $0.1 < $1.1 }
        guard let (wall, distance) = nearest else { return name }
        let position = distance <= 0.05 ? "Appoggiato a parete \(wall + 1)"
            : "Parete \(wall + 1) a \(SurveyCanvas.measure(distance))"
        return name + " · " + position
    }

    private func deleteObject(_ id: UUID) {
        deleteObjects([id])
    }

    private func deleteObjects(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        update(clearMerged: false) {
            $0.furniture?.removeAll { ids.contains($0.id) }
            $0.excludedFurniture?.subtract(ids)
        }
        selectedObjects.subtract(ids)
    }

    private var wallDrawingPrompt: String {
        if newWallStart == nil { return "Tocca lo spigolo di partenza." }
        if extendingWall {
            return wallExtension == .corner ? "Tocca lo spigolo di un’altra parete." : "Tocca in pianta per definire lunghezza e verso."
        }
        return perpendicularWall ? "Tocca in pianta per definire lunghezza e verso." : "Tocca lo spigolo di arrivo."
    }

    private var wallSnapPoints: [SurveyPoint] {
        let faces = record.wallFaces
        if extendingWall {
            if newWallStart == nil, let wall = selectedWall {
                return [.init(x: wall.x1, z: wall.z1), .init(x: wall.x2, z: wall.z2)]
            }
            return faces.enumerated().filter { $0.offset != selected }.flatMap { $0.element.corners(of: $0.element.interior) }
        }
        if perpendicularWall, faces.indices.contains(selected) {
            return faces[selected].corners(of: faces[selected].interior)
        }
        return faces.flatMap { $0.corners(of: $0.interior) }.reduce(into: []) { points, point in
            if !points.contains(where: { $0.distance(to: point) < 0.001 }) { points.append(point) }
        }
    }

    private func beginWallDrawing() {
        roomAlignment = nil
        activeWall = nil
        activeRoom = nil
        activeOpeningID = nil
        selectedObjects.removeAll()
        inlineMeasure = false
        measureFocused = false
        newWallStart = nil
        newWallThickness = "0,11"
        perpendicularWall = false
        drawingWall = true
    }

    private func cancelWallDrawing() {
        joiningWalls = false
        firstJoinSide = nil
        extendingWall = false
        drawingWall = false
        newWallStart = nil
    }

    private func pickJoinSide(_ index: Int, _ point: SurveyPoint) {
        guard let first = firstJoinSide else {
            firstJoinSide = (index, point)
            pickWall(index)
            return
        }
        guard index != first.wall else { firstJoinSide = (index, point); return }
        guard let joined = SurveyWall.cornerJoin(record.walls[first.wall], keepA: first.point,
                                                 record.walls[index], keepB: point) else {
            error = "Scegli due pareti che possano formare un angolo."
            return
        }
        let replaced = [first.wall: joined.0, index: joined.1]
        var openings = typed
        var walls = record.walls
        for (wallIndex, next) in replaced {
            let old = record.walls[wallIndex]
            let offset = ((old.x1 - next.x1) * (next.x2 - next.x1) + (old.z1 - next.z1) * (next.z2 - next.z1)) / next.length
            for i in openings.indices where openings[i].wallIndex == wallIndex {
                openings[i].offset += offset
                if abs(openings[i].offset) < 0.001 { openings[i].offset = 0 }
                guard openings[i].offset >= 0, openings[i].offset + openings[i].width <= next.length + 0.001 else {
                    error = "La giunzione taglierebbe una porta o una finestra."
                    return
                }
            }
            for cut in record.openings where old.openingInterval(cut) != nil {
                guard let interval = next.openingInterval(cut), interval.end - interval.start >= cut.length - 0.002 else {
                    error = "La giunzione taglierebbe un’apertura rilevata."
                    return
                }
            }
            walls[wallIndex] = next
        }
        let faces = SurveyWallFace.build(walls: walls, depths: walls.indices.map(record.wallDepth), sections: record.wallSections)
        let a = faces[first.wall], b = faces[index]
        let aJoints = [a.jointStart, a.jointEnd].compactMap { $0 }
        let bJoints = [b.jointStart, b.jointEnd].compactMap { $0 }
        guard aJoints.contains(where: { point in bJoints.contains { point.distance(to: $0) < 0.004 } }) else {
            error = "Le facce esterne non possono raccordarsi in questo punto."
            return
        }
        var selectedIndex = index
        update { plan in
            plan.walls = walls
            if plan.specifiedOpenings != nil { plan.specifiedOpenings = openings }
            updateRoomAreas(&plan)
            selectedIndex = recoverClosedRooms(&plan, preferredWall: index) ?? index
        }
        cancelWallDrawing()
        pickWall(selectedIndex)
    }

    private func pickWallSketchPoint(_ point: SurveyPoint) {
        guard drawingWall else { return }
        guard let start = newWallStart else { newWallStart = point; return }
        if extendingWall {
            extendWall(from: start, toward: point)
            return
        }
        let end: SurveyPoint
        if perpendicularWall {
            guard let reference = selectedWall, let projected = reference.perpendicularEnd(from: start, toward: point) else { return }
            end = projected
        } else {
            end = point
        }
        let wall = SurveyWall(x1: start.x, z1: start.z, x2: end.x, z2: end.z)
        guard wall.length >= 0.09 else { error = "La parete deve essere lunga almeno 9 cm."; return }
        guard !record.walls.contains(where: { sameCut($0, wall) }) else {
            error = "Esiste già una parete tra questi spigoli."
            return
        }
        guard let depth = number(newWallThickness), (0.02...2).contains(depth) else {
            error = "Inserisci uno spessore tra 0,02 e 2 m."
            return
        }
        appendDrawnWall(wall, depth: depth)
    }

    private func appendDrawnWall(_ wall: SurveyWall, depth: Double) {
        let index = record.walls.count
        var selectedIndex = index
        update { plan in
            plan.walls.append(wall)
            var depths = plan.wallThicknesses ?? [:]
            depths[index] = depth
            plan.wallThicknesses = depths
            selectedIndex = recoverClosedRooms(&plan, preferredWall: index) ?? index
        }
        cancelWallDrawing()
        pickWall(selectedIndex)
    }

    private func extendWall(from start: SurveyPoint, toward point: SurveyPoint) {
        guard let wall = selectedWall, wall.length >= 0.09 else { return }
        let first = SurveyPoint(x: wall.x1, z: wall.z1)
        let atStart = first.distance(to: start) < 0.001
        let sign = atStart ? -1.0 : 1.0
        let ux = (wall.x2 - wall.x1) / wall.length * sign
        let uz = (wall.z2 - wall.z1) / wall.length * sign
        let dx = point.x - start.x, dz = point.z - start.z
        let length = dx * ux + dz * uz
        let isStraight = wallExtension == .straight || (wallExtension == .corner && abs(dx * uz - dz * ux) < 0.001 && length > 0)
        if isStraight {
            guard length >= 0.01 else { error = "Tocca oltre lo spigolo, lungo la direzione della parete."; return }
            let index = selected
            let end = wallExtension == .corner ? point : SurveyPoint(x: start.x + ux * length, z: start.z + uz * length)
            var selectedIndex = index
            update { plan in
                if atStart {
                    plan.walls[index].x1 = end.x
                    plan.walls[index].z1 = end.z
                    for opening in (plan.specifiedOpenings ?? []).indices where plan.specifiedOpenings?[opening].wallIndex == index {
                        plan.specifiedOpenings?[opening].offset += length
                    }
                } else {
                    plan.walls[index].x2 = end.x
                    plan.walls[index].z2 = end.z
                }
                updateRoomAreas(&plan)
                selectedIndex = recoverClosedRooms(&plan, preferredWall: index) ?? index
            }
            cancelWallDrawing()
            pickWall(selectedIndex)
            return
        }
        let end = wallExtension == .perpendicular ? wall.perpendicularEnd(from: start, toward: point) : point
        guard let end, start.distance(to: end) >= 0.09 else {
            error = "Il nuovo tratto deve essere lungo almeno 9 cm."
            return
        }
        let connector = SurveyWall(x1: start.x, z1: start.z, x2: end.x, z2: end.z)
        guard !record.walls.contains(where: { sameCut($0, connector) }) else {
            error = "Esiste già una parete tra questi spigoli."
            return
        }
        appendDrawnWall(connector, depth: record.wallDepth(selected))
    }

    private func deleteWall(_ index: Int) {
        guard record.walls.indices.contains(index), record.walls.count > 1 else { return }
        let wall = record.walls[index]
        let keptCuts = typed.filter { $0.wallIndex != index }.compactMap { $0.symbol(in: record.walls)?.cut }
        let removedCuts = typed.filter { $0.wallIndex == index }.compactMap { $0.symbol(in: record.walls)?.cut }
        let nextWall = min(index, record.walls.count - 2)
        var selectedIndex = nextWall
        update { plan in
            let walls = plan.walls
            plan.openings.removeAll { opening in
                if keptCuts.contains(where: { sameCut($0, opening) }) { return false }
                if removedCuts.contains(where: { sameCut($0, opening) }) { return true }
                return wall.openingInterval(opening) != nil && !walls.enumerated().contains {
                    $0.offset != index && $0.element.openingInterval(opening) != nil
                }
            }
            plan.walls.remove(at: index)
            plan.specifiedOpenings = plan.specifiedOpenings?.compactMap { opening in
                guard opening.wallIndex != index else { return nil }
                var item = opening
                if item.wallIndex > index { item.wallIndex -= 1 }
                return item
            }
            func shifted<Value>(_ values: [Int: Value]?) -> [Int: Value]? {
                values?.reduce(into: [:]) { result, pair in
                    if pair.key != index { result[pair.key > index ? pair.key - 1 : pair.key] = pair.value }
                }
            }
            plan.wallPhotos = shifted(plan.wallPhotos)
            plan.wallThicknesses = shifted(plan.wallThicknesses)
            plan.measuredWallHeights = shifted(plan.measuredWallHeights)
            plan.editedWallHeights = shifted(plan.editedWallHeights)
            plan.dimensionOffsets = plan.dimensionOffsets?.reduce(into: [:]) { result, pair in
                if pair.key.hasPrefix("wall:"), let old = Int(pair.key.dropFirst(5)) {
                    if old != index { result["wall:\(old > index ? old - 1 : old)"] = pair.value }
                } else { result[pair.key] = pair.value }
            }
            for room in (plan.rooms ?? []).indices {
                guard let start = plan.rooms?[room].wallStart, let count = plan.rooms?[room].wallCount else { continue }
                if index < start { plan.rooms?[room].wallStart -= 1 }
                else if count > 0 && index - start < count { plan.rooms?[room].wallCount -= 1 }
            }
            resetOpeningRanges(&plan)
            updateRoomAreas(&plan)
            selectedIndex = recoverClosedRooms(&plan, preferredWall: nextWall) ?? nextWall
        }
        cancelWallDrawing()
        activeRoom = nil
        pickWall(selectedIndex)
    }

    private func updateRoomAreas(_ plan: inout SurveyRecord) {
        let walls = plan.walls
        let faces = plan.wallFaces
        plan.rooms = plan.rooms?.map { room in
            guard room.wallStart >= 0, room.wallStart <= walls.count, room.wallCount >= 0,
                  room.wallCount <= walls.count - room.wallStart else { return room }
            var updated = room
            let indices = Array(room.wallStart..<(room.wallStart + room.wallCount))
            updated.areaM2 = SurveyOutline.closedCycle(walls: walls, required: indices, available: [], faces: faces)?.area
            return updated
        }
        if plan.rooms?.isEmpty == false { refreshRoomArea(&plan) }
        else { plan.areaM2 = closedArea(walls) }
    }

    // Keep room walls contiguous so geometry, room dragging and indexed annotations agree.
    private func recoverClosedRooms(_ plan: inout SurveyRecord, preferredWall: Int? = nil) -> Int? {
        var rooms = plan.rooms ?? []
        let covered = Set(plan.wallSections.flatMap { $0 })
        let free = plan.walls.indices.filter { !covered.contains($0) }
        guard !free.isEmpty else { return nil }
        let faces = plan.wallFaces

        for index in rooms.indices {
            let room = rooms[index]
            guard room.wallStart >= 0, room.wallStart <= plan.walls.count, room.wallCount >= 1,
                  room.wallCount <= plan.walls.count - room.wallStart else { continue }
            let owned = Array(room.wallStart..<(room.wallStart + room.wallCount))
            guard SurveyOutline.closedCycle(walls: plan.walls, required: owned, available: [], faces: faces) == nil,
                  let cycle = SurveyOutline.closedCycle(walls: plan.walls, required: owned, available: free, faces: faces)
            else { continue }
            let added = cycle.indices.filter { !covered.contains($0) }
            guard !added.isEmpty else { continue }
            let addedSet = Set(added)
            var order = plan.walls.indices.filter { !addedSet.contains($0) }
            guard let end = order.firstIndex(of: owned[owned.count - 1]) else { continue }
            order.insert(contentsOf: added, at: end + 1)
            let positions = reorderWalls(&plan, order: order)
            for roomIndex in rooms.indices {
                rooms[roomIndex].wallStart = positions[rooms[roomIndex].wallStart] ?? rooms[roomIndex].wallStart
            }
            rooms[index].wallCount += added.count
            rooms[index].areaM2 = cycle.area
            rooms[index].openingStart = nil
            rooms[index].openingCount = nil
            plan.rooms = rooms
            refreshRoomArea(&plan)
            return positions[preferredWall ?? added[0]]
        }

        let seeds = preferredWall.flatMap { free.contains($0) ? [$0] : nil } ?? free
        for seed in seeds {
            guard let cycle = SurveyOutline.closedCycle(walls: plan.walls, required: [seed],
                                                        available: free.filter { $0 != seed }, faces: faces) else { continue }
            let assigned = Set(cycle.indices)
            let other = plan.walls.indices.filter { !assigned.contains($0) }
            let positions = reorderWalls(&plan, order: other + cycle.indices)
            for index in rooms.indices {
                rooms[index].wallStart = positions[rooms[index].wallStart] ?? rooms[index].wallStart
            }
            rooms.append(.init(name: "Locale \(rooms.count + 1)", wallStart: other.count, wallCount: cycle.indices.count,
                               method: "Disegno in pianta", areaM2: cycle.area))
            plan.rooms = rooms
            refreshRoomArea(&plan)
            return positions[preferredWall ?? seed]
        }
        return nil
    }

    private func reorderWalls(_ plan: inout SurveyRecord, order: [Int]) -> [Int: Int] {
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        plan.walls = order.map { plan.walls[$0] }
        func remap<Value>(_ values: [Int: Value]?) -> [Int: Value]? {
            values?.reduce(into: [:]) { result, pair in
                if let new = positions[pair.key] { result[new] = pair.value }
            }
        }
        plan.wallPhotos = remap(plan.wallPhotos)
        plan.wallThicknesses = remap(plan.wallThicknesses)
        plan.measuredWallHeights = remap(plan.measuredWallHeights)
        plan.editedWallHeights = remap(plan.editedWallHeights)
        plan.specifiedOpenings = plan.specifiedOpenings?.map { opening in
            var updated = opening
            updated.wallIndex = positions[opening.wallIndex] ?? opening.wallIndex
            return updated
        }
        plan.dimensionOffsets = plan.dimensionOffsets?.reduce(into: [:]) { result, pair in
            let key = pair.key
            if key.hasPrefix("wall:"), let old = Int(key.dropFirst(5)), let new = positions[old] {
                result["wall:\(new)"] = pair.value
            } else { result[key] = pair.value }
        }
        return positions
    }

    private func refreshRoomArea(_ plan: inout SurveyRecord) {
        let rooms = plan.rooms ?? []
        let areas = rooms.compactMap(\.areaM2)
        plan.areaM2 = areas.count == rooms.count ? areas.reduce(0, +) : nil
    }

    private func dragElement(_ target: SurveyCanvas.Target, offset: SurveyPoint) {
        func distance(_ wall: SurveyWall, _ point: SurveyPoint) -> (gap: Double, position: Double) {
            let length = wall.length
            guard length > 0.001 else { return (.infinity, 0) }
            let ux = (wall.x2 - wall.x1) / length, uz = (wall.z2 - wall.z1) / length
            let projected = (point.x - wall.x1) * ux + (point.z - wall.z1) * uz
            let position = min(length, max(0, projected))
            return (hypot(point.x - wall.x1 - position * ux, point.z - wall.z1 - position * uz), position)
        }
        switch target {
        case .wall(let index):
            guard record.walls.indices.contains(index) else { return }
            pickWall(index)
            let wall = record.walls[index]
            guard wall.length > 0.001 else { return }
            let normal = (-(wall.z2 - wall.z1) * offset.x + (wall.x2 - wall.x1) * offset.z) / wall.length
            _ = shiftWall(wall, by: normal)
        case .opening(let item):
            guard let cut = item.symbol(in: record.walls)?.cut else { return }
            pickOpening(item)
            let end = SurveyPoint(x: (cut.x1 + cut.x2) / 2 + offset.x, z: (cut.z1 + cut.z2) / 2 + offset.z)
            let walls = record.walls.indices.filter { record.walls[$0].length >= item.width }
            guard let target = walls.min(by: { distance(record.walls[$0], end).gap < distance(record.walls[$1], end).gap }) else { return }
            let index = distance(record.walls[target], end).gap <= 0.4 ? target : item.wallIndex
            let wall = record.walls[index]
            var moved = item
            moved.wallIndex = index
            moved.offset = min(wall.length - item.width, max(0, distance(wall, end).position - item.width / 2))
            do { try addOpening(moved) } catch { self.error = error.localizedDescription }
        case .furniture(let object):
            if !selectedObjects.contains(object.id) { selectedObjects = [object.id] }
            changeFurniture { $0.transformed(originX: -offset.x, originZ: -offset.z) }
        case .room(let index):
            selectMovingRoom(index)
            if dragMode == .rooms {
                transformRoom(angle: 0, from: (0, 0), to: (offset.x, offset.z))
            } else {
                placeRoom(offset)
            }
        case .dimension, .diagonal: break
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

    private var activeRange: Range<Int>? { wallRange(for: roomIndex) }

    private func wallRange(for index: Int?) -> Range<Int>? {
        guard let index, let rooms = record.rooms, rooms.indices.contains(index) else { return nil }
        let room = rooms[index]
        guard room.wallStart >= 0, room.wallCount > 0, room.wallStart + room.wallCount <= record.walls.count else { return nil }
        return room.wallStart..<(room.wallStart + room.wallCount)
    }

    private func selectMovingRoom(_ index: Int) {
        let changed = activeRoom != index
        roomIndex = index
        activeRoom = index
        guard changed || adjacentRoom == nil, let rooms = record.rooms,
              rooms.indices.contains(index), let origin = rooms[index].center(in: record.walls) else { return }
        adjacentRoom = rooms.indices.filter { $0 != index }.compactMap { other -> (Int, Double)? in
            guard let center = rooms[other].center(in: record.walls) else { return nil }
            return (other, hypot(center.0 - origin.0, center.1 - origin.1))
        }.min { $0.1 < $1.1 }?.0
    }

    private var roomRotationCenter: SurveyPoint? {
        guard dragMode == .rooms, let index = activeRoom, let rooms = record.rooms, rooms.indices.contains(index),
              let center = rooms[index].center(in: record.walls) else { return nil }
        return .init(x: center.0, z: center.1)
    }

    private func rotateActiveRoom(_ angle: Double) {
        guard let center = roomRotationCenter, abs(angle) >= 0.001 else { return }
        transformRoom(angle: angle, from: (center.x, center.z), to: (center.x, center.z))
    }

    private var roomAlignmentReference: Int? {
        if case .source(let referenceWall, _)? = roomAlignment { return referenceWall }
        return nil
    }

    private var roomAlignmentWalls: [Int]? {
        switch roomAlignment {
        case .reference?:
            return (record.rooms ?? []).indices.filter { $0 != activeRoom }.flatMap { index in
                Array(wallRange(for: index) ?? 0..<0).filter { record.walls[$0].length > 0.09 }
            }
        case .source?:
            return Array(activeRange ?? 0..<0).filter { record.walls[$0].length > 0.09 }
        case nil:
            return nil
        }
    }

    private func pickRoomAlignmentWall(_ index: Int) {
        switch roomAlignment {
        case .reference?:
            guard let rooms = record.rooms,
                  let referenceRoom = rooms.indices.first(where: { $0 != activeRoom && wallRange(for: $0)?.contains(index) == true })
            else { return }
            roomAlignment = .source(referenceWall: index, referenceRoom: referenceRoom)
        case .source(let referenceWall, let referenceRoom)?:
            guard activeRange?.contains(index) == true else { return }
            adjacentRoom = referenceRoom
            alignmentWall = index
            alignmentReference = referenceWall
            alignRooms()
        case nil:
            break
        }
    }

    @ViewBuilder private var roomPlacementControls: some View {
        if let roomAlignment {
            Text("Allinea locali").font(.subheadline.weight(.semibold))
            Text(roomAlignmentReference == nil ? "Tocca la parete di riferimento dell’altro locale."
                 : "Tocca una parete del locale da spostare.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Annulla") { self.roomAlignment = nil }
                Button("Scegli dall’elenco") {
                    guard let moving = activeRange else { return }
                    alignmentWall = moving.lowerBound
                    if case .source(let wall, let room) = roomAlignment {
                        adjacentRoom = room
                        alignmentReference = wall
                    } else {
                        guard let fixed = wallRange(for: adjacentRoom) else { return }
                        alignmentReference = fixed.lowerBound
                    }
                    showRoomAlignment = true
                }.disabled(wallRange(for: adjacentRoom) == nil)
            }.buttonStyle(.bordered)
        } else if let rooms = record.rooms, let activeRoom, rooms.indices.contains(activeRoom) {
            HStack {
                Text(rooms[activeRoom].name).lineLimit(1)
                Spacer()
                if rooms.count > 1 {
                    Menu {
                        ForEach(rooms.indices.filter { $0 != activeRoom }, id: \.self) { index in
                            Button { adjacentRoom = index } label: {
                                if adjacentRoom == index { Label(rooms[index].name, systemImage: "checkmark") }
                                else { Text(rooms[index].name) }
                            }
                        }
                    } label: { Label("Riferimento", systemImage: "scope") }
                    .accessibilityValue(adjacentRoom.flatMap { rooms.indices.contains($0) ? rooms[$0].name : nil } ?? "")

                }
            }.padding(.horizontal, 10)
            Text("Tieni premuto il locale e trascinalo, oppure usa le maniglie Sposta e Ruota.")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            Text(roomPolygons.isEmpty ? "Chiudi il contorno per selezionare il locale." : "Tieni premuto dentro un locale e trascinalo.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if roomAlignment == nil {
            Button {
                roomAlignment = .reference
            } label: {
                SurveyEditGlyph.align.icon()
            }
            .buttonStyle(SurveyEditButtonStyle(title: "Allinea locali"))
            .disabled(activeRoom == nil || wallRange(for: adjacentRoom) == nil || drawingWall || joiningWalls)
            .accessibilityLabel("Allinea locali")
            .accessibilityHint("Inizia dalla parete di riferimento dell’altro locale.")
        }
    }

    private var roomAlignmentForm: some View {
        NavigationStack {
            Form {
                Picker("Parete del locale da allineare", selection: $alignmentWall) {
                    ForEach(Array(activeRange ?? 0..<0), id: \.self) { index in
                        Text("Parete \(index + 1) · \(SurveyCanvas.measure(record.walls[index].length))").tag(index)
                    }
                }
                Picker("Parete di riferimento", selection: $alignmentReference) {
                    ForEach(Array(wallRange(for: adjacentRoom) ?? 0..<0), id: \.self) { index in
                        Text("Parete \(index + 1) · \(SurveyCanvas.measure(record.walls[index].length))").tag(index)
                    }
                }
                Text("Le due pareti vengono portate sullo stesso filo. Puoi poi far scorrere il locale lungo quel filo.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Allinea locali")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { showRoomAlignment = false } }
                ToolbarItem(placement: .confirmationAction) { Button("Allinea", action: alignRooms) }
            }
        }.presentationDetents([.medium, .large])
    }

    private func alignRooms() {
        guard activeRange?.contains(alignmentWall) == true,
              wallRange(for: adjacentRoom)?.contains(alignmentReference) == true,
              let alignment = SurveyWall.alignment(on: record.walls[alignmentReference], moving: record.walls[alignmentWall])
        else { return }
        transformRoom(angle: alignment.angle, from: (alignment.origin.x, alignment.origin.z),
                      to: (alignment.destination.x, alignment.destination.z))
        roomAlignment = nil
        showRoomAlignment = false
    }

    private func placeRoom(_ offset: SurveyPoint) {
        guard let local = activeRange else { return }
        let moving = Array(record.walls[local])
        let fixed = wallRange(for: adjacentRoom).map { Array(record.walls[$0]) }
            ?? record.walls.enumerated().filter { !local.contains($0.offset) }.map(\.element)
        let spacing = min(1, max(0, number(thickness) ?? 0.15))
        let snapped = SurveySketch.snappedOffset(moving: moving, fixed: fixed, offset: offset, spacing: spacing)
        transformRoom(angle: 0, from: (0, 0), to: (snapped.x, snapped.z))
    }

    private var roomsSection: some View {
        Section("Locali e RAI") { roomToolFields }
    }

    @ViewBuilder private var roomToolFields: some View {
        if let rooms = record.rooms, !rooms.isEmpty {
            Picker("Locale", selection: $roomIndex) {
                ForEach(rooms.indices, id: \.self) { index in Text(rooms[index].name).tag(index) }
            }
            if rooms.indices.contains(roomIndex) {
                rai(rooms[roomIndex])
                Label("Altezza e spessore per l’anteprima 3D", systemImage: "cube")
                DistoDistanceField(title: "Altezza (m)", text: $height, connection: disto)
                DistoDistanceField(title: "Spessore muri (m)", text: $wallThickness, connection: disto)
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
                DistoDistanceField(title: "Sposta X (m)", text: $offsetX, connection: disto, signed: true)
                DistoDistanceField(title: "Sposta Y (m)", text: $offsetZ, connection: disto, signed: true)
                TextField("Rotazione (°)", text: $rotation).keyboardType(.numbersAndPunctuation)
                Button("Applica spostamento e rotazione", action: moveRoom)
                if rooms.count > 1 {
                    Picker("Parete di destinazione", selection: $anchor) {
                        ForEach(record.walls.indices, id: \.self) { Text("Parete \($0 + 1)").tag($0) }
                    }
                    DistoDistanceField(title: "Spessore muro comune (m)", text: $thickness, connection: disto)
                    Button("Unisci alla parete di destinazione", action: joinRooms)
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

    private func stepHistory(back: Bool) {
        if back {
            guard let previous = history.popLast() else { return }
            redoHistory.append(record)
            record = previous
        } else {
            guard let next = redoHistory.popLast() else { return }
            history.append(record)
            record = next
        }
        inlineMeasure = false
        measureFocused = false
        activeOpeningID = nil
        activeWall = nil
        activeRoom = nil
        roomAlignment = nil
        selectedObjects.removeAll()
        if !record.walls.indices.contains(selected) { selected = 0 }
        error = ""
    }

    private func update(clearMerged: Bool = true, _ change: (inout SurveyRecord) -> Void) {
        history.append(record)
        if history.count > 10 { history.removeFirst(history.count - 10) }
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

    private func applyWallRescan(length: Double, height: Double?) throws {
        guard let wall = selectedWall, wall.length > 0.001, (0.09...100).contains(length) else {
            throw SurveyError(message: "La lunghezza rilevata non è valida. Riprova a segnare gli spigoli.")
        }
        if let height {
            guard (0.3...30).contains(height),
                  typed.filter({ $0.wallIndex == selected }).allSatisfy({ $0.level + $0.height <= height + 0.0001 }) else {
                throw SurveyError(message: "Controlla l’altezza. Le aperture esistenti devono rientrare nella parete.")
            }
        }
        let factor = length / wall.length - 1
        guard moveEndpoint(wall, deltaX: (wall.x2 - wall.x1) * factor,
                           deltaZ: (wall.z2 - wall.z1) * factor, rescannedHeight: height) else {
            let message = error
            error = ""
            throw SurveyError(message: message)
        }
        measure = ""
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
        let ends = [SurveyPoint(x: wall.x1, z: wall.z1), SurveyPoint(x: wall.x2, z: wall.z2)]
        let nx = -(wall.z2 - wall.z1) / wall.length, nz = (wall.x2 - wall.x1) / wall.length
        let range = record.wallSections.first { $0.contains(selected) } ?? record.walls.indices
        let destinations = ends.map { end -> SurveyPoint in
            for index in range where index != selected {
                let adjacent = record.walls[index]
                let a = SurveyPoint(x: adjacent.x1, z: adjacent.z1), b = SurveyPoint(x: adjacent.x2, z: adjacent.z2)
                let other: SurveyPoint
                if a.distance(to: end) < 0.08 { other = b }
                else if b.distance(to: end) < 0.08 { other = a }
                else { continue }
                let x = other.x - end.x, z = other.z - end.z
                let normal = x * nx + z * nz
                guard abs(normal) > hypot(x, z) * 0.12 else { continue }
                let t = offset / normal
                return .init(x: end.x + x * t, z: end.z + z * t)
            }
            return .init(x: end.x + nx * offset, z: end.z + nz * offset)
        }
        let direction = (destinations[1].x - destinations[0].x) * (wall.x2 - wall.x1)
            + (destinations[1].z - destinations[0].z) * (wall.z2 - wall.z1)
        guard direction > 0 else {
            error = "La quota invertirebbe gli estremi della parete."
            return false
        }
        return moveEndpoint(wall, deltaX: nx * offset, deltaZ: nz * offset, additionalCorners: [ends[0]],
                            destinations: Array(zip(ends, destinations)))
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
    private func moveEndpoint(_ wall: SurveyWall, deltaX: Double, deltaZ: Double, keepRectangle: Bool = false, additionalCorners: [SurveyPoint] = [], endpoint: SurveyPoint? = nil,
                              destinations: [(SurveyPoint, SurveyPoint)] = [], rescannedHeight: Double? = nil) -> Bool {
        let range = record.rooms?.first { ($0.wallStart..<($0.wallStart + $0.wallCount)).contains(selected) }
            .map { $0.wallStart..<($0.wallStart + $0.wallCount) } ?? record.walls.indices
        let end = [endpoint ?? SurveyPoint(x: wall.x2, z: wall.z2)]
        let base = keepRectangle ? SurveySketch.rectangularOffsetCorners(wall: wall, within: Array(record.walls[range])) : end
        let movingCorners = base + additionalCorners
        func displaced(_ x: Double, _ z: Double) -> SurveyPoint {
            let point = SurveyPoint(x: x, z: z)
            if let pair = destinations.first(where: { point.distance(to: $0.0) < 0.08 }) { return pair.1 }
            guard movingCorners.contains(where: { point.distance(to: $0) < 0.08 }) else { return point }
            return .init(x: x + deltaX, z: z + deltaZ)
        }
        var updated = record.walls
        for i in range {
            let a = displaced(updated[i].x1, updated[i].z1), b = displaced(updated[i].x2, updated[i].z2)
            updated[i] = .init(x1: a.x, z1: a.z, x2: b.x, z2: b.z)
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
            if let rescannedHeight {
                var heights = plan.editedWallHeights ?? [:]
                heights[selected] = rescannedHeight
                plan.editedWallHeights = heights
            }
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
        let updated = try record.replacingOpening(item)
        update { $0 = updated }
        if activeOpeningID == item.id { pickOpening(item) }
        opening = nil
    }

    private func deleteOpenings(_ ids: Set<UUID>) {
        let allIDs = record.wallPresentation.openingIDs(includingCopiesOf: ids)
        let removed = typed.filter { allIDs.contains($0.id) }
        if removed.contains(where: { $0.id == activeOpeningID }) {
            activeOpeningID = nil
            offsetFocus = nil
        }
        let indices = removed.reduce(into: Set<Int>()) { indices, opening in
            guard let cut = opening.symbol(in: record.walls)?.cut else { return }
            let room = record.rooms?.first { room in
                opening.wallIndex >= room.wallStart && opening.wallIndex - room.wallStart < room.wallCount
            }
            let range = room.flatMap { room -> Range<Int>? in
                guard let start = room.openingStart, let count = room.openingCount,
                      start >= 0, start <= record.openings.count, count >= 0,
                      count <= record.openings.count - start else { return nil }
                return start..<(start + count)
            } ?? record.openings.indices
            if let index = range.first(where: { !indices.contains($0) && sameCut(cut, record.openings[$0]) }) {
                indices.insert(index)
            }
        }
        update { plan in
            plan.specifiedOpenings?.removeAll { item in removed.contains { $0.id == item.id } }
            for index in indices.sorted(by: >) { plan.openings.remove(at: index) }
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
              let spacing = number(thickness), (0.02...2).contains(spacing),
              let own = activeRange, wall.length >= 0.09, record.walls[anchor].length >= 0.09 else {
            error = "Scegli le pareti e inserisci uno spessore tra 0,02 e 2 m."; return
        }
        guard own.contains(selected), !own.contains(anchor),
              rooms.indices.contains(where: { wallRange(for: $0)?.contains(anchor) == true }) else {
            error = "Scegli una parete del locale attivo e una parete di un altro locale."; return
        }
        func doors(on index: Int) -> [SurveyWall] {
            typed.filter { $0.wallIndex == index && $0.kind.isDoor }.compactMap { $0.symbol(in: record.walls)?.cut }
        }
        let faces = record.wallFaces
        let join = SurveySharedWall.placement(moving: faces[selected], fixed: faces[anchor], thickness: spacing,
                                             movingDoors: doors(on: selected), fixedDoors: doors(on: anchor))
        transformRooms([roomIndex], angle: join.angle, from: (join.from.x, join.from.z), to: (join.to.x, join.to.z)) {
            if $0.wallThicknesses == nil { $0.wallThicknesses = [:] }
            $0.wallThicknesses?[selected] = spacing
            $0.wallThicknesses?[anchor] = spacing
        }
    }

    private func transformRoom(angle: Double, from: (Double, Double), to: (Double, Double)) {
        transformRooms([roomIndex], angle: angle, from: from, to: to)
    }

    private func transformRooms(_ indices: [Int], angle: Double, from: (Double, Double), to: (Double, Double),
                                changes: (inout SurveyRecord) -> Void = { _ in }) {
        guard let rooms = record.rooms else { return }
        let ranges = indices.compactMap { wallRange(for: $0) }
        guard !indices.isEmpty, indices.count == ranges.count else { return }
        let indexes = Set(indices)
        let movingWalls = Set(ranges.flatMap { $0 })
        let localWalls = ranges.flatMap { record.walls[$0] }
        let openingRanges = indices.compactMap { index -> Range<Int>? in
            let room = rooms[index]
            guard let start = room.openingStart, let count = room.openingCount,
                  start >= 0, start <= record.openings.count, count >= 0, count <= record.openings.count - start
            else { return nil }
            return start..<(start + count)
        }
        let classifiedCuts = typed.compactMap { entry in
            entry.symbol(in: record.walls).map { (wall: entry.wallIndex, cut: $0.cut) }
        }
        func point(_ x: Double, _ z: Double) -> (Double, Double) {
            let px = x - from.0, pz = z - from.1
            return (to.0 + px * cos(angle) - pz * sin(angle), to.1 + px * sin(angle) + pz * cos(angle))
        }
        func transform(_ input: SurveyWall) -> SurveyWall {
            let a = point(input.x1, input.z1), b = point(input.x2, input.z2)
            return .init(x1: a.0, z1: a.1, x2: b.0, z2: b.1)
        }
        update { plan in
            for index in movingWalls { plan.walls[index] = transform(plan.walls[index]) }
            for index in plan.openings.indices {
                let opening = plan.openings[index]
                let classified = classifiedCuts.filter { sameCut($0.cut, opening) }
                let belongs = classified.isEmpty
                    ? localWalls.contains { $0.openingInterval(opening) != nil }
                    : classified.allSatisfy { movingWalls.contains($0.wall) }
                let move = openingRanges.count == indices.count
                    ? openingRanges.contains { $0.contains(index) }
                    : openingRanges.contains { $0.contains(index) } || belongs
                if move { plan.openings[index] = transform(opening) }
            }
            for index in (plan.meshes ?? []).indices {
                guard let mesh = plan.meshes?[index], indexes.contains(mesh.roomIndex) else { continue }
                plan.meshes?[index] = mesh.transformed(from: (from.0, 0, from.1), to: (to.0, 0, to.1), angle: angle)
            }
            for index in (plan.furniture ?? []).indices {
                guard let item = plan.furniture?[index], indexes.contains(item.roomIndex) else { continue }
                plan.furniture?[index].outline = item.outline.map(transform)
            }
            changes(&plan)
        }
    }
}
private enum SurveyCatalogChoice {
    case catalog(SurveyCatalogItem)
    case imported(SurveyImportedModel, SurveyImportedModel.Size)

    func make(room: Int, center: SurveyPoint, angle: Double = 0) -> SurveyFurniture? {
        switch self {
        case .catalog(let item):
            return item.make(room: room, center: center, angle: angle)
        case .imported(let model, let size):
            var item = SurveyObjectPlacement.make(name: model.name, group: .furniture, roomIndex: room,
                center: center, width: size.width, depth: size.depth, angle: angle, height: size.height)
            item?.importedModelID = model.id
            return item
        }
    }
}

private struct SurveyCatalogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    let title: String
    private let imported = SurveyImportedModel.list()
    @State private var problem = ""
    let choose: (SurveyCatalogChoice) -> Void

    var body: some View {
        NavigationStack {
            List {
                let matches = imported.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
                if !matches.isEmpty {
                    Section("Modelli personali") {
                        ForEach(matches) { model in
                            NavigationLink(model.name) {
                                SurveyImportedPreview(url: model.url)
                                    .navigationTitle(model.name)
                                    .toolbar {
                                        ToolbarItem(placement: .confirmationAction) {
                                            Button("Usa modello") {
                                                if let (_, _, size) = SurveyImportedModel.geometry(at: model.url) {
                                                    choose(.imported(model, size))
                                                } else { problem = "Impossibile leggere questo modello." }
                                            }
                                        }
                                    }
                                    .alert("Modello 3D", isPresented: Binding(get: { !problem.isEmpty },
                                                                              set: { if !$0 { problem = "" } })) {
                                        Button("OK") { problem = "" }
                                    } message: { Text(problem) }
                            }
                        }
                    }
                }
                ForEach(SurveyCatalogItem.sections, id: \.self) { name in
                    let entries = SurveyCatalogItem.all.filter {
                        $0.category == name && (search.isEmpty || $0.name.localizedStandardContains(search))
                    }
                    if !entries.isEmpty {
                        Section(name) {
                            ForEach(entries) { entry in
                                Button { choose(.catalog(entry)) } label: {
                                    HStack {
                                        Text(entry.name)
                                        Spacer()
                                        Text("\(SurveyCanvas.measure(entry.size.0)) × \(SurveyCanvas.measure(entry.size.1))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.accessibilityIdentifier("surveyModel-" + entry.name)
                            }
                        }
                    }
                }
            }.navigationTitle(title).searchable(text: $search, prompt: "Cerca un oggetto")
                .toolbar { Button("Annulla") { dismiss() } }
        }
    }
}

struct SurveyObjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var group: SurveyObjectGroup
    @State private var fixture: SurveyFixture?
    @State private var libraryModel: SurveyFurnitureModel?
    @State private var importedModelID: UUID?
    @State private var importedModels: [SurveyImportedModel] = []
    @State private var showingModelImporter = false
    @State private var mirrored: Bool
    @State private var room: Int
    @State private var x: String
    @State private var z: String
    @State private var width: String
    @State private var depth: String
    @State private var height: String
    @State private var angle: String
    @State private var problem = ""
    @StateObject private var disto: DistoConnection
    private let ownsDisto: Bool
    let item: SurveyFurniture
    let rooms: [SurveySpace]
    let save: (SurveyFurniture) -> Void

    init(item: SurveyFurniture, rooms: [SurveySpace], sharedDisto: DistoConnection? = nil, save: @escaping (SurveyFurniture) -> Void) {
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
        ownsDisto = sharedDisto == nil
        self.item = item; self.rooms = rooms; self.save = save
        _name = State(initialValue: item.name)
        _group = State(initialValue: item.category)
        _fixture = State(initialValue: item.fixture)
        _libraryModel = State(initialValue: item.libraryModel ?? SurveyFurnitureModel.match(item.name))
        _importedModelID = State(initialValue: item.modelFileID)
        _room = State(initialValue: item.roomIndex)
        _mirrored = State(initialValue: item.mirrored == true)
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
                Section("Modelli personali") {
                    Picker("Modello 3D", selection: $importedModelID) {
                        Text("Nessuno").tag(nil as UUID?)
                        ForEach(importedModels) { Text($0.name).tag(Optional($0.id)) }
                        if let id = importedModelID, !importedModels.contains(where: { $0.id == id }) {
                            Text("File non disponibile").tag(Optional(id))
                        }
                    }.onChange(of: importedModelID) { id in
                        if let model = importedModels.first(where: { $0.id == id }),
                           let (_, _, size) = SurveyImportedModel.geometry(at: model.url) {
                            applyImportedModel(model, size: size)
                        }
                    }
                    Button("Importa modello 3D (USDZ o OBJ)") { showingModelImporter = true }
                    if let model = importedModels.first(where: { $0.id == importedModelID }) {
                        SurveyImportedPreview(url: model.url).frame(height: 185).id(model.id)
                    }
                    if importedModels.first(where: { $0.id == importedModelID })?.url.pathExtension.lowercased() == "obj" {
                        Text("OBJ non specifica le unità. Controlla le misure in metri prima di applicare.")
                            .font(.footnote)
                    }
                }
                if importedModelID == nil {
                    if let bundled = item.bundledModel {
                        LabeledContent("Modello di libreria", value: bundled.details.name)
                        if let url = SurveyImportedModel.bundledURL(bundled) {
                            SurveyImportedPreview(url: url).frame(height: 185).id(bundled.id)
                        }
                    } else if group != .fixtures {
                        Picker("Libreria arredi", selection: $libraryModel) {
                            Text("Automatico").tag(nil as SurveyFurnitureModel?)
                            ForEach(SurveyFurnitureModel.allCases) { Text($0.rawValue).tag(Optional($0)) }
                        }.onChange(of: libraryModel) { choice in
                            if let choice, name.trimmingCharacters(in: .whitespaces).isEmpty { name = choice.rawValue }
                        }
                    }
                }
                if importedModelID == nil && item.bundledModel == nil && group == .fixtures {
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
                DistoDistanceField(title: "Posizione X (m)", text: $x, connection: disto, signed: true)
                DistoDistanceField(title: "Posizione Y (m)", text: $z, connection: disto, signed: true)
                DistoDistanceField(title: "Lunghezza (m)", text: $width, connection: disto)
                DistoDistanceField(title: "Larghezza (m)", text: $depth, connection: disto)
                DistoDistanceField(title: "Altezza (m)", text: $height, connection: disto)
                TextField("Rotazione (°)", text: $angle).keyboardType(.numbersAndPunctuation)
                Toggle("Specchia oggetto", isOn: $mirrored)
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            }
            .onDisappear { if ownsDisto { disto.stop() } }
            .navigationTitle("Oggetto in pianta")
            .onAppear { importedModels = SurveyImportedModel.list() }
            .fileImporter(isPresented: $showingModelImporter,
                          allowedContentTypes: SurveyImportedModel.contentTypes) { result in
                do {
                    let (model, size) = try SurveyImportedModel.importFile(result.get())
                    importedModels = SurveyImportedModel.list()
                    importedModelID = model.id
                    applyImportedModel(model, size: size)
                } catch {
                    problem = "Impossibile leggere il modello 3D. Scegli un file USDZ o OBJ valido."
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Applica", action: confirm).accessibilityIdentifier("applySurveyObject")
                }
            }
        }
    }

    private func applyImportedModel(_ model: SurveyImportedModel, size: SurveyImportedModel.Size) {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == item.name {
            name = model.name
        }
        (width, depth, height) = (String(size.width), String(size.depth), String(size.height))
        problem = ""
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
        object.fixture = group == .fixtures && importedModelID == nil ? fixture : nil
        object.libraryModel = group != .fixtures && importedModelID == nil ? libraryModel : nil
        object.importedModelID = importedModelID
        object.bundledModel = importedModelID == nil ? item.bundledModel : nil
        object.facePhotos = item.facePhotos
        object.baseM = 0
        object.mirrored = mirrored ? true : nil
        save(object)
    }
}

struct OpeningEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entry: SurveyOpening
    @State private var offset: String
    @State private var width: String
    @State private var height: String
    @State private var sill: String
    @State private var right = ""
    @State private var above = ""
    @State private var horizontalReference: Dimension = .left
    @State private var verticalReference: Dimension = .floor
    @State private var error = ""
    @State private var measuring: Dimension?
    @FocusState private var focused: Dimension?
    @StateObject private var disto: DistoConnection
    private let ownsDisto: Bool

    private enum Dimension: String, CaseIterable, Identifiable {
        case left = "Distanza da sinistra", right = "Distanza da destra"
        case width = "Larghezza", height = "Altezza", floor = "Distanza dal pavimento", ceiling = "Distanza dal soffitto"
        var id: Self { self }
    }
    let record: SurveyRecord
    let save: (SurveyOpening) throws -> Void

    init(entry: SurveyOpening, record: SurveyRecord, sharedDisto: DistoConnection? = nil,
         save: @escaping (SurveyOpening) throws -> Void) {
        self.record = record
        ownsDisto = sharedDisto == nil
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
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

    private var ceiling: Double { record.wallHeight(entry.wallIndex) ?? 2.7 }

    private func chooseReference(_ target: Dimension) {
        if target == .right, horizontalReference != .right {
            right = Self.field(max(0, wallLength - (SurveyRecord.meters(offset) ?? 0) - (SurveyRecord.meters(width) ?? entry.width)))
        }
        if target == .ceiling, verticalReference != .ceiling {
            above = Self.field(max(0, ceiling - (SurveyRecord.meters(sill) ?? 0) - (SurveyRecord.meters(height) ?? entry.height)))
        }
        if target == .left, horizontalReference == .right {
            offset = Self.field(max(0, wallLength - (SurveyRecord.meters(right) ?? 0) - (SurveyRecord.meters(width) ?? entry.width)))
        }
        if target == .floor, verticalReference == .ceiling {
            sill = Self.field(max(0, ceiling - (SurveyRecord.meters(above) ?? 0) - (SurveyRecord.meters(height) ?? entry.height)))
        }
        if target == .left || target == .right { horizontalReference = target }
        if target == .floor || target == .ceiling { verticalReference = target }
    }

    private func applyDisto(_ metres: Double, to dimension: Dimension) {
        chooseReference(dimension)
        let value = Self.field(metres)
        switch dimension {
        case .left: offset = value
        case .right: right = value
        case .width: width = value
        case .height: height = value
        case .floor: sill = value
        case .ceiling: above = value
        }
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
                    if entry.model?.kind != kind { entry.model = nil }
                    if entry.profile == nil {
                        height = kind.hasSill ? "1,2" : "2,1"
                        sill = kind.hasSill ? "0,9" : "0"
                    }
                    if !kind.hasSill {
                        verticalReference = .floor
                    }
                }
                if let model = entry.model, model.kind == entry.kind {
                    LabeledContent("Apertura rilevata", value: model.rawValue)
                }
                if entry.kind != .void {
                    Picker("Modello della libreria", selection: Binding(get: { entry.style }, set: { entry.libraryStyle = $0 })) {
                        ForEach(SurveyOpeningStyle.choices(for: entry.kind)) { Text($0.rawValue).tag($0) }
                    }
                }
                Picker("Riferimento laterale", selection: Binding(get: { horizontalReference }, set: chooseReference)) {
                    Text("Sinistra").tag(Dimension.left)
                    Text("Destra").tag(Dimension.right)
                }
                if horizontalReference == .left { dimension(.left, value: $offset) }
                else { dimension(.right, value: $right) }
                dimension(.width, value: $width)
                dimension(.height, value: $height)
                if entry.kind.hasSill {
                    Picker("Riferimento verticale", selection: Binding(get: { verticalReference }, set: chooseReference)) {
                        Text("Pavimento").tag(Dimension.floor)
                        Text("Soffitto").tag(Dimension.ceiling)
                    }
                    if verticalReference == .floor { dimension(.floor, value: $sill) }
                    else { dimension(.ceiling, value: $above) }
                }
                if entry.profile == nil && entry.kind != .fixed && entry.kind != .void {
                    Stepper("Ante \(entry.leaves)", value: $entry.leaves, in: 1...5)
                }
                if entry.kind == .door || entry.kind == .french {
                    if entry.leaves == 1 { Toggle("Inverti cerniera", isOn: $entry.reverseHinge) }
                    Toggle("Inverti verso di apertura", isOn: $entry.reverseSwing)
                }
                Button("Salva serramento", action: confirm)
            }
            .navigationTitle("Serramento")
            .alert("Impossibile salvare il serramento", isPresented: Binding(
                get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
                    Button("OK") { error = "" }
                } message: { Text(error) }
            .sheet(item: $measuring) { target in
                DistoMeasureSheet(connection: disto, title: target.rawValue) { applyDisto($0, to: target) }
            }
            .onDisappear { if ownsDisto { disto.stop() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva", action: confirm).accessibilityIdentifier("saveOpening")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if let focused {
                        Button("Misura DISTO") { measure(focused) }
                        Spacer()
                        Button("Salva", action: confirm)
                    }
                }
            }
        }
    }

    private func confirm() {
        focused = nil
        guard let w = SurveyRecord.meters(width), let h = SurveyRecord.meters(height),
              let horizontal = SurveyRecord.meters(horizontalReference == .left ? offset : right),
              let vertical = entry.kind.hasSill ? SurveyRecord.meters(verticalReference == .floor ? sill : above) : 0,
              horizontal >= 0, vertical >= 0 else {
            error = "Inserisci misure valide in metri."
            return
        }
        do {
            let value = try entry.resized(width: w, height: h, horizontal: horizontal, vertical: vertical,
                fromRight: horizontalReference == .right, fromCeiling: verticalReference == .ceiling,
                wallLength: wallLength, wallHeight: record.wallHeight(entry.wallIndex))
            try save(value)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func measure(_ target: Dimension) {
        focused = nil
        measuring = target
    }

    private func dimension(_ target: Dimension, value: Binding<String>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(target.rawValue + " (m)").font(.subheadline)
                TextField("Metri", text: value)
                    .keyboardType(.decimalPad).focused($focused, equals: target)
                    .accessibilityLabel(target.rawValue + " in metri")
            }
            Button("Misura DISTO") { measure(target) }
                .buttonStyle(.borderless).accessibilityLabel("Misura DISTO, " + target.rawValue)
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
    @StateObject private var disto: DistoConnection
    private let ownsDisto: Bool
    let project: String
    let showPlanName: Bool
    let saved: (SurveyRecord) throws -> Void

    private enum Dimension { case width, depth, reference }

    init(project: String, planName: String = "Piano terra", roomName: String,
         showPlanName: Bool, sharedDisto: DistoConnection? = nil, saved: @escaping (SurveyRecord) throws -> Void) {
        _disto = StateObject(wrappedValue: sharedDisto ?? DistoConnection())
        ownsDisto = sharedDisto == nil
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
                    DistoDistanceField(title: "Larghezza (m)", text: $width, connection: disto, identifier: "sketchWidth")
                    DistoDistanceField(title: "Profondità (m)", text: $depth, connection: disto, identifier: "sketchDepth")
                    distanceMenu
                } else {
                    if background == nil { Toggle("Aggancia a orizzontale e verticale", isOn: $orthogonal) }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Ricalca una planimetria da foto", systemImage: "photo")
                    }.disabled(!points.isEmpty)
                    Button("Importa PDF o immagine da File") { chooseBackground = true }.disabled(!points.isEmpty)
                    if background != nil && metersPerImageWidth == nil {
                        Text("Tocca i due estremi di una misura nota sulla planimetria.")
                        DistoDistanceField(title: "Distanza reale in metri", text: $reference, connection: disto)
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
            .onDisappear { if ownsDisto { disto.stop() } }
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
                }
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
