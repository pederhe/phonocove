#!/bin/bash
# On an idle DX5 II only. Data consists entirely of digital zeros and
# volume is zero in the application. Does not set default output or volume.
set -euo pipefail
cd "$(dirname "$0")/../.."
testdir="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-audio.XXXXXXXX")"
trap 'rm -rf "$testdir"' EXIT
python3 - "$testdir" <<'PYTHON'
import os,sys,wave
for rate, width in [(44100,2),(96000,3)]:
    with wave.open(os.path.join(sys.argv[1], f"{rate}.wav"), 'wb') as f:
        f.setnchannels(2)
        f.setsampwidth(width)
        f.setframerate(rate)
        f.writeframes(bytes(width*2*rate*2))
PYTHON
afconvert -f flac -d flac "$testdir/44100.wav" "$testdir/44100.flac"
clang -O3 -std=gnu11 -c Sources/Audio/Audio.c -o "$testdir/audio.o"
swiftc -D PHONOCOVE_CLI Sources/App/Localization.swift -swift-version 5 -import-objc-header Sources/Audio/Audio.h Sources/Audio/{Audio,Extra,DoP,VULevels}.swift Sources/Library/{Library,NAS}.swift \
    Tests/Audio/main.swift "$testdir/audio.o" -framework AudioToolbox -framework AudioUnit \
    -framework CoreAudio -framework NetFS -o "$testdir/verify"
"$testdir/verify" "$testdir"
