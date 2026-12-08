# PebbleKit JS runtime tests

Debug builds of the iPhone app run a file as an app's PebbleKit JS when launched with
`-StoneFruitRunJS <path>`; results are logged as `WSTEST PASS|FAIL <name>`.

WebSocket:

```sh
python3 scripts/pkjs-tests/websocket-echo.py &   # needs `pip install websockets`
xcrun simctl launch --console-pty booted com.colinsentme.stonefruit \
  -StoneFruitRunJS "$PWD/scripts/pkjs-tests/websocket.js" | grep WSTEST
```
