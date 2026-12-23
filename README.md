# StoneFruit — PebbleOS on Apple Watch

StoneFruit runs the open-source [PebbleOS](https://github.com/coredevices/PebbleOS) natively on
the Apple Watch. The firmware is compiled for the watch rather than emulated, and Pebble apps
and watchfaces from the Pebble and Rebble stores run on it unchanged. A companion iPhone app
installs apps and connects the watch to your notifications, calendar, reminders, weather,
health data, music and HomeKit.

<table>
<tr>
<td align="center"><img src="docs/screens/watch-bezel.png" width="220"><br>Beside the screen</td>
<td align="center"><img src="docs/screens/watch-over.png" width="220"><br>Over the screen</td>
<td align="center"><img src="docs/screens/watch-fullscreen.png" width="220"><br>Hidden</td>
</tr>
<tr>
<td align="center"><img src="docs/screens/watch-sunlight.png" width="220"><br>Sunlight colors</td>
</tr>
</table>

<p>
<img src="docs/screens/watch-timeline.png" width="200">
<img src="docs/screens/watch-notification.png" width="200">
<img src="docs/screens/watch-weather.png" width="200">
<img src="docs/screens/watch-home.png" width="200">
</p>
<p>
<img src="docs/screens/watch-settings-display.png" width="200">
<img src="docs/screens/watch-settings-health.png" width="200">
<img src="docs/screens/phone-store.png" width="150">
<img src="docs/screens/phone-watch.png" width="150">
</p>

StoneFruit draws the Pebble's own fonts, icons and shapes at about the Apple Watch's resolution
instead of enlarging the Pebble's screen. Letters and lines are fitted to the watch's pixels, and
the dot patterns that stand in for shades on a Pebble become the shades themselves. Pebble apps and
watchfaces get this without any changes.

The Pebble's buttons sit along the edges of the watch's screen, and the Digital Crown scrolls.
Where Apple has a better service than the Pebble did, StoneFruit uses it: weather comes from
WeatherKit, for the Pebble's own Weather app and for watchfaces that read Pebble's weather plugin,
Pebble Health from Apple Health, and Quiet Time can follow Focus. Sunrises, sunsets and their
weather are on the timeline. When a Pebble app
asks for dictation, watchOS opens its own dictation, Scribble and keyboard instead. In Low Power
Mode, watchfaces update once a minute rather than every second. When the iPhone is out of reach, the watch runs
Pebble apps' JavaScript itself, over its own Wi-Fi or cellular connection.

The Pebble's Music app shows and controls what plays in Apple Music on the iPhone, once Music controls
is on in the Watch tab. It shows the album cover, which comes from Music, or from the iTunes Store
when Music doesn't have it. Album art in Pebble Settings turns the cover off.

The Pebble's vibrations play as Apple Watch haptics. While your wrist is down, watchOS doesn't let
apps play their own, so StoneFruit uses the standard notification alert instead, which needs
notifications to be allowed.

StoneFruit adds actions to Shortcuts on the iPhone and the watch. They send the Pebble a notification
with the icon, color and vibration you choose, turn Quiet Time on or off, change the watchface, open
an app, set an alarm, add a pin to the timeline and vibrate the watch. On the watch they
open StoneFruit. From the iPhone, everything but the vibration waits until StoneFruit is open there.

StoneFruit comes with twelve watchfaces of its own, built on the time, the weather and the sky
where you are: Solar, Luna, Orrery, Planisphere, Forecast, Gale, Almanac, Révolution,
Chronometrics, Eclipse, Lido and Meridian. Each has its own options, and all but Meridian have
settings for the clock, the date and the weather. Meridian's dial is the next twelve hours: the
temperature, rain, daylight, tide and when you're busy, in colour and shape. Their source is in `PebbleApps/faces`, and `PebbleApps/faces/build.py` builds
them into the iPhone app. Poe is an additional face featuring the character from STRAY SHEEP The Screen Mate.

The watch backs its Pebble up to the iPhone, which keeps a copy in iCloud: apps, their data,
settings and Health. It does this when StoneFruit goes to the background, and every hour while it
runs, whenever something changed. If
StoneFruit is deleted from the watch and installed again, it offers to restore the latest backup,
and the iPhone then puts back anything newer, such as apps installed since and the timeline. If
you choose Start fresh, or erase the Pebble with Factory reset, the iPhone puts back your apps
instead. A new Pebble starts with Home and StoneFruit's watchfaces, which the watch installs
itself, and opens on the StoneFruit face.

My Apps follows what's on the watch. It marks the apps that aren't there, and adds those that
are but that it lacks, such as after StoneFruit is installed on a new iPhone: StoneFruit's own
from the app, others from the store. Apps that neither has are listed under Only on your watch,
where you can remove them. Diagnostics shows the last backup, with Back up now and Restore
watch from backup.

If PebbleOS stops twice in a row while starting, the watch doesn't try a third time. It offers
Try again, or Start a new Pebble, which sets the old storage aside and lets you restore the
backup. When StoneFruit crashes on the watch, or watchOS stops it, the watch sends a report to
the iPhone the next time it opens, and Diagnostics lists them under Watch crash reports.

## Building

```sh
git clone https://github.com/radiocolin/StoneFruit.git
cd StoneFruit
scripts/setup.sh
open StoneFruit.xcodeproj
```

Set your development team and run the `StoneFruit` scheme on your iPhone. To use your own
account, change the bundle IDs in `project.yml`. The port of PebbleOS to watchOS is kept in
`patches/pebbleos-watchos.patch`.

StoneFruit is built on a PebbleOS release, the one the submodule records, which
`scripts/setup.sh` and Xcode Cloud check out and patch. `scripts/pebbleos-update.sh` moves it to
the newest release by version number. It never moves back to an older line, even when that line
gets a fix later.

## Limitations

Like any watchOS app, StoneFruit only runs while it's in front, so set *Return to Clock* to
StoneFruit to keep it there. iOS doesn't let apps read other apps' notifications, so the watch
only gets notifications StoneFruit sends itself. Nor does it let them see what other music apps play,
so the Pebble's Music app only follows Apple Music. Many older Pebble apps depend on web services
that no longer exist.

## License

StoneFruit is under the Apache License 2.0, as is PebbleOS. See `LICENSE` and `NOTICE`.
