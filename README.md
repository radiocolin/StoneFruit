# StoneFruit — PebbleOS on Apple Watch

StoneFruit runs the open-source PebbleOS ([coredevices/PebbleOS](https://github.com/coredevices/PebbleOS))
as a watchOS app. The firmware is not emulated. The `native` board compiles it
straight to Apple Watch machine code (`arm64` and `arm64_32`), with its kernel
threads on pthreads. Third-party `.pbw` apps, which are ARM Thumb code, run in
the firmware's own Samsa interpreter. An iPhone companion app installs apps and
sends notifications and calendar pins.

## Layout

| Path | What |
| --- | --- |
| `PebbleOS/` | Upstream PebbleOS (submodule); the watchOS port is `patches/pebbleos-watchos.patch` |
| `scripts/build-pebbleos.sh` | Builds the firmware for all watchOS slices → `Frameworks/PebbleOS.xcframework` |
| `WatchApp/` | SwiftUI watch app: display, bezel buttons, Crown, touch, Pebble Protocol, sensors |
| `PhoneApp/` | SwiftUI iPhone companion: app store, app library, PebbleKit JS runtime, music, notifications, calendar |
| `Shared/` | WatchConnectivity message keys |
| `PebbleApps/stonefruit-face/` | A sample watchface built with the PebbleOS SDK (bundled in the iPhone app) |
| `project.yml` | XcodeGen spec for `StoneFruit.xcodeproj` |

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

On a real watch: set your Development Team on both targets, then run the `StoneFruit` scheme
to your iPhone. The bundle IDs are `com.colinsentme.stonefruit` and
`com.colinsentme.stonefruit.watchkitapp`; change them in `project.yml` for your own account.

### Xcode Cloud and TestFlight

`ci_scripts/ci_post_clone.sh` builds PebbleOS.xcframework from source on Xcode Cloud:

1. It initialises the PebbleOS submodule and applies the patch.
2. It installs cmake, gettext, Python 3.13 and the PebbleOS SDK toolchain.
3. It builds the device and simulator slices.

Build numbers come from `CI_BUILD_NUMBER`, and `ITSAppUsesNonExemptEncryption` is set to
`NO` (the apps use only HTTPS). A workflow that archives the `StoneFruit` scheme for iOS and
deploys to TestFlight internal testing is all it needs.

## License

Apache License 2.0; see `LICENSE` and `NOTICE`. PebbleOS is Apache 2.0 as well.

Watch UI tests (`WatchUITests`, scheme `StoneFruitWatch`) tap the real bezel and full-screen
controls in the simulator. Simulator helpers (debug builds): `scripts/run-watch-sim.sh`, `scripts/sim-cmd.sh "click select" "tap 100 120" "notify Hi|there" "install /path.pbw" "shake"`, `scripts/sim-shot.sh out.png`.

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

A watchOS clang toolchain (`cmake/toolchain/watchos.cmake`) builds the simulator `arm64`, device
`arm64` and device `arm64_32` slices. One source tweak was needed: watchOS has no `getentropy`,
so the RNG uses `arc4random_buf` on Apple platforms. Flash is a 32 MB file in Application
Support, so apps and settings persist.

**Watch app.**

| Apple Watch | Pebble |
| --- | --- |
| Left bezel | Back |
| Right bezel | Up / Select / Down (press and hold work) |
| Digital Crown | Up / Down |
| Double tap (Series 9+) | Select |
| Touches on the screen | The Emery touchscreen |

The gear opens settings: sunlight colours, full-screen controls, weather, Apple Health,
console log, factory reset. The watchOS clock is hidden with SwiftUI's `_statusBarHidden`
modifier, which is public, though underscored.

- `PhoneLink` is the phone side of the Pebble Protocol. It speaks the firmware's console
  transport (base64 frames with CRC-32 and acks), syncs the clock and time zone, answers
  version and ping requests, and writes notifications and timeline pins into BlobDB.
- `SensorBridge` speaks the QEMU serial protocol to the firmware's simulated drivers:
  - Apple Watch battery level and charging state
  - Accelerometer at 25 Hz
  - Wrist flicks → taps (backlight, tap service)
  - 12/24 h format
  - HealthKit steps, calories, distance and heart rate (opt-in)
  - The vibration motor → Apple Watch haptics

**Weather.** `WeatherService` (watch) gets the watch's location and an Open-Meteo forecast every
30 minutes while the app runs. It writes them as PebbleOS `WeatherDBEntry` v4.1 records and
fills the Weather app, the launcher glance and weather-aware faces.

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
- **Pebble Settings** (Watch tab) edits PebbleOS's own settings from the phone:
  - time and units, text size, dark mode and accent colour, menus;
  - notifications, vibration strength and patterns, Quiet Time and its schedules;
  - timeline peek, music, and Quick Launch.
  The watch app reads them with BlobDB v2 settings sync (endpoint 0xB2DB) and publishes them
  to the iPhone as the WatchConnectivity application context. Changes go back as Settings
  BlobDB (0x0C) inserts.
- **Watch:** connection status, and three toggles:
  - **Calendar on timeline:** keeps the next three days in sync automatically.
  - **Music controls:** the Pebble's Music app controls Apple Music.
  - **Update apps automatically.**
  Diagnostics holds the PebbleKit JS log.

Automatic: apps that can't reach the watch install when StoneFruit opens there. Calendar sync
and update checks run at launch, on connect, when the calendar changes, and in background
refresh.

**PebbleKit JS** (`PhoneApp/PKJS`) is my own JavaScriptCore implementation of the PKJS
environment:

- The `Pebble` object (events, `sendAppMessage` with message-key mapping, `openURL`, tokens,
  watch info).
- XMLHttpRequest and fetch.
- Persistent localStorage per app.
- Timers.
- Geolocation from the iPhone.
- Settings pages in a WKWebView. Closing through `pebblejs://close#…` fires `webviewclosed`.

The watch relays the firmware's AppMessage (0x30) and AppRunState (0x34) traffic to the iPhone
over WatchConnectivity; messaging the iPhone wakes its app in the background. Replies go back
the same way.

**Timeline web services** (`PhoneApp/PKJS/TimelineEmulator.swift`). The timeline web API is
served on the phone:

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

**Screen rendering** (`WatchApp/ScreenRenderer.swift`). watchOS gives apps no Metal or SwiftUI
shaders. SpriteKit's `SKShader` does work, and it compiles to Metal.

- **Sharp** (default): sharp-bilinear resampling, so every Pebble pixel is the same width at
  the watch's non-integer scale.
- **Pebble LCD**: adds a faint pixel grid and the paper-white tone of the reflective panel.
- **Raw pixels**: plain nearest-neighbour.
- Always On dims bright areas.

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
  - Sharp, LCD and raw screen modes
  - Bezel buttons and the full-screen gear, driven by XCUITest taps
- Device builds link for `arm64` and `arm64_32`, unsigned.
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
- PebbleKit JS needs the iPhone nearby. WebSockets and PebbleKit iOS/Android companions
  aren't implemented. Timeline topic pins pushed by an app's own server need the real
  timeline service.
- The `pebble://` URL scheme is shared with the official Pebble app if it's also installed.
