import Charts
import ClearViewCore
import SwiftUI

public enum DiagramMode: String, CaseIterable, Identifiable {
    case charts = "Charts"
    case meters = "Meters"
    public var id: String { rawValue }
}

/// Slim 48px vertical left rail switching between Current Diagrams (Charts/Compare) and Metered Diagrams.
struct VerticalDiagramRail: View {
    @Binding var mode: DiagramMode

    var body: some View {
        VStack(spacing: 8) {
            railButton(
                target: .charts,
                symbol: "chart.xyaxis.line",
                helpText: "Current Diagrams (Sparklines & Bars)"
            )
            railButton(
                target: .meters,
                symbol: "gauge.with.dots.needle.33percent",
                helpText: "Metered Diagrams (Radial & VU Gauges)"
            )
            Spacer()
        }
        .padding(.top, 14)
        .padding(.horizontal, 6)
        .frame(width: 48)
        .background(ClearViewTheme.toolbarBackground)
        .overlay(alignment: .trailing) {
            Rectangle().fill(ClearViewTheme.hairline).frame(width: 1)
        }
    }

    private func railButton(target: DiagramMode, symbol: String, helpText: String) -> some View {
        let active = mode == target
        return Button {
            mode = target
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                .frame(width: 34, height: 34)
                .background(active ? ClearViewTheme.selectionFill : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(active ? ClearViewTheme.navyAccent.opacity(0.25) : Color.clear, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}

struct StatusIconView: View {
    let status: HostStatus
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: ClearViewTheme.statusSymbol(status))
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(ClearViewTheme.statusColor(status))
            .accessibilityLabel(status.label)
    }
}

struct OverlayBadgeView: View {
    let kind: OverlayNetworkKind
    var compact: Bool = false

    var body: some View {
        if let text = compact ? kind.shortBadge : kind.displayName {
            Text(text)
                .font(.system(size: compact ? 9 : 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(ClearViewTheme.navyAccent)
                .padding(.horizontal, compact ? 5 : 7)
                .padding(.vertical, 2)
                .background(ClearViewTheme.navySoft)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

struct CapacityBarView: View {
    let percent: Double
    var height: CGFloat = 5
    var elevatedThreshold: Double = 70.0
    var criticalThreshold: Double = 85.0
    var tint: Color? = nil

    private var resolvedTint: Color {
        tint ?? ClearViewTheme.usageColor(
            percent: percent,
            elevatedThreshold: elevatedThreshold,
            criticalThreshold: criticalThreshold
        )
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(ClearViewTheme.hairline)
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(resolvedTint)
                    .frame(width: max(0, min(geo.size.width, geo.size.width * (percent / 100.0))))
            }
        }
        .frame(height: height)
    }
}

/// 240-degree precision radial arc gauge with 2026 OS pressure color alerts.
struct RadialArcMeterView: View {
    let percent: Double?
    var subtitle: String? = nil
    var diameter: CGFloat = 112
    var lineWidth: CGFloat = 9
    var elevatedThreshold: Double = 70.0
    var criticalThreshold: Double = 85.0

    private var clampedFraction: Double {
        guard let percent else { return 0 }
        return min(max(percent / 100.0, 0), 1.0)
    }

    private var activeColor: Color {
        guard let percent else { return ClearViewTheme.secondaryInk }
        return ClearViewTheme.usageColor(
            percent: percent,
            elevatedThreshold: elevatedThreshold,
            criticalThreshold: criticalThreshold
        )
    }

    var body: some View {
        ZStack {
            // 240° track (from 150° to 390° = 0.667 of full circle)
            Circle()
                .trim(from: 0, to: 240.0 / 360.0)
                .stroke(ClearViewTheme.hairline, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(150))

            Circle()
                .trim(from: 0, to: (240.0 / 360.0) * clampedFraction)
                .stroke(activeColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(150))
                .animation(.easeOut(duration: 0.25), value: clampedFraction)

            VStack(spacing: 2) {
                if let percent {
                    Text(diameter >= 100 ? String(format: "%.1f%%", percent) : String(format: "%.0f%%", percent))
                        .font(.system(size: diameter >= 100 ? 20 : 13, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(percent >= elevatedThreshold ? activeColor : ClearViewTheme.primaryInk)
                } else {
                    Text("—")
                        .font(.system(size: diameter >= 100 ? 18 : 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                if let subtitle, diameter >= 100 {
                    Text(subtitle)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            // Text stays inside the ring, never over it.
            .frame(maxWidth: diameter - 2 * lineWidth - 12)
            .offset(y: diameter >= 100 ? 4 : 2)
        }
        .frame(width: diameter, height: diameter * 0.82)
    }
}

/// 10-segment VU meter bar with Navy (1-6) -> Amber (7-8) -> Red (9-10) color grading.
struct SegmentedVUMeterView: View {
    let bytesPerSec: Double?
    /// Reference ceiling for full-scale deflection (default 10 MB/s).
    var fullScaleBytesPerSec: Double = 10 * 1_048_576
    private let segments = 10

    private var litCount: Int {
        guard let bps = bytesPerSec, bps > 0 else { return 0 }
        let ratio = min(max(log10(1 + bps / 1024.0) / log10(1 + fullScaleBytesPerSec / 1024.0), 0), 1.0)
        return max(1, Int((ratio * Double(segments)).rounded()))
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 2)
                    .fill(segmentColor(index: idx))
                    .frame(height: 10)
            }
        }
    }

    private func segmentColor(index: Int) -> Color {
        guard index < litCount else { return ClearViewTheme.hairline }
        if index >= 8 { return ClearViewTheme.statusRed }
        if index >= 6 { return ClearViewTheme.statusAmber }
        return ClearViewTheme.navyAccent
    }
}

struct MiniSparklineView: View {
    let values: [Double]
    var tint: Color = ClearViewTheme.navyAccent

    var body: some View {
        if values.count >= 2 {
            Chart {
                ForEach(Array(values.enumerated()), id: \.offset) { idx, val in
                    AreaMark(
                        x: .value("Sample", idx),
                        y: .value("Value", val)
                    )
                    .foregroundStyle(tint.opacity(0.12))
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("Sample", idx),
                        y: .value("Value", val)
                    )
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .interpolationMethod(.catmullRom)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...max(100, (values.max() ?? 100)))
        } else {
            RoundedRectangle(cornerRadius: 3)
                .fill(ClearViewTheme.hairline.opacity(0.45))
                .overlay(
                    Text("Sampling…")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                )
        }
    }
}

/// Reusable selectable Live toggle + Auto-Refresh dropdown + manual Refresh button.
struct PollingControlsBar: View {
    @Bindable var store: HostMonitorStore
    var onEdit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 6) {
            Button {
                store.isLiveMode.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isLiveMode ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text("Live")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(store.isLiveMode ? ClearViewTheme.statusGreen : ClearViewTheme.secondaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(store.isLiveMode ? ClearViewTheme.statusGreenSoft : ClearViewTheme.controlSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(store.isLiveMode ? ClearViewTheme.statusGreen.opacity(0.35) : ClearViewTheme.hairline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Toggle 2-second realtime polling")

            Menu {
                ForEach(AutoRefreshInterval.allCases) { interval in
                    Button {
                        store.isLiveMode = false
                        store.autoRefreshInterval = interval
                    } label: {
                        if !store.isLiveMode && store.autoRefreshInterval == interval {
                            Label("Auto: \(interval.label)", systemImage: "checkmark")
                        } else {
                            Text("Auto: \(interval.label)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Auto")
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                    Text(store.autoRefreshInterval.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(ClearViewTheme.primaryInk)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(ClearViewTheme.secondaryInk)
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(ClearViewTheme.controlSurface)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Select auto-refresh interval")

            Button {
                store.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ClearViewTheme.primaryInk)
                    .frame(width: 28, height: 26)
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r", modifiers: .command)
            .help("Refresh now (⌘R)")

            if let onEdit {
                Button("Edit", action: onEdit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(ClearViewTheme.primaryButtonFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Overflowable Section Controls (Compact Scrollbar / Max / Min)

enum SectionDisplayMode: String, Equatable {
    case compact   // Default: capped height with visible scrollbar when overflowing
    case expanded  // Max: shows full list without scroll cap
    case minimized // Min: collapses body to section header only
}

struct SectionSizeControls: View {
    @Binding var mode: SectionDisplayMode
    let itemCount: Int
    var compactThreshold: Int = 4

    var body: some View {
        HStack(spacing: 4) {
            if itemCount > compactThreshold || mode == .expanded {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        mode = (mode == .expanded) ? .compact : .expanded
                    }
                } label: {
                    Image(systemName: mode == .expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(mode == .expanded ? ClearViewTheme.navyAccent : ClearViewTheme.secondaryInk)
                        .frame(width: 24, height: 24)
                        .background(mode == .expanded ? ClearViewTheme.navySoft : ClearViewTheme.controlSurface)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(mode == .expanded ? "Compact scrollable list" : "Expand all \(itemCount) items")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    mode = (mode == .minimized) ? .compact : .minimized
                }
            } label: {
                Image(systemName: mode == .minimized ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ClearViewTheme.secondaryInk)
                    .frame(width: 24, height: 24)
                    .background(ClearViewTheme.controlSurface)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(ClearViewTheme.hairline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help(mode == .minimized ? "Expand section" : "Collapse section")
        }
    }
}

struct ShortcutKeycapBadge: View {
    let key: String
    var highlighted: Bool = false

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "command")
                .font(.system(size: 8.5, weight: .bold))
            Text(key)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
        }
        .foregroundStyle(highlighted ? .white : ClearViewTheme.navyAccent)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(highlighted ? ClearViewTheme.navyAccent : ClearViewTheme.controlSurface)
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(highlighted ? ClearViewTheme.navyAccent : ClearViewTheme.hairline, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct OverflowScrollContainer<Content: View>: View {
    let mode: SectionDisplayMode
    let itemCount: Int
    var compactThreshold: Int = 4
    var compactMaxHeight: CGFloat = 210
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch mode {
        case .minimized:
            EmptyView()
        case .expanded:
            content()
        case .compact:
            if itemCount > compactThreshold {
                ScrollView(.vertical) {
                    content()
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: compactMaxHeight)
            } else {
                content()
            }
        }
    }
}
