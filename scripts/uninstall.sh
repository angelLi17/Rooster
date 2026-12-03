#!/bin/bash
set -euo pipefail
osascript -e 'quit app "WakeAlarm"' 2>/dev/null || true
sudo /usr/bin/pmset -a disablesleep 0
rm -rf /Applications/WakeAlarm.app
sudo rm -f /etc/sudoers.d/wakealarm
echo "WakeAlarm removed. (Check leftover wake events with: pmset -g sched)"
