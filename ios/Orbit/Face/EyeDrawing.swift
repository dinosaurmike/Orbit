import SwiftUI

// Drawing the eyes: the holographic and classic rings, weather, occasions, the countdown ring, the
// screen border and the little corner icons. Ported from the Android app's EyeDrawing.kt, with the
// same proportions and colours, so an Orbit looks like an Orbit on both.

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// One eye's outline for a single frame. `sweep` is how much of the ring is drawn, in degrees,
/// centred on the top: 360 = a full ring, about 160 = a happy arch.
struct EyeShape {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var sweep = 360.0
    var whole: Bool { sweep >= 359.5 }
    var start: Double { 270 - sweep / 2 }  // 270 = straight up
}

enum Ink {
    static let cyan = Color(hex: 0x00F0FF)
    static let magenta = Color(hex: 0xFF2BD6)
    static let ring = Color(hex: 0xBFEFFF)      // the countdown ring: the eyes' own soft cyan
    static let red = Color(hex: 0xFF5A6A)       // not listening: privacy sleep, or after a "shh"
    static let green = Color(hex: 0x5CFF9D)     // a timer is running
    static let amber = Color(hex: 0xFFC857)     // a reminder or calendar event is coming up
    static let violet = Color(hex: 0xB794FF)    // a focus session
    static let blue = Color(hex: 0x5AB8FF)      // a coding agent is waiting for you
    static let high = Color(hex: 0xFF5A4E)
    static let low = Color(hex: 0x4FA3FF)

    /// Soft pastel rainbow for the iridescent sheen.
    private static let sheen: [(Double, Double, Double)] = [
        (0xFF, 0xD1, 0xF4), (0xD1, 0xE8, 0xFF), (0xD6, 0xFF, 0xF0), (0xFF, 0xF4, 0xCF), (0xE4, 0xD4, 0xFF)
    ]
    static func sheen(at position: Double) -> Color {
        let p = (position - position.rounded(.down)) * Double(sheen.count)
        let i = Int(p) % sheen.count
        let a = sheen[i], b = sheen[(i + 1) % sheen.count], f = p - p.rounded(.down)
        return Color(.sRGB, red: (a.0 + (b.0 - a.0) * f) / 255, green: (a.1 + (b.1 - a.1) * f) / 255,
                     blue: (a.2 + (b.2 - a.2) * f) / 255)
    }
}

func frac(_ x: Double) -> Double { x - x.rounded(.down) }
func mix(_ from: Double, _ to: Double, _ amount: Double) -> Double { from + (to - from) * amount }
func smoothStep(_ x: Double) -> Double {
    let t = x.clamped(to: 0...1)
    return t * t * (3 - 2 * t)
}
/// A repeatable "random" number 0..1 from any number.
func hash(_ x: Double) -> Double { frac(sin(x * 12.9898) * 43758.547) }

/// Part of an oval, angles in degrees, clockwise from the right (as seen on screen).
func arc(in rect: CGRect, start: Double, sweep: Double) -> Path {
    let circle = Path { p in
        p.addArc(center: .zero, radius: 0.5, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
    }
    return circle.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width, y: rect.height))
}

func circle(_ c: CGPoint, _ r: Double) -> Path {
    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
}

func line(_ a: CGPoint, _ b: CGPoint) -> Path {
    Path { $0.move(to: a); $0.addLine(to: b) }
}

