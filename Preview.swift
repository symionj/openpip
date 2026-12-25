import AppKit
import AVFoundation

// ScreenCaptureKit can pad the right and bottom of a frame after a resize.
// These rectangles use a top-left origin, measured as fractions of the image.
struct CapturedWindow: Equatable {
    let content: CGRect
    let size: CGSize
}

// A .complete stream sample can repeat exactly the same pixels, including a
// blank browser video. Check only the selected picture, at the monitor's slow
// cadence and only off the current desktop. A still page is also legitimate.
struct PictureActivity {
    private var previous: UInt64?
    private var changedAt: TimeInterval = 0
    private(set) var observedChange = false

    func recentlyChanged(at now: TimeInterval) -> Bool {
        observedChange && now - changedAt < 3
    }

    mutating func unchanged(_ value: UInt64?, at now: TimeInterval) -> Bool {
        // A temporary gap invalidates input, but keep the last fingerprint
        // so the first genuinely different picture can resume it.
        guard let value else { observedChange = false; return false }
        if previous != value {
            observedChange = previous != nil
            previous = value
            changedAt = now
        }
        return now - changedAt >= 3
    }

    static func sample(_ buffer: CVPixelBuffer, video: CGRect, viewport: CGSize) -> UInt64? {
        // AVFoundation often presents a two-plane 420v buffer even for a BGRA source.
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                     format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard (planar && CVPixelBufferGetPlaneCount(buffer) == 2) || format == kCVPixelFormatType_32BGRA,
              !video.isEmpty, viewport.width > 0, viewport.height > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        let chroma = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1) : nil
        let chromaStride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) : 0
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        var value: UInt64 = 1
        for row in 0..<36 {
            let v = viewport.height * (CGFloat(row) + 0.5) / 36
            let y = max(0, min(h - 1, Int(CGFloat(h) * (video.maxY - v) / video.height)))
            let pixels = base.advanced(by: y * stride)
            for column in 0..<64 {
                let u = viewport.width * (CGFloat(column) + 0.5) / 64
                let x = max(0, min(w - 1, Int(CGFloat(w) * (u - video.minX) / video.width)))
                let pixel: UInt64
                if planar {
                    let luma = pixels.load(fromByteOffset: x, as: UInt8.self)
                    let uv = chroma?.loadUnaligned(fromByteOffset: (y/2) * chromaStride + (x/2)*2, as: UInt16.self) ?? 0
                    pixel = UInt64(luma) | (UInt64(uv) << 8)
                } else {
                    pixel = UInt64(pixels.loadUnaligned(fromByteOffset: x*4, as: UInt32.self))
                }
                value = (value &* 16777619) ^ pixel
            }
        }
        return value
    }
}

// Compute both the video layer and input coordinates from the same crop.
// In the AppKit view, the origin is at the bottom left.
struct PreviewLayout {
    let viewport: CGRect
    let video: CGRect
    let window: CGRect

    init(bounds: CGRect, selection: CGSize, crop: CGRect, capture: CapturedWindow?) {
        let content = capture?.content ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        var region = crop
        var ratio = selection.width / selection.height
        if let size = capture?.size {
            if crop.width >= 0.999 && crop.height >= 0.999 {
                // A whole-window pin should still show the whole window.
                ratio = size.width / size.height
            } else {
                // Keep a chat pinned to the right or a toolbar pinned to the top.
                // Preserve the selected size in points while it fits.
                let scale = min(1, size.width / selection.width, size.height / selection.height)
                let width = min(1, selection.width * scale / size.width)
                let height = min(1, selection.height * scale / size.height)
                func anchor(_ offset: CGFloat, _ length: CGFloat) -> CGFloat {
                    length >= 0.999 ? 0.5 : min(1, max(0, offset / (1 - length)))
                }
                region = CGRect(x: (1 - width) * anchor(crop.minX, crop.width),
                                y: (1 - height) * anchor(crop.minY, crop.height),
                                width: width, height: height)
            }
        }
        let width = min(bounds.width, bounds.height * ratio)
        let height = width / ratio
        viewport = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                          width: width, height: height)
        let fullWidth = width / region.width
        let fullHeight = height / region.height
        window = CGRect(x: viewport.minX - region.minX * fullWidth,
                        y: viewport.minY - (1 - region.maxY) * fullHeight,
                        width: fullWidth, height: fullHeight)
        let videoWidth = fullWidth / content.width
        let videoHeight = fullHeight / content.height
        video = CGRect(x: window.minX - viewport.minX - content.minX * videoWidth,
                       y: window.minY - viewport.minY - (1 - content.maxY) * videoHeight,
                       width: videoWidth, height: videoHeight)
    }
}

