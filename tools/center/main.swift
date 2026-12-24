import AppKit
import WebKit

// AppKit routes command equivalents before WebKit receives a keydown.
final class SettingsWindow: NSWindow {
    // Capture only inside this window while the user explicitly records a shortcut.
    var recording = false
    private func capture(_ event: NSEvent) -> Bool {
        guard recording, let web = contentView as? WKWebView else { return false }
        if event.type == .keyUp { return true }
        guard event.type == .keyDown || event.type == .flagsChanged else { return false }
        if event.type == .keyDown && event.isARepeat { return true }
        let code = event.type == .keyDown ? Int(event.keyCode) : -1
        let flags = event.modifierFlags.rawValue & 0xffff
        web.evaluateJavaScript("recordKey(\(code),\(flags))")
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if !capture(event) { super.sendEvent(event) }
    }

    override func resignKey() {
        if recording {
            recording = false
            (contentView as? WKWebView)?.evaluateJavaScript("stopRecording()")
        }
        super.resignKey()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if capture(event) { return true }
        if event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command,
           let web = contentView as? WKWebView {
            switch event.charactersIgnoringModifiers {
            case "w": performClose(nil)
            case "m": performMiniaturize(nil)
            case "s": web.evaluateJavaScript("if (!document.querySelector('dialog[open]')) save()")
            case "f": web.evaluateJavaScript("if (!document.querySelector('dialog[open]')) { search.focus(); search.select() }")
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// One short-lived window. Only the parent task's pipes carry preferences.
final class Center: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let window: NSWindow
    let web: WKWebView

    override init() {
        let screens = NSScreen.screens
        let screen = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let f = screen.visibleFrame
        let w = min(900, f.width - 32), h = min(660, f.height - 56)
        let rect = NSRect(x: f.midX-w/2, y: f.midY-h/2, width: w, height: h)
        window = SettingsWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        cfg.userContentController.add(self, name: "settingsCenter")
        web.navigationDelegate = self
        window.title = "Hammerspoon · 功能中心"
        window.contentMinSize = NSSize(width: 580, height: 390)
        window.contentView = web
        window.delegate = self
        window.isReleasedWhenClosed = false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        focus()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if window.isMiniaturized { window.deminiaturize(nil) }
    }

    func focus() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        focus()
        send(["action": "ready"])
    }

    func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let data = message.body as? [String: Any] else { return }
        if data["action"] as? String == "recordShortcut" {
            (window as? SettingsWindow)?.recording = window.isKeyWindow && data["active"] as? Bool == true
        } else if data["action"] as? String == "close" { window.close() }
        else { send(data) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        web.evaluateJavaScript("requestClose()") { [weak self] _, error in
            if error != nil { self?.window.close() }
        }
        return false
    }

    // Dock Quit and Command-Q must honor the same unsaved-changes dialog.
    private var closing = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if closing { return .terminateNow }
        focus()
        window.performClose(nil)
        return .terminateCancel
    }

    func finish() {
        closing = true
        NSApp.terminate(nil)
    }

    func windowWillClose(_ notification: Notification) { finish() }

    func receive(_ line: String) {
        guard let item = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let action = item["action"] as? String else { return }
        switch action {
        case "focus":
            focus()
            if (item["value"] as? [String: Any])?["page"] as? Int == 9 {
                web.evaluateJavaScript("openNative()")
            }
        case "close": window.close()
        case "nativeResult", "warn", "updateStatus", "saved":
            web.callAsyncJavaScript("window[method](value)",
                arguments: ["method": action, "value": item["value"] ?? ""],
                in: nil, in: .page, completionHandler: nil)
        default: break
        }
    }
}

guard CommandLine.arguments.count == 2, let initial = readLine(),
      let template = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
else { exit(1) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.hammerspoon.Hammerspoon") {
    app.applicationIconImage = NSWorkspace.shared.icon(forFile: url.path)
}
let center = Center()
app.delegate = center
let bar = NSMenu()
func submenu(_ name: String) -> NSMenu {
    let item = bar.addItem(withTitle: name, action: nil, keyEquivalent: "")
    let menu = NSMenu(title: name)
    item.submenu = menu
    return menu
}
let applicationMenu = submenu("功能中心")
applicationMenu.addItem(withTitle: "隐藏功能中心", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
applicationMenu.addItem(withTitle: "退出功能中心", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let menu = submenu("编辑")
for (name, selector, key) in [("全选", #selector(NSText.selectAll(_:)), "a"),
                             ("复制", #selector(NSText.copy(_:)), "c"),
                             ("粘贴", #selector(NSText.paste(_:)), "v"),
                             ("剪切", #selector(NSText.cut(_:)), "x")] {
    menu.addItem(withTitle: name, action: selector, keyEquivalent: key)
}
let windows = submenu("窗口")
windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
windows.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
app.windowsMenu = windows
app.mainMenu = bar
center.web.loadHTMLString(template.replacingOccurrences(of: "__INITIAL__", with: initial), baseURL: nil)
DispatchQueue.global(qos: .utility).async {
    while let line = readLine() {
        DispatchQueue.main.async { center.receive(line) }
    }
    DispatchQueue.main.async { center.finish() }
}
app.run()
