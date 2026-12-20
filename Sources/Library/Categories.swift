import Foundation

enum CategoryKind: String, Codable, CaseIterable {
    case folder, genre, decade, region, language, composer, tags, custom
    var label: String {
        switch self {
        case .folder: return L("library.folders")
        case .genre: return L("collection.genre")
        case .decade: return L("smart.decade")
        case .region: return L("collection.region")
        case .language: return L("collection.language")
        case .composer: return L("collection.composer")
        case .tags: return L("collection.tags")
        case .custom: return L("category.custom")
        }
    }
    // A slash in Hip-Hop/R&B or the comma in "Bach, J.S." can be significant.
    func values(_ song: Track) -> [String] {
        if self == .decade {
            return [song.year > 0 ? String(song.year / 10 * 10) : ""]
        }
        let field = song.field(self == .region ? "country" : rawValue)
        guard !field.isEmpty else { return [""] }
        let separators = self == .composer ? ";；、\n" : ";；、,，\n"
        var seen = Set<String>()
        let parts = field.components(separatedBy: CharacterSet(charactersIn: separators))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return parts.isEmpty ? [""] : parts
    }
}

enum ShelfView: String, Codable, CaseIterable {
    case albums, artists, songs, folders
    var label: String {
        switch self {
        case .albums: return L("library.albums")
        case .artists: return L("library.artists")
        case .songs: return L("library.songs")
        case .folders: return L("category.children")
        }
    }
    var symbol: String {
        switch self {
        case .albums: return "square.grid.2x2"
        case .artists: return "person.2"
        case .songs: return "list.bullet"
        case .folders: return "folder"
        }
    }
}

struct SavedCategory: Codable, Equatable {
    enum Gaps: String, Codable, CaseIterable {
        case none, year, artwork, either
        var label: String {
            switch self {
            case .none: return L("category.unrestricted")
            case .year: return L("libraryTools.missingOriginalYear")
            case .artwork: return L("category.noCover")
            case .either: return L("category.noYearOrCover")
            }
        }
    }

    var id = UUID()
    var name: String
    var folders: [String] = []
    var rule = SmartRule()
    var region = "", composer = ""
    var gaps = Gaps.none

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 80 &&
            !name.contains("\0") && rule.valid && folders.count <= 256 &&
            folders.allSatisfy { $0.hasPrefix("/") && !$0.contains("\0") && $0.utf8.count <= 4096 } &&
            [region, composer].allSatisfy { $0.utf8.count <= 1024 && !$0.contains("\0") }
    }

    func select(_ lookup: TrackLookup, state: Settings, missing: Set<String>, families: [Album]? = nil) -> [Track] {
        guard valid else { return [] }
        // Folder roots are a union, always constraining the rule, even for "any".
        // A path in a saved view is only a predicate, never a new source to scan.
        return rule.select(lookup, liked: state.liked, state: state, families: families, scope: { t in
            folders.isEmpty || folders.contains { CategoryScope.includes(t.path, under: $0) }
        }, extra: { t in
            var conditions = [Bool]()
            if !region.isEmpty { conditions.append(t.field("country").localizedCaseInsensitiveContains(region)) }
            if !composer.isEmpty { conditions.append(t.field("composer").localizedCaseInsensitiveContains(composer)) }
            if gaps != .none {
                let absent = missing.contains(t.albumID) && state.organization?.covers[t.albumID] == nil
                conditions.append(gaps == .year ? t.year <= 0 : gaps == .artwork ? absent : (t.year <= 0 || absent))
            }
            return conditions
        })
    }
}

struct CategoryOptions: Codable {
    var group: CategoryKind = .folder
    var saved = [SavedCategory]()
    var recursive = true
    var folderView: ShelfView = .albums
    var sort = 0
    struct Position: Codable {
        var view: ShelfView
        var y: Double
        var quality: Fidelity
    }
    var positions = [String: Position]()
}

extension Settings {
    var browsing: CategoryOptions {
        get { categoryOptions ?? CategoryOptions() }
        _modify {
            if categoryOptions == nil { categoryOptions = CategoryOptions() }
            yield &categoryOptions!
        }
    }
}

struct CategoryScope: Equatable {
    var kind: CategoryKind
    var value: String
    var name: String
    var direct = false
    var key: String { kind.rawValue + (direct ? ":direct:" : ":") + value }
    static func includes(_ path: String, under folder: String) -> Bool {
        folder.isEmpty || path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }
    static func directory(_ path: String, direct: Bool = false) -> Self {
        CategoryScope(kind: .folder, value: path,
                      name: path.isEmpty ? L("browse.allMusic") : leaf(path), direct: direct)
    }
    static func custom(_ definition: SavedCategory) -> Self {
        CategoryScope(kind: .custom, value: definition.id.uuidString, name: definition.name)
    }

