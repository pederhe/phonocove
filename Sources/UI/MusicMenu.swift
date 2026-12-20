import AppKit

final class StationEditor: NSView {
    let input = NSTextField(frame: NSRect(x: 0, y: 2, width: 390, height: 70))
    let shuffle = NSButton(title: L("music.randomIdea"), target: nil, action: nil)
    private let ideas: [StationIdea]
    private var remaining = [StationIdea]()
    private var current: StationIdea?

    init(ideas: [StationIdea]) {
        self.ideas = ideas
        super.init(frame: NSRect(x: 0, y: 0, width: 390, height: 112))
        let label = NSTextField(labelWithString: L("music.stationPreference"))
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        label.frame.origin = NSPoint(x: 0, y: 94 - label.frame.height / 2)
        addSubview(label)
        shuffle.image = NSImage(systemSymbolName: "dice", accessibilityDescription: nil)
        shuffle.imagePosition = .imageLeading
        shuffle.bezelStyle = .rounded
        shuffle.toolTip = L("music.randomIdeaHelp")
        shuffle.isEnabled = !ideas.isEmpty
        shuffle.target = self
        shuffle.action = #selector(roll)
        shuffle.sizeToFit()
        shuffle.frame.origin = NSPoint(x: bounds.width - shuffle.frame.width, y: 94 - shuffle.frame.height / 2)
        addSubview(shuffle)
        input.placeholderString = L("music.stationExample")
        input.setAccessibilityLabel(label.stringValue)
        input.cell?.isScrollable = false
        input.cell?.wraps = true
        addSubview(input)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func roll() {
        if remaining.isEmpty { remaining = ideas.shuffled() }
        if remaining.count > 1, remaining.last?.text == current?.text {
            remaining.swapAt(0, remaining.count - 1)
        }
        guard let idea = remaining.popLast() else { return }
        current = idea
        input.stringValue = idea.text
        window?.makeFirstResponder(input)
        input.currentEditor()?.selectedRange = NSRange(location: idea.text.utf16.count, length: 0)
    }

    var request: StationIdea {
        let text = String(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        return StationIdea(text: text, anchor: current?.text == text ? current?.anchor : nil)
    }
}

extension Player {
    func chooseMusicProvider(_ provider: MusicProvider?) {
        guard provider != chosenProvider else { return }
        cancelMusicJob()
        music.failedStation = nil
        dismissMusicNotices()
        prefs.musicProvider = provider?.rawValue
        prefs.updateDaily = false
        scheduleDailyUpdate()
        page.needsDisplay = true
        if let provider {
            loadMusicCache()
            message(L("music.chosen", provider.title))
        }
        save()
        settingsWindow?.reload(.recommendations)
    }

    func setDailyUpdates(_ enabled: Bool) {
        if enabled {
            guard let provider = chosenProvider, provider != .claude else { return }
            let alert = NSAlert()
            alert.messageText = L("music.daily")
            alert.informativeText = L("music.disclosure", provider.title)
            alert.addButton(withTitle: L("action.cancel"))
            alert.addButton(withTitle: L("music.enable"))
            guard alert.runModal() == .alertSecondButtonReturn, chosenProvider == provider else { return }
            prefs.updateDaily = true
        } else {
            prefs.updateDaily = false
            if music.task?.target == .automatic { cancelMusicJob() }
        }
        scheduleDailyUpdate()
        save()
        settingsWindow?.reload(.recommendations)
    }

    func clearRecommendations() {
        if confirm(L("music.clear"), L("music.clearDetail"), L("music.clear")) { resetMusicCache() }
    }

    func musicMenu() -> NSMenu {
        let menu = NSMenu()
        let providers = NSMenu()
        providers.option(L("music.off"), chosenProvider == nil) { self.chooseMusicProvider(nil) }
        for provider in MusicProvider.allCases {
            providers.option(provider.title, chosenProvider == provider) { self.chooseMusicProvider(provider) }
        }
        menu.sub(L("music.provider", chosenProvider?.title ?? L("music.off")), providers)
        menu.option(L("curation.share")) { self.showSettings(.privacy) }
        if music.loaded {
            menu.option(L("music.local")) { self.playLocalChoices() }
            menu.option(L("music.memory")) { self.editTaste() }
            menu.sub(L("music.stations"), stationMenu())
            if lucky.recommendations != nil, let current = lucky.pick?.album.first {
                menu.option(L("music.later")) {
                    self.music.later = self.music.later.filter { $0.value > Date() }
                    if self.music.later.count >= 64 { self.music.later.removeAll() }
                    self.music.later[current.albumID] = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
                    self.rollLucky()
                }
                menu.option(L("music.less", current.displayAlbumArtist)) {
                    let name = MusicCandidate.label(current.albumArtist)
                    guard !name.isEmpty else { return }
                    self.cancelMusicJob()
                    let previous = self.music.cache.lessOften ?? []
                    self.music.cache.lessOften = [name] + previous.filter { $0 != name }.prefix(15)
                    self.storeMusicCache()
                    self.rollLucky()
                }
            }
        }
        if let provider = chosenProvider {
            if let job = music.task {
                menu.option(L("music.cancel")) { self.cancelGeneration(job) }
            } else {
                menu.option(L("music.generate")) { self.requestMusic() }.isEnabled = music.loaded
            }
            if provider != .claude {
                menu.option(L("music.daily"), prefs.updateDaily == true) {
                    self.setDailyUpdates(self.prefs.updateDaily != true)
                }
            }
        }
        menu.sep()
        if let plan = music.cache.daily, !plan.choices.isEmpty {
            menu.option(L("music.play")) { self.playMusicPlan(plan) }
            for (i, item) in plan.choices.prefix(12).enumerated() {
                guard let key = item.keys.first, let song = catalog.byID[key] else { continue }
                let name = item.keys.count == 1 ? song.title : song.album
                menu.option(String((name + " · " + song.displayArtist).prefix(60))) {
                    self.playMusicPlan(plan, at: i)
                }.toolTip = item.reason
            }
        } else {
            menu.option(L("music.empty"))
            menu.option(L("lucky.title")) { self.showLucky() }
        }
        if music.loaded && prefs.musicCacheSaved == true {
            menu.sep()
            menu.option(L("music.clear")) { self.clearRecommendations() }
        }
        return menu
    }

    func newStation() {
        guard let provider = chosenProvider else { showSettings(.recommendations); return }
        guard music.loaded else { message(L("music.loading")); return }
        guard music.task == nil else { message(L("music.working")); return }
        guard !catalog.byID.entries.isEmpty else { message(L("lucky.empty")); return }
        let stations = music.cache.stations ?? []
        guard stations.count < 8 else { message(L("music.stationLimit")); return }
        let alert = NSAlert()
        alert.messageText = L("music.newStation")
        alert.informativeText = L("music.stationHelp")
        let editor = StationEditor(ideas: stationIdeas())
        alert.accessoryView = editor
        alert.addButton(withTitle: L("music.createStation"))
        alert.addButton(withTitle: L("action.cancel"))
        alert.window.initialFirstResponder = editor.input
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, self.chosenProvider == provider else { return }
            let request = editor.request
            guard !request.text.isEmpty else { return }
            self.requestMusic(.station(request.text), anchor: request.anchor)
            guard self.music.task?.station == request.text else { return }
            if self.mini { self.toggleMini() }
            if self.section != recommendationsSection || self.full { self.navigate(recommendationsSection) }
            if self.currentStation != nil { self.showStation(nil) }
            self.revealStationCard(request.text)
        }
    }

    func stationActions(_ station: MusicStation) -> NSMenu {
        let sub = NSMenu()
        sub.option(L("artistEdit.playAll")) { self.playMusicPlan(station.plan, stationID: station.id) }
        if !station.artists.isEmpty || !station.genres.isEmpty {
            sub.option(L("music.moreLocal")) { self.playLocalChoices(station: station) }
        }
        if let job = music.task, job.station == station.request {
            sub.option(L("music.cancel")) { self.cancelGeneration(job) }
        } else {
            sub.option(L("music.refreshStation")) { self.requestMusic(.station(station.request)) }
                .isEnabled = chosenProvider != nil && music.loaded && music.task == nil
        }
        sub.sep()
        sub.option(L("music.deleteStation")) {
            guard self.confirm(L("music.deleteStation"), station.request, L("music.deleteStation")) else { return }
            if self.music.task?.station == station.request { self.cancelMusicJob() }
            if self.music.failedStation?.station == station.request { self.music.failedStation = nil }
            self.dismissMusicNotices()
            self.music.cache.stations?.removeAll { $0.id == station.id }
            self.storeMusicCache()
        }
        return sub
    }

    func stationMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option(L("music.newStation")) { self.newStation() }.isEnabled = chosenProvider != nil && music.task == nil
        for station in (music.cache.stations ?? []).prefix(8) {
            menu.sub(String(station.request.prefix(48)), stationActions(station))
        }
        return menu
    }

