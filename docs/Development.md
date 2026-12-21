# Developing PhonoCove

[English home](../README.md) · [中文开发指南](Development.zh-CN.md) · [Localization](Localization.md)

## Build

Use Xcode or the Xcode Command Line Tools with a macOS SDK supporting both arm64 and x86_64. Tests and source exports use Python 3.9 or later and the standard library.

| Command | Output |
| --- | --- |
| `./build.sh release` | Optimized universal app in `build/.release.noindex/PhonoCove.app` |
| `./build.sh debug` | Native debug app in `build/.debug.noindex/PhonoCove.app` |
| `./build.sh test` | Native optimized app with test entry points in `build/.test.noindex/PhonoCove.app` |
| `./build.sh install` | Installs or updates `/Applications/PhonoCove.app` |

Use an explicit build mode. On machines with a local `build/.install-to-applications` marker, invoking the script without arguments or a custom `BUILD_DIR` selects installation. Release builds use the existing library. Debug and test builds have separate application identifiers and data folders.

Each build mode keeps local products and intermediate files in its own hidden `.noindex` directory, including under a custom `BUILD_DIR`. Spotlight can still find the installed app in Applications. The off-screen tests unregister their temporary app from Launch Services on exit.

Quit the player before running `./build.sh install`. The installer verifies the bundle identifier, executable, version, build and running state. It verifies the staged copy before replacing the installed app and stops if it finds multiple copies. Keep the [bundle identifier](../Resources/Info.plist) stable across releases. The default library folder is `~/Library/Application Support/留声湾/`.

The first build verifies and compiles the [FFmpeg source](../ThirdParty/NOTICE.txt). Supply the original archive with `FFMPEG_ARCHIVE` for an offline build. Downloaded sources and compiled helpers stay under `.build/`. To rebuild the helpers, run `./ThirdParty/build-codecs.sh`.

## Code map

| Directory | Responsibility |
| --- | --- |
| [App](../Sources/App) | App lifecycle, language selection, window, media keys, settings |
| [UI](../Sources/UI) | Native views, menus, controls and output panel |
| [Library](../Sources/Library) | Scanning, SQLite index, search, SMB, collections, analysis, backups |
| [Playback](../Sources/Playback) | Queue, playlists and play counts |
| [Audio](../Sources/Audio) | Core Audio, PCM, DSD, buffering and metering |

Keep file access, user interface work, string lookup and network I/O outside real-time audio callbacks. Use synthetic fixtures for regression tests.

## Check a change

See the [performance milestones](Listening-Roadmap.zh-CN.md) for the optional listening journal and music recommendations. The offline recommendation suite uses substitute processes and synthetic data. It checks all combinations of MCP permissions and validates the [local agent examples](../skills/phonocove/references/tools.md) against the advertised tool schemas. It does not sign in or send a prompt to a model. The off-screen suite uses a temporary directory and private pasteboard to check the fixed MCP command, live reconnection, session file permissions, local queries, pause and permission changes.

The Local agent setting grants access to paths, listening data, playlist and category saves, analysis exchange, AI picks and stations. The [discovery fixtures](../Tests/Bench/DiscoveryTests.swift) use synthetic feature values and a temporary registry. The [recommendation tests](../Tests/Bench/RecommendationAgentTests.swift) run against the local bridge with a simulated provider. They cover polling, station creation and refresh, failure, revocation and queue preservation.

[Curation Center](Curation.md) has independent read and proposal scopes. The off-screen tests use disposable music tags to verify local IPC capabilities, field locks, incremental diagnostics, preview, atomic apply and persistent undo. They also measure a simulated 50,000-track library. Use the results for comparisons on the same Mac.

```bash
./Tests/Localization/run.sh
./Scripts/test.sh
python3 Tests/Privacy/test.py
python3 Scripts/public_source.py
./Tests/Bench/run.sh
```

The first four checks work offline. The installer tests in `./Scripts/test.sh` use temporary bundles and never write to Applications. Run them separately with `python3 Tests/Install/test.py`.

The last command requires a graphical session and builds an app. It uses temporary library data and produces off-screen screenshots under `.build/tests/`. It covers language changes, volume, simulated DoP, backup and restore, folder navigation and category rules. The 50,000-track fixture checks category counts and times both initial grouping and return navigation. Avoid hardware tests unless you intend to use a real audio device.

## Prepare source for sharing

Add reviewed files to the [public manifest](../Scripts/public-files.txt). Use `text` for text, `exec` for executable scripts, or the SHA-256 of an inspected binary asset. Stage only reviewed changes. Check the staged diff, authorship and media metadata.

```bash
git diff --cached --check
python3 Scripts/public_source.py --tracked --zip dist/source.noindex/phonocove-source.zip
```

The exporter checks the files against the Git index and refuses to overwrite an existing archive. Before distributing binaries, read the [third-party notices](../ThirdParty/NOTICE.txt) and include the corresponding source and licensing materials.

## Publish a release

Push one new stable tag in the form `vMAJOR.MINOR.PATCH` at the commit you want to release. For example, from a current, tested main branch, the following commands publish version 2.3.0.

```bash
git tag v2.3.0
git push origin refs/tags/v2.3.0
```

The [macOS workflow](../.github/workflows/ci.yml) runs the checks and builds a fresh universal app. Only a new stable tag push enables publishing. Branch pushes, pull requests, manual runs and prerelease tags do not publish. The tag sets the app version before signing. The internal build number comes from Info.plist. To reproduce a release build from source, use `PHONOCOVE_RELEASE_VERSION=2.3.0 ./build.sh release` with the matching version.

For a bilingual release description, add a section headed `## 2.3.0` in [CHANGELOG.md](../CHANGELOG.md), optionally followed by ` — Title`. Without a matching section, the workflow uses the installation and verification instructions alone. The published assets are the app ZIP, reviewed source ZIP, matching FFmpeg archive and `SHA256SUMS.txt`. Download all four to the same directory and run `shasum -a 256 -c SHA256SUMS.txt` to verify them.

Test a package locally with `python3 Scripts/release.py` in a clean checkout. Archives go to `dist/release.noindex/` locally and `dist/release/` on GitHub Actions. The script extracts the app for verification in a temporary `.noindex` directory. For a custom output, choose a new directory ending in `.noindex` to keep archives out of Spotlight, for example `--output dist/check-2.3.0.noindex`. The script never publishes.

Check the Actions run if a release fails. Retry transient failures on the original run. Review any unfinished draft first. A rerun leaves an existing published release unchanged.

The first attempt uses an Intel macOS runner. A rerun uses an Apple silicon runner so a shortage in one pool need not block a release. Both build and verify the arm64 and x86_64 binaries.
