// Solar: the sun's path through today, noon in the middle, the horizon across
// it, and the sun where it is now. The sky takes the sun's light: blue by
// day, orange and violet at dusk, stars at night.
#include <pebble.h>
#include "astro.h"
#include "health.h"
#include "face.h"

#define SAMPLES 49
#define HORIZON 150
#define SCALE 0.55

static double s_alt[SAMPLES];
static time_t s_noon, s_rise, s_set, s_computed;
static double s_computed_lat, s_computed_lon;

// The day's curve, worked out again each hour or when the place changes.
static void prv_compute(time_t now) {
  double lat = face_lat(), lon = face_lon();
  if (now - s_computed < 3600 && lat == s_computed_lat && lon == s_computed_lon) return;
  s_computed = now;
  s_computed_lat = lat;
  s_computed_lon = lon;
  s_noon = astro_solar_noon(now - 43200, lon);
  for (int i = 0; i < SAMPLES; i++) {
    s_alt[i] = astro_sun_alt(s_noon - 43200 + i * 1800, lat, lon);
  }
  astro_rise_set(AstroBodySun, face_midnight(now), lat, lon, -0.833, &s_rise, &s_set);
}

static int prv_y(double alt) { return HORIZON - (int)(alt * SCALE); }

// The day, midnight to midnight, between the screen's sides as the watch shows them.
static int prv_x(time_t t, int w) {
  int span = w - 2 * FACE_SIDE;
  int x = span / 2 + (int)((t - s_noon) * (double)span / 86400);
  while (x < 0) x += span;
  while (x >= span) x -= span;
  return FACE_SIDE + x;
}

// The sky, top and horizon, at sun altitudes; mixed in between.
typedef struct {
  int alt;
  uint8_t top, horizon;
} SkyKey;

static const SkyKey s_sky[] = {
  {-18, GColorBlackARGB8, GColorBlackARGB8},
  {-12, GColorBlackARGB8, GColorOxfordBlueARGB8},
  {-6, GColorOxfordBlueARGB8, GColorImperialPurpleARGB8},
  {-1, GColorDukeBlueARGB8, GColorSunsetOrangeARGB8},
  {5, GColorCobaltBlueARGB8, GColorRajahARGB8},
  {14, GColorCobaltBlueARGB8, GColorPictonBlueARGB8},
  {24, GColorCobaltBlueARGB8, GColorCelesteARGB8},
  {50, GColorVividCeruleanARGB8, GColorCelesteARGB8},
  {90, GColorVividCeruleanARGB8, GColorCelesteARGB8},
};

static const SkyKey s_dark[] = {
  {-18, GColorBlackARGB8, GColorBlackARGB8},
  {-8, GColorBlackARGB8, GColorOxfordBlueARGB8},
  {-1, GColorBlackARGB8, GColorImperialPurpleARGB8},
  {6, GColorBlackARGB8, GColorDukeBlueARGB8},
  {90, GColorOxfordBlueARGB8, GColorCobaltBlueARGB8},
};

static void prv_sky(double alt, GColor *top, GColor *horizon) {
  bool dark = face_settings.theme == 0;
  const SkyKey *k = dark ? s_dark : s_sky;
  int n = dark ? ARRAY_LENGTH(s_dark) : ARRAY_LENGTH(s_sky);
  if (alt <= k[0].alt) { *top = (GColor){.argb = k[0].top}; *horizon = (GColor){.argb = k[0].horizon}; return; }
  for (int i = 1; i < n; i++) {
    if (alt <= k[i].alt || i == n - 1) {
      int t = (int)((alt - k[i - 1].alt) * 255 / (k[i].alt - k[i - 1].alt));
      if (t > 255) t = 255;
      *top = face_mix((GColor){.argb = k[i - 1].top}, (GColor){.argb = k[i].top}, t);
      *horizon = face_mix((GColor){.argb = k[i - 1].horizon}, (GColor){.argb = k[i].horizon}, t);
      return;
    }
  }
}

