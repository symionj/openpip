import AppKit
import AVFoundation

@MainActor
final class Preview {
    private let panel: NSPanel
    private let canvas: PreviewCanvas
    var video: AVSampleBufferDisplayLayer { canvas.video }

    init(screen: NSScreen, selection: CGRect, onClose: @escaping () -> Void,
         onPause: @escaping (Bool) -> Void, onReselect: @escaping () -> Void) {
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
        panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        canvas = PreviewCanvas(frame: NSRect(origin: .zero, size: size))
        canvas.sourceRatio = selection.width / max(selection.height, 1)
        canvas.onClose = onClose
        canvas.onPause = onPause
        canvas.onReselect = onReselect
        panel.title = "Live Preview"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = canvas
        panel.contentMinSize = NSSize(width: minWidth, height: minWidth / ratio)
        panel.animationBehavior = .none
    }

    func setCrop(_ rect: CGRect) { canvas.setCrop(rect) }
    func setTarget(_ target: WindowTarget?) { canvas.setTarget(target) }
    func show() {
        let final = panel.frame
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if motion {
            panel.alphaValue = 0
            panel.setFrame(final.insetBy(dx:final.width*0.035,dy:final.height*0.035),display:false)
        }
        panel.orderFrontRegardless()
        if motion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.21
                context.timingFunction = CAMediaTimingFunction(controlPoints:0.16,1,0.30,1)
                panel.animator().alphaValue = 1
                panel.animator().setFrame(final,display:true)
            }
        }
    }
    func dismiss() {
        let window = panel
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { hide();return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name:.easeIn)
            window.animator().alphaValue = 0
            window.animator().setFrame(window.frame.insetBy(dx:window.frame.width*0.03,dy:window.frame.height*0.03),display:true)
        } completionHandler: { window.orderOut(nil) }
    }
    func hide() { panel.orderOut(nil) }
    func setPaused(_ paused: Bool) { canvas.setPaused(paused) }
}

