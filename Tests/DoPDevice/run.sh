#!/bin/bash
# With no arguments, only inspect the Core Audio device. Never accepts music files.
set -euo pipefail
cd "$(dirname "$0")/../.."
testdir="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-dop-device.XXXXXXXX")"
trap 'rm -rf "$testdir"' EXIT
clang -std=gnu11 -O3 -c Sources/Audio/Audio.c -o "$testdir/audio.o"
swiftc -D PHONOCOVE_CLI Sources/App/Localization.swift -O -swift-version 5 -import-objc-header Sources/Audio/Audio.h Sources/Audio/{Audio,Extra,DoP,VULevels}.swift Sources/Library/{Library,NAS}.swift \
  Tests/DoPDevice/main.swift "$testdir/audio.o" -framework AudioToolbox -framework AudioUnit \
  -framework CoreAudio -framework NetFS -o "$testdir/verify"
"$testdir/verify" "$testdir" "$@"
