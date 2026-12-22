import Darwin
import Foundation

struct OutputDevice {
    let uid: String
    let name: String
    let rates: [Double]
    let rate: Double
    // These are verified carrier formats on the Mac side only.
    let dopFormats: [DoPFormat]
    var hasDoPCarrier: Bool { !dopFormats.isEmpty }
    var dopLevels: String { dopFormats.map(\.label).joined(separator: L("audio.listSeparator")) }
}

extension Track {
    var isDSD: Bool {
        if bits == 1 || format.uppercased().hasPrefix("DSD") { return true }
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "dsf" || ext == "dff"
    }
}

private enum Hardware {
    static let candidateRates: [Double] = [
        8000, 11025, 16000, 22050, 24000, 32000,
        44100, 48000, 64000, 88200, 96000, 176400, 192000,
        352800, 384000, 705600, 768000,
    ]
    static func identity(_ id: UInt32) -> (String, String)? {
        var uid = [CChar](repeating: 0, count: 2048)
        var name = uid
        guard tyIdentity(id, &uid, &name, 2048) else { return nil }
        return (String(cString: uid), String(cString: name))
    }
    static func ids() -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: 256)
        let n = tyDevices(&ids, 256)
        return Array(ids.prefix(Int(n)))
    }
    static func route(_ uid: String) -> (UInt32, String, String)? {
        if uid.isEmpty {
            let id = tyDefault()
            if let (uid, name) = identity(id) { return (id, uid, name) }
        } else {
            for id in ids() {
                if let (key, name) = identity(id), key == uid { return (id, key, name) }
            }
        }
        return nil
    }
    static func desiredRate(for track: Track, device: UInt32) -> Double {
        if track.isDSD {
            // Only the optional DSD-to-PCM path comes here.
            let family: [Double] =
                track.rate.truncatingRemainder(dividingBy: 48000) == 0
                ? [192000, 96000, 48000] : [176400, 88200, 44100]
            return family.first { tySupports(device, $0) } ?? 0
        }
        guard !tySupports(device, track.rate), track.rate > 0 else { return track.rate }
        // When downsampling is unavoidable, prefer a supported integer divisor.
        return candidateRates.last {
            $0 >= 44100 && $0 < track.rate && track.rate.truncatingRemainder(dividingBy: $0) == 0 && tySupports(device, $0)
        } ?? track.rate
    }
    static func message(_ code: Int32, direct: Bool = false) -> String {
        if code == 8 { return L("signal.mismatch") }
        if code == 7 { return L("audio.playbackStoppedWhenTheConnectionFailed") }
        if direct {
            switch code {
            case 1: return L("audio.theUSBDeviceChangedOrDisconnected")
            case 2: return L("audio.dsdPassthroughRequiresExclusiveOutputClose")
            case 4: return L("audio.playbackStoppedBecauseTheRequiredDoP")
            case 5: return L("audio.selectAUSBDeviceThatSupports")
            case 6: return L("audio.checkTheDeviceVolumeAndMute")
            default: return L("audio.couldntStartDoPCheckTheUSB")
            }
        }
        switch code {
        case 1: return L("audio.theOutputDeviceIsDisconnectedOr")
        case 2: return L("audio.couldntGetExclusiveAccessCloseOther")
        case 4: return L("audio.theDeviceFormatChangedOrCouldnt")
        default: return L("audio.couldntStartAudioOutputSelectThe")
        }
    }
}

