import AppKit
import Foundation

/// Only the selected route lives in the legacy settings fields. Other routes
/// are saved by UID on departure. The empty UID is the system default route.
/// DoP and volume confirmations deliberately never travel between routes.
struct OutputProfile: Codable {
    let exclusive: Bool
    let match: Bool
    let gain: Float
    let gainBeforeMute: Float?
    var automaticExclusive: Bool?

    var boundedGain: Float { gain.isFinite ? max(0, min(1, gain)) : 0 }
}

extension Settings {
    mutating func switchOutput(to target: String, name label: String, allowLouder: Bool = false) {
        guard uid != target else { return }
        if outputProfiles == nil { outputProfiles = [:] }
        outputProfiles?[uid] = OutputProfile(exclusive: exclusive, match: match, gain: gain, gainBeforeMute: gainBeforeMute, automaticExclusive: automaticExclusive)
        let saved = outputProfiles?[target]
        let level = saved?.boundedGain ?? 0.25
        // Never unmute, ramp up, or start at full volume just because a
        // different output was selected. Raising gain requires a separate click.
        gain = allowLouder && saved != nil && gain > 0 ? level : min(gain, level)
        gainBeforeMute = gain == 0 ? (level == 0 ? saved?.gainBeforeMute : min(level, 0.25)) : nil
        exclusive = saved?.exclusive ?? !target.isEmpty
        automaticExclusive = saved == nil ? !target.isEmpty : saved?.automaticExclusive
        match = saved?.match ?? true
        dop = false
        uid = target
        name = target.isEmpty ? "" : label
    }
}

extension TYStreamFormat {
    var precision: String { floating ? L("output.floatFormat", bits) : L("output.integerFormat", bits) }
    var summary: String {
        bits == 0 ? L("output.formatUnavailable") : L("output.streamFormat", hz(rate), precision, channels)
    }
    func matchesRate(_ expected: Double) -> Bool {
        bits > 0 && channels > 0 && rate > 0 && abs(rate - expected) < 0.1
    }
}

/// These are host-side observations, never a claim about samples inside a DAC.
enum OutputVerification {
    case idle, checking, unknown, shared, verified, originalRate, processed

    var label: String {
        switch self {
        case .idle: return L("output.noOutputYet")
        case .checking: return L("output.checking")
        case .unknown: return L("output.hostUnconfirmed")
        case .shared: return L("output.sharedOutput")
        case .verified: return L("output.hostVerified")
        case .originalRate: return L("output.originalRate")
        case .processed: return L("output.audioProcessed")
        }
    }
}

/// A snapshot of the output the host actually started. Preferences only
/// describe what will happen next when playback is stopped.
struct OutputPath {
    let active: Bool
    let direct: Bool
    let bypass: Bool
    let dsd: Bool
    let title: String
    let source: String
    let processing: String
    let level: String
    let access: String
    let stream: String
    let device: String
    let verification: OutputVerification
    private let explanation: String
    private let conversion: ConversionReason?
    var note: String {
        if let conversion { return conversion.text + " " + explanation }
        return explanation
    }

    static func percent(_ gain: Float) -> String {
        if gain <= 0 { return L("volume.muted") }
        if gain == 1 { return "100%" }
        // Don't round an attenuated value up to unity.
        return gain < 0.005 ? "<1%" : (gain >= 0.995 ? ">99%" : "\(Int((100 * gain).rounded()))%")
    }