@MainActor
final class Preview {
    private let panel: NSPanel
    private let canvas: PreviewCanvas
    var video: AVSampleBufferDisplayLayer { canvas.video }
    var sourceSize: CGSize? { canvas.sourceSize }

    init(screen: NSScreen, selection: CGRect, onClose: @escaping () -> Void,
         onReselect: @escaping () -> Void) {
        let area = screen.visibleFrame.insetBy(dx: 20, dy: 20)
        let ratio = min(6, max(0.35, selection.width / max(selection.height, 1)))
        let minWidth = max(178, 84 * ratio)
        let width = max(minWidth, min(max(320, selection.width), 460, area.width * 0.55, area.height * 0.58 * ratio))
        let size = NSSize(width: width, height: width / ratio)
        let corners = [
            NSPoint(x: area.maxX - width, y: area.maxY - size.height),
            NSPoint(x: area.maxX - width, y: area.minY),
            NSPoint(x: area.minX, y: area.maxY - size.height),
            NSPoint(x: area.minX, y: area.minY)
        ]
        func overlap(_ origin: NSPoint) -> CGFloat {
            let intersection = NSRect(origin: origin, size: size).intersection(selection)
            return intersection.width * intersection.height
        }
        let origin = corners.min { overlap($0) < overlap($1) } ?? area.origin
        panel = InputPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        canvas = PreviewCanvas(frame: NSRect(origin: .zero, size: size))
        canvas.selection = selection.size
        canvas.onClose = onClose
        canvas.onReselect = onReselect
        panel.title = "Live Preview"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = canvas
        panel.contentMinSize = NSSize(width: minWidth, height: minWidth / ratio)
        panel.animationBehavior = .none
    }

    func setCrop(_ rect: CGRect) { canvas.setCrop(rect) }
    func setCapture(_ capture: CapturedWindow) { canvas.capture = capture }
    func setTarget(_ target: WindowTarget?) { canvas.setTarget(target) }
    func reveal() { canvas.reveal() }
    func reselect() { canvas.onReselect?() }
    func watch(_ check:@escaping () -> Bool) { canvas.liveCheck = check }
    var onSetup: (() -> Void)? {
        get { canvas.onSetup }
        set { canvas.onSetup = newValue }
    }
    var onReturn: (() -> Void)? {
        get {canvas.onReturn}
        set {canvas.onReturn = newValue}
    }
    var onMissing: (() -> Void)? {
        get { canvas.onMissing }
        set { canvas.onMissing = newValue }
    }
    func interrupt(_ message: String?, retry: (() -> Void)? = nil) {
        canvas.interrupt(message, retry: retry)
    }
    func show() {
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.ignoresMouseEvents = false
        panel.alphaValue = motion ? 0 : 1
        panel.orderFrontRegardless()
        if motion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }
    func dismiss() {
        canvas.disableInteraction()
        panel.ignoresMouseEvents = true
        let window = panel
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { hide();return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name:.easeIn)
            window.animator().alphaValue = 0
        } completionHandler: { Task { @MainActor in window.orderOut(nil) } }
    }
    func hide() {
        canvas.releaseInput()
        panel.orderOut(nil)
    }
}

private final class InputPanel: NSPanel {
    override var canBecomeKey: Bool { (contentView as? PreviewCanvas)?.inputEnabled == true }
    override var canBecomeMain: Bool { false }
    override func resignKey() {
        (contentView as? PreviewCanvas)?.releaseInput()
        super.resignKey()
    }
}

