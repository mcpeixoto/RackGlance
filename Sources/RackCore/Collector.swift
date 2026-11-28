import Foundation

/// The shell script shipped to every host. It is piped to `sh -s` over ssh, so nothing is
/// installed on the server.
public enum Collector {
    public static let script: String = {
        guard let url = Bundle.module.url(forResource: "collector", withExtension: "sh"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("collector.sh missing from RackCore bundle")
        }
        return text
    }()

    /// Arguments after `sh -s --`.
    public static func arguments(for host: HostConfig) -> [String] {
        [String(max(1, host.interval)), String(max(1, host.slowEvery))]
    }
}
