import Foundation

// Swift -O can turn a failed precondition into a trap without a message.
// Keep completed sections visible when stdout is piped to the CI log.
setbuf(stdout, nil)
var scenario = "VU meter"

func checkVU() {
    for integer in [false, true] {
        let block = SampleBlock(direct: false, integer: integer, capacity: 480)
        let levels = VULevels(rate: 48000, capacity: 48000)
        block.scale = 0.1
        for frame in 0..<480 {
            let x = 0.125 * sin(2 * .pi * Double(frame) / 48)
            for c in 0...1 {
                let v = c == 0 ? x : 0
                block.pcm?[frame*2+c] = Float(v)
                block.integers?[frame*2+c] = Int32(v * 2147483648)
            }
        }
        for _ in 0..<100 { levels.append(block, count: 480) }
        expect(levels.level(played: 0) == .zero, "prefetch must not move needles")
        let settled = levels.level(played: 14400)
        expect(abs(settled.x - 0.125) < 0.004 && settled.y == 0, "300 ms response and independent channels")
        let held = levels.level(played: 48000)
        for i in 0..<480 { block.pcm?[i*2] = 0; block.integers?[i*2] = 0 }
        for _ in 0..<100 { levels.append(block, count: 480) }
        expect(levels.level(played: 48000) == held, "next track must not affect earlier output")
        expect(abs(levels.level(played: 96000).x) < 0.00001, "return to rest")
        expect(levels.level(played: 14400) == .zero, "stale window after wrap")
    }
    for rate in [176400, 352800, 705600] {
        let levels = VULevels(rate: Double(rate), capacity: rate)
        let block = SampleBlock(direct: true, capacity: 1001)
        for i in 0..<1001 {
            block.words![2*i] = 0x6969
            block.words![2*i+1] = 0x696b
        }
        for _ in 0..<(rate / 1001) { levels.append(block, count: 1001) }
        let p = levels.level(played: UInt64(rate * 4 / 5))
        expect(p.x == 0 && abs(p.y - .pi / 8) < 0.002, "DoP density and idle pattern at \(rate), got \(p)")
        expect(block.words![0] == 0x6969 && block.words![1] == 0x696b, "DSD data changed")
    }
    print("VU passed: stereo, prefetch, decay, integer PCM and DSD64/128/256")
}
checkVU()
scenario = "device enumeration"

func fail(_ message: String, file: StaticString = #filePath, line: UInt = #line) -> Never {
    let report = "\(file):\(line): error: DoPPlayback [\(scenario)] \(message)\n\(fakeStats())\n"
    FileHandle.standardError.write(Data(report.utf8))
    exit(EXIT_FAILURE)
}

func expect(_ condition: Bool, _ message: @autoclosure () -> String,
            file: StaticString = #filePath, line: UInt = #line) {
    if !condition { fail(message(), file: file, line: line) }
}

// Real playback engine and DSD reader, minimal library type. There is no
// hardware, NAS, media service or real output device in this test program.
struct Track {
    var path: String
    var id: String
    var rate: Double
    var duration: Double
    var start: Double = 0
    var format = "DSD"
    var bits = 1
}

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let frameCount = 87319
func makeTrack(_ carrier: Int) throws -> Track {
    let file = scratch.appendingPathComponent("test-\(carrier).dsf")
    let blocks = (frameCount + 2047) / 2048
    func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    var data = Data("DSD ".utf8) + le(UInt64(28)) + le(UInt64(92 + blocks * 8192)) + le(UInt64(0))
    data += Data("fmt ".utf8) + le(UInt64(52))
    for value: UInt32 in [1, 0, 2, 2, UInt32(carrier * 16), 8] { data += le(value) }
    data += le(UInt64(frameCount * 16)) + le(UInt32(4096)) + le(UInt32(0))
    data += Data("data".utf8) + le(UInt64(12 + blocks * 8192))
    for block in 0..<blocks {
        for right in [false, true] {
            for i in 0..<2048 {
                let j = block * 2048 + i
                let sample = (right ? 0xAC83 + 61 * j : 0x1234 + 37 * j)
                data.append(UInt8(truncatingIfNeeded: sample >> 8))
                data.append(UInt8(truncatingIfNeeded: sample))
            }
        }
    }
    try data.write(to: file)
    return Track(path: file.path, id: file.path, rate: Double(carrier * 16), duration: Double(frameCount) / Double(carrier))
}

