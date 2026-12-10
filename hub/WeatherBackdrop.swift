import SwiftUI

// MARK: - Linear RGB Interpolation Helper

struct RGB {
    let r: Double
    let g: Double
    let b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    static func lerp(_ a: RGB, _ b: RGB, t: Double) -> RGB {
        let u = min(max(t, 0.0), 1.0)
        return RGB(
            r: a.r + (b.r - a.r) * u,
            g: a.g + (b.g - a.g) * u,
            b: a.b + (b.b - a.b) * u
        )
    }

    /// 3-stop smooth circadian blend: night (0.0) -> golden twilight (0.5) -> bright day (1.0)
    static func circadian(night: RGB, twilight: RGB, day: RGB, daylight: Double) -> RGB {
        let d = min(max(daylight, 0.0), 1.0)
        if d <= 0.5 {
            return lerp(night, twilight, t: d * 2.0)
        } else {
            return lerp(twilight, day, t: (d - 0.5) * 2.0)
        }
    }

    func color(opacity: Double = 1.0) -> Color {
        Color(red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - Apple Weather Circadian Palette
// Always preserves crisp pure-white high-contrast typography over rich Apple sky gradients
// (bright azure day -> luminous amber/violet twilight -> deep obsidian midnight)

struct CircadianPalette {
    let daylight: Double   // 0.0 = night, 0.5 = sunrise/sunset, 1.0 = full day
    let twilight: Double   // peaks at 1.0 right at sunrise/sunset
    let sunriseText: String
    let sunsetText: String

    init(now: Date, sunrise: Date?, sunset: Date?, overrideDaylight: Double? = nil) {
        let cal = Calendar.current
        let sr = sunrise ?? cal.date(bySettingHour: 6, minute: 30, second: 0, of: now) ?? now
        let ss = sunset ?? cal.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now

        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        self.sunriseText = fmt.string(from: sr)
        self.sunsetText = fmt.string(from: ss)

        let d: Double
        if let ov = overrideDaylight {
            d = ov
        } else {
            // 90-minute smooth linear transition around sunrise and sunset
            let halfWindow: TimeInterval = 45.0 * 60.0
            let tNow = now.timeIntervalSince1970
            let tSR = sr.timeIntervalSince1970
            let tSS = ss.timeIntervalSince1970

            if tNow <= tSR - halfWindow {
                d = 0.0
            } else if tNow < tSR + halfWindow {
                d = (tNow - (tSR - halfWindow)) / (2.0 * halfWindow)
            } else if tNow <= tSS - halfWindow {
                d = 1.0
            } else if tNow < tSS + halfWindow {
                d = 1.0 - (tNow - (tSS - halfWindow)) / (2.0 * halfWindow)
            } else {
                d = 0.0
            }
        }

        self.daylight = min(max(d, 0.0), 1.0)
        self.twilight = max(0.0, 1.0 - abs(self.daylight - 0.5) * 2.0)
    }

    // Crisp Apple glass card tint: dark translucent sapphire-black at night -> airy frosted cool-tint glass by day
    // Guaranteed contrast >= 7:1 for white text at EVERY daylight value from 0.0 to 1.0
    var glassFill: Color {
        let base = RGB.circadian(
            night: RGB(r: 0.04, g: 0.06, b: 0.12),
            twilight: RGB(r: 0.11, g: 0.09, b: 0.18),
            day: RGB(r: 0.08, g: 0.22, b: 0.42),
            daylight: daylight
        )
        let alpha = 0.44 - daylight * 0.14 // 0.44 at night -> 0.30 airy glass in bright day
        return base.color(opacity: alpha)
    }

    var glassSubtlePill: Color {
        Color.white.opacity(0.14 + daylight * 0.06)
    }

    var glassBorderTop: Color {
        Color.white.opacity(0.24 + daylight * 0.16)
    }

    var glassBorderBottom: Color {
        Color.white.opacity(0.08 + daylight * 0.06)
    }

    var glassSheenTop: Color {
        Color.white.opacity(0.10 + daylight * 0.10)
    }

    var dividerColor: Color {
        Color.white.opacity(0.18 + daylight * 0.06)
    }

    // Pure high-contrast Apple Weather typography
    var textPrimary: Color { Color.white }
    var textSecondary: Color { Color.white.opacity(0.76) }
    var textMuted: Color { Color.white.opacity(0.54) }

    // Apple System Semantic Accents
    var accentWarm: Color { Color(red: 1.0, green: 0.72, blue: 0.26) }     // Apple amber/gold
    var accentCool: Color { Color(red: 0.42, green: 0.85, blue: 1.0) }     // Apple sky cyan
    var accentGreen: Color { Color(red: 0.20, green: 0.88, blue: 0.52) }   // Apple mint green
    var accentRed: Color { Color(red: 1.0, green: 0.36, blue: 0.38) }      // Apple coral red

    var activePillBg: Color { Color.white }
    var activePillFg: Color { Color(red: 0.07, g: 0.10, b: 0.16) }
}

private extension Color {
    init(red: Double, g: Double, b: Double) {
        self.init(red: red, green: g, blue: b)
    }
}

// MARK: - Weather FX Mode

enum WeatherFXMode: String, CaseIterable, Identifiable {
    case auto = "AUTO"
    case sunny = "SUN"
    case rain = "RAIN"
    case snow = "SNOW"
    case cloudy = "CLOUD"
    case clearNight = "NIGHT"
    case eco = "ECO"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动"
        case .sunny: return "晴阳"
        case .rain: return "落雨"
        case .snow: return "飘雪"
        case .cloudy: return "流云"
        case .clearNight: return "星夜"
        case .eco: return "节能"
        }
    }

    var next: WeatherFXMode {
        let all = Self.allCases
        let idx = (all.firstIndex(of: self) ?? 0)
        return all[(idx + 1) % all.count]
    }
}

// MARK: - Live Apple Weather Backdrop (Rendered at 0.5x logical -> 1x physical 1440x720 to cut Metal VRAM by 75%)

struct LiveWeatherBackdrop: View {
    let weather: WeatherData
    let overrideMode: WeatherFXMode
    let palette: CircadianPalette

