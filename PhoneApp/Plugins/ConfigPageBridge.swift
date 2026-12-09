import UIKit
import WebKit

/// The `Pebble` object of a settings page bundled in a .pbw (appinfo.json's configPage): it
/// talks to the app's plugin and PebbleKit JS while it is open, rather than handing back one
/// response when it closes. It follows the Pebble app's (coredevices/mobileapp,
/// ConfigPageBridge.kt): failures resolve as `{error}` rather than reject, unless noted.
///
/// - `Pebble.sendMessage('plugin' | 'pkjs', message)`: a Promise of the script's reply, from
///   its config handler or configmessage listener.
/// - `Pebble.targets()`: `[{id, name}]`, the scripts the page can talk to.
/// - `Pebble.readyTargets()`: the scripts already ready. `'ready'` events, `{target}`, as each
///   becomes so; a listener added later still hears those already ready.
/// - `'message'` events, `{target, data}`: what the scripts send with Pebble.sendConfigMessage.
/// - `Pebble.openUrl(url)`: opens an http(s) link outside the page; true if it did, throws on a
///   bad url. `Pebble.close()` closes the page.
/// - `Pebble.webSignIn`, `showOpenFilePicker`, `showDirectoryPicker` and `fileSystem` exist, and
///   reject: StoneFruit doesn't offer them yet.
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

    private func targetName(_ id: String) -> String {
        if id == "plugin", let plugin = PluginHost.shared.plugins(of: app.uuid).first { return plugin.name }
        return app.name
    }

    private static func error(_ message: String) -> String { PluginHost.json(["error": message]) }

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
            return (Self.error("bad call"), nil)
        }
        let target = body["target"] as? String ?? ""
        let payload = body["message"] as? String ?? "null"
        switch method {
        case "hello":
            return (PluginHost.json(["ready": readyTargets]), nil)
        case "targets":
            return (PluginHost.json(targets.map { ["id": $0, "name": targetName($0)] }), nil)
        case "sendMessage":
            if target == "plugin", let plugin = PluginHost.shared.plugins(of: app.uuid).first,
               let runtime = PluginHost.shared.runtime(for: plugin) {
                return (await runtime.ask("config", json: payload), nil)
            }
            if target == "pkjs", app.hasJS, let runtime = PKJSManager.shared.runtime(for: app.uuid) {
                return (await runtime.ask("configmessage", json: payload), nil)
            }
            return (Self.error("no script called '\(target)' (have: \(targets.joined(separator: ", ")))"), nil)
        case "openUrl":
            let link = (try? JSONSerialization.jsonObject(with: Data(payload.utf8), options: .fragmentsAllowed)) as? String
            guard let link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return (Self.error("openUrl needs an http(s) url"), nil)
            }
            return (await UIApplication.shared.open(url) ? "true" : "false", nil)
        case "close":
            onClose?()
            return ("null", nil)
        case "webSignIn":
            return (Self.error("web sign-in is not available for this app"), nil)
        case "showFilePicker", "fileGrants", "revokeFileGrant":
            return (Self.error("file access is not available for this app"), nil)
        default:
            return (Self.error("unknown method '\(method)'"), nil)
        }
    }

    private static let script = #"""
(function() {
  var listeners = { message: [], ready: [] }, ready = [];
  function call(method, target, message) {
    return window.webkit.messageHandlers.pebble.postMessage({
      method: method, target: target || '',
      message: JSON.stringify(message === undefined ? null : message)
    }).then(function(reply) {
      try { return reply == null ? null : JSON.parse(reply); } catch (e) { return { error: 'bad reply' }; }
    }, function(e) { return { error: String(e && e.message || e) }; });
  }
  function emit(type, ev) {
    (listeners[type] || []).slice().forEach(function(fn) {
      try { fn(ev); } catch (e) { console.error(type + ' listener: ' + e); }
    });
  }
  function rejectOnError(result) {
    if (result && result.error) throw new Error(result.error);
    return result;
  }
  var Pebble = window.Pebble = window.Pebble || {};
  Pebble.sendMessage = function(target, message) {
    if (typeof target !== 'string') return Promise.reject(new Error('sendMessage(target, message): target is required'));
    return call('sendMessage', target, message);
  };
  Pebble.targets = function() { return call('targets'); };
  Pebble.readyTargets = function() { return ready.slice(); };
  Pebble.openUrl = function(url) {
    return call('openUrl', '', String(url)).then(rejectOnError).then(function(r) { return r === true; });
  };
  Pebble.close = function() { return call('close'); };
  Pebble.webSignIn = function(options) {
    return call('webSignIn', '', options).then(rejectOnError);
  };
  function picker(kind, options) {
    return call('showFilePicker', '', { kind: kind, mode: options && options.mode === 'readwrite' ? 'readwrite' : 'read' })
      .then(rejectOnError);
  }
  Pebble.showOpenFilePicker = function(options) { return picker('file', options).then(function(h) { return [h]; }); };
  Pebble.showDirectoryPicker = function(options) { return picker('directory', options); };
  Pebble.fileSystem = Object.freeze({
    grants: function() { return call('fileGrants').then(rejectOnError); },
    revoke: function(id) { return call('revokeFileGrant', '', { id: String(id) }).then(rejectOnError); }
  });
  Pebble.addEventListener = function(type, fn) {
    if (!listeners[type] || typeof fn !== 'function') return;
    listeners[type].push(fn);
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
      var data = null;
      try { data = JSON.parse(json); } catch (e) {}
      emit('message', { type: 'message', target: target, data: data });
    }
  };
  // Picks up scripts that were already ready before the page started.
  call('hello').then(function(hello) {
    (hello && hello.ready || []).forEach(function(t) { window.__stoneConfig.ready(t); });
  });
})();
"""#
}