    init(_ player: Player, live: LiveAudio?, selected: OutputDevice? = nil,
         unavailable: Bool = false, pausedForChange: Bool = false) {
        let song = player.now
        let settings = player.prefs
        let rate = player.actualRate
        active = player.playing && !player.starting && rate > 0 && song != nil
        conversion = active ? live?.conversion : nil
        dsd = song?.isDSD == true
        direct = active && live?.mode == .dop
        let integer = active && live?.mode == .integerPCM
        bypass = active ? (direct || integer) : (player.usesDoP || player.usesInteger)
        source = song?.pretty ?? L("output.noTrackSelected")
        let name = active ? player.deviceName : (selected?.name ?? (unavailable ? L("output.disconnected") : L("output.searching")))
        device = direct ? "USB · " + name : name
        let percent = Self.percent(settings.gain)
        if !active {
            title = player.starting ? L("output.preparing") : (song == nil ? L("output.stopped") : L("output.paused"))
            processing = song == nil ? "—" : (player.usesDoP ? L("output.readyForDoP") : (dsd ? L("output.readyToConvertToPCM") : L("output.readyForPCM")))
            level = bypass ? L("output.bypassedDuringPassthrough") : percent
            access = "—"
            stream = "—"
            verification = .idle
            if unavailable {
                explanation = L("output.reconnectTheDeviceOrChooseAnother")
            } else if player.usesDoP {
                explanation = settings.gain == 0 ? L("output.unmuteBeforeEnablingPassthrough") : L("output.removeYourHeadphonesAndTurnThe")
            } else if pausedForChange {
                explanation = L("output.outputChangedCheckTheVolumeBefore")
            } else if dsd {
                explanation = L("output.passthroughIsOffDSDWillPlay")
            } else if let selected {
                explanation = L("output.deviceRate") + hz(selected.rate) + L("output.playToSeeTheSignalPath")
            } else {
                explanation = L("output.startPlaybackToSeeTheActual")
            }
            return
        }
        let output = live?.output
        let sourceRate = song?.rate ?? 0
        let resampled = !dsd && sourceRate > 0 && abs(sourceRate - rate) >= 0.1
        if let output, output.hogKnown {
            access = output.exclusive ? L("player.exclusive") : L("player.shared")
        } else {
            access = output == nil ? L("output.checking") : L("output.accessUnknown")
        }
        let transport = access + (direct ? L("output.carrier") : " · ") + hz(rate)
        if let physical = output?.physical, physical.matchesRate(rate) {
            stream = transport + " · " + physical.precision
        } else {
            stream = transport
        }
        title = player.buffering ? L("output.buffering") : (direct ? L("output.dsdPassthrough") : (dsd ? "DSD → PCM" : "PCM"))
        if bypass {
            processing = direct ? L("output.doPDSDDataPreserved") : L("output.bitPerfectIntegerPCM")
            level = direct ? L("output.bypassedUseHardwareVolume") : L("output.bypassedUseTheAmp")
        } else {
            let conversion: String
            if dsd { conversion = L("output.dsdToPCM") }
            else if sourceRate <= 0 { conversion = L("output.unknownSourceRate") }
            else { conversion = resampled ? L("output.resampled") : L("output.sampleRateMatched") }
            processing = conversion + L("output.32BitFloat")
            level =
                settings.gain > 0
                ? percent + String(format: "  ·  %.2f dB", 20 * log10(Double(settings.gain))) : percent
        }

        // A known transformation takes precedence even if the driver cannot
        // report its formats. Integer PCM and DoP bypass the software slider.
        if live?.mismatch == true {
            verification = .unknown
            explanation = L("signal.mismatch")
        } else if let live, live.underruns > 0 {
            verification = .unknown
            explanation = L("signal.interrupted", live.underruns)
        } else if let live, live.gain != 1 {
            verification = .processed
            explanation = String(format: L("output.loudnessGainApplied"), 20 * log10(max(1e-9, Double(live.gain))))
        } else if !direct && dsd {
            verification = .processed
            explanation = L("output.dsdIsPlayingAsPCMEnable")
        } else if resampled {
            verification = .processed
            explanation = L("output.resampledFromTo", hz(sourceRate), hz(rate))
        } else if !bypass && settings.gain != 1 {
            verification = .processed
            explanation = settings.gain == 0 ? L("output.muted") : L("output.volumeReduced")
        } else if let output {
            if !output.hogKnown || player.realHog != output.exclusive {
                verification = .unknown
                explanation = L("output.accessUnconfirmed")
            } else if !output.exclusive {
                verification = .shared
                explanation = L("output.sharedOutputMayIncludeSystemMixing")
            } else if output.physical.bits == 0 || output.virtualFormat.bits == 0 {
                verification = .unknown
                explanation = L("output.incompleteFormats")
            } else if !output.physical.matchesRate(rate) || !output.virtualFormat.matchesRate(rate) || !(sourceRate > 0) {
                verification = .unknown
                explanation = L("output.rateUnconfirmed")
            } else if bypass {
                let validSource = direct ? dsd && sourceRate == rate * 16 : !dsd
                if output.carrierVerified && validSource && (live?.checked ?? 0) > 0 {
                    verification = .verified
                    let frames = (live?.checked ?? 0).formatted()
                    explanation = direct ? L("output.doPVerifiedOnThisMacCheck", frames) : L("output.integerFormatsVerifiedOnThisMac", frames)
                } else if output.carrierVerified && validSource {
                    verification = .checking
                    explanation = L("signal.waiting")
                } else {
                    verification = .unknown
                    explanation = L("output.passthroughUnconfirmed")
                }
            } else {
                verification = .originalRate
                explanation = L("output.sampleRateMatchedAt0DB")
            }
        } else {
            verification = .checking
            explanation = L("output.readingFormats")
        }
    }
}

