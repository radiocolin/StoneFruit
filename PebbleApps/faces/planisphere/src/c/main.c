// Planisphere: the sky over you right now, as if you lay on your back with
// your head to the north. The horizon is the rim, the zenith the middle; the
// bright stars, the constellations you'd know, the planets, the Moon and the
// Sun are where they are. The sky's colour is the Sun's.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
// Inside the sides the watch shows, with room below for the time.
#define CY 92
#define R 84

typedef struct {
  int16_t ra, dec;  // tenths of a degree
  int8_t mag;       // tenths of a magnitude
} Star;

static const Star s_stars[] = {
  {1013, -167, -15}, {960, -527, -7}, {2139, 192, 0},   {2199, -608, -3}, {2792, 388, 0},
  {792, 460, 1},     {786, -82, 1},   {1148, 52, 3},    {244, -572, 5},   {888, 74, 5},
  {2110, -604, 6},   {2977, 89, 8},   {1867, -631, 8},  {690, 165, 9},    {2474, -264, 10},
  {2013, -112, 10},  {1163, 280, 11}, {3444, -296, 12}, {3104, 453, 12},  {1919, -597, 12},
  {1521, 120, 14},   {1047, -290, 15}, {1137, 319, 16}, {1878, -571, 16}, {2634, -371, 16},
  {813, 64, 16},     {816, 286, 17},  {841, -12, 17},   {852, -19, 18},   {830, -3, 22},
  {869, -97, 21},    {380, 893, 20},  {1659, 618, 18},  {1655, 564, 24},  {1785, 537, 24},
  {1839, 570, 33},   {1935, 560, 18}, {2010, 549, 22},  {2069, 493, 19},  {23, 592, 23},
  {101, 565, 22},    {142, 607, 25},  {215, 602, 27},   {286, 637, 34},   {1838, -587, 28},
  {2401, -226, 23},  {2643, -430, 19}, {3059, 403, 22}, {2832, 333, 35},  {2971, 105, 27},
};

// Indexes into s_stars, in pairs.
static const uint8_t s_lines[] = {
  9, 25,  25, 29,  9, 28,  29, 27,  27, 28,  28, 30,  29, 6,  6, 30,  // Orion
  32, 33,  33, 34,  34, 35,  35, 32,  35, 36,  36, 37,  37, 38,  // Big Dipper
  39, 40,  40, 41,  41, 42,  42, 43,  // Cassiopeia
  12, 23,  19, 44,  // Southern Cross
  4, 18,  18, 11,  11, 4,  // Summer Triangle
  45, 14,  14, 46,  46, 24,  // Scorpius
  16, 22,  // the Twins
};

static double s_lat, s_lon, s_d;

