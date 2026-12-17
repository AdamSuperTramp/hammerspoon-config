import AppKit
import ScreenCaptureKit
import Vision

// The test drives the same capture and recognition path on a known panel.
// Never send test text to the user's clipboard.
let testing = CommandLine.arguments.dropFirst().first == "--self-test"
let app = NSApplication.shared
let sample = "屏幕文字识别 Hello 2026"
let testLines = ["This paragraph wraps across", "two lines of text."]
let multiline = testing && CommandLine.arguments.contains("--multiline")
var panels: [NSPanel] = []
var fixture: NSPanel?
var capturing = false

func finish(_ code: Int32) -> Never {
    panels.forEach { $0.orderOut(nil) }
    fixture?.orderOut(nil)
    exit(code)
}

func recognize(_ image: CGImage) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
    request.usesLanguageCorrection = true
    request.automaticallyDetectsLanguage = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    let blocks = (request.results ?? []).compactMap { item -> TextBox? in
        guard let text = item.topCandidates(1).first?.string else { return nil }
        let r = VNImageRectForNormalizedRect(item.boundingBox, image.width, image.height)
        return TextBox(text: text, rect: CGRect(x: r.minX, y: CGFloat(image.height) - r.maxY,
                                                width: r.width, height: r.height))
    }
    return formattedText(blocks)
}

func copyText(_ text: String, to board: NSPasteboard) -> Int32 {
    guard !text.isEmpty else { return 3 }
    board.clearContents()
    return board.setString(text, forType: .string) ? 0 : 5
}

func capture(_ rect: CGRect) {
    guard !capturing else { return }
    capturing = true
    panels.forEach { $0.orderOut(nil) }
    guard rect.width >= 3, rect.height >= 3, let primary = NSScreen.screens.first else { finish(2) }
    // AppKit uses a bottom-left origin, ScreenCaptureKit uses top-left.
    let area = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY,
                      width: rect.width, height: rect.height).integral
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        SCScreenshotManager.captureImage(in: area) { image, error in
            guard let image, error == nil else { DispatchQueue.main.async { finish(4) }; return }
            let text = try? recognize(image)
            DispatchQueue.main.async {
                guard let text else { finish(6) }
                if testing {
                    let board = NSPasteboard.withUniqueName()
                    board.setString("keep", forType: .string)
                    let ok = copyText("", to: board) == 3 && board.string(forType: .string) == "keep"
                        && copyText(text, to: board) == 0 && board.string(forType: .string) == (multiline ? testLines.joined(separator: " ") : sample)
                    board.releaseGlobally()
                    finish(ok ? 0 : 7)
                }
                finish(copyText(text, to: .general))
            }
        }
    }
}

final class Overlay: NSPanel {
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(2) }
    }
    override func cancelOperation(_ sender: Any?) { finish(2) }
}

app.setActivationPolicy(.accessory)
guard CGPreflightScreenCaptureAccess() else { exit(4) }
if testing {
    let index = Int(CommandLine.arguments.dropFirst(2).first ?? "0") ?? -1
    guard NSScreen.screens.indices.contains(index) else { exit(7) }
    let screen = NSScreen.screens[index]
    let frame = NSRect(x: screen.frame.midX - 285, y: screen.frame.midY - 50, width: 570, height: 100)
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .white
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.hidesOnDeactivate = false
    for (line, text) in (multiline ? testLines : [sample]).enumerated() {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: multiline ? 30 : 36)
        label.textColor = .black
        label.frame = NSRect(x: 20, y: multiline ? 51 - line*40 : 24, width: 530, height: 42)
        panel.contentView?.addSubview(label)
    }
    panel.orderFrontRegardless()
    fixture = panel
}
func showSelection() {
    for screen in NSScreen.screens {
        let panel = Overlay(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.acceptsMouseMovedEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = .screenSaver
        panel.contentView = Selection(frame: NSRect(origin: .zero, size: screen.frame.size))
        panel.orderFrontRegardless()
        panels.append(panel)
    }
    let active = panels.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? panels.first
    active?.makeKey()
    if let active, let view = active.contentView as? Selection {
        view.hover(active.mouseLocationOutsideOfEventStream)
    }
    if let fixture {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let panel = panels.first(where: { $0.frame.contains(fixture.frame) }),
                  let view = panel.contentView as? Selection else { finish(7) }
            let r = panel.convertFromScreen(fixture.frame)
            // Only local events, no system-wide clicks or clipboard writes.
            func send(_ type: NSEvent.EventType, _ point: NSPoint) {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1) else { finish(7) }
                panel.sendEvent(event)
            }
            view.leftButtonDown = { false }
            let middle = NSPoint(x: r.midX, y: r.midY)
            send(.leftMouseDown, NSPoint(x: r.maxX, y: r.maxY))
            send(.leftMouseDragged, middle)
            send(.leftMouseUp, middle)
            guard !capturing else { finish(7) }
            send(multiline ? .leftMouseDragged : .leftMouseDown, middle)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                guard !capturing else { finish(7) }
                // Simulate a false release, either at mouseUp or during debounce.
                view.leftButtonDown = { !multiline }
                send(.leftMouseUp, middle)
                view.leftButtonDown = { true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    guard !capturing else { finish(7) }
                    send(.leftMouseDown, middle)
                    send(.leftMouseDragged, r.origin)
                    view.leftButtonDown = { false }
                    send(.leftMouseUp, r.origin)
                    guard !capturing, view.box == r else { finish(7) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        guard capturing else { finish(7) }
                    }
                }
            }
        }
    }
}
showSelection()
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { finish(2) }
app.run()
