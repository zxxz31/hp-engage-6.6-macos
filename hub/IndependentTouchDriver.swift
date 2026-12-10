import Foundation
import AppKit
import IOKit
import IOKit.hid

/// Reads HP Engage 6.6" Touch (03f0:0282) directly via IOHIDManager and dispatches
/// synthetic local NSEvents straight to the HP66Hub window — NEVER warping or
/// touching the macOS system mouse cursor on the main display!
final class IndependentTouchDriver {
    private var manager: IOHIDManager?
    private weak var targetWindow: NSWindow?
    private let flip180: Bool
    private var isTouching = false
    private var lastLocalPt = NSPoint.zero
    private var reportBuf = [UInt8](repeating: 0, count: 64)
    private var eventCounter: Int = 1

    init(window: NSWindow, flip180: Bool = false) {
        self.targetWindow = window
        self.flip180 = flip180
    }

    func start() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [
            kIOHIDVendorIDKey as String: 0x03f0,
            kIOHIDProductIDKey as String: 0x0282
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context = context else { return }
            let me = Unmanaged<IndependentTouchDriver>.fromOpaque(context).takeUnretainedValue()
            me.attachDevice(device)
        }, ctx)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let kr = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if kr == kIOReturnSuccess {
            fputs("[HP66Hub-Touch] Independent HID touch active (does NOT move main cursor!)\n", stderr)
        } else {
            fputs("[HP66Hub-Touch] IOHIDManagerOpen returned 0x\(String(kr, radix: 16))\n", stderr)
        }
        self.manager = mgr
    }

    private func attachDevice(_ device: IOHIDDevice) {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        reportBuf.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            IOHIDDeviceRegisterInputReportCallback(
                device,
                base,
                buf.count,
                { context, _, _, _, reportID, report, reportLength in
                    guard let context = context else { return }
                    let me = Unmanaged<IndependentTouchDriver>.fromOpaque(context).takeUnretainedValue()
                    me.handleReport(reportID: reportID, data: report, length: reportLength)
                },
                ctx
            )
        }
        fputs("[HP66Hub-Touch] Touchscreen attached in independent mode!\n", stderr)
    }

    private func handleReport(reportID: UInt32, data: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        guard reportID == 5, length >= 14 else { return }
        guard let win = targetWindow else { return }

        let tip1 = (data[1] & 0x01) != 0
        let rawX1 = Int(data[3]) | (Int(data[4]) << 8)
        let rawY1 = Int(data[5]) | (Int(data[6]) << 8)

        var nx = min(max(Double(rawX1) / 1439.0, 0.0), 1.0)
        var ny = min(max(Double(rawY1) / 719.0, 0.0), 1.0)
        if flip180 {
            nx = 1.0 - nx
            ny = 1.0 - ny
        }

        // Convert top-left normalized touch coords to AppKit bottom-left window coords
        let frame = win.frame
        let localPt = NSPoint(
            x: nx * frame.width,
            y: (1.0 - ny) * frame.height
        )

        if tip1 {
            if !isTouching {
                isTouching = true
                lastLocalPt = localPt
                dispatchLocalMouse(.leftMouseDown, at: localPt, in: win)
            } else {
                let dist = hypot(localPt.x - lastLocalPt.x, localPt.y - lastLocalPt.y)
                if dist >= 1.5 {
                    lastLocalPt = localPt
                    dispatchLocalMouse(.leftMouseDragged, at: localPt, in: win)
                }
            }
        } else if isTouching {
            isTouching = false
            dispatchLocalMouse(.leftMouseUp, at: lastLocalPt, in: win)
        }
    }

    private func dispatchLocalMouse(_ type: NSEvent.EventType, at pt: NSPoint, in win: NSWindow) {
        eventCounter += 1
        let ts = ProcessInfo.processInfo.systemUptime
        guard let ev = NSEvent.mouseEvent(
            with: type,
            location: pt,
            modifierFlags: [],
            timestamp: ts,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: eventCounter,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0.0 : 1.0
        ) else { return }

        win.sendEvent(ev)
    }
}
