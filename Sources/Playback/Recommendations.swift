import AppKit

final class MusicJob {
    enum Target: Equatable {
        case picks, automatic, station(String)
    }
    enum Scope: String { case albums, tracks }
    enum Outcome {
        case running, cancelled, failed(String), succeeded(Date, UUID?)
    }

    let id = UUID()
    var outcome = Outcome.running
    let client = MusicCLI()
    let provider: MusicProvider
    let target: Target
    let anchor: String?
    let scope: Scope?

    init(_ provider: MusicProvider, _ target: Target, anchor: String?, scope: Scope? = nil) {
        self.provider = provider
        self.target = target
        self.anchor = anchor
        self.scope = scope
    }

    var station: String? {
        if case .station(let request) = target { return request }
        return nil
    }
}

struct MusicSession {
    var cache = MusicCache()
    var loaded = false, loading = false
    var dailyTimer: Timer?
    var task: MusicJob?
    // Keep only the latest agent receipt. Results remain in the regular cache.
    var lastAgentJob: MusicJob?
    // Keep unfinished stations out of the playable, persisted cache.
    var failedStation: MusicJob?

    var stationCards: [(request: String, station: MusicStation?)] {
        var cards = (cache.stations ?? []).prefix(8).map { (request: $0.request, station: Optional($0)) }
        if let request = task?.station ?? failedStation?.station, !cards.contains(where: { $0.request == request }) {
            cards.insert((request, nil), at: 0)
        }
        return cards
    }

    var invoke: (MusicCLI, MusicProvider, String) throws -> Data = { try $0.invoke($1, prompt: $2) }
    var later = [String: Date]()
    var worker = DispatchQueue(label: "phonocove.recommendations", qos: .utility)
    var file: URL { homeDir.appendingPathComponent("Recommendations.json") }
}

// Snapshot only a bounded subset of the wall. Never retain a TrackLookup or
// Settings copy for the lifetime of an external process.
struct MusicRequest {
    var brief: MusicBrief
    var keys: [[String]]
    var revision: Int
    var labels: [MusicCandidate] { brief.candidates }
    var evidence: [String] { brief.activeArtists }

