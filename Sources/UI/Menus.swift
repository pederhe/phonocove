import Cocoa

extension Player {
    func sources(at rect: R? = nil) {
        sourceMenu().show(relativeTo: rect, in: root)
    }

    func sourceMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option(L("menu.addMusic")) { self.addFiles() }
        if connecting {
            menu.option(L("menu.connectingToNAS"))
        } else {
            menu.option(L("menu.addNASFolder")) { self.addNAS() }
        }
        menu.option(L("menu.nasAndAutoRefresh") + "…") { self.showSettings(.library) }
        menu.option(L("menu.addDemoTracksLabel")) { self.demo() }

        if library.scanning || !library.roots.isEmpty {
            menu.sep()
            if library.scanning {
                menu.option(L("menu.stopScan")) { self.library.cancel() }
            } else {
                menu.option(L("menu.refreshLibrary")) { self.library.refresh() }
            }
        }
        if !library.roots.isEmpty {
            let removal = NSMenu()
            for path in library.roots {
                let title = (path as NSString).abbreviatingWithTildeInPath
                let offline = library.offline.contains(path) ? L("menu.offline") : ""
                let item = removal.option(title + offline) { self.removeSource(path) }
                item.toolTip = path
            }
            menu.sub(L("menu.removeMusicSourceLabel"), removal)
        }
        if library.hiddenCount > 0 {
            menu.sep()
            menu.option(L("menu.restoreHiddenSongs", library.hiddenCount)) {
                self.library.restoreHidden()
                self.message(L("menu.hiddenSongsRestored"))
            }
        }
        return menu
    }

    func removeSource(_ path: String) {
        guard library.roots.contains(path) else { return }
        guard
            confirm(
                L("menu.removeMusicSource"),
                L("menu.removeSourceWarning", path),
                L("menu.removeSource"))
        else { return }
        if CategoryScope.includes(folder, under: path) {
            if section == 4 { openFolder("") } else { folder = "" }
        }
        if section == categorySection, let scope = shelfRequest.category,
           scope.kind == .folder && CategoryScope.includes(scope.value, under: path) {
            navigate(categorySection)
        }
        library.remove(path)
    }

    func songMenu(_ t: Track, _ row: Int = -1) {
        let menu = NSMenu()
        let songs = selected
        let fromRow = songs.indices.contains(row) && songs[row].id == t.id
        if fromRow { batchMenu(songs, row, menu) }
        if fromRow {
            menu.option(L("action.play")) {
                if self.section == 7 && songs.map(\.id) == self.prefs.queue { self.jumpQueue(row) }
                else { self.play(songs, row) }
            }
        } else if now?.id == t.id {
            menu.option(playing ? L("menu.pause") : L("action.play")) {
                if self.now?.id == t.id { self.toggle() }
            }
        } else {
            menu.option(L("action.play")) { self.play([t], 0) }
        }
        menu.option(L("menu.playNext")) { self.enqueue([t], next: true) }
        menu.option(L("artistEdit.addToPlayQueue")) { self.enqueue([t]) }

        if section == 7, fromRow, queue.indices.contains(row), queue[row].id == t.id, row != cursor {
            menu.sep()
            let original = prefs.queue
            if row > 0 {
                menu.option(L("menu.moveUp")) { self.changeQueue(row, .move(-1), original) }
            }
            if row + 1 < queue.count {
                menu.option(L("menu.moveDown")) { self.changeQueue(row, .move(1), original) }
            }
            menu.option(L("menu.removeFromQueue")) { self.changeQueue(row, .remove, original) }
        }
        menu.sep()
        menu.option(prefs.liked.contains(t.id) ? L("browse.removeFromFavorites") : L("menu.favorite")) { self.like(t) }
        menu.sub(L("artistEdit.addToPlaylist"), playlistMenu([t]))
        let listIndex = section - playlistStart
        if fromRow, prefs.lists.indices.contains(listIndex), prefs.lists[listIndex].rule == nil {
            let name = prefs.lists[listIndex].name
            menu.option(L("menu.removeFromThisPlaylist")) {
                guard self.matchesList(listIndex, name) else { return }
                self.prefs.lists[listIndex].ids.removeAll { $0 == t.id }
                self.save()
                self.recompute()
                self.message(L("menu.removedFrom", name))
            }
        }
        menu.sep()
        menu.sub(L("menu.songRating"), ratingMenu(t.id))
        menu.option(L("menu.audioAnalysis")) { self.measurements([t]) }
        menu.option(L("menu.editSongInfo")) { self.editTags([t]) }
        menu.option(L("menu.renumberDisc")) { self.orderDisc(t) }
        if t.isDSD { menu.option(L("menu.checkDSDPassthrough")) { self.inspectDoP(t) } }
        menu.option(L("libraryTools.showInFinder")) { self.revealSong(t) }
        menu.option(L("menu.hideInLibrary")) {
            self.library.hide(t)
            self.message(L("menu.songHiddenRestoreItFromLibrary"))
        }
        menu.show()
    }

    func albumMenu(_ a: Album) {
        guard !a.songs.isEmpty else { return }
        let songs = section == 2 || !a.versions.isEmpty ? a.songs : a.songs.sorted(by: trackOrder)
        let menu = NSMenu()
        menu.option(L("artistEdit.playAll")) { self.play(songs, 0) }
        menu.option(L("menu.playNextInQueue")) { self.enqueue(songs, next: true) }
        menu.option(L("artistEdit.addToPlayQueue")) { self.enqueue(songs) }
        menu.sep()
        menu.sub(L("artistEdit.addToPlaylist"), playlistMenu(songs))
        menu.option(L("menu.copyAlbumTitle")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(a.title, forType: .string)
        }
        menu.option(L("libraryTools.showInFinder")) { self.revealSong(a.first) }
        if a.edition != nil || songs.allSatisfy({ $0.albumID == a.first.albumID }) { albumCollection(a, menu) }
        menu.option(L("albums.analyzeAndCompareEditions")) { self.measurements(a.versions.isEmpty ? songs : a.versions.flatMap(\.songs)) }
        menu.option(L("menu.editEditionInfo")) { self.editTags(songs) }
        menu.option(L("menu.editTrackOrder")) { self.orderDisc(a.first) }
        organizationMenu(a, menu)
        menu.show()
    }

    func revealSong(_ t: Track) {
        if library.offline.contains(where: { $0 == t.path || t.path.hasPrefix($0 + "/") }) {
            message(L("menu.musicSourceUnavailableReconnectAndRefresh"), .warning)
            return
        }
        guard library.canAccess(t.path) else { message(L("output.reconnectTheOriginalNASShareFirst"), .warning); return }
        let url = URL(fileURLWithPath: t.path, isDirectory: false)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private enum QueueEdit {
        case move(Int)
        case remove
    }

    // Duplicates are valid in a queue. Use the exact row and remap playback
    // indices without stopping or restarting the current audio stream.
    private func changeQueue(_ row: Int, _ edit: QueueEdit, _ original: [String]) {
        guard original == prefs.queue, queue.indices.contains(row), row != cursor else {
            message(L("menu.queueChangedSelectTheSongAgain"))
            return
        }
        var order = Array(queue.indices)
        switch edit {
        case .move(let offset):
            guard order.indices.contains(row + offset) else { return }
            order.swapAt(row, row + offset)
        case .remove: order.remove(at: row)
        }
        applyOrder(order)
    }

    func playlistMenu(_ songs: [Track]) -> NSMenu {
        let menu = NSMenu()
        menu.option(L("menu.newPlaylistLabel")) { self.newList(songs) }
        if prefs.lists.contains(where: { $0.rule == nil }) { menu.sep() }
        for (index, list) in prefs.lists.enumerated() where list.rule == nil {
            let name = list.name
            if songs.count == 1, list.ids.contains(songs[0].id) {
                menu.option(name, true)
                continue
            }
            menu.option(name) {
                guard self.matchesList(index, name) else { return }
                var seen = Set(self.prefs.lists[index].ids)
                let newIDs = songs.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
                guard !newIDs.isEmpty else {
                    self.message(L("menu.thisSongIsAlreadyIn", name))
                    return
                }
                self.prefs.lists[index].ids.append(contentsOf: newIDs)
                self.save()
                if self.section == playlistStart + index { self.recompute() }
                self.message(L("menu.addedToPlaylist", newIDs.count, name), .success)
            }
        }
        return menu
    }

    func newList(_ songs: [Track] = []) {
        guard let name = listName() else { return }
        var seen = Set<String>()
        let ids = songs.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        prefs.lists.append(ListInfo(name: name, ids: ids))
        save()
        if ids.isEmpty {
            navigate(playlistStart + prefs.lists.count - 1)
        } else {
            layout()
            message(L("menu.addedToNewPlaylist", ids.count, name), .success)
        }
    }

    func editList(_ n: Int) {
        guard prefs.lists.indices.contains(n) else { return }
        let name = prefs.lists[n].name
        let menu = NSMenu()
        if prefs.lists[n].rule != nil {
            menu.option(L("menu.editSmartPlaylist")) { self.smartEditor(n) }
        } else {
            menu.option(L("queue.dragToReorder")) { self.reorder(n) }
        }
        menu.option(L("menu.exportM3UM3U8")) {
            let entry = self.prefs.lists[n]
            let items = entry.rule?.select(self.catalog.byID, liked: self.prefs.liked, state: self.prefs)
                ?? entry.ids.compactMap { self.catalog.byID[$0] }
            self.exportM3U(items, name)
        }
        menu.option(L("menu.rename")) {
            guard self.matchesList(n, name), let updated = self.listName(n),
                self.matchesList(n, name)
            else { return }
            self.prefs.lists[n].name = updated
            self.save()
            self.layout()
        }
        menu.option(L("menu.deletePlaylist")) {
            guard self.matchesList(n, name),
                self.confirm(L("menu.deletePlaylistConfirmation", name), L("menu.yourSongsWillStayInThe"), L("menu.deletePlaylistLabel")),
                self.matchesList(n, name)
            else { return }
            let removed = n + playlistStart
            self.prefs.lists.remove(at: n)
            self.save()
            if self.previous == removed { self.previous = 1 } else if self.previous > removed { self.previous -= 1 }
            if self.section == removed {
                self.navigate(1)
            } else {
                if self.section > removed { self.section -= 1 }
                self.recompute()
                self.layout()
            }
        }
        menu.show()
    }

    private func matchesList(_ index: Int, _ name: String) -> Bool {
        prefs.lists.indices.contains(index) && prefs.lists[index].name == name
    }

    private func listName(_ index: Int? = nil) -> String? {
        var value = index.map { prefs.lists[$0].name } ?? ""
        var hint = L("menu.enterAPlaylistName")
        while true {
            let alert = NSAlert()
            alert.messageText = index == nil ? L("menu.createPlaylist") : L("menu.renamePlaylist")
            alert.informativeText = hint
            let field = NSTextField(frame: R(x: 0, y: 0, width: 290, height: 24))
            field.stringValue = value
            field.placeholderString = L("smart.playlistName")
            alert.accessoryView = field
            alert.addButton(withTitle: index == nil ? L("smart.create") : L("menu.save"))
            alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                hint = L("menu.enterANameForThisPlaylist")
            } else if prefs.lists.indices.contains(where: {
                $0 != index && prefs.lists[$0].name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                hint = L("smart.aPlaylistWithThisNameAlready")
            } else {
                return value
            }
        }
    }

    func confirm(_ title: String, _ detail: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: action).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
