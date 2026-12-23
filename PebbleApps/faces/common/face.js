// What every StoneFruit watchface's PebbleKit JS shares: the weather from
// the phone, and a settings page made from the face's FACE
// (defined above this file): {name, defaults, options}.

var COMMON_OPTIONS = [
  {section: 'Time'},
  {key: 'Clock', label: 'Clock', type: 'select', options: [[0, 'Same as the watch'], [1, '12-hour'], [2, '24-hour']]},
  {section: 'Date'},
  {key: 'ShowDate', label: 'Show the date', type: 'toggle'},
  {key: 'DateFormat', label: 'Format', type: 'select', options: [[0, 'Tue 8 Dec'], [1, 'Tue, Dec 8'], [2, '2026-12-08']]},
  {section: 'Weather'},
  {key: 'ShowWeather', label: 'Show the weather', type: 'toggle'},
  {key: 'Units', label: 'Units', type: 'select', options: [[0, 'Automatic'], [1, '°F and mph'], [2, '°C and km/h']]}
];

// Faces with FACE.health show today's steps and the heart rate, when these are on.
var HEALTH_OPTIONS = [
  {section: 'Health'},
  {key: 'ShowSteps', label: 'Steps today', type: 'toggle'},
  {key: 'ShowHeartRate', label: 'Heart rate', type: 'toggle'}
];

// Pebble's own watches: builds for them define FACE_STORE.
var STORE_OPTIONS = typeof FACE_STORE === 'undefined' ? [] : [
  {section: 'Battery'},
  {key: 'ShowBattery', label: 'Show the battery', type: 'toggle'}
];

var WATCH_KEYS = ['Clock', 'ShowDate', 'DateFormat', 'ShowWeather', 'Theme', 'Opt1', 'Opt2', 'Opt3', 'ShowSteps',
  'ShowHeartRate'];

function faceSettings() {
  var s = {Clock: 0, ShowDate: 1, DateFormat: 0, ShowWeather: 1, Units: 0, Theme: 0, Opt1: 1, Opt2: 1, Opt3: 0, ShowSteps: 0, ShowHeartRate: 0};
  var k;
  for (k in FACE.defaults) s[k] = FACE.defaults[k];
  try {
    var saved = JSON.parse(localStorage.getItem('settings') || '{}');
    for (k in saved) s[k] = saved[k];
  } catch (e) {}
  return s;
}

var queue = [];
var sending = false;

function send(msg) {
  queue.push(msg);
  // What's sent in the same moment gathers first.
  if (!sending) { sending = true; setTimeout(next, 50); }
}

// Bytes a message takes on the watch, whose inbox holds 512.
function size(msg) {
  return Object.keys(msg).reduce(function (n, k) {
    var v = msg[k];
    return n + 7 + (Array.isArray(v) ? v.length : typeof v === 'string' ? unescape(encodeURIComponent(v)).length + 1 : 4);
  }, 1);
}

// Each message is a round trip to the watch, so what's waiting goes together, as far as it fits
// and in order: one that has a key of an earlier one's waits for the next.
function next() {
  if (!queue.length) { sending = false; return; }
  sending = true;
  var msg = {}, tries = 0;
  while (queue.length) {
    var more = queue[0];
    if (Object.keys(msg).length && (Object.keys(more).some(function (k) { return k in msg; }) || size(msg) + size(more) > 500)) break;
    for (var k in more) msg[k] = more[k];
    queue.shift();
  }
  (function attempt() {
    Pebble.sendAppMessage(msg, next, function () { setTimeout(++tries < 3 ? attempt : next, 1000); });
  })();
}

function sendSettings() {
  var s = faceSettings();
  var msg = {};
  WATCH_KEYS.forEach(function (k) { msg[k] = parseInt(s[k], 10) || 0; });
  if (STORE_OPTIONS.length) msg.ShowBattery = parseInt(s.ShowBattery, 10) || 0;
  // What only this face's watch side is sent.
  if (FACE.message) {
    var own = FACE.message(s);
    for (var k in own) msg[k] = own[k];
  }
  send(msg);
}

