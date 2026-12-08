import Foundation

/// Zero-sudo macOS (Darwin) metrics adapter over SSH.
/// Uses native Darwin utilities (`sw_vers`, `sysctl`, `vm_stat`, `top`, `df`, `netstat`, `ps`)
/// and extends PATH to find Docker / OrbStack / Colima in Homebrew or `/usr/local/bin`.
public struct MacOSMetricsAdapter: MetricsAdapter {
    public let os: RemoteOS = .macOS

    private static let ignoredMountPrefixes = [
        "/System/Volumes/VM",
        "/System/Volumes/Preboot",
        "/System/Volumes/Update",
        "/System/Volumes/xarts",
        "/System/Volumes/iSCPreboot",
        "/System/Volumes/Hardware",
        "/System/Library/AssetsV2",
        "/System/Volumes/Data/home",
        "/private/var/vm",
        "/dev"
    ]

    public init() {}

    public func probeCommand(includeDockerStats: Bool, includeAgents: Bool, capabilities: HostCapabilities? = nil) -> String {
        let shouldCheckDocker = capabilities?.hasDocker ?? true
        let dockerStatsBlock = includeDockerStats
            ? """
            printf "@@DOCKER_STATS\\n"
            docker stats --no-stream --format "{{.Name}}\\t{{.CPUPerc}}\\t{{.MemUsage}}\\t{{.MemPerc}}\\t{{.NetIO}}\\t{{.PIDs}}" 2>/dev/null || true
            """
            : ""

        let dockerBlock = shouldCheckDocker
            ? """
            printf "@@DOCKER\\n"
            if command -v docker >/dev/null 2>&1; then
              ver=$(docker version --format "{{.Server.Version}}" 2>/dev/null)
              if [ -n "$ver" ]; then
                printf "DOCKER:OK:%s\\n" "$ver"
                docker ps -a --format "{{.Names}}\\t{{.State}}\\t{{.Status}}\\t{{.Image}}" 2>/dev/null || true
                \(dockerStatsBlock)
              else
                printf "DOCKER:DENIED\\n"
              fi
            else
              printf "DOCKER:NONE\\n"
            fi
            """
            : "printf \"@@DOCKER\\nDOCKER:NONE\\n\""

        let ecosystemBlock = capabilities.map { EcosystemTelemetry.probeBlocks(for: $0, isDarwin: true, includeAgents: includeAgents) } ?? ""

        let body = """
        PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:$HOME/.local/bin"
        printf "@@BEGIN\\n"
        printf "H:%s\\nR:%s\\nM:%s\\n" "$(uname -n 2>/dev/null)" "$(uname -r 2>/dev/null)" "$(uname -m 2>/dev/null)"
        printf "OS:%s %s\\n" "$(sw_vers -productName 2>/dev/null)" "$(sw_vers -productVersion 2>/dev/null)"
        printf "NOW:%s\\n" "$(date +%s)"
        printf "@@BOOT\\n"; sysctl -n kern.boottime 2>/dev/null || true
        printf "@@LOAD\\n"; sysctl -n vm.loadavg 2>/dev/null || true
        printf "@@CORES\\n"; sysctl -n hw.logicalcpu 2>/dev/null || true
        printf "@@CPU\\n"; top -l 1 -n 0 -s 0 2>/dev/null | grep "^CPU usage:" || true
        printf "@@MEMTOTAL\\n"; sysctl -n hw.memsize 2>/dev/null || true
        printf "@@VMSTAT\\n"; vm_stat 2>/dev/null || true
        printf "@@SWAP\\n"; sysctl -n vm.swapusage 2>/dev/null || true
        printf "@@DF\\n"; df -lkP 2>/dev/null || true
        printf "@@NET\\n"; netstat -ibn 2>/dev/null || true
        printf "@@PS\\n"; ps -Aceo pid,user,pcpu,pmem,comm -r 2>/dev/null | tail -n +2 | head -n 10 || true
        \(dockerBlock)
        \(ecosystemBlock)
        printf "@@END\\n"
        """

        return POSIXShell.wrap(body)
    }

