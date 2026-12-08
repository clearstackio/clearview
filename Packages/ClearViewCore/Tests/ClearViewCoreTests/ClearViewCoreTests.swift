import Foundation
import Testing
@testable import ClearViewCore

@Suite("ClearViewCore Tests")
struct ClearViewCoreTests {
    private let sampleHost = HostConfig(
        displayName: "web-01",
        group: "Production",
        hostname: "web-01.defined.net",
        port: 22,
        username: "ops",
        signIn: .sshKeyFile(path: "/tmp/clearview-test-key")
    )

    private func sampleOutput(
        uptime: Double,
        cpuUser: UInt64,
        cpuIdle: UInt64,
        cpuIOWait: UInt64,
        diskReadSec: UInt64,
        diskWriteSec: UInt64,
        netRx: UInt64,
        netTx: UInt64,
        dockerSection: String
    ) -> String {
        """
        Welcome banner noise before begin
        @@BEGIN
        H:web-01
        R:6.8.0-49-generic
        M:x86_64
        PRETTY_NAME="Ubuntu 24.04.1 LTS"
        @@UPTIME
        \(uptime) 12345.67
        @@LOAD
        0.42 0.38 0.31 1/312 19402
        @@STAT
        cpu  \(cpuUser) 0 100 \(cpuIdle) \(cpuIOWait) 0 0 0 0 0
        4
        @@MEM
        MemTotal:        8192000 kB
        MemFree:         1024000 kB
        MemAvailable:    3584000 kB
        Buffers:          256000 kB
        Cached:          2048000 kB
        SwapTotal:       2048000 kB
        SwapFree:        1945600 kB
        @@DF
        Filesystem     1024-blocks      Used Available Capacity Mounted on
        tmpfs               819200      1200    818000       1% /run
        /dev/sda1        104857600  43201331  61656269      42% /
        /dev/sdb1        209715200  71722598 137992602      35% /var/opt/gitlab
        @@DISKIO
        sda \(diskReadSec) \(diskWriteSec)
        sda1 99999 99999
        loop0 500 500
        @@NET
        Inter-|   Receive                                                |  Transmit
         face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
            lo: 100000 100 0 0 0 0 0 0 100000 100 0 0 0 0 0 0
          eth0: \(netRx) 5000 0 0 0 0 0 0 \(netTx) 4000 0 0 0 0 0 0
        @@TEMP
        48200
        @@PS
         1428 git              8.4 19.2 puma
         1504 git              3.8 14.6 sidekiq
        @@SYS
        SYS:OK
        \(dockerSection)
        @@END
        trailing noise
        """
    }

    @Test("Parses full telemetry and computes CPU, iowait, disk I/O, and net I/O deltas")
    func parsesFullTelemetryAndDeltas() throws {
        let dockerFull = """
        @@DOCKER
        DOCKER:OK:27.3.1
        gitlab-ce\trunning\tUp 42 days (healthy)\tgitlab/gitlab-ce:17.6
        backup-sync\trestarting\tRestarting (1) 12 seconds ago\trestic/restic:0.17
        @@DOCKER_STATS
        gitlab-ce\t11.4%\t2.4GiB / 4GiB\t60.0%\t1.2GB / 840MB\t148
        backup-sync\t0.0%\t0B / 1GiB\t0.0%\t0B / 0B\t0
        """

        let raw1 = sampleOutput(
            uptime: 1000.0,
            cpuUser: 1000, cpuIdle: 8000, cpuIOWait: 100,
            diskReadSec: 10_000, diskWriteSec: 5_000,
            netRx: 1_000_000, netTx: 500_000,
            dockerSection: dockerFull
        )
        let snap1 = try TelemetryParser.parse(rawOutput: raw1, host: sampleHost, latencyMs: 11, previous: nil)

        // First poll: delta metrics must be nil ("Sampling...")
        #expect(snap1.cpuUsagePercent == nil)
        #expect(snap1.ioWaitPercent == nil)
        #expect(snap1.diskReadBytesPerSec == nil)
        #expect(snap1.netRxBytesPerSec == nil)
        #expect(snap1.hostname == "web-01")
        #expect(snap1.osPrettyName == "Ubuntu 24.04.1 LTS")
        #expect(snap1.cpuCores == 4)
        #expect(snap1.cpuTemperatureC == 48.2)
        #expect(snap1.mounts.count == 2)
        #expect(snap1.mounts.first?.mountPoint == "/")
        #expect(snap1.topProcesses.count == 2)
        #expect(snap1.status == .degraded) // backup-sync is restarting

        // Docker containers: unhealthy pinned first, stats joined
        if case .available(let version, let containers) = snap1.docker {
            #expect(version == "27.3.1")
            #expect(containers.count == 2)
            #expect(containers[0].name == "backup-sync")
            #expect(containers[0].isUnhealthy)
            #expect(containers[1].name == "gitlab-ce")
            #expect(containers[1].cpuPercent == 11.4)
            #expect(containers[1].pids == 148)
            #expect(containers[1].memLimitBytes == UInt64(4) * 1_073_741_824)
        } else {
            Issue.record("Expected Docker .available")
        }

        // Second poll 10 seconds later
        let raw2 = sampleOutput(
            uptime: 1010.0,
            cpuUser: 1200, cpuIdle: 8700, cpuIOWait: 200, // dNonIdle=200, dIOWait=100, dIdle=700 -> dTotal=1000 -> CPU 20%, iowait 10%
            diskReadSec: 12_000, diskWriteSec: 6_000,     // dRead=2000*512/10 = 102,400 B/s
            netRx: 2_000_000, netTx: 1_500_000,           // dRx=100,000 B/s
            dockerSection: dockerFull
        )
        let snap2 = try TelemetryParser.parse(rawOutput: raw2, host: sampleHost, latencyMs: 10, previous: snap1)
        #expect(snap2.cpuUsagePercent == 20.0)
        #expect(snap2.ioWaitPercent == 10.0)
        #expect(snap2.diskReadBytesPerSec == 102_400.0)
        #expect(snap2.diskWriteBytesPerSec == 51_200.0)
        #expect(snap2.netRxBytesPerSec == 100_000.0)
        #expect(snap2.netTxBytesPerSec == 100_000.0)
    }