func waitUntil(_ name: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
    let limit = ProcessInfo.processInfo.systemUptime + 3
    while !condition() {
        if ProcessInfo.processInfo.systemUptime > limit {
            fail("Timed out after 3s waiting for \(name)", file: file, line: line)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002))
    }
}
let engine = AudioEngine()
func finish() -> Stats {
    engine.shutdown()
    waitUntil("session release") {
        let stats = fakeStats()
        return stats.created == 1 && stats.destroyed == 1
    }
    let stats = fakeStats()
    expect(stats.closed == 1 && stats.rejectedSamples == 0, "Expected one close and no rejected samples")
    return stats
}
func assertNoPCM(_ s: Stats) {
    expect(s.pcmConfigs == 0 && s.pcmReaders == 0 && s.pcmWrites == 0, "Unexpected PCM fallback")
}

let devices = AudioEngine.devices()
expect(devices.count == 3, "Expected 3 devices, got \(devices.count)")
expect(devices[0].dopFormats == [.dsd64, .dsd128, .dsd256], "Unexpected DX5 formats \(devices[0].dopFormats)")
expect(devices[1].rates.contains(176400) && !devices[1].hasDoPCarrier, "Unexpected internal output \(devices[1])")
let ru7 = devices[2]
expect(ru7.uid == "ru7" && ru7.dopFormats == [.dsd64, .dsd128] && ru7.rates.max() == 384000, "Unexpected RU7 \(ru7)")
let normal = try makeTrack(176400)
let pcm = Track(path: "fake.wav", id: "p", rate: 44100, duration: 512 / 44100.0, format: "WAV", bits: 16)
engine.onTransition = { _ in fail("DoP must not share a PCM session") }
engine.nextTrack = { pcm }

func checkDirect(_ track: Track, offset: Int, expected: Int, device: OutputDevice = devices[0], next: String = "PCM") {
    let carrier = track.rate / 16
    let skip = Int((track.start * carrier).rounded()) + offset
    scenario = "direct \(device.uid) \(carrier) Hz skip=\(skip) next=\(next)"
    fakeReset(UInt64(skip), 0, 0, false, false)
    var events = [String]()
    engine.play(track, from: Double(offset) / carrier, uid: device.uid, exclusive: true, match: false, dop: true,
        onStart: { name, rate, exclusive in
            expect(Thread.isMainThread, "onStart ran off the main thread")
            if expected > Int(carrier / 10) {
                let level = engine.vuLevel
                expect(level.x > 0 && level.y > 0, "engine should expose both rendered DoP channels")
            }
            expect(name == device.name && rate == carrier && exclusive,
                   "Unexpected start on \(name) at \(rate) Hz exclusive=\(exclusive)")
            events.append("start")
        }, onEnd: { error in
            expect(Thread.isMainThread, "onEnd ran off the main thread")
            expect(error == nil, "Playback failed with \(error ?? "")")
            events.append("end")
        })
    waitUntil("direct completion") { events.last == "end" }
    expect(events == ["start", "end"], "Unexpected event order \(events)")
    expect(engine.vuLevel == .zero, "completed output must release the meter")
    let end = Double(offset + expected) / carrier
    expect(abs(engine.position - end) < 1e-8, "Expected position \(end), got \(engine.position)")
    let stats = finish()
    assertNoPCM(stats)
    expect(stats.rate == carrier && stats.opened == 1 && stats.started == 1, "Expected one open and start at \(carrier) Hz")
    expect(stats.frames == expected && stats.played == expected && stats.gains == 0,
           "Expected \(expected) frames without gain")
}
checkDirect(normal, offset: 0, expected: frameCount)
checkDirect(try makeTrack(352800), offset: 2051, expected: frameCount - 2051)
checkDirect(try makeTrack(705600), offset: frameCount - 1, expected: 1)
checkDirect(normal, offset: 0, expected: frameCount, device: ru7)
checkDirect(try makeTrack(352800), offset: 107, expected: frameCount - 107, device: ru7)
var cue = normal
cue.start = 3721 / 176400.0
cue.id = cue.path + "#cue:2"
cue.duration = 33982 / 176400.0
checkDirect(cue, offset: 111, expected: 33982 - 111)

