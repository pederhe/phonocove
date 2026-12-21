import Foundation

extension TrackLookup {
    func temporaryID(_ row: Int) -> String { "\(snapshotID).\(row)" }

    func resolve(_ id: String) -> Track? {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == snapshotID, let row = Int(parts[1]), entries.indices.contains(row),
              temporaryID(row) == id else { return nil }
        return entries[row]
    }
}

// Reading, classifying and JSON encoding run on the bridge queue, using one
// immutable player snapshot. No decoder, network access or directory walk.
struct DiscoveryQuery {
    typealias Object = MusicRPC.Object
    let index: TrackLookup
    let state: Settings
    let missing: Set<String>
    let offline: Set<String>
    var now = Date().timeIntervalSince1970

    enum Failure: String, Error {
        case invalid = "invalid_arguments", stale = "stale_id", conflict
        case providerRequired = "provider_required", providerChanged = "provider_changed"
        case busy, loading, empty = "empty_library", limit = "station_limit", unknownJob = "unknown_job"
    }
    static func object<T: Encodable>(_ value: T) throws -> Object {
        let result = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        guard let object = result as? Object else { throw Failure.invalid }
        return object
    }

    static func decode<T: Decodable>(_ type: T.Type, _ object: Object) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    // Callers can omit default values without depending on the on-disk format.
    static func rule(_ input: Object) throws -> SmartRule {
        var fields = try object(SmartRule())
        fields.merge(input) { _, new in new }
        if let filters = input["filters"] as? Object {
            fields["filters"] = try object(SmartFilters()).merging(filters) { _, new in new }
        }
        let rule = try decode(SmartRule.self, fields)
        guard rule.valid else { throw Failure.invalid }
        return rule
    }

    static func category(_ args: Object) throws -> SavedCategory {
        let title = (args["name"] as? String ?? "Preview").trimmingCharacters(in: .whitespacesAndNewlines)
        var item = SavedCategory(name: title)
        if let id = args["id"] as? String {
            guard let uuid = UUID(uuidString: id) else { throw Failure.invalid }
            item.id = uuid
        }
        item.rule = try rule(args["rule"] as? Object ?? [:])
        item.folders = args["folders"] as? [String] ?? []
        item.region = args["region"] as? String ?? ""
        item.composer = args["composer"] as? String ?? ""
        if let gaps = args["gaps"] as? String, let value = SavedCategory.Gaps(rawValue: gaps) { item.gaps = value }
        guard item.valid else { throw Failure.invalid }
        return item
    }

