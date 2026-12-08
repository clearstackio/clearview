import Foundation
import Testing
@testable import ClearViewCore

// A server can send anything back. Whatever it sends, parsing must not crash the app.

/// Small deterministic generator, so a failure can be reproduced from its seed.
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let sections = [
    "@@AGENTS", "@@BEGIN", "@@BOOT", "@@CAPS", "@@CAPS_END", "@@CORES", "@@CPU", "@@DF", "@@DISKIO", "@@DOCKER",
    "@@DOCKER_STATS", "@@END", "@@LLMS", "@@LOAD", "@@MCP", "@@MEM", "@@MEMTOTAL", "@@NET", "@@PORTS", "@@PS",
    "@@STAT", "@@SWAP", "@@SYS", "@@TEMP", "@@UPTIME", "@@VMS", "@@VMSTAT"
]

private let tokens = [
    "", " ", "\t", ":", "::", "|", "%", "-", "-1", "0", "1", "42", "99.9", "-0.5", "1e308", "NaN", "inf",
    "18446744073709551615", "18446744073709551616", "9223372036854775807", "-9223372036854775808",
    "cpu", "cpu0", "MemTotal:", "MemAvailable:", "kB", "/", "/dev/sda1", "eth0", "lo", "MCPITEM", "MCPFILE:x",
    "--MCPFILE_END--", "AGENT:", "SESSION", "PROC", "ENG:", "VIRSH:", "DOCKER:OK:", "DOCKER:DENIED", "Up 3 hours",
    "running", "1.5GiB / 2GiB", "12%", "*:3000", "127.0.0.1:29979", "[::]:22", "\u{0}", "é", "😀", "{", "}", "\"",
    "'", "\\", "$(rm -rf /)", String(repeating: "A", count: 300)
]

private func hostileOutput(_ rng: inout SeededRandom) -> String {
    var lines: [String] = []
    for _ in 0..<Int.random(in: 0...60, using: &rng) {
        if Int.random(in: 0..<4, using: &rng) == 0 {
            lines.append(sections.randomElement(using: &rng)!)
        } else {
            let count = Int.random(in: 0...8, using: &rng)
            let separator = ["\t", " ", ":", ""].randomElement(using: &rng)!
            lines.append((0..<count).map { _ in tokens.randomElement(using: &rng)! }.joined(separator: separator))
        }
    }
    return lines.joined(separator: "\n")
}

@Suite("Hostile server output")
struct HostileOutputTests {
    @Test("Random and malformed output never crashes any parser, also as a follow-up poll")
    func fuzzParsers() throws {
        var rng = SeededRandom(state: 20261207)
        let host = HostConfig(displayName: "web", hostname: "192.0.2.10", username: "ops", signIn: .clearViewKey,
                              collectAgents: true)
        let caps = HostCapabilities(hasSystemd: true, hasDocker: true, hasPortProbe: true, agentHarnesses: AgentHarness.allCases)
        for os in [RemoteOS.linux, .macOS] {
            let adapter = MetricsAdapterRegistry.adapter(for: os)
            var previous: HostSnapshot?
            for round in 0..<1500 {
                let raw = hostileOutput(&rng)
                _ = MetricsAdapterRegistry.parseOS(raw)
                _ = EcosystemTelemetry.parseCapabilities(raw)
                let lines = raw.components(separatedBy: "\n")
                _ = EcosystemTelemetry.parsePorts(lines)
                _ = EcosystemTelemetry.parseVMs(lines)
                _ = EcosystemTelemetry.parseLLMs(lines)
                _ = EcosystemTelemetry.parseMCPs(lines, ports: [], agentRawLines: lines)
                // Feed each result back as the previous poll: counters may go backwards or jump.
                if let snap = try? adapter.parse(rawOutput: raw, host: host, latencyMs: round, previous: previous,
                                                 capabilities: round % 2 == 0 ? caps : nil, collectedAt: Date()) {
                    previous = snap
                }
            }
        }
    }

    private static let host = HostConfig(displayName: "web", hostname: "192.0.2.10", username: "ops", signIn: .clearViewKey)

    private static func linux(stat: String = "cpu  100 0 50 9000 0 0 0 0", df: String = "", ps: String = "",
                              sys: String = "SYS:OK", tail: String = "") -> String {
        """
        @@BEGIN
        H:web-01
        @@STAT
        \(stat)
        @@MEM
        MemTotal: 2048000 kB
        MemAvailable: 1536000 kB
        @@DF
        \(df)
        @@PS
        \(ps)
        @@SYS
        \(sys)
        \(tail)
        @@END
        """
    }

    @Test("Disk and CPU numbers that overflow make the line unreadable instead of crashing the app")
    func overflowingNumbers() throws {
        let huge = "18446744073709551615"
        // df's first line is its header; a normal disk proves good lines are still read.
        let df = "Filesystem 1024-blocks Used Available Capacity Mounted on\n"
            + "/dev/sda1 \(huge) 1 1 1% /\n/dev/sdb1 1000 400 600 40% /data"
        let first = try TelemetryParser.parse(rawOutput: Self.linux(stat: "cpu \(huge) \(huge) 1 1", df: df),
                                              host: Self.host, latencyMs: 1, previous: nil)
        #expect(first.mounts.map(\.mountPoint) == ["/data"])
        // CPU % needs two polls; the overflowing tick line must not crash the second one either.
        let second = try TelemetryParser.parse(rawOutput: Self.linux(stat: "cpu \(huge) \(huge) 2 2", df: df),
                                               host: Self.host, latencyMs: 1, previous: first)
        #expect(second.cpuUsagePercent == nil)

        let mac = try MetricsAdapterRegistry.adapter(for: .macOS).parse(
            rawOutput: "@@BEGIN\nH:mac\n@@DF\n\(df)\n@@END", host: Self.host, latencyMs: 1,
            previous: nil, capabilities: nil, collectedAt: Date())
        #expect(mac.mounts.map(\.mountPoint) == ["/data"])
    }

