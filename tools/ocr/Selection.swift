import AppKit

// Draw at the display scale, with a dark outline for bright backgrounds.
private let targetCursor: NSCursor = {
    let size = NSSize(width: 32, height: 32)
    let image = NSImage(size: size, flipped: false) { _ in
        let path = NSBezierPath(ovalIn: NSRect(x: 10, y: 10, width: 12, height: 12))
        for v in [3, 29] {
            let gap: CGFloat = v < 16 ? 15 : 17
            path.move(to: NSPoint(x: gap, y: 16))
            path.line(to: NSPoint(x: v, y: 16))
            path.move(to: NSPoint(x: 16, y: gap))
            path.line(to: NSPoint(x: 16, y: v))
        }
        NSColor.black.withAlphaComponent(0.65).setStroke()
        path.lineWidth = 2.5
        path.stroke()
        NSColor.white.setStroke()
        path.lineWidth = 1.25
        path.stroke()
        return true
    }
    return NSCursor(image: image, hotSpot: NSPoint(x: 16, y: 16))
}()

final class Selection: NSView {
    private let shade = CAShapeLayer()
    private let border = CALayer()
    private let badge = NSView()
    private let label = NSTextField(labelWithString: "")
    private var start: NSPoint?
    private var pendingRelease: DispatchWorkItem?
    // A window can receive mouseUp while Quartz still reports a held button.
    var leftButtonDown: () -> Bool = {
        CGEventSource.buttonState(.hidSystemState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .left)
    }
    private(set) var box = NSRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shade.frame = bounds
        shade.fillRule = .evenOdd
        shade.fillColor = NSColor.black.withAlphaComponent(0.4).cgColor
        shade.path = CGPath(rect: bounds, transform: nil)
        layer?.addSublayer(shade)
        border.borderWidth = 2
        border.borderColor = NSColor.white.cgColor
        border.isHidden = true
        layer?.addSublayer(border)
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
        badge.layer?.cornerRadius = 5
        badge.isHidden = true
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.maximumNumberOfLines = 2
        label.alignment = .right
        badge.addSubview(label)
        addSubview(badge)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved,
            .mouseEnteredAndExited, .cursorUpdate], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func resetCursorRects() { addCursorRect(bounds, cursor: targetCursor) }
    override func cursorUpdate(with event: NSEvent) { targetCursor.set() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { finish(2) }

    func hover(_ point: NSPoint) {
        guard start == nil, bounds.contains(point) else { return }
        showNumbers(Int(point.x), Int(bounds.height - point.y), at: point)
    }
    override func mouseEntered(with event: NSEvent) {
        targetCursor.set()
        hover(event.locationInWindow)
    }
    override func mouseMoved(with event: NSEvent) {
        if start == nil {
            hover(event.locationInWindow)
        } else if leftButtonDown() {
            mouseDragged(with: event)
        }
    }
    override func mouseExited(with event: NSEvent) { badge.isHidden = true }

    private func showNumbers(_ first: Int, _ second: Int, at point: NSPoint) {
        let text = "\(first)\n\(second)"
        if label.stringValue != text {
            label.stringValue = text
            let width = CGFloat(max(String(first).count, String(second).count)) * 8 + 4
            label.frame = NSRect(x: 4, y: 3, width: width, height: 31)
            badge.setFrameSize(NSSize(width: width + 8, height: 37))
        }
        let size = badge.frame.size
        let x = point.x + 12 + size.width > bounds.width ? point.x - size.width - 12 : point.x + 12
        let y = point.y < size.height + 6 ? point.y + 12 : point.y - size.height - 4
        badge.setFrameOrigin(NSPoint(x: min(max(0,x), bounds.width - size.width),
                                     y: min(max(0,y), bounds.height - size.height)))
        badge.isHidden = false
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        pendingRelease?.cancel()
        pendingRelease = nil
        if start == nil { start = event.locationInWindow }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        pendingRelease?.cancel()
        pendingRelease = nil
        let p = event.locationInWindow
        box = NSRect(x: min(start.x,p.x), y: min(start.y,p.y),
                     width: abs(p.x-start.x), height: abs(p.y-start.y)).intersection(bounds)
        // Update the cutout and border without repainting a full screen per move.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = CGMutablePath()
        mask.addRect(bounds)
        if !box.isEmpty { mask.addRect(box) }
        shade.path = mask
        border.frame = box.insetBy(dx: -1, dy: -1)
        border.isHidden = box.isEmpty
        showNumbers(Int(box.width), Int(box.height), at: p)
        CATransaction.commit()
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        mouseDragged(with: event)
        guard !leftButtonDown() else { return }
        let release = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRelease = nil
            // Require another release event if the button is still held.
            guard !self.leftButtonDown() else { return }
            guard let window = self.window, !self.box.isEmpty else { finish(2) }
            self.start = nil
            capture(window.convertToScreen(self.box))
        }
        pendingRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50), execute: release)
    }
}
