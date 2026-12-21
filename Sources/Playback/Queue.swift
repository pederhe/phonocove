import Cocoa
import UniformTypeIdentifiers

extension Player {
    var priority: Int { max(0, min(prefs.priorityCount ?? 0, queue.count - cursor - 1)) }
    func consumePriority() { prefs.priorityCount = max(0, priority - 1) }
    var ranks: [Int] {
        if let stored = prefs.queueOrder, stored.count == queue.count { return stored }
        return Array(queue.indices)
    }
    func rememberCurrent() {
        guard queue.indices.contains(cursor), prefs.shuffle else { return }
        if prefs.visited == nil { prefs.visited = [] }
        prefs.visited?.append(cursor)
        if (prefs.visited?.count ?? 0) > 1000 { prefs.visited?.removeFirst() }
    }
    func jumpQueue(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        if index != cursor { rememberCurrent(); prefs.priorityCount = nil }
        cursor = index
        start(queue[index])
    }
    private func remapVisited(_ indices: [Int]) {
        guard let visited = prefs.visited, !visited.isEmpty else { return }
        let positions = Dictionary(uniqueKeysWithValues: indices.enumerated().map { ($0.element,$0.offset) })
        prefs.visited = visited.compactMap { positions[$0] }
    }
    // Only an explicitly selected song should be pinned to the front.
    func prepareQueue(_ list: [Track], at: Int? = nil) {
        prefs.visited = nil
        prefs.priorityCount = nil
        var order = Array(list.indices)
        if prefs.shuffle {
            if let at { order.remove(at: at) }
            order.shuffle()
            if let at { order.insert(at, at: 0) }
        }
        cursor = prefs.shuffle ? 0 : (at ?? 0)
        setQueue(order.map { list[$0] }, order: order)
    }
    func toggleShuffle() {
        prefs.shuffle.toggle()
        prefs.visited = nil
        if queue.indices.contains(cursor) {
            let saved = ranks
            var indices = Array(queue.indices)
            let start = cursor + 1 + priority
            if prefs.shuffle { indices[start...].shuffle() }
            else { indices[start...].sort { saved[$0] < saved[$1] } }
            applyOrder(indices, keepPriority: true)
        }
        save()
        redraw()
        message(prefs.shuffle ? L("queue.upcomingTracksShuffledSeePlayQueue") : L("queue.upcomingTracksRestoredToTheirOriginal"), seconds: 1.8)
    }
    // Prepare a loop before the gapless reader asks for the next item.
    func roundOrder() -> [Int] {
        if let nextRound { return nextRound }
        var order = queue.indices.shuffled()
        if let first = order.first, queue[first].id == queue.last?.id,
            let other = order.firstIndex(where: { queue[$0].id != queue.last?.id }) {
            order.swapAt(0, other)
        }
        nextRound = order
        return order
    }
    func wrapQueue() {
        prefs.priorityCount = nil
        if prefs.shuffle {
            let indices = roundOrder(), saved = ranks
            remapVisited(indices)
            setQueue(indices.map { queue[$0] }, order: indices.map { saved[$0] }, notify: false)
            if section == 7 { recompute() }
        }
        cursor = 0
    }
    func applyOrder(_ indices: [Int], keepPriority: Bool = false) {
        if !keepPriority { prefs.priorityCount = nil }
        guard let current = indices.firstIndex(of: cursor) else { return }
        let saved = ranks
        cursor = current
        remapVisited(indices)
        setQueue(indices.map { queue[$0] }, order: indices.map { saved[$0] })
        if section == 7 { recompute() }
        redraw()
    }
    func selectRow(_ index: Int) -> Bool {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) {
            selectedRows = IndexSet(integersIn: min(index, selectionOrigin)...max(index, selectionOrigin))
        } else if flags.contains(.command) {
            if selectedRows.contains(index) { selectedRows.remove(index) } else { selectedRows.insert(index) }
            selectionOrigin = index
        } else {
            selectedRows.removeAll()
            selectionOrigin = index
            return false
        }
        page.needsDisplay = true
        return true
    }
    func batchMenu(_ songs: [Track], _ row: Int, _ menu: NSMenu) {
        let rows = selectedRows.contains(row) ? selectedRows.intersection(IndexSet(integersIn: songs.indices)) : [row]
        let items = rows.map { songs[$0] }
        let n = section - playlistStart
        let playlist = prefs.lists.indices.contains(n) && prefs.lists[n].rule == nil
        if items.count > 1 {
            menu.option(L("queue.playSelection", items.count)) { self.play(items, 0) }
            menu.option(L("queue.playSelectionNext")) { self.enqueue(items, next: true) }
            menu.option(L("queue.addSelectionToQueue")) { self.enqueue(items) }
            menu.sub(L("queue.addSelectionToPlaylist"), playlistMenu(items))
            menu.option(L("albums.analyzeAndCompareEditions")) { self.measurements(items) }
            menu.option(L("queue.batchEditInfo")) { self.editTags(items) }
            menu.option(L("queue.favoriteSelection")) {
                self.prefs.liked.formUnion(items.map(\.id))
                self.save()
                self.recompute()
                self.message(L("notice.liked"), .success)
            }
            menu.option(L("queue.removeSelectionFromFavorites")) {
                self.prefs.liked.subtract(items.map(\.id))
                self.save()
                self.recompute()
                self.message(L("notice.unliked"), .success)
            }
            menu.option(L("queue.exportSelectionAsPlaylist")) { self.exportM3U(items, L("queue.selectedSongs")) }
            if section == 7 {
                menu.option(L("queue.removeSelectionExceptCurrentTrack")) {
                    guard self.prefs.queue == songs.map(\.id) else { return }
                    self.applyOrder(songs.indices.filter { $0 == self.cursor || !rows.contains($0) })
                }
            } else if playlist {
                let old = prefs.lists[n].ids, removed = Set(items.map(\.id))
                menu.option(L("queue.removeSelectionFromPlaylist")) {
                    guard self.prefs.lists.indices.contains(n), old == self.prefs.lists[n].ids else { return }
                    self.prefs.lists[n].ids.removeAll { removed.contains($0) }
                    self.save()
                    self.recompute()
                }
            }
            menu.sep()
        }
        if section == 7 || playlist {
            menu.option(L("queue.dragToReorder")) { self.reorder(playlist ? n : nil, selection: rows) }
            if section == 7 { menu.option(L("menu.clearQueue")) { self.clearQueue() } }
            menu.sep()
        }
    }

    func clearQueue() {
        guard !queue.isEmpty, confirm(L("queue.clearThePlayQueue"), L("queue.thisStopsPlaybackYourPlaylistsAnd"), L("queue.clear")) else { return }
        pause()
        closeListen(.stopped)
        endLucky()
        now = nil
        cursor = 0
        position = 0
        prefs.playProgress = nil
        prefs.visited = nil
        endComparison()
        prefs.priorityCount = nil
        setQueue([])
        recompute()
        mediaInfo()
        redraw()
    }

    func reorder(_ n: Int?, selection: IndexSet = []) {
        let name = n.map { prefs.lists[$0].name } ?? L("player.playQueue")
        let ids = n.map { prefs.lists[$0].ids } ?? prefs.queue
        let songs = n == nil ? queue : ids.compactMap { catalog.byID[$0] }
        guard !songs.isEmpty else { return }
        let list = orderTable(songs)
        guard list.show(name, L("queue.holdOrToSelectMultipleRows"), [L("queue.applyOrder")], initial: selection) == 0 else { return }
        if let n {
            guard prefs.lists.indices.contains(n), prefs.lists[n].ids == ids else { return }
            let visible = Set(songs.map(\.id))
            var sequence = list.order.makeIterator()
            prefs.lists[n].ids = ids.map { visible.contains($0) ? songs[sequence.next()!].id : $0 }
            save()
            recompute()
        } else if ids == prefs.queue, songs.count == queue.count { applyOrder(list.order) }
    }
}