    @Test("A line that is exactly @@END inside the output does not hide the sections after it")
    func endMarkerInsideOutput() throws {
        let snap = try TelemetryParser.parse(
            rawOutput: Self.linux(ps: "@@END", sys: "SYS:OK\nnginx.service loaded failed failed web"),
            host: Self.host, latencyMs: 1, previous: nil)
        #expect(snap.systemd.failedUnits == ["nginx.service"])
    }

    @Test("A section header that appears again is ignored, so forged lines cannot join an earlier section")
    func repeatedSectionIgnored() throws {
        let snap = try TelemetryParser.parse(
            rawOutput: Self.linux(sys: "SYS:OK", tail: "@@SYS\nSYS:OK\nforged.service loaded failed failed x"),
            host: Self.host, latencyMs: 1, previous: nil)
        #expect(snap.systemd.failedUnits.isEmpty)
    }

    @Test("A section is capped at its line limit, so hostile output cannot make parsing slow")
    func sectionLineCap() {
        let body = "@@MCP\n" + (0..<5_000).map { "line \($0)" }.joined(separator: "\n")
        #expect(TelemetryParser.splitSections(body)["MCP"]?.count == TelemetryParser.maxLinesPerSection)
    }

    @Test("nan and inf from a server are not values, and saving survives a non-finite number")
    func nonFiniteNumbers() throws {
        #expect(TelemetryParser.finite("nan") == nil)
        #expect(TelemetryParser.finite("inf") == nil)
        #expect(TelemetryParser.finite("12.5") == 12.5)
        let windows = try MetricsAdapterRegistry.adapter(for: .windows).parse(
            rawOutput: "@@BEGIN\nH:win\nCPU:nan\nUP:inf\n@@END", host: Self.host, latencyMs: 1, previous: nil,
            capabilities: nil, collectedAt: Date())
        #expect(windows.cpuUsagePercent == nil)
        #expect(windows.uptimeSeconds == nil)

        let data = try TolerantJSON.encoder().encode([Double.nan, .infinity, 1])
        let back = try TolerantJSON.decoder().decode([Double].self, from: data)
        #expect(back[0].isNaN && back[1] == .infinity && back[2] == 1)
    }

    @Test("Key files: a symlinked key is read; a FIFO or an oversized file is refused instead of blocking")
    func keyFileReads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cv-keyread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("id_ed25519").path
        try "-----BEGIN OPENSSH PRIVATE KEY-----\n".write(toFile: real, atomically: true, encoding: .utf8)
        let link = dir.appendingPathComponent("link").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        #expect(SSHKeyFile.readKeyText(link)?.hasPrefix("-----BEGIN") == true)

        let fifo = dir.appendingPathComponent("fifo").path
        #expect(mkfifo(fifo, 0o600) == 0)
        #expect(SSHKeyFile.readKeyText(fifo) == nil)   // returns at once; reading it would block

        let big = dir.appendingPathComponent("big").path
        try String(repeating: "A", count: 70_000).write(toFile: big, atomically: true, encoding: .utf8)
        #expect(SSHKeyFile.readKeyText(big) == nil)
    }
}

@Suite("Numbers from a server")
struct SafeNumbersTests {
    @Test("Values that do not fit become nil instead of crashing")
    func wholeNumber() {
        #expect(SafeNumbers.wholeNumber(41.6) == 42)
        #expect(SafeNumbers.wholeNumber(-0.4) == 0)
        #expect(SafeNumbers.wholeNumber(.nan) == nil)
        #expect(SafeNumbers.wholeNumber(.infinity) == nil)
        #expect(SafeNumbers.wholeNumber(-.infinity) == nil)
        #expect(SafeNumbers.wholeNumber(1e300) == nil)
        #expect(SafeNumbers.wholeNumber(9_223_372_036_854_775_807.0) == nil) // rounds to 2^63, one past Int.max
        // A disk that says it uses more than it holds: the percentage is huge but still not a crash.
        let mount = DiskMount(filesystem: "/dev/sda1", mountPoint: "/", totalBytes: 1, usedBytes: .max, availableBytes: 0)
        #expect(SafeNumbers.wholeNumber(mount.usedPercent) == nil)
    }

    @Test("Byte totals stop at the largest value instead of overflowing")
    func sum() {
        #expect(SafeNumbers.sum([1, 2, 3]) == 6)
        #expect(SafeNumbers.sum([UInt64]()) == 0)
        #expect(SafeNumbers.sum([.max, 1]) == .max)
        #expect(SafeNumbers.sum([.max / 2 + 1, .max / 2 + 1, 5]) == .max)
    }
}

@Suite("Agent session times from a server")
struct AgentSessionTimeTests {
    @Test("A session time far in the future or not a number is dropped, not shown")
    func futureTimesDropped() {
        let now = Date()
        let lines = [
            "SESS:claudeCode\t-opt-apps-web\tsessfar\t1e300\t10",
            "SESS:claudeCode\t-opt-apps-web\tsessahead\t\(Int(now.timeIntervalSince1970 + 3_600))\t10",
            "SESS:claudeCode\t-opt-apps-web\tsessnan\tnan\t10",
            "SESS:claudeCode\t-opt-apps-web\tsessskew\t\(Int(now.timeIntervalSince1970 + 30))\t10",
        ]
        let sessions = EcosystemTelemetry.parseAgents(lines, collectedAt: now)
        #expect(sessions.map(\.sessionLabel) == ["sessskew"])
    }
}
