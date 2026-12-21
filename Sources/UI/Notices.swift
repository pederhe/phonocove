import AppKit

// Short confirmations and actionable problems have separate lifetimes. A new
// track or a routine confirmation must not dismiss an unresolved problem.
final class PlayerNotice: NSView {
    enum Kind {
        case info, success, progress, warning, inlineWarning, failure, musicFailure

        var persistent: Bool { self == .failure || self == .musicFailure }
        var card: Bool { persistent || self == .warning }
    }

    typealias Action = (title: String, run: (Player) -> Void)
    private weak var player: Player?
    private let title = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    let button = NSButton()
    private let close = NSButton()
    private var action: Action?
    private(set) var kind = Kind.info
    var text: String { body.stringValue }
    private var timer: Timer?
    private var remaining: TimeInterval = 0
    private var hovered = false
    private var compact = false
    override var isFlipped: Bool { true }

    init(_ owner: Player) {
        player = owner
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        layer?.shadowOpacity = 0.24
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for control in [button, close] {
            control.isBordered = false
            control.target = self
            control.setButtonType(.momentaryChange)
        }
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("action.close"))
        close.toolTip = L("action.close")
        close.action = #selector(dismiss)
        button.action = #selector(performAction)
        for view in [title, body, button, close, spinner] as [NSView] { addSubview(view) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, _ kind: Kind, seconds: Double = 0, action: Action? = nil) {
        let duplicate = self.text == text && self.kind == kind && self.action?.title == action?.title
        self.action = action
        guard !duplicate else { return }
        let animate = self.text.isEmpty || self.kind != kind
        timer?.invalidate()
        timer = nil
        self.kind = kind
        title.stringValue = kind == .musicFailure ? L("notice.musicFailure")
            : (kind == .warning ? L("notice.warning") : L("notice.failure"))
        body.stringValue = text
        toolTip = text
        button.title = action?.title ?? ""
        button.isHidden = action == nil
        close.isHidden = kind == .progress
        remaining = seconds
        player?.layoutNotices()
        resume()
        if animate && !isHidden && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = kind.card ? -6 : 8
            slide.toValue = 0
            slide.duration = 0.17
            layer?.add(slide, forKey: "arrival")
        }
    }

    private func resume() {
        guard !hovered, remaining > 0, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            self?.dismiss()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        if let timer {
            remaining = max(0.5, timer.fireDate.timeIntervalSinceNow)
            timer.invalidate()
            self.timer = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        resume()
    }

    @objc func dismiss() {
        guard !text.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        remaining = 0
        hovered = false
        body.stringValue = ""
        action = nil
        player?.layoutNotices()
        if let player {
            player.settingsWindow?.showMessage(player.banner)
            player.root.needsDisplay = true
            player.presentCurationOffer()
        }
    }

    @objc private func performAction() {
        guard let action, let player else { return }
        if kind != .progress { dismiss() }
        action.run(player)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private var light: Bool {
        let night = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return kind.card ? !night : night
    }

    private func updateColors() {
        let fg = light ? rgb(0x17202C) : rgb(0xFAFAFC)
        spinner.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        title.textColor = fg
        body.textColor = fg.withAlphaComponent(kind.card && !compact ? 0.87 : 1)
        close.contentTintColor = fg.withAlphaComponent(0.72)
        button.attributedTitle = NSAttributedString(string: button.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: light ? rgb(0x005DBE) : rgb(0x87CAFF)
        ])
        needsDisplay = true
    }

    func place(in area: R, compact: Bool, visible: Bool) {
        isHidden = text.isEmpty || !visible
        if !isHidden && kind == .progress { spinner.startAnimation(nil) }
        else { spinner.stopAnimation(nil) }
        guard !isHidden else { return }
        self.compact = compact
        let card = kind.card && !compact
        title.isHidden = !card
        let size: CGFloat = compact || card ? 13 : 15
        let weight: NSFont.Weight = card ? .regular : .medium
        body.font = .systemFont(ofSize: size, weight: weight)
        body.maximumNumberOfLines = compact ? 1 : 6
        body.lineBreakMode = compact ? .byTruncatingTail : .byWordWrapping
        updateColors()
        let actionWidth = action == nil ? 0 : width(button.title, 13, .semibold) + 18
        let left: CGFloat = compact ? 28 : 46
        let right: CGFloat = card ? 18 : (close.isHidden ? 12 : 36) + actionWidth
        let w = card ? min(354, area.width) : min(area.width, ceil(width(text, size, weight)) + left + right + 6)
        let span = max(1, w - left - right)
        let measured = body.cell!.cellSize(forBounds: R(x: 0, y: 0, width: span, height: 400))
        let lines = compact ? 20 : min(120, ceil(measured.height) + 2)
        let h: CGFloat = compact ? 26 : card ? 51 + lines + (action == nil ? 0 : 30) : max(52, lines + 24)
        frame = R(x: card ? area.maxX - w : floor(area.midX - w / 2), y: card ? area.minY : area.maxY - h,
                  width: w, height: h)
        title.frame = R(x: left, y: 12, width: span - 20, height: 20)
        body.frame = R(x: left, y: card ? 37 : floor((h - lines) / 2), width: span, height: lines)
        button.frame = R(x: card ? left - 7 : w - right, y: card ? h - 37 : (h - 26) / 2, width: actionWidth, height: 26)
        close.frame = R(x: w - 32, y: card ? 9 : (h - 26) / 2, width: 26, height: 26)
        spinner.frame = R(x: compact ? 7 : 15, y: (h - 16) / 2, width: 16, height: 16)
    }

    override func draw(_ dirtyRect: R) {
        let background = light ? rgb(0xFAFAFC) : rgb(0x303139)
        box(bounds.insetBy(dx: 0.5, dy: 0.5), compact ? 11 : 15, background,
            light ? rgb(0, 0.15) : rgb(0xFFFFFF, 0.2))
        let name: String, tint: Color
        switch kind {
        case .progress: return
        case .info: name = "info.circle"; tint = light ? rgb(0x0066C5) : rgb(0x75BDFF)
        case .success: name = "checkmark.circle"; tint = light ? rgb(0x087E46) : rgb(0x59DB95)
        case .warning, .inlineWarning: name = "exclamationmark.triangle"; tint = light ? rgb(0xA75300) : rgb(0xFFBD57)
        case .failure, .musicFailure: name = "exclamationmark.circle"; tint = light ? rgb(0xC42C36) : rgb(0xFF857E)
        }
        let y: CGFloat = kind.card && !compact ? 22 : bounds.midY
        icon(name, R(x: compact ? 5 : 12, y: y - 12, width: compact ? 18 : 24, height: 24), compact ? 14 : 19, tint)
    }
}

