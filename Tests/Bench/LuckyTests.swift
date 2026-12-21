#if DEBUG
import AppKit

extension Player {
    func checkLuckyRules() {
        let today = Date().timeIntervalSince1970
        let file = "/Volumes/Mock/Record/set.flac"
        func track(_ path: String, _ number: Int, _ disc: Int = 1) -> Track {
            Track(path: path, title: "Movement \(number)", artist: "Casey", album: "Cello", format: "FLAC",
                  rate: 44100, bits: 16, duration: 90, start: Double(number - 1) * 90, number: number,
                  id: path + "#\(disc)-\(number)", disc: disc)
        }
        let head = track(file, 1), second = track(file, 2), last = track(file, 1, 2)
        let alternate = track("/Archive/Cello/1.flac", 1)
        var rules = AlbumRules()
        let tracks = [alternate, second, last, head]
        let family = Album.organize(tracks, rules: rules)[0].familyID
        rules.preferred[family] = head.albumID
        let albums = Album.organize(tracks, rules: rules)
        precondition(albums.count == 1 && albums[0].versions.count == 2)
        let pool = LuckyPool(albums: albums, revision: 1, rules: rules)
        var state = Settings()
        func draw(_ mode: LuckyMode, _ unavailable: Set<String> = [], seen: Set<String> = []) -> LuckyPick? {
            pool.draw(mode, state: state, seen: seen, avoiding: nil, offline: unavailable, now: today)
        }
        precondition(draw(.albums)?.songs.map(\.id) == [head.id, second.id, last.id])
        precondition(draw(.songs, seen: [head.id, last.id])?.song?.id == second.id)
        precondition(draw(.forgotten) == nil && draw(.unopened)?.id == family)
        precondition(draw(.unopened, seen: [family]) == nil)
        precondition(draw(.albums, ["/Volumes/Mock"])?.songs.map(\.id) == [alternate.id])
        precondition(draw(.albums, ["/Volumes/Mock", "/Archive"]) == nil)
        precondition(draw(.albums, ["/Volumes/Mock", "/Arch"])?.album.choice == alternate.albumID)
        var network = NASOptions(), mounts = NAS.Mounts()
        network.shares["/Volumes/Mock"] = NAS.Share("smb", server: "host", path: "music")
        mounts.shares["/Volumes/Mock"] = NAS.Share("smb", server: "host", path: "different")
        let unavailable = LuckySession.unavailable([], network: network, mounts: mounts)
        precondition(unavailable == ["/Volumes/Mock"] && draw(.albums, unavailable)?.album.first.id == alternate.id)
        state.history = [alternate.id]
        precondition(draw(.unopened) == nil && draw(.forgotten)?.album.first.id == head.id)
        state.history = []
        state.playCounts = [last.id: 1]
        precondition(draw(.unopened) == nil && draw(.forgotten)?.history.last == nil)
        state.playCounts = nil
        state.shelf.events = [alternate.id: [today - 50 * 86400], second.id: [today - 9 * 86400]]
        let found = draw(.forgotten)!.history
        precondition(found.last == today - 9 * 86400)
        let old = LuckyHistory(played: true, last: today - 180 * 86400)
        precondition(old.weight(.forgotten, now: today) > found.weight(.forgotten, now: today))
        precondition(old.weight(.albums, now: today) > found.weight(.albums, now: today))
        precondition(draw(.unopened) == nil)
        print("Lucky picks: CUE, disc order, edition fallback, mount conflicts, previous plays and weighting passed")
    }