/// Read-only: no hog, no rate switch and no audio output. Test the same
/// header and first frames used by the player, not just a file extension.
enum DoPPreflight {
    static func inspect(_ track: Track, uid: String) throws -> (DoPFormat, OutputDevice?) {
        let reader = try DoPReader(path: track.path, offset: track.start)
        var samples = [UInt16](repeating: 0, count: 2048)
        guard abs(reader.rate * 16 - track.rate) < 0.1, try reader.read(&samples, frames: 1024) > 0 else {
            throw NSError(domain: "PhonoCove.DSD", code: 1, userInfo: [NSLocalizedDescriptionKey: L("output.theFileChangedRefreshYourLibrary")])
        }
        let selected = uid.isEmpty ? nil : AudioEngine.devices().first { $0.uid == uid }
        return (reader.format, selected)
    }

    static func report(_ format: DoPFormat, device: OutputDevice?, settings: Settings) -> String {
        let source = L("dop.carrierRequired", format.label, hz(format.carrierRate))
        guard !settings.uid.isEmpty else { return source + L("output.selectADoPCapableUSBDevice") }
        guard let device else { return source + L("output.theSelectedDeviceIsDisconnected") }
        guard device.dopFormats.contains(format) else {
            let available = device.hasDoPCarrier ? L("output.availableCarrierRatesSupport", device.dopLevels) : ""
            return source + [L("dop.missingCarrier", device.name), available, L("output.turnOffPassthroughToPlayAs")]
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        let mode = settings.dop ? L("output.exclusiveAccessAndDeviceFormatWill") : L("output.passthroughIsOffPlaybackWillConvert")
        return source + L("dop.confirmSupport", device.name) + " " + mode
    }
}
extension Player {
    func inspectDoP(_ track: Track) {
        guard library.canAccess(track.path) else { message(L("output.reconnectTheOriginalNASShareFirst"), .warning); return }
        guard !checkingDSD else {
            message(L("output.checkingPassthrough"))
            return
        }
        checkingDSD = true
        let uid = prefs.uid
        message(L("output.readingTheSourceAndSupportedDevice"), seconds: 1.5)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try DoPPreflight.inspect(track, uid: uid) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingDSD = false
                guard self.prefs.uid == uid else {
                    self.message(L("output.outputDeviceChangedCheckAgain"))
                    return
                }
                let alert = NSAlert()
                alert.messageText = L("output.dsdPassthroughCheck")
                var report = "\(track.title) · \(track.pretty)\n\n"
                switch result {
                case .failure(let error): report += error.localizedDescription
                case .success(let (format, device)):
                    report += DoPPreflight.report(format, device: device, settings: self.prefs)
                }
                alert.informativeText = report + L("dop.silentCheck")
                alert.addButton(withTitle: L("action.ok"))
                alert.beginSheetModal(for: self.window)
            }
        }
    }
}
