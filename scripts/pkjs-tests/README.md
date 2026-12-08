# PebbleKit JS runtime tests

Debug builds of the iPhone app run a file as an app's PebbleKit JS when launched with
`-StoneFruitRunJS <path>`; results are logged as `WSTEST PASS|FAIL <name>`.

WebSocket:

```sh
python3 scripts/pkjs-tests/websocket-echo.py &   # needs `pip install websockets`
xcrun simctl launch --console-pty booted com.colinsentme.stonefruit \
  -StoneFruitRunJS "$PWD/scripts/pkjs-tests/websocket.js" | grep WSTEST
```

Plugins (the consumer APIs and built-in plugins; also a JS plugin if Dashboard (Plugin Demo)
is installed):

```sh
xcrun simctl launch --console-pty booted com.colinsentme.stonefruit \
  -StoneFruitRunJS "$PWD/scripts/pkjs-tests/plugins.js" | grep PLTEST
```

If the app can't read the file where it is, copy it into the app's container first
(`xcrun simctl get_app_container booted com.colinsentme.stonefruit data`, then its `tmp/`).
