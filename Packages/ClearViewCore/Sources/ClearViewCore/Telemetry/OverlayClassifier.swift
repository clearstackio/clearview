import Foundation

public enum OverlayClassifier {
    /// Classifies a host address or DNS name into Tailscale, Defined/Nebula, or standard.
    /// - Defined Networking / Nebula: `*.defined.net` or `*.nebula`
    /// - Tailscale: `*.ts.net`, `*.tailscale.net`, or RFC 6598 CGNAT `100.64.0.0/10`
    public static func classify(host: String) -> OverlayNetworkKind {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix(".defined.net") || lower.hasSuffix(".nebula") {
            return .defined
        }
        if lower.hasSuffix(".ts.net") || lower.hasSuffix(".tailscale.net") {
            return .tailscale
        }
        if let octets = parseIPv4(lower) {
            if octets[0] == 100 && octets[1] >= 64 && octets[1] <= 127 {
                return .tailscale
            }
        }
        return .standard
    }

    public static func isOverlayHost(_ host: String) -> Bool {
        classify(host: host) != .standard
    }

    private static func parseIPv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for p in parts {
            guard let val = Int(p), val >= 0, val <= 255 else { return nil }
            octets.append(val)
        }
        return octets
    }
}
