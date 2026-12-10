import SwiftUI
import AppKit

enum HubTab: String, CaseIterable, Identifiable {
    case overview = "总览"
    case deck = "快捷"
    case ambient = "氛围"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "sun.max.fill"
        case .deck: return "square.grid.2x2.fill"
        case .ambient: return "sparkles"
        }
    }
}

// MARK: - Right-Side Unified Color App Shortcuts

struct AppShortcut: Identifiable {
    let id = UUID()
    let name: String
    let appPath: String?
    let symbol: String
    let iconColors: [Color]
    let badgeBg: Color
}

private let rightDockApps: [AppShortcut] = [
    AppShortcut(
        name: "Gemini",
        appPath: "/Applications/Gemini.app",
        symbol: "sparkles",
        iconColors: [Color(red: 0.36, green: 0.68, blue: 1.0), Color(red: 0.72, green: 0.56, blue: 1.0)],
        badgeBg: Color(red: 0.42, green: 0.60, blue: 1.0).opacity(0.22)
    ),
    AppShortcut(
        name: "Antigravity",
        appPath: "/Applications/Antigravity.app",
        symbol: "atom",
        iconColors: [Color(red: 0.22, green: 0.84, blue: 1.0), Color(red: 0.45, green: 0.58, blue: 1.0)],
        badgeBg: Color(red: 0.22, green: 0.78, blue: 1.0).opacity(0.22)
    ),
    AppShortcut(
        name: "LocalSend",
        appPath: "/Applications/LocalSend.app",
        symbol: "arrow.up.arrow.down",
        iconColors: [Color(red: 0.20, green: 0.90, blue: 0.76), Color(red: 0.14, green: 0.76, blue: 0.68)],
        badgeBg: Color(red: 0.18, green: 0.85, blue: 0.72).opacity(0.22)
    ),
    AppShortcut(
        name: "微信",
        appPath: "/Applications/WeChat.app",
        symbol: "message.fill",
        iconColors: [Color(red: 0.25, green: 0.88, blue: 0.36), Color(red: 0.12, green: 0.76, blue: 0.28)],
        badgeBg: Color(red: 0.18, green: 0.82, blue: 0.30).opacity(0.22)
    ),
    AppShortcut(
        name: "桌面",
        appPath: nil,
        symbol: "dock.rectangle",
        iconColors: [Color(red: 1.0, green: 0.84, blue: 0.42), Color(red: 1.0, green: 0.62, blue: 0.30)],
        badgeBg: Color(red: 1.0, green: 0.74, blue: 0.32).opacity(0.22)
    )
]

@_silgen_name("CoreDockSendNotification")
private func CoreDockSendNotification(_ notification: CFString, _ unknown: UnsafeMutableRawPointer?) -> Int32

func triggerShowDesktop() {
    _ = CoreDockSendNotification("com.apple.showdesktop.awake" as CFString, nil)
}

func launchAppOnMainScreen(_ appPath: String) {
    let url = URL(fileURLWithPath: appPath)
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
}

// MARK: - Pomodoro Timer Model

final class PomodoroModel: ObservableObject {
    @Published var totalSeconds: Int = 25 * 60
    @Published var remainingSeconds: Int = 25 * 60
    @Published var isRunning: Bool = false
    @Published var modeLabel: String = "专注"

    private var timer: Timer?

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return 1.0 - (Double(remainingSeconds) / Double(totalSeconds))
    }

    var formattedTime: String {
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    func selectPreset(minutes: Int, label: String) {
        pause()
        modeLabel = label
        totalSeconds = minutes * 60
        remainingSeconds = minutes * 60
    }

    func toggle() {
        if isRunning { pause() } else { start() }
    }

    func start() {
        if remainingSeconds <= 0 { remainingSeconds = totalSeconds }
        isRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.remainingSeconds > 0 {
                self.remainingSeconds -= 1
            } else {
                self.pause()
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
        }
    }

    func pause() {
        isRunning = false
        timer?.invalidate()
        timer = nil
    }

    func reset() {
        pause()
        remainingSeconds = totalSeconds
    }
}

// MARK: - Quick Actions Helper

