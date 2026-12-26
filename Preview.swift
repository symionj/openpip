import AppKit
import AVFoundation

enum DragSensitivity: String, CaseIterable {
    case instant = "Instant", fast = "Fast", balanced = "Balanced", deliberate = "Deliberate"

    var movementThreshold: CGFloat { self == .instant ? 4 : 6 }

    var milliseconds: Int {
        switch self {
        case .instant: return 0
        case .fast: return 100
        case .balanced: return 150
        case .deliberate: return 250
        }
    }

    static var current: Self {
        get { Self(rawValue: UserDefaults.standard.string(forKey: "DragSensitivity") ?? "") ?? .balanced }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "DragSensitivity") }
    }
}

// ScreenCaptureKit can pad the right and bottom of a frame after a resize.
// These rectangles use a top-left origin, measured as fractions of the image.
struct CapturedWindow: Equatable {
    let content: CGRect
    let size: CGSize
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
private final class BubbleIcon: NSImageView {
    var restore: (() -> Void)?
    var dropped: ((CGPoint) -> Void)?
    private var start: (mouse: CGPoint, origin: CGPoint)?
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func accessibilityPerformPress() -> Bool { restore?(); return true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        start = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let dx = point.x - start.mouse.x, dy = point.y - start.mouse.y
        guard moved || hypot(dx, dy) >= 4 else { return }
        moved = true
        window.setFrameOrigin(CGPoint(x: start.origin.x + dx, y: start.origin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil, let window else { return }
        start = nil
        if moved { dropped?(window.convertPoint(toScreen: event.locationInWindow)) }
        else { restore?() }
    }
}

private final class ChangeDot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func attach(to view: NSView, inset: CGFloat) {
        frame = CGRect(x: view.bounds.width - inset - 18, y: view.bounds.height - inset - 18,
                       width: 18, height: 18)
        autoresizingMask = [.minXMargin, .minYMargin]
        wantsLayer = true
        layer?.backgroundColor = NSColor.systemBlue.cgColor
        layer?.cornerRadius = 9
        layer?.borderWidth = 2
        layer?.borderColor = NSColor.white.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Picture changed")
        view.addSubview(self)
    }
}

@MainActor
final class Preview {
    private let panel: NSPanel
    private let canvas: PreviewCanvas
    var video: AVSampleBufferDisplayLayer { canvas.video }
    var sourceSize: CGSize? { canvas.sourceSize }
    var recentlyInteracted: Bool {
        ProcessInfo.processInfo.systemUptime - canvas.lastInput < 1.2
    }
    var sourceAway: Bool { canvas.sourceAway }

    var selectionSize: CGSize { canvas.selection }
    var selectedCrop: CGRect { canvas.crop }
    private var detector = ChangeWatch()
    private let dot = ChangeDot()
    private let bubbleDot = ChangeDot()
    var watching = true {
        didSet {
            detector = ChangeWatch()
            hasChange = false
        }
    }
    private(set) var hasChange = false {
        didSet {
            dot.isHidden = !hasChange
            bubbleDot.isHidden = !hasChange
        }
    }

    func observe(_ pixels: [UInt32]?) {
        guard watching else { return }
        if recentlyInteracted || hasChange {
            if let pixels { detector.reset(to: pixels) }
        } else if detector.check(pixels) {
            hasChange = true
        }
    }

    private func acknowledge() {
        detector.acknowledge()
        if hasChange { hasChange = false }
    }

    private var bubble: NSPanel?
    private var sourceIcon: NSImage?
    var otherBubbles: () -> [CGRect] = { [] }
    var isBubble: Bool { bubble != nil }
    var frame: CGRect { bubble?.frame ?? panel.frame }
    func bringForward() { (bubble ?? panel).orderFrontRegardless() }

    static func toggleAll(_ previews: [Preview]) {
        let restore = previews.allSatisfy { $0.isBubble }
        for preview in previews where preview.isBubble == restore {
            preview.toggleBubble()
        }
    }

