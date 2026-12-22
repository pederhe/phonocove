import Cocoa
import MediaPlayer

struct ListInfo: Codable {
    var name: String
    var ids: [String] = []
    var rule: SmartRule? = nil
}
struct Settings: Codable {
    var uid = "", name = "", exclusive = false, match = true
    // Optional on disk so a 1.1 library keeps its device, queue and playlists.
    private var directDSD: Bool?
    var dop: Bool {
        get { directDSD == true }
        set { directDSD = newValue }
    }
    // Only a new, named output gets opportunistic exclusive access. Old
    // settings and explicit choices retain their original access policy.
    var automaticExclusive: Bool?
    var registryFile: UUID?
    var collection: RecordShelf?
    var listening: ListeningOptions?
    var queueOrder: [Int]?, visited: [Int]?, priorityCount: Int?
    var organization: AlbumRules?
    var artistRules: ArtistRules?
    var playCounts: [String: Int]?
    var playProgress: PlayProgress?
    var recentGrid: Bool?
    var categoryOptions: CategoryOptions?
    var luckyMode: String?
    var keepListens: Bool?
    var vuMode: Bool?, vuBlue: Bool?, vuReference: Int?
    var musicProvider: String?
    var updateDaily: Bool?
    var musicCacheSaved: Bool?
    var curationRules: CurationRules?
    var curationReceipt: UUID?
    var gain: Float = 0.25
    var gainBeforeMute: Float?
    var outputProfiles: [String: OutputProfile]?
    var liked = Set<String>(), lists: [ListInfo] = [], history: [String] = []
    var queue: [String] = [], current = "", seconds = 0.0, queueCursor: Int?
    var shuffle = false, loop = 0, sort = 0, grid = true, style = 0
}
struct Album {
    var first: Track
    var songs: [Track]
    var title: String
    var versions = [Edition]()
    var choice = "", familyID = ""
}
func trackOrder(_ a: Track, _ b: Track) -> Bool {
    if a.disc != b.disc { return a.disc < b.disc }
    if a.number != b.number { return a.number < b.number }
    return a.id.localizedStandardCompare(b.id) == .orderedAscending
}
struct Catalog {
    var byID = TrackLookup()
    var albums = [Album]()
    var completeAlbumRules: AlbumRules?
    var directory = [ArtistCard](), people = [ArtistCard]()
    var profile: ArtistCard?
    var artistTab: ArtistTab = .records
    var display = [Track]()
    var tree = [(String, Int)]()
    var categories = [CategoryCard]()
    var categoryIndex: CategoryIndex?
    var folderTree: FolderTree?
    var picks: MusicPlan?
    var hasDailyPicks = false
}
let views = [L("library.recentlyAdded"), L("library.albums"), L("library.artists"), L("library.songs"), L("library.folders"), L("player.favorites"), L("player.recentlyPlayed"), L("player.playQueue"), L("category.title"), L("lucky.title"), L("music.title")]
let categorySection = 8
let luckySection = 9
let recommendationsSection = 10
let playlistStart = views.count
let symbols = [
    "clock", "square.stack", "music.mic", "music.note", "folder", "heart", "clock.arrow.circlepath", "list.bullet", "square.grid.2x2", "dice", "sparkles",
]
let sorts = [L("library.recentlyAdded"), L("player.byName"), L("player.byArtist"), L("player.byYear")]
func leaf(_ s: String) -> String { (s as NSString).lastPathComponent }
func parent(_ s: String) -> String { (s as NSString).deletingLastPathComponent }
let homeDir: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    #if DEBUG
        if let root = ProcessInfo.processInfo.environment["PHONOCOVE_HOME"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        // A developer launching the debug app must never inherit a real
        // library, network reconnect policy, output UID or listening history.
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.tingyu.privateplayer.debug")
    #else
        return base.appendingPathComponent("留声湾", isDirectory: true)
    #endif
}()
private let demoArtist = "留声湾试听"
private let demoDirectory = homeDir.appendingPathComponent(demoArtist, isDirectory: true)

extension Track {
    // Only the bundled samples have a translated credit. Preserve metadata, IDs and search aliases.
    func displayCredit(_ value: String) -> String {
        // Previously imported samples keep their original tags in the local library.
        if path.hasPrefix(demoDirectory.path + "/"), value.hasSuffix("试听") {
            return L("library.demoArtist")
        }
        return artistDisplayName(value)
    }

    var displayArtist: String { displayCredit(artist) }
    var displayAlbumArtist: String { displayCredit(albumArtist) }
}