extension GraphicsContext {
    func stroke(_ path: Path, _ color: Color, width: Double, alpha: Double = 1, cap: CGLineCap = .round,
                blend: BlendMode = .plusLighter) {
        guard alpha > 0.003 else { return }
        var c = self
        c.opacity *= min(alpha, 1)
        c.blendMode = blend
        c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: cap, lineJoin: .round))
    }

    func fill(_ path: Path, _ color: Color, alpha: Double = 1, blend: BlendMode = .plusLighter) {
        guard alpha > 0.003 else { return }
        var c = self
        c.opacity *= min(alpha, 1)
        c.blendMode = blend
        c.fill(path, with: .color(color))
    }

    /// A soft round glow, bright in the middle.
    func halo(_ centre: CGPoint, _ radius: Double, _ color: Color, alpha: Double) {
        guard alpha > 0.003, radius > 0 else { return }
        var c = self
        c.blendMode = .plusLighter
        c.fill(circle(centre, radius), with: .radialGradient(
            Gradient(colors: [color.opacity(min(alpha, 1)), color.opacity(0)]), center: centre, startRadius: 0, endRadius: radius))
    }

    // MARK: The rings

    /// Draws one eye's ring. dx/dy shift it; grow makes it bigger (or smaller if negative).
    func ring(_ eye: EyeShape, _ color: Color, width: Double, alpha: Double, dx: Double = 0, dy: Double = 0,
              grow: Double = 0, blend: BlendMode = .plusLighter) {
        let w = max(eye.width + 2 * grow, 1), h = max(eye.height + 2 * grow, 1)
        let rect = CGRect(x: eye.x + dx - w / 2, y: eye.y + dy - h / 2, width: w, height: h)
        let path = eye.whole ? Path(ellipseIn: rect) : arc(in: rect, start: eye.start, sweep: eye.sweep)
        stroke(path, color, width: width, alpha: alpha, cap: eye.whole ? .butt : .round, blend: blend)
    }

    func eye(_ eye: EyeShape, trail: [EyeShape], ringWidth: Double, brightness: Double, time: Double, side: Double,
             look: EyeLook) {
        guard look.holographic else {
            // Classic: bright, nearly white cyan; dims when asleep
            ring(eye, Color(hex: 0xF2FFFF), width: ringWidth, alpha: brightness, blend: .normal)
            return
        }
        // 1. Trail: faint coloured ghosts where the eye just was (only when it's moving)
        if look.trail {
            for (i, old) in trail.enumerated() where hypot(old.x - eye.x, old.y - eye.y) > ringWidth * 0.1 {
                let fade = Double(i + 1) / Double(trail.count + 1)
                ring(old, i % 2 == 0 || !look.fringes ? Ink.cyan : Ink.magenta, width: ringWidth * 0.7,
                     alpha: 0.25 * fade * brightness)
            }
        }
        // 2. Soft glow around the ring
        if look.glow > 0 {
            ring(eye, .white, width: ringWidth * 2.6, alpha: 0.05 * look.glow * brightness)
            ring(eye, Color(hex: 0xCFFBFF), width: ringWidth * 1.7, alpha: 0.09 * look.glow * brightness)
        }
        // 3. Cyan and magenta copies drift around the ring in opposite directions, and lag behind
        //    when the eye moves
        if look.fringes {
            let previous = trail.last ?? eye
            let most = ringWidth * 0.5
            let lagX = ((previous.x - eye.x) * 0.5).clamped(to: -most...most)
            let lagY = ((previous.y - eye.y) * 0.5).clamped(to: -most...most)
            let t = time * look.fringeSpeed
            let drift = ringWidth * look.fringeSize * (0.12 + 0.05 * sin(t * 2.3 + side))
            let angle = t * 1.6 + side * 1.1
            let dx = cos(angle) * drift, dy = sin(angle * 0.7) * drift
            ring(eye, Ink.cyan, width: ringWidth * 0.9, alpha: 0.95 * brightness, dx: dx + lagX, dy: dy + lagY)
            ring(eye, Ink.magenta, width: ringWidth * 0.9, alpha: 0.95 * brightness, dx: -dx + lagX * 0.5, dy: -dy + lagY * 0.5)
        }
        // 4. White core
        let core = look.fringes ? ringWidth * 0.72 : ringWidth
        ring(eye, .white, width: core, alpha: brightness)
        // 5. Iridescent sheen: a pastel rainbow that slowly turns, tinting the white
        if look.sheen > 0 {
            let phase = time * 0.08 * side
            let stops = (0...12).map { Gradient.Stop(color: Ink.sheen(at: Double($0) / 12 + phase), location: Double($0) / 12) }
            let rect = CGRect(x: eye.x - eye.width / 2, y: eye.y - eye.height / 2, width: eye.width, height: eye.height)
            var c = self
            c.opacity *= (0.6 * look.sheen * brightness).clamped(to: 0...1)
            c.blendMode = .multiply
            c.stroke(eye.whole ? Path(ellipseIn: rect) : arc(in: rect, start: eye.start, sweep: eye.sweep),
                     with: .conicGradient(Gradient(stops: stops), center: CGPoint(x: eye.x, y: eye.y)),
                     style: StrokeStyle(lineWidth: core, lineCap: eye.whole ? .butt : .round))
        }
        // 6. Luminous edges
        if look.edges {
            ring(eye, .white, width: ringWidth * 0.08, alpha: 0.85 * brightness, grow: ringWidth * 0.44)
            ring(eye, .white, width: ringWidth * 0.08, alpha: 0.55 * brightness, grow: -ringWidth * 0.44)
        }
        // 7. A small glint gliding around the outside of the ring (not on a happy arch)
        guard look.glint, eye.whole else { return }
        let w = eye.width + ringWidth, h = max(eye.height + ringWidth, 1)
        stroke(arc(in: CGRect(x: eye.x - w / 2, y: eye.y - h / 2, width: w, height: h), start: time * 50 + side * 120, sweep: 30),
               .white, width: ringWidth * 0.18, alpha: 0.7 * brightness)
    }

    /// The eye takes on a colour (album art, weather): the white core is tinted, with a soft glow.
    func tint(_ eye: EyeShape, ringWidth: Double, _ color: Color, strength: Double) {
        ring(eye, color, width: ringWidth * 1.05, alpha: 0.7 * strength, blend: .multiply)
        ring(eye, color, width: ringWidth * 2.2, alpha: 0.14 * strength)
    }

    /// CRT look: dark lines across the whole picture. Spacing is rounded to whole pixels, so every
    /// stripe lands on the pixel grid the same way (no moiré bands).
    func scanLines(size: CGSize, spacing: Double, thickness: Double, scale: Double) {
        let step = max((spacing * scale).rounded(), 2) / scale
        let edge = thickness.clamped(to: 0.05...0.9) / 2
        let fade = min(0.12, (1 - 2 * edge) / 3)
        let dark = edge * step, soft = dark + fade * step
        var softPath = Path(), darkPath = Path()
        var y = 0.0
        while y < size.height + step {
            softPath.addRect(CGRect(x: 0, y: y - soft, width: size.width, height: soft * 2))
            darkPath.addRect(CGRect(x: 0, y: y - dark, width: size.width, height: dark * 2))
            y += step
        }
        fill(softPath, with: .color(.black.opacity(0.3)))
        fill(darkPath, with: .color(.black.opacity(0.714)))
    }

    /// A thin ring around the eye that drains as a timer runs down; in the last moments it pulses.
    func timerRing(_ eye: EyeShape, ringWidth: Double, left: Double, time: Double, brightness: Double) {
        let space = ringWidth * 1.6
        let w = eye.width + space * 2, h = max(eye.height, eye.width * 0.85) + space * 2
        let rect = CGRect(x: eye.x - w / 2, y: eye.y - h / 2, width: w, height: h)
        let thin = ringWidth * 0.16
        let alpha = brightness.clamped(to: 0.4...1) * (left < 0.05 ? 0.6 + 0.4 * sin(time * 10) : 1)
        stroke(Path(ellipseIn: rect), .white, width: thin, alpha: 0.07 * alpha, blend: .normal)
        let rest = arc(in: rect, start: -90, sweep: 360 * left)
        stroke(rest, Ink.ring, width: thin * 3, alpha: 0.22 * alpha)
        stroke(rest, Color(hex: 0xDFF7FF), width: thin, alpha: 0.85 * alpha)
        let end = (-90 + 360 * left) * .pi / 180
        fill(circle(CGPoint(x: eye.x + w / 2 * cos(end), y: eye.y + h / 2 * sin(end)), thin * 1.3), .white, alpha: 0.9 * alpha)
    }

    /// A soft glow around the edge of the whole screen in a state colour, fading inward.
    func screenBorder(_ color: Color, size: CGSize, strength: Double, width: Double, corner: Double) {
        let steps = 8
        let step = width / Double(steps)
        for k in 0..<steps {
            let inset = step * (Double(k) + 0.5)
            let fade = 1 - Double(k) / Double(steps)
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            stroke(Path(roundedRect: rect, cornerRadius: max(corner - inset, 0), style: .continuous), color, width: step,
                   alpha: (k == 0 ? 0.7 : 0.22 * fade * fade) * strength, blend: .normal)
        }
    }

    // MARK: Corner icons

    /// Four little bars dancing in the top corner while music plays. The icon drifts a few pixels over
    /// the minutes so the same pixels aren't lit for hours.
    func musicBars(_ c: CGPoint, _ r: Double, time: Double, strength: Double, beat: Double, color: Color) {
        let x0 = c.x + sin(time * 0.013) * r * 0.3
        let bottom = c.y + cos(time * 0.017) * r * 0.3 + r
        for k in 0..<4 {
            let n = Double(k)
            let wave = 0.5 + 0.5 * sin(time * (5.1 + n * 1.7) + n * 2.1) * sin(time * (2.3 + n * 0.9) + n)
            let level = (0.25 + 0.55 * wave + 0.35 * beat).clamped(to: 0.15...1)
            let x = x0 + (n - 1.5) * r * 0.55
            let bar = line(CGPoint(x: x, y: bottom), CGPoint(x: x, y: bottom - 2 * r * level))
            stroke(bar, color, width: r * 0.7, alpha: 0.18 * strength)
            stroke(bar, color, width: r * 0.32, alpha: 0.85 * strength)
        }
    }

    /// Waiting for an answer: a small comet circling in the top corner, its tail fading behind it.
    func thinkingComet(_ c: CGPoint, _ r: Double, time: Double, strength: Double) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        let thick = r * 0.24
        stroke(circle(c, r), .white, width: thick * 0.6, alpha: 0.07 * strength, blend: .normal)
        let head = (time * 330).truncatingRemainder(dividingBy: 360)
        let pieces = 18
        for k in 0..<pieces {
            let f = Double(k + 1) / Double(pieces)
            stroke(arc(in: rect, start: head - 220 + 220 * Double(k) / Double(pieces), sweep: 220 / Double(pieces) + 1), Ink.ring,
                   width: thick, alpha: strength * f * f * 0.9, cap: .butt)
        }
        let dot = CGPoint(x: c.x + r * cos(head * .pi / 180), y: c.y + r * sin(head * .pi / 180))
        halo(dot, thick * 2.4, .white, alpha: 0.6 * strength)
        fill(circle(dot, thick * 0.7), .white, alpha: strength)
    }

    /// A Wi-Fi symbol with a line through it: no internet.
    func offlineIcon(_ c: CGPoint, _ r: Double) {
        let gray = Color(hex: 0xB0B8C0), thick = r * 0.16
        let base = CGPoint(x: c.x, y: c.y + r * 0.6)
        for k in 1...3 {
            let q = r * 0.45 * Double(k)
            stroke(arc(in: CGRect(x: base.x - q, y: base.y - q, width: 2 * q, height: 2 * q), start: 225, sweep: 90), gray,
                   width: thick, alpha: 0.75, blend: .normal)
        }
        fill(circle(base, thick * 0.9), gray, alpha: 0.75, blend: .normal)
        stroke(line(CGPoint(x: c.x - r, y: c.y - r * 0.8), CGPoint(x: c.x + r, y: c.y + r * 0.9)), Ink.red, width: thick,
               alpha: 0.85, blend: .normal)
    }

    // MARK: Sleeping

    /// Little "z"s float up from beside the right eye, growing and fading, one after another.
    func sleepZs(_ eye: EyeShape, eyeSize: Double, ringWidth: Double, time: Double, strength: Double) {
        for i in 0..<3 {
            let p = frac(time / 4.5 + Double(i) / 3)
            let alpha = sin(p * .pi) * 0.55 * strength
            let h = ringWidth * (0.9 + 1.6 * p) / 2
            let c = CGPoint(x: eye.x + eye.width * 0.5 + p * eyeSize * 0.3 + sin(p * 2 * .pi) * eyeSize * 0.04,
                            y: eye.y - eyeSize * 0.15 - p * eyeSize * 0.65)
            let z = Path {
                $0.move(to: CGPoint(x: c.x - h, y: c.y - h)); $0.addLine(to: CGPoint(x: c.x + h, y: c.y - h))
                $0.addLine(to: CGPoint(x: c.x - h, y: c.y + h)); $0.addLine(to: CGPoint(x: c.x + h, y: c.y + h))
            }
            stroke(z, Ink.cyan, width: ringWidth * 0.66, alpha: alpha * 0.4)
            stroke(z, .white, width: ringWidth * 0.22, alpha: alpha)
        }
    }

    // MARK: Weather

    /// Today's weather in the eye: the ring takes on its colour, with a little weather inside it.
    func weather(_ eye: EyeShape, ringWidth: Double, _ sky: Sky, strength: Double, time: Double, side: Double) {
        let color = sky.tint
        ring(eye, color, width: ringWidth * 1.05, alpha: 0.9 * strength, blend: .multiply)
        ring(eye, color, width: ringWidth * 2.4, alpha: 0.16 * strength)
        let flash = sky.kind == .storm && frac(time * 0.23 + side * 0.1) < 0.03
        if flash { ring(eye, .white, width: ringWidth * 3, alpha: 0.35 * strength) }
        if sky.kind == .clear && sky.isDay {
            for k in 0..<10 {
                let n = Double(k)
                let angle = n * 2 * .pi / 10 + time * 0.25 * side
                let pulse = 0.6 + 0.4 * sin(time * 2 + n)
                let reach = ringWidth * (1.2 + 0.5 * pulse)
                let ax = eye.width / 2 + ringWidth * 0.9, ay = eye.height / 2 + ringWidth * 0.9
                stroke(line(CGPoint(x: eye.x + cos(angle) * ax, y: eye.y + sin(angle) * ay),
                            CGPoint(x: eye.x + cos(angle) * (ax + reach), y: eye.y + sin(angle) * (ay + reach))),
                       color, width: ringWidth * 0.18, alpha: 0.55 * pulse * strength)
            }
        }
        let inset = ringWidth * 0.6
        let inner = CGRect(x: eye.x - eye.width / 2 + inset, y: eye.y - eye.height / 2 + inset,
                           width: eye.width - 2 * inset, height: eye.height - 2 * inset)
        guard eye.width > 2 * inset, eye.height > 2 * inset else { return }
        var c = self
        c.clip(to: Path(ellipseIn: inner))
        if flash {
            let bolt = Path {
                $0.move(to: CGPoint(x: inner.midX + inner.width * 0.08, y: inner.minY))
                $0.addLine(to: CGPoint(x: inner.midX - inner.width * 0.1, y: inner.midY + inner.height * 0.02))
                $0.addLine(to: CGPoint(x: inner.midX + inner.width * 0.04, y: inner.midY))
                $0.addLine(to: CGPoint(x: inner.midX - inner.width * 0.12, y: inner.maxY))
            }
            c.stroke(bolt, .white, width: ringWidth * 0.16, alpha: 0.9 * strength)
        }
        switch sky.kind {
        case .rain, .storm:
            for k in 0..<(sky.kind == .storm ? 11 : 8) {
                let seed = Double(k) * 0.618 + side * 0.31
                let x = inner.minX + frac(seed * 7.13) * inner.width
                let y = inner.minY + frac(time * 0.9 + seed) * (inner.height + ringWidth) - ringWidth
                c.stroke(line(CGPoint(x: x, y: y), CGPoint(x: x - ringWidth * 0.12, y: y + ringWidth * 0.7)), color,
                         width: ringWidth * 0.12, alpha: 0.8 * strength)
            }
        case .snow:
            for k in 0..<10 {
                let seed = Double(k) * 0.618 + side * 0.27
                let x = inner.minX + frac(seed * 5.31) * inner.width + sin(time * 1.3 + Double(k)) * ringWidth * 0.4
                c.fill(circle(CGPoint(x: x, y: inner.minY + frac(time * 0.22 + seed) * inner.height), ringWidth * 0.13), color,
                       alpha: 0.9 * strength)
            }
        case .clear where sky.isDay:
            c.halo(CGPoint(x: inner.midX, y: inner.midY), inner.width * (0.35 + 0.05 * sin(time * 1.5)), color, alpha: 0.45 * strength)
        case .clear:
            for k in 0..<6 {
                let seed = Double(k) * 0.618 + side * 0.2
                let p = CGPoint(x: inner.minX + frac(seed * 3.7) * inner.width, y: inner.minY + frac(seed * 9.1) * inner.height)
                c.fill(circle(p, ringWidth * 0.09), color, alpha: (0.5 + 0.5 * sin(time * 2.5 + Double(k) * 1.7)) * strength)
            }
        case .cloudy, .fog:
            for k in 0..<2 {
                let n = Double(k)
                let x = inner.minX + frac(time * 0.05 + n * 0.5 + side * 0.2) * inner.width * 1.6 - inner.width * 0.3
                c.halo(CGPoint(x: x, y: inner.minY + inner.height * (0.4 + 0.2 * n)), inner.width * 0.3, color, alpha: 0.35 * strength)
            }
        }
    }

    /// A big animated weather icon, drawn as glowing lines with faint cyan and magenta fringes.
    func weatherIcon(_ c: CGPoint, _ r: Double, _ sky: Sky, time: Double, alpha: Double) {
        guard alpha > 0.01, r > 0 else { return }
        let base = r * 0.075
        // Draws a shape four times: faint cyan and magenta copies, a wide soft glow, then the line itself
        func holo(_ color: Color, _ draw: (GraphicsContext, Color, Double, Double) -> Void) {
            let drift = base * 0.45
            var left = self; left.translateBy(x: -drift, y: -drift * 0.5)
            draw(left, Ink.cyan, 0.22 * alpha, base)
            var right = self; right.translateBy(x: drift, y: drift * 0.5)
            draw(right, Ink.magenta, 0.18 * alpha, base)
            draw(self, color, 0.25 * alpha, base * 2.6)
            draw(self, color, alpha, base * 0.85)
        }
        func outline(_ path: Path, _ color: Color) { holo(color) { g, col, a, w in g.stroke(path, col, width: w, alpha: a) } }
        func cloud(_ x: Double, _ y: Double, _ scale: Double) -> Path {
            let k = r * scale
            var p = circle(CGPoint(x: x - k * 0.3, y: y + k * 0.02), k * 0.24)
            p = p.union(circle(CGPoint(x: x + k * 0.02, y: y - k * 0.12), k * 0.32))
            p = p.union(circle(CGPoint(x: x + k * 0.34, y: y + k * 0.06), k * 0.2))
            return p.union(Path(roundedRect: CGRect(x: x - k * 0.5, y: y + k * 0.02, width: k * 1.02, height: k * 0.24), cornerRadius: k * 0.12))
        }
        let sun = Color(hex: 0xFFC23A)
        let cloudColor: Color = switch sky.kind {
        case .storm: Color(hex: 0xB3A6E0)
        case .rain: Color(hex: 0xC6D6EA)
        case .fog: Color(hex: 0xC9CFD8)
        default: Color(hex: 0xEDF3FA)
        }
        let sway = sin(time * 0.7) * r * 0.04
        switch sky.kind {
        case .clear where sky.isDay:
            halo(c, r * 0.42, sun, alpha: 0.45 * alpha)
            holo(sun) { g, col, a, w in
                g.stroke(circle(c, r * 0.3), col, width: w, alpha: a)
                for k in 0..<8 {
                    let angle = Double(k) * .pi / 4 + time * 0.35
                    let to = r * (0.62 + 0.08 * (0.5 + 0.5 * sin(time * 2.2 + Double(k))))
                    g.stroke(line(CGPoint(x: c.x + cos(angle) * r * 0.45, y: c.y + sin(angle) * r * 0.45),
                                  CGPoint(x: c.x + cos(angle) * to, y: c.y + sin(angle) * to)), col, width: w, alpha: a)
                }
            }
        case .clear:
            outline(circle(c, r * 0.38).subtracting(circle(CGPoint(x: c.x + r * 0.2, y: c.y - r * 0.12), r * 0.33)), Color(hex: 0xE6EDFF))
            for k in 0...1 {
                let n = Double(k)
                let p = CGPoint(x: c.x + r * (0.3 + 0.15 * n), y: c.y - r * (0.4 - 0.5 * n))
                let twinkle = 0.4 + 0.6 * abs(sin(time * 2 + n * 1.7)), s = r * 0.06 * twinkle
                holo(Color(hex: 0xFFF0A8)) { g, col, a, w in
                    g.stroke(line(CGPoint(x: p.x - s, y: p.y), CGPoint(x: p.x + s, y: p.y)), col, width: w * 0.7, alpha: a * twinkle)
                    g.stroke(line(CGPoint(x: p.x, y: p.y - s), CGPoint(x: p.x, y: p.y + s)), col, width: w * 0.7, alpha: a * twinkle)
                }
            }
        case .cloudy:
            if sky.isDay {
                holo(sun) { g, col, a, w in
                    g.stroke(arc(in: CGRect(x: c.x - r * 0.05, y: c.y - r * 0.5, width: r * 0.44, height: r * 0.44), start: 160, sweep: 200),
                             col, width: w, alpha: a * 0.8)
                }
            }
            outline(cloud(c.x + sway, c.y - r * 0.05, 1), cloudColor)
        case .fog:
            holo(cloudColor) { g, col, a, w in
                for k in 0...2 {
                    let y = c.y + Double(k - 1) * r * 0.22
                    let wave = Path { p in
                        for i in 0...20 {
                            let q = CGPoint(x: c.x - r * 0.5 + Double(i) * r / 20, y: y + sin(Double(i) * 0.6 + time * 1.5 + Double(k)) * r * 0.035)
                            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                        }
                    }
                    g.stroke(wave, col, width: w, alpha: a * (0.6 + 0.2 * Double(k)))
                }
            }
        case .rain, .snow, .storm:
            let cy = c.y - r * 0.2
            outline(cloud(c.x + sway, cy, 0.95), cloudColor)
            let top = cy + r * 0.32, fall = r * 0.42
            if sky.kind == .snow {
                holo(Color(hex: 0xC4EAFF)) { g, col, a, w in
                    for k in 0..<6 {
                        let n = Double(k), f = frac(time * 0.35 + n / 6)
                        let p = CGPoint(x: c.x + (n - 2.5) * r * 0.15 + sin(time * 1.6 + n) * r * 0.04, y: top + f * fall)
                        g.fill(circle(p, w * 0.9), col, alpha: a * (1 - f))
                    }
                }
            } else {
                holo(Color(hex: 0x4FA8FF)) { g, col, a, w in
                    for k in 0..<5 {
                        let n = Double(k), f = frac(time * 0.9 + n / 5)
                        let p = CGPoint(x: c.x + (n - 2) * r * 0.17, y: top + f * fall)
                        g.stroke(line(p, CGPoint(x: p.x - r * 0.03, y: p.y + r * 0.1)), col, width: w * 0.8, alpha: a * (1 - f * 0.7))
                    }
                }
            }
            if sky.kind == .storm {
                let bright = frac(time * 0.45) < 0.12 ? 1 : 0.25
                let bolt = Path {
                    $0.move(to: CGPoint(x: c.x + r * 0.05, y: top - r * 0.02))
                    $0.addLine(to: CGPoint(x: c.x - r * 0.08, y: top + r * 0.2))
                    $0.addLine(to: CGPoint(x: c.x + r * 0.04, y: top + r * 0.2))
                    $0.addLine(to: CGPoint(x: c.x - r * 0.1, y: top + r * 0.44))
                }
                holo(Color(hex: 0xFFE34A)) { g, col, a, w in g.stroke(bolt, col, width: w, alpha: a * bright) }
            }
        }
    }

    /// The weather view's right eye: the temperature, with the high (red) and low (blue) under it. For
    /// another day or the week (no "now"): the day's name on top, then the high and the low.
    func temperature(_ c: CGPoint, room: Double, view: WeatherView, alpha: Double) {
        guard alpha > 0.01, room > 0 else { return }
        var g = self
        g.opacity *= alpha
        g.blendMode = .plusLighter
        func reading(_ arrow: String, _ value: String, _ color: Color, _ size: Double) -> Text {
            Text("\(Text(arrow).fontWeight(.black))\(value)").font(.system(size: size, weight: .medium)).foregroundStyle(color)
        }
        let high = { (s: Double) in reading("↑", view.high, Ink.high, s) }
        let low = { (s: Double) in reading("↓", view.low, Ink.low, s) }
        var lines: [(GraphicsContext.ResolvedText, Double)] = []
        if let now = view.now {
            let big = Text(now).font(.system(size: room * 0.78, weight: .light))
            let shift = room * 0.025
            let size = g.resolve(big).measure(in: CGSize(width: 1000, height: 1000))
            let small = g.resolve(Text("\(high(room * 0.24))   \(low(room * 0.24))"))
            let smallSize = small.measure(in: CGSize(width: 1000, height: 1000))
            let total = size.height * 0.82 + smallSize.height
            let y = c.y - total / 2 + size.height * 0.41
            var fringe = g; fringe.opacity *= 0.4
            fringe.draw(big.foregroundStyle(Ink.cyan), at: CGPoint(x: c.x - shift, y: y - shift / 2))
            fringe.draw(big.foregroundStyle(Ink.magenta), at: CGPoint(x: c.x + shift, y: y + shift / 2))
            g.draw(big.foregroundStyle(.white), at: CGPoint(x: c.x, y: y))
            g.draw(small, at: CGPoint(x: c.x, y: c.y + total / 2 - smallSize.height / 2))
            return
        }
        lines.append((g.resolve(Text(view.label).font(.system(size: room * 0.13, weight: .medium)).foregroundStyle(.white)), 1))
        lines.append((g.resolve(high(room * 0.4)), 0.88))
        lines.append((g.resolve(low(room * 0.4)), 0.88))
        let heights = lines.map { $0.0.measure(in: CGSize(width: 1000, height: 1000)).height * $0.1 }
        var y = c.y - heights.reduce(0, +) / 2
        for (i, item) in lines.enumerated() {
            g.draw(item.0, at: CGPoint(x: c.x, y: y + heights[i] / 2))
            y += heights[i]
        }
    }

    // MARK: Occasions

    /// Confetti (birthday, new year), snow (Christmas), pumpkin orange (Halloween), hearts (Valentine's).
    func occasion(_ eye: EyeShape, ringWidth: Double, _ kind: Occasion, strength: Double, time: Double, side: Double) {
        switch kind {
        case .christmas:
            weather(eye, ringWidth: ringWidth, Sky(kind: .snow, isDay: true), strength: strength, time: time, side: side)
        case .halloween:
            let orange = Color(hex: 0xFF9A3C)
            ring(eye, orange, width: ringWidth * 1.05, alpha: 0.9 * strength, blend: .multiply)
            ring(eye, orange, width: ringWidth * 2.6, alpha: 0.2 * strength * (0.85 + 0.15 * sin(time * 9 + side) * sin(time * 3.7)))
        case .valentine:
            let pink = Color(hex: 0xFF8FC8)
            ring(eye, pink, width: ringWidth * 1.05, alpha: 0.8 * strength, blend: .multiply)
            ring(eye, pink, width: ringWidth * 2.2, alpha: 0.14 * strength)
            for k in 0..<3 {
                let p = frac(time * 0.25 + Double(k) / 3 + side * 0.17), size = ringWidth * (0.5 + 0.4 * p)
                let c = CGPoint(x: eye.x + side * eye.width * 0.55 + sin(p * 6 + Double(k)) * ringWidth * 0.5,
                                y: eye.y + eye.height * 0.3 - p * eye.height * 0.9)
                let heart = Path {
                    $0.move(to: CGPoint(x: c.x, y: c.y + size * 0.35))
                    $0.addCurve(to: CGPoint(x: c.x, y: c.y - size * 0.35), control1: CGPoint(x: c.x - size, y: c.y - size * 0.2),
                                control2: CGPoint(x: c.x - size * 0.45, y: c.y - size * 0.9))
                    $0.addCurve(to: CGPoint(x: c.x, y: c.y + size * 0.35), control1: CGPoint(x: c.x + size * 0.45, y: c.y - size * 0.9),
                                control2: CGPoint(x: c.x + size, y: c.y - size * 0.2))
                }
                fill(heart, pink, alpha: sin(p * .pi) * strength)
            }
        case .birthday, .newYear:
            let colors: [UInt32] = [0xFF6B9A, 0xFFD166, 0x06D6A0, 0x4CC9F0, 0xB388FF]
            for k in 0..<14 {
                let n = Double(k), seed = n * 0.618 + side * 0.37, size = ringWidth * 0.22
                let x = eye.x + (frac(seed * 5.3) - 0.5) * eye.width * 1.8 + sin(time * 2 + n) * ringWidth * 0.3
                let y = eye.y - eye.height * 0.9 + frac(time * 0.18 + seed) * eye.height * 1.8
                var g = self
                g.translateBy(x: x, y: y)
                g.rotate(by: .degrees(time * 120 + n * 40))
                g.fill(Path(CGRect(x: -size, y: -size / 2, width: size * 2, height: size)), Color(hex: colors[k % 5]), alpha: 0.85 * strength)
            }
        }
    }
}

/// What the sky is doing, as the eyes show it.
struct Sky: Equatable {
    enum Kind: String { case clear, cloudy, fog, rain, snow, storm }
    var kind: Kind
    var isDay: Bool

    var tint: Color {
        switch kind {
        case .clear: isDay ? Color(hex: 0xFFC857) : Color(hex: 0xBFD4FF)
        case .cloudy: Color(hex: 0xB9C3CE)
        case .fog: Color(hex: 0xD5DADF)
        case .rain: Color(hex: 0x5AA9FF)
        case .snow: Color(hex: 0xDDEFFF)
        case .storm: Color(hex: 0xA98BFF)
        }
    }
}

/// The big weather view: an icon in one eye, the temperature in the other.
struct WeatherView: Equatable {
    var sky: Sky
    var now: String?      // "14°", or nil for another day or the week
    var label: String     // "SATURDAY", "THIS WEEK"
    var high: String
    var low: String
}
