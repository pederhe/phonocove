#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir="$(mktemp -d "${TMPDIR:-/tmp}/phonocove-recommendations.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
swiftc -swift-version 5 -O Sources/Playback/Recommendation{CLI,Plan}.swift Sources/App/{MusicBridge,MetadataProtocol,DiscoveryProtocol}.swift Tests/Recommendations/main.swift -o "$dir/verify"
"$dir/verify"