    private func checkStationControls(_ snap: (String, NSView?) -> Void) {
        let index = catalog.byID, saved = music.cache.stations
        let previousShuffle = prefs.shuffle, previousLoop = prefs.loop, previousQueue = prefs.queue
        let tracks = (0..<18).map { i -> Track in
            var track = index.entries[i < 14 ? 0 : 1]
            track.id += "#station-\(i)"
            track.number = i < 14 ? i + 1 : i - 13
            return track
        }
        catalog.byID = TrackLookup(index.entries + tracks)
        let first = tracks.prefix(14).map(\.id), second = tracks.suffix(4).map(\.id)
        let plan = MusicPlan(choices: [first, second].map { MusicChoice(keys: $0, reason: L("music.explore")) })
        let station = MusicStation(request: L("music.stationExample"), plan: plan, labels: [])
        music.cache.stations = [station]
        precondition(stationSummary(plan).hasPrefix(L("forYou.albums", albumCountText(2)) + " · " + trackCountText(18)))
        if prefs.shuffle { toggleShuffle() }
        toggleStation(station)
        showStation(station.request)
        precondition(prefs.queue == first && cursor == 0)
        jumpQueue(2)
        snap("station-albums", nil)
        let shuffle = bar.hits.first { $0.tip == L("transport.shuffle") }!
        shuffle.click()
        precondition(prefs.shuffle && cursor == 2 && playing && now?.id == first[2])
        precondition(prefs.queue.prefix(3) == first.prefix(3) && prefs.queue.sorted() == first.sorted())
        precondition(queueNext()?.id == prefs.queue[3])
        snap("station-shuffle", nil)
        pause()
        shuffle.click()
        precondition(!playing && !prefs.shuffle && prefs.queue == first && cursor == 2)
        toggleStation(station)
        jumpQueue(13)
        prefs.loop = 2
        precondition(queueNext()?.id == first.last)
        next(auto: true)
        precondition(cursor == 13 && prefs.queue == first)
        prefs.loop = 1
        precondition(queueNext()?.id == first.first)
        next(auto: true)
        precondition(cursor == 0 && prefs.queue == first)

        // The station keeps the recommended album sequence, but each new
        // queue inherits shuffle and has its own original track positions.
        prefs.loop = 0
        shuffle.click()
        let order = prefs.queue
        for id in order.dropFirst() {
            next(auto: true)
            precondition(now?.id == id && lucky.recommendationIndex == 0)
        }
        next(auto: true)
        precondition(prefs.shuffle && lucky.recommendationIndex == 1 && cursor == 0)
        precondition(prefs.queue.sorted() == second.sorted() && now?.id == prefs.queue.first)
        precondition(ranks.map { second[$0] } == prefs.queue)
        let current = now!.id
        shuffle.click()
        precondition(!prefs.shuffle && prefs.queue == [current] + second.filter { $0 != current })
        shuffle.click()
        restoreLucky(resume: false)
        precondition(!prefs.shuffle && prefs.loop == previousLoop && prefs.queue == previousQueue)
        if previousShuffle { toggleShuffle() }
        feedback.dismiss()
        music.cache.stations = saved
        catalog.byID = index
        showStation(nil)
        print("Station controls passed: shuffle across 14 + 4 track queues, repeat one/all, advance and restore")
    }

