import Foundation

/// The format version written into settings.json and servers.json. A later version that changes the format raises it
/// and migrates older files deliberately; a file with a higher number than this was written by a newer SiteHop.
let storedFormatVersion = 1

/// What a stored file held.
enum StoredFile<Value> {
    case missing
    case value(Value)
    /// The file was written by a newer SiteHop; it is left untouched. `port` is its local port, if the file has one.
    case tooNew(Int, port: Int?)
    /// The file exists but couldn't be read (permissions, I/O). It is left untouched; callers must not use or overwrite it.
    case unreadable(String)
}

private struct VersionProbe: Decodable {
    var version: Int?
    var port: Int?

    private enum CodingKeys: String, CodingKey { case version, port }

    /// Reads only what it needs, so a newer file's other keys, or a wrong type for one of them, don't matter.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version)
        port = try? container.decodeIfPresent(Int.self, forKey: .port)
    }
}

enum Storage {
    private static let lock = NSLock()
    /// Serializes reading, moving aside and writing files within this process.
    private static let fileLock = NSRecursiveLock()
    // These three are read and changed only while holding lock.
    nonisolated(unsafe) private static var reported = Set<String>()
    nonisolated(unsafe) private static var unseen: [String] = []
    nonisolated(unsafe) private static var listener: (@Sendable (String) -> Void)?

    /// Says on the command line, and in the window once it listens, what happened to a profile's file. Each message once.
    static func report(_ message: String) {
        lock.lock()
        guard reported.insert(message).inserted else { lock.unlock(); return }
        let notify = listener
        if notify == nil { unseen.append(message) }
        lock.unlock()
        FileHandle.standardError.write(Data((message + "\n").utf8))
        EventLog.record(.fileProblem)
        notify?(message)
    }

    /// Starts listening and returns the messages from before, atomically, so none is lost or shown twice.
    static func listen(_ handler: @escaping @Sendable (String) -> Void) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        listener = handler
        let messages = unseen
        unseen = []
        return messages
    }

    static func tooNewMessage(_ file: String, _ profile: String, _ version: Int) -> String {
        "The \(file) of “\(profile)” was saved by a newer SiteHop (format \(version); this one reads up to \(storedFormatVersion)). "
            + "It was left unchanged and isn’t used. Update SiteHop."
    }

    static func unreadableMessage(_ file: String, _ profile: String, _ reason: String) -> String {
        "The \(file) of “\(profile)” couldn’t be read (\(reason)). It was left unchanged and isn’t used."
    }

    /// Moves a file that can't be decoded next to itself as `<name>.unreadable-<date>` and says so. Only when the file
    /// still holds the bytes that were found damaged, so a file another reader already replaced is left alone.
    private static func moveAside(_ url: URL, profile: String, reason: String, expected: Data) {
        guard (try? Data(contentsOf: url)) == expected else { return }
        let manager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = url.lastPathComponent + ".unreadable-" + formatter.string(from: Date())
        var target = url.deletingLastPathComponent().appendingPathComponent(base)
        var counter = 2
        while manager.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent().appendingPathComponent("\(base)-\(counter)")
            counter += 1
        }
        do {
            try manager.moveItem(at: url, to: target)
            report("The \(url.lastPathComponent) of “\(profile)” couldn’t be read (\(reason)). It was moved to \(target.lastPathComponent), and the profile starts fresh.")
        } catch {
            report("The \(url.lastPathComponent) of “\(profile)” couldn’t be read (\(reason)), and couldn’t be moved aside: \(error.localizedDescription)")
        }
    }

    /// Reads and decodes a profile's file. A file that holds data that can't be decoded is moved aside, never written
    /// over; one that can't be read at all is reported and left alone (`.unreadable`).
    static func read<Value: Decodable>(_ type: Value.Type, at url: URL, profile: String, decoder: JSONDecoder = JSONDecoder()) -> StoredFile<Value> {
        fileLock.lock()
        defer { fileLock.unlock() }
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .missing
        } catch {
            let reason = error.localizedDescription
            report(unreadableMessage(url.lastPathComponent, profile, reason))
            return .unreadable(reason)
        }
        let probe: VersionProbe
        do { probe = try JSONDecoder().decode(VersionProbe.self, from: data) } catch {
            moveAside(url, profile: profile, reason: "it isn’t valid JSON", expected: data)
            return .missing
        }
        if let version = probe.version, version > storedFormatVersion {
            report(tooNewMessage(url.lastPathComponent, profile, version))
            return .tooNew(version, port: probe.port)
        }
        do { return .value(try decoder.decode(type, from: data)) } catch {
            moveAside(url, profile: profile, reason: "it doesn’t have the expected content", expected: data)
            return .missing
        }
    }

    /// Writes through a temporary file in the same folder and a rename, so a crash never leaves half a file. Refuses to
    /// replace a file from a newer SiteHop, and moves aside one that isn't JSON.
    static func write(_ data: Data, to url: URL, profile: String) throws {
        fileLock.lock()
        defer { fileLock.unlock() }
        do {
            let existing = try Data(contentsOf: url)
            let probe = try? JSONDecoder().decode(VersionProbe.self, from: existing)
            if let version = probe?.version, version > storedFormatVersion {
                throw SetupError(tooNewMessage(url.lastPathComponent, profile, version))
            }
            if probe == nil { moveAside(url, profile: profile, reason: "it isn’t valid JSON", expected: existing) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // Nothing to protect.
        } catch let error as SetupError {
            throw error
        } catch {
            throw SetupError(unreadableMessage(url.lastPathComponent, profile, error.localizedDescription))
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw SetupError("SiteHop couldn’t write \(url.lastPathComponent): \(String(cString: strerror(errno))).") }
        var failure: String?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 { if errno == EINTR { continue }; failure = String(cString: strerror(errno)); return }
                offset += written
            }
        }
        // Flush to the disk before the rename, so a power loss can't leave an empty file under the real name.
        if failure == nil, fcntl(descriptor, F_FULLFSYNC) != 0, fsync(descriptor) != 0 { failure = String(cString: strerror(errno)) }
        if failure == nil, fchmod(descriptor, 0o600) != 0 { failure = String(cString: strerror(errno)) }
        close(descriptor)
        if failure == nil, rename(temporary.path, url.path) != 0 { failure = String(cString: strerror(errno)) }
        if let failure {
            try? FileManager.default.removeItem(at: temporary)
            throw SetupError("SiteHop couldn’t write \(url.lastPathComponent): \(failure).")
        }
    }
}
