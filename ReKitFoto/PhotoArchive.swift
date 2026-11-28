import Foundation

struct Project: Codable, Identifiable {
    let version: Int
    let projectId: String
    let projectName: String
    let rooms: [Room]
    let works: [Work]
    var id: String { projectId }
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
}
struct PhotoBatch: Codable {
    let version = 1
    let projectId: String
    let photos: [Capture]

    enum CodingKeys: String, CodingKey { case version, projectId, photos }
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

    init(root: URL) { self.root = root }

    func projects() -> [Project] {
        files(in: catalogs).compactMap { read(Project.self, at: $0) }
            .sorted { $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending }
    }

    func captures() -> [Capture] {
        files(in: photos).compactMap { read(Capture.self, at: $0.appendingPathComponent("info.json")) }
            .sorted { $0.capturedAt > $1.capturedAt }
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

    func bundle(project: Project, selection: Set<String>) throws -> URL {
        let selected = captures().filter { $0.projectId == project.id && selection.contains($0.id) }
        guard (1...30).contains(selected.count), selected.count == selection.count else { throw ArchiveError.invalidSelection }
        try mkdir(exports)
        let name = "ReKit-Foto-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8)).zip"
        let target = exports.appendingPathComponent(name)
        let manifest = try JSONEncoder().encode(PhotoBatch(projectId: project.id, photos: selected))
        var entries = [("manifest.json", manifest)]
        for item in selected {
            let location = photos.appendingPathComponent(item.id).appendingPathComponent("photo.jpg")
            entries.append((item.image, try Data(contentsOf: location)))
        }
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
    static func write(_ entries: [(String, Data)], to target: URL) throws {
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
            file.le(count); file.le(UInt16(0)); file.append(nameBytes); file.append(bytes)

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
