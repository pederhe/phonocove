#if DEBUG
import Cocoa

extension Player {
    func checkDiscovery() throws {
        typealias Object = MusicRPC.Object
        var songs = (0..<24).map { n -> Track in
            var t = Track(path: "/Mock/\(n).flac", title: n == 1 ? "Live" : "Song \(n)",
                          artist: "Blue", album: "Evening", format: "FLAC", rate: 44100, bits: 16,
                          duration: 60, start: 15, number: n + 1)
            t.stamp = "test-\(n)"
            return t
        }
        let index = TrackLookup(songs, 1)
        var state = Settings()
        precondition(state.shelf.capture(songs))
        state.liked.insert(songs[0].id)
        state.shelf.ratings[songs[1].id] = 4
        state.shelf.edits[songs[0].id] = ["genre":"Manual"]
        let ids = (0..<3).map(index.temporaryID)
        func request(_ name: String, _ args: Object) -> MusicRPC.Request {
            MusicRPC.Request(try! JSONSerialization.data(withJSONObject: ["name": name, "arguments": args]))!
        }
        func read(_ name: String, _ args: Object = [:]) -> Object {
            let query = DiscoveryQuery(index: index, state: state, missing: [], offline: ["/Mock"])
            return try! query.read(request(name, args))
        }
        func rows(_ result: Object) -> [Object] { result["items"] as! [Object] }
        func write(_ name: String, _ args: Object) -> Object? {
            try? DiscoveryQuery.apply(request(name, args), index: index, state: &state)
        }
        let stats = read("get_library_stats")
        precondition(stats["tracks"] as? Int == 24 && stats["albums"] as? Int == 1)
        precondition(rows(read("get_library_changes", ["since": stats["asOf"]!])).isEmpty)
        precondition(rows(read("get_artist_details", ["artist": "Blue", "offset": 20])).count == 4)
        precondition(rows(read("get_favorites")).count == 2)
        let file = rows(read("get_track_files", ["ids": ids]))[0]
        precondition(file["path"] as? String == songs[0].path && file["startSeconds"] as? Double == 15 &&
                     file["offline"] as? Bool == true)
        precondition(read("list_unanalyzed_tracks")["nextOffset"] as? Int == 20)
        let sample: Object = ["source":"Fixture","version":"1","bpm":78,"energy":0.32,"moods":["Calm"]]
        let targets = ids.map { ["id": $0, "features": sample] as Object }
        let bad = sample.merging(["energy": 1.1]) { _, b in b }
        precondition(write("set_music_features", ["items": [targets[0], ["id": ids[1], "features": bad]]]) == nil)
        precondition(state.shelf.analysis(songs[0]) == nil)
        precondition(write("set_music_features", ["items": [targets[0], targets[0]]]) == nil)
        let other = TrackLookup(songs, 1)
        precondition(other.resolve(ids[0]) == nil)
        precondition(write("save_playlist", ["name":"Old","ids":[other.temporaryID(0)]]) == nil)
        let filter: Object = ["maxBPM":89, "maxEnergy":0.4, "moods":["Airy","calm"]]
        let rule: Object = ["features":filter, "filters":["exclude":"Live"], "albumActivity":"unopened"]
        precondition(rows(read("preview_category", ["rule":rule])).isEmpty)
        precondition(write("set_music_features", ["items": targets])?["saved"] as? Int == 3)
        precondition(state.shelf.edits[songs[0].id]?["genre"] == "Manual")
        precondition((rows(read("get_audio_features_batch", ["ids":ids]))[0]["features"] as? Object)?["bpm"] as? Double == 78)
        precondition(rows(read("list_unanalyzed_tracks")).first?["number"] as? Int == 4)
        precondition(rows(read("preview_category", ["rule":rule])).count == 2)
        precondition(write("save_category", ["name":"Test", "rule":["features":["maxBMP":89]]]) == nil)
        precondition(write("save_category", ["name":"Test", "rule":["features":["minEnergy":0.7,"maxEnergy":0.5]]]) == nil)
        let category = write("save_category", ["name":"Test","rule":rule])!
        precondition(write("save_category", ["name":"Test","rule":rule]) == nil)
        let categoryID = category["id"]!
        precondition(write("save_category", ["name":"Night","rule":rule,"id":categoryID]) != nil)
        precondition(rows(read("list_categories")).count == 1)
        precondition(rows(read("list_categories", ["id":categoryID])).count == 2)
        let saved = state.browsing.saved[0]
        let criteria = saved.rule.features!
        precondition(FeatureEditor(criteria).result() == criteria)
        precondition(CategoryEditor(saved) { [] }.result() == saved)
        precondition(write("save_playlist", ["name":"Week","ids":ids]) != nil)
        precondition(write("save_playlist", ["name":"Week","ids":ids]) == nil)
        precondition(write("save_playlist", ["name":"Week","ids":ids,"mode":"append"])?["storedIDs"] as? Int == 3)
        precondition(write("save_playlist", ["name":"Auto","rule":rule]) != nil)
        precondition(rows(read("list_playlists", ["name":"Auto"])).count == 2)
        state.playCounts = [songs[0].id:2]
        precondition(rows(read("list_playlists", ["name":"Auto"])).isEmpty)
        precondition(rows(read("list_playlists", ["name":"Week"]))[0]["plays"] as? Int == 2)
        precondition(rows(read("get_listening_stats", ["ids":ids]))[1]["rating"] as? Int == 4)
        precondition(rows(read("list_categories", ["id":categoryID])).isEmpty)
        let location = homeDir.appendingPathComponent("Discovery.json")
        try RecordStore(location).write(state, revision: 1)
        var restored = try RecordStore(location).read()
        precondition(restored.shelf.valid && restored.shelf.analysis(songs[0])?.bpm == 78)
        precondition(restored.browsing.saved == [saved] && restored.lists.count == 2)
        songs[0].stamp = "replacement"
        precondition(restored.shelf.analysis(songs[0]) == nil)
        precondition(restored.shelf.capture(songs) && restored.shelf.known[songs[0].id]?.features == nil)
        precondition(restored.shelf.analysis(songs[1])?.bpm == 78)
        songs[1].start += 1
        precondition(restored.shelf.analysis(songs[1]) == nil && restored.shelf.capture(songs))
        precondition(restored.shelf.known[songs[1].id]?.features == nil)
        print("Discovery MCP, feature validation, dynamic filters, listening review and registry round trip passed")
    }
}
#endif
