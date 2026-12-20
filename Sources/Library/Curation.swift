import AppKit

extension CurationReceipt {
    static func url(_ id: UUID) -> URL { homeDir.appendingPathComponent("Curation-\(id.uuidString).json") }
}

extension Player {
    static let curationOfferKey = "PhonoCoveDidOfferCuration"

    func importMusic(_ sources: [URL]) {
        let demo = demoRoot.path + "/"
        let first = !UserDefaults.standard.bool(forKey: Self.curationOfferKey) &&
            library.indexedTracks.allSatisfy { $0.path.hasPrefix(demo) }
        library.add(sources) { [weak self] in
            guard first, let self, self.library.tracks.contains(where: { !$0.path.hasPrefix(demo) }) else { return }
            UserDefaults.standard.set(true, forKey: Self.curationOfferKey)
            guard self.curationWindow == nil else { return }
            self.curationOffer = .waiting
            self.presentCurationOffer()
        }
    }

    // When a folder was added from Settings, wait until the player is in front.
    func presentCurationOffer() {
        guard curationOffer == .waiting, !mini, !full, banner.isEmpty, !window.isMiniaturized,
              window.isKeyWindow || !window.isVisible else { return }
        guard !library.tracks.isEmpty else { curationOffer = nil; return }
        curationOffer = .visible
        root.needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.dismissCurationOffer()
        }
    }

    func dismissCurationOffer() {
        curationOffer = nil
        root.needsDisplay = true
    }

    func showCuration(review: Bool = false) {
        curationOffer = nil
        if curationWindow == nil {
            let session = CurationSession(self)
            curator = session
            curationWindow = CurationWindow(session)
            session.refresh()
        }
        if review {
            curationWindow?.showChanges()
            curationWindow?.render()
        }
        root.needsDisplay = true
        #if DEBUG
        if ProcessInfo.processInfo.environment["PHONOCOVE_TEST"] != nil { return }
        #endif
        if let window = curationWindow?.window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }
}

// A short-lived, main-thread coordinator. All album walks, comparisons and
// file operations are done on immutable snapshots on a serial utility queue.
final class CurationSession {
    weak var owner: Player?
    private let worker = DispatchQueue(label: "phonocove.curation", qos: .utility)
    private var generation = 0
    private(set) var audit: CurationAudit?
    private var cachedMemo: [String: AuditMemo]?
    private(set) var pending = [CurationSuggestion]() {
        didSet { owner?.root.needsDisplay = true }
    }
    private(set) var busy = false
    private(set) var committing = false
    var status = ""
    var state: CurationRules { owner?.prefs.curationRules ?? CurationRules() }
    init(_ player: Player) { owner = player }

    func update() {
        guard owner?.curator === self else { return }
        owner?.curationWindow?.render()
    }
    func current(_ player: Player, _ audit: CurationAudit) -> Bool {
        !player.library.scanning && player.revision == audit.index.revision &&
            player.catalog.byID.revision == player.revision &&
            player.albumRules == audit.albums && player.artistRules == audit.artists
    }
    func context() -> CurationContext? {
        guard !busy, let owner, let audit, current(owner, audit) else { return nil }
        return CurationContext(audit: audit, state: state, edits: owner.prefs.shelf.edits, pending: pending)
    }
    func libraryChanged() {
        guard !busy, let owner else { return }
        if let audit, current(owner, audit) {
            if status == L("curation.wait") { status = "" }
            owner.curationWindow?.updateScanStatus()
        } else { refresh() }
    }

