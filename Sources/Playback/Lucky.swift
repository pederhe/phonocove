import Cocoa

enum LuckyMode: String, CaseIterable {
    case albums, forgotten, unopened, songs

    var label: String {
        switch self {
        case .albums: return L("lucky.albums")
        case .forgotten: return L("lucky.forgotten")
        case .unopened: return L("lucky.unopened")
        case .songs: return L("lucky.songs")
        }
    }
    var symbol: String {
        switch self {
        case .albums: return "dice"
        case .forgotten: return "clock.arrow.circlepath"
        case .unopened: return "shippingbox"
        case .songs: return "music.note"
        }
    }
}

// Capture the scope, including search and quality, before leaving the shelf.
// Reuse its membership rules when a rescan invalidates the album snapshot.
struct LuckyScope {
    let name: String
    let request: ShelfRequest
    let folders: Bool
    let recursive: Bool
    let query: String
    let quality: Fidelity

    func albums(in index: TrackLookup, state: Settings, roots: [String]) -> [Album] {
        var result = Catalog(byID: index)
        var selection = request
        selection.view = .songs
        var options = state
        options.browsing.recursive = recursive
        options.browsing.sort = 0
        result.buildShelf(selection, rootList: roots, state: options, query: query, quality: quality, folders: folders)
        return result.albums
    }
}

struct LuckyHistory {
    var played = false
    var recent = false
    var last: Double?

    mutating func include(_ id: String, state: Settings, history: Set<String>, recentIDs: Set<String>) {
        if let date = state.collection?.events[id]?.last {
            last = max(date, last ?? 0)
            played = true
        }
        if (state.playCounts?[id] ?? 0) > 0 || history.contains(id) { played = true }
        if recentIDs.contains(id) { recent = true }
    }

    func weight(_ mode: LuckyMode, now: Double) -> Double {
        let age = last.map { max(0, (now - $0) / 86400) }
        switch mode {
        case .unopened: return played ? 0 : 1
        case .forgotten:
            // A legacy count proves a play, but supplies no date to show in the UI.
            guard played else { return 0 }
            return min(730, 1 + (age ?? (recent ? 0 : 30)))
        case .albums, .songs:
            if let age { return min(1, 0.08 + age / 14) }
            return recent ? 0.08 : 1
        }
    }
}

struct LuckyPick {
    let album: Album
    let song: Track?
    let history: LuckyHistory
    var id: String { song?.id ?? album.familyID }
    var songs: [Track] { song.map { [$0] } ?? album.songs }
}

struct LuckyPool {
    let albums: [Album]
    let revision: Int
    let rules: AlbumRules

    // One weighted reservoir per tier. Exhaust unseen picks before recycling,
    // and avoid immediate repeats even at a round boundary. No file I/O here.
    func draw(_ mode: LuckyMode, state: Settings, seen: Set<String>, avoiding: String?,
              offline: Set<String>, now: Double = Date().timeIntervalSince1970) -> LuckyPick? {
        let history = Set(state.history), recent = Set(state.history.prefix(40))
        var best: LuckyPick?
        var tier = 0, total = 0.0
        func consider(_ pick: LuckyPick) {
            let weight = pick.history.weight(mode, now: now)
            guard weight > 0 else { return }
            let rank = pick.id == avoiding ? 1 : seen.contains(pick.id) ? 2 : 3
            guard rank >= tier, mode != .unopened || !seen.contains(pick.id) else { return }
            if rank > tier { total = 0; tier = rank }
            total += weight
            if Double.random(in: 0..<total) < weight { best = pick }
        }
        func available(_ song: Track) -> Bool {
            !offline.contains { CategoryScope.includes(song.path, under: $0) }
        }
        for var album in albums {
            // Test the entire edition together. Never assemble an album by
            // splicing tracks from different masters when a source goes away.
            if !offline.isEmpty && !album.songs.allSatisfy(available) {
                guard let other = album.versions.first(where: { $0.songs.allSatisfy(available) }) else { continue }
                album.choose(other.id)
            }
            if mode == .songs {
                for track in album.songs {
                    var stats = LuckyHistory()
                    stats.include(track.id, state: state, history: history, recentIDs: recent)
                    consider(LuckyPick(album: album, song: track, history: stats))
                }
            } else {
                var stats = LuckyHistory()
                for edition in album.versions {
                    for track in edition.songs {
                        stats.include(track.id, state: state, history: history, recentIDs: recent)
                    }
                }
                consider(LuckyPick(album: album, song: nil, history: stats))
            }
        }
        return best
    }
}

