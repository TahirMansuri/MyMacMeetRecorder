#!/bin/bash
# Opens the app on GitHub's Mac, checks that it stays open, and takes a picture.
set -euo pipefail
if [ -z "${GITHUB_ACTIONS:-}" ]; then echo "Only for GitHub's build machine."; exit 1; fi
APP="$1"; OUT="$2"; mkdir -p "$OUT"
picture() { sleep 4; pgrep -x MyMacMeetRecorder >/dev/null || { echo "The app closed by itself."; exit 1; }; screencapture -x "$OUT/$1.png" || true; }
open "$APP"; picture 1-start
osascript -e 'tell application "System Events" to key code 36' || true
picture 2-pressed
sleep 6
osascript -e 'tell application "System Events" to key code 36' || true
picture 3-stopped
ls -l "$HOME/Movies/Meetings" || true
pkill -x MyMacMeetRecorder || true
echo "The app opened and stayed open."
for file in "$OUT"/*.png; do
  sips -Z 1100 -s format jpeg -s formatOptions 45 "$file" --out /tmp/small.jpg >/dev/null
  echo "PICTURE $(basename "$file")"; base64 -i /tmp/small.jpg | tr -d '\n' | fold -w 4000 | sed 's/^/PART /'; echo; echo "PICTURE-END"
done
