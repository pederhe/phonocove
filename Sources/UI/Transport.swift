import Cocoa

extension Player {
    func controls(_ c: Surface, _ r: R, large: Bool = false) {
        let active = large ? Color.white : accent
        let fg = large ? Color.white : ink
        let center = r.midY
        let w: CGFloat = large ? 54 : 32
        let idle = !large && now == nil
        func b(_ i: Int, _ symbol: String, _ tip: String, _ chosen: Bool = false, _ click: @escaping () -> Void) {
            let p = r.minX + CGFloat(i) * r.width / 4
            let secondary = i == 0 || i == 4
            let size: CGFloat = i == 2 ? (large ? 34 : 19) : secondary ? (large ? 19 : 12) : (large ? 23 : 15)
            let opacity: CGFloat = idle ? (secondary ? 0.38 : 0.55) : (secondary ? 0.72 : 1)
            let tint = chosen ? active : fg.withAlphaComponent(opacity)
            let rect = R(x: p - w / 2, y: center - w / 2, width: w, height: w)
            if large && showingVU && i == 2 {
                box(rect, w / 2, c.hover == c.hits.count ? .white : rgb(0xF6F4EE))
                icon(symbol, rect.offsetBy(dx: playing ? 0 : 1, dy: 0), 23, rgb(0x18191A))
                c.tap(rect, tip, click)
            } else {
                c.button(symbol, rect, size, tint, tip, click)
            }
            if chosen { box(R(x: p - 2, y: center + w / 2 - 1, width: 4, height: 4), 2, tint) }
        }
        b(0, "shuffle", L("transport.shuffle"), prefs.shuffle) {
            self.toggleShuffle()
        }
        b(1, large ? "backward.end.fill" : "backward.fill", L("menu.previousTrack")) { self.prev() }
        b(2, playing ? "pause.fill" : "play.fill", playing ? L("transport.pauseSpace") : L("transport.playSpace")) { self.toggle() }
        b(3, large ? "forward.end.fill" : "forward.fill", L("menu.nextTrack")) { self.next() }
        b(4, prefs.loop == 2 ? "repeat.1" : "repeat", [L("transport.playInOrder"), L("transport.repeatAll"), L("transport.repeatOne")][prefs.loop], prefs.loop != 0) {
            self.prefs.loop = (self.prefs.loop + 1) % 3
            self.engine.queueChanged()
            self.save()
            self.redraw()
            self.message([L("transport.playInOrder"), L("transport.repeatAll"), L("transport.repeatOne")][self.prefs.loop], seconds: 1.3)
        }
    }
    func scrub(_ c: Surface, _ t: Track, _ r: R, _ tint: Color) {
        let value = t.duration > 0 ? elapsed / t.duration : 0
        c.slider(r, value, tint, L("transport.dragToSeek")) { value, done in
            guard self.now?.id == t.id else { return }
            if done {
                self.seek(t.duration * value)
            } else {
                self.preview = t.duration * value
                self.tick()
            }
        }
    }
    // A shared geometry keeps the hit targets and the separately composited
    // seek bar aligned at every window width, including the floating mini player.
    private struct StripLayout {
        let first: CGFloat
        let span: CGFloat
        let art: CGFloat
        let side: CGFloat
        let text: CGFloat
        let divider: CGFloat
        let queue: CGFloat
        let showDevice: Bool

