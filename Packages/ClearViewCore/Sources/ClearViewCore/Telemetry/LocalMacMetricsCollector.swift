import Darwin
import Foundation
import IOKit

/// Collects This Mac's metrics: core metrics in-process through Mach, sysctl and IOKit (no SSH), plus one fixed
/// `/bin/sh` script with a watchdog for Docker, VMs, ports and local LLMs (direct build only).
public enum LocalMacMetricsCollector {
    /// `includeAgents` is checked again before each agent folder is looked at.
    public static func discoverCapabilities(includeAgents allowed: () -> Bool) -> HostCapabilities {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var caps = HostCapabilities(learnedAt: Date())
        let binPaths = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.orbstack/bin", "\(home)/.local/bin"]
        func hasBin(_ name: String) -> Bool {
            binPaths.contains { fm.isExecutableFile(atPath: "\($0)/\(name)") }
        }
        caps.hasDocker = hasBin("docker")
        caps.hasIncus = hasBin("incus")
        caps.hasColima = hasBin("colima")
        caps.hasOrbStack = hasBin("orb")
        caps.hasTart = hasBin("tart")
        caps.hasLima = hasBin("limactl")
        caps.hasOllama = hasBin("ollama")
        caps.hasPortProbe = fm.isExecutableFile(atPath: "/usr/sbin/lsof")
        guard allowed() else { return caps }

        var harnesses: [AgentHarness] = []
        let checks: [(AgentHarness, String)] = [
            (.pi, "\(home)/.pi/agent/sessions"),
            (.codex, "\(home)/.codex/sessions"),
            (.antigravity, "\(home)/.gemini/antigravity-cli/brain"),
            (.geminiCLI, "\(home)/.gemini/tmp"),
            (.openCode, "\(home)/.local/share/opencode"),
            (.cursor, "\(home)/.cursor/chats"),
            (.copilot, "\(home)/.copilot/session-state"),
            (.goose, "\(home)/.local/share/goose")
        ]
        if claudeConfigDirs(home: home).contains(where: { fm.fileExists(atPath: "\($0)/projects") }) {
            harnesses.append(.claudeCode)
        }
        for (h, path) in checks {
            guard allowed() else { return caps }
            if fm.fileExists(atPath: path) { harnesses.append(h) }
        }
        caps.agentHarnesses = harnesses
        return caps
    }

