import Foundation

// Resolve the entire family before applying any track or folder filters.
// A complete edition counts once, including all of its discs. Playing parts
// of two different editions never fabricates a complete edition.
enum AlbumActivity: String, Codable, CaseIterable {
    case unopened, partial, covered, forgotten
    var label: String {
        switch self {
        case .unopened: return L("activity.unopened")
        case .partial: return L("activity.partial")
        case .covered: return L("activity.covered")
        case .forgotten: return L("activity.forgotten")
        }
    }

    func members(_ albums: [Album], state: Settings, now: Double) -> Set<String> {
        var members = Set<String>()
        for album in albums {
            var heard = false, complete = false, unknownDate = false, latest = 0.0
            for edition in album.versions {
                var count = 0
                for track in edition.songs {
                    let last = state.collection?.events[track.id]?.last ?? 0
                    guard last > 0 || (state.playCounts?[track.id] ?? 0) > 0 else { continue }
                    count += 1
                    heard = true
                    if last <= 0 { unknownDate = true }
                    latest = max(latest, last)
                }
                if count > 0 && count == edition.songs.count { complete = true }
            }
            switch self {
            case .unopened: guard !heard else { continue }
            case .partial: guard heard && !complete else { continue }
            case .covered: guard complete else { continue }
            case .forgotten: guard heard && !unknownDate && latest < now - 90 * 86400 else { continue }
            }
            for edition in album.versions { members.formUnion(edition.songs.map(\.id)) }
        }
        return members
    }
}

// Independent groups are intersected with the existing rule. A group can
// require every condition, one alternative, or exclude all matches.
struct MatchGroup: Codable, Equatable {
    enum Mode: String, Codable { case all, any, none }
    struct Term: Codable, Equatable {
        enum Field: String, Codable, CaseIterable {
            case title, artist, album, composer, genre, language, country, tags
            var label: String {
                switch self {
                case .title: return L("field.song")
                case .artist: return L("field.artist")
                case .album: return L("field.album")
                case .composer: return L("collection.composer")
                case .genre: return L("collection.genre")
                case .language: return L("collection.language")
                case .country: return L("collection.region")
                case .tags: return L("collection.tags")
                }
            }
        }
        var field: Field
        var value: String
        func matches(_ track: Track) -> Bool {
            if field == .tags {
                return CategoryKind.tags.values(track).contains { $0.localizedCaseInsensitiveCompare(value) == .orderedSame }
            }
            return track.field(field.rawValue).localizedCaseInsensitiveContains(value)
        }
    }
    var mode: Mode
    var terms: [Term]
    var valid: Bool {
        (1...12).contains(terms.count) && terms.allSatisfy {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                $0.value.utf8.count <= 200 && !$0.value.utf8.contains(0)
        }
    }
    func matches(_ track: Track) -> Bool {
        switch mode {
        case .all: return terms.allSatisfy { $0.matches(track) }
        case .any: return terms.contains { $0.matches(track) }
        case .none: return !terms.contains { $0.matches(track) }
        }
    }
}

private func goodLabel(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 80 &&
        value.rangeOfCharacter(from: .controlCharacters) == nil
}

private func goodLabels(_ labels: [String]?) -> Bool {
    guard let labels else { return true }
    return (1...16).contains(labels.count) && labels.allSatisfy {
        goodLabel($0) && !$0.contains(";") && !$0.contains("；") && $0 == $0.trimmingCharacters(in: .whitespaces)
    }
}

// Derived data lives with the recording's identity and file stamp, separate
// from manual edits and the meter. A missing value never means zero.
// Immutable reference keeps an unanalyzed track's registry entry small.
final class MusicFeatures: Codable {
    let source: String, version: String
    let bpm: Double?, energy: Double?, instrumentalness: Double?
    let key: String?
    let moods: [String]?, instruments: [String]?, styles: [String]?, scenes: [String]?

    var valid: Bool {
        let labels = [moods, instruments, styles, scenes]
        guard goodLabel(source), goodLabel(version), key.map(goodLabel) ?? true, labels.allSatisfy(goodLabels),
              bpm.map({ $0 > 0 && $0 <= 500 }) ?? true, energy.map({ (0...1).contains($0) }) ?? true,
              instrumentalness.map({ (0...1).contains($0) }) ?? true else { return false }
        return bpm != nil || energy != nil || instrumentalness != nil || key != nil || labels.contains { $0 != nil }
    }
}

extension RecordShelf {
    func analysis(_ t: Track) -> MusicFeatures? {
        guard let anchor = known[t.id], let stamp = t.stamp, anchor.stamp == stamp, anchor.seconds == t.duration,
              (anchor.segmentStart ?? 0) == t.start, anchor.missingSince == nil else { return nil }
        return anchor.features
    }
}

struct FeatureFilter: Codable, Equatable {
    var minBPM: Double?, maxBPM: Double?
    var minEnergy: Double?, maxEnergy: Double?
    var minInstrumentalness: Double?, maxInstrumentalness: Double?
    var key: String?
    var moods: [String]?, instruments: [String]?, styles: [String]?, scenes: [String]?

    var valid: Bool {
        func bounds(_ low: Double?, _ high: Double?, _ limit: Double) -> Bool {
            let a = low ?? 0, b = high ?? limit
            return a >= 0 && b <= limit && a <= b
        }
        return self != FeatureFilter() && bounds(minBPM, maxBPM, 500) &&
            bounds(minEnergy, maxEnergy, 1) && bounds(minInstrumentalness, maxInstrumentalness, 1) &&
            (key.map(goodLabel) ?? true) && [moods,instruments,styles,scenes].allSatisfy(goodLabels)
    }

    func matches(_ input: MusicFeatures?) -> Bool {
        guard let input else { return false }
        func within(_ value: Double?, _ low: Double?, _ high: Double?) -> Bool {
            guard let value else { return low == nil && high == nil }
            return value >= (low ?? 0) && value <= (high ?? .greatestFiniteMagnitude)
        }
        func contains(_ labels: [String]?, _ required: [String]?) -> Bool {
            guard let required else { return true }
            return required.contains { term in
                labels?.contains { $0.localizedCaseInsensitiveCompare(term) == .orderedSame } == true
            }
        }
        if let key, input.key?.caseInsensitiveCompare(key) != .orderedSame { return false }
        return within(input.bpm, minBPM, maxBPM) && within(input.energy, minEnergy, maxEnergy) &&
            within(input.instrumentalness, minInstrumentalness, maxInstrumentalness) &&
            contains(input.moods, moods) && contains(input.instruments, instruments) &&
            contains(input.styles, styles) && contains(input.scenes, scenes)
    }
}
