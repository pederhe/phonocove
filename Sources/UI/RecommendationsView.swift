import AppKit

extension Player {
    var stationStatus: String {
        if buffering { return L("output.buffering") }
        if starting { return L("transport.loadingLabel") }
        return playing ? L("menu.nowPlaying") : L("output.paused")
    }

    private var stationAction: String { playing ? L("menu.pause") : L("forYou.resume") }

    func personalHeader(_ c: Surface) {
        var right = c.bounds.width - 34
        func action(_ title: String, _ symbol: String, primary: Bool = false, _ run: @escaping () -> Void) {
            let span = width(title, 13, .medium) + 47
            right -= span
            c.pill(title, symbol, R(x: right, y: 43, width: span, height: 35), primary: primary, run)
            right -= 10
        }
        if section == recommendationsSection {
            if lucky.recommendations != nil {
                action(luckyExit, "arrow.uturn.backward") { self.restoreLucky() }
            }
            action(L("forYou.settings"), "slider.horizontal.3") { self.showSettings(.recommendations) }
            let sharing = musicBridge != nil
            action(L("settings.sharing"), sharing ? "checkmark.circle.fill" : "link") { self.showSettings(.privacy) }
        } else {
            if !selected.isEmpty {
                action(L("artistEdit.playAll"), "play.fill", primary: true) { self.play(self.selected, 0) }
            }
            if section == 5 {
                action(L("libraryTools.ratedSongsLabel"), "star") { self.ratedSongs() }
                action(L("booklets.favoriteAlbums"), "square.stack") { self.favoriteRecords() }
            } else {
                action(L("listens.stats"), "chart.bar") { self.showListeningSummary() }
            }
        }
        let span = max(0, right - left)
        let heading = min(span, width(title, 30, .bold) + 4)
        label(title, R(x: left, y: 34, width: heading, height: 53), 30, ink, .bold)
        let info = section == recommendationsSection ? (library.scanning ? library.status : "") : trackCountText(selected.count)
        if !info.isEmpty && span - heading > 64 {
            label(info, R(x: left + heading + 10, y: 50, width: span - heading - 12, height: 26), 13, pale)
        }
    }

    private var pickColumns: Int { max(3, Int(ceil((page.bounds.width + gap) / 322))) }
    private var pickWidth: CGFloat { floor((page.bounds.width + gap) / CGFloat(pickColumns)) - gap }
    private var pickSize: CGFloat {
        // Leave room for the first station and its controls on short windows.
        min(pickWidth, max(158, scroll.contentSize.height - 252))
    }
    private var stationColumns: Int { page.bounds.width < 760 ? 1 : 2 }
    private var stationTop: CGFloat { catalog.picks == nil ? 202 : pickSize + 130 }
    var recommendationHeight: CGFloat {
        if let station = currentStation { return 116 + CGFloat(station.plan.choices.count) * 106 }
        let rows = max(1, (music.stationCards.count + stationColumns - 1) / stationColumns)
        return stationTop + 48 + CGFloat(rows) * 80
    }

