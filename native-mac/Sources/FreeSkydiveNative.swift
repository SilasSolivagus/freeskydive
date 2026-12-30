import AppKit
import ApplicationServices
import ImageIO
import ScreenCaptureKit

typealias JSON = [String: Any]
struct Failure: Error { let message: String; init(_ message: String) { self.message = message } }

@MainActor func emit(_ fields: JSON) {
    var object = fields
    object["ts"] = Date().timeIntervalSince1970
    do {
        var data = try JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    } catch {
        FileHandle.standardError.write(Data("Output failed: \(error)\n".utf8))
    }
}

@MainActor func monitors() -> [JSON] {
    NSScreen.screens.compactMap { screen in
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
        let b = CGDisplayBounds(id)
        return ["id": id, "x": b.minX, "y": b.minY, "width": b.width, "height": b.height,
                "isMain": id == CGMainDisplayID()]
    }
}

func number(_ input: JSON, _ key: String, _ fallback: Double? = nil) throws -> Double {
    guard let n = (input[key] == nil ? fallback : input[key] as? Double),
          n.isFinite, abs(n) <= 1_000_000 else { throw Failure("Invalid \(key)") }
    return n
}

let defaultPrivacyApps: [String] = [
    "com.1password", "com.agilebits", "com.apple.keychainaccess",
    "com.bitwarden", "org.keepassxc", "com.dashlane", "com.lastpass",
    "1password", "keychain", "bitwarden", "keepass", "dashlane", "lastpass"
]

@MainActor func frontAppInfo() -> (bundleId: String, name: String, pid: pid_t, json: JSON) {
    let app = NSWorkspace.shared.frontmostApplication
    let bundleId = app?.bundleIdentifier ?? ""
    let name = app?.localizedName ?? ""
    let pid = app?.processIdentifier ?? 0
    return (bundleId, name, pid, ["bundleId": bundleId, "name": name, "pid": pid])
}

func privacyCheck(front: (bundleId: String, name: String, pid: pid_t, json: JSON),
                  extra: [String], locked: Bool) -> (blocked: Bool, reason: String?) {
    if locked { return (true, "screen_lock") }
    let bundle = front.bundleId.lowercased()
    let name = front.name.lowercased()
    for token in (defaultPrivacyApps + extra) {
        let needle = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty && (bundle.contains(needle) || name.contains(needle)) {
            return (true, "privacy_app")
        }
    }
    return (false, nil)
}

@MainActor final class Overlay {
    private struct Item {
        let id: String
        let kind: String
        let label: String
        let window: NSWindow
        let timer: Timer?
    }
    private var items: [String: Item] = [:]
    private var seq = 0
    var active: Bool { !items.isEmpty }

    func summary() -> [JSON] {
        items.values.sorted { $0.id < $1.id }.map {
            ["id": $0.id, "kind": $0.kind, "label": $0.label]
        }
    }

    func clear(id: String? = nil) {
        if let id {
            if let item = items.removeValue(forKey: id) {
                item.timer?.invalidate()
                item.window.orderOut(nil)
            }
            return
        }
        for item in items.values {
            item.timer?.invalidate()
            item.window.orderOut(nil)
        }
        items.removeAll()
    }