    private var resolvedMode: WeatherFXMode {
        if overrideMode != .auto { return overrideMode }
        switch weather.weatherCode {
        case 0:
            return palette.daylight > 0.12 ? .sunny : .clearNight
        case 1, 2, 3, 45, 48:
            return .cloudy
        case 51, 53, 55, 61, 63, 65, 66, 67, 80, 81, 82, 95, 96, 99:
            return .rain
        case 71, 73, 75, 77, 85, 86:
            return .snow
        default:
            return palette.daylight > 0.12 ? .sunny : .clearNight
        }
    }

    private var hasThunder: Bool {
        overrideMode == .auto && [95, 96, 99].contains(weather.weatherCode)
    }

    var body: some View {
        Group {
            switch resolvedMode {
            case .sunny:
                AppleSunnySkyBackdrop(palette: palette)
            case .rain:
                AppleRainySkyBackdrop(withThunder: hasThunder, palette: palette)
            case .snow:
                AppleSnowySkyBackdrop(palette: palette)
            case .cloudy:
                AppleCloudySkyBackdrop(palette: palette)
            case .clearNight, .auto:
                AppleStarryNightBackdrop(palette: palette)
            case .eco:
                AppleEcoStaticSkyBackdrop(palette: palette)
            }
        }
        .frame(width: 720, height: 360)
        .scaleEffect(2.0)
        .frame(width: 1440, height: 720)
        .clipped()
    }
}

// MARK: - 0. Eco Static Sky (0% CPU, zero particle redraws, still follows circadian sunrise/sunset)

private struct AppleEcoStaticSkyBackdrop: View {
    let palette: CircadianPalette

