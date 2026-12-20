import Cocoa

// Match the file, independent of the current output route and DAC settings.
enum Fidelity: String, Codable, CaseIterable {
    case any, cd, hiRes, pcm96, pcm192, dsd, dsd64, dsd128, dsd256, flac, wav, alac, aiff, ape
    var label: String {
        switch self {
        case .any: return L("smart.allFormats")
        case .cd: return L("smart.cdSpecification")
        case .hiRes: return L("smart.hiResSpecification")
        case .pcm96: return "PCM · 24 bit / 96 kHz"
        case .pcm192: return "PCM · 24 bit / 192 kHz"
        case .dsd: return L("smart.allDSD")
        default: return rawValue.uppercased()
        }
    }
    var short: String {
        switch self {
        case .any: return L("smart.quality")
        case .cd: return L("smart.cdQuality")
        case .hiRes: return L("smart.hiRes")
        case .pcm96: return "24/96"
        case .pcm192: return "24/192"
        case .dsd: return "DSD"
        default: return label
        }
    }
    func matches(_ t: Track) -> Bool {
        switch self {
        case .any: return true
        case .dsd: return t.isDSD
        case .dsd64, .dsd128, .dsd256:
            let multiple = self == .dsd64 ? 64.0 : (self == .dsd128 ? 128.0 : 256.0)
            return t.isDSD && t.rate == multiple * 44100
        case .cd, .hiRes, .pcm96, .pcm192:
            guard ["FLAC", "AIFF", "ALAC", "WAV", "APE", "CAF"].contains(t.format.uppercased()) else { return false }
            if self == .cd { return t.bits == 16 && t.rate == 44100 }
            if self == .hiRes { return t.bits >= 24 && t.rate >= 88200 }
            return t.bits == 24 && t.rate == (self == .pcm96 ? 96000 : 192000)
        default: return t.format.uppercased() == label
        }
    }
}

struct SmartFilters: Codable, Equatable {
    var any = false, favoriteAlbum = false, never = false
    var exclude = "", tag = "", genre = "", language = ""
    var rating = 0, albumRating = 0, since = 0, until = 0, plays = 0, lastDays = 0
    var limit = 0, sort = 0
    static let sorting = [L("smart.libraryOrder"),L("library.recentlyAdded"),L("smart.mostPlayed"),L("smart.mostPlayedIn30Days"),L("player.recentlyPlayed"),L("smart.highestRated"),L("smart.latestOriginalRelease"),L("smart.latestEdition"),L("smart.songTitle")]
    var valid: Bool {
        (0...5).contains(rating) && (0...5).contains(albumRating) && Self.sorting.indices.contains(sort)
            && [since,until].allSatisfy { (0...9999).contains($0) } && (until == 0 || since <= until)
            && (-36500...36500).contains(lastDays) && (0...1000000).contains(plays) && (0...100000).contains(limit)
            && [tag,genre,language,exclude].allSatisfy { $0.utf8.count <= 1024 && !$0.utf8.contains(0) }
    }
}

