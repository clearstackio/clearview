import AppKit
import ClearViewCore
import SwiftUI

struct SidebarView: View {
    @Bindable var store: HostMonitorStore
    @State private var collapsedGroups: Set<String> = []
    @State private var showShortcutHints: Bool = false
    @State private var cmdHoldTask: Task<Void, Never>?
    @State private var flagsMonitor: Any?
    @State private var keyMonitor: Any?
    /// The server waiting for "Delete" to be confirmed.
    @State private var pendingDelete: HostConfig?

    /// Visual sidebar order for ⌘1…⌘9 direct node navigation.
    private var orderedShortcutHosts: [HostConfig] {
        var list: [HostConfig] = []
        if let local = store.localhostConfig {
            list.append(local)
        }
        for group in store.groupNames {
            list.append(contentsOf: store.hosts(inGroup: group))
        }
        return list
    }

    private func shortcutDigit(for hostID: UUID) -> String? {
        guard let idx = orderedShortcutHosts.firstIndex(where: { $0.id == hostID }), idx < 9 else {
            return nil
        }
        return String(idx + 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    allNodesButton

                    if let local = store.localhostConfig {
                        pinnedLocalhostSection(local)
                    }

                    ForEach(store.groupNames, id: \.self) { groupName in
                        groupSection(groupName)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 16)
            }

            Divider()

            sidebarFooter
        }
        .background(ClearViewTheme.sidebarBackground)
        .onAppear { installKeyboardMonitors() }
        .onDisappear { removeKeyboardMonitors() }
        .confirmationDialog(
            "Delete \(pendingDelete?.displayName ?? "this server")?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { host in
            Button("Delete Server", role: .destructive) { store.deleteHost(host) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its sign-in, confirmed host key and jump host are removed. This cannot be undone.")
        }
    }

