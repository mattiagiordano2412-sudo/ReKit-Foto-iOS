import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

let rekitBlue = Color(red: 0, green: 0.427, blue: 0.553)

struct Home: View {
    private let archive = PhotoArchive(root: Home.archiveFolder)
    private static let archiveFolder: URL = {
        let base = URL.applicationSupportDirectory
        #if DEBUG && targetEnvironment(simulator)
        if let session = ProcessInfo.processInfo.environment["REKIT_UI_SESSION"],
           let uuid = UUID(uuidString: session) {
            return base.appendingPathComponent("ReKit-UI-" + uuid.uuidString, isDirectory: true)
        }
        #endif
        return base.appendingPathComponent("ReKitFoto", isDirectory: true)
    }()
    @AppStorage("rekitProject") private var projectId = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var projects: [Project] = []
    @State private var photos: [Capture] = []
    @State private var voices: [VoiceCapture] = []
    @State private var cover: UIImage?
    @State private var roomId = ""
    @State private var workId = ""
    @State private var stage = "Durante"
    @State private var demolition = false
    @State private var note = ""
    @State private var message = ""
    @State private var busy = false
    @State private var importer = false
    @State private var fileChoice: FileChoice = .catalog
    @State private var gallery: [PhotosPickerItem] = []
    @State private var sheet: Screen?
    @State private var alertProject: Project?
    @State private var openSurvey = false
    @State private var recorder: AVAudioRecorder?
    @State private var recording: VoiceCapture?
    @State private var sendAfterLink = false
    @State private var pendingPhotoSelection: Set<String>?

    private enum FileChoice {
        case catalog, photos, cover(String), folder
        var types: [UTType] {
            switch self {
            case .catalog: return [.json, .plainText]
            case .folder: return [.folder]
            default: return [.image]
            }
        }
        var multiple: Bool { if case .photos = self { return true }; return false }
    }

    private enum Screen: Identifiable {
        case projects, camera, archive, voices, furnitureLibrary, chooseExport(Bool), share(URL), save(URL)
        var id: String {
            switch self {
            case .projects: return "projects"
            case .camera: return "camera"
            case .archive: return "archive"
            case .voices: return "voices"
            case .furnitureLibrary: return "furnitureLibrary"
            case .chooseExport: return "export"
            case .share: return "share"
            case .save: return "save"
            }
        }
    }

    @State private var pendingPresentation: (() -> Void)?

    private let paper = Color(red: 0.953, green: 0.945, blue: 0.925)
    private let tint = Color(red: 0.882, green: 0.949, blue: 0.973)
    private let photosFolderKey = "revitPhotoFolder"
    private var project: Project? { projects.first { $0.id == projectId } }
    private var room: Room? { project?.rooms.first { $0.id == roomId } }
    private var works: [Work] {
        (project?.works ?? []).filter { item in
            guard let room, !item.room.isEmpty else { return true }
            return item.room.localizedCaseInsensitiveCompare(room.name) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 2) {
                        Text("Rekit").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        Text("Foto").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(red: 0.071, green: 0.639, blue: 0.816))
                    }.frame(maxWidth: .infinity).padding(.vertical, 22)
                        .background(LinearGradient(colors: [Color(red: 0.125, green: 0.129, blue: 0.122),
                                                              Color(red: 0.227, green: 0.216, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 24))
                    projectCard
                    Button { sheet = .furnitureLibrary } label: {
                        HStack {
                            Label("Libreria arredi", systemImage: "shippingbox")
                                .font(.system(size: 18, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }.padding(15).background(tint, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain).foregroundStyle(rekitBlue)
                        .accessibilityIdentifier("openFurnitureLibrary")
                    Button { sheet = .archive } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Foto del progetto").font(.system(size: 18, weight: .semibold))
                                Text("\(photos.count) foto nel progetto · \(voices.count) note vocali")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }.padding(15).background(tint, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain).foregroundStyle(rekitBlue).disabled(project == nil || busy)
                    photoCard
                    deliveryCard
                }.padding(20)
            }
            .background(paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $openSurvey) {
                if let project {
                    RoomSurveysView(root: archive.root, projectId: project.id, roomName: room?.name ?? "")
                }
            }
            .tint(rekitBlue)
            .onAppear {
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["REKIT_UI_FIXTURE"] == "catalog" {
                    try? prepareSimulatorFixture()
                }
                #endif
                reload()
            }
            .onChange(of: projectId) { _ in
                roomId = ""; workId = ""; demolition = false
                reloadProject()
            }
            .onChange(of: roomId) { _ in workId = "" }
            .onChange(of: scenePhase) { phase in
                if phase == .background && recorder != nil { finishVoice() }
            }
            .onChange(of: gallery) { items in
                guard !items.isEmpty else { return }
                let metadata = captureContext()
                gallery = []
                guard let metadata else { return }
                Task { await importGallery(items, context: metadata) }
            }
            .fileImporter(isPresented: $importer, allowedContentTypes: fileChoice.types, allowsMultipleSelection: fileChoice.multiple) {
                handleFiles($0)
            }
            .sheet(item: $sheet, onDismiss: presentPendingSheet, content: activeSheet)
            .alert("ReKit Foto", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
                Button("OK") { message = "" }
            } message: { Text(message) }
            .confirmationDialog("Eliminare il cantiere?", isPresented: Binding(get: { alertProject != nil },
                                                                               set: { if !$0 { alertProject = nil } }),
                                titleVisibility: .visible, presenting: alertProject) { item in
                Button("Elimina tutto", role: .destructive) {
                    do { try archive.deleteProject(item); reload() }
                    catch { reload(); message = error.localizedDescription }
                }
            } message: { _ in Text("Vengono rimossi catalogo, foto, note e rilievi locali di questo cantiere.") }
        }
    }