enum M3U {
    static func write(_ list: [Track]) -> String {
        var text = "#EXTM3U\n"
        for t in list {
            let title = "\(t.artist) - \(t.title)".components(separatedBy: .newlines).joined(separator: " ")
            text += "#EXTINF:\(t.duration.rounded()),\(title)\n"
            if t.id != t.path { text += "#TINGYU-CUE:\(t.id.dropFirst(t.path.count))\n" }
            text += URL(fileURLWithPath: t.path, isDirectory: false).absoluteString + "\n"
        }
        return text
    }
    static func parse(_ text: String, relativeTo base: URL, lookup: TrackLookup) -> ([String], Int) {
        var ids = [String](), seen = Set<String>(), cue = "", skipped = 0
        for line in text.replacingOccurrences(of: "\u{feff}", with: "").components(separatedBy: .newlines) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            if entry.hasPrefix("#TINGYU-CUE:") { cue = String(entry.dropFirst(12)); continue }
            guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
            defer { cue = "" }
            let path: String
            if entry.hasPrefix("file:"), let url = URL(string: entry), url.isFileURL,
               url.host == nil || url.host == "" || url.host == "localhost" { path = url.path }
            else if entry.contains("://") { skipped += 1; continue }
            else { path = URL(fileURLWithPath: entry, isDirectory: false, relativeTo: base).standardizedFileURL.path }
            let id = path + cue
            guard lookup[id] != nil else { skipped += 1; continue }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return (ids, skipped)
    }
}

