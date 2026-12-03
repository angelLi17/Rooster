import AppKit

/// Reads and sets the system output volume (0–100) and mute state.
/// Uses AppleScript's Standard Additions, which needs no extra permissions.
enum Audio {
    struct Level: Equatable {
        var volume: Int
        var muted: Bool
    }

    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Rooster audio script failed: \(error)") }
        return result
    }

    /// Current output level. Returns nil if the active output has no software volume
    /// (some HDMI / USB devices report "missing value").
    static func current() -> Level? {
        guard let v = run("output volume of (get volume settings)"),
              v.descriptorType != typeNull,
              v.stringValue != "missing value"
        else { return nil }
        let muted = run("output muted of (get volume settings)")?.booleanValue ?? false
        return Level(volume: Int(v.int32Value), muted: muted)
    }

    static func set(_ volume: Int, muted: Bool = false) {
        let v = max(0, min(100, volume))
        _ = run("set volume output volume \(v) \(muted ? "with" : "without") output muted")
    }

    static func set(_ level: Level) { set(level.volume, muted: level.muted) }
}
