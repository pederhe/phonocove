#if DEBUG
    import Cocoa
    import CoreAudio
    let began = ProcessInfo.processInfo.systemUptime
    extension Player {
        private func checkSidebarMenus() {
            let screen = R(x: -1440, y: -150, width: 1440, height: 850)
            let sources = sourceMenu()
            precondition(sources.items.map { $0.isSeparatorItem ? "-" : $0.title } == [
                L("menu.addMusic"), L("menu.addNASFolder"), "-", L("menu.addDemoTracksLabel"), "-", L("menu.manageSources")
            ])
            let open = NSApp.mainMenu!.items[1].submenu!.item(withTitle: L("menu.addMusic"))!
            precondition(open.keyEquivalent == "o" && open.keyEquivalentModifierMask == .command)
            for menu in [sources, libraryTools()] {
                menu.update()
                let size = menu.size
                precondition(size.width > 0 && size.height > 100)
                // Leave several rows below the button, but less than a whole menu.
                let button = R(x: -90, y: screen.minY + 94, width: 32, height: 34)
                let up = NSMenu.popupOrigin(for: size, at: button, in: screen)
                precondition(up.y - size.height >= button.maxY && up.y <= screen.maxY)
                precondition(up.x >= screen.minX && up.x + size.width <= screen.maxX)
                let high = button.offsetBy(dx: -500, dy: 540)
                let down = NSMenu.popupOrigin(for: size, at: high, in: screen)
                precondition(down.y <= high.minY && down.y - size.height >= screen.minY)
                let middle = R(x: -700, y: screen.midY, width: 32, height: 34)
                let tall = NSSize(width: size.width, height: 680)
                let shifted = NSMenu.popupOrigin(for: tall, at: middle, in: screen)
                precondition(shifted.y <= screen.maxY && shifted.y - tall.height >= screen.minY)
                print("Menu placement passed", menu.items[0].title, size)
            }
        }

        private func checkScanShortcuts() {
            let menu = NSApp.mainMenu!
            func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, _ expected: String) {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 15)!
                precondition(menu.performKeyEquivalent(with: event))
                precondition(library.scanning && library.status == expected)
            }
            press("r", .command, L("library.checkingChangedFolders"))
            press("R", [.command, .shift], L("library.checkingMusicSources"))
            print("Library shortcuts passed: quick refresh and full scan")
        }

        private func checkSettings(_ snap: (String, NSView?) -> Void) {
            let defaults = UserDefaults.standard
            let key = "PhonoCoveSettingsPane"
            let old = defaults.string(forKey: key)
            defaults.removeObject(forKey: key)
            defer { defaults.set(old, forKey: key) }
            prefs.style = 1
            applyAppearance()
            snap("before-settings", nil)
            root.hits.first { $0.tip == L("browse.settings") }!.click()
            let settings = settingsWindow!
            let content = settings.window.contentView!
            let tabs = content.subviews.compactMap { $0 as? NSButton }
            let scroll = content.subviews.compactMap { $0 as? NSScrollView }.first!
            let shortcut = NSApp.mainMenu!.items.first!.submenu!.items.first { $0.keyEquivalent == "," } as! MenuAction
            precondition(shortcut.keyEquivalentModifierMask == .command && settings.pane == .general)
            shortcut.activate()
            precondition(settingsWindow === settings && tabs.count == SettingsPane.allCases.count)
            func controls<T: NSControl>(_ type: T.Type) -> [T] {
                scroll.documentView!.subviews.compactMap { $0 as? T }
            }
            func select(_ page: SettingsPane) {
                tabs.first { $0.title == page.title }!.performClick(nil)
                precondition(settings.pane == page && tabs.filter { $0.state == .on }.map(\.title) == [page.title])
                precondition((settings.output != nil) == (page == .output))
            }
            func change(_ picker: NSPopUpButton, _ index: Int) {
                picker.selectItem(at: index)
                precondition(picker.sendAction(picker.action, to: picker.target))
            }
            let device = OutputDevice(uid: "test.dac", name: "USB DAC · Long device name for display testing",
                                      rates: [44100, 176400], rate: 44100, dopFormats: [.dsd64])
            for page in SettingsPane.allCases {
                select(page)
                settings.output?.loadTestDevice(device)
                snap("settings-" + page.rawValue, content)
                let doc = scroll.documentView!
                for view in doc.subviews {
                    precondition(view.frame.minX >= 0 && view.frame.maxX <= doc.bounds.maxX + 1)
                    precondition(view.frame.minY >= doc.bounds.minY && view.frame.maxY <= doc.bounds.maxY + 1)
                }
            }
            select(.output)
            settings.output?.loadTestDevice(device)
            let dop = controls(NSButton.self).first { $0.title.contains("DoP") }!
            precondition(!dop.isEnabled)
            let devicePicker = controls(NSPopUpButton.self).first!
            change(devicePicker, 2)
            precondition(prefs.uid == device.uid && dop.isEnabled)
            let exclusive = controls(NSButton.self).first { $0.title == L("output.exclusiveOutput") }!
            precondition(prefs.exclusive && prefs.automaticExclusive == true && prefs.match)
            exclusive.performClick(nil)
            precondition(!prefs.exclusive && prefs.automaticExclusive == false)
            exclusive.performClick(nil)
            precondition(prefs.exclusive && !prefs.dop)
            change(devicePicker, 0)
            precondition(!dop.isEnabled && prefs.uid.isEmpty)
            select(.general)
            let styles = controls(NSButton.self).filter { !($0 is NSPopUpButton) }
            precondition(styles.count == 3)
            styles.first { $0.title == L("menu.dark") }!.performClick(nil)
            snap("settings-general-dark", content)
            precondition(prefs.style == 2)
            precondition(styles.filter { $0.state == .on }.map(\.title) == [L("menu.dark")])
            library.hide(library.tracks[0])
            let manage = sourceMenu().item(withTitle: L("menu.manageSources")) as! MenuAction
            manage.activate()
            precondition(settings.pane == .library && library.hiddenCount == 1)
            let restore = controls(NSButton.self).first { $0.title == L("menu.restoreHiddenSongs", 1) }!
            restore.performClick(nil)
            precondition(library.hiddenCount == 0 && library.tracks.count == 3)
            select(.general)
            select(.library)
            precondition(curationOffer == nil && curationWindow == nil)
            let openCenter = controls(NSButton.self).first { $0.title == L("action.open") }!
            precondition(openCenter.accessibilityLabel() == L("sharing.openCuration") && openCenter.isEnabled)
            openCenter.performClick(nil)
            precondition(curationWindow != nil && musicBridge == nil)
            curationWindow?.window.close()
            let scan = controls(NSPopUpButton.self).first!
            change(scan, 2)
            precondition(library.network.minutes == 60)
            precondition(!controls(NSSwitch.self).first!.isEnabled)
            snap("settings-library-dark", content)
            select(.recommendations)
            change(controls(NSPopUpButton.self).first!, MusicProvider.allCases.count)
            precondition(chosenProvider == .claude && prefs.updateDaily == false && music.task == nil)
            select(.privacy)
            select(.recommendations)
            precondition(!controls(NSSwitch.self).first!.isEnabled)
            change(controls(NSPopUpButton.self).first!, 0)
            precondition(chosenProvider == nil)
            select(.privacy)
            let sharing = controls(NSSwitch.self).first { $0.accessibilityLabel() == L("sharing.enabled") }!
            precondition(sharing.isEnabled && sharing.state == .off && controls(NSPopUpButton.self).isEmpty)
            let permissionTitles = [L("sharing.music"), L("sharing.metadata"), L("sharing.proposals")]
            let boxes = controls(NSButton.self).filter { permissionTitles.contains($0.title) }
            precondition(boxes.map(\.title) == permissionTitles && boxes.allSatisfy { $0.isEnabled && $0.state == .off })
            precondition(!controls(NSButton.self).contains { $0.title == L("sharing.reset") || $0.title == L("sharing.copy") })
            let local = controls(NSButton.self).first { $0.title == L("sharing.agent") }!
            precondition(local.state == .off && local.isEnabled)
            local.performClick(nil)
            precondition(mcp.selection.permissions.agent && !mcp.selection.active && musicBridge == nil)
            local.performClick(nil)
            precondition(mcp.selection.permissions == MCPPermissions())
            // Editing while off is inert. Each checkbox changes only its own grant.
            boxes[2].performClick(nil)
            precondition(mcp.selection.permissions == MCPPermissions(proposals: true) && musicBridge == nil && MusicBridge.current(in: homeDir) == nil)
            func switchMCP(_ enabled: Bool) {
                sharing.state = enabled ? .on : .off
                precondition(sharing.sendAction(sharing.action, to: sharing.target))
                precondition(mcp.selection.enabled == enabled)
            }
            switchMCP(true)
            let sharedKey = musicBridge!.session
            boxes[1].performClick(nil)
            boxes[0].performClick(nil)
            let all = MCPPermissions(music: true, metadata: true, proposals: true)
            precondition(mcp.selection.permissions == all && musicBridge?.session == sharedKey)
            switchMCP(false)
            restoreSharing()
            precondition(!mcp.selection.enabled && mcp.selection.permissions == all && musicBridge == nil)
            switchMCP(true)
            let resumed = musicBridge!.session
            precondition(mcp.selection.permissions == all && resumed != sharedKey)
            select(.general)
            select(.privacy)
            snap("settings-permissions", content)
            precondition(controls(NSButton.self).filter { $0.state == .on }.map(\.title) == permissionTitles)
            controls(NSButton.self).first { $0.title == L("sharing.openCuration") }!.performClick(nil)
            precondition(curationWindow != nil && musicBridge?.session == resumed)
            curationWindow?.window.close()
            precondition(saveSharing(.init()))
            precondition(musicBridge == nil && MusicBridge.current(in: homeDir) == nil)
            let keep = controls(NSSwitch.self).first { $0.accessibilityLabel() == L("listens.enable") }!
            keep.state = .on
            precondition(keep.sendAction(keep.action, to: keep.target) && prefs.keepListens == true)
            select(.playback)
            let selectors = controls(NSPopUpButton.self)
            change(selectors[0], 2)
            change(selectors[1], 1)
            select(.privacy)
            select(.playback)
            let memory = controls(NSPopUpButton.self).last!
            precondition(memory.isEnabled)
            change(memory, 2)
            save(true)
            let stored = try! recordStore.read()
            precondition(stored.style == 2 && stored.keepListens == true && stored.listening?.memory == 512)
            precondition(stored.listening?.replay == 2 && stored.listening?.preload == 1)
            settings.window.close()
            precondition(settingsWindow == nil)
            shortcut.activate()
            precondition(settingsWindow !== settings && settingsWindow?.pane == .playback)
            settingsWindow?.window.close()
            print("Settings: gear, shortcut, six panes, output safety, preferences and reopening passed")
        }

        private func checkMixedDoPPlayback(_ dsd: Track) {
            let pcm = Track(path: "/example/album.flac", title: "PCM", artist: "Demo", album: "Album",
                            format: "FLAC", rate: 44100, bits: 16, duration: 120)
            var warnings = [DoPVolumeCheck.Warning]()
            var accept = true
            simulatePlayback = true
            simulatedDoPResponse = { warnings.append($0); return accept }
            defer {
                pause()
                simulatedDoPResponse = nil
                simulatePlayback = false
                dopVolume = DoPVolumeCheck()
            }
            prefs.shuffle = false
            prefs.loop = 0
            prefs.gain = 0.4
            func advance() {
                stopped()
                next(auto: true)
            }
            play([dsd, pcm, dsd, pcm, dsd, dsd], 0)
            precondition(playing && usesDoP && warnings == [.device])
            for index in 1...5 {
                advance()
                precondition(playing && cursor == index && warnings == [.device])
            }
            jumpQueue(1)
            gain(0.05)
            gain(0.25)
            next()
            precondition(usesDoP && playing && warnings.count == 1)

            // Lower the volume after PCM has started. Cancel must stop the
            // transition, and only a subsequent explicit confirmation resumes.
            prev()
            gain(0.10)
            accept = false
            advance()
            precondition(!playing && usesDoP && warnings == [.device, .lowPCM(0.10)])
            accept = true
            toggle()
            precondition(playing && warnings.count == 3 && warnings.last == .lowPCM(0.10))
            pause()
            toggle()
            precondition(playing && warnings.count == 3)

            jumpQueue(1)
            gain(0)
            advance()
            precondition(!playing && prefs.gain == 0 && warnings.count == 3)
            gain(0.4)
            toggle()
            precondition(playing && warnings.count == 4 && warnings.last == .device)

            var quiet = pcm
            quiet.fields = ["replaygaintrackgain": "-18 dB"]
            listening.replay = 1
            play([quiet, dsd], 0)
            advance()
            guard case .lowPCM(let level) = warnings.last else { fatalError("Missing ReplayGain warning") }
            precondition(playing && warnings.count == 5 && level > 0.05 && level < 0.051)
            print("Mixed DoP/PCM: automatic and manual changes, volume, cancel, resume, mute and ReplayGain passed")
        }

        private func checkVolume(_ snap: (String, NSView?) -> Void) {
            let initial = prefs.gain
            let speaker = bar.hits.first { $0.tip == L("volume.adjust", OutputPath.percent(initial)) }!
            precondition(bar.wheel?.area == speaker.r && !bar.hits.contains { $0.drag != nil })
            let panel = volumePanel()
            root.addSubview(panel)
            snap("volume-panel", panel)
            let rect = panel.hits.first { $0.drag != nil }!.r
            precondition(rect.height > rect.width && panel.wheel?.area.contains(rect) == true)
            func mouse(_ type: NSEvent.EventType, _ fraction: CGFloat) -> NSEvent {
                let point = P(x: rect.midX, y: rect.maxY - rect.height * fraction)
                return NSEvent.mouseEvent(with: type, location: panel.convert(point, to: nil), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            panel.mouseDown(with: mouse(.leftMouseDown, 0.5))
            precondition(prefs.gain == 0.5)
            panel.mouseDragged(with: mouse(.leftMouseDragged, -0.1))
            precondition(prefs.gain == 0)
            panel.mouseDragged(with: mouse(.leftMouseDragged, 1.1))
            precondition(prefs.gain == 1)
            panel.mouseDragged(with: mouse(.leftMouseDragged, 0.75))
            precondition(prefs.gain == 0.75)
            snap("volume-drag", panel)
            panel.mouseUp(with: mouse(.leftMouseUp, 0.5))
            precondition(prefs.gain == 0.5 && panel.sliding == nil)
            panel.hits.first { $0.tip == L("volume.mute") }!.click()
            snap("volume-mute", panel)
            precondition(prefs.gain == 0 && prefs.gainBeforeMute == 0.5)
            var switched = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
            let originalUID = switched.uid
            switched.switchOutput(to: "test.other", name: "其他设备")
            precondition(switched.gain == 0 && switched.gainBeforeMute == 0.25)
            switched.switchOutput(to: originalUID, name: "原设备")
            precondition(switched.gain == 0 && switched.gainBeforeMute == 0.5)
            panel.hits.first { $0.tip == L("volume.unmute", OutputPath.percent(0.5)) }!.click()
            precondition(prefs.gain == 0.5)
            let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)!
            bar.wheel!.scroll(NSEvent(cgEvent: scroll)!)
            precondition(abs(abs(prefs.gain - 0.5) - 0.01) < 0.0001)
            panel.removeFromSuperview()
            gain(CGFloat(initial))
            precondition(!volumeLocked)
            print("Drag, scroll, mute, device-specific restore and vertical slider passed")
        }

        func testing() -> Bool {
            let env = ProcessInfo.processInfo.environment
            guard let target = env["PHONOCOVE_TEST"], env["PHONOCOVE_HOME"] != nil else { return false }
            let dir = URL(fileURLWithPath: target, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            func delay(_ t: Double, _ block: @escaping () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: block)
            }
            func snap(_ name: String, _ v: NSView? = nil) {
                let view = v ?? root
                window.displayIfNeeded()
                view.layoutSubtreeIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("bitmap") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try! bitmap.representation(using: .png, properties: [:])!.write(
                    to: dir.appendingPathComponent(name + ".png"))
            }
            var timeout = 0
            func wait(_ cond: @escaping () -> Bool, _ run: @escaping () -> Void) {
                timeout += 1
                if timeout > 1200 { fatalError("timeout \(self.library.status) \(self.catalog.display.count)") }
                if cond() { run() } else { delay(0.02) { wait(cond, run) } }
            }
            let t0 = ProcessInfo.processInfo.systemUptime
            print("ready \(t0-began)")
            if let expected = env["PHONOCOVE_EXPECT_LANGUAGE"] {
                precondition(AppLanguage.current.rawValue == expected)
                let isEnglish = expected == "en"
                precondition(window.title == (isEnglish ? "PhonoCove" : "留声湾"))
                precondition(search.placeholderString == (isEnglish ? "Search" : "搜索"))
                precondition(views.first == (isEnglish ? "Recently Added" : "最近添加"))
                precondition(NSApp.mainMenu?.items[1].title == (isEnglish ? "Library" : "曲库"))
                precondition(L("audio.sourceReplaced").contains(isEnglish ? "replaced" : "更换"))
                print("Verified language", expected)
            }
            checkAlbums()
            if let fixture = env["CHECK_FIDELITY"] {
                delay(0.3) {
                    try! self.checkFidelity(fixture, snap: snap)
                    NSApp.terminate(nil)
                }
                return true
            }
            precondition(section == recommendationsSection && currentStation == nil)
            precondition(demoRoot == homeDir.appendingPathComponent("留声湾试听", isDirectory: true))
            if env["CHECK_VU"] != nil {
                demo()
                wait({
                    let songs = self.catalog.byID.entries
                    return songs.count == 3 && !self.library.scanning && songs.allSatisfy { self.art($0) != nil }
                }) {
                    self.feedback.dismiss()
                    self.checkVUPlayer(snap)
                    NSApp.terminate(nil)
                }
                return true
            }
            if env["CHECK_IMPORT_TIP"] != nil {
                let defaults = UserDefaults.standard, key = Self.curationOfferKey
                let old = defaults.object(forKey: key)
                defaults.removeObject(forKey: key)
                let empty = homeDir.appendingPathComponent("Empty")
                let music = homeDir.appendingPathComponent("Albums")
                try! FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
                try! FileManager.default.copyItem(at: Bundle.main.resourceURL!.appendingPathComponent("Demo"), to: music)
                add([empty])
                wait({ !self.library.scanning }) {
                    precondition(self.curationOffer == nil && !defaults.bool(forKey: key))
                    self.add([music])
                    wait({ !self.library.scanning && self.catalog.byID.entries.count == 3 }) {
                        precondition(self.section == recommendationsSection && self.now == nil)
                        precondition(self.curationOffer == .visible && defaults.bool(forKey: key))
                        snap("navigation-import")
                        precondition(self.curationWindow == nil && self.musicBridge == nil)
                        self.root.hits.first { $0.tip == L("curation.organize") }!.click()
                        precondition(self.curationWindow != nil && self.curationOffer == nil)
                        self.curationWindow?.window.close()
                        self.library.remove(music.path)
                        wait({ !self.library.scanning && self.library.tracks.isEmpty }) {
                            self.add([music])
                            wait({ !self.library.scanning && self.library.tracks.count == 3 }) {
                                precondition(self.curationOffer == nil && self.curationWindow == nil)
                                defaults.set(old, forKey: key)
                                print("One-time curation offer: empty folder, first import, open and reimport passed")
                                self.checkScanShortcuts()
                                wait({ !self.library.scanning && self.library.tracks.count == 3 }) { NSApp.terminate(nil) }
                            }
                        }
                    }
                }
                return true
            }
            if env["CHECK_SETTINGS"] != nil {
                demo()
                wait({ self.catalog.byID.entries.count == 3 && !self.library.scanning }) {
                    precondition(self.section == recommendationsSection)
                    self.checkSettings(snap)
                    NSApp.terminate(nil)
                }
                return true
            }
            if env["CHECK_LUCKY"] != nil {
                checkLucky(snap)
                return true
            }
            if env["CHECK_CATEGORIES"] != nil {
                checkCategories(snap)
                return true
            }
            if let wave = env["CHECK_UPGRADE"] {
                try! checkUpgrade(wave)
                return true
            }
            if let expected = env["CHECK_ARTISTS"].flatMap(Int.init) {
                checkArtistRules()
                func checkEdits(_ lead: ArtistCard, _ count: Int) {
                    let kept = self.artistRules
                    var rules = kept
                    rules.separate(lead, credit: "Alan Tam", to: "split:fixture", name: "测试例外")
                    self.changeArtists(rules)
                    wait({ self.catalog.people.count == count + 1 }) {
                        precondition(self.lastArtistEdit?.before == kept)
                        self.changeArtists(kept, undo: true)
                        wait({ self.catalog.people.count == count }) {
                            precondition(self.catalog.people.first { $0.id == lead.id }?.tracks.count == expected)
                            precondition(self.lastArtistEdit == nil && !self.playing)
                            print("Manual artist exception and undo passed")
                            NSApp.terminate(nil)
                        }
                    }
                }
                self.prefs.style = 1
                self.applyAppearance()
                self.navigate(2)
                wait({ !self.library.scanning && self.catalog.people.contains { $0.name == "谭咏麟" } }) {
                    let cards = self.catalog.people
                    let lead = cards.first { $0.name == "谭咏麟" }!
                    let index = self.catalog.byID
                    precondition(cards.filter { $0.name == "谭咏麟" }.count == 1 && lead.tracks.count == expected)
                    for name in ["谭咏麟", "譚詠麟", "Alan Tam", "tyl", "tanyonglin"] {
                        let found = index.matching(index.entries, name, path: false, all: true)
                        precondition(Set(found.map(\.id)).isSuperset(of: Set(lead.tracks.map(\.id))), name)
                        print(name, found.count)
                    }
                    print("Artist tags", lead.person.originals, "total", lead.tracks.count,
                          "formats", Dictionary(grouping: lead.tracks, by: \.format).mapValues(\.count))
                    for card in cards { _ = self.art(card.tracks[0].albumCoverTrack) }
                    delay(0.4) {
                        snap("people")
                        self.page.hits.first { $0.tip == lead.name }!.click()
                        wait({ self.onProfile && self.catalog.albums.count > 0 }) {
                            let albums = self.catalog.albums
                            precondition(self.selected.count == expected)
                            for album in albums { _ = self.art(album.coverTrack) }
                            delay(0.5) {
                                snap("artist")
                                self.viewAlbum(albums[0])
                                snap("artistAlbum")
                                self.back()
                                precondition(self.onProfile)
                                snap("artistReturn")
                                self.page.hits.first { $0.tip == L("artists.allSongs") }!.click()
                                wait({ self.catalog.artistTab == .songs && self.selected.count == expected }) {
                                    self.applyQuality(.dsd)
                                    let n = lead.tracks.filter { $0.isDSD }.count
                                    wait({ self.selected.count == n }) {
                                        self.window.setContentSize(NSSize(width: 940, height: 620))
                                        self.layout()
                                        snap("artistDSD")
                                        self.back()
                                        self.switchArtistTab(.popular)
                                        wait({ self.onPopular && self.selected.isEmpty }) {
                                            snap("artistNew")
                                            self.prefs.playCounts = [lead.tracks[0].id: 3, lead.tracks[1].id: 5]
                                            self.playCountDidChange()
                                            wait({ self.selected.count == 2 }) {
                                                precondition(self.selected.first?.id == lead.tracks[1].id)
                                                self.prefs.style = 2
                                                self.applyAppearance()
                                                snap("artistHot")
                                                self.back()
                                                wait({ self.onPeople && self.catalog.people.count == cards.count }) {
                                                    snap("peopleSmall")
                                                    print("Artist navigation, filter, count refresh and return passed", albums.count, "albums")
                                                    checkEdits(lead, cards.count)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                return true
            }
            if env["CHECK_BACKUP"] != nil {
                checkArtistRules()
                wait({ !self.pendingRestore && !self.library.scanning }) {
                    self.checkBackup()
                    NSApp.terminate(nil)
                }
                return true
            }
            if env["CHECK_DISCS"] != nil {
                navigate(1)
                wait({ !self.library.scanning && self.catalog.display.count == 32 }) {
                    precondition(self.catalog.albums.count == 1)
                    self.prefs.style = 1
                    self.applyAppearance()
                    let album = self.catalog.albums[0]
                    precondition(album.discs.map { $0.range.count } == [16,16])
                    let cover = album.first.albumCoverTrack
                    let keys = [cover,album.songs[0],album.songs[16]]
                    keys.forEach { _ = self.art($0) }
                    wait({ keys.allSatisfy { self.art($0) != nil } }) {
                        snap("wall")
                        self.viewAlbum(album)
                        snap("double")
                        self.scroll.contentView.scroll(to: P(x: 0, y: 885))
                        self.scroll.reflectScrolledClipView(self.scroll.contentView)
                        snap("second")
                        print("Two discs, 16 + 16, shared and per-disc pictures decoded. No playback.")
                        NSApp.terminate(nil)
                    }
                }
                return true
            }
            if let directory = env["DOP_INDEX"] {
                navigate(1)
                self.library.add([URL(fileURLWithPath: directory, isDirectory: true)])
                wait({ !self.library.scanning && self.catalog.display.count == 3 }) {
                    let sources = self.catalog.display
                    precondition(Set(sources.map(\.format)) == Set(["DSD64", "DSD128", "DSD256"]))
                    for f in [Fidelity.dsd64, .dsd128, .dsd256] {
                        precondition(sources.filter(f.matches).count == 1)
                    }
                    precondition(sources.filter(Fidelity.dsd.matches).count == 3 && sources.filter(Fidelity.hiRes.matches).isEmpty)
                    for t in sources {
                        let reader = try! DoPReader(path: t.path, offset: 0)
                        let (format, device) = try! DoPPreflight.inspect(t, uid: "")
                        precondition(format.carrierRate == reader.rate && device == nil)
                        precondition(t.isDSD && t.rate == reader.rate * 16)
                        precondition(abs(Double(reader.totalFrames) / reader.rate - t.duration) < 0.012)
                    }
                    print("DSD import passed", sources.map(\.pretty))
                    NSApp.terminate(nil)
                }
                return true
            }
            if env["DOP_UI"] != nil {
                // Offscreen fixture only. Never open a device, read a song or start the engine.
                delay(0.32) {
                    let original = self.prefs
                    var legacy = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
                    legacy.removeValue(forKey: "directDSD")
                    let decoded = try! JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: legacy))
                    precondition(!decoded.dop && decoded.gain == original.gain)
                    var profiles = decoded
                    profiles.uid = "test.dx5"
                    profiles.gain = 0.8
                    profiles.match = false
                    profiles.exclusive = true
                    profiles.dop = true
                    profiles.switchOutput(to: "test.phones", name: "移动耳机")
                    precondition(!profiles.dop && profiles.exclusive && profiles.automaticExclusive == true && profiles.match && profiles.gain == 0.25)
                    profiles = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(profiles))
                    var safe = profiles
                    safe.switchOutput(to: "test.dx5", name: "DX5 II")
                    precondition(!safe.dop && safe.exclusive && !safe.match && safe.gain == 0.25)
                    safe = profiles
                    safe.gain = 0
                    safe.switchOutput(to: "test.dx5", name: "DX5 II", allowLouder: true)
                    precondition(!safe.dop && safe.gain == 0)
                    profiles.switchOutput(to: "test.dx5", name: "DX5 II", allowLouder: true)
                    precondition(!profiles.dop && profiles.gain == 0.8 && profiles.exclusive && !profiles.match)
                    profiles.switchOutput(to: "", name: "系统默认")
                    precondition(profiles.name.isEmpty && !profiles.dop && profiles.gain == 0.25)
                    let ru7 = OutputDevice(uid: "test.ru7", name: "Cayin RU7 Playback", rates: [44100, 48000, 176400, 352800, 384000],
                                           rate: 44100, dopFormats: [.dsd64, .dsd128])
                    self.prefs = profiles
                    func toggle(_ device: OutputDevice) -> NSButton {
                        let view = self.testOutputPanel(device).view
                        return view.subviews.compactMap { $0 as? NSButton }.first { $0.title.contains("DoP") }!
                    }
                    // Even when the system default resolves to this USB device, require explicit selection.
                    precondition(!toggle(ru7).isEnabled)
                    self.prefs.switchOutput(to: ru7.uid, name: ru7.name)
                    let button = toggle(ru7)
                    precondition(button.isEnabled && button.accessibilityHelp() == L("dop.availableCarriers") + ru7.dopLevels)
                    self.prefs.gain = 0
                    precondition(!toggle(ru7).isEnabled)
                    self.prefs.gain = 0.25
                    let supported = DoPPreflight.report(.dsd128, device: ru7, settings: self.prefs)
                    let unsupported = DoPPreflight.report(.dsd256, device: ru7, settings: self.prefs)
                    precondition(supported.contains("352.8 kHz") && supported.contains(ru7.name) && supported.contains(L("dop.confirmSupport", ru7.name)))
                    precondition(unsupported.contains("705.6 kHz") && unsupported.contains(L("dop.missingCarrier", ru7.name)) && unsupported.contains(ru7.dopLevels))
                    self.prefs.exclusive = true
                    self.prefs.style = 1
                    self.applyAppearance()
                    let t = Track(path: "/example/record.dsf", title: "远岸", artist: "留声湾试听", album: "潮汐之间",
                                  format: "DSD128", rate: 5_644_800, bits: 1, duration: 121)
                    self.now = t
                    self.queue = [t]
                    self.layout()
                    func snapshot(_ mode: LiveAudio.Mode, exclusive: Bool = true) -> LiveAudio {
                        let physical = TYStreamFormat(rate: self.actualRate, bits: 32, channels: 2, floating: false)
                        var client = physical
                        client.floating = mode == .floatPCM
                        let info = TYOutputInfo(physical: physical, virtualFormat: client, hogKnown: true,
                                                exclusive: exclusive, carrierVerified: mode != .floatPCM && exclusive)
                        return LiveAudio(mode: mode, output: info, transport: kAudioDeviceTransportTypeUSB,
                                         underruns: 0, retries: 0, ahead: 2.55, target: 2.5, speed: 52.4, uptime: 214, gain: 1,
                                         checked: mode == .floatPCM ? 0 : 123456)
                    }
                    var live: LiveAudio?
                    func panel(_ file: String) {
                        let controller = self.testOutputPanel(ru7, live: live)
                        let v = controller.view
                        v.appearance = NSApp.appearance
                        self.root.addSubview(v)
                        withExtendedLifetime(controller) { snap(file, v) }
                        v.removeFromSuperview()
                    }
                    panel("dop-off")
                    func path() -> OutputPath {
                        OutputPath(self, live: live)
                    }
                    precondition(!path().active && path().verification == .idle)
                    self.deviceName = ru7.name
                    self.realHog = true
                    self.playing = true
                    self.actualRate = 176400
                    live = snapshot(.floatPCM)
                    precondition(!path().direct && path().processing.contains(L("output.dsdToPCM")))
                    precondition(path().verification == .processed)
                    panel("dop-pcm")
                    snap("dop-pcm-bar", self.bar)
                    self.now = Track(path: "/example/album.flac", title: "试音", artist: "试听", album: "合成",
                                     format: "FLAC", rate: 48000, bits: 24, duration: 104)
                    self.prefs.gain = 1
                    precondition(path().verification == .processed && path().processing.contains(L("output.resampled")))
                    precondition(path().note == L("output.resampledFromTo", hz(48000), hz(176400)))
                    panel("resampled")
                    self.actualRate = 48000
                    live = snapshot(.floatPCM)
                    self.prefs.gain = 0.999
                    precondition(path().verification == .processed)
                    self.prefs.gain = 1
                    live?.gain = 0.5
                    precondition(path().verification == .processed && path().note.contains("-6.02 dB"))
                    live?.gain = 1
                    precondition(path().verification == .originalRate && path().stream.contains(L("output.integerFormat", 32)))
                    precondition(path().processing.contains(L("output.32BitFloat")) && path().note == L("output.sampleRateMatchedAt0DB"))
                    precondition(path().verification.label == L("output.originalRate"))
                    panel("pcm-matched")
                    let diagnostics = DiagnosticPanel()
                    snap("pcm-diagnostics", diagnostics.preview(self, live: live!))
                    live?.output?.virtualFormat.rate = 44100
                    precondition(path().verification == .unknown)
                    live?.output?.physical = TYStreamFormat()
                    precondition(path().verification == .unknown && !path().stream.contains(L("output.integerFormat", 0)))
                    live?.output = nil
                    precondition(path().verification == .checking)
                    self.realHog = false
                    live = snapshot(.floatPCM, exclusive: false)
                    precondition(path().verification == .shared)
                    self.realHog = true
                    precondition(path().verification == .unknown)
                    live = snapshot(.floatPCM)
                    live?.output?.hogKnown = false
                    precondition(path().verification == .unknown)
                    self.prefs.gain = 1
                    live = snapshot(.integerPCM)
                    precondition(path().verification == .verified && path().bypass)
                    panel("pcm-integer")
                    live?.checked = 0
                    precondition(path().verification == .checking)
                    live?.checked = 256
                    live?.underruns = 1
                    precondition(path().verification == .unknown && path().note.contains("1"))
                    live?.underruns = 0
                    live?.mismatch = true
                    precondition(path().verification == .unknown && path().note == L("signal.mismatch"))
                    live?.mismatch = false
                    live?.output?.carrierVerified = false
                    precondition(path().verification == .unknown)
                    self.prefs.gain = 0.25
                    self.now = t
                    self.prefs.dop = true
                    let persisted = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(self.prefs))
                    precondition(persisted.dop && self.dopVolume.warning(for: persisted.uid, volume: persisted.gain) == .device)
                    self.deviceName = ru7.name
                    self.realHog = true
                    self.playing = true
                    self.actualRate = 352800
                    live = snapshot(.dop)
                    precondition(self.dopActive && self.volumeLocked && path().direct)
                    precondition(path().verification == .verified && path().note.contains("DSD"))
                    precondition(path().stream.contains(L("output.carrier")) && path().level.contains(L("output.bypassedUseHardwareVolume")))
                    self.redraw()
                    snap("dop-bar", self.bar)
                    precondition(self.bar.wheel == nil && !self.bar.hits.contains { $0.drag != nil })
                    panel("dop-on")
                    self.prefs.style = 2
                    self.applyAppearance()
                    panel("dop-dark")
                    self.full = true
                    self.layout()
                    snap("dop-now")
                    self.playing = false
                    precondition(path().verification == .idle && !path().direct)
                    self.now = nil
                    self.checkMixedDoPPlayback(t)
                    self.prefs = original
                    print("Passed DoP UI and settings migration")
                    NSApp.terminate(nil)
                }
                return true
            }
            if let path = env["SILENT_TEST"] {
                navigate(1)
                wait({ self.catalog.display.count == 50000 }) { delay(1) { self.measure(path) } }
                return true
            }
            if env["BENCH"] != nil {
                navigate(1)
                wait({ self.catalog.albums.count == 5000 }) {
                    print("loaded", ProcessInfo.processInfo.systemUptime - t0, self.catalog.display.count)
                    let drawStart = ProcessInfo.processInfo.systemUptime
                    let pool = LuckyPool(albums: self.catalog.albums, revision: self.revision, rules: self.albumRules)
                    precondition(pool.draw(.albums, state: self.prefs, seen: [], avoiding: nil, offline: [])?.songs.count == 10)
                    precondition(pool.draw(.songs, state: self.prefs, seen: [], avoiding: nil, offline: [])?.song != nil)
                    print("50k album and song draws", ProcessInfo.processInfo.systemUptime - drawStart)
                    self.measureRecommendations()
                    self.measureCuration()
                    delay(0.35) {
                        let s = ProcessInfo.processInfo.systemUptime
                        self.search.stringValue = "远岸"
                        self.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
                        wait({ self.catalog.display.count == 4900 }) {
                            self.window.displayIfNeeded()
                            print("search incl drawing", ProcessInfo.processInfo.systemUptime - s)
                            snap("result")
                            self.scroll.contentView.scroll(to: P(x: 0, y: 32000))
                            self.scroll.reflectScrolledClipView(self.scroll.contentView)
                            self.window.displayIfNeeded()
                            snap("scrolled")
                            print("scrolled", self.page.visibleRect, self.page.hits.count)
                            self.navigate(3)
                            wait({ self.catalog.display.count == 50000 }) {
                                self.scroll.contentView.scroll(to: P(x: 0, y: 2_000_000))
                                self.scroll.reflectScrolledClipView(self.scroll.contentView)
                                self.window.displayIfNeeded()
                                snap("songs")
                                let start = ProcessInfo.processInfo.systemUptime
                                self.navigate(categorySection)
                                wait({ self.shelfReady && self.catalog.categories.count == 771 }) {
                                    let cards = self.catalog.categories
                                    precondition(cards.reduce(0) { $0 + $1.tracks } == 50000)
                                    precondition(cards.reduce(0) { $0 + $1.albums } == 5000)
                                    print("50k folder categories", ProcessInfo.processInfo.systemUptime - start)
                                    snap("categoryLargeLibrary")
                                    self.navigate(categorySection, category: cards[0].scope)
                                    wait({ self.shelfReady && self.selected.count == cards[0].tracks }) {
                                        let warm = ProcessInfo.processInfo.systemUptime
                                        self.back()
                                            precondition(self.shelfReady && self.catalog.categories.count == 771)
                                            print("50k cached category data ready", ProcessInfo.processInfo.systemUptime - warm)
                                            // Match the asynchronous checks by allowing AppKit
                                            // to display the restored cards before the next view.
                                            self.window.displayIfNeeded()
                                        wait({ self.shelfReady && self.catalog.categories.count == 771 }) {
                                            print("50k return to categories", ProcessInfo.processInfo.systemUptime - warm)
                                            self.setGrouping(.decade)
                                            wait({ self.shelfReady && self.catalog.categories.count == 7 }) {
                                                self.navigate(3)
                                                wait({ self.catalog.display.count == 50000 }) {
                                                    delay(1) { self.measureIdle() }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                return true
            }
            if env["CHECK_SMART"] != nil {
                navigate(1)
                wait({ self.catalog.display.count == 3 && !self.library.scanning }) {
                    self.prefs.style = 1
                    self.applyAppearance()
                    self.window.setContentSize(NSSize(width: 940, height: 620))
                    self.layout()
                    let menu = self.qualityMenu()
                    let select = menu.items.first { $0.title == Fidelity.hiRes.label } as! MenuAction
                    select.activate()
                    wait({ self.catalog.display.count == 1 }) {
                        let target = self.catalog.display[0]
                        precondition(target.rate == 96000 && target.bits == 24 && self.quality == .hiRes)
                        snap("filter")
                        self.back()
                        wait({ self.catalog.display.count == 3 }) {
                            let rule = SmartRule(quality: .flac, liked: true, days: 30)
                            self.prefs.lists.append(ListInfo(name: "最近喜欢的 FLAC", rule: rule))
                            self.navigate(playlistStart)
                            wait({ self.catalog.display.count == 1 }) {
                                precondition(self.quality == .any && self.smartIndex == 0)
                                let first = self.catalog.display[0]
                                snap("smart")
                                precondition(self.root.hits.contains { $0.tip == L("browse.editRules") })
                                self.like(first)
                                wait({ self.catalog.display.isEmpty }) {
                                    snap("no-match")
                                    self.like(first)
                                    wait({ self.catalog.display.count == 1 }) {
                                        precondition(self.catalog.display[0].id == first.id)
                                        self.setQueue([first, target, first])
                                        self.cursor = 2
                                        self.now = first
                                        self.position = 3
                                        self.queue[2].title = "旧标题"
                                        self.recompute(index: true)
                                        wait({ self.queue[2].title == first.title }) {
                                            precondition(self.cursor == 2 && self.position == 3)
                                            print("Passed quality filter, smart playlist, live likes, duplicate queue cursor and track updates")
                                            NSApp.terminate(nil)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                return true
            }
            if env["RESTORE"] != nil {
                wait({ !self.pendingRestore && self.catalog.picks != nil && !self.library.scanning }) {
                    precondition(self.section == recommendationsSection && self.music.task == nil)
                    precondition(self.now != nil && self.queue.count == 3 && self.prefs.liked.count == 1 && !self.playing)
                    precondition(abs(self.position - 3.2) < 0.01)
                    snap("startup-for-you")
                    print("Restored queue and position on For You", self.position)
                    NSApp.terminate(nil)
                }
                return true
            }
            delay(0.24) {
                self.checkSidebarMenus()
                self.prefs.style = 1
                self.applyAppearance()
                self.window.setContentSize(NSSize(width: 1210, height: self.root.bounds.height))
                self.layout()
                snap("empty")
                precondition(self.section == recommendationsSection && self.music.task == nil && !self.playing)
                precondition(self.root.hits.contains { $0.tip == L("forYou.settings") })
                precondition(self.side.hits.filter { $0.tip == L("browse.addMusic") }.count == 1)
                precondition(!self.bar.hits.contains { $0.tip == L("browse.addMusic") })
                self.toggle()
                precondition(self.window.attachedSheet == nil && !self.playing && self.now == nil)
                let demoButton = self.page.hits.first { $0.tip.contains(L("browse.addLocalDemoTracksWithoutStarting")) }!
                demoButton.click()
                wait({ self.catalog.byID.entries.count == 3 && !self.library.scanning }) {
                    precondition(self.section == recommendationsSection && self.now == nil && self.queue.isEmpty)
                    precondition(self.library.roots == [self.demoRoot.path])
                    precondition(self.library.tracks.allSatisfy { $0.path.hasPrefix(self.demoRoot.path + "/") })
                    self.navigate(1)
                    wait({ self.catalog.display.count == 3 }, checkAlbumWall)
                }
                func checkAlbumWall() {
                    self.feedback.dismiss()
                    for t in self.library.tracks { _ = self.art(t) }
                    delay(0.35) {
                        precondition(self.catalog.display.allSatisfy {
                            $0.artist == "留声湾试听" && $0.displayArtist == L("library.demoArtist")
                        })
                        snap("album")
                        let songs = self.catalog.display
                        let demoTitle = AppLanguage.current == .english ? "Calla" : "远岸"
                        let t = songs.first { $0.title.contains(demoTitle) } ?? songs[0]
                        self.setQueue(songs)
                        self.cursor = songs.firstIndex { $0.id == t.id }!
                        self.now = t
                        self.position = 3.2
                        self.like(t)
                        self.feedback.dismiss()
                        self.viewAlbum(self.catalog.albums.first { $0.first.id == t.id }!)
                        let title = self.albumTitleField
                        let info = self.albumInfoField
                        precondition(!title.isHidden && title.isSelectable && !title.isEditable)
                        precondition(!info.isHidden && info.isSelectable && !info.isEditable)
                        precondition(title.stringValue == self.detail?.title && info.stringValue.contains(t.displayAlbumArtist))
                        title.selectText(nil)
                        let editor = title.currentEditor()!
                        precondition(editor.selectedRange == NSRange(location: 0, length: title.stringValue.utf16.count))
                        editor.selectedRange = NSRange(location: 0, length: 1)
                        self.layout()
                        precondition(title.currentEditor()?.selectedRange == NSRange(location: 0, length: 1))
                        self.window.makeFirstResponder(nil)
                        let previousExclusive = self.prefs.exclusive
                        self.prefs.exclusive = true
                        self.redraw()
                        snap("lightDetail")
                        self.checkVolume(snap)
                        self.prefs.style = 2
                        self.applyAppearance()
                        snap("detail")
                        self.side.hits.first { $0.tip == L("library.folders") }!.click()
                        wait({ self.catalog.tree.count >= 4 }) {
                            precondition(title.isHidden && info.isHidden)
                            snap("folder")
                            precondition(!self.folders.hits.contains { $0.tip == L("browse.addMusic") })
                            let folderButton = self.folders.hits.first { $0.tip == parent(t.path) }!
                            folderButton.click()
                            wait({ self.catalog.display.count == 1 }) {
                                precondition(self.folder == parent(t.path))
                                snap("folderSelection")
                                self.prefs.exclusive = previousExclusive
                                self.toggleFull()
                                snap("listening")
                                self.nasNotice = .disconnected("/Volumes/Mock")
                                snap("listening-offline")
                                precondition(self.root.hits.contains { $0.tip == L("network.retryConnectionNow") })
                                self.updateNASStatus()
                                precondition(self.root.wheel != nil && !self.root.hits.contains { $0.drag != nil })
                                self.toggleMini()
                                snap("mini")
                                precondition(self.bar.wheel != nil && !self.bar.hits.contains { $0.drag != nil })
                                self.toggleMini()
                                self.full = false
                                self.navigate(7)
                                wait({ self.catalog.display.count == 3 }) {
                                    self.window.setContentSize(NSSize(width: 940, height: 620))
                                    self.layout()
                                    snap("queue")
                                    precondition(self.bar.wheel != nil && !self.bar.hits.contains { $0.drag != nil })
                                    self.prefs.style = 1
                                    self.applyAppearance()
                                    self.navigate(1)
                                    wait({ self.catalog.display.count == 3 }) {
                                        snap("small")
                                        self.save(true)
                                        precondition(self.query.isEmpty)
                                        print("UI test passed", self.library.tracks.map { $0.pretty })
                                        NSApp.terminate(nil)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            return true
        }
    }
#endif
