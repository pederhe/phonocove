#if DEBUG
import AppKit

extension Player {
    func checkFidelity(_ fixture: String, snap: @escaping (String, NSView?) -> Void) throws {
        let original = prefs
        defer { prefs = original }
        var sample = Track(path: "/a/01.wav", title: "Rain", artist: "Harbor", album: "Island",
                           format: "WAV", rate: 44100, bits: 16, duration: 181)
        prefs = Settings()
        precondition(!renderOptions(sample).integer)
        prefs.switchOutput(to: "test.amp", name: "Amp")
        precondition(prefs.exclusive && prefs.automaticExclusive == true && !renderOptions(sample).integer)
        prefs.gain = 1
        precondition(renderOptions(sample).integer && renderOptions(sample).allowShared)
        prefs.match = false
        precondition(!renderOptions(sample).integer)
        prefs.match = true
        prefs.gain = 0
        precondition(!renderOptions(sample).integer)
        prefs.gain = 1
        listening.replay = 2
        precondition(!renderOptions(sample).integer)
        listening.replay = 0
        matchGains[sample.id] = 0.75
        precondition(!renderOptions(sample).integer)
        matchGains.removeAll()

        // Same request sizes as playback, including the prefetch of the next
        // CUE index. The full render is the reference for both length and data.
        for ext in ["wav", "flac", "m4a"] {
            sample.path = fixture + "/audio." + ext
            sample.id = sample.path + "#cue:1"
            for rate in [44100, 48000] {
                let block = SampleBlock(direct: false, integer: false, capacity: 16384)
                func read(_ stream: TrackStream, prefetch: Bool = false) throws -> [Float] {
                    var result = [Float]()
                    while stream.remaining > 0 {
                        let goal = prefetch && result.isEmpty ? Int(Double(rate) * 0.14) : block.capacity
                        let n = try stream.read(block, offset: 0, count: goal)
                        if n == 0 { break }
                        result.append(contentsOf: UnsafeBufferPointer(start: block.pcm, count: n * 2))
                    }
                    return result
                }
                sample.duration = 3
                let full = try read(TrackStream(sample, from: 0, rate: Double(rate), direct: false))
                precondition(full.count == rate * 6)
                sample.duration = 92.0 / 75
                var next = sample
                next.id = sample.path + "#cue:2"
                next.start = sample.duration
                next.duration = 3 - next.start
                let stream = try TrackStream(sample, from: 0, rate: Double(rate), direct: false)
                let first = try read(stream)
                precondition(stream.continueCue(from: sample, to: next, rate: Double(rate)))
                let second = try read(stream, prefetch: true)
                precondition(first + second == full)
                print("CUE \(ext) at \(rate) Hz matches continuous decode, \(full.count / 2) frames")
            }
        }

        let meter = tyMeterCreate(44100)!
        let a: [Int32] = [0,0,2147418112,0,2147418112,0]
        let b: [Int32] = [2147418112,0,2147418112,0,0,Int32.min]
        precondition(tyMeterAdd(meter, nil, a, 3, 16) && tyMeterAdd(meter, nil, b, 3, 16))
        let result = tyMeterFinish(meter)
        precondition(result.clipped == 5 && result.plateaus == 1)
        tyMeterFree(meter)

        var tracks = [Track]()
        var stats = [String: Measurement]()
        for name in ["First pressing", "Remaster"] {
            for i in 1...3 {
                let song = Track(path: "/\(name)/\(i).flac", title: "Song \(i)", artist: "Harbor",
                                 album: "Island", format: "FLAC", rate: 96000, bits: 24,
                                 duration: 170, number: name == "Remaster" ? 4 - i : i)
                tracks.append(song)
                let better = name == "First pressing"
                stats[song.id] = Measurement(fileHash: "", audioHash: "", stamp: "s",
                    lufs: better ? -17 : -11, peak: -1, crest: better ? 16 : 12,
                    clipped: better ? 1 : 9, usedBits: better ? 16 : 24, highBand: -68, energy: [:],
                    exact: true, plateaus: better ? 0 : 2)
            }
        }
        let album = Album.organize(tracks, rules: AlbumRules())[0]
        func report() -> EditionComparison {
            EditionComparison(album, labels: [:], measurements: stats)
        }
        let comparison = report()
        precondition(comparison.matched == 3 && comparison.recommendation == 0)
        precondition(comparison.rows[0].riskyTracks == 0 && comparison.rows[1].riskyTracks == 3)
        precondition(comparison.audition([])?.map(\.title) == ["Song 1", "Song 1"])
        let saved = stats
        for t in tracks.prefix(3) { stats[t.id]?.crest = 12.3 }
        precondition(report().recommendation == nil)
        stats = saved
        stats[tracks[0].id] = nil
        precondition(report().recommendation == nil && report().missing.count == 1)
        stats = saved
        stats[tracks[0].id]?.exact = false
        precondition(report().recommendation == nil)
        tracks[0].title = "Different song"
        let changed = Album.organize(tracks, rules: AlbumRules())[0]
        precondition(EditionComparison(changed, labels: [:], measurements: saved).recommendation == nil)
        prefs.shelf.measurements = saved
        albumRules.preferred[album.familyID] = album.versions[1].id
        let panel = EditionPanel(album, report: comparison)
        panel.appearance = NSApp.appearance
        panel.contentView?.layoutSubtreeIfNeeded()
        snap("edition-comparison", panel.contentView)
        precondition(panel.list.selection == [0] && panel.prefer.isEnabled && panel.primary.isEnabled)
        panel.list.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        precondition(!panel.prefer.isEnabled && panel.primary.isEnabled)
        precondition(albumRules.preferred[album.familyID] == album.versions[1].id)
        print("Automatic routing, meter, local comparison, abstention and manual preference passed")
    }
}
#endif