    // The previous picks remain playable. Only the small cancel button stops a running job.
    private func generationControl(_ c: Surface, right: CGFloat, station: MusicStation? = nil) -> CGFloat {
        if let job = music.task {
            if let request = job.station, station?.request != request { return right }
            let status = job.station == nil ? L("music.generating") : L("music.updatingStation")
            let span = width(status, 13, .medium) + 38
            label(status, R(x: right - span, y: 0, width: span - 32, height: 32), 13, linkBlue, .medium)
            c.button("xmark.circle", R(x: right - 32, y: 0, width: 32, height: 32), 16, ink, L("music.cancel")) {
                // A double-click on Generate must not also hit the newly drawn cancel button.
                if let event = NSApp.currentEvent, event.type == .leftMouseDown, event.clickCount > 1 { return }
                self.cancelGeneration(job)
            }
            return right - span - 10
        }
        if chosenProvider != nil && !music.loaded {
            let text = L("music.loading")
            let span = width(text, 13, .medium) + 4
            label(text, R(x: right - span, y: 0, width: span, height: 32), 13, pale, .medium)
            return right - span - 10
        }
        if let station, let failed = music.failedStation, failed.station == station.request {
            let retry = L("sharing.retry")
            let span = width(retry, 13, .medium) + 44
            c.pill(retry, "arrow.clockwise", R(x: right - span, y: 0, width: span, height: 32)) {
                self.retryMusic(failed)
            }
            return right - span - 10
        }
        let needsSetup = chosenProvider == nil
        let text = needsSetup ? L("forYou.configure") : (station == nil ? L("music.generate") : L("music.refreshStation"))
        let span = width(text, 13, .medium) + 44
        c.pill(text, needsSetup || station == nil ? "sparkles" : "arrow.clockwise",
               R(x: right - span, y: 0, width: span, height: 32)) {
            if needsSetup || self.chosenProvider == nil { self.showSettings(.recommendations) }
            else if let station { self.requestMusic(.station(station.request)) }
            else { self.requestMusic() }
        }
        return right - span - 10
    }

    func recommendationPage(_ c: Surface) {
        // Keep the first-run import and demo controls under the For You header.
        if library.roots.isEmpty && library.tracks.isEmpty && music.stationCards.isEmpty {
            welcomePage(c)
            return
        }
        let w = c.bounds.width
        if let station = currentStation {
            stationPage(c, station)
            return
        }
        let plan = catalog.picks
        let ready = chosenProvider != nil && music.loaded
        let heading = catalog.hasDailyPicks ? L("forYou.daily") : L("forYou.local")
        var right = w - 2
        if let plan {
            let all = L("artistEdit.playAll")
            let span = width(all, 13, .medium) + 44
            c.pill(all, "play.fill", R(x: right - span, y: 0, width: span, height: 32), primary: true) {
                self.playMusicPlan(plan)
            }
            right -= span + 10
        }
        right = generationControl(c, right: right)
        let pages = ((plan?.choices.count ?? 0) + pickColumns - 1) / pickColumns
        let current = min(pickPage, max(0, pages - 1))
        if pages > 1 {
            for step in [1, -1] {
                let next = step == 1
                right -= 30
                c.button(next ? "chevron.right" : "chevron.left", R(x: right, y: 1, width: 30, height: 30),
                         13, ink, next ? L("forYou.next") : L("forYou.previous")) {
                    self.pickPage = (current + step + pages) % pages
                    self.page.needsDisplay = true
                }
            }
            right -= 46
            label("\(current + 1) / \(pages)", R(x: right, y: 0, width: 46, height: 32), 12, pale, .medium, .center)
        }
        label(heading, R(x: 0, y: 0, width: right - 6, height: 32), 19, ink, .semibold)
        if let plan {
            let start = current * pickColumns
            for i in start..<min(start + pickColumns, plan.choices.count) {
                let item = plan.choices[i]
                guard let key = item.keys.first, let t = catalog.byID[key] else { continue }
                let x = CGFloat(i - start) * (pickWidth + gap) + floor((pickWidth - pickSize) / 2)
                let art = R(x: x, y: 46, width: pickSize, height: pickSize)
                cover(t, art, 10)
                let name = item.keys.count == 1 ? t.title : t.album
                let artist = item.keys.count == 1 ? t.displayArtist : t.displayAlbumArtist
                let hover = c.hover == c.hits.count
                if hover {
                    box(art, 10, rgb(0, 0.18))
                    let play = R(x: art.midX - 25, y: art.midY - 25, width: 50, height: 50)
                    box(play, 25, rgb(0, 0.62))
                    icon("play.fill", play.offsetBy(dx: 1, dy: 0), 21, .white)
                }
                label(name, R(x: x, y: art.maxY + 6, width: pickSize, height: 20), 14, ink, .semibold)
                label(artist, R(x: x, y: art.maxY + 26, width: pickSize, height: 18), 12.5, pale)
                label(item.reason, R(x: x, y: art.maxY + 45, width: pickSize, height: 18), 12, pale)
                c.tap(R(x: x, y: art.minY, width: pickSize, height: pickSize + 63),
                      name + " · " + artist + "\n" + item.reason) { self.playMusicPlan(plan, at: i) }
            }
        } else {
            let empty = library.tracks.isEmpty
            let hint = library.scanning ? L("curation.wait") : (empty ? L("lucky.empty") : L("music.noCandidates"))
            let panel = R(x: 1, y: 48, width: w - 2, height: 132)
            box(panel, 12, soft, edge)
            label(hint, R(x: 16, y: 71, width: w - 32, height: 26), 14, pale, .medium, .center)
            let text = empty ? L("browse.addMusic") : L("lucky.title")
            let span = width(text, 13, .medium) + 48
            c.pill(text, empty ? "plus" : "dice", R(x: (w - span) / 2, y: 114, width: span, height: 32)) {
                if empty { self.addFiles() } else { self.showLucky() }
            }
        }
        let y = stationTop
        let new = L("music.newStation")
        let span = width(new, 13, .medium) + 44
        label(L("music.stations"), R(x: 0, y: y, width: w - span - 10, height: 32), 19, ink, .semibold)
        c.pill(new, "plus", R(x: w - span - 2, y: y, width: span, height: 32)) { self.newStation() }
        let cards = music.stationCards
        if cards.isEmpty {
            let a = R(x: 1, y: y + 45, width: w - 2, height: 68)
            box(a, 11, c.hover == c.hits.count ? selectionFill : soft)
            icon("radio", R(x: 18, y: a.minY, width: 26, height: a.height), 20, linkBlue)
            label(ready ? L("music.stationExample") : L("forYou.stationHint"),
                  R(x: 58, y: a.minY, width: a.width - 108, height: a.height), 13, pale)
            icon("chevron.right", R(x: w - 39, y: a.minY, width: 22, height: a.height), 12, pale)
            c.tap(a, L("music.stationHelp")) { self.newStation() }
        }
        for (i, card) in cards.enumerated() {
            stationCard(c, stationFrame(i), card.request, card.station)
        }
    }

