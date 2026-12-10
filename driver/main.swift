import Foundation
import AppKit
import Accelerate
import CoreGraphics
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import ScreenCaptureKit

@discardableResult
func runShell(_ path: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = Pipe()
    do {
        try p.run()
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    } catch {
        return ""
    }
}

func ensureBetterDisplayVirtualScreen() -> CGDirectDisplayID {
    let bd = "/Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay"
    guard FileManager.default.fileExists(atPath: bd) else { return 0 }

    let pgrep = runShell("/usr/bin/pgrep", ["-x", "BetterDisplay"])
    if pgrep.isEmpty {
        fputs("[HP66] Launching BetterDisplay...\n", stderr)
        runShell("/usr/bin/open", ["-g", "-a", "BetterDisplay"])
        Thread.sleep(forTimeInterval: 3.0)
    }

    _ = runShell(bd, ["set", "-name=HP Engage 6.6", "-connected=on"])
    let idStr = runShell(bd, ["get", "-name=HP Engage 6.6", "-displayID"])
    if let did = UInt32(idStr), did != 0 {
        return did
    }
    return 0
}

// MARK: - Persistent Brightness Storage

func brightnessFileURL() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
    let dir = base.appendingPathComponent("HP66Display", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("brightness.txt")
}

func loadSavedBrightness() -> Double {
    let url = brightnessFileURL()
    if let content = try? String(contentsOf: url, encoding: .utf8),
       let val = Double(content.trimmingCharacters(in: .whitespacesAndNewlines)) {
        return min(max(val, 0.0), 1.0)
    }
    if UserDefaults.standard.object(forKey: "hp66.brightness") != nil {
        return min(max(UserDefaults.standard.double(forKey: "hp66.brightness"), 0.0), 1.0)
    }
    return 1.0
}

func saveBrightness(_ value: Double) {
    let clamped = min(max(value, 0.0), 1.0)
    let url = brightnessFileURL()
    try? String(format: "%.6f", clamped).write(to: url, atomically: true, encoding: .utf8)
    UserDefaults.standard.set(clamped, forKey: "hp66.brightness")
}

// MARK: - Main Display Sleep Check

func isMainDisplayAsleep(virtualDisplayID: CGDirectDisplayID) -> Bool {
    let mainID = CGMainDisplayID()
    if mainID != 0 && mainID != virtualDisplayID {
        return CGDisplayIsAsleep(mainID) != 0
    }
    // Fallback: check all online displays except the virtual display
    var count: UInt32 = 0
    var displays = [CGDirectDisplayID](repeating: 0, count: 16)
    if CGGetOnlineDisplayList(16, &displays, &count) == .success {
        let others = displays.prefix(Int(count)).filter { $0 != virtualDisplayID }
        if !others.isEmpty {
            return others.allSatisfy { CGDisplayIsAsleep($0) != 0 }
        }
    }
    return false
}

// MARK: - Frame Streamer

