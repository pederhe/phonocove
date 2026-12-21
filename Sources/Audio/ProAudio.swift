import Cocoa
import CoreAudio

struct ListeningOptions: Codable {
    var preload = 0
    static let memoryLimits = [128, 256, 512, 1024]
    var memory = 256
    var replay = 0
    var idleAnalysis = false
    var ceiling: UInt32 {
        let physical = Int(ProcessInfo.processInfo.physicalMemory >> 20) / 8
        return UInt32(min(max(1, physical), Self.memoryLimits.contains(memory) ? memory : 256))
    }
}

extension Measurement {
    // Each bin contains the number of overlapping 400 ms blocks rounded to
    // 0.1 LU. Merge blocks, not song LUFS, for a duration-weighted album.
    static func loudness(_ bins: [Int: Double]) -> Double {
        func gated(_ floor: Double) -> Double {
            var energy = 0.0, count = 0.0
            for (bin, weight) in bins where Double(bin) >= floor * 10 {
                energy += weight * pow(10, Double(bin) / 100)
                count += weight
            }
            return count > 0 ? 10 * log10(energy / count) : -120
        }
        return gated(max(-70, gated(-70) - 10))
    }
    static func scale(_ gain: Double, _ peak: Double) -> Float {
        guard gain.isFinite, peak.isFinite else { return 1 }
        let ceiling = peak > 0 ? pow(10, -1.0 / 20) / peak : 1
        return Float(min(ceiling, pow(10, min(12, max(-60, gain)) / 20)))
    }
}

extension Player {
    var listening: ListeningOptions {
        get { prefs.listening ?? ListeningOptions() }
        set { prefs.listening = newValue }
    }
    var usesInteger: Bool { engine.live?.mode == .integerPCM }
    var preloadOptions: [String] {
        [L("advanced.adaptive"), L("advanced.steady30Seconds"), L("advanced.preloadFullTrackUpToMemory")]
    }
    var replayOptions: [String] { [L("preferences.off"), L("advanced.byTrack"), L("advanced.byAlbum")] }
    func audioMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option(L("menu.playbackDiagnostics")) { self.showDiagnostics() }
        let load = NSMenu()
        for (i, text) in preloadOptions.enumerated() {
            load.option(text, listening.preload == i) { self.listening.preload = i; self.updateAudioPreferences() }
        }
        load.sep()
        for size in ListeningOptions.memoryLimits {
            load.option(L("advanced.memoryLimit", size), listening.memory == size) {
                self.listening.memory = size
                self.updateAudioPreferences()
            }
        }
        menu.sub(L("advanced.memoryBuffer"), load)
        let replay = NSMenu()
        for (i, text) in replayOptions.enumerated() {
            replay.option(text, listening.replay == i) {
                self.listening.replay = i
                self.updateAudioPreferences()
            }
        }
        replay.sep()
        replay.option(L("advanced.preventClipping1DBHeadroom"))
        replay.option(L("advanced.bypassedForBitPerfectAndDoP"))
        menu.sub(L("advanced.replayGain"), replay)
        return menu
    }
    func updateAudioPreferences() {
        save()
        settingsWindow?.reload(.playback)
        message(playing ? L("advanced.savedChangesTakeEffectOnThe") : L("advanced.playbackPreferencesSaved"))
    }
    func renderOptions(_ t: Track) -> RenderOptions {
        let options = listening
        let seconds = options.preload == 1 ? 30.0 : 0
        let mode = options.replay
        let measurements = prefs.shelf.measurements
        let tracks = catalog.byID.entries
        let comparison = matchGains
        var albums = [String: Float]()
        let prefer = !prefs.uid.isEmpty && prefs.exclusive && prefs.match && prefs.gain == 1
            && mode == 0 && comparison.isEmpty && !t.isDSD
        let integer = prefer && [16,24,32].contains(t.bits) && !ExtraDecoder.accepts(t.path)
        var plan = RenderOptions(integer: integer, seconds: seconds, whole: options.preload == 2, memory: options.ceiling)
        plan.automatic = true
        plan.allowShared = prefs.automaticExclusive == true && !prefs.dop
        plan.preferInteger = prefer
        if prefer && !integer { plan.conversion = .source }
        plan.scale = { item in
            if let value = comparison[item.id] { return value }
            guard mode > 0 else { return 1 }
            let group = mode == 2
            let tag = group ? "replaygainalbum" : "replaygaintrack"
            func number(_ key: String) -> Double? {
                Double(item.field(key).split(whereSeparator: \.isWhitespace).first ?? "")
            }
            if let gain = number(tag + "gain") { return Measurement.scale(gain, number(tag + "peak") ?? 0) }
            guard let measure = measurements[item.id] else { return 1 }
            if group {
                if let value = albums[item.albumID] { return value }
                var bins = [Int: Double](), peak = -120.0
                for song in tracks where song.albumID == item.albumID {
                    guard let m = measurements[song.id] else { return 1 }
                    bins.merge(m.energy, uniquingKeysWith: +)
                    peak = max(peak, m.peak)
                }
                let loudness = Measurement.loudness(bins)
                let value: Float = loudness > -70 ? Measurement.scale(-18 - loudness, pow(10, peak / 20)) : 1
                albums[item.albumID] = value
                return value
            }
            return measure.lufs > -70 ? Measurement.scale(-18 - measure.lufs, pow(10, measure.peak / 20)) : 1
        }
        return plan
    }

    func showDiagnostics() {
        if diagnostics == nil { diagnostics = DiagnosticPanel() }
        diagnostics?.show(self)
    }
}