    static func prepare(index: TrackLookup, wall: [Album], state: Settings,
                        listens: [Listen], offline: Set<String>, request: String,
                        taste: MusicTaste = MusicTaste(), lessOften: [String] = [], anchor: String? = nil) throws -> Self {
        let recent = Set(state.history.prefix(40))
        var seen = Set<String>(), candidates = [MusicCandidate](), keys = [[String]]()
        let count = wall.isEmpty ? index.entries.count : wall.count
        guard count > 0 else { throw MusicCLI.Failure.invalid }
        let base = Int.random(in: 0..<count)
        let sample = min(128, count)
        // A fresh sample from a large library might otherwise miss the very album
        // behind the suggestion. It still has to pass all normal availability checks.
        var offsets = (0..<sample).map { (base + $0 * count / sample) % count }
        if let anchor, let seed = index[anchor] {
            let position = wall.isEmpty ? index.locations[anchor] : wall.firstIndex { $0.first.albumID == seed.albumID }
            if let position { offsets.insert(position, at: 0) }
        }
        for offset in offsets.prefix(128) {
            let songs = wall.isEmpty ? [index.entries[offset]] : wall[offset].songs
            guard let t = songs.first, songs.count <= 80,
                  !seen.contains(t.albumID.isEmpty ? t.id : t.albumID),
                  !songs.contains(where: { song in offline.contains { CategoryScope.includes(song.path, under: $0) } }) else { continue }
            let name = MusicCandidate.label(wall.isEmpty ? t.title : t.album)
            let artist = MusicCandidate.label(t.albumArtist)
            guard !name.isEmpty || !artist.isEmpty else { continue }
            seen.insert(t.albumID.isEmpty ? t.id : t.albumID)
            let ids = songs.map(\.id)
            let liked = state.shelf.favorites.contains(t.albumID) || ids.contains(where: state.liked.contains)
            let stars = state.shelf.albumRatings[t.albumID] ?? ids.compactMap { state.shelf.ratings[$0] }.max() ?? 0
            let plays = ids.map { state.playCounts?[$0] ?? 0 }.max() ?? 0
            keys.append(ids)
            candidates.append(MusicCandidate(id: keys.count, album: name, artist: artist,
                genre: MusicCandidate.label(t.field("genre"), size: 48), year: t.year, favorite: liked,
                stars: stars, priorPlays: plays, recent: ids.contains(where: recent.contains),
                songs: ids.count, minutes: Int(min(100_000, max(0, songs.reduce(0) { $0 + $1.duration } / 60)))))
            if candidates.count >= 64 { break }
        }
        guard !keys.isEmpty else { throw MusicCLI.Failure.invalid }
        let artists = state.history.prefix(20).compactMap { index[$0] }.map { MusicCandidate.label($0.artist) }
        var active = Set<UUID>(), played = Set<UUID>(), skipped = Set<UUID>()
        for row in listens {
            guard let id = row.recording else { continue }
            if row.engaged && row.source == .selected { active.insert(id) }
            if row.source == .recommended {
                if row.engaged { played.insert(id) }
                else if row.end == .skipped { skipped.insert(id) }
            }
        }
        // Join only against the existing 300-entry history, never the registry.
        var evidence = [String](), accepted = [String](), passed = [String]()
        for id in state.history.prefix(300) {
            guard let uuid = state.shelf.known[id]?.uuid, let track = index[id] else { continue }
            if played.contains(uuid) && accepted.count < 8 { accepted.append(MusicCandidate.label(track.album)) }
            if skipped.contains(uuid) && !played.contains(uuid) && passed.count < 8 {
                passed.append(MusicCandidate.label(track.album))
            }
            guard active.contains(uuid), evidence.count < 12 else { continue }
            let name = MusicCandidate.label(track.artist)
            if !name.isEmpty && !evidence.contains(name) { evidence.append(name) }
        }
        let brief = MusicBrief(candidates: candidates, recentArtists: artists,
            listenedMinutes: Int(min(10_000_000, max(0, listens.reduce(0) { $0 + $1.heard } / 60))),
            finished: listens.filter { $0.end == .finished }.count, skipped: listens.filter { $0.end == .skipped }.count,
            request: request, language: AppLanguage.current.rawValue, preference: taste.note,
            previousTaste: taste.hypothesis, activeArtists: evidence, lessOften: lessOften,
            recentPicksPlayed: accepted, recentPicksSkipped: passed)
        return Self(brief: brief, keys: keys, revision: index.revision)
    }

    func localPlan(_ taste: MusicTaste, avoiding lessOften: [String]) -> MusicPlan? {
        var familiar = [MusicChoice](), discoveries = [MusicChoice]()
        for candidate in labels where !lessOften.contains(candidate.artist) {
            let affinity = taste.matches(candidate) || candidate.favorite || candidate.stars >= 4
            let choice = MusicChoice(keys: keys[candidate.id - 1],
                reason: affinity ? L("music.similar") : L("music.explore"))
            if affinity { familiar.append(choice) }
            else if !candidate.recent { discoveries.append(choice) }
        }
        var result = [MusicChoice]()
        while result.count < 12 && (!discoveries.isEmpty || !familiar.isEmpty) {
            if !discoveries.isEmpty && (result.count % 3 == 2 || familiar.isEmpty) {
                result.append(discoveries.removeLast())
            } else { result.append(familiar.removeLast()) }
        }
        return result.isEmpty ? nil : MusicPlan(choices: result)
    }
}

extension MusicPlan {
    func resolve(_ index: Int, in lookup: TrackLookup, offline: Set<String>, later: [String: Date],
                 lessOften: [String]) -> [Track]? {
        guard choices.indices.contains(index) else { return nil }
        let ids = choices[index].keys
        guard (1...80).contains(ids.count) else { return nil }
        let songs = ids.compactMap { lookup[$0] }
        guard let first = songs.first, songs.count == ids.count,
              (later[first.albumID] ?? .distantPast) <= Date(),
              lessOften.isEmpty || !lessOften.contains(MusicCandidate.label(first.albumArtist)),
              !songs.contains(where: { t in offline.contains { CategoryScope.includes(t.path, under: $0) } })
        else { return nil }
        return songs
    }
}

