var FACE = {
  name: 'Meridian',
  tides: true,
  common: false,
  defaults: {Theme: 0, Temperature: 1, Rain: 1, Busy: 1, Daylight: 1, Tide: 1, Moon: 1, Wind: 1, Steps: 1, Goal: 10000, Top: 'auto', Bottom: 'auto'},
  options: [
    {section: 'Look'},
    {key: 'Theme', label: 'Colors', type: 'select', options: [[0, 'Sky'], [1, 'Coral'], [2, 'Lagoon'], [3, 'Arcade'], [4, 'Sunshine'], [5, 'Slate']]},
    {section: 'The next 12 hours'},
    {key: 'Temperature', label: 'Temperature', type: 'toggle'},
    {key: 'Rain', label: 'Rain', type: 'toggle'},
    {key: 'Busy', label: 'Busy', type: 'toggle'},
    {key: 'Daylight', label: 'Daylight', type: 'toggle'},
    {key: 'Tide', label: 'Tide', type: 'toggle'},
    {section: 'Now'},
    {key: 'Moon', label: 'Moon', type: 'toggle'},
    {key: 'Wind', label: 'Wind', type: 'toggle'},
    {key: 'Steps', label: 'Steps', type: 'toggle'},
    {key: 'Goal', label: 'Step goal', type: 'select', options: [[5000, '5,000'], [7500, '7,500'], [10000, '10,000'], [12500, '12,500'], [15000, '15,000'], [20000, '20,000']]},
    {section: 'Complications'},
    {key: 'Top', label: 'Top', type: 'select', options: []},
    {key: 'Bottom', label: 'Bottom', type: 'select', options: []}
  ],
  // In the order of the watch's layers.
  message: function (s) {
    var layers = 0;
    ['Temperature', 'Rain', 'Busy', 'Daylight', 'Tide', 'Moon', 'Wind', 'Steps'].forEach(function (k, i) {
      if (parseInt(s[k], 10)) layers |= 1 << i;
    });
    return {Layers: layers, StepGoal: parseInt(s.Goal, 10) || 10000};
  },
  prepare: function (open) {
    choices(function (list) {
      var s = faceSettings();
      FACE.options.forEach(function (o) {
        if (o.key === 'Top' || o.key === 'Bottom') o.options = withPicked(list, s[o.key]);
      });
      open();
    });
  },
  fetch: function () {
    sent = {};
    fetchBusy();
    fetchComplications();
  }
};

// What was last sent, and when: the same again only after a while, in case the watch missed it.
var sent = {};
function sendNew(name, msg) {
  var json = JSON.stringify(msg), last = sent[name];
  if (last && last.json === json && Date.now() - last.at < 30 * 60 * 1000) return;
  sent[name] = {json: json, at: Date.now()};
  send(msg);
}

// When you're busy, as 5-minute steps from the first start: two bytes for each stretch.
var busy = null;
function fetchBusy() {
  if (!Pebble.subscribeToSource) return;
  if (busy) busy.unsubscribe();
  busy = Pebble.subscribeToSource({
    category: 'calendar',
    item: 'event',
    properties: ['starts_at', 'ends_at', 'all_day', 'free'],
    limit: 25,
    onData: function (envelope) { sendBusy(envelope.instances || []); },
    onError: function (e) {
      console.log('calendar: ' + e.code + ' ' + e.message);
      if (e.code === 'PERMISSION_DENIED') sendBusy([]);
    }
  });
}

