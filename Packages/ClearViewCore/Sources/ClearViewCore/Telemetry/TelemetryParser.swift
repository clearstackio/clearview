import Foundation

public enum TelemetryParseError: Error, Sendable, Equatable {
    case missingFraming
}

public enum TelemetryParser {
    private static let ignoredFilesystems: Set<String> = [
        "tmpfs", "devtmpfs", "udev", "overlay", "squashfs", "efivarfs", "shm", "none"
    ]

    public static func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        capabilities: HostCapabilities? = nil,
        collectedAt: Date = Date()
    ) throws -> HostSnapshot {
        let sections = splitSections(try framedBody(rawOutput))

        // Identity
        var hostname: String?
        var kernelRelease: String?
        var architecture: String?
        var osPrettyName: String?
        for line in sections["HEADER", default: []] {
            if line.hasPrefix("H:") { hostname = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("R:") { kernelRelease = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("M:") { architecture = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("PRETTY_NAME=") {
                osPrettyName = line.dropFirst("PRETTY_NAME=".count)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    .nilIfEmpty
            }
        }

        // Uptime
        let uptimeSeconds: TimeInterval? = sections["UPTIME", default: []].first.flatMap { line in
            line.split(whereSeparator: \.isWhitespace).first.flatMap { TelemetryParser.finite($0) }
        }

        let deltaUptime: TimeInterval? = {
            guard let now = uptimeSeconds, let prev = previous?.uptimeSeconds, now > prev else { return nil }
            return now - prev
        }()

        // Load
        var load1m: Double?
        var load5m: Double?
        var load15m: Double?
        if let loadLine = sections["LOAD", default: []].first {
            let parts = loadLine.split(whereSeparator: \.isWhitespace)
            if parts.count >= 3 {
                load1m = TelemetryParser.finite(parts[0])
                load5m = TelemetryParser.finite(parts[1])
                load15m = TelemetryParser.finite(parts[2])
            }
        }

        // CPU ticks & cores
        let statLines = sections["STAT", default: []]
        let rawCPUTicks = statLines.first.flatMap(parseCPUTicks)
        let cpuCores = statLines.dropFirst().first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }

        var cpuUsagePercent: Double?
        var ioWaitPercent: Double?
        if let current = rawCPUTicks,
           let prev = previous?.rawCPUTicks,
           deltaUptime != nil,
           current.total > prev.total,
           current.nonIdle >= prev.nonIdle,
           current.iowait >= prev.iowait
        {
            let dTotal = Double(current.total - prev.total)
            let dNonIdle = Double(current.nonIdle - prev.nonIdle)
            let dIOWait = Double(current.iowait - prev.iowait)
            cpuUsagePercent = min(max((dNonIdle / dTotal) * 100.0, 0), 100)
            ioWaitPercent = min(max((dIOWait / dTotal) * 100.0, 0), 100)
        }

        // Memory
        let mem = parseMemInfo(sections["MEM", default: []])

        // Disks
        let mounts = parseDF(sections["DF", default: []])

        // Disk I/O (512-byte sectors)
        let rawDisk = parseDiskIO(sections["DISKIO", default: []])
        var diskReadBPS: Double?
        var diskWriteBPS: Double?
        if let current = rawDisk,
           let prev = previous?.rawDiskCounters,
           let dt = deltaUptime, dt > 0,
           current.readSectors >= prev.readSectors,
           current.writeSectors >= prev.writeSectors
        {
            diskReadBPS = Double(current.readSectors - prev.readSectors) * 512.0 / dt
            diskWriteBPS = Double(current.writeSectors - prev.writeSectors) * 512.0 / dt
        }

        // Network
        let rawNet = parseNetDev(sections["NET", default: []])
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

        // Thermal (millidegrees C)
        let cpuTempC: Double? = sections["TEMP", default: []].first.flatMap { line in
            guard let milli = TelemetryParser.finite(line.trimmingCharacters(in: .whitespaces)), milli > 0 else { return nil }
            return milli > 1000 ? milli / 1000.0 : milli
        }

        // Top Processes
        let processes = parseProcesses(sections["PS", default: []])

        // Systemd
        let systemd = parseSystemd(sections["SYS", default: []])

        // Docker (preserve previous per-container stats if fastProbe omitted @@DOCKER_STATS)
        let docker = parseDocker(
            psLines: sections["DOCKER", default: []],
            statsLines: sections["DOCKER_STATS"],
            previousDocker: previous?.docker
        )

        // Status classification
        let status = classifyStatus(
            thresholds: host.thresholds,
            cpuPercent: cpuUsagePercent,
            cpuCores: cpuCores,
            load1m: load1m,
            memTotal: mem.total,
            memUsed: mem.used,
            mounts: mounts,
            systemd: systemd,
            docker: docker
        )

        let summary = buildRawTextSummary(
            host: host,
            hostname: hostname,
            os: osPrettyName,
            kernel: kernelRelease,
            uptime: uptimeSeconds,
            cpu: cpuUsagePercent,
            iowait: ioWaitPercent,
            load1m: load1m,
            load5m: load5m,
            load15m: load15m,
            memUsed: mem.used,
            memTotal: mem.total,
            mounts: mounts,
            systemd: systemd,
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
            osPrettyName: osPrettyName,
            kernelRelease: kernelRelease,
            architecture: architecture,
            uptimeSeconds: uptimeSeconds,
            cpuCores: cpuCores,
            load1m: load1m,
            load5m: load5m,
            load15m: load15m,
            cpuUsagePercent: cpuUsagePercent,
            ioWaitPercent: ioWaitPercent,
            cpuTemperatureC: cpuTempC,
            rawCPUTicks: rawCPUTicks,
            memTotalBytes: mem.total,
            memAvailableBytes: mem.available,
            memUsedBytes: mem.used,
            swapTotalBytes: mem.swapTotal,
            swapUsedBytes: mem.swapUsed,
            mounts: mounts,
            diskReadBytesPerSec: diskReadBPS,
            diskWriteBytesPerSec: diskWriteBPS,
            rawDiskCounters: rawDisk,
            netRxBytesPerSec: netRxBPS,
            netTxBytesPerSec: netTxBPS,
            rawNetCounters: rawNet,
            systemd: systemd,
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

    // MARK: - Section Splitting

    /// The lines between a line that is exactly `@@BEGIN` and the last line that is exactly `@@END`. Markers are
    /// whole lines, so a process or file named `@@END` cannot cut the output short.
    static func framedBody(_ rawOutput: String) throws -> String {
        let lines = rawOutput.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        // Markers may carry trailing spaces or a byte-order mark (PowerShell); the lines between are kept as sent.
        let marker = { (line: String) in line.trimmingCharacters(in: CharacterSet.whitespaces.union(["\u{FEFF}"])) }
        guard let begin = lines.firstIndex(where: { marker($0) == "@@BEGIN" }),
              let end = lines.lastIndex(where: { marker($0) == "@@END" }), end > begin
        else { throw TelemetryParseError.missingFraming }
        return lines[(begin + 1)..<end].joined(separator: "\n")
    }

    /// Splits framed output at section headers (`@@NAME`, capitals, digits and `_` only). A section that appears a
    /// second time is ignored, so lines cannot be added to an earlier section by forging its header.
    static func splitSections(_ framed: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        var current: String? = "HEADER"
        for rawLine in framed.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let header = line.trimmingCharacters(in: CharacterSet.whitespaces.union(["\u{FEFF}"]))
            if header.hasPrefix("@@"), Self.isSectionName(header.dropFirst(2)) {
                let name = String(header.dropFirst(2))
                current = result[name] == nil ? name : nil
                if let current { result[current] = [] }
            } else if !line.isEmpty, let current, result[current, default: []].count < maxLines(for: current) {
                result[current, default: []].append(line)
            }
        }
        return result
    }

    /// The scripts print at most a few dozen lines per section; more is hostile output, and dropping it keeps the
    /// parsers' work bounded (some compare every line of one section with every line of another).
    static let maxLinesPerSection = 400

    /// `df` lists overlay and shm mounts too (hundreds on a busy Docker host) and is parsed in one pass, so it gets
    /// more room, so a real mount listed late is not lost.
    static func maxLines(for section: String) -> Int {
        section == "DF" ? 4_000 : maxLinesPerSection
    }

    private static func isSectionName(_ name: Substring) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy {
            ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
        }
    }

    // MARK: - Parsers

    private static func parseCPUTicks(_ line: String) -> RawCPUTicks? {
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.first == "cpu", parts.count >= 5 else { return nil }
        let nums = parts.dropFirst().prefix(8).compactMap { UInt64($0) }
        guard nums.count >= 4 else { return nil }
        let user = nums[0]
        let nice = nums[1]
        let system = nums[2]
        let idle = nums[3]
        let iowait = nums.count > 4 ? nums[4] : 0
        let irq = nums.count > 5 ? nums[5] : 0
        let softirq = nums.count > 6 ? nums[6] : 0
        let steal = nums.count > 7 ? nums[7] : 0
        // Server output is hostile: a sum that overflows makes the line unreadable, never a crash.
        guard let nonIdle = Self.checkedSum([user, nice, system, irq, softirq, steal]),
              let total = Self.checkedSum([nonIdle, idle, iowait])
        else { return nil }
        return RawCPUTicks(nonIdle: nonIdle, iowait: iowait, total: total)
    }

    private struct MemParsed {
        var total: UInt64?
        var available: UInt64?
        var used: UInt64?
        var swapTotal: UInt64?
        var swapUsed: UInt64?
    }

    private static func parseMemInfo(_ lines: [String]) -> MemParsed {
        var map: [String: UInt64] = [:]
        for line in lines {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let kb = UInt64(parts[1]) else { continue }
            let (bytes, overflow) = kb.multipliedReportingOverflow(by: 1024)
            guard !overflow else { continue }
            let key = String(parts[0].dropLast(parts[0].hasSuffix(":") ? 1 : 0))
            map[key] = bytes
        }
        var out = MemParsed()
        out.total = map["MemTotal"]
        if let avail = map["MemAvailable"] {
            out.available = avail
        } else if let free = map["MemFree"] {
            let (s1, ov1) = free.addingReportingOverflow(map["Buffers"] ?? 0)
            let (s2, ov2) = s1.addingReportingOverflow(map["Cached"] ?? 0)
            out.available = (!ov1 && !ov2) ? s2 : nil
        }
        if let total = out.total, let avail = out.available {
            out.used = total >= avail ? total - avail : 0
        }
        out.swapTotal = map["SwapTotal"]
        if let st = map["SwapTotal"], let sf = map["SwapFree"] {
            out.swapUsed = st >= sf ? st - sf : 0
        }
        return out
    }

    private static func parseDF(_ lines: [String]) -> [DiskMount] {
        var mounts: [DiskMount] = []
        for line in lines.dropFirst() {
            let parts = line.split(maxSplits: 5, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 6,
                  let totalK = UInt64(parts[1]),
                  let usedK = UInt64(parts[2]),
                  let availK = UInt64(parts[3]),
                  totalK > 0,
                  let totalBytes = Self.kibibytesToBytes(totalK),
                  let usedBytes = Self.kibibytesToBytes(usedK),
                  let availableBytes = Self.kibibytesToBytes(availK)
            else { continue }
            let fs = String(parts[0])
            let mount = String(parts[5]).trimmingCharacters(in: .whitespaces)
            if ignoredFilesystems.contains(fs) || fs.hasPrefix("cgroup") || mount.hasPrefix("/snap/") {
                continue
            }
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

    private static func parseDiskIO(_ lines: [String]) -> RawDiskCounters? {
        var readSectors: UInt64 = 0
        var writeSectors: UInt64 = 0
        var sawAny = false
        for line in lines {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3,
                  let r = UInt64(parts[1]),
                  let w = UInt64(parts[2])
            else { continue }
            let dev = String(parts[0])
            // Skip loop/ram devices and numbered partitions (keep whole block devices like sda, vda, nvme0n1)
            if dev.hasPrefix("loop") || dev.hasPrefix("ram") || dev.hasPrefix("dm-") { continue }
            if dev.hasPrefix("nvme") && dev.contains("p") { continue }
            if !dev.hasPrefix("nvme"), let last = dev.last, last.isNumber { continue }
            readSectors &+= r
            writeSectors &+= w
            sawAny = true
        }
        return sawAny ? RawDiskCounters(readSectors: readSectors, writeSectors: writeSectors) : nil
    }

    private static func parseNetDev(_ lines: [String]) -> RawNetCounters? {
        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var sawAny = false
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let iface = line[..<colon].trimmingCharacters(in: .whitespaces)
            if iface == "lo" || iface.hasPrefix("veth") || iface.hasPrefix("docker") || iface.hasPrefix("br-") {
                continue
            }
            let rhs = line[line.index(after: colon)...].split(whereSeparator: \.isWhitespace)
            guard rhs.count >= 9, let r = UInt64(rhs[0]), let t = UInt64(rhs[8]) else { continue }
            rx &+= r
            tx &+= t
            sawAny = true
        }
        return sawAny ? RawNetCounters(rxBytes: rx, txBytes: tx) : nil
    }

    private static func parseProcesses(_ lines: [String]) -> [ProcessItem] {
        var items: [ProcessItem] = []
        for line in lines {
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 5,
                  let pid = Int(parts[0]),
                  let cpu = TelemetryParser.finite(parts[2]),
                  let mem = TelemetryParser.finite(parts[3])
            else { continue }
            items.append(ProcessItem(
                pid: pid,
                user: String(parts[1]),
                cpuPercent: cpu,
                memPercent: mem,
                command: String(parts[4]).trimmingCharacters(in: .whitespaces)
            ))
        }
        return items
    }

    private static func parseSystemd(_ lines: [String]) -> SystemdState {
        guard let first = lines.first else { return .unavailable }
        if first == "SYS:OK" {
            // A line that names no unit still means something failed: it counts, so the host never looks
            // healthier than systemctl says.
            let units = lines.dropFirst()
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { failedUnitName($0) ?? "unreadable unit" }
            return .available(failedUnits: units)
        }
        return .unavailable
    }

    /// A line of `systemctl --failed --no-legend`: "● nginx.service loaded failed failed …". The status marker
    /// varies ("●", "×", "*" without UTF-8), so the name is the first word shaped like a unit name, which no
    /// marker is. Returns nil when the line names no unit.
    static func failedUnitName(_ line: String) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:_.@-\\")
        let name = line.split(whereSeparator: \.isWhitespace).prefix(2).first { word in
            word.contains(".") && word.count <= 256 && word.unicodeScalars.allSatisfy(allowed.contains)
        }
        return name.map(String.init)
    }

    static func parseDocker(
        psLines: [String],
        statsLines: [String]?,
        previousDocker: DockerAccessState?
    ) -> DockerAccessState {
        guard let header = psLines.first else { return .notInstalled }
        if header == "DOCKER:NONE" { return .notInstalled }
        if header == "DOCKER:DENIED" { return .permissionDenied }
        guard header.hasPrefix("DOCKER:OK:") else { return .notInstalled }

        let version = String(header.dropFirst("DOCKER:OK:".count)).nilIfEmpty

        // Parse stats map if present; otherwise reuse previous stats by container name
        struct StatsRow {
            let cpu: Double?
            let memUsed: UInt64?
            let memLimit: UInt64?
            let memPercent: Double?
            let netIO: String?
            let pids: Int?
        }

        var statsByName: [String: StatsRow] = [:]
        if let statsLines {
            for line in statsLines {
                let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard cols.count >= 6 else { continue }
                let cpu = TelemetryParser.finite(cols[1].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
                let (memUsed, memLimit) = parseDockerMemUsage(cols[2])
                let memPct = TelemetryParser.finite(cols[3].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces))
                let netIO = cols[4].trimmingCharacters(in: .whitespaces).nilIfEmpty
                let pids = Int(cols[5].trimmingCharacters(in: .whitespaces))
                statsByName[cols[0]] = StatsRow(
                    cpu: cpu,
                    memUsed: memUsed,
                    memLimit: memLimit,
                    memPercent: memPct,
                    netIO: netIO,
                    pids: pids
                )
            }
        } else if case .available(_, let prevContainers) = previousDocker {
            for c in prevContainers {
                statsByName[c.name] = StatsRow(
                    cpu: c.cpuPercent,
                    memUsed: c.memUsageBytes,
                    memLimit: c.memLimitBytes,
                    memPercent: c.memPercent,
                    netIO: c.netIO,
                    pids: c.pids
                )
            }
        }

        var containers: [DockerContainer] = []
        for line in psLines.dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 4 else { continue }
            let name = cols[0]
            let s = statsByName[name]
            containers.append(DockerContainer(
                name: name,
                state: cols[1],
                status: cols[2],
                image: cols[3],
                cpuPercent: s?.cpu,
                memUsageBytes: s?.memUsed,
                memLimitBytes: s?.memLimit,
                memPercent: s?.memPercent,
                netIO: s?.netIO,
                pids: s?.pids
            ))
        }

        // Unhealthy / restarting pinned to top, then running by CPU descending
        containers.sort { a, b in
            if a.isUnhealthy != b.isUnhealthy { return a.isUnhealthy }
            if a.isRunning != b.isRunning { return a.isRunning }
            return (a.cpuPercent ?? -1) > (b.cpuPercent ?? -1)
        }

        return .available(version: version, containers: containers)
    }

    /// Parses Docker's `MemUsage` field (e.g. `"2.4GiB / 4GiB"` or `"148MiB / 512MiB"`).
    public static func parseDockerMemUsage(_ raw: String) -> (UInt64?, UInt64?) {
        let parts = raw.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return (nil, nil) }
        return (parseHumanBytes(parts[0]), parseHumanBytes(parts[1]))
    }

    public static func parseHumanBytes(_ raw: String) -> UInt64? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        var numStr = ""
        var unitStr = ""
        for ch in trimmed {
            if ch.isNumber || ch == "." {
                if unitStr.isEmpty { numStr.append(ch) }
            } else if !ch.isWhitespace {
                unitStr.append(ch)
            }
        }
        guard let value = TelemetryParser.finite(numStr) else { return nil }
        let multiplier: Double
        switch unitStr.lowercased() {
        case "b", "": multiplier = 1
        case "kb": multiplier = 1_000
        case "kib": multiplier = 1_024
        case "mb": multiplier = 1_000_000
        case "mib": multiplier = 1_048_576
        case "gb": multiplier = 1_000_000_000
        case "gib": multiplier = 1_073_741_824
        case "tb": multiplier = 1_000_000_000_000
        case "tib": multiplier = 1_099_511_627_776
        default: return nil
        }
        let product = value * multiplier
        guard product.isFinite, product >= 0, product < Double(UInt64.max) else { return nil }
        return UInt64(product)
    }

    static func classifyStatus(
        thresholds: HealthThresholds,
        cpuPercent: Double?,
        cpuCores: Int?,
        load1m: Double?,
        memTotal: UInt64?,
        memUsed: UInt64?,
        mounts: [DiskMount],
        systemd: SystemdState,
        docker: DockerAccessState
    ) -> HostStatus {
        if !systemd.failedUnits.isEmpty { return .degraded }
        if docker.unhealthyCount > 0 { return .degraded }
        if let cpu = cpuPercent, cpu >= thresholds.cpuWarnPercent { return .degraded }
        if let cores = cpuCores, cores > 0, let l1 = load1m, l1 >= Double(cores) * thresholds.loadPerCoreWarn {
            return .degraded
        }
        if let total = memTotal, let used = memUsed, total > 0,
           (Double(used) / Double(total)) * 100.0 >= thresholds.memWarnPercent
        {
            return .degraded
        }
        if mounts.contains(where: { $0.usedPercent >= thresholds.diskWarnPercent }) {
            return .degraded
        }
        return .online
    }

    static func buildRawTextSummary(
        host: HostConfig,
        hostname: String?,
        os: String?,
        kernel: String?,
        uptime: TimeInterval?,
        cpu: Double?,
        iowait: Double?,
        load1m: Double?,
        load5m: Double?,
        load15m: Double?,
        memUsed: UInt64?,
        memTotal: UInt64?,
        mounts: [DiskMount],
        systemd: SystemdState,
        docker: DockerAccessState
    ) -> String {
        var lines: [String] = []
        lines.append("host: \(host.displayName) (\(host.connectionString))")
        if let hostname { lines.append("hostname: \(hostname)") }
        if let os { lines.append("os: \(os) (\(kernel ?? "unknown"))") }
        if let uptime, uptime.isFinite, uptime >= 0, uptime < Double(Int.max) {
            lines.append("uptime_sec: \(Int(uptime))")
        }
        if let cpu {
            let ioStr = iowait.map { String(format: " iowait=%.1f%%", $0) } ?? ""
            lines.append(String(format: "cpu: %.1f%%%@", cpu, ioStr))
        }
        if let l1 = load1m, let l5 = load5m, let l15 = load15m {
            lines.append(String(format: "load: %.2f %.2f %.2f", l1, l5, l15))
        }
        if let u = memUsed, let t = memTotal, t > 0 {
            let pct = Double(u) / Double(t) * 100
            lines.append(String(format: "mem: %llu / %llu B (%.1f%%)", u, t, pct))
        }
        for m in mounts {
            lines.append(String(format: "disk %@: %.1f%% (%@)", m.mountPoint, m.usedPercent, m.filesystem))
        }
        switch systemd {
        case .available(let failed):
            lines.append("systemd_failed: \(failed.isEmpty ? "0" : failed.joined(separator: ", "))")
        case .unavailable:
            lines.append("systemd: unavailable")
        }
        switch docker {
        case .available(let ver, let list):
            lines.append("docker: \(ver ?? "unknown") (\(list.filter(\.isRunning).count)/\(list.count) running)")
        case .permissionDenied:
            lines.append("docker: permission_denied")
        case .notInstalled:
            break
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Checked arithmetic for server numbers

extension TelemetryParser {
    /// Sum of server-supplied counters, or nil when it overflows (the value is then unreadable, not a crash).
    static func checkedSum(_ values: [UInt64]) -> UInt64? {
        var sum: UInt64 = 0
        for value in values {
            let (next, overflow) = sum.addingReportingOverflow(value)
            if overflow { return nil }
            sum = next
        }
        return sum
    }

    /// `df -k` kibibytes as bytes, or nil when that overflows.
    static func kibibytesToBytes(_ kib: UInt64) -> UInt64? {
        let (bytes, overflow) = kib.multipliedReportingOverflow(by: 1024)
        return overflow ? nil : bytes
    }

    /// A server-supplied number that is finite (`nan` and `inf` parse as Double but are not values).
    static func finite<S: StringProtocol>(_ text: S) -> Double? {
        Double(text).flatMap { $0.isFinite ? $0 : nil }
    }
}
