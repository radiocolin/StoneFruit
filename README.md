# StoneFruit — PebbleOS on Apple Watch

StoneFruit runs the open-source [PebbleOS](https://github.com/coredevices/PebbleOS) as a
watchOS app. The firmware isn't emulated. It is compiled for the Apple Watch (`arm64` and
`arm64_32`), and its kernel threads run on pthreads. Pebble apps are ARM Thumb code, and they
run in the firmware's own Samsa interpreter. A companion iPhone app installs apps, runs their
JavaScript, and gives the watch notifications, calendar events, reminders, weather, health
data and music.

## Screenshots

<table>
<tr>
<td align="center"><img src="docs/screenshots/watch-bezel.png" width="220"><br>Pebble buttons</td>
<td align="center"><img src="docs/screenshots/watch-bezel-fill.png" width="220"><br>Pebble buttons, Fill screen</td>
<td align="center"><img src="docs/screenshots/watch-fullscreen.png" width="220"><br>Full screen</td>
</tr>
<tr>
<td align="center"><img src="docs/screenshots/watch-lcd.png" width="220"><br>Pebble LCD</td>
<td align="center"><img src="docs/screenshots/watch-pixels.png" width="220"><br>Raw pixels</td>
<td align="center"><img src="docs/screenshots/watch-sunlight.png" width="220"><br>Sunlight colors</td>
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

The Pebble's four buttons are along the edges of the screen. Back is on the left, and Up,
Select and Down are on the right. Pressing and holding works as it does on a Pebble. The
Digital Crown also moves up and down, double tap on a Series 9 or later presses Select, and
touching the screen uses the Pebble's touchscreen.

The gear in the bottom-left corner opens the settings. When **Controls** is set to **Full
screen**, the buttons and the gear are hidden, and you hold the bottom-left corner to open
the settings instead.

**Screen** chooses how the Pebble's pixels are drawn. **Sharp** keeps every pixel the same
size, **Pebble LCD** adds the pixel grid and paper-white tone of the Pebble's panel, and
**Raw pixels** draws them unsmoothed. **Fill screen** makes the Pebble's screen fill the
watch's, at the cost of a few pixels at each side. **Sunlight colors** shows the colours as a
Pebble's screen looks in sunlight.

**Pebble Health** fills the Pebble's Health app from Apple Health. It brings in today's steps,
distance, calories and exercise minutes, last night's sleep, and heart rate minute by minute.

**Quiet Time follows Focus** turns on Quiet Time while a Focus is on, and turns it off when
the Focus ends.

**Weather** gets Apple Weather for the watch's location every 30 minutes. It fills the
Weather app, the launcher and watchfaces that show the weather.

Pebble alarms are also scheduled as watchOS notifications, so they ring even when StoneFruit
isn't open. A workout started in the Pebble's Workout app runs as a watchOS workout and is
saved to Apple Health. The compass, battery level, motion and vibrations all come from the
Apple Watch's own hardware.

## The iPhone app

The **Store** tab browses the Pebble and Rebble app stores. Installing an app sends it to the
watch. `pebble://appstore/` links and `.pbw` files open in StoneFruit too.

**My Apps** lists your watchfaces and apps, with any updates at the top. Each app has a page
where you can open it on the watch, change its settings, reinstall it or remove it.
**Arrange** sets the order of the watch's launcher and picks the watchface. If you remove an
app that comes with StoneFruit, it appears under **Included with StoneFruit**, where **Add**
puts it back.

The **Watch** tab shows whether the watch is connected, and has these settings:

- **Live Screen** shows the watch's screen on the iPhone, and you can press its buttons there.
- **Pebble Settings** changes PebbleOS's own settings, such as time, display, notifications,
  vibrations, Quiet Time, timeline, music and Quick Launch.
- **Apple Watch** changes the watch app's settings from the iPhone.
- **Calendar on timeline** and **Reminders on timeline** put the next three days of events and
  reminders on the Pebble's timeline, with their alerts. Completing a reminder on the watch
  completes it in Reminders.