function sendBusy(events) {
  function yes(p) { return !!(p && p.boolean && p.boolean.value); }
  function time(p) { return p && p.timestamp ? p.timestamp.value : 0; }
  var spans = [];
  events.forEach(function (e) {
    var p = e.properties, from = time(p.starts_at), to = time(p.ends_at);
    if (yes(p.all_day) || yes(p.free) || !from || to <= from) return;
    // One that began long ago would push the rest out of a byte's reach.
    spans.push([Math.max(from, Math.floor(Date.now() / 3600000) * 3600 - 3600), to]);
  });
  spans.sort(function (a, b) { return a[0] - b[0]; });
  var start = spans.length ? Math.floor(spans[0][0] / 300) * 300 : 0;
  var joined = [];
  spans.forEach(function (s) {
    var from = Math.floor((s[0] - start) / 300), to = Math.min(255, Math.ceil((s[1] - start) / 300));
    if (from >= 255) return;
    var last = joined[joined.length - 1];
    // Overlapping, one stretch; back to back, two.
    if (last && from < last[1]) last[1] = Math.max(last[1], to);
    else joined.push([from, to]);
  });
  var bytes = [];
  joined.slice(0, 24).forEach(function (s) { bytes.push(s[0], s[1]); });
  sendNew('busy', bytes.length ? {BusyStart: start, Busy: bytes} : {BusyStart: 0});
}

// What the settings page offers: the usual readings under everyday names, then whatever else the
// installed plugins have that fits. A choice's value is the reading itself, as JSON.
var KNOWN = {
  'weather/location': ['Weather', {temperature: 'Temperature', feels_like: 'Feels like', condition: 'Conditions',
    high: 'High temperature', low: 'Low temperature', precipitation: 'Chance of rain', humidity: 'Humidity',
    wind_speed: 'Wind', uv_index: 'UV index', sun: 'Sunrise/sunset'}],
  'calendar/event': ['Calendar', {name: 'Next event', starts_at: 'Next event time', location: 'Next event place'}],
  'phone/phone_state': ['iPhone', {battery_level: 'iPhone battery'}],
  'music/track': ['Music', {title: 'Song', artist: 'Artist', album: 'Album'}]
};

function choices(done) {
  var groups = [], waiting = 1, seen = {};
  function finish() {
    if (!done) return;
    var list = [['auto', 'Automatic'], ['none', 'None'], ['date', 'Date']].concat(groups.filter(function (g) { return g.options.length; }));
    var d = done;
    done = null;
    d(list);
  }
  function answered() { if (!--waiting) finish(); }
  function add(group, category, item, property, label, instance) {
    var r = {category: category, item: item, property: property, label: label};
    if (instance) r.instance = instance;
    group.options.push([JSON.stringify(r), label]);
  }
  Pebble.enumeratePlugins().forEach(function (plugin) {
    (plugin.sources || []).forEach(function (source) {
      if (source.category === 'preferences' || source.category === 'watch') return;
      var shapes = source.properties || {};
      var fit = Object.keys(shapes).filter(function (p) {
        return ['shortText', 'numericValue', 'boolean'].some(function (s) { return shapes[p].indexOf(s) >= 0; });
      });
      (source.items || []).forEach(function (item) {
        var key = source.category + '/' + item, known = KNOWN[key];
        if (seen[key]) return;
        seen[key] = true;
        var group = {group: known ? known[0] : plugin.name, options: []};
        groups.push(group);
        if (known) {
          Object.keys(known[1]).forEach(function (p) { if (shapes[p] || (p === 'sun' && shapes.sunrise && shapes.sunset)) add(group, source.category, item, p, known[1][p]); });
        } else if (!source.supportsMultiple) {
          fit.sort().forEach(function (p) { add(group, source.category, item, p, words(p)); });
        } else {
          each(source.category, item, function (instance) {
            var p = instance.properties, name = ((p.name || {}).shortText || {}).text;
            if (!name) return;
            // Of a device, what matters most about it.
            if (key === 'home/device') {
              var state = ['locked', 'temperature', 'on'].filter(function (s) { return p[s]; })[0];
              if (state) add(group, source.category, item, state, name, instance.instanceId);
              return;
            }
            fit.sort().forEach(function (f) {
              if (f !== 'name' && p[f]) add(group, source.category, item, f, name + ' ' + words(f).toLowerCase(), instance.instanceId);
            });
          });
        }
      });
    });
  });
  function each(category, item, found) {
    var over = false;
    waiting++;
    var s = Pebble.subscribeToSource({category: category, item: item, limit: 20,
      onData: function (envelope) { end(envelope.instances || []); },
      onError: function () { end([]); }});
    function end(instances) {
      if (over) return;
      over = true;
      setTimeout(function () { s.unsubscribe(); }, 0);
      if (done) instances.forEach(found);
      answered();
    }
  }
  // One that doesn't answer doesn't keep the page from opening.
  setTimeout(finish, 2000);
  answered();
}