static void prv_arrow(GContext *ctx, GPoint at, bool up) {
  GPathInfo info = {3, up ? (GPoint[]){{0, -4}, {4, 2}, {-4, 2}} : (GPoint[]){{0, 3}, {4, -3}, {-4, -3}}};
  GPath *p = gpath_create(&info);
  gpath_move_to(p, at);
  gpath_draw_filled(ctx, p);
  gpath_destroy(p);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  prv_compute(now);
  double lat = face_lat(), lon = face_lon();
  double alt = astro_sun_alt(now, lat, lon);

  // Sky above, ground below.
  GColor top, horizon;
  prv_sky(alt, &top, &horizon);
  face_gradient(ctx, GRect(0, 0, w, HORIZON), top, horizon);
  if (alt < -8) face_draw_stars(ctx, GRect(0, 0, w, HORIZON - 16), alt < -14 ? 45 : 20, 7, GColorLightGray);

  GPoint sun = GPoint(prv_x(now, w), prv_y(alt));
  // The sun's light on the horizon, before it rises and after it sets.
  if (alt > -12 && alt < 8) {
    int strength = (int)(alt < 0 ? (alt + 12) * 200 / 12 : 200 - alt * 20);
    face_glow(ctx, GPoint(sun.x, HORIZON), 0, 60, GColorOrange, strength);
  }
  face_gradient(ctx, GRect(0, HORIZON, w, b.size.h - HORIZON), face_mix(horizon, GColorBlack, 190), GColorBlack);

  // The horizon, with ticks at midnight, 6, noon and 18.
  graphics_context_set_stroke_color(ctx, face_mix(horizon, GColorWhite, 128));
  graphics_draw_line(ctx, GPoint(0, HORIZON), GPoint(w, HORIZON));
  time_t midnight = face_midnight(now);
  for (int h = 0; h < 24; h += 6) {
    int x = prv_x(midnight + h * 3600, w);
    graphics_draw_line(ctx, GPoint(x, HORIZON), GPoint(x, HORIZON + 3));
  }

  // The day's curve: a bright band above the horizon, dots below it.
  for (int i = 1; i < SAMPLES; i++) {
    double a0 = s_alt[i - 1], a1 = s_alt[i];
    int span = w - 2 * FACE_SIDE;
    GPoint p0 = GPoint(FACE_SIDE + (i - 1) * span / (SAMPLES - 1), prv_y(a0));
    GPoint p1 = GPoint(FACE_SIDE + i * span / (SAMPLES - 1), prv_y(a1));
    if (a0 > 0 || a1 > 0) {
      graphics_context_set_stroke_width(ctx, 3);
      graphics_context_set_stroke_color(ctx, GColorChromeYellow);
      graphics_draw_line(ctx, p0, p1);
    } else {
      graphics_context_set_fill_color(ctx, face_mix(horizon, GColorLightGray, 160));
      graphics_fill_rect(ctx, GRect(p0.x, p0.y, 2, 2), 0, GCornerNone);
    }
  }
  graphics_context_set_stroke_width(ctx, 1);

  // Sunrise and sunset on the horizon.
  graphics_context_set_fill_color(ctx, GColorYellow);
  if (s_rise) graphics_fill_circle(ctx, GPoint(prv_x(s_rise, w), HORIZON), 2);
  if (s_set) graphics_fill_circle(ctx, GPoint(prv_x(s_set, w), HORIZON), 2);

  // The sun now: glowing above the horizon, a ring below it.
  if (alt > 0) {
    face_glow(ctx, sun, 6, 34, GColorYellow, 200);
    graphics_context_set_fill_color(ctx, GColorYellow);
    graphics_fill_circle(ctx, sun, 8);
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_circle(ctx, sun, 4);
  } else {
    graphics_context_set_fill_color(ctx, GColorBlack);
    graphics_fill_circle(ctx, sun, 7);
    graphics_context_set_stroke_color(ctx, GColorChromeYellow);
    graphics_context_set_stroke_width(ctx, 2);
    graphics_draw_circle(ctx, sun, 7);
    graphics_context_set_stroke_width(ctx, 1);
  }

  // The time, the date and the weather.
  bool light = face_settings.theme == 1 && alt > 12;
  GColor text = GColorWhite;
  GColor dim = light ? GColorOxfordBlue : face_mix(GColorLightGray, horizon, 60);
  char buf[32];
  face_time(buf, sizeof(buf), &tm);
  face_text(ctx, buf, FONT_KEY_ROBOTO_BOLD_SUBSET_49, GRect(0, 0, w, 56), GTextAlignmentCenter, text);
  int y = 54;
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(0, y, w, 22), GTextAlignmentCenter, dim);
    y += 20;
  }
  if (face_has_weather()) {
    face_weather_line(buf, sizeof(buf));
    GSize size = graphics_text_layout_get_content_size(buf, fonts_get_system_font(FONT_KEY_GOTHIC_18), GRect(0, 0, 160, 22),
                                                        GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft);
    int x = (w - size.w - 22) / 2;
    face_draw_cond(ctx, GPoint(x + 8, y + 12), 16, face_weather.cond, dim);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18, GRect(x + 22, y, size.w + 4, 22), GTextAlignmentLeft, dim);
    y += 20;
  }
  face_draw_health(ctx, GRect(0, y, w, 22), FONT_KEY_GOTHIC_18, GTextAlignmentCenter, dim, GColorFolly, GColorClear);

  face_draw_status(ctx, 6, dim, GColorFolly);

  // Sunrise, the length of the day, and sunset.
  // Inside the screen's rounded bottom corners.
  int by = b.size.h - 34;
  int in = face_inset(by + 4, 16);
  if (face_settings.opt1) {
    graphics_context_set_fill_color(ctx, GColorChromeYellow);
    face_clock_at(buf, sizeof(buf), s_rise);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(in + 8, by, 80, 22), GTextAlignmentLeft, GColorChromeYellow);
    prv_arrow(ctx, GPoint(in, by + 12), true);
    face_clock_at(buf, sizeof(buf), s_set);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(w - in - 88, by, 80, 22), GTextAlignmentRight, GColorChromeYellow);
    prv_arrow(ctx, GPoint(w - in - 1, by + 12), false);
  }
  if (face_settings.opt2 && s_rise && s_set) {
    int32_t len = s_set > s_rise ? s_set - s_rise : 86400 - (s_rise - s_set);
    face_duration(buf, sizeof(buf), len);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18, GRect(in + 50, by, w - 2 * in - 100, 22), GTextAlignmentCenter, GColorLightGray);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 1, .opt1 = 1, .opt2 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