    func checkLucky(_ snap: @escaping (String, NSView?) -> Void) {
        precondition(!playing && library.roots.isEmpty)
        simulatePlayback = true
        checkLuckyRules()
        prefs.style = 1
        applyAppearance()
        window.setContentSize(NSSize(width: 1210, height: 822))
        navigate(1)
        demo()
        Task { @MainActor in
            @MainActor func until(_ line: Int = #line, _ condition: () -> Bool) async {
                for _ in 0..<1200 {
                    if condition() { return }
                    try! await Task.sleep(nanoseconds: 20_000_000)
                }
                fatalError("Lucky timeout at \(line)")
            }
            await until { !pendingRestore && !library.scanning && catalog.albums.count == 3 }
            let songs = catalog.byID.entries
            let old = [songs[0], songs[1], songs[0], songs[2]]
            prefs.shuffle = true
            prefs.loop = 2
            setQueue(old, order: [2, 1, 0, 3])
            cursor = 2
            now = songs[0]
            position = 4.75
            prefs.priorityCount = 1
            prefs.visited = [0, 1]
            prefs.playProgress = PlayProgress(trackID: songs[0].id, from: 0, resuming: nil)
            _ = prefs.playProgress?.observe(position: 3, duration: 14)
            feedback.dismiss()
            snap("luckyEntry", nil)
            await until { thumbnails.isEmpty }
            // Hold back the scan-complete notification so the first picks must
            // come from the previous snapshot, just as on a slow network share.
            let changed = library.changed
            library.changed = nil
            library.refresh()
            precondition(library.scanning)
            root.hits.first { $0.tip == L("music.title") }!.click()
            showCuration()
            let review = curationWindow!
            @MainActor func sharingButton(_ view: NSView) -> NSButton? {
                if let button = view as? NSButton, button.title == L("curation.share") { return button }
                for child in view.subviews {
                    if let button = sharingButton(child) { return button }
                }
                return nil
            }
            let panel = review.window.contentView!
            precondition(sharingButton(panel)?.isEnabled == true && review.session.context() == nil)
            await until { section == recommendationsSection && catalog.picks != nil && thumbnails.isEmpty }
            let oldChoices = catalog.picks!.choices.map(\.keys)
            await until { !library.scanning }
            library.changed = changed
            changed?()
            await until { review.session.context() != nil }
            precondition(sharingButton(panel)?.isEnabled == true && musicBridge == nil)
            sharingButton(panel)!.performClick(nil)
            precondition(settingsWindow?.pane == .privacy && musicBridge == nil)
            settingsWindow?.window.close()
            precondition(catalog.picks?.choices.map(\.keys) == oldChoices)
            review.window.close()
            print("Index refresh: local picks available, MCP settings available during and after the scan, no automatic grant")
            precondition(!catalog.hasDailyPicks && !playing && music.task == nil && !music.loaded && journal == nil)
            precondition(queue.map(\.id) == old.map(\.id))
            snap("navigation-local", nil)
            precondition(!root.hits.contains { $0.tip == L("settings.sharing") })
            precondition(musicMenu().item(withTitle: L("curation.share")) == nil)
            precondition(musicBridge == nil && curator == nil)
            root.hits.first { $0.tip == L("forYou.settings") }!.click()
            precondition(settingsWindow?.pane == .recommendations && chosenProvider == nil)
            settingsWindow?.window.close()
            navigate(1)
            await until { catalog.albums.count == 3 }
            snap("luckyEntry", nil)
            let entry = side.hits.first { $0.tip == L("lucky.title") }!
            precondition(entry.menu != nil && luckyMenu().items.count == 4)
            entry.click()
            await until { playing && lucky.pick != nil && lucky.pending == nil }
            precondition(section == luckySection && !prefs.shuffle && prefs.loop == 0)
            let first = lucky.pick!
            snap("luckyAlbum", nil)
            page.hits.first { $0.tip == L("booklets.addAlbumToFavorites") }!.click()
            precondition(prefs.shelf.favorites.contains(first.album.first.albumID))
            page.hits.first { $0.tip == L("lucky.reroll") }!.click()
            await until { lucky.pending == nil }
            let second = lucky.pick!.id
            precondition(first.id != second)
            stopped()
            next(auto: true)
            await until { playing && lucky.pending == nil }
            precondition(lucky.pick!.id != first.id && lucky.pick!.id != second)
            let third = lucky.pick!.id
            next()
            await until { playing && lucky.pending == nil }
            precondition(lucky.pick!.id != third)
            rollLucky(.unopened)
            await until { lucky.pending == nil }
            precondition(lucky.problem == L("lucky.noUnopened") && playing)
            snap("luckyExhausted", nil)
            page.hits.first { $0.tip == LuckyMode.songs.hint }!.click()
            await until { luckyMode == .songs && lucky.pending == nil }
            precondition(queue.count == 1 && now?.id == lucky.pick?.song?.id)
            window.setContentSize(NSSize(width: 940, height: 620))
            prefs.style = 2
            applyAppearance()
            snap("luckySong", nil)
            precondition(side.hits.contains { $0.tip == L("sidebar.addPlaylist") && side.visibleRect.contains($0.r) })
            page.hits.first { $0.tip == L("browse.addToFavorites") }!.click()
            let liked = now!.id
            save(true)
            let disk = try! JSONDecoder().decode(Settings.self, from: Data(contentsOf: settingsURL))
            precondition(disk.queue == old.map(\.id) && disk.current == songs[0].id && disk.queueCursor == 2)
            precondition(disk.shuffle && disk.loop == 2 && disk.seconds == 4.75 && disk.liked.contains(liked))
            precondition(disk.luckyMode == LuckyMode.songs.rawValue && disk.playProgress?.heard == 3)
            root.hits.first { $0.tip == L("lucky.restore") }!.click()
            precondition(!playing && lucky.original == nil && position == 4.75 && cursor == 2)
            precondition(prefs.shuffle && prefs.loop == 2 && prefs.priorityCount == 1 && prefs.visited == [0, 1])
            precondition(prefs.queueOrder == [2, 1, 0, 3] && prefs.playProgress?.heard == 3)
            precondition(prefs.queue == old.map(\.id) && prefs.liked.contains(liked))
            let scope = CategoryScope.directory(parent(songs[1].path))
            openFolder(scope.value)
            await until { shelfReady && selected.count == 1 }
            snap("luckyFolder", nil)
            root.hits.first { $0.tip == L("lucky.inScope") }!.click()
            await until { playing && lucky.pending == nil }
            precondition(now?.id == songs[1].id && lucky.source?.name == scope.name)
            rollLucky(.forgotten)
            await until { lucky.pending == nil }
            precondition(now?.id == songs[1].id && luckyMode == .forgotten)
            snap("luckyScoped", nil)
            rollLucky()
            await until { lucky.pending == nil }
            precondition(lucky.problem == L("lucky.noOther") && now?.id == songs[1].id)
            rollLucky()
            restoreLucky()
            await until { section == 4 && shelfReady }
            precondition(lucky.pick == nil && folder == scope.value && cursor == 2)
            navigate(categorySection, category: scope)
            await until { shelfReady && selected.count == 1 }
            search.stringValue = songs[1].title
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            await until { query == songs[1].title && selected.count == 1 }
            snap("luckyCategory", nil)
            root.hits.first { $0.tip == L("lucky.inScope") }!.click()
            await until { lucky.pending == nil && playing }
            precondition(lucky.source?.query == songs[1].title && now?.id == songs[1].id)
            restoreLucky()
            await until { shelfReady && selected.count == 1 }
            precondition(section == categorySection && shelfRequest.category == scope && query == songs[1].title)
            startLucky(.albums)
            play([songs[2]], 0)
            await until { lucky.pending == nil && queue.count == 1 }
            try! await Task.sleep(nanoseconds: 100_000_000)
            precondition(now?.id == songs[2].id && lucky.original == nil)
            print("Lucky modes, auto-advance, scoped draws, cancellation, favorites and durable queue restoration passed")
            precondition(chosenProvider == nil && music.task == nil && journal == nil)
            let candidates = try! MusicRequest.prepare(index: catalog.byID, wall: [], state: prefs,
                listens: [], offline: [], request: "")
            let prompt = try! candidates.brief.prompt()
            precondition(!prompt.contains(homeDir.path) && candidates.keys.count == 3)
            let reason = L("music.explore")
            let plan = try! MusicPlan.validated(Data("{\"picks\":[{\"id\":1,\"reason\":\"\(reason)\"},{\"id\":2,\"reason\":\"\(reason)\"}]}".utf8),
                                                keys: candidates.keys)
            let originalQueue = prefs.queue
            navigate(5)
            snap("navigation-favorites", nil)
            for title in [L("booklets.favoriteAlbums"), L("libraryTools.ratedSongsLabel")] {
                precondition(root.hits.contains { $0.tip == title })
            }
            navigate(6)
            snap("navigation-recent", nil)
            precondition(root.hits.contains { $0.tip == L("listens.stats") })
            let radio = MusicStation(request: L("music.stationExample"), plan: plan, labels: [])
            music.cache.stations = [radio]
            music.cache.daily = MusicPlan(choices: plan.choices + plan.choices)
            music.loaded = true
            navigate(recommendationsSection)
            await until { catalog.hasDailyPicks }
            feedback.dismiss()
            snap("navigation-small", nil)
            precondition(side.hits.contains { $0.tip == L("sidebar.addPlaylist") && side.visibleRect.contains($0.r) })
            precondition(!root.hits.contains { $0.tip == L("curation.title") })
            precondition(nasNotice == nil && rail.frame.maxY == root.bounds.height - 58)
            connecting = true
            updateNASStatus()
            snap("navigation-connecting", nil)
            precondition(nasNotice == .connecting && rail.frame.maxY == root.bounds.height - 105)
            precondition(!sourceMenu().item(withTitle: L("menu.connectingToNAS"))!.isEnabled)
            connecting = false
            nasNotice = .disconnected("/Volumes/Mock")
            snap("navigation-offline", nil)
            precondition(root.hits.contains { $0.tip == L("network.retryConnectionNow") && $0.r.minY > rail.frame.maxY })
            nasNotice = .unavailable(2)
            snap("navigation-partial", nil)
            root.hits.first { $0.tip == L("browse.manageNASShares") }!.click()
            precondition(settingsWindow?.pane == .library)
            settingsWindow?.window.close()
            updateNASStatus()
            snap("navigation-recovered", nil)
            precondition(nasNotice == nil && rail.frame.maxY == root.bounds.height - 58)
            precondition(!root.hits.contains { $0.tip == L("browse.manageNASShares") || $0.tip == L("network.retryConnectionNow") })
            let grouped = MusicPlan(choices: [MusicChoice(keys: candidates.keys[0] + candidates.keys[1], reason: reason)])
            precondition(stationSummary(grouped).hasPrefix(L("forYou.albums", albumCountText(1)) + " · " + trackCountText(2)))
            let before = now?.id
            let mode = luckyMode
            let card = page.hits.first { $0.tip == radio.request }!
            precondition(page.visibleRect.contains(card.r))
            let playRadio = page.hits.first { $0.tip == L("forYou.playStation") }!
            precondition(page.hit(P(x: playRadio.r.midX, y: playRadio.r.midY)) == page.hits.firstIndex { $0.tip == playRadio.tip })
            card.click()
            precondition(currentStation?.id == radio.id && now?.id == before && lucky.recommendations == nil)
            snap("station-detail", nil)
            precondition(page.hits.contains { $0.tip == L("forYou.configure") })
            page.hits.first { $0.tip == L("artistEdit.playAll") }!.click()
            precondition(currentStation?.id == radio.id && now?.id == candidates.keys[0][0])
            precondition(activeStation?.id == radio.id && playing)
            snap("station-playing", nil)
            page.hits.first { $0.tip == L("menu.pause") }!.click()
            precondition(!playing && activeStation?.id == radio.id)
            back()
            snap("station-paused", nil)
            page.hits.first { $0.tip == L("forYou.resume") }!.click()
            precondition(playing && currentStation == nil && now?.id == candidates.keys[0][0])
            snap("station-active", nil)
            bar.hits.first { $0.tip == L("forYou.radio", radio.request) }!.click()
            precondition(currentStation?.id == radio.id)
            next(auto: true)
            precondition(activeStation?.id == radio.id)
            precondition(now?.id == candidates.keys[1][0] && section == recommendationsSection)
            next(auto: true)
            precondition(!playing && luckyMode == mode && activeStation == nil)
            back()
            precondition(currentStation == nil && section == recommendationsSection)
            snap("station-return", nil)
            root.hits.first { $0.tip == L("lucky.restore") }!.click()
            checkStationControls(snap)
            playRadio.click()
            precondition(section == recommendationsSection && currentStation == nil && playing && activeStation?.id == radio.id)
            startLucky(.albums)
            await until { lucky.pending == nil && lucky.recommendations == nil }
            precondition(section == luckySection && luckyMode == .albums && activeStation == nil)
            restoreLucky(resume: false)
            navigate(recommendationsSection)
            await until { catalog.hasDailyPicks }
            page.hover = nil
            snap("station-home", nil)
            page.hover = page.hits.firstIndex { $0.tip.hasSuffix(reason) }
            snap("station-hover", nil)
            page.hover = nil
            page.hits.first { $0.tip == L("forYou.next") }!.click()
            precondition(pickPage == 1)
            music.cache = MusicCache(daily: plan)
            refreshRecommendations()
            await until { catalog.picks?.choices.count == 2 }
            snap("navigation-cached", nil)
            prefs.keepListens = true
            page.hits.first { $0.tip.hasSuffix(reason) }!.click()
            precondition(listeningRun?.value.source == .recommended && now?.id == candidates.keys[0][0])
            precondition(section == recommendationsSection && luckyMode == .albums && activeStation == nil)
            snap("forYou", nil)
            rollLucky()
            precondition(now?.id == candidates.keys[1][0] && music.task == nil)
            restoreLucky(resume: false)
            precondition(prefs.queue == originalQueue && !playing && listeningRun == nil)
            var summary: [Listen]?
            listeningJournal().recent(20) { summary = $0 }
            await until { summary != nil }
            precondition(summary!.count == 2 && summary![0].end == .stopped && summary![1].end == .skipped)
            print("Cached picks: prompt redaction, offline reroll, journal and queue restore passed")
            // Render the README from bundled tracks and a simulated recommendation cache.
            let english = AppLanguage.current == .english
            let reasons = english
                ? ["A slow start for the evening", "A brighter turn after the opener", "A quiet finish to your set"]
                : ["从舒缓的旋律开始今晚的聆听", "换一首明亮轻盈的曲子", "用柔和的余韵为今晚收尾"]
            let picks = MusicPlan(choices: zip(candidates.keys, reasons).map { MusicChoice(keys: $0, reason: $1) })
            let requests = english ? ["AI picks for a quiet evening", "A morning by the sea"] : ["AI 选曲 · 安静的夜晚", "海边的清晨"]
            let cache = music.cache
            music.cache = MusicCache(daily: picks, stations: requests.map {
                MusicStation(request: $0, plan: picks, labels: [])
            })
            window.setContentSize(NSSize(width: 1200, height: 790))
            feedback.dismiss()
            page.hover = nil
            refreshRecommendations()
            await until { catalog.hasDailyPicks && catalog.picks?.choices.count == 3 && thumbnails.isEmpty }
            precondition(music.task == nil && !playing)
            await verifyBackgroundPicks(snap)
            music.cache = cache
            refreshRecommendations()
            await verifyMusicSharing()
            await verifyCuration(snap)
            NSApp.terminate(nil)
        }
    }
}
#endif
