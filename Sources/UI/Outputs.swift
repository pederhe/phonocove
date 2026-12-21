import Cocoa

extension Player {
    func outputs() {
        if let old = outputPopover, old.isShown {
            old.performClose(nil)
            return
        }
        guard let anchor = window?.contentView, anchor.window != nil else { return }
        let panel = NSPopover()
        outputPopover = panel
        panel.behavior = .transient
        panel.appearance = window.appearance ?? NSApp.appearance
        panel.contentViewController = OutputPanel(player: self)
        let bounds = anchor.bounds
        let x = max(18, bar.frame.maxX - 160)
        let offset = mini ? bounds.height - 6 : 75
        let y = anchor.isFlipped ? bounds.maxY - offset : bounds.minY + offset
        let area = R(x: x - 13, y: y - 4, width: 26, height: 8)
        panel.show(relativeTo: area, of: anchor, preferredEdge: anchor.isFlipped ? .minY : .maxY)
    }

    func confirmDoPVolume(_ warning: DoPVolumeCheck.Warning = .device) -> Bool {
        #if DEBUG
            if simulatePlayback { return simulatedDoPResponse?(warning) ?? false }
        #endif
        let playback = prefs.dop
        let alert = NSAlert()
        alert.alertStyle = .warning
        let name = prefs.name.isEmpty ? L("output.selectedUSBDevice") : prefs.name
        alert.messageText = playback ? L("output.playDSDDirectlyThrough", name) : L("output.enableDSDPassthroughFor", name)
        let mode = playback ? "" : L("output.enablingPassthroughAlsoEnablesExclusiveOutput")
        switch warning {
        case .device: alert.informativeText = L("dop.volumeWarning", mode)
        case .lowPCM(let gain): alert.informativeText = L("dop.lowPCMWarning", OutputPath.percent(gain))
        }
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: playback ? L("output.volumeIsLowPlay") : L("output.volumeIsLowEnable"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    #if DEBUG
        func testOutputPanel(_ device: OutputDevice, live: LiveAudio? = nil) -> NSViewController {
            let panel = OutputPanel(player: self, preview: live)
            panel.loadTestDevice(device)
            return panel
        }
    #endif
}

/// The whole row is a keyboard-accessible toggle with a blue indicator.
private final class OutputToggle: NSButton {
    var detail = "" {
        didSet {
            guard oldValue != detail else { return }
            setAccessibilityHelp(detail)
            needsDisplay = true
        }
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let w = bounds.width
        let tint = isEnabled ? ink : .disabledControlTextColor
        label(title, R(x: 0, y: 4, width: w - 48, height: 19), 13, tint, .medium)
        label(detail, R(x: 0, y: 24, width: w - 48, height: 18), 11, pale)
        let r = R(x: w - 35, y: 13, width: 35, height: 20)
        let fill = on ? accent : ink.withAlphaComponent(dark ? 0.23 : 0.17)
        box(r, 10, isEnabled ? fill : soft, edge)
        let knob = R(x: on ? r.maxX - 18 : r.minX + 2, y: r.minY + 2, width: 16, height: 16)
        box(knob, 8, .white.withAlphaComponent(isEnabled ? 1 : 0.55), nil, shadow: isEnabled ? 1.5 : 0)
        if isHighlighted { box(r, 10, .black.withAlphaComponent(0.12)) }
    }
}

final class OutputPanel: NSViewController, NSMenuDelegate {
    private weak var player: Player?
    private let preview: LiveAudio?
    private let surface: Surface
    private let embedded: Bool
    private let picker = NSPopUpButton(frame: R(x: 130, y: 54, width: 272, height: 28), pullsDown: false)
    private let exclusive = OutputToggle(), match = OutputToggle(), dop = OutputToggle()
    private var timer: Timer?
    private var updating = false, tracking = false, ready = false, pausedForChange = false
    private var devices = [OutputDevice]()
    private var defaultID = ""

    init(player: Player, preview: LiveAudio? = nil, settingsWidth: CGFloat? = nil) {
        embedded = settingsWidth != nil
        // In Settings the window supplies the heading and close control.
        surface = Surface(frame: R(x: 0, y: 0, width: settingsWidth ?? 420, height: embedded ? 490 : 532))
        self.player = player
        self.preview = preview
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    #if DEBUG
        func loadTestDevice(_ device: OutputDevice) {
            _ = view
            defaultID = device.uid
            devices = [device]
            ready = true
            updatePicker()
            updateMode()
        }
    #endif

    override func loadView() {
        view = surface
        surface.paint = { [weak self] view in self?.draw(view) }
        if embedded {
            surface.bounds.origin.y = 43
            picker.frame.size.width = surface.bounds.width - picker.frame.minX - 18
        } else {
            let close = NSButton(
                image: NSImage(systemSymbolName: "xmark", accessibilityDescription: L("action.close"))!,
                target: self, action: #selector(dismissPanel))
            close.frame = R(x: surface.bounds.width - 43, y: 11, width: 25, height: 25)
            close.contentTintColor = .secondaryLabelColor
            close.isBordered = false
            close.toolTip = L("action.close")
            close.keyEquivalent = "\u{1b}"
            surface.addSubview(close)
        }

        picker.font = .systemFont(ofSize: 13, weight: .medium)
        picker.target = self
        picker.action = #selector(selectDevice)
        picker.autoenablesItems = false
        picker.menu?.delegate = self
        picker.cell?.lineBreakMode = .byTruncatingMiddle
        picker.setAccessibilityLabel(L("output.outputDevice"))
        picker.addItem(withTitle: L("output.findingDevices"))
        picker.isEnabled = false
        surface.addSubview(picker)

        func addSwitch(_ button: OutputToggle, _ title: String, _ y: CGFloat) {
            button.frame = R(x: 21, y: y, width: surface.bounds.width - 42, height: 46)
            button.setButtonType(.toggle)
            button.isBordered = false
            button.title = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(changeMode(_:))
            surface.addSubview(button)
        }
        addSwitch(exclusive, L("output.exclusiveOutput"), 88)
        addSwitch(match, L("output.matchSampleRate"), 136)
        addSwitch(dop, L("output.dsdPassthroughDoP"), 184)
        let info = NSButton(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: L("output.howToCheckTheSignalPath"))!,
                            target: self, action: #selector(explainPath))
        info.isBordered = false
        info.frame = R(x: 25 + width(L("output.signalPath"), 14, .semibold), y: 245, width: 23, height: 23)
        info.contentTintColor = .secondaryLabelColor
        info.toolTip = L("output.howToCheckTheSignalPath")
        surface.addSubview(info)
        updateMode()
    }

    @objc private func explainPath() {
        dismissPanel()
        let alert = NSAlert()
        alert.messageText = L("output.checkingTheSignalPath")
        alert.informativeText = L("output.signalPathHelp")
        alert.addButton(withTitle: L("action.ok"))
        alert.runModal()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if !embedded { startMonitoring() }
    }

    func startMonitoring() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.2
    }
    override func viewWillDisappear() {
        stopMonitoring()
        super.viewWillDisappear()
    }
    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }
    @objc private func dismissPanel() {
        if !embedded { player?.outputPopover?.performClose(nil) }
    }

    func syncSettings() {
        guard !tracking, ready, let player else { return }
        if picker.selectedItem?.representedObject as? String != player.prefs.uid { updatePicker() }
        updateMode()
    }
    func menuWillOpen(_ menu: NSMenu) { tracking = true }
    func menuDidClose(_ menu: NSMenu) { tracking = false }

    private func refresh() {
        guard !updating, !tracking else { return }
        updating = true
        player?.engine.refreshOutput { [weak self] in self?.surface.needsDisplay = true }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let current = AudioEngine.devices()
            let uid = AudioEngine.defaultUID()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updating = false
                guard !self.tracking else { return }
                let changed =
                    !self.ready || self.defaultID != uid
                    || !self.devices.elementsEqual(current, by: { $0.uid == $1.uid && $0.name == $1.name })
                self.devices = current
                self.defaultID = uid
                self.ready = true
                if changed { self.updatePicker() }
                self.syncSettings()
            }
        }
    }
    private func device(_ uid: String) -> OutputDevice? {
        devices.first { $0.uid == (uid.isEmpty ? defaultID : uid) }
    }
    private func updatePicker() {
        guard let prefs = player?.prefs, let menu = picker.menu else { return }
        menu.removeAllItems()
        func add(_ uid: String, _ name: String, enabled: Bool = true) {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.representedObject = uid
            item.isEnabled = enabled
            menu.addItem(item)
            if uid == prefs.uid { picker.select(item) }
        }
        add("", L("player.systemDefault") + (device("").map { " · " + $0.name } ?? ""))
        if !devices.isEmpty { menu.addItem(.separator()) }
        for d in devices { add(d.uid, d.name) }
        if !prefs.uid.isEmpty && device(prefs.uid) == nil {
            add(prefs.uid, (prefs.name.isEmpty ? L("output.previousDevice") : prefs.name) + L("output.disconnectedLabel"), enabled: false)
        }
        picker.isEnabled = true
        picker.toolTip = picker.selectedItem?.title
    }

