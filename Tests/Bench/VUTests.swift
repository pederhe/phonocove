#if DEBUG
import Cocoa

extension Player {
    func checkVUPlayer(_ snap: (String, NSView?) -> Void) {
        let songs = catalog.byID.entries.sorted { $0.rate < $1.rate }
        let track = songs[0]
        simulatePlayback = true
        play(songs, 0)
        toggleFull()
        let original = prefs.queue
        precondition(full && !showingVU && vuPanel.isHidden)
        snap("vu-cover", nil)
        root.hits.first { $0.tip == L("transport.vu.showMeters") }!.click()
        precondition(showingVU && !vuPanel.isHidden && playing && now?.id == track.id)
        precondition(prefs.queue == original && timeView.frame == vuLayout.seek)
        precondition(!timeView.frame.intersects(vuPanel.frame))
        snap("vu-first", nil)
        precondition(root.hits.contains { $0.tip == L("transport.pauseSpace") })
        precondition(timeView.hits.contains { $0.tip == L("transport.dragToSeek") })
        let gain = prefs.gain
        let control = root.hits.first { $0.tip == L("transport.vu.sensitivity") }!

        // A 24-bit, 96 kHz stereo tone at −10 and −13 dBFS used to pin both needles.
        let tone = SampleBlock(direct: false, integer: true, capacity: 960)
        let levels = VULevels(rate: 96000, capacity: 96000)
        for i in 0..<960 {
            let wave = sin(2 * .pi * Double(i) / 96) * 8388608
            tone.integers![2*i] = Int32(wave * pow(10, -10.0 / 20)) << 8
            tone.integers![2*i+1] = Int32(wave * pow(10, -13.0 / 20)) << 8
        }
        for _ in 0..<100 { levels.append(tone, count: 960) }
        let settled = levels.level(played: 96000)
        vuPanel.show(settled)
        let reading = vuPanel.needleAmplitudes
        precondition(abs(reading.x - 1) < 0.002 && abs(reading.y - pow(10, -3.0 / 20)) < 0.002)
        snap("vu-reference", nil)

        func setReference(_ db: Int) {
            control.drag!(P(x: control.r.minX + CGFloat(db) / 28 * control.r.width, y: control.r.midY), true)
            precondition(prefs.vuReference == db && prefs.gain == gain)
        }
        setReference(0)
        precondition(vuPanel.needleAmplitudes == settled)
        setReference(28)
        precondition(vuPanel.needleAmplitudes == .init(repeating: pow(10, 3.0 / 20)))
        setReference(10)
        precondition(vuPanel.needleAmplitudes == reading)
        setReference(24)

        // Use real decoded sample data with the hardware output still disabled.
        let rate = track.rate
        let frames = Int(rate * 4)
        let block = SampleBlock(direct: false, capacity: frames)
        let meter = VULevels(rate: rate, capacity: frames)
        let reader = tyReadOpen(track.path, rate, 0)!
        defer { tyReadClose(reader) }
        let count = tyRead(reader, block.pcm, UInt32(frames))
        precondition(count == frames)
        meter.append(block, count: frames)
        let value = meter.level(played: UInt64(rate * 3.15))
        precondition(value.x > 0 && value.y > 0 && value.x != value.y)
        preview = 3.15
        tick()
        vuPanel.show(value)
        snap("vu-amber", nil)
        root.hits.first { $0.tip == L("transport.vu.blue") }!.click()
        vuPanel.show(value)
        snap("vu-blue", nil)
        save(true)
        let state = try! recordStore.read()
        precondition(state.vuMode == true && state.vuBlue == true && state.vuReference == 24)
        window.setContentSize(NSSize(width: 940, height: 620))
        layout()
        vuPanel.show(value)
        snap("vu-small", nil)
        precondition(!vuPanel.frame.intersects(vuLayout.row) && !vuLayout.row.intersects(timeView.frame))
        message(L("menu.demoTracksAdded"))
        precondition(!feedback.isHidden && !feedback.frame.intersects(timeView.frame) && !feedback.frame.intersects(vuLayout.row))
        feedback.dismiss()
        for size in [NSSize(width: 1920, height: 620), NSSize(width: 2560, height: 1440)] {
            let layout = VULayout(size)
            precondition(layout.panel.minY > 50 && layout.seek.maxY < size.height - 77)
        }
        root.hits.first { $0.tip == L("transport.vu.showCover") }!.click()
        precondition(vuPanel.isHidden && full && playing && prefs.queue == original && elapsed == 3.15)
        snap("vu-restored", nil)
        root.hits.first { $0.tip == L("transport.vu.showMeters") }!.click()
        toggleMini()
        precondition(mini && vuPanel.isHidden)
        toggleMini()
        precondition(showingVU && !vuPanel.isHidden)
        preview = nil
        pause()
        toggleFull()
        precondition(vuPanel.isHidden && !playing && !full)
        print("VU player passed: real FLAC levels, display switching, saved settings, controls, mini and restore")
    }
}
#endif
