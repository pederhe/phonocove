import AppKit

final class EditionPanel: NSPanel {
    let list: ReviewTable
    let primary = NSButton()
    let prefer = NSButton()
    private let report: EditionComparison

    init(_ album: Album, report: EditionComparison) {
        self.report = report
        let cells = report.rows.map(\.cells)
        let width = min(860, (NSScreen.main?.visibleFrame.width ?? 1000) - 56)
        let height = min(310, 43 + CGFloat(cells.count) * 34)
        let columns = [(L("analysis.edition"), max(220, Int(width) - 576)), (L("analysis.crestFactor"), 80),
                       ("LUFS", 58), (L("edition.plateau"), 103), (L("analysis.bitsUsed"), 72), (L("edition.band"), 121)]
        list = ReviewTable(columns, count: cells.count) { i, j in cells[i][j] }
        let frame = R(x: 0, y: 0, width: width, height: height + 226)
        super.init(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        let surface = Surface(frame: frame)
        contentView = surface
        title = L("edition.compare", album.title)
        let recommended = report.recommendation != nil
        surface.paint = { view in
            Color.windowBackgroundColor.setFill()
            view.bounds.fill()
            let tint = recommended ? linkBlue : pale
            box(R(x: 22, y: 18, width: 38, height: 38), 10, tint.withAlphaComponent(0.11))
            icon("waveform", R(x: 29, y: 24, width: 24, height: 26), 18, tint, .semibold)
            box(R(x: 0, y: view.bounds.height - 63, width: view.bounds.width, height: 1), 0, edge)
        }
        func caption(_ text: String, _ rect: R, _ size: CGFloat, _ bold: Bool = false) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            label.textColor = bold ? .labelColor : .secondaryLabelColor
            label.frame = rect
            label.toolTip = text
            surface.addSubview(label)
        }
        caption(title, R(x: 72, y: 15, width: width - 96, height: 24), 17, true)
        caption(report.summary, R(x: 72, y: 42, width: width - 96, height: 40), 13)
        let scroll = NSScrollView(frame: R(x: 22, y: 87, width: width - 44, height: height))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let table = list.table
        table.frame.size = scroll.contentSize
        table.rowHeight = 32
        table.autoresizingMask = [.width]
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        scroll.documentView = table
        surface.addSubview(scroll)
        table.reloadData()
        let current = report.rows.firstIndex { $0.edition.id == album.choice } ?? 0
        let index = report.recommendation ?? current
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        initialFirstResponder = table
        caption(L("edition.method", report.matched), R(x: 23, y: height + 100, width: width - 46, height: 55), 12)
        var right = width - 18
        func button(_ control: NSButton, _ title: String, _ tag: Int, key: String = "") {
            control.bezelStyle = .rounded
            control.title = title
            control.tag = tag
            control.keyEquivalent = key
            control.target = self
            control.action = #selector(finish(_:))
            control.sizeToFit()
            right -= control.frame.width
            control.frame.origin = P(x: right, y: frame.height - 32 - control.frame.height / 2)
            right -= 8
            surface.addSubview(control)
        }
        button(primary, report.missing.isEmpty ? L("analysis.matchedAB") : L("analysis.analyze"), 1)
        button(prefer, L("edition.prefer"), 2)
        button(NSButton(), L("edition.tracks"), 3)
        let close = NSButton()
        button(close, L("action.close"), 0, key: "\u{1b}")
        close.frame.origin.x = 18
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                                               name: NSTableView.selectionDidChangeNotification, object: table)
        selectionChanged()
    }

    @objc private func selectionChanged() {
        prefer.isEnabled = list.selection.count == 1
        prefer.toolTip = L("edition.chooseOne")
        primary.isEnabled = !report.missing.isEmpty || report.audition(list.selection) != nil
        primary.toolTip = primary.isEnabled ? nil : L("edition.chooseTwo")
    }
    @objc private func finish(_ sender: NSButton) {
        sheetParent?.endSheet(self, returnCode: NSApplication.ModalResponse(rawValue: sender.tag))
    }
}

extension Player {
    func compareEditions(_ album: Album) {
        let songs = album.versions.isEmpty ? album.songs : album.versions.flatMap(\.songs)
        guard album.versions.count > 1 else { measurements(songs); return }
        let report = EditionComparison(album, labels: albumRules.labels, measurements: prefs.shelf.measurements)
        let panel = EditionPanel(album, report: report)
        window.beginSheet(panel) { [weak self] response in
            guard let self else { return }
            let selection = panel.list.selection
            switch response.rawValue {
            case 1 where !report.missing.isEmpty:
                self.analyze(report.missing, force: true, revisit: album.familyID)
            case 1:
                if let pair = report.audition(selection) { self.startComparison(pair) }
            case 2:
                if selection.count == 1, let i = selection.first {
                    self.changeEdition(album, report.rows[i].edition.id, remember: true)
                }
            case 3: self.measurements(songs)
            default: break
            }
        }
    }
}
