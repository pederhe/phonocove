import Cocoa

extension Player {
    func background(_ c: Surface) {
        let w = c.bounds.width
        let h = c.bounds.height
        if mini {
            box(c.bounds, 0, dark ? rgb(0x2C2C2E) : rgb(0xF4F4F6))
            return
        }
        if full, let t = now {
            listening(c, t)
            return
        }
        box(c.bounds, 0, paper)
        if sidebar {
            // Edge-to-edge source list with a quiet separator and standard 32 pt rows.
            let active = window.isMainWindow || !window.isVisible
            let off = onlineShares == 0
            box(R(x: 0, y: 0, width: 200, height: h), 0, sidebarBase)
            box(R(x: 199.5, y: 0, width: 0.5, height: h), 0, ink.withAlphaComponent(0.06))
            c.button("sidebar.left", R(x: 154, y: 13, width: 34, height: 32), 15, pale, L("sidebar.hide")) {
                self.sidebar = false
                self.layout()
            }
            func shortcut(_ rect: R, _ title: String, _ symbol: String, selected: Bool, _ action: @escaping () -> Void) {
                if selected { box(rect, 8, active ? selectionFill : soft) }
                else if c.hover == c.hits.count { box(rect, 8, soft) }
                icon(symbol, R(x: 26, y: rect.minY, width: 24, height: rect.height), 16, active ? sidebarGlyph : pale, .regular)
                label(title, R(x: 55, y: rect.minY, width: 132, height: rect.height), 13,
                      active ? sidebarLabel : pale, selected ? .medium : .regular)
                c.tap(rect, title, action)
            }
            shortcut(R(x: 10, y: 85, width: 180, height: 32), views[recommendationsSection],
                     symbols[recommendationsSection], selected: section == recommendationsSection) {
                self.navigate(recommendationsSection)
            }
            let a = R(x: 10, y: h - 106, width: 180, height: 46)
            if c.hover == c.hits.count { box(a, 8, soft) }
            icon(
                "externaldrive", R(x: 26, y: a.minY, width: 24, height: a.height), 16,
                active && !off ? sidebarGlyph : pale, .regular)
            label(
                L("browse.nasLibrary"), R(x: 55, y: a.minY + 3, width: 106, height: 21), 13,
                active ? sidebarLabel : pale, .medium)
            label(
                nasStatus,
                R(x: 55, y: a.minY + 23, width: 130, height: 18), 11, pale)
            icon(off ? "wifi.slash" : "wifi", R(x: 158, y: a.minY, width: 21, height: a.height), 12, pale)
            let adding = library.network.protected.isEmpty
            c.tap(a, adding ? L("browse.addNASFolder") : L("browse.manageNASShares"), menu: { self.sources(at: a) }) {
                if adding { self.addNAS() } else { self.showSettings(.library) }
            }
            box(R(x: 0, y: h - 53, width: 200, height: 0.75), 0, edge)
            let gear = R(x: 10, y: h - 46, width: 180, height: 39)
            if c.hover == c.hits.count { box(gear, 8, soft) }
            icon("gearshape", R(x: 26, y: gear.minY, width: 24, height: gear.height), 16, active ? sidebarGlyph : pale)
            c.tap(gear, L("browse.settings")) { self.showSettings() }
            var trailing = gear.maxX - 3
            if musicBridge != nil {
                let status = R(x: trailing - 41, y: gear.midY - 12, width: 41, height: 24)
                box(status, 12, linkBlue.withAlphaComponent(0.11))
                label("MCP", status, 11, linkBlue, .semibold, .center)
                c.tap(status, L("settings.sharing")) { self.showSettings(.privacy) }
                trailing = status.minX - 5
            }
            if let count = curator?.pending.count, count > 0 {
                let amount = String(count)
                let size = max(22, width(amount, 11, .semibold) + 8)
                let badge = R(x: trailing - size, y: gear.midY - 10, width: size, height: 20)
                box(badge, 10, buttonFill)
                label(amount, badge, 11, .white, .semibold, .center)
                c.tap(badge.insetBy(dx: -2, dy: -4), L("curation.queue", count)) {
                    guard self.curator?.pending.isEmpty == false else { return }
                    self.showCuration(review: true)
                }
                trailing = badge.minX - 5
            }
            label(L("browse.settings"), R(x: 55, y: gear.minY, width: trailing - 55, height: gear.height), 13, active ? sidebarLabel : pale)
        } else {
            c.button("sidebar.left", R(x: 91, y: 5, width: 32, height: 32), 14, ink, L("browse.showSidebar")) {
                self.sidebar = true
                self.layout()
            }
        }
        if curationOffer == .visible && banner.isEmpty && !library.tracks.isEmpty {
            drawCurationOffer(c)
        }
        if section == recommendationsSection || section == 5 || section == 6 {
            personalHeader(c)
            return
        }
        if section == luckySection {
            luckyHeader(c)
            return
        }
        if inShelf && !welcome && detail == nil {
            shelfHeader(c, w)
            if treeW > 0 { box(R(x: left + treeW - 14, y: 112, width: 1, height: h - 201), 0, edge) }
            return
        }
        let heading = detail != nil ? L("library.albums") : onProfile ? L("library.artists") : (!query.isEmpty ? L("browse.searchResults") : title)
        let canBack = detail != nil || onProfile || section == 7 || !query.isEmpty || quality != .any
        if canBack { c.button("chevron.left", R(x: left - 6, y: 43, width: 34, height: 35), 19, ink, L("browse.back")) { self.back() } }
        let x = left + (canBack ? 34 : 0)
        let showsFilter = !welcome && detail == nil && (section == 1 || section == 0 || section == 3)
        let sortWidth = max(124, width(sorts[prefs.sort], 13, .medium) + 68)
        let reserve: CGFloat = showsFilter ? (section == 1 ? 329 + sortWidth : (section == 0 ? 348 : 224 + sortWidth)) : (smartIndex == nil ? 310 : 345)
        let space = w - x - reserve - 58
        let len = min(width(heading, 32, .bold) + 6, max(110, space))
        label(heading, R(x: x, y: 34, width: len, height: 53), 32, ink, .bold)
        var count: String
        if onPeople { count = artistCountText(catalog.people.count) }
        else if onProfile { count = "" }
        else if albums { count = albumCountText(catalog.albums.count) }
        else { count = trackCountText(selected.count) }
        if !library.status.isEmpty && !welcome { count += (count.isEmpty ? "" : "   ·   ") + library.status }
        if !welcome { label(count, R(x: x + len + 11, y: 50, width: max(0, w - reserve - x - len), height: 26), 13, pale) }
        c.button("ellipsis", R(x: w - 77, y: 43, width: 38, height: 35), 16, ink, L("browse.libraryAndSources")) { self.sources() }
        box(R(x: w - 77, y: 43, width: 38, height: 35), 17, .clear, edge)
        if showsFilter {
            var x = w - 92
            if section != 3 {
                x -= 94
                box(R(x: x, y: 43, width: 94, height: 35), 18, soft, edge)
                for i in 0...1 {
                    let a = R(x: x + 3 + CGFloat(i) * 44, y: 46, width: 44, height: 29)
                    if grid == (i == 0) { box(a, 15, dark ? rgb(0x505055) : .white, shadow: 3) }
                    icon(i == 0 ? "square.grid.2x2" : "list.bullet", a, 15)
                    c.tap(a, i == 0 ? L("browse.albumGrid") : L("browse.songList")) {
                        self.grid = i == 0
                        self.save()
                        self.recompute(top: true)
                    }
                }
                x -= 14
            }
            if section != 0 {
                let a = R(x: x - sortWidth, y: 43, width: sortWidth, height: 35)
                box(a, 18, paper, edge, shadow: 3)
                icon("line.3.horizontal.decrease", R(x: a.minX + 11, y: 43, width: 21, height: 35), 13)
                label(sorts[prefs.sort], R(x: a.minX + 36, y: 43, width: sortWidth - 65, height: 35), 13, ink, .medium)
                icon("chevron.down", R(x: a.maxX - 29, y: 43, width: 20, height: 35), 10)
                c.tap(a, L("smart.sortBy")) {
                    let m = NSMenu()
                    for (i, k) in sorts.enumerated() {
                        m.option(k, self.prefs.sort == i) {
                            self.prefs.sort = i
                            self.save()
                            self.recompute(top: true)
                        }
                    }
                    m.show()
                }
                x -= sortWidth + 12
            }
            c.pill(quality.short, "line.3.horizontal.decrease.circle", R(x: x - 101, y: 43, width: 101, height: 35),
                   primary: quality != .any) { self.qualityMenu().show() }
        } else if welcome {
            c.pill(L("browse.audioOutput"), "waveform", R(x: w - 226, y: 43, width: 135, height: 35)) { self.outputs() }
        } else if onProfile, let person = catalog.profile {
            c.pill(L("browse.manageArtist"), "person.crop.circle", R(x: w - 228, y: 43, width: 135, height: 35)) {
                self.artistMenu(person)
            }
        } else if section == 4 || detail != nil {
            c.pill(L("browse.refresh"), "arrow.clockwise", R(x: w - 182, y: 43, width: 90, height: 35)) { self.library.refresh() }
        } else if !selected.isEmpty {
            c.pill(L("artistEdit.playAll"), "play.fill", R(x: w - 206, y: 43, width: 114, height: 35), primary: true) {
                self.play(self.selected, 0)
            }
        }
        if let index = smartIndex {
            c.pill(L("browse.editRules"), "slider.horizontal.3", R(x: w - (selected.isEmpty ? 198 : 324), y: 43, width: 106, height: 35)) {
                self.smartEditor(index)
            }
        }
        if treeW > 0 { box(R(x: left + treeW - 14, y: 112, width: 1, height: h - 201), 0, edge) }
    }
    private func drawCurationOffer(_ c: Surface) {
        let title = L("curation.imported"), action = L("curation.organize")
        let textWidth = width(title, 12) + 3
        let actionWidth = width(action, 12, .semibold) + 6
        let w = 14 + textWidth + 8 + actionWidth + 31
        let rect = R(x: left + (c.bounds.width - left - w) / 2, y: 83, width: w, height: 26)
        box(rect, 13, soft)
        label(title, R(x: rect.minX + 14, y: rect.minY, width: textWidth, height: 26), 12, ink)
        let link = R(x: rect.minX + 22 + textWidth, y: rect.minY, width: actionWidth, height: 26)
        label(action, link, 12, linkBlue, .semibold, .center)
        c.tap(link, action) { self.showCuration() }
        c.button("xmark", R(x: rect.maxX - 28, y: rect.minY + 1, width: 24, height: 24), 10, pale,
                 L("action.close")) { self.dismissCurationOffer() }
    }
    // Compact the scrollable rows before pushing playlists below the fold.
    var sideStep: CGFloat { min(32, max(26, floor((rail.bounds.height - 88) / 10))) }
    private var groupGap: CGFloat { min(19, max(5, floor((rail.bounds.height - 10 * sideStep - 70) / 3))) }
    private var libraryTop: CGFloat { sideStep + groupGap }
    private var myMusicTop: CGFloat { libraryTop + 21 + 6 * sideStep + groupGap }
    private var myCategoriesTop: CGFloat { myMusicTop + 21 + 2 * sideStep + groupGap }
    var playlistsTop: CGFloat {
        let count = prefs.browsing.saved.count
        return myCategoriesTop + (count == 0 ? 0 : 21 + groupGap + CGFloat(count) * sideStep)
    }

