# StoneFruit — PebbleOS on Apple Watch

StoneFruit runs the open-source [PebbleOS](https://github.com/coredevices/PebbleOS) as a
watchOS app. The firmware isn't emulated: it's compiled for the Apple Watch (`arm64` and
`arm64_32`), with its kernel threads on pthreads. Pebble apps (`.pbw`, ARM Thumb code) run in
the firmware's own Samsa interpreter. An iPhone app installs apps, runs their JavaScript and
feeds the watch notifications, calendar, reminders, weather, health and music.

## Screenshots

<table>
<tr>
<td align="center"><img src="docs/screenshots/watch-bezel.png" width="200"><br>Pebble buttons</td>
<td align="center"><img src="docs/screenshots/watch-bezel-fill.png" width="200"><br>Pebble buttons, Fill screen</td>
<td align="center"><img src="docs/screenshots/watch-fullscreen.png" width="200"><br>Full screen</td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/watch-lcd.png" width="200"><br>Pebble LCD</td>
<td align="center"><img src="docs/screenshots/watch-pixels.png" width="200"><br>Raw pixels</td>
<td align="center"><img src="docs/screenshots/watch-sunlight.png" width="200"><br>Sunlight colors</td>
</tr>
</table>

<p>
<img src="docs/screenshots/watch-settings-display.png" width="200">
<img src="docs/screenshots/watch-settings-controls.png" width="200">
<img src="docs/screenshots/watch-settings-health.png" width="200">
<img src="docs/screenshots/watch-settings-focus.png" width="200">
</p>
<p>
<img src="docs/screenshots/watch-timeline.png" width="200">
<img src="docs/screenshots/watch-notification.png" width="200">
<img src="docs/screenshots/watch-launcher.png" width="200">
<img src="docs/screenshots/watch-weather.png" width="200">
</p>
<p>
<img src="docs/screenshots/watch-health.png" width="200">
<img src="docs/screenshots/watch-home.png" width="200">
<img src="docs/screenshots/watch-home-brightness.png" width="200">
</p>
<p>
<img src="docs/screenshots/phone-store.png" width="160">
<img src="docs/screenshots/phone-store-app.png" width="160">
<img src="docs/screenshots/phone-my-apps.png" width="160">
<img src="docs/screenshots/phone-watch.png" width="160">
<img src="docs/screenshots/phone-apple-watch.png" width="160">
</p>

## The watch app

| Apple Watch | Pebble |
| --- | --- |
| Left edge | Back |
| Right edge | Up / Select / Down (press and hold work) |
| Digital Crown | Up / Down |
| Double tap (Series 9 and later) | Select |
| Touch | The touchscreen |

The gear opens the settings; with **Controls** set to **Full screen**, hold the bottom-left
corner instead.

- **Screen:** **Sharp** keeps every Pebble pixel the same size; **Pebble LCD** adds the pixel
  grid and paper-white tone of the Pebble's panel; **Raw pixels** is nearest-neighbour.
- **Fill screen:** fills the watch's screen, cropping a few Pebble pixels off each side.
- **Sunlight colors:** the panel's 64 colours as they look in sunlight.
- **Controls:** **Pebble buttons** draws the buttons at the edges; **Full screen** hides them.
- **Pebble Health:** fills the Pebble's Health app from Apple Health.
- **Quiet Time follows Focus:** Quiet Time turns on while a Focus is on, and off when it ends.
- **Weather:** Apple Weather for the watch's location, every 30 minutes.

From Apple's services:

- **Health:** today's steps, distance, calories and exercise minutes, last night's sleep
  stages, heart rate by the minute, and height, weight, age and sex.
- **Weather:** WeatherKit, or Open-Meteo where WeatherKit isn't available. It fills the Weather
  app, the launcher and weather-aware watchfaces.
- **Alarms:** Pebble alarms are also watchOS notifications, so they ring with StoneFruit closed.
- **Workouts:** a Pebble workout runs as a watchOS workout, saved to Apple Health.
- **Compass, battery, motion and haptics** from the watch's own hardware.

## The iPhone app

- **Store:** the Pebble and Rebble app stores, with search and filters. Install sends the app
  to the watch. `pebble://appstore/<id>` links and `.pbw` files open here too.
- **My Apps:** your apps and watchfaces, with updates at the top. Each has a page to open it on
  the watch, change its settings, reinstall or remove it. **Arrange** orders the watch's
  launcher and picks the watchface. Removed apps that come with StoneFruit are listed under
  **Included with StoneFruit**, with **Add**.
- **Watch:**
  - **Live Screen:** the watch's screen and buttons on the iPhone.
  - **Pebble Settings:** PebbleOS's own settings: time, display, notifications, vibrations,
    Quiet Time, timeline, music and Quick Launch.
  - **Apple Watch:** the watch app's settings.
  - **Calendar on timeline** and **Reminders on timeline:** the next three days as timeline
    pins, with their alerts. Complete on a reminder completes it in Reminders.
  - **Home:** lets Pebble apps control HomeKit accessories and scenes.
  - **Music controls:** the Pebble's Music app controls Apple Music.
  - **Update apps automatically.**
  - **Developer Connection:** the Pebble SDK's `pebble install --phone <ip>` and `pebble logs`.

Included with StoneFruit:

- **StoneFruit**, a watchface (`PebbleApps/stonefruit-face`).
- **Home** (`PebbleApps/home`): scenes, then accessories by room. Select runs a scene, switches
  an accessory, or locks and unlocks; hold Select on a light to set its brightness.

### For Pebble apps

- **PebbleKit JS** on JavaScriptCore: AppMessage, XMLHttpRequest, fetch, WebSocket,
  localStorage, timers, geolocation and settings pages.
- **Timeline:** `Pebble.insertTimelinePin` and `deleteTimelinePin`, and the timeline web API
  answered on the phone, so apps that push pins to it still work.
- **Plugins** from the store's Plugins tab, and built-in ones: Phone, Weather, Music, Calendar,
  Watch State, Preferences and Home. Apps use them through `subscribeToSource`, `readSource`
  and `invokeAction`.

## How it works

- **Firmware:** a `CONFIG_POSIX_EMBEDDED` option turns PebbleOS's native simulator into
  `PebbleOS.framework`, driven through a C API (`soc/native/posix/embed/pebbleos_embed.h`):
  run, frames, buttons, touch, serial pipes, app install, and hooks for the compass, alarms,
  workouts, Quiet Time and health. Flash is a 32 MB file, so apps and settings persist. The
  port is `patches/pebbleos-watchos.patch`.
- **Pebble Protocol:** the watch app plays the phone's part over the firmware's console
  transport, writes notifications, pins and weather into BlobDB, and relays app traffic to the
  iPhone over WatchConnectivity. Sensors go in through the QEMU serial protocol.
- **Rendering:** SpriteKit shaders (watchOS has no Metal for apps). Frames are drawn only when
  PebbleOS redraws, at most every 5 s with the wrist down, and not at all in the background.
- **Battery:** the firmware sleeps until it has work; idle on a watchface it wakes about 6–9
  times a second. The accelerometer and compass run only while an app uses them.

## Building

```sh
git clone https://github.com/radiocolin/StoneFruit.git
cd StoneFruit
scripts/setup.sh                    # PebbleOS + the patch, tools, the framework, the project
open StoneFruit.xcodeproj           # set your team, run the StoneFruit scheme
```

Rebuild the firmware with `scripts/build-pebbleos.sh [emery|gabbro|flint]`. Change the bundle
IDs in `project.yml` for your own account. The watch app's App ID needs WeatherKit, HealthKit,
Time Sensitive Notifications and Communication Notifications; the iPhone app's needs HomeKit.

Tests: `StoneFruitWatchUITests` (scheme `StoneFruitWatch`) and `StoneFruitUITests` (scheme
`StoneFruit`). Debug builds take simulator commands through `scripts/sim-cmd.sh`, e.g.
`"click select"`, `"notify Hi|there"`, `"install /path.pbw"`. `scripts/frame-watch.py` puts watch
screenshots in an Apple Watch frame.

**Xcode Cloud:** `ci_scripts/ci_post_clone.sh` builds the firmware. Archive the `StoneFruit`
scheme and deploy to TestFlight. Register all three bundle IDs in the developer portal first,
or the export fails with "No profiles for …".

## Limitations

- StoneFruit runs while it's in front, as any watchOS app. *Settings → General → Return to
  Clock → StoneFruit* keeps it there longer.
- The Digital Crown press and the side button belong to watchOS.
- A PebbleOS reboot (factory reset, language change) needs the app reopened.
- iOS doesn't share other apps' notifications, so only what StoneFruit sends arrives.
- Music controls only Apple Music.
- PebbleKit JS needs the iPhone nearby. Phone apps built with PebbleKit iOS can't connect.
- Pins an app's own server pushes to the timeline service, and plugin sign-in through Pebble
  accounts, need Pebble's servers.
- Quiet Time follows Focus within a minute while StoneFruit runs: watchOS only says whether a
  Focus is on, when asked.
- Many store apps depend on services that are gone.

## License

Apache License 2.0; see `LICENSE` and `NOTICE`. PebbleOS is Apache 2.0 as well.