    private func stationFrame(_ index: Int) -> R {
        let columns = stationColumns
        let size = floor((page.bounds.width - 2 - CGFloat(columns - 1) * 14) / CGFloat(columns))
        return R(x: 1 + CGFloat(index % columns) * (size + 14), y: stationTop + 45 + CGFloat(index / columns) * 80,
                 width: size, height: 68)
    }

    private func stationFrame(for request: String) -> R? {
        guard section == recommendationsSection, !mini, !full, currentStation == nil,
              let i = music.stationCards.firstIndex(where: { $0.request == request }) else { return nil }
        return stationFrame(i)
    }

    func stationCardVisible(_ request: String) -> Bool {
        guard let frame = stationFrame(for: request) else { return false }
        return page.visibleRect.contains(frame.insetBy(dx: 1, dy: 1))
    }

    func revealStationCard(_ request: String) {
        if let frame = stationFrame(for: request) { page.scrollToVisible(frame) }
    }

    // Animate only the native indicator. The album grid needn't redraw on each frame.
    func layoutStationProgress() {
        guard let request = music.task?.station, let frame = stationFrame(for: request) else {
            stationSpinner.stopAnimation(nil)
            return
        }
        let updating = music.cache.stations?.contains { $0.request == request } == true
        let status = updating ? L("music.updatingStation") : L("music.stationPicking")
        stationSpinner.setAccessibilityLabel(request + " · " + status)
        stationSpinner.toolTip = request
        stationSpinner.frame = R(x: frame.minX + (updating ? 66 : 26), y: frame.minY + (updating ? 37 : 26),
                                 width: 16, height: 16)
        stationSpinner.startAnimation(nil)
    }

