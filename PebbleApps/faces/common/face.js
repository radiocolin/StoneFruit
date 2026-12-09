// What every StoneFruit watchface's PebbleKit JS shares: the weather from
// Open-Meteo where you are, and a settings page made from the face's FACE
// (defined above this file): {name, blurb, defaults, options}.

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
  {key: 'ShowHeartRate', label: 'Heart rate', type: 'toggle', note: 'From the last 15 minutes. Needs Pebble Health on.'}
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

function usesFahrenheit(s) {
  if (s.Units == 1) return true;
  if (s.Units == 2) return false;
  var lang = (typeof navigator !== 'undefined' && navigator.language) || 'en-US';
  return /-(US|LR|MM|BS|BZ|KY|PW)\b/i.test(lang);
}

var queue = [];
var sending = false;

function send(msg) {
  queue.push(msg);
  if (!sending) next();
}

function next() {
  if (!queue.length) { sending = false; return; }
  sending = true;
  var msg = queue.shift();
  Pebble.sendAppMessage(msg, next, function () { setTimeout(next, 1000); });
}

function sendSettings() {
  var s = faceSettings();
  var msg = {};
  WATCH_KEYS.forEach(function (k) { msg[k] = parseInt(s[k], 10) || 0; });
  send(msg);
}

// WMO weather codes, as the watch's conditions.
function condition(code) {
  if (code <= 1) return 1;
  if (code == 2) return 2;
  if (code == 3) return 3;
  if (code == 45 || code == 48) return 4;
  if (code >= 51 && code <= 57) return 5;
  if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82)) return 6;
  if (code >= 95) return 7;
  if ((code >= 71 && code <= 77) || code == 85 || code == 86) return 8;
  return 0;
}

var fetching = false;

function fetchWeather() {
  if (fetching) return;
  fetching = true;
  navigator.geolocation.getCurrentPosition(function (pos) {
    weatherAt(pos.coords.latitude, pos.coords.longitude);
  }, function () {
    fetching = false;
    console.log('weather: no location');
  }, {enableHighAccuracy: false, maximumAge: 30 * 60 * 1000, timeout: 30000});
}

function weatherAt(lat, lon) {
  var url = 'https://api.open-meteo.com/v1/forecast?latitude=' + lat.toFixed(3) + '&longitude=' + lon.toFixed(3) +
    '&current=temperature_2m,weather_code,wind_speed_10m,wind_direction_10m,relative_humidity_2m' +
    '&hourly=temperature_2m,precipitation_probability&daily=temperature_2m_max,temperature_2m_min' +
    '&forecast_days=2&timezone=auto&timeformat=unixtime';
  var xhr = new XMLHttpRequest();
  xhr.onload = function () {
    fetching = false;
    try {
      deliver(JSON.parse(xhr.responseText), lat, lon);
    } catch (e) {
      console.log('weather: ' + e);
    }
  };
  xhr.onerror = function () { fetching = false; console.log('weather: no answer'); };
  xhr.open('GET', url);
  xhr.send();
}

function deliver(json, lat, lon) {
  var f = usesFahrenheit(faceSettings());
  function t(c) { return Math.round(f ? c * 9 / 5 + 32 : c); }
  var cur = json.current, hourly = json.hourly, daily = json.daily;
  var now = Date.now() / 1000;
  var first = 0;
  while (first + 1 < hourly.time.length && hourly.time[first + 1] <= now) first++;
  var temps = [], precips = [];
  for (var i = 0; i < 12; i++) {
    var j = Math.min(first + i, hourly.time.length - 1);
    temps.push(Math.max(0, Math.min(255, t(hourly.temperature_2m[j]) + 128)));
    precips.push(hourly.precipitation_probability[j] || 0);
  }
  if (FACE.tides) fetchTides(lat, lon);
  var kph = cur.wind_speed_10m;
  send({
    Lat: Math.round(lat * 10000),
    Lon: Math.round(lon * 10000),
    Temp: t(cur.temperature_2m),
    TempC: Math.round(cur.temperature_2m),
    TempLow: t(daily.temperature_2m_min[0]),
    TempHigh: t(daily.temperature_2m_max[0]),
    Cond: condition(cur.weather_code),
    Wind: Math.round(f ? kph / 1.609 : kph),
    WindKph: Math.round(kph),
    WindDir: Math.round(cur.wind_direction_10m),
    WindUnit: f ? 'mph' : 'km/h',
    Humidity: Math.round(cur.relative_humidity_2m),
    Precip: precips[0],
    HourlyStart: hourly.time[first],
    HourlyTemp: temps,
    HourlyPrecip: precips
  });
}