extension Catalog {
    // Runs on the catalogue queue. Opening For You never invokes a provider,
    // starts playback, or reads the listening journal.
    mutating func prepareRecommendations(_ state: Settings, wall: [Album], cache: MusicCache,
                                         later: [String: Date], offline: Set<String>, previous: MusicPlan?) {
        guard !byID.entries.isEmpty else { return }
        let rules = state.organization ?? AlbumRules()
        albums = wall.isEmpty ? Album.organize(byID.entries, rules: rules) : wall
        completeAlbumRules = rules
        let avoid = cache.lessOften ?? []
        func available(_ source: MusicPlan?) -> MusicPlan? {
            guard var plan = source else { return nil }
            plan.choices = plan.choices.indices.prefix(12).compactMap { i in
                guard plan.resolve(i, in: byID, offline: offline, later: later, lessOften: avoid) != nil else { return nil }
                return plan.choices[i]
            }
            return plan.choices.isEmpty ? nil : plan
        }
        if let saved = available(cache.daily) {
            picks = saved
            hasDailyPicks = true
            return
        }
        // Keep the cards under the pointer stable as new scan snapshots arrive.
        if let current = available(previous), current.choices.count >= min(12, albums.count) {
            picks = current
            return
        }
        guard let sample = try? MusicRequest.prepare(index: byID, wall: albums, state: state,
                                                     listens: [], offline: offline, request: "") else { return }
        picks = available(sample.localPlan(cache.taste ?? MusicTaste(), avoiding: avoid))
        if picks == nil {
            let recent = sample.keys.prefix(12).map { MusicChoice(keys: $0, reason: L("forYou.again")) }
            picks = available(MusicPlan(choices: recent))
        }
    }
}

extension Player {
    func refreshRecommendations() {
        guard section == recommendationsSection else { return }
        if currentStation == nil { stationRequest = nil }
        pickPage = 0
        recompute()
        layout()
    }

    private var recommendationAlbums: [Album] {
        (section < 2 || section == recommendationsSection) && query.isEmpty && quality == .any ? catalog.albums : []
    }

    var chosenProvider: MusicProvider? { prefs.musicProvider.flatMap(MusicProvider.init) }

    // Opening the sheet and rolling the dice are entirely local, even on the
    // first launch or before the first successful AI update.
    func stationIdeas() -> [StationIdea] {
        let avoid = music.cache.lessOften ?? []
        var used = Set((music.cache.stations ?? []).map { $0.request.lowercased() })
        func available(_ track: Track) -> Bool {
            !avoid.contains(MusicCandidate.label(track.albumArtist)) &&
                !library.offline.contains { CategoryScope.includes(track.path, under: $0) }
        }
        var ideas = [StationIdea]()
        func add(_ text: String, _ track: Track? = nil) {
            if used.insert(text.lowercased()).inserted {
                ideas.append(StationIdea(text: text, anchor: track?.id))
            }
        }
        if let saved = music.cache.daily?.stationIdeas, saved.language == AppLanguage.current.rawValue {
            for idea in saved.suggestions.prefix(6) {
                guard let key = idea.anchor, let track = catalog.byID[key], available(track) else { continue }
                add(idea.text, track)
            }
        }
        if ideas.count >= 3 { return ideas }

        let tracks = catalog.byID.entries
        let recent = prefs.history.prefix(10).compactMap { catalog.byID[$0] }
        let sample = recent + (0..<16).compactMap { _ in tracks.randomElement() }
        let local = sample.filter(available)
        if let track = local.first(where: { !$0.albumArtist.isEmpty && $0.albumArtist != "未知艺人" }) {
            let artist = MusicCandidate.label(track.albumArtist, size: 50)
            if !artist.isEmpty { add(L("music.ideaArtist", artist), track) }
        }
        if let track = local.first(where: { !$0.field("genre").isEmpty }) {
            let genre = MusicCandidate.label(track.field("genre"), size: 40)
            if !genre.isEmpty { add(L("music.ideaGenre", genre), track) }
        }
        if let track = local.first(where: { (1900...2099).contains($0.year) }) {
            add(L("music.ideaDecade", track.year / 10 * 10), track)
        }
        add(L("music.ideaRediscover"))
        add(L("music.ideaEvening"))
        add(L("music.ideaMorning"))
        return ideas
    }