extension Player {
    func exportM3U(_ items: [Track], _ name: String) {
        guard !items.isEmpty else { message(L("queue.noTracksToExport")); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + ".m3u8"
        panel.allowedContentTypes = ["m3u8","m3u"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try M3U.write(items).write(to: url, atomically: true, encoding: .utf8)
            message(L("queue.playlistExportedTracks", items.count))
        } catch { message(L("queue.couldntExportThePlaylist"), .failure) }
    }
    func importM3U() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["m3u","m3u8"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readPlaylist(url)
    }
    func readPlaylist(_ url: URL) {
        let index = catalog.byID
        DispatchQueue.global(qos: .userInitiated).async {
            let limit = 16 * 1024 * 1024
            guard let file = try? FileHandle(forReadingFrom: url) else {
                DispatchQueue.main.async { self.message(L("queue.couldntOpenThePlaylist"), .failure) }
                return
            }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: limit+1), data.count <= limit,
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            else {
                DispatchQueue.main.async { self.message(L("queue.cantReadThisPlaylistUseUTF"), .warning) }
                return
            }
            let (ids, skipped) = M3U.parse(text, relativeTo: url.deletingLastPathComponent(), lookup: index)
            DispatchQueue.main.async { self.addPlaylist(url, ids, skipped) }
        }
    }
    private func addPlaylist(_ url: URL, _ ids: [String], _ skipped: Int) {
        guard !ids.isEmpty else { message(L("queue.noMatchesAddYourMusicSources")); return }
        let base = String(url.deletingPathExtension().lastPathComponent.prefix(70))
        var name = base, n = 1
        while prefs.lists.contains(where: { $0.name == name }) { n += 1; name = base + " \(n)" }
        prefs.lists.append(ListInfo(name: name, ids: ids))
        save()
        navigate(playlistStart + prefs.lists.count - 1)
        message(L("queue.importSummary", ids.count, skipped))
    }
}

extension Player {
    // Defer playback until mouse-up on sortable rows. The drop target is in
    // document coordinates; scrolling during a drag never changes row keys.
    func trackGesture(_ surface: Surface, items: [Track], index: Int, start: CGFloat, click: @escaping () -> Void) {
        let n = section - playlistStart
        let queueMode = section == 7
        let playlist = prefs.lists.indices.contains(n) && prefs.lists[n].rule == nil
        let disc = detail?.discs.first { $0.range.contains(index) }?.range ?? items.indices
        let range = detail != nil ? disc : items.indices
        guard (queueMode || playlist || detail != nil), let event = NSApp.currentEvent, event.type == .leftMouseDown,
              !NSEvent.modifierFlags.contains(.command), !NSEvent.modifierFlags.contains(.shift) else { click(); return }
        let down = surface.point(event)
        let selected = selectedRows.contains(index) ? selectedRows : IndexSet(integer: index)
        let firstY = start - CGFloat(index - range.lowerBound) * 52
        let original = items.map(\.id)
        let snapshot = playlist ? prefs.lists[n].ids : []
        var dragging = false
        surface.sliding = { [weak self,weak surface] point, end in
            guard let self, let surface else { return }
            if !dragging && abs(point.y - down.y) > 4 { dragging = true }
            if !dragging { if end { click() }; return }
            let target = max(0,min(range.count,Int(((point.y-firstY)/52).rounded())))
            surface.insertion = end ? nil : firstY + CGFloat(target)*52
            surface.needsDisplay = true
            if !end {
                if let e = NSApp.currentEvent { surface.autoscroll(with:e) }
                return
            }
            guard self.selected.map(\.id) == original, selected.isSubset(of: IndexSet(integersIn: range)) else {
                self.message(L("queue.dragTracksWithinTheSameDisc")); return
            }
            let order = ReviewTable.move(selected, in: Array(items.indices), to: target + range.lowerBound).0
            guard order != Array(items.indices) else { return }
            if queueMode {
                guard self.section == 7 && self.queue.map(\.id) == original else { return }
                self.applyOrder(order)
            } else if playlist {
                guard self.prefs.lists.indices.contains(n), self.prefs.lists[n].ids == snapshot else { return }
                var newOrder = order.makeIterator()
                let visible = Set(original)
                self.prefs.lists[n].ids = snapshot.map { visible.contains($0) ? original[newOrder.next()!] : $0 }
                self.save()
                self.recompute()
            } else {
                let t = items[index]
                let count = self.catalog.byID.entries.filter { $0.albumID == t.albumID && $0.disc == t.disc }.count
                guard count == range.count else { self.orderDisc(t); return }
                var changes = Corrections()
                for (i, row) in order[range].enumerated() { changes[items[row].id] = ["number": String(i+1)] }
                self.correct(changes)
            }
        }
    }
}
