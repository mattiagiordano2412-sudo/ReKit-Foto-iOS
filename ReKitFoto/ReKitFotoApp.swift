import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main struct ReKitFotoApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            SplashScreen { Home() }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = scenePhase == .active }
                .onChange(of: scenePhase) { phase in
                    UIApplication.shared.isIdleTimerDisabled = phase == .active
                }
        }
    }
}

struct SplashScreen<Content: View>: View {
    private let onAnimationFinish: () -> Content
    @State private var constructionOpacity = 1.0
    @State private var flashOpacity = 0.0
    @State private var irisProgress = 0.0
    @State private var logoOpacity = 0.0
    @State private var darkStage = false
    @State private var completed = false

    init(onAnimationFinish: @escaping () -> Content) {
        self.onAnimationFinish = onAnimationFinish
    }

    var body: some View {
        if completed {
            onAnimationFinish()
        } else {
            intro.task { await runAnimation() }
        }
    }

    private var intro: some View {
        ZStack {
            Color(red: 0.125, green: 0.129, blue: 0.122).ignoresSafeArea()
            if !darkStage {
                Image("ConstructionBackground")
                    .resizable()
                    .scaledToFill()
                    .opacity(constructionOpacity)
                    .ignoresSafeArea()
                    .transition(.opacity)
                Color(red: 0.95, green: 0.945, blue: 0.925).opacity(0.18).ignoresSafeArea()
            } else {
                ZStack {
                    Circle().fill(Color(red: 0.08, green: 0.09, blue: 0.085))
                        .frame(width: 310, height: 310)
                    Image("RekitFotoLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 260, height: 220)
                        .opacity(logoOpacity)
                        .mask(ApertureMask(progress: irisProgress))
                    IrisBlades(progress: irisProgress)
                        .frame(width: 310, height: 310)
                }
                .compositingGroup()
            }
            Color.white.opacity(flashOpacity).ignoresSafeArea()
        }
    }

    private func runAnimation() async {
        try? await Task.sleep(nanoseconds: 800_000_000)
        withAnimation(.easeIn(duration: 0.1)) { flashOpacity = 1 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        withAnimation(.easeOut(duration: 0.2)) { flashOpacity = 0 }
        try? await Task.sleep(nanoseconds: 200_000_000)
        withAnimation(.linear(duration: 0.01)) {
            constructionOpacity = 0
            darkStage = true
        }
        withAnimation(.easeInOut(duration: 1.1)) {
            irisProgress = 1
            logoOpacity = 1
        }
        try? await Task.sleep(nanoseconds: 1_700_000_000)
        withAnimation(.easeOut(duration: 0.25)) { logoOpacity = 0 }
        withAnimation(.easeInOut(duration: 0.6)) { irisProgress = 0 }
        try? await Task.sleep(nanoseconds: 650_000_000)
        if !Task.isCancelled { completed = true }
    }
}

private struct ApertureMask: Shape {
    var progress: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * (0.06 + 0.40 * progress)
        var path = Path()
        for index in 0..<8 {
            let angle = Double(index) * .pi / 4 - .pi / 2 + progress * .pi / 8
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius,
                                y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct IrisBlades: View {
    var progress: Double
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) * 0.47
            let inner = outer * (0.06 + 0.78 * progress)
            for index in 0..<8 {
                let outerAngle = Double(index) * .pi / 4 - .pi / 2
                let innerAngle = outerAngle + progress * .pi / 8
                let points = [
                    CGPoint(x: center.x + CGFloat(cos(innerAngle)) * inner, y: center.y + CGFloat(sin(innerAngle)) * inner),
                    CGPoint(x: center.x + CGFloat(cos(outerAngle)) * outer, y: center.y + CGFloat(sin(outerAngle)) * outer),
                    CGPoint(x: center.x + CGFloat(cos(outerAngle + .pi / 4)) * outer, y: center.y + CGFloat(sin(outerAngle + .pi / 4)) * outer),
                    CGPoint(x: center.x + CGFloat(cos(innerAngle + .pi / 4)) * inner, y: center.y + CGFloat(sin(innerAngle + .pi / 4)) * inner)
                ]
                var path = Path(); path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }; path.closeSubpath()
                context.fill(path, with: .color(index.isMultiple(of: 2) ? Color(white: 0.22) : Color(white: 0.17)))
                context.stroke(path, with: .color(Color(red: 0.90, green: 0.88, blue: 0.84)), lineWidth: 1.5)
            }
        }
    }
}

