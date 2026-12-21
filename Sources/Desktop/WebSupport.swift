import SwiftUI
import WebKit

/// Păstrează câte un WKWebView pentru fiecare fereastră, ca paginile să nu se
/// reîncarce când SwiftUI redesenează desktopul.
@MainActor
final class WebViewPool: NSObject, WKUIDelegate {
    private var views: [UUID: WKWebView] = [:]

    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    func webView(for id: UUID) -> WKWebView {
        if let existing = views[id] { return existing }

        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        // Click-urile noastre sunt sintetice, deci nu contează ca gest al utilizatorului.
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        web.customUserAgent = Self.desktopUserAgent
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        views[id] = web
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

    // Linkurile cu target="_blank" se deschid în aceeași fereastră.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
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
@MainActor
enum WebInput {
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
        run(body, on: web, arguments: pointArguments(point, viewSize))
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
        if (!el || el === document.body) { return false; }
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