private struct PlaybackFailure: LocalizedError {
    var errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

/// All public methods, properties and callbacks of AudioEngine belong to the main thread.
/// File operations and device control never wait on each other on the render callback.
enum ConversionReason {
    case noCarrier, deviceGain, noInteger, busy, source, rate
    var text: String {
        switch self {
        case .noCarrier: return L("signal.noCarrier")
        case .deviceGain: return L("signal.deviceGain")
        case .noInteger: return L("signal.noInteger")
        case .busy: return L("signal.busy")
        case .source: return L("signal.source")
        case .rate: return L("signal.fixedRate")
        }
    }
}

struct RenderOptions {
    var integer = false
    var seconds = 0.0
    var whole = false
    var memory: UInt32 = 256
    var scale: (Track) -> Float = { _ in 1 }
    // Explicit low-level integer/DoP requests remain strict. The player can
    // negotiate a compatible path on the same device before output begins.
    var automatic = false
    var preferInteger = false
    var allowShared = false
    var conversion: ConversionReason?
}
struct LiveAudio {
    enum Mode { case floatPCM, integerPCM, dop }
    var mode: Mode
    var output: TYOutputInfo?
    var transport: UInt32, underruns: UInt32, retries: Int
    var ahead: Double, target: Double, speed: Double, uptime: Double
    var gain: Float
    var checked: UInt64 = 0
    var mismatch = false
    var conversion: ConversionReason?
}
final class AudioEngine {
    fileprivate let control = DispatchQueue(label: "com.phonocove.audio.device", qos: .userInitiated)
    fileprivate let readers: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3  // bound outstanding reads from a sleeping network file server
        q.name = "com.phonocove.audio.read"
        q.qualityOfService = .userInitiated
        return q
    }()
    fileprivate var active: PlaySession?
    fileprivate var lastPosition: Double = 0
    var live: LiveAudio? { active?.live }
    var vuLevel: VULevels.Pair {
        guard let session = active, let levels = session.levels else { return .zero }
        return levels.level(played: tyPlayed(session.output))
    }
    // Only the two visible output panels request a refresh. Serialize HAL
    // reads with teardown and never carry a result across playback sessions.
    func refreshOutput(_ completion: @escaping () -> Void) {
        guard let session = active, !session.readingOutput else { completion(); return }
        session.readingOutput = true
        control.async { [self] in
            let info = tyReadOutput(session.output)
            DispatchQueue.main.async {
                session.readingOutput = false
                if self.active === session { session.outputInfo = info }
                completion()
            }
        }
    }
    var nextTrack: (() -> Track?)?
    var onTransition: ((Track) -> Void)?
    var onBuffering: ((Bool) -> Void)?
    var volume: Float = 0.35 {
        didSet { if let current = active, !current.direct && !current.options.integer { tyGain(current.output, volume) } }
    }
    var position: Double { active?.position ?? lastPosition }
    // Main thread. No filesystem, decoder or driver queries.
    var bufferStatus: (buffered: Double, target: Double, retrying: Bool)? { active?.bufferStatus }
    static func defaultUID() -> String { Hardware.identity(tyDefault())?.0 ?? "" }
    static func devices() -> [OutputDevice] {
        Hardware.ids().compactMap { id -> OutputDevice? in
            guard let (uid, name) = Hardware.identity(id) else { return nil }
            let rate = tyRate(id)
            var rates = Hardware.candidateRates.filter { tySupports(id, $0) }
            if rate > 0 && !rates.contains(rate) {
                rates.append(rate)
                rates.sort()
            }
            let formats = DoPFormat.allCases.filter { tyCanDoP(id, $0.carrierRate) }
            return OutputDevice(uid: uid, name: name, rates: rates, rate: rate, dopFormats: formats)
        }
    }
    func play(
        _ track: Track, from: Double, uid: String, exclusive: Bool, match: Bool, dop: Bool = false, options: RenderOptions = RenderOptions(),
        onStart: @escaping (String, Double, Bool) -> Void,
        onEnd: @escaping (String?) -> Void
    ) {
        stop()
        let session = PlaySession(
            engine: self, from: from.isFinite ? max(0, from) : 0, direct: dop && track.isDSD,
            network: tyVolumePath(track.path), options: options,
            onStart: onStart, onEnd: onEnd)
        active = session
        if !session.direct && !options.integer { tyGain(session.output, volume) }
        control.async { session.open(track, uid: uid, exclusive: exclusive, match: match) }
    }
    // Main thread, after an edit to the queue, loop mode or shuffle mode.
    func queueChanged() { active?.queueChanged() }
    func stop(pausing: Bool = false) {
        let previous = active
        active = nil
        lastPosition = 0
        if let s = previous {
            // Stop reads now. Only an explicit pause needs the longer tail.
            if pausing { s.requestPause() }
            else { tyCancel(s.output) }
            control.async { s.teardown() }
        }
    }
    func shutdown() {
        stop()
        control.sync {}  // ensure hog release and rate restoration before the application exits
    }
    deinit {
        if let s = active {
            tyCancel(s.output)
            control.async { s.teardown() }
        }
    }
}

private final class PlaySession {
    let output = tyCreate()!
    let direct: Bool
    let options: RenderOptions
    private var retries = 0, speed = 0.0
    private let launched = ProcessInfo.processInfo.systemUptime
    private var currentGain: Float = 1
    // Main thread, just like the playback timeline.
    var readingOutput = false
    var outputInfo: TYOutputInfo?
    var live: LiveAudio {
        let ahead = max(0, Double(tySubmitted(output)) - Double(tyPlayed(output))) / max(1, clockRate)
        return LiveAudio(mode: direct ? .dop : options.integer ? .integerPCM : .floatPCM, output: outputInfo,
                         transport: tyTransport(output), underruns: tyUnderruns(output),
                         retries: retries, ahead: ahead, target: targetSeconds, speed: speed,
                         uptime: ProcessInfo.processInfo.systemUptime - launched, gain: currentGain,
                         checked: tyVerifiedFrames(output), mismatch: tyMismatch(output), conversion: options.conversion)
    }
    private weak var engine: AudioEngine?
    private let control: DispatchQueue
    private let readers: OperationQueue
    private let initialPosition: Double
    private let onStart: (String, Double, Bool) -> Void
    private let onEnd: (String?) -> Void