    @discardableResult
    func show(_ input: JSON, point: Bool) throws -> String {
        let x = try number(input, "x")
        let y = CGDisplayBounds(CGMainDisplayID()).height - (try number(input, "y"))
        let duration = try number(input, "durationMs", 6000)
        let rect: CGRect
        if point {
            let r = try number(input, "radius", 28)
            rect = CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r)
        } else {
            let h = try number(input, "height")
            rect = CGRect(x: x, y: y-h, width: try number(input, "width"), height: h)
        }
        guard (1...16384).contains(rect.size.width), (1...16384).contains(rect.size.height),
              rect.width * rect.height < 40_000_000, duration >= 0 else { throw Failure("Invalid overlay size or duration") }
        if input["replace"] as? Bool == true { clear() }
        seq += 1
        let id = "m\(seq)"
        let labelText = String((input["label"] as? String ?? "").prefix(100))
        let badge = NSTextField(labelWithString: labelText)
        badge.font = .systemFont(ofSize: 14, weight: .semibold)
        badge.textColor = .white
        badge.alignment = .center
        badge.lineBreakMode = .byTruncatingTail
        badge.sizeToFit()
        let screen = NSScreen.screens.max { a, b in
            let i = a.frame.intersection(rect), j = b.frame.intersection(rect)
            return i.width*i.height < j.width*j.height
        }?.frame ?? rect
        let w = min(480, badge.frame.width + 24)
        let left = max(screen.minX, min(screen.maxX-w, rect.midX-w/2))
        let bottom = rect.maxY+42 <= screen.maxY ? rect.maxY+10 : rect.minY-42
        let labelRect = CGRect(x: left, y: bottom, width: w, height: 32)
        var frame = rect.insetBy(dx: -18, dy: -18)
        if !badge.stringValue.isEmpty { frame = frame.union(labelRect) }
        frame = frame.integral
        let panel = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        panel.contentView = view
        view.wantsLayer = true
        let shape = CAShapeLayer()
        shape.frame = view.bounds
        let local = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        shape.path = point ? CGPath(ellipseIn: local, transform: nil)
            : CGPath(roundedRect: local, cornerWidth: 9, cornerHeight: 9, transform: nil)
        shape.contentsScale = panel.backingScaleFactor
        shape.fillColor = NSColor.clear.cgColor
        shape.strokeColor = NSColor.systemOrange.cgColor
        shape.lineWidth = 4
        shape.shadowColor = shape.strokeColor
        shape.shadowOffset = .zero
        shape.shadowRadius = 7
        shape.shadowOpacity = 1
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.55
        pulse.duration = 0.65
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        shape.add(pulse, forKey: "pulse")
        view.layer?.addSublayer(shape)
        if !badge.stringValue.isEmpty {
            let bg = NSView(frame: labelRect.offsetBy(dx: -frame.minX, dy: -frame.minY))
            bg.wantsLayer = true
            bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.88).cgColor
            bg.layer?.cornerRadius = 9
            badge.frame = bg.bounds.insetBy(dx: 6, dy: 7)
            bg.addSubview(badge)
            view.addSubview(bg)
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        var timer: Timer?
        if duration > 0 {
            timer = Timer.scheduledTimer(withTimeInterval: duration/1000, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.clear(id: id) }
            }
        }
        items[id] = Item(id: id, kind: point ? "point" : "box", label: labelText, window: panel, timer: timer)
        return id
    }
}

typealias Element = [String: any Sendable]
func elements(pid: pid_t) async -> [Element] {
    guard pid > 0, AXIsProcessTrusted() else { return [] }
    let end = CACurrentMediaTime() + 0.22
    let interactive: Set<String> = ["AXButton", "AXTextField", "AXTextArea", "AXLink", "AXCheckBox",
        "AXRadioButton", "AXComboBox", "AXPopUpButton", "AXSlider", "AXMenuItem", "AXTab", "AXCell",
        "AXDisclosureTriangle", "AXMenuButton", "AXSwitch", "AXRow", "AXIncrementor"]
    let attributes = ["AXRole", "AXTitle", "AXDescription", "AXPosition", "AXSize"] as CFArray
    var result: [Element] = []
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.03)
    var focused: CFTypeRef?
    AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused)
    let root = focused.map { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : app } ?? app
    var queue = [(root, 0)]
    var index = 0
    while index < queue.count && result.count < 80 && CACurrentMediaTime() < end {
        let (node, depth) = queue[index]
        index += 1
        AXUIElementSetMessagingTimeout(node, 0.025)
        var values: CFArray?
        if AXUIElementCopyMultipleAttributeValues(node, attributes, [], &values) == .success,
           let a = values as? [Any], a.count == 5, let role = a[0] as? String, interactive.contains(role),
           CFGetTypeID(a[3] as CFTypeRef) == AXValueGetTypeID(), CFGetTypeID(a[4] as CFTypeRef) == AXValueGetTypeID() {
            var p = CGPoint.zero, s = CGSize.zero
            if AXValueGetValue(a[3] as! AXValue, .cgPoint, &p), AXValueGetValue(a[4] as! AXValue, .cgSize, &s),
               p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite, s.width > 0, s.height > 0 {
                let title = a[1] as? String ?? ""
                let label = title.isEmpty ? (a[2] as? String ?? "") : title
                result.append(["role": role, "label": String(label.prefix(160)), "x": p.x, "y": p.y,
                               "width": s.width, "height": s.height])
            }
        }
        guard depth < 12, queue.count < 320, CACurrentMediaTime() < end else { continue }
        var children: CFArray?
        if AXUIElementCopyAttributeValues(node, kAXChildrenAttribute as CFString, 0, min(48, 320-queue.count), &children) == .success,
           let list = children as? [AXUIElement] {
            queue.append(contentsOf: list.map { ($0, depth+1) })
        }
    }
    return result
}

