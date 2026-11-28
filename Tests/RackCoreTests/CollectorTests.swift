import Testing
@testable import RackCore

@Test func collectorScriptIsBundled() {
    #expect(Collector.script.hasPrefix("#!/bin/sh"))
    #expect(Collector.script.contains("@@end"))
}

@Test func collectorArgumentsClampToOne() {
    let h = HostConfig(name: "x", sshTarget: "x", interval: 0, slowEvery: -3)
    #expect(Collector.arguments(for: h) == ["1", "1"])
}