function words(property) {
  var w = property.replace(/_/g, ' ');
  return w.charAt(0).toUpperCase() + w.slice(1);
}

// The list with what's picked in it, even when that isn't there now, such as a device out of reach.
function withPicked(list, value) {
  var there = list.some(function (o) { return o.group ? o.options.some(function (p) { return p[0] === value; }) : o[0] === value; });
  return there ? list : list.concat([[value, reading(value).label]]);
}

function reading(value) {
  try { return JSON.parse(value) || {}; } catch (e) { return {}; }
}

// In the middle, what's picked in the settings. Automatic is the first two of the user's preferred
// readings (preferences/complications). Without the iPhone, the ones it had last.
var STANDARD = [{category: 'weather', item: 'location', property: 'temperature', index: 0},
  {category: 'phone', item: 'phone_state', property: 'battery_level', index: 0}];
var chosen = null;
var readings = [];

function fetchComplications() {
  if (!Pebble.subscribeToSource) return;
  if (chosen) chosen.unsubscribe();
  chosen = Pebble.subscribeToSource({
    category: 'preferences',
    item: 'complications',
    onData: function (envelope) {
      var list = (envelope.instances || []).slice(0, 2).map(function (i) {
        var p = i.properties;
        return {category: p.category.shortText.text, item: p.item.shortText.text, property: p.property.shortText.text,
          index: p.index ? p.index.numericValue.value : 0};
      });
      localStorage.setItem('complications', JSON.stringify(list));
      showComplications(list);
    },
    onError: function () {
      var list = STANDARD;
      try { list = JSON.parse(localStorage.getItem('complications')) || STANDARD; } catch (e) {}
      showComplications(list);
    }
  });
}

var shown = null;
var suns = [];
function showComplications(preferred) {
  var s = faceSettings();
  var list = [s.Top, s.Bottom].map(function (value, i) {
    return value === 'auto' ? preferred[i] || null : value === 'none' ? null : value === 'date' ? {date: true} : reading(value);
  });
  var json = JSON.stringify(list);
  if (json === shown && sent.comp0) return;
  shown = json;
  readings.forEach(function (r) { r.unsubscribe(); });
  readings = [];
  suns.forEach(clearTimeout);
  suns = [];
  [0, 1].forEach(function (slot) {
    var r = list[slot];
    // The watch knows the date.
    if (r && r.date) { sendNew('comp' + slot, {CompSlot: slot, CompText: '', CompIcon: 24}); return; }
    if (!r || !r.category) { sendNew('comp' + slot, {CompSlot: slot, CompText: '', CompIcon: 0}); return; }
    var weather = r.category === 'weather' && r.item === 'location';
    // The next event is the first with a time.
    var next = r.category === 'calendar' && r.index === undefined;
    var asked = {
      category: r.category,
      item: r.item,
      properties: weather ? weatherAsked(r.property) : next ? [r.property, 'all_day'] : [r.property],
      onData: function (envelope) {
        var all = envelope.instances || [];
        var instance = all[r.index || 0];
        if (r.instance) instance = all.filter(function (i) { return i.instanceId === r.instance; })[0];
        if (next) instance = all.filter(function (i) {
          var day = i.properties.all_day;
          return !(day && day.boolean && day.boolean.value);
        })[0] || instance;
        var p = instance && instance.properties;
        if (p && r.property === 'sun') { showSun(slot, p); return; }
        sendNew('comp' + slot, {CompSlot: slot, CompText: p ? compText(r, p[r.property]) : '', CompIcon: p ? compIcon(r, p) : 0});
      },
      onError: function (e) { console.log(r.category + ': ' + e.code + ' ' + e.message); }
    };
    if (!next && !r.instance) asked.limit = (r.index || 0) + 1;
    readings.push(Pebble.subscribeToSource(asked));
  });
}