func checkFailure(_ track: Track, uid: String = "fake-usb", exclusive: Bool = true,
                  offset: Double = 0, open: Int32 = 0, begin: Int32 = 0, failWrite: Bool = false,
                  beforeRoute: Bool = false, expectedMessage: String? = nil, line: UInt = #line) {
    scenario = "rejection at line \(line) uid=\(uid) open=\(open) begin=\(begin) failWrite=\(failWrite)"
    fakeReset(0, open, begin, false, failWrite)
    var reason: String?
    engine.play(track, from: offset, uid: uid, exclusive: exclusive, match: true, dop: true,
        onStart: { _, _, _ in fail("Failed route unexpectedly started") },
        onEnd: { error in
            expect(reason == nil && error?.isEmpty == false, "Expected one nonempty error, got \(String(describing: error))")
            reason = error
        })
    waitUntil("failure callback") { reason != nil }
    let s = finish()
    assertNoPCM(s)
    if let expectedMessage {
        expect(reason?.contains(expectedMessage) == true, "Expected \(expectedMessage) in \(reason ?? "")")
    }
    if beforeRoute { expect(s.opened == 0, "Opened device before validation") }
    expect(s.started == (begin == 0 ? 0 : 1), "Unexpected start count for begin=\(begin)")
    if begin == 0 { expect(s.frames == 0, "Submitted frames on failed route") }
}
checkFailure(normal, uid: "", beforeRoute: true)
checkFailure(normal, uid: "missing", beforeRoute: true)
checkFailure(normal, uid: "other")
checkFailure(try makeTrack(705600), uid: ru7.uid, expectedMessage: "705.6 kHz")
checkFailure(normal, uid: ru7.uid, exclusive: false, beforeRoute: true)
checkFailure(normal, exclusive: false, beforeRoute: true)
checkFailure(normal, offset: normal.duration, beforeRoute: true)
var stale = normal
stale.rate *= 2
checkFailure(stale, beforeRoute: true)
var missing = normal
missing.path += ".missing.dsf"
checkFailure(missing, beforeRoute: true)
try Data("bad DSD header".utf8).write(to: URL(fileURLWithPath: missing.path))
checkFailure(missing, beforeRoute: true)
checkFailure(try makeTrack(1411200), beforeRoute: true)
for code: Int32 in [1, 2, 3, 4, 5, 6] { checkFailure(normal, open: code) }
checkFailure(normal, begin: 4)
checkFailure(normal, failWrite: true)

func checkStall(detach: Bool) {
    scenario = "held DoP output detach=\(detach)"
    fakeReset(103, 0, 0, true, false)
    var started = false, ended = false
    engine.play(normal, from: 103 / 176400.0, uid: "fake-usb", exclusive: true, match: true, dop: true,
        onStart: { _, _, _ in started = true },
        onEnd: { error in
            expect(detach && !ended && error?.isEmpty == false, "Unexpected onEnd with \(String(describing: error))")
            ended = true
        })
    waitUntil("held output") { started }
    let live = engine.live
    expect(live?.mode == .dop && live?.output == nil, "Expected DoP before readback, got \(String(describing: live))")
    var refreshes = 0
    engine.refreshOutput {
        expect(Thread.isMainThread, "Readback ran off the main thread")
        expect(refreshes == 0, "Duplicate host readback callback")
        let output = engine.live?.output
        expect(output?.carrierVerified == true, "Expected verified carrier, got \(String(describing: output))")
        refreshes += 1
    }
    waitUntil("host readback") { refreshes == 1 }
    fakeAdvance(149)
    expect(abs(engine.position - 252 / 176400.0) < 1e-8, "Expected position at frame 252, got \(engine.position * 176400)")
    engine.volume = 0.8
    if detach {
        fakeDisconnect()
        waitUntil("lost route") { ended }
    } else {
        // Stop in the same main-thread turn, before the queued completion can run.
        engine.refreshOutput {
            expect(Thread.isMainThread, "Stale readback ran off the main thread")
            expect(refreshes == 1, "Unexpected stale readback after \(refreshes) callbacks")
            expect(engine.live == nil, "Readback completed with a live session after stop")
            refreshes += 1
        }
        engine.stop()
        waitUntil("discard stale readback") { refreshes == 2 }
    }
    let stats = finish()
    assertNoPCM(stats)
    expect(stats.cancelled > 0 && stats.gains == 0 && stats.played == 149 && stats.frames < frameCount,
           "Expected cancellation after 149 frames without gain")
    expect(ended == detach, "Unexpected completion, ended=\(ended)")
}
checkStall(detach: false)
checkStall(detach: true)
checkDirect(normal, offset: 252, expected: frameCount - 252)