enum QuickActions {
    private static func runAsync(_ path: String, _ args: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
        }
    }

    private static func sendMediaKey(_ keyCode: Int32) {
        let down = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xa00),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((keyCode << 16) | (0xa << 8)),
            data2: -1
        )
        let up = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xb00),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: Int((keyCode << 16) | (0xb << 8)),
            data2: -1
        )
        down?.cgEvent?.post(tap: .cghidEventTap)
        up?.cgEvent?.post(tap: .cghidEventTap)
    }

    static func playPause() { sendMediaKey(16) }
    static func nextTrack() { sendMediaKey(17) }
    static func toggleMute() {
        runAsync("/usr/bin/osascript", ["-e", "set volume output muted (not (output muted of (get volume settings)))"])
    }
    static func toggleDarkMode() {
        runAsync("/usr/bin/osascript", ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"])
    }
    static func screenshotToClipboard() {
        runAsync("/usr/sbin/screencapture", ["-i", "-c"])
    }
    static func sleepDisplays() {
        runAsync("/usr/bin/pmset", ["displaysleepnow"])
    }
}

// MARK: - UI State

final class HubUIState: ObservableObject {
    @Published var activeTab: HubTab = .overview
    @Published var ambientScene: AmbientScene = .snow
    @Published var weatherFXMode: WeatherFXMode = .auto
    @Published var feedbackText: String? = nil

    func showFeedback(_ label: String) {
        feedbackText = label
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.feedbackText == label {
                self?.feedbackText = nil
            }
        }
    }
}

// MARK: - Main Content View

struct ContentView: View {
    @ObservedObject var weatherService: WeatherService
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var pomodoro: PomodoroModel
    @ObservedObject var brightnessSync: BrightnessSync
    @ObservedObject var uiState: HubUIState
    var overrideDaylight: Double? = nil