private final class PreviewButton: NSButton {
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero, options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited],owner:self)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event:NSEvent) {
        guard isEnabled else { return }
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
    }
    override func mouseExited(with event:NSEvent) { layer?.backgroundColor = nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

private final class PreviewCanvas: NSView {
    let video = AVSampleBufferDisplayLayer()
    var onClose: (() -> Void)?
    var onPause: ((Bool) -> Void)?
    var onReselect: (() -> Void)?
    var sourceRatio: CGFloat = 1 { didSet { layoutVideo() } }
    private let viewport = CALayer()
    private var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var paused = false
    private let controls = NSView()
    private let pointer = PreviewButton()
    private var target: WindowTarget?
    private var interactive = false
    private var stretch: Stretch?
    private var restoreSize: CGSize?
    private let grips = CAShapeLayer()
    private let pauseButton = PreviewButton()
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
            button.target = self
            button.action = action
            controls.addSubview(button)
        }
        configure(PreviewButton(), 3, "xmark", "Close preview", #selector(closePreview))
        configure(pauseButton, 35, "pause.fill", "Pause preview", #selector(togglePause))
        configure(pointer, 99, "cursorarrow", "Control the source window", #selector(togglePointer))
        setTarget(nil)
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
        let w = min(bounds.width, bounds.height * sourceRatio)
        let h = w / max(sourceRatio, 0.0001)
        let width = w / crop.width
        let height = h / crop.height
        let y = 1 - crop.maxY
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
        viewport.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        video.frame = CGRect(x: -crop.minX * width, y: -y * height, width: width, height: height)
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func setTarget(_ value: WindowTarget?) {
        target = WindowTarget.setPoint == nil ? nil : value
        pointer.isEnabled = target != nil
        pointer.toolTip = target == nil ? "Select inside a single window to control it" : "Control the source window"
    }
    private func setControl(_ value: Bool) {
        interactive = value
        pointer.contentTintColor = value ? .systemTeal : .white
        pointer.image = NSImage(systemSymbolName:value ? "cursorarrow.click.2" : "cursorarrow",accessibilityDescription:value ? "Stop controlling" : "Control source")
        pointer.toolTip = value ? "Stop controlling • Option-drag to move" : "Control the source window"
        layer?.borderColor = value ? NSColor.systemTeal.cgColor : NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.borderWidth = value ? 2 : 1
        window?.invalidateCursorRects(for:self)
    }
    @objc private func togglePointer() {
        guard !paused, target != nil else { return }
        if !interactive && !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return
        }
        setControl(!interactive)
    }
    override func resetCursorRects() {
        addCursorRect(bounds,cursor:interactive ? .arrow : .openHand)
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
    private func destination(_ e:NSEvent) -> (WindowTarget,CGPoint)? {
        let p = convert(e.locationInWindow,from:nil)
        guard interactive, !paused, viewport.frame.contains(p), let target,
              let frame = target.frame(), AXIsProcessTrusted(),
              let point = WindowTarget.mapped(p,video:video.frame.offsetBy(dx:viewport.frame.minX,dy:viewport.frame.minY),window:frame) else {return nil}
        return (target,point)
    }
    override func scrollWheel(with event:NSEvent) {
        guard let (target,point) = destination(event), let wheel = event.cgEvent?.copy() else {return}
        target.send(wheel,at:point)
    }
    override func mouseDown(with event:NSEvent) {
        guard let w = window else { return }
        stretch = Stretch(w.frame,w.convertPoint(toScreen:event.locationInWindow))
        if stretch != nil { restoreSize = nil; return }
        if interactive && !event.modifierFlags.contains(.option) {
            guard let (target,point) = destination(event) else { NSSound.beep();return }
            target.click(at:point,count:event.clickCount)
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
        if event.clickCount == 2, let area = w.screen?.visibleFrame.insetBy(dx:10,dy:10) {
            let old = w.frame
            let factor = min(1.65,area.width/old.width,area.height/old.height)
            let size = restoreSize ?? CGSize(width:old.width*factor,height:old.height*factor)
            restoreSize = restoreSize == nil ? old.size : nil
            let x = max(area.minX,min(area.maxX-size.width,old.midX-size.width/2))
            let y = max(area.minY,min(area.maxY-size.height,old.midY-size.height/2))
            NSAnimationContext.runAnimationGroup { c in
                c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.23
                c.timingFunction = CAMediaTimingFunction(controlPoints:0.2,0.85,0.22,1)
                w.animator().setFrame(CGRect(origin:CGPoint(x:x,y:y),size:size),display:true)
            }
        } else { w.performDrag(with:event) }
    }
    override func mouseDragged(with event:NSEvent) {
        guard let stretch, let w = window, let screen = w.screen else {return}
        let frame = stretch.resized(w.convertPoint(toScreen:event.locationInWindow),minWidth:w.contentMinSize.width,screen:screen.visibleFrame)
        w.setFrame(frame,display:true)
    }
    override func mouseUp(with event:NSEvent) {
        stretch = nil
        fade(bounds.contains(convert(event.locationInWindow,from:nil)))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hover = area
    }
    private func fade(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
            controls.animator().setFrameOrigin(CGPoint(x:22,y:bounds.height - (visible || paused ? 42 : 37)))
            CATransaction.begin()
            CATransaction.setAnimationDuration(context.duration)
            grips.opacity = visible || stretch != nil ? 0.95 : 0
            CATransaction.commit()
            controls.animator().alphaValue = visible || paused ? 1 : 0
        }
    }
    override func mouseEntered(with event: NSEvent) { fade(true) }
    override func mouseExited(with event: NSEvent) { fade(false) }
    @objc private func closePreview() { onClose?() }
    @objc private func reselect() { onReselect?() }
    func setPaused(_ value: Bool) {
        if value && interactive { setControl(false) }
        paused = value
        pointer.isEnabled = !value && target != nil
        let title = value ? "Resume preview" : "Pause preview"
        pauseButton.image = NSImage(systemSymbolName: value ? "play.fill" : "pause.fill", accessibilityDescription: title)
        pauseButton.toolTip = title
        fade(window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false)
    }
    @objc private func togglePause() {
        onPause?(!paused)
    }
}