// Same nominal metadata rate deliberately forces the PCM queue's media-type
// guard to do the work. It must not decode a DSD track as the next PCM item.
var next = normal
next.rate = pcm.rate
engine.nextTrack = { next }
scenario = "PCM to DSD boundary"
fakeReset(0, 0, 0, false, false)
var started = false, ended = false
engine.play(pcm, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
    onStart: { _, rate, _ in expect(rate == pcm.rate, "Unexpected PCM rate \(rate)"); started = true },
    onEnd: { message in expect(message == nil, "PCM failed with \(message ?? "")"); ended = true })
waitUntil("PCM boundary") { ended }
let stats = finish()
expect(started && stats.opened == 0 && stats.pcmConfigs == 1 && stats.pcmReaders == 1 && stats.pcmWrites == 1,
       "Expected a single PCM session, started=\(started)")
expect(stats.frames == 512 && stats.gains > 0, "Expected 512 PCM frames with gain")
print("Simulated playback passed: exact stereo words, DSD64/128/256 via DoP, seeks, CUE, rejection without fallback, cancellation, disconnect, PCM/DSD boundaries. No hardware used.")

// Back-to-back files: per-file DSD bytes restart after an odd number of
// frames. A single session must own exactly one start and one route setup.
func pair(_ a: Track, _ b: Track, firstFrames: Int, nextFrames: Int, offset: Int = 0, readers: Int = 2) {
    let direct = a.isDSD
    let rate = direct ? a.rate / 16 : a.rate
    scenario = "gapless \(rate) Hz frames=\(firstFrames)+\(nextFrames)"
    fakeReset(UInt64(offset), 0, 0, false, false)
    fakePeriod(UInt64(frameCount))
    var upcoming: Track? = b
    var events = [String]()
    engine.nextTrack = { upcoming }
    engine.onTransition = { item in
        expect(Thread.isMainThread && item.id == b.id && upcoming != nil, "Unexpected transition, events=\(events)")
        expect(fakeStats().played > firstFrames, "Transition before crossing frame \(firstFrames)")
        upcoming = nil
        events.append("transition")
    }
    engine.play(a, from: Double(offset) / rate, uid: "fake-usb", exclusive: true, match: true, dop: direct,
        onStart: { _, actual, _ in expect(actual == rate, "Unexpected rate \(actual)"); events.append("start") },
        onEnd: { message in expect(message == nil, "Pair failed with \(message ?? "")"); events.append("end") })
    waitUntil("pair") { events.last == "end" }
    expect(events == ["start", "transition", "end"], "Unexpected event order \(events)")
    let end = Double(nextFrames) / rate
    expect(abs(engine.position - end) < 1e-8, "Expected position \(end), got \(engine.position)")
    let stats = finish()
    expect(stats.started == 1 && stats.frames == firstFrames + nextFrames && stats.frames == stats.played,
           "Expected both tracks to play fully in one session")
    if direct {
        assertNoPCM(stats)
        expect(stats.opened == 1 && stats.gains == 0, "Expected one DoP open without gain")
    } else {
        expect(stats.opened == 0 && stats.pcmConfigs == 1 && stats.pcmReaders == readers && stats.gains == 1,
               "Unexpected number of PCM readers on one output")
    }
}
for rate in [176400, 352800, 705600] {
    let a = try makeTrack(rate)
    var b = a
    b.path += ".second.dsf"
    b.id = b.path
    try FileManager.default.copyItem(atPath: a.path, toPath: b.path)
    pair(a, b, firstFrames: frameCount - 29, nextFrames: frameCount, offset: 29)
}
var firstIndex = normal
firstIndex.id = normal.path + "#cue:1"
firstIndex.duration = 3721 / 176400.0
pair(firstIndex, cue, firstFrames: 3721, nextFrames: 33982)
var flac = pcm
flac.path = "second.flac"; flac.id = flac.path
pair(pcm, flac, firstFrames: 512, nextFrames: 512)
flac.id = flac.path + "#cue:2"
flac.start = 301 / 44100.0; flac.duration = 159 / 44100.0
pair(pcm, flac, firstFrames: 512, nextFrames: 159)
var firstPCM = pcm
firstPCM.id = pcm.path + "#cue:1"
firstPCM.duration = 171 / 44100.0
var secondPCM = firstPCM
secondPCM.id = pcm.path + "#cue:2"
secondPCM.start = firstPCM.duration
secondPCM.duration = 341 / 44100.0
pair(firstPCM, secondPCM, firstFrames: 171, nextFrames: 341, readers: 1)
secondPCM.start += 1 / 44100.0
pair(firstPCM, secondPCM, firstFrames: 171, nextFrames: 341)

