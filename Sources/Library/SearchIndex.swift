import Foundation

// Keep text, initials and full syllables separate. A single typed Latin
// letter must not start matching the spelling of thousands of Chinese words.
private struct TrackText {
    var text = ""
    var initials = ""
    var pinyin = ""

    mutating func append(_ field: TrackText) {
        if !text.isEmpty { text += "\u{1f}" }
        text += field.text
        if !field.initials.isEmpty {
            if !initials.isEmpty { initials += "\u{1f}"; pinyin += "\u{1f}" }
            initials += field.initials
            pinyin += field.pinyin
        }
    }

    init() {}
    init(_ field: String, _ table: HanIndex.Table, spell: Bool = true) {
        text.reserveCapacity(field.utf8.count)
        var joined = false
        for ch in field.lowercased().unicodeScalars {
            guard ch.value >= 0x3400, let info = table[ch] else {
                text.unicodeScalars.append(ch.value < 32 ? " " : ch)
                joined = false
                continue
            }
            text.unicodeScalars.append(info.han)
            guard spell, let first = info.latin.utf8.first else { joined = false; continue }
            if !joined && !initials.isEmpty { initials += "\u{1f}"; pinyin += "\u{1f}" }
            initials.unicodeScalars.append(Unicode.Scalar(first))
            pinyin += info.latin
            joined = true
        }
    }
}

final class HanIndex {
    typealias Table = [Unicode.Scalar: (han: Unicode.Scalar, latin: String)]
    private let lock = NSLock()
    private var cache = Table()
    static let shared = HanIndex()
    static let simplify = StringTransform("Traditional-Simplified")
    private static let spell = StringTransform("Han-Latin; NFD; [:Nonspacing Mark:] Remove; NFC; Lower;")

    // A scan can revisit the same 50,000 titles many times. Convert each
    // distinct ideograph once in small delimited batches; matching never
    // calls ICU for a track. Snapshot readers keep their immutable table.
    func table(_ tracks: [Track], includePaths: Bool = false, rules: ArtistRules = ArtistRules()) -> Table {
        var seen = Set<Unicode.Scalar>()
        func collect(_ value: String) {
            for s in value.unicodeScalars {
                switch s.value {
                case 0x3400...0x9fff, 0xf900...0xfaff, 0x20000...0x323af: seen.insert(s)
                default: break
                }
            }
        }
        if includePaths {
            for t in tracks { collect(t.path) }
        } else {
            for t in tracks {
                collect(t.title)
                if let fields = t.fields { for (k,v) in fields where !k.hasPrefix("replaygain") { collect(v) } }
                collect(t.album)
                collect(t.artist)
                if t.artist != t.albumArtist { collect(t.albumArtist) }
            }
            for name in ArtistNames.known.keys { collect(name) }
            for name in rules.names.values { collect(name) }
        }
        guard !seen.isEmpty else { return [:] }
        lock.lock()
        defer { lock.unlock() }
        let missing = Array(seen.filter { cache[$0] == nil })
        for start in stride(from: 0, to: missing.count, by: 256) {
            let part = missing[start..<min(missing.count, start + 256)]
            let raw = part.map(String.init).joined(separator: "|")
            let simple = raw.applyingTransform(Self.simplify, reverse: false) ?? raw
            let romanized = simple.applyingTransform(Self.spell, reverse: false) ?? ""
            let han = simple.split(separator: "|", omittingEmptySubsequences: false)
            let latin = romanized.split(separator: "|", omittingEmptySubsequences: false)
            guard han.count == part.count else { continue }
            for (index, scalar) in part.enumerated() {
                let word = latin.count == part.count ? latin[index] : ""
                let valid = word.utf8.allSatisfy { $0 >= 97 && $0 <= 122 }
                cache[scalar] = (han[index].unicodeScalars.first ?? scalar, valid ? String(word) : "")
            }
        }
        return cache
    }
}

struct TrackLookup {
    var entries: [Track]
    var locations: [String: Int] = [:]
    var searchable: [String] = []
    let snapshotID = UUID().uuidString
    var revision: Int
    private var initials = [String](), spelling = [String]()

    let artists: ArtistIndex
    private var artistLabels = [TrackText]()
    private var creditLabels = [[Int]]()