    func toggleBubble() {
        if let bubble {
            acknowledge()
            finishCollapse()
            bubble.orderOut(nil)
            self.bubble = nil
            show()
            return
        }
        guard let screen = panel.screen ?? NSScreen.main else { return }
        canvas.releaseInput()
        if panel.isKeyWindow { panel.resignKey() }
        let rect = CGRect(x: 0, y: 0, width: 52, height: 52)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.level = panel.level
        window.collectionBehavior = panel.collectionBehavior
        window.animationBehavior = .none
        window.title = "Minimized Pin"
        let circle = NSView(frame: rect)
        circle.wantsLayer = true
        circle.layer?.backgroundColor = NSColor(white: 0.10, alpha: 0.94).cgColor
        circle.layer?.cornerRadius = rect.width / 2
        circle.layer?.borderWidth = 1
        circle.layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
        let icon = BubbleIcon(frame: rect)
        icon.image = sourceIcon ?? NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.toolTip = "Click to restore • Drag to another corner"
        icon.setAccessibilityRole(.button)
        icon.setAccessibilityLabel("Restore pin")
        icon.restore = { [weak self] in self?.toggleBubble() }
        icon.dropped = { [weak self, weak window] point in
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) })
                    ?? window?.screen ?? NSScreen.main else { return }
            self?.snap(on: screen, near: point)
        }
        circle.addSubview(icon)
        bubbleDot.attach(to: circle, inset: 2)
        bubbleDot.isHidden = !hasChange
        window.contentView = circle
        bubble = window
        snap(on: screen, near: CGPoint(x: screen.frame.maxX, y: screen.frame.maxY))
        animateMinimize(into: window)
        window.orderFrontRegardless()
    }

    // Animate the layers so the live crop and the bubble's drag target stay fixed.
    private func animateMinimize(into window: NSPanel) {
        guard panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let source = canvas.layer, let icon = window.contentView?.layer else {
            panel.orderOut(nil)
            return
        }
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        source.removeAnimation(forKey: "pinLift")
        let target = panel.convertPoint(fromScreen: CGPoint(x: window.frame.midX, y: window.frame.midY))
        let bounds = canvas.bounds
        let x = min(bounds.maxX, max(0, target.x)) - bounds.width * source.anchorPoint.x
        let y = min(bounds.maxY, max(0, target.y)) - bounds.height * source.anchorPoint.y
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        shrink.toValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), 0.001, 0.001, 1))
        shrink.duration = 0.19
        shrink.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.75, 0.45)
        shrink.fillMode = .forwards
        shrink.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window, self.bubble === window else { return }
                self.finishCollapse()
            }
        }
        source.add(shrink, forKey: "collapse")
        CATransaction.commit()

        // A quick squash and rebound, centered even when AppKit anchors at zero.
        let pop = CAKeyframeAnimation(keyPath: "transform")
        let sizes: [(CGFloat, CGFloat)] = [(0.01, 0.01), (1, 0.9), (0.87, 1), (1, 0.96), (1, 1)]
        pop.values = sizes.map { sx, sy in
            var t = CATransform3DMakeScale(sx, sy, 1)
            t.m41 = icon.bounds.width * (0.5 - icon.anchorPoint.x) * (1 - sx)
            t.m42 = icon.bounds.height * (0.5 - icon.anchorPoint.y) * (1 - sy)
            return NSValue(caTransform3D: t)
        }
        pop.keyTimes = [0, 0.38, 0.64, 0.84, 1]
        pop.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: 4)
        pop.beginTime = icon.convertTime(CACurrentMediaTime(), from: nil) + 0.12
        pop.fillMode = .backwards
        pop.duration = 0.34
        icon.add(pop, forKey: "bubblePop")
    }

    private func finishCollapse() {
        panel.orderOut(nil)
        canvas.layer?.removeAnimation(forKey: "collapse")
        panel.hasShadow = true
    }

    private func snap(on screen: NSScreen, near point: CGPoint) {
        guard let bubble else { return }
        let area = screen.visibleFrame.insetBy(dx: 14, dy: 14)
        let right = point.x >= area.midX, top = point.y >= area.midY
        let size = bubble.frame.size
        let others = otherBubbles()
        for dx in stride(from: CGFloat.zero, through: area.width - size.width, by: size.width + 8) {
            for dy in stride(from: CGFloat.zero, through: area.height - size.height, by: size.height + 8) {
                let origin = CGPoint(x: right ? area.maxX - size.width - dx : area.minX + dx,
                                     y: top ? area.maxY - size.height - dy : area.minY + dy)
                let slot = CGRect(origin: origin, size: size)
                if !others.contains(where: { $0.intersects(slot) }) {
                    bubble.setFrameOrigin(origin)
                    return
                }
            }
        }
        bubble.setFrameOrigin(area.origin)
    }

    init(screen: NSScreen, selection: CGRect, avoiding occupied: [CGRect] = [], onClose: @escaping () -> Void,
         onReselect: @escaping () -> Void) {
        let area = screen.visibleFrame.insetBy(dx: 20, dy: 20)
        let ratio = min(6, max(0.35, selection.width / max(selection.height, 1)))
        let minWidth = max(178, 84 * ratio)
        let width = max(minWidth, min(max(320, selection.width), 460, area.width * 0.55, area.height * 0.58 * ratio))
        let size = NSSize(width: width, height: width / ratio)
        // Try corners and positions alongside existing pins. Prefer a clear
        // spot, then minimize coverage of the area just selected.
        var xs = [area.maxX - width, area.minX]
        var ys = [area.maxY - size.height, area.minY]
        let obstacles = occupied.filter { $0.intersects(area) }.map { $0.insetBy(dx: -12, dy: -12) }
        for rect in obstacles {
            xs += [rect.minX - width, rect.maxX].filter { $0 >= area.minX && $0 + width <= area.maxX }
            ys += [rect.minY - size.height, rect.maxY].filter { $0 >= area.minY && $0 + size.height <= area.maxY }
        }
        var origin = area.origin
        var best = (CGFloat.infinity, CGFloat.infinity)
        for x in xs {
            for y in ys {
                let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
                func overlap(_ other: CGRect) -> CGFloat {
                    let intersection = frame.intersection(other)
                    return intersection.width * intersection.height
                }
                let score = (obstacles.reduce(CGFloat.zero) { $0 + overlap($1) }, overlap(selection))
                if score < best { best = score; origin = frame.origin }
            }
        }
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
        dot.attach(to: canvas, inset: 8)
        dot.isHidden = true
        canvas.onRead = { [weak self] in self?.acknowledge() }
        canvas.onMinimize = { [weak self] in self?.toggleBubble() }
    }

    func setCrop(_ rect: CGRect) { canvas.setCrop(rect) }
    func setCapture(_ capture: CapturedWindow) { canvas.capture = capture }
    func setTarget(_ target: WindowTarget?) {
        if let target { sourceIcon = NSRunningApplication(processIdentifier: target.pid)?.icon }
        canvas.setTarget(target)
    }
    func reselect() { canvas.onReselect?() }
    func watch(_ check:@escaping () -> Bool) { canvas.liveCheck = check }
    var onReturn: (() -> Void)? {
        get {canvas.onReturn}
        set {canvas.onReturn = newValue}
    }
    var onMissing: (() -> Void)? {
        get { canvas.onMissing }
        set { canvas.onMissing = newValue }
    }
    func interrupt(_ message: String?, retry: (() -> Void)? = nil) {
        if message != nil { detector = ChangeWatch() }
        canvas.interrupt(message, retry: retry)
    }
    func show() {
        if let bubble { bubble.orderFrontRegardless(); return }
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
        if isBubble { finishCollapse() }
        bubble?.orderOut(nil)
        bubble = nil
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
        bubble?.orderOut(nil)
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
    override func mouseDragged(with event: NSEvent) {
        (window?.contentView as? PreviewCanvas)?.mouseDragged(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        (window?.contentView as? PreviewCanvas)?.mouseUp(with: event)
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
    var onRead: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onClose: (() -> Void)?
    var onReselect: (() -> Void)?
    var selection = CGSize(width: 1, height: 1) { didSet { layoutVideo() } }
    var capture: CapturedWindow? { didSet { layoutVideo() } }
    private let viewport = CALayer()
    private var windowInPreview = CGRect.zero
    private(set) var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let controls = NSView()
    private let interactionButton = PreviewButton()
    // The user's choice belongs to this pin. Focus and stream readiness
    // change independently, and neither should flip the pointer switch.
    private var interactive = false
    var inputEnabled: Bool { interactive && interruption == nil }
    private var target: WindowTarget?
    private(set) var lastInput = -Double.infinity { didSet { onRead?() } }
    private(set) var sourceAway = false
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
        controls.frame = NSRect(x: 10, y: bounds.height - 42, width: 158, height: 32)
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
        configure(PreviewButton(), 33, "minus", "Minimize to bubble", #selector(minimizePreview))
        let handle = Handle(frame:NSRect(x:64,y:1,width:30,height:30))
        handle.toolTip = "Drag to move • Double-click to zoom"
        controls.addSubview(handle)
        notice.identifier = NSUserInterfaceItemIdentifier("sourceNotice")
        notice.isBordered = false
        notice.font = .systemFont(ofSize:12,weight:.medium)
        notice.contentTintColor = .white
        notice.wantsLayer = true
        notice.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.90).cgColor
        notice.layer?.cornerRadius = 13
        notice.frame = CGRect(x:(bounds.width-160)/2,y:9,width:160,height:28)
        notice.autoresizingMask = [.minXMargin,.maxXMargin,.maxYMargin]
        notice.target = self
        notice.action = #selector(retryCapture)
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
        configure(PreviewButton(), 95, "viewfinder", "Select another area", #selector(reselect))
        configure(interactionButton, 125, "cursorarrow", "Turn interaction on", #selector(toggleInteraction))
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
        // Only a new pin gets the default. Reconnects keep the user's choice.
        interactive = value != nil && WindowTarget.setPoint != nil && AXIsProcessTrusted()
        updateInteractionButton()
    }
    var onReturn: (() -> Void)?
    var onMissing: (() -> Void)?
    private var missingChecks = 0
    private var monitor: Task<Void,Never>?
    private let notice = PreviewButton()
    var liveCheck: (() -> Bool)?
    private var interruption: String?
    private var retry: (() -> Void)?
    private func canSendInput(to state: WindowTarget.State?) -> Bool {
        guard interruption == nil, let state, !state.frame.isEmpty else { return false }
        if let size = capture?.size,
           abs(state.frame.width - size.width) > 2 || abs(state.frame.height - size.height) > 2 { return false }
        // An idle text field may not change until we deliver the first click.
        // Check current capture health at event time, never the last monitor tick.
        return liveCheck?() ?? state.onDesktop
    }
    func interrupt(_ message: String?, retry: (() -> Void)?) {
        if message != nil {
            releaseInput()
            if window?.isKeyWindow == true { window?.resignKey() }
        }
        interruption = message
        self.retry = retry
        updateNotice()
        missingChecks = 0
        sourceAway = false
        updateInteractionButton()
    }
    private var clicked = false
    private var press: (target: WindowTarget, offset: CGPoint, count: Int)?

    // A press is local until a release or early movement commits it to the app.
    // Never send a mouse-down that we might later turn into a window move.
    private var pendingDown: NSEvent?
    private var sensitivity = DragSensitivity.balanced
    private var holdTask: Task<Void, Never>?
    private var grabAnchor: CGPoint?


    // Animate only the displayed layer. The window, hit targets and video
    // crop keep their real sizes, with the grabbed point under the pointer.
    private func setLifted(_ moving: Bool, anchor: CGPoint) {
        guard let layer else { return }
        let settings = NSWorkspace.shared
        let motion = !settings.accessibilityDisplayShouldReduceMotion
        let fade = !settings.accessibilityDisplayShouldReduceTransparency
        let current = layer.presentation() ?? layer
        let duration = moving ? 0.09 : 0.12
        let effect = CAAnimationGroup()
        var animations: [CAAnimation] = []
        if motion {
            let point = convert(anchor, from: nil)
            let dx = point.x - bounds.minX - bounds.width * layer.anchorPoint.x
            let dy = point.y - bounds.minY - bounds.height * layer.anchorPoint.y
            func scale(_ factor: CGFloat) -> NSValue {
                var transform = CATransform3DMakeScale(factor, factor, 1)
                transform.m41 = dx * (1 - factor)
                transform.m42 = dy * (1 - factor)
                return NSValue(caTransform3D: transform)
            }
            let size = CABasicAnimation(keyPath: "transform")
            size.fromValue = NSValue(caTransform3D: current.transform)
            size.toValue = scale(moving ? 0.86 : 1)
            size.timingFunction = CAMediaTimingFunction(name: .easeOut)
            size.duration = duration
            animations.append(size)
        }
        if fade {
            let alpha = CABasicAnimation(keyPath: "opacity")
            alpha.fromValue = current.opacity
            alpha.toValue = moving ? 0.76 : 1.0
            alpha.duration = duration
            alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animations.append(alpha)
        }
        effect.animations = animations
        effect.duration = duration
        effect.fillMode = .forwards
        effect.isRemovedOnCompletion = !moving
        layer.add(effect, forKey: "pinLift")
    }

    private func cancelGrab() {
        holdTask?.cancel()
        holdTask = nil
        pendingDown = nil
        if let anchor = grabAnchor {
            setLifted(false, anchor: anchor)
            grabAnchor = nil
            NSCursor.arrow.set()
        }
    }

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
        let tip = interactive ? "Turn interaction off • Hold still, then drag anywhere to move the pin" : "Turn interaction on to click, scroll and type"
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
            alert.informativeText = "Turn on openpip in Privacy & Security → Accessibility, then try the pointer again. The live preview works without this permission."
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
    }

    @objc private func retryCapture() { retry?() }
    private func updateNotice() {
        notice.isHidden = interruption == nil
        notice.isEnabled = retry != nil
        notice.title = interruption ?? ""
        notice.toolTip = interruption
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
        let returned = here && sourceAway
        sourceAway = !here
        if !canSendInput(to: state) {
            // Never send new events to an unverified picture. Keep an existing
            // text focus through short gaps and still frames. A genuine loss
            // of focus, Escape or a missing source still releases it.
            cancelGrab()
            endPress()
            if (state == nil || !clicked) && (clicked || window?.isKeyWindow == true) {
                releaseInput()
                if window?.isKeyWindow == true { window?.resignKey() }
            }
        }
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
        cancelGrab()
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
        lastInput = ProcessInfo.processInfo.systemUptime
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
        guard pendingDown == nil, grabAnchor == nil, press == nil, !event.modifierFlags.contains(.option),
              let hit = destination(event) else { return }
        hit.target.pointer(.mouseMoved, at: hit.point, count: 0)
    }
    override func scrollWheel(with event:NSEvent) {
        guard pendingDown == nil, grabAnchor == nil, let hit = destination(event), let wheel = event.cgEvent?.copy() else {return}
        hit.target.send(wheel, at: hit.point)
        lastInput = ProcessInfo.processInfo.systemUptime
    }
    override func mouseDown(with event:NSEvent) {
        guard let w = window else { return }
        onRead?()
        cancelGrab()
        endPress()
        stretch = Stretch(w.frame,w.convertPoint(toScreen:event.locationInWindow))
        if stretch != nil { restoreFrame = nil; return }
        guard inputEnabled && !event.modifierFlags.contains(.option) else {
            moveOrZoom(event)
            return
        }
        guard destination(event) != nil else { checkDesktop(); return }
        pendingDown = event
        sensitivity = .current
        let delay = sensitivity.milliseconds
        // Instant still forwards a normal click. Commit to a move only after
        // crossing the movement threshold.
        guard delay > 0 else { return }
        holdTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else { return }
            self?.beginGrab()
        }
    }

    private func beginGrab() {
        guard let down = pendingDown, inputEnabled, window?.isVisible == true else { return }
        pendingDown = nil
        startMove(at: down.locationInWindow)
    }

    private func startMove(at anchor: CGPoint) {
        grabAnchor = anchor
        setLifted(true, anchor: anchor)
        NSCursor.closedHand.set()
    }

    private func beginSourcePress(_ event: NSEvent) {
        cancelGrab()
        guard let hit = destination(event) else { return }
        focusInput()
        hit.target.pointer(.leftMouseDown, at: hit.point, count: event.clickCount)
        lastInput = ProcessInfo.processInfo.systemUptime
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
            // Handle, Option and view-only drags use the same visual path.
            cancelGrab()
            startMove(at: event.locationInWindow)
        }
    }
    override func mouseDragged(with event:NSEvent) {
        if let down = pendingDown {
            let start = down.locationInWindow, now = event.locationInWindow
            guard hypot(now.x - start.x, now.y - start.y) >= sensitivity.movementThreshold else { return }
            if sensitivity == .instant { beginGrab() }
            else { beginSourcePress(down) }
        }
        if let anchor = grabAnchor, let w = window {
            let cursor = w.convertPoint(toScreen: event.locationInWindow)
            let before = w.frame.origin
            w.setFrameOrigin(CGPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y))
            restoreFrame = restoreFrame?.offsetBy(dx: w.frame.minX - before.x, dy: w.frame.minY - before.y)
            NSCursor.closedHand.set()
            return
        }
        if let press {
            guard let hit = destination(event) else { return }
            hit.target.pointer(.leftMouseDragged, at: hit.point, count: press.count)
            lastInput = ProcessInfo.processInfo.systemUptime
            self.press?.offset = hit.offset
            return
        }
        guard let stretch, let w = window, let screen = w.screen else {return}
        let frame = stretch.resized(w.convertPoint(toScreen:event.locationInWindow),minWidth:w.contentMinSize.width,screen:screen.visibleFrame)
        w.setFrame(frame,display:true)
    }
    override func mouseUp(with event:NSEvent) {
        if let down = pendingDown, destination(event) != nil {
            beginSourcePress(down)
        }
        cancelGrab()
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
        lastInput = ProcessInfo.processInfo.systemUptime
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
    @objc private func minimizePreview() { onMinimize?() }
    @objc private func closePreview() { disableInteraction(); onClose?() }
    @objc private func reselect() { releaseInput(); onReselect?() }
}