// Pausing near the end of a track must not fade into the preloaded track.
scenario = "manual pause with a gapless successor"
fakeReset(0, 0, 0, true, false)
engine.nextTrack = { flac }
engine.onTransition = { _ in fail("Pause started the queued track") }
engine.play(pcm, from: 0, uid: "fake-usb", exclusive: false, match: true,
    onStart: { _, _, _ in }, onEnd: { _ in fail("Pause ended the track") })
waitUntil("preloaded successor") { fakeStats().started == 1 && fakeStats().frames > 512 }
fakeAdvance(497)
engine.stop(pausing: true)
let paused = finish()
expect(paused.paused == 1 && paused.pauseLimit == 512, "Pause did not stop at the gapless boundary")

// Revoke before and after speculative data has reached the ring. The tail
// of the current song must survive, but no stale item gets a transition.
func changeQueue(_ afterCommit: Bool, direct: Bool) {
    scenario = "queue edit afterCommit=\(afterCommit) direct=\(direct)"
    let a = direct ? firstIndex : pcm
    let b = direct ? cue : flac
    let end: UInt64 = direct ? 3721 : 512
    fakeReset(0, 0, 0, true, false)
    var reads = 0
    var done = false
    var upcoming: Track? = b
    engine.nextTrack = {
        reads += 1
        if !afterCommit && reads == 2 { upcoming = nil }
        return upcoming
    }
    engine.onTransition = { _ in fail("Removed queue item played") }
    engine.play(a, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: direct,
        onStart: { _, _, _ in }, onEnd: { message in
            expect(message == nil, "Queue edit failed with \(message ?? "")")
            done = true
        })
    waitUntil("staged audio while previous is still playing") {
        reads >= 2 && (!afterCommit || fakeStats().frames > end)
    }
    if afterCommit {
        upcoming = nil
        engine.queueChanged()
    }
    expect(engine.position == 0, "Expected held position, got \(engine.position)")
    fakeAdvance(fakeStats().frames)
    waitUntil("edited end") { done }
    let stats = finish()
    expect(stats.played == end && stats.started == 1, "Expected one start and playback through frame \(end)")
    if !afterCommit { expect(stats.frames == end, "Expected only \(end) frames to be submitted") }
}
for direct in [false, true] {
    changeQueue(false, direct: direct)
    changeQueue(true, direct: direct)
}