    public static func collect(
        host: HostConfig,
        previous: HostSnapshot?,
        capabilities: HostCapabilities? = nil,
        includeAgents: @Sendable () -> Bool = { false },
        skipLocalSubprocess: Bool = false,
        homeDirectoryOverride: URL? = nil,
        collectedAt: Date = Date()
    ) -> HostSnapshot {
        let info = ProcessInfo.processInfo
        let uptime = info.systemUptime
        let cores = info.processorCount
        let memTotal = info.physicalMemory

        // Kernel & arch via uname
        var uts = utsname()
        uname(&uts)
        let hostname = withUnsafePointer(to: &uts.nodename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
        let kernel = withUnsafePointer(to: &uts.release) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
        let arch = withUnsafePointer(to: &uts.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
        let osVer = info.operatingSystemVersion
        let osPretty = "macOS \(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"

        // Load averages
        var loads = [Double](repeating: 0, count: 3)
        let loadOK = getloadavg(&loads, 3) == 3

        // CPU ticks via Mach host_statistics
        let rawCPU = readMachCPUTicks()
        let deltaUptime: TimeInterval? = {
            guard let prev = previous?.uptimeSeconds, uptime > prev else { return nil }
            return uptime - prev
        }()
        var cpuPercent: Double?
        if let current = rawCPU,
           let prev = previous?.rawCPUTicks,
           deltaUptime != nil,
           current.total > prev.total,
           current.nonIdle >= prev.nonIdle
        {
            cpuPercent = min(max(Double(current.nonIdle - prev.nonIdle) / Double(current.total - prev.total) * 100.0, 0), 100)
        }

        // Memory via Mach host_statistics64
        let (memUsed, memAvail) = readMachMemory(totalBytes: memTotal)
        let (swapTotal, swapUsed) = readSwapUsage()

        // Mounted volumes via FileManager (sandbox-safe, skips hidden system volumes)
        let mounts = readLocalMounts()

        // Network RX/TX counters via getifaddrs
        let rawNet = readInterfaceCounters()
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

        // Disk read/write counters of every block device via IOKit, kept in 512-byte sectors like Linux.
        let rawDisk = readBlockDeviceCounters()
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

        let status = TelemetryParser.classifyStatus(
            thresholds: host.thresholds,
            cpuPercent: cpuPercent,
            cpuCores: cores,
            load1m: loadOK ? loads[0] : nil,
            memTotal: memTotal,
            memUsed: memUsed,
            mounts: mounts,
            systemd: .unavailable,
            docker: .notInstalled
        )

        let summary = TelemetryParser.buildRawTextSummary(
            host: host,
            hostname: hostname,
            os: osPretty,
            kernel: kernel,
            uptime: uptime,
            cpu: cpuPercent,
            iowait: nil,
            load1m: loadOK ? loads[0] : nil,
            load5m: loadOK ? loads[1] : nil,
            load15m: loadOK ? loads[2] : nil,
            memUsed: memUsed,
            memTotal: memTotal,
            mounts: mounts,
            systemd: .unavailable,
            docker: .notInstalled
        )

        let resolvedCaps = capabilities ?? (skipLocalSubprocess ? HostCapabilities(learnedAt: collectedAt) : discoverCapabilities(includeAgents: includeAgents))
        let localExtras = skipLocalSubprocess
            ? LocalExtras()
            : collectLocalEcosystem(capabilities: resolvedCaps, previous: previous, collectedAt: collectedAt)
        // Agent and MCP files are read here, in process, never by the shell script; the switch is read again
        // before each directory and each file, so switching off stops the reads that have not happened yet.
        let localAgents = readLocalAgentSessions(capabilities: resolvedCaps, homeOverride: homeDirectoryOverride,
                                                 collectedAt: collectedAt, allowed: includeAgents)
        let localMCPs = readLocalMCPServers(homeOverride: homeDirectoryOverride, ports: localExtras.devPorts, allowed: includeAgents)
        let agentsOn = includeAgents()

        return HostSnapshot(
            hostID: host.id,
            collectedAt: collectedAt,
            status: status,
            latencyMs: 0,
            errorMessage: nil,
            hostname: hostname,
            osPrettyName: osPretty,
            kernelRelease: kernel,
            architecture: arch,
            uptimeSeconds: uptime,
            cpuCores: cores,
            load1m: loadOK ? loads[0] : nil,
            load5m: loadOK ? loads[1] : nil,
            load15m: loadOK ? loads[2] : nil,
            cpuUsagePercent: cpuPercent,
            ioWaitPercent: nil,
            cpuTemperatureC: nil,
            rawCPUTicks: rawCPU,
            memTotalBytes: memTotal,
            memAvailableBytes: memAvail,
            memUsedBytes: memUsed,
            swapTotalBytes: swapTotal,
            swapUsedBytes: swapUsed,
            mounts: mounts,
            diskReadBytesPerSec: diskReadBPS,
            diskWriteBytesPerSec: diskWriteBPS,
            rawDiskCounters: rawDisk,
            netRxBytesPerSec: netRxBPS,
            netTxBytesPerSec: netTxBPS,
            rawNetCounters: rawNet,
            systemd: .unavailable,
            docker: localExtras.docker,
            vmEngines: localExtras.vmEngines,
            virtualMachines: localExtras.virtualMachines,
            devPorts: agentsOn ? localExtras.devPorts : localExtras.devPorts.map(\.withoutAgentData),
            localLLMs: localExtras.localLLMs,
            agentSessions: agentsOn ? localAgents : [],
            mcpServers: agentsOn ? localMCPs : [],
            capabilities: agentsOn ? resolvedCaps : { var c = resolvedCaps; c.agentHarnesses = []; return c }(),
            topProcesses: localExtras.topProcesses,
            rawTextSummary: summary
        )
    }

    private static func readMachCPUTicks() -> RawCPUTicks? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var loadInfo = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(loadInfo.cpu_ticks.0)
        let system = UInt64(loadInfo.cpu_ticks.1)
        let idle = UInt64(loadInfo.cpu_ticks.2)
        let nice = UInt64(loadInfo.cpu_ticks.3)
        let nonIdle = user + system + nice
        return RawCPUTicks(nonIdle: nonIdle, iowait: 0, total: nonIdle + idle)
    }

    private static func readMachMemory(totalBytes: UInt64) -> (used: UInt64?, available: UInt64?) {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var vmStats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (nil, nil) }
        let pageSize = UInt64(max(4096, Int(getpagesize())))
        let active = UInt64(vmStats.active_count)
        let wired = UInt64(vmStats.wire_count)
        let compressed = UInt64(vmStats.compressor_page_count)
        let used = min((active + wired + compressed) * pageSize, totalBytes)
        return (used, totalBytes - used)
    }