enum Frame { case hash(UInt64), jpeg(Int, Int, String) }

func drawCrosshair(on image: CGImage, globalPoint: CGPoint) -> CGImage {
    let bounds = CGDisplayBounds(CGMainDisplayID())
    guard bounds.width > 0, bounds.height > 0 else { return image }
    let w = image.width, h = image.height
    let ix = (globalPoint.x - bounds.minX) * Double(w) / bounds.width
    let iyTop = (globalPoint.y - bounds.minY) * Double(h) / bounds.height
    let iy = Double(h) - iyTop
    guard ix >= 0, ix <= Double(w), iy >= 0, iy <= Double(h) else { return image }
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return image }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let arm: Double = 14
    let ring = CGRect(x: ix - 5, y: iy - 5, width: 10, height: 10)
    for (width, color) in [(4.0, CGColor(red: 1, green: 1, blue: 1, alpha: 0.95)),
                           (2.0, CGColor(red: 0.95, green: 0.12, blue: 0.12, alpha: 1.0))] {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.move(to: CGPoint(x: ix - arm, y: iy))
        ctx.addLine(to: CGPoint(x: ix + arm, y: iy))
        ctx.move(to: CGPoint(x: ix, y: iy - arm))
        ctx.addLine(to: CGPoint(x: ix, y: iy + arm))
        ctx.strokePath()
        ctx.strokeEllipse(in: ring)
    }
    return ctx.makeImage() ?? image
}

func screenshot(hash: Bool, maxWidth: Int, quality: Double, align14: Bool = true, crosshair: CGPoint? = nil) async throws -> Frame {
    guard CGPreflightScreenCaptureAccess() else { throw Failure("Screen Recording permission required") }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
        throw Failure("Main display unavailable")
    }
    // Modern ScreenCaptureKit can ignore NSWindow.sharingType. Filter our process explicitly.
    let apps = content.applications.filter { $0.processID == getpid() }
    let windows = content.windows.filter { $0.owningApplication?.processID == getpid() }
    let filter = apps.isEmpty ? SCContentFilter(display: display, excludingWindows: windows)
        : SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
    let config = SCStreamConfiguration()
    config.showsCursor = false
    var targetW = min(maxWidth, display.width)
    var targetH = max(1, display.height * targetW / display.width)
    if !hash && align14 {
        targetW = max(14, (targetW / 14) * 14)
        targetH = max(14, (targetH / 14) * 14)
    }
    config.width = targetW
    config.height = targetH
    let rawImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    if hash {
        var pixels = [UInt8](repeating: 0, count: 72)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 9, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { throw Failure("Cannot allocate hash buffer") }
            ctx.interpolationQuality = .high
            ctx.draw(rawImage, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        }
        var bits: UInt64 = 0
        for i in pixels.indices where i % 9 < 8 {
            bits = (bits << 1) | (pixels[i] > pixels[i+1] ? 1 : 0)
        }
        return .hash(bits)
    }
    let image = crosshair.map { drawCrosshair(on: rawImage, globalPoint: $0) } ?? rawImage
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
    else { throw Failure("Cannot create JPEG encoder") }
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality/100] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw Failure("JPEG encoding failed") }
    return .jpeg(image.width, image.height, data.base64EncodedString())
}

func grayBuffer(from image: CGImage) -> (width: Int, height: Int, bytes: [UInt8])? {
    let w = image.width, h = image.height
    guard w > 0, h > 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: w * h)
    let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
        guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    return ok ? (w, h, bytes) : nil
}