engine.onTransition = { _ in fail("Incompatible or malformed file was joined") }
var changed = try makeTrack(352800)
changed.rate = normal.rate
for (label, candidate) in [
    ("malformed", missing), ("stale", stale), ("changed", changed), ("other rate", try makeTrack(352800))
] {
    engine.nextTrack = { candidate }
    checkDirect(normal, offset: 0, expected: frameCount, next: label)
}
// Changes to the physical route between primary and speculative reads
// must be caught even when the entire song fits inside one buffer.
var disconnected = false
scenario = "disconnect before handoff"
fakeReset(0, 0, 0, false, false)
engine.nextTrack = { fakeDisconnect(); return cue }
engine.play(firstIndex, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
    onStart: { _, _, _ in }, onEnd: { message in expect(message != nil, "Missing disconnect error"); disconnected = true })
waitUntil("disconnect before handoff") { disconnected }
let lost = finish()
assertNoPCM(lost)
expect(lost.frames == 3721 && lost.started == 1, "Expected only the first 3721 frames")
// A virtual SMB file with 716 ms still queued: the second decoder is open
// early but none of its PCM has yet been published. No real volume is touched.
var longPCM = pcm
longPCM.path = "/Volumes/Mock/long.wav"; longPCM.id = longPCM.path
longPCM.duration = 31600 / 44100.0
scenario = "early network prefetch"
fakeReset(0, 0, 0, true, false)
var offer: Track? = pcm
var notified = false
var completed = false
engine.nextTrack = { offer }
engine.onTransition = { track in
    expect(track.id == pcm.id && !notified, "Unexpected or duplicate prefetch transition")
    notified = true
    offer = nil
}
engine.play(longPCM, from: 0, uid: "fake-usb", exclusive: true, match: true,
    onStart: { _, _, _ in }, onEnd: { message in
        expect(message == nil, "Prefetch failed with \(message ?? "")")
        completed = true
    })
waitUntil("early network prefetch") { fakeStats().pcmReaders == 2 }
let prefetched = fakeStats()
expect(!notified && prefetched.frames == 31600 && prefetched.played == 0, "Prefetch advanced playback, notified=\(notified)")
fakeAdvance(30000)
waitUntil("committed prefix") { fakeStats().frames == 31600 + 512 }
expect(!notified, "Transition before the last 1600 frames")
fakeAdvance(1600 + 512)
waitUntil("network handoff") { completed }
expect(notified, "Missing network transition")
let network = finish()
expect(network.pcmConfigs == 1 && network.started == 1 && network.played == 32112, "Expected 32112 frames in one session")
print("Gapless mock passed: single-session PCM, three DoP rates, CUE, queue edits before/after commit, stale files and route changes.")

// Buffer pressure follows time in audio frames rather than file size.
scenario = "adaptive buffering"
var plan = BufferPlan(rate: 44100, capacity: 524288)
expect(plan.seconds == 3.5, "Expected initial target 3.5s, got \(plan.seconds)")
expect(plan.sample(delay: 0.2, frames: 4096, depleted: false) && plan.seconds == 5.0, "Expected 5s, got \(plan.seconds)")
expect(plan.sample(delay: 0, frames: 4096, depleted: true) && plan.seconds == 6.5, "Expected 6.5s, got \(plan.seconds)")
expect(plan.sample(delay: 3, frames: 4096, depleted: false) && plan.seconds == 8.0, "Expected 8s, got \(plan.seconds)")
for _ in 0..<200 { _ = plan.sample(delay: 0.001, frames: 44100, depleted: false) }
expect(plan.seconds == 2.5, "Expected steady target 2.5s, got \(plan.seconds)")
var large = BufferPlan(rate: 705600, capacity: 4194304)
_ = large.sample(delay: 3, frames: 4096, depleted: false)
expect(large.seconds > 5.9 && large.seconds < 6, "Unexpected high-rate buffer target \(large.seconds)")