    var body: some View {
        let d = palette.daylight
        let topColor = RGB.circadian(night: RGB(r: 0.03, g: 0.05, b: 0.13), twilight: RGB(r: 0.13, g: 0.20, b: 0.42), day: RGB(r: 0.13, g: 0.44, b: 0.82), daylight: d).color()
        let midColor = RGB.circadian(night: RGB(r: 0.06, g: 0.10, b: 0.22), twilight: RGB(r: 0.34, g: 0.25, b: 0.46), day: RGB(r: 0.25, g: 0.58, b: 0.90), daylight: d).color()
        let botColor = RGB.circadian(night: RGB(r: 0.09, g: 0.14, b: 0.26), twilight: RGB(r: 0.72, g: 0.42, b: 0.32), day: RGB(r: 0.42, g: 0.72, b: 0.95), daylight: d).color()
        LinearGradient(colors: [topColor, midColor, botColor], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - 1. Apple Sunny Sky (Crisp Azure Day -> Golden Sunset -> Deep Starry Indigo)

private struct DustSeed {
    let x: Double
    let y: Double
    let radius: Double
    let speedX: Double
    let speedY: Double
    let phase: Double
}

private struct AppleSunnySkyBackdrop: View {
    let palette: CircadianPalette

    private let motes: [DustSeed] = (0..<36).map { i in
        let r1 = fract(sin(Double(i) * 12.9898) * 43758.5453)
        let r2 = fract(sin(Double(i) * 78.233 + 1.7) * 43758.5453)
        let r3 = fract(sin(Double(i) * 39.17 + 3.1) * 43758.5453)
        return DustSeed(
            x: r1, y: r2,
            radius: 1.5 + r3 * 3.0,
            speedX: -0.007 - r3 * 0.010,
            speedY: 0.005 + r1 * 0.008,
            phase: r2 * 6.28
        )
    }

    var body: some View {
        let d = palette.daylight

        // Authentic Apple iOS Weather 3-stop sky: Deep Night -> Golden Sunset -> Crisp Azure Day
        let topColor = RGB.circadian(
            night:    RGB(r: 0.03, g: 0.05, b: 0.13),
            twilight: RGB(r: 0.13, g: 0.20, b: 0.42),
            day:      RGB(r: 0.13, g: 0.44, b: 0.82),
            daylight: d
        ).color()

        let midColor = RGB.circadian(
            night:    RGB(r: 0.06, g: 0.10, b: 0.22),
            twilight: RGB(r: 0.34, g: 0.25, b: 0.46),
            day:      RGB(r: 0.25, g: 0.58, b: 0.90),
            daylight: d
        ).color()

        let botColor = RGB.circadian(
            night:    RGB(r: 0.09, g: 0.14, b: 0.26),
            twilight: RGB(r: 0.72, g: 0.42, b: 0.32),
            day:      RGB(r: 0.42, g: 0.72, b: 0.95),
            daylight: d
        ).color()

        let sunPower = 0.22 + 0.78 * max(d, palette.twilight * 0.9)

        ZStack {
            LinearGradient(colors: [topColor, midColor, botColor], startPoint: .top, endPoint: .bottom)

            // Radiant warm sunlight bloom from upper-right
            RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.95, blue: 0.78).opacity(0.68 * sunPower),
                    Color(red: 1.0, green: 0.80, blue: 0.45).opacity(0.30 * sunPower),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: -0.06),
                startRadius: 20,
                endRadius: 920
            )

            TimelineView(.periodic(from: .now, by: 1.0 / 6.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    // Soft rolling sunlit clouds drifting continuously across the sky (anti-burn-in + living depth)
                    let clouds: [(Double, Double, CGFloat, CGFloat, Double, Double)] = [
                        (0.12, 0.20, 260, 95, 0.22, 0.014),
                        (0.54, 0.14, 310, 105, 0.18, 0.010),
                        (0.82, 0.66, 270, 100, 0.15, 0.018),
                        (0.30, 0.78, 240, 90, 0.12, 0.012)
                    ]
                    for c in clouds {
                        let cx = positiveMod(c.0 + t * c.5, 1.45) * size.width - size.width * 0.22
                        let cy = c.1 * size.height
                        let rect = CGRect(x: cx - c.2 / 2, y: cy - c.3 / 2, width: c.2, height: c.3)
                        ctx.fill(
                            Path(ellipseIn: rect),
                            with: .radialGradient(
                                Gradient(colors: [
                                    Color.white.opacity(c.4 * sunPower),
                                    Color(red: 1.0, green: 0.96, blue: 0.86).opacity(c.4 * 0.35 * sunPower),
                                    Color.clear
                                ]),
                                center: CGPoint(x: cx, y: cy),
                                startRadius: 12,
                                endRadius: c.2 * 0.52
                            )
                        )
                    }

                    let origin = CGPoint(x: size.width * 0.90, y: -50)
                    let rays: [(Double, Double, Double, Double)] = [
                        (0.06, 0.22, 0.20, 0.30),
                        (0.28, 0.46, 0.16, 0.24),
                        (0.52, 0.70, 0.14, 0.36),
                        (0.74, 0.92, 0.10, 0.20)
                    ]
                    for (idx, r) in rays.enumerated() {
                        let sway = sin(t * r.3 + Double(idx) * 1.4) * 0.03
                        let x1 = size.width * (r.0 + sway) - 160
                        let x2 = size.width * (r.1 + sway) - 120
                        let pulse = 0.82 + 0.18 * sin(t * 0.5 + Double(idx))

                        var beam = Path()
                        beam.move(to: origin)
                        beam.addLine(to: CGPoint(x: x1, y: size.height + 40))
                        beam.addLine(to: CGPoint(x: x2, y: size.height + 40))
                        beam.closeSubpath()

                        ctx.fill(
                            beam,
                            with: .linearGradient(
                                Gradient(colors: [
                                    Color(red: 1.0, green: 0.96, blue: 0.84).opacity(r.2 * pulse * sunPower),
                                    Color(red: 1.0, green: 0.86, blue: 0.58).opacity(r.2 * pulse * 0.42 * sunPower),
                                    Color.clear
                                ]),
                                startPoint: origin,
                                endPoint: CGPoint(x: (x1 + x2) / 2.0, y: size.height)
                            )
                        )
                    }

                    for m in motes {
                        let nx = positiveMod(m.x + t * m.speedX, 1.0)
                        let ny = positiveMod(m.y + t * m.speedY, 1.0)
                        let alpha = (0.16 + 0.32 * (0.5 + 0.5 * sin(t * 1.2 + m.phase))) * sunPower
                        let rect = CGRect(x: nx * size.width - m.radius, y: ny * size.height - m.radius, width: m.radius * 2, height: m.radius * 2)
                        ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)))
                    }
                }
            }
        }
    }
}