func detectVisualCaret(at point: CGPoint, sampleDelayMs: Int) async throws -> (detected: Bool, kind: String, changedColumns: Int) {
    guard CGPreflightScreenCaptureAccess() else { throw Failure("Screen Recording permission required") }
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
        throw Failure("Main display unavailable")
    }
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let roiW = 160.0, roiH = 80.0
    let rx = max(0, min(bounds.width - roiW, (point.x - bounds.minX) - roiW / 2))
    let ry = max(0, min(bounds.height - roiH, (point.y - bounds.minY) - roiH / 2))
    let apps = content.applications.filter { $0.processID == getpid() }
    let windows = content.windows.filter { $0.owningApplication?.processID == getpid() }
    let filter = apps.isEmpty ? SCContentFilter(display: display, excludingWindows: windows)
        : SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.sourceRect = CGRect(x: rx, y: ry, width: roiW, height: roiH)
    config.width = Int(roiW)
    config.height = Int(roiH)
    let img1 = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    try await Task.sleep(for: .milliseconds(max(50, min(800, sampleDelayMs))))
    let img2 = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    guard let g1 = grayBuffer(from: img1), let g2 = grayBuffer(from: img2),
          g1.width == g2.width, g1.height == g2.height else { return (false, "none", 0) }
    let w = g1.width, h = g1.height
    var caretCols = 0
    var activeCols = 0
    for x in 0..<w {
        var run = 0, bestRun = 0
        for y in 0..<h {
            let diff = abs(Int(g1.bytes[y * w + x]) - Int(g2.bytes[y * w + x]))
            if diff >= 22 {
                run += 1
                if run > bestRun { bestRun = run }
            } else {
                run = 0
            }
        }
        if bestRun >= 3 { activeCols += 1 }
        if bestRun >= 10 && bestRun <= 42 { caretCols += 1 }
    }
    let detected = caretCols >= 1 && caretCols <= 6 && activeCols <= 12
    return (detected, detected ? "blinked" : "none", caretCols)
}

@MainActor final class TimelineBuffer {
    struct Entry {
        let ts: Double
        let hash: UInt64
        let width: Int
        let height: Int
        let jpegBase64: String
    }
    private var entries: [Entry] = []
    private var timer: Timer?
    private var maxFrames = 5
    private var inFlight = false
    private var lastHash: UInt64?

    func clear() {
        entries.removeAll()
        lastHash = nil
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func start(intervalMs: Double, maxFrames: Int, isBlocked: @escaping @MainActor () -> Bool) {
        stop()
        self.maxFrames = max(1, min(10, maxFrames))
        let interval = max(0.2, min(5.0, intervalMs / 1000.0))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(isBlocked: isBlocked) }
        }
        tick(isBlocked: isBlocked)
    }

    private func tick(isBlocked: @escaping @MainActor () -> Bool) {
        if isBlocked() {
            clear()
            return
        }
        guard !inFlight, CGPreflightScreenCaptureAccess() else { return }
        inFlight = true
        Task { @MainActor [weak self] in
            defer { self?.inFlight = false }
            guard let self, !isBlocked() else { self?.clear(); return }
            do {
                guard case .hash(let h) = try await screenshot(hash: true, maxWidth: 144, quality: 50, align14: false) else { return }
                let diff = self.lastHash.map { (h ^ $0).nonzeroBitCount } ?? 64
                guard self.entries.isEmpty || diff >= 4 else { return }
                guard case .jpeg(let w, let hgt, let b64) = try await screenshot(hash: false, maxWidth: 960, quality: 60, align14: true) else { return }
                guard !isBlocked() else { self.clear(); return }
                self.lastHash = h
                self.entries.append(Entry(ts: Date().timeIntervalSince1970, hash: h, width: w, height: hgt, jpegBase64: b64))
                if self.entries.count > self.maxFrames {
                    self.entries.removeFirst(self.entries.count - self.maxFrames)
                }
            } catch {}
        }
    }

    func snapshot(aroundTs: Double?, limit: Int) -> [JSON] {
        let cap = max(1, min(maxFrames, limit))
        let selected: [Entry]
        if let aroundTs {
            selected = Array(entries.sorted { abs($0.ts - aroundTs) < abs($1.ts - aroundTs) }.prefix(cap))
                .sorted { $0.ts < $1.ts }
        } else {
            selected = Array(entries.suffix(cap))
        }
        return selected.map {
            ["ts": $0.ts, "width": $0.width, "height": $0.height, "jpegBase64": $0.jpegBase64]
        }
    }
}

