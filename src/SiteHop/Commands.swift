import AppKit

struct CommandResult {
    let status: Int32
    let output: String
}

/// Folders where docker CLIs install, besides the PATH: Homebrew, Docker Desktop, OrbStack, Rancher Desktop, MacPorts.
let toolDirectories: [String] = {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return ["/usr/local/bin", "/opt/homebrew/bin", home + "/.docker/bin", home + "/.orbstack/bin", home + "/.rd/bin",
            "/opt/local/bin", "/Applications/Docker.app/Contents/Resources/bin"]
}()

/// Ends the command and throws `CancellationError` once `cancelled` says so.
func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                environment: [String: String] = [:], currentDirectory: URL? = nil, cancelled: (() -> Bool)? = nil) throws -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    if let currentDirectory { process.currentDirectoryURL = currentDirectory }
    // Apps opened from Finder get a minimal PATH; Docker's plugins and credential helpers need these.
    var merged = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    let path = merged["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    merged["PATH"] = ([path] + toolDirectories.filter { !path.contains($0) }).joined(separator: ":")
    process.environment = merged
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    process.standardInput = FileHandle.nullDevice

    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    // Drain output while the child runs so a full pipe cannot stall it.
    let collector = DispatchQueue(label: "command.output")
    let captured = collector.asyncResult { pipe.fileHandleForReading.readDataToEndOfFile() }
    do {
        try process.run()
    } catch {
        try? pipe.fileHandleForWriting.close()
        throw error
    }
    // The child has its own stdout/stderr handles.
    try? pipe.fileHandleForWriting.close()
    let deadline = DispatchTime.now() + timeout
    var ended = false
    repeat {
        ended = finished.wait(timeout: cancelled == nil ? deadline : min(deadline, .now() + 0.2)) == .success
        if !ended, cancelled?() == true {
            process.terminate()
            // What the command has started should settle before the caller cleans up.
            _ = finished.wait(timeout: .now() + 5)
            throw CancellationError()
        }
    } while !ended && DispatchTime.now() < deadline
    if !ended {
        process.terminate()
        throw SetupError("\(URL(fileURLWithPath: executable).lastPathComponent) did not respond in time.")
    }
    let output = String(decoding: captured(), as: UTF8.self)
    return CommandResult(status: process.terminationStatus, output: output)
}

/// The Requirements page, where the options for an engine are listed.
let requirementsURL = URL(string: "https://github.com/psamusev/sitehop/blob/main/docs/requirements.md")!
let usageURL = URL(string: "https://github.com/psamusev/sitehop/blob/main/docs/usage.md")!

/// What every place that finds docker missing says, in the window and on the command line. Names no engine or product.
let dockerMissingMessage = "SiteHop needs a Docker engine with its command line tool to run tunnels. The docker command can’t be found. Requirements lists the options."
let composeMissingMessage = "SiteHop needs a Docker engine with its command line tool to run tunnels. The docker command line tool has no Compose plugin. Install Docker Compose v2 for your engine; Requirements lists the options."
let composeOutdatedMessage = "SiteHop needs a Docker engine with its command line tool to run tunnels. The Compose plugin is too old: `docker compose up` has no --wait-timeout option. Update Docker Compose; Requirements lists the options."

/// The docker command line tool, from any engine. Looked up on every call, so installing one needs no restart: only a
/// path that still works is remembered. `SITEHOP_DOCKER` names the tool to use instead of searching (an empty or
/// unusable value means none), which is how the tests run without Docker.
/// Apps opened from Finder get a minimal PATH, so the user's login shell is asked when the usual folders don't have it.
func findDocker() -> String? {
    if let override = ProcessInfo.processInfo.environment["SITEHOP_DOCKER"] {
        return FileManager.default.isExecutableFile(atPath: override) ? override : nil
    }
    if let known = DockerLocation.shared.path, FileManager.default.isExecutableFile(atPath: known) { return known }
    let environmentPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let folders = environmentPath.split(separator: ":").map(String.init) + toolDirectories
    var found = folders.map({ $0 + "/docker" }).first(where: FileManager.default.isExecutableFile(atPath:))
    if found == nil {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        if let result = try? runCommand(shell, ["-l", "-c", "command -v docker"], timeout: 5), result.status == 0,
           let path = result.output.split(whereSeparator: \.isNewline).last.map(String.init),
           path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) { found = path }
    }
    DockerLocation.shared.path = found
    return found
}

