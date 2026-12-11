import Foundation
import Network

/// Follows the Mac's network through macOS's own events (no polling) and reports, on the main thread, when it goes,
/// comes back or moves to another network (another Wi-Fi, Ethernet). Main thread only.
final class NetworkWatch {
    /// Whether the Mac has a usable network, as far as is known. True until macOS says otherwise.
    private(set) var online = true
    /// Called with `online` when the network goes or comes back, and with true when it moves to another network.
    var onChange: ((_ online: Bool) -> Void)?

    private let monitor = NWPathMonitor()
    /// The interfaces and gateways of the last settled path; nil before the first one.
    private var signature: String?
    private var pending: DispatchWorkItem?

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let parts = path.availableInterfaces.map(\.name) + path.gateways.map { "\($0)" }
            let signature = online ? parts.sorted().joined(separator: " ") : "offline"
            DispatchQueue.main.async { self?.update(online: online, signature: signature) }
        }
        monitor.start(queue: DispatchQueue(label: "sitehop.network"))
    }

    /// Joining a network sends several updates within a moment, and a Wi-Fi switch can pass through a short gap,
    /// so only a state that holds for a few seconds counts.
    private func update(online: Bool, signature: String) {
        pending?.cancel()
        let settle = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let previous = self.signature
            self.signature = signature
            self.online = online
            // The first state is the one SiteHop started in: only being offline needs saying.
            if previous == nil { if !online { self.onChange?(false) }; return }
            if previous != signature {
                NSLog("SiteHop network: %@", signature)
                self.onChange?(online)
            }
        }
        pending = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: settle)
    }
}
