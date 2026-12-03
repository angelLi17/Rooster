import AppKit
import Foundation

@MainActor
final class AlarmManager: ObservableObject {
    static let shared = AlarmManager()

    // Settings (persisted)
    @Published var alarmTime: Date { didSet { save() } }
    @Published var repeatDaily: Bool { didSet { save() } }
    @Published var lidClosedMode: Bool { didSet { save() } }
    @Published var soundName: String { didSet { save() } }
    @Published var volume: Double { didSet { save() } }   // alarm volume the user picks, 10...100
    @Published var restoreVolume: Bool { didSet { save() } }

    // State
    @Published private(set) var isArmed = false
    @Published private(set) var isRinging = false
    @Published private(set) var nextFire: Date?
    @Published private(set) var statusMessage = ""
    @Published private(set) var privilegesOK = Power.hasPrivileges()

    /// Wake the hardware this long before the alarm so the app is running when it fires.
    private let wakeLead: TimeInterval = 120
    private let snoozeLength: TimeInterval = 9 * 60

    private var scheduledWake: Date?
    private var ticker: Timer?
    private var sound: NSSound?
    private var rampTimer: Timer?
    private var rampLevel: Double = 0
    /// True once the output has been unmuted and set for this alarm (at the pre-alarm wake).
    private var audioPrepared = false
    /// The user's own volume from before the alarm touched it, restored after Stop.
    private var savedLevel: Audio.Level?
    private var previewBefore: Audio.Level?
    private var previewTimer: Timer?

    /// Fade starts here and climbs to `volume` over about 30 seconds.
    private var fadeStartLevel: Double { min(volume, max(10, (volume * 0.3).rounded())) }
    private let fadeDuration: TimeInterval = 30
    private let fadeTick: TimeInterval = 1
    private let defaults = UserDefaults.standard

