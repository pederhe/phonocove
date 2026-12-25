import Cocoa

extension Player {
    func applicationDidFinishLaunching(_ notice: Notification) {
        try? FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        if let state = try? recordStore.read() {
            prefs = state
        }
        prefs.gain = max(0, min(1, prefs.gain))
        if prefs.musicProvider != nil || prefs.musicCacheSaved == true { loadMusicCache() }
        if prefs.uid.isEmpty || !prefs.exclusive { prefs.dop = false }
        prefs.loop = max(0, min(2, prefs.loop))
        prefs.sort = max(0, min(sorts.count - 1, prefs.sort))
        prefs.style = max(0, min(2, prefs.style))
        prefs.seconds = max(0, prefs.seconds)
        engine.volume = prefs.gain
        applyAppearance()
        photos = ["Amber", "Blue", "Sunset"].compactMap { n in
            Bundle.main.url(forResource: n, withExtension: "jpg").flatMap { NSImage(contentsOf: $0) }
        }
        makeMenu()
        let maxSize = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1300, height: 900)
        let w = min(maxSize.width - 40, 1210)
        let h = min(maxSize.height - 32, 822)
        window = NSWindow(
            contentRect: R(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.title = L("app.name")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 940, height: 620)
        root.frame = R(origin: .zero, size: window.frame.size)
        root.autoresizingMask = [.width, .height]
        window.contentView = root
        window.center()
        window.delegate = self
        for v in [rail, scroll, tree, bar, search, vuPanel, timeView, activity, feedback, issue] as [NSView] { root.addSubview(v) }
        root.dragWindow = true
        bar.dragWindow = true
        timeView.wantsLayer = true
        timeView.paint = { [weak self] c in self?.drawTime(c) }
        root.registerForDraggedTypes([.fileURL])
        root.dropFiles = { [weak self] urls in self?.add(urls) }
        root.paint = { [weak self] c in self?.background(c) }
        side.paint = { [weak self] c in self?.paintSide(c) }
        page.paint = { [weak self] c in self?.paintPage(c) }
        stationSpinner.style = .spinning
        stationSpinner.controlSize = .small
        stationSpinner.isDisplayedWhenStopped = false
        page.addSubview(stationSpinner)
        _ = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in
            guard let self, self.music.task?.station != nil else { return }
            self.layoutNotices()
        }
        for field in [albumTitleField, albumInfoField] {
            field.isSelectable = true
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            page.addSubview(field)
        }
        albumTitleField.font = .systemFont(ofSize: 25, weight: .bold)
        albumInfoField.font = .systemFont(ofSize: 14)
        albumInfoField.textColor = .secondaryLabelColor
        folders.paint = { [weak self] c in self?.paintFolders(c) }
        bar.paint = { [weak self] c in self?.transport(c) }
        search.placeholderString = L("menu.search")
        search.toolTip = L("menu.searchSongsAlbumsOrArtistsBy")
        search.setAccessibilityLabel(L("menu.searchLibrary"))
        search.controlSize = .large
        search.font = .systemFont(ofSize: 13)
        search.delegate = self
        search.focusRingType = .none
        library.changed = { [weak self] in self?.rescan() }
        library.connectionChanged = { [weak self] in self?.updateNASStatus() }
        engine.nextTrack = { [weak self] in self?.queueNext() }
        engine.onTransition = { [weak self] t in
            guard let s = self else { return }
            s.joinPlayCount(t)
            s.listeningRun?.join()
            s.closeListen(.finished)
            if s.prefs.loop != 2 || s.now?.id != t.id {
                s.consumePriority()
                s.rememberCurrent()
                let wrap = s.cursor + 1 >= s.queue.count
                if wrap && s.prefs.shuffle { s.wrapQueue() }
                let i = wrap ? 0 : s.cursor + 1
                if s.queue.indices.contains(i), s.queue[i].id == t.id {
                    s.cursor = i
                } else if let k = s.queue.firstIndex(where: { $0.id == t.id }) {
                    s.cursor = k
                } else {
                    s.pause()
                    return
                }
            }
            s.preview = nil
            s.position = 0
            s.beginListen(t, from: 0, continuing: false, source: s.prefs.loop == 2 ? .repeated : .queue)
            s.started(t)
        }
        engine.onBuffering = { [weak self] waiting in
            self?.buffering = waiting
            self?.redraw()
        }
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
            [weak self] _ in
            guard let self else { return }
            self.pause()
            self.dopVolume = DoPVolumeCheck()
            self.save(true)
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            _ = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                self?.updateNASStatus()
                self?.redraw()
            }
        }
        #if DEBUG
            if ProcessInfo.processInfo.environment["PHONOCOVE_TEST"] == nil { setupMedia() }
        #else
            setupMedia()
        #endif
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let s = self, NSApp.keyWindow === s.window, !(s.window.firstResponder is NSTextView) else { return e }
            if e.keyCode == 0 && e.modifierFlags.intersection([.command,.control,.option]) == .command,
               !s.albums, !s.onPeople, !s.showingCards, !s.full, !s.mini {
                s.selectedRows = IndexSet(integersIn: s.selected.indices)
                s.page.needsDisplay = true
                return nil
            }
            guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            switch e.keyCode {
            case 49: s.toggle()
            case 123: s.seek(s.elapsed - 5)
            case 124: s.seek(s.elapsed + 5)
            case 126: s.gain(Double(s.prefs.gain) + 0.03)
            case 125: s.gain(Double(s.prefs.gain) - 0.03)
            case 53:
                if !s.selectedRows.isEmpty { s.selectedRows = []; s.page.needsDisplay = true } else { s.back() }
            default: return e
            }
            return nil
        }
        #if DEBUG
            if ProcessInfo.processInfo.environment["PHONOCOVE_TEST"] == nil { window.makeKeyAndOrderFront(nil) }
        #else
            window.makeKeyAndOrderFront(nil)
        #endif
        window.makeFirstResponder(nil)
        layout()
        updateNASStatus()
        library.load()
        restoreSharing()
        if recordStore.unavailable { message(L("menu.couldntReadTrackIDsRestoreA"), .failure) }
        #if DEBUG
            if testing() { return }
        #endif
        NSApp.activate(ignoringOtherApps: true)
    }
    func back() {
        if mini {
            toggleMini()
        } else if full {
            full = false
            layout()
        } else if section == recommendationsSection && currentStation != nil {
            showStation(nil)
        } else if detail != nil {
            detail = nil
            layout()
            scroll.contentView.scroll(to: albumScroll)
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if inShelf {
            shelfBack()
        } else if section == luckySection {
            restoreLucky()
        } else if section == 2 && artistID != nil {
            if quality != .any { applyQuality(.any) } else { returnToPeople() }
        } else if section == 7 {
            returnFromQueue()
        } else if !query.isEmpty {
            query = ""
            search.stringValue = ""
            recompute(top: true)
        } else if quality != .any {
            applyQuality(.any)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        musicBridge?.stop()
        musicBridge = nil
        let inFlight = music.task != nil
        cancelMusicJob()
        samplePlayCount()
        closeListen(.quit)
        // Start the last batch alongside the existing state save. Quit may
        // be called inside a main-queue job, so neither worker needs a reply
        // from the main queue, even when AppKit is running a modal loop.
        let deadline = DispatchTime.now() + 0.45
        let remaining = DispatchGroup()
        if let journal {
            remaining.enter()
            journal.finish { remaining.leave() }
        }
        if inFlight {
            remaining.enter()
            music.worker.async { remaining.leave() }
        }
        rememberShelfPosition()
        save(true)
        library.cancel()
        analysis?.cancel()
        engine.shutdown()
        _ = remaining.wait(timeout: deadline)
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        add(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: .success)
    }
    func applyAppearance() {
        NSApp.appearance = prefs.style == 0 ? nil : NSAppearance(named: prefs.style == 1 ? .aqua : .darkAqua)
        redraw()
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { settingsWindow?.window.close() }
    }

    func makeMenu() {
        let m = NSMenu()
        func group(_ title: String) -> NSMenu {
            let sub = NSMenu(title: title)
            m.sub(title, sub)
            sub.title = title
            return sub
        }
        let a = group(L("app.name"))
        a.option(L("menu.aboutPhonoCove")) {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let summary = NSAttributedString(string: L("app.intro"), attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
            ])
            NSApp.orderFrontStandardAboutPanel(options: [.credits: summary])
        }
        a.sep()
        a.option(L("browse.settings") + "…", false, ",") { self.showSettings() }
        a.option(L("menu.audioOutput")) { self.showSettings(.output) }
        a.option(L("language.title") + "…") { self.showSettings(.general) }
        a.sep()
        a.option(L("menu.hidePhonoCove"), false, "h") { NSApp.hide(nil) }
        a.option(L("menu.quitPhonoCove"), false, "q") { NSApp.terminate(nil) }
        let f = group(L("menu.library"))
        f.option(L("menu.addMusic"), false, "o") { self.addFiles() }
        f.option(L("menu.addNASFolder")) { self.addNAS() }
        f.option(L("menu.addDemoTracks")) { self.demo() }
        f.option(L("menu.refreshLibrary"), false, "r") { self.library.refresh(.incremental) }
        f.option(L("menu.fullLibraryScan"), false, "R") { self.library.refresh(.full) }.keyEquivalentModifierMask = [.command, .shift]
        f.option(L("menu.newPlaylist"), false, "n") { self.newList() }
        f.option(L("menu.importM3UM3U8")) { self.importM3U() }
        f.option(L("menu.exportCurrentListAsM3UM3U8")) { self.exportM3U(self.selected, self.title) }
        f.option(L("menu.newSmartPlaylist")) { self.smartEditor() }
        f.sep()
        f.option(L("menu.libraryTools")) { self.libraryTools().show() }
        f.option(L("curation.title")) { self.showCuration() }
        f.option(L("listens.title")) { self.listeningMenu().show() }
        f.option(L("music.title")) { self.musicMenu().show() }
        f.option(L("menu.backUpLibrary")) { self.exportLibraryBackup() }
        f.option(L("menu.restoreLibrary")) { self.restoreLibraryBackup() }
        f.sep()
        f.option(L("menu.closeWindow"), false, "w") { (NSApp.keyWindow ?? self.window).performClose(nil) }
        let e = group(L("menu.edit"))
        for (name, key, sel) in [
            (L("menu.undo"), "z", "undo:"), (L("menu.cut"), "x", "cut:"), (L("menu.copy"), "c", "copy:"), (L("menu.paste"), "v", "paste:"),
            (L("menu.selectAll"), "a", "selectAll:"),
        ] {
            e.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
        }
        e.option(L("menu.search"), false, "f") {
            if self.mini { self.toggleMini() }
            self.full = false
            self.sidebar = true
            self.layout()
            self.window.makeFirstResponder(self.search)
            self.search.selectText(nil)
        }
        let p = group(L("menu.playback"))
        p.option(L("menu.switchLevelMatchedAB"), false, "b") { self.switchComparison() }
        p.option(L("menu.exitABComparison")) { self.restoreComparison() }
        p.option(L("menu.advancedAudio")) { self.audioMenu().show() }
        p.option(L("menu.playbackDiagnostics")) { self.showDiagnostics() }
        p.sep()
        p.option(L("menu.playOrPause")) { self.toggle() }
        p.option(L("menu.previousTrack"), false, "\u{F702}") { self.prev() }
        p.option(L("menu.nextTrack"), false, "\u{F703}") { self.next() }
        p.option(L("lucky.title"), false, "d") { self.showLucky() }.keyEquivalentModifierMask = [.command, .shift]
        p.option(L("menu.toggleFavorite"), false, "l") { if let t = self.now { self.like(t) } }
        p.option(L("menu.clearQueue")) { self.clearQueue() }
        p.option(L("player.playQueue"), false, "j") { self.showQueue() }
        let view = group(L("menu.view"))
        view.option(L("menu.nowPlaying"), false, "p") { self.toggleFull() }
        view.option(L("menu.toggleMiniPlayer"), false, "m") { self.toggleMini() }.keyEquivalentModifierMask = [.command, .shift]
        view.option(L("menu.toggleSidebar"), false, "s") {
            self.sidebar.toggle()
            self.layout()
        }.keyEquivalentModifierMask = [.command, .control]
        view.option(L("menu.minimize"), false, "m") { self.window.miniaturize(nil) }
        view.option(L("menu.toggleFullScreen"), false, "f") { self.window.toggleFullScreen(nil) }.keyEquivalentModifierMask = [
            .control, .command,
        ]
        NSApp.mainMenu = m
    }
    func addFiles(from parent: NSWindow? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("menu.addToLibrary")
        panel.message = L("menu.chooseMusicFilesOrFoldersPhonoCove")
        panel.beginSheetModal(for: parent ?? window) { [weak self] result in if result == .OK { self?.add(panel.urls) } }
    }
    func add(_ urls: [URL]) {
        let lists = urls.filter { ["m3u","m3u8"].contains($0.pathExtension.lowercased()) }
        let sources = urls.filter { !["m3u","m3u8"].contains($0.pathExtension.lowercased()) }
        if !lists.isEmpty {
            if !sources.isEmpty || pendingRestore || library.scanning { pendingPlaylists += lists }
            else { for url in lists { readPlaylist(url) } }
        }
        guard !sources.isEmpty else { return }
        importMusic(sources)
        updateNASStatus()
    }
    func demo() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Demo") else { return }
        let local = demoRoot
        do {
            if !FileManager.default.fileExists(atPath: local.path) {
                try FileManager.default.copyItem(at: folder, to: local)
            }
            add([local])
            message(L("menu.demoTracksAdded"))
        } catch { message(L("menu.couldntAddTheDemoTracksCheck"), .failure) }
    }
    func toggleFull() {
        if mini {
            toggleMini()
            return
        }
        guard now != nil else {
            message(L("menu.selectASongFirst"))
            return
        }
        full.toggle()
        layout()
    }
    func returnFromQueue() {
        if previous == luckySection && (lucky.original == nil || lucky.recommendations != nil) { previous = 1 }
        let scope = previous == categorySection ? shelfRequest.category : nil
        if let scope, scope.kind == .custom, !prefs.browsing.saved.contains(where: { $0.id.uuidString == scope.value }) {
            navigate(categorySection)
        } else {
            navigate(previous, category: scope)
        }
    }
    func showQueue() {
        if mini { toggleMini() }
        if section == 7 && !full { returnFromQueue() } else { navigate(7) }
    }
    func toggleMini() {
        if window.styleMask.contains(.fullScreen) {
            message(L("menu.exitFullScreenFirst"))
            return
        }
        mini.toggle()
        if mini {
            normalFrame = window.frame
            window.minSize = NSSize(width: 605, height: 98)
            window.maxSize = NSSize(width: 950, height: 98)
            window.level = .floating
            window.setFrame(R(x: normalFrame.midX - 325, y: normalFrame.midY - 49, width: 650, height: 98), display: true)
        } else {
            window.maxSize = NSSize(width: 32000, height: 32000)
            window.minSize = NSSize(width: 940, height: 620)
            window.level = .normal
            window.setFrame(normalFrame, display: true)
        }
        layout()
    }
    func windowDidResize(_ notification: Notification) { layout() }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateVU() }
    func windowDidBecomeKey(_ notification: Notification) { presentCurationOffer() }
    func windowDidBecomeMain(_ notification: Notification) { updateSidebarState() }
    func windowDidResignMain(_ notification: Notification) { updateSidebarState() }
    func updateSidebarState() {
        side.needsDisplay = true
        search.needsDisplay = true
        root.needsDisplay = true
    }
    func redraw() {
        if window != nil {
            updateVU()
            positionTime()
        }
        refreshVolumePopover()
        for v in [root, side, page, folders, bar, timeView] { v.needsDisplay = true }
    }
    var left: CGFloat { sidebar ? 234 : 34 }
    var treeW: CGFloat { section == 4 && !library.tracks.isEmpty ? 214 : 0 }
    var gap: CGFloat { 20 }
    var cols: Int { max(2, Int((page.bounds.width + gap) / 222)) }
    var tile: CGFloat { floor((page.bounds.width - CGFloat(cols - 1) * gap) / CGFloat(cols)) }
    var rowTop: CGFloat { onProfile ? profileTop + 32 : (detail != nil ? 194 : 32) }
    var welcome: Bool { library.tracks.isEmpty && (section <= 4 || section == categorySection) && query.isEmpty }
    func layoutSidebar() {
        let bottom: CGFloat = nasNotice == nil ? 58 : 105
        rail.frame = R(x: 8, y: 117, width: 184, height: max(1, root.bounds.height - 117 - bottom))
        side.frame = R(
            x: 0, y: 0, width: 184, height: max(rail.bounds.height, playlistsTop + 28 + CGFloat(max(prefs.lists.count, 1)) * sideStep))
        side.needsDisplay = true
    }
    func layout() {
        guard window != nil else { return }
        volumePopover?.close()
        let w = root.bounds.width
        let h = root.bounds.height
        if now == nil { full = false }
        let normal = !mini && !full
        rail.isHidden = !normal || !sidebar
        search.isHidden = rail.isHidden
        scroll.isHidden = !normal
        tree.isHidden = !normal || treeW == 0
        bar.isHidden = full && !mini
        if normal {
            presentCurationOffer()
            search.frame = R(x: 10, y: 47, width: 180, height: 32)
            layoutSidebar()
            let sy: CGFloat = 112
            let sh = max(1, h - sy - 86)
            tree.frame = R(x: left, y: sy, width: max(1, treeW - 20), height: sh)
            folders.frame = R(x: 0, y: 0, width: tree.frame.width, height: max(sh, 43 + CGFloat(catalog.tree.count) * 35))
            scroll.frame = R(x: left + treeW, y: sy, width: max(1, w - left - treeW - 34), height: sh)
            // A non-overlay scrollbar can appear or disappear as the grid changes.
            for _ in 0..<2 {
                let contentWidth = max(1, scroll.contentSize.width)
                page.setFrameSize(NSSize(width: contentWidth, height: max(page.frame.height, sh)))
                let lines = CGFloat((catalog.albums.count + cols - 1) / cols)
                let ph: CGFloat
                if section == recommendationsSection { ph = recommendationHeight }
                else if showingCards { ph = categoryHeight }
                else if onPeople { ph = peopleHeight }
                else if albums { ph = lines * (tile + 79) + 8 + (onProfile ? profileTop : 0) }
                else { ph = rowTop + CGFloat(selected.count) * 52 + discHeaderHeight + 12 }
                page.setFrameSize(NSSize(width: contentWidth, height: max(sh, ph)))
                if scroll.contentSize.width == contentWidth { break }
            }
        }
        layoutAlbumText()
        layoutStationProgress()
        if mini {
            bar.frame = root.bounds
        } else {
            let bw = min(w - left - 22, 1080)
            bar.frame = R(x: left + (w - left - 34 - bw) / 2, y: h - 85, width: bw, height: 78)
        }
        layoutNotices()
        redraw()
    }
    func tick() { timeView.needsDisplay = true }
}
#if DEBUG
    _ = began
#endif
if CommandLine.arguments.dropFirst().first == "--music-mcp" {
    MusicRPC.serve(in: homeDir)
    exit(0)
}
let app = NSApplication.shared
let player = Player()
app.setActivationPolicy(.regular)
app.delegate = player
app.run()
