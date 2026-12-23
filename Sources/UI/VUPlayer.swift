import Cocoa

// Store the magnitude of the negative dBFS reference. Moving right adds sensitivity.
private let maxVUReference = 28
private let vuFullScale = pow(10.0, 3.0 / 20)  // +3 VU

struct VULayout {
    let panel, row, seek: R
    init(_ size: NSSize) {
        let w = min(size.width * 0.91, (size.height - 300) / 0.32, 1500)
        let x = round((size.width - w) / 2)
        let gap = min(46, size.height * 0.045)
        let h = round(w * 0.32)
        let y = round(64 + (size.height - 64 - 77 - h - gap - 118) / 2)
        panel = R(x: x, y: y, width: w, height: h)
        row = R(x: x + 8, y: panel.maxY + gap, width: w - 16, height: 72)
        seek = R(x: row.minX, y: row.maxY + 13, width: row.width, height: 26)
    }
}

extension Player {
    var showingVU: Bool { full && !mini && now != nil && prefs.vuMode == true }
    var vuLayout: VULayout { VULayout(root.bounds.size) }
    var dimVU: Color { rgb(0xD1D1D3) }
    var tintVU: Color { prefs.vuBlue == true ? rgb(0x95DAEE) : rgb(0xF5C17E) }
    private var vuReference: Int { min(maxVUReference, max(0, prefs.vuReference ?? 10)) }

    func updateVU() {
        guard showingVU else {
            if !vuPanel.isHidden { vuPanel.hidePanel() }
            return
        }
        vuPanel.isHidden = false
        vuPanel.frame = vuLayout.panel
        vuPanel.configure(blue: prefs.vuBlue == true, reference: vuReference)
        vuPanel.follow(engine, playing: playing && !buffering && !starting,
                       visible: window.occlusionState.contains(.visible))
    }

    func listeningMode(_ c: Surface) {
        let group = R(x: round(c.bounds.midX) - 78, y: 14, width: 156, height: 35)
        box(group, 10, rgb(0, 0.22), rgb(0xFFFFFF, 0.13))
        for vu in [false, true] {
            let r = R(x: group.minX + (vu ? 79 : 3), y: group.minY + 3, width: 74, height: 29)
            let chosen = vu == showingVU
            if chosen || c.hover == c.hits.count { box(r, 7, rgb(0xFFFFFF, chosen ? 0.18 : 0.08)) }
            label(vu ? L("transport.vu.meters") : L("transport.vu.cover"), r, 13,
                  chosen ? .white : .white.withAlphaComponent(0.78), .medium, .center)
            c.tap(r, vu ? L("transport.vu.showMeters") : L("transport.vu.showCover")) {
                guard self.showingVU != vu else { return }
                self.prefs.vuMode = vu
                self.layoutNotices()
                self.save()
                self.redraw()
            }
        }
        guard showingVU else { return }
        for blue in [false, true] {
            let r = R(x: c.bounds.width - (blue ? 189 : 224), y: 15, width: 34, height: 34)
            let color = blue ? rgb(0x83CDDE) : rgb(0xF3BE77)
            box(r.insetBy(dx: 8, dy: 8), 9, color)
            if blue == (prefs.vuBlue == true) || c.hover == c.hits.count {
                box(r.insetBy(dx: 4, dy: 4), 13, .clear, color)
            }
            c.tap(r, blue ? L("transport.vu.blue") : L("transport.vu.amber")) {
                self.prefs.vuBlue = blue
                self.save()
                self.redraw()
            }
        }
    }

    func vuSensitivity(_ c: Surface, _ r: R) {
        let value = vuReference
        let db = value == 0 ? "0" : "−\(value)"
        let text = "0 VU = \(db) dBFS"
        let length = min(110, r.width - 123)
        guard length > 32 else { return }
        label(text, R(x: r.minX, y: r.minY, width: 115, height: r.height), 12, dimVU, .medium, .left, true)
        let control = R(x: r.minX + 117, y: r.minY, width: length, height: r.height)
        c.slider(control, Double(value) / Double(maxVUReference), tintVU, L("transport.vu.sensitivity")) { v, done in
            self.prefs.vuReference = Int((CGFloat(maxVUReference) * v).rounded())
            self.vuPanel.configure(blue: self.prefs.vuBlue == true, reference: self.vuReference)
            self.root.needsDisplay = true
            if done { self.save() }
        }
    }

