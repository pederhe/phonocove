import Cocoa

struct LinkCandidate {
    let old: String
    let target: Track
    let reason: String
    let verified: Bool
}

extension RecordShelf {
    func candidates(_ tracks: [Track], automatic: Bool) -> [LinkCandidate] {
        let current = Set(tracks.map(\.id))
        let lost = known.keys.filter { !current.contains($0) }
        guard !lost.isEmpty else { return [] }
        // A whole-file digest on its own does not distinguish CUE segments.
        func key(_ id: String) -> String? {
            guard let m = measurements[id] else { return nil }
            return m.fileHash + m.audioHash
        }
        var byHash = [String: [Track]](), byAudio = [String: [Track]]()
        var byTitle = [String: [Track]](), byName = [String: [Track]]()
        var oldCount = [String: Int]()
        for id in lost { if let k = key(id) { oldCount[k, default: 0] += 1 } }
        for t in tracks {
            if let k = key(t.id) { byHash[k, default: []].append(t) }
            if !automatic {
                if let hash = measurements[t.id]?.audioHash { byAudio[hash, default: []].append(t) }
                byTitle[t.title.lowercased(), default: []].append(t)
                byName[leaf(t.id).lowercased(), default: []].append(t)
            }
        }
        var matches = [LinkCandidate]()
        for id in lost.sorted() {
            guard let a = known[id] else { continue }
            var offered = Set<String>()
            func add(_ items: [Track]?, _ reason: String, _ certain: Bool) {
                for t in items ?? [] where abs(a.seconds - t.duration) <= (certain ? 0.001 : 2) {
                    if offered.insert(t.id).inserted && (!automatic || certain) {
                        matches.append(LinkCandidate(old: id, target: t, reason: reason, verified: certain))
                    }
                }
            }
            if let k = key(id), let items = byHash[k] {
                // An already indexed copy must not acquire another version's
                // history simply because the other source was removed.
                let fresh = (known[items[0].id]?.registered ?? 0) >= (a.missingSince ?? .infinity)
                add(items, L("relink.fileAndAudioMatch"), oldCount[k] == 1 && items.count == 1 && fresh)
            }
            if automatic { continue }
            if let hash = measurements[id]?.audioHash { add(byAudio[hash], L("relink.decodedAudioMatches"), false) }
            add(byName[leaf(id).lowercased()], L("relink.filenameAndDuration"), false)
            add(byTitle[a.title.lowercased()]?.filter { a.artist == $0.artist }, L("relink.artistTitleAndDuration"), false)
        }
        return matches
    }
}