    private static func readSwapUsage() -> (total: UInt64?, used: UInt64?) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return (nil, nil) }
        return (swap.xsu_total, swap.xsu_used)
    }

    private static func readLocalMounts() -> [DiskMount] {
        let keys: [URLResourceKey] = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeNameKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return [] }

        var mounts: [DiskMount] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                  let total = vals.volumeTotalCapacity, total > 0
            else { continue }
            let avail: UInt64 = {
                if let imp = vals.volumeAvailableCapacityForImportantUsage, imp >= 0 { return UInt64(imp) }
                if let std = vals.volumeAvailableCapacity, std >= 0 { return UInt64(std) }
                return 0
            }()
            let totalU = UInt64(total)
            let usedU = totalU >= avail ? totalU - avail : 0
            mounts.append(DiskMount(
                filesystem: vals.volumeName ?? "APFS",
                mountPoint: url.path,
                totalBytes: totalU,
                usedBytes: usedU,
                availableBytes: avail
            ))
        }
        return mounts.sorted { a, b in
            if a.mountPoint == "/" { return true }
            if b.mountPoint == "/" { return false }
            return a.mountPoint < b.mountPoint
        }
    }

    private static func readInterfaceCounters() -> RawNetCounters? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return nil }
        defer { freeifaddrs(first) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var sawAny = false
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = String(cString: current.pointee.ifa_name)
            if let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_LINK),
               !iface.hasPrefix("lo"),
               !iface.hasPrefix("gif"),
               !iface.hasPrefix("stf"),
               !iface.hasPrefix("anpi"),
               let data = current.pointee.ifa_data
            {
                let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                rx &+= UInt64(ifData.ifi_ibytes)
                tx &+= UInt64(ifData.ifi_obytes)
                sawAny = true
            }
            ptr = current.pointee.ifa_next
        }
        return sawAny ? RawNetCounters(rxBytes: rx, txBytes: tx) : nil
    }

    private struct LocalExtras {
        var docker: DockerAccessState = .notInstalled
        var vmEngines: [VMEngineStatus] = []
        var virtualMachines: [VirtualMachine] = []
        var devPorts: [DevPortItem] = []
        var localLLMs: [LocalLLMModel] = []
        var topProcesses: [ProcessItem] = []
    }

    private static func collectLocalEcosystem(
        capabilities: HostCapabilities,
        previous: HostSnapshot?,
        collectedAt: Date
    ) -> LocalExtras {
        #if os(macOS) && !MAC_APP_STORE
        let dockerBlock = capabilities.hasDocker
            ? """
            printf "@@DOCKER\\n"
            ver=$(docker version --format "{{.Server.Version}}" 2>/dev/null)
            if [ -n "$ver" ]; then
              printf "DOCKER:OK:%s\\n" "$ver"
              docker ps -a --format "{{.Names}}\\t{{.State}}\\t{{.Status}}\\t{{.Image}}" 2>/dev/null || true
            else
              printf "DOCKER:DENIED\\n"
            fi
            """
            : "printf \"@@DOCKER\\nDOCKER:NONE\\n\""

        let ecoBlock = EcosystemTelemetry.probeBlocks(for: capabilities, isDarwin: true, includeAgents: false)
        let script = """
        PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:$HOME/.local/bin"
        printf "@@PS\\n"; ps -Aceo pid,user,pcpu,pmem,comm -r 2>/dev/null | tail -n +2 | head -n 10 || true
        \(dockerBlock)
        \(ecoBlock)
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            // Non-blocking bounded read with strict 2.5s deadline + 256 KB stdout cap.
            // Even if a descendant holds stdout open, the semaphore times out at 2.5s and closes the pipe + terminates proc.
            let handle = outPipe.fileHandleForReading
            let maxBytes = 256 * 1024
            let doneSem = DispatchSemaphore(value: 0)
            let collected = OutputBuffer()

            // The caller waits for this reader, so it runs at the caller's priority (no priority inversion).
            DispatchQueue.global().async(flags: .inheritQoS) {
                while true {
                    let remaining = maxBytes - collected.count
                    if remaining <= 0 { break }
                    let chunk = handle.readData(ofLength: min(16_384, remaining))
                    if chunk.isEmpty { break }
                    collected.append(chunk)
                }
                doneSem.signal()
            }

            let waitResult = doneSem.wait(timeout: .now() + 2.5)
            if waitResult == .timedOut {
                try? handle.close()
                if proc.isRunning { proc.terminate() }
            } else if proc.isRunning {
                proc.terminate()
            }
            // Reap asynchronously if still exiting so a wedged child never blocks the caller
            if proc.isRunning {
                DispatchQueue.global(qos: .utility).async { proc.waitUntilExit() }
            } else {
                proc.waitUntilExit()
            }

            let finalData = collected.data
            guard let raw = String(data: finalData, encoding: .utf8), !raw.isEmpty else {
                return LocalExtras()
            }
            let sections = TelemetryParser.splitSections(raw)
            let eco = EcosystemTelemetry.parse(sections: sections, collectedAt: collectedAt)
            let docker = TelemetryParser.parseDocker(
                psLines: sections["DOCKER", default: []],
                statsLines: nil,
                previousDocker: previous?.docker
            )
            let procs: [ProcessItem] = sections["PS", default: []].compactMap { line in
                let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
                guard parts.count == 5,
                      let pid = Int(parts[0]),
                      let cpu = Double(parts[2]),
                      let mem = Double(parts[3])
                else { return nil }
                let rawCmd = String(parts[4]).trimmingCharacters(in: .whitespaces)
                let name = URL(fileURLWithPath: rawCmd).lastPathComponent
                return ProcessItem(pid: pid, user: String(parts[1]), cpuPercent: cpu, memPercent: mem, command: name.isEmpty ? rawCmd : name)
            }
            return LocalExtras(
                docker: docker,
                vmEngines: eco.vmEngines,
                virtualMachines: eco.virtualMachines,
                devPorts: eco.devPorts,
                localLLMs: eco.localLLMs,
                topProcesses: procs
            )
        } catch {
            return LocalExtras()
        }
        #else
        return LocalExtras()
        #endif
    }

    private static func readLocalAgentSessions(
        capabilities: HostCapabilities, homeOverride: URL?, collectedAt: Date, allowed: () -> Bool
    ) -> [AgentSession] {
        guard !capabilities.agentHarnesses.isEmpty, allowed() else { return [] }
        let fm = FileManager.default
        let home = (homeOverride ?? fm.homeDirectoryForCurrentUser).path
        var results: [AgentSession] = []

        func scanFiles(in root: String, ext: String, harness: AgentHarness) {
            let rootURL = URL(fileURLWithPath: root)
            guard let enumerator = fm.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            var candidates: [(URL, Date)] = []
            while allowed(), let fileURL = enumerator.nextObject() as? URL {
                guard fileURL.pathExtension == ext,
                      let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate
                else { continue }
                let age = collectedAt.timeIntervalSince(mtime)
                if age >= 0 && age <= 3600 {
                    candidates.append((fileURL, mtime))
                }
            }
            // A subagent writes `<project>/<session>/subagents/agent-….jsonl`: it is part of that session, so it
            // counts as activity of the session, not as a session of its own. Newest file per session wins.
            var newest: [String: (project: String, label: String, mtime: Date)] = [:]
            for (url, mtime) in candidates {
                var dir = url.deletingLastPathComponent()
                var label = url.deletingPathExtension().lastPathComponent
                if dir.lastPathComponent == "subagents" {
                    label = dir.deletingLastPathComponent().lastPathComponent
                    dir = dir.deletingLastPathComponent().deletingLastPathComponent()
                }
                let dirName = dir.lastPathComponent
                let project = dirName.hasPrefix("-")
                    ? dirName.trimmingCharacters(in: CharacterSet(charactersIn: "-")).split(separator: "-").suffix(2).joined(separator: "/")
                    : dirName
                let key = "\(project):\(label)"
                if let seen = newest[key], seen.mtime >= mtime { continue }
                newest[key] = (project, label, mtime)
            }
            let shownRoot = root.hasPrefix(home + "/") ? "~" + root.dropFirst(home.count) : root
            for item in newest.values.sorted(by: { $0.mtime > $1.mtime }).prefix(5) {
                let (project, mtime) = (item.project, item.mtime)
                let age = max(0, collectedAt.timeIntervalSince(mtime))
                let state: AgentActivityState = age < 25 ? .working : (age < 300 ? .waiting : .recent)
                let label = String(item.label.prefix(12))
                results.append(AgentSession(
                    id: "\(harness.rawValue):\(project):\(label)",
                    harness: harness,
                    project: project.isEmpty ? harness.displayName.lowercased() : project,
                    sessionLabel: label,
                    state: state,
                    detail: shownRoot,
                    lastActiveAt: mtime
                ))
            }
        }

        for harness in capabilities.agentHarnesses {
            guard allowed() else { return [] }
            switch harness {
            case .claudeCode:
                for dir in claudeConfigDirs(home: home) {
                    guard allowed() else { return [] }
                    scanFiles(in: "\(dir)/projects", ext: "jsonl", harness: .claudeCode)
                }
            case .pi: scanFiles(in: "\(home)/.pi/agent/sessions", ext: "jsonl", harness: .pi)
            case .codex: scanFiles(in: "\(home)/.codex/sessions", ext: "jsonl", harness: .codex)
            case .antigravity: scanFiles(in: "\(home)/.gemini/antigravity-cli/brain", ext: "jsonl", harness: .antigravity)
            case .geminiCLI: scanFiles(in: "\(home)/.gemini/tmp", ext: "json", harness: .geminiCLI)
            default: break
            }
        }
        guard allowed() else { return [] }
        return results.sorted { a, b in
            if a.state.sortRank != b.state.sortRank { return a.state.sortRank < b.state.sortRank }
            return (a.lastActiveAt ?? .distantPast) > (b.lastActiveAt ?? .distantPast)
        }
    }

    /// Sums "Bytes (Read)" and "Bytes (Write)" of every `IOBlockStorageDriver` (no subprocess, no privileges).
    static func readBlockDeviceCounters() -> RawDiskCounters? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0, written: UInt64 = 0, found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            read &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            found = true
        }
        return found ? RawDiskCounters(readSectors: read / 512, writeSectors: written / 512) : nil
    }

    /// Claude Code keeps its data in `~/.claude`, or in the folder `CLAUDE_CONFIG_DIR` names. An app started
    /// from the Dock does not see that variable, so ClearView also looks at `~/.claude.<name>` folders, the
    /// usual way to keep a second profile. Folders only, never links; `~/.claude` comes first.
    static func claudeConfigDirs(home: String) -> [String] {
        let fm = FileManager.default
        let others = ((try? fm.contentsOfDirectory(atPath: home)) ?? [])
            .filter { $0.hasPrefix(".claude.") }
            .map { "\(home)/\($0)" }
            .filter { path in
                guard let attrs = try? fm.attributesOfItem(atPath: path) else { return false }
                return attrs[.type] as? FileAttributeType == .typeDirectory
            }
            .sorted()
        return ["\(home)/.claude"] + others
    }

    private static func readLocalMCPServers(homeOverride: URL?, ports: [DevPortItem], allowed: () -> Bool) -> [MCPServerItem] {
        let fm = FileManager.default
        let home = (homeOverride ?? fm.homeDirectoryForCurrentUser).path
        let claudeProfiles = claudeConfigDirs(home: home).dropFirst().flatMap {
            [("Claude Code", "\($0)/.claude.json"), ("Claude Code", "\($0)/settings.json")]
        }
        let configs: [(String, String)] = [
            ("Antigravity", "\(home)/.gemini/config/mcp_config.json"),
            ("Claude Code", "\(home)/.claude.json"),
            ("Claude Code", "\(home)/.claude/settings.json"),
        ] + claudeProfiles + [
            ("Cursor", "\(home)/.cursor/mcp.json"),
            ("Pi", "\(home)/.pi/agent/mcp.json")
        ]
        var rawLines: [String] = []
        for (source, path) in configs {
            guard allowed() else { return [] }
            guard fm.isReadableFile(atPath: path) else { continue }
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                rawLines.append("MCPFILE:\(source)")
                rawLines.append(text.replacingOccurrences(of: "\n", with: " "))
                rawLines.append("--MCPFILE_END--")
            }
        }
        guard !rawLines.isEmpty, allowed() else { return [] }
        return EcosystemTelemetry.parseMCPs(rawLines, ports: ports, agentRawLines: [])
    }
}

/// Output shared between the reader thread and the caller that may stop waiting for it.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    var count: Int { lock.withLock { bytes.count } }
    var data: Data { lock.withLock { bytes } }
    func append(_ chunk: Data) { lock.withLock { bytes.append(chunk) } }
}