    // Strictly matches macOS Activity Monitor memory pressure color
    private func pressureColor(for palette: CircadianPalette) -> Color {
        switch monitor.memPressure {
        case .normal:   return palette.accentGreen   // Green
        case .warning:  return palette.accentWarm    // Orange / Amber
        case .critical: return palette.accentRed     // Red
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60.0)) { timeCtx in
            let palette = CircadianPalette(
                now: timeCtx.date,
                sunrise: weatherService.weather.sunrise,
                sunset: weatherService.weather.sunset,
                overrideDaylight: overrideDaylight
            )

            // Gentle anti-burn-in pixel shift (±2px slow orbit every ~6 minutes, imperceptible to eye)
            let phase = timeCtx.date.timeIntervalSinceReferenceDate / 360.0 * .pi * 2.0
            let shiftX = CGFloat(sin(phase) * 2.0)
            let shiftY = CGFloat(cos(phase) * 1.5)

            ZStack {
                // Full-screen Dynamic Backdrop
                Group {
                    switch uiState.activeTab {
                    case .overview:
                        LiveWeatherBackdrop(
                            weather: weatherService.weather,
                            overrideMode: uiState.weatherFXMode,
                            palette: palette
                        )
                    case .deck:
                        let d = palette.daylight
                        let bgTop = RGB.circadian(night: RGB(r: 0.04, g: 0.06, b: 0.13), twilight: RGB(r: 0.16, g: 0.20, b: 0.36), day: RGB(r: 0.15, g: 0.42, b: 0.76), daylight: d).color()
                        let bgBot = RGB.circadian(night: RGB(r: 0.08, g: 0.12, b: 0.22), twilight: RGB(r: 0.46, g: 0.30, b: 0.36), day: RGB(r: 0.38, g: 0.66, b: 0.90), daylight: d).color()
                        LinearGradient(colors: [bgTop, bgBot], startPoint: .top, endPoint: .bottom)
                    case .ambient:
                        AmbientStageView(uiState: uiState, weather: weatherService.weather)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Foreground Layout (with anti-burn-in micro pixel shift)
                if uiState.activeTab != .ambient {
                    HStack(spacing: 16) {
                        // LEFT + CENTER AREA
                        VStack(spacing: 16) {
                            if uiState.activeTab == .overview {
                                AppleWeatherOverviewContent(
                                    weatherService: weatherService,
                                    pomodoro: pomodoro,
                                    uiState: uiState,
                                    palette: palette
                                )
                            } else {
                                AppleQuickDeckContent(uiState: uiState, palette: palette)
                            }

                            // BOTTOM BAR: Fixed-Width System Stats + Brightness Indicator Pill + Nav Pill
                            HStack(spacing: 12) {
                                if uiState.activeTab == .overview {
                                    FixedStatusPill(
                                        monitor: monitor,
                                        pressureColor: pressureColor(for: palette),
                                        palette: palette
                                    )
                                }

                                // Brightness Indicator & Interactive Adjust Pill
                                BrightnessControlPill(
                                    brightnessSync: brightnessSync,
                                    palette: palette
                                )

                                Spacer(minLength: 4)

                                // Navigation Pill
                                HStack(spacing: 4) {
                                    ForEach(HubTab.allCases) { tab in
                                        Button(action: {
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                uiState.activeTab = tab
                                                if tab == .overview { monitor.start() } else { monitor.stop() }
                                            }
                                        }) {
                                            HStack(spacing: 7) {
                                                Image(systemName: tab.icon)
                                                    .font(.system(size: 19, weight: .semibold))
                                                Text(tab.rawValue)
                                                    .font(.system(size: 19, weight: .semibold))
                                            }
                                            .padding(.horizontal, 21)
                                            .padding(.vertical, 11)
                                            .background(
                                                Capsule()
                                                    .fill(uiState.activeTab == tab ? palette.activePillBg : Color.clear)
                                            )
                                            .foregroundColor(uiState.activeTab == tab ? palette.activePillFg : palette.textPrimary.opacity(0.84))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(5)
                                .adaptiveGlassPanel(palette, cornerRadius: 30)
                            }
                        }

                        // RIGHTMOST VERTICAL UNIFIED COLOR APP DOCK
                        RightAppDockView(palette: palette)
                    }
                    .padding(20)
                    .offset(x: shiftX, y: shiftY)
                } else {
                    // Ambient mode still keeps floating bottom nav pill
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(HubTab.allCases) { tab in
                                    Button(action: {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            uiState.activeTab = tab
                                            if tab == .overview { monitor.start() } else { monitor.stop() }
                                        }
                                    }) {
                                        HStack(spacing: 7) {
                                            Image(systemName: tab.icon)
                                                .font(.system(size: 19, weight: .semibold))
                                            Text(tab.rawValue)
                                                .font(.system(size: 19, weight: .semibold))
                                        }
                                        .padding(.horizontal, 22)
                                        .padding(.vertical, 11)
                                        .background(
                                            Capsule()
                                                .fill(uiState.activeTab == tab ? palette.activePillBg : Color.clear)
                                        )
                                        .foregroundColor(uiState.activeTab == tab ? palette.activePillFg : palette.textPrimary.opacity(0.84))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(5)
                            .adaptiveGlassPanel(palette, cornerRadius: 30)
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 18)
                    }
                }

                // Floating Top Brightness HUD (appears automatically when brightness changes)
                if brightnessSync.showHUD {
                    VStack {
                        HStack(spacing: 14) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(palette.accentWarm)
                            Text("副屏亮度")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.22)).frame(width: 170, height: 10)
                                Capsule().fill(Color.white).frame(width: max(8, 170 * brightnessSync.brightness), height: 10)
                            }
                            Text("\(Int(round(brightnessSync.brightness * 100)))%")
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .frame(width: 54, alignment: .trailing)
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 14)
                        .background(Capsule().fill(Color.black.opacity(0.74)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1.2))
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
                        .padding(.top, 16)
                        Spacer()
                    }
                    .transition(.opacity)
                }

                // Quick action toast
                if let msg = uiState.feedbackText {
                    VStack {
                        Text(msg)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(palette.activePillFg)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(palette.activePillBg))
                            .padding(.top, 18)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 1440, height: 720)
            .clipped()
        }
    }
}

// MARK: - Fixed-Width Bottom Status Pill (Zero Layout Jitter, Activity Monitor Pressure Color, No Disk)

private struct FixedStatusPill: View {
    @ObservedObject var monitor: SystemMonitor
    let pressureColor: Color
    let palette: CircadianPalette

