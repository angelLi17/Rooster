# WakeAlarm

A menu-bar alarm for macOS that actually rings overnight, including with the lid closed.

## Why the built-in Clock alarm fails

macOS suspends apps when the Mac sleeps, so the Clock app's alarm only makes noise if the
Mac is awake. Closing the lid forces sleep (unless you're in clamshell mode with an external
display), and it overrides ordinary "stay awake" requests from apps.

## How WakeAlarm works around it

| Situation | What WakeAlarm does |
|---|---|
| Lid open, Mac asleep | Schedules a hardware wake (`pmset schedule wake`) 2 minutes before the alarm, promotes it to a full wake, holds the Mac awake, then rings. |
| Lid closed | **Ring with lid closed** mode runs `pmset -a disablesleep 1` when you arm the alarm, so the Mac never sleeps (screen still turns off). It rings through the internal speakers, then restores normal sleep when you hit Stop. |
| Volume muted or low | At the pre-alarm wake (2 min early) it remembers your volume, unmutes, and sets a quiet starting level. When the alarm rings it fades up to the **Alarm volume** you picked over 30 s. After you press Stop it puts your own volume back (you can turn that off). |
| Mac slept through anyway | Rings as soon as it wakes and says it's late, rather than staying silent. |

A scheduled wake can't reliably wake a MacBook whose lid is closed. That's why lid-closed mode
keeps the Mac awake instead of trying to wake it.

## Install

Requirements: macOS 13 or later, and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
cd WakeAlarm
chmod +x scripts/*.sh
./scripts/install.sh
```

The script builds the app, copies it to /Applications, and installs a small sudo rule
(`/etc/sudoers.d/wakealarm`). The rule lets your user run **only** the four pmset commands
listed in the script without a password. Without it the app still runs, but it can't schedule
wakes or use lid-closed mode.

Add WakeAlarm to **System Settings > General > Login Items** so it's always running.

## Use

Click the alarm icon in the menu bar, pick a time and sound, set **Alarm volume** (use **Preview** to hear it at that level, after which your normal volume comes back), then flip the switch on.

- **Plug in overnight** when using lid-closed mode, because an awake Mac with the screen off
  still uses battery.
- Audio goes to whatever output is active. If headphones or a Bluetooth speaker are connected,
  that's where it will play.
- Quitting the app (or a crash, on the next launch) restores normal sleep automatically. If you
  ever need to fix it by hand, run `sudo pmset -a disablesleep 0`.

## Test it before trusting it

1. Set an alarm 5 minutes out with lid-closed mode on, close the lid, and wait.
2. Set one 5 minutes out with lid-closed mode **off**, put the Mac to sleep with the lid open
   (Apple menu > Sleep), and wait.
3. Check `pmset -g sched` while armed. You should see the wake event listed.

## Uninstall

```bash
./scripts/uninstall.sh
```

## Files

- `Sources/WakeAlarm/WakeAlarmApp.swift`: menu-bar UI and the ringing window
- `Sources/WakeAlarm/AlarmManager.swift`: scheduling, wake handling, sound and volume ramp
- `Sources/WakeAlarm/Power.swift`: pmset calls and IOKit power assertions
- `Sources/WakeAlarm/Audio.swift`: reading and setting system volume and mute
