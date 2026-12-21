import SwiftUI
import WebKit

/// Păstrează câte un WKWebView pentru fiecare fereastră, ca paginile să nu se
/// reîncarce când SwiftUI redesenează desktopul.
@MainActor
final class WebViewPool: NSObject, WKUIDelegate {
    private var views: [UUID: WKWebView] = [:]

    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    func webView(for id: UUID) -> WKWebView {
        if let existing = views[id] { return existing }

        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        // Click-urile noastre sunt sintetice, deci nu contează ca gest al utilizatorului.
        configuration.mediaTypesRequiringUserActionForPlayback = []

        configuration.userContentController.addUserScript(
            WKUserScript(source: WebInput.pageShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let web = make(configuration)
        views[id] = web
        return web
    }

    private func make(_ configuration: WKWebViewConfiguration) -> WKWebView {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        web.customUserAgent = Self.desktopUserAgent
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        return web
    }

    func existing(for id: UUID) -> WKWebView? {
        views[id]
    }

    func remove(_ id: UUID) {
        guard let web = views[id] else { return }
        web.stopLoading()
        web.removeFromSuperview()
        views[id] = nil
    }

    /// Primește un WKWebView nou și îi face o fereastră pe desktop.
    var onPopup: ((UUID, URL?) -> Void)?
    var onClose: ((UUID) -> Void)?

    func webViewDidClose(_ webView: WKWebView) {
        if let id = views.first(where: { $0.value === webView })?.key { onClose?(id) }
    }

    // Linkurile apăsate rămân în aceeași fereastră. Ferestrele cerute de pagină (de obicei
    // autentificarea) se deschid separat, altfel pagina care le-a cerut pierde răspunsul.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        if navigationAction.navigationType == .linkActivated {
            webView.load(navigationAction.request)
            return nil
        }
        // Cel mult câteva ferestre, ca o pagină să nu umple ecranul.
        guard views.count < 16 else { return nil }
        let id = UUID()
        let popup = make(configuration)
        views[id] = popup
        onPopup?(id, navigationAction.request.url)
        return popup
    }

    // MARK: Întrebările paginilor apar pe telefon

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let what: String
        switch type {
        case .camera: what = "camera"
        case .microphone: what = "microfonul"
        default: what = "camera și microfonul"
        }
        PhonePrompts.shared.confirm(title: "\(origin.host) vrea să folosească \(what)", message: nil,
                                    yes: "Permite", no: "Nu permite") { decisionHandler($0 ? .grant : .deny) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        PhonePrompts.shared.confirm(title: frame.securityOrigin.host, message: message, yes: "OK", no: nil) { _ in
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        PhonePrompts.shared.confirm(title: frame.securityOrigin.host, message: message, yes: "OK", no: "Renunță",
                                    completion: completionHandler)
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        PhonePrompts.shared.pickFiles(multiple: parameters.allowsMultipleSelection, completion: completionHandler)
    }
}

/// Afișează în SwiftUI un WKWebView deja existent.
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .white
        container.clipsToBounds = true
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if webView.superview !== container {
            attach(to: container)
        }
    }

    private func attach(to container: UIView) {
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(webView)
    }
}

/// Monitorul extern nu primește atingeri, așa că trimitem click-urile, scroll-ul
/// și textul în pagină prin JavaScript, la coordonatele cursorului.
/// O tastă apăsată pe tastatura fizică, așa cum o descriem paginilor web.
struct KeyStroke: Equatable {
    var name: String
    var code: String
    var keyCode: Int
    var command = false, control = false, shift = false, option = false
}

@MainActor
enum WebInput {
    enum Phase: String { case down, move, up }

    /// Rulează înaintea paginii: controllerul de joc și captura cursorului nostru.
    static let pageShim = """
    (() => {
      if (window.__pdPad) { return; }
      const native = navigator.getGamepads ? navigator.getGamepads.bind(navigator) : () => [];
      let pad = null;
      const fire = (type, gamepad) => {
        const event = new Event(type);
        Object.defineProperty(event, 'gamepad', { value: gamepad });
        window.dispatchEvent(event);
      };
      window.__pdPad = (axes, buttons) => {
        if (!axes) {
          const old = pad;
          pad = null;
          if (old) { fire('gamepaddisconnected', Object.assign({}, old, { connected: false })); }
          return;
        }
        const isNew = !pad;
        pad = { id: 'Xbox 360 Controller (XInput STANDARD GAMEPAD)', index: 0, connected: true, mapping: 'standard',
                timestamp: performance.now(), axes: axes, vibrationActuator: null,
                buttons: buttons.map((v) => ({ pressed: v > 0.1, touched: v > 0, value: v })) };
        if (isNew) { fire('gamepadconnected', pad); }
      };
      try {
        Object.defineProperty(Navigator.prototype, 'getGamepads', {
          configurable: true, writable: true, value: () => (pad ? [pad, null, null, null] : native())
        });
      } catch (e) {}

      const proto = Element.prototype;
      const set = proto.setPointerCapture, release = proto.releasePointerCapture, has = proto.hasPointerCapture;
      proto.setPointerCapture = function (id) {
        if (window.__pdDown) { window.__pdCapture = this; return; }
        return set.call(this, id);
      };
      proto.releasePointerCapture = function (id) {
        if (window.__pdCapture === this) { window.__pdCapture = null; return; }
        return release.call(this, id);
      };
      proto.hasPointerCapture = function (id) { return window.__pdCapture === this || has.call(this, id); };
    })();
    """