final class DiagnosticPanel: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect: R(x: 0, y: 0, width: 510, height: 390),
                                styleMask: [.titled,.closable,.utilityWindow], backing: .buffered, defer: false)
    private let body = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?
    private var previous = metrics()
    override init() {
        super.init()
        panel.title = L("advanced.phonocovePlaybackDiagnostics")
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        body.frame = R(x: 20, y: 8, width: 470, height: 360)
        body.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        body.isSelectable = true
        panel.contentView?.addSubview(body)
    }
    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }
    func show(_ player: Player) {
        panel.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        refresh(player)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak player] _ in
            if let player { self?.refresh(player) }
        }
    }
    private func refresh(_ p: Player) {
        p.engine.refreshOutput { [weak self, weak p] in
            guard let self, let p, self.panel.isVisible else { return }
            self.render(p, live: p.engine.live)
        }
    }
    #if DEBUG
        func preview(_ p: Player, live: LiveAudio) -> NSView {
            render(p, live: live)
            let view = panel.contentView!
            // An offscreen content view doesn't include the window background.
            let background = Surface(frame: view.bounds)
            background.paint = { v in Color.windowBackgroundColor.setFill(); v.bounds.fill() }
            view.addSubview(background, positioned: .below, relativeTo: body)
            return view
        }
    #endif
    private func render(_ p: Player, live: LiveAudio?) {
        let m = metrics()
        let cpu = 100 * (m.cpu - previous.cpu) / max(0.01, m.time - previous.time)
        previous = m
        let type = live?.transport ?? 0
        let names: [UInt32: String] = [kAudioDeviceTransportTypeUSB:"USB", kAudioDeviceTransportTypeBuiltIn:L("advanced.builtIn"),
            kAudioDeviceTransportTypeBluetooth:L("advanced.bluetooth"), kAudioDeviceTransportTypeAirPlay:"AirPlay",
            kAudioDeviceTransportTypeVirtual:L("advanced.virtual"), kAudioDeviceTransportTypeThunderbolt:L("advanced.thunderbolt")]
        let gain = Double(live?.gain ?? 1)
        let path = OutputPath(p, live: live)
        let output = path.active ? live?.output : nil
        let pending = path.active ? L("output.checking") : "—"
        let level = path.bypass ? L("advanced.bypass") : OutputPath.percent(p.prefs.gain)
        body.stringValue = [
            L("advanced.source") + path.source,
            L("advanced.device") + p.device + "  ·  " + (names[type] ?? L("advanced.otherDisconnected")),
            L("diagnostics.path", path.active ? path.access + " · " + path.processing : path.title),
            L("diagnostics.virtualFormat", output?.virtualFormat.summary ?? pending),
            L("diagnostics.physicalFormat", output?.physical.summary ?? pending),
            String(format: L("diagnostics.volume"), level, 20 * log10(max(1e-9,gain))),
            "",
            "Bit-Perfect  ·  " + path.verification.label,
            path.note,
            "",
            String(format: L("diagnostics.buffer"), live?.ahead ?? 0, live?.target ?? 0),
            String(format: L("diagnostics.decode"), live?.speed ?? 0),
            L("diagnostics.underruns", live?.underruns ?? 0, live?.retries ?? 0),
            L("advanced.session") + clock(live?.uptime ?? 0),
            String(format: L("diagnostics.process"), cpu, m.memory),
            "", L("advanced.lastError") + (p.lastAudioError ?? L("advanced.none"))
        ].joined(separator: "\n")
    }
}
