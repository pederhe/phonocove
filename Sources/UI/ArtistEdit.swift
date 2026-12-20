import AppKit

extension ArtistCard {
    func credits(in index: ArtistIndex, album: String? = nil) -> [String] {
        var values = Set<String>()
        for t in tracks where album == nil || album == t.albumID {
            for name in index.parts(t.artist) where index.ids(name, albumID: t.albumID).first == id {
                values.insert(name)
            }
        }
        return values.sorted()
    }
    var releases: [Track] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.albumID).inserted }.sorted {
            if $0.year != $1.year { return $0.year > $1.year }
            return $0.album.localizedStandardCompare($1.album) == .orderedAscending
        }
    }
}

extension ArtistRules {
    mutating func merge(_ other: ArtistCard, into kept: ArtistCard, using index: ArtistIndex) {
        guard other.id != kept.id else { return }
        // Keep per-release exceptions isolated. A merge of one namesake does
        // not redirect the same spelling on the rest of the library.
        for (name, owner) in overrides where owner == other.id { overrides[name] = kept.id }
        for name in other.person.originals where index.ids(name).first == other.id {
            overrides[name] = kept.id
        }
        for (album, mapping) in separated {
            for (name, owner) in mapping where owner == other.id { separated[album]?[name] = kept.id }
        }
        names[kept.id] = kept.name
        if photos[kept.id] == nil { photos[kept.id] = photos[other.id] }
    }

    mutating func separate(_ artist: ArtistCard, credit: String, to id: String, name: String) {
        overrides[credit] = id
        for (album, map) in separated where map[credit] == artist.id { separated[album]?[credit] = id }
        names[id] = name
    }

    mutating func separate(_ artist: ArtistCard, album: String, to id: String, name: String, using index: ArtistIndex) {
        let sources = artist.credits(in: index, album: album)
        guard !sources.isEmpty else { return }
        for credit in sources { separated[album, default: [:]][credit] = id }
        names[id] = name
    }
    mutating func resetGroup(_ id: String) {
        overrides = overrides.filter { $0.value != id }
        names[id] = nil
        for (album, map) in separated {
            let left = map.filter { $0.value != id }
            separated[album] = left.isEmpty ? nil : left
        }
    }
}

extension Player {
    func changeArtists(_ next: ArtistRules, undo: Bool = false) {
        guard next.valid, next != artistRules else { return }
        lastArtistEdit = undo ? nil : (artistRules, next)
        prefs.artistRules = next
        save()
        // Artist changes affect search and smart playlists, never playback IDs.
        recompute(index: true)
    }

    func artistMenu(_ card: ArtistCard) {
        let m = NSMenu()
        if onPeople { m.option(L("artistEdit.viewArtist")) { self.visitArtist(card) } }
        m.option(L("artistEdit.playAll")) { self.play(card.tracks, 0) }
        m.option(L("artistEdit.addToPlayQueue")) { self.enqueue(card.tracks) }
        m.sub(L("artistEdit.addToPlaylist"), playlistMenu(card.tracks))
        m.sep()
        m.option(L("artistEdit.chooseArtistPhoto")) { self.pickArtistPhoto(card) }
        if artistRules.photos[card.id] != nil {
            m.option(L("artistEdit.restoreDefaultPhoto")) {
                var rules = self.artistRules
                rules.photos[card.id] = nil
                self.changeArtists(rules)
            }
        }
        m.option(L("artistEdit.changeDisplayName")) { self.renameArtist(card) }
        m.sep()
        if catalog.directory.count > 1 {
            m.option(L("artistEdit.mergeOtherArtist")) { self.mergeArtist(card) }
        }
        let index = catalog.byID.artists
        let credits = card.credits(in: index)
        if credits.count > 1 {
            m.option(L("artistEdit.splitByCredit")) { self.splitArtist(card, byAlbum: false) }
        }
        if card.releases.count > 1 {
            m.option(L("artistEdit.splitByAlbum")) { self.splitArtist(card, byAlbum: true) }
        }
        if artistRules.names[card.id] != nil || artistRules.overrides.values.contains(card.id)
            || artistRules.separated.values.contains(where: { $0.values.contains(card.id) }) {
            m.option(L("artistEdit.restoreAutomaticGroupingAndName")) {
                let alert = NSAlert()
                alert.messageText = L("artistEdit.restoreAutomaticGroupingFor", card.name)
                alert.informativeText = L("artistEdit.thisRemovesManualGroupsAndDisplay")
                alert.addButton(withTitle: L("artistEdit.restoreAutomaticGrouping"))
                alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
                if alert.runModal() == .alertFirstButtonReturn {
                    var rules = self.artistRules
                    rules.resetGroup(card.id)
                    self.changeArtists(rules)
                }
            }
        }
        if let last = lastArtistEdit, last.after == artistRules {
            m.sep()
            m.option(L("artistEdit.undoLastArtistEdit")) {
                if self.artistRules == last.after { self.changeArtists(last.before, undo: true) }
            }
        }
        m.show()
    }