// Only queue-related fields are suspended. Favorites, history, listening
// events, library edits and output settings keep changing during the session.
struct LuckyBookmark {
    let ids: [String], cursor: Int, seconds: Double, progress: PlayProgress?
    let order: [Int]?, visited: [Int]?, priority: Int?
    let shuffle: Bool, loop: Int, playing: Bool

    init(_ player: Player, wasPlaying: Bool) {
        let state = player.prefs
        ids = state.queue
        cursor = player.cursor
        seconds = player.position
        progress = state.playProgress
        order = state.queueOrder
        visited = state.visited
        priority = state.priorityCount
        shuffle = state.shuffle
        loop = state.loop
        playing = wasPlaying
    }

    func apply(to state: inout Settings) {
        state.queue = ids
        state.current = ids.indices.contains(cursor) ? ids[cursor] : ""
        state.queueCursor = cursor
        state.seconds = seconds
        state.playProgress = progress
        state.queueOrder = order
        state.visited = visited
        state.priorityCount = priority
        state.shuffle = shuffle
        state.loop = loop
    }
}

struct LuckySession {
    var recommendations: MusicPlan?
    var stationID: UUID?
    var recommendationIndex = 0
    var source: LuckyScope?
    var pool: LuckyPool?
    var pick: LuckyPick?
    var original: LuckyBookmark?
    var seen = Set<String>()
    var pending: UUID?
    var problem: String?

    static func unavailable(_ offline: Set<String>, network: NASOptions, mounts: NAS.Mounts) -> Set<String> {
        let blocked = network.protected.filter { network.state($0, in: mounts) != .online }
        return offline.union(blocked)
    }
}

extension Player {
    var luckyMode: LuckyMode { prefs.luckyMode.flatMap(LuckyMode.init) ?? .albums }

    func showLucky() {
        if mini { toggleMini() }
        if lucky.recommendations == nil && (lucky.original != nil || lucky.pending != nil) {
            navigate(luckySection)
        } else {
            startLucky()
        }
    }

    func startLucky(_ mode: LuckyMode? = nil, scope: LuckyScope? = nil) {
        if lucky.recommendations != nil { restoreLucky(resume: false) }
        // Take a cheap copy before navigate clears the album wall.
        let wall = (scope != nil && inShelf) || (scope == nil && section <= 1 && query.isEmpty && quality == .any)
        let albums = wall ? catalog.albums : []
        if mini { toggleMini() }
        if section != luckySection || full { navigate(luckySection) }
        drawLucky(mode ?? luckyMode, scope: scope, initial: albums)
    }

    func rollLucky(_ mode: LuckyMode? = nil) {
        if mode == nil, let plan = lucky.recommendations {
            playMusicPlan(plan, at: lucky.recommendationIndex + 1, advancing: true, stationID: lucky.stationID)
            return
        }
        drawLucky(mode ?? luckyMode, scope: lucky.source, initial: nil)
    }

