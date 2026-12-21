#!/bin/bash
# Off-screen app integration test. Passing "silent" also uses an idle DX5 II.
set -euo pipefail
unset SILENT_TEST DOP_INDEX
cd "$(dirname "$0")/../.."
mkdir -p "$PWD/.build/tests"
tmp=$(mktemp -d "$PWD/.build/tests/bench.XXXXXXXX")
product=$(mktemp -d "$tmp/.product.XXXXXXXX")
bundle="$product/.test.noindex/PhonoCove.app"
cleanup_bench_product() {
    # Running AppKit registers even a bundle excluded from Spotlight indexing.
    local registrar=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    if [[ -d "$bundle" && -x "$registrar" ]]; then
        "$registrar" -u "$bundle" >/dev/null 2>&1 || true
    fi
    rm -rf "$product"
}
trap cleanup_bench_product EXIT
BUILD_DIR="$product" ./build.sh test
app="$bundle/Contents/MacOS/phonocove"
export PHONOCOVE_TEST="$tmp/screenshots"
export PHONOCOVE_HOME="$tmp/testUI"
# Switch languages on the same fixture to verify that IDs and paths remain stable.
PHONOCOVE_EXPECT_LANGUAGE=zh-Hans "$app" -AppleLanguages '(zh-Hans)'
PHONOCOVE_EXPECT_LANGUAGE=en RESTORE=1 "$app" -AppleLanguages '(fr-FR,zh-Hans)'
PHONOCOVE_EXPECT_LANGUAGE=en CHECK_SMART=1 "$app" -AppleLanguages '(en)'
PHONOCOVE_HOME="$tmp/en" PHONOCOVE_TEST="$tmp/screenshots/en" PHONOCOVE_EXPECT_LANGUAGE=en "$app" -AppleLanguages '(en)'
mkdir -p "$tmp/fixtures"
python3 - "$tmp/fixtures/audio.wav" <<'PYTHON'
import math, struct, sys, wave
with wave.open(sys.argv[1], 'wb') as out:
    out.setparams((2,2,44100,0,'NONE',''))
    out.writeframes(b''.join(struct.pack('<hh',round(16384*math.sin(2*math.pi*997*i/44100)),
                                      round(16384*math.cos(2*math.pi*997*i/44100))) for i in range(3*44100)))
PYTHON
afconvert -f flac -d flac "$tmp/fixtures/audio.wav" "$tmp/fixtures/audio.flac"
afconvert -f m4af -d alac "$tmp/fixtures/audio.wav" "$tmp/fixtures/audio.m4a"
for lang in en zh-Hans; do
    PHONOCOVE_HOME="$tmp/fidelity-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_FIDELITY="$tmp/fixtures" "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/import-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_IMPORT_TIP=1 "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/settings-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_SETTINGS=1 "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/vu-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_VU=1 "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/lucky-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_LUCKY=1 "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/categories-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" CHECK_CATEGORIES=1 "$app" -AppleLanguages "($lang)"
    PHONOCOVE_HOME="$tmp/dop-$lang" PHONOCOVE_TEST="$tmp/screenshots/$lang" PHONOCOVE_EXPECT_LANGUAGE="$lang" DOP_UI=1 "$app" -AppleLanguages "($lang)"
done
PHONOCOVE_HOME="$tmp/backup" CHECK_BACKUP=1 "$app"
fixture="$tmp/1985 - fixture"
mkdir -p "$fixture"
python3 - "$fixture" <<'PYTHON'
import sys,math,struct,wave,shutil
path=sys.argv[1]+'/音频 #1.wav'
with wave.open(path,'wb') as f:
    f.setparams((2,2,48000,0,'NONE',''))
    f.writeframes(b''.join(struct.pack('<h',round(3276.8*math.sin(2*math.pi*i/48)))*2 for i in range(96000)))
shutil.copy(path,sys.argv[1]+'/副本 2.wav')
PYTHON
PHONOCOVE_HOME="$tmp/upgrade" CHECK_UPGRADE="$fixture/音频 #1.wav" "$app"
python3 Tests/Bench/artists.py "$tmp/artists"
PHONOCOVE_HOME="$tmp/artists" CHECK_ARTISTS=4 "$app"
export PHONOCOVE_HOME="$tmp/bench"
if [ -e /Volumes/BenchmarkMusic ]; then echo "A real volume named BenchmarkMusic is mounted. Skipping the simulated library."; exit 0; fi
python3 Tests/Bench/index.py "$PHONOCOVE_HOME"
BENCH=1 "$app"
if [ "${1:-}" = "silent" ]; then
    python3 - "$tmp" <<'PYTHON'
import sys,wave
with wave.open(sys.argv[1]+'/zero.wav','wb') as f:
    f.setparams((2,2,44100,0,'NONE',''))
    f.writeframes(bytes(44100*4*30))
PYTHON
    afconvert -f flac -d flac "$tmp/zero.wav" "$tmp/zero.flac"
    SILENT_TEST="$tmp/zero.flac" "$app"
fi
echo "Test files: $tmp"
