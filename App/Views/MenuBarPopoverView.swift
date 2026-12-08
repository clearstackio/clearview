import AppKit
import ClearViewCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var store: HostMonitorStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("ClearView")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.primaryInk)
                Text("\(store.onlineCount)/\(store.hosts.count) online")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                if let date = store.lastPollDate {
                    Text(date, style: .relative)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            // Grouped Node Rows
            if store.hosts.isEmpty {
                Text("No nodes configured")
                    .font(.system(size: 12))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if let local = store.localhostConfig {
                            HStack {
                                Text("THIS MAC")
                                    .font(.system(size: 9, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                                Spacer()
                                Text("LOCAL")
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(ClearViewTheme.navyAccent)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                            .padding(.bottom, 2)
                            popoverRow(local)
                        }

                        ForEach(store.groupNames, id: \.self) { group in
                            let groupHosts = store.hosts(inGroup: group)
                            let online = groupHosts.filter { store.snapshots[$0.id]?.status.isReachable == true }.count

                            HStack {
                                Text(group.uppercased())
                                    .font(.system(size: 9, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(ClearViewTheme.secondaryInk)
                                Spacer()
                                Text("\(online)/\(groupHosts.count)")
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(online == groupHosts.count ? ClearViewTheme.statusGreen : ClearViewTheme.statusAmber)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                            .padding(.bottom, 2)

                            ForEach(groupHosts) { host in
                                popoverRow(host)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 280)
            }

            Divider()

            // Footer
            HStack {
                Button("Open ClearView") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ClearViewTheme.navyAccent)
                .buttonStyle(.plain)

                Spacer()

                Button("Refresh") {
                    store.refreshNow()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .buttonStyle(.plain)

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ClearViewTheme.secondaryInk)
                .buttonStyle(.plain)
                .padding(.leading, 10)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(ClearViewTheme.sidebarBackground)
        }
        .frame(width: 320)
        .background(ClearViewTheme.canvasBackground)
    }

    private func popoverRow(_ host: HostConfig) -> some View {
        let snap = store.snapshots[host.id]
        let status = snap?.status ?? .connecting

        return Button {
            store.selectNodes([host.id])
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            HStack(spacing: 8) {
                StatusIconView(status: status, size: 12)
                    .frame(width: 14)
                Text(host.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(status.isReachable ? ClearViewTheme.primaryInk : ClearViewTheme.secondaryInk)
                    .lineLimit(1)

                if let failed = snap?.systemd.failedUnits.count, failed > 0 {
                    Text("\(failed) err")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.statusAmber)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(ClearViewTheme.statusAmberSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Spacer()

                if status == .overlayUnreachable {
                    Text("VPN off")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.statusAmber)
                } else if status.isReachable {
                    HStack(spacing: 10) {
                        Text(snap?.cpuUsagePercent.map { String(format: "%.0f%%", $0) } ?? "—")
                            .frame(width: 34, alignment: .trailing)
                            .foregroundStyle(status == .degraded ? ClearViewTheme.statusAmber : ClearViewTheme.primaryInk)
                            .fontWeight(.medium)
                        Text(snap?.memUsedPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                            .frame(width: 34, alignment: .trailing)
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                } else {
                    Text(status.label)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.statusRed)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
#Preview("Menu Bar Popover") {
    MenuBarPopoverView(store: PreviewFixtures.makeStore())
}
#endif
