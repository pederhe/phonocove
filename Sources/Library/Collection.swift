import Cocoa

// Physical IDs still address the scanner, CUE boundaries and pre-1.8 playlists.
// Each recording keeps its UUID when the physical key changes. No file tags are written.
struct Anchor: Codable {
    var uuid = UUID()
    var registered: Double?, missingSince: Double?, changed: Double?
    var features: MusicFeatures?
    var segmentStart: Double?
    var album: String
    var title: String
    var artist: String
    var seconds: Double
    var stamp: String?
    init(_ t: Track) {
        album = t.albumID
        title = t.title
        artist = t.artist
        seconds = t.duration
        segmentStart = t.start == 0 ? nil : t.start
        stamp = t.stamp
    }
}

struct Measurement: Codable {
    var fileHash: String, audioHash: String, stamp: String
    var lufs: Double, peak: Double, crest: Double
    var clipped: Int, usedBits: Int, highBand: Double
    var energy: [Int: Double]
    var exact: Bool
    var plateaus: Int?
}

struct RecordShelf: Codable {
    var known = [String: Anchor]()
    var edits = [String: [String: String]]()
    var ratings = [String: Int]()
    var albumRatings = [String: Int]()
    var favorites = Set<String>()
    var events = [String: [Double]]()
    var measurements = [String: Measurement]()
    var booklets = [String: [String]]()

    mutating func capture(_ tracks: [Track]) -> Bool {
        var changed = false
        let now = Date().timeIntervalSince1970
        let active = Set(tracks.map(\.id))
        for id in known.keys.filter({ !active.contains($0) && known[$0]?.missingSince == nil }) {
            known[id]?.missingSince = now
            changed = true
        }
        for t in tracks {
            if let a = known[t.id], a.stamp == t.stamp, a.album == t.albumID,
               a.seconds == t.duration, (a.segmentStart ?? 0) == t.start, a.title == t.title, a.artist == t.artist {
                if a.missingSince != nil { known[t.id]?.missingSince = nil; known[t.id]?.changed = now; changed = true }
                continue
            }
            var entry = Anchor(t)
            entry.registered = now
            entry.changed = now
            if let old = known[t.id] {
                entry.uuid = old.uuid
                entry.registered = old.registered
                if old.stamp == t.stamp && old.seconds == t.duration, (old.segmentStart ?? 0) == t.start { entry.features = old.features }
                measurements.removeValue(forKey: t.id)
            }
            known[t.id] = entry
            changed = true
        }
        return changed
    }

    func apply(_ t: Track) -> Track {
        guard let patch = edits[t.id] else { return t }
        var song = t
        for (key, value) in patch {
            switch key {
            case "title": song.title = value
            case "artist": song.artist = value
            case "album": song.album = value
            case "albumartist": song.albumArtist = value
            case "year": song.year = Int(value) ?? 0
            case "edition": song.editionYear = Int(value) ?? 0
            case "disc": song.disc = Int(value) ?? t.disc
            case "number": song.number = Int(value) ?? 0
            default:
                if song.fields == nil { song.fields = [:] }
                song.fields?[key] = value
            }
        }
        return song
    }
}

extension Settings {
    var shelf: RecordShelf {
        get { collection ?? RecordShelf() }
        set { collection = newValue }
        _modify {
            if collection == nil { collection = RecordShelf() }
            yield &collection!
        }
    }
}

extension Track {
    func field(_ key: String) -> String {
        switch key {
        case "title": return title
        case "artist": return artist
        case "album": return album
        case "albumartist": return albumArtist
        case "year": return year > 0 ? "\(year)" : ""
        case "edition": return (editionYear ?? 0) > 0 ? "\(editionYear!)" : ""
        case "disc": return "\(disc)"
        case "number": return number > 0 ? "\(number)" : ""
        default: return fields?[key] ?? ""
        }
    }
}

typealias Corrections = [String: [String: String]]
extension Player {
    func updateLocalEdits(_ value: Corrections) {
        let old = prefs.shelf.edits
        let now = Date().timeIntervalSince1970
        for id in Set(value.keys).union(old.keys) where value[id] != old[id] {
            prefs.shelf.known[id]?.changed = now
        }
        registryRevision &+= 1
        prefs.shelf.edits = value
    }

    func correct(_ changes: Corrections, reset: Bool = false) {
        guard !changes.isEmpty else { return }
        let before = prefs.shelf.edits
        var edits = before
        for (id, patch) in changes {
            if reset { edits.removeValue(forKey: id) }
            else { edits[id, default: [:]].merge(patch) { _, new in new } }
        }
        guard before != edits else { return }
        previousEdits = before
        updateLocalEdits(edits)
        save()
        recompute(index: true)
        message(L("collection.updatedTrackInfoLocallyUndo", changes.count), .success, seconds: 5,
                action: (L("menu.undo"), { $0.undoMetadataEdit() }))
    }

    func correctYears(_ items: [Track]) {
        var changes = Corrections()
        for song in items {
            if let y = song.suggestedYear, y != song.year {
                changes[song.id] = ["year": String(y)]
                if song.year > 0, (song.editionYear ?? 0) == 0 { changes[song.id]?["edition"] = String(song.year) }
            }
        }
        if !changes.isEmpty && confirm(L("collection.useFolderYearsForTheSelected", changes.count),
            L("collection.useTheSelectedFoldersYearsAs"), L("collection.useYears")) { correct(changes) }
    }