    // Main-thread timeline. Offset frames are rebased at the exact gapless boundary.
    private var origin: UInt64 = 0
    private var offset: Double
    private var clockRate: Double = 0
    private(set) var levels: VULevels?
    private var network: Bool
    private var targetSeconds = 0.0
    private var retrying = false
    var bufferStatus: (buffered: Double, target: Double, retrying: Bool)? {
        guard network, !cancelled else { return nil }
        let tail = tySubmitted(output), head = tyPlayed(output)
        let time = clockRate > 0 && tail > head ? Double(tail - head) / clockRate : 0
        return (time, targetSeconds, retrying)
    }
    var position: Double {
        guard clockRate > 0 else { return offset }
        let n = tyPlayed(output)
        return offset + Double(n >= origin ? n - origin : 0) / clockRate
    }
    // Device control queue only.
    private var monitor: DispatchSourceTimer?
    private var routeName = ""
    private var hog = false
    private var extra: ExtraDecoder?
    private var running = false
    private var closed = false
    private var buffering = false
    private var lastFrame: UInt64 = 0
    private var lastProgress: UInt64 = 0
    private let startupDeadline: DispatchTime

    init(
        engine: AudioEngine, from: Double, direct: Bool, network: Bool, options: RenderOptions, onStart: @escaping (String, Double, Bool) -> Void,
        onEnd: @escaping (String?) -> Void
    ) {
        self.engine = engine
        self.direct = direct
        self.options = options
        self.network = network
        startupDeadline = .now() + (network ? 7 : 20)
        control = engine.control
        readers = engine.readers
        initialPosition = from
        offset = from
        self.onStart = onStart
        self.onEnd = onEnd
        tyNetwork(output, network)
    }
    deinit { tyDestroy(output) }
    private var cancelled: Bool { tyCancelled(output) }

    // Only the control queue may abandon an unopened route. A new session
    // owns a fresh HAL object. A stop, skip or device change cancels the retry.
    private func compatible(_ track: Track, uid: String, exclusive: Bool, match: Bool, reason: ConversionReason) {
        guard !closed, !cancelled, !running, !uid.isEmpty else { return }
        teardown()
        DispatchQueue.main.async { [self] in
            guard let engine, engine.active === self else { return }
            var fallback = options
            fallback.integer = false
            fallback.conversion = reason
            if !exclusive { fallback.allowShared = false }
            engine.play(track, from: initialPosition, uid: uid, exclusive: exclusive, match: match,
                        options: fallback, onStart: onStart, onEnd: onEnd)
        }
    }

