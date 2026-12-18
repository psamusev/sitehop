import Foundation
import Network

/// Follows the Mac's network through macOS's own events (no polling) and reports, on the main thread, when it goes,
/// comes back or moves to another network (another Wi-Fi, Ethernet). Main thread only.
@MainActor final class NetworkWatch {
    /// Whether the Mac has a usable network, as far as is known. True until macOS says otherwise.
    private(set) var online = true
    /// Called with `online` when the network goes or comes back, and with true when it moves to another network.
    var onChange: ((_ online: Bool) -> Void)?

    private let monitor = NWPathMonitor()
    /// The addresses of the last settled path; nil before the first one.
    private var signature: String?
    private var pending: DispatchWorkItem?

    func start() {
        // Runs on the monitor's own queue, so it must not take the main actor's isolation.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let addresses = NetworkWatch.physicalAddresses(path)
            // A VPN app that routes the whole Mac keeps its own interface, and so the path, "satisfied" after the
            // Wi-Fi goes. Only a Wi-Fi, Ethernet or cellular interface with an address is a network.
            let online = path.status == .satisfied && !addresses.isEmpty
            let signature = online ? addresses.joined(separator: ", ") : "offline"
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
            guard previous != signature else { return }
            NSLog("SiteHop network: %@", signature)
            self.signature = signature
            self.online = online
            // The first state is the one SiteHop started in: only being offline needs saying.
            if previous == nil, online { return }
            self.onChange?(online)
        }
        pending = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: settle)
    }

    /// The IPv4 addresses of the path's Wi-Fi, Ethernet and cellular interfaces, such as "en0 192.168.0.196", which
    /// change when the Mac joins another network. An interface with only a routable IPv6 address counts by its name.
    nonisolated private static func physicalAddresses(_ path: NWPath) -> [String] {
        let physical: [NWInterface.InterfaceType] = [.wifi, .wiredEthernet, .cellular]
        let names = Set(path.availableInterfaces.filter { physical.contains($0.type) }.map(\.name))
        guard !names.isEmpty else { return [] }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found = Set<String>()
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = item.pointee
            guard let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let name = String(cString: entry.ifa_name)
            let family = Int32(address.pointee.sa_family)
            guard names.contains(name), family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(nulTerminated: host)
            // Self-assigned addresses mean no network was joined.
            if family == AF_INET, !text.hasPrefix("169.254.") { found.insert("\(name) \(text)") }
            // IPv6 privacy addresses rotate, so they would look like a new network; the interface's name stands in.
            if family == AF_INET6, !text.lowercased().hasPrefix("fe80") { found.insert(name) }
        }
        // An interface with an IPv4 address is named by it alone.
        let withIPv4 = Set(found.compactMap { $0.split(separator: " ").count == 2 ? String($0.split(separator: " ")[0]) : nil })
        return found.filter { $0.contains(" ") || !withIPv4.contains($0) }.sorted()
    }
}
