var results = [];
function done(name, ok, detail) { console.log('WSTEST ' + (ok ? 'PASS ' : 'FAIL ') + name + (detail ? ' ' + detail : '')); }
var ws = new WebSocket('ws://127.0.0.1:8765/', ['chat']);
done('connecting state', ws.readyState === WebSocket.CONNECTING);
var step = 0;
ws.onopen = function() {
  done('open', ws.readyState === 1, 'protocol=' + ws.protocol);
  ws.send('hello');
};
ws.addEventListener('message', function(e) {
  step++;
  if (step === 1) {
    done('text echo', e.data === 'hello');
    ws.send(new Uint8Array([1, 2, 250]));
  } else if (step === 2) {
    var u = new Uint8Array(e.data);
    done('binary echo', e.data instanceof ArrayBuffer && u.length === 3 && u[2] === 250);
    ws.send('close-me');
  }
});
ws.onclose = function(e) {
  done('server close', e.code === 4001 && e.reason === 'asked to', 'code=' + e.code + ' reason=' + e.reason + ' clean=' + e.wasClean);
  var bad = new WebSocket('ws://127.0.0.1:9/');
  bad.onerror = function() { done('error event', true); };
  bad.onclose = function(e) {
    done('failed close', e.code === 1006 && bad.readyState === 3);
    var c = new WebSocket('ws://127.0.0.1:8765/', 'chat');
    c.onopen = function() { c.close(1000, 'bye'); };
    c.onclose = function(e) { done('client close', e.code === 1000 && e.wasClean, 'code=' + e.code); };
  };
};