    static let systemSounds: [String] = {
        let dir = "/System/Library/Sounds"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".aiff") }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }()

    private init() {
        let d = UserDefaults.standard
        let cal = Calendar.current
        let defaultTime = cal.date(bySettingHour: 7, minute: 30, second: 0, of: Date()) ?? Date()
        alarmTime = (d.object(forKey: "alarmTime") as? Date) ?? defaultTime
        repeatDaily = d.object(forKey: "repeatDaily") as? Bool ?? false
        lidClosedMode = d.object(forKey: "lidClosedMode") as? Bool ?? true
        soundName = d.string(forKey: "soundName") ?? "Glass"
        volume = d.object(forKey: "volume") as? Double ?? 75
        restoreVolume = d.object(forKey: "restoreVolume") as? Bool ?? true

        // If we crashed or were force-quit while sleep was disabled, put it back.
        if d.bool(forKey: "sleepDisabledByUs") {
            Power.setSleepDisabled(false)
            d.set(false, forKey: "sleepDisabledByUs")
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleWake() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { _ in
            // Runs synchronously at quit; never leave the Mac unable to sleep.
            Power.holdAwake(false)
            if UserDefaults.standard.bool(forKey: "sleepDisabledByUs") {
                Power.setSleepDisabled(false)
                UserDefaults.standard.set(false, forKey: "sleepDisabledByUs")
            }
        }

        if d.bool(forKey: "armed") { arm() }
    }

    private func save() {
        defaults.set(alarmTime, forKey: "alarmTime")
        defaults.set(repeatDaily, forKey: "repeatDaily")
        defaults.set(lidClosedMode, forKey: "lidClosedMode")
        defaults.set(soundName, forKey: "soundName")
        defaults.set(volume, forKey: "volume")
        defaults.set(restoreVolume, forKey: "restoreVolume")
    }

    // MARK: - Arming

    /// Next occurrence of the chosen hour:minute, strictly in the future.
    private func nextOccurrence(after now: Date = Date()) -> Date {
        let cal = Calendar.current
        let hm = cal.dateComponents([.hour, .minute], from: alarmTime)
        return cal.nextDate(after: now, matching: DateComponents(hour: hm.hour, minute: hm.minute, second: 0),
                            matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
    }

    func arm() {
        privilegesOK = Power.hasPrivileges()
        schedule(fireAt: nextOccurrence())
        defaults.set(true, forKey: "armed")
    }

    func disarm() {
        stopRinging(rearm: false)
        restoreUserVolume()
        clearSchedule()
        teardownPower()
        isArmed = false
        nextFire = nil
        statusMessage = "Alarm off"
        defaults.set(false, forKey: "armed")
    }

    private func schedule(fireAt fire: Date) {
        clearSchedule()
        nextFire = fire
        isArmed = true
        audioPrepared = false
        var notes: [String] = []

        // 1) Hardware wake event — covers "asleep with the lid open".
        let wakeAt = max(fire.addingTimeInterval(-wakeLead), Date().addingTimeInterval(30))
        // Always try, and let the real result decide whether setup is working.
        if Power.scheduleWake(at: wakeAt) {
            scheduledWake = wakeAt
            privilegesOK = true
        } else {
            privilegesOK = false
            notes.append("couldn't schedule hardware wake — run install.sh")
        }

        // 2) Lid-closed mode — keep the machine from sleeping at all until the alarm is dismissed.
        if lidClosedMode {
            if Power.setSleepDisabled(true) {
                defaults.set(true, forKey: "sleepDisabledByUs")
            } else {
                notes.append("lid-closed mode needs install.sh")
            }
            Power.holdAwake(true)
        }

        startTicker()
        let f = DateFormatter()
        f.dateStyle = .short; f.timeStyle = .short
        statusMessage = "Rings \(f.string(from: fire))" + (notes.isEmpty ? "" : " · " + notes.joined(separator: "; "))
    }

    private func clearSchedule() {
        if let w = scheduledWake { Power.cancelWake(at: w) }
        scheduledWake = nil
        ticker?.invalidate(); ticker = nil
    }

    private func teardownPower() {
        Power.holdAwake(false)
        if defaults.bool(forKey: "sleepDisabledByUs") {
            Power.setSleepDisabled(false)
            defaults.set(false, forKey: "sleepDisabledByUs")
        }
    }

    // MARK: - Firing

    private func startTicker() {
        ticker?.invalidate()
        // Timers don't advance during sleep, so we compare wall-clock time on every tick
        // and again on wake, rather than counting down.
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkFire() }
        }
        ticker?.tolerance = 0.2
    }

    private func handleWake() {
        guard isArmed, let fire = nextFire else { return }
        // This is the pre-alarm hardware wake (or any wake close to alarm time).
        if fire.timeIntervalSinceNow < wakeLead + 60 {
            Power.declareUserActivity()   // turn a brief/dark wake into a full wake
            Power.holdAwake(true)         // and stay up until the alarm
            prepareAudio()                // unmute + set the starting volume now
        }
        checkFire()
    }

    private func checkFire() {
        guard isArmed, !isRinging, let fire = nextFire else { return }
        // Lid-closed mode never sleeps, so there's no wake event: prep audio on the clock instead.
        if !audioPrepared, fire.timeIntervalSinceNow <= wakeLead {
            prepareAudio()
        }
        guard Date() >= fire else { return }
        // If we slept straight through and woke late, still ring — a late alarm beats a silent one.
        if Date().timeIntervalSince(fire) > 15 * 60 {
            statusMessage = "Mac was asleep at alarm time — ringing late"
        }
        ring()
    }

    // MARK: - Audio

    /// Runs ~2 minutes before the alarm: remembers the user's own volume, unmutes,
    /// and sets the output to where the fade will start.
    private func prepareAudio() {
        cancelPreview()
        if savedLevel == nil { savedLevel = Audio.current() }
        Audio.set(Int(fadeStartLevel), muted: false)
        audioPrepared = true
    }

    private func restoreUserVolume() {
        if restoreVolume, let saved = savedLevel { Audio.set(saved) }
        savedLevel = nil
        audioPrepared = false
    }

    private func ring() {
        isRinging = true
        Power.declareUserActivity()
        Power.holdAwake(true)

        // Re-apply in case the output device or volume changed since the pre-alarm wake.
        prepareAudio()
        let s = NSSound(contentsOfFile: "/System/Library/Sounds/\(soundName).aiff", byReference: true)
            ?? NSSound(named: "Glass")
        s?.loops = true
        s?.play()
        sound = s

        // Fade from fadeStartLevel up to the user's chosen volume over fadeDuration.
        rampLevel = fadeStartLevel
        rampTimer?.invalidate()
        rampTimer = Timer.scheduledTimer(withTimeInterval: fadeTick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.stepRamp() }
        }

        AlarmWindow.show(manager: self)
    }

    private func stepRamp() {
        guard isRinging else { rampTimer?.invalidate(); rampTimer = nil; return }
        let step = max(1, (volume - fadeStartLevel) / (fadeDuration / fadeTick))
        rampLevel = min(volume, rampLevel + step)
        Audio.set(Int(rampLevel.rounded()), muted: false)   // also undoes a mid-alarm mute
        if rampLevel >= volume { rampTimer?.invalidate(); rampTimer = nil }
    }

    func snooze() {
        stopRinging(rearm: false)
        // Keep the user's saved volume; the next ring fades in again from the start level.
        audioPrepared = false
        schedule(fireAt: Date().addingTimeInterval(snoozeLength))
    }

    func stop() {
        stopRinging(rearm: true)
        restoreUserVolume()
    }

    private func stopRinging(rearm: Bool) {
        guard isRinging else { return }
        isRinging = false
        sound?.stop(); sound = nil
        rampTimer?.invalidate(); rampTimer = nil
        AlarmWindow.close()

        if rearm && repeatDaily {
            schedule(fireAt: nextOccurrence())
        } else if rearm {
            clearSchedule()
            teardownPower()
            isArmed = false
            nextFire = nil
            statusMessage = "Alarm off"
            defaults.set(false, forKey: "armed")
        }
    }

    /// Plays the chosen sound once at exactly the chosen alarm volume, then puts the
    /// user's volume back.
    func previewVolume() {
        guard !isRinging else { return }
        cancelPreview()
        previewBefore = Audio.current()
        Audio.set(Int(volume), muted: false)
        let s = NSSound(contentsOfFile: "/System/Library/Sounds/\(soundName).aiff", byReference: true)
        s?.play()
        previewTimer = Timer.scheduledTimer(withTimeInterval: (s?.duration ?? 1) + 0.4, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.cancelPreview() }
        }
    }

    /// Ends a preview (if one is running) and puts the user's volume back.
    private func cancelPreview() {
        previewTimer?.invalidate(); previewTimer = nil
        if let before = previewBefore {
            Audio.set(before)
            previewBefore = nil
        }
    }

    func refreshPrivileges() { privilegesOK = Power.hasPrivileges() }
}