    // Indexed file paths have already been standardized by Library. Avoid
    // bridging every path to NSString on each level of a large directory tree.
    static func enclosingFolder(_ path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: 47) else { return "" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    // A loose track belongs to a separate card at the nearest imported root.
    static func branch(directory: String, roots: Set<String>, showRoots: Bool) -> Self? {
        var folder = directory, child: String?
        while !roots.contains(folder) && folder.utf8.count > 1 {
            child = folder
            folder = enclosingFolder(folder)
        }
        guard roots.contains(folder) else { return nil }
        if showRoots { return .directory(folder) }
        return .directory(child ?? folder, direct: child == nil)
    }
}

struct FolderTree {
    let roots: Set<String>
    let paths: Set<String>
    private let first: [String]
    private let children: [String: [String]]

    static func directories(_ entries: [Track], roots: Set<String>) -> Set<String> {
        var result = roots
        for t in entries where !roots.contains(t.path) {
            var path = CategoryScope.enclosingFolder(t.path)
            while path.utf8.count > 1 && result.insert(path).inserted {
                path = CategoryScope.enclosingFolder(path)
            }
        }
        return result
    }

    init(_ entries: [Track], roots: Set<String>) {
        self.roots = roots
        paths = Self.directories(entries, roots: roots)
        var branches = [String: [String]](), top = [String]()
        for path in paths {
            let parent = CategoryScope.enclosingFolder(path)
            if parent != path && paths.contains(parent) { branches[parent, default: []].append(path) }
            else { top.append(path) }
        }
        first = top.sorted()
        children = branches.mapValues { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    }

    func rows(collapsed: Set<String>) -> [(String, Int)] {
        var result = [(String, Int)]()
        func walk(_ path: String, _ level: Int) {
            result.append((path, level))
            guard !collapsed.contains(path), level < 80 else { return }
            for child in children[path] ?? [] { walk(child, level + 1) }
        }
        for path in first { walk(path, 0) }
        return result
    }
}

struct CategoryCard {
    let scope: CategoryScope
    let albums: Int
    let tracks: Int
    let covers: [Track]
    var disambiguate = false
    init(_ scope: CategoryScope, _ list: [Track], rules: AlbumRules) {
        self.scope = scope
        let grouped = Album.organize(list, rules: rules)
        albums = grouped.count
        tracks = list.count
        covers = grouped.prefix(4).map(\.coverTrack)
    }
}

struct ShelfRequest {
    var category: CategoryScope?
    var view: ShelfView = .albums
    var artist: ArtistIdentity?
    var missingCovers = Set<String>()
}

// Keep just the last grouping. Membership uses offsets into the same immutable
// TrackLookup as the cards, so opening a card cannot change its folder boundaries.
struct CategoryIndex {
    let kind: CategoryKind
    let roots: Set<String>
    let rules: AlbumRules
    let members: [String: [Int]]
    let cards: [CategoryCard]

