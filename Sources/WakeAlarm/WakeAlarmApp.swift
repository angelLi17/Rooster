import AppKit
import SwiftUI

@main
struct WakeAlarmApp: App {
    @StateObject private var manager = AlarmManager.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(manager: manager)
        } label: {
            Image(systemName: manager.isRinging ? "alarm.waves.left.and.right.fill"
                                                : (manager.isArmed ? "alarm.fill" : "alarm"))
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuContent: View {
    @ObservedObject var manager: AlarmManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("WakeAlarm").font(.headline)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { manager.isArmed },
                    set: { $0 ? manager.arm() : manager.disarm() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }

            DatePicker("Time", selection: $manager.alarmTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.field)
                .disabled(manager.isArmed)

            Toggle("Repeat every day", isOn: $manager.repeatDaily)

            Toggle(isOn: $manager.lidClosedMode) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ring with lid closed")
                    Text("Keeps the Mac awake (screen off) until the alarm. Plug in overnight.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(manager.isArmed)

            Picker("Sound", selection: $manager.soundName) {
                ForEach(AlarmManager.systemSounds, id: \.self) { Text($0).tag($0) }
            }
            AlarmVolumeSection(manager: manager)

            if !manager.statusMessage.isEmpty {
                Text(manager.statusMessage).font(.caption).foregroundStyle(.secondary)
            }
            if !manager.privilegesOK {
                Label("Setup not finished: run scripts/install.sh so the app can schedule wakes.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                Button("Re-check") { manager.refreshPrivileges() }.font(.caption)
            }

            Divider()
            Button("Quit WakeAlarm") { NSApp.terminate(nil) }
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// Alarm volume: the level the fade climbs to, independent of your everyday volume.
struct AlarmVolumeSection: View {
    @ObservedObject var manager: AlarmManager

    private var startPercent: Int { Int(min(manager.volume, max(10, (manager.volume * 0.3).rounded()))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Alarm volume")
                Spacer()
                Text("\(Int(manager.volume))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $manager.volume, in: 10...100, step: 5)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            HStack {
                Text("Fades in from \(startPercent)% to \(Int(manager.volume))% over 30 s")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    manager.previewVolume()
                } label: {
                    Label("Preview", systemImage: "play.fill")
                }
                .controlSize(.small)
                .help("Plays the sound once at the alarm volume, then restores your volume")
            }
            Toggle("Put my volume back after the alarm", isOn: $manager.restoreVolume)
                .font(.callout)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}

/// Full-screen-ish window shown while ringing, above everything including the lock screen level.
@MainActor
enum AlarmWindow {
    private static var window: NSWindow?

    static func show(manager: AlarmManager) {
        close()
        let view = RingingView(manager: manager)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Alarm"
        w.contentView = NSHostingView(rootView: view)
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    static func close() {
        window?.close()
        window = nil
    }
}

struct RingingView: View {
    @ObservedObject var manager: AlarmManager
    var body: some View {
        VStack(spacing: 16) {
            Text(Date.now, style: .time).font(.system(size: 48, weight: .semibold, design: .rounded))
            HStack(spacing: 12) {
                Button("Snooze 9 min") { manager.snooze() }
                    .controlSize(.large)
                Button("Stop") { manager.stop() }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
    }
}
