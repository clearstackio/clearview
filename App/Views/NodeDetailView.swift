import AppKit
import Charts
import ClearViewCore
import SwiftUI

enum NodeDetailTab: String, CaseIterable, Identifiable {
    case snapshot = "Snapshot"
    case history = "History"
    case agents = "Agents"
    var id: String { rawValue }
}

enum AgentFilterMode: String, CaseIterable, Identifiable {
    case all = "All"
    case working = "Working"
    case waiting = "Waiting"
    case recent = "Recent"
    var id: String { rawValue }
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case fifteenMin = "15m"
    case oneHour = "1h"
    case sixHours = "6h"
    case twentyFourHours = "24h"
    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .fifteenMin: return 15 * 60
        case .oneHour: return 60 * 60
        case .sixHours: return 6 * 3600
        case .twentyFourHours: return 24 * 3600
        }
    }
}

struct NodeDetailView: View {
    @Bindable var store: HostMonitorStore
    let host: HostConfig

    @State private var activeTab: NodeDetailTab = .snapshot
    @State private var agentsError: String?
    @State private var diagramMode: DiagramMode = .charts
    @State private var showRawText: Bool = false
    @State private var sortProcsByRAM: Bool = false
    @State private var historyRange: HistoryRange = .oneHour
    @State private var agentFilter: AgentFilterMode = .all
    @State private var showingInventorySheet: Bool = false

    // Overflowable section display states (Compact scrollbar / Max / Min)
    @State private var mountsMode: SectionDisplayMode = .compact
    @State private var vmMode: SectionDisplayMode = .compact
    @State private var dockerMode: SectionDisplayMode = .compact
    @State private var devPortsMode: SectionDisplayMode = .compact
    @State private var procsMode: SectionDisplayMode = .compact
    @State private var mcpMode: SectionDisplayMode = .compact

    private var snapshot: HostSnapshot? { store.snapshots[host.id] }
    private var history: NodeHistory { store.histories[host.id] ?? NodeHistory() }

