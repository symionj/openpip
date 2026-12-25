import AppKit

@MainActor
final class Picker {
    private var panels: [SelectionPanel] = []
    private var reply: ((NSScreen?, CGRect) -> Void)?

    var isActive: Bool { reply != nil }

    func start(_ completion: @escaping (NSScreen?, CGRect) -> Void) {
        cancel()
        reply = completion
        NotificationCenter.default.addObserver(self, selector: #selector(cancel),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let pointer = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary, .ignoresCycle]
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.acceptsMouseMovedEvents = true
            panel.setFrame(screen.frame, display: false)
            let view = SelectionSurface(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.finish = { [weak self] area in
                guard let area else { self?.cancel(); return }
                self?.finish(screen, area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
            }
            panel.contentView = view
            panel.makeFirstResponder(view)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        guard let active = panels.first(where: { $0.frame.contains(pointer) }) ?? panels.first else {
            cancel()
            return
        }
        active.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    @objc func cancel() { finish(nil, .zero) }

    private func finish(_ screen: NSScreen?, _ area: CGRect) {
        guard let completion = reply else { return }
        reply = nil
        NotificationCenter.default.removeObserver(self)
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        completion(screen, area)
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { contentView?.cancelOperation(nil) }
        else { super.keyDown(with: event) }
    }
}

private final class SelectionSurface: NSView {
    var finish: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var tip = CGPoint.zero
    private var area: CGRect? {
        guard let a = anchor else { return nil }
        return CGRect(x: min(a.x, tip.x), y: min(a.y, tip.y),
                      width: abs(a.x - tip.x), height: abs(a.y - tip.y))
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }
    override func rightMouseDown(with event: NSEvent) { finish?(nil) }
    override func cancelOperation(_ sender: Any?) { finish?(nil) }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: max(0, min(bounds.width, p.x.rounded())),
                       y: max(0, min(bounds.height, p.y.rounded())))
    }

    override func mouseDown(with event: NSEvent) {
        tip = point(event)
        anchor = tip
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        tip = point(event)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        tip = point(event)
        guard let rect = area, rect.width >= 4, rect.height >= 4 else {
            anchor = nil
            needsDisplay = true
            return
        }
        finish?(rect)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let mask = NSBezierPath(rect: bounds)
        mask.windingRule = .evenOdd
        if let rect = area { mask.appendRect(rect) }
        NSColor.black.withAlphaComponent(0.31).setFill()
        mask.fill()

        if let rect = area {
            let outline = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
            NSColor.white.setStroke()
            outline.lineWidth = 1
            outline.stroke()
            badge("\(Int(rect.width)) × \(Int(rect.height))", near: tip)
        } else {
            badge("Drag to pin an area    ·    Esc to cancel", near: nil)
        }
    }

    private func badge(_ text: String, near point: CGPoint?) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attrs)
        let w = ceil(size.width) + 26, h = ceil(size.height) + 14
        var x = (bounds.width - w) / 2, y = bounds.maxY - h - 74
        if let p = point {
            x = p.x + 16
            if x + w > bounds.maxX - 8 { x = p.x - w - 16 }
            y = p.y - h - 14
            if y < 8 { y = p.y + 14 }
        }
        let frame = CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
        NSColor(white: 0.08, alpha: 0.9).setFill()
        let pill = NSBezierPath(roundedRect: frame, xRadius: h / 2, yRadius: h / 2)
        pill.fill()
        NSColor.white.withAlphaComponent(0.23).setStroke()
        pill.lineWidth = 0.75
        pill.stroke()
        text.draw(at: CGPoint(x: frame.minX + 13, y: frame.minY + 7), withAttributes: attrs)
    }
}
