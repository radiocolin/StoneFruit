// Orrery: the solar system today, seen from above. The planets are where they
// are in their orbits; around the edge, the months, so the Earth's place is
// the date. The seasons turn at the four marks.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
// The months' letters stay inside the sides the watch shows.
#define CY 90
#define RING 76

static int prv_orbit(int i, bool all) { return all ? 12 + i * 8 : 17 + i * 16; }

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  double d = astro_days(now);
  bool all = face_settings.opt1;
  bool blueprint = face_settings.theme == 1;
  GPoint c = GPoint(CX, CY);

  GColor bg = blueprint ? GColorDukeBlue : GColorBlack;
  GColor line = blueprint ? GColorCobaltBlue : GColorDarkGray;
  GColor ink = blueprint ? GColorCeleste : GColorLightGray;
  if (blueprint) {
    face_gradient(ctx, b, GColorDukeBlue, GColorOxfordBlue);
    graphics_context_set_stroke_color(ctx, GColorCobaltBlue);
    for (int x = 10; x < w; x += 20) graphics_draw_line(ctx, GPoint(x, 0), GPoint(x, b.size.h));
    for (int y = 4; y < b.size.h; y += 20) graphics_draw_line(ctx, GPoint(0, y), GPoint(w, y));
  } else {
    graphics_context_set_fill_color(ctx, bg);
    graphics_fill_rect(ctx, b, 0, GCornerNone);
    face_draw_stars(ctx, b, 70, 5, GColorDarkGray);
  }

  // The months around the edge: each where the Earth is on its first day.
  int year = tm.tm_year + 1900;
  graphics_context_set_stroke_color(ctx, line);
  graphics_draw_circle(ctx, c, RING - 6);
  static const char *letters = "JFMAMJJASOND";
  for (int m = 0; m < 12; m++) {
    // Days from 1 January 2000 to the first of the month, near enough.
    static const int starts[] = {0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334};
    double md = (year - 2000) * 365.25 + starts[m] - 0.5;
    double lon = astro_planet_lon(2, md);
    GPoint p0 = face_polar(c, RING - 9, 90 - lon), p1 = face_polar(c, RING - 3, 90 - lon);
    graphics_draw_line(ctx, p0, p1);
    double mid = astro_planet_lon(2, md + 15);
    GPoint lp = face_polar(c, RING + 4, 90 - mid);
    char l[2] = {letters[m], 0};
    face_text(ctx, l, FONT_KEY_GOTHIC_14_BOLD, GRect(lp.x - 8, lp.y - 10, 16, 16), GTextAlignmentCenter,
              m == tm.tm_mon ? GColorWhite : ink);
  }
  // Equinoxes and solstices, where the Earth is opposite the sun's 0, 90, 180, 270.
  graphics_context_set_fill_color(ctx, blueprint ? GColorWhite : GColorChromeYellow);
  for (int s = 0; s < 4; s++) {
    graphics_fill_circle(ctx, face_polar(c, RING - 6, 90 - (s * 90 + 180)), 2);
  }

  // The orbits, then the planets.
  int count = all ? 8 : 4;
  graphics_context_set_stroke_color(ctx, line);
  for (int i = 0; i < count; i++) graphics_draw_circle(ctx, c, prv_orbit(i, all));

  // The sun.
  face_glow(ctx, c, 4, 16, GColorYellow, 220);
  graphics_context_set_fill_color(ctx, GColorYellow);
  graphics_fill_circle(ctx, c, 5);

  for (int i = 0; i < count; i++) {
    double lon = astro_planet_lon(i, d);
    int r = prv_orbit(i, all);
    GPoint p = face_polar(c, r, 90 - lon);
    GColor col = astro_planets[i].color;
    int size = i >= 4 ? 4 : (i == 2 ? 4 : 3);
    if (!all) size += 1;
    if (i == 2) {
      // The Earth: a line to the sun, and the moon going round it.
      graphics_context_set_stroke_color(ctx, face_mix(line, GColorVividCerulean, 100));
      graphics_draw_line(ctx, c, p);
      if (face_settings.opt2) {
        double ml = astro_moon(d).lon;
        GPoint mp = face_polar(p, size + 5, 90 - ml);
        graphics_context_set_fill_color(ctx, GColorLightGray);
        graphics_fill_circle(ctx, mp, 1);
      }
    }
    face_glow(ctx, p, size, size + 5, col, 110);
    graphics_context_set_fill_color(ctx, col);
    graphics_fill_circle(ctx, p, size);
    if (i == 5) {
      // Saturn's rings.
      graphics_context_set_stroke_color(ctx, GColorPastelYellow);
      graphics_draw_line(ctx, GPoint(p.x - size - 4, p.y + 2), GPoint(p.x + size + 4, p.y - 2));
    }
  }

  // The time, the date and the weather, below.
  char buf[32];
  // Inside the screen's rounded bottom corners: each line as far out as its height allows.
  int y = b.size.h - 50;
  int left = face_inset(y + 10, 26);
  int right = face_inset(y + 22, 14), right2 = face_inset(y + 26, 14);
  face_time(buf, sizeof(buf), &tm);
  // Smaller with two figures for the hour, to leave room for the rest.
  bool wide = strlen(buf) > 4;
  const char *font = wide ? FONT_KEY_LECO_26_BOLD_NUMBERS_AM_PM : FONT_KEY_LECO_32_BOLD_NUMBERS;
  face_text(ctx, buf, font, GRect(left, y + (wide ? 8 : 4), 110, 40), GTextAlignmentLeft, GColorWhite);
  int after = left + face_text_width(buf, font) + 6;
  GRect upper = GRect(after, y + 2, w - after - right, 22), lower = GRect(after, y + 20, w - after - right2, 22);
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text_fit(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, FONT_KEY_GOTHIC_14_BOLD, upper, GTextAlignmentRight, ink);
  }
  if (face_has_weather()) {
    face_weather_line(buf, sizeof(buf));
    if (face_text_width(buf, FONT_KEY_GOTHIC_14) > lower.size.w) face_temp(buf, sizeof(buf), face_weather.temp);
    face_text_fit(ctx, buf, FONT_KEY_GOTHIC_18, FONT_KEY_GOTHIC_14, lower, GTextAlignmentRight, ink);
  } else if (face_settings.opt3) {
    // Days until the next equinox or solstice.
    double sun = astro_sun(d).lon;
    double next = astro_floor(sun / 90 + 1) * 90;
    snprintf(buf, sizeof(buf), "%s in %dd", ((int)next % 360) == 0 ? "Equinox" : ((int)next % 180) == 0 ? "Equinox" : "Solstice",
             (int)(astro_days_until_sun_lon(d, next) + 0.5));
    face_text_fit(ctx, buf, FONT_KEY_GOTHIC_18, FONT_KEY_GOTHIC_14, lower, GTextAlignmentRight, ink);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1, .opt3 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