- **Home** lets Pebble apps control your HomeKit accessories and scenes.
- **Music controls** lets the Pebble's Music app control Apple Music.
- **Update apps automatically** installs app updates as they come out.
- **Developer Connection** lets the Pebble SDK install apps and read logs with
  `pebble install --phone <ip>` and `pebble logs`.

Two apps come with StoneFruit. **StoneFruit** is a watchface. **Home** lists your scenes and
then your accessories, room by room. Select runs a scene, turns an accessory on or off, or
locks and unlocks a lock, and holding Select on a light lets you set its brightness.

Pebble apps' JavaScript runs on the iPhone, with AppMessage, XMLHttpRequest, fetch,
WebSocket, localStorage, timers, geolocation and settings pages. Apps can add timeline pins
with `Pebble.insertTimelinePin`, and pins sent to the old timeline web service are handled on
the phone. Plugins from the store's Plugins tab work, and so do built-in plugins for the
phone's battery, weather, music, calendar, the watch's apps, units and Home.

## How it works

A `CONFIG_POSIX_EMBEDDED` option turns PebbleOS's native simulator into `PebbleOS.framework`,
which the watch app drives through a C API in `soc/native/posix/embed/pebbleos_embed.h`. The
API covers frames, buttons, touch, app installs and serial pipes, and it has hooks for the
compass, alarms, workouts, Quiet Time and health. The firmware's flash is a 32 MB file, so
apps and settings persist. The port is kept as `patches/pebbleos-watchos.patch`.

The watch app takes the phone's part in the Pebble Protocol. It writes notifications, pins
and weather into the firmware's databases, and it relays app messages to the iPhone over
WatchConnectivity. Sensor readings go in through the firmware's simulated drivers.

The screen is drawn with SpriteKit shaders, because watchOS doesn't give apps Metal. A frame
is drawn only when PebbleOS redraws. With the wrist down it's drawn at most every 5 seconds,
and in the background it isn't drawn at all. The firmware sleeps until it has work, so on a
watchface it wakes only about 6 to 9 times a second, and the accelerometer and compass run
only while an app uses them.

## Building

```sh
git clone https://github.com/radiocolin/StoneFruit.git
cd StoneFruit
scripts/setup.sh                    # PebbleOS + the patch, tools, the framework, the project
open StoneFruit.xcodeproj           # set your team, run the StoneFruit scheme
```

To rebuild the firmware, run `scripts/build-pebbleos.sh [emery|gabbro|flint]`. To build for
your own account, change the bundle IDs in `project.yml`. The watch app's App ID needs
WeatherKit, HealthKit, Time Sensitive Notifications and Communication Notifications, and the
iPhone app's needs HomeKit.

The watch UI tests are in the `StoneFruitWatch` scheme, and the iPhone UI tests are in the
`StoneFruit` scheme. Debug builds accept simulator commands through `scripts/sim-cmd.sh`, for
example `"click select"`, `"notify Hi|there"` or `"install /path.pbw"`.
`scripts/frame-screenshot.py` puts screenshots in one of Apple's product bezels.

On Xcode Cloud, `ci_scripts/ci_post_clone.sh` builds the firmware. Archive the `StoneFruit`
scheme and deploy it to TestFlight. Register all three bundle IDs in the developer portal
first, or the export fails with "No profiles for …".

## Limitations

- StoneFruit runs while it's in front, like any watchOS app. Setting *Settings → General →
  Return to Clock → StoneFruit* keeps it there longer.
- The Digital Crown press and the side button belong to watchOS.
- After a PebbleOS reboot, such as a factory reset or a language change, you have to reopen
  the app.
- iOS doesn't let apps read other apps' notifications, so the watch only gets the ones
  StoneFruit sends.
- Music controls only work with Apple Music.
- Pebble apps' JavaScript needs the iPhone nearby, and phone apps built with PebbleKit iOS
  can't connect.
- Pins that an app's own server sends to the timeline service, and plugins that sign in with a
  Pebble account, need Pebble's servers.
- watchOS only tells apps whether a Focus is on when they ask, so Quiet Time can take up to a
  minute to follow it.
- Many store apps depend on web services that no longer exist.

## License

StoneFruit is under the Apache License 2.0; see `LICENSE` and `NOTICE`. PebbleOS is under the
Apache License 2.0 as well.