    private func stationCard(_ c: Surface, _ a: R, _ request: String, _ station: MusicStation?) {
        let pending = music.task?.station == request
        let failed = music.failedStation?.station == request ? music.failedStation : nil
        let active = station.map { $0.id == lucky.stationID } ?? false
        let highlighted = active || (station != nil && c.hover == c.hits.count)
        let border = active || pending ? linkBlue.withAlphaComponent(0.55) : nil
        box(a, 11, highlighted ? selectionFill : soft, border)
        let art = R(x: a.minX + 13, y: a.minY + 13, width: 42, height: 42)
        if let key = station?.plan.choices.first?.keys.first, let track = catalog.byID[key] {
            cover(track, art, 7)
        } else {
            box(art, 7, linkBlue.withAlphaComponent(0.10))
            if station != nil { icon("radio", art, 19, linkBlue) }
            else if failed != nil { icon("exclamationmark.circle", art, 19, .systemOrange) }
        }

        let retry = L("sharing.retry")
        let retryWidth = failed == nil ? 0 : width(retry, 13, .medium) + 24
        let right = a.maxX - (station == nil ? 44 : 84)
        let x = a.minX + 66
        let span = right - retryWidth - x - 4
        label(request, R(x: x, y: a.minY + 12, width: span, height: 23), 14, ink, .semibold)
        var parts = [String]()
        if pending { parts.append(station == nil ? L("music.stationPicking") : L("music.updatingStation")) }
        else if failed != nil { parts.append(station == nil ? L("music.stationCreateFailed") : L("music.stationUpdateFailed")) }
        else if active { parts.append(stationStatus) }
        if let station { parts.append(stationSummary(station.plan)) }
        let offset: CGFloat = pending && station != nil ? 21 : 0
        let warning = dark ? rgb(0xFFBD57) : rgb(0xA75300)
        let tint = failed != nil ? warning : (active || pending ? linkBlue : pale)
        label(parts.joined(separator: " · "), R(x: x + offset, y: a.minY + 35, width: span - offset, height: 19),
              12, tint, active || pending || failed != nil ? .medium : .regular)

        let more = R(x: a.maxX - 40, y: a.midY - 16, width: 32, height: 32)
        if let station {
            c.tap(a, request, menu: { self.stationActions(station).show() }) { self.showStation(request) }
            let play = R(x: a.maxX - 78, y: a.midY - 17, width: 34, height: 34)
            box(play, 17, buttonFill)
            icon(active && playing ? "pause.fill" : "play.fill", play, 14, .white)
            c.tap(play, active ? stationAction : L("forYou.playStation")) { self.toggleStation(station) }
            c.button("ellipsis", more, 14, ink, request) { self.stationActions(station).show() }
        } else if let failed {
            c.button("xmark", more, 12, pale, L("action.close")) {
                guard self.music.failedStation === failed else { return }
                self.music.failedStation = nil
                if self.issue.kind == .musicFailure { self.issue.dismiss() }
            }
        } else if let job = music.task {
            c.button("xmark.circle", more, 16, pale, L("music.cancel")) { self.cancelGeneration(job) }
        }
        if let failed {
            c.pill(retry, "", R(x: right - retryWidth, y: a.midY - 15, width: retryWidth - 4, height: 30)) {
                self.retryMusic(failed)
            }
        }
    }

    // Refresh replaces a station's UUID, but the request is its unique cache key.
    var currentStation: MusicStation? {
        guard let stationRequest else { return nil }
        return music.cache.stations?.first { $0.request == stationRequest }
    }