// The watch's conditions, from the codes weather sources use. Those have no fog or storms.
var CONDITIONS = {sun: 1, partly_cloudy: 2, cloudy: 3, light_rain: 6, heavy_rain: 6, light_snow: 8, heavy_snow: 8, rain_and_snow: 8};

function condition(code, words) {
  if (/thunder|storm/i.test(words) && !/snow/i.test(words)) return 7;
  if (/fog/i.test(words)) return 4;
  return CONDITIONS[code] || 0;
}

var weather = null;

function fetchWeather() {
  if (FACE.fetch) FACE.fetch();
  navigator.geolocation.getCurrentPosition(function (pos) {
    var lat = pos.coords.latitude, lon = pos.coords.longitude;
    send({Lat: Math.round(lat * 10000), Lon: Math.round(lon * 10000)});
    if (FACE.tides) fetchTides(lat, lon);
  }, function () {
    console.log('no location');
  }, {enableHighAccuracy: false, maximumAge: 30 * 60 * 1000, timeout: 30000});

  if (!Pebble.subscribeToSource) return;
  if (weather) weather.unsubscribe();
  weather = Pebble.subscribeToSource({
    category: 'weather',
    item: 'location',
    properties: ['temperature', 'high', 'low', 'condition', 'condition_code', 'wind_speed', 'wind_direction',
      'humidity', 'precipitation', 'hourly_temperature', 'hourly_precipitation'],
    limit: 1,
    onData: function (envelope) {
      var here = envelope.instances && envelope.instances[0];
      if (here) deliver(here.properties);
    },
    onError: function (e) { console.log('weather: ' + e.code + ' ' + e.message); }
  });
}

function deliver(p) {
  function number(name) { return p[name] && p[name].numericValue; }
  function words(name) {
    var v = p[name] || {};
    return (v.longText || v.shortText || {}).text || '';
  }
  var now = number('temperature');
  if (!now) return;
  var units = faceSettings().Units;
  var f = units == 1 || (units != 2 && /F/.test(now.unit));
  // To the units the face shows, from those the weather came in.
  function t(value, unit) {
    var c = /F/.test(unit) ? (value - 32) * 5 / 9 : value;
    return Math.round(f ? c * 9 / 5 + 32 : c);
  }
  var msg = {
    Temp: t(now.value, now.unit),
    TempC: Math.round(/F/.test(now.unit) ? (now.value - 32) * 5 / 9 : now.value),
    Cond: condition(words('condition_code'), words('condition'))
  };
  var high = number('high'), low = number('low');
  if (high) msg.TempHigh = t(high.value, high.unit);
  if (low) msg.TempLow = t(low.value, low.unit);
  var wind = number('wind_speed');
  if (wind) {
    // Automatic keeps the phone's unit, which needn't go with the temperature's: °C and mph in the UK.
    var speeds = {'km/h': 1, 'm/s': 3.6, mph: 1.609, knots: 1.852};
    var unit = speeds[wind.unit] ? wind.unit : 'km/h';
    var to = units == 1 ? 'mph' : units == 2 ? 'km/h' : unit;
    var kph = wind.value * speeds[unit];
    msg.Wind = Math.round(kph / speeds[to]);
    msg.WindUnit = to;
    msg.WindKph = Math.round(kph);
  }
  var from = number('wind_direction'), humidity = number('humidity'), rain = number('precipitation');
  if (from) msg.WindDir = Math.round(from.value);
  if (humidity) msg.Humidity = Math.round(humidity.value);
  if (rain) msg.Precip = Math.round(rain.value);
  var hours = p.hourly_temperature && p.hourly_temperature.series;
  if (hours && hours.numericValue) {
    var chances = p.hourly_precipitation && p.hourly_precipitation.series;
    var step = hours.stepSec || 3600;
    var first = Math.max(0, Math.floor((Date.now() / 1000 - hours.start) / step));
    var temps = [], precips = [];
    for (var i = first; i < first + 12; i++) {
      var values = hours.numericValue.values;
      var v = values[Math.min(i, values.length - 1)];
      temps.push(Math.max(0, Math.min(255, t(v === null ? now.value : v, hours.numericValue.unit) + 128)));
      precips.push((chances && chances.numericValue && chances.numericValue.values[i]) || 0);
    }
    msg.HourlyStart = hours.start + first * step;
    msg.HourlyTemp = temps;
    msg.HourlyPrecip = precips;
  }
  send(msg);
}