    @Test("Degrades progressively when Docker is denied or absent and systemd/temp are unavailable")
    func degradesProgressively() throws {
        let minimal = """
        @@BEGIN
        H:alpine-edge
        R:6.6.0-alpine
        M:aarch64
        PRETTY_NAME="Alpine Linux v3.20"
        @@UPTIME
        500.0 400.0
        @@LOAD
        0.10 0.08 0.05 1/40 120
        @@STAT
        cpu  100 0 50 9000 0 0 0 0 0 0
        2
        @@MEM
        MemTotal: 2048000 kB
        MemAvailable: 1536000 kB
        @@DF
        Filesystem 1024-blocks Used Available Capacity Mounted on
        /dev/vda1 20971520 4194304 16777216 20% /
        @@DISKIO
        @@NET
        @@TEMP
        @@PS
        @@SYS
        SYS:NONE
        @@DOCKER
        DOCKER:DENIED
        @@END
        """

        let snap = try TelemetryParser.parse(rawOutput: minimal, host: sampleHost, latencyMs: 18, previous: nil)
        #expect(snap.status == .online)
        #expect(snap.cpuTemperatureC == nil)
        #expect(snap.systemd == .unavailable)
        #expect(snap.docker == .permissionDenied)
        #expect(snap.topProcesses.isEmpty)
    }

