import Cocoa

// One native table for long review lists. Keep the immutable row keys separate
// from the displayed order so duplicate queue entries can be moved individually.
final class ReviewTable: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    private var cell: (Int, Int) -> String
    private let dragType = NSPasteboard.PasteboardType("org.phonocove.review.row")
    var order: [Int]
    var selection: [Int] { table.selectedRowIndexes.map { order[$0] } }

    init(_ columns: [(String, Int)], count: Int, reorder: Bool = false, cell: @escaping (Int, Int) -> String) {
        order = Array(0..<count)
        self.cell = cell
        super.init()
        for (n, col) in columns.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(n)"))
            column.title = col.0
            column.width = CGFloat(col.1)
            table.addTableColumn(column)
        }
        table.rowHeight = 26
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.delegate = self
        table.dataSource = self
        table.style = .fullWidth
        if reorder {
            table.registerForDraggedTypes([dragType])
            table.setDraggingSourceOperationMask(.move, forLocal: true)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { order.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let key = column?.identifier, let n = Int(key.rawValue), order.indices.contains(row) else { return nil }
        let label = tableView.makeView(withIdentifier: key, owner: nil) as? NSTextField ?? NSTextField(labelWithString: "")
        label.identifier = key
        label.lineBreakMode = .byTruncatingMiddle
        label.stringValue = cell(order[row], n)
        label.toolTip = label.stringValue
        return label
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString("\(row)", forType: dragType)
        return item
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView === table else { return [] }
        table.setDropRow(row, dropOperation: .above)
        return .move
    }
    static func move(_ rows: IndexSet, in order: [Int], to end: Int) -> ([Int], IndexSet) {
        let insertion = end - rows.count(in: 0..<end)
        var updated = order.indices.filter { !rows.contains($0) }.map { order[$0] }
        updated.insert(contentsOf: rows.map { order[$0] }, at: insertion)
        return (updated, IndexSet(integersIn: insertion..<(insertion + rows.count)))
    }
    func tableView(_ view: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard info.draggingSource as? NSTableView === table, (0...order.count).contains(row) else { return false }
        let rows = IndexSet((info.draggingPasteboard.pasteboardItems ?? []).compactMap { Int($0.string(forType: dragType) ?? "") })
        guard !rows.isEmpty, rows.last! < order.count else { return false }
        let (updated, selected) = Self.move(rows, in: order, to: row)
        order = updated
        table.reloadData()
        table.selectRowIndexes(selected, byExtendingSelection: false)
        return true
    }
    func show(_ title: String, _ hint: String, _ actions: [String], initial: IndexSet = [],
              search: NSSearchField? = nil) -> Int {
        let alert = NSAlert()
        alert.messageText = "\(title)  ·  \(order.count)"
        alert.informativeText = hint
        let width = min(780, (NSScreen.main?.visibleFrame.width ?? 1100) - 230)
        let scroll = NSScrollView(frame: R(x: 0, y: 0, width: width, height: 338))
        table.frame.size = scroll.contentSize
        table.autoresizingMask = [.width]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.documentView = table
        scroll.borderType = .bezelBorder
        if let search {
            let body = NSView(frame: R(x: 0, y: 0, width: width, height: 378))
            search.frame = R(x: 0, y: 347, width: width, height: 28)
            body.addSubview(search)
            body.addSubview(scroll)
            alert.accessoryView = body
        } else { alert.accessoryView = scroll }
        for action in actions { alert.addButton(withTitle: action) }
        alert.addButton(withTitle: L("action.close")).keyEquivalent = "\u{1b}"
        if let search { alert.window.initialFirstResponder = search }
        else { alert.window.initialFirstResponder = table }
        table.reloadData()
        if let i = initial.first, initial.last! < order.count {
            table.selectRowIndexes(initial, byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}

extension Player {
    func reviewLocalChanges() {
        review(L("libraryTools.localEdits"), catalog.byID.entries.filter { prefs.shelf.edits[$0.id] != nil })
    }

    func ratedSongs() {
        review(L("libraryTools.ratedSongsLabel"), catalog.byID.entries.filter { prefs.shelf.ratings[$0.id] != nil })
    }

    func libraryTools() -> NSMenu {
        let menu = NSMenu()
        menu.option(L("curation.title")) { self.showCuration() }
        menu.option(L("libraryTools.favoriteAlbums")) { self.favoriteRecords() }
        menu.option(L("libraryTools.ratedSongs")) { self.ratedSongs() }
        menu.sep()
        menu.option(L("libraryTools.relinkMissingTracks")) { self.reviewLinks() }
        menu.sub(L("libraryTools.duplicatesAndEditions"), duplicateOptions())
        analysisActions(menu)
        menu.sep()
        menu.option(L("libraryTools.libraryHealth")) { self.healthMenu().show() }
        menu.option(L("libraryTools.locallyEditedSongs")) {
            self.reviewLocalChanges()
        }
        menu.option(L("libraryTools.undoLastMetadataEdit")) { self.undoMetadataEdit() }
        return menu
    }

    func undoMetadataEdit() {
        guard let changes = previousEdits else { message(L("libraryTools.noEditsToUndo")); return }
        previousEdits = nil
        prefs.shelf.edits = changes
        recompute(index: true)
        save()
        message(L("libraryTools.lastMetadataEditUndone"), .success)
    }

    func duplicateOptions() -> NSMenu {
        let duplicates = NSMenu()
        for (i, label) in [L("libraryTools.identicalFilesAndSegments"), L("libraryTools.differentFilesWithIdenticalAudio"), L("libraryTools.editionsWithMatchingTitles")].enumerated() {
            duplicates.option(label) { self.duplicateReport(i) }
        }
        return duplicates
    }

    func healthMenu() -> NSMenu {
        let menu = NSMenu()
        let items = catalog.byID.entries
        var numbers = [String: Int]()
        func key(_ t: Track) -> String { "\(t.albumID)|\(t.disc)|\(t.number)" }
        for t in items where t.number > 0 { numbers[key(t), default: 0] += 1 }
        func row(_ name: String, _ match: (Track) -> Bool) {
            let filtered = items.filter(match)
            menu.option("\(name)  ·  \(filtered.count)") { self.review(name, filtered) }
        }
        row(L("libraryTools.missingOriginalYear")) { $0.year <= 0 }
        row(L("libraryTools.yearAvailableFromFolder")) { $0.year <= 0 && $0.suggestedYear != nil }
        row(L("libraryTools.folderAndOriginalYearsDiffer")) { $0.year > 0 && $0.suggestedYear != nil && $0.suggestedYear != $0.year }
        row(L("libraryTools.missingTrackNumber")) { $0.number <= 0 }
        row(L("libraryTools.duplicateTrackNumbersOnDisc")) { (numbers[key($0)] ?? 0) > 1 }
        row(L("libraryTools.unknownArtistOrTitle")) { $0.artist == "未知艺人" || $0.title.isEmpty || $0.album.isEmpty }
        menu.option(L("libraryTools.checkAlbumArtwork")) { self.inspectCovers() }
        let bad = library.failures + library.offline.sorted()
        menu.option(L("libraryTools.unrecognizedDamagedOrOffline", bad.count)) {
            let list = ReviewTable([(L("libraryTools.status"),120), (L("libraryTools.fileOrSource"),615)], count: bad.count) { i, j in
                j == 1 ? bad[i] : (self.library.offline.contains(bad[i]) ? L("libraryTools.offline") : L("libraryTools.readFailed"))
            }
            if list.show(L("libraryTools.lastScan"), L("libraryTools.offlineSourcesKeepTheirCachedIndex"), [L("menu.refreshLibrary")]) == 0 {
                self.library.refresh()
            }
        }
        return menu
    }

    func inspectCovers() {
        guard !checkingCovers else { return }
        checkingCovers = true
        page.needsDisplay = true
        let records = Album.organize(catalog.byID.entries, rules: prefs.organization ?? AlbumRules()).flatMap(\.versions)
        var missing = [Track]()
        func inspect(_ n: Int) {
            guard n < records.count else {
                checkingCovers = false
                checkedCovers = true
                shelfRequest.missingCovers = Set(missing.map(\.albumID))
                if inCustomShelf { recompute() }
                review(L("libraryTools.missingArtwork"), missing, covers: true)
                return
            }
            let t = records[n].first.albumCoverTrack
            if n % 30 == 0 { message(L("libraryTools.artProgress", n, records.count)) }
            if library.offline.contains(where: { CategoryScope.includes(t.path, under: $0) })
                || !library.canAccess(t.path) || art(t) != nil {
                DispatchQueue.main.async { inspect(n + 1) }
                return
            }
            library.art(t) { image in
                if image == nil { missing.append(t) }
                inspect(n + 1)
            }
        }
        inspect(0)
    }

    func review(_ title: String, _ songs: [Track], covers: Bool = false) {
        guard !songs.isEmpty else { message(L("libraryTools.noSongsIn", title)); return }
        let items = songs.sorted { $0.albumID == $1.albumID ? trackOrder($0,$1) : $0.albumID < $1.albumID }
        let list = ReviewTable([(L("field.song"),164),(L("field.artist"),100),(L("field.album"),160),(L("collection.track"),50),(L("libraryTools.original"),52),(L("analysis.edition"),52),(L("libraryTools.folder"),52),(L("analysis.file"),270)],
                               count: items.count) { i, j in
            let t = items[i]
            return [t.title, t.displayArtist, t.album, t.field("number"), t.field("year"), t.field("edition"),
                    t.suggestedYear.map(String.init) ?? "", t.path][j]
        }
        let action = list.show(title, L("libraryTools.holdOrToSelectMultipleTracks"),
                               [L("analysis.editInfo"), L("libraryTools.useFolderYear"), covers ? L("libraryTools.chooseArtwork") : L("libraryTools.reorderDisc"), L("libraryTools.showInFinder")], initial: [0])
        let picked = list.selection.map { items[$0] }
        guard let t = picked.first else { return }
        switch action {
        case 0: editTags(picked)
        case 1: correctYears(picked)
        case 2:
            if covers { pickArtwork(Album(first: t, songs: [t], title: t.album, choice: t.albumID)) }
            else { orderDisc(t) }
        case 3: revealSong(t)
        default: break
        }
    }

    func orderDisc(_ t: Track) {
        let items = catalog.byID.entries.filter { $0.albumID == t.albumID && $0.disc == t.disc }.sorted(by: trackOrder)
        guard !items.isEmpty else { return }
        let list = orderTable(items)
        guard list.show("\(t.album) · CD \(t.disc)", L("libraryTools.dragOneOrMoreTracksInto"), [L("libraryTools.saveOrder")]) == 0 else { return }
        var changes = Corrections()
        for (offset, i) in list.order.enumerated() { changes[items[i].id] = ["number": String(offset + 1)] }
        correct(changes)
    }

    func orderTable(_ items: [Track]) -> ReviewTable {
        ReviewTable([(L("libraryTools.oldNo"),60),(L("field.song"),210),(L("field.artist"),150),(L("field.album"),190),(L("relink.duration"),70)], count: items.count, reorder: true) { i,j in
            let t = items[i]
            return ["\(i + 1)", t.title, t.displayArtist, t.album, clock(t.duration)][j]
        }
    }
}