extension Settings {
    mutating func migrate(_ links: [LinkCandidate]) {
        let path = Dictionary(uniqueKeysWithValues: links.map { ($0.old, $0.target.id) })
        func renamed(_ id: String) -> String { path[id] ?? id }
        liked = Set(liked.map(renamed))
        history = history.map(renamed)
        queue = queue.map(renamed)
        current = renamed(current)
        if let progress = playProgress, let id = path[progress.trackID] {
            playProgress = PlayProgress(trackID: id, from: seconds, resuming: nil)
        }
        for i in lists.indices { lists[i].ids = lists[i].ids.map(renamed) }
        var albums = [String: Set<String>]()
        for link in links {
            let old = link.old, new = link.target.id
            guard let entry = shelf.known[old] else { continue }
            albums[entry.album, default: []].insert(link.target.albumID)
            var replacement = Anchor(link.target)
            replacement.uuid = entry.uuid
            replacement.changed = Date().timeIntervalSince1970
            if let stamp = entry.stamp, stamp == link.target.stamp, entry.seconds == link.target.duration,
               (entry.segmentStart ?? 0) == link.target.start {
                replacement.features = entry.features
            }
            replacement.registered = entry.registered
            shelf.known[old] = nil
            shelf.known[new] = replacement
            if let patch = shelf.edits.removeValue(forKey: old) { shelf.edits[new] = patch }
            if let rating = shelf.ratings.removeValue(forKey: old) { shelf.ratings[new] = rating }
            if let plays = shelf.events.removeValue(forKey: old) { shelf.events[new] = plays }
            if let count = playCounts?.removeValue(forKey: old) { playCounts?[new] = count }
            shelf.measurements[old] = nil
        }
        // Only rename whole album keys when every old member has moved to
        // one destination. A single refiled track must not split a box set.
        let retained = Set(shelf.known.values.map(\.album))
        var changes = [String: String]()
        for (old, next) in albums where !retained.contains(old) && next.count == 1 { changes[old] = next.first }
        guard !changes.isEmpty else { return }
        func album(_ id: String) -> String {
            if let updated = changes[id] { return updated }
            if let r = id.range(of: "\u{1e}disc", options: .backwards), let updated = changes[String(id[..<r.lowerBound])] {
                return updated + id[r.lowerBound...]
            }
            return id
        }
        func keys<T>(_ values: [String: T]) -> [String: T] {
            var result = values
            for (k, v) in values where k != album(k) && result[album(k)] == nil {
                result.removeValue(forKey: k)
                result[album(k)] = v
            }
            return result
        }
        shelf.favorites = Set(shelf.favorites.map(album))
        shelf.albumRatings = keys(shelf.albumRatings)
        shelf.booklets = keys(shelf.booklets)
        if var rules = organization {
            rules.covers = keys(rules.covers)
            rules.labels = keys(rules.labels)
            rules.families = keys(rules.families).mapValues { $0.hasPrefix("single:") ? "single:" + album(String($0.dropFirst(7))) : album($0) }
            rules.preferred = keys(rules.preferred).mapValues(album)
            rules.split = Set(rules.split.map(album))
            let joined = keys(rules.joined).mapValues { $0.map(album) }
            let ids = joined.values.flatMap { $0 }
            if Set(ids).count == ids.count { rules.joined = joined }
            organization = rules
        }
        if let old = artistRules?.separated { artistRules?.separated = keys(old) }
    }
}

