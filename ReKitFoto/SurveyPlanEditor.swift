import SwiftUI

enum SurveyOpeningKind: String, Codable, CaseIterable, Identifiable {
    case door = "Porta", window = "Finestra", sliding = "Porta scorrevole", french = "Portafinestra"
    var id: Self { self }
    var glazed: Bool { self == .window || self == .french }
    var layer: String {
        switch self {
        case .door: return "PORTE"
        case .window: return "FINESTRE"
        case .sliding: return "PORTE_SCORREVOLI"
        case .french: return "PORTE_FINESTRE"
        }
    }
}

struct SurveyOpening: Codable, Identifiable {
    var id = UUID()
    var wallIndex: Int
    var kind = SurveyOpeningKind.door
    var offset = 0.0
    var width = 0.8
    var height = 2.1
    var sill = 0.0
    var reverseHinge = false
    var reverseSwing = false
    var leaves = 1

    func symbol(in walls: [SurveyWall]) -> SurveyOpeningSymbol? {
        guard walls.indices.contains(wallIndex), walls[wallIndex].length > 0.001 else { return nil }
        let wall = walls[wallIndex], length = wall.length
        guard (offset + width) <= length + 0.0001 else { return nil }
        let ux = (wall.x2 - wall.x1) / length, uz = (wall.z2 - wall.z1) / length
        func point(_ along: Double, _ across: Double) -> (Double, Double) {
            (wall.x1 + along * ux - across * uz, wall.z1 + along * uz + across * ux)
        }
        func line(_ a: (Double, Double), _ b: (Double, Double)) -> SurveyWall {
            .init(x1: a.0, z1: a.1, x2: b.0, z2: b.1)
        }
        let start = offset, end = offset + width
        let cut = line(point(start, 0), point(end, 0))
        var geometry = [line(point(start, -0.05), point(start, 0.05)), line(point(end, -0.05), point(end, 0.05))]
        if kind == .window {
            geometry += [-0.04, 0, 0.04].map { line(point(start, $0), point(end, $0)) }
        } else if kind == .sliding {
            geometry += [line(point(start, 0.035), point(start + width * 0.6, 0.035)),
                         line(point(start + width * 0.4, -0.035), point(end, -0.035))]
        } else {
            let hinges: [(hinge: Double, direction: Double, radius: Double)] = leaves == 2
                ? [(start, 1, width / 2), (end, -1, width / 2)]
                : [(reverseHinge ? end : start, reverseHinge ? -1 : 1, width)]
            let side = reverseSwing ? -1.0 : 1.0
            for (hinge, direction, radius) in hinges {
                geometry.append(line(point(hinge, 0), point(hinge, side * radius)))
                let arc = (0...12).map { step in
                    let angle = Double(step) * .pi / 24
                    return point(hinge + direction * radius * cos(angle), side * radius * sin(angle))
                }
                geometry += zip(arc, arc.dropFirst()).map { line($0.0, $0.1) }
            }
        }
        return SurveyOpeningSymbol(cut: cut, geometry: geometry, layer: kind.layer)
    }
}

struct SurveyOpeningSymbol {
    let cut: SurveyWall
    let geometry: [SurveyWall]
    let layer: String
}

