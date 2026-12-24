// What every StoneFruit watchface shares: its settings and the weather, both
// from its PebbleKit JS and kept on the watch, where you are, and text for
// the time, date and weather.
#pragma once
#include <pebble.h>

typedef enum {
  CondUnknown, CondClear, CondPartly, CondCloudy, CondFog, CondDrizzle, CondRain, CondStorm,
  CondSnow,
} Cond;

typedef struct {
  uint8_t clock;         // 0 the watch's setting, 1 12-hour, 2 24-hour
  uint8_t show_date;
  uint8_t date_format;   // 0 "Tue 8 Dec", 1 "Tue, Dec 8", 2 "2026-12-08"
  uint8_t show_weather;
  uint8_t theme;         // each face's own
  uint8_t opt1, opt2, opt3;
  uint8_t show_steps, show_hr;  // faces with health.h
  uint8_t show_battery;  // FACE_STORE builds
} FaceSettings;

#define FACE_HOURS 12

typedef struct {
  time_t updated;  // 0: none yet
  int16_t temp, low, high, temp_c;
  uint8_t cond;
  int16_t wind;  // in the units the user chose
  int16_t wind_kph, wind_dir;
  uint8_t humidity, precip;
  time_t hourly_start;  // the hour of hourly[0]
  int8_t hourly_temp[FACE_HOURS];
  uint8_t hourly_precip[FACE_HOURS];
  char wind_unit[6];
  char city[24];
} FaceWeather;

extern FaceSettings face_settings;
extern FaceWeather face_weather;

// Opens messaging and reads what was kept. `changed` runs when new settings
// or weather arrive. `defaults` are the face's settings before any are set.
void face_init(FaceSettings defaults, void (*changed)(void));
void face_deinit(void);
// Call each minute: asks for the weather when it is old.
void face_minute(void);

// A number in a message; false without one.
bool face_message_int(DictionaryIterator *it, uint32_t key, int32_t *out);

bool face_has_weather(void);
bool face_has_location(void);
// Where the watch is: from the phone, else guessed from the time zone.
double face_lat(void);
double face_lon(void);

bool face_24h(void);
// "10:42" or "22:42", per the settings.
void face_time(char *buf, size_t n, const struct tm *t);
// A UTC time as local time of day.
void face_clock_at(char *buf, size_t n, time_t utc);
void face_date(char *buf, size_t n, const struct tm *t);
// "12°", or "--" without the weather.
void face_temp(char *buf, size_t n, int16_t temp);
const char *face_cond_name(uint8_t cond);
// "12° Cloudy", or "" when the weather is off or missing.
void face_weather_line(char *buf, size_t n);
const char *face_compass(int16_t deg);
// A duration as "3h 12m" or "12m".
void face_duration(char *buf, size_t n, int32_t seconds);

// The time of day at a UTC time, as minutes from local midnight.
int face_local_minutes(time_t utc);
// Local midnight that starts today.
time_t face_midnight(time_t now);

// The screen is 200 pixels wide, and 228 high on a Pebble or 240 on an Apple Watch.
int face_height(void);

// What an Apple Watch shows of it. StoneFruit's buttons sit along the sides, and the watch's
// corners are rounded, about a circle of FACE_CORNER pixels.
// Builds for a real Pebble (store.py) define FACE_STORE: its screen is a plain rectangle.
#ifdef FACE_STORE
#define FACE_CROP 0
#define FACE_SIDE 6
#define FACE_CORNER 0
#else
#define FACE_CROP 0
#define FACE_SIDE 16
#define FACE_CORNER 48
#endif
// How far from each side a row from y to y + h has to stay to be seen whole: FACE_SIDE, or more
// near the top or bottom.
int face_inset(int y, int h);
// A row's box, from y to y + h, as wide as can be seen.
GRect face_row(int y, int h);

// In the corners at y, 12 high: a crossed-out phone on the left while the phone is out of reach,
// and the battery on the right if the settings ask. Only in FACE_STORE builds: StoneFruit has
// its own of both.
#define FACE_STATUS_H 12
#ifdef FACE_STORE
void face_draw_status(GContext *ctx, int y, GColor color, GColor low);
#else
static inline void face_draw_status(GContext *ctx, int y, GColor color, GColor low) {}
#endif