extension Player {
    func relinkVerified() {
        guard !library.scanning, !playing, !pendingRestore else { return }
        let candidates = prefs.shelf.candidates(library.indexedTracks, automatic: true)
        if !candidates.isEmpty { relink(candidates) }
    }
    func reviewLinks() {
        guard !library.scanning, !playing else { message(L("relink.waitForScanningAndPlaybackTo")); return }
        let matches = prefs.shelf.candidates(library.indexedTracks, automatic: false)
        let missing = Set(prefs.shelf.known.keys).subtracting(library.indexedTracks.map(\.id))
        if missing.isEmpty { message(L("relink.allRegisteredTracksAreInThe")); return }
        let none = missing.subtracting(matches.map(\.old)).sorted()
        let list = ReviewTable([(L("relink.matchBy"),140),(L("relink.oldPath"),307),(L("relink.newPath"),307)], count: matches.count + none.count) { i,j in
            if i >= matches.count { return [L("relink.noMatch"), none[i - matches.count], "—"][j] }
            let link = matches[i]
            return [link.reason,link.old,link.target.id][j]
        }
        let action = list.show(L("relink.relinkTracksMissing", missing.count),
            L("relink.compareThePathsAndPickOne"),
            [L("relink.relinkSelection"), L("relink.analyzeRemaining"), L("relink.chooseManually")])
        if action == 1 { analyze(library.indexedTracks); return }
        if action == 2, let i = list.selection.first {
            let id = i < matches.count ? matches[i].old : none[i-matches.count]
            let items = catalog.byID.entries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            let picker = ReviewTable([(L("field.song"),165), (L("field.artist"),100), (L("relink.duration"),65), (L("relink.filePath"),405)], count: items.count) { n,j in
                let t = items[n]
                return [t.title,t.displayArtist,clock(t.duration),t.path][j]
            }
            guard picker.show(L("relink.chooseDestinationTrack"), id, [L("relink.review")]) == 0, picker.selection.count == 1,
                  let n = picker.selection.first, confirm(L("relink.doBothPathsPointToThe"), id + "\n↓\n" + items[n].id, L("relink.relink"))
            else { return }
            relink([LinkCandidate(old: id, target: items[n], reason: L("relink.manualMatch"), verified: false)])
            return
        }
        guard action == 0 else { return }
        let chosen = list.selection.filter { $0 < matches.count }.map { matches[$0] }
        guard !chosen.isEmpty, confirm(L("relink.moveLibraryRecordsToTheSelected", chosen.count), L("relink.checkTheEditionsThisWillUpdate"), L("relink.confirmRelink")) else { return }
        relink(chosen)
    }
    func relink(_ input: [LinkCandidate]) {
        guard !playing, !library.scanning, !input.isEmpty else { return }
        if lucky.original != nil || lucky.pending != nil { restoreLucky(resume: false) }
        let tracks = Dictionary(library.indexedTracks.map { ($0.id,$0) }, uniquingKeysWith: { a,_ in a })
        var used = prefs.liked.union(library.hiddenIDs).union(prefs.history).union(prefs.queue)
        for list in prefs.lists { used.formUnion(list.ids) }
        used.formUnion(prefs.shelf.edits.keys)
        used.formUnion(prefs.shelf.ratings.keys)
        used.formUnion((prefs.playCounts ?? [:]).keys)
        let links = input.filter {
            guard tracks[$0.old] == nil, let t = tracks[$0.target.id], t.stamp == $0.target.stamp else { return false }
            return !used.contains(t.id) && prefs.shelf.known[$0.old] != nil
        }
        let map = Dictionary(links.map { ($0.old,$0.target.id) }, uniquingKeysWith: { a,_ in a })
        guard !links.isEmpty, map.count == links.count, Set(map.values).count == links.count else {
            message(L("relink.duplicateSelectionOrExistingLinkOriginal")); return
        }
        var updated = prefs
        updated.current = now?.id ?? prefs.current
        updated.seconds = position
        updated.queueCursor = cursor
        updated.migrate(links)
        let hidden = Set(library.hiddenIDs.map { map[$0] ?? $0 })
        do {
            try replaceStoredSettings(updated, hidden: hidden)
            previousEdits = nil
            queue = prefs.queue.compactMap { tracks[$0].map(prefs.shelf.apply) }
            now = tracks[prefs.current].map(prefs.shelf.apply)
            cursor = min(max(0, prefs.queueCursor ?? 0), max(0,queue.count - 1))
            nextRound = nil
            recompute(index: true)
            message(L("relink.complete", links.count))
        } catch { message(L("relink.couldntFinishRelinkingCheckThatLibrary"), .failure) }
    }

    func duplicateReport(_ kind: Int) {
        var groups = [String: [Track]]()
        for t in catalog.byID.entries {
            let m = prefs.shelf.measurements[t.id]
            let key: String
            switch kind {
            case 0: guard let m else { continue }; key = m.fileHash + m.audioHash
            case 1: guard let m else { continue }; key = m.audioHash
            default: key = (t.title + "\u{1f}" + t.artist).lowercased()
            }
            groups[key, default: []].append(t)
        }
        let items = groups.keys.sorted().flatMap { id -> [Track] in
            let group = groups[id]!
            if kind == 1 && Set(group.compactMap { prefs.shelf.measurements[$0.id]?.fileHash }).count < 2 { return [] }
            if kind == 2 && Set(group.map(\.albumID)).count < 2 { return [] }
            return group.count > 1 ? group.sorted { $0.path < $1.path } : []
        }
        if items.isEmpty { message(L("relink.noMatchesYetOnlyAnalyzedTracks")); return }
        measurements(items)
    }
}