    /// Mișcarea cursorului și drag-ul, ca evenimente de mouse.
    static func pointer(_ phase: Phase, on web: WKWebView, at point: CGPoint, viewSize: CGSize) {
        let body = mapPoint + """
        const under = document.elementFromPoint(cx, cy) || document.documentElement;
        const slide = (input) => {
          const box = input.getBoundingClientRect();
          const min = Number(input.min || 0), max = Number(input.max || 100);
          const ratio = Math.min(1, Math.max(0, (cx - box.left) / Math.max(1, box.width)));
          const raw = min + ratio * (max - min);
          const step = input.step === 'any' ? 0 : Number(input.step || 1);
          const value = step > 0 ? min + Math.round((raw - min) / step) * step : raw;
          Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, String(value));
          input.dispatchEvent(new Event('input', { bubbles: true }));
        };
        if (phase === 'down') { window.__pdDown = true; window.__pdCapture = null; }
        const held = !!window.__pdDown;
        const el = window.__pdCapture || under;
        const last = window.__pdLast || { x: cx, y: cy };
        const init = (extra) => Object.assign({ bubbles: true, cancelable: true, composed: true, view: window,
          clientX: cx, clientY: cy, screenX: cx, screenY: cy, movementX: cx - last.x, movementY: cy - last.y,
          button: phase === 'move' ? -1 : 0, buttons: held && phase !== 'up' ? 1 : 0,
          pointerId: 1, pointerType: 'mouse', isPrimary: true }, extra || {});
        const mouse = (target, type, extra) => target.dispatchEvent(new MouseEvent(type, init(Object.assign({ button: 0 }, extra || {}))));
        const over = window.__pdOver;
        if (over !== el) {
          if (over && over.isConnected) {
            over.dispatchEvent(new PointerEvent('pointerout', init({ relatedTarget: el })));
            mouse(over, 'mouseout', { relatedTarget: el });
            if (!over.contains(el)) { mouse(over, 'mouseleave', { bubbles: false, relatedTarget: el }); }
          }
          el.dispatchEvent(new PointerEvent('pointerover', init({ relatedTarget: over || null })));
          mouse(el, 'mouseover', { relatedTarget: over || null });
          if (!over || !el.contains(over)) { mouse(el, 'mouseenter', { bubbles: false, relatedTarget: over || null }); }
          window.__pdOver = el;
        }
        window.__pdLast = { x: cx, y: cy };
        el.dispatchEvent(new PointerEvent('pointer' + phase, init()));
        mouse(el, 'mouse' + phase);
        if (phase === 'down') {
          window.__pdRange = under.matches('input[type=range]') ? under : null;
        }
        if (window.__pdRange && held) { slide(window.__pdRange); }
        if (phase === 'up') {
          if (window.__pdRange) { window.__pdRange.dispatchEvent(new Event('change', { bubbles: true })); }
          window.__pdRange = null;
          window.__pdDown = false;
          window.__pdCapture = null;
        }
        return true;
        """
        var arguments = pointArguments(point, viewSize)
        arguments["phase"] = phase.rawValue
        run(body, on: web, arguments: arguments)
    }

    /// Taste speciale și scurtături. Dacă pagina nu le tratează, facem noi acțiunea obișnuită.
    static func key(_ key: KeyStroke, down: Bool, on web: WKWebView) {
        let body = """
        const el = document.activeElement || document.body;
        const go = el.dispatchEvent(new KeyboardEvent(type, { key: name, code: code, keyCode: keyCode, which: keyCode,
          metaKey: meta, ctrlKey: ctrl, shiftKey: shift, altKey: alt, bubbles: true, cancelable: true }));
        if (type !== 'keydown' || !go) { return true; }
        const input = el.tagName === 'INPUT' || el.tagName === 'TEXTAREA';
        if (meta) {
          const action = { c: 'copy', x: 'cut', z: shift ? 'redo' : 'undo', a: 'selectAll' }[name.toLowerCase()];
          if (action === 'selectAll' && input) { el.select(); } else if (action) { document.execCommand(action); }
          return true;
        }
        if (input && el.selectionStart !== null && !shift && (name === 'ArrowLeft' || name === 'ArrowRight')) {
          const at = name === 'ArrowLeft' ? Math.max(0, el.selectionStart - 1) : el.selectionEnd + 1;
          el.setSelectionRange(at, at);
        } else if (name.startsWith('Arrow') && (input || el.isContentEditable)) {
          const back = name === 'ArrowLeft' || name === 'ArrowUp';
          const unit = name === 'ArrowUp' || name === 'ArrowDown' ? 'line' : alt ? 'word' : 'character';
          getSelection().modify(shift ? 'extend' : 'move', back ? 'backward' : 'forward', unit);
        }
        return true;
        """
        run(body, on: web, arguments: ["type": down ? "keydown" : "keyup", "name": key.name, "code": key.code,
                                       "keyCode": key.keyCode, "meta": key.command, "ctrl": key.control,
                                       "shift": key.shift, "alt": key.option])
    }