    private func drawLucky(_ mode: LuckyMode, scope: LuckyScope?, initial: [Album]?) {
        let token = UUID()
        lucky.pending = token
        lucky.problem = nil
        redraw()
        guard !pendingRestore, !catalog.byID.entries.isEmpty else {
            lucky.pending = nil
            lucky.problem = library.scanning ? L("browse.organizingYourMusic") : L("lucky.empty")
            return
        }
        let index = catalog.byID, state = prefs, rules = albumRules, roots = library.roots
        let dynamic = scope?.request.category?.kind == .custom
        let cached = initial == nil && !dynamic ? lucky.pool : nil
        let seen = initial == nil && mode == luckyMode ? lucky.seen : []
        let avoiding = mode == .songs ? now?.id : lucky.pick?.album.familyID
        let offline = library.offline, network = library.network
        builder.async { [weak self] in
            let pool: LuckyPool
            if let cached, cached.revision == index.revision, cached.rules == rules {
                pool = cached
            } else {
                let albums: [Album]
                if let initial, !initial.isEmpty { albums = initial }
                else if let scope { albums = scope.albums(in: index, state: state, roots: roots) }
                else { albums = Album.organize(index.entries, rules: rules) }
                pool = LuckyPool(albums: albums, revision: index.revision, rules: rules)
            }
            let blocked = LuckySession.unavailable(offline, network: network, mounts: NAS.mounts)
            let pick = pool.draw(mode, state: state, seen: seen, avoiding: avoiding, offline: blocked)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lucky.pending == token else { return }
                self.lucky.pending = nil
                if self.catalog.byID.revision != index.revision || self.albumRules != rules {
                    self.drawLucky(mode, scope: scope, initial: initial == nil ? nil : [])
                    return
                }
                if let pick, pick.id == avoiding, !seen.isEmpty {
                    // A one-item scope cannot supply another pick. Leave
                    // the current one alone, including its playback position.
                    self.lucky.problem = L("lucky.noOther")
                    if self.section != luckySection { self.message(L("lucky.noOther")) }
                    self.redraw()
                    return
                }
                guard let pick else {
                    let problem: String
                    if mode == .unopened { problem = L("lucky.noUnopened") }
                    else if mode == .forgotten { problem = L("lucky.noForgotten") }
                    else { problem = L("lucky.noneAvailable") }
                    if self.lucky.pick == nil {
                        self.lucky.source = scope
                        self.prefs.luckyMode = mode.rawValue
                        self.save()
                    }
                    self.lucky.problem = problem
                    if self.section != luckySection { self.message(problem) }
                    self.redraw()
                    return
                }
                self.playLucky(pick, pool: pool, mode: mode, scope: scope, seen: seen)
            }
        }
    }

    func playLucky(_ pick: LuckyPick, pool: LuckyPool?, mode: LuckyMode, scope: LuckyScope?, seen: Set<String>,
                   recommendations: MusicPlan? = nil, at index: Int = 0, stationID: UUID? = nil) {
        if savedComparison != nil { restoreComparison() }
        let wasPlaying = playing
        pause()
        if lucky.original == nil { lucky.original = LuckyBookmark(self, wasPlaying: wasPlaying) }
        lucky.stationID = stationID
        lucky.recommendations = recommendations
        lucky.recommendationIndex = index
        lucky.problem = nil
        lucky.source = scope
        lucky.pool = pool
        lucky.seen = seen.contains(pick.id) ? [] : seen
        lucky.seen.insert(pick.id)
        lucky.pick = pick
        if recommendations == nil { prefs.luckyMode = mode.rawValue }
        // Stations keep the queue's shuffle mode across albums. The order
        // of the recommendations themselves stays in the station plan.
        if stationID == nil { prefs.shuffle = false }
        prefs.loop = 0
        prepareQueue(pick.songs)
        start(queue[0], source: recommendations == nil ? .lucky : .recommended)
        if section == 7 { recompute() }
        redraw()
    }

    // Ordinary Play and Clear are explicit queue replacements. Restore the
    // user's playback modes before preparing the replacement queue.
    func endLucky() {
        if let original = lucky.original {
            prefs.shuffle = original.shuffle
            prefs.loop = original.loop
        }
        lucky = LuckySession()
    }

    func restoreLucky(resume: Bool = true) {
        let original = lucky.original
        let source = lucky.source
        endLucky()
        if let original {
            let continuePlaying = resume && playing && original.playing
            pause()
            closeListen(.stopped)
            original.apply(to: &prefs)
            // Filter hidden or removed tracks by position, preserving duplicate IDs.
            let retained = original.ids.indices.filter { catalog.byID[original.ids[$0]] != nil }
            let items = retained.compactMap { catalog.byID[original.ids[$0]] }
            let old = retained.firstIndex(of: original.cursor)
            cursor = old ?? 0
            now = items.indices.contains(cursor) ? items[cursor] : nil
            position = old == nil ? 0 : min(original.seconds, now?.duration ?? 0)
            preview = nil
            if old == nil { prefs.playProgress = nil }
            if retained.count != original.ids.count {
                prefs.visited = nil
                prefs.priorityCount = nil
            }
            let ranks = original.order.flatMap { order in
                order.count == original.ids.count ? retained.map { order[$0] } : nil
            }
            setQueue(items, order: ranks)
            if continuePlaying, old != nil, let now { start(now, position, continuing: true) }
            else { mediaInfo() }
        }
        if section == luckySection {
            if let source {
                if source.folders { openFolder(source.request.category?.value ?? "") }
                else { navigate(categorySection, category: source.request.category) }
                shelfRequest = source.request
                quality = source.quality
                query = source.query
                search.stringValue = query
                recompute()
            } else { navigate(queue.isEmpty ? 1 : 7) }
        } else if section == 7 { recompute() }
        layout()
    }

    func luckyAvailable(_ track: Track) -> Bool {
        library.canAccess(track.path) && !library.offline.contains { CategoryScope.includes(track.path, under: $0) }
    }
}