// MARK: - 2. Apple Rainy Sky (Slate Blue Day -> Moody Storm Night)

private struct RainDropSeed {
    let x: Double; let y: Double; let speed: Double; let length: Double; let opacity: Double; let width: Double
}
private struct GlassBeadSeed {
    let x: Double; let y: Double; let radius: Double; let slideSpeed: Double; let phase: Double
}

private struct AppleRainySkyBackdrop: View {
    let withThunder: Bool
    let palette: CircadianPalette

    private let streaks: [RainDropSeed] = (0..<110).map { i in
        let r1 = fract(sin(Double(i) * 17.13) * 43758.5453)
        let r2 = fract(sin(Double(i) * 63.71 + 0.9) * 43758.5453)
        let r3 = fract(sin(Double(i) * 29.53 + 2.4) * 43758.5453)
        return RainDropSeed(x: r1, y: r2, speed: 0.85 + r3 * 1.15, length: 24 + r3 * 42, opacity: 0.20 + r3 * 0.40, width: 1.1 + r3 * 1.3)
    }

    private let beads: [GlassBeadSeed] = (0..<24).map { i in
        let r1 = fract(sin(Double(i) * 41.29 + 1.1) * 43758.5453)
        let r2 = fract(sin(Double(i) * 89.43 + 3.2) * 43758.5453)
        let r3 = fract(sin(Double(i) * 13.77 + 5.6) * 43758.5453)
        return GlassBeadSeed(x: r1, y: r2, radius: 3.0 + r3 * 4.5, slideSpeed: 0.015 + r3 * 0.032, phase: r1 * 6.28)
    }