    var body: some View {
        HStack(spacing: 0) {
            // Fixed CPU column
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .foregroundColor(palette.accentCool)
                Text("\(Int(round(monitor.cpuUsage * 100)))%")
                    .foregroundColor(palette.textPrimary)
            }
            .frame(width: 82, alignment: .leading)

            Rectangle().fill(palette.dividerColor).frame(width: 1, height: 18)

            // Fixed Memory column (dot reflects real macOS Activity Monitor memory pressure)
            HStack(spacing: 7) {
                Circle()
                    .fill(pressureColor)
                    .frame(width: 9, height: 9)
                Text(String(format: "%.1f/%.0fG", monitor.memUsedGB, monitor.memTotalGB))
                    .foregroundColor(palette.textPrimary)
            }
            .frame(width: 132, alignment: .center)

            Rectangle().fill(palette.dividerColor).frame(width: 1, height: 18)

            // Fixed Download & Upload network speed columns (never shifts!)
            HStack(spacing: 4) {
                Text("↓")
                    .foregroundColor(palette.accentGreen)
                Text(SystemMonitor.formatCompactSpeed(monitor.netDownBytesPerSec))
                    .foregroundColor(palette.accentGreen)
            }
            .frame(width: 92, alignment: .center)

            HStack(spacing: 4) {
                Text("↑")
                    .foregroundColor(palette.accentCool)
                Text(SystemMonitor.formatCompactSpeed(monitor.netUpBytesPerSec))
                    .foregroundColor(palette.accentCool)
            }
            .frame(width: 92, alignment: .center)
        }
        .font(.system(size: 18, weight: .medium, design: .rounded))
        .monospacedDigit()
        .padding(.horizontal, 16)
        .frame(width: 432, height: 58)
        .adaptiveGlassPanel(palette, cornerRadius: 29)
    }
}

// MARK: - Interactive Brightness Indicator Pill

private struct BrightnessControlPill: View {
    @ObservedObject var brightnessSync: BrightnessSync
    let palette: CircadianPalette

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { brightnessSync.stepBrightness(by: -0.10) }) {
                Image(systemName: "sun.min.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(palette.textSecondary)
                    .frame(width: 30, height: 36)
            }
            .buttonStyle(.plain)

            // Tappable progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 8)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(8, geo.size.width * brightnessSync.brightness), height: 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = min(max(value.location.x / max(geo.size.width, 1), 0.05), 1.0)
                            brightnessSync.setBrightness(ratio)
                        }
                )
            }
            .frame(width: 86, height: 36)

            Button(action: { brightnessSync.stepBrightness(by: 0.10) }) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(palette.accentWarm)
                    .frame(width: 30, height: 36)
            }
            .buttonStyle(.plain)

            Text("\(Int(round(brightnessSync.brightness * 100)))%")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(palette.textPrimary)
                .frame(width: 46, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(width: 244, height: 58)
        .adaptiveGlassPanel(palette, cornerRadius: 29)
    }
}

// MARK: - Right-Side Unified Color App Launcher Dock

