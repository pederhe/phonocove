# phonocove · 留声湾

**English** · [简体中文](README.zh-CN.md)

**A quiet cove for your music.**

PhonoCove is a lightweight native macOS player for music on your Mac, external drives and NAS. Play an album right away, ask your preferred AI to pick the next one, or explore and organize your collection through an open MCP interface.

- **AI recommendations** — Use your existing Codex, Antigravity (agy) or Claude Code setup to pick music based on your collection and listening preferences. Generate a batch in the background. Switching between cached picks requires no further AI calls.
- **Open MCP interface** — Connect a trusted AI client through the Model Context Protocol (MCP). Explore albums and editions, inspect existing audio measurements or grant separate permission to propose metadata corrections.
- **Lightweight by design** — Built with Swift, AppKit and Core Audio, including support for older Intel Macs.
- **Pro audio** — Use exclusive output, automatic sample rate matching, bit-perfect integer PCM and DSD over PCM (DoP) on supported devices.
- **Local first** — Playback requires no account. AI and MCP are off by default. Metadata corrections stay in PhonoCove and leave your audio files intact.

**macOS 14+** · **Apple silicon and Intel** · [Free and open source (MIT)](LICENSE)

![AI picks, listening notes and personal stations on the For You page](docs/images/for-you-en.png)

*For You with built-in demo tracks and example AI recommendations.*

[Getting started](docs/Getting-Started.md) · [Development](docs/Development.md) · [Localization](docs/Localization.md) · [Chinese user guide](docs/Getting-Started.zh-CN.md)

## Bring your AI to your music library

> Pick a few piano trio records I haven't played lately. Start with artists I like.

Open **For You** in the sidebar to play local picks. Select a signed-in official CLI in **Recommendation Settings**, then click **Get AI Picks**. Keep listening while the selection updates in the background. You can also describe what you want to hear to create a personal station. Your preferences and stations stay on this Mac when you switch providers. [Recommendations and stations](docs/Getting-Started.md#listening-journal-and-for-you)

> Find albums with audio format tags in their titles. Keep edition details and show me the changes side by side.

Enable MCP in **Settings → Data & Privacy**. Choose any combination of library search, metadata and rule access, and suggestion submission. Apps running under your Mac account share these permissions. Open **Curation Center** from **Settings → Library & NAS** to review suggestions. Metadata changes require review. The player leaves music files intact. [Curation Center and MCP tools](docs/Curation.md)

> Review my last exploration playlist. Which albums did I come back to? Take me into a different genre next.

Copy the [phonocove skill folder](skills/phonocove) to your client's skills directory and connect MCP. The optional **Local agent** setting allows access to audio file paths and play statistics, plus direct saves of features, dynamic categories and playlists. Try “Get fresh AI album picks in PhonoCove” or “Create a piano trio station for rainy evenings.” Generation uses the selected AI service and may consume quota. Reading saved results stays local.

[Published macOS releases](https://github.com/pederhe/phonocove/releases/latest) · [What's new](CHANGELOG.md) · [Performance measurements](docs/Listening-Roadmap.zh-CN.md)

External AI tools may send authorized metadata to their providers and use plan allowances or credits. [Privacy details](PRIVACY.md)

## Explore your collection

- **[Surprise Me](docs/Getting-Started.md#surprise-me).** Pick an album, rediscover an old favorite, explore unplayed records or start Track Radio. Return to your previous queue at any time.
- **Browse by album, artist, folder or [category](docs/Getting-Started.md#browse-categories-and-folders).** Group multi-disc sets and alternate editions, view album booklets, and search by title, artist, pinyin or initials.
- **Organize without rewriting your audio files.** Keep local metadata edits, artwork, ratings, favorites and smart playlists. Import and export M3U and M3U8 playlists.
- **Listen across drives.** Choose folders on local or mounted volumes, or connect to SMB shares. The library keeps an offline index and can reconnect when idle.
- **Compare recordings.** Use ReplayGain, loudness analysis and level-matched A/B playback. Supported formats include FLAC, ALAC, WAV, AIFF, MP3, AAC, APE, DSF and DFF, with CUE sheet support.
- **Inspect your signal path.** Compatible integer PCM and DoP include sample checks at the Mac output callback. Compare local album editions with loudness-matched playback.

## Download

Open [Releases](https://github.com/pederhe/phonocove/releases) and download the file ending in `-macOS-universal.zip`. Unzip it and drag the app to Applications. The same package works on Apple silicon and Intel Macs. Each release includes SHA-256 checksums and the corresponding PhonoCove and FFmpeg sources.

Version 3.3.0 adds automatic integer PCM output on compatible setups, sample verification on your Mac, local edition comparisons and **Random Idea** for personal stations. You can also [build from `main`](#build-and-run).

The app is ad hoc signed and has not been notarized by Apple. macOS may display a verification warning on first launch.

## Build and run

Install Xcode or the Xcode Command Line Tools with the macOS SDK. From the root of the cloned repository or extracted source archive, run the following commands.

```bash
./build.sh release
open build/.release.noindex/PhonoCove.app
```

The first build downloads [FFmpeg 9.1 source](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz), verifies its SHA-256 checksum and builds the two helper programs. To build offline, supply a local copy of the same archive.

```bash
FFMPEG_ARCHIVE="$HOME/Downloads/ffmpeg-9.1.tar.xz" ./build.sh release
```

The build folder keeps the local copy out of Spotlight. To install the searchable copy in Applications, quit PhonoCove and run `./build.sh install`. Both release copies share the library in `~/Library/Application Support/留声湾/`. For an isolated development library, run `./build.sh debug`.

## First listen

PhonoCove starts with the system audio output. Choose **Library → Add Demo Tracks** to try three synthetic FLAC samples at 44.1, 48 and 96 kHz. Press **⌘O** to add your own files or folders.

**DoP bypasses software volume and mute.** Remove your headphones and lower the hardware volume before enabling it. Confirm that the USB DAC recognizes DSD input. PCM always respects your volume setting. See the [playback guide](docs/Getting-Started.md#usb-audio-and-dsd).

## Languages

PhonoCove supports English and Simplified Chinese. It follows your preferred language and uses English for unsupported languages. Choose **Settings → General → Language** to override the default, then quit and reopen the app. Your library, playlists, tags and listening history stay in place.

## Development

The [source tree](Sources) separates app lifecycle, audio, library, playback and interface code. The following checks use synthetic data, with no audio output or network mounts. Python 3.9 or later is required.

```bash
./Scripts/test.sh
./Tests/Localization/run.sh
python3 Tests/Privacy/test.py
python3 Scripts/public_source.py
```

See the [development guide](docs/Development.md) for build modes and tests. Read the [contribution guide](CONTRIBUTING.md) and [privacy notes](PRIVACY.md) before sharing a bug report. For sensitive issues, follow the [security policy](SECURITY.md). See the [changelog](CHANGELOG.md) for release notes.

## License

Original code and documentation are available under the [MIT License](LICENSE). The separate ffmpeg and ffprobe executables are distributed under LGPL 2.1 or later. See the [third-party notices](ThirdParty/NOTICE.txt) and [build script](ThirdParty/build-codecs.sh) for versions, checksums and redistribution details.
