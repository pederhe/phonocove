import AppKit

// An invisible row keeps its selection while searching another source.
final class CategoryFolderPicker: NSObject, NSSearchFieldDelegate {
    let list: ReviewTable
    let paths: [String]
    private let search = NSSearchField()
    private var hidden = Set<Int>()
    var selection: [String] { hidden.union(list.selection).sorted().map { paths[$0] } }

    init(_ paths: [String]) {
        self.paths = paths
        list = ReviewTable([(L("library.folders"), 722)], count: paths.count) { n, _ in paths[n] }
        super.init()
        search.delegate = self
        search.placeholderString = L("category.searchFolders")
        search.setAccessibilityLabel(L("category.searchFolders"))
    }
    func controlTextDidChange(_ obj: Notification) {
        filter(search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    func filter(_ query: String) {
        let chosen = hidden.union(list.selection)
        list.order = paths.indices.filter { query.isEmpty || paths[$0].localizedCaseInsensitiveContains(query) }
        hidden = chosen.subtracting(list.order)
        list.table.reloadData()
        let rows = IndexSet(list.order.indices.filter { chosen.contains(list.order[$0]) })
        list.table.selectRowIndexes(rows, byExtendingSelection: false)
        if !list.order.isEmpty { list.table.scrollRowToVisible(rows.first ?? 0) }
    }
    func choose(_ current: Set<String>) -> [String]? {
        let initial = IndexSet(paths.indices.filter { current.contains(paths[$0]) })
        switch list.show(L("category.choose"), L("category.chooseHint"),
                         [L("action.save"), L("browse.allSources")], initial: initial, search: search) {
        case 0: return selection
        case 1: return []
        default: return nil
        }
    }
}

// The picker is populated from the same snapshot as the album wall. In
// particular, editing an offline folder does not open a network connection.
final class CategoryEditor: NSObject {
    let view = NSView(frame: R(x: 0, y: 0, width: 642, height: 414))
    let name = NSTextField()
    private let activity = NSPopUpButton(), exclude = NSTextField()
    private let features = NSButton(), groupsButton = NSButton()
    private let summary = NSTextField(labelWithString: "")
    var preview: ((SavedCategory, @escaping (String) -> Void) -> Void)?
    private let location = NSTextField(labelWithString: "")
    private let quality = NSPopUpButton(), match = NSPopUpButton(), gaps = NSPopUpButton()
    private let text = NSTextField(), tag = NSTextField(), genre = NSTextField(), language = NSTextField()
    private let region = NSTextField(), composer = NSTextField(), from = NSTextField(), to = NSTextField()
    private let liked = NSButton(checkboxWithTitle: L("smart.favoritesOnly"), target: nil, action: nil)
    private let favorite = NSButton(checkboxWithTitle: L("smart.tracksFromFavoriteAlbums"), target: nil, action: nil)
    private var item: SavedCategory
    private let paths: () -> [String]

    init(_ item: SavedCategory, paths: @escaping () -> [String]) {
        self.item = item
        self.paths = paths
        super.init()
        let rule = item.rule, filters = rule.filters ?? SmartFilters()
        func row(_ title: String, _ control: NSControl, _ column: Int, _ n: Int) {
            let x = CGFloat(column * 327), y = CGFloat(381 - 37 * n)
            if !title.isEmpty {
                let caption = NSTextField(labelWithString: title)
                caption.frame = R(x: x, y: y + 2, width: 101, height: 22)
                caption.textColor = .secondaryLabelColor
                control.setAccessibilityLabel(title)
                view.addSubview(caption)
            }
            control.frame = R(x: x + (title.isEmpty ? 0 : 102), y: y, width: title.isEmpty ? 314 : 212, height: 26)
            view.addSubview(control)
        }
        name.stringValue = item.name
        row(L("smart.name"), name, 0, 0)
        name.frame.size.width = 537
        let choose = NSButton(title: L("category.choose"), target: self, action: #selector(pick))
        row(L("library.folders"), location, 0, 1)
        location.frame.size.width = 380
        location.lineBreakMode = .byTruncatingMiddle
        updateLocation()
        choose.frame = R(x: 483, y: 343, width: 160, height: 30)
        view.addSubview(choose)
        match.addItems(withTitles: [L("smart.allRules"), L("smart.anyRule")])
        match.selectItem(at: filters.any ? 1 : 0)
        row(L("smart.match"), match, 0, 2)
        quality.addItems(withTitles: Fidelity.allCases.map(\.label))
        quality.selectItem(at: Fidelity.allCases.firstIndex(of: rule.quality) ?? 0)
        row(L("smart.quality"), quality, 1, 2)
        text.stringValue = rule.text
        text.placeholderString = L("smart.songAlbumOrArtist")
        row(L("smart.keywords"), text, 0, 3)
        tag.stringValue = filters.tag
        row(L("collection.tags"), tag, 1, 3)
        genre.stringValue = filters.genre
        row(L("collection.genre"), genre, 0, 4)
        composer.stringValue = item.composer
        row(L("collection.composer"), composer, 1, 4)
        region.stringValue = item.region
        row(L("collection.region"), region, 0, 5)
        language.stringValue = filters.language
        row(L("collection.language"), language, 1, 5)
        from.stringValue = filters.since == 0 ? "" : String(filters.since)
        to.stringValue = filters.until == 0 ? "" : String(filters.until)
        row(L("smart.fromYear"), from, 0, 6)
        row(L("smart.toYear"), to, 1, 6)
        gaps.addItems(withTitles: SavedCategory.Gaps.allCases.map(\.label))
        gaps.selectItem(at: SavedCategory.Gaps.allCases.firstIndex(of: item.gaps) ?? 0)
        row(L("category.missing"), gaps, 0, 7)
        liked.state = rule.liked ? .on : .off
        favorite.state = filters.favoriteAlbum ? .on : .off
        activity.addItems(withTitles: [L("category.unrestricted")] + AlbumActivity.allCases.map(\.label))
        activity.selectItem(at: rule.albumActivity.flatMap { AlbumActivity.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        row(L("activity.title"), activity, 1, 7)
        exclude.stringValue = filters.exclude
        exclude.placeholderString = L("smart.songAlbumOrArtist")
        row(L("smart.exclude"), exclude, 0, 8)
        row("", liked, 1, 8)
        row("", favorite, 1, 9)
        let button = NSButton(title: L("category.preview"), target: self, action: #selector(showPreview(_:)))
        button.frame = R(x: 327, y: 4, width: 95, height: 30)
        view.addSubview(button)
        summary.frame = R(x: 428, y: 9, width: 212, height: 22)
        summary.font = .systemFont(ofSize: 12)
        view.addSubview(summary)
        let hint = NSTextField(wrappingLabelWithString: L("category.coverHint"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = R(x: 0, y: 33, width: 314, height: 41)
        view.addSubview(hint)
        features.target = self
        features.action = #selector(editFeatures)
        features.frame = R(x: 0, y: 4, width: 171, height: 30)
        view.addSubview(features)
        featureTitle()
        groupsButton.target = self
        groupsButton.action = #selector(showGroups)
        groupsButton.frame = R(x: 174, y: 4, width: 152, height: 30)
        view.addSubview(groupsButton)
        groupTitle()
    }

    private func groupTitle() {
        let n = item.rule.groups?.count ?? 0
        groupsButton.title = L("features.groups") + (n > 0 ? " (\(n))" : "…")
    }

    @objc private func showGroups() {
        let groups = item.rule.groups ?? []
        if groups.isEmpty { editGroup(nil); return }
        let menu = NSMenu()
        if groups.count < 8 { menu.option(L("groups.add")) { self.editGroup(nil) } }
        for (i, group) in groups.enumerated() {
            let mode = group.mode == .all ? L("smart.allRules") : group.mode == .any ? L("smart.anyRule") : L("smart.exclude")
            let terms = group.terms.map { $0.field.label + " · " + $0.value }.joined(separator: " / ")
            let label = terms.count > 50 ? String(terms.prefix(50)) + "…" : terms
            menu.option(mode + "  " + label) { self.editGroup(i) }
        }
        menu.show(relativeTo: groupsButton.bounds, in: groupsButton)
    }

    private func editGroup(_ position: Int?) {
        var groups = item.rule.groups ?? []
        let editor = GroupEditor(position.map { groups[$0] } ?? MatchGroup(mode: .any, terms: []))
        let dialog = NSAlert()
        dialog.messageText = L("features.groups")
        dialog.informativeText = L("groups.hint")
        dialog.accessoryView = editor.view
        dialog.addButton(withTitle: L("action.save"))
        dialog.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        if position != nil { dialog.addButton(withTitle: L("groups.remove")) }
        while true {
            switch dialog.runModal() {
            case .alertFirstButtonReturn:
                let group = editor.result()
                guard group.valid else { dialog.informativeText = L("groups.invalid"); continue }
                if let position { groups[position] = group } else { groups.append(group) }
            case .alertThirdButtonReturn:
                guard let position else { return }
                groups.remove(at: position)
            default: return
            }
            item.rule.groups = groups.isEmpty ? nil : groups
            summary.stringValue = ""
            groupTitle()
            return
        }
    }

    private func featureTitle() {
        features.title = L("features.title") + (item.rule.features == nil ? "…" : " ✓")
    }

    @objc private func editFeatures() {
        let editor = FeatureEditor(item.rule.features ?? FeatureFilter())
        let dialog = NSAlert()
        dialog.messageText = L("features.title")
        dialog.informativeText = L("features.hint")
        dialog.accessoryView = editor.view
        dialog.addButton(withTitle: L("action.save"))
        dialog.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        while dialog.runModal() == .alertFirstButtonReturn {
            let filter = editor.result()
            guard filter == FeatureFilter() || filter.valid else {
                dialog.informativeText = L("features.invalid")
                continue
            }
            item.rule.features = filter == FeatureFilter() ? nil : filter
            summary.stringValue = ""
            featureTitle()
            return
        }
    }

    @objc private func showPreview(_ button: NSButton) {
        guard let preview else { return }
        var sample = result()
        if sample.name.isEmpty { sample.name = L("category.preview") }
        guard sample.valid else { summary.stringValue = L("category.badRule"); return }
        summary.stringValue = "…"
        button.isEnabled = false
        preview(sample) { [weak self] text in
            button.isEnabled = true
            guard let self else { return }
            var current = self.result()
            if current.name.isEmpty { current.name = L("category.preview") }
            self.summary.stringValue = sample == current ? text : ""
        }
    }

    private func updateLocation() {
        location.stringValue = item.folders.isEmpty ? L("browse.allSources") :
            (item.folders.count == 1 ? item.folders[0] : L("category.folderCount", item.folders.count))
        location.toolTip = item.folders.joined(separator: "\n")
    }

    @objc private func pick() {
        let picker = CategoryFolderPicker(paths())
        guard let selection = picker.choose(Set(item.folders)) else { return }
        item.folders = selection
        updateLocation()
    }

    func result() -> SavedCategory {
        func trim(_ field: NSTextField) -> String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        func year(_ field: NSTextField) -> Int { trim(field).isEmpty ? 0 : Int(trim(field)) ?? -1 }
        var result = item
        result.name = trim(name)
        result.region = trim(region)
        result.composer = trim(composer)
        result.gaps = SavedCategory.Gaps.allCases[gaps.indexOfSelectedItem]
        var filters = result.rule.filters ?? SmartFilters()
        result.rule.albumActivity = activity.indexOfSelectedItem == 0 ? nil : AlbumActivity.allCases[activity.indexOfSelectedItem - 1]
        filters.exclude = trim(exclude)
        filters.any = match.indexOfSelectedItem == 1
        filters.genre = trim(genre)
        filters.language = trim(language)
        filters.tag = trim(tag)
        filters.since = year(from)
        filters.until = year(to)
        filters.favoriteAlbum = favorite.state == .on
        result.rule.text = trim(text)
        result.rule.liked = liked.state == .on
        result.rule.quality = Fidelity.allCases[quality.indexOfSelectedItem]
        result.rule.filters = filters == SmartFilters() ? nil : filters
        return result
    }
}

extension Player {
    func categoryDirectories(including paths: [String]) -> [String] {
        let roots = Set(library.roots)
        var all: Set<String>
        if let tree = catalog.folderTree, tree.roots == roots { all = tree.paths }
        else { all = FolderTree.directories(catalog.byID.entries, roots: roots) }
        all.formUnion(paths)
        return all.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func editCategory(_ initial: SavedCategory = SavedCategory(name: "")) {
        guard window.attachedSheet == nil else { return }
        let existing = prefs.browsing.saved.first { $0.id == initial.id }
        let editor = CategoryEditor(initial) { self.categoryDirectories(including: initial.folders) }
        editor.preview = { item, finish in
            let state = self.prefs, index = self.catalog.byID, missing = self.shelfRequest.missingCovers
            DispatchQueue.global(qos: .userInitiated).async {
                let tracks = item.select(index, state: state, missing: missing)
                let albums = Album.organize(tracks, rules: state.organization ?? AlbumRules())
                let text = L("category.matches", albumCountText(albums.count), songCountText(tracks.count))
                RunLoop.main.perform(inModes: [.common, .modalPanel]) { finish(text) }
            }
        }
        let alert = NSAlert()
        alert.messageText = existing == nil ? L("category.create") : L("category.edit")
        alert.informativeText = L("category.rulesHint")
        alert.accessoryView = editor.view
        alert.addButton(withTitle: L("action.save"))
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = editor.name
        while alert.runModal() == .alertFirstButtonReturn {
            let item = editor.result()
            guard item.valid else { alert.informativeText = L("category.invalid"); continue }
            if prefs.browsing.saved.contains(where: {
                $0.id != item.id && $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame
            }) {
                alert.informativeText = L("category.duplicate")
                continue
            }
            guard existing == prefs.browsing.saved.first(where: { $0.id == item.id }) else { return }
            saveCategory(item)
            return
        }
    }

    func pinCategory(_ path: String) {
        guard !path.isEmpty else { return }
        if let existing = prefs.browsing.saved.first(where: {
            $0.folders == [path] && $0.rule == SmartRule() && $0.gaps == .none && $0.region.isEmpty && $0.composer.isEmpty
        }) {
            navigate(categorySection, category: .custom(existing))
            return
        }
        let base = String(leaf(path).prefix(70))
        var name = base, n = 2
        while prefs.browsing.saved.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(base) (\(n))"
            n += 1
        }
        saveCategory(SavedCategory(name: name, folders: [path]))
    }

    func saveCategory(_ item: SavedCategory) {
        guard item.valid else { return }
        if let i = prefs.browsing.saved.firstIndex(where: { $0.id == item.id }) { prefs.browsing.saved[i] = item }
        else { prefs.browsing.saved.append(item) }
        let scope = CategoryScope.custom(item)
        if shelfRequest.category?.key == scope.key { shelfReady = false }
        prefs.browsing.positions[scope.key] = nil
        save()
        navigate(categorySection, category: scope)
    }

    func removeCategory(_ item: SavedCategory) {
        guard confirm(L("category.confirm", item.name), L("category.keepFiles"), L("category.remove")),
              let i = prefs.browsing.saved.firstIndex(of: item) else { return }
        let scope = CategoryScope.custom(item)
        prefs.browsing.saved.remove(at: i)
        prefs.browsing.positions[scope.key] = nil
        save()
        if inShelf && shelfRequest.category == scope {
            shelfReady = false
            navigate(categorySection)
        } else { recompute(); layout() }
    }
}

// Secondary editor keeps the main category sheet compact. The same filter
// value is serialized by the agent API and used for the local preview.
final class FeatureEditor {
    let view = NSView(frame: R(x: 0, y: 0, width: 470, height: 290))
    private let values = (0..<11).map { _ in NSTextField() }
    init(_ f: FeatureFilter) {
        let titles = [L("features.speed"), L("features.energy"), L("features.instrumental"), L("features.key"),
                      L("features.moods"), L("features.instruments"), L("features.styles"), L("features.scenes")]
        let bounds = [f.minBPM, f.maxBPM, f.minEnergy, f.maxEnergy, f.minInstrumentalness, f.maxInstrumentalness]
        let labels = [f.moods, f.instruments, f.styles, f.scenes]
        for (row, title) in titles.enumerated() {
            let y = CGFloat(258 - 36 * row)
            let caption = NSTextField(labelWithString: title)
            caption.frame = R(x: 0, y: y + 2, width: 141, height: 23)
            caption.textColor = .secondaryLabelColor
            view.addSubview(caption)
            if row < 3 {
                for n in 0...1 {
                    let i = row * 2 + n, field = values[i]
                    let hint = n == 0 ? L("features.min") : L("features.max")
                    field.setAccessibilityLabel(title + " " + hint)
                    field.placeholderString = hint
                    field.stringValue = bounds[i].map { String($0) } ?? ""
                    field.frame = R(x: 145 + CGFloat(n * 166), y: y, width: 156, height: 26)
                    view.addSubview(field)
                }
            } else {
                let field = values[row + 3]
                field.setAccessibilityLabel(title)
                field.stringValue = row == 3 ? (f.key ?? "") : (labels[row - 4]?.joined(separator: "; ") ?? "")
                field.frame = R(x: 145, y: y, width: 322, height: 26)
                view.addSubview(field)
            }
        }
    }

    func result() -> FeatureFilter {
        let fields = values.map { $0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        func number(_ i: Int) -> Double? {
            fields[i].isEmpty ? nil : Double(fields[i].replacingOccurrences(of: ",", with: ".")) ?? -1
        }
        func labels(_ i: Int) -> [String]? {
            guard !fields[i].isEmpty else { return nil }
            return fields[i].components(separatedBy: CharacterSet(charactersIn: ";；"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        return FeatureFilter(minBPM: number(0), maxBPM: number(1), minEnergy: number(2), maxEnergy: number(3),
                             minInstrumentalness: number(4), maxInstrumentalness: number(5),
                             key: fields[6].isEmpty ? nil : fields[6], moods: labels(7), instruments: labels(8),
                             styles: labels(9), scenes: labels(10))
    }
}

final class GroupEditor {
    let view = NSView(frame: R(x: 0, y: 0, width: 632, height: 258))
    private let mode = NSPopUpButton()
    private let modes: [MatchGroup.Mode] = [.all, .any, .none]
    private let fields = MatchGroup.Term.Field.allCases
    private var rows = [(NSPopUpButton, NSTextField)]()

    init(_ group: MatchGroup) {
        mode.addItems(withTitles: [L("smart.allRules"), L("smart.anyRule"), L("smart.exclude")])
        mode.selectItem(at: modes.firstIndex(of: group.mode) ?? 0)
        mode.frame = R(x: 0, y: 228, width: 200, height: 26)
        mode.setAccessibilityLabel(L("smart.match"))
        view.addSubview(mode)
        for i in 0..<12 {
            let entry = group.terms.indices.contains(i) ? group.terms[i] : nil
            let x = CGFloat((i / 6) * 322), y = CGFloat(190 - i % 6 * 37)
            let field = NSPopUpButton(), value = NSTextField()
            field.addItems(withTitles: fields.map(\.label))
            field.selectItem(at: fields.firstIndex(of: entry?.field ?? .genre) ?? 0)
            field.frame = R(x: x, y: y, width: 111, height: 26)
            value.frame = R(x: x + 117, y: y, width: 191, height: 26)
            value.setAccessibilityLabel(L("smart.keywords") + " \(i + 1)")
            value.stringValue = entry?.value ?? ""
            view.addSubview(field)
            view.addSubview(value)
            rows.append((field, value))
        }
    }

    func result() -> MatchGroup {
        let terms = rows.compactMap { field, input -> MatchGroup.Term? in
            let value = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : .init(field: fields[field.indexOfSelectedItem], value: value)
        }
        return MatchGroup(mode: modes[mode.indexOfSelectedItem], terms: terms)
    }
}