private struct RightAppDockView: View {
    let palette: CircadianPalette

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rightDockApps.enumerated()), id: \.element.id) { idx, item in
                Button(action: {
                    if let path = item.appPath {
                        launchAppOnMainScreen(path)
                    } else {
                        triggerShowDesktop()
                    }
                }) {
                    VStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .fill(item.badgeBg)
                                .frame(width: 56, height: 56)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                                )
                            Image(systemName: item.symbol)
                                .font(.system(size: 27, weight: .semibold))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: item.iconColors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }

                        Text(item.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(palette.textPrimary.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < rightDockApps.count - 1 {
                    Rectangle()
                        .fill(palette.dividerColor.opacity(0.7))
                        .frame(width: 54, height: 1)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .frame(width: 120)
        .frame(maxHeight: .infinity)
        .adaptiveGlassPanel(palette, cornerRadius: 28)
    }
}

// MARK: - Tab 1 Content: Weather Hero + Compact Pomodoro

struct AppleWeatherOverviewContent: View {
    @ObservedObject var weatherService: WeatherService
    @ObservedObject var pomodoro: PomodoroModel
    @ObservedObject var uiState: HubUIState
    let palette: CircadianPalette

    var body: some View {
        HStack(spacing: 16) {
            // HERO WEATHER CARD
            VStack(spacing: 14) {
                HStack {
                    HStack(spacing: 14) {
                        Label("日出 \(palette.sunriseText)", systemImage: "sunrise.fill")
                        Label("日落 \(palette.sunsetText)", systemImage: "sunset.fill")
                    }
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundColor(palette.textSecondary)

                    Spacer()

                    Button(action: {
                        uiState.weatherFXMode = uiState.weatherFXMode.next
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                            Text("动效 · \(uiState.weatherFXMode.label)")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundColor(uiState.weatherFXMode == .auto ? palette.textPrimary.opacity(0.90) : palette.activePillFg)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(uiState.weatherFXMode == .auto ? palette.glassSubtlePill : palette.activePillBg)
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Clock + Current Weather
                HStack(alignment: .center, spacing: 20) {
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(formatHM(context.date))
                                .font(.system(size: 110, weight: .light, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(palette.textPrimary)
                                .shadow(color: .black.opacity(0.16), radius: 8, y: 2)
                                .lineLimit(1)

                            Text(formatChineseDate(context.date))
                                .font(.system(size: 25, weight: .medium))
                                .foregroundColor(palette.textSecondary)
                                .padding(.leading, 4)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 8) {
                        HStack(spacing: 8) {
                            Button(action: { weatherService.cyclePresetCity() }) {
                                HStack(spacing: 7) {
                                    Image(systemName: "location.fill")
                                        .font(.system(size: 17))
                                        .foregroundColor(palette.textPrimary)
                                    Text(weatherService.weather.city)
                                        .font(.system(size: 26, weight: .semibold))
                                        .foregroundColor(palette.textPrimary)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(palette.textMuted)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(palette.glassSubtlePill))
                            }
                            .buttonStyle(.plain)

                            Button(action: { weatherService.refresh() }) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(palette.textPrimary)
                                    .frame(width: 40, height: 40)
                                    .background(Circle().fill(palette.glassSubtlePill))
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(alignment: .center, spacing: 14) {
                            Image(systemName: weatherService.weather.symbolName)
                                .symbolRenderingMode(.multicolor)
                                .font(.system(size: 66))
                                .shadow(color: .black.opacity(0.16), radius: 6, y: 2)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("\(weatherService.weather.temperature)°")
                                        .font(.system(size: 74, weight: .thin, design: .rounded))
                                        .foregroundColor(palette.textPrimary)
                                    Text(weatherService.weather.description)
                                        .font(.system(size: 26, weight: .medium))
                                        .foregroundColor(palette.textPrimary)
                                }
                                Text("体感 \(weatherService.weather.apparentTemp)° · 湿度 \(weatherService.weather.humidity)% · 风速 \(weatherService.weather.windSpeed) km/h")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                    }
                }

                Rectangle().fill(palette.dividerColor).frame(height: 1)

                // 7-Day Curve
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("7 天温度趋势", systemImage: "calendar")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(palette.textSecondary)
                        Spacer()
                        HStack(spacing: 14) {
                            HStack(spacing: 5) {
                                Circle().fill(palette.accentWarm).frame(width: 9, height: 9)
                                Text("最高温")
                            }
                            HStack(spacing: 5) {
                                Circle().fill(palette.accentCool).frame(width: 9, height: 9)
                                Text("最低温")
                            }
                        }
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(palette.textSecondary)
                    }

                    if weatherService.weather.daily.isEmpty {
                        Spacer()
                        HStack {
                            Spacer()
                            Text("正在获取每日天气...")
                                .font(.system(size: 20))
                                .foregroundColor(palette.textMuted)
                            Spacer()
                        }
                        Spacer()
                    } else {
                        AppleTempCurveView(days: weatherService.weather.daily, palette: palette)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .adaptiveGlassPanel(palette, cornerRadius: 26)

            // COMPACT POMODORO CARD
            VStack(spacing: 14) {
                HStack {
                    Label("番茄专注", systemImage: "timer")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(palette.textSecondary)
                    Spacer()
                    if pomodoro.isRunning {
                        Circle().fill(palette.accentWarm).frame(width: 9, height: 9)
                    }
                }

                HStack(spacing: 6) {
                    ApplePresetPill(title: "25m", active: pomodoro.modeLabel == "专注", palette: palette) {
                        pomodoro.selectPreset(minutes: 25, label: "专注")
                    }
                    ApplePresetPill(title: "5m", active: pomodoro.modeLabel == "短休", palette: palette) {
                        pomodoro.selectPreset(minutes: 5, label: "短休")
                    }
                    ApplePresetPill(title: "15m", active: pomodoro.modeLabel == "长休", palette: palette) {
                        pomodoro.selectPreset(minutes: 15, label: "长休")
                    }
                }

                Spacer(minLength: 2)

                ZStack {
                    Circle().stroke(Color.white.opacity(0.16), lineWidth: 13)
                    Circle()
                        .trim(from: 0, to: max(0.004, pomodoro.progress))
                        .stroke(
                            LinearGradient(
                                colors: [palette.accentWarm, Color(red: 1.0, green: 0.42, blue: 0.48)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: StrokeStyle(lineWidth: 13, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.35), value: pomodoro.progress)

                    VStack(spacing: 4) {
                        Text(pomodoro.formattedTime)
                            .font(.system(size: 56, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(palette.textPrimary)
                        Text(pomodoro.isRunning ? "进行中" : pomodoro.modeLabel)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(palette.textSecondary)
                    }
                }
                .frame(width: 215, height: 215)

                Spacer(minLength: 2)

                HStack(spacing: 10) {
                    Button(action: { pomodoro.toggle() }) {
                        HStack(spacing: 6) {
                            Image(systemName: pomodoro.isRunning ? "pause.fill" : "play.fill")
                            Text(pomodoro.isRunning ? "暂停" : "开始")
                        }
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(pomodoro.isRunning ? palette.textPrimary : palette.activePillFg)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .background(
                            Capsule().fill(pomodoro.isRunning ? palette.accentWarm.opacity(0.85) : palette.activePillBg)
                        )
                    }
                    .buttonStyle(.plain)

                    Button(action: { pomodoro.reset() }) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .frame(width: 60, height: 60)
                            .background(Circle().fill(palette.glassSubtlePill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(width: 328)
            .frame(maxHeight: .infinity)
            .adaptiveGlassPanel(palette, cornerRadius: 26)
        }
    }
}

// MARK: - 7-Day Smooth Temperature Curve

struct AppleTempCurveView: View {
    let days: [DailyForecast]
    let palette: CircadianPalette

    private func smoothPath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 { return path }
        for i in 1..<points.count {
            let p0 = points[i - 1]
            let p1 = points[i]
            let midX = (p0.x + p1.x) / 2.0
            path.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
        }
        return path
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                    VStack(spacing: 4) {
                        Text(day.dayLabel)
                            .font(.system(size: 20, weight: idx == 0 ? .bold : .medium))
                            .foregroundColor(idx == 0 ? palette.textPrimary : palette.textSecondary)
                        Image(systemName: day.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 27))
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let count = max(days.count, 1)
                let colW = w / CGFloat(count)

                let allTemps = days.flatMap { [$0.tempMax, $0.tempMin] }
                let maxT = Double(allTemps.max() ?? 30)
                let minT = Double(allTemps.min() ?? 0)
                let span = max(maxT - minT, 4.0)

                let topPad: CGFloat = 30
                let bottomPad: CGFloat = 30
                let plotH = max(h - topPad - bottomPad, 20)

                let highPts: [CGPoint] = days.enumerated().map { idx, d in
                    let x = colW * (CGFloat(idx) + 0.5)
                    let norm = (Double(d.tempMax) - minT) / span
                    let y = topPad + (1.0 - CGFloat(norm)) * plotH
                    return CGPoint(x: x, y: y)
                }
                let lowPts: [CGPoint] = days.enumerated().map { idx, d in
                    let x = colW * (CGFloat(idx) + 0.5)
                    let norm = (Double(d.tempMin) - minT) / span
                    let y = topPad + (1.0 - CGFloat(norm)) * plotH
                    return CGPoint(x: x, y: y)
                }

                ZStack {
                    Canvas { ctx, _ in
                        if highPts.count >= 2 && lowPts.count == highPts.count {
                            var band = smoothPath(points: highPts)
                            band.addLine(to: lowPts.last!)
                            let revLow = Array(lowPts.reversed())
                            for i in 1..<revLow.count {
                                let p0 = revLow[i - 1]
                                let p1 = revLow[i]
                                let midX = (p0.x + p1.x) / 2.0
                                band.addCurve(to: p1, control1: CGPoint(x: midX, y: p0.y), control2: CGPoint(x: midX, y: p1.y))
                            }
                            band.closeSubpath()
                            ctx.fill(
                                band,
                                with: .linearGradient(
                                    Gradient(colors: [palette.accentWarm.opacity(0.24), palette.accentCool.opacity(0.18)]),
                                    startPoint: CGPoint(x: 0, y: topPad),
                                    endPoint: CGPoint(x: 0, y: h - bottomPad)
                                )
                            )
                        }

                        ctx.stroke(
                            smoothPath(points: highPts),
                            with: .linearGradient(
                                Gradient(colors: [Color(red: 1.0, green: 0.84, blue: 0.36), palette.accentWarm]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: w, y: 0)
                            ),
                            style: StrokeStyle(lineWidth: 3.8, lineCap: .round, lineJoin: .round)
                        )

                        ctx.stroke(
                            smoothPath(points: lowPts),
                            with: .linearGradient(
                                Gradient(colors: [palette.accentCool, Color(red: 0.36, green: 0.72, blue: 1.0)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: w, y: 0)
                            ),
                            style: StrokeStyle(lineWidth: 3.8, lineCap: .round, lineJoin: .round)
                        )

                        for pt in highPts {
                            let r = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                            ctx.fill(Path(ellipseIn: r), with: .color(palette.accentWarm))
                            ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 2)
                        }
                        for pt in lowPts {
                            let r = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                            ctx.fill(Path(ellipseIn: r), with: .color(palette.accentCool))
                            ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 2)
                        }
                    }

                    ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                        Text("\(day.tempMax)°")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.26), radius: 4, y: 1)
                            .position(x: highPts[idx].x, y: highPts[idx].y - 20)

                        Text("\(day.tempMin)°")
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .foregroundColor(Color(red: 0.76, green: 0.94, blue: 1.0))
                            .shadow(color: .black.opacity(0.26), radius: 4, y: 1)
                            .position(x: lowPts[idx].x, y: lowPts[idx].y + 20)
                    }
                }
            }
        }
    }
}

private struct ApplePresetPill: View {
    let title: String
    let active: Bool
    let palette: CircadianPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundColor(active ? palette.activePillFg : palette.textPrimary.opacity(0.86))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Capsule()
                        .fill(active ? palette.activePillBg : palette.glassSubtlePill)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 2 Content: Apple Quick Deck

struct AppleQuickDeckContent: View {
    @ObservedObject var uiState: HubUIState
    let palette: CircadianPalette

    private func trigger(_ label: String, action: () -> Void) {
        action()
        uiState.showFeedback(label)
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 18) {
                AppleDeckTile(icon: "playpause.fill", title: "播放 / 暂停", tint: .white, palette: palette) {
                    trigger("已切换播放 / 暂停") { QuickActions.playPause() }
                }
                AppleDeckTile(icon: "forward.end.fill", title: "下一首", tint: .white, palette: palette) {
                    trigger("已切换下一首") { QuickActions.nextTrack() }
                }
                AppleDeckTile(icon: "speaker.slash.fill", title: "静音切换", tint: palette.accentCool, palette: palette) {
                    trigger("已切换静音") { QuickActions.toggleMute() }
                }
            }

            HStack(spacing: 18) {
                AppleDeckTile(icon: "circle.lefthalf.filled", title: "深浅色模式", tint: palette.accentCool, palette: palette) {
                    trigger("已切换深浅色模式") { QuickActions.toggleDarkMode() }
                }
                AppleDeckTile(icon: "camera.viewfinder", title: "区域截图", tint: palette.accentWarm, palette: palette) {
                    trigger("已启动区域截图") { QuickActions.screenshotToClipboard() }
                }
                AppleDeckTile(icon: "lock.fill", title: "锁屏熄屏", tint: palette.accentRed, palette: palette) {
                    trigger("正在锁屏...") { QuickActions.sleepDisplays() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AppleDeckTile: View {
    let icon: String
    let title: String
    let tint: Color
    let palette: CircadianPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.20))
                        .frame(width: 84, height: 84)
                    Image(systemName: icon)
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundColor(tint)
                }
                Text(title)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(palette.textPrimary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .adaptiveGlassPanel(palette, cornerRadius: 26)
        }
        .buttonStyle(.plain)
    }
}