struct SurveyPlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var record: SurveyRecord
    @State private var history: [SurveyRecord] = []
    @State private var selected = 0
    @State private var measure = ""
    @State private var error = ""
    @State private var opening: SurveyOpening?
    @State private var offsetX = ""
    @State private var offsetZ = ""
    @State private var rotation = ""
    @State private var anchor = 0
    @State private var thickness = "0,15"
    @State private var showMove = false
    @State private var roomIndex = 0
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

    var body: some View {
        NavigationStack {
            Form {
                SurveyCanvas(walls: record.walls, openings: record.openings, reference: selected,
                             wallPicked: { selected = $0 }, openingSymbols: symbols).frame(height: 240)
                if !record.walls.isEmpty {
                    Section("Quote DISTO") {
                        Picker("Parete", selection: $selected) {
                            ForEach(record.walls.indices, id: \.self) { index in
                                Text("Parete \(index + 1) · \(record.walls[index].length.formatted(.number.precision(.fractionLength(2)))) m").tag(index)
                            }
                        }
                        TextField("Nuova lunghezza in metri", text: $measure).keyboardType(.decimalPad)
                        DistoControls(connection: disto) { measure = String($0) }
                        Button("Applica alla parete", action: applyLength).disabled(measure.isEmpty)
                    }
                    Section("Porte e finestre") {
                        Button("Aggiungi apertura sulla parete \(selected + 1)") {
                            guard let wall = selectedWall else { return }
                            opening = SurveyOpening(wallIndex: selected, offset: max(0, (wall.length - 0.8) / 2), width: min(0.8, wall.length))
                        }
                        ForEach(typed) { item in
                            Button { opening = item } label: {
                                LabeledContent(item.kind.rawValue, value: "Parete \(item.wallIndex + 1) · \(item.width.formatted(.number.precision(.fractionLength(2)))) m")
                            }
                        }.onDelete(perform: deleteOpenings)
                    }
                    roomsSection
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Modifica rilievo")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Salva") {
                        do { try save(record); dismiss() } catch { self.error = error.localizedDescription }
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Torna indietro") {
                        if let previous = history.popLast() { record = previous; error = "" }
                    }.disabled(history.isEmpty)
                }
            }
            .onDisappear { disto.stop() }
            .sheet(item: $opening) { entry in
                OpeningEditor(entry: entry, wallLength: record.walls[entry.wallIndex].length, save: addOpening)
            }
        }
    }

    private var roomsSection: some View {
        Section("Locali e RAI") {
            if let rooms = record.rooms, !rooms.isEmpty {
                Picker("Locale", selection: $roomIndex) {
                    ForEach(rooms.indices, id: \.self) { index in Text(rooms[index].name).tag(index) }
                }
                if rooms.indices.contains(roomIndex) { rai(rooms[roomIndex]) }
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
        return VStack(alignment: .leading, spacing: 5) {
            if let area = room.areaM2, area > 0 {
                Text("Pavimento \(area.formatted(.number.precision(.fractionLength(2)))) m²")
                Text("Superficie finestrata inserita \(glazed.formatted(.number.precision(.fractionLength(2)))) m²")
                Text("Rapporto \((glazed / area).formatted(.percent.precision(.fractionLength(1)))) · 1/8: \(glazed >= area / 8 ? "raggiunto" : "inferiore") · 1/10: \(glazed >= area / 10 ? "raggiunto" : "inferiore")")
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

    private func update(_ change: (inout SurveyRecord) -> Void) {
        history.append(record)
        change(&record)
        record.merged = nil
        error = ""
    }

    private func applyLength() {
        guard let wall = selectedWall, let length = number(measure), (0.09...100).contains(length), wall.length > 0.001 else {
            error = "Inserisci una lunghezza tra 0,09 e 100 m."; return
        }
        let deltaX = (wall.x2 - wall.x1) * (length / wall.length - 1)
        let deltaZ = (wall.z2 - wall.z1) * (length / wall.length - 1)
        let range = record.rooms?.first { ($0.wallStart..<($0.wallStart + $0.wallCount)).contains(selected) }
            .map { $0.wallStart..<($0.wallStart + $0.wallCount) } ?? record.walls.indices
        var updated = record.walls
        for i in range {
            if hypot(updated[i].x1 - wall.x2, updated[i].z1 - wall.z2) < 0.08 {
                updated[i].x1 += deltaX; updated[i].z1 += deltaZ
            }
            if hypot(updated[i].x2 - wall.x2, updated[i].z2 - wall.z2) < 0.08 {
                updated[i].x2 += deltaX; updated[i].z2 += deltaZ
            }
        }
        guard range.allSatisfy({ updated[$0].length >= 0.05 }),
              typed.allSatisfy({ $0.symbol(in: updated) != nil }) else {
            error = "Con questa quota una parete o un’apertura non rientra più nel contorno."
            return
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
                                       method: room.method, areaM2: area, openingStart: room.openingStart, openingCount: room.openingCount)
                }
                let areas = plan.rooms?.compactMap(\.areaM2) ?? []
                plan.areaM2 = areas.count == rooms.count ? areas.reduce(0, +) : nil
            }
        }
        measure = ""
    }

    private func closedArea(_ edges: [SurveyWall]) -> Double? {
        guard let initial = edges.first, edges.count >= 3 else { return nil }
        var remaining = Array(edges.dropFirst()), x = initial.x2, z = initial.z2
        var area = initial.x1 * z - x * initial.z1
        while !remaining.isEmpty {
            guard let index = remaining.firstIndex(where: {
                min(hypot($0.x1 - x, $0.z1 - z), hypot($0.x2 - x, $0.z2 - z)) < 0.10
            }) else { return nil }
            let edge = remaining.remove(at: index)
            let forward = hypot(edge.x1 - x, edge.z1 - z) < 0.10
            let nextX = forward ? edge.x2 : edge.x1, nextZ = forward ? edge.z2 : edge.z1
            area += x * nextZ - nextX * z
            x = nextX; z = nextZ
        }
        guard hypot(x - initial.x1, z - initial.z1) < 0.10 else { return nil }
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
            for index in (plan.furniture ?? []).indices where plan.furniture?[index].roomIndex == roomIndex {
                let outline = plan.furniture?[index].outline.map(transform) ?? []
                plan.furniture?[index].outline = outline
            }
        }
    }
}
private struct OpeningEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: SurveyOpening
    let wallLength: Double
    let save: (SurveyOpening) throws -> Void
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Tipo", selection: $entry.kind) {
                    ForEach(SurveyOpeningKind.allCases) { Text($0.rawValue).tag($0) }
                }
                dimension("Distanza dall’inizio parete (m)", value: $entry.offset)
                dimension("Larghezza (m)", value: $entry.width)
                dimension("Altezza (m)", value: $entry.height)
                if entry.kind.glazed { dimension("Quota davanzale o soglia (m)", value: $entry.sill) }
                if entry.kind == .door || entry.kind == .french {
                    Stepper("Ante: \(entry.leaves)", value: $entry.leaves, in: 1...2)
                    if entry.leaves == 1 { Toggle("Inverti cerniera", isOn: $entry.reverseHinge) }
                    Toggle("Inverti verso di apertura", isOn: $entry.reverseSwing)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Porte e finestre")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salva") {
                        guard (0...wallLength).contains(entry.offset), (0.1...wallLength).contains(entry.width),
                              entry.offset + entry.width <= wallLength + 0.0001,
                              (0.1...5).contains(entry.height), (0...5).contains(entry.sill) else {
                            error = "Controlla le misure, l’apertura deve rientrare nella parete."
                            return
                        }
                        do { try save(entry) } catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
    }

    private func dimension(_ label: String, value: Binding<Double>) -> some View {
        LabeledContent(label) {
            TextField("Metri", value: value, format: .number.precision(.fractionLength(0...3)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
}
