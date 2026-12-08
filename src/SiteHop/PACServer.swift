import Foundation
import Network

final class PACServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "sitehop.pac")
    private let path = "/\(UUID().uuidString)/proxy.pac"
    private let script: Data
    private let onFetch: () -> Void

    init(script: String, onFetch: @escaping () -> Void = {}) throws {
        self.script = Data(script.utf8)
        self.onFetch = onFetch
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(completion: @escaping (Result<String, Error>) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard let port = self.listener.port else {
                    completion(.failure(SetupError("The local rules server has no port.")))
                    return
                }
                completion(.success("http://127.0.0.1:\(port.rawValue)\(self.path)"))
            case .failed(let error):
                completion(.failure(error))
            default:
                return
            }
            self.listener.stateUpdateHandler = nil
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + 5) { connection.cancel() }
            self.receive(on: connection, buffer: Data())
        }
        listener.start(queue: queue)
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] content, _, complete, error in
            guard let self, error == nil else { connection.cancel(); return }
            var request = buffer
            if let content { request.append(content) }
            guard request.count <= 8192 else { connection.cancel(); return }
            guard let headerEnd = request.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { connection.cancel() }
                else { self.receive(on: connection, buffer: request) }
                return
            }
            let header = String(decoding: request[..<headerEnd.lowerBound], as: UTF8.self)
            let lines = header.components(separatedBy: "\r\n")
            let expectedHost = "host: 127.0.0.1:\(self.listener.port?.rawValue ?? 0)"
            let matched = lines.first?.hasPrefix("GET \(self.path) HTTP/") == true
                && lines.dropFirst().contains(where: { $0.lowercased() == expectedHost })
            let responseBody = matched ? self.script : Data()
            let status = matched ? "200 OK" : "404 Not Found"
            var response = Data(("HTTP/1.1 \(status)\r\n"
                + "Content-Type: application/x-ns-proxy-autoconfig; charset=utf-8\r\n"
                + "Cache-Control: no-store\r\nConnection: close\r\n"
                + "Content-Length: \(responseBody.count)\r\n\r\n").utf8)
            response.append(responseBody)
            connection.send(content: response, completion: .contentProcessed { error in
                connection.cancel()
                if matched && error == nil { self.onFetch() }
            })
        }
    }

    deinit { listener.cancel() }
}
