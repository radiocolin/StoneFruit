// Pushes a user pin with a reminder and a notification, as timeline-enabled apps do.
var API = 'https://timeline-api.getpebble.com/v1/user/pins/';

function pushPin(token) {
  var start = new Date(Date.now() + 30 * 60 * 1000);
  var pin = {
    id: 'stonefruit-demo-' + start.getHours(),
    time: start.toISOString(),
    duration: 45,
    layout: {
      type: 'genericPin',
      title: 'Stone fruit tasting',
      subtitle: 'Orchard, row 4',
      body: 'Peaches, plums and apricots. Pushed by PebbleKit JS through the timeline API.',
      tinyIcon: 'system://images/TIMELINE_CALENDAR',
      primaryColor: '#FFFFFF',
      backgroundColor: '#FF5500'
    },
    reminders: [{
      time: new Date(start.getTime() - 15 * 60 * 1000).toISOString(),
      layout: { type: 'genericReminder', title: 'Stone fruit tasting', tinyIcon: 'system://images/NOTIFICATION_REMINDER' }
    }],
    createNotification: {
      layout: { type: 'genericNotification', title: 'New pin', body: 'Stone fruit tasting in 30 minutes',
                tinyIcon: 'system://images/NOTIFICATION_FLAG' }
    },
    actions: [{ title: 'Open demo', type: 'openWatchApp', launchCode: 7 }]
  };
  var xhr = new XMLHttpRequest();
  xhr.open('PUT', API + pin.id);
  xhr.setRequestHeader('Content-Type', 'application/json');
  xhr.setRequestHeader('X-User-Token', token);
  xhr.onload = function() {
    console.log('timeline PUT ' + xhr.status + ' ' + xhr.responseText);
    Pebble.sendAppMessage({ PinStatus: xhr.status === 200 ? 'Pin added!\nSee Timeline' : 'Error ' + xhr.status });
  };
  xhr.send(JSON.stringify(pin));
}

Pebble.addEventListener('ready', function() {
  Pebble.getTimelineToken(function(token) {
    console.log('timeline token ' + token);
  }, function(e) { console.log('no token: ' + e); });
});

Pebble.addEventListener('appmessage', function(e) {
  if (e.payload.PushPin) {
    Pebble.getTimelineToken(pushPin, function(err) {
      Pebble.sendAppMessage({ PinStatus: 'No token: ' + err });
    });
  }
});