    func open(_ track: Track, uid: String, exclusive: Bool, match: Bool) {
        guard !cancelled else { return }
        control.asyncAfter(deadline: startupDeadline) { [weak self] in
            guard let self, !self.closed, !self.running else { return }
            self.finish(Hardware.message(7))
        }
        tyBuffer(output, options.whole ? 86400 : options.seconds, options.memory)
        if direct || options.integer {
            if options.integer && (!match || track.isDSD || ![16,24,32].contains(track.bits) || uid.isEmpty || !exclusive) {
                finish(L("audio.bitPerfectModeRequiresASpecific"))
                return
            }
            guard !uid.isEmpty && exclusive else {
                finish(L("audio.selectADoPCapableUSBDevice"))
                return
            }
            if direct && options.automatic {
                guard let (id, _, _) = Hardware.route(uid) else { finish(Hardware.message(1, direct: true)); return }
                if !tyCanDoP(id, track.rate / 16) {
                    compatible(track, uid: uid, exclusive: exclusive, match: match, reason: .noCarrier)
                    return
                }
            }
            // Validate the actual file on a reader thread before taking ownership
            // of the DAC. A sleeping NAS must not delay pause or application exit.
            readers.addOperation { [self] in
                guard !cancelled else { return }
                do {
                    let reader = Feed(self, track: track, offset: initialPosition, rate: direct ? track.rate / 16 : track.rate)
                    try reader.prepare()
                    let ready = control.sync { () -> Bool in
                        guard !closed, !cancelled else { return false }
                        guard let (id, key, name) = Hardware.route(uid), uid == key else {
                            finish(Hardware.message(1, direct: direct))
                            return false
                        }
                        let code = direct ? tyOpenDoP(output, id, key, reader.rate)
                            : tyOpenInteger(output, id, key, reader.rate, UInt32(track.bits))
                        if options.automatic && !direct && (code == 4 || code == 6) {
                            compatible(track, uid: uid, exclusive: exclusive, match: match,
                                       reason: code == 6 ? .deviceGain : .noInteger)
                            return false
                        }
                        if code == 2 && options.allowShared && !direct {
                            compatible(track, uid: uid, exclusive: false, match: false, reason: .busy)
                            return false
                        }
                        if direct && code == 4 {
                            let rate = String(format: "%g", reader.rate / 1000)
                            finish(L("audio.noCompatibleDoPIntegerCarrierAt", rate))
                            return false
                        }
                        guard code == 0 else {
                            finish(direct ? Hardware.message(code, direct: true) :
                                L("audio.bitPerfectPlaybackStoppedCheckExclusive"))
                            return false
                        }
                        monitorDevice(name, exclusive: true)
                        return true
                    }
                    if ready && !cancelled { produce(track, rate: reader.rate, firstFeed: reader) }
                } catch {
                    let reason = error.localizedDescription
                    control.async { [self] in
                        if options.automatic && (error is IntegerUnavailable || (direct && DoPReader.needsConversion(error))) {
                            compatible(track, uid: uid, exclusive: exclusive, match: match,
                                       reason: direct ? .noCarrier : .source)
                        } else { finish(reason) }
                    }
                }
            }
            return
        }
        guard let (id, key, name) = Hardware.route(uid) else {
            finish(Hardware.message(1))
            return
        }
        let target = Hardware.desiredRate(for: track, device: id)
        let code = tyConfigure(output, id, key, target, exclusive, match)
        if code == 4 && options.automatic && exclusive && match && !uid.isEmpty {
            compatible(track, uid: uid, exclusive: true, match: false, reason: .rate)
            return
        }
        if code == 2 && exclusive && options.allowShared && !uid.isEmpty {
            compatible(track, uid: uid, exclusive: false, match: false, reason: .busy)
            return
        }
        guard code == 0 else {
            finish(Hardware.message(code))
            return
        }
        monitorDevice(name, exclusive: exclusive)
        let rate = tyOutputRate(output)
        readers.addOperation { [self] in produce(track, rate: rate) }
    }
    private func monitorDevice(_ name: String, exclusive: Bool) {
        routeName = name
        hog = exclusive
        lastProgress = DispatchTime.now().uptimeNanoseconds
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.schedule(deadline: .now() + .milliseconds(450), repeating: .milliseconds(450), leeway: .milliseconds(60))
        timer.setEventHandler { [weak self] in self?.poll() }
        monitor = timer
        timer.resume()
    }
    private func poll() {
        guard !closed, !cancelled else { return }
        let status = tyHealth(output)
        if status != 0 {
            finish(Hardware.message(status, direct: direct))
            return
        }
        let played = tyPlayed(output)
        let now = DispatchTime.now().uptimeNanoseconds
        if played != lastFrame {
            lastFrame = played
            lastProgress = now
        }
        let stalled = Double(now &- lastProgress) / 1e9
        let waiting = stalled > 1 && (!running || tySubmitted(output) == played)
        if buffering != waiting {
            buffering = waiting
            DispatchQueue.main.async { [self] in
                if engine?.active === self, !cancelled { engine?.onBuffering?(waiting) }
            }
        }
        if stalled > 3 && running && waiting {
            finish(L("audio.cantReadTheTrackCheckThe"))
        } else if stalled > 4 && running && !waiting {
            finish(L("audio.theOutputDeviceStoppedRespondingCheck"))
        }
    }
    private func begin() -> Bool {
        control.sync {
            guard !closed && !cancelled else { return false }
            guard DispatchTime.now() < startupDeadline else {
                finish(Hardware.message(7))
                return false
            }
            let code = tyBegin(output)
            guard code == 0 else {
                finish(Hardware.message(code, direct: direct))
                return false
            }
            running = true
            lastProgress = DispatchTime.now().uptimeNanoseconds
            let device = routeName
            let rate = tyOutputRate(output)
            let exclusive = hog
            DispatchQueue.main.async { [self] in
                guard engine?.active === self, !cancelled else { return }
                clockRate = rate
                onStart(device, rate, exclusive)
            }
            return true
        }
    }
    func teardown() {
        guard !closed else { return }
        closed = true
        monitor?.cancel()
        monitor = nil
        tyClose(output)
        if let extra = extra {
            self.extra = nil
            DispatchQueue.global(qos: .utility).async { extra.close() }
        }
    }
    private func finish(_ message: String?) {
        guard !closed && !cancelled else { return }
        teardown()
        DispatchQueue.main.async { [self] in
            guard let owner = engine, owner.active === self else { return }
            updateTimeline()
            guard owner.active === self else { return }
            owner.lastPosition = position
            owner.active = nil
            if buffering { owner.onBuffering?(false) }
            onEnd(message)
        }
    }