    /// Convertește punctul din fereastră (puncte iOS) în coordonate CSS ale paginii.
    private static let mapPoint = """
    const vv = window.visualViewport;
    const sx = vv ? vv.width / w : 1;
    const sy = vv ? vv.height / h : 1;
    const cx = x * sx + (vv ? vv.offsetLeft : 0);
    const cy = y * sy + (vv ? vv.offsetTop : 0);

    """

    static func click(_ web: WKWebView, at point: CGPoint, viewSize: CGSize) {
        let body = mapPoint + """
        const el = document.elementFromPoint(cx, cy);
        if (!el) { return false; }
        const select = el.closest('select');
        if (select && !select.multiple) {
          if (select.disabled) { return false; }
          window.__pdSelect = select;
          return Array.from(select.options).map((o) => o.label);
        }
        if (el.matches('input[type=range]')) { return 'range'; }
        const base = { bubbles: true, cancelable: true, composed: true, view: window,
                       clientX: cx, clientY: cy, screenX: cx, screenY: cy, button: 0 };
        const pointerExtra = { pointerId: 1, pointerType: 'mouse', isPrimary: true };
        const fire = (type, isPointer) => {
          const init = Object.assign({}, base, { buttons: type.endsWith('down') ? 1 : 0 }, isPointer ? pointerExtra : {});
          el.dispatchEvent(isPointer ? new PointerEvent(type, init) : new MouseEvent(type, init));
        };
        fire('pointerdown', true);
        fire('mousedown', false);
        const focusTarget = el.closest('input, textarea, select, button, a[href], [contenteditable=""], [contenteditable="true"], [tabindex]') || el;
        if (typeof focusTarget.focus === 'function') { focusTarget.focus({ preventScroll: true }); }
        fire('pointerup', true);
        fire('mouseup', false);
        if (typeof el.click === 'function') { el.click(); } else { el.dispatchEvent(new MouseEvent('click', base)); }
        return true;
        """
        web.callAsyncJavaScript(body, arguments: pointArguments(point, viewSize), in: nil, in: .page) { [weak web] result in
            // Lista unui <select> s-ar deschide pe monitor, unde nu poți atinge; o arătăm pe telefon.
            if case .success(let value) = result, value as? String == "range", let web {
                pointer(.down, on: web, at: point, viewSize: viewSize)
                pointer(.up, on: web, at: point, viewSize: viewSize)
                return
            }
            guard case .success(let value) = result, let options = value as? [String], let web else { return }
            PhonePrompts.shared.choose(options) { index in
                run("""
                const el = window.__pdSelect;
                if (!el) { return false; }
                el.selectedIndex = index;
                el.dispatchEvent(new Event('input', { bubbles: true }));
                el.dispatchEvent(new Event('change', { bubbles: true }));
                return true;
                """, on: web, arguments: ["index": index])
            }
        }
    }

    static func scroll(_ web: WKWebView, at point: CGPoint, by delta: CGPoint, viewSize: CGSize) {
        let body = mapPoint + """
        const dx = ddx * sx;
        const dy = ddy * sy;
        const canScroll = (node) => {
          const style = getComputedStyle(node);
          const canY = /(auto|scroll|overlay)/.test(style.overflowY) && node.scrollHeight > node.clientHeight + 1;
          const canX = /(auto|scroll|overlay)/.test(style.overflowX) && node.scrollWidth > node.clientWidth + 1;
          return (dy !== 0 && canY) || (dx !== 0 && canX);
        };
        let el = document.elementFromPoint(cx, cy);
        while (el && el !== document.body && el !== document.documentElement) {
          if (canScroll(el)) { el.scrollBy(dx, dy); return true; }
          el = el.parentElement;
        }
        window.scrollBy(dx, dy);
        return true;
        """
        var arguments = pointArguments(point, viewSize)
        arguments["ddx"] = Double(delta.x)
        arguments["ddy"] = Double(delta.y)
        run(body, on: web, arguments: arguments)
    }