// Hourly sea levels, for faces with tides: from NOAA's tide predictions with one of its stations
// nearby, tidal rivers included, else from Open-Meteo's marine forecast.
function fetchTides(lat, lon) {
  tideStations(lat, lon, function (ids) { fetchStation(ids, 0, lat, lon); });
}

function getJSON(url, done, failed) {
  var xhr = new XMLHttpRequest();
  xhr.onload = function () {
    var answer = null;
    try { answer = JSON.parse(xhr.responseText); } catch (e) {}
    if (xhr.status >= 500 || !answer) failed();
    else done(answer);
  };
  xhr.onerror = failed;
  xhr.open('GET', url);
  xhr.send();
}

function sendTides(start, metres) {
  send({TideStart: start, TideLevels: metres.map(function (v) {
    return Math.max(0, Math.min(255, Math.round(v * 100 / 4) + 128));
  })});
}

function kilometres(lat, lon, lat2, lon2) {
  var rad = Math.PI / 180, dLat = (lat2 - lat) * rad / 2, dLon = (lon2 - lon) * rad / 2;
  var a = Math.pow(Math.sin(dLat), 2) + Math.cos(lat * rad) * Math.cos(lat2 * rad) * Math.pow(Math.sin(dLon), 2);
  return 12742 * Math.asin(Math.min(1, Math.sqrt(a)));
}

// The three nearest of NOAA's stations within 50 km. The whole list is only fetched again some way
// from where it last was, or after three months.
function tideStations(lat, lon, done) {
  var kept = null;
  try { kept = JSON.parse(localStorage.getItem('tideStations')); } catch (e) {}
  if (kept && Date.now() - kept.at < 90 * 86400000 && kilometres(lat, lon, kept.lat, kept.lon) < 5) { done(kept.ids); return; }
  getJSON('https://api.tidesandcurrents.noaa.gov/mdapi/prod/webapi/stations.json?type=tidepredictions', function (answer) {
    if (!answer.stations) { done([]); return; }
    var ids = answer.stations.map(function (s) {
      return {id: s.id, km: kilometres(lat, lon, s.lat, s.lng)};
    }).filter(function (s) { return s.km <= 50; }).sort(function (a, b) { return a.km - b.km; })
      .slice(0, 3).map(function (s) { return s.id; });
    localStorage.setItem('tideStations', JSON.stringify({at: Date.now(), lat: lat, lon: lon, ids: ids}));
    done(ids);
  }, function () { console.log('tides: no stations'); done([]); });
}

function fetchStation(ids, i, lat, lon) {
  if (i >= ids.length) { fetchMarine(lat, lon); return; }
  var from = new Date(Date.now() - 36 * 3600000);
  function two(n) { return (n < 10 ? '0' : '') + n; }
  // High and low water is all that many stations have.
  getJSON('https://api.tidesandcurrents.noaa.gov/api/prod/datagetter?product=predictions&interval=hilo&datum=MLLW' +
    '&units=metric&time_zone=gmt&format=json&range=96&station=' + encodeURIComponent(ids[i]) + '&begin_date=' +
    from.getUTCFullYear() + two(from.getUTCMonth() + 1) + two(from.getUTCDate()), function (answer) {
    var start = Math.floor(Date.now() / 3600000) * 3600 - 6 * 3600;
    var levels = betweenTides(answer.predictions || [], start);
    if (levels) sendTides(start, levels);
    else fetchStation(ids, i + 1, lat, lon);
  }, function () {
    // The watch keeps what it has.
    console.log('tides: no answer');
  });
}

