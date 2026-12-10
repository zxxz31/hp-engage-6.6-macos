import SwiftUI

enum AmbientScene: String, CaseIterable, Identifiable {
    case snow = "飘雪"
    case aurora = "极光"
    case starfield = "星空"
    case flipClock = "翻页时钟"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .snow: return "snowflake"
        case .aurora: return "sparkles"
        case .starfield: return "moon.stars.fill"
        case .flipClock: return "clock.fill"
        }
    }
}

struct AmbientStageView: View {
    @ObservedObject var uiState: HubUIState
    let weather: WeatherData

    var body: some View {
        ZStack {
            switch uiState.ambientScene {
            case .snow:
                SnowfallCanvas(weather: weather)
            case .aurora:
                AuroraCanvas(weather: weather)
            case .starfield:
                StarfieldCanvas(weather: weather)
            case .flipClock:
                FlipClockView(weather: weather)
            }

            // Scene selector bar at top-right (SpaceX / X high-contrast monochrome style)
            VStack {
                HStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach(AmbientScene.allCases) { item in
                            Button(action: { uiState.ambientScene = item }) {
                                HStack(spacing: 8) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 22, weight: .bold))
                                    Text(item.rawValue)
                                        .font(.system(size: 22, weight: .bold))
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 13)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(uiState.ambientScene == item ? Color.white : Color.clear)
                                )
                                .foregroundColor(uiState.ambientScene == item ? .black : Color.white.opacity(0.70))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.82)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.20), lineWidth: 1))
                }
                .padding(.top, 22)
                .padding(.trailing, 28)
                Spacer()
            }
        }
    }
}

// MARK: - 1. Snowfall

private struct SnowflakeSeed {
    let x: Double
    let y: Double
    let speed: Double
    let radius: Double
    let driftFreq: Double
    let driftAmp: Double
    let opacity: Double
}

struct SnowfallCanvas: View {
    let weather: WeatherData

    private let flakes: [SnowflakeSeed] = (0..<70).map { i in
        let s1 = sin(Double(i) * 12.9898) * 43758.5453
        let r1 = s1 - floor(s1)
        let s2 = sin(Double(i) * 78.233 + 1.5) * 43758.5453
        let r2 = s2 - floor(s2)
        let s3 = sin(Double(i) * 37.719 + 4.1) * 43758.5453
        let r3 = s3 - floor(s3)
        return SnowflakeSeed(
            x: r1,
            y: r2,
            speed: 0.045 + r3 * 0.085,
            radius: 2.2 + r3 * 5.2,
            driftFreq: 0.4 + r1 * 0.9,
            driftAmp: 14.0 + r2 * 24.0,
            opacity: 0.30 + r3 * 0.65
        )
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.09, blue: 0.18),
                    Color(red: 0.09, green: 0.16, blue: 0.28),
                    Color(red: 0.14, green: 0.22, blue: 0.34)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    for f in flakes {
                        let yNorm = (f.y + t * f.speed).truncatingRemainder(dividingBy: 1.0)
                        let xPos = f.x * size.width + sin(t * f.driftFreq + f.y * 10.0) * f.driftAmp
                        let yPos = yNorm * size.height
                        let rect = CGRect(x: xPos - f.radius, y: yPos - f.radius, width: f.radius * 2, height: f.radius * 2)
                        ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(f.opacity)))
                    }
                }
            }

            AmbientCornerOverlay(weather: weather)
        }
    }
}

// MARK: - 2. Aurora

struct AuroraCanvas: View {
    let weather: WeatherData

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.02, green: 0.04, blue: 0.10),
                    Color(red: 0.04, green: 0.09, blue: 0.16),
                    Color(red: 0.03, green: 0.06, blue: 0.12)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate * 0.45
                Canvas { ctx, size in
                    let bands: [(Color, Double, Double, Double)] = [
                        (Color(red: 0.12, green: 0.92, blue: 0.62).opacity(0.30), 0.32, 0.9, 95),
                        (Color(red: 0.15, green: 0.72, blue: 0.98).opacity(0.26), 0.46, 1.2, 110),
                        (Color(red: 0.62, green: 0.30, blue: 0.95).opacity(0.24), 0.56, 0.7, 100)
                    ]
                    for (color, baseY, freq, amp) in bands {
                        var path = Path()
                        let y0 = size.height * baseY
                        path.move(to: CGPoint(x: 0, y: size.height))
                        let steps = 36
                        for s in 0...steps {
                            let ratio = Double(s) / Double(steps)
                            let x = ratio * size.width
                            let wave = sin(ratio * .pi * 2.0 * freq + t) * amp
                                     + cos(ratio * .pi * 3.0 - t * 0.7) * (amp * 0.4)
                            path.addLine(to: CGPoint(x: x, y: y0 + wave))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                        ctx.fill(path, with: .color(color))
                    }
                }
                .blur(radius: 36)
            }

            AmbientCornerOverlay(weather: weather)
        }
    }
}