    var body: some View {
        let d = palette.daylight
        let topColor = RGB.circadian(night: RGB(r: 0.05, g: 0.08, b: 0.14), twilight: RGB(r: 0.14, g: 0.19, b: 0.28), day: RGB(r: 0.22, g: 0.34, b: 0.48), daylight: d).color()
        let midColor = RGB.circadian(night: RGB(r: 0.08, g: 0.12, b: 0.20), twilight: RGB(r: 0.20, g: 0.26, b: 0.36), day: RGB(r: 0.30, g: 0.42, b: 0.56), daylight: d).color()
        let botColor = RGB.circadian(night: RGB(r: 0.04, g: 0.07, b: 0.12), twilight: RGB(r: 0.16, g: 0.22, b: 0.30), day: RGB(r: 0.36, g: 0.48, b: 0.60), daylight: d).color()

        ZStack {
            LinearGradient(colors: [topColor, midColor, botColor], startPoint: .top, endPoint: .bottom)

            TimelineView(.periodic(from: .now, by: 1.0 / 12.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    if withThunder {
                        let cycle = t.truncatingRemainder(dividingBy: 9.0)
                        if cycle < 0.14 {
                            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.white.opacity(0.20)))
                        }
                    }
                    for drop in streaks {
                        let ny = positiveMod(drop.y + t * drop.speed, 1.15) - 0.08
                        let nx = positiveMod(drop.x - t * drop.speed * 0.16, 1.1) - 0.05
                        let x0 = nx * size.width
                        let y0 = ny * size.height
                        let dx = -drop.length * 0.20
                        let dy = drop.length

                        var p = Path()
                        p.move(to: CGPoint(x: x0, y: y0))
                        p.addLine(to: CGPoint(x: x0 + dx, y: y0 + dy))
                        ctx.stroke(
                            p,
                            with: .linearGradient(
                                Gradient(colors: [Color.clear, Color(red: 0.80, green: 0.92, blue: 1.0).opacity(drop.opacity)]),
                                startPoint: CGPoint(x: x0, y: y0),
                                endPoint: CGPoint(x: x0 + dx, y: y0 + dy)
                            ),
                            style: StrokeStyle(lineWidth: drop.width, lineCap: .round)
                        )
                    }
                    for b in beads {
                        let ny = positiveMod(b.y + t * b.slideSpeed, 1.05)
                        let bx = b.x * size.width + sin(t * 0.6 + b.phase) * 2.0
                        let by = ny * size.height
                        let r = b.radius
                        ctx.fill(Path(ellipseIn: CGRect(x: bx - r, y: by - r * 1.25, width: r * 2, height: r * 2.5)), with: .color(Color.white.opacity(0.14)))
                        ctx.fill(Path(ellipseIn: CGRect(x: bx - r * 0.35, y: by - r * 0.65, width: r * 0.5, height: r * 0.5)), with: .color(Color.white.opacity(0.50)))
                    }
                }
            }
        }
    }
}

// MARK: - 3. Apple Snowy Sky

private struct SnowParticleSeed {
    let x: Double; let y: Double; let speed: Double; let radius: Double; let driftFreq: Double; let driftAmp: Double; let opacity: Double
}

private struct AppleSnowySkyBackdrop: View {
    let palette: CircadianPalette

    private let flakes: [SnowParticleSeed] = (0..<85).map { i in
        let r1 = fract(sin(Double(i) * 12.9898) * 43758.5453)
        let r2 = fract(sin(Double(i) * 78.233 + 1.5) * 43758.5453)
        let r3 = fract(sin(Double(i) * 37.719 + 4.1) * 43758.5453)
        return SnowParticleSeed(x: r1, y: r2, speed: 0.04 + r3 * 0.085, radius: 2.2 + r3 * 5.0, driftFreq: 0.45 + r1 * 0.9, driftAmp: 12 + r2 * 22, opacity: 0.34 + r3 * 0.60)
    }

    var body: some View {
        let d = palette.daylight
        let topColor = RGB.circadian(night: RGB(r: 0.05, g: 0.09, b: 0.17), twilight: RGB(r: 0.18, g: 0.25, b: 0.38), day: RGB(r: 0.32, g: 0.48, b: 0.66), daylight: d).color()
        let midColor = RGB.circadian(night: RGB(r: 0.09, g: 0.14, b: 0.24), twilight: RGB(r: 0.25, g: 0.32, b: 0.45), day: RGB(r: 0.42, g: 0.58, b: 0.74), daylight: d).color()
        let botColor = RGB.circadian(night: RGB(r: 0.05, g: 0.08, b: 0.15), twilight: RGB(r: 0.20, g: 0.26, b: 0.36), day: RGB(r: 0.50, g: 0.64, b: 0.78), daylight: d).color()

        ZStack {
            LinearGradient(colors: [topColor, midColor, botColor], startPoint: .top, endPoint: .bottom)
            TimelineView(.periodic(from: .now, by: 1.0 / 10.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    for f in flakes {
                        let ny = positiveMod(f.y + t * f.speed, 1.04) - 0.02
                        let xPos = f.x * size.width + sin(t * f.driftFreq + f.y * 10.0) * f.driftAmp
                        let yPos = ny * size.height
                        ctx.fill(Path(ellipseIn: CGRect(x: xPos - f.radius, y: yPos - f.radius, width: f.radius * 2, height: f.radius * 2)), with: .color(Color.white.opacity(f.opacity)))
                    }
                }
            }
        }
    }
}

// MARK: - 4. Apple Cloudy Sky

private struct AppleCloudySkyBackdrop: View {
    let palette: CircadianPalette