final class FrameStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    private var usbCtx: OpaquePointer?
    private let rotateDeg: Int32
    private let useRaw: Bool
    private let jpegQuality: Double
    private let usbQueue = DispatchQueue(label: "hp66.usb.send", qos: .userInteractive)
    private let busyLock = NSLock()
    private var isSending = false
    private var frameCount: UInt64 = 0
    private var consecutiveFailures = 0

    private let panelW = 720
    private let panelH = 1440
    private let rotStride = 720 * 4
    private let rotBuf: UnsafeMutableRawPointer
    private let workStride = 1440 * 4
    private let workBuf: UnsafeMutableRawPointer
    private let lastFrameBuf: UnsafeMutableRawPointer
    private var hasLastFrame = false
    private var lastFrameW = 1440
    private var lastFrameH = 720

    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let jpegOptions: CFDictionary

    // State synchronized via stateLock
    private let stateLock = NSLock()
    private var _brightness: Double = 1.0
    private var _displayAsleep: Bool = false
    private var brightnessLUT: [UInt8] = Array(0...255)
    private let identityLUT: [UInt8] = Array(0...255)
    private var panelPowerOn = true
    private var osdHideDeadline: CFAbsoluteTime = 0
    private var osdHideTimer: DispatchWorkItem?

    var onStreamStopped: ((Error) -> Void)?

    var brightness: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _brightness
    }

    var isDisplayAsleep: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _displayAsleep
    }

    init(usbCtx: OpaquePointer, rotateDeg: Int32, useRaw: Bool, jpegQuality: Double, initialBrightness: Double, startAsleep: Bool) {
        self.usbCtx = usbCtx
        self.rotateDeg = rotateDeg
        self.useRaw = useRaw
        self.jpegQuality = jpegQuality
        self.rotBuf = UnsafeMutableRawPointer.allocate(byteCount: 720 * 1440 * 4, alignment: 64)
        self.workBuf = UnsafeMutableRawPointer.allocate(byteCount: 1440 * 720 * 4, alignment: 64)
        self.lastFrameBuf = UnsafeMutableRawPointer.allocate(byteCount: 1440 * 720 * 4, alignment: 64)
        self.jpegOptions = [
            kCGImageDestinationLossyCompressionQuality: jpegQuality
        ] as CFDictionary
        super.init()
        let clamped = min(max(initialBrightness, 0.0), 1.0)
        self._brightness = clamped
        self._displayAsleep = startAsleep
        self.rebuildLUT(clamped)
        if startAsleep || clamped <= 0.001 {
            _ = t6_set_power(usbCtx, false)
            self.panelPowerOn = false
        }
    }

    deinit {
        rotBuf.deallocate()
        workBuf.deallocate()
        lastFrameBuf.deallocate()
    }

    private func rebuildLUT(_ value: Double) {
        let clamped = min(max(value, 0.0), 1.0)
        var table = [UInt8](repeating: 0, count: 256)
        for i in 0..<256 {
            table[i] = UInt8(clamping: Int(round(Double(i) * clamped)))
        }
        self.brightnessLUT = table
    }

    func setDisplayAsleep(_ asleep: Bool) {
        stateLock.lock()
        let changed = (_displayAsleep != asleep)
        _displayAsleep = asleep
        if asleep {
            osdHideDeadline = 0
        }
        stateLock.unlock()

        if !changed && (asleep ? !panelPowerOn : panelPowerOn) {
            return
        }

        usbQueue.async { [weak self] in
            guard let self = self else { return }
            guard let ctx = self.usbCtx else { return }
            if asleep {
                if self.panelPowerOn {
                    _ = t6_set_power(ctx, false)
                    self.panelPowerOn = false
                }
                fputs("[HP66] Main display asleep -> HP 6.6 panel powered OFF\n", stderr)
            } else {
                self.stateLock.lock()
                let br = self._brightness
                self.stateLock.unlock()
                if br > 0.001 {
                    if !self.panelPowerOn {
                        _ = t6_set_power(ctx, true)
                        self.panelPowerOn = true
                    }
                    fputs("[HP66] Main display awake -> HP 6.6 panel powered ON (brightness=\(Int(round(br * 100)))%)\n", stderr)
                    if self.hasLastFrame {
                        self.processAndSend(
                            srcAddr: self.lastFrameBuf,
                            width: self.lastFrameW,
                            height: self.lastFrameH,
                            stride: self.workStride,
                            updateCache: false
                        )
                    }
                }
            }
        }
    }

    func setBrightness(_ value: Double, showOSD: Bool) {
        let clamped = min(max(value, 0.0), 1.0)
        stateLock.lock()
        _brightness = clamped
        rebuildLUT(clamped)
        if showOSD {
            osdHideDeadline = CFAbsoluteTimeGetCurrent() + 1.4
        }
        stateLock.unlock()

        saveBrightness(clamped)

        if showOSD {
            osdHideTimer?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                self.osdHideDeadline = 0
                self.stateLock.unlock()
                self.redrawCachedFrame()
            }
            osdHideTimer = item
            usbQueue.asyncAfter(deadline: .now() + 1.45, execute: item)
        }

        redrawCachedFrame()
    }

    private func redrawCachedFrame() {
        usbQueue.async { [weak self] in
            guard let self = self else { return }
            self.processAndSend(
                srcAddr: self.hasLastFrame ? self.lastFrameBuf : nil,
                width: self.lastFrameW,
                height: self.lastFrameH,
                stride: self.workStride,
                updateCache: false
            )
        }
    }

    private func drawBrightnessOSD(into buffer: UnsafeMutableRawPointer, width: Int, height: Int, stride: Int, level: Double) {
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let cgCtx = CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else { return }

        let cardW: CGFloat = 340
        let cardH: CGFloat = 68
        let cardX: CGFloat = (CGFloat(width) - cardW) / 2.0
        let cardY: CGFloat = 44
        let cardRect = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 16, cornerHeight: 16, transform: nil)

        cgCtx.saveGState()

        cgCtx.setFillColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 0.86)
        cgCtx.addPath(cardPath)
        cgCtx.fillPath()

        cgCtx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22)
        cgCtx.setLineWidth(1.5)
        cgCtx.addPath(cardPath)
        cgCtx.strokePath()

        // Sun icon
        let sunCx = cardX + 34
        let sunCy = cardY + cardH / 2.0
        cgCtx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95)
        cgCtx.fillEllipse(in: CGRect(x: sunCx - 6.5, y: sunCy - 6.5, width: 13, height: 13))
        cgCtx.setStrokeColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95)
        cgCtx.setLineWidth(2.2)
        cgCtx.setLineCap(.round)
        for i in 0..<8 {
            let angle = CGFloat(i) * (.pi / 4.0)
            let r1: CGFloat = 10.0
            let r2: CGFloat = 14.0
            cgCtx.move(to: CGPoint(x: sunCx + cos(angle) * r1, y: sunCy + sin(angle) * r1))
            cgCtx.addLine(to: CGPoint(x: sunCx + cos(angle) * r2, y: sunCy + sin(angle) * r2))
        }
        cgCtx.strokePath()

        // 16-segment bar
        let segCount = 16
        let filledSegs = Int(round(level * Double(segCount)))
        let barStartX = cardX + 64
        let barW: CGFloat = 216
        let gap: CGFloat = 3.5
        let segW = (barW - gap * CGFloat(segCount - 1)) / CGFloat(segCount)
        let segH: CGFloat = 14
        let segY = cardY + (cardH - segH) / 2.0

        for i in 0..<segCount {
            let sx = barStartX + CGFloat(i) * (segW + gap)
            let segRect = CGRect(x: sx, y: segY, width: segW, height: segH)
            let segPath = CGPath(roundedRect: segRect, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
            if i < filledSegs {
                cgCtx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95)
            } else {
                cgCtx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22)
            }
            cgCtx.addPath(segPath)
            cgCtx.fillPath()
        }

        // Percentage text
        let pctStr = "\(Int(round(level * 100.0)))%"
        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: cgCtx, flipped: false)
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor(white: 1.0, alpha: 0.95)
        ]
        let attrStr = NSAttributedString(string: pctStr, attributes: attrs)
        let strSize = attrStr.size()
        let strX = cardX + cardW - 14 - strSize.width
        let strY = cardY + (cardH - strSize.height) / 2.0
        attrStr.draw(at: NSPoint(x: strX, y: strY))
        NSGraphicsContext.restoreGraphicsState()

        cgCtx.restoreGState()
    }

    private func encodeRotatedJPEG(bgra: UnsafeMutableRawPointer, srcW: Int, srcH: Int, srcStride: Int) -> Data? {
        var srcImg = vImage_Buffer(
            data: bgra,
            height: vImagePixelCount(srcH),
            width: vImagePixelCount(srcW),
            rowBytes: srcStride
        )
        var dstImg = vImage_Buffer(
            data: rotBuf,
            height: vImagePixelCount(panelH),
            width: vImagePixelCount(panelW),
            rowBytes: rotStride
        )

        var backColor: [UInt8] = [0, 0, 0, 255]
        let rotConstant: UInt8 = (rotateDeg == 270) ? 1 : 3
        vImageRotate90_ARGB8888(&srcImg, &dstImg, rotConstant, &backColor, vImage_Flags(kvImageNoFlags))

        guard let provider = CGDataProvider(
            dataInfo: nil,
            data: rotBuf,
            size: panelH * rotStride,
            releaseData: { _, _, _ in }
        ) else { return nil }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let cgImage = CGImage(
            width: panelW,
            height: panelH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: rotStride,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ) else { return nil }

        let outData = NSMutableData(capacity: 256 * 1024)!
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, jpegOptions)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    private func processAndSend(srcAddr: UnsafeMutableRawPointer?, width: Int, height: Int, stride: Int, updateCache: Bool) {
        stateLock.lock()
        let asleep = _displayAsleep
        let curBrightness = _brightness
        let curLUT = brightnessLUT
        let showOSD = CFAbsoluteTimeGetCurrent() < osdHideDeadline
        stateLock.unlock()

        if asleep {
            if let ctx = self.usbCtx, panelPowerOn {
                _ = t6_set_power(ctx, false)
                panelPowerOn = false
            }
            return
        }

        if self.usbCtx == nil {
            self.usbCtx = t6_open()
            if self.usbCtx == nil {
                Thread.sleep(forTimeInterval: 1.0)
                return
            }
            self.panelPowerOn = true
            fputs("[HP66] Reconnected USB display!\n", stderr)
        }

        guard let ctx = self.usbCtx else { return }

        if updateCache, let src = srcAddr, width == 1440, height == 720 {
            if stride == workStride {
                memcpy(lastFrameBuf, src, height * workStride)
            } else {
                for row in 0..<height {
                    memcpy(lastFrameBuf.advanced(by: row * workStride), src.advanced(by: row * stride), workStride)
                }
            }
            lastFrameW = width
            lastFrameH = height
            hasLastFrame = true
        }

        // 0% brightness -> hardware power OFF
        if curBrightness <= 0.001 {
            if panelPowerOn {
                _ = t6_set_power(ctx, false)
                panelPowerOn = false
            }
            return
        } else if !panelPowerOn {
            _ = t6_set_power(ctx, true)
            panelPowerOn = true
        }

        guard let rawSrc = srcAddr else { return }

        let t0 = CFAbsoluteTimeGetCurrent()

        var sendPtr = rawSrc
        var sendStride = stride
        let needsDim = curBrightness < 0.999

        if (needsDim || showOSD) && width == 1440 && height == 720 {
            if needsDim {
                var srcBuf = vImage_Buffer(
                    data: rawSrc,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: stride
                )
                var dstBuf = vImage_Buffer(
                    data: workBuf,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: workStride
                )
                // BGRA in little-endian memory: byte0=B, byte1=G, byte2=R, byte3=A
                _ = curLUT.withUnsafeBufferPointer { lutPtr in
                    identityLUT.withUnsafeBufferPointer { idPtr in
                        vImageTableLookUp_ARGB8888(
                            &srcBuf,
                            &dstBuf,
                            lutPtr.baseAddress,
                            lutPtr.baseAddress,
                            lutPtr.baseAddress,
                            idPtr.baseAddress,
                            vImage_Flags(kvImageNoFlags)
                        )
                    }
                }
            } else {
                if stride == workStride {
                    memcpy(workBuf, rawSrc, height * workStride)
                } else {
                    for row in 0..<height {
                        memcpy(workBuf.advanced(by: row * workStride), rawSrc.advanced(by: row * stride), workStride)
                    }
                }
            }

            if showOSD {
                drawBrightnessOSD(into: workBuf, width: width, height: height, stride: workStride, level: curBrightness)
            }

            sendPtr = workBuf
            sendStride = workStride
        }

        let ok: Bool
        var payloadBytes = 0
        let tEncDone: CFAbsoluteTime

        if self.useRaw {
            tEncDone = t0
            payloadBytes = 720 * 1440 * 3
            ok = t6_send_bgra_frame(
                ctx,
                sendPtr.assumingMemoryBound(to: UInt8.self),
                Int32(width),
                Int32(height),
                Int32(sendStride),
                self.rotateDeg
            )
        } else {
            guard let jpg = self.encodeRotatedJPEG(bgra: sendPtr, srcW: width, srcH: height, srcStride: sendStride) else {
                return
            }
            tEncDone = CFAbsoluteTimeGetCurrent()
            payloadBytes = jpg.count
            ok = jpg.withUnsafeBytes { rawBuf in
                guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                return t6_send_jpeg_frame(ctx, ptr, rawBuf.count)
            }
        }

        let tDone = CFAbsoluteTimeGetCurrent()

        if ok {
            self.consecutiveFailures = 0
            self.frameCount += 1
            if self.frameCount <= 3 || self.frameCount % 300 == 0 {
                let encMs = (tEncDone - t0) * 1000.0
                let usbMs = (tDone - tEncDone) * 1000.0
                let totalMs = (tDone - t0) * 1000.0
                let mode = self.useRaw ? "RAW" : "JPEG"
                let fps = totalMs > 0 ? min(60.0, 1000.0 / totalMs) : 60.0
                fputs("[HP66] Frame #\(self.frameCount) (\(mode) \(payloadBytes / 1024) KB, br=\(Int(round(curBrightness * 100)))%): enc=\(String(format: "%.1f", encMs))ms usb=\(String(format: "%.1f", usbMs))ms total=\(String(format: "%.1f", totalMs))ms (~\(String(format: "%.0f", fps)) fps max)\n", stderr)
            }
        } else {
            self.consecutiveFailures += 1
            if self.consecutiveFailures >= 3 {
                fputs("[HP66] USB write failed, reopening device...\n", stderr)
                t6_close(ctx)
                self.usbCtx = nil
                self.consecutiveFailures = 0
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        busyLock.lock()
        if isSending {
            busyLock.unlock()
            return
        }
        isSending = true
        busyLock.unlock()

        usbQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.busyLock.lock()
                self.isSending = false
                self.busyLock.unlock()
            }

            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

            guard let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)

            self.processAndSend(srcAddr: baseAddr, width: width, height: height, stride: stride, updateCache: true)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamStopped?(error)
    }
}

