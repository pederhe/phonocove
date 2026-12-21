import Foundation

// One opt-in for the local agent workflow. Existing read-only clients never
// acquire file locations or permission to change the library on upgrade.
enum DiscoveryProtocol {
    typealias Object = MusicRPC.Object
    static let generation: Set<String> = ["start_ai_recommendations", "create_station"]
    static let recommendations = generation.union(["get_recommendations", "list_stations"])
    static let writes = generation.union(["save_category", "save_playlist", "set_music_features"])
    static let names = Set(tools.compactMap { $0["name"] as? String })
    static let tools: [Object] = {
        func object(_ fields: Object, _ required: [String] = []) -> Object {
            ["type": "object", "properties": fields, "required": required, "additionalProperties": false]
        }
        func array(_ item: Object, _ max: Int) -> Object {
            ["type": "array", "items": item, "minItems": 1, "maxItems": max]
        }
        func string(_ max: Int) -> Object { ["type": "string", "maxLength": max] }
        func choice(_ options: [String]) -> Object { ["type": "string", "enum": options] }
        func tool(_ name: String, _ description: String, _ fields: Object = [:], _ required: [String] = []) -> Object {
            ["name": name, "description": description, "inputSchema": object(fields, required),
             "annotations": ["readOnlyHint": !writes.contains(name), "destructiveHint": writes.contains(name),
                             "openWorldHint": generation.contains(name)]]
        }
        let flag: Object = ["type": "boolean"], number: Object = ["type": "number"]
        let integer: Object = ["type": "integer"]
        let offset: Object = ["type": "integer", "minimum": 0]
        let id = string(64), ids = array(id, 50), label = string(80), text = string(200)
        let page: Object = ["offset": offset]
        let term = object(["field": choice(["title","album","artist","composer","genre","language","country","tags"]),
                           "value": text], ["field", "value"])
        let group = object(["mode": choice(["all","any","none"]), "terms": array(term, 12)], ["mode","terms"])
        let tags = array(label, 16)
        let facets: Object = ["moods": tags, "instruments": tags, "styles": tags, "scenes": tags, "key": label]
        var filter = facets
        for key in ["minBPM","maxBPM","minEnergy","maxEnergy","minInstrumentalness","maxInstrumentalness"] {
            filter[key] = number
        }
        var analysis = facets
        for key in ["bpm","energy","instrumentalness"] { analysis[key] = number }
        analysis["source"] = label
        analysis["version"] = label
        let feature = object(["id": id, "features": object(analysis, ["source","version"])], ["id","features"])
        let filters: Object = ["any": flag, "favoriteAlbum": flag, "never": flag, "exclude": text,
            "tag": text, "genre": text, "language": text, "rating": integer, "albumRating": integer,
            "since": integer, "until": integer, "plays": integer, "lastDays": integer, "sort": integer, "limit": integer]
        let rule = object(["quality": string(20), "text": text, "liked": flag, "days": integer, "decade": integer,
                           "filters": object(filters), "albumActivity": choice(["unopened","partial","covered","forgotten"]),
                           "groups": array(group, 8), "features": object(filter)])
        let category: Object = ["rule": rule, "region": text, "composer": text,
                                "gaps": choice(["none","artwork","year","either"]), "folders": array(string(4096), 256)]
        var preview = category
        preview["offset"] = offset
        var save = category
        save["name"] = label
        save["id"] = id
        let generationOptions = ["provider": choice(["codex", "agy", "claude"]), "scope": choice(["albums", "tracks"])]
        var station = generationOptions
        station["request"] = ["type": "string", "minLength": 1, "maxLength": 200]
        station["anchorId"] = id
        station["replaceId"] = id
        return [
            tool("get_recommendations", "Read configured provider, busy flag, cached AI picks and latest agent job. Pass jobId to poll that job and read its result. Never starts AI.", ["jobId": id]),
            tool("start_ai_recommendations", "Start new For You picks using the configured provider. Sends music and listening context, may consume quota and replaces cached picks on success. Only on explicit request. Defaults to albums. Poll get_recommendations.",
                 generationOptions, ["provider"]),
            tool("list_stations", "List saved personal stations and local ideas, or pass id for one station's cached picks. Never starts AI.", ["id": id]),
            tool("create_station", "Start a personal station using the configured provider. Sends request, music and listening context and may consume quota. Only on explicit request. Defaults to albums. Optional anchorId is a current track ID. Only refresh an existing request with its replaceId. Poll get_recommendations.",
                 station, ["provider", "request"]),
            tool("get_library_stats", "Counts of indexed songs, album families, editions and artists. Includes snapshot time."),
            tool("get_artist_details", "Exact artist credit or alias. Returns matching indexed tracks.", ["artist": text, "offset": offset], ["artist"]),
            tool("get_track_files", "Local paths, offsets and duration for current track IDs. Never upload files.", ["ids": ids], ["ids"]),
            tool("get_library_changes", "Added or changed sources and tag edits since Unix seconds. Refresh after index changes.", ["since": number, "offset": offset]),
            tool("get_listening_stats", "Track plays, ratings and last known play. Optionally restrict to current track IDs.", ["ids": ids, "offset": offset]),
            tool("get_favorites", "Liked tracks, favorite albums and ratings.", page),
            tool("list_categories", "Saved categories. Pass id to read a definition and its current tracks.", ["id": id, "offset": offset]),
            tool("preview_category", "Preview a rule without saving. Album activity and groups always constrain the track matches.", preview),
            tool("save_category", "Create, or replace an existing category by id with a full definition. Does not change music files.", save, ["name","rule"]),
            tool("list_playlists", "List playlists or pass name to page through tracks in playback order.", ["name": label, "offset": offset]),
            tool("save_playlist", "Create a list from ids OR rule. Explicit mode required to replace or append to an existing name.",
                 ["name": label, "mode": choice(["create","replace","append"]), "ids": array(id, 120), "rule": rule], ["name"]),
            tool("get_audio_features_batch", "Read technical measurements and optional agent features for current IDs.", ["ids": ids], ["ids"]),
            tool("list_unanalyzed_tracks", "Tracks missing valid agent features. Technical measurements are independent.", page),
            tool("set_music_features", "Replace per-track agent features atomically. Include source and version. BPM 0–500 (exclusive zero), energy and instrumentalness 0–1.",
                 ["items": array(feature, 25)], ["items"])
        ]
    }()