    func loadMusicCache() {
        guard !music.loading && !music.loaded else { return }
        music.loading = true
        let file = music.file
        writer.async {
            let initial = MusicCache.read(file)
            DispatchQueue.main.async {
                self.music.loading = false
                guard self.chosenProvider != nil || self.prefs.musicCacheSaved == true else { return }
                self.music.cache = initial
                self.music.loaded = true
                self.settingsWindow?.reload(.recommendations)
                self.refreshRecommendations()
                self.scheduleDailyUpdate()
            }
        }
    }

    func storeMusicCache(refreshPicks: Bool = true) {
        if refreshPicks { refreshRecommendations() }
        if prefs.musicCacheSaved != true {
            prefs.musicCacheSaved = true
            save()
            settingsWindow?.reload(.recommendations)
        }
        let snapshot = music.cache, file = music.file
        writer.async {
            do { try snapshot.write(file) }
            catch { DispatchQueue.main.async { self.message(L("music.writeError"), .failure) } }
        }
    }

    func resetMusicCache() {
        dismissMusicNotices()
        cancelMusicJob()
        music.lastAgentJob = nil
        music.failedStation = nil
        prefs.musicCacheSaved = false
        prefs.updateDaily = false
        scheduleDailyUpdate()
        music.later.removeAll()
        music.cache = MusicCache()
        catalog.picks = nil
        catalog.hasDailyPicks = false
        settingsWindow?.reload(.recommendations)
        refreshRecommendations()
        save()
        let file = music.file
        writer.async {
            do {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
                DispatchQueue.main.async { self.message(L("music.cleared")) }
            } catch { DispatchQueue.main.async { self.message(L("music.writeError"), .failure) } }
        }
    }

    // Also refresh while For You stays open overnight. Retry busy or filtered
    // views locally. Starting any CLI request moves the timer to the next slot.
    func scheduleDailyUpdate() {
        music.dailyTimer?.invalidate()
        music.dailyTimer = nil
        guard prefs.updateDaily == true, let provider = chosenProvider, provider != .claude, music.loaded else { return }
        let due = max(Date().addingTimeInterval(15), music.cache.nextUpdate)
        let timer = Timer(fire: due, interval: 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard !self.library.scanning, !self.recommendationAlbums.isEmpty,
                  !self.starting, !self.buffering, self.window.attachedSheet == nil else { return }
            self.requestMusic(.automatic)
        }
        timer.tolerance = 5
        music.dailyTimer = timer
        RunLoop.main.add(timer, forMode: .default)
    }

    func cancelMusicJob() {
        music.task?.outcome = .cancelled
        music.task?.client.cancel()
        music.task = nil
    }

    func cancelGeneration(_ job: MusicJob) {
        guard music.task === job else { return }
        cancelMusicJob()
        message(L("music.cancelled"))
    }

    func retryMusic(_ job: MusicJob) {
        guard chosenProvider == job.provider else { return }
        if job.station != nil && music.failedStation !== job { return }
        guard music.task == nil else { message(L("music.working")); return }
        requestMusic(job.target == .automatic ? .picks : job.target, anchor: job.anchor, scope: job.scope)
    }

    private func musicFailed(_ job: MusicJob, _ problem: String, code: String, providerError: Bool = false) {
        job.outcome = .failed(code)
        if job.station != nil { music.failedStation = job }
        music.task = nil
        if job.station != nil || providerError {
            message(problem, .musicFailure, action: (L("sharing.retry"), { $0.retryMusic(job) }))
        } else {
            message(problem)
        }
    }

