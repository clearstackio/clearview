import AppIntents
import ClearViewCore
import SwiftUI
import WidgetKit

struct RefreshFleetIntent: AppIntent {
    static let title: LocalizedStringResource = "Reload ClearView Widget"

    /// Widget is strictly read-only: the main ClearView app is the sole SSH poller and snapshot writer.
    func perform() async throws -> some IntentResult {
        WidgetCenter.shared.reloadTimelines(ofKind: "ClearViewWidget")
        return .result()
    }
}

struct ClearViewEntry: TimelineEntry {
    let date: Date
    let fleet: WidgetSnapshot
    /// False when the build has no App Group (unsigned), so no snapshot can ever arrive.
    var signed = true

    /// What to say when there is nothing to show yet.
    var emptyHint: String {
        signed ? "Open ClearView to see your servers." : "Open ClearView. (The widget needs a signed build.)"
    }
}

struct ClearViewTimelineProvider: TimelineProvider {
    private let snapshotStore = WidgetSnapshotStore.reader()

    func placeholder(in context: Context) -> ClearViewEntry {
        ClearViewEntry(date: Date(), fleet: WidgetSnapshot(rows: []))
    }

    func getSnapshot(in context: Context, completion: @escaping (ClearViewEntry) -> Void) {
        let fleet = snapshotStore.read() ?? WidgetSnapshot(rows: [])
        completion(ClearViewEntry(date: fleet.updatedAt, fleet: fleet, signed: snapshotStore.hasSharedFolder))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClearViewEntry>) -> Void) {
        let fleet = snapshotStore.read() ?? WidgetSnapshot(rows: [])
        let entry = ClearViewEntry(date: fleet.updatedAt, fleet: fleet, signed: snapshotStore.hasSharedFolder)
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ClearViewWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ClearViewEntry

    private var onlineCount: Int {
        entry.fleet.onlineCount
    }

    private var totalRunningContainers: Int {
        entry.fleet.runningContainers
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallView
            case .systemMedium:
                mediumView
            default:
                largeView
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private var smallView: some View {
        if entry.fleet.rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("CLEARVIEW")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.emptyHint)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
            }
        } else {
            smallFleetView
        }
    }

    private var smallFleetView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CLEARVIEW")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: onlineCount == entry.fleet.rows.count ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(onlineCount == entry.fleet.rows.count ? .green : .orange)
                    .widgetAccentable()
            }
            Spacer()
            Text("\(onlineCount)/\(entry.fleet.rows.count)")
                .font(.system(size: 28, weight: .semibold, design: .monospaced))
                .monospacedDigit()
            Text("Nodes online")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            VStack(spacing: 3) {
                HStack {
                    Text("Docker")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(totalRunningContainers) up")
                        .fontWeight(.semibold)
                }
                HStack {
                    Text("Updated")
                    Spacer()
                    Text(entry.date, style: .relative)
                }
                .foregroundStyle(.secondary)
            }
            .font(.system(size: 10, design: .monospaced))
        }
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CLEARVIEW \(onlineCount)/\(entry.fleet.rows.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(intent: RefreshFleetIntent()) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text(entry.date, style: .relative)
                    }
                    .font(.system(size: 10, design: .monospaced))
                }
                .buttonStyle(.plain)
            }

            if entry.fleet.rows.isEmpty {
                Spacer()
                Text(entry.emptyHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(spacing: 5) {
                    ForEach(entry.fleet.rows.prefix(4)) { row in
                        let status = row.status
                        HStack(spacing: 6) {
                            Image(systemName: status.isReachable ? "circle.fill" : "exclamationmark.circle")
                                .font(.system(size: 8))
                                .foregroundStyle(status == .online ? .green : (status.isReachable ? .orange : .red))
                            Text(row.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            if status == .overlayUnreachable {
                                Text("VPN off")
                                    .foregroundStyle(.orange)
                            } else {
                                Text(row.cpuPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                                    .frame(width: 36, alignment: .trailing)
                                Text(row.memPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                                    .frame(width: 36, alignment: .trailing)
                                Text(row.diskPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("ClearView Fleet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(onlineCount)/\(entry.fleet.rows.count) online · \(totalRunningContainers) containers")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(intent: RefreshFleetIntent()) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            if entry.fleet.rows.isEmpty {
                Spacer()
                Text(entry.emptyHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(entry.fleet.rows.prefix(6)) { row in
                let status = row.status
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: status.isReachable ? "circle.fill" : "network.slash")
                            .font(.system(size: 8))
                            .foregroundStyle(status == .online ? .green : .orange)
                        Text(row.name)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if status == .overlayUnreachable {
                            Text("Check Tailscale / Defined VPN")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                        } else {
                            let cpu = row.cpuPercent.map { String(format: "CPU %.0f%%", $0) } ?? "CPU —"
                            let ram = row.memPercent.map { String(format: "RAM %.0f%%", $0) } ?? "RAM —"
                            Text("\(cpu) · \(ram)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    ProgressView(value: min(100, row.memPercent ?? 0), total: 100)
                        .tint(status == .degraded ? .orange : .accentColor)
                }
            }
            }

            Spacer(minLength: 0)
            (Text("Updated ") + Text(entry.date, style: .relative))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
        }
    }
}

@main
struct ClearViewWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClearViewWidget()
    }
}

struct ClearViewWidget: Widget {
    let kind: String = "ClearViewWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClearViewTimelineProvider()) { entry in
            ClearViewWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("ClearView")
        .description("Read-only fleet status, CPU, RAM, Disk & Docker snapshots shared from ClearView.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if DEBUG
private enum WidgetPreviewData {
    static let entry: ClearViewEntry = {
        let now = Date()
        return ClearViewEntry(date: now, fleet: WidgetSnapshot(updatedAt: now, rows: [
            .init(id: UUID(), name: "web-01", status: .online, cpuPercent: 18.4, memPercent: 57.5, diskPercent: 41, runningContainers: 1),
            .init(id: UUID(), name: "db-01", status: .online, cpuPercent: 9.0, memPercent: 26.3, diskPercent: 29, runningContainers: 0),
            .init(id: UUID(), name: "lab-pi", status: .overlayUnreachable, cpuPercent: nil, memPercent: nil, diskPercent: nil, runningContainers: 0)
        ]))
    }()
}

#Preview("Small", as: .systemSmall) {
    ClearViewWidget()
} timeline: {
    WidgetPreviewData.entry
}

#Preview("Medium", as: .systemMedium) {
    ClearViewWidget()
} timeline: {
    WidgetPreviewData.entry
}

#Preview("Large", as: .systemLarge) {
    ClearViewWidget()
} timeline: {
    WidgetPreviewData.entry
}
#endif
