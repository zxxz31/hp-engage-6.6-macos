import AppKit
import SwiftUI
import Darwin

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
}

final class NonActivatingHubPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class HubAppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NonActivatingHubPanel?
    private var touchDriver: IndependentTouchDriver?
    private var layerCheckTimer: Timer?
    private var currentDisplayID: CGDirectDisplayID = 0
    private var isYieldingToOtherWindow = false
    private let topLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
    private let yieldLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    private let weatherService = WeatherService()
    private let monitor = SystemMonitor()
    private let pomodoro = PomodoroModel()
    private let brightnessSync = BrightnessSync()
    private let uiState = HubUIState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        weatherService.start()
        monitor.start()
        brightnessSync.start()
        setupPanel()
        positionOnHP66Screen()
        if let p = panel {
            let td = IndependentTouchDriver(window: p, flip180: false)
            td.start()
            self.touchDriver = td
        }

        layerCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            self?.updateLayerForForeignWindows()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    private func setupPanel() {
        let p = NonActivatingHubPanel(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 720),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = true
        p.backgroundColor = .black
        p.hasShadow = false
        p.ignoresMouseEvents = false
        // Place above macOS menu bar on the 6.6" display so the top Apple menu bar is completely hidden
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.isMovable = false

        let host = FirstMouseHostingView(rootView: ContentView(
            weatherService: weatherService,
            monitor: monitor,
            pomodoro: pomodoro,
            brightnessSync: brightnessSync,
            uiState: uiState
        ))
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 720)
        host.autoresizingMask = [.width, .height]
        p.contentView = host

        self.panel = p
    }

    @objc private func screensChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.positionOnHP66Screen()
        }
    }

    private func findHP66Screen() -> NSScreen? {
        if let named = NSScreen.screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains("HP Engage") }) {
            return named
        }
        if let ratioMatch = NSScreen.screens.first(where: { abs($0.frame.width - $0.frame.height * 2.0) < 2.0 }) {
            return ratioMatch
        }
        return nil
    }

    private func positionOnHP66Screen() {
        guard let p = panel else { return }
        if let screen = findHP66Screen() {
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                currentDisplayID = CGDirectDisplayID(num.uint32Value)
            }
            p.setFrame(screen.frame, display: true)
            p.level = isYieldingToOtherWindow ? yieldLevel : topLevel
            p.orderFrontRegardless()
            fputs("[HP66Hub] Attached to screen '\(screen.localizedName)' (id=\(currentDisplayID)) frame=\(screen.frame)\n", stderr)
        } else {
            p.orderOut(nil)
            fputs("[HP66Hub] HP Engage 6.6 screen not found yet; retrying in 2s...\n", stderr)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.positionOnHP66Screen()
            }
        }
    }

    /// If the user accidentally drags any normal app window onto the 6.6" display,
    /// immediately drop HP66Hub below normal windows so the dragged window is fully visible on top.
    /// Once the window leaves the 6.6" display, rise back above the menu bar for a clean independent screen.
    private func updateLayerForForeignWindows() {
        guard let p = panel, currentDisplayID != 0 else { return }
        let displayBounds = CGDisplayBounds(currentDisplayID)
        guard displayBounds.width > 0, displayBounds.height > 0 else { return }

        let myPID = getpid()
        let ignoredOwners: Set<String> = [
            "Window Server", "Dock", "程序坞", "SystemUIServer",
            "Control Center", "控制中心", "Notification Center", "通知中心",
            "WindowManager", "Wallpaper", "BetterDisplay", "HP66Hub"
        ]

        var hasForeignWindow = false
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for w in list {
                let layer = w[kCGWindowLayer as String] as? Int ?? -1
                if layer != 0 { continue }
                let pid = pid_t(w[kCGWindowOwnerPID as String] as? Int ?? 0)
                if pid == myPID { continue }
                let owner = w[kCGWindowOwnerName as String] as? String ?? ""
                if ignoredOwners.contains(owner) { continue }
                let alpha = w[kCGWindowAlpha as String] as? Double ?? 1.0
                if alpha <= 0.05 { continue }

                guard let bDict = w[kCGWindowBounds as String] as? [String: Any],
                      let bx = bDict["X"] as? Double,
                      let by = bDict["Y"] as? Double,
                      let bw = bDict["Width"] as? Double,
                      let bh = bDict["Height"] as? Double,
                      bw >= 60, bh >= 40 else { continue }

                let winRect = CGRect(x: bx, y: by, width: bw, height: bh)
                let inter = displayBounds.intersection(winRect)
                if !inter.isNull && inter.width >= 24 && inter.height >= 24 {
                    hasForeignWindow = true
                    break
                }
            }
        }

        if hasForeignWindow != isYieldingToOtherWindow {
            isYieldingToOtherWindow = hasForeignWindow
            if hasForeignWindow {
                p.level = yieldLevel
                fputs("[HP66Hub] Foreign window detected on 6.6\" display -> yielding layer so it stays on top\n", stderr)
            } else {
                p.level = topLevel
                p.orderFrontRegardless()
                fputs("[HP66Hub] 6.6\" display clear -> restoring clean menu-bar-free top layer\n", stderr)
            }
        }
    }
}

// Single-instance lock
private var hubLockFD: Int32 = -1
func acquireHubLock() -> Bool {
    let fd = open("/tmp/hp66hub.lock", O_CREAT | O_RDWR, 0o644)
    if fd < 0 { return true }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        return false
    }
    hubLockFD = fd
    return true
}

if !acquireHubLock() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = HubAppDelegate()
app.delegate = delegate
signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }
app.run()