let fingerprint: Int64 = 0x46534B44

@MainActor final class InputGuard {
    private var tap: CFMachPort?
    private var monitor: Any?
    private var anchor = CGPoint.zero
    private var threshold = 150.0
    private var armed = false
    private(set) var blocked = false

    func disarm() {
        armed = false
        if let tap { CFMachPortInvalidate(tap) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        tap = nil
        monitor = nil
    }

    func arm(_ distance: Double) throws {
        guard distance >= 0 else { throw Failure("Invalid threshold") }
        disarm()
        threshold = distance
        anchor = CGEvent(source: nil)?.location ?? .zero
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: { _, type, event, context in
                let owner = Unmanaged<InputGuard>.fromOpaque(context!).takeUnretainedValue()
                MainActor.assumeIsolated { owner.observe(type, event) }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        if let tap {
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged,
                .rightMouseDragged, .otherMouseDragged, .keyDown]) { [weak self] e in
                if let event = e.cgEvent { self?.observe(event.type, event) }
            }
            guard monitor != nil else { throw Failure("Cannot install input guard") }
        }
        armed = true
        blocked = false
    }

    private func observe(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard armed else { return }
        if event.getIntegerValueField(.eventSourceUserData) == fingerprint {
            if type != .keyDown { anchor = event.location }
            return
        }
        if type == .keyDown {
            guard event.getIntegerValueField(.keyboardEventKeycode) == 53 else { return }
        } else {
            guard hypot(event.location.x-anchor.x, event.location.y-anchor.y) > threshold else { return }
        }
        armed = false
        blocked = true
        emit(["event": "takeover", "reason": type == .keyDown ? "esc" : "mouse"])
    }

    func postedMouse(at p: CGPoint) { anchor = p }
}

let keys: [String: CGKeyCode] = [
    "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,
    "w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,
    "=":24,"9":25,"7":26,"-":27,"8":28,"0":29,"]":30,"o":31,"u":32,"[":33,"i":34,
    "p":35,"return":36,"enter":36,"l":37,"j":38,"'":39,"k":40,";":41,"\\":42,",":43,
    "/":44,"n":45,"m":46,".":47,"tab":48,"space":49,"`":50,"delete":51,"backspace":51,
    "esc":53,"escape":53,"home":115,"pageup":116,"forwarddelete":117,"end":119,"pagedown":121,
    "left":123,"right":124,"down":125,"up":126,"f1":122,"f2":120,"f3":99,"f4":118,
    "f5":96,"f6":97,"f7":98,"f8":100,"f9":101,"f10":109,"f11":103,"f12":111
]

