import Foundation

struct Project: Codable, Identifiable {
    let version: Int
    let projectId: String
    let projectName: String
    let rooms: [Room]
    let works: [Work]
    var id: String { projectId }
    var isLocal: Bool { projectId.hasPrefix("locale-") }
}
struct Room: Codable, Identifiable {
    let id: String
    let name: String
    let level: String
    let phase: String
    var label: String { [name, level, phase].filter { !$0.isEmpty }.joined(separator: " · ") }
}
struct Work: Codable, Identifiable {
    let id: String
    let group: String
    let number: String
    let code: String
    let description: String
    let room: String
    var label: String { "\(group) · \(number) \(description)" }
}
struct Capture: Codable, Identifiable {
    let id: String
    let projectId: String
    let capturedAt: String
    let roomId: String
    let room: String
    let roomLevel: String
    let stage: String
    let note: String
    let workId: String
    let workGroup: String
    let workNumber: String
    let workCode: String
    let work: String
    let image: String
    var constructionPhase: String?
}
struct VoiceCapture: Codable, Identifiable {
    let id: String
    let projectId: String
    let capturedAt: String
    let roomId: String
    let room: String
    let roomLevel: String
    let stage: String
    let note: String
    let workId: String
    let workGroup: String
    let workNumber: String
    let workCode: String
    let work: String
    let audio: String
    let file: String
    var title: String?
    var titleUpdatedAt: String?

    init(from photo: Capture) {
        id = photo.id; projectId = photo.projectId; capturedAt = photo.capturedAt
        roomId = photo.roomId; room = photo.room; roomLevel = photo.roomLevel
        stage = photo.stage; note = photo.note; workId = photo.workId
        workGroup = photo.workGroup; workNumber = photo.workNumber; workCode = photo.workCode; work = photo.work
        audio = id + ".m4a"; file = "voice-notes/" + audio
    }

    var label: String { title ?? room + " · " + stage }
}

struct PhotoBatch: Encodable {
    let version = 2
    let projectId: String
    let photos: [Capture]
    let voiceNotes: [VoiceCapture]
}

enum ArchiveError: LocalizedError {
    case invalidCatalog, invalidPhoto, invalidSelection, packageTooLarge
    var errorDescription: String? {
        switch self {
        case .invalidCatalog: return "Il catalogo ReKit non è valido."
        case .invalidPhoto: return "La foto non è leggibile."
        case .invalidSelection: return "Seleziona da 1 a 30 foto dello stesso progetto."
        case .packageTooLarge: return "Il pacchetto è troppo grande."
        }
    }
}

struct PhotoArchive {
    let root: URL
    var catalogs: URL { root.appendingPathComponent("cataloghi", isDirectory: true) }
    var photos: URL { root.appendingPathComponent("foto", isDirectory: true) }
    var exports: URL { root.appendingPathComponent("esportazioni", isDirectory: true) }
    var voices: URL { root.appendingPathComponent("note-vocali", isDirectory: true) }

    init(root: URL) { self.root = root }

    func projects() -> [Project] {
        files(in: catalogs).compactMap { read(Project.self, at: $0) }
            .sorted { $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending }
    }

    func createLocalProject() throws -> Project {
        let project = Project(version: 1, projectId: "locale-" + UUID().uuidString.lowercased(),
                              projectName: "Cantiere locale", rooms: [], works: [])
        try mkdir(catalogs)
        let target = catalogs.appendingPathComponent(project.id + ".json")
        try JSONEncoder().encode(project).write(to: target, options: .atomic)
        return project
    }

    func captures() -> [Capture] {
        files(in: photos).compactMap { folder -> Capture? in
            guard let item = read(Capture.self, at: folder.appendingPathComponent("info.json")),
                  UUID(uuidString: item.id) != nil, item.id == folder.lastPathComponent,
                  FileManager.default.fileExists(atPath: photoURL(item).path) else { return nil }
            return item
        }
            .sorted { $0.capturedAt > $1.capturedAt }
    }

    func photoURL(_ capture: Capture) -> URL {
        photos.appendingPathComponent(capture.id, isDirectory: true).appendingPathComponent("photo.jpg")
    }

    func coverURL(_ projectId: String) -> URL { catalogs.appendingPathComponent(projectId + ".preview.jpg") }

    func saveCover(projectId: String, jpeg: Data) throws {
        try mkdir(catalogs)
        try jpeg.write(to: coverURL(projectId), options: .atomic)
    }