// MARK: - Display & Sleep Coordinator

final class DisplayCoordinator {
    private let streamer: FrameStreamer
    private let rotateDeg: Int32
    private let useRaw: Bool
    private let jpegQuality: Double
    private let touchFlip: Bool
    private let enableTouch: Bool
    private var requestedDisplayID: CGDirectDisplayID
    private var currentDisplayID: CGDirectDisplayID = 0

    private var activeStream: SCStream?
    private var touchDriver: TouchDriver?
    private var brightnessController: BrightnessController?
    private var sleepPollTimer: Timer?
    private var isSleeping = false
    private var isStartingStream = false

    init(streamer: FrameStreamer, rotateDeg: Int32, useRaw: Bool, jpegQuality: Double, touchFlip: Bool, enableTouch: Bool, requestedDisplayID: CGDirectDisplayID) {
        self.streamer = streamer
        self.rotateDeg = rotateDeg
        self.useRaw = useRaw
        self.jpegQuality = jpegQuality
        self.touchFlip = touchFlip
        self.enableTouch = enableTouch
        self.requestedDisplayID = requestedDisplayID

        self.streamer.onStreamStopped = { [weak self] error in
            DispatchQueue.main.async {
                self?.handleStreamStopped(error: error)
            }
        }
    }

    func start() {
        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleSleep(reason: "screensDidSleep")
        }
        wsnc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleSleep(reason: "willSleep")
        }
        wsnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleWake(reason: "screensDidWake")
        }
        wsnc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleWake(reason: "didWake")
        }

        // Low-overhead 1s fallback poll for CGDisplayIsAsleep in case a sleep notification is missed
        sleepPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let mainAsleep = isMainDisplayAsleep(virtualDisplayID: self.currentDisplayID)
            if mainAsleep && !self.isSleeping {
                self.handleSleep(reason: "CGDisplayIsAsleep")
            } else if !mainAsleep && self.isSleeping {
                self.handleWake(reason: "CGDisplayAwake")
            }
        }

        if isMainDisplayAsleep(virtualDisplayID: requestedDisplayID) {
            isSleeping = true
            streamer.setDisplayAsleep(true)
            fputs("[HP66] Started while main display is asleep; keeping HP 6.6 panel OFF until wake.\n", stderr)
        } else {
            startCaptureLoop()
        }
    }

    private func handleSleep(reason: String) {
        if isSleeping { return }
        isSleeping = true
        fputs("[HP66] Sleep event (\(reason)): powering OFF HP 6.6 panel and pausing capture.\n", stderr)
        streamer.setDisplayAsleep(true)
        if let stream = activeStream {
            activeStream = nil
            Task {
                try? await stream.stopCapture()
            }
        }
    }

    private func handleWake(reason: String) {
        if !isSleeping && activeStream != nil { return }
        isSleeping = false
        fputs("[HP66] Wake event (\(reason)): powering ON HP 6.6 panel and resuming capture.\n", stderr)
        streamer.setDisplayAsleep(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, !self.isSleeping else { return }
            self.startCaptureLoop()
        }
    }

    private func handleStreamStopped(error: Error) {
        activeStream = nil
        if isSleeping || isMainDisplayAsleep(virtualDisplayID: currentDisplayID) {
            isSleeping = true
            streamer.setDisplayAsleep(true)
            fputs("[HP66] SCStream stopped during display sleep; keeping panel OFF until wake.\n", stderr)
            return
        }
        fputs("[HP66] SCStream stopped with error: \(error). Retrying capture in 2s...\n", stderr)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self, !self.isSleeping else { return }
            self.startCaptureLoop()
        }
    }

    private func startCaptureLoop() {
        if isStartingStream || isSleeping { return }
        isStartingStream = true

        Task {
            defer {
                DispatchQueue.main.async {
                    self.isStartingStream = false
                }
            }
            do {
                if !CGPreflightScreenCaptureAccess() {
                    fputs("[HP66] Waiting for Screen Recording permission (silent poll, no repeated prompts)...\n", stderr)
                    while !CGPreflightScreenCaptureAccess() {
                        try await Task.sleep(nanoseconds: 3_000_000_000)
                    }
                    fputs("[HP66] Screen Recording permission granted!\n", stderr)
                }

                var target: SCDisplay? = nil
                for attempt in 1...30 {
                    if self.isSleeping || isMainDisplayAsleep(virtualDisplayID: self.currentDisplayID) {
                        DispatchQueue.main.async {
                            self.handleSleep(reason: "asleep-during-start")
                        }
                        return
                    }
                    if self.requestedDisplayID == 0 {
                        let bdID = ensureBetterDisplayVirtualScreen()
                        if bdID != 0 {
                            self.requestedDisplayID = bdID
                        }
                    }
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                    if self.requestedDisplayID != 0,
                       let match = content.displays.first(where: { $0.displayID == self.requestedDisplayID }) {
                        target = match
                        break
                    }
                    if let match = content.displays.first(where: { $0.width == $0.height * 2 }) {
                        target = match
                        break
                    }
                    if content.displays.count == 1, let sole = content.displays.first {
                        target = sole
                        break
                    }
                    fputs("[HP66] Waiting for virtual display (attempt \(attempt))...\n", stderr)
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }

                guard let scDisplay = target else {
                    fputs("[HP66] Could not find target display. Exiting for restart.\n", stderr)
                    exit(1)
                }

                let targetDisplayID = scDisplay.displayID
                let curBrPct = Int(round(self.streamer.brightness * 100))
                fputs("[HP66] Capturing display \(targetDisplayID) (\(scDisplay.width)x\(scDisplay.height)) -> 1440x720 @ 60Hz (\(self.useRaw ? "RAW" : "HW-JPEG q=\(self.jpegQuality)"), rotate=\(self.rotateDeg)°, brightness=\(curBrPct)%)\n", stderr)

                DispatchQueue.main.async {
                    self.currentDisplayID = targetDisplayID
                    if self.enableTouch {
                        if let td = self.touchDriver {
                            td.updateDisplayID(targetDisplayID)
                        } else {
                            let td = TouchDriver(displayID: targetDisplayID, flip180: self.touchFlip)
                            td.start()
                            self.touchDriver = td
                        }
                    }

                    if let bc = self.brightnessController {
                        bc.updateDisplayID(targetDisplayID)
                    } else {
                        let bc = BrightnessController(displayID: targetDisplayID) { [weak self] delta in
                            guard let self = self else { return }
                            let nextVal = min(max(self.streamer.brightness + delta, 0.0), 1.0)
                            self.streamer.setBrightness(nextVal, showOSD: true)
                        }
                        bc.start()
                        self.brightnessController = bc
                    }
                }

                let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 1440
                config.height = 720
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                config.queueDepth = 3
                config.showsCursor = true

                let stream = SCStream(filter: filter, configuration: config, delegate: self.streamer)
                try stream.addStreamOutput(self.streamer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "hp66.capture"))
                try await stream.startCapture()
                DispatchQueue.main.async {
                    self.activeStream = stream
                }
                fputs("[HP66] Live 60Hz display + touch + brightness control + sleep sync active!\n", stderr)
            } catch {
                fputs("[HP66] Error: \(error)\n", stderr)
                let nsErr = error as NSError
                if nsErr.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && nsErr.code == -3801 {
                    // Missing screen recording permission; exit so LaunchAgent retries after user grants
                    exit(1)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    guard let self = self, !self.isSleeping else { return }
                    self.startCaptureLoop()
                }
            }
        }
    }
}

