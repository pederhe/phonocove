#!/bin/bash
# Standalone simulation only. Do not link the production Core Audio backend.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-playback.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
clang -std=gnu11 -O2 -Wall -Werror -c Tests/DoPPlayback/FakeBackend.c -o "$scratch/fake.o"
swiftc -D PHONOCOVE_CLI Sources/App/Localization.swift -swift-version 5 -O -import-objc-header Tests/DoPPlayback/FakeBackend.h \
    Sources/Audio/Audio.swift Sources/Audio/VULevels.swift Sources/Audio/DoP.swift Sources/Audio/Extra.swift Tests/DoPPlayback/main.swift \
    "$scratch/fake.o" -o "$scratch/verify"
"$scratch/verify" "$scratch"