// The next of sunrise and sunset, and the one after it once that has passed.
function showSun(slot, p) {
  function at(v) { return v && v.timestamp ? v.timestamp.value : 0; }
  var now = Date.now() / 1000, rise = at(p.sunrise), set = at(p.sunset);
  var daily = p.daily_sunrise && p.daily_sunrise.series && p.daily_sunrise.series.timestamp;
  var rises = [rise].concat((daily && daily.values) || [], rise ? rise + 86400 : 0);
  var up = Math.min.apply(null, rises.filter(function (t) { return t > now; }));
  var down = set > now && set < up;
  var next = down ? set : up;
  clearTimeout(suns[slot]);
  // None, near the poles.
  if (!isFinite(next)) { sendNew('comp' + slot, {CompSlot: slot, CompText: '', CompIcon: 0}); return; }
  var d = new Date(next * 1000), h = d.getHours(), m = d.getMinutes();
  // On a 12-hour clock if the phone's own words for the sunset are.
  var words = parseInt(((p.sunset || {}).shortText || {}).text, 10), hour = new Date(set * 1000).getHours();
  if (hour > 12 && words === hour - 12) h = h % 12 || 12;
  sendNew('comp' + slot, {CompSlot: slot, CompText: h + ':' + (m < 10 ? '0' : '') + m, CompIcon: down ? 23 : 22});
  suns[slot] = setTimeout(function () { showSun(slot, p); }, (next - now + 1) * 1000);
}

// The same whichever is picked, so that another shows at once from the answer the phone has.
function weatherAsked(property) {
  var all = Object.keys(KNOWN['weather/location'][1]).concat('condition_code', 'sunrise', 'sunset', 'daily_sunrise');
  return all.indexOf(property) < 0 ? all.concat(property) : all;
}

function compText(r, v) {
  // The icon says it.
  if (!v || (r.category === 'weather' && /^condition/.test(r.property))) return '';
  var text = (v.shortText || v.longText || {}).text;
  if (text === undefined && v.numericValue) text = Math.round(v.numericValue.value * 10) / 10 + (v.numericValue.unit || '');
  if (text === undefined && v.boolean) text = v.boolean.value ? 'Yes' : 'No';
  // Short enough for the middle of the dial, and for the watch's 15 bytes.
  text = String(text === undefined ? '' : text).replace(/[\s ]*[AP]M$/i, '').replace(/°[CF]$/, '°');
  while (unescape(encodeURIComponent(text)).length > 15) text = Array.from(text).slice(0, -1).join('');
  return text;
}

function compIcon(r, p) {
  if (r.category === 'weather') {
    if (r.property === 'precipitation') return 6;
    if (r.property === 'sunrise') return 22;
    if (r.property === 'sunset') return 23;
    if (!/^(temperature|feels_like|condition|condition_code)$/.test(r.property)) return 0;
    function words(v) { return ((v || {}).longText || (v || {}).shortText || {}).text || ''; }
    return condition(words(p.condition_code), words(p.condition));
  }
  if (r.property === 'battery_level') {
    var n = (p.battery_level || {}).numericValue;
    return n ? 100 + Math.max(0, Math.min(100, Math.round(n.value))) : 0;
  }
  return r.category === 'calendar' ? 20 : r.category === 'music' ? 21 : 0;
}