    // The system default can switch to speakers at any time. DoP is opt-in
    // for one named USB device, even when the current default is that DAC.
    private func dopDevice(_ uid: String) -> OutputDevice? {
        guard !uid.isEmpty, let selected = device(uid), selected.hasDoPCarrier else { return nil }
        return selected
    }
    private func updateMode() {
        guard let prefs = player?.prefs else { return }
        exclusive.state = prefs.exclusive ? .on : .off
        exclusive.detail = prefs.dop ? L("output.disablingExclusiveOutputAlsoDisablesDoP") : L("output.onlyPhonoCoveUsesThisDeviceDuring")
        if prefs.automaticExclusive == true && !prefs.dop { exclusive.detail = L("signal.preferExclusive") }
        match.isEnabled = prefs.exclusive
        match.state = prefs.exclusive && prefs.match ? .on : .off
        if prefs.dop {
            match.detail = L("output.pcmOnlyDoPSelectsItsCarrier")
        } else {
            match.detail = prefs.exclusive ? L("output.switchesWhenSupportedRestoresTheRate") : L("output.enableExclusiveOutputToUseThis")
        }
        let candidate = dopDevice(prefs.uid)
        // Leave the off action available when the selected DAC is unplugged.
        dop.isEnabled = prefs.dop || (candidate != nil && prefs.gain > 0)
        dop.state = prefs.dop ? .on : .off
        if !ready {
            dop.detail = L("output.checkingOutputDevice")
        } else if prefs.uid.isEmpty {
            dop.detail = L("output.selectUSBAbove")
        } else if let candidate {
            if prefs.gain == 0 {
                dop.detail = L("output.pausePlaybackAndUnmutePhonoCoveBefore")
            } else {
                dop.detail = (prefs.dop ? L("output.volumeBypassed") : L("dop.availableCarriers")) + candidate.dopLevels
            }
        } else {
            dop.detail = device(prefs.uid) == nil ? L("output.theSelectedDeviceIsDisconnected") : L("dop.noCarriers")
        }
        surface.needsDisplay = true
    }
    private func apply(_ player: Player, _ change: (inout Settings) -> Void) {
        if player.playing {
            player.pause()
            pausedForChange = true
            player.message(L("output.outputSettingsChangedPressPlayTo"))
        }
        change(&player.prefs)
        if !player.prefs.dop { player.dopVolume = DoPVolumeCheck() }
        player.save()
        player.redraw()
        if !embedded { player.settingsWindow?.output?.syncSettings() }
        updateMode()
    }
    @objc private func selectDevice() {
        guard let player, let item = picker.selectedItem, item.isEnabled,
            let uid = item.representedObject as? String, uid != player.prefs.uid
        else { return }
        // Never convert a missing explicit device into an empty (default) UID.
        guard uid.isEmpty || device(uid) != nil else {
            updatePicker()
            return
        }
        let name = uid.isEmpty ? L("player.systemDefault") : item.title
        let previous = player.prefs.uid
        let gain = player.prefs.gain
        var louder = false
        if let saved = player.prefs.outputProfiles?[uid]?.boundedGain, gain > 0, saved > gain {
            player.pause()
            dismissPanel()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("output.volumePrompt", name)
            alert.informativeText = L("output.phonocovesSavedVolumeForThisDevice")
            alert.addButton(withTitle: L("output.keepCurrentVolume", OutputPath.percent(gain))).keyEquivalent = "\r"
            alert.addButton(withTitle: L("output.restore", OutputPath.percent(saved)))
            louder = alert.runModal() == .alertSecondButtonReturn
            guard player.prefs.uid == previous, player.prefs.gain == gain else { return }
        }
        apply(player) { $0.switchOutput(to: uid, name: name, allowLouder: louder) }
        player.engine.volume = player.prefs.gain
        player.message(L("output.sourceChanged", name, OutputPath.percent(player.prefs.gain)))
        picker.toolTip = item.title
    }
    private func confirmDoP(_ player: Player) {
        let uid = player.prefs.uid
        dop.state = .off
        guard dopDevice(uid) != nil, player.prefs.gain > 0 else {
            updateMode()
            return
        }
        player.pause()
        dismissPanel()
        guard player.confirmDoPVolume() else { return }
        // Recheck the device after the alert; the user may have unplugged it.
        DispatchQueue.global(qos: .userInitiated).async {
            let available = AudioEngine.devices().contains { $0.uid == uid && $0.hasDoPCarrier }
            DispatchQueue.main.async {
                guard let player = self.player, player.prefs.uid == uid, !player.playing else { return }
                guard available else {
                    player.message(L("output.usbDeviceDisconnectedOrNoCompatible"), .warning)
                    return
                }
                guard player.prefs.gain > 0 else {
                    player.message(L("output.phonocoveIsMutedDoPRemainsOff"), .warning)
                    return
                }
                player.dopVolume.confirm(uid)
                self.apply(player) {
                    $0.exclusive = true
                    $0.dop = true
                }
                player.message(L("output.dsdPassthroughIsOnUseYour"))
            }
        }
    }
    @objc private func changeMode(_ button: NSButton) {
        guard let player, button.isEnabled else { return }
        let value = button.state == .on
        if button === dop && value {
            confirmDoP(player)
            return
        }
        apply(player) {
            if button === exclusive {
                $0.exclusive = value
                $0.automaticExclusive = false
                if !value { $0.dop = false }
            } else if button === dop {
                $0.dop = false
            } else if $0.exclusive {
                $0.match = value
            }
        }
    }