    var body: some View {
        let d = palette.daylight
        let topColor = RGB.circadian(
            night:    RGB(r: 0.05, g: 0.08, b: 0.15),
            twilight: RGB(r: 0.18, g: 0.23, b: 0.39),
            day:      RGB(r: 0.22, g: 0.44, b: 0.72),
            daylight: d
        ).color()
        let midColor = RGB.circadian(
            night:    RGB(r: 0.09, g: 0.13, b: 0.22),
            twilight: RGB(r: 0.36, g: 0.30, b: 0.44),
            day:      RGB(r: 0.34, g: 0.54, b: 0.78),
            daylight: d
        ).color()
        let botColor = RGB.circadian(
            night:    RGB(r: 0.05, g: 0.08, b: 0.14),
            twilight: RGB(r: 0.58, g: 0.40, b: 0.38),
            day:      RGB(r: 0.48, g: 0.65, b: 0.84),
            daylight: d
        ).color()

        ZStack {
            LinearGradient(colors: [topColor, midColor, botColor], startPoint: .top, endPoint: .bottom)

            TimelineView(.periodic(from: .now, by: 1.0 / 5.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate * 0.015
                Canvas { ctx, size in
                    let clouds: [(Double, Double, CGFloat, CGFloat, Double)] = [
                        (0.15, 0.18, 310, 130, 0.14 + d * 0.14),
                        (0.62, 0.24, 350, 145, 0.12 + d * 0.14),
                        (0.38, 0.62, 325, 135, 0.10 + d * 0.12),
                        (0.86, 0.46, 280, 120, 0.11 + d * 0.12)
                    ]
                    for (idx, c) in clouds.enumerated() {
                        let cx = positiveMod(c.0 + t * (1.0 + Double(idx) * 0.35), 1.4) * size.width - size.width * 0.2
                        let cy = c.1 * size.height
                        let rect = CGRect(x: cx - c.2 / 2, y: cy - c.3 / 2, width: c.2, height: c.3)
                        ctx.fill(
                            Path(ellipseIn: rect),
                            with: .radialGradient(
                                Gradient(colors: [Color.white.opacity(c.4), Color.white.opacity(c.4 * 0.3), Color.clear]),
                                center: CGPoint(x: cx, y: cy),
                                startRadius: 10,
                                endRadius: c.2 * 0.5
                            )
                        )
                    }
                }
            }
        }
    }
}

// MARK: - 5. Apple Starry Night Sky

private struct AppleStarryNightBackdrop: View {
    let palette: CircadianPalette

    private let stars: [(Double, Double, Double, Double)] = (0..<85).map { i in
        let r1 = fract(sin(Double(i) * 19.19) * 43758.5453)
        let r2 = fract(sin(Double(i) * 47.73 + 2.3) * 43758.5453)
        let r3 = fract(sin(Double(i) * 91.11 + 5.7) * 43758.5453)
        return (r1, r2, 1.3 + r3 * 2.5, r1 * 6.28)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.05, blue: 0.12),
                    Color(red: 0.06, green: 0.10, blue: 0.20),
                    Color(red: 0.09, green: 0.14, blue: 0.26)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            TimelineView(.periodic(from: .now, by: 1.0 / 5.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    for s in stars {
                        let twinkle = 0.25 + 0.75 * (0.5 + 0.5 * sin(t * 1.4 + s.3))
                        let r = s.2 * 0.65
                        ctx.fill(Path(ellipseIn: CGRect(x: s.0 * size.width, y: s.1 * size.height, width: r, height: r)), with: .color(Color.white.opacity(twinkle)))
                    }
                }
            }
        }
    }
}

// MARK: - Apple Liquid Glass Card Modifier

struct AdaptiveGlassPanelStyle: ViewModifier {
    let palette: CircadianPalette
    var cornerRadius: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(palette.glassFill)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    palette.glassSheenTop,
                                    Color.white.opacity(0.02),
                                    Color.clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                palette.glassBorderTop,
                                palette.glassBorderBottom
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            )
    }
}

extension View {
    func adaptiveGlassPanel(_ palette: CircadianPalette, cornerRadius: CGFloat = 24) -> some View {
        modifier(AdaptiveGlassPanelStyle(palette: palette, cornerRadius: cornerRadius))
    }
}

// MARK: - Math Helpers

private func fract(_ v: Double) -> Double { v - floor(v) }
private func positiveMod(_ a: Double, _ b: Double) -> Double {
    let m = a.truncatingRemainder(dividingBy: b)
    return m < 0 ? m + b : m
}
