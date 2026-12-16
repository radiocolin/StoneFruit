// Luna: tonight's moon, lit as a sphere from where the sun is, with its seas,
// the faint earthshine on its dark side, and the phases to come.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define MOON_R 46

typedef struct {
  int8_t x, y, r;  // hundredths of the radius
} Mare;

// The near side's seas, as seen from the north, as soft blobs.
static const Mare s_maria[] = {
  {-36, -34, 26}, {12, -36, 17}, {30, -6, 19},  {64, -26, 11}, {48, 22, 14}, {-14, 44, 15},
  {-60, -2, 28},  {-48, 26, 20}, {-46, 48, 10}, {24, 38, 9},   {-10, -64, 10}, {22, -62, 9},
};

typedef struct {
  uint8_t lit, sea, shadow, glow;
} Palette;

static const Palette s_palettes[] = {
  {GColorWhiteARGB8, GColorDarkGrayARGB8, GColorOxfordBlueARGB8, GColorLightGrayARGB8},
  {GColorIcterineARGB8, GColorWindsorTanARGB8, GColorBulgarianRoseARGB8, GColorChromeYellowARGB8},
  {GColorMelonARGB8, GColorDarkCandyAppleRedARGB8, GColorBulgarianRoseARGB8, GColorRedARGB8},
};

static time_t s_computed;
static double s_computed_lat, s_computed_lon;
static double s_phase, s_lit;
static time_t s_rise, s_set, s_next[4];

static void prv_compute(time_t now) {
  double lat = face_lat(), lon = face_lon();
  if (now - s_computed < 600 && s_computed && lat == s_computed_lat && lon == s_computed_lon) return;
  s_computed = now;
  s_computed_lat = lat;
  s_computed_lon = lon;
  s_phase = astro_moon_phase(now);
  s_lit = astro_moon_lit(now);
  astro_rise_set(AstroBodyMoon, face_midnight(now), lat, lon, 0.125, &s_rise, &s_set);
  for (int i = 0; i < 4; i++) s_next[i] = astro_next_phase(now, i * 0.25);
}

#define MOON_D (2 * MOON_R + 1)

// The moon as last worked out, a byte a pixel, and what it was worked out for.
static uint8_t *s_moon;
static double s_moon_phase;
static const Palette *s_moon_pal;
static bool s_moon_flip;

