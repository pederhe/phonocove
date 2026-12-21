#if DEBUG
import Foundation

extension Player {
    @MainActor func verifyAgentRecommendations(_ session: MusicBridge.Key, id: String) async {
        typealias Object = MusicRPC.Object
        func call(_ name: String, _ arguments: Object = [:], error: String? = nil, line: Int = #line) async -> Object {
            let query = try! JSONSerialization.data(withJSONObject: ["name": name, "arguments": arguments])
            let bytes = await Task.detached { MusicBridge.query(session, query) }.value!
            let reply = try! JSONSerialization.jsonObject(with: bytes) as! Object
            precondition((reply["error"] as? String) == error, "Unexpected MCP result at \(line)")
            precondition(!String(decoding: bytes, as: UTF8.self).contains(homeDir.path))
            return reply
        }
        func finish(_ job: Object, _ status: String) async -> Object {
            for _ in 0..<500 {
                let state = await call("get_recommendations", ["jobId": job["jobId"]!])
                if state["status"] as? String == status { return state }
                precondition(state["status"] as? String == "running")
                try! await Task.sleep(nanoseconds: 20_000_000)
            }
            fatalError("Timed out waiting for \(status)")
        }
        let original = music.invoke, cache = music.cache, queue = prefs.queue, before = now?.id
        let access = mcp.selection
        defer {
            chooseMusicProvider(nil)
            music.invoke = original
            music.cache = cache
            music.lastAgentJob = nil
            storeMusicCache()
        }
        let generate = "start_ai_recommendations", create = "create_station"
        let options = ["provider": "codex"]
        let request = "雨后，安静的钢琴"
        let station = ["provider": "codex", "request": request, "anchorId": id, "scope": "tracks"]
        let initial = await call("get_recommendations")
        precondition(initial["provider"] == nil && music.task == nil)
        _ = await call(generate, options, error: "provider_required")
        chooseMusicProvider(.codex)
        music.invoke = { _, _, _ in fatalError("Unexpected provider invocation") }
        _ = await call(generate, ["provider": "agy"], error: "provider_changed")
        _ = await call(create, ["provider": "codex", "request": "   "], error: "invalid_arguments")
        _ = await call(create, ["provider": "codex", "request": "/private/test"], error: "invalid_arguments")
        _ = await call(create, ["provider": "codex", "request": request, "anchorId": "old"], error: "stale_id")
        let previous = music.cache.daily?.created
        let gate = DispatchSemaphore(value: 0)
        music.invoke = { _, provider, prompt in
            precondition(provider == .codex && prompt.contains("stationIdeas") && !prompt.contains(homeDir.path))
            precondition(gate.wait(timeout: .now() + 10) == .success)
            return Data(#"{"picks":[{"id":1,"reason":"first"}],"stationIdeas":[{"text":"Evening","anchor":1}]}"#.utf8)
        }
        let job = await call(generate, options)
        precondition(job["status"] as? String == "running" && music.task?.scope == .albums)
        _ = await call(create, station, error: "busy")
        let inProgress = await call("get_recommendations")
        precondition(inProgress["busy"] as? Bool == true && music.cache.daily?.created == previous)
        gate.signal()
        let done = await finish(job, "succeeded")
        let picks = (done["result"] as! Object)["items"] as! [Object]
        precondition(picks.first?["reason"] as? String == "first" && music.cache.daily?.created != previous)
        let listing = await call("list_stations")
        let idea = (listing["ideas"] as! [Object]).first!
        precondition(idea["request"] as? String == "Evening" && idea["anchorId"] != nil)
        music.invoke = { _, _, prompt in
            precondition(prompt.contains(request) && !prompt.contains("stationIdeas") && !prompt.contains(id))
            return Data(#"{"picks":[{"id":1,"reason":"anchored"}]}"#.utf8)
        }
        let started = await call(create, station)
        _ = await call("get_recommendations", ["jobId": job["jobId"]!], error: "unknown_job")
        let saved = await finish(started, "succeeded")
        let stationID = saved["stationId"] as! String
        let detail = await call("list_stations", ["id": stationID])
        let items = (detail["result"] as! Object)["items"] as! [Object]
        precondition(detail["request"] as? String == request && items[0]["ids"] as? [String] == [id])
        let count = music.cache.stations!.count
        _ = await call(create, station, error: "conflict")
        var refresh = station
        refresh["replaceId"] = "expired"
        _ = await call(create, refresh, error: "stale_id")
        refresh["replaceId"] = stationID
        music.invoke = { _, _, _ in throw MusicCLI.Failure.timeout }
        let failing = await call(create, refresh)
        let failure = await finish(failing, "failed")
        precondition(failure["problem"] as? String == "timeout" && failure["result"] == nil)
        _ = await call("list_stations", ["id": stationID])
        music.invoke = { _, _, _ in Data(#"{"picks":[{"id":1,"reason":"updated"}]}"#.utf8) }
        let retry = await call(create, refresh)
        let updated = await finish(retry, "succeeded")
        precondition(updated["stationId"] as? String != stationID && music.cache.stations?.count == count)
        _ = await call("list_stations", ["id": stationID], error: "stale_id")
        let valid = music.cache.stations!
        while music.cache.stations!.count < 8 {
            music.cache.stations!.append(MusicStation(request: UUID().uuidString, plan: valid[0].plan, labels: []))
        }
        _ = await call(create, ["provider": "codex", "request": "Ninth"], error: "station_limit")
        music.cache.stations = valid
        music.invoke = { _, _, _ in
            precondition(gate.wait(timeout: .now() + 10) == .success)
            return Data(#"{"picks":[{"id":1,"reason":"late"}]}"#.utf8)
        }
        let interrupted = await call(generate, options)
        let task = music.task!
        precondition(saveSharing(.init(enabled: true, permissions: .init(music: true))))
        gate.signal()
        precondition(music.task == nil && task.client.isCancelled)
        for tool in DiscoveryProtocol.recommendations { _ = await call(tool, error: "scope_denied") }
        precondition(saveSharing(access))
        _ = await finish(interrupted, "cancelled")
        precondition(music.cache.daily?.choices.first?.reason == "first")
        precondition(prefs.queue == queue && now?.id == before && !playing)
        print("Agent MCP: picks, station creation, polling, refresh, conflicts, failure, cancellation and queue passed")
    }
}
#endif