    func requestMusic(_ target: MusicJob.Target = .picks, anchor: String? = nil, scope: MusicJob.Scope? = nil) {
        guard let provider = chosenProvider, music.loaded, music.task == nil else { return }
        if target == .automatic {
            guard prefs.updateDaily == true, provider != .claude, music.cache.autoDue else { return }
        }
        guard !catalog.byID.entries.isEmpty else { message(L("lucky.empty")); return }
        let job = MusicJob(provider, target, anchor: anchor, scope: scope)
        if let request = job.station {
            let stations = music.cache.stations ?? []
            guard stations.count < 8 || stations.contains(where: { $0.request == request }) else {
                message(L("music.stationLimit"))
                return
            }
            music.failedStation = nil
        }
        dismissMusicNotices()
        music.task = job

        // Capture the selection at the click, even if the user navigates away while the journal loads.
        let index = catalog.byID, state = prefs
        let rules = state.organization ?? AlbumRules()
        let wall: [Album]
        switch scope {
        case .albums: wall = catalog.completeAlbumRules == rules ? catalog.albums : []
        case .tracks: wall = []
        case nil: wall = recommendationAlbums
        }
        let offline = library.offline, taste = music.cache.taste ?? MusicTaste()
        let lessOften = music.cache.lessOften ?? []
        let prepare: ([Listen]) -> Void = { [weak self] rows in
            guard let self, self.music.task === job else { return }
            self.music.worker.async {
                guard !job.client.isCancelled else { return }
                let albums = scope == .albums && wall.isEmpty ? Album.organize(index.entries, rules: rules) : wall
                let item = try? MusicRequest.prepare(index: index, wall: albums, state: state,
                    listens: rows, offline: offline, request: job.station ?? "", taste: taste, lessOften: lessOften,
                    anchor: job.anchor)
                DispatchQueue.main.async {
                    guard self.music.task === job else { return }
                    guard let item else {
                        self.musicFailed(job, L("music.noCandidates"), code: "no_candidates")
                        return
                    }
                    self.runMusic(item, job: job)
                }
            }
        }
        if prefs.keepListens == true { listeningJournal().recent(128, completion: prepare) }
        else { prepare([]) }
    }

    private func runMusic(_ item: MusicRequest, job: MusicJob) {
        guard item.revision == catalog.byID.revision, chosenProvider == job.provider else {
            musicFailed(job, L("music.stale"), code: "library_changed")
            return
        }
        music.cache.lastAttempt = Date()
        scheduleDailyUpdate()
        storeMusicCache(refreshPicks: false)
        let invoke = music.invoke
        music.worker.async {
            let outcome = Result {
                guard !job.client.isCancelled else { throw MusicCLI.Failure.cancelled }
                let response = try invoke(job.client, job.provider, item.brief.prompt())
                return try MusicPlan.validated(response, keys: item.keys,
                    ideaLanguage: job.station == nil ? item.brief.language : nil)
            }
            DispatchQueue.main.async {
                guard self.music.task === job else { return }
                guard self.chosenProvider == job.provider, item.revision == self.catalog.byID.revision else {
                    self.musicFailed(job, L("music.stale"), code: "library_changed")
                    return
                }
                switch outcome {
                case .success(var plan):
                    if let request = job.station {
                        let radio = MusicStation(request: request, plan: plan, labels: item.labels)
                        let saved = self.music.cache.saveStation(radio)
                        job.outcome = saved ? .succeeded(plan.created, radio.id) : .failed("station_limit")
                        self.music.task = nil
                        guard saved else { self.message(L("music.stationLimit")); return }
                        self.storeMusicCache(refreshPicks: false)
                        if self.stationCardVisible(request) { return }
                        let id = radio.id
                        self.message(L("music.stationReady"), .success, seconds: 5, action: (L("action.play"), { p in
                            guard let station = p.music.cache.stations?.first(where: { $0.id == id }) else { return }
                            p.playMusicPlan(station.plan, stationID: id)
                        }))
                        return
                    }
                    job.outcome = .succeeded(plan.created, nil)
                    self.music.task = nil
                    var taste = self.music.cache.taste ?? MusicTaste()
                    taste.learn(plan, from: item.labels, evidence: item.evidence)
                    self.music.cache.taste = taste
                    if plan.stationIdeas == nil { plan.stationIdeas = self.music.cache.daily?.stationIdeas }
                    self.music.cache.daily = plan
                    self.storeMusicCache()
                    if job.target != .automatic {
                        self.message(L("music.ready", plan.choices.count), .success, seconds: 5,
                            action: (L("action.play"), { p in
                                if let picks = p.music.cache.daily { p.playMusicPlan(picks) }
                            }))
                    }
                case .failure(let error):
                    let missing = (error as? MusicCLI.Failure) == .missing
                    let problem = missing ? L("music.missing", job.provider.title) : L("music.failed")
                    let failure = error as? MusicCLI.Failure
                    let code = missing ? "provider_missing" : (failure == .timeout ? "timeout" : "provider_failed")
                    self.musicFailed(job, problem, code: code, providerError: true)
                }
            }
        }
    }