        init(width: CGFloat, mini: Bool, station: Bool) {
            showDevice = !mini && width >= (station ? 840 : 660)
            first = mini ? 32 : 39
            span = mini ? 136 : 132
            art = first + span + 27
            side = mini ? 44 : 38
            text = art + side + 11
            queue = width - (mini ? 98 : 95)
            divider = queue - (showDevice ? (width >= 745 ? 228 : 194) : 50)
        }
    }
    // Keep time updates on their own small layer, separate from the album
    // thumbnails, gradients and shadows. Stopped playback has no display timer.
    func positionTime() {
        timeView.isHidden = now == nil
        guard now != nil else { return }
        if showingVU {
            timeView.frame = vuLayout.seek
        } else if full && !mini {
            let w = root.bounds.width
            let h = root.bounds.height
            let size = floor(min(w * 0.391, h - 235, 635))
            let y = round((h - size) / 2) - 27 + size / 2
            timeView.frame = R(x: w - round((w - size * 2) / 3) - size, y: y - 12, width: size, height: 48)
        } else {
            let strip = StripLayout(width: bar.frame.width, mini: mini, station: activeStation != nil)
            timeView.frame = R(
                x: bar.frame.minX + strip.text, y: bar.frame.midY + (mini ? 8 : 0) + (activeStation == nil ? 0 : 5),
                width: max(1, strip.divider - strip.text - 12), height: 22)
        }
    }
    func drawTime(_ c: Surface) {
        guard let t = now else { return }
        let w = c.bounds.width
        if showingVU {
            let slot: CGFloat = t.duration >= 3600 ? 72 : 48
            label(clock(elapsed), R(x: 0, y: 0, width: slot, height: 26), 13, dimVU, .medium, .left, true)
            label(clock(t.duration), R(x: w - slot, y: 0, width: slot, height: 26), 13, dimVU, .medium, .right, true)
            scrub(c, t, R(x: slot, y: 0, width: w - 2 * slot, height: 26), tintVU)
        } else if full && !mini {
            let dim = Color.white.withAlphaComponent(0.75)
            scrub(c, t, R(x: 4, y: 0, width: w - 8, height: 24), .white)
            label(clock(elapsed), R(x: 0, y: 22, width: 112, height: 25), 13, dim, .medium, .left, true)
            label(clock(t.duration), R(x: w - 114, y: 22, width: 114, height: 25), 13, dim, .medium, .right, true)
        } else {
            let slot: CGFloat = t.duration >= 3600 || elapsed >= 3600 ? 53 : 36
            label(clock(elapsed), R(x: 0, y: 1, width: slot, height: 19), 10.5, pale, .regular, .left, true)
            label(clock(t.duration), R(x: w - slot, y: 1, width: slot, height: 19), 10.5, pale, .regular, .right, true)
            scrub(c, t, R(x: slot, y: 0, width: max(20, w - 2 * slot), height: 22), ink)
        }
    }
    func transport(_ c: Surface) {
        let w = c.bounds.width
        let y = c.bounds.midY + (mini ? 7 : 0)
        let station = activeStation
        let strip = StripLayout(width: w, mini: mini, station: station != nil)
        if !mini {
            let r = c.bounds.insetBy(dx: 12, dy: 12)
            let radius = r.height / 2
            let material = dark ? rgb(0x39393C, 0.98) : rgb(0xF3F3F5, 0.98)
            let rim = dark ? rgb(0xFFFFFF, 0.13) : rgb(0xFFFFFF, 0.95)
            box(r, radius, material, shadow: 8)
            box(r.insetBy(dx: 0.5, dy: 0.5), radius - 0.5, .clear, rim)
        }
        controls(c, R(x: strip.first, y: y - 20, width: strip.span, height: 40))
        let right = strip.divider
        let area = R(x: strip.art - 5, y: y - 24, width: right - strip.art, height: 48)
        if mini || now != nil {
            let tip = mini ? L("transport.returnToMainWindow") : L("menu.nowPlaying")
            c.tap(area, tip, menu: { if let t = self.now { self.songMenu(t) } }) { self.toggleFull() }
        }
        if let t = now {
            cover(t, R(x: strip.art, y: y - strip.side / 2, width: strip.side, height: strip.side), 6)
            let title = buffering ? L("transport.buffering") : starting ? L("transport.loading") : t.title
            let tx = strip.text
            let space = right - tx - 43
            let tw = min(width(title, 13, .semibold) + 3, max(62, space * 0.66))
            if let station {
                let source = L("forYou.radio", station.request)
                let row = R(x: tx, y: y - 26, width: space, height: 16)
                icon("radio", R(x: tx, y: row.minY, width: 15, height: 16), 10, linkBlue)
                label(source, R(x: tx + 19, y: row.minY, width: space - 19, height: 16), 11, linkBlue, .semibold)
                c.tap(row, source) {
                    if self.mini { self.toggleMini() }
                    if self.section != recommendationsSection { self.navigate(recommendationsSection) }
                    self.showStation(station.request)
                }
            }
            let line = station == nil ? y - 21 : y - 13
            label(title, R(x: tx, y: line, width: tw, height: 22), 13, ink, .semibold)
            label(t.displayArtist, R(x: tx + tw + 7, y: line, width: space - tw - 7, height: 22), 12, pale)
            let liked = prefs.liked.contains(t.id)
            c.button(
                liked ? "heart.fill" : "heart", R(x: right - 39, y: y - 24, width: 31, height: 24), 13,
                liked ? accent : pale,
                liked ? L("browse.removeFromFavorites") : L("browse.addToFavorites")
            ) { self.like(t) }
        } else {
            let mark = R(x: c.bounds.midX - 19, y: y - 19, width: 38, height: 38)
            icon("waveform", mark, 21, ink.withAlphaComponent(0.35), .semibold)
        }
        let q = strip.queue
        if now != nil {
            box(R(x: right, y: y - 14, width: 1, height: 28), 0, edge)
        }
        let deviceIcon = R(x: right + 9, y: y - 17, width: 32, height: 34)
        c.button("hifispeaker", deviceIcon, 16, dopActive ? linkBlue : ink, L("transport.audioOutputAndSignalPath")) { self.outputs() }
        if strip.showDevice {
            let title = device.replacingOccurrences(of: "TOPPING ", with: "", options: [.caseInsensitive])
            let tx = right + 44
            let available = q - tx - 9
            let mode = "  ·  " + outText
            let modeWidth = width(mode, 12, .medium) + 1
            let showMode = width(title, 12, .medium) + modeWidth + 3 <= available
            let nameWidth = showMode ? available - modeWidth : available
            let titleWidth = min(nameWidth, width(title, 12, .medium) + 1)
            label(title, R(x: tx, y: y - 19, width: titleWidth, height: 20), 12, ink, .medium)
            if showMode {
                label(mode, R(x: tx + titleWidth, y: y - 19, width: modeWidth, height: 20), 12, ink, .medium)
            }
            var desc = actualRate > 0 ? "PCM · " + hz(actualRate) : (showMode ? L("browse.audioOutput") : outText)
            if let t = now, t.isDSD {
                if usesDoP {
                    desc = dopActive ? t.format + " → DoP" : L("transport.doPStandby")
                } else {
                    let conversion = t.format + " → PCM"
                    let detail = conversion + " " + hz(actualRate)
                    desc = actualRate > 0 && width(detail, 11) + 1 <= available ? detail : conversion
                }
            }
            if usesInteger { desc = actualRate > 0 ? L("transport.bitPerfect") + hz(actualRate) : L("transport.bitPerfectStandby") }
            label(desc, R(x: tx, y: y, width: available, height: 19), 11, dopActive || usesInteger ? linkBlue : pale)
            c.tap(R(x: tx - 3, y: y - 22, width: available + 8, height: 44), device + " · " + desc + L("transport.signalPath")) {
                self.outputs()
            }
        }
        c.button("list.bullet", R(x: q, y: y - 17, width: 32, height: 34), 15, section == 7 ? accent : ink, L("player.playQueue")) {
            self.showQueue()
        }
        volumeButton(c, R(x: q + 35, y: y - 17, width: 32, height: 34), ink)
        if mini {
            c.button("arrow.up.left.and.arrow.down.right", R(x: w - 37, y: 2, width: 28, height: 26), 11, ink, L("transport.returnToMainWindow")) {
                self.toggleMini()
            }
        }
    }
    func palette(_ t: Track) -> [Color] {
        if gradientKey == t.artworkID && !gradient.isEmpty { return gradient }
        guard let image = art(t) else { return [rgb(0x594551), rgb(0x20324B), rgb(0x192233)] }
        var repr = R(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &repr, context: nil, hints: nil) else {
            return [rgb(0x474556), rgb(0x162636)]
        }
        let n = 6
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        bytes.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4 * n,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(cg, in: R(x: 0, y: 0, width: n, height: n))
        }
        func sample(_ i: Int, _ shade: CGFloat) -> Color {
            let k = i * 4
            let r = CGFloat(bytes[k])
            let g = CGFloat(bytes[k + 1])
            let b = CGFloat(bytes[k + 2])
            let scale = shade / max(115, max(r, g, b))
            return Color(srgbRed: 0.058 + r * scale, green: 0.062 + g * scale, blue: 0.084 + b * scale, alpha: 1)
        }
        // Choose the more saturated highlights for the top of the listening view.
        let highlight =
            (0..<(n * n)).max { a, b in
                func saturation(_ i: Int) -> Int {
                    let v = [Int(bytes[4 * i]), Int(bytes[4 * i + 1]), Int(bytes[4 * i + 2])]
                    return 2 * v.max()! - v.min()!
                }
                return saturation(a) < saturation(b)
            } ?? 34
        gradient = [sample(highlight, 0.42), sample(20, 0.24), sample(1, 0.12)]
        gradientKey = t.artworkID
        return gradient
    }
    func listening(_ c: Surface, _ t: Track) {
        let w = c.bounds.width
        let h = c.bounds.height
        if showingVU {
            grad(c.bounds, [prefs.vuBlue == true ? rgb(0x1D303A) : rgb(0x382921), rgb(0x19191B), rgb(0x101113)], 80)
        } else {
            grad(c.bounds, palette(t), 77)
        }
        listeningMode(c)
        let white = Color.white
        let dim = white.withAlphaComponent(0.75)
        c.button("chevron.down", R(x: 100, y: 16, width: 33, height: 31), 15, white, L("transport.backToLibrary")) { self.back() }
        label(L("transport.backToLibrary"), R(x: 143, y: 16, width: 130, height: 31), 14, white, .medium)
        c.tap(R(x: 136, y: 16, width: 135, height: 31), L("transport.backToLibrary")) { self.back() }
        c.button("arrow.down.right.and.arrow.up.left", R(x: w - 148, y: 15, width: 45, height: 33), 16, white, L("transport.miniPlayer")) {
            self.toggleMini()
        }
        c.button("list.bullet", R(x: w - 95, y: 15, width: 45, height: 33), 16, white, L("player.playQueue")) { self.showQueue() }
        if showingVU {
            drawVUPlayer(c, t)
            listeningFooter(c, x: vuLayout.panel.minX)
            return
        }
        let size = floor(min(w * 0.391, h - 235, 635))
        let x = round((w - size * 2) / 3)
        let y = round((h - size) / 2) - 27
        let tx = w - x - size
        let ratio = size / 480
        cover(t, R(x: x, y: y, width: size, height: size), 14, 23)
        label(t.album, R(x: x, y: y + size + 18, width: size - 55, height: 28), 17, white, .semibold)
        label(
            t.displayAlbumArtist + (t.year == 0 ? "" : "   ·   \(t.year)"), R(x: x, y: y + size + 47, width: size - 20, height: 22),
            14, dim)
        c.button("ellipsis", R(x: x + size - 35, y: y + size + 18, width: 34, height: 30), 16, white, L("browse.moreOptions")) {
            self.songMenu(t)
        }
        let source = activeStation.map { " · " + L("forYou.radio", $0.request) } ?? ""
        icon(source.isEmpty ? "waveform" : "radio", R(x: tx, y: y + 4, width: 23, height: 30), 16, white)
        label(
            stationStatus + source,
            R(x: tx + 31, y: y + 3, width: size - 145, height: 32), 14, white, .medium)
        label(
            String(format: "%02d   /   %02d", cursor + 1, queue.count),
            R(x: tx + size - 144, y: y + 3, width: 139, height: 32), 14, dim, .medium, .right, true)
        label(t.title, R(x: tx, y: y + 76 * ratio, width: size - 53, height: 65 * ratio), min(46, 43 * ratio), white, .bold)
        let liked = prefs.liked.contains(t.id)
        c.button(
            liked ? "heart.fill" : "heart", R(x: tx + size - 42, y: y + 105 * ratio - 18, width: 40, height: 38), 20, white,
            L("browse.addToFavorites")
        ) { self.like(t) }
        label(
            t.displayArtist + "   ·   " + t.album, R(x: tx, y: y + 144 * ratio, width: size, height: 34 * ratio),
            min(23, 21 * ratio), dim)
        controls(c, R(x: tx + 25, y: y + size * 0.704 - 32, width: size - 50, height: 64), large: true)
        let bottom = y + size * 0.87
        box(R(x: tx, y: bottom, width: size, height: 1), 0, white.withAlphaComponent(0.24))
        icon("waveform", R(x: tx, y: bottom + 21, width: 24, height: 34), 15, white)
        label(device + "  ·  " + outText, R(x: tx + 32, y: bottom + 20, width: size - 66, height: 36), 15, white, .medium)
        icon("chevron.right", R(x: tx + size - 24, y: bottom + 23, width: 23, height: 29), 12, white)
        let format: String
        if usesDoP {
            format = t.format + "    →    DoP  ·  " + (dopActive ? L("transport.doPCarrier") + hz(actualRate) : L("advanced.ready"))
        } else {
            format = t.pretty + "    →    "
                + (actualRate > 0 ? "PCM  " + hz(actualRate) + (actualRate == t.rate ? L("transport.matched") : L("transport.converted")) : L("transport.pcmReady"))
        }
        label(format, R(x: tx, y: bottom + 60, width: size, height: 28), 14, dim)
        c.tap(R(x: tx, y: bottom, width: size, height: 95), L("transport.configureOutput")) { self.outputs() }
        listeningFooter(c, x: x)
    }

    private func listeningFooter(_ c: Surface, x: CGFloat) {
        let w = c.bounds.width
        let fy = c.bounds.height - 77
        let white = Color.white
        let dim = white.withAlphaComponent(0.75)
        box(R(x: x, y: fy, width: w - 2 * x, height: 1), 0, white.withAlphaComponent(0.20))
        let centerWidth = (showingVU ? w - 2 * x : w) * 0.32
        let leftWidth = (w - centerWidth) / 2 - x
        if showingVU && nasNotice == nil {
            vuSensitivity(c, R(x: x, y: fy + 17, width: leftWidth, height: 33))
        } else {
            drawNASNotice(c, R(x: x - 6, y: fy + 17, width: leftWidth, height: 33), listening: true)
        }
        var up = queueNext()
        if up == nil, playing, let plan = lucky.recommendations {
            let index = lucky.recommendationIndex + 1
            if plan.choices.indices.contains(index) {
                up = plan.resolve(index, in: catalog.byID, offline: library.offline, later: music.later,
                                  lessOften: music.cache.lessOften ?? [])?.first
            }
        }
        label(
            up.map { L("transport.upNext") + $0.title } ?? (lucky.original != nil && lucky.recommendations == nil && lucky.problem == nil
                ? L("transport.upNext") + (luckyMode == .songs ? L("lucky.nextSong") : L("lucky.reroll"))
                : L("transport.endOfQueue")),
            R(x: (w - centerWidth) / 2, y: fy + 17, width: centerWidth, height: 33), 14, dim, .medium, .center)
        if volumeLocked {
            label(L("transport.adjustVolumeOnYourAmp"), R(x: w - x - 156, y: fy + 17, width: 117, height: 33), 13, dim, .medium, .right)
        }
        volumeButton(c, R(x: w - x - 36, y: fy + 16, width: 36, height: 34), white)
    }
}
