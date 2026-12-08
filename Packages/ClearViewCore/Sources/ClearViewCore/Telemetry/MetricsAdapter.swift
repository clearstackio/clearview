import Foundation

public enum RemoteOS: String, Codable, Sendable, Equatable {
    case linux
    case macOS
    case windows
    case unknown
}

/// Pluggable OS-specific zero-sudo SSH metrics adapter.
/// Every adapter produces the exact same `HostSnapshot` so all UI surfaces stay OS-agnostic.
public protocol MetricsAdapter: Sendable {
    var os: RemoteOS { get }
    func probeCommand(includeDockerStats: Bool, includeAgents: Bool, capabilities: HostCapabilities?) -> String
    func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        capabilities: HostCapabilities?,
        collectedAt: Date
    ) throws -> HostSnapshot
}

public extension MetricsAdapter {
    func probeCommand(includeDockerStats: Bool) -> String {
        probeCommand(includeDockerStats: includeDockerStats, includeAgents: false, capabilities: nil)
    }

    func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        collectedAt: Date = Date()
    ) throws -> HostSnapshot {
        try parse(
            rawOutput: rawOutput,
            host: host,
            latencyMs: latencyMs,
            previous: previous,
            capabilities: nil,
            collectedAt: collectedAt
        )
    }
}

public enum MetricsAdapterRegistry {
    /// Lightweight one-shot OS detection command (~5ms, zero sudo).
    public static let detectCommand = "uname -s 2>/dev/null || echo WINDOWS"

    public static func parseOS(_ raw: String) -> RemoteOS {
        let token = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .first(where: { !$0.isEmpty }) ?? ""

        if token.contains("linux") { return .linux }
        if token.contains("darwin") { return .macOS }
        if token.contains("windows") || token.contains("mingw") || token.contains("cygwin") || token.contains("msys") {
            return .windows
        }
        return .linux // POSIX default fallback
    }

    public static func adapter(for os: RemoteOS) -> any MetricsAdapter {
        switch os {
        case .macOS:
            return MacOSMetricsAdapter()
        case .windows:
            return WindowsMetricsAdapter()
        case .linux, .unknown:
            return LinuxMetricsAdapter()
        }
    }
}

// MARK: - Linux Adapter

public struct LinuxMetricsAdapter: MetricsAdapter {
    public let os: RemoteOS = .linux
    public init() {}

    public func probeCommand(includeDockerStats: Bool, includeAgents: Bool, capabilities: HostCapabilities? = nil) -> String {
        TelemetryCommand.probe(includeDockerStats: includeDockerStats, includeAgents: includeAgents, capabilities: capabilities)
    }

    public func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        capabilities: HostCapabilities? = nil,
        collectedAt: Date = Date()
    ) throws -> HostSnapshot {
        try TelemetryParser.parse(
            rawOutput: rawOutput,
            host: host,
            latencyMs: latencyMs,
            previous: previous,
            capabilities: capabilities,
            collectedAt: collectedAt
        )
    }
}

// MARK: - Windows Adapter (OpenSSH for Windows / PowerShell)

public struct WindowsMetricsAdapter: MetricsAdapter {
    public let os: RemoteOS = .windows
    public init() {}

    public func probeCommand(includeDockerStats: Bool, includeAgents: Bool, capabilities: HostCapabilities? = nil) -> String {
        """
        powershell -NoProfile -Command "Write-Output '@@BEGIN'; Write-Output ('H:' + $env:COMPUTERNAME); $os=Get-CimInstance Win32_OperatingSystem; Write-Output ('OS:' + $os.Caption); Write-Output ('R:' + $os.Version); Write-Output ('UP:' + [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds); Write-Output ('MEM:' + ($os.TotalVisibleMemorySize*1024) + ' ' + ($os.FreePhysicalMemory*1024)); $cpu=(Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average; Write-Output ('CPU:' + $cpu); Write-Output '@@END'"
        """
    }

    public func parse(
        rawOutput: String,
        host: HostConfig,
        latencyMs: Int?,
        previous: HostSnapshot?,
        capabilities: HostCapabilities? = nil,
        collectedAt: Date = Date()
    ) throws -> HostSnapshot {
        let lines = try TelemetryParser.framedBody(rawOutput)
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        var hostname: String?
        var osName: String?
        var release: String?
        var uptime: TimeInterval?
        var memTotal: UInt64?
        var memFree: UInt64?
        var cpuPct: Double?

        for line in lines {
            if line.hasPrefix("H:") { hostname = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("OS:") { osName = String(line.dropFirst(3)).nilIfEmpty }
            else if line.hasPrefix("R:") { release = String(line.dropFirst(2)).nilIfEmpty }
            else if line.hasPrefix("UP:") { uptime = TelemetryParser.finite(line.dropFirst(3)) }
            else if line.hasPrefix("CPU:") { cpuPct = TelemetryParser.finite(line.dropFirst(4)) }
            else if line.hasPrefix("MEM:") {
                let parts = line.dropFirst(4).split(whereSeparator: \.isWhitespace)
                if parts.count >= 2 {
                    memTotal = UInt64(parts[0])
                    memFree = UInt64(parts[1])
                }
            }
        }

        let memUsed: UInt64? = {
            guard let t = memTotal, let f = memFree, t >= f else { return nil }
            return t - f
        }()

        let status = TelemetryParser.classifyStatus(
            thresholds: host.thresholds,
            cpuPercent: cpuPct,
            cpuCores: nil,
            load1m: nil,
            memTotal: memTotal,
            memUsed: memUsed,
            mounts: [],
            systemd: .unavailable,
            docker: .notInstalled
        )

        return HostSnapshot(
            hostID: host.id,
            collectedAt: collectedAt,
            status: status,
            latencyMs: latencyMs,
            errorMessage: nil,
            hostname: hostname,
            osPrettyName: osName ?? "Windows",
            kernelRelease: release,
            architecture: nil,
            uptimeSeconds: uptime,
            cpuCores: nil,
            load1m: nil,
            load5m: nil,
            load15m: nil,
            cpuUsagePercent: cpuPct,
            ioWaitPercent: nil,
            cpuTemperatureC: nil,
            rawCPUTicks: nil,
            memTotalBytes: memTotal,
            memAvailableBytes: memFree,
            memUsedBytes: memUsed,
            swapTotalBytes: nil,
            swapUsedBytes: nil,
            mounts: [],
            diskReadBytesPerSec: nil,
            diskWriteBytesPerSec: nil,
            rawDiskCounters: nil,
            netRxBytesPerSec: nil,
            netTxBytesPerSec: nil,
            rawNetCounters: nil,
            systemd: .unavailable,
            docker: .notInstalled,
            topProcesses: [],
            rawTextSummary: "host: \(host.displayName) (\(osName ?? "Windows"))"
        )
    }
}