    static func response(_ work: () throws -> Object) -> Data? {
        do { return try JSONSerialization.data(withJSONObject: work()) }
        catch let error as Failure { return try? JSONSerialization.data(withJSONObject: ["error": error.rawValue]) }
        catch { return Data(#"{"error":"invalid_arguments"}"#.utf8) }
    }

    private func page(_ count: Int, _ offset: Int, _ row: (Int) throws -> Object?) throws -> Object {
        guard (0...count).contains(offset) else { throw Failure.invalid }
        var cursor = offset, items = [Object]()
        while cursor < min(count, offset + 1024), items.count < 20 {
            if let item = try row(cursor) { items.append(item) }
            cursor += 1
        }
        var result: Object = ["items": items, "snapshot": index.snapshotID]
        if cursor < count { result["nextOffset"] = cursor }
        return result
    }

    private func track(_ t: Track) -> Object {
        var row: Object = ["title": t.title, "artist": t.artist, "album": t.album, "albumArtist": t.albumArtist,
                           "disc": t.disc, "number": t.number, "year": t.year, "genre": t.field("genre")]
        if let i = index.locations[t.id] { row["id"] = index.temporaryID(i) }
        if let a = state.collection?.known[t.id] { row["recording"] = a.uuid.uuidString }
        return row
    }

    private func listening(_ t: Track) -> Object {
        let shelf = state.shelf
        var row = track(t)
        row["plays"] = state.playCounts?[t.id] ?? 0
        row["lastPlayed"] = shelf.events[t.id]?.last
        row["liked"] = state.liked.contains(t.id)
        row["favoriteAlbum"] = shelf.favorites.contains(t.albumID)
        row["rating"] = shelf.ratings[t.id]
        row["albumRating"] = shelf.albumRatings[t.albumID]
        return row
    }

    private func matches(_ item: SavedCategory, offset: Int) throws -> Object {
        let tracks = item.select(index, state: state, missing: missing)
        var result = try page(tracks.count, offset) { listening(tracks[$0]) }
        result["tracks"] = tracks.count
        result["albums"] = Album.organize(tracks, rules: state.organization ?? AlbumRules()).count
        return result
    }

    func read(_ request: MusicRPC.Request) throws -> Object {
        guard DiscoveryProtocol.accepts(request) else { throw Failure.invalid }
        let args = request.arguments, offset = args["offset"] as? Int ?? 0
        let tracks = index.entries, shelf = state.shelf
        let selected = try (args["ids"] as? [String])?.map { id -> Track in
            guard let t = index.resolve(id) else { throw Failure.stale }
            return t
        }
        switch request.name {
        case "get_library_stats":
            let albums = Album.organize(tracks, rules: state.organization ?? AlbumRules())
            return ["tracks": tracks.count, "artists": index.artists.people.count, "albums": albums.count,
                    "editions": albums.reduce(0) { $0 + $1.versions.count }, "snapshot": index.snapshotID,
                    "analyzed": tracks.lazy.filter { shelf.analysis($0) != nil }.count, "asOf": now]
        case "get_track_files", "get_audio_features_batch":
            guard let selected else { throw Failure.invalid }
            return ["items": try selected.map { t -> Object in
                var row = track(t)
                row["durationSeconds"] = t.duration
                if request.name == "get_track_files" {
                    row["path"] = t.path
                    row["startSeconds"] = t.start
                    row["offline"] = offline.contains { CategoryScope.includes(t.path, under: $0) }
                } else {
                    row["sampleRate"] = t.rate
                    row["bits"] = t.bits
                    row["format"] = t.format
                    if let m = shelf.measurements[t.id], m.stamp == t.stamp {
                        row["lufs"] = m.lufs
                        row["peak"] = m.peak
                        row["crest"] = m.crest
                        row["clipped"] = m.clipped
                        row["usedBits"] = m.usedBits
                        row["highBand"] = m.highBand
                        row["audioHash"] = m.audioHash
                        row["fileHash"] = m.fileHash
                    }
                    if let f = shelf.analysis(t) { row["features"] = try Self.object(f) }
                }
                return row
            }]
        case "get_listening_stats":
            let list = selected ?? tracks
            return try page(list.count, offset) { listening(list[$0]) }
        case "get_favorites":
            return try page(tracks.count, offset) { i in
                let t = tracks[i]
                guard state.liked.contains(t.id) || shelf.favorites.contains(t.albumID) ||
                        shelf.ratings[t.id] != nil || shelf.albumRatings[t.albumID] != nil else { return nil }
                return listening(t)
            }
        case "get_library_changes":
            let since = args["since"] as? Double ?? 0
            guard since >= 0 else { throw Failure.invalid }
            return try page(tracks.count, offset) { i in
                let t = tracks[i], a = shelf.known[t.id]
                let date = a?.changed ?? a?.registered ?? t.added
                guard date >= since else { return nil }
                var item = track(t)
                item["changed"] = date
                return item
            }
        case "list_unanalyzed_tracks":
            return try page(tracks.count, offset) { i in
                shelf.analysis(tracks[i]) == nil ? track(tracks[i]) : nil
            }
        case "get_artist_details":
            guard let artist = args["artist"] as? String, !artist.isEmpty else { throw Failure.invalid }
            let people = index.artists.people.values.filter { p in
                ([p.name] + p.aliases + p.originals).contains { $0.localizedCaseInsensitiveCompare(artist) == .orderedSame }
            }
            let keys = Set(people.map(\.id))
            var result = try page(tracks.count, offset) { i in
                let t = tracks[i]
                let ids = index.artists.ids(t.artist, albumID: t.albumID) + index.artists.ids(t.albumArtist, albumID: t.albumID)
                return keys.isDisjoint(with: ids) ? nil : listening(t)
            }
            result["artists"] = people.prefix(20).map { ["name": $0.name, "aliases": Array($0.aliases.prefix(20))] as Object }
            return result
        case "preview_category":
            return try matches(Self.category(args), offset: offset)
        case "list_categories":
            let list = state.browsing.saved
            if let id = args["id"] as? String {
                guard let item = list.first(where: { $0.id.uuidString == id }) else { throw Failure.stale }
                var output = try matches(item, offset: offset)
                output["category"] = try Self.object(item)
                return output
            }
            return try page(list.count, offset) { ["name": list[$0].name, "id": list[$0].id.uuidString] }
        case "list_playlists":
            if let name = args["name"] as? String {
                guard let list = state.lists.first(where: { $0.name == name }) else { throw Failure.stale }
                if let rule = list.rule {
                    let songs = rule.select(index, liked: state.liked, state: state)
                    var result = try page(songs.count, offset) { listening(songs[$0]) }
                    result["rule"] = try Self.object(rule)
                    result["tracks"] = songs.count
                    return result
                }
                var result = try page(list.ids.count, offset) { i in
                    guard let song = index[list.ids[i]] else { return ["unavailable": true] }
                    return listening(song)
                }
                result["tracks"] = list.ids.count
                return result
            }
            return try page(state.lists.count, offset) { i in
                let list = state.lists[i]
                return ["name": list.name, "smart": list.rule != nil]
            }
        default: throw Failure.invalid
        }
    }

    // Only bounded, validated mutations run on the main thread. Never accept
    // file paths as track identifiers or mutate an audio file.
    static func apply(_ request: MusicRPC.Request, index: TrackLookup, state: inout Settings) throws -> Object {
        guard DiscoveryProtocol.accepts(request) else { throw Failure.invalid }
        let args = request.arguments
        switch request.name {
        case "save_category":
            let item = try category(args)
            let existing = state.browsing.saved.firstIndex { $0.id == item.id }
            if args["id"] != nil && existing == nil { throw Failure.stale }
            guard !state.browsing.saved.contains(where: {
                $0.id != item.id && $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame
            }) else { throw Failure.conflict }
            if let existing { state.browsing.saved[existing] = item }
            else {
                guard state.browsing.saved.count < 10000 else { throw Failure.invalid }
                state.browsing.saved.append(item)
            }
            state.browsing.positions[CategoryScope.custom(item).key] = nil
            return ["id": item.id.uuidString, "name": item.name]
        case "save_playlist":
            guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, (args["ids"] != nil) != (args["rule"] != nil) else { throw Failure.invalid }
            let mode = args["mode"] as? String ?? "create"
            let existing = state.lists.firstIndex { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
            guard (existing == nil) == (mode == "create") else { throw Failure.conflict }
            var list = ListInfo(name: name)
            if let rule = args["rule"] as? Object {
                guard mode != "append" else { throw Failure.invalid }
                list.rule = try self.rule(rule)
            } else if let ids = args["ids"] as? [String] {
                let tracks = try ids.map { id -> String in
                    guard let t = index.resolve(id) else { throw Failure.stale }
                    return t.id
                }
                if mode == "append", let existing {
                    guard state.lists[existing].rule == nil else { throw Failure.conflict }
                    list.ids = state.lists[existing].ids
                }
                var seen = Set(list.ids)
                list.ids += tracks.filter { seen.insert($0).inserted }
                guard list.ids.count <= 100000 else { throw Failure.invalid }
            }
            if let existing { state.lists[existing] = list }
            else {
                guard state.lists.count < 10000 else { throw Failure.invalid }
                state.lists.append(list)
            }
            return ["name": name, "smart": list.rule != nil, "storedIDs": list.ids.count]
        case "set_music_features":
            guard let items = args["items"] as? [Object] else { throw Failure.invalid }
            var pending = [String: MusicFeatures]()
            for item in items {
                guard let id = item["id"] as? String, let t = index.resolve(id),
                      let stamp = t.stamp, let anchor = state.collection?.known[t.id],
                      anchor.stamp == stamp, anchor.seconds == t.duration,
                      (anchor.segmentStart ?? 0) == t.start, anchor.missingSince == nil else { throw Failure.stale }
                guard pending[t.id] == nil, let input = item["features"] as? Object else { throw Failure.invalid }
                let features = try decode(MusicFeatures.self, input)
                guard features.valid else { throw Failure.invalid }
                pending[t.id] = features
            }
            for (id, features) in pending { state.shelf.known[id]?.features = features }
            return ["saved": pending.count]
        default: throw Failure.invalid
        }
    }
}

extension Player {
    func discoveryWork(_ request: MusicRPC.Request) -> () -> Data? {
        if DiscoveryProtocol.recommendations.contains(request.name) {
            let reply = DiscoveryQuery.response { try recommendationQuery(request) }
            return { reply }
        }
        let index = catalog.byID
        if DiscoveryProtocol.writes.contains(request.name) {
            let reply = DiscoveryQuery.response {
                guard !library.scanning, index.revision == revision, !pendingRestore else { throw DiscoveryQuery.Failure.stale }
                let result = try DiscoveryQuery.apply(request, index: index, state: &prefs)
                if request.name == "set_music_features" { registryRevision &+= 1 }
                if request.name == "save_category", let scope = shelfRequest.category, scope.kind == .custom,
                   let item = prefs.browsing.saved.first(where: { $0.id.uuidString == scope.value }) {
                    shelfRequest.category = .custom(item)
                }
                save()
                if inCustomShelf || section >= playlistStart { recompute() }
                if request.name == "save_playlist" { layout(); redraw() }
                return result
            }
            return { reply }
        }
        let query = DiscoveryQuery(index: index, state: prefs, missing: shelfRequest.missingCovers, offline: library.offline)
        return { DiscoveryQuery.response { try query.read(request) } }
    }
}
