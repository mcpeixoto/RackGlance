import Testing
@testable import RackCore

@Test func realisticSSHConfig() {
    let config = """
    # Personal config
    Include ~/.ssh/config.d/*
    Include work_hosts

    Host *
        ServerAliveInterval 60
        IdentityAgent ~/.1password/agent.sock

    Host ubuntudesktop vrserver   # home box
    \tHostName 192.168.1.10
    \tUser me
    \tProxyCommand ~/.ssh/proxy.sh %h

    HOST=gamingmachine
      hostname 192.168.1.73

    host = nas
      HostName nas.local

    Host *.internal !bastion.internal
      ProxyJump bastion

    Host web-? db[12]* build-01
      User deploy

    Match host *.corp exec "test -f ~/.vpn"
      User corp

    Host\t"quoted-host"\tvrserver
      Port 2222

    #Host commented-out
    Host foo#bar
    Host gpu1 # gpu2
    """
    #expect(SSHConfigImport.hostAliases(from: config) == [
        "ubuntudesktop", "vrserver", "gamingmachine", "nas", "build-01", "quoted-host", "foo#bar", "gpu1",
    ])
}

@Test func emptyAndMalformedConfigNeverCrash() {
    #expect(SSHConfigImport.hostAliases(from: "").isEmpty)
    #expect(SSHConfigImport.hostAliases(from: "Host\nHost=\n=\n\"\nHost \"unterminated").elementsEqual(["unterminated"]))
    #expect(SSHConfigImport.hostAliases(from: "\r\nHost a\r\nHost b a\r\n") == ["a", "b"])
}