// 30 hourly levels from the times of high and low water, along half a cosine from each to the next,
// and from the middle of the tide, as the marine forecast's are from the mean sea level.
function betweenTides(predictions, start) {
  var sums = {H: 0, L: 0}, counts = {H: 0, L: 0};
  var tides = predictions.map(function (p) {
    var t = p.t.split(/[- :]/), v = parseFloat(p.v), kind = p.type.charAt(0);
    sums[kind] += v;
    counts[kind]++;
    return {at: Date.UTC(t[0], t[1] - 1, t[2], t[3], t[4]) / 1000, v: v};
  });
  if (!counts.H || !counts.L) return null;
  var middle = (sums.H / counts.H + sums.L / counts.L) / 2, levels = [];
  for (var i = 0, n = 0; i < 30; i++) {
    var at = start + i * 3600;
    while (n + 1 < tides.length && tides[n + 1].at <= at) n++;
    var a = tides[n], b = tides[n + 1];
    if (!b || at < a.at) return null;
    levels.push((a.v + b.v) / 2 + (a.v - b.v) / 2 * Math.cos(Math.PI * (at - a.at) / (b.at - a.at)) - middle);
  }
  return levels.every(isFinite) ? levels : null;
}

// Inland, it has none: TideStart 0 says so.
function fetchMarine(lat, lon) {
  getJSON('https://marine-api.open-meteo.com/v1/marine?latitude=' + lat.toFixed(2) + '&longitude=' + lon.toFixed(2) +
    '&hourly=sea_level_height_msl&forecast_days=3&timeformat=unixtime&cell_selection=sea', function (answer) {
    var h = answer.hourly || {}, times = h.time || [], first = 0;
    while (first + 1 < times.length && times[first + 1] <= Date.now() / 1000 - 6 * 3600) first++;
    var levels = (h.sea_level_height_msl || []).slice(first, first + 30);
    if (levels.length === 30 && levels.every(function (v) { return typeof v === 'number'; })) sendTides(times[first], levels);
    else sendTides(0, [0]);
  }, function () { console.log('tides: no answer'); });
}

function esc(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;');
}