    var activeStation: MusicStation? {
        guard let id = lucky.stationID else { return nil }
        return music.cache.stations?.first { $0.id == id }
    }

    func toggleStation(_ station: MusicStation) {
        if station.id == lucky.stationID { toggle() }
        else { playMusicPlan(station.plan, stationID: station.id) }
    }

    func playMusicPlan(_ plan: MusicPlan, at requested: Int = 0, advancing: Bool = false, stationID: UUID? = nil) {
        let count = plan.choices.count
        guard (1...12).contains(count), (0...count).contains(requested) else { return }
        for i in requested..<count {
            guard let songs = plan.resolve(i, in: catalog.byID, offline: library.offline,
                later: music.later, lessOften: music.cache.lessOften ?? []), let first = songs.first else { continue }
            let album = Album(first: first, songs: songs, title: first.album, familyID: first.albumID)
            let history = LuckyHistory(played: (prefs.playCounts?[first.id] ?? 0) > 0,
                recent: prefs.history.prefix(40).contains(first.id), last: prefs.shelf.events[first.id]?.last)
            let pick = LuckyPick(album: album, song: songs.count == 1 ? first : nil, history: history)
            if mini { toggleMini() }
            if !advancing && section != recommendationsSection { navigate(recommendationsSection) }
            playLucky(pick, pool: nil, mode: songs.count == 1 ? .songs : .albums,
                scope: nil, seen: [], recommendations: plan, at: i, stationID: stationID)
            return
        }
        if advancing {
            lucky.stationID = nil
            pause()
            position = 0
            save()
            redraw()
        } else { message(L("lucky.noneAvailable")) }
    }

    func playLocalChoices(station: MusicStation? = nil) {
        var rules = music.cache.taste ?? MusicTaste()
        if let station {
            rules.artists = station.artists
            rules.genres = station.genres
        }
        let taste = rules, lessOften = music.cache.lessOften ?? []
        let index = catalog.byID, state = prefs, offline = library.offline
        let wall = recommendationAlbums
        let token = UUID()
        lucky.pending = token
        builder.async {
            let request = try? MusicRequest.prepare(index: index, wall: wall, state: state,
                listens: [], offline: offline, request: "")
            var plan = request?.localPlan(taste, avoiding: lessOften)
            if station != nil, let request {
                let ids = Set(request.labels.filter(taste.matches).compactMap { request.keys[$0.id - 1].first })
                plan?.choices.removeAll { !ids.contains($0.keys.first ?? "") }
                if plan?.choices.isEmpty == true { plan = station?.plan }
            }
            let selection = plan
            DispatchQueue.main.async {
                guard self.lucky.pending == token else { return }
                self.lucky.pending = nil
                if let selection { self.playMusicPlan(selection, stationID: station?.id) }
                else { self.message(L("music.noCandidates")) }
            }
        }
    }
}