    private var allNodesButton: some View {
        let isSelected = store.selection == .allNodes
        return Button {
            store.selectAllNodes()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16)
                    .foregroundStyle(isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                Text("All Nodes")
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.primaryInk)
                Spacer()
                if showShortcutHints {
                    ShortcutKeycapBadge(key: "0", highlighted: isSelected)
                        .transition(.opacity)
                } else {
                    Text("\(store.onlineCount)/\(store.hosts.count)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? ClearViewTheme.selectionFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private func pinnedLocalhostSection(_ local: HostConfig) -> some View {
        let snap = store.snapshots[local.id]
        let isSelected = store.selectedHostIDs.contains(local.id) && store.selection != .allNodes

        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("THIS MAC")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                Spacer()
                Text("LOCAL")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.navyAccent)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 2)

            Button {
                let cmdPressed = NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift)
                store.toggleNodeSelection(local.id, multiSelect: cmdPressed)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ClearViewTheme.statusGreen)
                        .frame(width: 16)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(local.displayName)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.primaryInk)
                            .lineLimit(1)
                        Text("Native · No SSH")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(ClearViewTheme.secondaryInk)
                    }

                    Spacer(minLength: 4)

                    if showShortcutHints, let digit = shortcutDigit(for: local.id) {
                        ShortcutKeycapBadge(key: digit, highlighted: isSelected)
                            .transition(.opacity)
                    } else {
                        Text(trailingMetric(for: snap))
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(isSelected ? ClearViewTheme.selectionFill : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Refresh") {
                    store.refreshNow()
                }
            }

            Divider()
                .padding(.top, 6)
        }
    }

    private func groupSection(_ groupName: String) -> some View {
        let groupHosts = store.hosts(inGroup: groupName)
        let online = groupHosts.filter { store.snapshots[$0.id]?.status.isReachable == true }.count
        let isGroupSelected = store.selection == .group(groupName)
        let isCollapsed = collapsedGroups.contains(groupName)
        let allHealthy = online == groupHosts.count && !groupHosts.isEmpty

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Button {
                    if isCollapsed { collapsedGroups.remove(groupName) }
                    else { collapsedGroups.insert(groupName) }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isGroupSelected ? Color.white : ClearViewTheme.secondaryInk)
                        .frame(width: 12, height: 12)
                }
                .buttonStyle(.plain)

                Button {
                    store.selectGroup(groupName)
                } label: {
                    HStack {
                        Text(groupName.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(isGroupSelected ? Color.white : ClearViewTheme.secondaryInk)
                        Spacer()
                        Text("\(online)/\(groupHosts.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(
                                isGroupSelected
                                    ? Color.white.opacity(0.92)
                                    : (allHealthy ? ClearViewTheme.statusGreen : ClearViewTheme.statusAmber)
                            )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isGroupSelected ? ClearViewTheme.primaryButtonFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.top, 8)

            if !isCollapsed {
                ForEach(groupHosts) { host in
                    nodeRow(host, groupSelected: isGroupSelected)
                }
            }
        }
    }

    private func nodeRow(_ host: HostConfig, groupSelected: Bool) -> some View {
        let snap = store.snapshots[host.id]
        let status = snap?.status ?? .connecting
        let isSelected = groupSelected || store.selectedHostIDs.contains(host.id)

        return Button {
            let cmdPressed = NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift)
            store.toggleNodeSelection(host.id, multiSelect: cmdPressed)
        } label: {
            HStack(spacing: 8) {
                StatusIconView(status: status, size: 13)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(host.displayName)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            status == .overlayUnreachable || status == .offline
                                ? ClearViewTheme.secondaryInk
                                : (isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.primaryInk)
                        )
                        .lineLimit(1)

                    Text(subtitle(for: host, snapshot: snap))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(status == .degraded ? ClearViewTheme.statusAmber : ClearViewTheme.secondaryInk)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if showShortcutHints, let digit = shortcutDigit(for: host.id) {
                    ShortcutKeycapBadge(key: digit, highlighted: isSelected)
                        .transition(.opacity)
                } else {
                    Text(trailingMetric(for: snap))
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            status == .degraded
                                ? ClearViewTheme.statusAmber
                                : (isSelected ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? ClearViewTheme.selectionFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit Server…") {
                store.nodeSheet = .edit(host)
            }
            Button("Duplicate…") {
                store.nodeSheet = .duplicate(of: host)
            }
            .keyboardShortcut("d", modifiers: .command)
            Button("Refresh Node") {
                store.refreshNow()
            }
            Divider()
            Button("Delete Server…", role: .destructive) {
                pendingDelete = host
            }
        }
    }

    private func subtitle(for host: HostConfig, snapshot: HostSnapshot?) -> String {
        let prefix = host.overlayKind.shortBadge.map { "\($0) · " } ?? ""
        guard let snap = snapshot else { return "\(prefix)\(host.hostname)" }
        switch snap.status {
        case .overlayUnreachable: return "\(prefix)VPN unreachable"
        case .offline: return "\(prefix)Offline"
        case .authError: return "\(prefix)Auth error"
        case .degraded:
            if !snap.systemd.failedUnits.isEmpty {
                return "\(prefix)\(snap.systemd.failedUnits.count) failed unit"
            }
            if snap.docker.unhealthyCount > 0 {
                return "\(prefix)\(snap.docker.unhealthyCount) ctr issue"
            }
            return "\(prefix)\(host.hostname)"
        case .online, .connecting:
            return "\(prefix)\(host.hostname)"
        }
    }

    private func trailingMetric(for snap: HostSnapshot?) -> String {
        guard let snap, snap.status.isReachable else { return "—" }
        guard let cpu = snap.cpuUsagePercent else { return "…" }
        return String(format: "%.0f%%", cpu)
    }

    // MARK: - ⌘0–⌘9 Navigation & Long-Press ⌘ Keycap Overlay

    private func installKeyboardMonitors() {
        removeKeyboardMonitors()
        guard !store.isOffline else { return } // the demo takes no keys, and holding ⌘ must not change a capture

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let onlyCommand = mods == .command
            Task { @MainActor in
                if onlyCommand {
                    if !showShortcutHints && cmdHoldTask == nil {
                        cmdHoldTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(250))
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeOut(duration: 0.14)) {
                                showShortcutHints = true
                            }
                        }
                    }
                } else {
                    cmdHoldTask?.cancel()
                    cmdHoldTask = nil
                    if showShortcutHints {
                        withAnimation(.easeIn(duration: 0.1)) {
                            showShortcutHints = false
                        }
                    }
                }
            }
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods == .command,
                  let chars = event.charactersIgnoringModifiers,
                  chars.count == 1,
                  let digit = Int(chars),
                  (0...9).contains(digit)
            else {
                return event
            }
            // Don't hijack shortcuts if a sheet or text field is active
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }
            Task { @MainActor in
                if digit == 0 {
                    store.selectAllNodes()
                } else {
                    let hosts = orderedShortcutHosts
                    let index = digit - 1
                    if index < hosts.count {
                        store.selectNodes([hosts[index].id])
                    }
                }
                cmdHoldTask?.cancel()
                cmdHoldTask = nil
                showShortcutHints = false
            }
            return nil
        }
    }

    private func removeKeyboardMonitors() {
        cmdHoldTask?.cancel()
        cmdHoldTask = nil
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private var sidebarFooter: some View {
        HStack(spacing: 6) {
            Button {
                store.nodeSheet = .add
            } label: {
                Label("Add Node", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ClearViewTheme.primaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: .command)

            Spacer()

            Menu {
                ForEach(AppearanceMode.allCases) { mode in
                    Button {
                        store.appearanceMode = mode
                    } label: {
                        if store.appearanceMode == mode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Text(mode.rawValue)
                        }
                    }
                }
            } label: {
                Text(store.appearanceMode.rawValue)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Appearance: System, Light, or Dark")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(ClearViewTheme.sidebarBackground)
    }
}

#if DEBUG
#Preview("Sidebar") {
    SidebarView(store: PreviewFixtures.makeStore())
        .frame(width: 240, height: 600)
}
#endif
