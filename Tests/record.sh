#!/bin/bash
# Makes short recordings on GitHub's Mac while it plays speech, and checks the files.
set -euo pipefail
if [ -z "${GITHUB_ACTIONS:-}" ]; then echo "Only for GitHub's build machine."; exit 1; fi
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
xcrun swiftc -swift-version 5 -suppress-warnings -target "$(uname -m)-apple-macos15.0" \
  Sources/Mixer.swift Sources/VideoEncoder.swift Sources/Recorder.swift Tests/record.swift -o "$T/record"
system_profiler SPAudioDataType | head -30 || true
say -o "$T/speech.aiff" "This is the other person in the meeting. We are checking that every word is recorded in time."
BAD=0
make() { (sleep 3; afplay "$T/speech.aiff") & SOUND=$!; "$T/record" record "$@" || BAD=1; wait $SOUND || true; }
look() { "$T/record" check "$1" || BAD=1; }
make "$T/hevc.mp4" 14 hevc; look "$T/hevc.mp4"
make "$T/h264.mp4" 6 h264; look "$T/h264.mp4"
BEFORE=$BAD; make "$T/killed.mp4" 14 hevc die; BAD=${BEFORE:-0}; look "$T/killed.mp4"
# The worst case for the size: a screen where a lot keeps moving.
xcrun swiftc -swift-version 5 -suppress-warnings Tests/motion.swift -o "$T/motion"
"$T/motion" & MOTION=$!
sleep 3
for quality in small medium better; do
  QUALITY=$quality make "$T/moving-$quality.mp4" 40 hevc; look "$T/moving-$quality.mp4"
done
QUALITY=small make "$T/moving-small-h264.mp4" 40 h264; look "$T/moving-small-h264.mp4"
kill $MOTION || true
exit "$BAD"