    // Validate the same closed schemas that clients discover. Reject e.g.
    // misspelled filters rather than silently saving a broader selection.
    static func accepts(_ request: MusicRPC.Request) -> Bool {
        guard let tool = tools.first(where: { $0["name"] as? String == request.name }),
              let schema = tool["inputSchema"] as? Object else { return false }
        return matches(request.arguments, schema)
    }

    private static func matches(_ value: Any, _ schema: Object) -> Bool {
        switch schema["type"] as? String {
        case "object":
            guard let input = value as? Object, let fields = schema["properties"] as? Object,
                  let keys = schema["required"] as? [String], keys.allSatisfy({ input[$0] != nil }) else { return false }
            return input.allSatisfy { key, v in
                guard let field = fields[key] as? Object else { return false }
                return matches(v, field)
            }
        case "array":
            guard let values = value as? [Any], let item = schema["items"] as? Object,
                  let max = schema["maxItems"] as? Int, (1...max).contains(values.count) else { return false }
            return values.allSatisfy { matches($0, item) }
        case "string":
            guard let text = value as? String, !text.utf8.contains(0) else { return false }
            if let options = schema["enum"] as? [String] { return options.contains(text) }
            return text.count >= (schema["minLength"] as? Int ?? 0) && text.count <= (schema["maxLength"] as? Int ?? 0)
        case "number", "integer", "boolean":
            guard let n = value as? NSNumber else { return false }
            let boolean = CFGetTypeID(n) == CFBooleanGetTypeID()
            if schema["type"] as? String == "boolean" { return boolean }
            guard !boolean, n.doubleValue.isFinite else { return false }
            if schema["type"] as? String == "integer", value as? Int == nil { return false }
            return n.doubleValue >= ((schema["minimum"] as? NSNumber)?.doubleValue ?? -.greatestFiniteMagnitude)
        default: return false
        }
    }
}