    private func askArtistName(title: String, note: String, current: String, excluding id: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = note
        let input = NSTextField(frame: R(x: 0, y: 0, width: 328, height: 26))
        input.stringValue = current
        input.placeholderString = L("artistEdit.artistDisplayName")
        alert.accessoryView = input
        alert.addButton(withTitle: id == nil ? L("artistEdit.split") : L("action.save"))
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = input
        while alert.runModal() == .alertFirstButtonReturn {
            let value = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value.count > 80 || value.rangeOfCharacter(from: .controlCharacters) != nil {
                alert.informativeText = L("artistEdit.nameLength")
            } else if catalog.directory.contains(where: {
                $0.id != id && $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame
            }) {
                alert.informativeText = L("artistEdit.thisNameIsTakenAddA")
            } else { return value }
        }
        return nil
    }

    private func renameArtist(_ card: ArtistCard) {
        guard let name = askArtistName(title: L("artistEdit.renameArtist"), note: L("artistEdit.onlyTheNameShownInPhonoCove"),
                                       current: card.name, excluding: card.id),
              name != card.name else { return }
        var rules = artistRules
        rules.names[card.id] = name
        changeArtists(rules)
    }

    private func selectCredit(_ title: String, _ note: String, _ labels: [String], action: String) -> Int? {
        guard !labels.isEmpty else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = note
        let list = NSComboBox(frame: R(x: 0, y: 0, width: 384, height: 26))
        list.completes = true
        list.addItems(withObjectValues: labels)
        list.selectItem(at: 0)
        list.numberOfVisibleItems = 12
        alert.accessoryView = list
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = list
        while alert.runModal() == .alertFirstButtonReturn {
            if let idx = labels.firstIndex(of: list.stringValue) { return idx }
            alert.informativeText = L("artistEdit.chooseAnItemFromTheMenu")
        }
        return nil
    }

    private func mergeArtist(_ kept: ArtistCard) {
        let candidates = catalog.directory.filter { $0.id != kept.id }
        let labels = candidates.enumerated().map { L("artistEdit.trackSummary", $1.name, $1.tracks.count, $0 + 1) }
        guard let i = selectCredit(L("artistEdit.mergeInto", kept.name), L("artistEdit.chooseAnotherCreditForThisArtist"),
                                   labels, action: L("albums.merge")) else { return }
        let other = candidates[i]
        var rules = artistRules
        rules.merge(other, into: kept, using: catalog.byID.artists)
        changeArtists(rules)
        message(L("artistEdit.merged", other.name, kept.name))
    }

    private func splitArtist(_ card: ArtistCard, byAlbum: Bool) {
        let index = catalog.byID.artists
        let records = card.releases
        let credits = card.credits(in: index)
        let labels: [String]
        if byAlbum {
            labels = records.enumerated().map { i, t in
                let year = t.year > 0 ? String(t.year) : L("artistEdit.unknownYear")
                return "\(t.album)  ·  \(year)  ·  \(t.format)    (\(i + 1))"
            }
        } else {
            labels = credits
        }
        let note = byAlbum ? L("artistEdit.splitAlbum", card.name) : L("artistEdit.selectTheOriginalCreditToShow")
        guard let i = selectCredit(L("artistEdit.splitFrom", card.name), note, labels, action: L("artistEdit.continue")) else { return }
        let suggestion = byAlbum ? card.name + L("artistEdit.otherArtist") : (credits[i] == card.name ? card.name + L("artistEdit.otherArtist") : credits[i])
        guard let name = askArtistName(title: L("artistEdit.nameTheSeparateArtist"), note: labels[i], current: suggestion, excluding: nil) else { return }
        var rules = artistRules
        let id = "split:" + UUID().uuidString
        if byAlbum {
            rules.separate(card, album: records[i].albumID, to: id, name: name, using: index)
        } else {
            rules.separate(card, credit: credits[i], to: id, name: name)
        }
        changeArtists(rules)
        message(L("artistEdit.splitDone", name))
    }

    func pickArtistPhoto(_ card: ArtistCard) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = L("artistEdit.pickPhoto", card.name)
        panel.prompt = L("artistEdit.usePhoto")
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard choice == .OK, let url = panel.url else { return }
            let key = UUID().uuidString
            DispatchQueue.global(qos: .userInitiated).async {
                let image = LocalCover.store(url, key)
                DispatchQueue.main.async {
                    guard let self else { return }
                    guard let image else { self.message(L("artistEdit.couldntReadOrSaveThisPhoto"), .failure); return }
                    var rules = self.artistRules
                    rules.photos[card.id] = key
                    self.changeArtists(rules)
                    self.cacheOverride(image, key)
                }
            }
        }
    }
}