    public func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        capabilities: HostCapabilities? = nil,
        collectedAt: Date = Date()
    ) throws -> HostSnapshot {
        let sections = TelemetryParser.splitSections(try TelemetryParser.framedBody(rawOutput))

        // Identity
        var hostname: String?
        var kernelRelease: String?
        var architecture: String?
        var osPrettyName: String?
        var remoteNowEpoch: TimeInterval?

        for line in sections["HEADER", default: []] {
            if line.hasPrefix("H:") { hostname = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("R:") { kernelRelease = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("M:") { architecture = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("OS:") { osPrettyName = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces).nilIfEmpty }
            else if line.hasPrefix("NOW:") { remoteNowEpoch = TelemetryParser.finite(line.dropFirst(4)) }
        }

        // Uptime from kern.boottime: "{ sec = 1733500000, usec = 123456 } ..."
        let uptimeSeconds: TimeInterval? = parseBoottimeUptime(
            line: sections["BOOT", default: []].first,
            nowEpoch: remoteNowEpoch ?? collectedAt.timeIntervalSince1970
        )

        let deltaUptime: TimeInterval? = {
            guard let now = uptimeSeconds, let prev = previous?.uptimeSeconds, now > prev else { return nil }
            return now - prev
        }()

        // Load averages: "{ 1.42 1.18 0.95 }"
        var load1m: Double?
        var load5m: Double?
        var load15m: Double?
        if let loadLine = sections["LOAD", default: []].first {
            let cleaned = loadLine.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
            let parts = cleaned.split(whereSeparator: \.isWhitespace)
            if parts.count >= 3 {
                load1m = TelemetryParser.finite(parts[0])
                load5m = TelemetryParser.finite(parts[1])
                load15m = TelemetryParser.finite(parts[2])
            }
        }

        // CPU cores & CPU % from `top -l 1`: "CPU usage: 12.34% user, 6.12% sys, 81.54% idle"
        let cpuCores = sections["CORES", default: []].first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let cpuUsagePercent = parseTopCPU(sections["CPU", default: []].first)

        // Memory (sysctl hw.memsize + vm_stat)
        let memTotal = sections["MEMTOTAL", default: []].first.flatMap { UInt64($0.trimmingCharacters(in: .whitespaces)) }
        let (memUsed, memAvailable) = parseVMStat(sections["VMSTAT", default: []], totalBytes: memTotal)

        // Swap (sysctl vm.swapusage): "total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)"
        let (swapTotal, swapUsed) = parseSwapUsage(sections["SWAP", default: []].first)

        // Disks (df -lkP)
        let mounts = parseMacDF(sections["DF", default: []])

        // Network (netstat -ibn)
        let rawNet = parseNetstat(sections["NET", default: []])
        var netRxBPS: Double?
        var netTxBPS: Double?
        if let current = rawNet,
           let prev = previous?.rawNetCounters,
           let dt = deltaUptime, dt > 0,
           current.rxBytes >= prev.rxBytes,
           current.txBytes >= prev.txBytes
        {
            netRxBPS = Double(current.rxBytes - prev.rxBytes) / dt
            netTxBPS = Double(current.txBytes - prev.txBytes) / dt
        }

        // Top Processes
        let processes = parseMacProcesses(sections["PS", default: []])

        // Docker (shared parser)
        let docker = TelemetryParser.parseDocker(
            psLines: sections["DOCKER", default: []],
            statsLines: sections["DOCKER_STATS"],
            previousDocker: previous?.docker
        )

        let status = TelemetryParser.classifyStatus(
            thresholds: host.thresholds,
            cpuPercent: cpuUsagePercent,
            cpuCores: cpuCores,
            load1m: load1m,
            memTotal: memTotal,
            memUsed: memUsed,
            mounts: mounts,
            systemd: .unavailable,
            docker: docker
        )

        let summary = TelemetryParser.buildRawTextSummary(
            host: host,
            hostname: hostname,
            os: osPrettyName,
            kernel: kernelRelease,
            uptime: uptimeSeconds,
            cpu: cpuUsagePercent,
            iowait: nil,
            load1m: load1m,
            load5m: load5m,
            load15m: load15m,
            memUsed: memUsed,
            memTotal: memTotal,
            mounts: mounts,
            systemd: .unavailable,
            docker: docker
        )

        let eco = EcosystemTelemetry.parse(sections: sections, collectedAt: collectedAt)

        let collectedFreshDocker = !(sections["DOCKER_STATS"] ?? []).isEmpty
        return HostSnapshot(
            hostID: host.id,
            collectedAt: collectedAt,
            status: status,
            latencyMs: latencyMs,
            errorMessage: nil,
            hostname: hostname,
            osPrettyName: osPrettyName ?? "macOS",
            kernelRelease: kernelRelease,
            architecture: architecture,
            uptimeSeconds: uptimeSeconds,
            cpuCores: cpuCores,
            load1m: load1m,
            load5m: load5m,
            load15m: load15m,
            cpuUsagePercent: cpuUsagePercent,
            ioWaitPercent: nil,
            cpuTemperatureC: nil,
            rawCPUTicks: nil,
            memTotalBytes: memTotal,
            memAvailableBytes: memAvailable,
            memUsedBytes: memUsed,
            swapTotalBytes: swapTotal,
            swapUsedBytes: swapUsed,
            mounts: mounts,
            diskReadBytesPerSec: nil,
            diskWriteBytesPerSec: nil,
            rawDiskCounters: nil,
            netRxBytesPerSec: netRxBPS,
            netTxBytesPerSec: netTxBPS,
            rawNetCounters: rawNet,
            systemd: .unavailable,
            docker: docker,
            collectedFreshDockerStats: collectedFreshDocker,
            vmEngines: eco.vmEngines,
            virtualMachines: eco.virtualMachines,
            devPorts: eco.devPorts,
            localLLMs: eco.localLLMs,
            agentSessions: eco.agentSessions,
            mcpServers: eco.mcpServers,
            capabilities: capabilities,
            topProcesses: processes,
            rawTextSummary: summary
        )
    }

    // MARK: - Darwin Parsers

    private func parseBoottimeUptime(line: String?, nowEpoch: TimeInterval) -> TimeInterval? {
        guard let line, let secRange = line.range(of: "sec = ") else { return nil }
        let rest = line[secRange.upperBound...]
        let digits = rest.prefix(while: { $0.isNumber })
        guard let bootSec = TimeInterval(digits), nowEpoch >= bootSec else { return nil }
        return nowEpoch - bootSec
    }

    private func parseTopCPU(_ line: String?) -> Double? {
        guard let line else { return nil }
        // Example: "CPU usage: 12.34% user, 6.12% sys, 81.54% idle"
        var userPct: Double?
        var sysPct: Double?
        for segment in line.split(separator: ",") {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("user") {
                userPct = extractPercent(trimmed)
            } else if trimmed.contains("sys") {
                sysPct = extractPercent(trimmed)
            }
        }
        guard let u = userPct, let s = sysPct else { return nil }
        return min(max(u + s, 0), 100)
    }

    private func extractPercent(_ text: String) -> Double? {
        for token in text.split(whereSeparator: \.isWhitespace) where token.hasSuffix("%") {
            if let v = TelemetryParser.finite(token.dropLast()) { return v }
        }
        return nil
    }

    private func parseVMStat(_ lines: [String], totalBytes: UInt64?) -> (used: UInt64?, available: UInt64?) {
        guard !lines.isEmpty else { return (nil, nil) }
        var pageSize: UInt64 = 4096
        if let first = lines.first, let range = first.range(of: "page size of ") {
            let digits = first[range.upperBound...].prefix(while: { $0.isNumber })
            if let parsed = UInt64(digits), parsed > 0 { pageSize = parsed }
        }

        var pages: [String: UInt64] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let valStr = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            if let count = UInt64(valStr) {
                pages[key] = count
            }
        }

        let active = pages["Pages active"] ?? 0
        let wired = pages["Pages wired down"] ?? 0
        let compressed = pages["Pages occupied by compressor"] ?? 0
        let (sum1, ov1) = active.addingReportingOverflow(wired)
        let (sum2, ov2) = sum1.addingReportingOverflow(compressed)
        let (used, ov3) = sum2.multipliedReportingOverflow(by: pageSize)
        guard !ov1 && !ov2 && !ov3 else { return (nil, nil) }
        if let total = totalBytes {
            let clampedUsed = min(used, total)
            return (clampedUsed, total - clampedUsed)
        }
        return (used > 0 ? used : nil, nil)
    }

    private func parseSwapUsage(_ line: String?) -> (total: UInt64?, used: UInt64?) {
        guard let line else { return (nil, nil) }
        // Example: "total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)"
        func valueAfter(_ prefix: String) -> UInt64? {
            guard let range = line.range(of: prefix) else { return nil }
            let token = line[range.upperBound...].split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            return parseDarwinSize(token)
        }
        return (valueAfter("total = "), valueAfter("used = "))
    }

    private func parseDarwinSize(_ token: String) -> UInt64? {
        func scaled(_ raw: Substring, mult: Double) -> UInt64? {
            guard let v = Double(raw), v.isFinite, v >= 0 else { return nil }
            let prod = v * mult
            guard prod.isFinite, prod >= 0, prod < Double(UInt64.max) else { return nil }
            return UInt64(prod)
        }
        if token.hasSuffix("M") { return scaled(token.dropLast(), mult: 1_048_576) }
        if token.hasSuffix("G") { return scaled(token.dropLast(), mult: 1_073_741_824) }
        if token.hasSuffix("K") { return scaled(token.dropLast(), mult: 1024) }
        return TelemetryParser.parseHumanBytes(token)
    }

    private func parseMacDF(_ lines: [String]) -> [DiskMount] {
        var mounts: [DiskMount] = []
        for line in lines.dropFirst() {
            let parts = line.split(maxSplits: 5, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 6,
                  let totalK = UInt64(parts[1]),
                  let usedK = UInt64(parts[2]),
                  let availK = UInt64(parts[3]),
                  totalK > 0,
                  let totalBytes = TelemetryParser.kibibytesToBytes(totalK),
                  let usedBytes = TelemetryParser.kibibytesToBytes(usedK),
                  let availableBytes = TelemetryParser.kibibytesToBytes(availK)
            else { continue }
            let fs = String(parts[0])
            let mount = String(parts[5]).trimmingCharacters(in: .whitespaces)
            if fs == "devfs" || fs.hasPrefix("map ") { continue }
            if Self.ignoredMountPrefixes.contains(where: { mount.hasPrefix($0) }) { continue }
            mounts.append(DiskMount(
                filesystem: fs,
                mountPoint: mount,
                totalBytes: totalBytes,
                usedBytes: usedBytes,
                availableBytes: availableBytes
            ))
        }
        return mounts.sorted { a, b in
            if a.mountPoint == "/" { return true }
            if b.mountPoint == "/" { return false }
            return a.mountPoint < b.mountPoint
        }
    }

    private func parseNetstat(_ lines: [String]) -> RawNetCounters? {
        // netstat -ibn columns on macOS for <Link#N> rows:
        // Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var sawAny = false
        for line in lines.dropFirst() {
            let cols = line.split(whereSeparator: \.isWhitespace)
            guard cols.count >= 10 else { continue }
            let iface = String(cols[0])
            let network = String(cols[2])
            guard network.hasPrefix("<Link#") else { continue }
            if iface.hasPrefix("lo") || iface.hasPrefix("gif") || iface.hasPrefix("stf") || iface.hasPrefix("anpi") {
                continue
            }
            // When Address column is present (MAC), Ibytes is col[6] and Obytes is col[9].
            // When Address column is empty (e.g. utun), Ibytes is col[5] and Obytes is col[8].
            let hasMac = cols.count >= 11 && cols[3].contains(":")
            let ibIdx = hasMac ? 6 : 5
            let obIdx = hasMac ? 9 : 8
            guard obIdx < cols.count, let ib = UInt64(cols[ibIdx]), let ob = UInt64(cols[obIdx]) else { continue }
            rx &+= ib
            tx &+= ob
            sawAny = true
        }
        return sawAny ? RawNetCounters(rxBytes: rx, txBytes: tx) : nil
    }

    private func parseMacProcesses(_ lines: [String]) -> [ProcessItem] {
        var items: [ProcessItem] = []
        for line in lines {
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 5,
                  let pid = Int(parts[0]),
                  let cpu = TelemetryParser.finite(parts[2]),
                  let mem = TelemetryParser.finite(parts[3])
            else { continue }
            let rawCmd = String(parts[4]).trimmingCharacters(in: .whitespaces)
            let name = URL(fileURLWithPath: rawCmd).lastPathComponent
            items.append(ProcessItem(
                pid: pid,
                user: String(parts[1]),
                cpuPercent: cpu,
                memPercent: mem,
                command: name.isEmpty ? rawCmd : name
            ))
        }
        return items
    }
}
