import Foundation

// Each pipeline stage is timed separately with ContinuousClock; this converts a Duration to
// milliseconds for logging. (brief section 5)
enum Timing {
    static func ms(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1_000_000_000_000_000
    }
}

enum ThermalState {
    // Thermal throttling is real and long runs slow down, so the state is logged on every
    // row. (brief section 8)
    static func current() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}
