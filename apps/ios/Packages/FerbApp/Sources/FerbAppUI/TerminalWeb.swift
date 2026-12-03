import FerbAppModel
import SwiftUI
import UIKit
import WebKit

// Terminal's page on the iPhone (HAND-730, PHN-857, T-1367): the owner's experiment's xterm.js page (index.html with
// xterm.js and its fit add-on, offline in the app) in a web view that never takes the keyboard, and a 1×1 point hidden
// text view that has it, running the experiment's prefix diff (LiveInput). Its traps stay fixed: bytes reach xterm.js
// as a Uint8Array (the page's writeB64), the page's font list falls back to Apple Symbols, the web view never takes
// the keyboard (its own text field is read-only in the page, its text interaction is off, and the hidden field keeps
// the keyboard while live typing is on), and pastes go as pastes (the Mac brackets them and gives Enter its 28 ms).

/// The page's bridge: index.html calls window.AndroidBridge (the experiment's Android name, kept so both phones load the
/// same page); here it posts to this handler.
private let bridgeScript = """
window.AndroidBridge = {
  onReady: function (c, r) { window.webkit.messageHandlers.ferbTerminal.postMessage({ e: 'ready', cols: c, rows: r }); },
  onTerminalResize: function (c, r) { window.webkit.messageHandlers.ferbTerminal.postMessage({ e: 'resize', cols: c, rows: r }); },
  onInput: function (d) { window.webkit.messageHandlers.ferbTerminal.postMessage({ e: 'input', data: String(d) }); },
  onTerminalTap: function () { window.webkit.messageHandlers.ferbTerminal.postMessage({ e: 'tap' }); }
};
"""

/// Nothing in the page is selected or called out by a long press (the terminal's own scrolling and pinch stay).
private let quietScript = """
(function () {
  var s = document.createElement('style');
  s.textContent = '* { -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }';
  document.head.appendChild(s);
})();
"""

/// The folder of the bundled page.
enum TerminalAssets {
    static var folder: URL? { Bundle.module.url(forResource: "terminal", withExtension: nil) }
    static var page: URL? { folder?.appendingPathComponent("index.html") }
}

/// A web view that can't become the first responder itself (its content can still be scrolled, pinched and tapped).
final class TerminalWebKitView: WKWebView {
    override var canBecomeFirstResponder: Bool { false }
}