    func paintSide(_ c: Surface) {
        let active = window.isMainWindow || !window.isVisible
        let rowWidth = min(180, rail.contentSize.width - 4)
        let tint = active ? sidebarGlyph : ink.withAlphaComponent(0.28)
        let fg = active ? sidebarLabel : pale
        func caption(_ s: String, _ y: CGFloat) {
            label(s, R(x: 8, y: y, width: 138, height: 21), 11, sidebarHeading, .medium)
        }
        caption(L("sidebar.library"), libraryTop)
        c.button("plus", R(x: rowWidth - 34, y: libraryTop - 3, width: 31, height: 26), 12, pale, L("menu.addMusic")) { self.addFiles() }
        caption(L("browse.myMusic"), myMusicTop)
        caption(L("browse.playlists"), playlistsTop)
        c.button("plus", R(x: rowWidth - 34, y: playlistsTop - 4, width: 31, height: 28), 12, pale, L("sidebar.addPlaylist")) { self.newPlaylistMenu() }
        func entry(_ n: Int, _ y: CGFloat, _ name: String, _ sym: String, _ menu: (() -> Void)? = nil) {
            let r = R(x: 2, y: y, width: rowWidth, height: sideStep)
            guard r.intersects(c.visibleRect) else { return }
            let current = section == n && (n != categorySection || shelfRequest.category?.kind != .custom)
            if current {
                box(r, 8, active ? selectionFill : soft)
            } else if c.hover == c.hits.count {
                box(r, 8, ink.withAlphaComponent(0.042))
            }
            let ir = R(x: 18, y: r.midY - 10, width: 24, height: 20)
            if n >= playlistStart, let first = prefs.lists[n - playlistStart].ids.first, let t = catalog.byID[first] {
                cover(t, ir.insetBy(dx: 2, dy: 0), 4)
            } else {
                icon(sym, ir, 16, tint, .regular)
            }
            let activeDraw = n == luckySection && lucky.original != nil && lucky.recommendations == nil
            let available = rowWidth - (activeDraw ? 74 : 53)
            label(name, R(x: 47, y: y, width: available, height: sideStep), 13, fg, current ? .medium : .regular)
            c.tap(r, name, menu: menu) {
                if n == luckySection { self.showLucky() } else { self.navigate(n) }
            }
            if activeDraw {
                icon(playing ? "waveform" : "pause.fill", R(x: rowWidth - 27, y: y, width: 20, height: sideStep), 11, tint)
            }
        }
        for (row, i) in [0, 1, 2, categorySection, 3, 4].enumerated() {
            entry(i, libraryTop + 21 + CGFloat(row) * sideStep, views[i], symbols[i])
        }
        entry(luckySection, 0, views[luckySection], symbols[luckySection]) { self.luckyMenu().show() }
        for i in 5..<7 { entry(i, myMusicTop + 21 + CGFloat(i - 5) * sideStep, views[i], symbols[i]) }
        let saved = prefs.browsing.saved
        if !saved.isEmpty {
            caption(L("category.mine"), myCategoriesTop)
            c.button("plus", R(x: rowWidth - 34, y: myCategoriesTop - 4, width: 31, height: 28), 12, pale, L("category.create")) { self.editCategory() }
            for i in rows(c, myCategoriesTop + 21, sideStep, saved.count) {
                let item = saved[i], scope = CategoryScope.custom(item)
                let y = myCategoriesTop + 21 + CGFloat(i) * sideStep
                let r = R(x: 2, y: y, width: rowWidth, height: sideStep)
                let current = section == categorySection && shelfRequest.category == scope
                if current { box(r, 8, active ? selectionFill : soft) }
                else if c.hover == c.hits.count { box(r, 8, ink.withAlphaComponent(0.042)) }
                icon(item.folders.isEmpty ? "tag" : "folder.badge.plus", R(x: 18, y: r.midY - 10, width: 24, height: 20), 15, tint)
                label(item.name, R(x: 47, y: y, width: rowWidth - 52, height: sideStep), 13, fg, current ? .medium : .regular)
                c.tap(r, item.name, menu: { self.categoryMenu(scope).show() }) {
                    self.navigate(categorySection, category: scope)
                }
            }
        }
        for (i, p) in prefs.lists.enumerated() {
            entry(playlistStart + i, playlistsTop + 21 + CGFloat(i) * sideStep, p.name, p.rule == nil ? "music.note.list" : "sparkles", { self.editList(i) })
        }
        if prefs.lists.isEmpty {
            let a = R(x: 2, y: playlistsTop + 21, width: rowWidth, height: sideStep)
            if c.hover == c.hits.count { box(a, 8, soft) }
            icon("music.note.list", R(x: 18, y: a.minY + 6, width: 24, height: 20), 16, tint, .regular)
            label(L("browse.newPlaylist"), R(x: 47, y: a.minY, width: rowWidth - 52, height: sideStep), 13, fg)
            c.tap(a, L("sidebar.addPlaylist")) { self.newPlaylistMenu() }
        }
    }
    func welcomePage(_ c: Surface) {
        let w = c.bounds.width
        let h = c.bounds.height
        let mid = w / 2
        let size = min(210, floor(h * 0.34))
        let y = max(10, (h - size - 195) / 2)
        for (j, img) in photos.enumerated() {
            let direction: CGFloat = j == 0 ? -1 : j == 1 ? 1 : 0
            NSGraphicsContext.saveGraphicsState()
            let a = NSAffineTransform()
            a.translateX(by: mid + direction * size * 0.74, yBy: y + size * 0.53 + abs(direction) * size * 0.042)
            a.rotate(byDegrees: direction * 10)
            a.concat()
            let s = direction == 0 ? size : size * 0.85
            pic(img, R(x: -s / 2, y: -s / 2, width: s, height: s), 11, shadow: 17)
            NSGraphicsContext.restoreGraphicsState()
        }
        let base = y + size + 34
        let title = library.scanning ? L("browse.organizingYourMusic") : L("welcome.title")
        label(title, R(x: 0, y: base, width: w, height: 42), 27, ink, .bold, .center)
        let desc = library.status.isEmpty ? L("welcome.hint") : library.status
        label(desc, R(x: 10, y: base + 45, width: w - 20, height: 25), 14, pale, .regular, .center)
        c.pill(L("browse.addMusic"), "plus", R(x: mid - 162, y: base + 89, width: 136, height: 39), primary: true) { self.addFiles() }
        c.pill(L("browse.addNASFolder"), "externaldrive", R(x: mid - 12, y: base + 89, width: 174, height: 39)) {
            self.addNAS()
        }
        let a = R(x: mid - 112, y: base + 144, width: 224, height: 34)
        label(L("menu.addDemoTracks"), a, 13, linkBlue, .medium, .center)
        icon("chevron.right", R(x: a.midX + width(L("menu.addDemoTracks"), 13, .medium) / 2 + 3, y: a.minY, width: 14, height: a.height), 10, linkBlue)
        c.tap(a, L("browse.addLocalDemoTracksWithoutStarting")) { self.demo() }
    }
    func paintPage(_ c: Surface) {
        if section == recommendationsSection { recommendationPage(c); return }
        if section == luckySection { luckyPage(c); return }
        if welcome {
            welcomePage(c)
            return
        }
        if showingCards { categoryWall(c); return }
        if onProfile, let artist = catalog.profile { artistPage(c, artist); return }
        if onPeople && !catalog.people.isEmpty { artistWall(c); return }
        if (selected.isEmpty || onPeople) && detail == nil {
            let r = c.bounds.insetBy(dx: 10, dy: 4)
            icon(
                query.isEmpty ? "music.note.list" : "magnifyingglass",
                R(x: r.minX, y: r.midY - 73, width: r.width, height: 58), 38, pale)
            if needsCoverCheck {
                label(checkingCovers ? L("category.checking") : L("category.checkHint"),
                      R(x: r.minX, y: r.midY, width: r.width, height: 38), 15, pale, .medium, .center)
                if !checkingCovers {
                    let title = L("libraryTools.checkAlbumArtwork")
                    let span = width(title, 13, .medium) + 52
                    c.pill(title, "photo", R(x: r.midX - span / 2, y: r.midY + 46, width: span, height: 34)) {
                        self.inspectCovers()
                    }
                }
                return
            }
            let empty =
                section == 5
                ? L("browse.clickTheHeartBesideASong")
                : section == 6 ? L("browse.songsYouPlayWillAppearHere") : section == 7 ? L("browse.theQueueIsEmpty") : section >= playlistStart ? L("browse.useASongsMoreMenuTo") : L("browse.noSongsHereYet")
            label(
                smartIndex != nil || (inCustomShelf && quality == .any && query.isEmpty) ? L("browse.noSongsMatchTheseRulesYet")
                : quality != .any ? L("browse.noMatchesAdjustTheQualityFilter") : query.isEmpty ? empty : L("browse.noMusicFoundFor", query), R(x: r.minX, y: r.midY, width: r.width, height: 38), 16,
                pale, .medium, .center)
            return
        }
        if albums { albumTiles(c) } else { songRows(c) }
    }
    func albumTiles(_ c: Surface, top: CGFloat = 5) {
        let cols = self.cols
        let t = tile
        for line in rows(c, top, t + 79, (catalog.albums.count + cols - 1) / cols) {
            for col in 0..<cols {
                let i = line * cols + col
                guard catalog.albums.indices.contains(i) else { continue }
                let a = catalog.albums[i]
                let x = CGFloat(col) * (t + gap)
                let y = top + CGFloat(line) * (t + 79)
                let r = R(x: x, y: y, width: t, height: t)
                cover(a.coverTrack, r, 10, 3)
                let menu = { self.albumMenu(a) }
                if c.hover == c.hits.count {
                    box(r, 10, rgb(0, 0.10))
                    let b = R(x: x + 12, y: y + t - 51, width: 39, height: 39)
                    box(b, 20, rgb(0xFFFFFF, 0.92))
                    icon("play.fill", b, 16, rgb(0x202023))
                }
                if prefs.shelf.favorites.contains(a.first.albumID) || prefs.shelf.albumRatings[a.first.albumID] != nil {
                    let marked = prefs.shelf.favorites.contains(a.first.albumID) ? "♥ " : ""
                    let score = prefs.shelf.albumRatings[a.first.albumID].map { "★\($0)" } ?? ""
                    let badge = R(x: r.maxX - 61, y: r.minY + 8, width: 53, height: 24)
                    box(badge, 10, rgb(0,0.58))
                    label(marked + score, badge, 12, .white, .semibold, .center)
                }
                label(a.title, R(x: x, y: y + t + 6, width: t - 30, height: 26), 16, ink, .semibold)
                let caption = onProfile
                    ? (a.first.year > 0 ? String(a.first.year) : L("artistEdit.unknownYear")) + a.discCaption + a.versionCaption
                    : a.first.displayAlbumArtist + a.discCaption + a.versionCaption
                label(
                    caption,
                    R(x: x, y: y + t + 31, width: t - 4, height: 21), 14, pale)
                c.tap(R(x: x, y: y, width: t, height: t + 55), a.title, menu: menu) {
                    let p = c.convert(self.window.mouseLocationOutsideOfEventStream, from: nil)
                    if R(x: x + 9, y: y + t - 54, width: 45, height: 45).contains(p) {
                        self.play(a.songs, 0)
                    } else {
                        self.viewAlbum(a)
                    }
                }
                c.button("ellipsis", R(x: x + t - 28, y: y + t + 6, width: 28, height: 25), 14, pale, L("browse.albumOptions"), menu)
            }
        }
    }
    func paintFolders(_ c: Surface) {
        let w = c.bounds.width
        icon("externaldrive", R(x: 5, y: 3, width: 22, height: 32), 15)
        label(L("browse.musicSources"), R(x: 33, y: 3, width: w - 70, height: 32), 14, ink, .semibold)
        c.button("plus", R(x: w - 32, y: 4, width: 28, height: 28), 13, ink, L("browse.addMusic")) { self.addFiles() }
        c.tap(R(x: 0, y: 0, width: w - 45, height: 34), L("browse.allSources")) {
            self.openFolder("")
        }
        for i in rows(c, 44, 35, catalog.tree.count) {
            let (path, level) = catalog.tree[i]
            let y = 44 + CGFloat(i) * 35
            let x = CGFloat(min(level, 5)) * 14
            let r = R(x: 0, y: y, width: w - 4, height: 32)
            let selected = folder == path
            let tint = sidebarGlyph
            if selected || c.hover == c.hits.count { box(r, 8, selected ? selectionFill : soft) }
            icon(
                level == 0 && (path.hasPrefix("/Volumes/") || library.network.volume(for: path) != nil) ? "externaldrive" : "folder",
                R(x: x + 22, y: y, width: 20, height: 32), 14, tint)
            label(
                leaf(path), R(x: x + 48, y: y, width: w - x - 56, height: 32), 13, ink,
                selected ? .medium : .regular)
            c.tap(r, path, menu: { self.folderMenu(path).show() }) { self.openFolder(path) }
            let closed = collapsed.contains(path)
            if closed || (i + 1 < catalog.tree.count && catalog.tree[i + 1].1 > level) {
                c.button(
                    closed ? "chevron.right" : "chevron.down", R(x: x, y: y, width: 21, height: 32), 10, pale,
                    closed ? L("browse.expand") : L("browse.collapse")
                ) {
                    if closed { self.collapsed.remove(path) } else { self.collapsed.insert(path) }
                    self.recompute()
                }
            }
        }
    }
    func layoutAlbumText() {
        let hidden = mini || full || welcome || detail == nil || selected.isEmpty
        albumTitleField.isHidden = hidden
        albumInfoField.isHidden = hidden
        guard !hidden, let album = detail, let track = album.songs.first else { return }

        let year = track.year > 0 ? "\(track.year)    ·    " : ""
        let edition = album.edition.map {
            album.discCaption + "    ·    " + (albumRules.labels[$0.id] ?? $0.first.pretty)
        } ?? ""
        let info = track.displayAlbumArtist + "    ·    " + year + songCountText(album.songs.count) + edition
        func place(_ field: NSTextField, _ text: String, x: CGFloat, midY: CGFloat) {
            // Replacing the string during layout resets the field editor's selection.
            if field.stringValue != text { field.stringValue = text }
            let height = field.intrinsicContentSize.height
            field.frame = R(x: x, y: floor(midY - height / 2), width: max(0, page.bounds.width - x - 5), height: height)
        }
        place(albumTitleField, album.title, x: 159, midY: 26)
        place(albumInfoField, info, x: 160, midY: 63)
    }

