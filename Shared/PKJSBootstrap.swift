/// The JavaScript side of the PebbleKit JS environment, evaluated before an app's
/// pebble-js-app.js. It builds the web-like globals PKJS apps expect on `_native`, the bridge
/// PKJSRuntime installs.
enum PKJSBootstrap {
    static let source = #"""
var window = this, self = this, global = this;

(function() {
  function fmt(args) {
    return Array.prototype.map.call(args, function(a) {
      if (typeof a === 'string') return a;
      try { return JSON.stringify(a); } catch (e) { return String(a); }
    }).join(' ');
  }
  window.console = {
    log: function() { _native.log('log', fmt(arguments)); },
    info: function() { _native.log('info', fmt(arguments)); },
    warn: function() { _native.log('warn', fmt(arguments)); },
    error: function() { _native.log('error', fmt(arguments)); },
    debug: function() { _native.log('debug', fmt(arguments)); }
  };

  // Timers
  var timers = {}, nextTimer = 1;
  function addTimer(fn, ms, args, repeat) {
    var id = nextTimer++;
    timers[id] = { fn: fn, args: args, repeat: repeat };
    _native.setTimer(id, Math.max(0, ms || 0), repeat);
    return id;
  }
  window.setTimeout = function(fn, ms) { return addTimer(fn, ms, Array.prototype.slice.call(arguments, 2), false); };
  window.setInterval = function(fn, ms) { return addTimer(fn, ms, Array.prototype.slice.call(arguments, 2), true); };
  window.clearTimeout = window.clearInterval = function(id) {
    if (timers[id]) { delete timers[id]; _native.clearTimer(id); }
  };
  window._pkjsFireTimer = function(id) {
    var t = timers[id];
    if (!t) return;
    if (!t.repeat) delete timers[id];
    try { typeof t.fn === 'function' ? t.fn.apply(window, t.args) : eval(t.fn); }
    catch (e) { console.error('timer: ' + e + (e.stack ? '\n' + e.stack : '')); }
  };

  // Base64
  var b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  window.btoa = function(s) {
    s = String(s); var out = '';
    for (var i = 0; i < s.length; i += 3) {
      var a = s.charCodeAt(i), b = s.charCodeAt(i + 1), c = s.charCodeAt(i + 2);
      var n = (a << 16) | ((b || 0) << 8) | (c || 0);
      out += b64[(n >> 18) & 63] + b64[(n >> 12) & 63] +
             (isNaN(b) ? '=' : b64[(n >> 6) & 63]) + (isNaN(c) ? '=' : b64[n & 63]);
    }
    return out;
  };
  window.atob = function(s) {
    s = String(s).replace(/[^A-Za-z0-9+/]/g, ''); var out = '', buf = 0, bits = 0;
    for (var i = 0; i < s.length; i++) {
      buf = (buf << 6) | b64.indexOf(s[i]); bits += 6;
      if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
    }
    return out;
  };

  // localStorage, per app, kept by the phone
  window.localStorage = {
    getItem: function(k) { var v = _native.storageGet(String(k)); return v === undefined ? null : v; },
    setItem: function(k, v) { _native.storageSet(String(k), String(v)); },
    removeItem: function(k) { _native.storageRemove(String(k)); },
    clear: function() { _native.storageClear(); },
    key: function(i) { return _native.storageKeys()[i] || null; },
    get length() { return _native.storageKeys().length; }
  };

  // XMLHttpRequest
  var xhrs = {}, nextXhr = 1;
  function XMLHttpRequest() {
    this.readyState = 0; this.status = 0; this.statusText = ''; this.responseText = '';
    this.response = null; this.responseType = ''; this.timeout = 0; this._headers = {};
    this._listeners = {};
  }
  XMLHttpRequest.UNSENT = 0; XMLHttpRequest.OPENED = 1; XMLHttpRequest.HEADERS_RECEIVED = 2;
  XMLHttpRequest.LOADING = 3; XMLHttpRequest.DONE = 4;
  XMLHttpRequest.prototype.open = function(method, url, async) {
    this._method = method; this._url = url; this.readyState = 1; this._fire('readystatechange');
  };
  XMLHttpRequest.prototype.setRequestHeader = function(k, v) { this._headers[k] = String(v); };
  XMLHttpRequest.prototype.getResponseHeader = function(k) {
    var h = this._respHeaders || {}; k = String(k).toLowerCase();
    for (var n in h) if (n.toLowerCase() === k) return h[n];
    return null;
  };
  XMLHttpRequest.prototype.getAllResponseHeaders = function() {
    var h = this._respHeaders || {}, s = '';
    for (var n in h) s += n + ': ' + h[n] + '\r\n';
    return s;
  };
  XMLHttpRequest.prototype.addEventListener = function(t, fn) { (this._listeners[t] = this._listeners[t] || []).push(fn); };
  XMLHttpRequest.prototype.removeEventListener = function(t, fn) {
    var l = this._listeners[t] || []; var i = l.indexOf(fn); if (i >= 0) l.splice(i, 1);
  };
  XMLHttpRequest.prototype._fire = function(t) {
    var ev = { type: t, target: this, currentTarget: this };
    try { if (typeof this['on' + t] === 'function') this['on' + t](ev); } catch (e) { console.error('xhr on' + t + ': ' + e); }
    (this._listeners[t] || []).forEach(function(fn) { try { fn.call(this, ev); } catch (e) { console.error(e); } }, this);
  };
  XMLHttpRequest.prototype.abort = function() { if (this._id) { delete xhrs[this._id]; this._id = 0; } };
  XMLHttpRequest.prototype.send = function(body) {
    var id = nextXhr++; this._id = id; xhrs[id] = this;
    var bodyStr = null, bodyB64 = null;
    if (body !== undefined && body !== null) {
      if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) {
        var u8 = new Uint8Array(body.buffer ? body.buffer : body), s = '';
        for (var i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
        bodyB64 = btoa(s);
      } else if (typeof body === 'object' && typeof FormData === 'undefined') {
        bodyStr = JSON.stringify(body);
      } else {
        bodyStr = String(body);
      }
    }
    _native.xhr(id, this._method || 'GET', String(this._url), JSON.stringify(this._headers),
                bodyStr, bodyB64, this.timeout || 0);
  };
  window._pkjsXhrDone = function(id, status, statusText, headers, text, b64body, error) {
    var x = xhrs[id]; if (!x) return; delete xhrs[id];
    if (error) {
      x.readyState = 4; x.status = 0; x._fire('readystatechange');
      x._fire(error === 'timeout' ? 'timeout' : 'error'); x._fire('loadend'); return;
    }
    x.status = status; x.statusText = statusText; x._respHeaders = headers;
    x.responseText = text;
    if (x.responseType === 'arraybuffer') {
      var raw = atob(b64body), buf = new ArrayBuffer(raw.length), u8 = new Uint8Array(buf);
      for (var i = 0; i < raw.length; i++) u8[i] = raw.charCodeAt(i);
      x.response = buf;
    } else if (x.responseType === 'json') {
      try { x.response = JSON.parse(text); } catch (e) { x.response = null; }
    } else {
      x.response = text;
    }
    x.readyState = 2; x._fire('readystatechange');
    x.readyState = 3; x._fire('readystatechange');
    x.readyState = 4; x._fire('readystatechange');
    x._fire('load'); x._fire('loadend');
  };
  window.XMLHttpRequest = XMLHttpRequest;

  // WebSocket, on the phone's URLSession
  var sockets = {}, nextSocket = 1;
  function WebSocket(url, protocols) {
    if (!(this instanceof WebSocket)) throw new TypeError("Constructor WebSocket requires 'new'");
    this.url = String(url); this.readyState = 0; this.protocol = ''; this.extensions = '';
    this.bufferedAmount = 0; this.binaryType = 'arraybuffer'; this._listeners = {};
    this.onopen = null; this.onmessage = null; this.onerror = null; this.onclose = null;
    if (!/^wss?:\/\//i.test(this.url)) throw new SyntaxError("WebSocket URL must be ws:// or wss://");
    var list = protocols === undefined ? [] : (Array.isArray(protocols) ? protocols : [protocols]);
    this._id = nextSocket++; sockets[this._id] = this;
    _native.wsOpen(this._id, this.url, JSON.stringify(list.map(String)));
  }
  WebSocket.CONNECTING = 0; WebSocket.OPEN = 1; WebSocket.CLOSING = 2; WebSocket.CLOSED = 3;
  WebSocket.prototype.CONNECTING = 0; WebSocket.prototype.OPEN = 1;
  WebSocket.prototype.CLOSING = 2; WebSocket.prototype.CLOSED = 3;
  WebSocket.prototype.addEventListener = XMLHttpRequest.prototype.addEventListener;
  WebSocket.prototype.removeEventListener = XMLHttpRequest.prototype.removeEventListener;
  WebSocket.prototype._fire = function(t, extra) {
    var ev = { type: t, target: this, currentTarget: this };
    for (var k in extra || {}) ev[k] = extra[k];
    try { if (typeof this['on' + t] === 'function') this['on' + t](ev); } catch (e) { console.error('websocket on' + t + ': ' + e); }
    (this._listeners[t] || []).forEach(function(fn) { try { fn.call(this, ev); } catch (e) { console.error(e); } }, this);
  };
  WebSocket.prototype.send = function(data) {
    if (this.readyState === 0) throw new Error("InvalidStateError: WebSocket is still connecting");
    if (this.readyState !== 1) return;
    if (data instanceof ArrayBuffer || ArrayBuffer.isView(data)) {
      var u8 = ArrayBuffer.isView(data) ? new Uint8Array(data.buffer, data.byteOffset, data.byteLength) : new Uint8Array(data);
      var s = ''; for (var i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
      _native.wsSend(this._id, null, btoa(s));
    } else {
      _native.wsSend(this._id, String(data), null);
    }
  };
  WebSocket.prototype.close = function(code, reason) {
    if (this.readyState >= 2) return;
    this.readyState = 2;
    _native.wsClose(this._id, code === undefined ? 1000 : code, reason === undefined ? '' : String(reason));
  };
  window._pkjsWs = function(id, kind, a, b, c) {
    var w = sockets[id]; if (!w) return;
    if (kind === 'open') {
      w.readyState = 1; w.protocol = a || ''; w._fire('open');
    } else if (kind === 'text') {
      if (w.readyState === 1) w._fire('message', { data: a, origin: w.url });
    } else if (kind === 'binary') {
      if (w.readyState !== 1) return;
      var raw = atob(a), buf = new ArrayBuffer(raw.length), u8 = new Uint8Array(buf);
      for (var i = 0; i < raw.length; i++) u8[i] = raw.charCodeAt(i);
      w._fire('message', { data: buf, origin: w.url });
    } else if (kind === 'error') {
      w._fire('error', { message: a });
    } else if (kind === 'close') {
      delete sockets[id]; w.readyState = 3;
      w._fire('close', { code: b, reason: c || '', wasClean: !!a });
    }
  };
  window.WebSocket = WebSocket;

  // fetch, on top of XMLHttpRequest
  window.fetch = function(input, init) {
    init = init || {};
    return new Promise(function(resolve, reject) {
      var x = new XMLHttpRequest();
      x.open(init.method || 'GET', typeof input === 'string' ? input : input.url);
      var h = init.headers || {};
      if (typeof h.forEach === 'function' && !Array.isArray(h)) h.forEach(function(v, k) { x.setRequestHeader(k, v); });
      else for (var k in h) x.setRequestHeader(k, h[k]);
      x.responseType = 'arraybuffer';
      x.onload = function() {
        var bytes = x.response;
        resolve({
          ok: x.status >= 200 && x.status < 300, status: x.status, statusText: x.statusText, url: x._url,
          headers: { get: function(n) { return x.getResponseHeader(n); } },
          text: function() { return Promise.resolve(x.responseText); },
          json: function() { return new Promise(function(r, j) { try { r(JSON.parse(x.responseText)); } catch (e) { j(e); } }); },
          arrayBuffer: function() { return Promise.resolve(bytes); }
        });
      };
      x.onerror = function() { reject(new TypeError('Network request failed')); };
      x.ontimeout = x.onerror;
      x.send(init.body);
    });
  };

  // Geolocation, from the phone
  var geo = {}, nextGeo = 1;
  window.navigator = {
    userAgent: 'PebbleKitJS StoneFruit',
    language: _native.language,
    onLine: true,
    geolocation: {
      getCurrentPosition: function(ok, err, opts) {
        var id = nextGeo++; geo[id] = { ok: ok, err: err };
        _native.geolocate(id, !!(opts && opts.enableHighAccuracy), (opts && opts.maximumAge) || 0);
      },
      watchPosition: function(ok, err, opts) {
        this.getCurrentPosition(ok, err, opts); return 0;
      },
      clearWatch: function() {}
    }
  };
  window._pkjsGeo = function(id, lat, lon, acc, alt, error) {
    var g = geo[id]; if (!g) return; delete geo[id];
    try {
      if (error) { if (g.err) g.err({ code: error, message: 'Location unavailable', PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 }); }
      else g.ok({ coords: { latitude: lat, longitude: lon, accuracy: acc, altitude: alt, altitudeAccuracy: null, heading: null, speed: null }, timestamp: Date.now() });
    } catch (e) { console.error('geolocation callback: ' + e); }
  };

  // Pebble
  var listeners = {}, pending = {};
  function dispatch(type, ev) {
    ev.type = type;
    (listeners[type] || []).slice().forEach(function(fn) {
      try { fn(ev); } catch (e) { console.error(type + ' handler: ' + e + (e.stack ? '\n' + e.stack : '')); }
    });
  }
  window._pkjsDispatch = function(type, json) { dispatch(type, json ? JSON.parse(json) : {}); };
  window._pkjsAppMessageResult = function(txid, ok, error) {
    var p = pending[txid]; if (!p) return; delete pending[txid];
    var ev = { data: { transactionId: txid }, error: error ? { message: error } : undefined };
    try { if (ok) { if (p.ok) p.ok(ev); } else if (p.err) p.err(ev, error); } catch (e) { console.error(e); }
  };

  var info = JSON.parse(_native.info);
  window.Pebble = {
    addEventListener: function(t, fn) { (listeners[t] = listeners[t] || []).push(fn); },
    removeEventListener: function(t, fn) {
      var l = listeners[t] || []; var i = l.indexOf(fn); if (i >= 0) l.splice(i, 1);
    },
    on: function(t, fn) { this.addEventListener(t, fn); },
    off: function(t, fn) { this.removeEventListener(t, fn); },
    sendAppMessage: function(dict, ok, err) {
      var txid = _native.sendAppMessage(JSON.stringify(dict, function(k, v) {
        if (v instanceof ArrayBuffer) return Array.prototype.slice.call(new Uint8Array(v));
        if (ArrayBuffer.isView(v)) return Array.prototype.slice.call(new Uint8Array(v.buffer, v.byteOffset, v.byteLength));
        return v;
      }));
      if (txid < 0) { setTimeout(function() { if (err) err({ data: { transactionId: -1 }, error: { message: 'not connected' } }, 'not connected'); }, 0); }
      else pending[txid] = { ok: ok, err: err };
      return txid;
    },
    openURL: function(url) { _native.openURL(String(url)); },
    showSimpleNotificationOnPebble: function(title, body) { _native.notify(String(title), String(body)); },
    getAccountToken: function() { return info.accountToken; },
    getWatchToken: function() { return info.watchToken; },
    getActiveWatchInfo: function() { return info.watch; },
    getTimelineToken: function(ok, err) {
      var t = _native.timelineToken();
      setTimeout(function() { if (ok) ok(t); }, 0);
    },
    timelineSubscribe: function(topic, ok, err) {
      _native.timelineSubscribe(String(topic), true);
      setTimeout(function() { if (ok) ok(); }, 0);
    },
    timelineUnsubscribe: function(topic, ok, err) {
      _native.timelineSubscribe(String(topic), false);
      setTimeout(function() { if (ok) ok(); }, 0);
    },
    timelineSubscriptions: function(ok, err) {
      var topics = _native.timelineSubscriptions();
      setTimeout(function() { if (ok) ok(topics); }, 0);
    },
    insertTimelinePin: function(pin) {
      _native.timelinePin(typeof pin === 'string' ? pin : JSON.stringify(pin), false);
    },
    deleteTimelinePin: function(id) { _native.timelinePin(String(id), true); },
    appGlanceReload: function(slices, ok, err) { setTimeout(function() { if (ok) ok(slices); }, 0); }
  };

  // Plugins: the phone-side sources and actions of installed plugins and of the phone itself.
  var P = window.Pebble, subs = {}, nextSub = 1, actions = {}, nextAction = 1;
  P.enumeratePlugins = function() {
    try { return JSON.parse(_native.plugins()); } catch (e) { return []; }
  };
  P.subscribeToSource = function(opts) {
    opts = opts || {};
    var id = nextSub++, request = {};
    subs[id] = opts;
    ['category', 'item', 'plugin', 'properties', 'iconPixelSize', 'limit', 'maxStalenessMs'].forEach(function(k) {
      if (opts[k] !== undefined && opts[k] !== null) request[k] = opts[k];
    });
    _native.subscribe(id, JSON.stringify(request));
    return { unsubscribe: function() { if (subs[id]) { delete subs[id]; _native.unsubscribe(id); } } };
  };
  P.subscribeSource = P.subscribeToSource;
  // Everything an app declares is allowed: StoneFruit shows it in My Apps.
  function permission(p) { return Promise.resolve(_native.permission(String(p)) ? 'granted' : 'denied'); }
  P.permissions = { query: permission, request: permission };
  P.readSource = function(opts) {
    return new Promise(function(resolve, reject) {
      var o = {}, sub;
      for (var k in opts || {}) o[k] = opts[k];
      o.onData = function(envelope) { sub.unsubscribe(); resolve(envelope); };
      o.onError = function(error) { sub.unsubscribe(); reject(error); };
      sub = P.subscribeToSource(o);
    });
  };
  window._pkjsSource = function(id, ok, json) {
    var s = subs[id]; if (!s) return;
    var value = JSON.parse(json);
    try { if (ok) { if (s.onData) s.onData(value); } else if (s.onError) s.onError(value); }
    catch (e) { console.error('subscribeToSource ' + (ok ? 'onData' : 'onError') + ': ' + e + (e.stack ? '\n' + e.stack : '')); }
  };
  P.invokeAction = function(opts) {
    opts = opts || {};
    return new Promise(function(resolve) {
      var id = nextAction++;
      actions[id] = resolve;
      try {
        _native.invokeAction(id, JSON.stringify({ plugin: opts.plugin, action: opts.action, args: opts.args || {}, timeoutMs: opts.timeoutMs }));
      } catch (e) {
        delete actions[id];
        resolve({ ok: false, code: 'UNKNOWN', message: String(e) });
      }
    });
  };
  window._pkjsActionResult = function(id, json) {
    var resolve = actions[id]; if (!resolve) return; delete actions[id];
    resolve(JSON.parse(json));
  };
  // The app's settings page, while it is open.
  P.sendConfigMessage = function(message) {
    _native.configMessage(JSON.stringify(message === undefined ? null : message));
  };
  window._pkjsConfigMessage = function(id, kind, json) {
    var done = false;
    function respond(reply) {
      if (done) return; done = true;
      _native.respond(id, JSON.stringify(reply === undefined ? null : reply));
    }
    if (!(listeners.configmessage || []).length) { respond({ error: 'no configmessage listener registered' }); return; }
    dispatch('configmessage', { data: JSON.parse(json), respond: respond });
  };
})();
"""#
}

/// What a plugin's script writes against, evaluated after PKJSBootstrap (whose fetch,
/// WebSocket, localStorage and timers plugins share) and before the script. The host asks the
/// script through `_pluginRequest`, and the script answers once through `_native.respond`.
enum PluginBootstrap {
    static let source = #"""
(function() {
  var P = window.Pebble, handlers = {};
  P.registerSourceHandler = function(fn) { handlers.source = fn; };
  P.registerActionHandler = function(fn) { handlers.action = fn; };
  P.registerConfigHandler = function(fn) { handlers.config = fn; };
  P.refreshSources = function(keys) { _native.refreshSources(JSON.stringify(keys || [])); };
  P.showNotification = function(n) { _native.showNotification(typeof n === 'string' ? n : JSON.stringify(n || {})); };
  P.secureStorage = {
    getItem: function(k) { var v = _native.secureGet(String(k)); return Promise.resolve(v === undefined ? null : v); },
    setItem: function(k, v) { _native.secureSet(String(k), String(v)); return Promise.resolve(); },
    removeItem: function(k) { _native.secureRemove(String(k)); return Promise.resolve(); }
  };
  function noAccounts() { var e = new Error('Sign-in through Pebble accounts is not available in StoneFruit'); e.code = 'AUTH_REQUIRED'; return Promise.reject(e); }
  P.oauth = { authorize: noAccounts, getToken: noAccounts, getAccessToken: noAccounts, signOut: function() { return Promise.resolve(); } };

  function settle(handler, args, fail) {
    try {
      var result = handler.apply(null, args);
      if (result && typeof result.then === 'function') result.then(null, fail);
    } catch (e) { fail(e); }
  }

  window._pluginRequest = function(id, kind, json) {
    var done = false, request = JSON.parse(json);
    function reply(value) {
      if (done) return; done = true;
      _native.respond(id, JSON.stringify(value === undefined ? null : value));
    }
    if (kind === 'config') {
      if (!handlers.config) { reply({ error: 'no config handler registered' }); return; }
      settle(handlers.config, [request, reply], function(e) { reply({ error: String(e) }); });
      return;
    }
    var action = kind === 'action';
    var respond = {
      data: function(envelope) { reply(envelope || { instances: [] }); },
      ok: function(result) {
        result = result || {};
        reply({ ok: true, text: result.text == null ? null : String(result.text), refreshed: result.refreshed || [] });
      },
      error: function(code, message) {
        var error = { code: code || 'UNKNOWN', message: message == null ? '' : String(message) };
        reply(action ? { ok: false, code: error.code, message: error.message } : { error: error });
      }
    };
    var handler = handlers[kind];
    if (!handler) { respond.error('PLUGIN_UNAVAILABLE', 'The plugin has no ' + kind + ' handler'); return; }
    settle(handler, [request, respond], function(e) {
      console.error(kind + ' handler: ' + e + (e && e.stack ? '\n' + e.stack : ''));
      respond.error('UNKNOWN', String(e));
    });
  };
})();
"""#
}