// The moon, pixel by pixel: a sphere lit from the sun's direction, the seas
// darker, the terminator soft, the dark side faintly lit by the Earth. That's
// slow, so it's kept until the phase is worked out again.
static void prv_moon(GContext *ctx, GPoint c, int r, double phase, const Palette *pal, bool flip) {
  bool kept = s_moon && s_moon_phase == phase && s_moon_pal == pal && s_moon_flip == flip;
  if (!s_moon) s_moon = malloc(MOON_D * MOON_D);
  double e = phase * 360;
  double sx = astro_sin(e), sz = -astro_cos(e);
  GBitmap *fb = graphics_capture_frame_buffer(ctx);
  if (!fb) return;
  int r2 = r * r;
  for (int dy = -r; dy <= r; dy++) {
    int y = c.y + dy;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(fb, y);
    for (int dx = -r; dx <= r; dx++) {
      int d2 = dx * dx + dy * dy;
      if (d2 > r2) continue;
      int x = c.x + dx;
      if (x < row.min_x || x > row.max_x) continue;
      uint8_t *pixel = s_moon ? &s_moon[(dy + r) * MOON_D + dx + r] : NULL;
      if (kept) {
        row.data[x] = *pixel;
        continue;
      }
      // Seen from the south, the moon is upside down.
      int mx = flip ? -dx : dx, my = flip ? -dy : dy;
      double nx = (double)mx / r, nz = astro_sqrt(1 - (double)d2 / r2);
      double l = nx * sx + nz * sz;
      // How much sea: the blobs fade at their edges.
      int sea = 0;
      for (size_t i = 0; i < ARRAY_LENGTH(s_maria); i++) {
        int ex = mx * 100 / r - s_maria[i].x, ey = my * 100 / r - s_maria[i].y;
        int rr = s_maria[i].r * s_maria[i].r, dd = ex * ex + ey * ey;
        if (dd < rr) {
          int v = 255 - dd * 255 / rr;
          v = v * 2 > 140 ? 140 : v * 2;
          if (v > sea) sea = v;
        }
      }
      // Tycho, bright, low on the disc.
      int tx = mx * 100 / r + 10, ty = my * 100 / r - 74;
      uint8_t surface = tx * tx + ty * ty < 30 ? GColorWhiteARGB8 : face_mix_at(pal->lit, pal->sea, sea, x, y);
      // Lit by the sun, darkening towards the limb and the terminator.
      int t = (int)(l * 2.2 * 255);
      if (t > 255) t = 255;
      int earthshine = 25 + (int)(nz * 55) - sea / 4;
      uint8_t dark = face_mix_at(GColorBlackARGB8, pal->shadow, earthshine, x, y);
      row.data[x] = t <= 0 ? dark : face_mix_at(dark, surface, t < 40 ? t * 3 : 120 + t * 135 / 255, x, y);
      if (pixel) *pixel = row.data[x];
    }
  }
  s_moon_phase = phase;
  s_moon_pal = pal;
  s_moon_flip = flip;
  graphics_release_frame_buffer(ctx, fb);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  prv_compute(now);
  const Palette *pal = &s_palettes[face_settings.theme % ARRAY_LENGTH(s_palettes)];
  bool flip = face_lat() < 0;

  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);
  if (face_settings.opt3) face_draw_stars(ctx, b, 60, 3, GColorDarkGray);
  face_draw_stars(ctx, b, 14, 11, GColorLightGray);

  GPoint c = GPoint(w / 2, 112);
  // A halo as bright as the moon is full.
  face_glow(ctx, c, MOON_R - 2, MOON_R + 26, (GColor){.argb = pal->glow}, (int)(s_lit * 170));
  prv_moon(ctx, c, MOON_R, s_phase, pal, flip);

  char buf[40];
  face_time(buf, sizeof(buf), &tm);
  face_text(ctx, buf, FONT_KEY_BITHAM_42_LIGHT, GRect(0, -6, w, 50), GTextAlignmentCenter, GColorWhite);
  buf[0] = 0;
  if (face_settings.show_date) face_date(buf, sizeof(buf), &tm);
  if (face_has_weather()) {
    char wx[24];
    face_weather_line(wx, sizeof(wx));
    if (buf[0]) strncat(buf, "  ·  ", sizeof(buf) - strlen(buf) - 1);
    strncat(buf, wx, sizeof(buf) - strlen(buf) - 1);
  }
  face_text(ctx, buf, FONT_KEY_GOTHIC_18, GRect(0, 40, w, 22), GTextAlignmentCenter, GColorLightGray);

  face_draw_status(ctx, 6, GColorLightGray, GColorRed);

  // Quick View covers the rest.
  if (face_visible_height(layer) < b.size.h) return;

  face_text(ctx, astro_phase_name(s_phase), FONT_KEY_GOTHIC_24_BOLD, GRect(0, 158, w, 28), GTextAlignmentCenter,
            (GColor){.argb = pal->lit});
  if (face_settings.opt1) {
    // Whichever comes next of moonrise and moonset.
    time_t rise = s_rise > now ? s_rise : 0, set = s_set > now ? s_set : 0;
    char when[12];
    bool rising = rise && (!set || rise < set);
    if (rise || set) {
      face_clock_at(when, sizeof(when), rising ? rise : set);
      snprintf(buf, sizeof(buf), "%d%% lit  ·  %s %s", (int)(s_lit * 100 + 0.5), rising ? "rises" : "sets", when);
    } else {
      snprintf(buf, sizeof(buf), "%d%% lit", (int)(s_lit * 100 + 0.5));
    }
  } else {
    snprintf(buf, sizeof(buf), "%d%% lit  ·  day %d", (int)(s_lit * 100 + 0.5), (int)(s_phase * 29.53));
  }
  face_text(ctx, buf, FONT_KEY_GOTHIC_18, GRect(0, 182, w, 22), GTextAlignmentCenter, GColorLightGray);

  // The four phases to come, in order.
  if (face_settings.opt2) {
    int order[4] = {0, 1, 2, 3};
    for (int i = 0; i < 4; i++)
      for (int j = i + 1; j < 4; j++)
        if (s_next[order[j]] < s_next[order[i]]) { int t = order[i]; order[i] = order[j]; order[j] = t; }
    // Across the width the screen's rounded bottom corners leave.
    GRect row = face_row(204, 16);
    for (int i = 0; i < 4; i++) {
      int k = order[i];
      int x0 = row.origin.x + i * row.size.w / 4;
      GPoint mc = GPoint(x0 + 7, 212);
      face_draw_moon(ctx, mc, 6, k * 0.25, (GColor){.argb = pal->lit},
                     GColorDarkGray, flip);
      if (k == 0) {
        graphics_context_set_stroke_color(ctx, GColorDarkGray);
        graphics_draw_circle(ctx, mc, 6);
      }
      int32_t ahead = s_next[k] - now;
      if (ahead < 86400) snprintf(buf, sizeof(buf), "%dh", (int)(ahead / 3600));
      else snprintf(buf, sizeof(buf), "%dd", (int)((ahead + 43200) / 86400));
      face_text(ctx, buf, FONT_KEY_GOTHIC_14, GRect(x0 + 16, 202, row.size.w / 4 - 16, 18), GTextAlignmentLeft, GColorLightGray);
    }
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1, .opt3 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
