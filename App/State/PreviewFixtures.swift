#if DEBUG
import ClearViewCore
import Foundation

@MainActor
enum PreviewFixtures {
    static let gitHost = HostConfig(
        id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
        displayName: "web-01",
        group: "Production",
        hostname: "web-01.example.net",
        port: 22,
        username: "ops",
        signIn: .sshKeyFile(path: "~/.ssh/id_ed25519"),
        collectAgents: true
    )

    static let booksHost = HostConfig(
        id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
        displayName: "db-01",
        group: "Production",
        hostname: "db-01.example.net",
        port: 22,
        username: "ops",
        signIn: .sshKeyFile(path: "~/.ssh/id_ed25519"),
        collectAgents: true
    )

    static let edgeHost = HostConfig(
        id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
        displayName: "edge-us",
        group: "Edge & Lab",
        hostname: "edge-us.example.net",
        port: 22,
        username: "ubuntu",
        signIn: .clearViewKey
    )

    static let piHost = HostConfig(
        id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
        displayName: "lab-pi",
        group: "Edge & Lab",
        hostname: "192.0.2.42",
        port: 22,
        username: "pi",
        signIn: .clearViewKey
    )

    static func makeStore(selectGroup: String? = nil) -> HostMonitorStore {
        let store = HostMonitorStore(startPolling: false)
        store.hosts = [gitHost, booksHost, edgeHost, piHost]
        store.lastPollDate = Date().addingTimeInterval(-4)

        let now = Date()
        store.snapshots[gitHost.id] = HostSnapshot(
            hostID: gitHost.id,
            collectedAt: now,
            status: .online,
            latencyMs: 11,
            errorMessage: nil,
            hostname: "web-01",
            osPrettyName: "Ubuntu 24.04",
            kernelRelease: "6.8.0-49-generic",
            architecture: "x86_64",
            uptimeSeconds: 42 * 86400 + 11 * 3600,
            cpuCores: 4,
            load1m: 0.42,
            load5m: 0.38,
            load15m: 0.31,
            cpuUsagePercent: 18.4,
            ioWaitPercent: 1.2,
            cpuTemperatureC: 48.0,
            rawCPUTicks: nil,
            memTotalBytes: 8 * 1_073_741_824,
            memAvailableBytes: UInt64(3.4 * 1_073_741_824),
            memUsedBytes: UInt64(4.6 * 1_073_741_824),
            swapTotalBytes: 2 * 1_073_741_824,
            swapUsedBytes: UInt64(0.1 * 1_073_741_824),
            mounts: [
                DiskMount(filesystem: "/dev/sda1", mountPoint: "/", totalBytes: 100 * 1_073_741_824, usedBytes: UInt64(41.2 * 1_073_741_824), availableBytes: UInt64(58.8 * 1_073_741_824)),
                DiskMount(filesystem: "/dev/sdb1", mountPoint: "/var/opt/gitlab", totalBytes: 200 * 1_073_741_824, usedBytes: UInt64(68.4 * 1_073_741_824), availableBytes: UInt64(131.6 * 1_073_741_824)),
                DiskMount(filesystem: "/dev/sda15", mountPoint: "/boot", totalBytes: 1_073_741_824, usedBytes: 214_748_364, availableBytes: 858_993_459)
            ],
            diskReadBytesPerSec: 12.4 * 1_048_576,
            diskWriteBytesPerSec: 4.1 * 1_048_576,
            rawDiskCounters: nil,
            netRxBytesPerSec: 1.4 * 1_048_576,
            netTxBytesPerSec: 620 * 1024,
            rawNetCounters: nil,
            systemd: .available(failedUnits: []),
            docker: .available(version: "27.3", containers: [
                DockerContainer(name: "backup-sync", state: "restarting", status: "Restarting (1) 12s", image: "restic/restic:0.17", cpuPercent: nil, memUsageBytes: 0, memLimitBytes: 1_073_741_824, memPercent: 0, netIO: nil, pids: 0),
                DockerContainer(name: "gitlab-ce", state: "running", status: "Up 42d (healthy)", image: "gitlab/gitlab-ce:17.6", cpuPercent: 11.4, memUsageBytes: UInt64(2.4 * 1_073_741_824), memLimitBytes: 4 * 1_073_741_824, memPercent: 60, netIO: "1.2G / 840M", pids: 148),
                DockerContainer(name: "postgres-16", state: "running", status: "Up 42d (healthy)", image: "postgres:16-alpine", cpuPercent: 2.1, memUsageBytes: UInt64(1.1 * 1_073_741_824), memLimitBytes: 2 * 1_073_741_824, memPercent: 55, netIO: "420M / 310M", pids: 24),
                DockerContainer(name: "caddy-proxy", state: "running", status: "Up 18d", image: "caddy:2.8-alpine", cpuPercent: 0.4, memUsageBytes: 148 * 1_048_576, memLimitBytes: 512 * 1_048_576, memPercent: 29, netIO: "9.4G / 8.1G", pids: 11)
            ]),
            vmEngines: [
                VMEngineStatus(name: "Incus", state: "active", isRunning: true),
                VMEngineStatus(name: "Colima", state: "running", isRunning: true)
            ],
            virtualMachines: [
                VirtualMachine(name: "ubuntu-dev", engine: "Incus", state: "Running", vcpus: 4, memSummary: "3.2 / 8G", ipAddress: "192.0.2.18", osLabel: "Ubuntu 24.04"),
                VirtualMachine(name: "colima-default", engine: "Colima", state: "Running", vcpus: 6, memSummary: "6.4 / 12G", ipAddress: "192.0.2.2", osLabel: "vz · aarch64"),
                VirtualMachine(name: "macos-ci-15", engine: "Tart", state: "Stopped", vcpus: 4, memSummary: "0 / 8G", ipAddress: nil, osLabel: "macOS 15.3")
            ],
            devPorts: [
                DevPortItem(port: 3000, process: "rails", isMCP: false),
                DevPortItem(port: 5173, process: "vite", isMCP: false),
                DevPortItem(port: 29979, process: "paper-mcp", isMCP: true)
            ],
            localLLMs: [
                LocalLLMModel(runtime: "Ollama", modelName: "qwen2.5-coder:32b", sizeText: "18.4 GB")
            ],
            agentSessions: [
                AgentSession(id: "cc-1", harness: .claudeCode, project: "acme-api", sessionLabel: "sess 8f2a", state: .working, pid: 4821, cpuPercent: 3.9, memBytes: 340 * 1_048_576, turns: 18, detail: "18 turns · JSONL live tail", lastActiveAt: now.addingTimeInterval(-2)),
                AgentSession(id: "cc-2", harness: .claudeCode, project: "acme-web", sessionLabel: "sess 3c19", state: .waiting, pid: 5109, cpuPercent: 0.7, memBytes: 140 * 1_048_576, turns: 7, detail: "7 turns · awaiting input", lastActiveAt: now.addingTimeInterval(-60)),
                AgentSession(id: "pi-1", harness: .pi, project: "demo/worker", sessionLabel: "tree branch", state: .working, pid: 6310, cpuPercent: 2.3, memBytes: 220 * 1_048_576, turns: 12, detail: "12 turns · append-only JSONL", lastActiveAt: now.addingTimeInterval(-4)),
                AgentSession(id: "pi-2", harness: .pi, project: "demo/infra", sessionLabel: "sess 9b4d", state: .recent, pid: nil, cpuPercent: nil, memBytes: nil, turns: 9, detail: "9 turns · session ended", lastActiveAt: now.addingTimeInterval(-1080)),
                AgentSession(id: "agy-1", harness: .antigravity, project: "workspace", sessionLabel: "57f40f9b", state: .working, pid: 6190, cpuPercent: 2.1, memBytes: 290 * 1_048_576, turns: 24, detail: "24 turns · transcript.jsonl", lastActiveAt: now.addingTimeInterval(-1)),
                AgentSession(id: "cdx-1", harness: .codex, project: "clearview", sessionLabel: "rollout-2026", state: .waiting, pid: 5102, cpuPercent: 0.4, memBytes: 110 * 1_048_576, turns: 4, detail: "4 turns · awaiting input", lastActiveAt: now.addingTimeInterval(-120))
            ],
            mcpServers: [
                MCPServerItem(name: "paper", transport: "http", source: "Antigravity", isRunning: true),
                MCPServerItem(name: "chrome-devtools", transport: "stdio", source: "Claude Code", isRunning: true),
                MCPServerItem(name: "postgres-ro", transport: "stdio", source: "Codex CLI", isRunning: false)
            ],
            topProcesses: [
                ProcessItem(pid: 1428, user: "git", cpuPercent: 8.4, memPercent: 19.2, command: "puma 6.4 (gitlab)"),
                ProcessItem(pid: 1504, user: "git", cpuPercent: 3.8, memPercent: 14.6, command: "sidekiq 7.2"),
                ProcessItem(pid: 912, user: "postgres", cpuPercent: 2.1, memPercent: 11.4, command: "postgres: writer"),
                ProcessItem(pid: 1180, user: "git", cpuPercent: 1.6, memPercent: 4.8, command: "gitaly")
            ],
            rawTextSummary: "host: web-01 (ops@web-01.example.net:22)\nos: Ubuntu 24.04 (6.8.0)\ncpu: 18.4% iowait=1.2%\nload: 0.42 0.38 0.31\ndocker: 27.3 (3/4 running)"
        )

        store.snapshots[booksHost.id] = HostSnapshot(
            hostID: booksHost.id,
            collectedAt: now,
            status: .online,
            latencyMs: 14,
            errorMessage: nil,
            hostname: "db-01",
            osPrettyName: "Ubuntu 24.04",
            kernelRelease: "6.8.0-49-generic",
            architecture: "x86_64",
            uptimeSeconds: 19 * 86400 + 6 * 3600,
            cpuCores: 4,
            load1m: 0.19,
            load5m: 0.21,
            load15m: 0.18,
            cpuUsagePercent: 9.0,
            ioWaitPercent: 0.4,
            cpuTemperatureC: nil,
            rawCPUTicks: nil,
            memTotalBytes: 8 * 1_073_741_824,
            memAvailableBytes: UInt64(5.9 * 1_073_741_824),
            memUsedBytes: UInt64(2.1 * 1_073_741_824),
            swapTotalBytes: 2 * 1_073_741_824,
            swapUsedBytes: 0,
            mounts: [
                DiskMount(filesystem: "/dev/sda1", mountPoint: "/", totalBytes: 100 * 1_073_741_824, usedBytes: 29 * 1_073_741_824, availableBytes: 71 * 1_073_741_824)
            ],
            diskReadBytesPerSec: 1.2 * 1_048_576,
            diskWriteBytesPerSec: 0.6 * 1_048_576,
            rawDiskCounters: nil,
            netRxBytesPerSec: 310 * 1024,
            netTxBytesPerSec: 180 * 1024,
            rawNetCounters: nil,
            systemd: .available(failedUnits: []),
            docker: .available(version: "27.3", containers: [
                DockerContainer(name: "demo-web", state: "running", status: "Up 19d", image: "nginx:1.27-alpine", cpuPercent: 4.2, memUsageBytes: 820 * 1_048_576, memLimitBytes: 2 * 1_073_741_824, memPercent: 41, netIO: "210M / 190M", pids: 16),
                DockerContainer(name: "postgres-16", state: "running", status: "Up 19d", image: "postgres:16-alpine", cpuPercent: 1.8, memUsageBytes: 640 * 1_048_576, memLimitBytes: 2 * 1_073_741_824, memPercent: 32, netIO: "90M / 75M", pids: 18)
            ]),
            topProcesses: [
                ProcessItem(pid: 812, user: "app", cpuPercent: 4.2, memPercent: 10.1, command: "puma (demo)")
            ],
            rawTextSummary: "host: db-01 (ops@db-01.example.net:22)\ncpu: 9.0%\nmem: 2.1 / 8.0 GB"
        )

        store.snapshots[edgeHost.id] = HostSnapshot(
            hostID: edgeHost.id,
            collectedAt: now,
            status: .degraded,
            latencyMs: 28,
            errorMessage: nil,
            hostname: "edge-us",
            osPrettyName: "Debian 12",
            kernelRelease: "6.1.0-26-amd64",
            architecture: "x86_64",
            uptimeSeconds: 7 * 86400,
            cpuCores: 2,
            load1m: 1.42,
            load5m: 1.18,
            load15m: 0.95,
            cpuUsagePercent: 64.0,
            ioWaitPercent: 3.1,
            cpuTemperatureC: nil,
            rawCPUTicks: nil,
            memTotalBytes: 4 * 1_073_741_824,
            memAvailableBytes: UInt64(1.1 * 1_073_741_824),
            memUsedBytes: UInt64(2.9 * 1_073_741_824),
            swapTotalBytes: 1_073_741_824,
            swapUsedBytes: 200 * 1_048_576,
            mounts: [
                DiskMount(filesystem: "/dev/vda1", mountPoint: "/", totalBytes: 50 * 1_073_741_824, usedBytes: 27 * 1_073_741_824, availableBytes: 23 * 1_073_741_824)
            ],
            diskReadBytesPerSec: nil,
            diskWriteBytesPerSec: nil,
            rawDiskCounters: nil,
            netRxBytesPerSec: 840 * 1024,
            netTxBytesPerSec: 710 * 1024,
            rawNetCounters: nil,
            systemd: .available(failedUnits: ["certbot-renew.service"]),
            docker: .permissionDenied,
            topProcesses: [],
            rawTextSummary: "host: edge-us\nsystemd_failed: certbot-renew.service"
        )

        store.snapshots[piHost.id] = .errorSnapshot(
            hostID: piHost.id,
            status: .overlayUnreachable,
            message: "Overlay route unavailable — check Tailscale / Defined VPN",
            collectedAt: now
        )

        // Generate 30 realistic history samples for sparklines & History tab
        let cpuSeries: [Double] = [14, 16, 15, 22, 19, 28, 34, 48, 64, 52, 38, 24, 21, 18, 17, 23, 29, 20, 16, 19, 22, 18, 17, 18.4]
        var gitSamples: [HistorySample] = []
        for (idx, cpu) in cpuSeries.enumerated() {
            gitSamples.append(HistorySample(
                timestamp: now.addingTimeInterval(Double(idx - cpuSeries.count) * 60.0),
                status: idx == cpuSeries.count - 3 ? .degraded : .online,
                cpuPercent: cpu,
                ioWaitPercent: cpu * 0.12,
                memPercent: 54.0 + Double(idx % 6),
                netBytesPerSec: (800 + Double(idx * 45)) * 1024,
                diskBytesPerSec: (400 + Double((idx % 5) * 200)) * 1024
            ))
        }
        store.histories[gitHost.id] = NodeHistory(
            samples: gitSamples,
            events: [
                HistoryEvent(timestamp: now.addingTimeInterval(-720), severity: "warning", message: "Docker container backup-sync entered restarting (Exit 1)")
            ]
        )

        let booksSamples = cpuSeries.enumerated().map { idx, cpu in
            HistorySample(
                timestamp: now.addingTimeInterval(Double(idx - cpuSeries.count) * 60.0),
                status: .online,
                cpuPercent: max(4, cpu * 0.4),
                ioWaitPercent: 0.4,
                memPercent: 26.0,
                netBytesPerSec: 320 * 1024,
                diskBytesPerSec: 180 * 1024
            )
        }
        store.histories[booksHost.id] = NodeHistory(samples: booksSamples, events: [])

        if let group = selectGroup {
            store.selectGroup(group)
        } else {
            store.selectNodes([gitHost.id])
        }
        return store
    }
}
#endif