// MARK: - Single Instance Lock

private var singleInstanceLockFD: Int32 = -1

func acquireSingleInstanceLock() -> Bool {
    let lockPath = "/tmp/hp66display.lock"
    let fd = open(lockPath, O_CREAT | O_RDWR, 0o644)
    if fd < 0 { return true }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        close(fd)
        return false
    }
    singleInstanceLockFD = fd
    return true
}

// MARK: - Entry Point

if !acquireSingleInstanceLock() {
    fputs("[HP66] Another instance is already running. Exiting.\n", stderr)
    exit(0)
}

var rotateDeg: Int32 = 90
var requestedDisplayID: CGDirectDisplayID = 0
var touchFlip = false
var enableTouch = true
var useRaw = false
var jpegQuality = 0.88
var initialBrightness = loadSavedBrightness()

let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--rotate"), idx + 1 < args.count, let val = Int32(args[idx + 1]) {
    rotateDeg = val
}
if let idx = args.firstIndex(of: "--display-id"), idx + 1 < args.count, let val = UInt32(args[idx + 1]) {
    requestedDisplayID = val
}
if let idx = args.firstIndex(of: "--quality"), idx + 1 < args.count, let val = Double(args[idx + 1]) {
    jpegQuality = min(max(val, 0.3), 0.98)
}
if let idx = args.firstIndex(of: "--brightness"), idx + 1 < args.count, let val = Double(args[idx + 1]) {
    initialBrightness = min(max(val, 0.0), 1.0)
    saveBrightness(initialBrightness)
}
if args.contains("--touch-flip") {
    touchFlip = true
}
if args.contains("--no-touch") {
    enableTouch = false
}
if args.contains("--raw") {
    useRaw = true
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

var usbCtx: OpaquePointer? = nil
while usbCtx == nil {
    usbCtx = t6_open()
    if usbCtx == nil {
        fputs("[HP66] Waiting for HP Engage 6.6 USB display (03f0:0182)...\n", stderr)
        Thread.sleep(forTimeInterval: 2.0)
    }
}

let startAsleep = isMainDisplayAsleep(virtualDisplayID: requestedDisplayID)
let streamer = FrameStreamer(
    usbCtx: usbCtx!,
    rotateDeg: rotateDeg,
    useRaw: useRaw,
    jpegQuality: jpegQuality,
    initialBrightness: initialBrightness,
    startAsleep: startAsleep
)

let coordinator = DisplayCoordinator(
    streamer: streamer,
    rotateDeg: rotateDeg,
    useRaw: useRaw,
    jpegQuality: jpegQuality,
    touchFlip: touchFlip,
    enableTouch: enableTouch,
    requestedDisplayID: requestedDisplayID
)
coordinator.start()

signal(SIGINT) { _ in exit(0) }
signal(SIGTERM) { _ in exit(0) }

app.run()