final class Player: NSObject, NSApplicationDelegate, NSWindowDelegate, NSSearchFieldDelegate {
    var window: NSWindow!
    var settingsWindow: SettingsWindow?
    var outputPopover: NSPopover?
    var volumePopover: NSPopover?
    let root = Surface(), page = Surface(), bar = Surface(), side = Surface(), folders = Surface(), timeView = Surface()
    let albumTitleField = NSTextField(labelWithString: "")
    let albumInfoField = NSTextField(labelWithString: "")
    lazy var scroll = scrollArea(page)
    lazy var tree = scrollArea(folders)
    lazy var rail = scrollArea(side)
    let search = LibrarySearchField()
    lazy var appMark: NSImage? = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
            let url = Bundle.main.url(forResource: name, withExtension: "icns")
        else { return NSApp.applicationIconImage }
        return NSImage(contentsOf: url) ?? NSApp.applicationIconImage
    }()
    let engine = AudioEngine(), library = Library(directory: homeDir)
    let writer = DispatchQueue(label: "phonocove.state", qos: .utility)
    let builder = DispatchQueue(label: "phonocove.search", qos: .userInitiated)
    let settingsURL = homeDir.appendingPathComponent("Settings.json")
    lazy var recordStore = RecordStore(settingsURL)
    var registryRevision: UInt64 = 0
    var prefs = Settings(), catalog = Catalog()
    var lucky = LuckySession()
    var listeningRun: ListeningRun?
    var journal: ListeningJournal?
    var pickPage = 0
    var stationRequest: String?
    let stationSpinner = NSProgressIndicator()
    var music = MusicSession() {
        didSet {
            if music.task !== oldValue.task { updateActivity() }
            guard section == recommendationsSection else { return }
            if music.task?.station != oldValue.task?.station || music.failedStation !== oldValue.failedStation {
                page.hover = nil
                layout()
            } else if music.task !== oldValue.task || music.loading != oldValue.loading {
                page.needsDisplay = true
            }
        }
    }
    let mcp = MCPAccess(directory: homeDir)
    var musicBridge: MusicBridge?
    var curator: CurationSession?
    var curationWindow: CurationWindow?
    enum CurationOffer { case waiting, visible }
    var curationOffer: CurationOffer?
    #if DEBUG
        var simulatePlayback = false
        var simulatedDoPResponse: ((DoPVolumeCheck.Warning) -> Bool)?
    #endif
    var position = 0.0, actualRate = 0.0, starting = false, buffering = false, realHog = false
    var playing = false { didSet { analysis?.pause(playing) } }
    var lastAudioError: String?, diagnostics: DiagnosticPanel?
    var analysis: AnalysisJob? {
        didSet { curationWindow?.updateAnalysisControl() }
    }
    var analysisErrors = [String]()
    var compareSongs = [Track]()
    var savedComparison: (queue: [Track], cursor: Int, position: Double, order: [Int]?, visited: [Int]?)?
    var matchGains = [String: Float]()
    var dopVolume = DoPVolumeCheck(), checkingDSD = false
    private var confirmingDoP = false
    var usesDoP: Bool {
        if playing, let live = engine.live { return live.mode == .dop }
        return prefs.dop && now?.isDSD == true
    }
    var dopActive: Bool { usesDoP && realHog && playing && !starting && actualRate > 0 }
    var volumeLocked: Bool { usesDoP && (playing || prefs.gain > 0) }
    var deviceName = "", now: Track?, preview: Double?, queue = [Track](), cursor = 0
    var shelfRequest = ShelfRequest()
    var restoreShelfY: CGFloat?
    var shelfArtistY: CGFloat = 0
    var shelfReady = false
    var checkingCovers = false, checkedCovers = false
    var section = recommendationsSection, previous = recommendationsSection
    var folder = "", collapsed = Set<String>()
    var detail: Album? { didSet { selectedRows.removeAll(); selectionOrigin = 0 } }
    var quality: Fidelity = .any
    var artistID: String?, artistTab: ArtistTab = .records, newestFirst = true
    var artistReturn = P.zero, restorePeopleScroll = false
    var pendingPlaylists = [URL]()
    var previousEdits: Corrections?
    var selectedRows = IndexSet(), selectionOrigin = 0
    var lastArtistEdit: (before: ArtistRules, after: ArtistRules)?
    var query = "", debounce: DispatchWorkItem?, version = 0, thumbnails = Set<String>(), missing = Set<String>()
    var timer: Timer?, ticks = 0, saveJob: DispatchWorkItem?, filterJob: DispatchWorkItem?
    var full = false, mini = false, sidebar = true, normalFrame = R.zero, albumScroll = P.zero
    let vuPanel = VUPanel()
    lazy var feedback = PlayerNotice(self)
    lazy var issue = PlayerNotice(self)
    lazy var activity = PlayerNotice(self)
    var connecting = false
    var nasNotice: NASNotice? {
        didSet {
            guard oldValue != nasNotice else { return }
            if (oldValue == nil) != (nasNotice == nil) { layoutSidebar() }
            root.needsDisplay = true
        }
    }
    private var offlineSources = Set<String>()
    var gradient: [Color] = [], gradientKey = "", artRefresh = false
    var nextRound: [Int]?, followQueue = false
    var oldCount = -1, pendingRestore = true, revision = 0
    var photos: [NSImage] = []
    var title: String {
        section >= playlistStart && prefs.lists.indices.contains(section - playlistStart) ? prefs.lists[section - playlistStart].name : views[min(section, views.count - 1)]
    }
    let customArt: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 14 * 1024 * 1024
        return cache
    }()
    var grid: Bool {
        get { section == 0 ? (prefs.recentGrid ?? true) : prefs.grid }
        set { if section == 0 { prefs.recentGrid = newValue } else { prefs.grid = newValue } }
    }
    var albums: Bool {
        (section <= 1 && grid && detail == nil) || (onProfile && catalog.artistTab == .records)
            || (inShelf && !showingCards && detail == nil && shelfRequest.view == .albums)
    }
    var elapsed: Double { preview ?? ((playing && !starting) ? engine.position : position) }
    var device: String { deviceName.isEmpty ? (prefs.name.isEmpty ? L("player.systemDefault") : prefs.name) : deviceName }
    var outText: String { playing && !starting ? (realHog ? L("player.exclusive") : L("player.shared")) : (prefs.exclusive ? L("player.exclusiveStandby") : L("player.shared")) }
    var selected: [Track] { detail?.songs ?? catalog.display }
    var demoRoot: URL { demoDirectory }
    func save(_ immediate: Bool = false, enqueueNow: Bool = false) {
        saveJob?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let s = self else { return }
            if !s.pendingRestore {
                s.prefs.current = s.now?.id ?? ""
                s.prefs.queueCursor = s.cursor
                s.prefs.seconds = s.elapsed
            }
            var state = s.prefs
            // The temporary queue never replaces the normal relaunch checkpoint.
            s.lucky.original?.apply(to: &state)
            let snapshot = state
            let store = s.recordStore, generation = s.registryRevision
            s.writer.async {
                do { try store.write(snapshot, revision: generation) }
                catch {
                    DispatchQueue.main.async {
                        s.message(L("player.couldntSaveTheLibraryCheckYour"), .failure,
                                  action: (L("sharing.retry"), { $0.save() }))
                    }
                }
            }
        }
        saveJob = task
        if immediate || enqueueNow {
            task.perform()
            if immediate { writer.sync {} }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: task)
        }
    }
    func setQueue(_ items: [Track], order: [Int]? = nil, notify: Bool = true) {
        nextRound = nil
        prefs.queueOrder = prefs.shuffle ? order : nil
        queue = items
        prefs.queue = items.map(\.id)
        if notify { engine.queueChanged() }
        save()
    }
    func rescan() {
        updateActivity()
        if library.offline != offlineSources {
            // The sidebar and listening view already explain network outages.
            let visible = !mini && (sidebar || full)
            let missing = library.offline.filter { !visible || library.network.volume(for: $0) == nil }
            if !missing.isSubset(of: offlineSources) {
                message(L("library.unavailableSources", missing.count), .warning)
            }
            offlineSources = library.offline
        }
        settingsWindow?.sourcesChanged()
        if library.scanning { curationWindow?.updateScanStatus() }
        if library.scanning && library.tracks.count == oldCount {
            root.needsDisplay = true
            return
        }
        oldCount = library.tracks.count
        if !library.scanning {
            if prefs.shelf.capture(library.indexedTracks) { registryRevision &+= 1; save() }
            if listening.idleAnalysis && analysis == nil && !library.indexedTracks.isEmpty { analyze(library.indexedTracks) }
            missing = []
            updateNASStatus()
            // A warm scan returns the same immutable snapshot if no files
            // changed. Do not rebuild the search keys or all 50k rows twice.
            let old = catalog.byID.entries
            let fresh = library.tracks
            if !pendingRestore, queue.isEmpty, !fresh.isEmpty, old.count == fresh.count,
                old.withUnsafeBufferPointer({ a in fresh.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress } }) {
                curator?.libraryChanged()
                if section == recommendationsSection { recompute() }
                redraw()
                return
            }
        }
        recompute(index: true)
    }
    func recompute(index: Bool = false, top: Bool = false) {
        version += 1
        let token = version
        let rawTracks = library.tracks
        let roots = library.roots
        let q = query.lowercased()
        let mode = section
        let filter = quality
        let focus = artistID, tab = artistTab, newest = newestFirst
        let previousDirectory = catalog.directory
        let state = prefs
        let cache = music.cache, later = music.later, offline = library.offline
        let shelf = shelfRequest
        let folded = collapsed
        let play = queue
        if top {
            scroll.contentView.scroll(to: .zero)
            page.hover = nil
        }
        let oldMap = catalog.byID
        if index { revision += 1 }
        let rev = revision
        let needsIndex = oldMap.revision != revision
        // Never reuse row offsets across replacement TrackLookup snapshots.
        let categoryIndex = needsIndex ? nil : catalog.categoryIndex
        let folderTree = needsIndex ? nil : catalog.folderTree
        let reuseAlbums = mode == recommendationsSection && !needsIndex &&
            catalog.completeAlbumRules == (state.organization ?? AlbumRules())
        let wall = reuseAlbums ? catalog.albums : []
        let previousPicks = index && !catalog.hasDailyPicks ? catalog.picks : nil
        let ready = !library.scanning
        filterJob?.cancel()
        let job = DispatchWorkItem { [weak self] in
            let data = !needsIndex ? oldMap.entries : (state.shelf.edits.isEmpty ? rawTracks : rawTracks.map(state.shelf.apply))
            var result = Catalog(categoryIndex: categoryIndex, folderTree: folderTree)
            result.byID = needsIndex ? TrackLookup(data, rev, artists: state.artistRules ?? ArtistRules()) : oldMap
            var list = data
            if mode == 5 { list = data.filter { state.liked.contains($0.id) } }
            if mode == 6 { list = state.history.compactMap { result.byID[$0] } }
            if mode == 7 { list = play }
            if mode == luckySection { list = [] }
            if mode == recommendationsSection {
                // A NAS walk may take minutes. The snapshot already used by Albums
                // is sufficient for browsing, even while a new scan is in progress.
                result.prepareRecommendations(state, wall: wall, cache: cache, later: later,
                                              offline: offline, previous: previousPicks)
                list = []
            }
            if mode >= playlistStart && state.lists.indices.contains(mode - playlistStart) {
                let playlist = state.lists[mode - playlistStart]
                list = playlist.rule?.select(result.byID, liked: state.liked, state: state)
                    ?? playlist.ids.compactMap { result.byID[$0] }
            }
            if mode == 4 || mode == categorySection {
                result.buildShelf(shelf, rootList: roots, state: state, query: q, quality: filter, folders: mode == 4)
                if mode == 4 { result.tree = result.folderTree?.rows(collapsed: folded) ?? [] }
                list = result.display
            } else if !q.isEmpty && !(mode == 2 && focus != nil) {
                list = result.byID.matching(list, q, path: false, all: mode < 4)
            }
            if filter != .any && (mode == 0 || mode == 1 || mode == 3) { list = list.filter(filter.matches) }
            if mode == 2 {
                result.organizeArtists(list, search: !q.isEmpty, focus: focus, tab: tab, state: state,
                                       quality: filter, newest: newest, reuse: needsIndex ? [] : previousDirectory)
                list = result.display
            } else if mode < 2 {
                result.albums = Album.organize(list, rules: state.organization ?? AlbumRules())
                if q.isEmpty && filter == .any { result.completeAlbumRules = state.organization ?? AlbumRules() }
                if mode == 1 && state.sort > 0 {
                    result.albums.sort { a, b in
                        if mode == 1 && state.sort == 3 && a.first.year != b.first.year {
                            return a.first.year > b.first.year
                        }
                        let x = mode == 1 && state.sort == 2 ? a.first.albumArtist : a.title
                        let y = mode == 1 && state.sort == 2 ? b.first.albumArtist : b.title
                        return x.localizedStandardCompare(y) == .orderedAscending
                    }
                }
                if mode == 1 && !state.grid { list = result.albums.flatMap { $0.versions.flatMap(\.songs) } }
            } else if mode == 3 && state.sort > 0 {
                list.sort { a, b in
                    if state.sort == 3 && a.year != b.year { return a.year > b.year }
                    return (state.sort == 2 ? a.artist : a.title).localizedStandardCompare(
                        state.sort == 2 ? b.artist : b.title) == .orderedAscending
                }
            }
            result.display = list
            DispatchQueue.main.async { [weak self] in
                guard let s = self, s.version == token else { return }
                s.selectedRows.removeAll()
                s.selectionOrigin = 0
                s.catalog = result
                if ready { s.curator?.libraryChanged() }
                if mode == 2 && focus != nil && result.profile == nil {
                    s.artistID = nil
                    s.quality = .any
                    s.detail = nil
                    if !q.isEmpty { s.recompute(top: true); return }
                }
                if let d = s.detail, needsIndex || s.inCustomShelf {
                    s.detail = result.albums.first { $0.familyID == d.familyID || $0.versions.contains { $0.id == d.choice } }
                    s.detail?.choose(d.choice)
                }
                if s.pendingRestore && (ready || result.byID[state.current] != nil || (state.queue.isEmpty && !data.isEmpty))
                {
                    s.pendingRestore = false
                    let present = s.prefs.queue.indices.filter { result.byID[s.prefs.queue[$0]] != nil }
                    let saved = present.firstIndex(of: s.prefs.queueCursor ?? -1) ?? -1
                    s.queue = present.compactMap { result.byID[s.prefs.queue[$0]] }
                    if s.queue.count != s.prefs.queue.count && ready {
                        if let ranks = s.prefs.queueOrder, ranks.count == s.prefs.queue.count {
                            s.prefs.queueOrder = present.map { ranks[$0] }
                        }
                        s.prefs.queue = s.queue.map(\.id)
                        s.prefs.visited = nil
                    }
                    if let i = s.queue.indices.contains(saved) && s.queue[saved].id == s.prefs.current
                        ? Optional(saved) : s.queue.firstIndex(where: { $0.id == s.prefs.current })
                    {
                        s.cursor = i
                        s.now = s.queue[i]
                        s.position = min(s.prefs.seconds, s.queue[i].duration)
                    } else if let head = s.queue.first {
                        s.cursor = 0
                        s.now = head
                        s.position = 0
                    }
                }
                if needsIndex && ready && !s.queue.isEmpty {
                    let updated = s.queue.compactMap { result.byID[$0.id] }
                    let removed = updated.count != s.queue.count
                    let offset = removed ? s.queue.prefix(max(0, s.cursor)).reduce(0) {
                        $0 + (result.byID[$1.id] == nil ? 0 : 1)
                    } : s.cursor
                    if updated.indices.contains(offset), updated[offset].id == s.now?.id {
                        s.cursor = offset
                        if !s.playing {
                            s.now = updated[offset]
                            s.position = min(s.position, updated[offset].duration)
                        }
                    } else {
                        s.pause()
                        s.cursor = 0
                        s.position = 0
                        s.now = updated.first
                        s.preview = nil
                    }
                    if removed {
                        s.prefs.visited = nil
                        let ranks = s.ranks
                        s.setQueue(updated, order: s.queue.indices.compactMap { result.byID[s.queue[$0].id] == nil ? nil : ranks[$0] })
                    } else {
                        s.queue = updated
                        s.engine.queueChanged()
                    }
                    if mode == 7 { s.recompute() }
                }
                s.layout()
                s.restoreShelfPosition()
                if ready && !s.pendingPlaylists.isEmpty {
                    let urls = s.pendingPlaylists
                    s.pendingPlaylists.removeAll()
                    for url in urls { s.readPlaylist(url) }
                }
                if s.restorePeopleScroll && s.onPeople {
                    s.restorePeopleScroll = false
                    s.scroll.contentView.scroll(to: s.artistReturn)
                    s.scroll.reflectScrolledClipView(s.scroll.contentView)
                }
                if s.followQueue && mode == 7 {
                    s.followQueue = false
                    s.page.scrollToVisible(R(x: 0, y: 35 + CGFloat(s.cursor) * 52, width: 1, height: 60))
                }
            }
        }
        filterJob = job
        builder.async(execute: job)
    }
    func art(_ t: Track) -> NSImage? {
        if let rules = prefs.organization, !rules.covers.isEmpty,
            let key = rules.covers[Album.sourceKey(t, rules)] ?? rules.covers[t.albumID],
            let image = overrideArt(key) { return image }
        if let i = library.cachedArt(t) { return i }
        if missing.contains(t.artworkID) || thumbnails.contains(t.artworkID) { return nil }
        thumbnails.insert(t.artworkID)
        library.art(t) { [weak self] image in
            guard let s = self else { return }
            s.thumbnails.remove(t.artworkID)
            if image == nil {
                s.missing.insert(t.artworkID)
                return
            }
            if s.now?.artworkID == t.artworkID { s.gradientKey = "" }
            if !s.artRefresh {
                s.artRefresh = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) {
                    s.artRefresh = false
                    s.redraw()
                }
            }
        }
        return nil
    }
    func cover(_ t: Track, _ r: R, _ radius: CGFloat = 7, _ shadow: CGFloat = 0) {
        if let i = art(t) {
            pic(i, r, radius, shadow: shadow)
        } else {
            let palette = [0x9E645D, 0x6A8497, 0x776990, 0x968263, 0x657780]
            let num = t.album.utf8.reduce(0) { ($0 + Int($1)) % 5 }
            grad(r, [rgb(palette[num]), rgb(0x333441)], 45, radius)
            icon("music.note", r, r.width * 0.28, rgb(0xFFFFFF, 0.56))
        }
    }
    func navigate(_ n: Int, category: CategoryScope? = nil) {
        rememberShelfPosition()
        if section != 7 { previous = section }
        if n >= playlistStart && !prefs.lists.indices.contains(n - playlistStart) {
            navigate(1)
            return
        }
        section = n
        stationRequest = nil
        pickPage = 0
        catalog.picks = nil
        catalog.hasDailyPicks = false
        artistID = nil
        restorePeopleScroll = false
        catalog.profile = nil
        catalog.people = []
        catalog.directory = []
        quality = .any
        detail = nil
        query = ""
        search.stringValue = ""
        debounce?.cancel()
        if n == 4 { configureShelf(.directory(folder)) }
        else if n == categorySection { configureShelf(category) }
        else { restoreShelfY = nil; shelfReady = false }
        catalog.categories = []
        full = false
        followQueue = n == 7
        catalog.display = []
        if n != recommendationsSection { catalog.albums = [] }
        window.makeFirstResponder(nil)
        // The unfiltered overview is already in the immutable category
        // index. Reuse its card array directly, avoiding an empty layout
        // followed by a second layout behind search and thumbnail work.
        if categoryHome, prefs.browsing.group != .custom, !library.scanning,
           !pendingRestore, pendingPlaylists.isEmpty, catalog.byID.revision == revision,
           let cached = catalog.categoryIndex, cached.kind == prefs.browsing.group,
           library.roots.count <= 128, cached.rules == albumRules, cached.roots == Set(library.roots) {
            version += 1
            filterJob?.cancel()
            filterJob = nil
            page.hover = nil
            catalog.categories = cached.cards
            layout()
            restoreShelfPosition()
            return
        }
        recompute(top: true)
        layout()
    }
    func viewAlbum(_ a: Album) {
        var d = a
        if section != 2 && d.versions.isEmpty { d.songs.sort(by: trackOrder) }
        albumScroll = scroll.contentView.bounds.origin
        detail = d
        scroll.contentView.scroll(to: .zero)
        layout()
    }
    func controlTextDidChange(_ obj: Notification) {
        debounce?.cancel()
        let j = DispatchWorkItem { [weak self] in
            guard let s = self else { return }
            s.query = s.search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.section >= 5 && !s.inShelf && !s.query.isEmpty { s.section = 3 }
            s.detail = nil
            if s.section == 2 {
                s.artistID = nil
                s.quality = .any
                s.restorePeopleScroll = false
            }
            s.recompute(top: true)
        }
        debounce = j
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: j)
    }
    func like(_ track: Track) {
        let added = prefs.liked.insert(track.id).inserted
        if !added { prefs.liked.remove(track.id) }
        message(added ? L("notice.liked") : L("notice.unliked"), .success)
        if section == 5 || smartIndex != nil || inCustomShelf { recompute() }
        save()
        redraw()
    }
    func toggle() {
        if playing {
            pause(userInitiated: true)
            return
        }
        if let t = now {
            let ended = t.duration > 0 && position >= t.duration - 0.01
            start(t, ended ? 0 : position, continuing: !ended)
            return
        }
        if !selected.isEmpty { play(selected, 0) }
    }
    func play(_ list: [Track], _ at: Int) {
        guard list.indices.contains(at) else { return }
        pendingRestore = false
        endLucky()
        endComparison()
        prepareQueue(list, at: at)
        start(list[at])
        if section == 7 { recompute() }
    }
    func start(_ t: Track, _ from: Double = 0, continuing: Bool = false, source: Listen.Source = .selected) {
        guard !confirmingDoP else { return }
        lucky.pending = nil
        preparePlayCount(t, continuing: continuing)
        if !continuing || now?.id != t.id { closeListen(.skipped) }
        guard library.canAccess(t.path) else {
            pause()
            now = t
            position = from
            preview = nil
            message(L("player.reconnectTheOriginalNASShareThen"), .warning)
            save()
            redraw()
            return
        }
        let direct = prefs.dop && t.isDSD
        if direct, let warning = dopVolume.warning(for: prefs.uid, volume: prefs.gain) {
            pause()
            now = t
            position = from
            preview = nil
            redraw()
            guard prefs.gain.isFinite, prefs.gain > 0 else {
                message(L("player.phonocoveIsMutedTurnDownYour"))
                return
            }
            let uid = prefs.uid
            confirmingDoP = true
            let accepted = confirmDoPVolume(warning)
            confirmingDoP = false
            guard accepted, now?.id == t.id, prefs.uid == uid, prefs.dop, prefs.exclusive, prefs.gain > 0 else {
                save()
                return
            }
            dopVolume.confirm(uid)
        }
        preview = nil
        now = t
        position = from
        playing = true
        starting = true
        buffering = false
        actualRate = 0
        gradientKey = ""
        #if DEBUG
            if simulatePlayback {
                starting = false
                beginPlayCount(t, from: from)
                beginListen(t, from: from, continuing: continuing, source: source)
                started(t)
                return
            }
        #endif
        library.playing = true
        engine.play(
            t, from: from, uid: prefs.uid, exclusive: prefs.exclusive, match: prefs.match, dop: direct,
            options: renderOptions(t),
            onStart: { [weak self] dev, rate, hog in
                guard let s = self else { return }
                s.starting = false
                s.actualRate = rate
                s.deviceName = dev
                s.realHog = hog
                s.beginPlayCount(t, from: from)
                s.beginListen(t, from: from, continuing: continuing, source: source)
                s.started(t)
            },
            onEnd: { [weak self] err in
                guard let s = self else { return }
                s.position = s.starting ? s.position : s.engine.position
                s.endPlayCount(failed: err != nil)
                s.closeListen(err == nil ? .finished : .failed)
                s.stopped()
                if let err {
                    if s.prefs.dop { s.dopVolume = DoPVolumeCheck() }
                    s.lastAudioError = err
                    if s.lucky.original != nil && !s.luckyAvailable(t) {
                        s.rollLucky()
                        return
                    }
                    s.message(err, .warning, seconds: 10)
                    s.save()
                } else {
                    s.next(auto: true)
                }
            })
        redraw()
    }
    func started(_ t: Track) {
        now = t
        // Capture the scale when the track actually starts, including gapless
        // joins. The engine releases its live state before advancing the queue.
        if prefs.dop && !usesDoP && !usesInteger {
            dopVolume.pcmScale = engine.live?.gain ?? renderOptions(t).scale(t)
        } else {
            dopVolume.pcmScale = nil
        }
        prefs.history.removeAll { $0 == t.id }
        prefs.history.insert(t.id, at: 0)
        if prefs.history.count > 300 { prefs.history.removeLast() }
        if section == 6 { recompute() }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
                guard let s = self else { return }
                s.samplePlayCount()
                if s.window.occlusionState.contains(.visible) { s.tick() }
                s.ticks += 1
                if s.ticks % 32 == 0 { s.save() }
            }
            timer?.tolerance = 0.07
        }
        save()
        redraw()
        mediaInfo()
    }
    func stopped() {
        playing = false
        starting = false
        buffering = false
        timer?.invalidate()
        timer = nil
        actualRate = 0
        realHog = false
        deviceName = ""
        library.playing = false
        mediaInfo()
        redraw()
    }
    func pause(userInitiated: Bool = false) {
        lucky.pending = nil
        guard playing else { return }
        samplePlayCount()
        if userInitiated { listeningRun?.value.pauses += 1 }
        position = elapsed
        engine.stop(pausing: userInitiated)
        stopped()
        save()
    }
    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        if auto && lucky.pending != nil { return }
        if prefs.loop == 2 && auto {
            start(queue[cursor], source: .repeated)
            return
        }
        if cursor + 1 < queue.count {
            if lucky.original != nil && !luckyAvailable(queue[cursor + 1]) {
                rollLucky()
                return
            }
            consumePriority()
            rememberCurrent()
            cursor += 1
        } else if lucky.original != nil && prefs.loop != 1 {
            if lucky.pending == nil { rollLucky() }
            return
        } else if !auto || prefs.loop == 1 {
            rememberCurrent()
            wrapQueue()
        } else {
            position = 0
            save()
            redraw()
            return
        }
        start(queue[cursor], source: auto ? .queue : .selected)
    }
    func prev() {
        guard !queue.isEmpty else { return }
        if prefs.shuffle, let last = prefs.visited?.popLast(), queue.indices.contains(last) { cursor = last }
        else { cursor = max(0, cursor - 1) }
        start(queue[cursor])
    }
    func queueNext() -> Track? {
        guard playing, !queue.isEmpty else { return nil }
        let next: Track?
        if prefs.loop == 2 { next = now }
        else if cursor + 1 < queue.count { next = queue[cursor + 1] }
        else { next = prefs.loop == 1 ? queue[prefs.shuffle ? roundOrder()[0] : 0] : nil }
        guard let t = next, lucky.original == nil ? library.canAccess(t.path) : luckyAvailable(t) else { return nil }
        return t
    }
    func enqueue(_ list: [Track], next: Bool = false) {
        guard !list.isEmpty else { return }
        var items = queue
        let at = next && !items.isEmpty ? min(cursor + 1, items.count) : items.count
        if next && !items.isEmpty { prefs.priorityCount = priority + list.count }
        var order = ranks
        prefs.visited = prefs.visited?.map { $0 < at ? $0 : $0 + list.count }
        let base = (order.max() ?? -1) + 1
        order.insert(contentsOf: base..<(base + list.count), at: at)
        items.insert(contentsOf: list, at: at)
        setQueue(items, order: order)
        if now == nil {
            cursor = 0
            now = items[0]
            position = 0
        }
        if section == 7 { recompute() }
        message(next ? L("player.playingNext", list[0].title) : L("queue.addedCount", list.count))
        redraw()
    }
    func seek(_ p: Double) {
        guard let t = now else { return }
        listeningRun?.value.seeks += 1
        position = min(max(0, t.duration - 0.07), max(0, p))
        preview = nil
        if playing {
            start(t, position, continuing: true)
        } else {
            save()
            redraw()
        }
    }
    func gain(_ v: CGFloat) {
        guard !volumeLocked else {
            message(L("player.useYourHeadphoneAmpToAdjust"))
            return
        }
        let value = Float(max(0, min(1, v)))
        guard value != prefs.gain else { return }
        // Integer output is selected automatically only at unity. Any new
        // attenuation (including mute) must stop that path immediately.
        let switchToFloat = playing && usesInteger
        let resumeAt = switchToFloat ? elapsed : 0
        if switchToFloat { pause() }
        prefs.gainBeforeMute = value == 0 ? prefs.gain : nil
        prefs.gain = value
        if prefs.gain == 0 { dopVolume = DoPVolumeCheck() }
        engine.volume = prefs.gain
        if switchToFloat, let song = now { start(song, resumeAt, continuing: true) }
        save()
        if full && !mini { root.needsDisplay = true } else { bar.needsDisplay = true }
        refreshVolumePopover()
    }
    func mediaInfo() {
        #if DEBUG
            if simulatePlayback { return }
        #endif
        guard let t = now, !pendingRestore else { return }
        let c = MPNowPlayingInfoCenter.default()
        c.nowPlayingInfo = [
            MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.displayArtist, MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: t.duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        c.playbackState = playing ? .playing : .paused
    }
    func setupMedia() {
        let c = MPRemoteCommandCenter.shared()
        func bind(_ command: MPRemoteCommand, _ action: @escaping () -> Void) {
            command.isEnabled = true
            command.addTarget { _ in
                DispatchQueue.main.async(execute: action)
                return .success
            }
        }
        bind(c.togglePlayPauseCommand) { if self.now != nil { self.toggle() } }
        bind(c.nextTrackCommand) { self.next() }
        bind(c.previousTrackCommand) { self.prev() }
        bind(c.playCommand) { if !self.playing && self.now != nil { self.toggle() } }
        bind(c.pauseCommand) { self.pause(userInitiated: true) }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { self.seek(e.positionTime) }
            return .success
        }
    }
}