private final class DockerLocation: @unchecked Sendable {
    static let shared = DockerLocation()
    private let lock = NSLock()
    private var stored: String?
    var path: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

enum DockerCheck {
    case ok
    /// The docker command or its Compose plugin is missing or too old; the text says which.
    case problem(String)
    /// The check itself failed, such as by running out of time. Neither blocks nor clears anything.
    case unknown
}

private let passedCheck = NSLock()
nonisolated(unsafe) private var passedAt: Date?

/// Whether the docker command and its Compose plugin are fine. Doesn't ask whether the engine runs: SiteHop starts one
/// only when a tunnel needs it. With `reuse`, a pass from the last minute counts, so starting many tunnels checks once.
func dockerCheck(reuse: Bool = false) -> DockerCheck {
    if reuse, passedCheck.withLock({ passedAt.map { Date().timeIntervalSince($0) < 60 } ?? false }) { return .ok }
    guard findDocker() != nil else { return .problem(dockerMissingMessage) }
    let result: DockerCheck
    do {
        let version = try dockerCommand(["compose", "version"], timeout: 15)
        if version.status != 0 {
            result = .problem(composeMissingMessage)
        } else {
            let help = try dockerCommand(["compose", "up", "--help"], timeout: 15)
            if help.status != 0 { result = .problem(composeMissingMessage) }
            else { result = help.output.contains("--wait-timeout") ? .ok : .problem(composeOutdatedMessage) }
        }
    } catch {
        result = .unknown
    }
    passedCheck.withLock { if case .ok = result { passedAt = Date() } else { passedAt = nil } }
    return result
}

/// The problem to report, or nil when the check passes or couldn't be made.
func dockerProblem(reuse: Bool = false) -> String? {
    if case .problem(let text) = dockerCheck(reuse: reuse) { return text }
    return nil
}

/// `timeoutMessage` replaces the default "did not respond" text when the command runs out of time.
func dockerCommand(_ arguments: [String], timeout: TimeInterval, environment: [String: String] = [:],
                   timeoutMessage: String? = nil, cancelled: (() -> Bool)? = nil) throws -> CommandResult {
    guard let docker = findDocker() else { throw SetupError(dockerMissingMessage, .dockerMissing) }
    // Compose plugins and credential helpers often sit next to the docker binary.
    let folder = URL(fileURLWithPath: docker).deletingLastPathComponent().path
    var merged = environment
    let path = merged["PATH"] ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    if !path.split(separator: ":").contains(Substring(folder)) { merged["PATH"] = folder + ":" + path }
    do {
        // A neutral folder: `docker compose` without -f would otherwise read a compose.yaml from the app's own directory.
        return try runCommand(docker, arguments, timeout: timeout, environment: merged,
                              currentDirectory: FileManager.default.temporaryDirectory, cancelled: cancelled)
    } catch let error as SetupError where error.message.hasSuffix("did not respond in time.") {
        if let timeoutMessage { throw SetupError(timeoutMessage, .downloadTimeout) }
        throw SetupError("The docker command did not respond in time. Check that a Docker engine is running and try again.", .dockerTimeout)
    }
}

/// Engine apps that start the Docker engine when opened. Only a convenience: any engine the docker CLI reaches works.
let engineApps = ["com.docker.docker", "dev.kdrag0n.MacVirt", "io.rancherdesktop.app"]

func dockerEngineAnswers() -> Bool {
    (try? dockerCommand(["info", "--format", "{{.ServerVersion}}"], timeout: 6))?.status == 0
}

/// Waits until `docker info` answers. When `openApp` is set and an engine app is installed but not running, opens it.
/// Engines without an app (Colima, a remote DOCKER_HOST) must already be running.
func waitForDockerEngine(openApp: Bool, cancelled: (() -> Bool)? = nil) throws {
    if dockerEngineAnswers() { return }
    _ = try dockerCommand(["version", "--format", "{{.Client.Version}}"], timeout: 6)
    let running = engineApps.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    var starting = running
    if openApp, !running,
       let app = engineApps.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: options)
        starting = true
    }
    // An engine app can take a minute or more to start its engine after login.
    let deadline = Date().addingTimeInterval(starting ? 120 : 10)
    while Date() < deadline {
        Thread.sleep(forTimeInterval: 1)
        if cancelled?() == true { throw CancellationError() }
        if dockerEngineAnswers() { return }
    }
    throw SetupError("A Docker engine isn’t running. Start one so that `docker info` works, then try again. Requirements lists the options.", .engineStopped)
}

final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

extension String {
    /// The text of a C buffer filled by a system call, up to its first NUL.
    init(nulTerminated buffer: [CChar]) {
        self.init(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

extension DispatchQueue {
    func asyncResult<T>(_ operation: @escaping @Sendable () -> T) -> () -> T {
        let signal = DispatchSemaphore(value: 0)
        let result = ResultBox<T>()
        async {
            result.value = operation()
            signal.signal()
        }
        return {
            signal.wait()
            return result.value!
        }
    }
}
