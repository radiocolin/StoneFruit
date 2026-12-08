import UIKit
import WebKit

/// The `Pebble` object of a settings page bundled in a .pbw (appinfo.json's configPage): it
/// talks to the app's plugin and PebbleKit JS while it is open, rather than handing back one
/// response when it closes.
///
/// - `Pebble.sendMessage('plugin' | 'pkjs', message)`: a Promise of the script's reply, from
///   its config handler or configmessage listener.
/// - `'ready'` events, `{target}`, once a script can be messaged; a listener added later still
///   hears the targets already ready.
/// - `'message'` events, `{target, data}`: what the scripts send with Pebble.sendConfigMessage.
/// - `Pebble.openUrl(url)`: opens an http(s) link outside the page. `Pebble.close()` closes it.
@MainActor
final class ConfigPageBridge: NSObject, WKScriptMessageHandlerWithReply {
    let app: PebbleApp
    weak var webView: WKWebView?
    var onClose: (() -> Void)?
    private var readyTargets: [String] = []

    init(app: PebbleApp) {
        self.app = app
    }

    /// The scripts the page can talk to.
    var targets: [String] {
        var t: [String] = []
        if !PluginHost.shared.plugins(of: app.uuid).isEmpty { t.append("plugin") }
        if app.hasJS { t.append("pkjs") }
        return t
    }

    func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addScriptMessageHandler(self, contentWorld: .page, name: "pebble")
    }

    /// The page loaded: start its scripts, and tell it they're there.
    func loaded() {
        for target in targets {
            if target == "plugin", let plugin = PluginHost.shared.plugins(of: app.uuid).first {
                _ = PluginHost.shared.runtime(for: plugin)
            } else if target == "pkjs" {
                PKJSManager.shared.runtime(for: app.uuid)
            }
            readyTargets.append(target)
            evaluate("window.__stoneConfig && window.__stoneConfig.ready(\(Self.quote(target)))")
        }
    }

    func push(target: String, json: String) {
        evaluate("window.__stoneConfig && window.__stoneConfig.message(\(Self.quote(target)), \(Self.quote(json)))")
    }

    private func evaluate(_ js: String) {
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private static func quote(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let method = body["method"] as? String else {
            return (nil, "Bad message")
        }
        let target = body["target"] as? String ?? ""
        let payload = body["message"] as? String ?? "null"
        switch method {
        case "targets":
            return (PluginHost.json(targets), nil)
        case "sendMessage":
            if target == "plugin", let plugin = PluginHost.shared.plugins(of: app.uuid).first,
               let runtime = PluginHost.shared.runtime(for: plugin) {
                return (await runtime.ask("config", json: payload), nil)
            }
            if target == "pkjs", app.hasJS, let runtime = PKJSManager.shared.runtime(for: app.uuid) {
                return (await runtime.ask("configmessage", json: payload), nil)
            }
            return (nil, "No script called '\(target)' (have: \(targets.joined(separator: ", ")))")
        case "openUrl":
            let link = (try? JSONSerialization.jsonObject(with: Data(payload.utf8), options: .fragmentsAllowed)) as? String
            guard let link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return (nil, "openUrl needs an http(s) url")
            }
            return (PluginHost.json([await UIApplication.shared.open(url)]), nil)
        case "close":
            onClose?()
            return ("null", nil)
        default:
            return (nil, "Unknown method \(method)")
        }
    }

    private static let script = #"""
(function() {
  var listeners = {}, ready = [];
  function call(method, target, message) {
    return window.webkit.messageHandlers.pebble.postMessage({
      method: method, target: target || '',
      message: JSON.stringify(message === undefined ? null : message)
    }).then(function(reply) { return reply == null ? null : JSON.parse(reply); });
  }
  function emit(type, ev) {
    (listeners[type] || []).slice().forEach(function(fn) {
      try { fn(ev); } catch (e) { console.error(type + ' listener: ' + e); }
    });
  }
  var Pebble = window.Pebble = window.Pebble || {};
  Pebble.sendMessage = function(target, message) {
    if (typeof target !== 'string') return Promise.reject(new Error('sendMessage(target, message): target is required'));
    return call('sendMessage', target, message);
  };
  Pebble.targets = function() { return call('targets'); };
  Pebble.openUrl = function(url) { return call('openUrl', '', String(url)).then(function(r) { return !!(r && r[0]); }); };
  Pebble.close = function() { return call('close'); };
  Pebble.addEventListener = function(type, fn) {
    (listeners[type] = listeners[type] || []).push(fn);
    if (type === 'ready') ready.forEach(function(t) { fn({ type: 'ready', target: t }); });
  };
  Pebble.removeEventListener = function(type, fn) {
    var l = listeners[type] || [], i = l.indexOf(fn); if (i >= 0) l.splice(i, 1);
  };
  window.__stoneConfig = {
    ready: function(target) {
      if (ready.indexOf(target) !== -1) return;
      ready.push(target);
      emit('ready', { type: 'ready', target: target });
    },
    message: function(target, json) {
      emit('message', { type: 'message', target: target, data: JSON.parse(json) });
    }
  };
})();
"""#
}