static bool prv_project(double ra, double dec, GPoint *out) {
  double alt, az;
  AstroPos p = {.ra = ra, .dec = dec};
  astro_altaz(p, s_d, s_lat, s_lon, &alt, &az);
  if (alt < 0) return false;
  int rho = (int)((90 - alt) * R / 90);
  // Looking up with north at the top, east is on the left.
  *out = GPoint(CX - (int)(rho * astro_sin(az)), CY - (int)(rho * astro_cos(az)));
  return true;
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  s_lat = face_lat();
  s_lon = face_lon();
  s_d = astro_days(now);
  GPoint c = GPoint(CX, CY);
  AstroPos sun = astro_sun(s_d);
  double sun_alt, sun_az;
  astro_altaz(sun, s_d, s_lat, s_lon, &sun_alt, &sun_az);
  bool night = face_settings.theme == 1;

  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  // The sky's colour: the zenith and the horizon follow the sun.
  GColor zenith = GColorBlack, rim = GColorOxfordBlue;
  if (!night) {
    if (sun_alt > 8) { zenith = GColorCobaltBlue; rim = GColorPictonBlue; }
    else if (sun_alt > 0) { zenith = GColorDukeBlue; rim = GColorRajah; }
    else if (sun_alt > -6) { zenith = GColorOxfordBlue; rim = GColorPurple; }
    else if (sun_alt > -12) { zenith = GColorBlack; rim = GColorImperialPurple; }
  }
  face_radial(ctx, c, R, zenith, rim);
  // Light on the horizon towards the sun, near sunrise and sunset.
  if (!night && sun_alt > -10 && sun_alt < 10) {
    GPoint at = GPoint(CX - (int)(R * astro_sin(sun_az)), CY - (int)(R * astro_cos(sun_az)));
    face_glow(ctx, at, 0, 50, GColorOrange, 150);
  }

  bool stars = night || sun_alt < -4 || face_settings.opt3;
  GColor star = GColorWhite;

  // Altitude rings and the cardinal points.
  graphics_context_set_stroke_color(ctx, face_mix(rim, GColorWhite, 60));
  graphics_draw_circle(ctx, c, R * 2 / 3);
  graphics_draw_circle(ctx, c, R / 3);

  if (stars && face_settings.opt1) {
    graphics_context_set_stroke_color(ctx, night || sun_alt < -12 ? GColorCobaltBlue : face_mix(zenith, GColorWhite, 80));
    for (size_t i = 0; i < ARRAY_LENGTH(s_lines); i += 2) {
      const Star *a = &s_stars[s_lines[i]], *z = &s_stars[s_lines[i + 1]];
      GPoint pa, pz;
      if (prv_project(a->ra / 10.0, a->dec / 10.0, &pa) && prv_project(z->ra / 10.0, z->dec / 10.0, &pz)) {
        graphics_draw_line(ctx, pa, pz);
      }
    }
  }
  if (stars) {
    for (size_t i = 0; i < ARRAY_LENGTH(s_stars); i++) {
      GPoint p;
      if (!prv_project(s_stars[i].ra / 10.0, s_stars[i].dec / 10.0, &p)) continue;
      int mag = s_stars[i].mag;
      if (mag < 6) {
        face_glow(ctx, p, 2, 7, GColorCeleste, 160);
        graphics_context_set_fill_color(ctx, star);
        graphics_fill_circle(ctx, p, 2);
      } else if (mag < 16) {
        face_glow(ctx, p, 1, 4, GColorCeleste, 110);
        graphics_context_set_fill_color(ctx, star);
        graphics_fill_circle(ctx, p, 1);
      } else {
        graphics_context_set_fill_color(ctx, mag < 22 ? GColorWhite : GColorLightGray);
        graphics_fill_rect(ctx, GRect(p.x, p.y, 2, 2), 0, GCornerNone);
      }
    }
  }

  // The planets, each its colour.
  if (face_settings.opt2) {
    static const int planets[] = {0, 1, 3, 4, 5};
    for (size_t i = 0; i < ARRAY_LENGTH(planets); i++) {
      AstroPos pp = astro_planet_geo(planets[i], s_d);
      GPoint p;
      if (!prv_project(pp.ra, pp.dec, &p)) continue;
      GColor col = astro_planets[planets[i]].color;
      face_glow(ctx, p, 2, 7, col, 160);
      graphics_context_set_fill_color(ctx, col);
      graphics_fill_circle(ctx, p, 2);
    }
  }

  // The moon, in its phase.
  AstroPos moon = astro_moon(s_d);
  GPoint mp;
  if (prv_project(moon.ra, moon.dec, &mp)) {
    double phase = astro_moon_phase(now);
    face_glow(ctx, mp, 5, 14, GColorLightGray, (int)(astro_moon_lit(now) * 200));
    face_draw_moon(ctx, mp, 6, phase, GColorWhite, GColorDarkGray, s_lat < 0);
  }
  // The sun.
  GPoint sp;
  if (prv_project(sun.ra, sun.dec, &sp)) {
    face_glow(ctx, sp, 5, 22, GColorYellow, 230);
    graphics_context_set_fill_color(ctx, GColorYellow);
    graphics_fill_circle(ctx, sp, 6);
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_circle(ctx, sp, 3);
  }

  // The rim and its compass points.
  graphics_context_set_stroke_color(ctx, GColorLightGray);
  graphics_draw_circle(ctx, c, R);
  static const char *points[] = {"N", "E", "S", "W"};
  GPoint at[] = {{CX, CY - R + 8}, {CX - R + 8, CY}, {CX, CY + R - 8}, {CX + R - 8, CY}};
  for (int i = 0; i < 4; i++) {
    face_text(ctx, points[i], FONT_KEY_GOTHIC_14_BOLD, GRect(at[i].x - 8, at[i].y - 10, 16, 16), GTextAlignmentCenter,
              i == 0 ? GColorRed : GColorLightGray);
  }

  // Below: the time, the date and the temperature.
  char buf[32];
  int y = b.size.h - 40;
  int in = face_inset(y + 4, 20);
  face_time(buf, sizeof(buf), &tm);
  face_text(ctx, buf, FONT_KEY_GOTHIC_28_BOLD, GRect(in, y - 4, 90, 32), GTextAlignmentLeft, GColorWhite);
  // The rest of the row, after the time.
  int after = in + graphics_text_layout_get_content_size(buf, fonts_get_system_font(FONT_KEY_GOTHIC_28_BOLD),
                                                         GRect(0, 0, 90, 32), GTextOverflowModeTrailingEllipsis,
                                                         GTextAlignmentLeft).w + 6;
  buf[0] = 0;
  if (face_settings.show_date) face_date(buf, sizeof(buf), &tm);
  if (face_has_weather()) {
    char t[8];
    snprintf(t, sizeof(t), "  %d°", face_weather.temp);
    strncat(buf, t, sizeof(buf) - strlen(buf) - 1);
  }
  face_text_fit(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, FONT_KEY_GOTHIC_14_BOLD, GRect(after, y + 4, w - after - in, 22),
                GTextAlignmentRight, GColorLightGray);
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1, .opt3 = 0},
    .draw = prv_draw,
  };
  face_main(&spec);
}