    func deletePhotos(projectId: String, selection: Set<String>) throws {
        for item in captures() where item.projectId == projectId && selection.contains(item.id) {
            try FileManager.default.removeItem(at: photoURL(item).deletingLastPathComponent())
        }
    }

    func deleteProject(_ project: Project) throws {
        try deletePhotos(projectId: project.id, selection: Set(captures().filter { $0.projectId == project.id }.map(\.id)))
        for voice in voiceNotes(project.id) {
            try FileManager.default.removeItem(at: voiceURL(voice))
            try FileManager.default.removeItem(at: voiceMetadata(voice))
        }
        let surveys = root.appendingPathComponent("rilievi", isDirectory: true).appendingPathComponent(project.id, isDirectory: true)
        for url in [coverURL(project.id), surveys] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.removeItem(at: catalogs.appendingPathComponent(project.id + ".json"))
    }

    func voiceNotes(_ projectId: String) -> [VoiceCapture] {
        files(in: voices).filter { $0.pathExtension == "json" }.compactMap { url -> VoiceCapture? in
            guard let voice = read(VoiceCapture.self, at: url), voice.projectId == projectId,
                  UUID(uuidString: voice.id) != nil, voice.audio == voice.id + ".m4a",
                  FileManager.default.fileExists(atPath: voiceURL(voice).path) else { return nil }
            return voice
        }.sorted { $0.capturedAt > $1.capturedAt }
    }

    func voiceURL(_ voice: VoiceCapture) -> URL { voices.appendingPathComponent(voice.audio) }

    private func voiceMetadata(_ voice: VoiceCapture) -> URL { voiceURL(voice).appendingPathExtension("json") }

    func prepareVoiceFolder() throws { try mkdir(voices) }

    func saveVoice(_ voice: VoiceCapture) throws {
        try JSONEncoder().encode(voice).write(to: voiceMetadata(voice), options: .atomic)
    }