    func refresh() {
        guard !busy, let player = owner else { return }
        guard !player.library.scanning && player.revision == player.catalog.byID.revision else {
            status = L("curation.wait"); update(); return
        }
        let index = player.catalog.byID, albums = player.albumRules, artists = player.artistRules
        let wall = player.catalog.completeAlbumRules == albums ? player.catalog.albums : []
        let rules = state, old = audit, suggestions = pending, edits = player.prefs.shelf.edits, cached = cachedMemo
        busy = true
        generation += 1
        update()
        worker.async { [weak self] in
            let url = homeDir.appendingPathComponent("CurationAudit.json")
            let previous = cached ?? (try? JSONDecoder().decode([String: AuditMemo].self, from: Data(contentsOf: url))) ?? [:]
            let (snapshot, memo) = CurationAudit.build(index, rules: albums, artists: artists, state: rules,
                                                       previous: previous, wall: wall)
            let remaining = CurationContext(audit: snapshot, state: rules, edits: edits, pending: [])
                .revalidate(suggestions, from: old)
            let changed = memo != previous
            DispatchQueue.main.async { [weak self] in
                guard let self, let owner = self.owner, owner.curator === self else { return }
                self.busy = false
                guard self.current(owner, snapshot), self.state == rules else { self.refresh(); return }
                self.audit = snapshot
                self.cachedMemo = memo
                self.pending = remaining
                if suggestions.count != remaining.count {
                    self.status = L("curation.stale", suggestions.count - remaining.count)
                } else if self.status == L("curation.wait") { self.status = "" }
                self.update()
                if changed {
                    self.worker.async {
                        do { try JSONEncoder().encode(memo).write(to: url, options: .atomic) }
                        catch {
                            DispatchQueue.main.async { [weak self] in
                                self?.cachedMemo = nil
                                self?.status = L("curation.cacheFailed"); self?.update()
                            }
                        }
                    }
                }
            }
        }
    }

    func saveRules(_ rules: CurationRules) {
        guard !busy, let owner, rules != state else { return }
        // A changed instruction may expose new information. Suspend access
        // before saving it, without invalidating the client's configuration.
        var next = owner.mcp.selection
        if next.enabled && next.permissions.curation {
            next.permissions.metadata = false
            next.permissions.proposals = false
            guard owner.saveSharing(next) else { status = L("sharing.saveError"); update(); return }
            status = L("sharing.rulesPaused")
        } else { status = "" }
        owner.prefs.curationRules = rules
        owner.save()
        refresh()
    }

