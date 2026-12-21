import AppKit

extension Player {
    var inShelf: Bool { section == categorySection || section == 4 }
    var categoryHome: Bool { section == categorySection && shelfRequest.category == nil }
    var showingCards: Bool {
        inShelf && detail == nil && (categoryHome || shelfRequest.view == .folders)
    }
    var inCustomShelf: Bool {
        section == categorySection && (shelfRequest.category?.kind ?? prefs.browsing.group) == .custom
    }
    var needsCoverCheck: Bool {
        guard inCustomShelf, !checkedCovers, let scope = shelfRequest.category,
              let item = prefs.browsing.saved.first(where: { $0.id.uuidString == scope.value }) else { return false }
        return item.gaps == .artwork || item.gaps == .either
    }
    var shelfKey: String {
        if section == 4 { return "tree:" + folder }
        return shelfRequest.category?.key ?? "groups:" + prefs.browsing.group.rawValue
    }

    func rememberShelfPosition() {
        guard inShelf, shelfReady else { return }
        let y = shelfRequest.artist != nil ? shelfArtistY :
            (detail == nil ? scroll.contentView.bounds.minY : albumScroll.y)
        let view: ShelfView = shelfRequest.artist == nil ? shelfRequest.view : .artists
        if prefs.browsing.positions.count >= 512, prefs.browsing.positions[shelfKey] == nil,
           let first = prefs.browsing.positions.keys.first {
            prefs.browsing.positions[first] = nil
        }
        prefs.browsing.positions[shelfKey] = .init(view: view, y: max(0, y), quality: quality)
        save()
    }

    func configureShelf(_ category: CategoryScope?) {
        if section == 4 && !folder.isEmpty {
            collapsed = collapsed.filter { $0 == folder || !CategoryScope.includes(folder, under: $0) }
        }
        shelfRequest.category = category
        shelfRequest.artist = nil
        let position = prefs.browsing.positions[shelfKey]
        shelfRequest.view = position?.view ?? (section == 4 ? prefs.browsing.folderView : .albums)
        if shelfRequest.view == .folders && section != 4 { shelfRequest.view = .albums }
        quality = category == nil ? .any : (position?.quality ?? .any)
        restoreShelfY = position?.y ?? 0
        shelfReady = false
    }

