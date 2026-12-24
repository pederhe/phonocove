# PhonoCove · 留声湾

**English** · [简体中文](README.zh-CN.md)

**Your next favorite album might already be on your hard drive.**

PhonoCove is an open-source, native macOS music player. Add the records on your Mac, external drives or NAS. **Let your AI dig through your collection** and tell you why it picked each album. Click a cover to start at track one.

Already use Codex or Claude Code? Connect over **MCP** and try this.

> Find the albums with songs I’ve rated five stars. Pick one track I haven’t played from each and save them as a playlist called *Beyond Five Stars*.

Close the chat. The playlist is waiting in PhonoCove.

**[Download for Mac](https://github.com/pederhe/phonocove/releases/latest)** · [First listen](docs/Getting-Started.md#try-the-player) · [Connect via MCP](docs/Getting-Started.md#set-up-local-mcp-access) · [What’s new](CHANGELOG.md)

macOS 14+ · Apple silicon and Intel · [Free and open source (MIT)](LICENSE) · No account needed for playback

![Album picks, listening notes and personal stations in PhonoCove](docs/images/for-you-en.png)

*For You with built-in demo tracks and example recommendations.*

## AI picks and a radio station in your own words

> I love Bill Evans. Give me a different pianist tonight. Keep the trio and that feeling of sitting at the back of a small jazz club.

Try that in **For You → New station**. PhonoCove puts together a selection from your collection, with a note on why each record fits. Open the station again next week to hear the same set, or click **Refresh with AI** for a new one.

**Can’t put it into words?** Roll the dice with **Random Idea**. Keep rolling until something sounds good, then make it your own. Rolling the dice uses no AI credits.

For a surprise, click **Get AI Picks**. Your AI draws on a sample of your library, favorites, ratings and listening summaries while the current song keeps playing. Skip to another pick, revisit the last set or return to your queue without another AI request.

Choose a signed-in official CLI for Codex, Antigravity (agy) or Claude Code in **Recommendation Settings**. With Codex or agy, you can also opt into daily updates for picks and station ideas. [Set up AI picks and personal stations](docs/Getting-Started.md#listening-journal-and-for-you)

## Give your AI a record collection with MCP

PhonoCove has a built-in Model Context Protocol (MCP) server. Give a trusted client permission to explore your library and listening stats, then turn an idea from your chat into a playlist, a dynamic category or a station you can play in PhonoCove.

### Pick up where you left off

> Make a category called “To Be Continued” for jazz albums I’ve started but haven’t played all the way through. Show me what would go in it first.

Ask the client to save the rule once you like the selection. Finish an album and it drops off the list. Start another and it joins the rest.

### Start a station from your chat

> Make me a Friday commute station in PhonoCove. Start with familiar songs, then ease into artists I rarely play.

When it’s ready, the station appears in **For You**. You can also ask “Which albums did PhonoCove pick for me last time, and why?” PhonoCove retrieves those picks from this Mac without asking the recommendation service again.

### Clean up a wall of cluttered titles

> Find album titles with FLAC, bit depth or sample rates in the name. Keep the year and remaster details. Show me the before and after.

Review the proposed changes in **Curation Center**. Metadata edits take effect only after approval and stay in PhonoCove. Your music files stay intact. [Explore Curation Center](docs/Curation.md)

Open **Settings → Data & Privacy**, enable MCP, choose permissions, then click **Copy MCP Config** and paste the result into your client. Start with **Read music library** for searches. **Local agent** can save playlists and categories and create stations. Curation proposals have separate permissions.

[Set up MCP](docs/Getting-Started.md#set-up-local-mcp-access) · [Get the PhonoCove skill](skills/phonocove) · [Explore the tools and examples](skills/phonocove/references/tools.md)

## A first listen without AI

Press **⌘O** to pick a music folder. Choose **[Surprise Me](docs/Getting-Started.md#surprise-me) → Unplayed** and let PhonoCove put on an album you haven’t played yet, starting from track one. Restore your previous queue when you’re ready to go back.

Own several editions of a favorite record? Compare loudness and headroom, then start a level-matched comparison and press **⌘B** to switch between two recordings. Suggestions come from local audio measurements. You decide which edition to keep as your favorite.

- **Watch the needles move.** Press ⌘P to open Now Playing and switch to the stereo VU meters. Choose amber or blue and adjust sensitivity independently of playback volume.
- **See what reaches the Mac output.** Inspect the signal path, follow the source sample rate and use exclusive output, integer PCM or DSD over PCM (DoP) on compatible devices. Check sample verification on the Mac.
- **Bring your collection together.** Browse local drives and SMB shares, group multi-disc sets and alternate editions, and search by title, artist, pinyin or initials. Keep browsing the index when a drive is offline.
- **Play full albums and individual tracks.** FLAC, ALAC, WAV, AIFF, MP3, AAC, APE, DSF, DFF and CUE sheets are supported, along with ReplayGain, smart playlists, M3U / M3U8, backups and migration.

**DoP bypasses software volume and mute.** Remove your headphones and lower the hardware volume before enabling it. Confirm that the USB DAC recognizes DSD input. [Playback guide](docs/Getting-Started.md#usb-audio-and-dsd)

## Decide what to share

AI and MCP are off by default. Built-in AI picks send a sample of library metadata and preferences to the service you choose and may use your plan allowance. The request excludes audio files and file paths.

Apps under your Mac account that can run the connection command share the same MCP permissions. **Local agent** can read file paths and play statistics, and save playlists, categories and analysis directly. Clients may send data to external services. Enable access only for tools you trust. [Privacy details](PRIVACY.md)

## Download

1. **[Get the latest release](https://github.com/pederhe/phonocove/releases/latest)** and choose the file ending in `-macOS-universal.zip`. The same build runs on Apple silicon and Intel.
2. Unzip and drag `PhonoCove.app` into Applications. To upgrade, quit the player first and choose **Replace**. The app is ad hoc signed and has not been notarized by Apple. macOS may display a verification warning on first launch.
3. Choose **Library → Add Demo Tracks** to try three FLAC samples at 44.1, 48 and 96 kHz. Or press **⌘O** to add your own music and open **For You** to pick your first album.

Each release includes SHA-256 checksums and the corresponding PhonoCove and FFmpeg sources. You can also [build from source](#build-and-run).

[Getting started](docs/Getting-Started.md) · [Development](docs/Development.md) · [Localization](docs/Localization.md) · [Contributing](CONTRIBUTING.md)

## Languages

PhonoCove supports English and Simplified Chinese. It follows your preferred language and uses English for unsupported languages. Choose **Settings → General → Language** to override the default, then quit and reopen the app. Your library, playlists, tags and listening history stay in place.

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
