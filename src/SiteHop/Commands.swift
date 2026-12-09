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

func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                environment: [String: String] = [:], currentDirectory: URL? = nil) throws -> CommandResult {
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
    if finished.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        throw SetupError("\(URL(fileURLWithPath: executable).lastPathComponent) did not respond in time.")
    }
    let output = String(decoding: captured(), as: UTF8.self)
    return CommandResult(status: process.terminationStatus, output: output)
}

/// The docker command line tool, from any engine: Docker Desktop, OrbStack, Colima, Rancher Desktop or a remote host.
/// Apps opened from Finder get a minimal PATH, so the user's login shell is asked when the usual folders don't have it.
let dockerExecutable: String? = {
    // Tests set SITEHOP_DOCKER to a path that doesn't exist, so they never reach a real engine.
    if let override = ProcessInfo.processInfo.environment["SITEHOP_DOCKER"] {
        return FileManager.default.isExecutableFile(atPath: override) ? override : nil
    }
    let environmentPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let folders = environmentPath.split(separator: ":").map(String.init) + toolDirectories
    if let found = folders.map({ $0 + "/docker" }).first(where: FileManager.default.isExecutableFile(atPath:)) {
        return found
    }
    let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    guard let result = try? runCommand(shell, ["-l", "-c", "command -v docker"], timeout: 5), result.status == 0,
          let path = result.output.split(whereSeparator: \.isNewline).last.map(String.init),
          path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return nil }
    return path
}()

/// `timeoutMessage` replaces the default "Docker did not respond" text when the command runs out of time.
func dockerCommand(_ arguments: [String], timeout: TimeInterval, environment: [String: String] = [:],
                   timeoutMessage: String? = nil) throws -> CommandResult {
    guard let docker = dockerExecutable else {
        throw SetupError("The docker command can’t be found. Install a Docker engine with its command line tool, such as Docker Desktop, OrbStack or Colima.")
    }
    // Compose plugins and credential helpers often sit next to the docker binary.
    let folder = URL(fileURLWithPath: docker).deletingLastPathComponent().path
    var merged = environment
    let path = merged["PATH"] ?? ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    if !path.split(separator: ":").contains(Substring(folder)) { merged["PATH"] = folder + ":" + path }
    do {
        // A neutral folder: `docker compose` without -f would otherwise read a compose.yaml from the app's own directory.
        return try runCommand(docker, arguments, timeout: timeout, environment: merged,
                              currentDirectory: FileManager.default.temporaryDirectory)
    } catch let error as SetupError where error.message.hasSuffix("did not respond in time.") {
        if let timeoutMessage { throw SetupError(timeoutMessage) }
        throw SetupError("Docker did not respond in time. Check that your Docker engine is running and try again.")
    }
}

/// Engine apps that start the Docker engine when opened. Only a convenience: any engine the docker CLI reaches works.
let engineApps = ["com.docker.docker", "dev.kdrag0n.MacVirt", "io.rancherdesktop.app"]

func dockerEngineAnswers() -> Bool {
    (try? dockerCommand(["info", "--format", "{{.ServerVersion}}"], timeout: 6))?.status == 0
}

/// Waits until `docker info` answers. When `openApp` is set and an engine app is installed but not running, opens it.
/// Engines without an app (Colima, a remote DOCKER_HOST) must already be running.
func waitForDockerEngine(openApp: Bool) throws {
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
        if dockerEngineAnswers() { return }
    }
    throw SetupError("The Docker engine isn’t running. Start it (Docker Desktop, OrbStack, Colima or another engine) so that `docker info` works, then try again.")
}

final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

extension DispatchQueue {
    func asyncResult<T>(_ operation: @escaping () -> T) -> () -> T {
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
