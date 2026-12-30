import Network

/// Whether this Mac has a network connection at all, as opposed to one server being out of reach.
public final class NetworkStatus: Sendable {
    private let monitor = NWPathMonitor()

    public init() { monitor.start(queue: DispatchQueue(label: "com.ceadd.iptvmonitor.network")) }
    deinit { monitor.cancel() }

    public var isUp: Bool { monitor.currentPath.status == .satisfied }
}