struct Home: View {
    private let archive = PhotoArchive(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ReKitFoto", isDirectory: true))
    @AppStorage("rekitProject") private var projectId = ""
    @State private var projects: [Project] = []
    @State private var captures: [Capture] = []
    @State private var roomId = ""
    @State private var workId = ""
    @State private var stage = "Durante"
    @State private var note = ""
    @State private var selecting: Set<String> = []
    @State private var package: URL?
    @State private var wantsCatalog = false
    @State private var wantsCamera = false
    @State private var wantsExport = false
    @State private var alert = ""
    @State private var busy = false
    private let green = Color(red: 0, green: 0.35, blue: 0.31)

    private var project: Project? { projects.first { $0.id == projectId } }
    private var room: Room? { project?.rooms.first { $0.id == roomId } }
    private var works: [Work] {
        (project?.works ?? []).filter { item in
            guard let room, !item.room.isEmpty else { return true }
            return item.room.localizedCaseInsensitiveCompare(room.name) == .orderedSame
        }
    }
    private var photos: [Capture] { captures.filter { $0.projectId == projectId } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Lavorazione") {
                    if !projects.isEmpty {
                        Picker("Progetto", selection: $projectId) {
                            ForEach(projects) { Text($0.projectName).tag($0.id) }
                        }
                        Picker("Locale", selection: $roomId) {
                            Text("Cantiere / senza locale").tag("")
                            ForEach(project?.rooms ?? []) { Text($0.label).tag($0.id) }
                        }
                        Picker("Voce", selection: $workId) {
                            Text("Documentazione generale").tag("")
                            ForEach(works) { Text($0.label).tag($0.id) }
                        }
                        Picker("Fase dello scatto", selection: $stage) {
                            ForEach(["Prima", "Durante", "Dopo"], id: \.self) { Text($0) }
                        }.pickerStyle(.segmented)
                        TextField("Nota sulla lavorazione", text: $note, axis: .vertical)
                            .lineLimit(2...4)
                        Button { wantsCamera = true } label: {
                            Label("Scatta foto", systemImage: "camera")
                        }.disabled(busy)
                        if let project {
                            NavigationLink {
                                RoomSurveysView(root: archive.root, projectId: project.id, roomName: room?.name ?? "")
                            } label: {
                                Label("Disegna rilievo", systemImage: "viewfinder")
                            }
                        }
                    } else {
                        Text("Importa il catalogo esportato da ReKit per vedere i locali, i SAL e le varianti.")
                    }
                }
                Section("Foto sul telefono") {
                    Text("\(photos.count) foto nel progetto").foregroundStyle(.secondary)
                    if !photos.isEmpty {
                        Button("Prepara pacchetto foto") {
                            selecting = Set(photos.prefix(30).map(\.id))
                            wantsExport = true
                        }.disabled(busy)
                    }
                    if let package {
                        ShareLink(item: package) { Label("Condividi pacchetto", systemImage: "square.and.arrow.up") }
                    }
                }
                Section {
                    Button { wantsCatalog = true } label: {
                        Label("Importa catalogo da Revit", systemImage: "folder")
                    }
                }
            }
            .navigationTitle("ReKit Foto")
            .tint(green)
            .onAppear(perform: reload)
            .onChange(of: projectId) { _ in roomId = ""; workId = ""; package = nil }
            .onChange(of: roomId) { _ in workId = "" }
            .fileImporter(isPresented: $wantsCatalog, allowedContentTypes: [.json]) { outcome in
                do { projectId = try archive.importCatalog(from: outcome.get()).id; reload() }
                catch { alert = error.localizedDescription }
            }
            .sheet(isPresented: $wantsCamera) {
                Camera { image in wantsCamera = false; if let image { save(image) } }
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $wantsExport) { selectionSheet }
            .alert("ReKit Foto", isPresented: Binding(get: { !alert.isEmpty }, set: { if !$0 { alert = "" } })) {
                Button("OK") { alert = "" }
            } message: { Text(alert) }
        }
    }

    private var selectionSheet: some View {
        NavigationStack {
            List(photos) { item in
                Toggle(isOn: Binding(get: { selecting.contains(item.id) }, set: { value in
                    if value { selecting.insert(item.id) } else { selecting.remove(item.id) }
                })) {
                    VStack(alignment: .leading) {
                        Text("\(item.room) · \(item.stage)")
                        Text(item.work).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Foto da esportare")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { wantsExport = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Prepara") {
                        guard let project else { return }
                        do { package = try archive.bundle(project: project, selection: selecting); wantsExport = false }
                        catch { wantsExport = false; alert = error.localizedDescription }
                    }.disabled(!(1...30).contains(selecting.count))
                }
            }
        }
    }

    private func reload() {
        projects = archive.projects()
        captures = archive.captures()
        if project == nil { projectId = projects.first?.id ?? "" }
    }

    private func save(_ image: UIImage) {
        guard let project else { return }
        let selectedWork = works.first { $0.id == workId }
        let id = UUID().uuidString.lowercased()
        let capture = Capture(id: id, projectId: project.id, capturedAt: ISO8601DateFormatter().string(from: Date()),
            roomId: room?.id ?? "", room: room?.name ?? fallbackRoom(selectedWork), roomLevel: room?.level ?? "",
            stage: stage, note: String(note.prefix(500)), workId: selectedWork?.id ?? "",
            workGroup: selectedWork?.group ?? "", workNumber: selectedWork?.number ?? "",
            workCode: selectedWork?.code ?? "", work: selectedWork?.description ?? "Documentazione generale",
            image: "photos/\(id).jpg")
        busy = true
        defer { busy = false }
        let factor = min(1, 2400 / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * factor), height: max(1, image.size.height * factor))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.86) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        do { try archive.add(capture, jpeg: jpeg); note = ""; reload() }
        catch { alert = error.localizedDescription }
    }
    private func fallbackRoom(_ work: Work?) -> String {
        guard let room = work?.room, !room.isEmpty else { return "Cantiere" }
        return room
    }
}

struct Camera: UIViewControllerRepresentable {
    let finished: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finished) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let finished: (UIImage?) -> Void
        init(_ finished: @escaping (UIImage?) -> Void) { self.finished = finished }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finished(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finished(info[.originalImage] as? UIImage)
        }
    }
}