    func showStation(_ request: String?) {
        stationRequest = request
        page.hover = nil
        layout()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func stationTracks(_ plan: MusicPlan, _ index: Int) -> [Track]? {
        plan.resolve(index, in: catalog.byID, offline: library.offline, later: music.later,
                     lessOften: music.cache.lessOften ?? [])
    }

    func stationSummary(_ plan: MusicPlan) -> String {
        let groups = plan.choices.indices.compactMap { stationTracks(plan, $0) }
        guard !groups.isEmpty else { return L("forYou.unavailable") }
        let albums = groups.filter { $0.count > 1 }.count
        var parts = [String]()
        if albums > 0 { parts.append(L("forYou.albums", albumCountText(albums))) }
        let tracks = groups.joined()
        parts.append(trackCountText(tracks.count))
        let seconds = tracks.reduce(0.0) { $0 + $1.duration }
        if seconds > 0 && seconds.isFinite {
            let minutes = max(1, Int((seconds / 60).rounded()))
            parts.append(minutes >= 60 ? L("forYou.hours", minutes / 60, minutes % 60) : L("forYou.minutes", minutes))
        }
        return parts.joined(separator: " · ")
    }

    private func stationPage(_ c: Surface, _ station: MusicStation) {
        let w = c.bounds.width
        let plan = station.plan
        let back = L("browse.back")
        c.pill(back, "chevron.left", R(x: 1, y: 0, width: width(back, 13, .medium) + 44, height: 32)) {
            self.showStation(nil)
        }
        let active = station.id == lucky.stationID
        let all = active ? stationAction : L("artistEdit.playAll")
        let playWidth = width(all, 13, .medium) + 44
        c.pill(all, active && playing ? "pause.fill" : "play.fill",
               R(x: w - playWidth - 2, y: 0, width: playWidth, height: 32), primary: true) {
            self.toggleStation(station)
        }
        _ = generationControl(c, right: w - playWidth - 12, station: station)
        label(station.request, R(x: 1, y: 44, width: w - 2, height: 30), 21, ink, .bold)
        let status = music.failedStation?.station == station.request ? L("music.stationUpdateFailed") + " · "
            : active ? stationStatus + " · " : ""
        label(status + stationSummary(plan), R(x: 1, y: 76, width: w - 2, height: 20), 13, active ? linkBlue : pale)
        for (i, item) in plan.choices.enumerated() {
            let row = R(x: 1, y: 110 + CGFloat(i) * 106, width: w - 2, height: 96)
            let songs = stationTracks(plan, i)
            let first = item.keys.first.flatMap { catalog.byID[$0] }
            let art = R(x: 11, y: row.minY + 10, width: 76, height: 76)
            let current = active && now.map { item.keys.contains($0.id) } == true
            box(row, 12, current || (songs != nil && c.hover == c.hits.count) ? selectionFill : soft,
                current ? linkBlue.withAlphaComponent(0.55) : nil)
            if let first { cover(first, art, 7) }
            else { icon("music.note", art, 25, pale) }
            let album = item.keys.count > 1
            let title = (album ? first?.album : first?.title) ?? L("forYou.unavailable")
            let artist = (album ? first?.displayAlbumArtist : first?.displayArtist) ?? ""
            let textWidth = w - 164
            label(title, R(x: 102, y: row.minY + 9, width: textWidth, height: 21), 15, current ? linkBlue : ink, .semibold)
            let info = songs.map { artist + " · " + trackCountText($0.count) } ?? L("forYou.unavailable")
            label(info, R(x: 102, y: row.minY + 30, width: textWidth, height: 19), 12, pale)
            (item.reason as NSString).draw(with: R(x: 102, y: row.minY + 53, width: textWidth, height: 34),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: ink])
            if songs != nil {
                icon(current && playing ? "pause.fill" : "play.fill",
                     R(x: w - 48, y: row.midY - 18, width: 36, height: 36), 17, linkBlue)
                c.tap(row, title + "\n" + item.reason) {
                    if current { self.toggleStation(station) }
                    else { self.playMusicPlan(plan, at: i, stationID: station.id) }
                }
            }
        }
    }
}
