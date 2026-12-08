import Foundation

/// Arithmetic on numbers a server sent. A server can send any value (NaN, 1e300, counters near `UInt64.max`),
/// and Swift traps on a conversion or sum that does not fit, so the app does that arithmetic only through here.
public enum SafeNumbers {
    /// The value rounded to a whole number, or nil when it is not finite or does not fit in an `Int`.
    public static func wholeNumber(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        let rounded = value.rounded()
        guard rounded >= -9_223_372_036_854_775_808.0, rounded < 9_223_372_036_854_775_808.0 else { return nil }
        return Int(rounded)
    }

    /// The sum of byte counts, stopping at `UInt64.max` instead of overflowing.
    public static func sum<S: Sequence>(_ values: S) -> UInt64 where S.Element == UInt64 {
        values.reduce(0) { total, next in
            let (result, overflow) = total.addingReportingOverflow(next)
            return overflow ? .max : result
        }
    }
}
