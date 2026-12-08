import ClearViewCore
import SwiftUI

enum OverviewTopTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case containers = "Containers"
    case agents = "Agents"
    var id: String { rawValue }
}

struct GroupOverviewView: View {
    @Bindable var store: HostMonitorStore
    let title: String
    let hosts: [HostConfig]

    @State private var topTab: OverviewTopTab = .overview
    @State private var diagramMode: DiagramMode = .charts

    private var snapshots: [HostSnapshot] {
        hosts.compactMap { store.snapshots[$0.id] }
    }

    private var onlineCount: Int {
        snapshots.filter { $0.status.isReachable }.count
    }

    /// Problems & hottest nodes pinned first (first-principles operational ordering).
    private var sortedHosts: [HostConfig] {
        hosts.sorted { a, b in
            let sa = store.snapshots[a.id]
            let sb = store.snapshots[b.id]
            let aScore = heatScore(sa)
            let bScore = heatScore(sb)
            if aScore != bScore { return aScore > bScore }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    private func heatScore(_ snap: HostSnapshot?) -> Double {
        guard let snap else { return -1 }
        var score = max(snap.cpuUsagePercent ?? 0, snap.memUsedPercent ?? 0)
        if !snap.status.isReachable { score += 500 }
        else if snap.status == .degraded { score += 200 }
        return score
    }

    private var allContainers: [(host: HostConfig, container: DockerContainer)] {
        hosts.flatMap { host in
            (store.snapshots[host.id]?.docker.containers ?? []).map { (host, $0) }
        }
        .sorted { a, b in
            if a.container.isUnhealthy != b.container.isUnhealthy { return a.container.isUnhealthy }
            if a.container.isRunning != b.container.isRunning { return a.container.isRunning }
            return (a.container.cpuPercent ?? -1) > (b.container.cpuPercent ?? -1)
        }
    }

    private var allAgentSessions: [(host: HostConfig, session: AgentSession)] {
        hosts.flatMap { host in
            (store.snapshots[host.id]?.agentSessions ?? []).map { (host, $0) }
        }
        .sorted { a, b in
            if a.session.state.sortRank != b.session.state.sortRank {
                return a.session.state.sortRank < b.session.state.sortRank
            }
            return (a.session.lastActiveAt ?? .distantPast) > (b.session.lastActiveAt ?? .distantPast)
        }
    }

    private var allMCPServers: [(host: HostConfig, server: MCPServerItem)] {
        hosts.flatMap { host in
            (store.snapshots[host.id]?.mcpServers ?? []).map { (host, $0) }
        }
        .sorted { a, b in
            if a.server.isRunning != b.server.isRunning { return a.server.isRunning }
            return a.server.name < b.server.name
        }
    }

    private var attentionItems: [String] {
        var items: [String] = []
        for host in hosts {
            guard let snap = store.snapshots[host.id] else { continue }
            if !snap.status.isReachable {
                items.append("\(host.displayName): \(snap.status.label)")
            }
            for unit in snap.systemd.failedUnits {
                items.append("\(host.displayName): failed unit \(unit)")
            }
            for c in snap.docker.containers where c.isUnhealthy {
                items.append("\(host.displayName) / \(c.name) \(c.state)")
            }
        }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            identityBar
                #if DEBUG
                .onAppear { if let tab = store.demoOverviewTab { topTab = tab } }
                #endif
            Divider()

            if hosts.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    if topTab == .overview {
                        VerticalDiagramRail(mode: $diagramMode)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if !attentionItems.isEmpty {
                                attentionStrip
                            }

                            switch topTab {
                            case .overview:
                                peakRollupStrip
                                if diagramMode == .charts {
                                    sharedScaleCompareList
                                } else {
                                    multiNodeMetersGrid
                                }
                            case .containers:
                                unifiedContainersTable
                            case .agents:
                                unifiedAgentsTable
                            }
                        }
                        .padding(24)
                    }
                    .background(ClearViewTheme.canvasBackground)
                }
            }
        }
        .navigationTitle("")
        .toolbar { overviewToolbar }
    }

    /// Same as the node detail: the controls draw their own surfaces, so no macOS 26 glass capsule around them.
    @ToolbarContentBuilder
    private var overviewToolbar: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) { overviewTabControl.fixedSize() }
                .sharedBackgroundVisibility(.hidden)
            // macOS 26 lays toolbar items out in a row; the spacer pushes the controls to the trailing edge.
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) { PollingControlsBar(store: store) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { overviewTabControl.fixedSize() }
            ToolbarItem(placement: .primaryAction) { PollingControlsBar(store: store) }
        }
    }

    // MARK: - Native Toolbar Tabs

    private var overviewTabControl: some View {
        HStack(spacing: 2) {
            ForEach(OverviewTopTab.allCases) { item in
                Button {
                    topTab = item
                } label: {
                    HStack(spacing: 5) {
                        Text(item.rawValue)
                        if item == .agents && !allAgentSessions.isEmpty {
                            Text("\(allAgentSessions.count)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.navyAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(ClearViewTheme.navySoft)
                                .clipShape(Capsule())
                        }
                    }
                    .font(.system(size: 11, weight: topTab == item ? .semibold : .medium))
                    .foregroundStyle(topTab == item ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(topTab == item ? ClearViewTheme.controlSurface : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(2)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var identityBar: some View {
        let runningCtrs = allContainers.filter(\.container.isRunning).count
        let failedUnits = snapshots.reduce(0) { $0 + $1.systemd.failedUnits.count }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.primaryInk)
                Text("\(hosts.count) \(hosts.count == 1 ? "NODE" : "NODES")")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.navyAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(ClearViewTheme.navySoft)
                    .clipShape(Capsule())
            }
            HStack(spacing: 10) {
                Text("\(onlineCount)/\(hosts.count) online")
                    .foregroundStyle(onlineCount == hosts.count ? ClearViewTheme.statusGreen : ClearViewTheme.statusAmber)
                    .fontWeight(.medium)
                if !allContainers.isEmpty {
                    Text("·")
                    Text("\(runningCtrs)/\(allContainers.count) containers up")
                }
                Text("·")
                Text("\(failedUnits) failed units")
            }
            .font(.system(size: 12, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(ClearViewTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(ClearViewTheme.canvasBackground)
    }

    // MARK: - Attention & Peak-First Rollup Strip

    private var attentionStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(ClearViewTheme.statusAmber)
            Text("\(attentionItems.count) \(attentionItems.count == 1 ? "item needs" : "items need") attention")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ClearViewTheme.statusAmber)
            Text(attentionItems.prefix(2).joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ClearViewTheme.statusAmber)
                .lineLimit(1)
            Spacer()
            if !allContainers.isEmpty && topTab != .containers {
                Button("Containers →") { topTab = .containers }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.statusAmber)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(ClearViewTheme.statusAmberSoft)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(ClearViewTheme.statusAmber.opacity(0.3), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var peakRollupStrip: some View {
        let cpuPairs = hosts.compactMap { h in store.snapshots[h.id]?.cpuUsagePercent.map { (h.displayName, $0) } }
        let peakCPU = cpuPairs.max(by: { $0.1 < $1.1 })
        let avgCPU = cpuPairs.isEmpty ? nil : cpuPairs.map(\.1).reduce(0, +) / Double(cpuPairs.count)

        let ramPairs = hosts.compactMap { h in store.snapshots[h.id]?.memUsedPercent.map { (h.displayName, $0) } }
        let peakRAM = ramPairs.max(by: { $0.1 < $1.1 })
        let totalMemUsed = SafeNumbers.sum(snapshots.compactMap(\.memUsedBytes))
        let totalMemAll = SafeNumbers.sum(snapshots.compactMap(\.memTotalBytes))

        let runningCtrs = allContainers.filter(\.container.isRunning).count
        let unhealthyCtrs = allContainers.filter(\.container.isUnhealthy).count

        return HStack(spacing: 12) {
            rollupCard(
                label: peakCPU.map { "PEAK CPU · \($0.0.uppercased())" } ?? "PEAK CPU",
                primary: ClearViewFormat.percent(peakCPU?.1),
                secondary: avgCPU.map { String(format: "avg %.1f%%", $0) },
                accent: peakCPU.map { ClearViewTheme.usageColor(percent: $0.1, elevatedThreshold: 70, criticalThreshold: 90) } ?? ClearViewTheme.primaryInk
            )
            rollupCard(
                label: peakRAM.map { "PEAK RAM · \($0.0.uppercased())" } ?? "PEAK RAM",
                primary: peakRAM.map { String(format: "%.0f%%", $0.1) } ?? "—",
                secondary: totalMemAll > 0 ? "\(ClearViewFormat.bytes(totalMemUsed)) / \(ClearViewFormat.bytes(totalMemAll))" : nil,
                accent: peakRAM.map { ClearViewTheme.usageColor(percent: $0.1, elevatedThreshold: 70, criticalThreshold: 90) } ?? ClearViewTheme.primaryInk
            )
            rollupCard(
                label: "FLEET & DOCKER",
                primary: allContainers.isEmpty ? "\(onlineCount)/\(hosts.count) online" : "\(runningCtrs)/\(allContainers.count)",
                secondary: allContainers.isEmpty ? "No Docker" : (unhealthyCtrs > 0 ? "\(unhealthyCtrs) issue" : "all healthy"),
                accent: unhealthyCtrs > 0 ? ClearViewTheme.statusAmber : ClearViewTheme.primaryInk
            )
        }
    }

    private func rollupCard(label: String, primary: String, secondary: String?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(primary)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                if let secondary {
                    Text(secondary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Shared-Scale Compare Mode (Zero Duplication, Scales 2..20 Nodes)

    private var sharedScaleCompareList: some View {
        VStack(spacing: 6) {
            HStack {
                Text("NODE (HOTTEST FIRST)").frame(width: 145, alignment: .leading)
                Text("CPU (0–100%)").frame(width: 165, alignment: .leading)
                Text("RAM (0–100%)").frame(width: 125, alignment: .leading)
                Text("DISK /").frame(width: 100, alignment: .leading)
                Spacer()
                Text("DOCKER").frame(width: 85, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(ClearViewTheme.secondaryInk)
            .padding(.horizontal, 10)
            .padding(.bottom, 2)

            ForEach(sortedHosts) { host in
                compareRow(host)
            }
        }
    }

    private func compareRow(_ host: HostConfig) -> some View {
        let snap = store.snapshots[host.id]
        let status = snap?.status ?? .connecting
        let cpuHistory = (store.histories[host.id]?.samples ?? []).suffix(16).compactMap(\.cpuPercent)
        let cpuPct = snap?.cpuUsagePercent ?? 0
        let memPct = snap?.memUsedPercent ?? 0
        let diskPct = snap?.rootMount?.usedPercent ?? 0

        return Button {
            store.selectNodes([host.id])
        } label: {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        StatusIconView(status: status, size: 11)
                        Text(host.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ClearViewTheme.primaryInk)
                            .lineLimit(1)
                    }
                    let prefix = host.overlayKind.shortBadge.map { "\($0) · " } ?? ""
                    let rtt = snap?.latencyMs.map { "\($0) ms" } ?? status.label
                    Text("\(prefix)\(rtt)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .frame(width: 145, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(ClearViewFormat.percent(snap?.cpuUsagePercent))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.usageColor(percent: cpuPct, elevatedThreshold: 70, criticalThreshold: host.thresholds.cpuWarnPercent))
                        Spacer()
                        MiniSparklineView(
                            values: cpuHistory,
                            tint: ClearViewTheme.usageColor(percent: cpuPct, elevatedThreshold: 70, criticalThreshold: host.thresholds.cpuWarnPercent)
                        )
                        .frame(width: 60, height: 14)
                    }
                    CapacityBarView(percent: cpuPct, height: 5, elevatedThreshold: 70, criticalThreshold: host.thresholds.cpuWarnPercent)
                }
                .padding(.trailing, 14)
                .frame(width: 165, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(snap?.memUsedPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                            .fontWeight(.semibold)
                            .foregroundStyle(ClearViewTheme.usageColor(percent: memPct, elevatedThreshold: 70, criticalThreshold: host.thresholds.memWarnPercent))
                        Text(ClearViewFormat.bytes(snap?.memUsedBytes))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    CapacityBarView(percent: memPct, height: 5, elevatedThreshold: 70, criticalThreshold: host.thresholds.memWarnPercent)
                }
                .padding(.trailing, 14)
                .frame(width: 125, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text(snap?.rootMount.map { String(format: "%.0f%%", $0.usedPercent) } ?? "—")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.usageColor(percent: diskPct, elevatedThreshold: 75, criticalThreshold: host.thresholds.diskWarnPercent))
                    CapacityBarView(percent: diskPct, height: 5, elevatedThreshold: 75, criticalThreshold: host.thresholds.diskWarnPercent)
                }
                .padding(.trailing, 12)
                .frame(width: 100, alignment: .leading)

                Spacer()

                dockerSummaryCell(snap?.docker)
                    .frame(width: 85, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(status == .degraded ? ClearViewTheme.statusAmberSoft.opacity(0.6) : ClearViewTheme.sidebarBackground)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Multi-Node Meters Grid (3 Mini Radial Arc Gauges per Node)

    private var multiNodeMetersGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
            ForEach(sortedHosts) { host in
                nodeMeterCard(host)
            }
        }
    }

    private func nodeMeterCard(_ host: HostConfig) -> some View {
        let snap = store.snapshots[host.id]
        let status = snap?.status ?? .connecting

        return Button {
            store.selectNodes([host.id])
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    StatusIconView(status: status, size: 12)
                    Text(host.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    OverlayBadgeView(kind: host.overlayKind, compact: true)
                    Spacer()
                    Text(snap?.latencyMs.map { "\($0) ms" } ?? status.label)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.statusColor(status))
                }

                HStack(spacing: 8) {
                    miniGaugeColumn(
                        label: "CPU",
                        percent: snap?.cpuUsagePercent,
                        elevated: 70,
                        critical: host.thresholds.cpuWarnPercent
                    )
                    miniGaugeColumn(
                        label: "RAM",
                        percent: snap?.memUsedPercent,
                        elevated: 70,
                        critical: host.thresholds.memWarnPercent
                    )
                    miniGaugeColumn(
                        label: "DISK /",
                        percent: snap?.rootMount?.usedPercent,
                        elevated: 75,
                        critical: host.thresholds.diskWarnPercent
                    )
                }

                Divider()

                HStack {
                    let loadStr = snap?.load1m.map { String(format: "Load %.2f", $0) } ?? "Load —"
                    let tempStr = snap?.cpuTemperatureC.map { String(format: " · %.0f°C", $0) } ?? ""
                    Text("\(loadStr)\(tempStr)")
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Spacer()
                    dockerSummaryCell(snap?.docker)
                }
                .font(.system(size: 10, design: .monospaced))
            }
            .padding(14)
            .background(ClearViewTheme.sidebarBackground)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func miniGaugeColumn(label: String, percent: Double?, elevated: Double, critical: Double) -> some View {
        VStack(spacing: 3) {
            RadialArcMeterView(
                percent: percent,
                diameter: 76,
                lineWidth: 7,
                elevatedThreshold: elevated,
                criticalThreshold: critical
            )
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func dockerSummaryCell(_ docker: DockerAccessState?) -> some View {
        switch docker {
        case .available(_, let ctrs) where !ctrs.isEmpty:
            let run = ctrs.filter(\.isRunning).count
            let bad = ctrs.filter(\.isUnhealthy).count
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(run)/\(ctrs.count) up")
                    .fontWeight(.semibold)
                    .foregroundStyle(bad > 0 ? ClearViewTheme.statusAmber : ClearViewTheme.statusGreen)
                if bad > 0 {
                    Text("\(bad) issue")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.statusAmber)
                }
            }
            .font(.system(size: 11, design: .monospaced))
        case .permissionDenied:
            Text("denied")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
        default:
            Text("—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
        }
    }

    // MARK: - Unified Group Containers Table

    private var unifiedContainersTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            if allContainers.isEmpty {
                Text("No accessible Docker containers across the selected nodes.")
                    .font(.system(size: 12))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(24)
            } else {
                HStack {
                    Text("NODE").frame(width: 110, alignment: .leading)
                    Text("CONTAINER").frame(width: 170, alignment: .leading)
                    Text("STATE").frame(width: 100, alignment: .leading)
                    Text("CPU").frame(width: 64, alignment: .trailing)
                    Text("RAM / LIMIT").frame(width: 145, alignment: .trailing)
                    Spacer()
                    Text("NET I/O").frame(width: 100, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .padding(.horizontal, 8)
                Divider()

                ForEach(Array(allContainers.enumerated()), id: \.offset) { _, item in
                    let c = item.container
                    HStack {
                        Text(item.host.displayName).fontWeight(.semibold).frame(width: 110, alignment: .leading).lineLimit(1)
                        Text(c.name).fontWeight(.medium).frame(width: 170, alignment: .leading).lineLimit(1)
                        Text(c.state)
                            .foregroundStyle(c.isUnhealthy ? ClearViewTheme.statusAmber : (c.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk))
                            .frame(width: 100, alignment: .leading)
                        Text(c.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—").frame(width: 64, alignment: .trailing)
                        Text(c.memLimitBytes != nil ? "\(ClearViewFormat.bytes(c.memUsageBytes)) / \(ClearViewFormat.bytes(c.memLimitBytes))" : "—")
                            .frame(width: 145, alignment: .trailing)
                        Spacer()
                        Text(c.netIO ?? "—").foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 100, alignment: .trailing)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .padding(.vertical, 7)
                    .padding(.horizontal, 8)
                    .background(c.isUnhealthy ? ClearViewTheme.statusAmberSoft : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    // MARK: - Unified Group Agents & MCP Table

    private var unifiedAgentsTable: some View {
        VStack(alignment: .leading, spacing: 14) {
            if allAgentSessions.isEmpty {
                Text("No active or recent agent sessions detected across the selected nodes.")
                    .font(.system(size: 12))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(24)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("NODE").frame(width: 100, alignment: .leading)
                        Text("AGENT").frame(width: 110, alignment: .leading)
                        Text("PROJECT / SESSION").frame(width: 155, alignment: .leading)
                        Text("STATE").frame(width: 80, alignment: .leading)
                        Spacer()
                        Text("CPU / RAM").frame(width: 110, alignment: .trailing)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(.horizontal, 8)
                    Divider()

                    ForEach(Array(allAgentSessions.enumerated()), id: \.offset) { _, item in
                        let s = item.session
                        let stateColor: Color = s.state == .working ? ClearViewTheme.statusGreen : (s.state == .waiting ? ClearViewTheme.statusAmber : ClearViewTheme.secondaryInk)
                        HStack {
                            Text(item.host.displayName).fontWeight(.semibold).frame(width: 100, alignment: .leading).lineLimit(1)
                            Text(s.harness.displayName).fontWeight(.medium).frame(width: 110, alignment: .leading).lineLimit(1)
                            Text(s.project).frame(width: 155, alignment: .leading).lineLimit(1)
                            Text(s.state.label).fontWeight(.semibold).foregroundStyle(stateColor).frame(width: 80, alignment: .leading)
                            Spacer()
                            if let cpu = s.cpuPercent {
                                Text(String(format: "%.1f%% · %@", cpu, ClearViewFormat.bytes(s.memBytes)))
                                    .frame(width: 110, alignment: .trailing)
                            } else {
                                Text("—").foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 110, alignment: .trailing)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.vertical, 7)
                        .padding(.horizontal, 8)
                        .background(s.state == .working ? ClearViewTheme.statusGreenSoft.opacity(0.55) : (s.state == .waiting ? ClearViewTheme.statusAmberSoft.opacity(0.55) : Color.clear))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            if !allMCPServers.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "powerplug")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Text("MCP SERVERS (\(allMCPServers.count))")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    Divider()
                    ForEach(Array(allMCPServers.enumerated()), id: \.offset) { _, item in
                        let srv = item.server
                        HStack {
                            Text(item.host.displayName).fontWeight(.semibold).frame(width: 100, alignment: .leading).lineLimit(1)
                            Text(srv.name).fontWeight(.medium).frame(width: 130, alignment: .leading).lineLimit(1)
                            Text(srv.transport).foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 65, alignment: .leading)
                            Text(srv.transport).foregroundStyle(ClearViewTheme.secondaryInk).lineLimit(1)
                            Spacer()
                            Text(srv.isRunning ? "Live" : "Configured")
                                .fontWeight(.semibold)
                                .foregroundStyle(srv.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.system(size: 32))
                .foregroundStyle(ClearViewTheme.secondaryInk)
            Text("No hosts configured")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ClearViewTheme.primaryInk)
            Text("Add a Linux, macOS, or Windows host over Tailscale, Defined, or LAN.")
                .font(.system(size: 12))
                .foregroundStyle(ClearViewTheme.secondaryInk)
            Button("Add Node") {
                store.nodeSheet = .add
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(ClearViewTheme.primaryButtonFill)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ClearViewTheme.canvasBackground)
    }
}

#if DEBUG
#Preview("Group Overview — Production") {
    let store = PreviewFixtures.makeStore(selectGroup: "Production")
    GroupOverviewView(store: store, title: "Production", hosts: store.hosts(inGroup: "Production"))
        .frame(width: 760, height: 640)
}
#endif