    private var projectCard: some View {
        card("Cantiere in gestione") {
            if !projects.isEmpty {
                Picker("Cantiere in gestione", selection: $projectId) {
                    ForEach(projects) { Text($0.projectName).tag($0.id) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7).frame(minHeight: 48).background(paper, in: RoundedRectangle(cornerRadius: 12))
            }
            action(project == nil ? "Apri il tuo catalogo ReKit" : "Apri catalogo da Drive o File") { selectFile(.catalog) }.accessibilityIdentifier("importCatalog")
            action("Cantieri in corso · seleziona") { sheet = .projects }.accessibilityIdentifier("chooseProject").disabled(projects.isEmpty)
            GeometryReader { bounds in
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .frame(width: bounds.size.width, height: bounds.size.height).clipped()
                } else {
                    Image("RekitHomeLogo").resizable().scaledToFit()
                        .frame(width: bounds.size.width, height: bounds.size.height)
                }
            }.frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 14))
            action("Imposta anteprima cantiere") { selectFile(.cover(projectId)) }.disabled(project == nil)
            action("Mostra foto caricate") { sheet = .archive }.accessibilityIdentifier("photoArchive").disabled(project == nil)
            action("Disegna rilievo", primary: true) { openSurvey = true }
                .accessibilityIdentifier("drawSurvey")
            if project?.isLocal == true {
                Text("Cantiere locale sul telefono. Apri il catalogo del progetto per inviare foto e note a Revit.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            action("Invia a Revit") {
                if project?.isLocal == true { selectFile(.catalog) }
                else { sendToRevit() }
            }.disabled(project == nil || busy)
        }.disabled(recorder != nil || busy)
    }

    private var photoCard: some View {
        card("Nuova foto") {
            field("Locale") {
                Picker("Locale", selection: $roomId) {
                    Text("Cantiere / senza locale").tag("")
                    ForEach(project?.rooms ?? []) { Text($0.label).tag($0.id) }
                }.labelsHidden()
            }
            Toggle("Demolizione", isOn: $demolition).font(.subheadline)
            field("Lavorazione") {
                Picker("Lavorazione", selection: $workId) {
                    Text("Documentazione generale").tag("")
                    ForEach(works) { Text($0.label).tag($0.id) }
                }.labelsHidden()
            }
            field("Fase dello scatto") {
                Picker("Fase dello scatto", selection: $stage) {
                    ForEach(["Prima", "Durante", "Dopo"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
            }
            field("Nota") {
                TextField("Dettagli della lavorazione", text: $note, axis: .vertical)
                    .lineLimit(2...4).padding(10).background(paper, in: RoundedRectangle(cornerRadius: 12))
            }
            field("Nota vocale") {
                action(recorder == nil ? "Attiva nota vocale" : "Ferma nota vocale", primary: recorder != nil) {
                    if recorder != nil { finishVoice() }
                    else if let context = captureContext() { Task { await startVoice(context) } }
                }
                Text(recorder == nil ? (voices.isEmpty ? "Nessuna nota vocale registrata" : "\(voices.count) note vocali salvate")
                                     : "Registrazione in corso…").font(.footnote).foregroundStyle(.secondary)
                action("Ascolta o rinomina note vocali") { sheet = .voices }.disabled(voices.isEmpty || recorder != nil)
            }
            action("Scatta foto", primary: true) { sheet = .camera }.accessibilityIdentifier("takePhoto").disabled(recorder != nil)
            PhotosPicker(selection: $gallery, maxSelectionCount: 30, matching: .images) {
                control("Scegli dalla galleria")
            }.buttonStyle(.plain).accessibilityIdentifier("photoGallery").disabled(recorder != nil)
            action("Scegli foto da Drive o File") { selectFile(.photos) }.accessibilityIdentifier("photoFiles").disabled(recorder != nil)
        }.disabled(project == nil || busy)
    }

    private var deliveryCard: some View {
        card("Esportazione") {
            action("Condividi ZIP") { sheet = .chooseExport(false) }.accessibilityIdentifier("shareArchive")
            action("Salva ZIP in una cartella") { sheet = .chooseExport(true) }.accessibilityIdentifier("saveArchive")
            action("Collega cartella Revit") { sendAfterLink = false; pendingPhotoSelection = nil; selectFile(.folder) }.accessibilityIdentifier("linkRevitFolder")
        }.disabled(project == nil || busy || recorder != nil)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 19, weight: .semibold)).foregroundStyle(rekitBlue)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.gray.opacity(0.22)) }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ title: String, primary: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) { control(title, primary: primary) }.buttonStyle(.plain)
    }

    private func control(_ title: String, primary: Bool = false) -> some View {
        Text(title).font(.system(size: 15, weight: .medium)).multilineTextAlignment(.center)
            .foregroundStyle(primary ? Color.white : rekitBlue)
            .padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 46)
            .background(primary ? rekitBlue : .white, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(primary ? Color.clear : tint) }
    }

    @ViewBuilder private func activeSheet(_ screen: Screen) -> some View {
        switch screen {
        case .furnitureLibrary:
            SurveyFurnitureLibrary()
        case .camera:
            Camera { image in
                sheet = nil
                if let image, let context = captureContext() {
                    do { try archive.add(context, jpeg: sizedJPEG(image)); note = ""; reloadProject() }
                    catch { message = error.localizedDescription }
                }
            }.ignoresSafeArea()
        case .archive:
            PhotoSelectionScreen(photos: photos, archive: archive, exportMode: false, includesVoice: false,
                                 close: { sheet = nil }, send: { sendToRevit($0) },
                                 remove: { ids in
                                     try archive.deletePhotos(projectId: projectId, selection: ids)
                                     reloadProject()
                                 })
        case .chooseExport(let save):
            PhotoSelectionScreen(photos: photos, archive: archive, exportMode: true, includesVoice: !voices.isEmpty,
                                 close: { sheet = nil }, send: { ids in export(ids, save: save) })
        case .share(let url):
            NavigationStack {
                Form {
                    LabeledContent("Archivio ZIP", value: url.lastPathComponent)
                        .accessibilityIdentifier("archiveFileName")
                    ShareLink(item: url) {
                        Label("Condividi ZIP", systemImage: "square.and.arrow.up")
                    }.accessibilityIdentifier("shareArchiveFile")
                }
                .navigationTitle("Condividi archivio")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { sheet = nil } } }
            }
        case .save(let url):
            SurveyDocumentPicker(destination: .export(url), picked: { _ in sheet = nil }, cancelled: { sheet = nil })
        case .voices:
            VoiceNotesScreen(archive: archive, items: voices, close: { sheet = nil }) { reloadProject() }
        case .projects:
            NavigationStack {
                List(projects) { item in
                    HStack {
                        Button {
                            projectId = item.id; sheet = nil
                        } label: {
                            HStack {
                                Text(item.projectName); Spacer()
                                if item.id == projectId { Image(systemName: "checkmark") }
                            }
                        }
                        Menu {
                            Button("Scegli foto di copertina") {
                                afterClosing { selectFile(.cover(item.id)) }
                            }
                            Button("Elimina cantiere", role: .destructive) {
                                afterClosing { alertProject = item }
                            }
                        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Azioni") }
                    }.buttonStyle(.borderless)
                }.navigationTitle("Cantieri in corso")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { sheet = nil } } }
            }
        }
    }

    private func afterClosing(_ next: @escaping () -> Void) {
        guard sheet != nil else { next(); return }
        pendingPresentation = next
        sheet = nil
    }

    private func presentPendingSheet() {
        let next = pendingPresentation
        pendingPresentation = nil
        next?()
    }

    #if DEBUG && targetEnvironment(simulator)
    private func prepareSimulatorFixture() throws {
        let root = archive.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("sample.json")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let bytes = Data("""
        {"version":1,"projectId":"revit-fixture","projectName":"Casa di prova","rooms":[{"id":"bagno","name":"Bagno","level":"P0","phase":"Progetto"}],"works":[]}
        """.utf8)
        try bytes.write(to: file)
        let imported = try archive.importCatalog(from: file)
        projectId = imported.id
        guard let image = UIImage(named: "RekitHomeLogo"), let photo = image.jpegData(compressionQuality: 0.7) else { return }
        let id = UUID().uuidString.lowercased()
        let capture = Capture(id: id, projectId: imported.id, capturedAt: "2026-11-28T15:00:00Z",
                              roomId: "bagno", room: "Bagno", roomLevel: "P0", stage: "Durante", note: "Foto di prova",
                              workId: "", workGroup: "", workNumber: "", workCode: "", work: "Documentazione generale",
                              image: "photos/" + id + ".jpg")
        try archive.add(capture, jpeg: photo)
    }
    #endif

    private func reload() {
        projects = archive.projects()
        if projects.isEmpty {
            do { projects = [try archive.createLocalProject()] }
            catch { message = "Impossibile preparare l’archivio locale. " + error.localizedDescription }
        }
        if project == nil { projectId = projects.first?.id ?? "" }
        reloadProject()
    }

    private func reloadProject() {
        photos = archive.captures().filter { $0.projectId == projectId }
        voices = archive.voiceNotes(projectId)
        cover = UIImage(contentsOfFile: archive.coverURL(projectId).path)
    }

    private func selectFile(_ choice: FileChoice) { fileChoice = choice; importer = true }

    private func handleFiles(_ result: Result<[URL], Error>) {
        do {
            let items = try result.get()
            guard let first = items.first else { return }
            switch fileChoice {
            case .catalog:
                let imported = try archive.importCatalog(from: first)
                projects = archive.projects()
                if !projects.contains(where: { $0.id == imported.id }) { projects.append(imported) }
                projectId = imported.id
                reloadProject()
            case .folder:
                let access = first.startAccessingSecurityScopedResource()
                defer { if access { first.stopAccessingSecurityScopedResource() } }
                let bookmark = try first.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: photosFolderKey)
                if sendAfterLink {
                    let selection = pendingPhotoSelection
                    sendAfterLink = false; pendingPhotoSelection = nil
                    sendToRevit(selection)
                }
                else { message = "Cartella Revit collegata." }
            case .cover(let id):
                let image = try scopedImage(first)
                try archive.saveCover(projectId: id, jpeg: sizedJPEG(image, maxSide: 1200))
                reloadProject()
            case .photos:
                guard let context = captureContext() else { return }
                var saved = 0
                let chosen = items.prefix(30)
                for item in chosen {
                    do {
                        try archive.add(copyContext(context), jpeg: sizedJPEG(scopedImage(item)))
                        saved += 1
                    } catch { continue }
                }
                reloadProject()
                reportImported(saved, total: chosen.count)
            }
        } catch { sendAfterLink = false; message = error.localizedDescription }
    }

    private func scopedImage(_ url: URL) throws -> UIImage {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = imageThumbnail(source, limit: 2400) else { throw ArchiveError.invalidPhoto }
        return image
    }

    @MainActor private func importGallery(_ items: [PhotosPickerItem], context: Capture) async {
        busy = true
        var saved = 0
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = imageThumbnail(source, limit: 2400) else { continue }
                try archive.add(copyContext(context), jpeg: sizedJPEG(image))
                saved += 1
            } catch { continue }
        }
        busy = false
        reloadProject()
        reportImported(saved, total: items.count)
    }

    private func reportImported(_ saved: Int, total: Int) {
        if saved > 0 { note = "" }
        if saved != total { message = "Foto importate: \(saved) su \(total)." }
    }

    private func captureContext() -> Capture? {
        guard let project else { return nil }
        let work = works.first { $0.id == workId }
        let id = UUID().uuidString.lowercased()
        let label = work?.room ?? ""
        return Capture(id: id, projectId: project.id, capturedAt: ISO8601DateFormatter().string(from: Date()),
                       roomId: room?.id ?? "", room: room?.name ?? (label.isEmpty ? "Cantiere" : label),
                       roomLevel: room?.level ?? "", stage: stage, note: String(note.prefix(500)), workId: work?.id ?? "",
                       workGroup: work?.group ?? "", workNumber: work?.number ?? "", workCode: work?.code ?? "",
                       work: work?.description ?? "Documentazione generale", image: "photos/\(id).jpg",
                       constructionPhase: demolition ? "Demolizione" : nil)
    }

    private func copyContext(_ source: Capture) -> Capture {
        let id = UUID().uuidString.lowercased()
        return Capture(id: id, projectId: source.projectId, capturedAt: source.capturedAt, roomId: source.roomId,
                       room: source.room, roomLevel: source.roomLevel, stage: source.stage, note: source.note,
                       workId: source.workId, workGroup: source.workGroup, workNumber: source.workNumber,
                       workCode: source.workCode, work: source.work, image: "photos/\(id).jpg",
                       constructionPhase: source.constructionPhase)
    }

    @MainActor private func startVoice(_ context: Capture) async {
        let allowed = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) }
        }
        guard allowed else { message = "Autorizza il microfono per registrare la nota."; return }
        guard recorder == nil else { return }
        let voice = VoiceCapture(from: context)
        let session = AVAudioSession.sharedInstance()
        do {
            try archive.prepareVoiceFolder()
            try session.setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
            try session.setActive(true)
            let active = try AVAudioRecorder(url: archive.voiceURL(voice),
                settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                           AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
            guard active.record() else { throw ArchiveError.invalidPhoto }
            recording = voice
            recorder = active
        } catch {
            try? session.setActive(false)
            try? FileManager.default.removeItem(at: archive.voiceURL(voice))
            message = "Impossibile avviare la registrazione vocale."
        }
    }

    private func finishVoice() {
        guard let recorder, let recording else { return }
        recorder.stop()
        self.recorder = nil
        self.recording = nil
        defer { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        do {
            let file = archive.voiceURL(recording)
            let size = (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            guard size > 32, size <= 16_000_000 else { throw ArchiveError.packageTooLarge }
            try archive.saveVoice(recording)
            reloadProject()
        } catch {
            try? FileManager.default.removeItem(at: archive.voiceURL(recording))
            message = "Impossibile salvare la nota vocale."
        }
    }

    private func export(_ ids: Set<String>, save: Bool) {
        guard let project else { return }
        do {
            let file = try archive.bundle(project: project, selection: ids)
            afterClosing { sheet = save ? .save(file) : .share(file) }
        } catch { afterClosing { message = error.localizedDescription } }
    }

    private func sendToRevit(_ ids: Set<String>? = nil) {
        guard let project else { return }
        if project.isLocal {
            afterClosing { message = "Per questo cantiere locale puoi salvare o condividere lo ZIP. L’invio diretto richiede il catalogo Revit del progetto." }
            return
        }
        guard let bookmark = UserDefaults.standard.data(forKey: photosFolderKey) else {
            sendAfterLink = true
            pendingPhotoSelection = ids
            afterClosing { selectFile(.folder) }
            return
        }
        let photosKey = "revitPhotosSent." + project.id
        let notesKey = "revitVoiceSent." + project.id
        let sentPhotos = Set(UserDefaults.standard.stringArray(forKey: photosKey) ?? [])
        let sentVoice = UserDefaults.standard.dictionary(forKey: notesKey) as? [String: String] ?? [:]
        let remaining = photos.filter { ids?.contains($0.id) ?? !sentPhotos.contains($0.id) }.map(\.id)
        let unsent = ids == nil ? voices.filter { sentVoice[$0.id] != ($0.titleUpdatedAt ?? $0.capturedAt) } : []
        guard !remaining.isEmpty || !unsent.isEmpty else {
            afterClosing { message = "Non ci sono nuove foto o note vocali da inviare." }; return
        }
        busy = true
        sheet = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var deliveredPhotos = sentPhotos
            var deliveredVoices = sentVoice
            let result = Result {
                let batches = (max(remaining.count, unsent.count) + 29) / 30
                for batch in 0..<batches {
                    let photoIds = Set(remaining.dropFirst(batch * 30).prefix(30))
                    let notes = unsent.dropFirst(batch * 30).prefix(30)
                    let file = try archive.bundle(project: project, selection: photoIds, voiceIds: Set(notes.map(\.id)))
                    try SurveyRevitFolder.write(file, bookmark: bookmark)
                    deliveredPhotos.formUnion(photoIds)
                    for item in notes { deliveredVoices[item.id] = item.titleUpdatedAt ?? item.capturedAt }
                    UserDefaults.standard.set(Array(deliveredPhotos), forKey: photosKey)
                    UserDefaults.standard.set(deliveredVoices, forKey: notesKey)
                }
            }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success: message = "Foto e note disponibili nella cartella Revit."
                case .failure(let error): message = error.localizedDescription
                }
            }
        }
    }
}

