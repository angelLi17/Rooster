import Foundation
import IOKit.pwr_mgt

/// Thin wrappers around pmset (via a narrow passwordless sudo rule installed by
/// scripts/install.sh) and IOKit power assertions.
enum Power {
    private static let pmset = "/usr/bin/pmset"

    /// pmset wants "MM/dd/yy HH:mm:ss" in local time.
    static func pmsetDateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM/dd/yy HH:mm:ss"
        return f.string(from: date)
    }

    @discardableResult
    private static func sudoPmset(_ args: [String]) -> (ok: Bool, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", pmset] + args   // -n: never prompt; fail if the rule is missing
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return (false, error.localizedDescription)
        }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus == 0, out)
    }

    /// Hardware wake event. Wakes a sleeping Mac with the lid OPEN.
    static func scheduleWake(at date: Date) -> Bool {
        sudoPmset(["schedule", "wake", pmsetDateString(date)]).ok
    }

    static func cancelWake(at date: Date) {
        sudoPmset(["schedule", "cancel", "wake", pmsetDateString(date)])
    }

    /// Stops the Mac from sleeping at all — including when the lid is closed.
    /// This is the only reliable way to sound an alarm through a closed lid.
    @discardableResult
    static func setSleepDisabled(_ disabled: Bool) -> Bool {
        sudoPmset(["-a", "disablesleep", disabled ? "1" : "0"]).ok
    }

    /// True if install.sh has put the sudo rule in place. (We can't use `sudo -l` to check:
    /// macOS asks for a password to *list* rules unless every rule is passwordless, so that
    /// check failed even when the rule worked.) Real success is confirmed when we schedule.
    static func hasPrivileges() -> Bool {
        FileManager.default.fileExists(atPath: "/etc/sudoers.d/wakealarm")
    }

    // MARK: - Power assertions

    private static var idleAssertion: IOPMAssertionID = 0

    /// Prevents idle sleep (display may still turn off). Does NOT survive a lid close
    /// on its own — that's what setSleepDisabled is for.
    static func holdAwake(_ hold: Bool, reason: String = "WakeAlarm is waiting to ring") {
        if hold, idleAssertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &idleAssertion)
        } else if !hold, idleAssertion != 0 {
            IOPMAssertionRelease(idleAssertion)
            idleAssertion = 0
        }
    }

    /// Turns a "dark wake" (e.g. a maintenance wake) into a full wake with the display on.
    static func declareUserActivity() {
        var id: IOPMAssertionID = 0
        IOPMAssertionDeclareUserActivity("WakeAlarm alarm" as CFString, kIOPMUserActiveLocal, &id)
    }
}