/// The hidden field that holds the keyboard: autocorrection and suggestions on, no capitals, no smart quotes or dashes
/// (PHN-857); every change goes through LiveInput. While `holds` it doesn't give the keyboard away, so a tap on the
/// terminal never takes it (the experiment's isFocusable = false, from this side).
final class LiveInputField: UITextView, UITextViewDelegate {
    private(set) var input = LiveInput()
    var onSend: ((LiveInput.Send) -> Void)?
    /// A hardware keyboard's arrow, Escape or Shift-Tab: these bytes (the field starts a fresh word).
    var onHardwareKey: ((String) -> Void)?
    /// The keyboard came (true) or went (false).
    var onKeyboard: ((Bool) -> Void)?
    /// Live typing is on: the field keeps the keyboard.
    var holds = false
    private var internalChange = false

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1), textContainer: nil)
        autocorrectionType = .yes
        autocapitalizationType = .none
        smartQuotesType = .no
        smartDashesType = .no
        spellCheckingType = .default
        keyboardType = .default
        // a prediction drawn inside a field nobody sees would be taken by the space bar unseen: the bar's suggestions stay
        inlinePredictionType = .no
        textColor = .clear
        tintColor = .clear
        backgroundColor = .clear
        isScrollEnabled = false
        clipsToBounds = true
        textContainerInset = .zero
        delegate = self
        accessibilityLabel = "Terminal input"
        set(LiveInput.sentinel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a coder") }

    override var canResignFirstResponder: Bool { !holds }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onKeyboard?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onKeyboard?(false) }
        return resigned
    }

    /// The keyboard for live typing.
    func showKeyboard() {
        holds = true
        _ = becomeFirstResponder()
    }

    /// The keyboard goes (⌨ again, the Draft box, the page closing).
    func hideKeyboard() {
        holds = false
        if isFirstResponder { _ = resignFirstResponder() }
    }

    /// A control key went: the keyboard starts a fresh word (the experiment's resetBuffer).
    func freshWord() {
        input.reset()
        set(LiveInput.sentinel)
    }

    func textViewDidChange(_ textView: UITextView) {
        if internalChange { return }
        // dictation's placeholder object is never typed
        let full = (textView.text ?? "").replacingOccurrences(of: "\u{FFFC}", with: "")
        let change = input.changed(full)
        if let field = change.field { set(field) }
        for s in change.sends { onSend?(s) }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        if internalChange { return }
        // The caret stays at the end, where the Mac's cursor is: a tap, a long press on the space bar or a drag never
        // gives the field a caret of its own that could drift from the terminal's (the Mac's cursor moves only by the
        // arrow keys, which start the field over). Kept: a selection that ends at the end and stays out of the
        // zero-width spaces, so deleting or typing over it is a tail edit, sent as DELs.
        let end = (textView.text as NSString? ?? "").length
        let r = textView.selectedRange
        let sentinel = (LiveInput.sentinel as NSString).length
        if NSMaxRange(r) != end || r.location < sentinel {
            internalChange = true
            textView.selectedRange = NSRange(location: end, length: 0)
            internalChange = false
        }
    }

    private func set(_ text: String) {
        internalChange = true
        self.text = text
        selectedRange = NSRange(location: (text as NSString).length, length: 0)
        internalChange = false
    }

    override var keyCommands: [UIKeyCommand]? {
        let keys: [(String, UIKeyModifierFlags, String)] = [
            (UIKeyCommand.inputUpArrow, [], "up"), (UIKeyCommand.inputDownArrow, [], "down"),
            (UIKeyCommand.inputLeftArrow, [], "left"), (UIKeyCommand.inputRightArrow, [], "right"),
            (UIKeyCommand.inputEscape, [], "escape"), ("\t", .shift, "shiftTab"),
        ]
        return keys.map { input, flags, name in
            let c = UIKeyCommand(title: "", image: nil, action: #selector(hardwareKey(_:)), input: input, modifierFlags: flags,
                                 propertyList: name)
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }

    @objc private func hardwareKey(_ command: UIKeyCommand) {
        guard let name = command.propertyList as? String, let bytes = TermKey.hardware[name] else { return }
        freshWord()
        onHardwareKey?(bytes)
    }
}

/// The page and the hidden field together.
final class TerminalHostView: UIView {
    let web: TerminalWebKitView
    let field = LiveInputField()