enum Interruption { case resume, pause, replace, prolonged, disconnect, starve }
func networkRead(_ behavior: Interruption) {
    // The C fake returns short reads plus a transient failure mid-song.
    // Every stereo sample is checked against an absolute source frame.
    var t = longPCM
    t.path = "/Volumes/Mock/retry.wav"; t.id = t.path; t.duration = 53200 / 44100.0
    engine.nextTrack = { nil }
    scenario = "network read \(behavior)"
    engine.onTransition = { _ in fail("Unexpected transition") }
    fakeReset(333, 0, 0, false, false)
    fakeNetwork(0, behavior == .prolonged ? 10 : 1, behavior == .replace)
    var starts = 0, stopped = false
    var problem: String?
    engine.play(t, from: 333 / 44100.0, uid: "fake-usb", exclusive: true, match: true, dop: false,
        onStart: { _, _, _ in starts += 1 },
        onEnd: { reason in stopped = true; problem = reason })
    // The reader cannot finish recovery while the main thread is observing
    // the retry or injecting an interruption, even if the backoff has elapsed.
    waitUntil("retry state") { engine.bufferStatus?.retrying == true && starts > 0 }
    let before = fakeStats().played
    expect(before > 0 && before < 53200, "Expected an interruption mid-track, got frame \(before)")
    switch behavior {
    case .resume: waitUntil("PCM retry after backoff") { fakeStats().retryWaiting }
    case .pause: engine.stop(pausing: true)
    case .disconnect: fakeDisconnect()
    case .starve: fakeStarve()
    case .replace, .prolonged: break
    }
    if behavior != .pause {
        fakeAllowRetry()
        waitUntil("recovery or safe stop") { stopped }
    }
    let final = finish()
    expect(starts == 1 && final.started == 1 && final.network == 1 && final.pcmConfigs == 1,
           "Expected one network session, start callbacks=\(starts)")
    expect(final.pcmReaders <= 4 && engine.bufferStatus == nil, "Exceeded retry budget or retained buffer status")
    if behavior == .resume {
        expect(problem == nil && final.played == 53200 - 333 && final.pcmReaders == 2,
               "Expected 52867 frames after one retry, error=\(String(describing: problem))")
    } else {
        expect(final.played == before, "Playback advanced past frame \(before)")
        if behavior == .pause { expect(!stopped, "Explicit pause triggered onEnd") }
        else { expect(problem != nil, "Expected a playback error") }
        if behavior == .replace {
            expect(final.pcmReaders == 1 && problem?.contains(L("audio.sourceReplaced")) == true,
                   "Expected source replacement without reopen, got \(problem ?? "")")
        }
        if behavior == .prolonged {
            // Feed.withReader stops on either limit. A slow runner can hit the
            // deadline during backoff, before all three reopens take place.
            let reopens = final.pcmReaders - 1
            expect(problem == L("audio.playbackStoppedWhenTheConnectionFailed"),
                   "Expected a connection failure, got \(problem ?? "")")
            expect(reopens == 3 || ((1...2).contains(reopens) && final.failureToCloseSeconds >= 2.3),
                   "Stopped after \(reopens) retries in \(final.failureToCloseSeconds)s, before either limit")
            print("Prolonged outage stopped after \(reopens) retries in \(final.failureToCloseSeconds)s")
        }
    }
}
for action: Interruption in [.resume, .replace, .prolonged, .pause, .disconnect, .starve] { networkRead(action) }

// The synthetic DSF is a local test file classified as remote by FakeBackend.
// A transient preflight problem cannot acquire the device before validation.
var simulated = normal
simulated.path += ".net.dsf"; simulated.id = simulated.path
try FileManager.default.copyItem(atPath: normal.path, toPath: simulated.path)
for pause in [true, false] {
    scenario = "DSD preflight pause=\(pause)"
    fakeReset(0, 0, 0, false, false)
    fakeNetwork(1, 0, false)
    var ended = false
    engine.play(simulated, from: 0, uid: "fake-usb", exclusive: true, match: true, dop: true,
        onStart: { _, _, _ in expect(!pause, "Playback started during interrupted preflight") },
        onEnd: { reason in expect(reason == nil, "Preflight failed with \(reason ?? "")"); ended = true })
    // Exercise both cancellation and resumption with the retry already in flight.
    waitUntil("DSD interrupted preflight") { engine.bufferStatus?.retrying == true && fakeStats().retryWaiting }
    expect(fakeStats().opened == 0, "Device acquired before preflight completed")
    if pause {
        engine.stop()
    } else {
        fakeAllowRetry()
        waitUntil("DSD preflight completion") { ended }
    }
    let outcome = finish()
    assertNoPCM(outcome)
    expect(ended == !pause, "Unexpected preflight completion, ended=\(ended)")
    expect(outcome.opened == (pause ? 0 : 1) && outcome.played == (pause ? 0 : frameCount),
           "Expected \(pause ? 0 : frameCount) frames after preflight")
}
print("Network mock passed: adaptive target, exact resume after partial reads, bounded retries, stamp mismatch, disconnect, pause and latched underrun.")