    func suggest(_ ids: [Int]) {
        guard let view = context() else { return }
        busy = true
        update()
        worker.async { [weak self] in
            let additions = view.automatic(ids)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.owner?.curator === self else { return }
                self.busy = false
                guard self.context() != nil else { self.refresh(); return }
                self.pending.append(contentsOf: additions)
                self.generation += 1
                self.status = L("curation.generated", additions.count)
                if !additions.isEmpty { self.owner?.curationWindow?.showChanges() }
                self.update()
            }
        }
    }

    func reject(_ indices: [Int], lock: Bool) {
        guard !busy, let audit else { return }
        var rules = state
        for i in Set(indices).sorted(by: >) where pending.indices.contains(i) {
            let item = pending.remove(at: i)
            if lock, !item.relation, let key = audit.lockKey(item.target, field: item.field) {
                rules.protected.insert(key)
            }
        }
        generation += 1
        if rules != state { saveRules(rules) }
        update()
    }

    func commit(_ indices: [Int], undo: Bool = false) {
        guard let player = owner, let view = context() else { return }
        let ids = Set(indices), previous = player.prefs.curationReceipt
        let items = ids.sorted().compactMap { pending.indices.contains($0) ? pending[$0] : nil }
        guard undo ? previous != nil : (!items.isEmpty && items.count == ids.count) else { return }
        busy = true
        committing = true
        update()
        worker.async { [weak self] in
            var written: UUID?
            do {
                let receipt: CurationReceipt, result: Corrections
                if undo, let id = previous {
                    receipt = try JSONDecoder().decode(CurationReceipt.self, from: Data(contentsOf: CurationReceipt.url(id)))
                    result = try receipt.restore(view.edits, albums: view.audit.albums, artists: view.audit.artists)
                } else {
                    (result, receipt) = try view.prepare(items)
                    let id = UUID()
                    try JSONEncoder().encode(receipt).write(to: CurationReceipt.url(id), options: .atomic)
                    written = id
                }
                let key = written
                DispatchQueue.main.async { [weak self] in
                    guard let self, let owner = self.owner, owner.curator === self,
                          self.current(owner, view.audit), self.state == view.state, owner.prefs.curationReceipt == previous else {
                        if let key { self?.worker.async { try? FileManager.default.removeItem(at: CurationReceipt.url(key)) } }
                        self?.failed(true)
                        return
                    }
                    owner.updateLocalEdits(result)
                    if let albums = undo ? receipt.oldAlbums : receipt.newAlbums { owner.albumRules = albums }
                    if let artists = undo ? receipt.oldArtists : receipt.newArtists { owner.prefs.artistRules = artists }
                    owner.prefs.curationReceipt = key
                    owner.previousEdits = nil
                    owner.lastArtistEdit = nil
                    owner.gradientKey = ""
                    if !undo { for i in ids.sorted(by: >) { self.pending.remove(at: i) } }
                    self.generation += 1
                    self.status = undo ? L("curation.undone") : L("curation.applied", items.count)
                    self.committing = false
                    self.busy = false
                    owner.save(enqueueNow: true)
                    owner.recompute(index: true)
                    self.update()
                }
            } catch {
                let conflict = error is CurationFailure
                DispatchQueue.main.async { [weak self] in self?.failed(conflict) }
            }
        }
    }
    private func failed(_ conflict: Bool) {
        busy = false
        committing = false
        status = conflict ? L("curation.conflict") : L("curation.writeFailed")
        update()
        libraryChanged()
    }

    // Take the snapshot on the main thread. Validate on the bridge queue and
    // recheck the window, permissions and audit before accepting suggestions.
    func response(for request: MusicRPC.Request) -> (() -> Data?)? {
        guard let owner, let view = context() else { return nil }
        let permissions = owner.mcp.selection.permissions
        let revision = owner.mcp.revision, generation = self.generation
        return { [weak self] in
            view.respond(request, permissions: permissions) { changes in
                DispatchQueue.main.sync {
                    guard let self, let owner = self.owner, owner.curator === self, owner.musicBridge != nil,
                          owner.mcp.revision == revision, self.generation == generation,
                          self.context()?.audit.token == view.audit.token else { return false }
                    self.pending.append(contentsOf: changes)
                    self.generation += 1
                    self.update()
                    return true
                }
            }
        }
    }
}

extension CurationContext {
    // Rebind unselected suggestions to a new snapshot only if the target
    // still has the same members and the reviewed values are unchanged.
    func revalidate(_ items: [CurationSuggestion], from old: CurationAudit?) -> [CurationSuggestion] {
        guard let old, !items.isEmpty else { return [] }
        var positions = [String: Int]()
        for (i, edition) in audit.releases.enumerated() { positions[edition.key] = i }
        func mapped(_ ref: String) -> String? {
            if let i = old.resolve(ref, "p"), let j = audit.personNumbers[old.persons[i].id],
               old.persons[i].originals == audit.persons[j].originals { return audit.reference("p", j) }
            if let i = old.resolve(ref, "t"), let j = audit.index.locations[old.index.entries[i].id] {
                return audit.reference("t", j)
            }
            if let i = old.resolve(ref, "e"), let j = positions[old.releases[i].key],
               old.releases[i].rows.map({ old.index.entries[$0].id }) == audit.releases[j].rows.map({ audit.index.entries[$0].id }) {
                return audit.reference("e", j)
            }
            return nil
        }
        return items.compactMap { item in
            guard let target = mapped(item.target), let value = item.relation ? mapped(item.value) : item.value,
                  let checked = try? check(item.field, target, value, reason: item.reason, source: item.source, local: item.local),
                  checked.before == item.before, checked.after == item.after else { return nil }
            return checked
        }
    }
}