    init(configuration: WKWebViewConfiguration) {
        web = TerminalWebKitView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        // FERB's black ground, as the page's xterm theme and Android's (PHN-416)
        backgroundColor = .black
        web.isOpaque = false
        web.backgroundColor = backgroundColor
        web.scrollView.backgroundColor = backgroundColor
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        addSubview(web)
        // under the page, never seen: it only holds the keyboard
        insertSubview(field, belowSubview: web)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a coder") }

    override func layoutSubviews() {
        super.layoutSubviews()
        web.frame = bounds
        field.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        // leaving the screen: the field gives the keyboard back
        if newWindow == nil { field.hideKeyboard() }
        super.willMove(toWindow: newWindow)
    }
}

/// The page's calls and the model's writes (Android's TerminalController): writes wait until the page says it is ready,
/// then go in order.
@MainActor
final class TerminalPageController: NSObject, TermDisplay, WKNavigationDelegate {
    private(set) var host: TerminalHostView!
    private var ready = false
    private var pendingClear = false
    private var pending: [String] = []
    private var pendingFixed: TermSize?? = nil
    var onReady: ((Int, Int) -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onInput: ((String) -> Void)?
    var onTap: (() -> Void)?

    override init() {
        super.init()
        let config = WKWebViewConfiguration()
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.addUserScript(WKUserScript(source: quietScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        content.add(WeakHandler(self), name: "ferbTerminal")
        config.userContentController = content
        config.preferences.isTextInteractionEnabled = false
        config.suppressesIncrementalRendering = false
        config.websiteDataStore = .nonPersistent()
        host = TerminalHostView(configuration: config)
        host.web.navigationDelegate = self
        if let page = TerminalAssets.page, let folder = TerminalAssets.folder {
            host.web.loadFileURL(page, allowingReadAccessTo: folder)
        } else {
            AppLog.i("terminal: the page is missing from the app")
        }
    }

    // the page's own load, in the app's log (never what the terminal shows)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { AppLog.i("terminal: page loaded") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        AppLog.i("terminal: page failed: \((error as NSError).domain) \((error as NSError).code)")
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        AppLog.i("terminal: page failed to start: \((error as NSError).domain) \((error as NSError).code)")
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { AppLog.i("terminal: page's process ended") }

    /// Measure again and say the size (the page's fitNow): a page shown again attaches with it.
    func fitNow() {
        guard ready else { return }
        js("window.TermApi && window.TermApi.fitNow()")
    }

    fileprivate func received(_ body: Any) {
        guard let m = body as? [String: Any], let e = m["e"] as? String else { return }
        switch e {
        case "ready":
            AppLog.i("terminal: page ready")
            ready = true
            if pendingClear { js("window.TermApi && window.TermApi.resetAndWriteB64('')") }
            for b in pending { js("window.TermApi && window.TermApi.writeB64('\(b)')") }
            pendingClear = false
            pending = []
            if let f = pendingFixed { js(Self.fixedCall(f)) }
            pendingFixed = nil
            onReady?(Self.int(m["cols"]), Self.int(m["rows"]))
        case "resize": onResize?(Self.int(m["cols"]), Self.int(m["rows"]))
        case "input": if let d = m["data"] as? String { onInput?(d) }
        case "tap": onTap?()
        default: break
        }
    }

    private static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }

    private func js(_ source: String) {
        host.web.evaluateJavaScript(source, completionHandler: nil)
    }

    /// Only the base64 alphabet reaches the page's source text (a frame can never become script).
    static func isBase64(_ s: String) -> Bool {
        s.utf8.allSatisfy { c in
            (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x2B || c == 0x2F || c == 0x3D
        }
    }

    // TermDisplay

    func clear() {
        if ready { js("window.TermApi && window.TermApi.resetAndWriteB64('')") } else {
            pendingClear = true
            pending = []
        }
    }

    func write(base64: String) {
        guard !base64.isEmpty, Self.isBase64(base64) else { return }
        if ready { js("window.TermApi && window.TermApi.writeB64('\(base64)')") } else { pending.append(base64) }
    }

    func replayed() {
        guard ready else { return }
        js("window.TermApi && (window.TermApi.scrollToBottom(), window.TermApi.fitNow())")
    }

    func scrollToBottom() {
        guard ready else { return }
        js("window.TermApi && window.TermApi.scrollToBottom()")
    }

    func fixedSize(_ size: TermSize?) {
        if ready { js(Self.fixedCall(size)) } else { pendingFixed = .some(size) }
    }

    /// The page's Mac Width call: the Mac's columns and rows, or 0, 0 to fit the phone.
    private static func fixedCall(_ size: TermSize?) -> String {
        let cols = min(max(size?.cols ?? 0, 0), 1000), rows = min(max(size?.rows ?? 0, 0), 1000)
        return "window.TermApi && window.TermApi.setFixedSize(\(cols), \(rows))"
    }

    func adjustFontSize(_ delta: Int) {
        guard ready else { return }
        js("window.TermApi && window.TermApi.adjustFontSize(\(delta))")
    }
}

/// The content controller keeps its handlers: this one doesn't keep the page's controller.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var owner: TerminalPageController?
    init(_ owner: TerminalPageController) { self.owner = owner }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { owner?.received(body) }
    }
}

/// The page in SwiftUI.
struct TerminalWebView: UIViewRepresentable {
    let controller: TerminalPageController

    func makeUIView(context: Context) -> TerminalHostView { controller.host }
    func updateUIView(_ view: TerminalHostView, context: Context) {}
    static func dismantleUIView(_ view: TerminalHostView, coordinator: ()) {
        view.field.hideKeyboard()
    }
}
