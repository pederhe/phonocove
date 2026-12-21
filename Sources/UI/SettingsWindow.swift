import AppKit

enum SettingsPane: String, CaseIterable {
    case general, output, playback, library, recommendations, privacy

    var title: String {
        switch self {
        case .general: return L("settings.general")
        case .output: return L("browse.audioOutput")
        case .playback: return L("menu.playback")
        case .library: return L("settings.library")
        case .recommendations: return L("music.title")
        case .privacy: return L("settings.privacy")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .output: return "headphones"
        case .playback: return "waveform"
        case .library: return "books.vertical"
        case .recommendations: return "sparkles"
        case .privacy: return "hand.raised"
        }
    }
}

extension Player {
    func showSettings(_ pane: SettingsPane? = nil) {
        outputPopover?.performClose(nil)
        volumePopover?.performClose(nil)
        if settingsWindow == nil { settingsWindow = SettingsWindow(self) }
        settingsWindow?.show(pane)
    }
}

private final class SettingsTab: NSButton {
    var symbol = ""
    override func draw(_ dirtyRect: NSRect) {
        if state == .on || isHighlighted { box(bounds, 8, state == .on ? selectionFill : soft) }
        icon(symbol, R(x: 10, y: 0, width: 22, height: bounds.height), 15, sidebarGlyph)
        label(title, R(x: 40, y: 0, width: bounds.width - 44, height: bounds.height), 13, sidebarLabel,
              state == .on ? .semibold : .regular)
    }
}

// Use the bundled demo covers, never the user's library, for the theme previews.
private final class AppearanceChoice: NSButton {
    var style = 0
    var covers = [NSImage]()
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: R) {
        let preview = R(x: 6, y: 6, width: bounds.width - 12, height: 80)
        func sample(_ night: Bool) {
            let foreground = night ? Color.white : .black
            let muted = foreground.withAlphaComponent(0.19)
            box(preview, 7, night ? rgb(0x202023) : .white)
            box(R(x: 6, y: 6, width: 35, height: 80), 0, night ? rgb(0x303034) : rgb(0xEFEFF0))
            for x: CGFloat in [12, 17, 22] { box(R(x: x, y: 12, width: 3, height: 3), 1.5, muted) }
            box(R(x: 9, y: 30, width: 29, height: 9), 2, foreground.withAlphaComponent(0.09))
            for y in stride(from: CGFloat(23), through: 55, by: 10) {
                box(R(x: 12, y: y, width: 3, height: 3), 1, .systemBlue)
                box(R(x: 18, y: y, width: 16, height: 3), 1.5, muted)
            }
            box(R(x: 48, y: 15, width: 30, height: 5), 2, foreground.withAlphaComponent(0.7))
            for (i, image) in covers.prefix(3).enumerated() {
                let x = 48 + CGFloat(i) * 31
                pic(image, R(x: x, y: 27, width: 27, height: 27), 3)
                box(R(x: x, y: 58, width: 19, height: 3), 1.5, muted)
            }
            box(R(x: 48, y: 70, width: 89, height: 8), 4, foreground.withAlphaComponent(0.08))
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: preview, xRadius: 7, yRadius: 7).addClip()
        sample(style == 2)
        if style == 0 {
            NSBezierPath(rect: R(x: preview.midX, y: 0, width: preview.width / 2, height: bounds.height)).addClip()
            sample(true)
        }
        NSGraphicsContext.restoreGraphicsState()
        box(preview, 7, .clear, edge)
        if state == .on || isHighlighted {
            let ring = NSBezierPath(roundedRect: preview.insetBy(dx: -3, dy: -3), xRadius: 10, yRadius: 10)
            ring.lineWidth = 2.5
            accent.setStroke()
            ring.stroke()
        }
        label(title, R(x: 0, y: 95, width: bounds.width, height: 19), 13, state == .on ? linkBlue : ink, .medium, .center)
    }
}

final class SettingsWindow: NSObject, NSWindowDelegate {
    private static let lastPane = "PhonoCoveSettingsPane"
    private unowned let player: Player
    let window: NSWindow
    private let root = Surface()
    private let heading = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private var tabs = [SettingsTab]()
    private(set) var pane: SettingsPane?
    private(set) var output: OutputPanel?
    private var pendingReload: SettingsPane?
    private var sourceState: SourceState?
    private let formWidth: CGFloat = 510