function configURL() {
  var s = faceSettings();
  var rows = '';
  var open = false;
  (FACE.common === false ? [] : COMMON_OPTIONS).concat(FACE.health ? HEALTH_OPTIONS : [], STORE_OPTIONS, FACE.options).forEach(function (o) {
    if (o.section) {
      if (open) rows += '</div>';
      rows += '<h2>' + esc(o.section) + '</h2><div class="group">';
      open = true;
      return;
    }
    var v = s[o.key];
    if (o.type === 'toggle') {
      rows += '<label class="row"><span>' + esc(o.label) + '</span><input type="checkbox" data-key="' + o.key + '"' +
        (parseInt(v, 10) ? ' checked' : '') + '></label>';
    } else {
      rows += '<label class="row"><span>' + esc(o.label) + '</span><select data-key="' + o.key + '">' +
        o.options.map(function choice(p) {
          if (p.group) return '<optgroup label="' + esc(p.group) + '">' + p.options.map(choice).join('') + '</optgroup>';
          return '<option value="' + esc(p[0]) + '"' + (p[0] == v ? ' selected' : '') + '>' + esc(p[1]) + '</option>';
        }).join('') + '</select></label>';
    }
    if (o.note) rows += '<p class="note">' + esc(o.note) + '</p>';
  });
  if (open) rows += '</div>';
  var html = '<!DOCTYPE html><html><head><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">' +
    '<style>' +
    ':root{color-scheme:light dark;--bg:#f2f2f7;--card:#fff;--line:#c6c6c8;--dim:#6c6c70;--tint:#e8590c}' +
    '@media(prefers-color-scheme:dark){:root{--bg:#000;--card:#1c1c1e;--line:#38383a;--dim:#98989f}}' +
    'body{margin:0;padding:16px 16px 40px;font:17px -apple-system,system-ui;background:var(--bg)}' +
    'h1{font-size:30px;margin:8px 4px 4px}' +
    'h2{font-size:13px;font-weight:400;text-transform:uppercase;color:var(--dim);margin:22px 16px 6px}' +
    '.group{background:var(--card);border-radius:12px;overflow:hidden}' +
    '.row{display:flex;align-items:center;justify-content:space-between;min-height:44px;padding:0 16px;gap:12px}' +
    '.row+.row,.note+.row{border-top:.5px solid var(--line)}' +
    'select{font:inherit;color:var(--dim);background:none;border:0;text-align:right;max-width:60%}' +
    'input[type=checkbox]{appearance:none;width:51px;height:31px;border-radius:16px;background:var(--line);position:relative;transition:.2s;flex:none}' +
    'input[type=checkbox]:checked{background:#34c759}' +
    'input[type=checkbox]::after{content:"";position:absolute;top:2px;left:2px;width:27px;height:27px;border-radius:50%;background:#fff;transition:.2s;box-shadow:0 2px 4px #0003}' +
    'input[type=checkbox]:checked::after{left:22px}' +
    'p.credit{margin:10px 16px;font-size:13px}p.credit,p.credit a{color:var(--dim)}' +
    'p.note{color:var(--dim);font-size:13px;margin:-6px 16px 10px}' +
    'button{display:block;width:100%;margin-top:28px;padding:14px;border:0;border-radius:12px;background:var(--tint);color:#fff;font:600 17px -apple-system,system-ui}' +
    '</style></head><body><h1>' + esc(FACE.name) + '</h1>' + rows +
    // Open-Meteo's licence asks for this link.
    (FACE.tides ? '<p class="credit">Tides by <a href="https://tidesandcurrents.noaa.gov/">NOAA</a> and <a href="https://open-meteo.com/">Open-Meteo.com</a></p>' : '') +
    '<button id="save">Save</button><script>' +
    'document.getElementById("save").onclick=function(){var o={};' +
    'document.querySelectorAll("[data-key]").forEach(function(e){o[e.dataset.key]=e.type==="checkbox"?(e.checked?1:0):isNaN(e.value)?e.value:parseInt(e.value,10)});' +
    'location.href="pebblejs://close#"+encodeURIComponent(JSON.stringify(o))};' +
    '</script></body></html>';
  return 'data:text/html;charset=utf-8,' + encodeURIComponent(html);
}

Pebble.addEventListener('ready', function () {
  sendSettings();
  fetchWeather();
});

Pebble.addEventListener('appmessage', function (e) {
  if (e.payload && (e.payload.Request !== undefined || e.payload[0] !== undefined)) fetchWeather();
});

Pebble.addEventListener('showConfiguration', function () {
  function open() { Pebble.openURL(configURL()); }
  // What there is to choose may take asking.
  if (FACE.prepare) FACE.prepare(open);
  else open();
});

Pebble.addEventListener('webviewclosed', function (e) {
  if (!e || !e.response) return;
  var o;
  try {
    o = JSON.parse(e.response);
  } catch (x) {
    try { o = JSON.parse(decodeURIComponent(e.response)); } catch (y) { return; }
  }
  var s = faceSettings();
  var unitsChanged = o.Units !== undefined && o.Units != s.Units;
  for (var k in o) s[k] = o[k];
  localStorage.setItem('settings', JSON.stringify(s));
  sendSettings();
  if (unitsChanged || s.ShowWeather) fetchWeather();
});