// How wide a line of text is.
int face_text_width(const char *text, const char *font);
// Text in a box, in the smaller font if the first is too wide for it.
void face_text_fit(GContext *ctx, const char *text, const char *font, const char *smaller, GRect box,
                   GTextAlignment align, GColor color);
// A small weather icon centred on a point.
void face_draw_cond(GContext *ctx, GPoint c, int size, uint8_t cond, GColor fg);
// Text centred in a box.
void face_text(GContext *ctx, const char *text, const char *font, GRect box, GTextAlignment align,
               GColor color);
// A temperature as a colour, blue when cold, red when hot.
GColor face_temp_color(int16_t temp_c);

// Shades the dark part of a moon drawn as a lit disc: phase 0 new, 0.5 full.
// `flip` turns it as seen from the southern hemisphere.
void face_shade_moon(GContext *ctx, GPoint c, int r, double phase, GColor shadow, bool flip);
// A moon: lit disc, then its shadow.
void face_draw_moon(GContext *ctx, GPoint c, int r, double phase, GColor lit, GColor shadow, bool flip);
// Scattered stars, the same each time for a seed.
void face_draw_stars(GContext *ctx, GRect box, int count, uint32_t seed, GColor color);
// A small pseudo-random number generator.
uint32_t face_random(uint32_t *state);
// A point at an angle (degrees clockwise from up) and distance from a centre.
GPoint face_polar(GPoint c, int32_t r, double deg);
// A temperature in the units it came in, as Celsius.
int16_t face_celsius(int16_t t);
// Whether the weather is in Fahrenheit.
bool face_fahrenheit(void);

typedef struct {
  FaceSettings defaults;
  LayerUpdateProc draw;
  // Optional: the watch was tapped or flicked.
  void (*tap)(void);
  // Optional: settings or weather arrived.
  void (*changed)(void);
  // Optional: every tick.
  void (*tick)(struct tm *t);
  // Optional: a message from the phone, for what only this face is sent.
  void (*inbox)(DictionaryIterator *it);
} FaceSpec;

// Runs a watchface that draws on one layer and redraws every minute.
void face_main(const FaceSpec *spec);
Layer *face_layer(void);
// How much of the layer's height is in view: less than all of it while the timeline's Quick View
// covers the bottom. The face redraws when that changes.
int face_visible_height(Layer *layer);
// Ticks every second rather than every minute, or back.
void face_tick_seconds(bool seconds);

// Fancier drawing, straight into the frame buffer with ordered dithering, so
// the 64 colours blend.
// A vertical gradient filling a box.
void face_gradient(GContext *ctx, GRect box, GColor top, GColor bottom);
// A soft glow: `color` blended over what's drawn, full at `inner` and gone by
// `outer` pixels from the centre.
void face_glow(GContext *ctx, GPoint c, int inner, int outer, GColor color, int strength);
// Two colours mixed, `t` from 0 (a) to 255 (b), to the nearest colour.
GColor face_mix(GColor a, GColor b, int t);

// The time now. Builds for screenshots shift it by FACE_SHIFT seconds.
time_t face_now(void);
// A dithered mix of two colours (ARGB8) at a pixel, t 0-255.
uint8_t face_mix_at(uint8_t a, uint8_t b, int t, int x, int y);
// A disc shaded from `centre` in the middle to `rim` at its edge.
void face_radial(GContext *ctx, GPoint c, int r, GColor centre, GColor rim);

// The tide: hourly sea levels from the phone, for faces that ask for them.
#define FACE_TIDE_HOURS 30
typedef struct {
  time_t start;  // the hour of level[0]; 0: no sea nearby
  int16_t level[FACE_TIDE_HOURS];  // centimetres
  time_t updated;
} FaceTide;
extern FaceTide face_tide;
// The sea level at a time, in cm; false without tide data for then.
bool face_tide_at(time_t t, int *cm);
// A guess at it from the moon, for where there's no data: high with the moon overhead or underfoot.
int face_tide_guess(time_t t);