@MainActor func act(_ input: JSON, guardState: InputGuard) async throws {
    guard !guardState.blocked else { throw Failure("Human takeover; re-arm guard before acting") }
    let action = input["action"] as? String ?? ""
    if action == "wait" {
        let ms = try number(input, "durationMs", number(input, "ms", 100))
        guard ms >= 0 else { throw Failure("Invalid duration") }
        try await Task.sleep(for: .milliseconds(ms))
        return
    }
    guard AXIsProcessTrusted() else { throw Failure("Accessibility permission required") }
    var flags: CGEventFlags = []
    for modifier in input["modifiers"] as? [String] ?? [] {
        switch modifier.lowercased() {
        case "cmd", "command": flags.insert(.maskCommand)
        case "shift": flags.insert(.maskShift)
        case "ctrl", "control": flags.insert(.maskControl)
        case "alt", "option": flags.insert(.maskAlternate)
        default: throw Failure("Unknown modifier")
        }
    }
    func post(_ event: CGEvent?) throws {
        guard let event else { throw Failure("Cannot create event") }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: fingerprint)
        event.post(tap: .cghidEventTap)
    }
    func keyPair(_ code: CGKeyCode, text: [UInt16] = []) throws {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            if !text.isEmpty { e?.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            try post(e)
        }
    }
    switch action {
    case "click", "right_click", "double_click", "move":
        let p = CGPoint(x: try number(input, "x"), y: try number(input, "y"))
        let right = action == "right_click"
        let button: CGMouseButton = right ? .right : .left
        let types: [CGEventType] = action == "move" ? [.mouseMoved] :
            (right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp])
        for count in 1...(action == "double_click" ? 2 : 1) {
            for type in types {
                let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                try post(e)
            }
        }
        guardState.postedMouse(at: p)
    case "key":
        guard let key = input["key"] as? String, let code = keys[key.lowercased()] else { throw Failure("Unknown key") }
        try keyPair(code)
    case "type":
        guard let text = input["text"] as? String else { throw Failure("Missing text") }
        var chunk: [UInt16] = []
        for scalar in text.unicodeScalars {
            if chunk.count + scalar.utf16.count > 20 {
                try keyPair(0, text: chunk)
                chunk.removeAll(keepingCapacity: true)
                try await Task.sleep(for: .milliseconds(3))
                guard !guardState.blocked else { throw Failure("Human takeover") }
            }
            chunk.append(contentsOf: scalar.utf16)
        }
        if !chunk.isEmpty { try keyPair(0, text: chunk) }
    case "scroll":
        let dy = try number(input, "deltaY", number(input, "dy", 0))
        let dx = try number(input, "deltaX", number(input, "dx", 0))
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                        wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)
        if input["x"] != nil || input["y"] != nil {
            e?.location = CGPoint(x: try number(input, "x"), y: try number(input, "y"))
        }
        try post(e)
    default: throw Failure("Unknown action")
    }
}

@MainActor final class Daemon {
    let overlay = Overlay()
    let guardState = InputGuard()
    let timeline = TimelineBuffer()
    var previous: UInt64?
    var screenLocked = false
    var extraPrivacyApps: [String] = []
    private var keyMonitor: Any?
    private var lastKeyEmit = 0.0
    private var lockObservers: [NSObjectProtocol] = []