// Hourly sea levels from Open-Meteo's marine forecast, for faces with tides.
// Inland, it has none: TideStart 0 says so.
function fetchTides(lat, lon) {
  var url = 'https://marine-api.open-meteo.com/v1/marine?latitude=' + lat.toFixed(3) + '&longitude=' + lon.toFixed(3) +
    '&hourly=sea_level_height_msl&forecast_days=3&timeformat=unixtime&cell_selection=sea';
  var xhr = new XMLHttpRequest();
  xhr.onload = function () {
    var start = 0, levels = [];
    try {
      var h = JSON.parse(xhr.responseText).hourly;
      var now = Date.now() / 1000;
      var first = 0;
      while (first + 1 < h.time.length && h.time[first + 1] <= now - 6 * 3600) first++;
      for (var i = 0; i < 30; i++) {
        var v = h.sea_level_height_msl[first + i];
        if (v === null || v === undefined) { levels = []; break; }
        levels.push(Math.max(0, Math.min(255, Math.round(v * 100 / 4) + 128)));
      }
      if (levels.length === 30) start = h.time[first];
    } catch (e) {
      console.log('tides: ' + e);
    }
    send({TideStart: start, TideLevels: levels.length ? levels : [128]});
  };
  xhr.onerror = function () { console.log('tides: no answer'); };
  xhr.open('GET', url);
  xhr.send();
}

function esc(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;');
}

function configURL() {
  var s = faceSettings();
  var rows = '';
  var open = false;
  COMMON_OPTIONS.concat(FACE.health ? HEALTH_OPTIONS : [], FACE.options).forEach(function (o) {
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
        o.options.map(function (p) {
          return '<option value="' + p[0] + '"' + (p[0] == v ? ' selected' : '') + '>' + esc(p[1]) + '</option>';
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
    'h1{font-size:30px;margin:8px 4px 4px}p.blurb{color:var(--dim);margin:0 4px 8px;font-size:15px}' +
    'h2{font-size:13px;font-weight:400;text-transform:uppercase;color:var(--dim);margin:22px 16px 6px}' +
    '.group{background:var(--card);border-radius:12px;overflow:hidden}' +
    '.row{display:flex;align-items:center;justify-content:space-between;min-height:44px;padding:0 16px;gap:12px}' +
    '.row+.row,.note+.row{border-top:.5px solid var(--line)}' +
    'select{font:inherit;color:var(--dim);background:none;border:0;text-align:right;max-width:60%}' +
    'input[type=checkbox]{appearance:none;width:51px;height:31px;border-radius:16px;background:var(--line);position:relative;transition:.2s;flex:none}' +
    'input[type=checkbox]:checked{background:#34c759}' +
    'input[type=checkbox]::after{content:"";position:absolute;top:2px;left:2px;width:27px;height:27px;border-radius:50%;background:#fff;transition:.2s;box-shadow:0 2px 4px #0003}' +
    'input[type=checkbox]:checked::after{left:22px}' +
    'p.note{color:var(--dim);font-size:13px;margin:-6px 16px 10px}' +
    'button{display:block;width:100%;margin-top:28px;padding:14px;border:0;border-radius:12px;background:var(--tint);color:#fff;font:600 17px -apple-system,system-ui}' +
    '</style></head><body><h1>' + esc(FACE.name) + '</h1><p class="blurb">' + esc(FACE.blurb) + '</p>' + rows +
    '<button id="save">Save</button><script>' +
    'document.getElementById("save").onclick=function(){var o={};' +
    'document.querySelectorAll("[data-key]").forEach(function(e){o[e.dataset.key]=e.type==="checkbox"?(e.checked?1:0):parseInt(e.value,10)});' +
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
  Pebble.openURL(configURL());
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
