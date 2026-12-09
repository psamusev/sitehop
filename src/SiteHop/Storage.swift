import Foundation

/// The format version written into settings.json and servers.json. A later version that changes the format raises it
/// and migrates older files deliberately; a file with a higher number than this was written by a newer SiteHop.
let storedFormatVersion = 1

/// What a stored file held.
enum StoredFile<Value> {
    case missing
    case value(Value)
    /// The file was written by a newer SiteHop; it is left untouched.
    case tooNew(Int)
}

private struct VersionProbe: Decodable {
    var version: Int?
}

enum Storage {
    private static let lock = NSLock()
    private static var reported = Set<String>()
    private static var unseen: [String] = []
    private static var listener: ((String) -> Void)?

    /// Says on the command line, and in the window once it listens, what happened to a profile's file. Each message once.
    static func report(_ message: String) {
        lock.lock()
        guard reported.insert(message).inserted else { lock.unlock(); return }
        let notify = listener
        if notify == nil { unseen.append(message) }
        lock.unlock()
        FileHandle.standardError.write(Data((message + "\n").utf8))
        notify?(message)
    }

    /// Messages from before the window listened.
    static func takeUnseen() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        let messages = unseen
        unseen = []
        return messages
    }

    static func listen(_ handler: @escaping (String) -> Void) {
        lock.lock()
        listener = handler
        lock.unlock()
    }

    private static func tooNewMessage(_ file: String, _ profile: String, _ version: Int) -> String {
        "The \(file) of “\(profile)” was saved by a newer SiteHop (format \(version); this one reads up to \(storedFormatVersion)). "
            + "It was left unchanged and isn’t used. Update SiteHop."
    }

    /// Moves a file that can't be read next to itself as `<name>.unreadable-<date>` and says so.
    private static func moveAside(_ url: URL, profile: String, reason: String) {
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

    /// Reads and decodes a profile's file. A file that can't be read is moved aside, never written over.
    static func read<Value: Decodable>(_ type: Value.Type, at url: URL, profile: String, decoder: JSONDecoder = JSONDecoder()) -> StoredFile<Value> {
        let data: Data
        do { data = try Data(contentsOf: url) } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .missing
        } catch {
            moveAside(url, profile: profile, reason: error.localizedDescription)
            return .missing
        }
        let probe: VersionProbe
        do { probe = try JSONDecoder().decode(VersionProbe.self, from: data) } catch {
            moveAside(url, profile: profile, reason: "it isn’t valid JSON")
            return .missing
        }
        if let version = probe.version, version > storedFormatVersion {
            report(tooNewMessage(url.lastPathComponent, profile, version))
            return .tooNew(version)
        }
        do { return .value(try decoder.decode(type, from: data)) } catch {
            moveAside(url, profile: profile, reason: "it doesn’t have the expected content")
            return .missing
        }
    }

    /// Writes through a temporary file in the same folder and a rename, so a crash never leaves half a file. Refuses to
    /// replace a file from a newer SiteHop, and moves aside one that isn't JSON.
    static func write(_ data: Data, to url: URL, profile: String) throws {
        if let existing = try? Data(contentsOf: url) {
            if let version = (try? JSONDecoder().decode(VersionProbe.self, from: existing))?.version, version > storedFormatVersion {
                throw SetupError(tooNewMessage(url.lastPathComponent, profile, version))
            }
            if (try? JSONDecoder().decode(VersionProbe.self, from: existing)) == nil {
                moveAside(url, profile: profile, reason: "it isn’t valid JSON")
            }
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw SetupError("SiteHop couldn’t write \(url.lastPathComponent).")
        }
        if rename(temporary.path, url.path) != 0 {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw SetupError("SiteHop couldn’t write \(url.lastPathComponent): \(reason).")
        }
    }
}
