import Foundation
import AppKit
import CoreGraphics

final class BrightnessController {
    private var targetDisplayID: CGDirectDisplayID
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var retryTimer: Timer?
    private let step: Double = 1.0 / 16.0
    private let fineStep: Double = 1.0 / 64.0
    private let onAdjust: (Double) -> Void

    private static let keyTypeBrightnessUp: Int = 2
    private static let keyTypeBrightnessDown: Int = 3
    private static let nxSysDefinedRaw: UInt32 = 14

    init(displayID: CGDirectDisplayID, onAdjust: @escaping (Double) -> Void) {
        self.targetDisplayID = displayID
        self.onAdjust = onAdjust
    }

    func updateDisplayID(_ id: CGDirectDisplayID) {
        self.targetDisplayID = id
    }

    deinit {
        stop()
    }

    func start() {
        if tryInstallTap() {
            return
        }
        fputs("[HP66-Brightness] Waiting for Accessibility permission to enable keyboard brightness control (retrying every 3s)...\n", stderr)
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.tryInstallTap() {
                self.retryTimer?.invalidate()
                self.retryTimer = nil
            }
        }
    }

    private func tryInstallTap() -> Bool {
        if eventTap != nil { return true }

        let mask = CGEventMask(1 << Self.nxSysDefinedRaw)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let me = Unmanaged<BrightnessController>.fromOpaque(refcon).takeUnretainedValue()
                return me.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        self.eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        fputs("[HP66-Brightness] Cursor-aware brightness key interception active (display \(targetDisplayID))\n", stderr)
        return true
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func isCursorOnTargetDisplay() -> Bool {
        let bounds = CGDisplayBounds(targetDisplayID)
        guard bounds.width > 0 && bounds.height > 0 else { return false }
        guard let loc = CGEvent(source: nil)?.location else { return false }
        return bounds.contains(loc)
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == Self.nxSysDefinedRaw else {
            return Unmanaged.passUnretained(event)
        }

        guard let nsEvent = NSEvent(cgEvent: event),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }

        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF0000) >> 16
        guard keyCode == Self.keyTypeBrightnessUp || keyCode == Self.keyTypeBrightnessDown else {
            return Unmanaged.passUnretained(event)
        }

        // Only intercept when cursor is inside the HP Engage 6.6 display
        guard isCursorOnTargetDisplay() else {
            return Unmanaged.passUnretained(event)
        }

        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)

        if isKeyDown {
            let mods = nsEvent.modifierFlags
            let isFine = mods.contains(.shift) && mods.contains(.option)
            let delta = (isFine ? fineStep : step) * (keyCode == Self.keyTypeBrightnessUp ? 1.0 : -1.0)
            DispatchQueue.main.async { [weak self] in
                self?.onAdjust(delta)
            }
        }

        // Consume both keyDown and keyUp so macOS does NOT change the main display brightness
        return nil
    }
}
