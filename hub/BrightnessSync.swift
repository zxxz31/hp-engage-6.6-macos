import Foundation
import AppKit

final class BrightnessSync: ObservableObject {
    @Published var brightness: Double = 1.0
    @Published var showHUD: Bool = false

    private let bdCLI = "/Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay"
    private let fileURL: URL
    private var pollTimer: Timer?
    private var hudHideWork: DispatchWorkItem?
    private var lastFileMTime: Date?
    private let applyQueue = DispatchQueue(label: "hp66hub.brightness.apply", qos: .userInitiated)
    private var pendingApplyWork: DispatchWorkItem?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        self.fileURL = base.appendingPathComponent("HP66Display/brightness.txt")
        loadInitial()
    }

    func start() {
        guard pollTimer == nil else { return }
        // Zero-subprocess lightweight stat poll on brightness.txt
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.checkFileChange()
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func loadInitial() {
        if let str = try? String(contentsOf: fileURL, encoding: .utf8),
           let v = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
            brightness = min(max(v, 0.05), 1.0)
            lastFileMTime = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate]) as? Date
        }
    }

    private func checkFileChange() {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
           let mtime = attrs[.modificationDate] as? Date,
           mtime != lastFileMTime {
            lastFileMTime = mtime
            if let str = try? String(contentsOf: fileURL, encoding: .utf8),
               let v = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                let clamped = min(max(v, 0.0), 1.0)
                if abs(clamped - brightness) > 0.005 {
                    brightness = clamped
                    flashHUD()
                }
            }
        }
    }

    func setBrightness(_ value: Double) {
        let clamped = min(max(value, 0.05), 1.0)
        brightness = clamped
        flashHUD()
        scheduleApplyBetterDisplayBrightness(clamped)
    }

    func stepBrightness(by delta: Double) {
        setBrightness(brightness + delta)
    }

    private func flashHUD() {
        showHUD = true
        hudHideWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.showHUD = false
        }
        hudHideWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: item)
    }

    private func scheduleApplyBetterDisplayBrightness(_ value: Double) {
        pendingApplyWork?.cancel()
        let formatted = String(format: "%.2f", value)
        let cli = bdCLI
        let item = DispatchWorkItem {
            guard FileManager.default.fileExists(atPath: cli) else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cli)
            p.arguments = ["set", "-name=HP Engage 6.6", "-softwareBrightness=\(formatted)"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
            p.waitUntilExit()
        }
        pendingApplyWork = item
        applyQueue.asyncAfter(deadline: .now() + 0.08, execute: item)
    }
}