    var body: some View {
        VStack(spacing: 0) {
            identityBar
            Divider()

            HStack(spacing: 0) {
                if activeTab == .snapshot {
                    VerticalDiagramRail(mode: $diagramMode)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let snap = snapshot, !snap.status.isReachable {
                            statusBanner(for: snap)
                        }

                        switch activeTab {
                        case .snapshot:
                            snapshotBody
                        case .history:
                            historyBody
                        case .agents:
                            if currentHost.collectAgents { agentsBody } else { agentsOffCard }
                        }
                    }
                    .padding(24)
                }
                .background(ClearViewTheme.canvasBackground)
            }
        }
        .navigationTitle("")
        .toolbar { detailToolbar }
        .sheet(isPresented: $showingInventorySheet) {
            nodeInventorySheet
        }
    }

    // MARK: - Native Toolbar Tabs & Identity Bar

    /// The tabs and the polling controls draw their own surfaces (as in the design), so on macOS 26 the
    /// toolbar's glass capsule around each item is switched off; otherwise it frames them twice.
    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) { tabSegmentedControl }
                .sharedBackgroundVisibility(.hidden)
            // macOS 26 lays toolbar items out in a row; the spacer pushes the controls to the trailing edge.
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) { pollingControls }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { tabSegmentedControl }
            ToolbarItem(placement: .primaryAction) { pollingControls }
        }
    }

    private var pollingControls: some View {
        PollingControlsBar(store: store, onEdit: host.isLocal ? nil : { store.nodeSheet = .edit(host) })
    }

    private var tabSegmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(NodeDetailTab.allCases) { tab in
                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.rawValue)
                            .lineLimit(1)
                            .fixedSize()
                        if tab == .agents, let count = snapshot?.agentSessions.count, count > 0 {
                            Text("\(count)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.navyAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(ClearViewTheme.navySoft)
                                .clipShape(Capsule())
                        }
                    }
                    .font(.system(size: 11, weight: activeTab == tab ? .semibold : .medium))
                    .foregroundStyle(activeTab == tab ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(activeTab == tab ? ClearViewTheme.controlSurface : Color.clear)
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
        .fixedSize()
    }

    private var identityBar: some View {
        let status = snapshot?.status ?? .connecting
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    StatusIconView(status: status, size: 15)
                    Text(host.displayName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    if host.isLocal {
                        Text("LOCAL")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.navyAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(ClearViewTheme.navySoft)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        OverlayBadgeView(kind: host.overlayKind)
                    }
                    if let os = snapshot?.osPrettyName {
                        let kernel = snapshot?.kernelRelease.map { " · \($0.split(separator: "-").first ?? "")" } ?? ""
                        Text("\(os)\(kernel)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(ClearViewTheme.sidebarBackground)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(ClearViewTheme.hairline, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }

                HStack(spacing: 10) {
                    Text(host.connectionString)
                        .onTapGesture {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(host.connectionString, forType: .string)
                        }
                        .help("Click to copy SSH target")
                    Text("·")
                    Text(ClearViewFormat.uptime(snapshot?.uptimeSeconds))
                    if let rtt = snapshot?.latencyMs {
                        Text("·")
                        Text("\(rtt) ms")
                            .foregroundStyle(ClearViewTheme.statusGreen)
                            .fontWeight(.medium)
                    }
                }
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            Spacer()

            HStack(spacing: 10) {
                let inv = NodeMetricInventory.build(host: host, snapshot: snapshot)
                let hasIssues = !inv.needsAccessItems.isEmpty
                Button {
                    showingInventorySheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: hasIssues ? "exclamationmark.shield" : "checklist")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Inventory \(inv.activeCount)/\(inv.totalCount)")
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(hasIssues ? ClearViewTheme.statusAmber : ClearViewTheme.navyAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(hasIssues ? ClearViewTheme.statusAmberSoft : ClearViewTheme.navySoft)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke((hasIssues ? ClearViewTheme.statusAmber : ClearViewTheme.navyAccent).opacity(0.25), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("View learned metrics inventory, permissions & re-scan")

                Text(host.normalizedGroup)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(ClearViewTheme.canvasBackground)
    }

    // MARK: - Status Banner

    private func statusBanner(for snap: HostSnapshot) -> some View {
        let isOverlay = snap.status == .overlayUnreachable
        let bg = isOverlay ? ClearViewTheme.statusAmberSoft : ClearViewTheme.statusRedSoft
        let fg = isOverlay ? ClearViewTheme.statusAmber : ClearViewTheme.statusRed

        return HStack(spacing: 10) {
            StatusIconView(status: snap.status, size: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(snap.status.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(fg)
                Text(snap.errorMessage ?? "Unable to reach host")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(fg.opacity(0.9))
            }
            Spacer()
            Button("Retry") { store.refreshNow() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(ClearViewTheme.controlSurface)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(fg.opacity(0.35), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
        }
        .padding(12)
        .background(bg)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(0.25), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Snapshot Tab

    private var snapshotBody: some View {
        VStack(alignment: .leading, spacing: 22) {
            if diagramMode == .charts {
                HStack(alignment: .top, spacing: 14) {
                    cpuTile
                    memoryTile
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 14) {
                    diskTile
                    networkTile
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                meteredVisualStrip
            }

            systemdAndMountsSection
            virtualMachinesSection
            dockerSection
            devPortsAndLocalAISection
            processesSection
        }
    }

    private var meteredVisualStrip: some View {
        let coresText = snapshot?.cpuCores.map { "\($0) vCPU" } ?? "—"
        let tempText = snapshot?.cpuTemperatureC.map { String(format: " · %.0f°C", $0) } ?? ""
        let rootMount = snapshot?.rootMount

        return VStack(spacing: 14) {
            HStack(spacing: 14) {
                // CPU Radial Meter
                VStack(spacing: 8) {
                    HStack {
                        Text("CPU")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Spacer()
                        Text("\(coresText)\(tempText)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    RadialArcMeterView(
                        percent: snapshot?.cpuUsagePercent,
                        subtitle: snapshot?.ioWaitPercent.map { String(format: "iowait %.1f%%", $0) },
                        elevatedThreshold: 70,
                        criticalThreshold: host.thresholds.cpuWarnPercent
                    )
                    Text(snapshot?.load1m.map { l1 in
                        String(format: "Load %.2f · %.2f · %.2f", l1, snapshot?.load5m ?? 0, snapshot?.load15m ?? 0)
                    } ?? "Load —")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .padding(15)
                .frame(maxWidth: .infinity)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                // Memory Radial Meter
                VStack(spacing: 8) {
                    HStack {
                        Text("MEMORY")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Spacer()
                        Text("\(ClearViewFormat.bytes(snapshot?.memUsedBytes)) / \(ClearViewFormat.bytes(snapshot?.memTotalBytes))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    RadialArcMeterView(
                        percent: snapshot?.memUsedPercent,
                        subtitle: snapshot?.memAvailableBytes.map { "\(ClearViewFormat.bytes($0)) free" },
                        elevatedThreshold: 70,
                        criticalThreshold: host.thresholds.memWarnPercent
                    )
                    Text("Swap \(ClearViewFormat.bytes(snapshot?.swapUsedBytes)) / \(ClearViewFormat.bytes(snapshot?.swapTotalBytes))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .padding(15)
                .frame(maxWidth: .infinity)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 14) {
                // Disk Radial Meter
                VStack(spacing: 8) {
                    HStack {
                        Text("DISK /")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Spacer()
                        if let r = snapshot?.diskReadBytesPerSec, let w = snapshot?.diskWriteBytesPerSec {
                            Text("R \(ClearViewFormat.rate(r)) · W \(ClearViewFormat.rate(w))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.navyAccent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        } else {
                            Text("\(snapshot?.mounts.count ?? 0) mounts")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.secondaryInk)
                        }
                    }
                    RadialArcMeterView(
                        percent: rootMount?.usedPercent,
                        subtitle: rootMount.map { ClearViewFormat.usedOfTotal($0.usedBytes, $0.totalBytes) },
                        elevatedThreshold: 75,
                        criticalThreshold: host.thresholds.diskWarnPercent
                    )
                    if let second = snapshot?.mounts.dropFirst().first {
                        Text("\(second.mountPoint) · \(ClearViewFormat.wholePercent(second.usedPercent))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .lineLimit(1)
                    } else {
                        Text(rootMount?.filesystem ?? "—")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                // Network Segmented VU Meter
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("NETWORK METER")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Spacer()
                        if let rtt = snapshot?.latencyMs {
                            Text("\(rtt) ms RTT")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(rtt > 250 ? ClearViewTheme.statusAmber : ClearViewTheme.statusGreen)
                        }
                    }

                    VStack(spacing: 12) {
                        VStack(spacing: 5) {
                            HStack {
                                Text("RX Download").foregroundStyle(ClearViewTheme.secondaryInk)
                                Spacer()
                                Text("↓ \(ClearViewFormat.rate(snapshot?.netRxBytesPerSec))").fontWeight(.semibold)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            SegmentedVUMeterView(bytesPerSec: snapshot?.netRxBytesPerSec)
                        }

                        VStack(spacing: 5) {
                            HStack {
                                Text("TX Upload").foregroundStyle(ClearViewTheme.secondaryInk)
                                Spacer()
                                Text("↑ \(ClearViewFormat.rate(snapshot?.netTxBytesPerSec))").fontWeight(.semibold)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            SegmentedVUMeterView(bytesPerSec: snapshot?.netTxBytesPerSec)
                        }
                    }

                    Spacer(minLength: 0)

                    Text("\(host.overlayKind.displayName ?? "STANDARD") · Persistent SSH")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .padding(15)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var cpuTile: some View {
        let cpuValues = history.samples.suffix(24).compactMap(\.cpuPercent)
        let coresText = snapshot?.cpuCores.map { "\($0) vCPU" } ?? "—"
        let tempText = snapshot?.cpuTemperatureC.map { String(format: " · %.0f°C", $0) } ?? ""

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CPU")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Text("\(coresText)\(tempText)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            HStack(alignment: .bottom, spacing: 12) {
                Text(ClearViewFormat.percent(snapshot?.cpuUsagePercent))
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(ClearViewTheme.primaryInk)
                Spacer()
                MiniSparklineView(values: cpuValues)
                    .frame(width: 150, height: 34)
            }

            HStack {
                if let l1 = snapshot?.load1m, let l5 = snapshot?.load5m, let l15 = snapshot?.load15m {
                    Text(String(format: "Load %.2f · %.2f · %.2f", l1, l5, l15))
                } else {
                    Text("Load —")
                }
                Spacer()
                if let iowait = snapshot?.ioWaitPercent {
                    Text(String(format: "iowait %.1f%%", iowait))
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(ClearViewTheme.secondaryInk)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var memoryTile: some View {
        let memPct = snapshot?.memUsedPercent ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MEMORY")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Text("\(ClearViewFormat.bytes(snapshot?.memUsedBytes)) / \(ClearViewFormat.bytes(snapshot?.memTotalBytes))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(ClearViewFormat.percent(snapshot?.memUsedPercent))
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(ClearViewTheme.primaryInk)
                Spacer()
                if let avail = snapshot?.memAvailableBytes {
                    Text("\(ClearViewFormat.bytes(avail)) free")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                CapacityBarView(
                    percent: memPct,
                    height: 6,
                    elevatedThreshold: 70,
                    criticalThreshold: host.thresholds.memWarnPercent
                )
                Text("Swap \(ClearViewFormat.bytes(snapshot?.swapUsedBytes)) / \(ClearViewFormat.bytes(snapshot?.swapTotalBytes))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var diskTile: some View {
        let mounts = Array((snapshot?.mounts ?? []).prefix(2))
        let diskValues = history.samples.suffix(24).compactMap(\.diskBytesPerSec).map { $0 / 1024.0 }
        let count = snapshot?.mounts.count ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("DISK & I/O")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Text("\(count) \(count == 1 ? "mount" : "mounts")")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("R \(ClearViewFormat.rate(snapshot?.diskReadBytesPerSec))")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Text("W \(ClearViewFormat.rate(snapshot?.diskWriteBytesPerSec))")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                Spacer()
                MiniSparklineView(values: diskValues)
                    .frame(width: 140, height: 34)
            }

            if mounts.isEmpty {
                Text("No mount data")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            } else {
                VStack(spacing: 8) {
                    ForEach(mounts) { m in
                        VStack(spacing: 4) {
                            HStack {
                                Text(m.mountPoint)
                                    .fontWeight(.medium)
                                    .foregroundStyle(ClearViewTheme.primaryInk)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(ClearViewFormat.bytes(m.availableBytes)) free · \(ClearViewFormat.wholePercent(m.usedPercent))")
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            CapacityBarView(
                                percent: m.usedPercent,
                                height: 5,
                                elevatedThreshold: 75,
                                criticalThreshold: host.thresholds.diskWarnPercent
                            )
                        }
                    }
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var networkTile: some View {
        let netValues = history.samples.suffix(24).compactMap(\.netBytesPerSec).map { $0 / 1024.0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NETWORK I/O")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Text(host.overlayKind.displayName ?? "STANDARD")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("↓ \(ClearViewFormat.rate(snapshot?.netRxBytesPerSec))")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Text("↑ \(ClearViewFormat.rate(snapshot?.netTxBytesPerSec))")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                Spacer()
                MiniSparklineView(values: netValues)
                    .frame(width: 140, height: 34)
            }

            Text(host.isLocal
                 ? "Native Mac · 0 ms"
                 : (snapshot?.latencyMs.map { "Persistent SSH · \($0) ms RTT" } ?? "Awaiting sample…"))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Systemd & Mounts (Unified 1px Card, No Double Dividers)

    private var systemdAndMountsSection: some View {
        let hasSystemd: Bool = {
            if case .available = snapshot?.systemd { return true }
            return false
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text(hasSystemd ? "Filesystems & Systemd" : "Filesystems")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                }

                if case .available(let failed) = snapshot?.systemd {
                    let ok = failed.isEmpty
                    Text(ok ? "0 failed" : "\(failed.count) failed")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ok ? ClearViewTheme.statusGreen : ClearViewTheme.statusAmber)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(ok ? ClearViewTheme.statusGreenSoft : ClearViewTheme.statusAmberSoft)
                        .clipShape(Capsule())
                }

                Spacer()

                HStack(spacing: 2) {
                    toggleChip("Structured", active: !showRawText) { showRawText = false }
                    toggleChip("Raw", active: showRawText) { showRawText = true }
                }
                .padding(2)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                SectionSizeControls(mode: $mountsMode, itemCount: snapshot?.mounts.count ?? 0, compactThreshold: 4)
            }
            .padding(.horizontal, 2)

            OverflowScrollContainer(mode: mountsMode, itemCount: snapshot?.mounts.count ?? 0, compactThreshold: 4, compactMaxHeight: 190) {
                VStack(alignment: .leading, spacing: 0) {
                    if showRawText {
                        Text(snapshot?.rawTextSummary ?? "No snapshot yet.")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.primaryInk)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    } else {
                        if let failed = snapshot?.systemd.failedUnits, !failed.isEmpty {
                            Text("Failed systemd units: \(failed.joined(separator: ", "))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.statusAmber)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(ClearViewTheme.statusAmberSoft)
                            Divider()
                        }

                        HStack {
                            Text("MOUNT").frame(width: 180, alignment: .leading)
                            Text("FILESYSTEM").frame(width: 140, alignment: .leading)
                            Text("USED").frame(width: 86, alignment: .trailing)
                            Text("AVAIL").frame(width: 86, alignment: .trailing)
                            Spacer()
                            Text("USE%").frame(width: 56, alignment: .trailing)
                        }
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .background(ClearViewTheme.sidebarBackground)

                        Divider()

                        ForEach(snapshot?.mounts ?? []) { m in
                            HStack {
                                Text(m.mountPoint).fontWeight(.medium).frame(width: 180, alignment: .leading).lineLimit(1)
                                Text(m.filesystem).foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 140, alignment: .leading).lineLimit(1)
                                Text(ClearViewFormat.bytes(m.usedBytes)).frame(width: 86, alignment: .trailing)
                                Text(ClearViewFormat.bytes(m.availableBytes)).frame(width: 86, alignment: .trailing)
                                Spacer()
                                Text("\(ClearViewFormat.wholePercent(m.usedPercent))")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(ClearViewTheme.usageColor(percent: m.usedPercent, elevatedThreshold: 75, criticalThreshold: host.thresholds.diskWarnPercent))
                                    .frame(width: 56, alignment: .trailing)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .padding(.vertical, 8)
                            .padding(.horizontal, 12)
                            Divider().opacity(0.4)
                        }
                    }
                }
                .background(ClearViewTheme.controlSurface)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    // MARK: - Virtual Machines (Above Docker Containers, Conditional Engine Status Pills)

    @ViewBuilder
    private var virtualMachinesSection: some View {
        let engines = snapshot?.vmEngines ?? []
        let vms = snapshot?.virtualMachines ?? []
        if !engines.isEmpty || !vms.isEmpty {
            let running = vms.filter(\.isRunning).count
            let stopped = vms.count - running

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Text("Virtual Machines")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ClearViewTheme.primaryInk)
                    }

                    if running > 0 {
                        Text("\(running) running")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.statusGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(ClearViewTheme.statusGreenSoft)
                            .clipShape(Capsule())
                    }
                    if stopped > 0 {
                        Text("\(stopped) stopped")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(ClearViewTheme.sidebarBackground)
                            .clipShape(Capsule())
                    }

                    Spacer()

                    // Conditional engine status pills (shown ONLY for installed engines like Incus / Colima)
                    HStack(spacing: 6) {
                        ForEach(engines) { eng in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(eng.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                                    .frame(width: 6, height: 6)
                                Text(eng.name)
                            }
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(eng.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(eng.isRunning ? ClearViewTheme.statusGreenSoft : ClearViewTheme.sidebarBackground)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(ClearViewTheme.hairline, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        SectionSizeControls(mode: $vmMode, itemCount: vms.count, compactThreshold: 4)
                    }
                }
                .padding(.horizontal, 2)

                OverflowScrollContainer(mode: vmMode, itemCount: vms.count, compactThreshold: 4, compactMaxHeight: 200) {
                    if vms.isEmpty {
                        Text("Engine installed · No virtual machine instances found.")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 0) {
                            HStack {
                                Text("VM NAME").frame(width: 155, alignment: .leading)
                                Text("ENGINE").frame(width: 90, alignment: .leading)
                                Text("STATE").frame(width: 75, alignment: .leading)
                                Text("vCPU / RAM").frame(width: 145, alignment: .leading)
                                Spacer()
                                Text("IP / OS").frame(width: 140, alignment: .trailing)
                            }
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(ClearViewTheme.sidebarBackground)

                            Divider()

                            ForEach(vms) { vm in
                                HStack(alignment: .center) {
                                    HStack(spacing: 7) {
                                        Circle()
                                            .fill(vm.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk.opacity(0.6))
                                            .frame(width: 7, height: 7)
                                        Text(vm.name)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(vm.isRunning ? ClearViewTheme.primaryInk : ClearViewTheme.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 155, alignment: .leading)

                                    Text(vm.engine)
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                        .frame(width: 90, alignment: .leading)

                                    Text(vm.state)
                                        .fontWeight(.medium)
                                        .foregroundStyle(vm.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                                        .frame(width: 75, alignment: .leading)

                                    let specText: String = {
                                        let cpu = vm.vcpus.map { "\($0) vCPU" }
                                        let mem = vm.memSummary
                                        let joined = [cpu, mem].compactMap { $0 }.joined(separator: " · ")
                                        return joined.isEmpty ? "—" : joined
                                    }()
                                    Text(specText)
                                        .foregroundStyle(vm.isRunning ? ClearViewTheme.primaryInk : ClearViewTheme.secondaryInk)
                                        .frame(width: 145, alignment: .leading)

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text(vm.ipAddress ?? "—")
                                            .foregroundStyle(vm.isRunning ? ClearViewTheme.primaryInk : ClearViewTheme.secondaryInk)
                                        if let osLabel = vm.osLabel {
                                            Text(osLabel)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(ClearViewTheme.secondaryInk)
                                        }
                                    }
                                    .frame(width: 140, alignment: .trailing)
                                }
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .padding(.vertical, 7)
                                .padding(.horizontal, 10)
                                .background(vm.isRunning ? ClearViewTheme.controlSurface : ClearViewTheme.sidebarBackground.opacity(0.6))
                                Divider().opacity(0.45)
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    // MARK: - Dev Ports & Local AI (Compact Agentic Dev Strip)

    @ViewBuilder
    private var devPortsAndLocalAISection: some View {
        let ports = snapshot?.devPorts ?? []
        let llms = snapshot?.localLLMs ?? []
        if !ports.isEmpty || !llms.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Text("Dev Ports & Local AI")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ClearViewTheme.primaryInk)
                    }
                    Text("\(ports.count) ports\(llms.isEmpty ? "" : " · \(llms.count) LLM")")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(ClearViewTheme.sidebarBackground)
                        .clipShape(Capsule())
                    Spacer()
                    SectionSizeControls(mode: $devPortsMode, itemCount: ports.count + llms.count, compactThreshold: 6)
                }
                .padding(.horizontal, 2)

                OverflowScrollContainer(mode: devPortsMode, itemCount: ports.count + llms.count, compactThreshold: 6, compactMaxHeight: 140) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(ports) { p in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(p.isMCP ? ClearViewTheme.navyAccent : ClearViewTheme.statusGreen)
                                    .frame(width: 6, height: 6)
                                Text(":\(String(p.port))")
                                    .fontWeight(.bold)
                                    .foregroundStyle(p.isMCP ? ClearViewTheme.navyAccent : ClearViewTheme.primaryInk)
                                switch p.source {
                                case .guess:
                                    Text("\(p.process)?")
                                        .italic()
                                        .foregroundStyle(ClearViewTheme.tertiaryInk)
                                        .lineLimit(1)
                                        .help("Usual service on this port; the server does not say what listens")
                                case .container:
                                    Text(p.process)
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                        .lineLimit(1)
                                    Text("ctr")
                                        .foregroundStyle(ClearViewTheme.tertiaryInk)
                                        .help("Docker container that publishes this port")
                                case .process, .unknown:
                                    Text(p.process)
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                        .lineLimit(1)
                                }
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(p.isMCP ? ClearViewTheme.navySoft : ClearViewTheme.sidebarBackground)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(ClearViewTheme.hairline, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }

                        ForEach(llms) { llm in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(ClearViewTheme.statusGreen)
                                    .frame(width: 6, height: 6)
                                Text(llm.runtime)
                                    .fontWeight(.bold)
                                    .foregroundStyle(ClearViewTheme.statusGreen)
                                Text(llm.sizeText.map { "\(llm.modelName) · \($0)" } ?? llm.modelName)
                                    .foregroundStyle(ClearViewTheme.primaryInk)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ClearViewTheme.statusGreenSoft)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(ClearViewTheme.statusGreen.opacity(0.25), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .padding(10)
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Agents & MCP Servers Tab

    /// The stored record (the view's `host` can be a step behind a save).
    private var currentHost: HostConfig { store.hosts.first { $0.id == host.id } ?? host }

    /// Paper: "Node Detail — Agents tab, server not turned on". With agents off ClearView does not look, so the
    /// card cannot say what is on the server.
    private var agentsOffCard: some View {
        let name = currentHost.displayName
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.navyAccent)
                    .frame(width: 36, height: 36)
                    .background(ClearViewTheme.navySoft)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 8) {
                    Text(currentHost.isLocal ? "Show AI agent sessions on this Mac?" : "Show AI agent sessions on \(name)?")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Text("AI agent details are off for \(currentHost.isLocal ? "this Mac" : "this server"), so ClearView does not look. If you turn this on, it reads only session counts, last-active times and MCP server names. Never session contents, config files, tokens or paths.")
                        .font(.system(size: 12))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button(currentHost.isLocal ? "Turn on for this Mac" : "Turn on for \(name)") {
                            do {
                                try store.setAgents(true, for: currentHost)
                                agentsError = nil
                            } catch {
                                agentsError = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ClearViewTheme.navyAccent)
                        Button("Not now") { activeTab = .snapshot }
                            .buttonStyle(.plain)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    .padding(.top, 4)
                    if let agentsError {
                        Text(agentsError).font(.system(size: 11)).foregroundStyle(ClearViewTheme.statusRed)
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ClearViewTheme.navySoft.opacity(0.5))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(ClearViewTheme.hairline, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text("You can change this any time in Settings → Privacy.")
                .font(.system(size: 11))
                .foregroundStyle(ClearViewTheme.secondaryInk)
        }
    }

    private var agentsBody: some View {
        let allSessions = snapshot?.agentSessions ?? []
        let mcpServers = snapshot?.mcpServers ?? []
        let workingCount = allSessions.filter { $0.state == .working }.count
        let waitingCount = allSessions.filter { $0.state == .waiting }.count
        let recentCount = allSessions.filter { $0.state == .recent }.count
        let activeCount = workingCount + waitingCount

        let filtered: [AgentSession] = {
            switch agentFilter {
            case .all: return allSessions
            case .working: return allSessions.filter { $0.state == .working }
            case .waiting: return allSessions.filter { $0.state == .waiting }
            case .recent: return allSessions.filter { $0.state == .recent }
            }
        }()

        let groupedHarnesses: [AgentHarness] = Array(Set(filtered.map(\.harness))).sorted { a, b in
            let aCount = filtered.filter { $0.harness == a }.count
            let bCount = filtered.filter { $0.harness == b }.count
            if aCount != bCount { return aCount > bCount }
            return a.displayName < b.displayName
        }

        let detectedHarnesses = Array(Set(allSessions.map(\.harness))).sorted { $0.displayName < $1.displayName }
        let totalCPU = allSessions.compactMap(\.cpuPercent).reduce(0, +)
        let totalMem = SafeNumbers.sum(allSessions.compactMap(\.memBytes))
        let livePIDs = allSessions.compactMap(\.pid).count

        return VStack(alignment: .leading, spacing: 16) {
            // 3-up Summary Strip
            HStack(spacing: 12) {
                agentSummaryCard(
                    title: "ACTIVE SESSIONS",
                    value: "\(activeCount)",
                    detail: "\(workingCount) working · \(waitingCount) waiting",
                    accent: activeCount > 0 ? ClearViewTheme.statusGreen : ClearViewTheme.primaryInk
                )
                agentSummaryCard(
                    title: "AGENTS DETECTED",
                    value: "\(detectedHarnesses.count)",
                    detail: detectedHarnesses.isEmpty ? "None detected" : detectedHarnesses.prefix(4).map(\.displayName).joined(separator: " · "),
                    accent: ClearViewTheme.primaryInk
                )
                agentSummaryCard(
                    title: "AGENT COMPUTE",
                    value: String(format: "%.1f%%", totalCPU),
                    detail: "\(ClearViewFormat.bytes(totalMem)) RAM · \(livePIDs) PIDs",
                    accent: ClearViewTheme.primaryInk
                )
            }

            // Filter Pills
            HStack(spacing: 6) {
                agentFilterPill(.all, count: allSessions.count)
                agentFilterPill(.working, count: workingCount)
                agentFilterPill(.waiting, count: waitingCount)
                agentFilterPill(.recent, count: recentCount)
                Spacer()
                Text("Grouped by agent · Multi-session")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            // Grouped Agent Cards
            if groupedHarnesses.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 22))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text("No active or recent agent sessions detected")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Text("Auto-discovers Claude Code, Pi, Codex CLI, Antigravity/Gemini, OpenCode, Cursor, Copilot, Aider & Goose. Hit Refresh to re-scan learned capabilities.")
                        .font(.system(size: 11))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 10) {
                    ForEach(groupedHarnesses) { harness in
                        let sessions = filtered.filter { $0.harness == harness }
                        let groupCPU = sessions.compactMap(\.cpuPercent).reduce(0, +)
                        let groupMem = SafeNumbers.sum(sessions.compactMap(\.memBytes))

                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Text(harness.displayName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(ClearViewTheme.primaryInk)
                                Text("\(sessions.count) \(sessions.count == 1 ? "session" : "sessions")")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(ClearViewTheme.navyAccent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(ClearViewTheme.navySoft)
                                    .clipShape(Capsule())
                                // This Mac shows the folders it really read (a second profile, for example).
                                Text(host.isLocal ? Set(sessions.compactMap(\.detail)).sorted().joined(separator: " · ")
                                                  : harness.sessionRootHint)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                                Spacer()
                                if groupCPU > 0 || groupMem > 0 {
                                    Text(String(format: "%.1f%% CPU · %@", groupCPU, ClearViewFormat.bytes(groupMem)))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(ClearViewTheme.sidebarBackground)

                            Divider()

                            ForEach(sessions) { sess in
                                agentSessionRow(sess)
                                Divider().opacity(0.45)
                            }
                        }
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            // MCP Servers Section
            mcpServersSection(mcpServers)
        }
    }

    private func agentSummaryCard(title: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                Text(detail)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func agentFilterPill(_ mode: AgentFilterMode, count: Int) -> some View {
        let isSelected = agentFilter == mode
        return Button {
            agentFilter = mode
        } label: {
            Text("\(mode.rawValue) \(count)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? .white : ClearViewTheme.secondaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(isSelected ? ClearViewTheme.primaryButtonFill : ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 999).stroke(ClearViewTheme.hairline, lineWidth: isSelected ? 0 : 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func agentSessionRow(_ sess: AgentSession) -> some View {
        let dotColor: Color = {
            switch sess.state {
            case .working: return ClearViewTheme.statusGreen
            case .waiting: return ClearViewTheme.statusAmber
            case .recent: return ClearViewTheme.secondaryInk.opacity(0.6)
            }
        }()
        let rowBG: Color = {
            switch sess.state {
            case .working: return ClearViewTheme.statusGreenSoft.opacity(0.6)
            case .waiting: return ClearViewTheme.statusAmberSoft.opacity(0.6)
            case .recent: return ClearViewTheme.controlSurface
            }
        }()
        let ageStr: String = {
            guard let ts = sess.lastActiveAt else { return "—" }
            let sec = max(0, SafeNumbers.wholeNumber(Date().timeIntervalSince(ts)) ?? 0)
            if sec < 60 { return "\(sec)s ago" }
            if sec < 3600 { return "\(sec / 60)m ago" }
            return "\(sec / 3600)h ago"
        }()

        return HStack(spacing: 12) {
            Circle().fill(dotColor).frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(sess.project)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(sess.state == .recent ? ClearViewTheme.secondaryInk : ClearViewTheme.primaryInk)
                    .lineLimit(1)
                let sub = [sess.pid.map { "pid \($0)" }, sess.sessionLabel].compactMap { $0 }.joined(separator: " · ")
                Text(sub.isEmpty ? "session" : sub)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .lineLimit(1)
            }
            .frame(width: 175, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(sess.state.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dotColor)
                Text(ageStr)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }
            .frame(width: 90, alignment: .leading)

            Text(sess.detail ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if let cpu = sess.cpuPercent {
                    Text(String(format: "%.1f%% · %@", cpu, ClearViewFormat.bytes(sess.memBytes)))
                } else {
                    Text("—").foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .frame(width: 110, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(rowBG)
    }

    private func mcpServersSection(_ servers: [MCPServerItem]) -> some View {
        let liveCount = servers.filter(\.isRunning).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "powerplug")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text("MCP Servers")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                }
                Text("\(servers.count) configured\(liveCount > 0 ? " · \(liveCount) live" : "")")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.navyAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(ClearViewTheme.navySoft)
                    .clipShape(Capsule())
                Spacer()
                SectionSizeControls(mode: $mcpMode, itemCount: servers.count, compactThreshold: 4)
            }
            .padding(.horizontal, 2)

            OverflowScrollContainer(mode: mcpMode, itemCount: servers.count, compactThreshold: 4, compactMaxHeight: 200) {
                if servers.isEmpty {
                    Text("No MCP servers found in ~/.gemini/config/mcp_config.json, ~/.claude.json (and ~/.claude.<name>/), ~/.cursor/mcp.json, or ~/.pi/agent/mcp.json.")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 0) {
                        HStack {
                            Text("SERVER").frame(width: 145, alignment: .leading)
                            Text("TRANSPORT").frame(width: 75, alignment: .leading)
                            // Endpoints and commands are never kept (privacy), so the clients get the room.
                            Text("CONFIGURED IN").frame(maxWidth: .infinity, alignment: .leading)
                            Text("STATUS").frame(width: 75, alignment: .trailing)
                        }
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(ClearViewTheme.sidebarBackground)

                        Divider()

                        ForEach(servers) { srv in
                            HStack {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(srv.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk.opacity(0.6))
                                        .frame(width: 7, height: 7)
                                    Text(srv.name)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(srv.isRunning ? ClearViewTheme.primaryInk : ClearViewTheme.secondaryInk)
                                        .lineLimit(1)
                                }
                                .frame(width: 145, alignment: .leading)

                                Text(srv.transport)
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                                    .frame(width: 75, alignment: .leading)

                                Text(srv.source)
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .help(srv.source)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(srv.isRunning ? "Live" : "Configured")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(srv.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                                    .frame(width: 75, alignment: .trailing)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)
                            .background(srv.isRunning ? ClearViewTheme.controlSurface : ClearViewTheme.sidebarBackground.opacity(0.6))
                            Divider().opacity(0.45)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    // MARK: - Docker Containers (Progressive Degradation)

    @ViewBuilder
    private var dockerSection: some View {
        if let docker = snapshot?.docker {
            switch docker {
            case .notInstalled:
                EmptyView()
            case .permissionDenied:
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text("Docker installed · No socket access (add SSH user to the `docker` group — no sudo required)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ClearViewTheme.sidebarBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            case .available(let version, let containers):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "shippingbox")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ClearViewTheme.secondaryInk)
                            Text("Docker Containers")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(ClearViewTheme.primaryInk)
                        }

                        let running = containers.filter(\.isRunning).count
                        let issues = containers.filter(\.isUnhealthy).count
                        Text(issues > 0 ? "\(running) running · \(issues) issue" : "\(running)/\(containers.count) running")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(issues > 0 ? ClearViewTheme.statusAmber : ClearViewTheme.navyAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(issues > 0 ? ClearViewTheme.statusAmberSoft : ClearViewTheme.navySoft)
                            .clipShape(Capsule())

                        Spacer()

                        if let version {
                            Text("Docker \(version)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ClearViewTheme.secondaryInk)
                        }
                        SectionSizeControls(mode: $dockerMode, itemCount: containers.count, compactThreshold: 4)
                    }
                    .padding(.horizontal, 2)

                    OverflowScrollContainer(mode: dockerMode, itemCount: containers.count, compactThreshold: 4, compactMaxHeight: 230) {
                        VStack(spacing: 0) {
                            HStack {
                                Text("CONTAINER").frame(width: 185, alignment: .leading)
                                Text("STATUS").frame(width: 135, alignment: .leading)
                                Text("CPU").frame(width: 64, alignment: .trailing)
                                Text("RAM / LIMIT").frame(width: 155, alignment: .trailing)
                                Spacer()
                                Text("NET I/O").frame(width: 105, alignment: .trailing)
                            }
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 12)
                            .background(ClearViewTheme.sidebarBackground)

                            Divider()

                            ForEach(containers) { c in
                                HStack(alignment: .center) {
                                    HStack(alignment: .top, spacing: 7) {
                                        Circle()
                                            .fill(c.isUnhealthy ? ClearViewTheme.statusAmber : (c.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk))
                                            .frame(width: 7, height: 7)
                                            .padding(.top, 4)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(c.name)
                                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(c.isUnhealthy ? ClearViewTheme.statusAmber : ClearViewTheme.primaryInk)
                                                .lineLimit(1)
                                            Text(c.image)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(ClearViewTheme.secondaryInk)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(width: 185, alignment: .leading)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.state)
                                            .fontWeight(.medium)
                                            .foregroundStyle(c.isUnhealthy ? ClearViewTheme.statusAmber : (c.isRunning ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk))
                                        Text(c.pids.map { "\(c.status) · \($0) PIDs" } ?? c.status)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(ClearViewTheme.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 135, alignment: .leading)

                                    Text(c.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                                        .fontWeight(.semibold)
                                        .frame(width: 64, alignment: .trailing)

                                    VStack(alignment: .trailing, spacing: 3) {
                                        if let used = c.memUsageBytes, let limit = c.memLimitBytes, limit > 0 {
                                            let pct = c.memPercent ?? (Double(used) / Double(limit) * 100.0)
                                            Text("\(ClearViewFormat.bytes(used)) / \(ClearViewFormat.bytes(limit)) \(ClearViewFormat.wholePercent(pct))")
                                                .lineLimit(1)
                                            CapacityBarView(percent: pct, height: 4)
                                                .frame(width: 108)
                                        } else {
                                            Text("—")
                                                .foregroundStyle(ClearViewTheme.secondaryInk)
                                        }
                                    }
                                    .frame(width: 155, alignment: .trailing)

                                    Spacer()

                                    Text(c.netIO ?? "—")
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                        .frame(width: 105, alignment: .trailing)
                                        .lineLimit(1)
                                }
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .background(c.isUnhealthy ? ClearViewTheme.statusAmberSoft : ClearViewTheme.controlSurface)
                                Divider().opacity(0.4)
                            }
                        }
                        .background(ClearViewTheme.controlSurface)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(ClearViewTheme.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    // MARK: - Top Processes

    @ViewBuilder
    private var processesSection: some View {
        let procs = (snapshot?.topProcesses ?? []).sorted { a, b in
            sortProcsByRAM ? (a.memPercent > b.memPercent) : (a.cpuPercent > b.cpuPercent)
        }.prefix(10)

        if !procs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                        Text("Top Processes")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ClearViewTheme.primaryInk)
                    }
                    Spacer()
                    HStack(spacing: 2) {
                        toggleChip("CPU", active: !sortProcsByRAM) { sortProcsByRAM = false }
                        toggleChip("RAM", active: sortProcsByRAM) { sortProcsByRAM = true }
                    }
                    .padding(2)
                    .background(ClearViewTheme.sidebarBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    SectionSizeControls(mode: $procsMode, itemCount: procs.count, compactThreshold: 5)
                }
                .padding(.horizontal, 2)

                OverflowScrollContainer(mode: procsMode, itemCount: procs.count, compactThreshold: 5, compactMaxHeight: 195) {
                    VStack(spacing: 0) {
                        HStack {
                            Text("PROCESS").frame(width: 220, alignment: .leading)
                            Text("USER").frame(width: 100, alignment: .leading)
                            Text("PID").frame(width: 80, alignment: .trailing)
                            Text("CPU%").frame(width: 90, alignment: .trailing)
                            Spacer()
                            Text("MEM%").frame(width: 70, alignment: .trailing)
                        }
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .background(ClearViewTheme.sidebarBackground)

                        Divider()

                        ForEach(Array(procs)) { p in
                            HStack {
                                Text(p.command).fontWeight(.medium).frame(width: 220, alignment: .leading).lineLimit(1)
                                Text(p.user).foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 100, alignment: .leading).lineLimit(1)
                                Text(String(p.pid)).foregroundStyle(ClearViewTheme.secondaryInk).frame(width: 80, alignment: .trailing)
                                Text(String(format: "%.1f%%", p.cpuPercent)).fontWeight(.semibold).foregroundStyle(ClearViewTheme.navyAccent).frame(width: 90, alignment: .trailing)
                                Spacer()
                                Text(String(format: "%.1f%%", p.memPercent)).frame(width: 70, alignment: .trailing)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .padding(.vertical, 7)
                            .padding(.horizontal, 12)
                            Divider().opacity(0.4)
                        }
                    }
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - History Tab

    private var historyBody: some View {
        let cutoff = Date().addingTimeInterval(-historyRange.seconds)
        let samples = history.samples.filter { $0.timestamp >= cutoff }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 2) {
                    ForEach(HistoryRange.allCases) { r in
                        toggleChip(r.rawValue, active: historyRange == r) { historyRange = r }
                    }
                }
                .padding(2)
                .background(ClearViewTheme.sidebarBackground)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                Spacer()

                Text("\(cutoff.formatted(date: .omitted, time: .shortened)) → \(Date().formatted(date: .omitted, time: .shortened)) · \(samples.count) samples")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
            }

            if samples.count < 2 {
                VStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 24))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text("Collecting local history…")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Text("Charts appear automatically once 2+ polls have been recorded on this Mac.")
                        .font(.system(size: 11))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .padding(40)
                .background(ClearViewTheme.sidebarBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                historyChartCard(
                    title: "CPU & I/O WAIT (%)",
                    samples: samples,
                    window: cutoff...Date(),
                    valueKeyPath: \.cpuPercent,
                    secondaryKeyPath: \.ioWaitPercent,
                    summary: .avgPeakMin(unit: "%"),
                    height: 110
                )

                HStack(spacing: 14) {
                    historyChartCard(
                        title: "MEMORY (%)",
                        samples: samples,
                        window: cutoff...Date(),
                        valueKeyPath: \.memPercent,
                        secondaryKeyPath: nil,
                        summary: .avgPeak(unit: "%"),
                        height: 80
                    )
                    historyChartCard(
                        title: "NET & DISK I/O (KB/s)",
                        samples: samples,
                        window: cutoff...Date(),
                        valueKeyPath: \.netBytesPerSec,
                        secondaryKeyPath: \.diskBytesPerSec,
                        scaleDivisor: 1024.0,
                        summary: .peakRate,
                        height: 80
                    )
                }

                availabilityCard(samples: samples)
            }
        }
    }

    /// What a chart's header says (Paper: "Main Window — Node History").
    private enum ChartSummary {
        /// Of the solid line only.
        case avgPeakMin(unit: String), avgPeak(unit: String)
        /// The highest rate of either line, in bytes per second.
        case peakRate
    }

    /// One chart: the solid navy line (`valueKeyPath`) and, when given, a dashed amber line (`secondaryKeyPath`).
    /// Each line is its own series, so the two are never joined into one path. The time axis is the whole window.
    private func historyChartCard(
        title: String,
        samples: [HistorySample],
        window: ClosedRange<Date>,
        valueKeyPath: KeyPath<HistorySample, Double?>,
        secondaryKeyPath: KeyPath<HistorySample, Double?>?,
        scaleDivisor: Double = 1.0,
        summary: ChartSummary,
        height: CGFloat
    ) -> some View {
        let primary = samples.compactMap { $0[keyPath: valueKeyPath] }
        let secondary = secondaryKeyPath.map { key in samples.compactMap { $0[keyPath: key] } } ?? []
        let headline: String? = {
            switch summary {
            case .avgPeakMin(let unit), .avgPeak(let unit):
                guard let peak = primary.max(), let low = primary.min() else { return nil }
                let avg = primary.reduce(0, +) / Double(primary.count)
                let base = String(format: "Avg %.1f%@ · Peak %.1f%@", avg, unit, peak, unit)
                if case .avgPeakMin = summary { return base + String(format: " · Min %.1f%@", low, unit) }
                return base
            case .peakRate:
                guard let peak = (primary + secondary).max() else { return nil }
                return "Peak \(ClearViewFormat.rate(peak))"
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                if let headline {
                    Text(headline)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }

            Chart {
                ForEach(samples) { s in
                    if let v = s[keyPath: valueKeyPath] {
                        AreaMark(x: .value("Time", s.timestamp), y: .value("Value", v / scaleDivisor),
                                 series: .value("Line", "primary"))
                            .foregroundStyle(ClearViewTheme.navyAccent.opacity(0.10))
                        LineMark(x: .value("Time", s.timestamp), y: .value("Value", v / scaleDivisor),
                                 series: .value("Line", "primary"))
                            .foregroundStyle(ClearViewTheme.navyAccent)
                            .lineStyle(StrokeStyle(lineWidth: 1.7))
                    }
                    if let key = secondaryKeyPath, let sv = s[keyPath: key] {
                        LineMark(x: .value("Time", s.timestamp), y: .value("Value", sv / scaleDivisor),
                                 series: .value("Line", "secondary"))
                            .foregroundStyle(ClearViewTheme.statusAmber)
                            .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                    }
                }
            }
            .chartXScale(domain: window)
            .frame(height: height)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ClearViewTheme.sidebarBackground)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func availabilityCard(samples: [HistorySample]) -> some View {
        let reachable = samples.filter { $0.status.isReachable }.count
        let pct = samples.isEmpty ? 0 : Int((Double(reachable) / Double(samples.count) * 100.0).rounded())

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AVAILABILITY & EVENTS (\(historyRange.rawValue.uppercased()))")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                let events = history.events.filter { $0.timestamp >= Date().addingTimeInterval(-historyRange.seconds) }.count
                Text("\(pct)% reachable · \(events) \(events == 1 ? "event" : "events")")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(pct == 100 ? ClearViewTheme.statusGreen : ClearViewTheme.statusAmber)
            }

            HStack(spacing: 2) {
                ForEach(samples.suffix(48)) { s in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(ClearViewTheme.statusColor(s.status))
                        .frame(height: 10)
                }
            }

            if let latestEvent = history.events.first {
                Text("\(latestEvent.timestamp.formatted(date: .omitted, time: .shortened)) · \(latestEvent.message)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.statusAmber)
            }
        }
        .padding(14)
        .background(ClearViewTheme.controlSurface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ClearViewTheme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Per-Node Metrics Status / Inventory Sheet

    private var nodeInventorySheet: some View {
        let inventory = NodeMetricInventory.build(host: host, snapshot: snapshot)

        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Node Metrics Status — \(host.displayName)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    if let learned = inventory.learnedAt {
                        Text("Capabilities cached · Last learned \(learned.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    } else {
                        Text("Zero-sudo capability cache · Refresh to re-scan")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                }
                Spacer()
                Button {
                    store.refreshNow()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Re-scan")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.navyAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(ClearViewTheme.navySoft)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .background(ClearViewTheme.sidebarBackground)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("METRIC").frame(width: 155, alignment: .leading)
                        Text("STATUS").frame(width: 95, alignment: .leading)
                        Text("DETAILS & PERMISSION").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(.horizontal, 8)

                    Divider()

                    ForEach(inventory.items) { item in
                        let statusColor: Color = {
                            switch item.status {
                            case .active: return ClearViewTheme.statusGreen
                            case .needsAccess: return ClearViewTheme.statusAmber
                            case .skipped: return ClearViewTheme.secondaryInk
                            }
                        }()
                        let statusText: String = {
                            switch item.status {
                            case .active: return "Active"
                            case .needsAccess: return "Needs Access"
                            case .skipped: return "Skipped"
                            }
                        }()

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top) {
                                Text(item.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(item.status == .skipped ? ClearViewTheme.secondaryInk : ClearViewTheme.primaryInk)
                                    .frame(width: 155, alignment: .leading)

                                Text(statusText)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(statusColor)
                                    .frame(width: 95, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.detail)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(ClearViewTheme.primaryInk)
                                    Text(item.requirement)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(ClearViewTheme.secondaryInk)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if let guidance = item.guidance {
                                Text(guidance)
                                    .font(.system(size: 10))
                                    .foregroundStyle(ClearViewTheme.primaryInk)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(10)
                        .background(item.status == .needsAccess ? ClearViewTheme.statusAmberSoft : ClearViewTheme.sidebarBackground.opacity(0.6))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(ClearViewTheme.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
                .padding(18)
            }
            .scrollIndicators(.visible)

            Divider()

            HStack {
                Text("Missing tools are skipped in steady-state polling until Re-scan / ⌘R.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Button("Done") { showingInventorySheet = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
            .background(ClearViewTheme.sidebarBackground)
        }
        .frame(width: 560, height: 460)
    }

    private func toggleChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(active ? ClearViewTheme.controlSurface : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
#Preview("Node Detail — git-01") {
    NodeDetailView(store: PreviewFixtures.makeStore(), host: PreviewFixtures.gitHost)
        .frame(width: 740, height: 820)
}

#Preview("Node Detail — VPN Unreachable") {
    NodeDetailView(store: PreviewFixtures.makeStore(), host: PreviewFixtures.piHost)
        .frame(width: 740, height: 620)
}
#endif
