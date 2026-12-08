import AppKit
import ClearViewCore
import SwiftUI

public enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum ClearViewTheme {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let best = appearance.bestMatch(from: [.darkAqua, .aqua])
            return best == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
        NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
    }

    // Adaptive Maritime Palette (Light: fog gray × deep navy | Dark: night hull × ice blue)
    public static let canvasBackground = adaptive(
        light: rgb(255, 255, 255),
        dark: rgb(17, 22, 29)          // #11161D
    )
    public static let sidebarBackground = adaptive(
        light: rgb(244, 246, 248),     // #F4F6F8
        dark: rgb(22, 29, 38)          // #161D26
    )
    public static let toolbarBackground = adaptive(
        light: rgb(250, 251, 253),     // #FAFBFD
        dark: rgb(20, 27, 36)          // #141B24
    )
    public static let controlSurface = adaptive(
        light: rgb(255, 255, 255),
        dark: rgb(26, 34, 46)          // #1A222E
    )
    public static let hairline = adaptive(
        light: rgb(226, 231, 236),     // #E2E7EC
        dark: rgb(36, 47, 61)          // #242F3D
    )
    public static let primaryInk = adaptive(
        light: rgb(17, 24, 39),        // #111827
        dark: rgb(230, 237, 245)       // #E6EDF5
    )
    public static let secondaryInk = adaptive(
        light: rgb(82, 96, 113),       // #526071
        dark: rgb(139, 155, 176)       // #8B9BB0
    )
    /// Hints that sit beside a value, such as a guessed service or a "ctr" tag.
    public static let tertiaryInk = adaptive(
        light: rgb(124, 138, 156),     // #7C8A9C
        dark: rgb(107, 123, 144)       // #6B7B90
    )
    public static let navyAccent = adaptive(
        light: rgb(30, 58, 95),        // #1E3A5F
        dark: rgb(96, 165, 250)        // #60A5FA
    )
    public static let primaryButtonFill = adaptive(
        light: rgb(30, 58, 95),        // #1E3A5F
        dark: rgb(37, 99, 235)         // #2563EB
    )
    public static let navySoft = adaptive(
        light: rgb(235, 241, 246),     // #EBF1F6
        dark: rgb(96, 165, 250, 0.14)
    )
    public static let selectionFill = adaptive(
        light: rgb(228, 236, 243),     // #E4ECF3
        dark: rgb(31, 45, 62)          // #1F2D3E
    )

    // Semantic status colors (always paired with SF Symbols + text)
    public static let statusGreen = adaptive(
        light: rgb(21, 128, 61),       // #15803D
        dark: rgb(74, 222, 128)        // #4ADE80
    )
    public static let statusGreenSoft = adaptive(
        light: rgb(236, 253, 243),     // #ECFDF3
        dark: rgb(34, 197, 94, 0.14)
    )
    public static let statusAmber = adaptive(
        light: rgb(180, 83, 9),        // #B45309
        dark: rgb(245, 158, 11)        // #F59E0B
    )
    public static let statusAmberSoft = adaptive(
        light: rgb(255, 251, 235),     // #FFFBEB
        dark: rgb(245, 158, 11, 0.14)
    )
    public static let statusRed = adaptive(
        light: rgb(185, 28, 28),       // #B91C1C
        dark: rgb(248, 113, 113)       // #F87171
    )
    public static let statusRedSoft = adaptive(
        light: rgb(254, 242, 242),     // #FEF2F2
        dark: rgb(248, 113, 113, 0.14)
    )

    public static func statusColor(_ status: HostStatus) -> Color {
        switch status {
        case .online: return statusGreen
        case .degraded, .overlayUnreachable: return statusAmber
        case .offline, .authError: return statusRed
        case .connecting: return secondaryInk
        }
    }

    public static func statusSymbol(_ status: HostStatus) -> String {
        switch status {
        case .online: return "checkmark.circle.fill"
        case .degraded: return "exclamationmark.triangle.fill"
        case .overlayUnreachable: return "network.slash"
        case .offline: return "xmark.circle.fill"
        case .authError: return "key.slash.fill"
        case .connecting: return "ellipsis.circle"
        }
    }

    /// 2026 OS resource pressure color scale (Apple Activity Monitor / SRE saturation semantics):
    /// - `< elevatedThreshold` (default 70%): nominal (navy / ice-blue)
    /// - `elevatedThreshold ..< criticalThreshold` (70–84%): amber (elevated pressure)
    /// - `>= criticalThreshold` (85%+ disk, 90%+ CPU/RAM): signal red (critical / saturation)
    public static func usageColor(
        percent: Double,
        elevatedThreshold: Double = 70.0,
        criticalThreshold: Double = 85.0
    ) -> Color {
        if percent >= criticalThreshold { return statusRed }
        if percent >= elevatedThreshold { return statusAmber }
        return navyAccent
    }
}

public enum ClearViewFormat {
    public static func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        let gb = Double(value) / 1_073_741_824.0
        if gb >= 1.0 { return String(format: "%.1f GB", gb) }
        let mb = Double(value) / 1_048_576.0
        if mb >= 1.0 { return String(format: "%.0f MB", mb) }
        let kb = Double(value) / 1024.0
        return String(format: "%.0f KB", kb)
    }

    /// "6.2 / 10.7 GB": one unit, written once (the unit of the total), short enough for a gauge.
    public static func usedOfTotal(_ used: UInt64, _ total: UInt64) -> String {
        let units: [(Double, String)] = [(1_099_511_627_776, "TB"), (1_073_741_824, "GB"), (1_048_576, "MB")]
        let (size, name) = units.first { Double(total) >= $0.0 } ?? (1024, "KB")
        let format = { (v: UInt64) in String(format: Double(v) / size >= 100 ? "%.0f" : "%.1f", Double(v) / size) }
        return "\(format(used)) / \(format(total)) \(name)"
    }

    public static func rate(_ bytesPerSec: Double?) -> String {
        guard let bps = bytesPerSec else { return "Sampling…" }
        if bps >= 1_048_576 { return String(format: "%.1f MB/s", bps / 1_048_576.0) }
        if bps >= 1024 { return String(format: "%.0f KB/s", bps / 1024.0) }
        return String(format: "%.0f B/s", bps)
    }

    public static func percent(_ value: Double?, decimals: Int = 1) -> String {
        guard let value else { return "Sampling…" }
        return String(format: "%.\(decimals)f%%", value)
    }

    /// "42%", or "—" when the server sent a value that is not a usable number.
    public static func wholePercent(_ value: Double) -> String {
        SafeNumbers.wholeNumber(value).map { "\($0)%" } ?? "—"
    }

    public static func uptime(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds >= 0, let whole = SafeNumbers.wholeNumber(seconds) else { return "—" }
        let totalMinutes = whole / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let mins = totalMinutes % 60
        if days > 0 { return "Up \(days)d \(hours)h" }
        if hours > 0 { return "Up \(hours)h \(mins)m" }
        return "Up \(mins)m"
    }
}