    // Main thread only. The audio callback owns marker phase and never has to
    // consult the UI. A join changes neither the device nor the output stream.
    private var pending: (item: Track, frame: UInt64)?
    func requestPause() {
        // A gapless successor may already be in the same ring. Don't start
        // it just to complete the fade at the end of the current track.
        if let join = pending, tyPlayed(output) <= join.frame { tyLimit(output, join.frame) }
        tyPause(output)
    }
    private func updateTimeline() {
        guard let join = pending, tyPlayed(output) > join.frame else { return }
        pending = nil
        origin = join.frame
        offset = 0
        network = tyVolumePath(join.item.path)
        currentGain = direct || options.integer ? 1 : options.scale(join.item)
        engine?.onTransition?(join.item)
    }
    private func watchBoundary(_ frame: UInt64) {
        guard pending?.frame == frame, !cancelled, engine?.active === self else { return }
        updateTimeline()
        guard pending?.frame == frame else { return }
        let head = tyPlayed(output)
        let delay = head < frame ? Double(frame - head) / max(1, clockRate) : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.006, delay)) { [weak self] in
            self?.watchBoundary(frame)
        }
    }
    private func stillNext(_ item: Track) -> Bool {
        guard let next = engine?.nextTrack?() else { return false }
        return next.id == item.id && next.path == item.path && next.rate == item.rate
            && next.isDSD == item.isDSD && next.start == item.start && next.duration == item.duration
    }
    func queueChanged() {
        guard let join = pending, !cancelled, !stillNext(join.item) else { return }
        if tyPlayed(output) > join.frame {
            updateTimeline()
            return
        }
        pending = nil
        tyLimit(output, join.frame)
        // A blocked speculative read must not hold the DAC open after the edit.
        control.async { [self] in finishAtLimit(join.frame) }
    }
    private func finishAtLimit(_ frame: UInt64) {
        guard !closed, !cancelled else { return }
        if tyPlayed(output) >= frame {
            control.asyncAfter(deadline: .now() + .milliseconds(Int(tyTailMS(output)))) { [self] in finish(nil) }
        } else {
            control.asyncAfter(deadline: .now() + .milliseconds(8)) { [self] in finishAtLimit(frame) }
        }
    }

    // One producer per session. None of the file, queue, or user-interface
    // checks below run on the real-time callback or hold the control queue.
    private var producerStopped: Bool { cancelled || tyLimited(output) || tyStarved(output) }
    private func peek(after previous: Track) -> Track? {
        DispatchQueue.main.sync {
            guard !producerStopped, let engine, engine.active === self, engine.onTransition != nil else { return nil }
            updateTimeline()
            guard !producerStopped, pending == nil, let next = engine.nextTrack?(),
                next.rate > 0, next.duration.isFinite, next.duration > 0,
                next.isDSD == previous.isDSD, next.rate == previous.rate,
                !options.integer || next.bits == previous.bits else { return nil }
            if options.preferInteger && !options.integer && previous.path != next.path,
               options.conversion == .source || previous.bits != next.bits || previous.format != next.format {
                return nil
            }
            return next
        }
    }
    private func authorize(_ item: Track, at frame: UInt64) -> Bool {
        // Revalidate both the active route (including hog, gain and integer
        // formats for DoP) and the requested item after potentially slow I/O.
        let healthy = control.sync { () -> Bool in
            guard !closed, !producerStopped else { return false }
            let status = tyHealth(output)
            if status != 0 { finish(Hardware.message(status, direct: direct)) }
            return status == 0
        }
        guard healthy else { return false }
        return DispatchQueue.main.sync {
            guard !producerStopped, engine?.active === self, stillNext(item) else { return false }
            pending = (item, frame)
            watchBoundary(frame)
            return true
        }
    }
    private func drain(to frame: UInt64, rate: Double, leaving seconds: Double = 0) {
        let remaining = UInt64(rate * seconds)
        while !producerStopped {
            let played = tyPlayed(output)
            if played + remaining >= frame { return }
            let left = Double(frame - played - remaining) / rate
            usleep(UInt32(min(100_000, max(2_000, left * 850_000))))
        }
    }
    private func produce(_ first: Track, rate: Double, firstFeed: Feed? = nil) {
        let capacity = Int(tySpace(output))
        let meter = VULevels(rate: rate, capacity: capacity)
        DispatchQueue.main.async { [weak self] in self?.levels = meter }
        let block = SampleBlock(direct: direct, integer: options.integer, capacity: min(capacity / 2, max(16384, Int(rate * 0.40))))
        var track = first
        var started = false
        var fault: String?
        var plan = BufferPlan(rate: rate, capacity: capacity)
        var stream = firstFeed ?? Feed(self, track: track, offset: initialPosition, rate: rate)
        defer { stream.close() }
        while !producerStopped {
            let boundary = tySubmitted(output)
            let network = tyVolumePath(track.path)
            let prefill = min(capacity / 2, Int(rate * (network ? (direct ? 0.50 : 0.38) : 0.10)))
            let fixed = min(options.whole ? max(0.5, track.duration) : options.seconds, Double(capacity) / rate)
            let scale: Float = direct || options.integer ? 1 : DispatchQueue.main.sync { options.scale(track) }
            block.scale = scale
            if !started { DispatchQueue.main.async { [weak self] in self?.currentGain = scale } }
            setTarget(fixed > 0 ? fixed : (network ? plan.seconds : 1.25))
            do {
                try stream.prepare()
                if started {
                    // Open the next file as soon as the current tail is buffered
                    // (up to several seconds early on the NAS). Decode privately,
                    // then publish only after a final queue + endpoint check.
                    let goal = min(block.capacity, max(4096, Int(rate * (network ? 0.40 : 0.14))))
                    var staged = 0
                    while !producerStopped && staged < goal {
                        let n = try stream.read(block, offset: staged, count: min(16384, goal - staged))
                        if n == 0 { break }
                        staged += n
                    }
                    if staged == 0 { break }
                    drain(to: boundary, rate: rate, leaving: min(0.18, Double(capacity / 2) / rate))
                    guard authorize(track, at: boundary) else { break }
                    try block.submit(to: output, meter: meter, count: staged)
                }
                while !producerStopped && stream.remaining > 0 {
                    let buffered = tySubmitted(output) - tyPlayed(output)
                    let available = Int(tySpace(output))
                    let target = min(UInt64(capacity), UInt64(rate * (fixed > 0 ? fixed : (network ? plan.seconds : 1.25))))
                    if buffered >= target || available < 4096 {
                        usleep(40_000)
                        continue
                    }
                    let before = DispatchTime.now().uptimeNanoseconds
                    let count = try stream.read(block, offset: 0, count: min(16384, available))
                    guard !producerStopped else { return }
                    if count > 0 {
                        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - before) / 1e9
                        let mb = Double(count * (direct ? 4 : 8)) / max(1e-6, elapsed) / 1048576
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            self.speed = self.speed == 0 ? mb : self.speed * 0.9 + mb * 0.1
                        }
                        if network && fixed == 0 && plan.sample(delay: elapsed, frames: count, depleted: started && buffered == 0) {
                            setTarget(plan.seconds)
                        }
                    }
                    if count == 0 { break }
                    try block.submit(to: output, meter: meter, count: count)
                    if !started && tySubmitted(output) >= prefill {
                        guard begin() else { return }
                        started = true
                    }
                }
            } catch {
                // A speculative failure must not cut off the current song or
                // blame an item no longer in the queue. After draining, normal
                // track selection reopens and validates the current choice.
                if boundary == 0 || tySubmitted(output) > boundary || error is NetworkFailure {
                    fault = error.localizedDescription
                }
                break
            }
            guard !producerStopped else { return }
            if tySubmitted(output) == boundary { break }
            if !started {
                guard begin() else { return }
                started = true
            }
            if boundary != 0 { drain(to: boundary + 1, rate: rate) }
            guard let next = peek(after: track) else { break }
            do {
                if try !stream.advance(to: next) {
                    stream.close()
                    stream = Feed(self, track: next, offset: 0, rate: rate)
                }
            } catch {
                fault = error.localizedDescription
                break
            }
            track = next
        }
        guard !producerStopped else { return }
        tySeal(output)
        if started {
            drain(to: tySubmitted(output), rate: rate)
            guard !producerStopped else { return }
            usleep(tyTailMS(output) * 1000)
        } else if fault == nil {
            fault = L("audio.noPlayableAudioFoundCheckThe")
        }
        let reason = tyMismatch(output) ? Hardware.message(8) : fault
        control.async { [self] in if !tyLimited(output) { finish(reason) } }
    }
}

