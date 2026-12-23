// Instances - native macOS app for the odoo-cli dashboard.
// A real window (own Dock icon, menus, full screen) showing the local
// dashboard served by ~/.odoo-cli/odooweb/server.py on 127.0.0.1:8765.
//
// Build:  ~/.odoo-cli/odooweb/app/build.sh

import Cocoa
import WebKit

let home = FileManager.default.homeDirectoryForCurrentUser.path
let port = ProcessInfo.processInfo.environment["ODOOWEB_PORT"] ?? "8765"
let baseURL = URL(string: "http://127.0.0.1:\(port)/")!
let cliHome = ProcessInfo.processInfo.environment["ODOO_CLI_HOME"] ?? "\(home)/.odoo-cli"

final class AppDelegate: NSObject, NSApplicationDelegate, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var web: WKWebView!

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()

        let cfg = WKWebViewConfiguration()
        // Zen mode in the page asks the window to go full screen (native, same window)
        cfg.userContentController.add(self, name: "native")
        cfg.websiteDataStore = .default()                       // keeps settings (localStorage)
        web = WKWebView(frame: .zero, configuration: cfg)
        web.uiDelegate = self
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")          // no white flash
        web.allowsBackForwardNavigationGestures = false
        if #available(macOS 13.3, *) { web.isInspectable = true }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Instances"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0x16/255, green: 0x12/255, blue: 0x15/255, alpha: 1)
        window.minSize = NSSize(width: 980, height: 600)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.contentView = web
        window.center()
        window.setFrameAutosaveName("AdminOdooMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        startServerThenLoad()
    }

    // Start the dashboard server (odooweb start) if it is not up, then load.
    func startServerThenLoad(attempt: Int = 0) {
        ping { ok in
            if ok { self.web.load(URLRequest(url: baseURL)); return }
            if attempt == 0 {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = ["\(cliHome)/bin/odooweb", "start"]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
            }
            if attempt > 40 {
                self.web.loadHTMLString("""
                  <body style="background:#161215;color:#E9E0E3;font:15px -apple-system;padding:60px">
                  <h2>Instances server did not start</h2>
                  <p>Run <code>odooweb restart</code> in Terminal and see <code>~/.odoo-cli/run/odooweb.log</code>.</p></body>
                  """, baseURL: nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.startServerThenLoad(attempt: attempt + 1) }
        }
    }

    func ping(_ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/ping"))
        req.timeoutInterval = 1
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { done(ok) }
        }.resume()
    }

    // Single window app: closing it quits; clicking the Dock icon re-shows it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); return true
    }

    // Links to anything other than the dashboard open in the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = action.request.url, u.host != "127.0.0.1", u.host != "localhost",
           u.scheme == "http" || u.scheme == "https" {
            NSWorkspace.shared.open(u); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    // Server went away (e.g. "odooweb stop"): start it again and reload.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.startServerThenLoad() }
    }

    // JavaScript alert / confirm as native sheets
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = "Instances"; a.informativeText = message
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        let lines = message.components(separatedBy: "\n")
        a.messageText = lines.first ?? "Are you sure?"
        a.informativeText = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        if message.contains("SAVE") || message.lowercased().contains("stop all") { a.alertStyle = .critical }
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn) }
    }

    // messages from the page: {"fullscreen": true/false}
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let on = body["fullscreen"] as? Bool else { return }
        if on != window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }
    func tellPage(_ on: Bool) {
        web.evaluateJavaScript("window.__nativeFullscreen && window.__nativeFullscreen(\(on))", completionHandler: nil)
    }
    func windowDidEnterFullScreen(_ n: Notification) { tellPage(true) }
    func windowDidExitFullScreen(_ n: Notification) { tellPage(false) }

    @objc func reload(_ sender: Any?) { web.reloadFromOrigin() }
    @objc func openInBrowser(_ sender: Any?) { NSWorkspace.shared.open(baseURL) }
    @objc func palette(_ sender: Any?) {
        web.evaluateJavaScript("document.getElementById('cmd-palette-btn').click()", completionHandler: nil)
    }

    func buildMenu() {
        let main = NSMenu()
        func item(_ menu: NSMenu, _ title: String, _ sel: Selector?, _ key: String, _ mods: NSEvent.ModifierFlags = .command) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            menu.addItem(i)
        }
        let appMenu = NSMenu()
        item(appMenu, "About Instances", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")
        appMenu.addItem(.separator())
        item(appMenu, "Hide Instances", #selector(NSApplication.hide(_:)), "h")
        item(appMenu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        appMenu.addItem(.separator())
        item(appMenu, "Quit Instances", #selector(NSApplication.terminate(_:)), "q")

        let edit = NSMenu(title: "Edit")
        item(edit, "Undo", Selector(("undo:")), "z")
        item(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        item(edit, "Cut", #selector(NSText.cut(_:)), "x")
        item(edit, "Copy", #selector(NSText.copy(_:)), "c")
        item(edit, "Paste", #selector(NSText.paste(_:)), "v")
        item(edit, "Select All", #selector(NSText.selectAll(_:)), "a")

        let view = NSMenu(title: "View")
        item(view, "Reload", #selector(reload(_:)), "r")
        item(view, "Command Palette", #selector(palette(_:)), "k")
        item(view, "Open in Browser", #selector(openInBrowser(_:)), "")
        view.addItem(.separator())
        item(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let win = NSMenu(title: "Window")
        item(win, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        item(win, "Zoom", #selector(NSWindow.performZoom(_:)), "")
        item(win, "Close", #selector(NSWindow.performClose(_:)), "w")

        for (title, menu) in [("Instances", appMenu), ("Edit", edit), ("View", view), ("Window", win)] {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            top.submenu = menu
            main.addItem(top)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
