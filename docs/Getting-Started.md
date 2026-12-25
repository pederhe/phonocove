# Listening with PhonoCove

[English home](../README.md) · [简体中文使用指南](Getting-Started.zh-CN.md)

PhonoCove runs on macOS 14 or later. The same universal build supports Apple silicon and Intel Macs. [Build the app](../README.md#build-and-run) and open it to get started.

## Install or update

Unzip the universal download and drag `PhonoCove.app` to Applications. Finder can display “PhonoCove” or “留声湾” depending on your language. To check the filename, select the app, press **⌘I** and expand **Name & Extension**.

Quit the player before updating. Choose **Replace** when prompted and keep only one copy in Applications. Your library, listening history and preferences stay in place.

You can restore `.phonocovebackup` files and backups from earlier versions.

For a source install, [`./build.sh install`](Development.md#build) updates the app in place.

## Settings

Click **Settings** at the bottom of the sidebar, choose **PhonoCove → Settings…**, or press **⌘,**. The window reopens on the last pane you visited.

- **General** changes the appearance and language.
- **Audio Output** selects a device and shows its signal path. Changing the device or output mode pauses playback.
- **Playback** adjusts ReplayGain and buffering for the next playback. Compatible PCM output is selected automatically.
- **Library & NAS** manages music sources, scheduled scans, SMB reconnects and idle analysis. Open Curation Center under **Library maintenance**.
- **For You** manages the AI service, automatic updates and listening preferences. Open **For You** below the sidebar search field to browse and play picks.
- **Data & Privacy** manages the listening journal, library backups and restores. Enable MCP, choose local permissions and copy the client configuration here.

## Choose a language

Choose **Settings → General → Language → System Default**, **English** or **简体中文**, then quit and reopen the app. If you’re starting in Chinese, choose **设置 → 通用 → 语言**. The first preferred language determines the interface. Unsupported languages use English. Changing the interface keeps your playlists, listening history, file paths and metadata intact.

## Try the player

1. Turn your volume down. The initial setup uses the system output in shared mode with the app volume at 25%.
2. Click **+** beside **Library** in the sidebar and choose **Add Demo Tracks**. Select **Albums**, open an album and click a song. The three synthetic FLAC tracks are 14 seconds long.
3. Click the small cover in the playback bar for Now Playing. Press Esc to return.
4. Choose **Add Music…** from the same **+** menu, press **⌘O** or drag files and folders into the window. Your current page stays open during import. Press **⌘F** to search by song, artist or album.

Choose **Manage Music Sources…** from the **+** menu to open **Settings → Library & NAS**. **Remove Source** keeps the original files in place. If you’ve hidden songs, choose **Restore Hidden Songs** under **Library maintenance** to bring them back.

In **Now Playing** (⌘P), switch between **Cover** and **VU** at the top without interrupting playback. In VU mode, choose amber or blue at the top right. The default reference is **0 VU = −10 dBFS**. Use the slider in the lower left to adjust sensitivity without changing playback volume. Drag it left if the needles keep hitting the end of the scale, or right for quieter tracks. The needles follow the left and right channels before gain adjustments, including a separate estimate from DSD data during DoP playback. PhonoCove remembers the view, color and sensitivity.

![Album view with three demo tracks](images/albums-en.png)

## Refresh the library

- **⌘R Quick Refresh** checks for added, removed or moved music. PhonoCove checks the modification time of each folder at every level and lists files only in new or changed folders. It always checks individually added audio and CUE files.
- **⇧⌘R Full Library Scan** checks every file in all online sources. Use it after editing tags or CUE sheets in place, replacing artwork, or if your NAS hasn't updated a folder's timestamp.

At launch, a full scan builds the folder cache for the current session. Reconnecting a NAS and scheduled refreshes also run full scans. Offline sources keep their existing index.

## Surprise Me

Click **Surprise Me** in the sidebar or press **⇧⌘D** to start listening. **Another Album** draws a new pick. The heart saves the whole album. Albums play in track order and the next pick starts automatically. Multiple editions get one chance per album. PhonoCove prefers your default edition and skips offline sources.

Use the mode selector or right-click the sidebar entry. PhonoCove remembers the last mode.

- **Random Album** gives less weight to recent plays.
- **Rediscover** favors albums you played a long time ago.
- **Unplayed** picks albums with no playback records across editions in scope and stops when none remain.
- **Track Radio** picks individual songs. The heart saves the current song.

In a category or folder, click the dice beside Play All to draw from the current results, including search and quality filters. Browse freely and click **Surprise Me** again to return to the current pick. Click **Restore Queue** or press Esc on that page to return to your earlier queue and position. Quitting the app preserves that queue too. Starting a different selection or clearing the queue ends the session and replaces the queue.

## Curation Center

Click **Organize Library** after your first music import to check edition and track metadata and preview title cleanup. To return later, open **Settings → Library & NAS → Library maintenance** or choose **Library → Curation Center** from the menu bar. Click the count next to **Settings** in the sidebar to review pending suggestions. In its window, choose **Library Tools** for health checks, duplicates, relinking, audio analysis and local edits. Optionally grant MCP access to read data or propose edits. See [Curation Center and tools](Curation.md).

## Listening Journal and For You

Messages appear above the playback bar. Hover to pause the countdown. Use **Play** to start new picks, or **Undo** to reverse the last local track info edit. AI and scan progress stay visible across pages. Errors appear in the upper right until dismissed or handled. **Retry** sends a new AI request and may use your plan allowance.

PhonoCove opens to **For You** on each launch, showing local or saved picks. During a NAS scan, you can browse indexed music while progress appears beside the page title. Opening this page leaves your queue intact and makes no AI requests. Click a cover to start there, or choose **Play All** to hear the picks in order. Playback stays on this page and stops after the last pick. You can restore your previous queue here. The random listening modes keep your last selection. In **Favorites**, use **Favorite Albums** and **Rated Songs** to browse your collection.

To record detailed history, turn on the listening journal in **Settings → Data & Privacy**. **Recently Played → Listening summary** covers the last 1,024 ended plays. Clearing the journal leaves favorites, recent items and standard counts intact.

Sign in with an installed official CLI and select it in **For You → Recommendation Settings**. Selecting a service sends nothing. Click **Get AI Picks** in For You to send a background request. It may use your plan allowance. Keep listening or browse another page. The new picks appear when ready and leave your playback and queue intact. Click × beside the progress label to cancel. Cancellation or failure keeps your previous picks.

For You samples full albums. The menu bar command also samples full albums from unfiltered Albums and Recently Added views. Elsewhere it samples individual tracks. Switch picks or restore your queue without calling AI. Edit your own preferences separately from inferred suggestions.

Choose **New station** and describe the music you want, or click **Random Idea** to fill in a suggestion. Roll again or edit the text. Only **Create Station** sends the request to AI.

A card appears immediately under **Personal stations** while AI picks the music. When the picks are ready, the same card shows the cover, track count and play button. You can keep listening to an existing station while it refreshes. If the request fails, click **Retry** on the card to reuse your description.

**Get AI Picks** also suggests up to six station ideas based on a library sample, favorites, ratings and listening summaries. PhonoCove saves these locally and supplements short lists with ideas from your library and built-in examples. Rolling the dice uses no AI allowance.

PhonoCove saves up to eight personal stations with their latest picks. Click a station card to review the picks and their descriptions. Use the card’s button to play, pause or resume. The active station is highlighted. Click its name in the playback bar to return to the station from another page. You can also ask for similar artists or genres locally. Click **Refresh with AI** in the station or its menu to update the picks in the background.

Station details list albums or tracks in the order AI recommended them. The total counts all playable tracks. Play Queue shows one pick at a time. For two albums with 14 and 4 tracks, the queue shows 14 tracks first and loads the next 4 when the first album ends. Shuffle reorders the remaining tracks within each album and stays on for the next album. Repeat One loops the current track. Repeat All loops the current queue. Turn repeat off to advance to the next pick. Restoring your original queue also restores its shuffle and repeat settings.

Enable automatic updates for Codex or agy in **Recommendation Settings** to refresh picks and ideas together at most once in 24 hours. The app waits for the library to be ready and an unfiltered **For You**, **Albums** or **Recently Added** view. Manual requests postpone the next automatic update. Claude Code is manual only.

**Clear recommendations and stations** also removes saved notes and inferred preferences and stops automatic updates. Turning the provider off keeps cached selections available. Clearing saved data preserves current playback.

## Set up local MCP access

Open **Settings → Data & Privacy**, turn on **Enable MCP** and select permissions. **MCP Settings** in Curation Center opens the same pane. Apps running under your Mac account share these permissions. Leaving all permissions unchecked blocks access.

- **Read music library** allows searches, existing audio measurements and inferred artist and genre preferences. Each search inspects up to 1,024 tracks and returns up to 20 matches. Follow `nextOffset` even if a page is empty.
- **Local agent** includes library search, audio paths, play statistics, ratings, categories and playlists. It can save features, categories and playlists directly, request AI picks and create or refresh personal stations. Only enable this with trusted local clients. Copy the entire [phonocove skill](../skills/phonocove/SKILL.md) folder to the client's skills directory. See [tool recipes](../skills/phonocove/references/tools.md).
- **Read track metadata and curation rules** allows queries about editions, tags, metadata issues and curation instructions.
- **Submit curation suggestions** allows validation and submission for your review. Select metadata access as well to let clients find target IDs and read pending suggestions.

Choose **Copy MCP Config** and paste the command and arguments into your local client once. MCP requires no password. Quitting ends the session. Reopening PhonoCove restores sharing automatically. Switching MCP off keeps your choices. Resuming or changing permissions requires no client changes. Curation requires an open Curation Center and a completed library check. See the [privacy notes](../PRIVACY.md).

### Ask an agent for AI picks and personal stations

- “Show my last AI picks in PhonoCove” and “List my stations and ideas” read local results. The agent can show reasons and current availability.
- “Get fresh AI album picks” or “Create a piano trio station for rainy evenings” sends a library sample, listening summary, preferences and any station request to your selected service and may consume quota. Sampling covers whole albums across the library by default. You can ask for individual tracks. Playback, the queue and your current view stay in place.
- One job runs at a time. The agent can check progress by job ID. Results appear in For You. Cancellation or failure preserves the previous selection. You can save eight stations. Ask explicitly to refresh an existing one. Disabling MCP or revoking Local agent cancels an active agent request. Data already sent cannot be recalled.

## Browse categories and folders

Choose **Categories** in the sidebar. The pop-up menu switches between folders, genre, decade, region, language, composer, tags and **My Categories**. Each card shows artwork and album and song counts. Search by category name, then open a card to search its music, filter by quality, play everything or add it to the queue.

- **Browse folders**. Each source contributes its immediate subfolders. Loose files at the source root get a separate card. In **Folders**, select any directory and switch between albums, artists, songs and subfolders. Toggle **Include subfolders** to change the scope. Right-click a folder and choose **Pin to My Categories** for quick access.
- **Browse metadata**. Use semicolons to separate multiple genres or tags. Missing values appear under **Unspecified**. Artist pages stay within the category. Play All on the album grid uses the selected edition of each album. Switch to **Songs** to see all matching editions. PhonoCove remembers the view, quality filter and scroll position for each category.
- **Combine sources**. Choose **New Category** and search by folder path. Command-click to select folders across drives. With no folders selected, all sources are included. **All rules** and **Any rule** both apply within the selected folders. For example, use All rules to find high-resolution Jazz releases from 1990 through 1999. Results update as you add music or edit its details.
- **Rule groups** support up to eight groups of twelve conditions. For example, match Jazz or Soul in the first group, then exclude albums containing Live in the second. All groups must pass. Select a group to edit or remove it and save the category to apply the changes.
- **Album plays** checks all editions before applying folder and track filters. Select never played, some tracks played, every track played in at least one complete edition, or last played over 90 days ago. A play counts after 30 seconds or half the track, whichever is shorter. A count with no known date cannot establish a 90-day gap.
- **Music Features** in the category editor accepts inclusive ranges for tempo, energy and instrumentalness, plus key, moods, instruments, styles and scenes. Separate alternatives with semicolons. All filled fields, album activity, additional groups and exclusions always apply. Preview shows current counts. Missing required features fail the match until a local agent supplies them. Saved rules work with MCP off.
- **Find gaps**. Filter for missing release years or artwork. Artwork rules use the latest **Check Album Artwork** result from the current session. Run it from the “…” menu. Offline sources are skipped.

Open **Categories → My Categories** to see all saved categories together. Right-click a card to edit or remove it. Categories are local and included in library backups. Removing one leaves your files in place. If the mount path changes, edit the category to select the new folder.

## Network music folders

Click **+** beside **Library** and choose **Add NAS Folder…**. You can also use **Library → Add NAS Folder…** in the menu bar. Select an already mounted folder, or enter an address such as `smb://storage.example/music` and choose the folder after connecting. Enter credentials only in the macOS login dialog.

PhonoCove scans the selected folders and keeps an index on this Mac. If a share goes offline, previously indexed albums remain visible. Reconnect the same share and refresh before resuming. Automatic SMB reconnect is optional and off by default.

The sidebar shows NAS status only while connecting or when folders are unavailable. If your only SMB share is disconnected, click **Retry**. If you see a count of unavailable folders, click it to review the affected sources. You can always check each folder in **Settings → Library & NAS**.

## Compare album editions

Choose **Analyze and Compare Editions** from the edition menu. Measurements stay local. Match songs by title, artist and similar duration. With two editions, start a loudness-matched A/B directly. With more, select two rows. Press ⌘B to switch and use **Track details** to choose specific tracks. Only **Set as preferred** changes your default.

Recommendations require at least two matching, measured, non-silent integer PCM songs covering 80% of the largest edition. The suggested edition must have no runs of three same-polarity full-scale samples. Against every alternative the median paired crest difference must be at least 2 dB, two thirds of tracks must lead by at least 1 dB and median loudness may be at most 1 LU higher. Used bits and energy above 22.5 kHz are context only. These measurements cannot establish mastering provenance or listening preference.

## USB audio and DSD

Click the speaker in the playback bar or choose **Settings → Audio Output**. A newly selected named device starts with rate matching and prefers exclusive access. If busy it can use shared output on that same device. Existing settings and explicit access choices are preserved. System Default starts shared.

When exclusive access, rate matching and unity software gain are available on a named device, compatible stereo lossless PCM automatically uses integer output. Keep your preferred volume. Lowering volume or muting during integer playback reopens the track at the current position with floating-point output. ReplayGain and A/B comparisons use floating point. Adjacent CUE tracks in one PCM image retain the system decoder and resampler state.

The **Bit-Perfect** row describes the signal path on your Mac. PhonoCove cannot compare the samples received by the DAC bit for bit.

- **Direct · Verified on Mac** (green) requires exclusive access, matching rate, valid physical and virtual integer formats and unity gain. Block checksums compare the decoded integer PCM or DSD payload against the Mac output callback. The panel shows the verified frame count. A mismatch stops playback. A buffer underrun invalidates continuous verification.
- **Unverified · Original rate** (blue) indicates exclusive floating-point PCM at the source rate with 0 dB software gain.
- **Audio processed** (orange) means PhonoCove resampled the audio, adjusted volume or loudness, or converted DSD to PCM. The note below gives the reason.

Floating-point PCM uses short fades of about 5 ms on startup and manual track changes. Pausing fades out over about 10 ms and allows the device to finish playing the buffered tail. Gapless joins, integer PCM and DoP use no fades.

Shared output may include system mixing. If the checks are incomplete, open **Playback → Playback Diagnostics** to inspect the current virtual and physical formats. For example, Core Audio may use 32-bit float while the device uses 32-bit integer at the same sample rate. A format appears as unavailable if the driver does not report it or the active stream cannot be identified.

**Remove your headphones and turn down the DAC or amplifier before enabling DoP.** DoP bypasses the app’s volume and mute controls. Use a hardware output with adjustable volume.

DSD plays as PCM by default. For DoP, choose a USB device explicitly, confirm that the device supports DoP, then right-click a DSD song and choose **Check DSD Passthrough**. The check is silent. Pause playback and select **DSD Passthrough (DoP)** in Audio Output when you are ready to test the device.

In mixed playlists, PhonoCove remembers your confirmation for the current device. Switching from PCM back to DoP prompts again only when the combined PCM volume and loudness gain is 10% (−20 dB) or lower. This value cannot tell you how loud your amplifier is. Muting blocks passthrough. Confirm again after relaunch, wake, a device change, unmuting or a playback error.

| Stereo input | Required DoP carrier |
| --- | --- |
| DSD64 | 176.4 kHz |
| DSD128 | 352.8 kHz |
| DSD256 | 705.6 kHz |

PhonoCove checks the carrier before starting. If a carrier is unavailable or the source requires decoding, it tries PCM conversion on the same device with software volume. A disconnect, failed safety check or unexpected change during playback stops output. With DoP, start with an uncompressed stereo DSD64 file. Check that the device displays DSD input before raising the hardware volume. Pause immediately if it keeps displaying PCM or you hear noise.

## Keep your library safe

Each Mac stores its library index, thumbnails, demo tracks, queue, playback position, favorites and playlists in `~/Library/Application Support/留声湾/`.

**Library → Back Up Library** saves playlists, categories, favorites, play counts, history and edits. Restoring a backup from before categories were introduced keeps your current categories. Backups include paths and may contain artwork. They are unencrypted. Store them privately and back up the music files separately.

After a move, reconnect storage, add the original folders and select **Library → Restore Library**. Review the summary before confirming. PhonoCove creates a rollback copy first. When sharing a bug report, use the demo tracks and remove personal paths, share addresses and device identifiers.
