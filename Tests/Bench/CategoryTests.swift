#if DEBUG
    import AppKit

    extension Player {
        private func checkCategoryRules() {
            func track(_ path: String, _ title: String, _ year: Int = 0) -> Track {
                Track(path: path, title: title, artist: "Casey", album: title, format: "FLAC",
                      rate: year == 0 ? 44100 : 96000, bits: year == 0 ? 16 : 24, duration: 90, year: year)
            }
            var first = track("/A/Pop/One/01.flac", "Evening", 1997)
            first.fields = ["genre": "Jazz; R&B/Soul；jazz", "tags": "Blue； Night、blue",
                            "country": "CA", "language": "en", "composer": "Bach, J.S."]
            let second = track("/A/Pop/track.flac", "Morning")
            let other = track("/B/Pop/02.flac", "Noon", 2002)
            let near = track("/A/Popular/01.flac", "Evening elsewhere", 1997)
            let loose = track("/B/single.flac", "Loose")
            let lookup = TrackLookup([first, second, other, near, loose])
            var state = Settings()
            var roots = ["/A", "/B"]
            func page(_ category: CategoryScope? = nil, view: ShelfView = .albums, artist: ArtistIdentity? = nil,
                      query: String = "", quality: Fidelity = .any, tree: Bool = false) -> Catalog {
                var result = Catalog()
                result.byID = lookup
                result.buildShelf(.init(category: category, view: view, artist: artist), rootList: roots,
                                  state: state, query: query, quality: quality, folders: tree)
                return result
            }
            let cards = page().categories
            let pop = CategoryScope.directory("/A/Pop")
            precondition(cards.count == 4 && cards.filter(\.disambiguate).count == 2)
            precondition(cards.first { $0.scope == pop }?.tracks == 2)
            precondition(page(cards.first { $0.scope.direct }!.scope).display.map(\.id) == [loose.id])
            precondition(page(pop, query: "evening", quality: .hiRes).display.map(\.id) == [first.id])
            precondition(page(pop, query: "evening", quality: .cd).display.isEmpty)
            let artists = page(pop, view: .artists).people
            precondition(artists.count == 1 && artists[0].tracks.count == 2)
            precondition(page(pop, artist: artists[0].person).albums.count == 2)
            state.browsing.recursive = false
            precondition(page(pop, tree: true).display.map(\.id) == [second.id])
            precondition(page(pop, view: .folders, tree: true).categories.map(\.scope.value) == ["/A/Pop/One"])
            precondition(page(.directory(""), view: .folders, tree: true).categories.count == 2)
            precondition(page(pop).display.count == 2)
            roots.append("/A/Pop/One")
            precondition(page(pop).display.map(\.id) == [second.id])
            precondition(page().categories.reduce(0) { $0 + $1.tracks } == 5)
            for (kind, label) in [(CategoryKind.genre, "r&b/soul"), (.composer, "bach, j.s."), (.region, "ca"),
                                  (.tags, "night"), (.language, "en"), (.decade, "1990")] {
                state.browsing.group = kind
                let groups = page().categories
                let card = groups.first { $0.scope.value == label }!
                precondition(groups.last?.scope.value == "")
                precondition(page(card.scope).display.count == (kind == .decade ? 2 : 1))
                if kind == .genre || kind == .tags {
                    precondition(groups.count == 3 && groups.allSatisfy { $0.tracks == 1 || $0.tracks == 4 })
                }
            }
            var item = SavedCategory(name: "Night", folders: ["/A/Pop", "/A/Pop/One", "/B/Pop"])
            item.rule = SmartRule(quality: .hiRes, filters: SmartFilters(tag: "night", genre: "jazz", since: 1990, until: 1999))
            item.composer = "Bach"
            item.region = "ca"
            precondition(item.select(lookup, state: state, missing: []).map(\.id) == [first.id])
            item.rule.filters?.any = true
            precondition(item.select(lookup, state: state, missing: []).map(\.id) == [first.id, other.id])
            var gaps = SavedCategory(name: "Check", gaps: .either)
            precondition(gaps.select(lookup, state: state, missing: [first.albumID]).count == 3)
            gaps.gaps = .artwork
            precondition(gaps.select(lookup, state: state, missing: []).isEmpty)
            precondition(gaps.select(lookup, state: state, missing: [first.albumID]).map(\.id) == [first.id])
            state.browsing.group = .custom
            state.browsing.saved = [item, gaps]
            let restored = try! JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(state))
            precondition(restored.browsing.saved == [item, gaps] && !restored.browsing.recursive)
            precondition(page(query: "NIGHT").categories.map(\.tracks) == [2])
            precondition(page(.custom(item), view: .songs, quality: .cd).display.isEmpty)
            precondition(!SavedCategory(name: "Bad", folders: ["relative"]).valid)
            var disc2 = track("/A/Pop/One/02.flac", "Evening", 1997)
            disc2.disc = 2
            let alt1 = track("/B/One/01.flac", "Evening", 1997)
            let alt2 = track("/B/One/02.flac", "Evening", 1997)
            let family = TrackLookup([first, disc2, alt1, alt2])
            var dynamic = SavedCategory(name: "Unopened", folders: ["/A"])
            dynamic.rule.albumActivity = .unopened
            func matches() -> [Track] { dynamic.select(family, state: state, missing: []) }
            precondition(matches().count == 2 && dynamic.select(TrackLookup(), state: state, missing: []).isEmpty)
            state.playCounts = [alt1.id: 1]
            precondition(matches().isEmpty)
            dynamic.rule.albumActivity = .partial
            precondition(matches().count == 2)
            state.playCounts?[disc2.id] = 1
            precondition(matches().count == 2)
            state.playCounts?[first.id] = 1
            dynamic.rule.albumActivity = .covered
            precondition(matches().count == 2)
            dynamic.rule.albumActivity = .forgotten
            precondition(matches().isEmpty)
            for id in [first.id, disc2.id, alt1.id] { state.shelf.events[id] = [1] }
            precondition(matches().count == 2)
            state.shelf.events[alt1.id] = [Date().timeIntervalSince1970]
            precondition(matches().isEmpty)
            dynamic.rule.albumActivity = .covered
            dynamic.rule.groups = [.init(mode: .any, terms: [.init(field: .genre, value: "jazz"), .init(field: .tags, value: "Night")]),
                                   .init(mode: .none, terms: [.init(field: .title, value: "live")])]
            precondition(matches().map(\.id) == [first.id])
            for group in dynamic.rule.groups! { precondition(GroupEditor(group).result() == group) }
            dynamic.rule.filters = SmartFilters(exclude: "Evening")
            precondition(matches().isEmpty && CategoryEditor(dynamic) { [] }.result() == dynamic)
            print("Category rules, metadata, missing fields, overlapping roots and folder boundaries passed")
        }

        func checkCategories(_ snap: @escaping (String, NSView?) -> Void) {
            checkCategoryRules()
            try! checkDiscovery()
            let source = homeDir.appendingPathComponent("Collection")
            let demo = Bundle.main.resourceURL!.appendingPathComponent("Demo")
            let groups = ["Acoustic", "Blues", "Chamber", "Electronic", "Folk", "Jazz", "Live", "Piano",
                          "Pop", "Rock", "Soul", "Soundtracks", "World"]
            try! FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let samples = try! FileManager.default.contentsOfDirectory(atPath: demo.path).sorted()
            var total = 0
            for (i, group) in groups.enumerated() {
                let directory = source.appendingPathComponent(group)
                try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let count = group == "Jazz" || group == "Blues" ? 3 : 1 + i % 3
                for j in 0..<count {
                    let name = samples[(i / 3 + j) % samples.count]
                    try! FileManager.default.copyItem(at: demo.appendingPathComponent(name), to: directory.appendingPathComponent(name))
                    total += 1
                }
            }
            let path = source.appendingPathComponent("Jazz").path
            let scope = CategoryScope.directory(path)
            prefs.style = 1
            applyAppearance()
            window.setContentSize(NSSize(width: 1210, height: 710))
            library.add([source])
            Task { @MainActor in
                @MainActor func until(_ line: Int = #line, _ condition: () -> Bool) async {
                    for _ in 0..<1200 {
                        if condition() { return }
                        try! await Task.sleep(nanoseconds: 20_000_000)
                    }
                    fatalError("Category timeout at \(line), \(self.library.status), \(self.selected.count) songs")
                }
                await until { !library.scanning && catalog.byID.entries.count == total }
                navigate(categorySection)
                await until { shelfReady && catalog.categories.count == groups.count }
                snap("categories", nil)
                await until { thumbnails.isEmpty }
                snap("categories", nil)
                scroll.contentView.scroll(to: P(x: 0, y: 90))
                scroll.reflectScrolledClipView(scroll.contentView)
                let y = scroll.contentView.bounds.minY
                precondition(y > 0)
                page.hits.first { $0.tip == path }!.click()
                await until { shelfReady && catalog.albums.count == 3 }
                precondition(shelfRequest.category == scope && selected.count == 3)
                snap("categoryAlbums", nil)
                viewAlbum(catalog.albums[0])
                precondition(selected.count == 1 && detail != nil)
                back()
                precondition(albums && selected.count == 3)
                search.stringValue = "Calla"
                controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
                await until { selected.count == 1 && !query.isEmpty }
                precondition(selected[0].path.hasPrefix(path + "/"))
                back()
                await until { selected.count == 3 }
                setShelfView(.artists)
                await until { shelfReady && !catalog.people.isEmpty }
                let artist = catalog.people[0]
                visitArtist(artist)
                await until { shelfReady && selected.count == artist.tracks.count }
                precondition(selected.allSatisfy { $0.path.hasPrefix(path + "/") })
                back()
                await until { shelfReady && onPeople && !catalog.people.isEmpty }
                setShelfView(.songs)
                await until { shelfReady && selected.count == 3 }
                applyQuality(.flac)
                back()
                await until { categoryHome && shelfReady }
                precondition(scroll.contentView.bounds.minY == y)
                navigate(categorySection, category: scope)
                await until { shelfReady && selected.count == 3 }
                precondition(shelfRequest.view == .songs && quality == .flac)
                snap("categorySongs", nil)
                showQueue()
                back()
                await until { shelfReady && shelfRequest.category == scope && selected.count == 3 }
                collapsed.insert(source.path)
                openFolder(path)
                await until { shelfReady && catalog.albums.count == 3 }
                snap("folderAlbums", nil)
                precondition(folders.hits.contains { $0.tip == path })
                root.hits.first { $0.tip == L("category.recursive") }!.click()
                await until { selected.isEmpty }
                toggleSubfolders()
                await until { selected.count == 3 }
                setShelfView(.folders)
                await until { shelfReady && catalog.categories.count == 3 }
                snap("categoryFolders", nil)
                let topWithoutCategories = playlistsTop
                let original = prefs.browsing.saved
                prefs.browsing.saved = (0..<12).map { SavedCategory(name: "Shelf \($0)") }
                precondition(playlistsTop == topWithoutCategories)
                prefs.browsing.saved = original
                pinCategory(path)
                await until { shelfReady && selected.count == 3 }
                pinCategory(path)
                await until { shelfReady && selected.count == 3 }
                precondition(prefs.browsing.saved.count == 1)
                var saved = prefs.browsing.saved[0]
                saved.name = "Jazz & Blues"
                saved.folders.append(source.appendingPathComponent("Blues").path)
                let paths = categoryDirectories(including: saved.folders)
                precondition(paths.contains(path) && paths.contains(source.path))
                let picker = CategoryFolderPicker(paths)
                for name in ["Jazz", "Blues"] {
                    picker.filter(name)
                    picker.list.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
                picker.filter("")
                precondition(Set(picker.selection) == Set(saved.folders))
                let editor = CategoryEditor(saved) { paths }
                precondition(editor.result() == saved)
                let backing = Surface(frame: editor.view.bounds)
                backing.paint = { box($0.bounds, 0, paper) }
                backing.addSubview(editor.view)
                root.addSubview(backing)
                snap("categoryEditor", backing)
                backing.removeFromSuperview()
                saveCategory(saved)
                await until { shelfReady && catalog.albums.count == 3 }
                precondition(selected.count == 3 && catalog.albums.allSatisfy { $0.versions.count == 2 })
                setShelfView(.songs)
                await until { shelfReady && selected.count == 6 }
                precondition(prefs.browsing.saved == [saved])
                setGrouping(.custom)
                await until { shelfReady && catalog.categories.first?.tracks == 6 }
                snap("categoryCustom", nil)
                precondition(side.hits.contains { $0.tip == views[categorySection] })
                precondition(!side.hits.contains { $0.tip == saved.name })
                precondition(playlistsTop == topWithoutCategories)
                saved.gaps = .artwork
                saveCategory(saved)
                await until { shelfReady && selected.isEmpty }
                snap("categoryMissing", nil)
                precondition(needsCoverCheck && page.hits.contains { $0.tip == L("libraryTools.checkAlbumArtwork") })
                print("Category navigation, scoped artist, position, folder cards, pin and editor passed")
                NSApp.terminate(nil)
            }
        }
    }
#endif