    func startSystemMonitors() {
        let center = DistributedNotificationCenter.default()
        lockObservers.append(center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenLocked = true
                self?.timeline.clear()
                emit(["event": "privacy.state", "locked": true, "reason": "screen_lock"])
            }
        })
        lockObservers.append(center.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenLocked = false
                emit(["event": "privacy.state", "locked": false, "reason": "screen_lock"])
            }
        })
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.screenLocked else { return }
                if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == fingerprint { return }
                let now = CACurrentMediaTime()
                guard now - self.lastKeyEmit >= 0.2 else { return }
                self.lastKeyEmit = now
                emit(["event": "keyboard.activity"])
            }
        }
    }

    func shutdown() {
        guardState.disarm()
        overlay.clear()
        timeline.stop()
        timeline.clear()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for obs in lockObservers { DistributedNotificationCenter.default().removeObserver(obs) }
        lockObservers.removeAll()
    }

    func handle(_ line: String) async {
        var response: JSON = ["ok": true]
        do {
            guard let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? JSON else {
                throw Failure("Expected JSON object")
            }
            response["id"] = input["id"] ?? NSNull()
            let cmd = input["cmd"] as? String ?? ""
            switch cmd {
            case "ping": break
            case "overlay_point", "overlay_box":
                response["annotationId"] = try overlay.show(input, point: cmd == "overlay_point")
            case "overlay_clear":
                overlay.clear(id: input["annotationId"] as? String)
            case "overlay_status":
                response["active"] = overlay.active
                response["annotations"] = overlay.summary()
                response["overlaySupported"] = true
            case "arm_guard": try guardState.arm(number(input, "moveThresholdPx", 150))
            case "disarm_guard": guardState.disarm()
            case "act": try await act(input, guardState: guardState)
            case "timeline_start":
                let intervalMs = try number(input, "intervalMs", 500)
                let maxFrames = Int(try number(input, "maxFrames", 5))
                if let list = input["privacyApps"] as? [String] { extraPrivacyApps = list }
                timeline.start(intervalMs: intervalMs, maxFrames: maxFrames) { [weak self] in
                    guard let self else { return true }
                    return privacyCheck(front: frontAppInfo(), extra: self.extraPrivacyApps, locked: self.screenLocked).blocked
                }
            case "timeline_stop": timeline.stop()
            case "timeline_clear": timeline.clear()
            case "timeline_snapshot":
                let around = input["aroundTs"] as? Double
                let limit = Int(try number(input, "limit", 5))
                response["frames"] = timeline.snapshot(aroundTs: around, limit: limit)
            case "verify_caret":
                let front = frontAppInfo()
                let extra = input["privacyApps"] as? [String] ?? extraPrivacyApps
                let check = privacyCheck(front: front, extra: extra, locked: screenLocked)
                if check.blocked {
                    timeline.clear()
                    response["caretDetected"] = false
                    response["kind"] = "none"
                    response["privacyBlocked"] = true
                    response["reason"] = check.reason ?? "privacy_app"
                    response["frontApp"] = front.json
                } else {
                    let pt = CGPoint(x: try number(input, "x"), y: try number(input, "y"))
                    let delayMs = Int(try number(input, "sampleDelayMs", 280))
                    let result = try await detectVisualCaret(at: pt, sampleDelayMs: delayMs)
                    response["caretDetected"] = result.detected
                    response["kind"] = result.kind
                    response["changedColumns"] = result.changedColumns
                    response["frontApp"] = front.json
                }
            case "hash", "capture":
                let start = CACurrentMediaTime()
                let hash = cmd == "hash"
                let front = frontAppInfo()
                let extra = input["privacyApps"] as? [String] ?? extraPrivacyApps
                if let list = input["privacyApps"] as? [String] { extraPrivacyApps = list }
                let check = privacyCheck(front: front, extra: extra, locked: screenLocked)
                if check.blocked {
                    timeline.clear()
                    response["privacyBlocked"] = true
                    response["reason"] = check.reason ?? "privacy_app"
                    response["frontApp"] = front.json
                    response["ms"] = (CACurrentMediaTime()-start)*1000
                    break
                }
                let width = hash ? 144 : Int(try number(input, "maxWidth", 1280))
                let quality = try number(input, "quality", 75)
                let align14 = input["align14"] as? Bool ?? true
                var crosshair: CGPoint?
                if let ch = input["crosshair"] as? JSON, let cx = ch["x"] as? Double, let cy = ch["y"] as? Double,
                   cx.isFinite, cy.isFinite {
                    crosshair = CGPoint(x: cx, y: cy)
                }
                guard width > 0, (0...100).contains(quality) else { throw Failure("Invalid capture options") }
                let include = !hash && input["includeElements"] as? Bool == true
                let pid = include ? front.pid : 0
                async let items = elements(pid: pid)
                switch try await screenshot(hash: hash, maxWidth: width, quality: quality, align14: align14, crosshair: crosshair) {
                case .hash(let value):
                    response["hash"] = String(format: "%016llx", value)
                    response["hammingDiff"] = (value ^ (previous ?? value)).nonzeroBitCount
                    previous = value
                case .jpeg(let w, let h, let base64):
                    response["width"] = w
                    response["height"] = h
                    response["jpegBase64"] = base64
                    response["elements"] = await items
                    response["monitors"] = monitors()
                    response["frontApp"] = front.json
                    response["privacyBlocked"] = false
                }
                response["ms"] = (CACurrentMediaTime()-start)*1000
            default: throw Failure("Unknown command")
            }
        } catch {
            response["ok"] = false
            response["error"] = (error as? Failure)?.message ?? error.localizedDescription
        }
        emit(response)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let daemon = Daemon()
let (lines, writer) = AsyncStream<String>.makeStream()
DispatchQueue.global(qos: .userInitiated).async {
    while let line = readLine() { writer.yield(line) }
    writer.finish()
}
DispatchQueue.main.async {
    daemon.startSystemMonitors()
    emit(["event": "ready", "platform": "darwin", "monitors": monitors(), "overlaySupported": true,
          "permissions": ["accessibility": AXIsProcessTrusted(), "screenRecording": CGPreflightScreenCaptureAccess()]])
    Task { @MainActor in
        for await line in lines { await daemon.handle(line) }
        daemon.shutdown()
        exit(0)
    }
}
app.run()