// MARK: - 3. Starfield

private struct StarSeed {
    let x: Double
    let y: Double
    let size: Double
    let phase: Double
    let speed: Double
}

struct StarfieldCanvas: View {
    let weather: WeatherData

    private let stars: [StarSeed] = (0..<95).map { i in
        let s1 = sin(Double(i) * 19.19) * 43758.5453
        let r1 = s1 - floor(s1)
        let s2 = sin(Double(i) * 47.73 + 2.3) * 43758.5453
        let r2 = s2 - floor(s2)
        let s3 = sin(Double(i) * 91.11 + 5.7) * 43758.5453
        let r3 = s3 - floor(s3)
        return StarSeed(x: r1, y: r2, size: 1.5 + r3 * 3.0, phase: r1 * 6.28, speed: 0.8 + r3 * 2.0)
    }

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [
                    Color(red: 0.08, green: 0.11, blue: 0.24),
                    Color(red: 0.03, green: 0.04, blue: 0.09),
                    Color.black
                ],
                center: .topTrailing,
                startRadius: 60,
                endRadius: 950
            )

            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    for s in stars {
                        let twinkle = 0.25 + 0.75 * (0.5 + 0.5 * sin(t * s.speed + s.phase))
                        let rect = CGRect(x: s.x * size.width, y: s.y * size.height, width: s.size, height: s.size)
                        ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(twinkle)))
                    }
                }
            }

            AmbientCornerOverlay(weather: weather)
        }
    }
}

// MARK: - 4. Minimal Flip Clock

struct FlipClockView: View {
    let weather: WeatherData

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.06)

            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let cal = Calendar.current
                let comps = cal.dateComponents([.hour, .minute, .second], from: context.date)
                let hh = String(format: "%02d", comps.hour ?? 0)
                let mm = String(format: "%02d", comps.minute ?? 0)
                let ss = String(format: "%02d", comps.second ?? 0)

                VStack(spacing: 28) {
                    HStack(spacing: 26) {
                        FlipCard(text: hh)
                        Text(":")
                            .font(.system(size: 130, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.35))
                            .offset(y: -12)
                        FlipCard(text: mm)
                        Text(":")
                            .font(.system(size: 130, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.25))
                            .offset(y: -12)
                        FlipCard(text: ss, isSecondary: true)
                    }

                    HStack(spacing: 22) {
                        Text(formatChineseDate(context.date))
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(.white.opacity(0.55))
                        Text("·")
                            .foregroundColor(.white.opacity(0.3))
                        HStack(spacing: 8) {
                            Image(systemName: weather.symbolName)
                                .symbolRenderingMode(.multicolor)
                            Text("\(weather.city) \(weather.temperature)° \(weather.description)")
                        }
                        .font(.system(size: 24, weight: .medium))
                        .foregroundColor(.white.opacity(0.65))
                    }
                }
                .padding(.bottom, 50)
            }
        }
    }
}

private struct FlipCard: View {
    let text: String
    var isSecondary: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 0.12, green: 0.12, blue: 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1.5)
                )
                .frame(width: 265, height: 280)

            Text(text)
                .font(.system(size: 168, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(isSecondary ? .white.opacity(0.62) : .white.opacity(0.95))

            // Classic mechanical split line
            Rectangle()
                .fill(Color.black.opacity(0.62))
                .frame(width: 265, height: 4)
        }
    }
}

// MARK: - Shared Corner Clock + Weather Overlay

struct AmbientCornerOverlay: View {
    let weather: WeatherData

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(formatHM(context.date))
                            .font(.system(size: 118, weight: .thin, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.white.opacity(0.94))
                            .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
                        Text(formatChineseDate(context.date))
                            .font(.system(size: 26, weight: .medium))
                            .foregroundColor(.white.opacity(0.76))
                    }

                    Spacer()

                    HStack(spacing: 14) {
                        Image(systemName: weather.symbolName)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 46))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(weather.temperature)°")
                                .font(.system(size: 44, weight: .light, design: .rounded))
                                .foregroundColor(.white)
                            Text("\(weather.city) · \(weather.description)")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundColor(.white.opacity(0.75))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black.opacity(0.28)))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
                }
                .padding(.horizontal, 52)
                .padding(.bottom, 108)
            }
        }
    }
}

func formatHM(_ date: Date) -> String {
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm"
    return fmt.string(from: date)
}

func formatChineseDate(_ date: Date) -> String {
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "zh_CN")
    fmt.dateFormat = "M月d日 EEEE"
    return fmt.string(from: date)
}
