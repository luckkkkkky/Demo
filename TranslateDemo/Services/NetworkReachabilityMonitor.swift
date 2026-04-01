import Foundation
import Network

protocol NetworkReachabilityMonitoring: AnyObject {
    var isNetworkAvailable: Bool { get }
}

final class NetworkReachabilityMonitor: NetworkReachabilityMonitoring {
    static let shared = NetworkReachabilityMonitor()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "TranslateDemo.NetworkReachability")

    private(set) var isNetworkAvailable = true

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.isNetworkAvailable = path.status == .satisfied
        }
        monitor.start(queue: queue)
    }
}
