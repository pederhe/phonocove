import Foundation

extension Player {
    // Runs on the main queue. Only read bounded cached plans or enqueue a job.
    // Sampling, journal reads and the provider stay on the normal worker queues.
    func recommendationQuery(_ request: MusicRPC.Request) throws -> MusicRPC.Object {
        typealias Failure = DiscoveryQuery.Failure
        typealias Object = MusicRPC.Object
        guard DiscoveryProtocol.accepts(request) else { throw Failure.invalid }
        let args = request.arguments
        let stations = music.cache.stations ?? []
        let index = catalog.byID
        switch request.name {
        case "get_recommendations":
            if let id = args["jobId"] as? String {
                guard let job = music.lastAgentJob, job.id.uuidString == id else { throw Failure.unknownJob }
                return recommendationStatus(job, includeResult: true)
            }
            var row: Object = ["busy": music.task != nil, "loaded": music.loaded]
            row["provider"] = chosenProvider?.rawValue
            row["daily"] = music.cache.daily.map(recommendationPlan)
            row["lastJob"] = music.lastAgentJob.map { recommendationStatus($0, includeResult: false) }
            return row
        case "list_stations":
            if music.loading { throw Failure.loading }
            if let id = args["id"] as? String {
                guard let station = stations.first(where: { $0.id.uuidString == id }) else { throw Failure.stale }
                return ["id": id, "request": station.request, "result": recommendationPlan(station.plan)]
            }
            let items: [Object] = stations.prefix(8).map {
                ["id": $0.id.uuidString, "request": $0.request, "created": $0.plan.created.timeIntervalSince1970,
                 "choices": $0.plan.choices.count]
            }
            let ideas: [Object] = stationIdeas().prefix(6).map { idea in
                var row: Object = ["request": idea.text]
                if let key = idea.anchor, let n = index.locations[key] { row["anchorId"] = index.temporaryID(n) }
                return row
            }
            return ["items": items, "limit": 8, "ideas": ideas]
        case "start_ai_recommendations", "create_station":
            guard let provider = chosenProvider else { throw Failure.providerRequired }
            guard args["provider"] as? String == provider.rawValue else { throw Failure.providerChanged }
            guard music.task == nil else { throw Failure.busy }
            guard music.loaded, !library.scanning, !pendingRestore, index.revision == revision else { throw Failure.loading }
            guard !index.entries.isEmpty else { throw Failure.empty }
            let scope = MusicJob.Scope(rawValue: args["scope"] as? String ?? "albums")
            var target = MusicJob.Target.picks
            var anchor: String?
            if request.name == "create_station" {
                let text = (args["request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, MusicCandidate.label(text, size: 200) == text else { throw Failure.invalid }
                let existing = stations.first { $0.request == text }
                if let id = args["replaceId"] as? String {
                    guard existing?.id.uuidString == id else { throw Failure.stale }
                } else {
                    guard existing == nil else { throw Failure.conflict }
                    guard stations.count < 8 else { throw Failure.limit }
                }
                if let id = args["anchorId"] as? String {
                    guard let track = index.resolve(id) else { throw Failure.stale }
                    anchor = track.id
                }
                target = .station(text)
            }
            requestMusic(target, anchor: anchor, scope: scope)
            guard let job = music.task else { throw Failure.busy }
            music.lastAgentJob = job
            return recommendationStatus(job, includeResult: false)
        default: throw Failure.invalid
        }
    }

    private func recommendationStatus(_ job: MusicJob, includeResult: Bool) -> MusicRPC.Object {
        var row: MusicRPC.Object = ["jobId": job.id.uuidString, "provider": job.provider.rawValue,
                                    "kind": job.station == nil ? "recommendations" : "station"]
        row["scope"] = job.scope?.rawValue
        row["request"] = job.station
        switch job.outcome {
        case .running: row["status"] = "running"
        case .failed(let code):
            row["status"] = "failed"
            row["problem"] = code
        case .cancelled: row["status"] = "cancelled"
        case .succeeded(let created, let stationID):
            // An update in the UI may already have superseded this job.
            let plan: MusicPlan?
            if let stationID {
                row["stationId"] = stationID.uuidString
                plan = music.cache.stations?.first { $0.id == stationID }?.plan
            } else {
                plan = music.cache.daily
            }
            if let plan, plan.created == created {
                row["status"] = "succeeded"
                if includeResult { row["result"] = recommendationPlan(plan) }
            } else {
                row["status"] = "superseded"
            }
        }
        return row
    }

    // Never serialize MusicPlan directly. Its local keys can be filesystem paths.
    private func recommendationPlan(_ plan: MusicPlan) -> MusicRPC.Object {
        let index = catalog.byID
        let items: [MusicRPC.Object] = plan.choices.indices.prefix(12).map { i in
            let choice = plan.choices[i]
            var row: MusicRPC.Object = ["reason": choice.reason, "tracks": choice.keys.count, "available": false]
            if let songs = plan.resolve(i, in: index, offline: library.offline, later: music.later,
                                        lessOften: music.cache.lessOften ?? []), let first = songs.first {
                row["available"] = true
                row["album"] = first.album
                row["artist"] = songs.count == 1 ? first.artist : first.albumArtist
                if songs.count == 1 { row["title"] = first.title }
                row["ids"] = songs.compactMap { index.locations[$0.id].map(index.temporaryID) }
            }
            return row
        }
        return ["created": plan.created.timeIntervalSince1970, "items": items, "snapshot": index.snapshotID]
    }
}