    func drawVUPlayer(_ c: Surface, _ t: Track) {
        let row = vuLayout.row
        let side = min(72, row.width * 0.073)
        let coverRect = R(x: row.minX, y: row.midY - side / 2, width: side, height: side)
        cover(t, coverRect, 7, 12)
        c.tap(coverRect, L("browse.moreOptions")) { self.songMenu(t) }
        let span = min(300, row.width * 0.27)
        let controlsLeft = row.midX - span / 2
        let x = coverRect.maxX + 16
        let textWidth = controlsLeft - x - 37
        label(t.title, R(x: x, y: row.midY - 33, width: textWidth, height: 38),
              min(28, row.width * 0.025), .white, .semibold)
        label(t.displayArtist + " · " + t.album, R(x: x, y: row.midY + 6, width: textWidth, height: 26), 14, dimVU)
        c.tap(R(x: x, y: row.minY, width: textWidth, height: row.height), L("browse.moreOptions")) { self.songMenu(t) }
        controls(c, R(x: controlsLeft, y: row.minY, width: span, height: row.height), large: true)
        let right = R(x: controlsLeft + span + 38, y: row.minY, width: controlsLeft - row.minX - 38, height: row.height)
        c.button(prefs.liked.contains(t.id) ? "heart.fill" : "heart",
                 R(x: row.maxX - 40, y: row.midY - 20, width: 40, height: 40), 20, .white,
                 L("browse.addToFavorites")) { self.like(t) }
        let info = R(x: right.minX, y: right.minY, width: right.width - 56, height: right.height)
        let format = usesDoP ? t.format + " → DoP" : t.pretty
        label(format, R(x: info.minX, y: row.midY - 27, width: info.width, height: 26), 13, tintVU, .medium, .right)
        label(playing && !starting && !buffering ? device : stationStatus,
              R(x: info.minX, y: row.midY + 1, width: info.width, height: 25), 13, dimVU, .regular, .right)
        c.tap(info, L("transport.configureOutput")) { self.outputs() }
    }
}

// Both views use the same 600 x 295 face coordinate system, with the pivot
// just below the glass. Only the two transparent needles redraw during play.
private func meterPoint(_ radius: CGFloat, _ angle: CGFloat) -> P {
    P(x: 300 + radius * sin(angle), y: 337 - radius * cos(angle))
}

private func meterAngle(_ amplitude: Double) -> CGFloat {
    (.pi / 180) * (92 * amplitude / vuFullScale - 46)
}

private final class VUNeedle: NSView {
    override var isFlipped: Bool { true }
    var blue = false
    var amplitude: Double = 0 {
        didSet { if abs(amplitude - oldValue) > 0.00001 { needsDisplay = true } }
    }
    override func draw(_ dirtyRect: R) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.scaleBy(x: bounds.width / 600, y: bounds.height / 295)
        let angle = meterAngle(amplitude)
        ctx.setShadow(offset: CGSize(width: 2, height: -2), blur: 2, color: rgb(0, 0.5).cgColor)
        ctx.setStrokeColor((blue ? rgb(0xFFFFEF) : rgb(0x231E19)).cgColor)
        ctx.setLineWidth(3.25)
        ctx.move(to: meterPoint(76, angle))
        ctx.addLine(to: meterPoint(288, angle))
        ctx.strokePath()
    }
}