    func restoreShelfPosition() {
        guard inShelf else { return }
        shelfReady = true
        guard let y = restoreShelfY else { return }
        restoreShelfY = nil
        if section == 4, let row = catalog.tree.firstIndex(where: { $0.0 == folder }) {
            folders.scrollToVisible(R(x: 0, y: 44 + CGFloat(row) * 35, width: 1, height: 35))
        }
        scroll.contentView.scroll(to: P(x: 0, y: min(y, max(0, page.bounds.height - scroll.contentView.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func openFolder(_ path: String) {
        if section == 4 { rememberShelfPosition() }
        folder = path
        if section != 4 { navigate(4); return }
        detail = nil
        debounce?.cancel()
        query = ""
        search.stringValue = ""
        configureShelf(.directory(path))
        catalog.categories = []
        catalog.people = []
        catalog.albums = []
        catalog.display = []
        recompute(top: true)
        layout()
    }

    func setShelfView(_ view: ShelfView) {
        guard inShelf, !categoryHome, view != .folders || section == 4 else { return }
        if shelfRequest.artist != nil && (view == .artists || view == .folders) {
            shelfRequest.artist = nil
            if view == .artists { restoreShelfY = shelfArtistY }
        }
        shelfRequest.view = view
        if section == 4 && shelfRequest.artist == nil {
            prefs.browsing.folderView = view
            save()
        }
        shelfReady = false
        catalog.categories = []
        catalog.people = []
        catalog.albums = []
        catalog.display = []
        recompute(top: true)
    }

    func shelfBack() {
        if shelfRequest.artist != nil {
            setShelfView(.artists)
        } else if !query.isEmpty {
            debounce?.cancel()
            query = ""
            search.stringValue = ""
            recompute(top: true)
        } else if !categoryHome && section == categorySection {
            navigate(categorySection)
        } else if quality != .any {
            applyQuality(.any)
        } else if section == 4 && !folder.isEmpty {
            let upper = parent(folder)
            openFolder(library.roots.contains(folder) || upper == folder ? "" : upper)
        }
    }

    func setGrouping(_ kind: CategoryKind) {
        rememberShelfPosition()
        prefs.browsing.group = kind
        shelfReady = false
        save()
        navigate(categorySection)
    }

    func toggleSubfolders() {
        prefs.browsing.recursive.toggle()
        save()
        recompute(top: true)
    }

    func folderMenu(_ path: String) -> NSMenu {
        let menu = NSMenu()
        menu.option(L("category.browseAlbums")) {
            self.openFolder(path)
            self.restoreShelfY = nil
            self.setShelfView(.albums)
        }
        if !path.isEmpty {
            menu.option(L("category.pin")) { self.pinCategory(path) }
            menu.option(L("category.fromFolder")) { self.editCategory(SavedCategory(name: leaf(path), folders: [path])) }
        }
        return menu
    }

    func categoryMenu(_ scope: CategoryScope) -> NSMenu {
        if scope.kind == .folder { return folderMenu(scope.value) }
        let menu = NSMenu()
        menu.option(L("category.open")) { self.navigate(categorySection, category: scope) }
        if let saved = prefs.browsing.saved.first(where: { $0.id.uuidString == scope.value && scope.kind == .custom }) {
            menu.sep()
            menu.option(L("category.edit")) { self.editCategory(saved) }
            menu.option(L("category.remove")) { self.removeCategory(saved) }
        }
        return menu
    }

    func shelfMenu() -> NSMenu {
        let menu = NSMenu()
        if !categoryHome {
            if !selected.isEmpty {
                menu.option(L("artistEdit.playAll")) { self.play(self.selected, 0) }
                menu.option(L("booklets.addToQueue")) { self.enqueue(self.selected) }
                menu.sep()
            }
            if section == 4 {
                if !showingCards {
                    menu.option(L("category.recursive"), prefs.browsing.recursive) { self.toggleSubfolders() }
                }
                if !folder.isEmpty {
                    menu.option(L("category.pin")) { self.pinCategory(self.folder) }
                    menu.option(L("category.fromFolder")) {
                        self.editCategory(SavedCategory(name: leaf(self.folder), folders: [self.folder]))
                    }
                }
            }
            if let scope = shelfRequest.category {
                if scope.kind == .folder && section == categorySection {
                    menu.option(L("category.openFolder")) { self.openFolder(scope.value) }
                    menu.option(L("category.pin")) { self.pinCategory(scope.value) }
                } else if scope.kind == .custom,
                          let saved = prefs.browsing.saved.first(where: { $0.id.uuidString == scope.value }) {
                    menu.option(L("category.edit")) { self.editCategory(saved) }
                    menu.option(L("category.remove")) { self.removeCategory(saved) }
                }
            }
            if !showingCards && !onPeople {
                let sort = NSMenu()
                for (i, label) in sorts.enumerated() {
                    sort.option(label, prefs.browsing.sort == i) {
                        self.prefs.browsing.sort = i
                        self.save()
                        self.recompute(top: true)
                    }
                }
                menu.sub(L("smart.sortBy"), sort)
            }
            menu.sep()
        }
        menu.option(L("category.create")) { self.editCategory() }
        menu.option(L("libraryTools.checkAlbumArtwork")) { self.inspectCovers() }
        menu.option(L("browse.refresh")) { self.library.refresh() }
        return menu
    }

    func shelfHeader(_ c: Surface, _ w: CGFloat) {
        let scope = shelfRequest.category
        let canBack = !query.isEmpty || quality != .any || shelfRequest.artist != nil ||
            (section == 4 ? !folder.isEmpty : !categoryHome)
        let start = left + (canBack ? 34 : 0)
        if canBack {
            c.button("chevron.left", R(x: left - 6, y: 41, width: 34, height: 35), 18, ink, L("browse.back")) { self.back() }
        }
        let more = R(x: w - 73, y: 42, width: 36, height: 34)
        box(more, 17, .clear, edge)
        c.button("ellipsis", more, 16, ink, L("browse.moreOptions")) { self.shelfMenu().show(relativeTo: more, in: c) }
        var end = more.minX - 11
        if categoryHome {
            let add = L("category.create")
            let size = width(add, 13, .medium) + 47
            c.pill(add, "plus", R(x: end - size, y: 42, width: size, height: 34), primary: true) { self.editCategory() }
            end -= size + 10
            let group = prefs.browsing.group.label
            let span = width(group, 13, .medium) + 50
            let r = R(x: end - span, y: 42, width: span, height: 34)
            c.pill(group, "chevron.up.chevron.down", r) {
                let menu = NSMenu()
                for kind in CategoryKind.allCases {
                    if kind == .custom { menu.sep() }
                    menu.option(kind.label, kind == self.prefs.browsing.group) { self.setGrouping(kind) }
                }
                menu.show(relativeTo: r, in: c)
            }
            end -= span
        } else {
            let tabs = ShelfView.allCases.filter { $0 != .folders || section == 4 }
            let step: CGFloat = 37
            let span = 6 + CGFloat(tabs.count) * step
            end -= span
            box(R(x: end, y: 42, width: span, height: 34), 17, soft, edge)
            for (i, tab) in tabs.enumerated() {
                let r = R(x: end + 3 + CGFloat(i) * step, y: 45, width: step, height: 28)
                let active = shelfRequest.view == tab
                if active { box(r, 14, dark ? rgb(0x505055) : .white, shadow: 2) }
                icon(tab.symbol, r, 14, active ? ink : pale)
                c.tap(r, tab.label) { self.setShelfView(tab) }
            }
            end -= 10
            let size = max(86, width(quality.short, 13, .medium) + 44)
            let r = R(x: end - size, y: 42, width: size, height: 34)
            c.pill(quality.short, "line.3.horizontal.decrease.circle", r, primary: quality != .any) {
                self.qualityMenu(allowSmart: false).show(relativeTo: r, in: c)
            }
            end -= size + 10
            if !selected.isEmpty {
                let play = R(x: end - 34, y: 42, width: 34, height: 34)
                box(play, 17, buttonFill)
                c.button("play.fill", play, 13, .white, L("artistEdit.playAll")) { self.play(self.selected, 0) }
                end -= 78
                let dice = R(x: end, y: 42, width: 34, height: 34)
                box(dice, 17, c.hover == c.hits.count ? selectionFill : soft, edge)
                icon("dice", dice, 16, linkBlue)
                c.tap(dice, L("lucky.inScope"), menu: { self.luckyMenu(scope: self.luckyScope).show() }) {
                    self.startLucky(scope: self.luckyScope)
                }
            }
        }
        let title = shelfRequest.artist?.name ?? scope?.name ?? L("category.title")
        var info = [String]()
        if shelfRequest.artist != nil, let scope { info.append(scope.name) }
        if showingCards { info.append(L("category.groupCount", catalog.categories.count.formatted())) }
        else {
            if onPeople { info.append(artistCountText(catalog.people.count)) }
            if albums { info.append(albumCountText(catalog.albums.count)) }
            info.append(songCountText(selected.count))
        }
        if needsCoverCheck && !selected.isEmpty { info.append(L("category.checkHint")) }
        if !library.status.isEmpty { info.append(library.status) }
        let size = max(60, end - start - 12)
        label(title, R(x: start, y: 27, width: size, height: 40), 28, ink, .bold)
        var x = start + 1
        if section == 4 && !showingCards {
            let text = L("category.recursive")
            let span = width(text, 12.5) + 22
            let r = R(x: x, y: 64, width: span, height: 24)
            let checked = prefs.browsing.recursive
            icon(checked ? "checkmark.square.fill" : "square", R(x: x, y: 64, width: 15, height: 24),
                 13, checked ? linkBlue : pale)
            label(text, R(x: x + 19, y: 65, width: span - 19, height: 21), 12.5, ink)
            c.tap(r, text) { self.toggleSubfolders() }
            x += span + 12
        }
        label(info.joined(separator: "  ·  "), R(x: x, y: 65, width: size - (x - start), height: 21), 12.5, pale)
    }

    var categoryColumns: Int { max(1, Int((page.bounds.width + gap) / 300)) }
    var categoryWidth: CGFloat { floor((page.bounds.width + gap) / CGFloat(categoryColumns)) - gap }
    var categoryStride: CGFloat { 134 }
    var categoryHeight: CGFloat {
        CGFloat((catalog.categories.count + categoryColumns - 1) / categoryColumns) * categoryStride + 10
    }

    func categoryWall(_ c: Surface) {
        if catalog.categories.isEmpty {
            let empty = !query.isEmpty ? L("category.noMatch") : categoryHome && prefs.browsing.group == .custom
                ? L("category.noCustom") : L("category.noChildren")
            icon("square.grid.2x2", R(x: 0, y: c.bounds.midY - 65, width: c.bounds.width, height: 40), 27, pale)
            label(empty, R(x: 0, y: c.bounds.midY - 13, width: c.bounds.width, height: 32), 14, pale, .medium, .center)
            if !categoryHome {
                c.pill(L("category.browseAlbums"), "square.stack", R(x: c.bounds.midX - 85, y: c.bounds.midY + 29,
                                                                     width: 170, height: 34)) { self.setShelfView(.albums) }
            }
            return
        }
        let cols = categoryColumns, w = categoryWidth
        for line in rows(c, 4, categoryStride, (catalog.categories.count + cols - 1) / cols) {
            for col in 0..<cols {
                let i = line * cols + col
                guard catalog.categories.indices.contains(i) else { continue }
                let item = catalog.categories[i], scope = item.scope
                let r = R(x: CGFloat(col) * (w + gap), y: 4 + CGFloat(line) * categoryStride, width: w, height: 115)
                box(r, 13, c.hover == c.hits.count ? selectionFill : soft, ink.withAlphaComponent(0.05))
                let art = R(x: r.minX + 12, y: r.minY + 12, width: 91, height: 91)
                mosaic(item.covers, art)
                let x = art.maxX + 14
                label(scope.name, R(x: x, y: r.minY + 16, width: w - 141, height: 26), 16, ink, .semibold)
                let count = albumCountText(item.albums) + " · " + songCountText(item.tracks)
                label(count, R(x: x, y: r.minY + 46, width: w - 125, height: 22), 12.5, pale)
                let sub: String
                if item.disambiguate { sub = parent(scope.value) }
                else if scope.direct { sub = L("category.onlyHere") }
                else if scope.kind == .folder && categoryHome { sub = leaf(parent(scope.value)) }
                else { sub = scope.kind.label }
                label(sub, R(x: x, y: r.minY + 74, width: w - 154, height: 21), 11.5, pale,
                      lineBreak: .byTruncatingMiddle)
                let menu = { self.categoryMenu(scope).show() }
                let tip = scope.kind == .folder ? scope.value : scope.name
                c.tap(r, tip, menu: menu) {
                    if self.section == 4 { self.openFolder(scope.value) }
                    else { self.navigate(categorySection, category: scope) }
                }
                c.button("ellipsis", R(x: r.maxX - 36, y: r.maxY - 39, width: 30, height: 30),
                         13, pale, L("browse.moreOptions"), menu)
            }
        }
    }

    private func mosaic(_ songs: [Track], _ r: R) {
        if songs.isEmpty {
            box(r, 8, soft)
            icon("square.stack", r, 24, pale)
        } else if songs.count == 1 {
            cover(songs[0], r, 8, 2)
        } else if songs.count < 4 {
            let side = songs.count == 2 ? 73.0 : 65.0
            let step = (r.width - side) / CGFloat(songs.count - 1)
            for i in songs.indices.reversed() {
                let delta = CGFloat(i) * step
                cover(songs[i], R(x: r.minX + delta, y: r.minY + delta, width: side, height: side), 6, 3)
            }
        } else {
            for (i, t) in songs.prefix(4).enumerated() {
                let cell = R(x: r.minX + CGFloat(i % 2) * 46, y: r.minY + CGFloat(i / 2) * 46, width: 45, height: 45)
                cover(t, cell, 4)
            }
        }
    }
}
