import Foundation
#if os(macOS)
import AppKit
import WebKit

/// Isolated first-party WKWebView auth window for challenge-driven web logins (e.g. Email OTP / SMS OTP)
/// without disturbing any existing user browser tabs. Closes and tears down cleanly on completion or cancellation.
@MainActor
public final class PorterWebAuthWindow: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private let allowedOrigins: [String]
    private var loadContinuation: CheckedContinuation<Void, Never>?

    public init(title: String, allowedOrigins: [String], ephemeral: Bool = true) {
        self.allowedOrigins = allowedOrigins.map { ProviderCapability.normalizeOrigin($0) }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = ephemeral ? .nonPersistent() : .default()
        cfg.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 920, height: 720), configuration: cfg)
        self.window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 740),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        webView.navigationDelegate = self
        window.contentView = webView
    }

    public func pumpEvents(seconds: TimeInterval) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            window.layoutIfNeeded()
            window.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    public func waitForHydration(maxSeconds: TimeInterval = 4.5) async {
        let js = #"""
        (() => {
          if (document.readyState !== 'complete') return false;
          const nodes = Array.from(document.querySelectorAll('input, button, form')).slice(0, 20);
          if (nodes.length === 0) return false;
          const hydrated = nodes.some(n => Object.keys(n).some(k => k.startsWith('__react')));
          return hydrated || performance.now() > 3200;
        })()
        """#
        let deadline = Date().addingTimeInterval(maxSeconds)
        while Date() < deadline {
            window.layoutIfNeeded()
            window.displayIfNeeded()
            let raw = try? await webView.evaluateJavaScript(js)
            let ready = (raw as? Bool) ?? (raw as? NSNumber)?.boolValue ?? false
            if ready {
                await pumpEvents(seconds: 0.4)
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    public func showAndLoad(_ url: URL) async {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.loadContinuation = cont
            self.webView.load(URLRequest(url: url))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if let c = self?.loadContinuation {
                    self?.loadContinuation = nil
                    c.resume()
                }
            }
        }
        await waitForHydration(maxSeconds: 4.5)
    }

    public func closeAndCleanup() {
        if let c = loadContinuation {
            loadContinuation = nil
            c.resume()
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }

    public func windowWillClose(_ notification: Notification) {
        if let c = loadContinuation {
            loadContinuation = nil
            c.resume()
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
        window.contentView = nil
    }

    public func observeSurface() async -> SurfaceObservation {
        let js = #"""
        (() => {
          const text = (document.body && document.body.innerText || '').slice(0, 4000);
          const els = [];
          const nodes = document.querySelectorAll('input, button, a[role="button"], [role="button"], h1, h2');
          for (const n of Array.from(nodes).slice(0, 120)) {
            const style = window.getComputedStyle(n);
            if (style && (style.display === 'none' || style.visibility === 'hidden')) continue;
            const tag = n.tagName.toLowerCase();
            const role = tag === 'input'
              ? (n.type === 'password' ? 'AXSecureTextField' : 'AXTextField')
              : (tag === 'button' || n.getAttribute('role') === 'button' ? 'AXButton' : 'AXHeading');
            const label = (n.getAttribute('aria-label') || n.innerText || n.name || n.id || '').trim().slice(0, 120);
            els.push({
              role,
              label,
              placeholder: (n.getAttribute('placeholder') || '').slice(0, 120),
              autocomplete: (n.getAttribute('autocomplete') || '').slice(0, 60),
              inputType: (n.getAttribute('type') || '').slice(0, 40),
              enabled: !n.disabled
            });
          }
          return {
            origin: location.origin,
            path: location.pathname,
            title: document.title || '',
            text,
            elements: els
          };
        })()
        """#
        let raw = (try? await webView.evaluateJavaScript(js)) as? [String: Any] ?? [:]
        let rawEls = raw["elements"] as? [[String: Any]] ?? []
        let elements = rawEls.map { e in
            SurfaceElement(
                role: (e["role"] as? String) ?? "",
                label: (e["label"] as? String) ?? "",
                placeholder: (e["placeholder"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                autocomplete: (e["autocomplete"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                inputType: (e["inputType"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                enabled: (e["enabled"] as? Bool) ?? true,
                inWebContent: true
            )
        }
        let pageText = (raw["text"] as? String) ?? ""
        let detectedRaw = CuaAccessibilityAdapter.extractVisibleAccountIdentifier(from: pageText)
        return SurfaceObservation(
            appBundleID: "local.porter.webkit",
            appName: "Porter Auth Window",
            windowTitle: (raw["title"] as? String) ?? window.title,
            urlOrigin: (raw["origin"] as? String) ?? webView.url.map { ProviderCapability.normalizeOrigin($0.absoluteString) },
            urlPath: (raw["path"] as? String) ?? webView.url?.path,
            pageText: pageText,
            elements: elements,
            detectedAccountRaw: detectedRaw
        )
    }

    private func jsonLiteral(_ obj: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    private func callJSJSONData(_ script: String, arguments: [String: Any]) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .defaultClient) { result in
                if case .success(let value) = result,
                   JSONSerialization.isValidJSONObject(value),
                   let data = try? JSONSerialization.data(withJSONObject: value) {
                    cont.resume(returning: data)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    public func fillInput(kind: String, value: String) async -> Bool {
        guard let argsJSON = jsonLiteral(["kind": kind, "val": value]) else { return false }
        let script = """
        ((args) => {
          const kind = args.kind;
          const val = args.val;
          const setNative = (el, v) => {
            if (el._valueTracker) {
              try { el._valueTracker.setValue(''); } catch (_) {}
            }
            const proto = Object.getPrototypeOf(el);
            const desc = Object.getOwnPropertyDescriptor(proto, 'value')
              || Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
            if (desc && desc.set) desc.set.call(el, v);
            else el.value = v;
            el.dispatchEvent(new InputEvent('input', {bubbles: true, composed: true, data: v, inputType: 'insertText'}));
            el.dispatchEvent(new Event('change', {bubbles: true}));
          };
          const visible = el => {
            const s = window.getComputedStyle(el);
            return s && s.display !== 'none' && s.visibility !== 'hidden' && !el.disabled && (el.type || '').toLowerCase() !== 'hidden';
          };
          const inputs = Array.from(document.querySelectorAll('input')).filter(visible);
          if (kind === 'otp') {
            const split = inputs.filter(i =>
              (i.maxLength === 1 || i.getAttribute('maxlength') === '1' || i.inputMode === 'numeric' || /^[0-9]$/.test(i.placeholder || ''))
              && (i.type || '').toLowerCase() !== 'email'
              && (i.type || '').toLowerCase() !== 'password'
            );
            if (split.length >= val.length && val.length >= 4) {
              split[0].focus();
              try {
                const dt = new DataTransfer();
                dt.setData('text/plain', val);
                split[0].dispatchEvent(new ClipboardEvent('paste', {bubbles: true, cancelable: true, clipboardData: dt}));
              } catch (_) {}
              if (!split[val.length - 1].value) {
                for (let k = 0; k < val.length; k++) {
                  split[k].focus();
                  split[k].dispatchEvent(new KeyboardEvent('keydown', {key: val[k], bubbles: true}));
                  setNative(split[k], val[k]);
                  split[k].dispatchEvent(new KeyboardEvent('keyup', {key: val[k], bubbles: true}));
                }
              }
              return true;
            }
            const single = inputs.find(i =>
              (i.getAttribute('autocomplete') || '').toLowerCase() === 'one-time-code'
              || /(code|otp|token|pin|passcode|digit|verify)/i.test((i.name || '') + ' ' + (i.id || '') + ' ' + (i.placeholder || '') + ' ' + (i.getAttribute('aria-label') || ''))
            ) || (() => {
              const nonAuth = inputs.filter(i => {
                const t = (i.type || 'text').toLowerCase();
                return t !== 'email' && t !== 'password' && t !== 'checkbox' && t !== 'radio' && t !== 'submit';
              });
              return nonAuth.length === 1 ? nonAuth[0] : null;
            })();
            if (single) {
              single.focus();
              setNative(single, val);
              return true;
            }
            return false;
          }
          const target = inputs.find(i =>
            (kind === 'email' && ((i.type || '').toLowerCase() === 'email' || /email|identifier|username/i.test((i.name || '') + ' ' + (i.placeholder || '') + ' ' + (i.getAttribute('aria-label') || ''))))
            || (kind === 'phone' && ((i.type || '').toLowerCase() === 'tel' || /phone|mobile/i.test((i.name || '') + ' ' + (i.placeholder || ''))))
            || ((kind === 'handle' || kind === 'username' || kind === 'identifier') && /username|handle|identifier|email/i.test((i.name || '') + ' ' + (i.placeholder || '') + ' ' + (i.getAttribute('aria-label') || '')))
          ) || inputs.find(i => {
            const t = (i.type || 'text').toLowerCase();
            return t === 'text' || t === 'email';
          });
          if (!target) return false;
          target.focus();
          setNative(target, val);
          if (kind === 'email') {
            target.dispatchEvent(new FocusEvent('blur', {bubbles: true}));
          }
          return true;
        })(\(argsJSON))
        """
        let result = try? await webView.evaluateJavaScript(script)
        if let b = result as? Bool { return b }
        if let n = result as? NSNumber { return n.boolValue }
        return false
    }

    /// Reads the current value of a visible non-password identifier `<input>` strictly in memory
    /// for deterministic pre-submission verification. Never reads `type="password"` inputs.
    public func readIdentifierInputValue(kind: String) async -> String? {
        guard let argsJSON = jsonLiteral(["kind": kind]) else { return nil }
        let script = """
        ((args) => {
          const kind = String(args.kind || '').toLowerCase();
          const visible = el => {
            const s = window.getComputedStyle(el);
            const t = (el.type || 'text').toLowerCase();
            return s && s.display !== 'none' && s.visibility !== 'hidden' && !el.disabled
              && t !== 'hidden' && t !== 'password' && t !== 'checkbox' && t !== 'radio' && t !== 'submit';
          };
          const inputs = Array.from(document.querySelectorAll('input')).filter(visible);
          const target = inputs.find(i =>
            (kind === 'email' && ((i.type || '').toLowerCase() === 'email' || /email|identifier|username/i.test((i.name || '') + ' ' + (i.placeholder || '') + ' ' + (i.getAttribute('aria-label') || ''))))
            || (kind === 'phone' && ((i.type || '').toLowerCase() === 'tel' || /phone|mobile/i.test((i.name || '') + ' ' + (i.placeholder || ''))))
            || ((kind === 'handle' || kind === 'username' || kind === 'identifier') && /username|handle|identifier|email/i.test((i.name || '') + ' ' + (i.placeholder || '') + ' ' + (i.getAttribute('aria-label') || '')))
          ) || (inputs.length === 1 ? inputs[0] : null);
          if (!target) return null;
          return typeof target.value === 'string' ? target.value : null;
        })(\(argsJSON))
        """
        let result = try? await webView.evaluateJavaScript(script)
        return result as? String
    }

    public func clickButton(matching keywords: [String]) async -> Bool {
        guard let argsJSON = jsonLiteral(["keywords": keywords]) else { return false }
        let script = """
        ((args) => {
          const keywords = args.keywords || [];
          const visible = el => {
            const s = window.getComputedStyle(el);
            return s && s.display !== 'none' && s.visibility !== 'hidden' && !el.disabled && (el.type || '').toLowerCase() !== 'hidden';
          };
          const btns = Array.from(document.querySelectorAll('button, input[type="submit"], [role="button"]')).filter(visible);
          for (const kw of keywords) {
            const k = String(kw).toLowerCase();
            const b = btns.find(x => ((x.innerText || x.value || x.getAttribute('aria-label') || '').trim().toLowerCase()).includes(k));
            if (b) {
              b.focus();
              const downOpts = {bubbles: true, cancelable: true, composed: true, view: window, button: 0, buttons: 1};
              try { b.dispatchEvent(new PointerEvent('pointerdown', downOpts)); } catch (_) {}
              b.dispatchEvent(new MouseEvent('mousedown', downOpts));
              const upOpts = {bubbles: true, cancelable: true, composed: true, view: window, button: 0, buttons: 0};
              try { b.dispatchEvent(new PointerEvent('pointerup', upOpts)); } catch (_) {}
              b.dispatchEvent(new MouseEvent('mouseup', upOpts));
              b.click();
              return true;
            }
          }
          return false;
        })(\(argsJSON))
        """
        let result = try? await webView.evaluateJavaScript(script)
        if let b = result as? Bool { return b }
        if let n = result as? NSNumber { return n.boolValue }
        return false
    }

    public func firstPartyJSONStatus(path: String) async -> (status: Int, authenticated: Bool, userCommitmentHint: String?) {
        await pumpEvents(seconds: 0.3)
        let script = #"""
        try {
          const r = await fetch(path, {credentials: 'include', redirect: 'manual', headers: {accept: 'application/json'}});
          if (!r.ok) return {status: r.status, ok: false};
          const b = await r.json();
          const u = b.user || b.data || b;
          const id = (u && (u.uid || u.id || u.username)) ? String(u.uid || u.id || u.username) : '';
          return {status: r.status, ok: true, idLen: id.length, hasId: id.length > 0};
        } catch (e) {
          return {status: 0, ok: false};
        }
        """#
        let rawData = await callJSJSONData(script, arguments: ["path": path])
        let raw = rawData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let status = (raw["status"] as? NSNumber)?.intValue ?? 0
        let ok = (raw["ok"] as? Bool) ?? false
        let hasId = (raw["hasId"] as? Bool) ?? false
        return (status, ok && hasId, hasId ? "present" : nil)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let c = loadContinuation {
            loadContinuation = nil
            c.resume()
        }
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(scheme == "https" || scheme == "about" || scheme == "blob" ? .allow : .cancel)
    }
}
#endif