    init(_ player: Player) {
        self.player = player
        let height = min(598, (NSScreen.main?.visibleFrame.height ?? 650) - 32)
        window = NSWindow(contentRect: R(x: 0, y: 0, width: 750, height: height),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isExcludedFromWindowsMenu = true
        window.delegate = self
        window.center()
        root.frame = R(origin: .zero, size: window.frame.size)
        root.dragWindow = true
        root.paint = { [weak player] view in
            (dark ? rgb(0x202023) : rgb(0xF7F7F9)).setFill()
            view.bounds.fill()
            box(R(x: 0, y: 0, width: 184, height: height), 0, sidebarBase)
            box(R(x: 183, y: 0, width: 1, height: height), 0, edge)
            box(R(x: 16, y: height - 62, width: 152, height: 0.5), 0, edge)
            if let image = player?.appMark { pic(image, R(x: 14, y: height - 51, width: 40, height: 40)) }
            label(L("app.name"), R(x: 61, y: height - 48, width: 116, height: 21), 13, sidebarLabel, .medium)
            label(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                  R(x: 61, y: height - 28, width: 116, height: 16), 11, pale)
        }
        window.contentView = root
        for (i, item) in SettingsPane.allCases.enumerated() {
            let button = SettingsTab(frame: R(x: 10, y: 54 + CGFloat(i) * 39, width: 164, height: 36))
            button.isBordered = false
            button.setButtonType(.pushOnPushOff)
            button.title = item.title
            button.symbol = item.symbol
            button.tag = i
            button.target = self
            button.action = #selector(selectPane(_:))
            button.setAccessibilityLabel(item.title)
            tabs.append(button)
            root.addSubview(button)
        }
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        heading.frame = R(x: 213, y: 17, width: formWidth, height: 28)
        root.addSubview(heading)
        scroll.frame = R(x: 212, y: 56, width: formWidth + 24, height: height - 101)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        root.addSubview(scroll)
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.frame = R(x: 214, y: height - 40, width: formWidth, height: 36)
        root.addSubview(note)
    }

    func show(_ requested: SettingsPane?) {
        let saved = UserDefaults.standard.string(forKey: Self.lastPane).flatMap(SettingsPane.init)
        let next = requested ?? pane ?? saved ?? .general
        if next != pane && window.attachedSheet == nil { display(next) }
        #if DEBUG
        if ProcessInfo.processInfo.environment["PHONOCOVE_TEST"] != nil { return }
        #endif
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        output?.syncSettings()
        sourcesChanged()
    }

    func windowWillClose(_ notification: Notification) {
        output?.stopMonitoring()
        player.settingsWindow = nil
    }

    @objc private func selectPane(_ sender: NSButton) {
        let selected = SettingsPane.allCases[sender.tag]
        if pane != selected { display(selected) }
        sender.state = .on
    }

    func showMessage(_ text: String) {
        guard text.isEmpty || window.isKeyWindow else { return }
        note.stringValue = text.isEmpty && pane == .output ? L("settings.outputHint") : text
        note.font = .systemFont(ofSize: text.isEmpty ? 12 : 13, weight: text.isEmpty ? .regular : .medium)
        note.textColor = text.isEmpty ? .secondaryLabelColor : .labelColor
        note.toolTip = note.stringValue
    }

    // Several preferences also have shortcuts in the main menus. Rebuild only
    // the affected visible page, after the current control finishes tracking.
    func reload(_ page: SettingsPane) {
        guard page == pane else { return }
        let scheduled = pendingReload != nil
        pendingReload = page
        if scheduled { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let next = self.pendingReload else { return }
            self.pendingReload = nil
            if self.pane == next { self.display(next) }
        }
    }

    private struct SourceState: Equatable {
        let roots: [String]
        let offline: Set<String>
        let scanning: Bool
        let connecting: Bool
        let reconnecting: Bool
        let hiddenCount: Int
        let network: NASOptions
        init(_ player: Player) {
            roots = player.library.roots
            offline = player.library.offline
            scanning = player.library.scanning
            connecting = player.connecting
            reconnecting = player.library.reconnecting
            hiddenCount = player.library.hiddenCount
            network = player.library.network
        }
    }

    func sourcesChanged() {
        if pane == .library && sourceState != SourceState(player) { reload(.library) }
    }

    private func display(_ next: SettingsPane) {
        let samePage = pane == next
        let focused = window.firstResponder as? NSControl
        let restoreFocus = samePage && focused?.superview === scroll.documentView
        let position = samePage ? scroll.contentView.bounds.origin : .zero
        if !samePage {
            pane = next
            UserDefaults.standard.set(next.rawValue, forKey: Self.lastPane)
            showMessage("")
            window.title = L("browse.settings") + " — " + next.title
            heading.stringValue = next.title
            for tab in tabs { tab.state = SettingsPane.allCases[tab.tag] == next ? .on : .off }
        }
        output?.stopMonitoring()
        output = nil
        sourceState = nil
        if next == .output {
            let controller = OutputPanel(player: player, settingsWidth: formWidth)
            output = controller
            scroll.documentView = controller.view
            #if DEBUG
            if ProcessInfo.processInfo.environment["PHONOCOVE_TEST"] != nil { return }
            #endif
            controller.startMonitoring()
        } else {
            let form = SettingsForm(player, formWidth)
            switch next {
            case .general: form.general()
            case .playback: form.playback()
            case .library:
                sourceState = SourceState(player)
                form.library()
            case .recommendations: form.recommendations()
            case .privacy: form.privacy()
            case .output: break
            }
            scroll.documentView = form
            if restoreFocus, let focused, let replacement = form.subviews.compactMap({ $0 as? NSControl }).first(where: {
                type(of: $0) == type(of: focused) && $0.tag == focused.tag && $0.accessibilityLabel() == focused.accessibilityLabel()
            }) { window.makeFirstResponder(replacement) }
        }
        scroll.contentView.scroll(to: position)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

// A fixed-width form with native controls. Both text columns wrap to their
// measured height, so longer translations and small displays can scroll.
private final class SettingsForm: NSView {
    private unowned let player: Player
    private var actions = [(Player, NSControl) -> Void]()
    private var groups = [R]()
    private var separators = [CGFloat]()
    private var y: CGFloat = 1
    override var isFlipped: Bool { true }

    init(_ player: Player, _ width: CGFloat) {
        self.player = player
        super.init(frame: R(x: 0, y: 0, width: width, height: 1))
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: R) {
        for rect in groups { box(rect, 11, .controlBackgroundColor, edge) }
        for line in separators { box(R(x: 16, y: line, width: bounds.width - 32, height: 0.5), 0, edge) }
    }

    private func group(_ title: String) {
        if !groups.isEmpty { y += 20 }
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = R(x: 2, y: y, width: bounds.width - 4, height: 20)
        addSubview(label)
        y += 27
        groups.append(R(x: 1, y: y, width: bounds.width - 2, height: 0))
    }

    private func row(_ title: String, _ detail: String = "", _ controls: NSControl...) {
        if groups.last!.height > 0 { separators.append(y) }
        var right = bounds.width - 16
        for control in controls.reversed() {
            control.sizeToFit()
            right -= control.frame.width
            control.frame.origin.x = right
            right -= 10
        }
        let space = right - 16
        var height: CGFloat = 0
        for (i, text) in [title, detail].enumerated() where !text.isEmpty {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = .systemFont(ofSize: i == 0 ? 13 : 12, weight: i == 0 ? .medium : .regular)
            field.textColor = i == 0 ? .labelColor : .secondaryLabelColor
            let size = field.cell!.cellSize(forBounds: R(x: 0, y: 0, width: space, height: 1000))
            if height > 0 { height += 3 }
            field.frame = R(x: 16, y: y + 13 + height, width: space, height: ceil(size.height))
            height += field.frame.height
            addSubview(field)
        }
        height = max(height + 26, 50)
        for control in controls {
            control.frame.origin.y = y + floor((height - control.frame.height) / 2)
            addSubview(control)
        }
        finishRow(height)
    }

    private func finishRow(_ height: CGFloat) {
        groups[groups.count - 1].size.height += height
        y += height
        frame.size.height = y + 3
    }

    private func bind(_ control: NSControl, _ action: @escaping (Player, NSControl) -> Void) {
        control.tag = actions.count
        control.target = self
        control.action = #selector(changed(_:))
        actions.append(action)
    }
    @objc private func changed(_ sender: NSControl) { actions[sender.tag](player, sender) }

    private func button(_ title: String, enabled: Bool = true, destructive: Bool = false,
                        _ action: @escaping (Player) -> Void) -> NSButton {
        let control = NSButton(title: title, target: nil, action: nil)
        control.bezelStyle = .rounded
        control.isEnabled = enabled
        if destructive { control.contentTintColor = .systemRed }
        bind(control) { p, _ in action(p) }
        return control
    }

    private func toggle(_ title: String, _ help: String, _ on: Bool, enabled: Bool = true,
                        _ action: @escaping (Player, Bool) -> Bool) {
        let control = NSSwitch()
        control.setAccessibilityLabel(title)
        control.setAccessibilityHelp(help)
        control.isEnabled = enabled
        control.state = on ? .on : .off
        bind(control) { p, sender in
            let toggle = sender as! NSSwitch
            toggle.state = action(p, toggle.state == .on) ? .on : .off
        }
        row(title, help, control)
    }

    private func picker(_ title: String, _ help: String, _ options: [String], _ index: Int, enabled: Bool = true,
                        _ action: @escaping (Player, Int) -> Void) {
        let control = NSPopUpButton(frame: .zero, pullsDown: false)
        control.addItems(withTitles: options)
        control.selectItem(at: options.indices.contains(index) ? index : 0)
        control.setAccessibilityLabel(title)
        control.setAccessibilityHelp(help)
        control.isEnabled = enabled
        bind(control) { p, sender in action(p, (sender as! NSPopUpButton).indexOfSelectedItem) }
        row(title, help, control)
    }

    func general() {
        group(L("menu.appearance"))
        for (i, title) in [L("menu.system"), L("menu.light"), L("menu.dark")].enumerated() {
            let choice = AppearanceChoice(frame: R(x: 17 + CGFloat(i) * 163, y: y + 13, width: 150, height: 116))
            choice.title = title
            choice.isBordered = false
            choice.setButtonType(.radio)
            choice.setAccessibilityLabel(title)
            choice.style = i
            choice.covers = player.photos
            choice.state = player.prefs.style == i ? .on : .off
            bind(choice) { p, control in
                p.prefs.style = i
                for option in control.superview?.subviews.compactMap({ $0 as? AppearanceChoice }) ?? [] {
                    option.state = option.style == i ? .on : .off
                }
                p.applyAppearance()
                p.save()
            }
            addSubview(choice)
        }
        finishRow(142)
        group(L("settings.interface"))
        let defaults = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        let language = (domain?["AppleLanguages"] as? [String])?.first.map { AppLanguage.resolve([$0]) }
        let codes: [AppLanguage?] = [nil, .english, .simplifiedChinese]
        picker(L("language.title"), L("settings.languageHint"), [L("language.system"), "English", "简体中文"],
               codes.firstIndex(of: language) ?? 0) { p, index in
            if let code = codes[index] { defaults.set([code.rawValue], forKey: "AppleLanguages") }
            else { defaults.removeObject(forKey: "AppleLanguages") }
            p.message(L("language.changed"), seconds: 7)
        }
    }

    func playback() {
        let options = player.listening
        group(L("settings.loudness"))
        picker(L("advanced.replayGain"), L("advanced.bypassedForBitPerfectAndDoP"), player.replayOptions, options.replay) { p, i in
            p.listening.replay = i
            p.updateAudioPreferences()
        }
        group(L("advanced.memoryBuffer"))
        picker(L("settings.preload"), L("settings.playbackHint"), player.preloadOptions, options.preload) { p, i in
            p.listening.preload = i
            p.updateAudioPreferences()
        }
        let sizes = ListeningOptions.memoryLimits
        picker(L("settings.memory"), L("settings.memoryHint"), sizes.map { "\($0) MiB" },
               sizes.firstIndex(of: options.memory) ?? 1, enabled: options.preload != 0) { p, i in
            p.listening.memory = sizes[i]
            p.updateAudioPreferences()
        }
        group(L("menu.advancedAudioLabel"))
        toggle(L("advanced.bitPerfectPCMThisSession"), L("settings.pcmHint"), player.strictDevice != nil) { p, enabled in
            p.setBitPerfectPCM(enabled)
            return p.strictDevice != nil
        }
        row(L("settings.signal"), L("settings.diagnosticsHint"),
            button(L("menu.playbackDiagnostics")) { $0.showDiagnostics() })
    }

    func recommendations() {
        group(L("settings.service"))
        let providers = MusicProvider.allCases
        let choice = player.chosenProvider
        let index = choice.flatMap { providers.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        picker(L("settings.provider"), L("settings.providerHint"), [L("music.off")] + providers.map(\.title), index) { p, i in
            p.chooseMusicProvider(i == 0 ? nil : providers[i - 1])
        }
        let canUpdate = choice != nil && choice != .claude
        toggle(L("settings.daily"), canUpdate ? L("settings.dailyHint") : L("settings.manualHint"),
               canUpdate && player.prefs.updateDaily == true, enabled: canUpdate) { p, enabled in
            p.setDailyUpdates(enabled)
            return p.prefs.updateDaily == true
        }
        group(L("settings.localData"))
        row(L("settings.taste"), L("settings.tasteHint"),
            button(L("music.memory"), enabled: player.music.loaded) { p in p.editTaste(from: p.settingsWindow?.window) })
        row(L("music.clear"), L("settings.clearHint"),
            button(L("settings.clear"), enabled: player.music.loaded && player.prefs.musicCacheSaved == true,
                   destructive: true) { $0.clearRecommendations() })
    }

    private func sharingPermissions(_ access: MCPAccess) {
        separators.append(y)
        let heading = NSTextField(labelWithString: L("sharing.permissions"))
        heading.font = .systemFont(ofSize: 13, weight: .medium)
        heading.sizeToFit()
        heading.frame.origin = NSPoint(x: 16, y: y + 14)
        addSubview(heading)

        let choices: [(String, String, WritableKeyPath<MCPPermissions, Bool>)] = [
            (L("sharing.music"), L("sharing.musicHint"), \.music),
            (L("sharing.agent"), L("sharing.agentHint"), \.agent),
            (L("sharing.metadata"), L("sharing.metadataHint"), \.metadata),
            (L("sharing.proposals"), L("sharing.proposalsHint"), \.proposals)
        ]
        let start = max(106, heading.frame.maxX + 20)
        for (index, item) in choices.enumerated() {
            let (title, help, permission) = item
            let check = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            check.setAccessibilityHelp(help)
            check.toolTip = help
            check.isEnabled = !access.unavailable
            check.state = access.selection.permissions[keyPath: permission] ? .on : .off
            check.sizeToFit()
            check.frame.origin = NSPoint(x: start, y: y + 12 + CGFloat(index) * 26)
            bind(check) { p, sender in
                let box = sender as! NSButton
                var next = p.mcp.selection
                next.permissions[keyPath: permission] = box.state == .on
                if !p.saveSharing(next) { box.state = p.mcp.selection.permissions[keyPath: permission] ? .on : .off }
            }
            addSubview(check)
        }
        finishRow(122)
    }

    func privacy() {
        group(L("settings.sharing"))
        let access = player.mcp, saved = access.selection
        let hint = saved.enabled && !saved.active ? L("sharing.choose") : L("sharing.local")
        toggle(L("sharing.enabled"), hint, saved.enabled, enabled: !access.unavailable) { p, on in
            var next = p.mcp.selection
            next.enabled = on
            p.saveSharing(next)
            return p.mcp.selection.enabled
        }
        sharingPermissions(access)
        if player.musicBridge != nil && saved.permissions.curation {
            row("", L("sharing.curationHint"), button(L("sharing.openCuration")) { $0.showCuration() })
        }
        if access.unavailable {
            row(L("sharing.problem"), L("sharing.loadError"),
                button(L("sharing.reset"), destructive: true) { $0.resetMCPPermissions() },
                button(L("sharing.retry")) { $0.restoreSharing() })
        } else if saved.active && player.musicBridge == nil {
            row(L("sharing.problem"), L("music.bridgeError"), button(L("sharing.retry")) { $0.restoreSharing() })
        } else if saved.active {
            row("", L("sharing.copyHint"), button(L("sharing.copy")) { $0.copyMCPConfiguration() })
        }
        group(L("listens.title"))
        toggle(L("listens.enable"), L("settings.journalHint"), player.prefs.keepListens == true) { p, enabled in
            p.setListeningJournal(enabled)
            return enabled
        }
        row(L("listens.clear"), L("settings.journalClearHint"),
            button(L("settings.clear"), destructive: true) { $0.clearListeningJournal() })
        group(L("settings.backup"))
        row(L("menu.library"), L("settings.backupHint"),
            button(L("menu.backUpLibrary")) { p in p.window.makeKeyAndOrderFront(nil); p.exportLibraryBackup() },
            button(L("menu.restoreLibrary")) { p in p.window.makeKeyAndOrderFront(nil); p.restoreLibraryBackup() })
    }

    func library() {
        let library = player.library
        let network = library.network
        let mounts = NAS.mounts
        group(L("settings.sources"))
        row("", "", button(L("menu.addMusic")) { p in p.addFiles(from: p.settingsWindow?.window) },
            button(player.connecting ? L("menu.connectingToNAS") : L("menu.addNASFolder"), enabled: !player.connecting) { p in
                p.addNAS(from: p.settingsWindow?.window)
            },
            button(library.scanning ? L("menu.stopScan") : L("menu.refreshLibrary"), enabled: !library.roots.isEmpty) { p in
                if p.library.scanning { p.library.cancel() } else { p.library.refresh() }
            })
        for path in library.roots {
            let title = leaf(path)
            let location = (path as NSString).abbreviatingWithTildeInPath
            let remove = button(L("menu.removeSource"), destructive: true) { $0.removeSource(path) }
            remove.toolTip = path
            guard let volume = network.volume(for: path) else {
                let status = library.offline.contains(path) ? L("libraryTools.offline") : L("settings.local")
                row(title, status + " · " + location, remove)
                continue
            }
            guard let share = network.shares[volume] else {
                row(title, L("network.chooseTheFolderAgain") + " · " + location,
                    button(L("network.chooseFolder")) { p in p.addNAS(from: p.settingsWindow?.window) }, remove)
                continue
            }
            let state = network.state(volume, in: mounts)
            let status: String
            switch state {
            case .online: status = library.offline.contains(path) ? L("network.unavailable") : L("network.connected")
            case .absent: status = share.scheme == "smb" ? L("libraryTools.offline") : L("network.connectInFinder")
            case .conflict: status = L("network.mountConflictLibraryPreserved")
            case .unknown: status = L("network.unavailable")
            }
            let detail = status + " · " + share.label + "\n" + location
            if (state == .absent && share.scheme == "smb") || (state == .online && library.offline.contains(path)) {
                let action = state == .online ? L("network.rescanLibrary") : L("network.retryConnectionNow")
                let retry = button(library.reconnecting ? L("network.reconnecting") : action, enabled: !library.reconnecting) { p in
                    p.retryNAS(volume)
                }
                row(title, detail, retry, remove)
            } else { row(title, detail, remove) }
        }
        group(L("settings.maintenance"))
        if library.hiddenCount > 0 {
            row("", "", button(L("menu.restoreHiddenSongs", library.hiddenCount)) { p in
                p.library.restoreHidden()
                p.message(L("menu.hiddenSongsRestored"), .success)
            })
        }
        let open = button(L("action.open")) { $0.showCuration() }
        open.setAccessibilityLabel(L("sharing.openCuration"))
        row(L("curation.title"), L("settings.curationHint"), open)
        group(L("settings.scanning"))
        let intervals = NASOptions.intervals
        let labels = [L("network.manually"), L("network.every15Minutes"), L("network.everyHour"), L("network.every4Hours")]
        picker(L("network.refreshAllSourcesOnASchedule"), L("settings.scanHint"), labels,
               intervals.firstIndex(of: network.minutes) ?? 0, enabled: !library.roots.isEmpty) { p, i in
            let minutes = intervals[i]
            p.library.setScanMinutes(minutes)
            p.message(minutes == 0 ? L("network.scheduledRefreshDisabled") : L("network.phonocoveWillCheckForNewMusic"))
        }
        toggle(L("network.reconnectSMBSharesWhenIdle"), L("network.onlyAddedSMBSharesAreChecked"),
               network.reconnect, enabled: !network.reconnectable.isEmpty) { p, enabled in
            p.library.setAutoReconnect(enabled)
            p.message(enabled ? L("network.silentReconnectEnabledPhonoCoveWaits10") : L("network.automaticReconnectDisabled"))
            return p.library.network.reconnect
        }
        toggle(L("analysis.analyzeNewMusicWhenIdle"), L("settings.analysisHint"), player.listening.idleAnalysis) { p, enabled in
            p.setIdleAnalysis(enabled)
            return p.listening.idleAnalysis
        }
    }
}
