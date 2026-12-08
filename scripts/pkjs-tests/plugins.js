// Plugin consumer APIs, against the built-in plugins (and the Dashboard demo plugin, if
// installed). Results are logged as `PLTEST PASS|FAIL <name>`.
function result(name, ok, detail) { console.log('PLTEST ' + (ok ? 'PASS ' : 'FAIL ') + name + (detail ? ' ' + detail : '')); }

var DEMO = '8b1c6b0e-7d6a-4cf2-a9b2-2c3f8b1c6b0e';
var plugins = Pebble.enumeratePlugins();
var uuids = plugins.map(function (p) { return p.uuid; });
result('enumerate built-ins', uuids.indexOf('00000000-0000-0000-0001-000000000007') !== -1, uuids.length + ' plugins');
var demo = uuids.indexOf(DEMO) !== -1;

var units = Pebble.subscribeToSource({
  category: 'preferences', item: 'units',
  onData: function (e) {
    units.unsubscribe();
    var t = e.instances[0].properties.temperature.shortText.text;
    result('units', e.pluginUuid === '00000000-0000-0000-0001-000000000009' && /celsius|fahrenheit/.test(t), t);
  },
  onError: function (e) { result('units', false, JSON.stringify(e)); }
});

Pebble.subscribeToSource({
  category: 'nope', item: 'none',
  onData: function () { result('unknown source errors', false); },
  onError: function (e) { result('unknown source errors', e.code === 'PLUGIN_UNAVAILABLE'); }
});

Pebble.readSource({ category: 'watch', item: 'app' })
  .then(function (e) { result('readSource', Array.isArray(e.instances), e.instances.length + ' apps'); },
        function (e) { result('readSource', false, JSON.stringify(e)); });

Pebble.invokeAction({ plugin: '00000000-0000-0000-0001-000000000007', action: 'bogus' })
  .then(function (r) { result('unknown action', r.ok === false && r.code === 'INVALID_REQUEST'); });
Pebble.invokeAction({ plugin: '00000000-0000-0000-0001-0000000000ff', action: 'x' })
  .then(function (r) { result('unknown plugin', r.ok === false && r.code === 'PLUGIN_UNAVAILABLE'); });

if (demo) {
  var updates = 0;
  var sub = Pebble.subscribeToSource({
    category: 'demo', item: 'message', plugin: DEMO,
    onData: function (e) {
      updates++;
      if (updates === 1) {
        result('JS plugin source', e.instances[0].properties.text.shortText.text.length > 0);
        Pebble.invokeAction({ plugin: DEMO, action: 'clear_message', args: { reason: 'test' } })
          .then(function (r) { result('JS plugin action', r.ok === true && r.refreshed[0] === 'demo/message', r.text); });
      } else if (updates === 2) {
        result('refreshSources re-delivers', true);
        sub.unsubscribe();
      }
    },
    onError: function (e) { result('JS plugin source', false, JSON.stringify(e)); }
  });
} else {
  console.log('PLTEST SKIP demo plugin: install Dashboard (Plugin Demo) to test a JS plugin');
}
