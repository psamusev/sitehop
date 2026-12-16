import Foundation

/// What happened, for the diagnostics report.
enum EventKind: String, Codable {
    case started, quit
    case connected, connectFailed
    case switched, switchFailed
    case vpnRemoved
    case networkLost, networkBack, woke
    case dockerStopped, dockerBack
    case fileProblem
    case browserFailed
}

/// Why it happened. Error messages hold server addresses, VPN names and paths, so the log has one of these instead.
enum EventCode: String, Codable {
    case dockerMissing, composeMissing, composeOutdated, engineStopped, dockerTimeout
    case downloadFailed, downloadRefused, downloadTimeout
    case portInUse, unhealthy, proxyUnavailable
    case serverNotFound, noServerTicked, storedFile
    case sitesFailed, asked, noOtherServer, noServerWorks, refusedEverywhere
    case notOpened, notQuit
    case other

    var text: String {
        switch self {
        case .dockerMissing: return "the docker command can’t be found"
        case .composeMissing: return "Docker Compose is missing"
        case .composeOutdated: return "Docker Compose is too old"
        case .engineStopped: return "no Docker engine is running"
        case .dockerTimeout: return "the docker command didn’t answer in time"
        case .downloadFailed: return "the tunnel software couldn’t be downloaded"
        case .downloadRefused: return "the registry refused the download of the tunnel software"
        case .downloadTimeout: return "the download of the tunnel software took too long"
        case .portInUse: return "the local port is in use"
        case .unhealthy: return "the tunnel didn’t become healthy"
        case .proxyUnavailable: return "the tunnel’s local proxy is unavailable"
        case .serverNotFound: return "the server’s name can’t be resolved"
        case .noServerTicked: return "no server is ticked"
        case .storedFile: return "a stored file can’t be used"
        case .sitesFailed: return "sites failed"
        case .asked: return "the user asked"
        case .noOtherServer: return "no other ticked server"
        case .noServerWorks: return "no server tried opens every site"
        case .refusedEverywhere: return "sites refuse every server tried"
        case .notOpened: return "macOS couldn’t open it"
        case .notQuit: return "it didn’t quit in time"
        case .other: return "another error"
        }
    }

    /// The code of an error, never its text.
    init(_ error: Error) { self = (error as? SetupError)?.code ?? .other }
}

/// One line of the log. It has no names, sites or addresses: a VPN is its local port, which a rename keeps, and a server
/// its number in the VPN's list at that moment.
struct Event: Codable, Equatable {
    var at = Date()
    var kind: EventKind
    var port: Int?
    var server: Int?
    var from: Int?
    var code: EventCode?
    var count: Int?
    var pid: Int32?

    /// Whether another event says the same, apart from the time.
    func repeats(_ other: Event) -> Bool {
        var copy = other
        copy.at = at
        return self == copy
    }
}

/// What SiteHop did lately, in `events.log` in the data folder, so a report made after a crash, or by the command line,
/// knows it too. One JSON object per line, limited in size.
enum EventLog {
    static var url: URL { ProfileStore.dataDirectory.appendingPathComponent("events.log") }
    private static let sizeLimit = 64 * 1024

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// Adds an event. A failure is ignored: the log must never get in the way of what it describes.
    static func record(_ event: Event) {
        guard var line = try? encoder.encode(event) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: ProfileStore.dataDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // The app and the command line write to the same file.
        guard flock(descriptor, LOCK_EX) == 0 else { return }
        defer { flock(descriptor, LOCK_UN) }
        fchmod(descriptor, 0o600)
        if let size = try? file.seekToEnd(), size + UInt64(line.count) > sizeLimit {
            // Keep the newer half, from the start of a line.
            try? file.seek(toOffset: size / 2)
            let tail = (try? file.readToEnd()) ?? Data()
            let kept = tail.firstIndex(of: 0x0A).map { tail[tail.index(after: $0)...] } ?? Data()
            try? file.truncate(atOffset: 0)
            line = kept + line
        }
        try? file.write(contentsOf: line)
    }

    static func record(_ kind: EventKind, profile: String? = nil, server: Int? = nil, from: Int? = nil,
                       code: EventCode? = nil, count: Int? = nil) {
        record(Event(kind: kind, port: profile.map { Settings.load($0).port }, server: server, from: from, code: code, count: count,
                     pid: kind == .started ? getpid() : nil))
    }

    /// The stored events, oldest first. A line this version can't read is skipped.
    static func load() -> [Event] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Event.self, from: $0) }
    }
}