extension Player {
    var banner: String { issue.text.isEmpty ? feedback.text : issue.text }

    func message(_ text: String, _ kind: PlayerNotice.Kind = .info, seconds: Double? = nil,
                 action: PlayerNotice.Action? = nil) {
        // A device warning still needs to be seen while a retry is pending.
        let inline = kind == .warning && issue.kind.persistent && !issue.text.isEmpty
        let view = kind.card && !inline ? issue : feedback
        let duration = kind.persistent ? 0 : seconds ?? (kind == .warning ? 8 : kind == .success ? 3 : 4)
        view.show(text, inline ? .inlineWarning : kind, seconds: duration, action: action)
        settingsWindow?.showMessage(banner)
        root.needsDisplay = true
    }

    func layoutNotices() {
        let bounds = root.bounds
        guard bounds.width > 200 else { return }
        let bottom: R
        if mini {
            bottom = R(x: 89, y: 0, width: bounds.width - 134, height: 27)
        } else {
            let center = full ? bounds.midX : bar.frame.midX
            let w = min(590, bounds.width - (full ? 80 : left + 56))
            // The VU seek bar runs the width of the deck. Keep transient
            // notices over its noninteractive nameplate, clear of the controls.
            let limit = showingVU ? vuLayout.panel.maxY + 6 : (full ? bounds.height - 90 : bar.frame.minY - 5)
            bottom = R(x: center - w / 2, y: 0, width: w, height: limit)
        }
        // Leave the page header and its first row of controls accessible.
        let corner = R(x: 0, y: full ? 56 : 158, width: bounds.width - 34, height: bounds.height)
        issue.place(in: mini ? bottom : corner, compact: mini, visible: true)
        feedback.place(in: bottom, compact: mini, visible: !mini || issue.isHidden)
        let onCard = music.task?.station.map(stationCardVisible) ?? false
        activity.place(in: bottom, compact: mini, visible: !onCard && feedback.isHidden && (!mini || issue.isHidden))
    }

    func updateActivity() {
        if let job = music.task {
            let progress = job.station.map { request in
                let name = request.count > 28 ? String(request.prefix(28)) + "…" : request
                return L("music.stationProgress", name)
            } ?? L("music.generating")
            activity.show(progress, .progress, action: (L("action.cancel"), { $0.cancelGeneration(job) }))
        } else if library.scanning {
            activity.show(library.status, .progress, action: (L("menu.stopScan"), { $0.library.cancel() }))
        } else {
            activity.dismiss()
        }
    }

    func dismissMusicNotices() {
        if issue.kind == .musicFailure { issue.dismiss() }
        feedback.dismiss()
    }
}
