import Foundation

/// Starts one profile's Gluetun and tells waiters when it is ready. Main thread only; the work runs on its own queue.
@MainActor final class Tunnel {
    enum State { case idle, starting, ready, failed(String) }

    let profile: String
    var onChange: ((State) -> Void)?
    private(set) var state: State = .idle { didSet { onChange?(state) } }
    /// What a slow start is doing right now, such as downloading the tunnel software. Main thread only.
    private(set) var note: String?
    /// Set while the tunnel is stopped for a server test. Main thread only.
    private(set) var testPause: TestPause?
    private var started = false
    private var generation = 0
    /// Ends the start or server test under way.
    private var work: TestCancellation?
    private var waiters: [@MainActor (String?) -> Void] = []
    private let queue: DispatchQueue

    init(profile: String) {
        self.profile = profile
        queue = DispatchQueue(label: "sitehop.tunnel.\(profile)")
    }

    var isReady: Bool { if case .ready = state { return true }; return false }
    var isIdle: Bool { if case .idle = state { return true }; return false }

    func start() {
        generation += 1
        work?.cancel()
        let cancellation = TestCancellation()
        work = cancellation
        let current = generation
        started = true
        note = nil
        testPause = nil
        state = .starting
        let profile = profile
        let report = noteReporter(current)
        queue.async {
            var failure: String?
            do {
                try startTunnel(profile: profile, openEngineApp: true, progress: report, cancelled: { cancellation.isCancelled })
            } catch { failure = error.localizedDescription }
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                self.settle(failure)
                if failure != nil { self.removeFailed(current) }
            }
        }
    }

    /// Removes the container of a start that failed. Left running, it would keep answering on the tunnel's port with
    /// errors, and the browser falls back to the normal connection only when nothing answers there.
    private func removeFailed(_ current: Int) {
        guard current == generation else { return }
        let profile = profile
        queue.async { try? stopGluetun(profile: profile) }
    }

    /// A progress callback for the operation `current`, safe from any thread; it is ignored once another operation took over.
    private func noteReporter(_ current: Int) -> @Sendable (String) -> Void {
        { text in
            DispatchQueue.main.async { if current == self.generation { self.note = text; self.onChange?(self.state) } }
        }
    }

    private func settle(_ failure: String?) {
        note = nil
        testPause = nil
        state = failure.map { .failed($0) } ?? .ready
        let pending = waiters
        waiters = []
        pending.forEach { $0(failure) }
    }

    /// Calls back with nil once the tunnel is ready, or with an error message.
    func whenReady(_ completion: @escaping @MainActor (String?) -> Void) {
        switch state {
        case .ready:
            completion(nil)
        case .starting:
            waiters.append(completion)
        case .idle, .failed:
            waiters.append(completion)
            start()
        }
    }

    /// Tests servers in temporary containers, then moves the tunnel to the first that passed, or to the best ticked
    /// one. It stays where it is when no other server did better, and after a test of every server if its own passed. A ready
    /// tunnel stays ready and in use until that move, unless the VPN plan allows one connection (`testPause`).
    /// `progress` and `completion` run on the main thread. Starting or stopping the tunnel abandons the run.
    /// `problem` says why not every server was tested, such as a Docker engine that stopped; the tunnel isn't started again
    /// without an engine.
    func testServers(_ addresses: [String], domains: [String], stopAtFirstPass: Bool, tickReachable: Bool,
                     reusing: ReusedResults = .none,
                     progress: @escaping @MainActor (_ index: Int, _ address: String, _ result: PoolServer?) -> Void,
                     completion: @escaping @MainActor (_ passed: PoolServer?, _ failure: String?, _ problem: SetupError?) -> Void) {
        generation += 1
        work?.cancel()
        let cancellation = TestCancellation()
        work = cancellation
        let current = generation
        let profile = profile
        let wasReady = isReady
        started = true
        note = nil
        testPause = nil
        if !wasReady { state = .starting }
        let report = noteReporter(current)
        queue.async {
            // The servers DNS lists now, so a retired one can be told from a slow one.
            _ = try? Pool.refresh(profile)
            let before = Pool.load(profile).current
            let (passed, problem) = runServerTests(profile: profile, addresses: addresses, domains: domains,
                                        stopAtFirstPass: stopAtFirstPass, reusing: reusing,
                                        cancelled: { cancellation.isCancelled },
                                        downloadProgress: report,
                                        pausing: { pause in
                DispatchQueue.main.async {
                    guard current == self.generation else { return }
                    guard let pause else { self.settle(nil); return }
                    self.testPause = pause
                    self.state = .starting
                }
            }) { index, address, result in
                DispatchQueue.main.async { if current == self.generation { progress(index, address, result) } }
            }
            if cancellation.isCancelled { return }
            if let problem, problem.code == .engineStopped {
                DispatchQueue.main.async {
                    guard current == self.generation else { return }
                    self.settle(problem.message)
                    completion(passed, problem.message, problem)
                }
                return
            }
            if tickReachable, problem == nil { _ = try? tickReachableServers(profile: profile, domains: domains) }
            let pool = Pool.load(profile)
            let next = serverAfterTest(pool, passed: passed?.address, before: before, domains: domains, stay: !stopAtFirstPass)
                ?? Pool.choose(pool, domains: domains)?.address
            let goesOn = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard current == self.generation else { return false }
                    if next != before, self.isReady { self.state = .starting }
                    return true
                }
            }
            guard goesOn else { return }
            var failure: String?
            do {
                try startGluetun(profile: profile, address: next, progress: report, cancelled: { cancellation.isCancelled })
            } catch { failure = error.localizedDescription }
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                self.settle(failure)
                completion(passed, failure, problem)
                if failure != nil { self.removeFailed(current) }
            }
        }
    }

    func stop(completion: @escaping @MainActor () -> Void) {
        generation += 1
        work?.cancel()
        note = nil
        testPause = nil
        let pending = waiters
        waiters = []
        pending.forEach { $0("The tunnel stopped.") }
        // An earlier stop may still be removing the container, and quitting must not cut that short.
        guard started else {
            queue.async { DispatchQueue.main.async { completion() } }
            return
        }
        started = false
        state = .idle
        let profile = profile
        queue.async {
            try? stopGluetun(profile: profile)
            DispatchQueue.main.async { completion() }
        }
    }
}