    private func draw(_ view: Surface) {
        guard let player else { return }
        let selected = device(player.prefs.uid)
        let path = OutputPath(player, live: preview ?? player.engine.live, selected: selected, unavailable: ready && selected == nil,
                              pausedForChange: pausedForChange)
        let w = view.bounds.width
        if embedded {
            for (y, height): (CGFloat, CGFloat) in [(45, 187), (241, 289)] {
                box(R(x: 1, y: y, width: w - 2, height: height), 11, .controlBackgroundColor, edge)
            }
            for y: CGFloat in [87, 135, 183, 448] {
                box(R(x: 20, y: y, width: w - 40, height: 0.5), 0, edge)
            }
        } else {
            (dark ? rgb(0x262629, 0.86) : rgb(0xF9F9FB, 0.80)).setFill()
            view.bounds.fill()
            icon("waveform", R(x: 20, y: 11, width: 20, height: 25), 15, accent, .semibold)
            label(L("output.outputSettings"), R(x: 48, y: 11, width: 122, height: 25), 15, ink, .semibold)
            label(L("output.perDevice"), R(x: 183, y: 11, width: w - 240, height: 25), 11, pale, .regular, .right)
            for y: CGFloat in [46, 236, 448] { box(R(x: 20, y: y, width: w - 40, height: 0.7), 0, edge) }
        }
        label(L("output.outputDevice"), R(x: 21, y: 55, width: 108, height: 26), 13, ink, .medium)
        label(L("output.signalPath"), R(x: 21, y: 244, width: 104, height: 25), 14, ink, .semibold)
        let tint = path.active ? linkBlue : pale
        let tagWidth = width(path.title, 11.5, .medium) + 19
        let tag = R(x: w - 21 - tagWidth, y: 246, width: tagWidth, height: 21)
        if let b = player.engine.bufferStatus {
            let caption = b.retrying ? L("output.retrying") : (b.target > 0 ? String(format: L("output.buffer"), b.buffered, b.target) : L("output.preloading"))
            let x = 51 + width(L("output.signalPath"), 14, .semibold)
            label(caption, R(x: x, y: 244, width: tag.minX - x - 5, height: 25), 11, b.retrying ? .systemOrange : pale, .regular, .right)
        }
        box(tag, 10.5, path.active ? accent.withAlphaComponent(0.105) : soft)
        label(path.title, tag, 11.5, tint, .medium, .center)

        let rows = [
            ("music.note", L("output.source"), path.source),
            ("waveform.path", L("output.processing"), path.processing),
            (path.direct ? "lock.fill" : "speaker.wave.2", L("output.volume"), path.level),
            ("arrow.up.arrow.down", L("output.stream"), path.stream),
            ("hifispeaker", path.active ? L("output.outputDevice") : L("output.device"), path.device)
        ]
        for (i, row) in rows.enumerated() {
            let y = CGFloat(289 + i * 35)
            if i != rows.count - 1 {
                box(R(x: 31.5, y: y + 11, width: 1, height: 13), 0, edge)
            }
            icon(row.0, R(x: 21, y: y - 11, width: 22, height: 22), 13, tint)
            let captionWidth = min(89, width(row.1, 12) + 1)
            label(row.1, R(x: 52, y: y - 12, width: captionWidth, height: 24), 12, pale)
            let color = path.active && (i == 1 || i == 3) ? linkBlue : ink
            let valueX = 52 + captionWidth + 10
            label(row.2, R(x: valueX, y: y - 12, width: w - valueX - 21, height: 24), 12.5, color, .medium, .right)
        }
        let status = path.verification.label
        let color: Color
        switch path.verification {
        case .verified: color = dark ? rgb(0x67D99A) : rgb(0x13733C)
        case .originalRate: color = linkBlue
        case .processed: color = dark ? rgb(0xFFB55C) : rgb(0xA54F00)
        default: color = pale
        }
        label("Bit-Perfect", R(x: 21, y: 455, width: 105, height: 23), 12, ink, .semibold)
        let statusWidth = width(status, 12, .semibold)
        box(R(x: w - 35 - statusWidth, y: 463, width: 7, height: 7), 3.5, color)
        label(status, R(x: 128, y: 455, width: w - 149, height: 23), 12, color, .semibold, .right)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        (path.note as NSString).draw(
            in: R(x: 21, y: 481, width: w - 42, height: 42),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: pale, .paragraphStyle: paragraph])
    }
}