struct SmartRule: Codable, Equatable {
    var quality: Fidelity = .any
    var text = ""
    var liked = false
    var days = 0
    var decade = 0
    var filters: SmartFilters?
    var albumActivity: AlbumActivity?
    var groups: [MatchGroup]?
    var features: FeatureFilter?
    static let intervals = [0, 7, 30, 90, 365]
    static let decades = [0] + Array(stride(from: 2020, through: 1900, by: -10))
    var valid: Bool {
        (features?.valid ?? true) && (groups?.count ?? 0) <= 8 && (groups?.allSatisfy(\.valid) ?? true) &&
            (filters?.valid ?? true) && Self.intervals.contains(days) && Self.decades.contains(decade)
            && text.count <= 200 && !text.utf8.contains(0) && text.utf8.count <= 1024
    }
    func select(_ index: TrackLookup, liked ids: Set<String>, now: Double = Date().timeIntervalSince1970,
                state: Settings = Settings(), families: [Album]? = nil,
                scope: ((Track) -> Bool)? = nil,
                extra: ((Track) -> [Bool])? = nil) -> [Track] {
        guard valid else { return [] }
        let membership = albumActivity?.members(families ?? Album.organize(index.entries, rules: state.organization ?? AlbumRules()),
                                                state: state, now: now)
        let f = filters ?? SmartFilters()
        let shelf = state.shelf
        let start = now - Double(days) * 86400
        let matches = text.isEmpty ? Set<String>() : Set(index.matching(index.entries, text, path: false, all: true).map(\.id))
        let excluded = f.exclude.isEmpty ? Set<String>() : Set(index.matching(index.entries, f.exclude, path: false, all: true).map(\.id))
        let ratings = shelf.ratings, counts = state.playCounts ?? [:]
        func last(_ t: Track) -> Double { shelf.events[t.id]?.last ?? 0 }
        var recent = [String: Int]()
        var items = index.entries.filter { t in
            guard !excluded.contains(t.id), scope?(t) != false, membership?.contains(t.id) != false,
                  features?.matches(shelf.analysis(t)) != false,
                  groups?.allSatisfy({ $0.matches(t) }) != false else { return false }
            var checks = extra?(t) ?? []
            if liked { checks.append(ids.contains(t.id)) }
            if days > 0 { checks.append(t.added >= start) }
            if decade > 0 { checks.append(t.year >= decade && t.year < decade + 10) }
            if quality != .any { checks.append(quality.matches(t)) }
            if !text.isEmpty { checks.append(matches.contains(t.id)) }
            if f.favoriteAlbum { checks.append(shelf.favorites.contains(t.albumID)) }
            if f.never { checks.append((counts[t.id] ?? 0) == 0) }
            if f.plays > 0 { checks.append((counts[t.id] ?? 0) >= f.plays) }
            if f.lastDays != 0 {
                let threshold = now - Double(abs(f.lastDays))*86400
                checks.append(f.lastDays > 0 ? last(t) >= threshold : (last(t) > 0 && last(t) < threshold || (counts[t.id] ?? 0) == 0))
            }
            if f.rating > 0 { checks.append((ratings[t.id] ?? 0) >= f.rating) }
            if f.albumRating > 0 { checks.append((shelf.albumRatings[t.albumID] ?? 0) >= f.albumRating) }
            if f.since > 0 || f.until > 0 { checks.append(t.year > 0 && t.year >= f.since && (f.until == 0 || t.year <= f.until)) }
            if !f.genre.isEmpty { checks.append(t.field("genre").localizedCaseInsensitiveContains(f.genre)) }
            if !f.language.isEmpty { checks.append(t.field("language").localizedCaseInsensitiveContains(f.language)) }
            if !f.tag.isEmpty {
                checks.append(CategoryKind.tags.values(t).contains {
                    $0.localizedCaseInsensitiveCompare(f.tag) == .orderedSame
                })
            }
            guard checks.isEmpty || (f.any ? checks.contains(true) : !checks.contains(false)) else { return false }
            if f.sort == 3 {
                let n = shelf.events[t.id]?.filter { $0 >= now - 30*86400 && $0 <= now }.count ?? 0
                guard n > 0 else { return false }
                recent[t.id] = n
            }
            return true
        }
        if f.sort > 0 {
            items.sort { l,r in
                switch f.sort {
                case 1: return l.added > r.added
                case 2: return (counts[l.id] ?? 0) > (counts[r.id] ?? 0)
                case 3: return (recent[l.id] ?? 0) > (recent[r.id] ?? 0)
                case 4: return last(l) > last(r)
                case 5: return (ratings[l.id] ?? 0) > (ratings[r.id] ?? 0)
                case 6: return l.year > r.year
                case 7: return (l.editionYear ?? 0) > (r.editionYear ?? 0)
                default: return l.title.localizedStandardCompare(r.title) == .orderedAscending
                }
            }
        }
        return f.limit > 0 ? Array(items.prefix(f.limit)) : items
    }
}