    func songRows(_ c: Surface) {
        let items = selected
        let w = c.bounds.width
        let wide = w >= 660
        if let album = detail, !items.isEmpty, c.visibleRect.minY < 180 {
            cover(album.coverTrack, R(x: 5, y: 5, width: 132, height: 132), 10, 6)
            c.pill(L("artistEdit.playAll"), "play.fill", R(x: 160, y: 91, width: 109, height: 34), primary: true) { self.play(items, 0) }
            c.pill(L("booklets.addToQueue"), "text.badge.plus", R(x: 279, y: 91, width: 135, height: 34)) { self.enqueue(items) }
            c.button("ellipsis", R(x: min(w - 33, 423), y: 91, width: 33, height: 33), 15, ink, L("browse.moreOptions")) {
                self.albumMenu(album)
            }
            if album.versions.count > 1, w >= 595 {
                c.pill(L("browse.editionCount", album.versions.count), "square.stack", R(x: 467, y: 91, width: 128, height: 34)) {
                    self.versionsMenu(album).show()
                }
            }
        }
        let y = rowTop - 32
        let fmt = w - (wide ? 302 : 247)
        label("#", R(x: 14, y: y, width: 25, height: 31), 12, pale, .medium, .center)
        label(selectedRows.isEmpty ? L("library.songs") : L("browse.selected", selectedRows.count), R(x: 57, y: y, width: 130, height: 31), 12, pale)
        label(onPopular ? L("browse.plays") : L("browse.fileFormat"), R(x: fmt, y: y, width: 111, height: 31), 12, pale)
        icon("clock", R(x: w - 91, y: y, width: 46, height: 31), 12, pale)
        box(R(x: 0, y: rowTop - 1, width: w, height: 1), 0, edge)
        let discs = detail?.discs ?? []
        func drawSong(_ i: Int, start: CGFloat, number: Int) {
            let t = items[i]
            let r = R(x: 0, y: start, width: w, height: 51)
            let active = now?.id == t.id && (section != 7 || cursor == i)
            let color = ink
            let left: CGFloat = detail == nil ? 99 : 53
            if active || selectedRows.contains(i) || c.hover == c.hits.count {
                box(r, 8, selectedRows.contains(i) ? accent.withAlphaComponent(0.19) : (active ? selectionFill : soft))
            }
            let n = R(x: 8, y: r.minY, width: 36, height: 51)
            if active || c.hover == c.hits.count {
                icon(active && playing ? "waveform" : "play.fill", n, 14, active ? accent : color)
            } else {
                label(detail != nil ? (t.number > 0 ? "\(t.number)" : "–") : "\(number)", n, 11, pale, .regular, .center, true)
            }
            if left > 60 { cover(t, R(x: 51, y: r.minY + 6, width: 39, height: 39), 5) }
            let tw = fmt - left - 51
            label(
                detail?.edition == nil ? t.title : t.displayTitle, R(x: left, y: r.minY + 4, width: tw, height: 22), 14,
                color, active ? .semibold : .medium)
            label(
                (prefs.shelf.ratings[t.id].map { "★\($0)  ·  " } ?? "") + t.displayArtist + (detail == nil ? "  ·  " + t.album : ""),
                R(x: left, y: r.minY + 25, width: tw, height: 19), 12, pale)
            let spec = onPopular ? playCountText(prefs.playCounts?[t.id] ?? 0) : t.pretty
            label(spec, R(x: fmt, y: r.minY, width: w - fmt - 97, height: 51), wide ? 12 : 11, pale)
            label(clock(t.duration), R(x: w - 100, y: r.minY, width: 60, height: 51), 12, color, .regular, .right, true)
            let menu = { self.songMenu(t, i) }
            c.tap(r, L("browse.play") + t.title + L("browse.toSelectMultiple"), menu: menu) {
                self.trackGesture(c, items: items, index: i, start: start) {
                    if self.selectRow(i) { return }
                    if active {
                        self.toggle()
                    } else if self.section == 7, self.queue.indices.contains(i) {
                        self.jumpQueue(i)
                    } else {
                        self.play(items, i)
                    }
                }
            }
            let liked = prefs.liked.contains(t.id)
            c.button(
                liked ? "heart.fill" : "heart", R(x: fmt - 45, y: r.minY + 10, width: 30, height: 31), 13,
                liked ? accent : pale, liked ? L("browse.removeFromFavorites") : L("browse.addToFavorites")
            ) { self.like(t) }
            c.button("ellipsis", R(x: w - 34, y: r.minY + 10, width: 33, height: 31), 13, pale, L("browse.trackOptions"), menu)
        }
        if discs.count > 1 {
            for (index, d) in discs.enumerated() {
                let y = rowTop + CGFloat(d.range.lowerBound) * 52 + CGFloat(index) * 48
                let first = items[d.range.lowerBound]
                if y + CGFloat(d.range.count) * 52 + 48 < c.visibleRect.minY { continue }
                if y > c.visibleRect.maxY { break }
                if y + 48 >= c.visibleRect.minY {
                    let rect = R(x: 0, y: y + 5, width: w, height: 38)
                    box(rect, 7, soft)
                    cover(first, R(x: 12, y: y + 10, width: 28, height: 28), 4)
                    label("CD \(d.number)", R(x: 55, y: y, width: 84, height: 48), 14, ink, .semibold)
                    label(trackCountText(d.range.count), R(x: 133, y: y, width: 104, height: 48), 12, pale)
                    c.button("play.circle", R(x: w - 39, y: y + 6, width: 34, height: 36), 18, linkBlue, L("browse.playDisc", d.number))
                    {
                        self.play(Array(items[d.range]), 0)
                    }
                }
                for offset in rows(c, y + 48, 52, d.range.count) {
                    drawSong(d.range.lowerBound + offset, start: y + 48 + CGFloat(offset) * 52, number: offset + 1)
                }
            }
        } else {
            for i in rows(c, rowTop, 52, items.count) { drawSong(i, start: rowTop + CGFloat(i) * 52, number: i + 1) }
        }
    }
    var discHeaderHeight: CGFloat {
        let n = detail?.discs.count ?? 0
        return n > 1 ? CGFloat(n) * 48 : 0
    }
}