for rejection in [0,4,6] {
    scenario = "integer playback rejection=\(rejection)"
    fakeReset(0,Int32(rejection),0,false,false)
    var second = pcm
    second.id = "second"
    var offer: Track? = second
    var joined = false, done = false
    engine.nextTrack = { offer }
    engine.onTransition = { t in
        expect(t.id == second.id, "Unexpected integer transition")
        joined = true
        offer = nil
    }
    let config = RenderOptions(integer: true, seconds:30, memory:128, scale:{ _ in fail("Integer ReplayGain") })
    engine.play(pcm, from:0, uid:"fake-usb",exclusive:true,match:true,options:config,
        onStart:{ _,rate,hog in
            expect(rate == 44100 && hog && rejection == 0, "Unexpected integer start at \(rate) Hz exclusive=\(hog)")
            engine.volume = 0.05
        },onEnd:{ error in
            expect((error != nil) == (rejection != 0), "Unexpected integer completion \(String(describing: error))")
            done = true
        })
    waitUntil("integer carrier") { done }
    let report = finish()
    assertNoPCM(report)
    expect(report.opened == 1 && report.gains == 0 && report.frames == (rejection == 0 ? 1024 : 0),
           "Unexpected integer output or gain")
    expect(joined == (rejection == 0), "Unexpected integer handoff, joined=\(joined)")
}
print("Integer session passed: exact frames, no volume or ReplayGain, no fallback, gapless transition.")

engine.nextTrack = nil
engine.onTransition = nil
engine.volume = 1
for status in [4, 6, 2, 1] {
    scenario = "automatic integer negotiation \(status)"
    fakeReset(0, Int32(status), 0, false, false)
    var done = false, started = false
    let options = RenderOptions(integer: true, automatic: true, preferInteger: true, allowShared: true)
    engine.play(pcm, from: 0, uid: "fake-usb", exclusive: true, match: true, options: options,
        onStart: { name, rate, exclusive in
            expect(status != 1 && name == "DX5 II" && rate == 44100, "Wrong target")
            let live = engine.live!
            expect(live.mode == .floatPCM && exclusive == (status != 2), "Wrong fallback")
            expect(live.conversion == (status == 2 ? .busy : status == 4 ? .noInteger : .deviceGain), "Wrong reason")
            started = true
        }, onEnd: { error in
            expect((error == nil) == (status != 1), "Disconnect must stop")
            done = true
        })
    waitUntil("compatibility") { done }
    engine.shutdown()
    waitUntil("all paths released") { fakeStats().destroyed == (status == 1 ? 1 : 2) }
    expect(started == (status != 1) && fakeStats().frames == (status == 1 ? 0 : 512), "Unexpected fallback audio")
}
scenario = "DoP carrier unavailable before start"
fakeReset(0, 0, 0, false, false)
var missingCarrier = pcm
missingCarrier.format = "DSD256"
missingCarrier.rate = 11_289_600
var complete = false
engine.play(missingCarrier, from: 0, uid: "ru7", exclusive: true, match: true, dop: true,
            options: RenderOptions(automatic: true), onStart: { name, rate, _ in
    expect(engine.live?.conversion == .noCarrier && name == ru7.name && rate == 176400, "Wrong DSD conversion")
}, onEnd: { error in expect(error == nil, "Unexpected DSD error"); complete = true })
waitUntil("converted DSD") { complete }
engine.shutdown()
waitUntil("both routes released") { fakeStats().destroyed == 2 }
expect(fakeStats().opened == 0 && fakeStats().pcmConfigs == 1 && fakeStats().frames == 512, "Missing fallback")
print("Automatic PCM negotiation, disconnect, DSD carrier fallback and contiguous CUE reuse passed.")