    func editTaste(from parent: NSWindow? = nil) {
        let taste = music.cache.taste ?? MusicTaste()
        let alert = NSAlert()
        alert.messageText = L("music.memory")
        let missing = L("music.noEvidence")
        let less = (music.cache.lessOften ?? []).joined(separator: " · ")
        alert.informativeText = L("music.profile", taste.hypothesis.isEmpty ? missing : taste.hypothesis,
            taste.evidence.isEmpty ? missing : taste.evidence.joined(separator: " · "), less.isEmpty ? "—" : less)
        let note = NSTextField(frame: NSRect(x: 0, y: 0, width: 390, height: 26))
        note.stringValue = taste.note
        note.placeholderString = L("music.note")
        alert.accessoryView = note
        alert.addButton(withTitle: L("music.save"))
        alert.addButton(withTitle: L("action.cancel"))
        alert.addButton(withTitle: L("music.reset"))
        alert.window.initialFirstResponder = note
        alert.beginSheetModal(for: parent ?? window) { response in
            guard response == .alertFirstButtonReturn || response == .alertThirdButtonReturn else { return }
            self.cancelMusicJob()
            var value = self.music.cache.taste ?? MusicTaste()
            if response == .alertThirdButtonReturn {
                value = MusicTaste(note: value.note)
                self.music.cache.lessOften = nil
                self.music.cache.daily?.stationIdeas = nil
                self.music.later = [:]
            } else { value.note = String(note.stringValue.prefix(300)) }
            self.music.cache.taste = value
            self.storeMusicCache()
        }
    }
}
