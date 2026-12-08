// Home's phone side: StoneFruit's Home plugin to the watch, and the watch's choices back.

var HOME = '00000000-0000-0000-0002-000000000001';
var MAX_ITEMS = 64;

var KIND_SCENE = 0;
var KIND_DEVICE = 1;
var FLAG_ON = 1, FLAG_SWITCH = 2, FLAG_DIM = 4, FLAG_LOCK = 8, FLAG_LOCKED = 16,
    FLAG_REACHABLE = 32, FLAG_TEMP = 64;

var scenes = [];
var devices = [];
var items = [];       // what the watch shows, in order
var sent = [];        // a signature of each item as last sent
var queue = [];
var sending = false;

// --- Sending, one message at a time ---------------------------------------------------------

function send(message) {
  queue.push(message);
  pump();
}

function pump() {
  if (sending || !queue.length) return;
  sending = true;
  var message = queue.shift();
  Pebble.sendAppMessage(message, function () {
    sending = false;
    pump();
  }, function () {
    sending = false;
    // The watch may be busy drawing: try once more, then move on.
    if (!message._retried) {
      message._retried = true;
      queue.unshift(message);
    }
    setTimeout(pump, 200);
  });
}

// Cuts text to fit the watch's buffers, without splitting a character.
function fit(text, bytes) {
  text = String(text || '');
  var out = '';
  var used = 0;
  for (var i = 0; i < text.length; i++) {
    var c = text.charCodeAt(i);
    var n = c < 0x80 ? 1 : c < 0x800 ? 2 : (c >= 0xD800 && c < 0xDC00) ? 4 : 3;
    if (used + n > bytes) break;
    out += text[i];
    if (n === 4) out += text[++i];
    used += n;
  }
  return out;
}

// --- The list -------------------------------------------------------------------------------

function text(property) {
  return property && property.shortText ? property.shortText.text : '';
}

function value(property, kind) {
  return property && property[kind] ? property[kind].value : undefined;
}

function deviceItem(instance) {
  var p = instance.properties;
  var on = value(p.on, 'boolean');
  var brightness = value(p.brightness, 'numericValue');
  var locked = value(p.locked, 'boolean');
  var temperature = text(p.temperature);
  var reachable = value(p.reachable, 'boolean') !== false;
  if (on === undefined && locked === undefined && !temperature) return null; // bridges and such

  var flags = reachable ? FLAG_REACHABLE : 0;
  var state;
  if (locked !== undefined) {
    flags |= FLAG_LOCK | (locked ? FLAG_LOCKED : 0);
    state = locked ? 'Locked' : 'Unlocked';
  } else if (on !== undefined) {
    flags |= FLAG_SWITCH | (on ? FLAG_ON : 0);
    if (brightness !== undefined) flags |= FLAG_DIM;
    state = on ? (brightness !== undefined ? 'On · ' + Math.round(brightness) + '%' : 'On') : 'Off';
  } else {
    state = '';
  }
  if (temperature) {
    flags |= FLAG_TEMP;
    state = state ? state + ' · ' + temperature : temperature;
  }
  if (!reachable) state = 'No response';
  return {
    id: instance.instanceId, kind: KIND_DEVICE, name: text(p.name), room: text(p.room),
    state: state, flags: flags, level: brightness === undefined ? 0 : Math.round(brightness),
    on: on, locked: locked
  };
}

function byName(a, b) {
  return a.name.localeCompare(b.name);
}

function rebuild() {
  var list = scenes.slice().sort(byName);
  var rooms = devices.slice().sort(function (a, b) {
    return a.room.localeCompare(b.room) || byName(a, b);
  });
  items = list.concat(rooms).slice(0, MAX_ITEMS);

  if (!items.length) {
    sent = [];
    send({ Count: 0, Status: 'Nothing in Home yet. Add accessories in the Home app.' });
    return;
  }
  var fresh = items.length !== sent.length;
  if (fresh) {
    send({ Count: items.length });
    sent = [];
  }
  items.forEach(function (item, i) {
    var message = {
      Index: i, Kind: item.kind, Flags: item.flags, Level: item.level,
      Name: fit(item.name, 31), Room: fit(item.room, 23), State: fit(item.state, 23)
    };
    var signature = JSON.stringify(message);
    if (sent[i] !== signature) {
      sent[i] = signature;
      send(message);
    }
  });
}

function failed(e) {
  var message = e && e.message ? e.message : 'Home is not available';
  if (e && e.code === 'PLUGIN_UNAVAILABLE') message = 'Update StoneFruit on your iPhone to use Home';
  items = [];
  sent = [];
  send({ Count: 0, Status: message });
}

function subscribe() {
  Pebble.subscribeToSource({
    category: 'home', item: 'device', plugin: HOME,
    onData: function (e) {
      devices = (e.instances || []).map(deviceItem).filter(function (d) { return d; });
      rebuild();
    },
    onError: failed
  });
  Pebble.subscribeToSource({
    category: 'home', item: 'scene', plugin: HOME,
    onData: function (e) {
      scenes = (e.instances || []).map(function (s) {
        return { id: s.instanceId, kind: KIND_SCENE, name: text(s.properties.name), room: '',
                 state: 'Scene', flags: 0, level: 0 };
      });
      rebuild();
    },
    onError: failed
  });
}

// --- The watch's choices --------------------------------------------------------------------

function act(action, args) {
  return Pebble.invokeAction({ plugin: HOME, action: action, args: args });
}

function report(result) {
  send({ Toast: fit(result.ok ? (result.text || 'Done') : (result.message || 'Could not do that'), 47) });
}

Pebble.addEventListener('appmessage', function (e) {
  var p = e.payload;
  var item = items[p.Index];
  if (p.Command === 0) {
    sent = [];
    rebuild();
    return;
  }
  if (!item) return;
  if (p.Command === 1) {
    if (item.kind === KIND_SCENE) {
      act('run_scene', { id: item.id }).then(report);
    } else if (item.flags & FLAG_LOCK) {
      act('set_locked', { id: item.id, locked: !item.locked }).then(report);
    } else {
      act('set_on', { id: item.id, on: !item.on }).then(report);
    }
  } else if (p.Command === 2) {
    var level = p.Level;
    if (level === 0) {
      act('set_on', { id: item.id, on: false }).then(report);
    } else {
      act('set_brightness', { id: item.id, brightness: level }).then(function (r) {
        if (r.ok && !item.on) return act('set_on', { id: item.id, on: true }).then(function () { report(r); });
        report(r);
      });
    }
  }
});

Pebble.addEventListener('ready', subscribe);