    func importCatalog(from url: URL) throws -> Project {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: 3_000_001) ?? Data()
        guard bytes.count <= 3_000_000, let project = try? JSONDecoder().decode(Project.self, from: bytes),
              project.version == 1, project.projectId.range(of: "^[A-Za-z0-9_-]{5,100}$", options: .regularExpression) != nil
        else { throw ArchiveError.invalidCatalog }
        try mkdir(catalogs)
        try bytes.write(to: catalogs.appendingPathComponent(project.projectId + ".json"), options: .atomic)
        return project
    }

    func add(_ capture: Capture, jpeg: Data) throws {
        guard jpeg.count > 32 else { throw ArchiveError.invalidPhoto }
        let file = photos.appendingPathComponent(capture.id, isDirectory: true)
        try mkdir(file)
        do {
            try jpeg.write(to: file.appendingPathComponent("photo.jpg"), options: .atomic)
            try JSONEncoder().encode(capture).write(to: file.appendingPathComponent("info.json"), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func bundle(project: Project, selection: Set<String>, voiceIds: Set<String>? = nil) throws -> URL {
        let selected = captures().filter { $0.projectId == project.id && selection.contains($0.id) }
        let notes = Array(voiceNotes(project.id).filter { voiceIds?.contains($0.id) ?? true }.prefix(30))
        guard selected.count <= 30, selected.count == selection.count, !selected.isEmpty || !notes.isEmpty
        else { throw ArchiveError.invalidSelection }
        try mkdir(exports)
        let name = "ReKit-Foto-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8)).zip"
        let target = exports.appendingPathComponent(name)
        let manifest = try JSONEncoder().encode(PhotoBatch(projectId: project.id, photos: selected, voiceNotes: notes))
        var entries = [("manifest.json", manifest)]
        for item in selected {
            entries.append((item.image, try Data(contentsOf: photoURL(item))))
        }
        for note in notes { entries.append((note.file, try Data(contentsOf: voiceURL(note)))) }
        try StoredZIP.write(entries, to: target)
        return target
    }

    private func files(in url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func mkdir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

// ZIP standard con metodo "store". I JPEG sono già compressi.
enum StoredZIP {
    static func write(_ entries: [(String, Data)], to target: URL, usdAlignment: Bool = false) throws {
        var file = Data()
        var central = Data()
        for (name, bytes) in entries {
            let nameBytes = Data(name.utf8)
            guard nameBytes.count <= Int(UInt16.max), bytes.count <= 16_000_000,
                  file.count + bytes.count <= 400_000_000 else { throw ArchiveError.packageTooLarge }
            let size = UInt32(bytes.count)
            let crc = crc32(bytes)
            let offset = UInt32(file.count)
            let count = UInt16(nameBytes.count)
            let utf8 = UInt16(0x0800)
            let date = UInt16(33)
            file.le(UInt32(0x04034b50)); file.le(UInt16(20))
            file.le(utf8); file.le(UInt16(0)); file.le(UInt16(0)); file.le(date)
            file.le(crc); file.le(size); file.le(size)
            let headerEnd = file.count + 4 + nameBytes.count
            let needed = (64 - headerEnd % 64) % 64
            let padding = !usdAlignment || needed == 0 ? 0 : (needed < 4 ? needed + 64 : needed)
            file.le(count); file.le(UInt16(padding)); file.append(nameBytes)
            if padding > 0 {
                file.le(UInt16(0x1986))
                file.le(UInt16(padding - 4))
                file.append(Data(count: padding - 4))
            }
            file.append(bytes)

            central.le(UInt32(0x02014b50)); central.le(UInt16(20)); central.le(UInt16(20))
            central.le(utf8); central.le(UInt16(0)); central.le(UInt16(0)); central.le(date)
            central.le(crc); central.le(size); central.le(size)
            central.le(count); central.le(UInt16(0)); central.le(UInt16(0))
            central.le(UInt16(0)); central.le(UInt16(0)); central.le(UInt32(0)); central.le(offset)
            central.append(nameBytes)
        }
        let directoryStart = UInt32(file.count)
        let directorySize = UInt32(central.count)
        file.append(central)
        file.le(UInt32(0x06054b50)); file.le(UInt16(0)); file.le(UInt16(0))
        file.le(UInt16(entries.count)); file.le(UInt16(entries.count))
        file.le(directorySize); file.le(directoryStart); file.le(UInt16(0))
        try file.write(to: target, options: .atomic)
    }
    private static let table: [UInt32] = (0...255).map { index in
        var crc = UInt32(index)
        for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xEDB88320 : 0) }
        return crc
    }
    private static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data { crc = (crc >> 8) ^ table[Int((crc ^ UInt32(byte)) & 0xff)] }
        return crc ^ UInt32.max
    }
}
private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

// Wavefront OBJ has no declared units. The resulting mesh uses Y up and keeps the source coordinates.
enum SurveyOBJPackage {
    static func layer(_ source: String) -> Data? {
        var points: [String] = []
        var counts: [Int] = []
        var indices: [Int] = []
        for line in source.split(whereSeparator: \.isNewline) {
            let code = line.prefix { $0 != "#" }
            let fields = code.split(whereSeparator: \.isWhitespace)
            guard let keyword = fields.first else { continue }
            switch keyword {
            case "v":
                let point = fields.dropFirst().prefix(3).compactMap { Float($0) }
                guard point.count == 3, point.allSatisfy(\.isFinite) else { return nil }
                points.append("(" + point.map { String($0) }.joined(separator: ", ") + ")")
            case "f":
                let face = fields.dropFirst().compactMap { token -> Int? in
                    guard let raw = token.split(separator: "/", omittingEmptySubsequences: false).first,
                          let index = Int(raw), index != 0, index > -Int.max else { return nil }
                    let resolved = index > 0 ? index - 1 : points.count + index
                    return resolved >= 0 ? resolved : nil
                }
                guard face.count >= 3, face.count == fields.count - 1 else { return nil }
                counts.append(face.count)
                indices.append(contentsOf: face)
            default:
                continue
            }
        }
        guard !counts.isEmpty, indices.allSatisfy({ $0 < points.count }) else { return nil }
        return Data("""
            #usda 1.0
            (
                defaultPrim = "Furniture"
                metersPerUnit = 1
                upAxis = "Y"
            )
            def Xform "Furniture" {
                def Mesh "Geometry" {
                    point3f[] points = [\(points.joined(separator: ", "))]
                    int[] faceVertexCounts = [\(counts.map { String($0) }.joined(separator: ", "))]
                    int[] faceVertexIndices = [\(indices.map { String($0) }.joined(separator: ", "))]
                    uniform token subdivisionScheme = "none"
                    color3f[] primvars:displayColor = [(0.65, 0.65, 0.65)]
                }
            }

            """.utf8)
    }
}