private final class Handle: NSView {
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override func resetCursorRects() {addCursorRect(bounds,cursor:.openHand)}
    override func mouseDown(with event:NSEvent) {
        (window?.contentView as? PreviewCanvas)?.moveOrZoom(event)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.white.withAlphaComponent(0.8).setFill()
        for x in [10.0,15,20] {for y in [12.0,17] {
            NSBezierPath(ovalIn:CGRect(x:x-1,y:y-1,width:2.5,height:2.5)).fill()
        }}
    }
}

private final class PreviewButton: NSButton {
    private var tracking: NSTrackingArea?
    var selected = false { didSet { updateFill() } }
    private var hovered = false { didSet { updateFill() } }

    private func updateFill() {
        wantsLayer = true
        layer?.cornerRadius = 15
        let fill: NSColor = selected ? .systemMint : .white
        let alpha: CGFloat = selected ? (hovered ? 0.36 : 0.22) : (hovered ? 0.2 : 0)
        layer?.backgroundColor = fill.withAlphaComponent(alpha).cgColor
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero, options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited],owner:self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event:NSEvent) {
        guard isEnabled else { return }
        hovered = true
    }
    override func mouseExited(with event:NSEvent) { hovered = false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

private final class PreviewCanvas: NSView {
    let video = AVSampleBufferDisplayLayer()
    var onClose: (() -> Void)?
    var onReselect: (() -> Void)?
    var selection = CGSize(width: 1, height: 1) { didSet { layoutVideo() } }
    var capture: CapturedWindow? { didSet { layoutVideo() } }
    private let viewport = CALayer()
    private var windowInPreview = CGRect.zero
    private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let controls = NSView()
    private let interactionButton = PreviewButton()
    // The user's choice belongs to this pin. Focus and stream readiness
    // change independently, and neither should flip the pointer switch.
    private var interactive = false
    var inputEnabled: Bool { interactive && interruption == nil }
    private var target: WindowTarget?
    var sourceSize: CGSize? { target?.frame()?.size }
    private var stretch: Stretch?
    private var restoreFrame: CGRect?
    private let grips = CAShapeLayer()
    private var hover: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.borderWidth = 1
        video.videoGravity = .resize
        video.frame = bounds
        viewport.masksToBounds = true
        layer?.addSublayer(viewport)
        viewport.addSublayer(video)
        controls.frame = NSRect(x: 22, y: bounds.height - 42, width: 132, height: 32)
        controls.autoresizingMask = [.minYMargin, .maxXMargin]
        controls.wantsLayer = true
        controls.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        controls.layer?.cornerRadius = 16
        controls.layer?.borderWidth = 0.5
        controls.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        addSubview(controls)
        controls.alphaValue = 0
        func configure(_ button: NSButton, _ x: CGFloat, _ symbol: String, _ title: String, _ action: Selector) {
            button.frame = NSRect(x: x, y: 1, width: 30, height: 30)
            button.isBordered = false
            button.title = ""
            button.imagePosition = .imageOnly
            button.contentTintColor = .white
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = action
            controls.addSubview(button)
        }
        configure(PreviewButton(), 3, "xmark", "Close preview", #selector(closePreview))
        let handle = Handle(frame:NSRect(x:35,y:1,width:30,height:30))
        handle.toolTip = "Drag to move • Double-click to zoom"
        controls.addSubview(handle)
        notice.identifier = NSUserInterfaceItemIdentifier("sourceNotice")
        notice.isBordered = false
        notice.title = "Waiting · Show source ↗"
        notice.font = .systemFont(ofSize:12,weight:.medium)
        notice.contentTintColor = .white
        notice.wantsLayer = true
        notice.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.90).cgColor
        notice.layer?.cornerRadius = 13
        notice.toolTip = "The source hasn’t sent a new picture. Click to return to it."
        notice.frame = CGRect(x:(bounds.width-160)/2,y:9,width:160,height:28)
        notice.autoresizingMask = [.minXMargin,.maxXMargin,.maxYMargin]
        notice.target = self
        notice.action = #selector(sourceOptions)
        notice.isHidden = true
        addSubview(notice)
        grips.fillColor = nil
        grips.strokeColor = NSColor.white.cgColor
        grips.shadowColor = NSColor.black.cgColor
        grips.shadowOpacity = 0.9
        grips.shadowRadius = 2
        grips.shadowOffset = .zero
        grips.lineWidth = 2.5
        grips.lineCap = .round
        grips.opacity = 0
        layer?.addSublayer(grips)
        configure(PreviewButton(), 67, "viewfinder", "Select another area", #selector(reselect))
        configure(interactionButton, 99, "cursorarrow", "Turn interaction on", #selector(toggleInteraction))
        interactionButton.identifier = NSUserInterfaceItemIdentifier("interactionToggle")
        interactionButton.setButtonType(.toggle)
        interactionButton.setAccessibilityRole(.checkBox)
        updateInteractionButton()
    }
    func setCrop(_ rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        crop = rect
        layoutVideo()
    }
    override func layout() {
        super.layout()
        layoutVideo()
    }
    private func layoutVideo() {
        let layout = PreviewLayout(bounds: bounds, selection: selection, crop: crop, capture: capture)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        for x in [CGFloat(6),bounds.width-6] {
            for y in [CGFloat(6),bounds.height-6] {
                path.move(to:CGPoint(x:x+(x<10 ? 11 : -11),y:y))
                path.addQuadCurve(to:CGPoint(x:x,y:y+(y<10 ? 11 : -11)),control:CGPoint(x:x,y:y))
            }
        }
        grips.frame = bounds
        grips.path = path
        viewport.frame = layout.viewport
        video.frame = layout.video
        windowInPreview = layout.window
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func setTarget(_ value: WindowTarget?) {
        disableInteraction()
        target = value
        updateInteractionButton()
    }
    var onReturn: (() -> Void)?
    var onSetup: (() -> Void)?
    var onMissing: (() -> Void)?
    private var missingChecks = 0
    private var pictureActivity = PictureActivity()
    private var still = false
    private var hovering = false
    private var monitor: Task<Void,Never>?
    private let notice = PreviewButton()
    var liveCheck: (() -> Bool)?
    private var away = false
    private var confirming = false
    private var interruption: String?
    private var retry: (() -> Void)?
    private func canSendInput(to state: WindowTarget.State?) -> Bool {
        guard interruption == nil, !away, let state, !state.frame.isEmpty else { return false }
        if let size = capture?.size,
           abs(state.frame.width - size.width) > 2 || abs(state.frame.height - size.height) > 2 { return false }
        if state.onDesktop { return true }
        return liveCheck?() == true && pictureActivity.recentlyChanged(at: ProcessInfo.processInfo.systemUptime)
    }
    func interrupt(_ message: String?, retry: (() -> Void)?) {
        if message != nil {
            releaseInput()
            if window?.isKeyWindow == true { window?.resignKey() }
        }
        interruption = message
        self.retry = retry
        missingChecks = 0
        pictureActivity = PictureActivity()
        still = false
        away = false
        confirming = false
        updateInteractionButton()
        updateNotice()
    }
    private var clicked = false
    private var press: (target: WindowTarget, offset: CGPoint, count: Int)?

    private func updateOutline() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderColor = (interactive ? NSColor.systemTeal : NSColor.white.withAlphaComponent(0.22)).cgColor
        layer?.borderWidth = interactive ? (clicked ? 2.5 : 1.5) : 1
        CATransaction.commit()
    }

    private func updateInteractionButton() {
        updateOutline()
        // Allow opting out even while waiting for the source to reconnect.
        let supported = interactive || (interruption == nil && target != nil && WindowTarget.setPoint != nil)
        let tip = interactive ? "Turn interaction off" : "Turn interaction on to click, scroll and type"
        let symbol = interactive ? "cursorarrow.click.2" : "cursorarrow"
        interactionButton.isEnabled = supported
        interactionButton.state = interactive ? .on : .off
        interactionButton.selected = interactive
        interactionButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Interaction")
        interactionButton.contentTintColor = interactive ? .systemMint : .white
        interactionButton.toolTip = supported ? tip : "Interaction isn’t available for this preview"
        interactionButton.setAccessibilityLabel("Interaction")
        interactionButton.setAccessibilityValue(interactive ? 1 : 0)
        interactionButton.setAccessibilityHelp(interactionButton.toolTip)
        window?.invalidateCursorRects(for: self)
    }

    @objc private func toggleInteraction() {
        if interactive {
            disableInteraction()
            return
        }
        guard interruption == nil, target != nil, WindowTarget.setPoint != nil else { return }
        guard AXIsProcessTrusted() else {
            updateInteractionButton()
            let alert = NSAlert()
            alert.messageText = "Allow interaction with the original window"
            alert.informativeText = "Turn on Pinlight in Privacy & Security → Accessibility, then try the pointer again. The live preview works without this permission."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Keep Watching")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        interactive = true
        updateInteractionButton()
        checkDesktop()
    }

    func disableInteraction() {
        releaseInput()
        if window?.isKeyWindow == true { window?.resignKey() }
        interactive = false
        updateInteractionButton()
        updateNotice()
    }

    @objc func reveal() {
        releaseInput()
        window?.resignKey()
        target?.reveal()
    }
    @objc private func sourceOptions() {
        if interruption != nil { retry?(); return }
        guard let onSetup else { reveal(); return }
        releaseInput()
        window?.resignKey()
        onSetup()
    }
    private func updateNotice() {
        if let interruption {
            notice.title = interruption
            notice.isEnabled = retry != nil
            notice.toolTip = interruption
            notice.isHidden = false
            return
        }
        if interactive && confirming {
            notice.title = "Checking picture…"
            notice.toolTip = "Waiting for the picture to change before sending input."
            notice.isEnabled = false
            notice.isHidden = false
            return
        }
        notice.isEnabled = true
        let visible = away || (still && (hovering || interactive))
        notice.isHidden = !visible
        guard visible else { return }
        let status = away ? "Waiting" : "No change"
        notice.title = status + (onSetup == nil ? " · Show source ↗" : " · Keep live…")
        notice.toolTip = onSetup == nil ? "Return to the original window." :
            "See how to keep this app drawing across desktops, or return to its window."
    }
    private func checkDesktop() {
        guard let target, interruption == nil else { return }
        let state = target.state
        // Allow for transient WindowServer gaps during a Space transition.
        missingChecks = state == nil ? missingChecks + 1 : 0
        if missingChecks >= 3, let onMissing {
            onMissing()
            return
        }
        let here = state?.onDesktop == true
        var unavailable = state == nil || (!here && liveCheck?() != true)
        if !here && !unavailable {
            let signature = video.sampleBufferRenderer.displayedPixelBuffer().flatMap {
                PictureActivity.sample($0, video: video.frame, viewport: viewport.bounds.size)
            }
            still = pictureActivity.unchanged(signature, at: ProcessInfo.processInfo.systemUptime)
            unavailable = signature == nil
        } else {
            if here || state == nil { pictureActivity = PictureActivity() }
            else { _ = pictureActivity.unchanged(nil, at: ProcessInfo.processInfo.systemUptime) }
            still = false
        }
        let returned = here && away
        away = unavailable
        confirming = !here && !away && !still && !pictureActivity.observedChange
        if !canSendInput(to: state) {
            // Never send new events to an unverified picture. Keep an existing
            // text focus through short gaps and still frames. A genuine loss
            // of focus, Escape or a missing source still releases it.
            endPress()
            if (state == nil || !clicked) && (clicked || window?.isKeyWindow == true) {
                releaseInput()
                if window?.isKeyWindow == true { window?.resignKey() }
            }
        }
        updateNotice()
        if returned { onReturn?() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor?.cancel()
        guard window != nil else {return}
        monitor = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                if self?.window?.isVisible == true { self?.checkDesktop() }
                try? await Task.sleep(for:.milliseconds(450))
            }
        }
    }
    override var acceptsFirstResponder: Bool { inputEnabled }
    override var needsPanelToBecomeKey: Bool { inputEnabled }
    func releaseInput() {
        endPress()
        clicked = false
        stretch = nil
        updateOutline()
    }
    private func focusInput() {
        guard inputEnabled else { return }
        window?.makeKey()
        guard window?.isKeyWindow == true, window?.makeFirstResponder(self) == true else { return }
        clicked = true
        updateOutline()
    }
    private func forward(_ e:NSEvent) {
        guard inputEnabled, clicked, window?.isKeyWindow == true else { return }
        if e.keyCode == 53 {
            releaseInput()
            window?.resignKey()
            return
        }
        guard canSendInput(to: target?.state), target?.key(e) == true else {
            if e.type == .keyDown {NSSound.beep()}
            return
        }
    }
    override func keyDown(with event:NSEvent) {forward(event)}
    override func keyUp(with event:NSEvent) {forward(event)}
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        guard inputEnabled, clicked, window?.isKeyWindow == true,
              event.modifierFlags.contains(.command),
              ["a","c","x","v","z"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") else {return false}
        forward(event)
        return true
    }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: interactive ? .arrow : .openHand)
        addCursorRect(controls.frame, cursor: .arrow)
        for x in [CGFloat(0),bounds.width-7] {
            addCursorRect(CGRect(x:x,y:0,width:7,height:bounds.height),cursor:.resizeLeftRight)
        }
        for y in [CGFloat(0),bounds.height-7] {
            addCursorRect(CGRect(x:0,y:y,width:bounds.width,height:7),cursor:.resizeUpDown)
        }
        for x in [CGFloat(0),bounds.width-21] {
            for y in [CGFloat(0),bounds.height-21] {
                let directions:NSCursor.FrameResizePosition = (x==0) ? (y==0 ? .bottomLeft : .topLeft) : (y==0 ? .bottomRight : .topRight)
                addCursorRect(CGRect(x:x,y:y,width:21,height:21),cursor:.frameResize(position:directions,directions:.all))
            }
        }
    }
    private func destination(_ e:NSEvent) -> (target: WindowTarget, point: CGPoint, offset: CGPoint)? {
        guard inputEnabled, stretch == nil, let window, window.isVisible else { return nil }
        let local = e.window == nil ? window.convertPoint(fromScreen: e.locationInWindow) : e.locationInWindow
        let p = convert(local, from: nil)
        guard viewport.frame.contains(p), !controls.frame.contains(p),
              notice.isHidden || !notice.frame.contains(p),
              Stretch(bounds, p) == nil, let target, AXIsProcessTrusted(),
              let state = target.state, canSendInput(to: state),
              let point = WindowTarget.mapped(p, video: windowInPreview, window: state.frame) else { return nil }
        let offset = CGPoint(x: point.x - state.frame.minX, y: point.y - state.frame.minY)
        return (target, point, offset)
    }
    override func mouseMoved(with event: NSEvent) {
        guard press == nil, !event.modifierFlags.contains(.option),
              let hit = destination(event) else { return }
        hit.target.pointer(.mouseMoved, at: hit.point, count: 0)
    }
    override func scrollWheel(with event:NSEvent) {
        guard let hit = destination(event), let wheel = event.cgEvent?.copy() else {return}
        hit.target.send(wheel, at: hit.point)
    }
    override func mouseDown(with event:NSEvent) {
        guard let w = window else { return }
        stretch = Stretch(w.frame,w.convertPoint(toScreen:event.locationInWindow))
        if stretch != nil { restoreFrame = nil; return }
        if inputEnabled && !event.modifierFlags.contains(.option) {
            guard let hit = destination(event) else { checkDesktop(); return }
            focusInput()
            endPress()
            hit.target.pointer(.leftMouseDown, at: hit.point, count: event.clickCount)
            press = (hit.target, hit.offset, event.clickCount)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let ring = CAShapeLayer()
                ring.path = CGPath(ellipseIn:CGRect(x:-12,y:-12,width:24,height:24),transform:nil)
                ring.position = convert(event.locationInWindow,from:nil)
                ring.fillColor = nil
                ring.strokeColor = NSColor.systemTeal.cgColor
                ring.lineWidth = 2
                layer?.addSublayer(ring)
                CATransaction.begin()
                CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
                let pulse = CABasicAnimation(keyPath:"transform.scale")
                pulse.fromValue = 0.4
                pulse.toValue = 1.3
                pulse.duration = 0.23
                ring.add(pulse,forKey:"pulse")
                ring.opacity = 0
                CATransaction.commit()
            }
            return
        }
        moveOrZoom(event)
    }
    func moveOrZoom(_ event:NSEvent) {
        guard let w = window else {return}
        if event.clickCount == 2, let visible = w.screen?.visibleFrame {
            let area = restoreFrame == nil ? visible.insetBy(dx:10,dy:10) : visible
            let old = w.frame
            let base = restoreFrame ?? old
            let factor = min(restoreFrame == nil ? 1.65 : 1, area.width/base.width, area.height/base.height)
            let size = CGSize(width:base.width*factor,height:base.height*factor)
            let x = max(area.minX,min(area.maxX-size.width,base.midX-size.width/2))
            let y = max(area.minY,min(area.maxY-size.height,base.midY-size.height/2))
            restoreFrame = restoreFrame == nil ? old : nil
            NSAnimationContext.runAnimationGroup { c in
                c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.23
                c.timingFunction = CAMediaTimingFunction(controlPoints:0.2,0.85,0.22,1)
                w.animator().setFrame(CGRect(origin:CGPoint(x:x,y:y),size:size),display:true)
            }
        } else {
            let before = w.frame.origin
            w.performDrag(with:event)
            restoreFrame = restoreFrame?.offsetBy(dx:w.frame.minX-before.x, dy:w.frame.minY-before.y)
        }
    }
    override func mouseDragged(with event:NSEvent) {
        if let press {
            guard let hit = destination(event) else { return }
            hit.target.pointer(.leftMouseDragged, at: hit.point, count: press.count)
            self.press?.offset = hit.offset
            return
        }
        guard let stretch, let w = window, let screen = w.screen else {return}
        let frame = stretch.resized(w.convertPoint(toScreen:event.locationInWindow),minWidth:w.contentMinSize.width,screen:screen.visibleFrame)
        w.setFrame(frame,display:true)
    }
    override func mouseUp(with event:NSEvent) {
        if press != nil { endPress(at: destination(event)?.point) }
        stretch = nil
        fade(bounds.contains(convert(event.locationInWindow,from:nil)))
    }
    private func endPress(at point: CGPoint? = nil) {
        guard let press else { return }
        self.press = nil
        // If the preview loses focus mid-drag, the source window may have
        // moved since mouse down. Release at the last window-local position.
        guard let frame = press.target.frame(), !frame.isEmpty else { return }
        let fallback = CGPoint(x: frame.minX + max(0, min(press.offset.x, frame.width - 1)),
                               y: frame.minY + max(0, min(press.offset.y, frame.height - 1)))
        press.target.pointer(.leftMouseUp, at: point ?? fallback, count: press.count)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hover = area
    }
    private func fade(_ visible: Bool) {
        hovering = visible
        updateNotice()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
            CATransaction.begin()
            CATransaction.setAnimationDuration(context.duration)
            grips.opacity = visible || stretch != nil ? 0.95 : 0
            CATransaction.commit()
            controls.animator().alphaValue = visible ? 1 : 0
        }
    }
    override func mouseEntered(with event: NSEvent) { fade(true) }
    override func mouseExited(with event: NSEvent) { fade(false) }
    @objc private func closePreview() { disableInteraction(); onClose?() }
    @objc private func reselect() { releaseInput(); onReselect?() }
}
