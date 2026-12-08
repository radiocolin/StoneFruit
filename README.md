# StoneFruit — PebbleOS on Apple Watch

StoneFruit runs the open-source PebbleOS ([coredevices/PebbleOS](https://github.com/coredevices/PebbleOS))
as a watchOS app. The firmware is not emulated. The `native` board compiles it
straight to Apple Watch machine code (`arm64` and `arm64_32`), with its kernel
threads on pthreads. Third-party `.pbw` apps, which are ARM Thumb code, run in
the firmware's own Samsa interpreter. An iPhone companion app installs apps and
sends notifications and calendar pins.

## Screenshots

On the watch, with Mario Time from the Pebble store. The bars at the edges are the
Pebble's buttons; the gear opens the watch app's settings.

<p>
<img src="docs/screenshots/watch-mario.png" width="200" alt="Mario Time watchface">
<img src="docs/screenshots/watch-timeline.png" width="200" alt="Timeline pins">
<img src="docs/screenshots/watch-notification.png" width="200" alt="A notification">
<img src="docs/screenshots/watch-launcher.png" width="200" alt="The app launcher">
</p>
<p>
<img src="docs/screenshots/watch-weather.png" width="200" alt="Weather, from WeatherKit">
<img src="docs/screenshots/watch-health.png" width="200" alt="Health, from Apple Health">
<img src="docs/screenshots/watch-home.png" width="200" alt="The Home app switching on a lamp">
<img src="docs/screenshots/watch-home-brightness.png" width="200" alt="Setting a light's brightness in Home">
</p>

Mario Time again with **Fill screen** on and **Screen** set to **Pebble LCD**:

<img src="docs/screenshots/watch-mario-lcd.png" width="200" alt="Mario Time, filling the screen with the Pebble LCD look">

On the iPhone: the **Store**, an app's page, **My Apps**, the **Watch** tab and **Apple Watch**
settings.

<p>
<img src="docs/screenshots/phone-store.png" width="160" alt="Store">
<img src="docs/screenshots/phone-store-app.png" width="160" alt="An app in the store">
<img src="docs/screenshots/phone-my-apps.png" width="160" alt="My Apps">
<img src="docs/screenshots/phone-watch.png" width="160" alt="The Watch tab">
<img src="docs/screenshots/phone-apple-watch.png" width="160" alt="Apple Watch settings">
</p>

The weather is live; the notification, pins, health data and the Home app's accessories are
made up. The iPhone screenshots come from `PhoneUITests/ReadmeScreenshotTests.swift`.

## Layout

| Path | What |
| --- | --- |
| `PebbleOS/` | Upstream PebbleOS (submodule); the watchOS port is `patches/pebbleos-watchos.patch` |
| `scripts/build-pebbleos.sh` | Builds the firmware for all watchOS slices → `Frameworks/PebbleOS.xcframework` |
| `WatchApp/` | SwiftUI watch app: display, bezel buttons, Crown, touch, Pebble Protocol, sensors |
| `WatchWidget/` | The complication that opens StoneFruit from the watch face |
| `PhoneApp/` | SwiftUI iPhone companion: app store, app library, PebbleKit JS runtime, music, notifications, calendar, reminders, plugins |
| `Shared/` | WatchConnectivity message keys |
| `PebbleApps/stonefruit-face/` | A sample watchface built with the PebbleOS SDK (bundled in the iPhone app) |
| `project.yml` | XcodeGen spec for `StoneFruit.xcodeproj` |
| `scripts/pkjs-tests/` | PebbleKit JS runtime tests (WebSocket) and their echo server |

## Building

```sh
git clone https://github.com/radiocolin/StoneFruit.git
cd StoneFruit
scripts/setup.sh                    # PebbleOS + the watchOS patch, tools, the framework, the project
open StoneFruit.xcodeproj           # set your team, run the StoneFruit scheme
```

`PebbleOS/` is upstream PebbleOS at the commit in `patches/BASE_COMMIT`. The port to watchOS
is `patches/pebbleos-watchos.patch`, which `setup.sh` applies. Rebuild the firmware with
`scripts/build-pebbleos.sh [emery|gabbro|flint]`.

Watch UI tests (`WatchUITests`, scheme `StoneFruitWatch`) tap the real bezel and full-screen
controls in the simulator; iPhone UI tests (`PhoneUITests`) cover the store, settings and app
settings pages. Simulator helpers (debug builds): `scripts/run-watch-sim.sh`,
`scripts/sim-cmd.sh "click select" "tap 100 120" "notify Hi|there" "install /path.pbw" "shake" "hr 64" "sleep" "phase background"`,
`scripts/sim-shot.sh out.png`. Debug iPhone builds run a file as an app's PebbleKit JS with
`-StoneFruitRunJS <path>`.

On a real watch: set your Development Team on both targets, then run the `StoneFruit` scheme
to your iPhone. The bundle IDs are `com.colinsentme.stonefruit` and
`com.colinsentme.stonefruit.watchkitapp`, and the complication is
`com.colinsentme.stonefruit.watchkitapp.widgets`; change them in `project.yml` for your own account.
The watch app's App ID needs the WeatherKit capability (and the WeatherKit app service) for
Apple Weather; without it the weather comes from Open-Meteo.

### Xcode Cloud and TestFlight

`ci_scripts/ci_post_clone.sh` builds PebbleOS.xcframework from source on Xcode Cloud:

1. It initialises the PebbleOS submodule and applies the patch.
2. It installs cmake, gettext, Python 3.13 and the PebbleOS SDK toolchain.
3. It builds the device and simulator slices.

Build numbers come from `CI_BUILD_NUMBER`, and `ITSAppUsesNonExemptEncryption` is set to
`NO` (the apps use only HTTPS). A workflow that archives the `StoneFruit` scheme for iOS and
deploys to TestFlight internal testing is all it needs. Register all three bundle IDs in the
developer portal first: Xcode Cloud's automatic signing can't create them, and the export
fails with "No profiles for …" otherwise. Internal TestFlight builds don't go through App Review.

## License

Apache License 2.0; see `LICENSE` and `NOTICE`. PebbleOS is Apache 2.0 as well.

## How it works

**Firmware (`PebbleOS`, `native/watchos` board variant).** A new `CONFIG_POSIX_EMBEDDED` Kconfig
option changes the native simulator in three ways:

- It replaces the SDL window and terminal with a C API (`soc/native/posix/embed/pebbleos_embed.h`):
  `pbl_embed_run`, frame copy and callback, buttons, touch, two serial byte pipes, and `.pbw`
  install.
- It turns the host `main()` into `pbl_embed_run()`, which the app calls on its own thread. A
  watch reset returns to the app instead of calling `execv`, with the retained registers saved
  to a file.
- It links the firmware as `PebbleOS.framework`, which exports only `pbl_embed_*` and carries
  `system_resources.pbpack`.
- It gives the host hooks into PebbleOS's services: the compass service is fed headings and
  says when apps want them, and alarms, workouts and Quiet Time are reported and set through
  `pbl_embed_set_alarms_callback`, `pbl_embed_set_workout_callback` and
  `pbl_embed_set_do_not_disturb`.

A watchOS clang toolchain (`cmake/toolchain/watchos.cmake`) builds the simulator `arm64`, device
`arm64` and device `arm64_32` slices. One source tweak was needed: watchOS has no `getentropy`,
so the RNG uses `arc4random_buf` on Apple platforms. Flash is a 32 MB file in Application
Support, so apps and settings persist.

**Watch app.**

| Apple Watch | Pebble |
| --- | --- |
| Left bezel | Back |
| Right bezel | Up / Select / Down (press and hold work) |
| Digital Crown | Up / Down (moves the selection the way a watchOS list scrolls) |
| Double tap (Series 9+) | Select |
| Touches on the screen | The Emery touchscreen |

The gear opens settings: the screen's look, Fill screen, Sunlight colors, full-screen controls,
Pebble Health, Quiet Time follows Focus, weather, console log, factory reset. The watchOS clock is hidden with SwiftUI's `_statusBarHidden`
modifier, which is public, though underscored.

- `PhoneLink` is the phone side of the Pebble Protocol. It speaks the firmware's console
  transport (base64 frames with CRC-32 and acks), syncs the clock and time zone, answers
  version and ping requests, and writes notifications and timeline pins into BlobDB.
- `SensorBridge` speaks the QEMU serial protocol to the firmware's simulated drivers:
  - Apple Watch battery level and charging state
  - Accelerometer at 25 Hz, only while StoneFruit is in front and a Pebble app samples motion
    (the firmware says when, through `pbl_embed_set_motion_callback`)
  - Wrist flicks → taps (backlight, tap service)
  - The Apple Watch's compass (Series 5 and later), only while StoneFruit is in front and a
    Pebble app reads the compass
  - Whether the iPhone is in reach, as the phone's connection for apps and watchfaces; a drop
    counts after 20 s
  - 12/24 h format
  - The vibration motor → Apple Watch haptics

**Pebble Health from Apple Health** (opt-in). On the watch build PebbleOS's activity tracking
reads no accelerometer: Apple Health has already counted. Every 3 minutes StoneFruit sends
today's steps, distance, active and resting calories and exercise minutes; last night's sleep
(Apple's stages become Pebble sleep sessions, deep sleep the restful periods, through
`pbl_embed_health_set_sleep`); and the latest heart rate with the time it was measured
(`pbl_embed_health_set_heart_rate`), which fills the Health app's heart-rate card and
watchfaces' `HealthMetricHeartRateBPM`. Steps and heart rate of every minute since the start
of yesterday go in too (`pbl_embed_health_set_minutes`, from Apple Health's per-minute
statistics, each heart-rate reading standing for up to 10 minutes after it). They fill the
heart-rate chart and today's range, the minutes in each heart-rate zone (by the user's
thresholds), and `health_service_get_minute_history` for apps. Height, weight, age and sex come
from Apple Health too.

**Alarms, workouts and Focus.**

- **Alarms:** PebbleOS's alarms are also scheduled as watchOS notifications, so they ring when
  StoneFruit isn't running, with Snooze (10 minutes, as on the Pebble). While StoneFruit is in
  front, the Pebble's own alarm rings and the notification stays quiet.
- **Workouts:** a workout started in the Pebble's Workout app runs as a watchOS workout. It
  keeps StoneFruit running, is saved to Apple Health, and feeds the Pebble the heart rate as
  it is measured.
- **Quiet Time follows Focus:** Quiet Time turns on while a Focus is on, and off when it ends.
  Quiet Time turned on on the Pebble is left alone.

**watchOS lifecycle and battery.** StoneFruit doesn't fight suspension: no background audio, and
a workout session only while a Pebble workout runs. An extended runtime session keeps the
screen on only while an app transfers.

- In front, frames render as PebbleOS draws them; wrist down (Always On), at most every 5 s;
  in the background, not at all, and the accelerometer stops.
- The firmware's host loop sleeps until it has work, and its timer thread waits until its next
  deadline, instead of polling: idle on a watchface it wakes the CPU about 6–9 times a second
  (simulator), down from about 280.
- On going to the background the flash file is written out (`pbl_embed_flush`), so a
  terminated app loses nothing, and the last frame is saved; the next launch shows it at once
  while PebbleOS boots.
- A complication (`WatchWidget`) opens StoneFruit from the watch face.

**Weather.** `WeatherService` (watch) gets the watch's location and an Apple Weather forecast
(WeatherKit, `AppleWeather.swift`) every 30 minutes while the app runs. If WeatherKit isn't
available (no capability on the App ID, or the watchOS simulator, which has no WeatherKit
service), it uses Open-Meteo instead. It writes them as PebbleOS `WeatherDBEntry` v4.1 records
and fills the Weather app, the launcher glance and weather-aware faces. Apple's attribution is
in the watch's settings.

**iPhone app.** It has three tabs:

- **Store:** has search on every page and filters (sort, category, Pebble Time 2 only). It
  browses the Pebble (apps.repebble.com) and Rebble (apps.rebble.io) app stores
  through the same API and search index the official app uses. Install downloads the `.pbw`
  and sends it to the watch. With the watch app open, it goes as chunked live messages; when
  the watch app is closed, as a background file transfer.
  `pebble://appstore/<id>` and `stonefruit://` links install too, as do `.pbw` files opened
  from Files or Safari.
- **My Apps:** the library, with available updates at the top. The phone keeps each `.pbw`
  (keyed by UUID), because it runs the app's JavaScript. Each app has a page: use or open it
  on the watch, its settings, reinstall, and remove (which uninstalls it from the watch).
  **Arrange** orders the watch's launcher and Watchfaces list, built-in apps included (the App
  Order endpoint, 0xABCD), and picks the watchface; the current one is marked (its `watchface`
  setting, added to the firmware's settings sync).
- **Pebble Settings** (Watch tab) edits PebbleOS's own settings from the phone:
  - time and units, text size, dark mode and accent colour, menus, older apps' scaling, touch;
  - notifications (alerts, duration, text size, design, status bar, grouping), vibration
    strength and patterns, Quiet Time, its schedules and what it lets through;
  - timeline peek, Pebble Health insights and daily summary, music;
  - watchface button presses, Quick Launch holds and two-button combos.
  Settings that do nothing on an Apple Watch (backlight, speaker, orientation, motion
  sensitivity, heart-rate monitor intervals) are left out.
  The watch app reads them with BlobDB v2 settings sync (endpoint 0xB2DB) and publishes them
  to the iPhone as the WatchConnectivity application context. Changes go back as Settings
  BlobDB (0x0C) inserts.
- **Apple Watch** (Watch tab): the watch app's own settings, as under its gear: Screen, Fill
  screen, Sunlight colors, Controls, Pebble Health, Quiet Time follows Focus and Weather. They
  go both ways through the WatchConnectivity application context.
- **Live Screen** (Watch tab): the watch's screen on the iPhone, with its buttons and
  touchscreen, and a share button for screenshots. While it's open the watch sends each new
  frame as a PNG over WatchConnectivity, a few a second at most.
- **Developer Connection** (Watch tab): the Pebble app's developer connection, a WebSocket
  server on port 9000 for the Pebble SDK and libpebble2 (`pebble install --phone <ip>`,
  `pebble logs`). It relays Pebble Protocol both ways (the watch copies everything PebbleOS
  sends while a computer is connected), installs `.pbw` bundles and sends the PebbleKit JS log.
- **Watch:** connection status, and these toggles:
  - **Calendar on timeline:** keeps the next three days in sync automatically. Events' alerts
    ring as the pins' reminders.
  - **Reminders on timeline:** reminders due in the next three days, at their due time, with
    their alerts. Complete on a reminder's pin or alert completes it in Reminders.
  - **Home:** lets Pebble apps use the Home plugin.
  - **Music controls:** the Pebble's Music app controls Apple Music.
  - **Update apps automatically.**
  My Apps lists apps included with StoneFruit that were removed, under **Included with
  StoneFruit**; Add puts them back on the watch.
  Diagnostics holds the PebbleKit JS log.

Automatic: apps that can't reach the watch install when StoneFruit opens there. Calendar and
Reminders sync and update checks run at launch, on connect, when the calendar or reminders
change, and in background refresh.

**PebbleKit JS** (`PhoneApp/PKJS`) is my own JavaScriptCore implementation of the PKJS
environment:

- The `Pebble` object (events, `sendAppMessage` with message-key mapping, `openURL`, tokens,
  watch info).
- XMLHttpRequest and fetch.
- WebSocket (`URLSessionWebSocketTask`): text and binary messages, subprotocols, close codes.
- Persistent localStorage per app.
- Timers.
- Geolocation from the iPhone.
- Settings pages in a WKWebView. Closing through `pebblejs://close#…` fires `webviewclosed`;
  Cancel or swiping the sheet away closes it with no response. Pages that are gone or fail say
  so instead of staying blank.

Plain HTTP is allowed (`NSAllowsArbitraryLoads`): many Pebble apps' settings pages and the
services their JavaScript calls date from before HTTPS everywhere.

The watch relays the firmware's AppMessage (0x30) and AppRunState (0x34) traffic to the iPhone
over WatchConnectivity; messaging the iPhone wakes its app in the background. Replies go back
the same way.

**Timeline web services** (`PhoneApp/PKJS/TimelineEmulator.swift`). The timeline web API is
served on the phone:

- `Pebble.insertTimelinePin(pin)` and `Pebble.deleteTimelinePin(id)`, the current Pebble app's
  local pins, go straight to the watch's BlobDB. They're what new apps use: the official app
  no longer supports the timeline web API either.
- `Pebble.getTimelineToken()` returns a stable per-app token.
- Subscriptions are stored.
- XHR/fetch to `timeline-api.getpebble.com`, `timeline-api.rebble.io` or
  `timeline-api.repebble.com` under `/v1/user/` is answered locally:
  - A PUT of a pin writes it into PebbleOS's BlobDB, with its reminders, its
    `createNotification`/`updateNotification`, and `openWatchApp` and Remove actions.
  - A DELETE removes it.
- Icon names and colour names come from tables generated from the firmware build
  (`scripts/gen-timeline-tables.py`).
- Shared pins, which an app's own server pushes by topic, would need the real service.

**Plugins** (`PhoneApp/Plugins/`). Pebble's plugins are phone-side extensions from the store's
Plugins tab. Each one serves data ("sources", e.g. `finance/crypto`) or does things ("actions")
for watchapps' PebbleKit JS.

- A plugin-only `.pbw` stays on the iPhone. My Apps lists it under Plugins, with what it serves
  and the permissions it asks for. StoneFruit allows what it asks for.
- `PluginHost` runs each plugin's script in its own JavaScriptCore context. The context starts
  when something asks the plugin and stops after a minute idle. Scripts get the PebbleKit JS
  environment (fetch, WebSocket, timers), the app's `localStorage`, `Pebble.secureStorage` in
  the keychain, `refreshSources` and `showNotification`.
- Apps (manifestVersion 2) get `Pebble.enumeratePlugins`, `subscribeToSource` (polled at the
  source's suggested interval or `validUntilMs`, and cached), `readSource` and `invokeAction`.
- Built-in plugins, under the UUIDs Pebble's app uses:
  - Phone: battery.
  - Weather: Open-Meteo where the phone is.
  - Music: the track, plus play/pause and skip.
  - Calendar: the next events.
  - Watch State: the watch's apps, plus `launch_app` and `launch_previous_app`.
  - Preferences: units.
- The **Home** app on the Pebble (`PebbleApps/home`, included with StoneFruit) uses it: scenes,
  then accessories by room. Select runs a scene, switches an accessory or locks and unlocks;
  holding Select on a light sets its brightness.
- Home, StoneFruit's own: the Home app's accessories (on, brightness, locked, temperature, room)
  and scenes, plus `set_on`, `set_brightness`, `set_locked` and `run_scene`.
- A settings page bundled in the `.pbw` (appinfo.json's `configPage`) opens from the `.pbw` with a
  `Pebble` bridge. It messages the app's plugin and PebbleKit JS with
  `Pebble.sendMessage('plugin' | 'pkjs', ...)` and hears them through `Pebble.sendConfigMessage`.

**Screen rendering** (`WatchApp/ScreenRenderer.swift`). watchOS gives apps no Metal or SwiftUI
shaders. SpriteKit's `SKShader` does work, and it compiles to Metal.

- **Sharp** (default): sharp-bilinear resampling, so every Pebble pixel is the same width at
  the watch's non-integer scale.
- **Pebble LCD**: adds a faint pixel grid and the paper-white tone of the reflective panel.
- **Raw pixels**: plain nearest-neighbour.
- **Fill screen**: the Pebble's screen fills the watch's at one scale, under the bezel buttons
  too. A Pebble's screen is wider for its height than an Apple Watch's, so this crops a few
  Pebble pixels off each side instead of leaving bars above and below.
- **Sunlight colors**: the panel's 64 colours as they look on a Pebble in sunlight.

With the wrist down (Always On), bright areas are dimmed.

The SpriteView pauses between frames, so the GPU works only when PebbleOS redraws.

**Music.** The watch says the phone is a desktop OS, so PebbleOS serves music over the Pebble
Protocol rather than Bluetooth AMS. The iPhone answers with `MPMusicPlayerController`:
now-playing info, play/pause, next/previous.

## Verified

- In the watchOS 27 simulator:
  - Boot to the launcher
  - Buttons, Crown mapping, touch
  - Time zone sync
  - Native notifications
  - Haptic events
  - Third-party watchface running in Samsa and persisting across launches
  - iPhone → watch `.pbw` install and notification over WatchConnectivity
  - watchOS clock hidden
  - Weather app and launcher glance filled from Open-Meteo
  - Store browsing and search (Pebble and Rebble)
  - Store install of TimeStyle and YWeather, both running on the watch
  - TimeStyle's PebbleKit JS on the iPhone exchanging AppMessages with the watchface and
    loading its weather
  - TimeStyle's settings page opening
  - PebbleOS connecting its music service to the iPhone
  - Timeline Demo's JS pushing a pin through the emulated timeline API: the notification, then
    the pin with its icon and colour in the timeline
  - Sharp, LCD and raw screen modes, and Fill screen
  - Bezel buttons and the full-screen gear, driven by XCUITest taps
  - Pebble Health filled from Apple Health: steps, sleep (7 h 30 min from staged samples),
    heart rate card, the heart-rate chart, today's range and time in zones from a day of
    per-minute data
  - Motion paused when hidden and when no app samples it; wake-up rates above measured with
    `top`
  - Relaunch snapshot written on going to the background
  - WebSocket: the eight cases in `scripts/pkjs-tests/websocket.js` against a local echo server
  - Settings pages: TimeStyle's loading, TrekV2's (gone from its server) explaining so, Cancel
    closing both
  - Live Screen showing the watch and its Select, Down and Back buttons driving the launcher
  - Arrange listing faces and apps with the current watchface checked
  - Developer connection with libpebble2: ping and watch version through the relay, a launcher
    order the watch applied, a `.pbw` install answered with success
  - `Pebble.insertTimelinePin` showing a pin on the timeline; `deleteTimelinePin` removing one
  - Plugins:
    - Crypto Prices (plugin-only) and Dashboard (Plugin Demo) installed from the store.
    - Dashboard's watch tiles filled from plugin data, and its bundled settings page talking to
      its PebbleKit JS and plugin.
    - The consumer APIs and built-ins passing `scripts/pkjs-tests/plugins.js`.
  - A Pebble weekday alarm scheduled as five weekly watchOS notifications
  - An iPhone reminder ringing on the Pebble at its due time, and Complete there completing it
    in Reminders
- Device builds link for `arm64` and `arm64_32`, unsigned, with the complication embedded.
- `kernel reboot` returns cleanly to the host with the retained registers saved.

## Limitations

- The Digital Crown press and the side button belong to watchOS.
- A PebbleOS reboot (factory reset, language change) needs the app to be reopened. watchOS
  apps can't relaunch themselves, and the firmware can't restart in place.
- The app only runs while it is in front, or recently in front, as any watchOS app. Set
  *Settings → General → Return to Clock → StoneFruit* to keep it there longer.
- iOS doesn't let apps read other apps' notifications, so only what the companion sends
  arrives.
- Music sees and controls only Apple's Music app; other players' now playing is private to
  iOS. Watch volume buttons can't change the iPhone's volume.
- Plugins can't sign in through Pebble accounts (`Pebble.oauth`). There are no notifications or
  watch-settings built-ins, and no music artwork.
- PebbleKit JS needs the iPhone nearby. Timeline topic pins pushed by an app's own server need
  the real timeline service.
- PebbleKit iOS/Android companions (separate phone apps with Pebble's library built in) can't
  connect: only StoneFruit's own iPhone app can talk to its watch app, and an Apple Watch pairs
  only with an iPhone.
- watchOS tells apps only whether a Focus is on, not which, and only when asked: Quiet Time
  follows it within a minute while StoneFruit runs, or when StoneFruit next opens.
- Pebble Health from Apple Health trails by up to 3 minutes. Weekly averages fill in only from
  days StoneFruit ran.
- Watchfaces update at most every 5 s while the wrist is down: PebbleOS can't draw future
  frames for watchOS to show in advance.
- Many store apps are from 2013–2016 and depend on services that are gone (settings pages,
  weather APIs). Apps built only for the original Pebble are black and white, as on a Pebble
  Time.
- The `pebble://` URL scheme is shared with the official Pebble app if it's also installed.