// Exactly one representation exists for the lifetime of an output session.
// A DoP payload never passes through the floating-point decoder or volume ramp.
final class SampleBlock {
    let integers: UnsafeMutablePointer<Int32>?
    var scale: Float = 1
    let words: UnsafeMutablePointer<UInt16>?
    let pcm: UnsafeMutablePointer<Float>?
    let capacity: Int
    init(direct: Bool, integer: Bool = false, capacity: Int) {
        self.capacity = capacity
        words = direct ? .allocate(capacity: 2 * capacity) : nil
        integers = integer ? .allocate(capacity: 2 * capacity) : nil
        pcm = direct || integer ? nil : .allocate(capacity: 2 * capacity)
    }
    deinit { words?.deallocate(); pcm?.deallocate(); integers?.deallocate() }
    func submit(to output: OpaquePointer, meter: VULevels, count: Int) throws {
        guard count > 0, count <= tySpace(output) else { throw PlaybackFailure(L("audio.audioBufferError")) }
        // Observe the unmodified source before level matching or player volume.
        meter.append(self, count: count)
        if let words {
            guard tyWriteDoP(output, words, UInt32(count)) == UInt32(count)
            else { throw PlaybackFailure(L("audio.dsdPassthroughStoppedBecauseOfMissing")) }
        } else if let integers {
            guard tyWriteInteger(output, integers, UInt32(count)) == UInt32(count)
            else { throw PlaybackFailure(L("audio.bitPerfectPlaybackInterrupted")) }
        } else if let pcm {
            if scale != 1 {
                for i in 0..<(2 * count) { pcm[i] *= scale }
            }
            tyPut(output, pcm, UInt32(count))
        }
    }
}