    init(_ list: [Track], kind: CategoryKind, roots: Set<String>, rules: AlbumRules, base: String? = nil) {
        self.kind = kind
        self.roots = roots
        self.rules = rules
        var buckets = [String: [Int]](), labels = [String: CategoryScope]()
        if kind == .folder {
            let starts = base.flatMap { $0.isEmpty ? nil : Set([$0]) } ?? roots
            var known = [String: String]()
            for (i, t) in list.enumerated() {
                let dir = starts.contains(t.path) ? t.path : CategoryScope.enclosingFolder(t.path)
                if let key = known[dir] { buckets[key, default: []].append(i); continue }
                guard let label = CategoryScope.branch(directory: dir, roots: starts, showRoots: base == ""),
                      base == nil || !label.direct else { continue }
                let key = label.key
                known[dir] = key
                labels[key] = label
                buckets[key, default: []].append(i)
            }
        } else {
            for (i, t) in list.enumerated() {
                for part in kind.values(t) {
                    var label = CategoryScope(kind: kind, value: part.lowercased(), name: part)
                    let key = label.key
                    if labels[key] == nil {
                        if part.isEmpty { label.name = L("category.unknown") }
                        else if kind == .decade, let start = Int(part) {
                            label.name = L("smart.decadeRange", start, start + 9)
                        }
                        labels[key] = label
                    }
                    buckets[key, default: []].append(i)
                }
            }
        }
        members = buckets
        let counts = Dictionary(grouping: labels.values, by: { $0.name.lowercased() })
        cards = labels.map { key, label -> CategoryCard in
            let tracks = (buckets[key] ?? []).map { list[$0] }
            var card = CategoryCard(label, tracks, rules: rules)
            card.disambiguate = counts[label.name.lowercased(), default: []].count > 1
            return card
        }.sorted {
            let a = $0.scope, b = $1.scope
            if a.value.isEmpty != b.value.isEmpty { return b.value.isEmpty }
            let comparison = a.name.localizedStandardCompare(b.name)
            if comparison == .orderedSame { return a.value < b.value }
            return kind == .decade ? comparison == .orderedDescending : comparison == .orderedAscending
        }
    }
}

extension Catalog {
    // This runs on the library builder. Only visible cards ask for artwork.
    mutating func buildShelf(_ request: ShelfRequest, rootList: [String], state: Settings,
                             query: String, quality: Fidelity, folders: Bool) {
        let options = state.browsing, rules = state.organization ?? AlbumRules()
        let scope = request.category
        let roots = Set(rootList)
        let kind = scope?.kind ?? options.group
        var list = byID.entries
        if folders {
            if folderTree?.roots != roots { folderTree = FolderTree(list, roots: roots) }
            let base = scope?.value ?? ""
            if request.view != .folders && !options.recursive {
                list = list.filter {
                    let dir = CategoryScope.enclosingFolder($0.path)
                    return base.isEmpty ? roots.contains(dir) || roots.contains($0.path) : dir == base || $0.path == base
                }
            } else if !base.isEmpty {
                list = list.filter { CategoryScope.includes($0.path, under: base) }
            }
        } else if kind == .custom {
            let saved = options.saved.filter {
                if let scope { return $0.id.uuidString == scope.value }
                return query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            }
            let families = saved.contains { $0.rule.albumActivity != nil } ? Album.organize(list, rules: rules) : nil
            func selection(_ item: SavedCategory) -> [Track] {
                item.select(byID, state: state, missing: request.missingCovers, families: families)
            }
            guard scope != nil else {
                categories = saved
                    .map { CategoryCard(.custom($0), selection($0), rules: rules) }
                return
            }
            guard let item = saved.first else { return }
            list = selection(item)
        } else {
            if categoryIndex?.kind != kind || categoryIndex?.roots != roots || categoryIndex?.rules != rules {
                categoryIndex = CategoryIndex(list, kind: kind, roots: roots, rules: rules)
            }
            guard let scope else {
                categories = categoryIndex?.cards ?? []
                if !query.isEmpty {
                    categories = categories.filter {
                        $0.scope.name.localizedCaseInsensitiveContains(query)
                            || (kind == .folder && $0.scope.value.localizedCaseInsensitiveContains(query))
                    }
                }
                return
            }
            list = (categoryIndex?.members[scope.key] ?? []).map { list[$0] }
        }
        if !query.isEmpty { list = byID.matching(list, query, path: kind == .folder, all: false) }
        if quality != .any { list = list.filter(quality.matches) }
        if folders && request.view == .folders {
            categories = CategoryIndex(list, kind: .folder, roots: roots, rules: rules, base: scope?.value ?? "").cards
            return
        }
        if let artist = request.artist {
            let names = byID.artists
            list = list.filter { names.ids($0.artist, albumID: $0.albumID).contains(artist.id) }
        } else if request.view == .artists {
            people = ArtistCard.directory(byID, within: list)
            display = list
            return
        }
        albums = Album.organize(list, rules: rules)
        if options.sort != 0 {
            albums.sort { a, b in
                if options.sort == 3 && a.first.year != b.first.year { return a.first.year > b.first.year }
                let x = options.sort == 2 ? a.first.albumArtist : a.title
                let y = options.sort == 2 ? b.first.albumArtist : b.title
                let result = x.localizedStandardCompare(y)
                return result == .orderedSame ? a.title.localizedStandardCompare(b.title) == .orderedAscending : result == .orderedAscending
            }
        }
        // Play the chosen edition once per album on the wall. The Songs view
        // exposes all matching tracks, including alternate editions.
        display = request.view == .albums ? albums.flatMap(\.songs) : albums.flatMap { $0.versions.flatMap(\.songs) }
    }
}