final class VUPanel: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: P) -> NSView? { nil }

    private let needles = [VUNeedle(), VUNeedle()]
    private var blue = false
    private var factor = 1.0
    private var timer: Timer?
    private var level = VULevels.Pair.zero
    private var running = false
    private var lastTick = 0.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        for needle in needles {
            needle.wantsLayer = true
            addSubview(needle)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    func configure(blue: Bool, reference: Int) {
        if self.blue != blue {
            self.blue = blue
            needsDisplay = true
            for needle in needles {
                needle.blue = blue
                needle.needsDisplay = true
            }
        }
        factor = pow(10.0, Double(reference) / 20)
        show(level)
    }

    func hidePanel() {
        isHidden = true
        stopTimer()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        show(.zero)
    }

    func follow(_ engine: AudioEngine, playing: Bool, visible: Bool) {
        running = playing
        guard visible else { stopTimer(); return }
        guard timer == nil, playing else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak engine] timer in
            guard let self, let engine else { timer.invalidate(); return }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = now - self.lastTick
            self.lastTick = now
            if self.running {
                self.show(engine.vuLevel)
            } else {
                let rest = self.level * exp(-18 * dt)
                if max(abs(rest.x), abs(rest.y)) < 0.00005 { self.stopTimer() }
                else { self.show(rest) }
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func show(_ value: VULevels.Pair) {
        level = value
        for i in 0...1 { needles[i].amplitude = min(vuFullScale, max(0, value[i] * factor)) }
    }

    #if DEBUG
        var needleAmplitudes: VULevels.Pair { .init(needles[0].amplitude, needles[1].amplitude) }
    #endif

    private func face(_ i: Int) -> R {
        let w = bounds.width
        return R(x: w * (i == 0 ? 0.044 : 0.518), y: w * 0.041, width: w * 0.438, height: w * 0.215).integral
    }

    override func layout() {
        super.layout()
        for i in 0...1 { needles[i].frame = face(i) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: R) {
        let w = bounds.width
        let plate = bounds.insetBy(dx: 1, dy: 1)
        grad(plate, [rgb(0x37383A), rgb(0x191A1C), rgb(0x222325)], 91, 15)
        // Horizontal grain is drawn with the face, outside the animation loop.
        for y in stride(from: CGFloat(3), to: plate.maxY - 2, by: 2) {
            box(R(x: 9, y: y, width: w - 18, height: 0.5), 0, rgb(0xFFFFFF, 0.027))
        }
        box(plate, 15, .clear, rgb(0xFFFFFF, 0.23))
        for i in 0...1 {
            let r = face(i)
            box(r.insetBy(dx: -w * 0.008, dy: -w * 0.008), 8, rgb(0x080809), rgb(0xFFFFFF, 0.23), shadow: 7)
            drawFace(r, channel: i == 0 ? "L" : "R")
        }
        let y = w * 0.287
        let glow = blue ? rgb(0x95DAEE) : rgb(0xF3BB72)
        box(R(x: w * 0.036, y: y - 4, width: 8, height: 8), 4, glow)
        label("P H O N O C O V E", R(x: 0, y: y - 13, width: w, height: 26), w * 0.0105, rgb(0xD1CFCD), .semibold, .center)
        label("S T E R E O", R(x: 0, y: y - 13, width: w * 0.961, height: 26), w * 0.008, rgb(0xB3B2B1), .medium, .right)
    }

    private func drawFace(_ r: R, channel: String) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).addClip()
        let colors = blue ? [rgb(0x29576B), rgb(0x183E51), rgb(0x071723)] : [rgb(0xFFF0C8), rgb(0xF7D9A2), rgb(0xD79A52)]
        NSGradient(colors: colors)?.draw(in: r, relativeCenterPosition: P(x: 0, y: 0.18))
        grad(R(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.065), [rgb(0, 0.46), rgb(0, 0)], 90)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: r.width / 600, y: r.height / 295)
        let fg = blue ? rgb(0xBDEBF3) : rgb(0x2B2118)
        let red = blue ? rgb(0xFF815A) : rgb(0xBC3318)
        func angle(_ dB: Double) -> CGFloat { meterAngle(pow(10, dB / 20)) }
        func tick(_ a: CGFloat, _ inner: CGFloat, _ outer: CGFloat, _ width: CGFloat, _ color: Color) {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width)
            ctx.move(to: meterPoint(inner, a))
            ctx.addLine(to: meterPoint(outer, a))
            ctx.strokePath()
        }
        func arc(_ r: CGFloat, _ from: CGFloat, _ to: CGFloat, _ width: CGFloat, _ color: Color) {
            ctx.setLineWidth(width)
            ctx.setStrokeColor(color.cgColor)
            ctx.addArc(center: P(x: 300, y: 337), radius: r, startAngle: from - .pi/2, endAngle: to - .pi/2, clockwise: false)
            ctx.strokePath()
        }
        func number(_ a: CGFloat, _ radius: CGFloat, _ s: String, _ size: CGFloat, _ color: Color) {
            ctx.saveGState()
            let p = meterPoint(radius, a)
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: a)
            label(s, R(x: -40, y: -17, width: 80, height: 34), size, color, .semibold, .center)
            ctx.restoreGState()
        }
        let left = meterAngle(0)
        arc(254, left, angle(0), 3.2, fg)
        arc(259, angle(0), angle(3), 13, red)
        arc(239, left, angle(0), 1.7, fg)
        for n in stride(from: 0, through: 100, by: 5) {
            let a = meterAngle(Double(n) / 100)
            let major = n % 20 == 0
            tick(a, 239, major ? 228 : 234, major ? 2 : 1.3, fg)
            if major { number(a, 213, String(n), 14, fg) }
        }
        number(angle(0) + 0.091, 213, "%", 14, fg)
        for n in -20...3 {
            let major = [-20, -10, -7, -5].contains(n) || n >= -3
            let a = angle(Double(n)), color = n > 0 ? red : fg
            tick(a, 253, major ? 278 : 267, major ? 3 : 1.55, color)
            if n >= -7 && n < 3 { tick(angle(Double(n) + 0.5), n < 0 ? 253 : 266, n < 0 ? 263 : 272, 1.6, n < 0 ? fg : red) }
            if major { number(a, 298, String(abs(n)), n == 0 ? 24 : 20, color) }
        }
        tick(left, 253, 278, 3, fg)
        number(left, 298, "∞", 22, fg)
        number(-0.47, 327, "−", 27, fg)
        number(0.54, 327, "+", 25, red)
        label("VU", R(x: 200, y: 158, width: 200, height: 55), 41, fg, .bold, .center)
        label(channel, R(x: channel == "L" ? 26 : 530, y: 240, width: 44, height: 28), 19, fg, .semibold, .center)
        ctx.setFillColor(rgb(0x161617).cgColor)
        ctx.setStrokeColor(rgb(0x514B43).cgColor)
        ctx.setLineWidth(2)
        ctx.addEllipse(in: R(x: 194, y: 255, width: 212, height: 95))
        ctx.drawPath(using: .fillStroke)
        ctx.move(to: .zero)
        ctx.addLine(to: P(x: 600, y: 0))
        ctx.addLine(to: P(x: 600, y: 22))
        ctx.addLine(to: P(x: 0, y: 86))
        ctx.setFillColor(rgb(0xFFFFFF, 0.075).cgColor)
        ctx.fillPath()
    }
}
