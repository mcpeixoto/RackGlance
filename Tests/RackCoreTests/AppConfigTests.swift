import Foundation
import Testing
@testable import RackCore

@Test func appConfigRoundTrips() throws {
    let host = HostConfig(name: "box", sshTarget: "box", interval: 10, slowEvery: 3, enabled: false)
    let rule = AlertRule(hostID: host.id, metric: .cpuPercent, comparison: .above, threshold: 90, forSeconds: 300)
    let config = AppConfig(hosts: [host], rules: [rule], menuBarStyle: .sparkline, notificationsEnabled: false, launchAtLogin: true)
    let decoded = try AppConfig.decode(config.encode())
    #expect(decoded == config)
}

@Test func appConfigEncodesPrettySortedKeys() throws {
    let text = try #require(String(data: AppConfig().encode(), encoding: .utf8))
    #expect(text.contains("\n"))
    let keys = ["hosts", "launchAtLogin", "menuBarStyle", "notificationsEnabled", "rules", "version"]
    let positions = keys.compactMap { text.range(of: "\"\($0)\"")?.lowerBound }
    #expect(positions.count == keys.count)
    #expect(positions == positions.sorted())
}

@Test func appConfigMissingKeysGetDefaults() throws {
    let decoded = try AppConfig.decode(Data("{}".utf8))
    #expect(decoded.version == 1)
    #expect(decoded.hosts.isEmpty)
    #expect(decoded.rules.map(\.metric) == AlertRule.defaults.map(\.metric))
    #expect(decoded.menuBarStyle == .dotAndWorstCPU)
    #expect(decoded.notificationsEnabled == true)
    #expect(decoded.launchAtLogin == false)
}

@Test func appConfigPartialKeysKeepTheRest() throws {
    let decoded = try AppConfig.decode(Data(#"{"notificationsEnabled": false, "menuBarStyle": "dot"}"#.utf8))
    #expect(decoded.notificationsEnabled == false)
    #expect(decoded.menuBarStyle == .dot)
    #expect(decoded.launchAtLogin == false)
    #expect(decoded.hosts.isEmpty)
}

@Test func appConfigIgnoresUnknownKeysAndStyles() throws {
    let json = #"{"version": 1, "futureFeature": {"x": 1}, "menuBarStyle": "hologram", "launchAtLogin": true}"#
    let decoded = try AppConfig.decode(Data(json.utf8))
    #expect(decoded.menuBarStyle == .dotAndWorstCPU)
    #expect(decoded.launchAtLogin == true)
}

@Test func appConfigRejectsNonJSON() {
    #expect(throws: (any Error).self) { try AppConfig.decode(Data("not json".utf8)) }
}