private struct IntegerUnavailable: LocalizedError {
    var errorDescription: String? { L("audio.cantVerifyTheOriginalBitDepth") }
}

final class TrackStream {
    private let dsd: DoPReader?
    private let ext: OpaquePointer?
    let helper: ExtraDecoder?
    private(set) var remaining: Int
    private var reachedEOF = false
    func continueCue(from previous: Track, to next: Track, rate: Double) -> Bool {
        guard ext != nil, !reachedEOF, remaining == 0, previous.path == next.path,
              previous.id.hasPrefix(previous.path + "#cue:"), next.id.hasPrefix(next.path + "#cue:"),
              previous.rate == next.rate, previous.bits == next.bits,
              next.start >= 0, next.start < 1e9, next.duration > 0, next.duration < 1e9,
              abs(previous.start + previous.duration - next.start) < 1e-8 else { return false }
        remaining = Int(((next.start + next.duration) * rate).rounded() - (next.start * rate).rounded())
        return remaining > 0
    }
    init(_ track: Track, from: Double, rate: Double, direct: Bool, integer: Bool = false) throws {
        let offset = track.start + from
        let cue = track.id.hasPrefix(track.path + "#cue:")
        let length = cue ? max(0, track.duration - from) : 0
        guard rate.isFinite, rate > 0, rate <= 1_536_000, offset.isFinite, offset >= 0, offset < 1e9, !cue || (length.isFinite && length > 0 && length < 1e9)
        else { throw PlaybackFailure(L("audio.invalidTrackTimeRefreshYourLibrary")) }
        // Round absolute positions to keep adjoining CUE indices consistent.
        remaining = cue ? Int(((track.start + track.duration) * rate).rounded() - (offset * rate).rounded()) : Int.max
        if direct {
            let reader = try DoPReader(path: track.path, offset: offset)
            guard reader.rate == rate, track.isDSD, abs(track.rate - rate * 16) < 0.1, reader.remainingFrames > 0
            else { throw PlaybackFailure(L("audio.theDSDSourceChangedOrHas")) }
            remaining = min(remaining, Int(reader.remainingFrames))
            dsd = reader
            helper = nil
            ext = nil
        } else if integer {
            dsd = nil
            helper = nil
            guard [16,24,32].contains(track.bits),
                let handle = tyReadOpenInteger(track.path, rate, offset, UInt32(track.bits))
            else { throw IntegerUnavailable() }
            ext = handle
        } else if ExtraDecoder.accepts(track.path) {
            dsd = nil
            helper = try ExtraDecoder(path: track.path, offset: offset, duration: length, rate: rate)
            ext = nil
        } else {
            dsd = nil
            helper = nil
            ext = tyReadOpen(track.path, rate, offset)
            if ext == nil { throw SourceFailure.unavailable }
        }
    }
    deinit { if let ext { tyReadClose(ext) } }
    func read(_ block: SampleBlock, offset: Int, count: Int) throws -> Int {
        let request = min(count, remaining, block.capacity - offset)
        guard request > 0 else { return 0 }
        let n: Int
        if let dsd, let words = block.words {
            n = try dsd.read(words + 2 * offset, frames: request)
        } else if let pcm = block.pcm, let helper {
            n = try helper.read(pcm + 2 * offset, frames: request)
        } else if let ints = block.integers, let ext {
            n = Int(tyReadInteger(ext, ints + 2 * offset, UInt32(request)))
        } else if let pcm = block.pcm, let ext {
            n = Int(tyRead(ext, pcm + 2 * offset, UInt32(request)))
        } else { throw PlaybackFailure(L("audio.audioFormatsDontMatch")) }
        guard n >= 0, n <= request, dsd == nil || n > 0
        else { throw SourceFailure.read }
        reachedEOF = n == 0
        remaining = n > 0 ? remaining - n : 0
        return n
    }
}

private enum SourceFailure: LocalizedError {
    case unavailable, read
    var errorDescription: String? {
        self == .unavailable ? L("audio.cantOpenTheTrackCheckThe") : L("audio.cantReadTheAudioCheckThe")
    }
}

private enum NetworkFailure: LocalizedError {
    case changed, disconnected
    var errorDescription: String? {
        self == .changed ? L("audio.sourceReplaced") : Hardware.message(7)
    }
}