    init(_ list: [Track] = [], _ rev: Int = -1, artists rules: ArtistRules = ArtistRules()) {
        entries = list
        revision = rev
        let table = list.isEmpty ? [:] : HanIndex.shared.table(list, rules: rules)
        let directory = ArtistIndex(list, rules: rules, table: table)
        artists = directory
        guard !list.isEmpty else { return }
        // Album, artist and often title repeat. Bound the temporary field
        // cache independently of the size of the permanent search index.
        var fields = [String: TrackText]()
        func field(_ text: String) -> TrackText {
            if let found = fields[text] { return found }
            let result = TrackText(text, table)
            if fields.count < 12000 { fields[text] = result }
            return result
        }
        // Store a manual merge's alternate names once, not once per song.
        var labelIDs = [String: Int]()
        for (id, person) in directory.people {
            if person.aliases.isEmpty && person.originals == [person.name] { continue }
            var labels = field(person.name)
            var seen: Set<String> = [labels.text]
            for alias in person.aliases {
                let extra = field(alias)
                if seen.insert(extra.text).inserted { labels.append(extra) }
            }
            labelIDs[id] = artistLabels.count
            artistLabels.append(labels)
        }
        if !labelIDs.isEmpty { creditLabels.reserveCapacity(list.count) }
        locations.reserveCapacity(list.count)
        searchable.reserveCapacity(list.count)
        initials.reserveCapacity(list.count)
        spelling.reserveCapacity(list.count)
        for (i, t) in list.enumerated() {
            locations[t.id] = i
            var key = field(t.title)
            key.append(field(t.album))
            key.append(field(t.artist))
            if let fields = t.fields { for (k,v) in fields where !k.hasPrefix("replaygain") { key.append(field(v)) } }
            if t.artist != t.albumArtist { key.append(field(t.albumArtist)) }
            if !labelIDs.isEmpty {
                var refs = directory.ids(t.artist, albumID: t.albumID).compactMap { labelIDs[$0] }
                if t.artist != t.albumArtist {
                    for id in directory.ids(t.albumArtist, albumID: t.albumID) {
                        if let ref = labelIDs[id], !refs.contains(ref) { refs.append(ref) }
                    }
                }
                creditLabels.append(refs)
            }
            searchable.append(key.text)
            initials.append(key.initials)
            spelling.append(key.pinyin)
        }
    }

    subscript(_ key: String) -> Track? {
        guard let i = locations[key] else { return nil }
        return entries[i]
    }

    func matching(_ list: [Track], _ text: String, path: Bool, all: Bool) -> [Track] {
        let normalized = text.applyingTransform(HanIndex.simplify, reverse: false) ?? text
        let words = normalized.lowercased().split { $0.isWhitespace || ($0.asciiValue ?? 32) < 32 }
        guard !words.isEmpty else { return list }
        var terms = [(String, Int)]()
        var i = 0
        while i < words.count {
            let word = String(words[i])
            if i + 1 < words.count {
                let pair = word + " " + words[i + 1]
                // A recognized English artist name is one phrase: “Alan Tame”
                // and other artists containing the same fragments stay out.
                if i + 2 < words.count {
                    let triple = pair + " " + words[i + 2]
                    if ArtistNames.phrases.contains(triple) { terms.append((triple, -1)); i += 3; continue }
                }
                if ArtistNames.phrases.contains(pair) { terms.append((pair, -1)); i += 2; continue }
            }
            let letters = word.utf8.allSatisfy { $0 >= 97 && $0 <= 122 }
            terms.append((word, letters ? word.utf8.count : 0))
            i += 1
        }
        terms.sort { $0.0.utf8.count > $1.0.utf8.count }
        let pathTable = path ? HanIndex.shared.table(list, includePaths: true) : [:]
        let pathSpelling = path && terms.contains { $0.1 >= 2 }
        // A large manual merge can be attached to many thousands of tracks.
        // Check each shared label at most once per term, with a bounded cache
        // even if an unusually long query was pasted into the search field.
        let cachedTerms = min(terms.count, 16)
        var labelHits = [Int8](repeating: -1, count: cachedTerms * artistLabels.count)
        var output = [Track]()
        let aligned = all && list.count == entries.count
        for (i, t) in list.enumerated() {
            guard let k = aligned && entries[i].id == t.id ? i : locations[t.id] else { continue }
            var pathKey: TrackText?
            let matched = terms.indices.allSatisfy { j in
                let (term, letters) = terms[j]
                return term.withCString { token in
                    func contains(_ key: String) -> Bool {
                        key.withCString { base in
                            if letters != -1 { return strstr(base, token) != nil }
                            func boundary(_ ch: CChar) -> Bool { !(97...122).contains(ch) && !(48...57).contains(ch) }
                            var cursor = base
                            while let start = strstr(cursor, token) {
                                if (start == base || boundary(start[-1])) && boundary(start[term.utf8.count]) { return true }
                                cursor = UnsafePointer(start.advanced(by: 1))
                            }
                            return false
                        }
                    }
                    if contains(searchable[k]) || (letters >= 2 && contains(initials[k]))
                        || (letters >= 3 && contains(spelling[k])) { return true }
                    if !creditLabels.isEmpty {
                        for ref in creditLabels[k] {
                            let slot = j * artistLabels.count + ref
                            if j < cachedTerms && labelHits[slot] >= 0 {
                                if labelHits[slot] == 1 { return true }
                                continue
                            }
                            let key = artistLabels[ref]
                            let hit = contains(key.text) || (letters >= 2 && contains(key.initials))
                                || (letters >= 3 && contains(key.pinyin))
                            if j < cachedTerms { labelHits[slot] = hit ? 1 : 0 }
                            if hit { return true }
                        }
                    }
                    guard path else { return false }
                    if contains(t.path) { return true }
                    if pathKey == nil { pathKey = TrackText(t.path, pathTable, spell: pathSpelling) }
                    guard let key = pathKey else { return false }
                    return contains(key.text) || (letters >= 2 && contains(key.initials))
                        || (letters >= 3 && contains(key.pinyin))
                }
            }
            if matched { output.append(t) }
        }
        return output
    }
}