    static var editableFields: [(String, String)] {
        [
            ("title", L("field.song")), ("artist", L("field.artist")), ("album", L("field.album")), ("albumartist", L("booklets.albumArtist")),
            ("year", L("collection.originalYear")), ("edition", L("collection.editionYear")), ("disc", L("collection.disc")), ("number", L("collection.track")),
            ("genre", L("collection.genre")), ("language", L("collection.language")), ("country", L("collection.region")), ("label", L("collection.label")),
            ("catalognumber", L("collection.catalogNo")), ("media", L("collection.medium")), ("master", L("collection.mastering")), ("recording", L("collection.recorded")),
            ("composer", L("collection.composer")), ("lyricist", L("collection.lyricist")), ("arranger", L("collection.arranger")), ("producer", L("collection.producer")),
            ("tags", L("collection.tags")), ("comment", L("collection.notes")), ("intro", L("collection.albumNotes"))]
    }

    func editTags(_ items: [Track]) {
        guard let first = items.first else { return }
        let fields = Self.editableFields
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? first.title : L("collection.batchEdit", items.count)
        alert.informativeText = L("collection.editsApplyOnlyInPhonoCoveLeave") +
            (first.suggestedYear.map { L("collection.suggestedYearFromFirstTracksFolder", $0) } ?? "")
        let view = NSView(frame: R(x: 0, y: 0, width: 622, height: 390))
        var inputs = [(String, NSTextField, String)]()
        for (i, entry) in fields.enumerated() {
            let (key, name) = entry
            let x = CGFloat(i % 2 * 315), y = CGFloat(360 - i / 2 * 32)
            let label = NSTextField(labelWithString: name)
            label.frame = R(x: x, y: y + 2, width: 100, height: 20)
            label.textColor = .secondaryLabelColor
            let field = NSTextField(frame: R(x: x + 104, y: y, width: i == fields.count - 1 ? 518 : 202, height: 24))
            field.setAccessibilityLabel(name)
            let value = first.field(key)
            if items.dropFirst().allSatisfy({ $0.field(key) == value }) { field.stringValue = value }
            else { field.placeholderString = L("collection.mixedValues") }
            view.addSubview(label)
            view.addSubview(field)
            inputs.append((key, field, field.stringValue))
        }
        alert.accessoryView = view
        alert.addButton(withTitle: L("action.save"))
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("collection.restoreFileMetadata"))
        while true {
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn {
                if confirm(L("collection.restoreMetadataFromTheSelectedFiles", items.count), L("collection.thisClearsLocalTagEditsAnd"), L("collection.restore")) {
                    correct(Dictionary(items.map { ($0.id, [:]) }, uniquingKeysWith: { a, _ in a }), reset: true)
                }
                return
            }
            guard answer == .alertFirstButtonReturn else { return }
            var patch = [String: String]()
            var invalid = false
            for (key, field, old) in inputs where field.stringValue != old {
                let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.utf8.count > 8192 || (["title","album","artist","albumartist","disc"].contains(key) && value.isEmpty)
                    || (!value.isEmpty && ["disc","number","year","edition","recording"].contains(key)
                        && !(1...9999).contains(Int(value) ?? 0)) {
                    invalid = true
                    alert.informativeText = L("collection.checkRequiredFieldsTextLengthYears")
                    alert.window.makeFirstResponder(field)
                    break
                }
                patch[key] = value
            }
            if invalid { continue }
            if !patch.isEmpty { correct(Dictionary(items.map { ($0.id, patch) }, uniquingKeysWith: { a, _ in a })) }
            return
        }
    }
}

extension RecordShelf {
    var valid: Bool {
        func key(_ s: String) -> Bool { !s.isEmpty && s.utf8.count <= 16384 && !s.utf8.contains(0) }
        guard known.count <= 500000, Set(known.values.map(\.uuid)).count == known.count,
              known.allSatisfy({ id, anchor in
                  key(id) && key(anchor.album) && anchor.seconds > 0 && anchor.seconds < 1e9 &&
                      (0..<1e9).contains(anchor.segmentStart ?? 0) && (anchor.features?.valid ?? true)
              }),
              [ratings,albumRatings].allSatisfy({ $0.allSatisfy { key($0.key) && (1...5).contains($0.value) } }),
              favorites.allSatisfy(key),
              events.allSatisfy({ key($0.key) && $0.value.allSatisfy { $0 >= 0 && $0 < 1e12 } }),
              booklets.allSatisfy({ key($0.key) && $0.value.allSatisfy { Booklet.url($0) != nil } }),
              edits.allSatisfy({ key($0.key) && $0.value.allSatisfy { key($0.key) && $0.value.utf8.count <= 8192 && !$0.value.utf8.contains(0) } })
        else { return false }
        for (id,m) in measurements {
            guard key(id), m.fileHash.count == 64, m.audioHash.count == 64,
                  (m.audioHash + m.fileHash).allSatisfy(\.isHexDigit), (-120...100).contains(m.peak),
                  (-120...100).contains(m.lufs), (0...32).contains(m.usedBits), m.clipped >= 0,
                  (0...m.clipped / 3).contains(m.plateaus ?? 0),
                  m.energy.allSatisfy({ (-700...200).contains($0.key) && (0...1e12).contains($0.value) }) else { return false }
        }
        return true
    }
}