// One bounded target for a continuous session. Grow quickly on slow reads,
// then release the extra lead gradually after sustained smooth delivery.
struct BufferPlan {
    private let rate: Double
    private let ceiling: Double
    private(set) var seconds: Double
    private var steady = 0.0
    init(rate: Double, capacity: Int) {
        self.rate = rate
        ceiling = min(8.0, Double(capacity) / rate)
        seconds = min(3.5, ceiling)
    }
    mutating func sample(delay: Double, frames: Int, depleted: Bool) -> Bool {
        let previous = seconds
        let audio = Double(frames) / rate
        if depleted || delay > max(0.090, audio * 0.85) {
            seconds = min(ceiling, max(seconds + 1.5, delay * 4.0))
            steady = 0
        } else {
            steady += audio
            if steady > 15 {
                seconds = min(ceiling, max(2.5, seconds - 0.5))
                steady = 0
            }
        }
        return previous != seconds
    }
}

extension PlaySession {
    private func setTarget(_ value: Double) {
        DispatchQueue.main.async { [weak self] in self?.targetSeconds = value }
    }
    private func setRetry(_ value: Bool) {
        DispatchQueue.main.async { [weak self] in self?.retrying = value }
    }

    // One decoder at a time. Count frames delivered to the producer, never
    // the reader's file cursor (a failed block can have been read in part).
    private final class Feed {
        unowned let owner: PlaySession
        private(set) var track: Track
        private var offset: Double
        let rate: Double
        let remote: Bool
        private var stamp: TYStamp?
        private var stream: TrackStream?
        private var delivered = 0
        private var budget = 6
        var remaining: Int { stream?.remaining ?? 0 }

        init(_ owner: PlaySession, track: Track, offset: Double, rate: Double) {
            self.owner = owner
            self.track = track
            self.offset = offset
            self.rate = rate
            remote = tyVolumePath(track.path)
        }

        // Adjacent indices in a single PCM image share codec delay and
        // resampler history. Keep per-track gain, queue approval and retry
        // offsets independent. A seek, repeat or skipped index still reopens.
        func advance(to next: Track) throws -> Bool {
            guard let stream, stream.continueCue(from: track, to: next, rate: rate) else { return false }
            try checkFile()
            track = next
            offset = 0
            delivered = 0
            return true
        }

        private func checkFile() throws {
            guard remote else { return }
            var current = TYStamp()
            guard tyStamp(track.path, &current) else { throw SourceFailure.unavailable }
            if let stamp {
                guard current.volume == stamp.volume, current.inode == stamp.inode,
                    current.bytes == stamp.bytes, current.modified == stamp.modified,
                    current.nanos == stamp.nanos else { throw NetworkFailure.changed }
            } else {
                stamp = current
            }
        }
        private func open() throws -> TrackStream {
            try checkFile()
            let from = delivered == 0 ? offset : offset + Double(delivered) / rate
            let reader = try TrackStream(track, from: from, rate: rate, direct: owner.direct, integer: owner.options.integer)
            if budget < 6 { try checkFile() }
            if let decoder = reader.helper {
                owner.control.sync { if !owner.closed { owner.extra = decoder } }
            }
            stream = reader
            return reader
        }
        func close() {
            if let decoder = stream?.helper {
                owner.control.sync { if owner.extra === decoder { owner.extra = nil } }
                decoder.close()
            }
            stream = nil
        }
        private func withReader<T>(_ operation: (TrackStream) throws -> T) throws -> T {
            var retries = 0
            let deadline = DispatchTime.now() + 2.3
            defer { if retries > 0 { owner.setRetry(false) } }
            while !owner.producerStopped {
                do {
                    let decoder = try stream ?? open()
                    guard !owner.producerStopped else { throw NetworkFailure.disconnected }
                    let result = try operation(decoder)
                    if retries > 0 {
                        let valid = owner.control.sync { () -> Bool in
                            guard !owner.closed, !owner.producerStopped else { return false }
                            if owner.monitor == nil { return true }
                            let status = tyHealth(owner.output)
                            if status != 0 { owner.finish(Hardware.message(status, direct: owner.direct)) }
                            return status == 0
                        }
                        if !valid { throw NetworkFailure.disconnected }
                    }
                    return result
                } catch {
                    guard remote, !owner.producerStopped,
                        error is SourceFailure || DoPReader.interrupted(error)
                        || (error as NSError).domain == "PhonoCove.ExtraDecoder"
                    else { throw error }
                    close()
                    guard retries < 3, budget > 0 else { throw NetworkFailure.disconnected }
                    if retries == 0 { owner.setRetry(true) }
                    let wait = [100, 250, 500][retries]
                    retries += 1
                    DispatchQueue.main.async { [weak owner] in owner?.retries += 1 }
                    budget -= 1
                    for _ in 0..<(wait / 25) {
                        guard !owner.producerStopped, DispatchTime.now() < deadline
                        else { throw NetworkFailure.disconnected }
                        usleep(25_000)
                    }
                }
            }
            throw NetworkFailure.disconnected
        }
        func prepare() throws {
            if stream == nil { try withReader { _ in } }
        }
        func read(_ block: SampleBlock, offset: Int, count: Int) throws -> Int {
            let n = try withReader { try $0.read(block, offset: offset, count: count) }
            delivered += n
            return n
        }
    }
}