extension Player {
    var smartIndex: Int? {
        let i = section - playlistStart
        return prefs.lists.indices.contains(i) && prefs.lists[i].rule != nil ? i : nil
    }
    func applyQuality(_ value: Fidelity) {
        quality = value
        detail = nil
        recompute(top: true)
    }
    func qualityMenu(allowSmart: Bool = true) -> NSMenu {
        let menu = NSMenu()
        for value in Fidelity.allCases {
            if value == .cd || value == .dsd || value == .flac { menu.sep() }
            menu.option(value.label, quality == value) { self.applyQuality(value) }
        }
        if allowSmart {
            menu.sep()
            menu.option(L("smart.saveCurrentFiltersAsSmartPlaylist")) { self.smartEditor() }
        }
        return menu
    }
    func newPlaylistMenu() {
        let m = NSMenu()
        m.option(L("menu.importM3UM3U8")) { self.importM3U() }
        m.option(L("menu.newPlaylist")) { self.newList() }
        m.option(L("menu.newSmartPlaylist")) { self.smartEditor() }
        m.sep()
        m.option(L("smart.top50InTheLast30")) {
            self.smartEditor(preset: SmartRule(filters: SmartFilters(limit: 50, sort: 3)), suggested: L("smart.topTracksIn30Days"))
        }
        m.option(L("smart.favoriteAlbums")) {
            self.smartEditor(preset: SmartRule(filters: SmartFilters(favoriteAlbum: true)), suggested: L("booklets.favoriteAlbums"))
        }
        m.option(L("smart.musicAddedInTheLast30")) {
            self.smartEditor(preset: SmartRule(days: 30), suggested: L("smart.last30Days"))
        }
        m.option(L("smart.favoriteDSDTracks")) {
            self.smartEditor(preset: SmartRule(quality: .dsd, liked: true), suggested: L("smart.favoriteDSDTracksLabel"))
        }
        m.show()
    }
    func smartEditor(_ index: Int? = nil, preset: SmartRule? = nil, suggested: String = "") {
        guard window.attachedSheet == nil else { return }
        if let i = index, !prefs.lists.indices.contains(i) || prefs.lists[i].rule == nil { return }
        let previous = index.map { prefs.lists[$0] }
        let rule = previous?.rule ?? preset ?? SmartRule(quality: quality, text: query)
        let alert = NSAlert()
        alert.messageText = index == nil ? L("smart.newSmartPlaylist") : L("smart.editSmartPlaylist")
        alert.informativeText = L("smart.leaveFieldsBlankForNoLimit")
        let f = rule.filters ?? SmartFilters()
        let view = NSView(frame: R(x: 0, y: 0, width: 636, height: 374))
        func row(_ caption: String, _ control: NSControl, _ n: Int) {
            let y = CGFloat(343 - 34 * (n % 11))
            let x = CGFloat(n / 11 * 322)
            let label = NSTextField(labelWithString: caption)
            label.frame = R(x: x, y: y + 3, width: 111, height: 21)
            label.textColor = .secondaryLabelColor
            control.frame = R(x: x + 115, y: y, width: 193, height: 26)
            control.setAccessibilityLabel(caption)
            view.addSubview(label)
            view.addSubview(control)
        }
        let name = NSTextField(), words = NSTextField()
        name.placeholderString = L("smart.playlistName")
        name.stringValue = previous?.name ?? suggested
        words.placeholderString = L("smart.songAlbumOrArtistOptional")
        words.stringValue = rule.text
        row(L("smart.name"), name, 0)
        row(L("smart.keywords"), words, 1)
        func pop(_ caption: String, _ items: [String], _ value: Int?, _ n: Int) -> NSPopUpButton {
            let button = NSPopUpButton(frame: .zero, pullsDown: false)
            button.addItems(withTitles: items)
            button.selectItem(at: value ?? 0)
            row(caption, button, n)
            return button
        }
        let qualities = Fidelity.allCases
        let source = pop(L("smart.quality"), qualities.map(\.label), qualities.firstIndex(of: rule.quality), 2)
        let year = pop(L("smart.decade"), SmartRule.decades.map { $0 == 0 ? L("smart.anyDecade") : L("smart.decadeRange", $0, $0 + 9) },
                       SmartRule.decades.firstIndex(of: rule.decade), 3)
        let added = pop(L("smart.added"), SmartRule.intervals.map { $0 == 0 ? L("smart.anyTime") : ($0 == 1 ? L("smart.oneDay") : L("smart.pastDays", $0)) },
                        SmartRule.intervals.firstIndex(of: rule.days), 4)
        let heart = NSButton(checkboxWithTitle: L("smart.favoritesOnly"), target: nil, action: nil)
        heart.state = rule.liked ? .on : .off
        row("", heart, 8)
        let any = pop(L("smart.match"), [L("smart.allRules"),L("smart.anyRule")], f.any ? 1 : 0, 5)
        let sort = pop(L("smart.sortBy"), SmartFilters.sorting, f.sort, 6)
        func input(_ title: String, _ value: String, _ hint: String, _ i: Int) -> NSTextField {
            let field = NSTextField()
            field.placeholderString = hint
            field.stringValue = value
            row(title, field, i)
            return field
        }
        func number(_ title: String, _ value: Int, _ hint: String, _ i: Int) -> NSTextField {
            input(title, value > 0 || value < 0 ? String(value) : "", hint, i)
        }
        let limit = number(L("smart.limit"), f.limit, L("smart.eg50"), 7)
        let favorite = NSButton(checkboxWithTitle: L("smart.tracksFromFavoriteAlbums"), target: nil, action: nil)
        favorite.state = f.favoriteAlbum ? .on : .off
        row("", favorite, 9)
        let never = NSButton(checkboxWithTitle: L("smart.neverPlayed"), target: nil, action: nil)
        never.state = f.never ? .on : .off
        row("", never, 10)
        let exclude = input(L("smart.exclude"), f.exclude, L("smart.songAlbumOrArtist"), 11)
        let tag = input(L("collection.tags"), f.tag, L("smart.egLateNight"), 12)
        let genre = input(L("collection.genre"), f.genre, L("smart.egJazz"), 13)
        let language = input(L("collection.language"), f.language, L("smart.egEnglish"), 14)
        let rating = number(L("smart.trackStars"), f.rating, "1–5", 15)
        let albumRating = number(L("smart.albumStars"), f.albumRating, "1–5", 16)
        let since = number(L("smart.fromYear"), f.since, L("smart.eg1980"), 17)
        let until = number(L("smart.toYear"), f.until, L("smart.eg1989"), 18)
        let plays = number(L("smart.minPlays"), f.plays, L("smart.count"), 19)
        let lastDays = number(L("player.recentlyPlayed"), f.lastDays, L("smart.within30DaysOr30For"), 20)
        alert.accessoryView = view
        alert.addButton(withTitle: index == nil ? L("smart.create") : L("action.save"))
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = name
        while alert.runModal() == .alertFirstButtonReturn {
            let value = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let keyword = words.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            func int(_ field: NSTextField) -> Int { field.stringValue.isEmpty ? 0 : Int(field.stringValue) ?? Int.max }
            let advanced = SmartFilters(any: any.indexOfSelectedItem == 1, favoriteAlbum: favorite.state == .on,
                never: never.state == .on, exclude: exclude.stringValue, tag: tag.stringValue, genre: genre.stringValue,
                language: language.stringValue, rating: int(rating), albumRating: int(albumRating), since: int(since),
                until: int(until), plays: int(plays), lastDays: int(lastDays), limit: int(limit), sort: sort.indexOfSelectedItem)
            let chosen = SmartRule(quality: qualities[source.indexOfSelectedItem], text: keyword,
                                   liked: heart.state == .on, days: SmartRule.intervals[added.indexOfSelectedItem],
                                   decade: SmartRule.decades[year.indexOfSelectedItem], filters: advanced,
                                   albumActivity: rule.albumActivity, groups: rule.groups, features: rule.features)
            if value.isEmpty || value.count > 80 {
                alert.informativeText = L("smart.nameLength")
            } else if !chosen.valid {
                alert.informativeText = L("smart.checkRatingsYearsAndNumbersKeywords")
            } else if prefs.lists.indices.contains(where: {
                $0 != index && prefs.lists[$0].name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                alert.informativeText = L("smart.aPlaylistWithThisNameAlready")
            } else {
                let entry = ListInfo(name: value, rule: chosen)
                if let i = index {
                    guard prefs.lists.indices.contains(i), prefs.lists[i].name == previous?.name else { return }
                    prefs.lists[i] = entry
                } else {
                    prefs.lists.append(entry)
                }
                save()
                if mini { toggleMini() }
                navigate(playlistStart + (index ?? (prefs.lists.count - 1)))
                return
            }
        }
    }
}