    static func insert(_ text: String, into web: WKWebView) {
        let body = """
        const el = document.activeElement;
        // Editoarele noi (VS Code) pot folosi EditContext, pe care execCommand nu îl atinge.
        const context = (text) => {
          const ec = el && el.editContext;
          if (!ec) { return false; }
          const start = Math.min(ec.selectionStart, ec.selectionEnd), end = Math.max(ec.selectionStart, ec.selectionEnd);
          const at = start + text.length;
          ec.updateText(start, end, text);
          ec.updateSelection(at, at);
          ec.dispatchEvent(new TextUpdateEvent('textupdate', { text: text, updateRangeStart: start, updateRangeEnd: end,
                                                              selectionStart: at, selectionEnd: at }));
          return true;
        };
        if (context(t)) { return true; }
        const editable = el && (el.isContentEditable || el.tagName === 'INPUT' || el.tagName === 'TEXTAREA');
        if (!editable) {
          // Nu e un câmp de text: trimitem tasta ca într-un joc.
          const upper = t.toUpperCase();
          const code = t === ' ' ? 'Space' : /^[A-Z]$/.test(upper) ? 'Key' + upper : /^[0-9]$/.test(t) ? 'Digit' + t : '';
          const init = { key: t, code: code, keyCode: upper.charCodeAt(0), which: upper.charCodeAt(0), bubbles: true, cancelable: true };
          const target = el || document.body;
          target.dispatchEvent(new KeyboardEvent('keydown', init));
          setTimeout(() => target.dispatchEvent(new KeyboardEvent('keyup', init)), 60);
          return true;
        }
        if (document.execCommand('insertText', false, t)) { return true; }
        if ('value' in el) {
          try {
            const start = el.selectionStart ?? el.value.length;
            const end = el.selectionEnd ?? el.value.length;
            el.value = el.value.slice(0, start) + t + el.value.slice(end);
            el.selectionStart = el.selectionEnd = start + t.length;
          } catch (e) {
            el.value = el.value + t;
          }
          el.dispatchEvent(new InputEvent('input', { bubbles: true, data: t, inputType: 'insertText' }));
          return true;
        }
        return false;
        """
        run(body, on: web, arguments: ["t": text])
    }

    static func backspace(_ web: WKWebView) {
        let body = """
        const el = document.activeElement;
        if (!el) { return false; }
        // Editoarele de cod își tratează singure tasta.
        const init = { key: 'Backspace', code: 'Backspace', keyCode: 8, which: 8, bubbles: true, cancelable: true };
        const go = el.dispatchEvent(new KeyboardEvent('keydown', init));
        el.dispatchEvent(new KeyboardEvent('keyup', init));
        if (!go) { return true; }
        if (document.execCommand('delete', false)) { return true; }
        if ('value' in el && el.value.length > 0) {
          el.value = el.value.slice(0, -1);
          el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
          return true;
        }
        return false;
        """
        run(body, on: web, arguments: [:])
    }

    static func pressEnter(_ web: WKWebView) {
        let body = """
        const el = document.activeElement || document.body;
        const key = (type) => new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true });
        const notCanceled = el.dispatchEvent(key('keydown'));
        el.dispatchEvent(key('keypress'));
        el.dispatchEvent(key('keyup'));
        if (!notCanceled) { return true; }
        // Editoarele noi (VS Code) pot folosi EditContext, pe care execCommand nu îl atinge.
        const context = (text) => {
          const ec = el && el.editContext;
          if (!ec) { return false; }
          const start = Math.min(ec.selectionStart, ec.selectionEnd), end = Math.max(ec.selectionStart, ec.selectionEnd);
          const at = start + text.length;
          ec.updateText(start, end, text);
          ec.updateSelection(at, at);
          ec.dispatchEvent(new TextUpdateEvent('textupdate', { text: text, updateRangeStart: start, updateRangeEnd: end,
                                                              selectionStart: at, selectionEnd: at }));
          return true;
        };
        if (context(String.fromCharCode(10))) { return true; }
        if (el.tagName === 'TEXTAREA' || el.isContentEditable) {
          document.execCommand('insertLineBreak');
        } else if (el.form) {
          if (typeof el.form.requestSubmit === 'function') { el.form.requestSubmit(); } else { el.form.submit(); }
        }
        return true;
        """
        run(body, on: web, arguments: [:])
    }

    private static func pointArguments(_ point: CGPoint, _ size: CGSize) -> [String: Any] {
        [
            "x": Double(point.x),
            "y": Double(point.y),
            "w": Double(max(size.width, 1)),
            "h": Double(max(size.height, 1)),
        ]
    }

    private static func run(_ body: String, on web: WKWebView, arguments: [String: Any]) {
        web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { _ in }
    }
}
