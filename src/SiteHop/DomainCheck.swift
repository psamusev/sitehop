import Foundation

/// How long each try of a domain check waits for a site to answer. Each try waits longer than the one before, as
/// Gluetun's own health checks do: a tunnel's first lookups are often slow, and a site that answers is fast either way.
let domainCheckAttempts: [TimeInterval] = [10, 20]
/// The same while testing servers, which tests one server after another: about 5 seconds, as tools that pick the
/// fastest proxy use, and one longer try, so a site that never answers costs about 15 seconds per server.
let serverTestAttempts: [TimeInterval] = [5, 10]

/// A session through the proxy on `port`, or over the normal route when `port` is nil.
func checkSession(port: Int?, timeout: TimeInterval = domainCheckAttempts.max() ?? 20) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout * 1.5
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.connectionProxyDictionary = port.map {
        ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": $0,
         "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": $0]
    } ?? ["HTTPEnable": 0, "HTTPSEnable": 0]
    return URLSession(configuration: configuration)
}

func describe(_ result: Result<Int, Error>) -> String {
    switch result {
    case .success(let code): return "HTTP \(code)"
    case .failure(let error as URLError):
        switch error.code {
        case .timedOut: return "timed out"
        case .cannotConnectToHost, .networkConnectionLost: return "no connection"
        case .cannotFindHost, .dnsLookupFailed: return "host not found"
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate: return "TLS error"
        default: return "error \(error.code.rawValue)"
        }
    case .failure(let error as NSError) where error.domain == kCFErrorDomainCFNetwork as String && error.code == 310:
        return "proxy couldn’t reach the site"
    case .failure(let error): return "error \((error as NSError).code)"
    }
}

struct DomainReport {
    var lines: [String]
    var summary: String
    /// Domains that didn't load through the tunnel.
    var failed: [String]
    /// The status of the failed domains that answered with a refusal, such as 403.
    var refused: [String: Int] = [:]
    /// Failed domains that got no answer over the normal route either, so the site itself may be down.
    var downEverywhere: [String] = []
}

/// Checks the domains through the tunnel only and blocks until done, or until `cancelled` says so, which returns nil.
/// Used by server tests.
func checkDomainsBlocking(_ domains: [String], port: Int, attempts: [TimeInterval] = serverTestAttempts,
                          cancelled: () -> Bool) -> DomainReport? {
    let done = DispatchSemaphore(value: 0)
    let result = ResultBox<DomainReport>()
    checkDomains(domains, port: port, direct: false, attempts: attempts) { report in
        result.value = report
        done.signal()
    }
    while done.wait(timeout: .now() + 0.2) == .timedOut {
        if cancelled() { return nil }
    }
    return result.value
}

/// Loads https://<domain>/ through the tunnel and, when `direct` is set, over the normal route too.
/// Each entry of `attempts` is one try through the tunnel and how long it waits; the normal route gets one try with the last.
func checkDomains(_ domains: [String], port: Int, direct: Bool = true, attempts: [TimeInterval] = domainCheckAttempts,
                  completion: @escaping @Sendable (DomainReport) -> Void) {
    let longest = attempts.max() ?? 20
    let sessions = (tunnel: checkSession(port: port, timeout: longest), direct: checkSession(port: nil, timeout: longest))
    let lock = NSLock()
    // Filled from the sessions' queues while holding lock, and read once every request is done.
    let box = ResultBox<[String: (tunnel: Result<Int, Error>?, direct: Result<Int, Error>?)]>()
    box.value = [:]
    let group = DispatchGroup()

    for domain in domains {
        guard let url = URL(string: "https://\(domain)/") else { continue }
        for viaTunnel in direct ? [true, false] : [true] {
            group.enter()
            let session = viaTunnel ? sessions.tunnel : sessions.direct
            let tries = viaTunnel ? attempts : [longest]
            @Sendable func attempt(_ index: Int) {
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: tries[index])
                request.setValue("text/html,*/*", forHTTPHeaderField: "Accept")
                session.dataTask(with: request) { _, response, error in
                    if error != nil, index + 1 < tries.count { attempt(index + 1); return }
                    let result: Result<Int, Error> = error.map { .failure($0) }
                        ?? .success((response as? HTTPURLResponse)?.statusCode ?? 0)
                    lock.lock()
                    if viaTunnel { box.value![domain, default: (nil, nil)].tunnel = result }
                    else { box.value![domain, default: (nil, nil)].direct = result }
                    lock.unlock()
                    group.leave()
                }.resume()
            }
            attempt(0)
        }
    }

    group.notify(queue: .global()) {
        sessions.tunnel.finishTasksAndInvalidate()
        sessions.direct.finishTasksAndInvalidate()
        var failed: [String] = []
        var refused: [String: Int] = [:]
        var down: [String] = []
        let results = box.value!
        let lines = domains.map { domain -> String in
            let entry = results[domain]
            let tunnel = entry?.tunnel ?? .failure(URLError(.unknown))
            var ok = false
            if case .success(let code) = tunnel {
                switch siteAnswer(status: code) {
                case .reached: ok = true
                case .refused: refused[domain] = code
                case .failed: break
                }
            }
            if !ok { failed.append(domain) }
            if !ok, case .failure? = entry?.direct { down.append(domain) }
            let line = "\(ok ? "✓" : "✗") \(domain): \(describe(tunnel)) through the tunnel"
            guard direct else { return line }
            return line + " (\(describe(entry?.direct ?? .failure(URLError(.unknown)))) direct)"
        }
        let summary = failed.isEmpty
            ? "All \(domains.count) domains load through the tunnel."
            : "\(failed.count) of \(domains.count) domains don’t load through the tunnel."
        completion(DomainReport(lines: lines, summary: summary, failed: failed, refused: refused, downEverywhere: down))
    }
}

/// The public address and place the tunnel's traffic leaves from, such as "203.0.113.7 · Frankfurt, DE".
/// Asks ipinfo.io through the tunnel, and api.ipify.org for the address alone when that fails. Calls back on any queue.
func fetchExit(port: Int, completion: @escaping @Sendable (String?) -> Void) {
    let session = checkSession(port: port)
    session.dataTask(with: URL(string: "https://ipinfo.io/json")!) { data, _, _ in
        if let data, let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = info["ip"] as? String {
            let place = [info["city"] as? String, info["country"] as? String].compactMap { $0 }.filter { !$0.isEmpty }
            session.finishTasksAndInvalidate()
            completion(place.isEmpty ? ip : "\(ip) · \(place.joined(separator: ", "))")
            return
        }
        session.dataTask(with: URL(string: "https://api.ipify.org")!) { data, _, _ in
            session.finishTasksAndInvalidate()
            let ip = data.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
            completion(ip.flatMap { isIPv4($0) || $0.contains(":") ? $0 : nil })
        }.resume()
    }.resume()
}