private func sizedJPEG(_ image: UIImage, maxSide: CGFloat = 2400) -> Data {
    let longest = max(1, image.size.width * image.scale, image.size.height * image.scale)
    let factor = min(1, maxSide / longest) * image.scale
    let size = CGSize(width: max(1, image.size.width * factor), height: max(1, image.size.height * factor))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.86) { _ in
        image.draw(in: CGRect(origin: .zero, size: size))
    }
}

private func imageThumbnail(_ source: CGImageSource, limit: Int) -> UIImage? {
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                   kCGImageSourceCreateThumbnailWithTransform: true,
                                   kCGImageSourceThumbnailMaxPixelSize: limit]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
}
private struct PhotoSelectionScreen: View {
    @State var photos: [Capture]
    let archive: PhotoArchive
    let exportMode: Bool
    let includesVoice: Bool
    let close: () -> Void
    let send: (Set<String>) -> Void
    var remove: ((Set<String>) throws -> Void)? = nil
    @State private var selected: Set<String> = []
    @State private var preview: Capture?
    @State private var stage = "Tutte le fasi"
    private var visible: [Capture] { photos.filter { stage == "Tutte le fasi" || $0.stage == stage } }
    private var allVisibleSelected: Bool { visible.allSatisfy { selected.contains($0.id) } }
    @State private var confirm = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            List {
                if photos.isEmpty {
                    Text(includesVoice ? "Puoi esportare le note vocali di questo cantiere." : "Nessuna foto archiviata.")
                        .foregroundStyle(.secondary)
                }
                if !photos.isEmpty {
                    Picker("Fase", selection: $stage) {
                        ForEach(["Tutte le fasi", "Prima", "Durante", "Dopo"], id: \.self) { Text($0).tag($0) }
                    }
                }
                ForEach(visible) { photo in
                    HStack(spacing: 12) {
                        Button {
                            if !selected.insert(photo.id).inserted { selected.remove(photo.id) }
                        } label: {
                            Image(systemName: selected.contains(photo.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title2).frame(minWidth: 34, minHeight: 44)
                        }.buttonStyle(.borderless).accessibilityLabel("Seleziona foto")
                        Button { preview = photo } label: {
                            HStack {
                                let source = CGImageSourceCreateWithURL(archive.photoURL(photo) as CFURL, nil)
                                if let source, let thumbnail = imageThumbnail(source, limit: 192) {
                                    Image(uiImage: thumbnail).resizable().scaledToFill()
                                        .frame(width: 68, height: 58).clipped()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(photo.room).font(.headline)
                                    Text([photo.constructionPhase, photo.stage, photo.work].compactMap { $0 }
                                        .filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline)
                                    if !photo.note.isEmpty { Text(photo.note).font(.caption).lineLimit(2) }
                                }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if exportMode && selected.count > 30 { Text("Seleziona al massimo 30 foto.").foregroundStyle(.secondary) }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(exportMode ? "Foto da esportare" : "Foto archiviate")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi", action: close) }
                ToolbarItem(placement: .primaryAction) {
                    Button(allVisibleSelected ? "Deseleziona" : "Seleziona tutte") {
                        let ids = Set(visible.map(\.id))
                        if allVisibleSelected { selected.subtract(ids) } else { selected.formUnion(ids) }
                    }.disabled(visible.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    if remove != nil {
                        Button("Elimina", role: .destructive) { confirm = true }.disabled(selected.isEmpty)
                    }
                    Spacer()
                    Button(exportMode ? "Esporta" : "Invia selezionate") { send(selected) }
                        .buttonStyle(.borderedProminent).disabled(selected.isEmpty && !includesVoice || (exportMode && selected.count > 30))
                }.padding().background(.regularMaterial)
            }
            .onAppear { if exportMode { selected = Set(photos.prefix(30).map(\.id)) } }
            .confirmationDialog("Eliminare le foto selezionate?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) {
                    do {
                        try remove?(selected)
                        photos.removeAll { selected.contains($0.id) }
                        selected.removeAll()
                    } catch { self.error = error.localizedDescription }
                }
            }
            .sheet(item: $preview) { photo in
                NavigationStack {
                    ScrollView {
                        if let source = CGImageSourceCreateWithURL(archive.photoURL(photo) as CFURL, nil),
                           let image = imageThumbnail(source, limit: 2200) {
                            Image(uiImage: image).resizable().scaledToFit()
                        }
                        if !photo.note.isEmpty { Text(photo.note).padding() }
                    }.navigationTitle(photo.room).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Chiudi") { preview = nil } }
                }
            }
        }
    }
}

private struct VoiceNotesScreen: View {
    let archive: PhotoArchive
    @State var items: [VoiceCapture]
    let close: () -> Void
    let changed: () -> Void
    @State private var player: AVAudioPlayer?
    @State private var editing: VoiceCapture?
    @State private var title = ""
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty { Text("Nessuna nota vocale archiviata.").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    HStack {
                        Button {
                            do {
                                if player?.url == archive.voiceURL(item), player?.isPlaying == true {
                                    player?.pause()
                                } else {
                                    try AVAudioSession.sharedInstance().setCategory(.playback)
                                    player = try AVAudioPlayer(contentsOf: archive.voiceURL(item))
                                    player?.play()
                                }
                            } catch { message = error.localizedDescription }
                        } label: {
                            Image(systemName: "play.circle").font(.title2)
                        }.buttonStyle(.borderless).accessibilityLabel("Ascolta nota")
                        VStack(alignment: .leading) {
                            Text(item.label).font(.headline)
                            Text(item.room).font(.caption)
                        }
                        Spacer()
                        Button("Rinomina") { title = item.title ?? ""; editing = item }
                            .buttonStyle(.borderless)
                    }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle("Note vocali")
            .toolbar { Button("Chiudi", action: close) }
            .onDisappear { player?.stop() }
            .sheet(item: $editing) { item in
                NavigationStack {
                    Form { TextField("Titolo", text: $title) }
                        .navigationTitle("Rinomina nota")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Annulla") { editing = nil } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Salva") {
                                    var updated = item
                                    updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                                    updated.titleUpdatedAt = ISO8601DateFormatter().string(from: Date())
                                    do {
                                        try archive.saveVoice(updated)
                                        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = updated }
                                        editing = nil
                                        changed()
                                    } catch { message = error.localizedDescription; editing = nil }
                                }
                            }
                        }
                }.presentationDetents([.medium])
            }
        }
    }
}