    @Test("Names failed systemd units, not systemctl's status marker")
    func namesFailedSystemdUnits() throws {
        let raw = """
        @@BEGIN
        H:web-01
        R:6.8.0
        M:x86_64
        PRETTY_NAME="Ubuntu 24.04 LTS"
        @@UPTIME
        500.0 400.0
        @@LOAD
        0.10 0.08 0.05 1/40 120
        @@STAT
        cpu  100 0 50 9000 0 0 0 0 0 0
        2
        @@MEM
        MemTotal: 2048000 kB
        MemAvailable: 1536000 kB
        @@DF
        @@DISKIO
        @@NET
        @@TEMP
        @@PS
        @@SYS
        SYS:OK
        ● nginx.service                 loaded failed failed A high performance web server
        * backup@nightly.timer          loaded failed failed Nightly backup
        fstrim.service                  loaded failed failed Discard unused blocks
        × cron.service                  loaded failed failed Regular background program processing
          ● $(rm -rf ~)  loaded failed failed hostile
        @@DOCKER
        DOCKER:DENIED
        @@END
        """

        let snap = try TelemetryParser.parse(rawOutput: raw, host: sampleHost, latencyMs: 18, previous: nil)
        #expect(snap.systemd.failedUnits == [
            "nginx.service", "backup@nightly.timer", "fstrim.service", "cron.service", "unreadable unit",
        ])
        #expect(snap.status == .degraded)
    }

    @Test("Names listening ports from the process, then Docker's published ports, then the usual service")
    func namesListeningPorts() {
        // ss -tlnp as a normal user: only the user's own process carries users:((…)).
        let ports = [
            "LISTEN 0      511          0.0.0.0:3001       0.0.0.0:*    users:((\"node\",pid=812,fd=20))",
            "LISTEN 0      4096         0.0.0.0:5432       0.0.0.0:*",
            "LISTEN 0      4096            [::]:6379          [::]:*",
            "LISTEN 0      4096         0.0.0.0:8001       0.0.0.0:*",
            "LISTEN 0      4096         0.0.0.0:8810       0.0.0.0:*",
            "LISTEN 0      4096         0.0.0.0:9999       0.0.0.0:*",
            "LISTEN 0      4096         0.0.0.0:8125       0.0.0.0:*",
            "LISTEN 0      4096            [::]:9443          [::]:*",
        ]
        let portMap = [
            "pg\t0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp",
            "web\t127.0.0.1:8000-8002->8000-8002/tcp",
            "worker\t6379/tcp",
            "bad;name\t0.0.0.0:9999->80/tcp",
            "statsd\t0.0.0.0:8125->8125/udp",
            "portainer\t:::9443->9443/tcp",
        ]
        let result = EcosystemTelemetry.parse(sections: ["PORTS": ports, "PORTMAP": portMap], collectedAt: Date())
        let named = result.devPorts.map { "\($0.port) \($0.process) \($0.source.rawValue)" }
        #expect(named == [
            "3001 node process",
            "5432 pg container",
            "6379 redis guess",
            "8001 web container",
            "8125 listen unknown",
            "8810 listen unknown",
            "9443 portainer container",
            "9999 listen unknown",
        ])
    }

    @Test("Reads a saved port from before ports had a source, and keeps the source with agents off")
    func readsOldSavedPorts() throws {
        let old = try JSONDecoder().decode(DevPortItem.self, from: Data(#"{"port":3000,"process":"rails","isMCP":true}"#.utf8))
        #expect(old.source == .process)
        let guess = DevPortItem(port: 6379, process: "redis", isMCP: true, source: .guess).withoutAgentData
        #expect(guess.source == .guess && !guess.isMCP)
    }

    @Test("Classifies Tailscale and Defined Networking overlay addresses")
    func classifiesOverlays() {
        #expect(OverlayClassifier.classify(host: "web-01.defined.net") == .defined)
        #expect(OverlayClassifier.classify(host: "db-01.nebula") == .defined)
        #expect(OverlayClassifier.classify(host: "100.64.12.5") == .tailscale)
        #expect(OverlayClassifier.classify(host: "edge-us.example.ts.net") == .tailscale)
        #expect(OverlayClassifier.classify(host: "192.0.2.50") == .standard)
        #expect(OverlayClassifier.classify(host: "prod.example.com") == .standard)
    }

    @Test("Generates valid OpenSSH Ed25519 private and public keys")
    func generatesEd25519Keypair() {
        let pair = SSHKeyGenerator.generateEd25519(comment: "test@clearview")
        #expect(pair.privateKeyPEM.contains("-----BEGIN OPENSSH PRIVATE KEY-----"))
        #expect(pair.privateKeyPEM.contains("-----END OPENSSH PRIVATE KEY-----"))
        #expect(pair.publicKeyOpenSSH.hasPrefix("ssh-ed25519 "))
        let key = try? SSHKeyFile.parseEd25519(pair.privateKeyPEM, path: "/tmp/k", passphrase: nil)
        #expect(key.map { SSHPublicKey.openSSH($0, comment: "test@clearview") } == pair.publicKeyOpenSSH)
    }


    @Test("NodePoller classifies overlay timeouts as overlayUnreachable and records bounded history")
    func pollerOverlayTimeoutAndHistory() async {
        struct MockTimeoutTransport: SSHTransport {
            func execute(command: String, on host: HostConfig, timeout: TimeInterval, fence: ConnectionFences.Stamp?) async throws -> SSHProbeResult {
                throw SSHTransportError.timeout
            }
            func disconnect(hostID: UUID) async {}
            func disconnectAll() async {}
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("clearview-test-\(UUID().uuidString)")
        let history = HistoryRingStore(baseDirectory: tmpDir, maxSamplesPerNode: 5)
        let poller = NodePoller(transport: MockTimeoutTransport(), historyStore: history)

        let results = await poller.pollAll(hosts: [sampleHost], force: true)
        #expect(results[sampleHost.id]?.status == .overlayUnreachable)

        let stored = await history.history(for: sampleHost.id)
        #expect(stored.samples.count == 1)
        try? FileManager.default.removeItem(at: tmpDir)
    }

    @Test("MetricsAdapterRegistry detects Linux, macOS, and Windows")
    func detectsRemoteOS() {
        #expect(MetricsAdapterRegistry.parseOS("Linux\n") == .linux)
        #expect(MetricsAdapterRegistry.parseOS("Darwin\n") == .macOS)
        #expect(MetricsAdapterRegistry.parseOS("WINDOWS\n") == .windows)
        #expect(MetricsAdapterRegistry.parseOS("MINGW64_NT-10.0\n") == .windows)
    }

    @Test("MacOSMetricsAdapter parses Apple Silicon Darwin telemetry and network deltas")
    func parsesMacOSTelemetry() throws {
        let macHost = HostConfig(
            displayName: "studio-mac",
            group: "Production",
            hostname: "100.64.0.10",
            port: 22,
            username: "ops",
            signIn: .clearViewKey
        )
        let adapter = MacOSMetricsAdapter()

        let raw1 = """
        @@BEGIN
        H:studio-mac.local
        R:24.3.0
        M:arm64
        OS:macOS 15.3
        NOW:1733600000
        @@BOOT
        { sec = 1733500000, usec = 0 } Fri Dec  6 00:00:00 2024
        @@LOAD
        { 1.42 1.18 0.95 }
        @@CORES
        10
        @@CPU
        CPU usage: 12.50% user, 6.25% sys, 81.25% idle
        @@MEMTOTAL
        17179869184
        @@VMSTAT
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                               100000.
        Pages active:                             200000.
        Pages wired down:                         100000.
        Pages occupied by compressor:             100000.
        @@SWAP
        total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)
        @@DF
        Filesystem 1024-blocks Used Available Capacity Mounted on
        /dev/disk3s1s1 482797652 10485760 209715200 5% /
        devfs 200 200 0 100% /dev
        /dev/disk3s6 482797652 2097152 209715200 1% /System/Volumes/VM
        /dev/disk3s5 482797652 209715200 209715200 50% /System/Volumes/Data
        @@NET
        Name  Mtu   Network       Address            Ipkts Ierrs     Ibytes    Opkts Oerrs     Obytes  Coll
        lo0   16384 <Link#1>                        100000     0   50000000   100000     0   50000000     0
        en0   1500  <Link#14>     aa:bb:cc:dd:ee:ff  50000     0  100000000    40000     0   50000000     0
        @@PS
         1201 ops 14.2 3.1 /Applications/Xcode.app/Contents/MacOS/Xcode
         904 ops  2.5 1.4 /usr/sbin/WindowServer
        @@DOCKER
        DOCKER:OK:27.3.1
        orb-db\trunning\tUp 5 days\tpostgres:16-alpine
        @@DOCKER_STATS
        orb-db\t1.5%\t256MiB / 2GiB\t12.5%\t12MB / 8MB\t14
        @@END
        """

        let snap1 = try adapter.parse(rawOutput: raw1, host: macHost, latencyMs: 9, previous: nil)
        #expect(snap1.status == .online)
        #expect(snap1.osPrettyName == "macOS 15.3")
        #expect(snap1.cpuCores == 10)
        #expect(snap1.cpuUsagePercent == 18.75)
        #expect(snap1.uptimeSeconds == 100_000)
        #expect(snap1.memTotalBytes == 17_179_869_184)
        #expect(snap1.memUsedBytes == 400_000 * 16_384)
        #expect(snap1.swapUsedBytes == 512 * 1_048_576)
        #expect(snap1.mounts.count == 2) // `/` and `/System/Volumes/Data` (devfs & VM filtered)
        #expect(snap1.topProcesses.first?.command == "Xcode")
        #expect(snap1.systemd == .unavailable)
        #expect(snap1.docker.runningCount == 1)
        #expect(snap1.netRxBytesPerSec == nil)

        // Second poll 10s later with +1,000,000 Ibytes and +500,000 Obytes
        let raw2 = raw1
            .replacingOccurrences(of: "NOW:1733600000", with: "NOW:1733600010")
            .replacingOccurrences(of: "100000000    40000     0   50000000", with: "101000000    40500     0   50500000")
        let snap2 = try adapter.parse(rawOutput: raw2, host: macHost, latencyMs: 8, previous: snap1)
        #expect(snap2.netRxBytesPerSec == 100_000.0)
        #expect(snap2.netTxBytesPerSec == 50_000.0)
    }

    @Test("LocalMacMetricsCollector collects native localhost telemetry without SSH or real home scan")
    func collectsLocalhostMetrics() throws {
        let tmpHome = FileManager.default.temporaryDirectory.appendingPathComponent("clearview-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpHome) }

        let local = HostConfig.makeLocalhost()
        let snap = LocalMacMetricsCollector.collect(
            host: local,
            previous: nil,
            skipLocalSubprocess: true,
            homeDirectoryOverride: tmpHome
        )
        #expect(local.isLocal)
        #expect(snap.status.isReachable)
        #expect(snap.latencyMs == 0)
        #expect((snap.cpuCores ?? 0) > 0)
        #expect((snap.memTotalBytes ?? 0) > 0)
        #expect((snap.uptimeSeconds ?? 0) > 0)
        #expect(!snap.mounts.isEmpty)
        #expect(snap.rawCPUTicks != nil)
    }

    @Test("EcosystemTelemetry learns capabilities and omits missing tools from steady-state probes")
    func capabilityGatedProbes() {
        let caps = EcosystemTelemetry.parseCapabilities("""
        @@CAPS
        docker
        incus
        ports
        agent:claudeCode
        agent:pi
        @@CAPS_END
        """)
        #expect(caps.hasDocker)
        #expect(caps.hasIncus)
        #expect(!caps.hasColima)
        #expect(!caps.hasOllama)
        #expect(caps.agentHarnesses == [.claudeCode, .pi])

        let script = EcosystemTelemetry.probeBlocks(for: caps, isDarwin: false, includeAgents: true)
        #expect(script.contains("incus list"))
        #expect(!script.contains("colima list"))
        #expect(!script.contains("ollama ps"))
        #expect(script.contains(".pi/agent"))
        #expect(!script.contains(".codex/sessions"))
    }

    @Test("EcosystemTelemetry parses VMs, multi-session agents (including Pi), and MCP servers")
    func parsesVMsAgentsAndMCPs() {
        let now = Date(timeIntervalSince1970: 1_796_680_000)
        let sections: [String: [String]] = [
            "VMS": [
                "ENG:Incus\tactive\t1",
                "ENG:Colima\trunning\t1",
                "INCUS:ubuntu-dev,RUNNING,10.142.0.18 (eth0),CONTAINER",
                "COLIMA:default Running aarch64 6 12GiB 100GiB"
            ],
            "PORTS": [
                "Paper\t127.0.0.1:29979",
                "ruby\t*:3000"
            ],
            "LLMS": [
                "qwen2.5-coder:32b abc123 18.4 GB"
            ],
            "AGENTS": [
                "PROC:4821 3.9 348160 claude",
                "PROC:6310 2.3 225280 pi",
                "SESS:claudeCode\t-opt-apps-acme-api\tsess8f2a\t\(Int(now.timeIntervalSince1970 - 5))\t36",
                "SESS:claudeCode\t-opt-apps-acme-web\tsess3c19\t\(Int(now.timeIntervalSince1970 - 90))\t14",
                "SESS:pi\t-opt-apps-demo-worker\tsess9b4d\t\(Int(now.timeIntervalSince1970 - 4))\t24"
            ],
            "MCP": [
                "MCPITEM\tAntigravity\tpaper\thttp\t\t29979",
                "MCPITEM\tCodex CLI\tpostgres-ro\tstdio\t\t"
            ]
        ]

        let result = EcosystemTelemetry.parse(sections: sections, collectedAt: now)
        #expect(result.vmEngines.count == 2)
        #expect(result.virtualMachines.count == 2)
        #expect(result.devPorts.count == 2)
        #expect(result.localLLMs.first?.modelName == "qwen2.5-coder:32b")
        #expect(result.agentSessions.filter { $0.harness == .claudeCode }.count == 2)
        #expect(result.agentSessions.filter { $0.harness == .pi }.count == 1)
        #expect(result.mcpServers.count == 2)
        #expect(result.mcpServers.first(where: { $0.name == "paper" })?.isRunning == true)
        #expect(result.mcpServers.first(where: { $0.name == "postgres-ro" })?.isRunning == false)
    }

    @Test("POSIXShell.wrap quotes scripts with embedded single quotes and parseHumanBytes guards overflow")
    func shellQuotingAndNumericBounds() {
        let wrapped = POSIXShell.wrap("awk '{print $1}' /etc/hosts")
        #expect(wrapped == "sh -c 'awk '\\''{print $1}'\\'' /etc/hosts'")
        #expect(TelemetryParser.parseHumanBytes("999999999999999999999TiB") == nil)
        #expect(TelemetryParser.parseHumanBytes("-5MiB") == nil)
    }


}
