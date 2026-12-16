// Lido: a beach seen from above, and a very lazy afternoon. The sea comes in
// and goes out with the real tide where you are; the hour is a sunbather on a
// lilo, head to the hour, left on the sand when the tide is out; the minute
// is a beach ball drifting round. H and L on the rim are the next high and
// low tides.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
#define CY 114
// Inside the sides the watch shows.
#define R 84
#define DISC 74

static bool s_estimated;

// The sea level at a time: the phone's forecast, else a guess from the moon.
static int prv_level(time_t t) {
  int cm;
  if (face_tide_at(t, &cm)) return cm;
  double d = astro_days(t);
  AstroPos moon = astro_moon(d);
  double h = astro_lst(d, face_lon()) - moon.ra;
  return (int)(100 * astro_cos(2 * h));
}

typedef struct {
  time_t high, low;
  int lo, hi;     // the range, cm
  int now;
  bool rising;
} Tide;

static Tide prv_tide(time_t now) {
  Tide t = {.lo = 10000, .hi = -10000};
  int cm;
  s_estimated = !face_tide_at(now, &cm);
  t.now = prv_level(now);
  // Levels are rounded, so near high and low water they can stay the same a while: the direction
  // is that of the first change.
  int prev = t.now, dir = 0;
  for (int m = 10; m <= 15 * 60; m += 10) {
    time_t at = now + m * 60;
    int v = prv_level(at);
    int nd = v > prev ? 1 : v < prev ? -1 : dir;
    if (nd != dir) {
      if (!dir) t.rising = nd > 0;
      if (dir > 0 && !t.high) t.high = at - 600;
      if (dir < 0 && !t.low) t.low = at - 600;
      dir = nd;
    }
    prev = v;
  }
  // The day's range, for how far the water reaches.
  for (int h = -12; h <= 12; h++) {
    int v = prv_level(now + h * 3600);
    if (v < t.lo) t.lo = v;
    if (v > t.hi) t.hi = v;
  }
  return t;
}

// The beach: sea towards the bottom left, sand towards the top right.
static void prv_beach(GContext *ctx, GPoint c, int shore, int minute, bool night) {
  GBitmap *fb = graphics_capture_frame_buffer(ctx);
  if (!fb) return;
  int8_t wave[2 * DISC + 1], ripples[2 * DISC + 1];
  for (int q = -DISC; q <= DISC; q++) {
    wave[q + DISC] = (int8_t)(4 * astro_sin(q * 7 + minute * 37) + 2 * astro_sin(q * 17 - minute * 53));
    ripples[q + DISC] = (int8_t)(3 * astro_sin(q * 9 + minute * 20));
  }
  uint8_t deep = night ? GColorOxfordBlueARGB8 : GColorCobaltBlueARGB8;
  uint8_t shallow = night ? GColorCobaltBlueARGB8 : GColorVividCeruleanARGB8;
  uint8_t ripple = night ? GColorBlueMoonARGB8 : GColorCelesteARGB8;
  uint8_t sand = night ? GColorDarkGrayARGB8 : GColorPastelYellowARGB8;
  uint8_t wet = night ? GColorArmyGreenARGB8 : GColorRajahARGB8;
  uint8_t foam = night ? GColorLightGrayARGB8 : GColorWhiteARGB8;
  int r2 = DISC * DISC;
  for (int dy = -DISC; dy <= DISC; dy++) {
    int y = c.y + dy;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(fb, y);
    for (int dx = -DISC; dx <= DISC; dx++) {
      if (dx * dx + dy * dy > r2) continue;
      int x = c.x + dx;
      if (x < row.min_x || x > row.max_x) continue;
      // p: towards the beach; q: along the shore.
      int p = (dx - dy) * 181 / 256, q = (dx + dy) * 181 / 256;
      int line = shore + wave[q + DISC];
      int into = line - p;  // > 0 in the water
      uint8_t color;
      if (into > 3) {
        int depth = into * 4 > 255 ? 255 : into * 4;
        color = face_mix_at(shallow, deep, depth, x, y);
        // Ripples running along the shore.
        int rp = (into + ripples[q + DISC]) % 16;
        if (rp == 0 && into > 8) color = ripple;
      } else if (into >= -1) {
        color = foam;
      } else if (into > -14) {
        color = face_mix_at(wet, sand, (-into) * 18, x, y);
      } else {
        // Dry sand, speckled.
        uint32_t h = (uint32_t)(x * 73856093) ^ (uint32_t)(y * 19349663);
        color = (h % 23 == 0) ? wet : sand;
      }
      row.data[x] = color;
    }
  }
  graphics_release_frame_buffer(ctx, fb);
}

// A point on the lilo: `along` towards the hour, `across` to its right.
static GPoint prv_at(GPoint c, double a, int along, int across) {
  double s = astro_sin(a), k = astro_cos(a);
  return GPoint(c.x + (int)(along * s + across * k), c.y + (int)(-along * k + across * s));
}

static void prv_fill(GContext *ctx, GPoint *points, int n, GColor color) {
  GPathInfo info = {n, points};
  GPath *path = gpath_create(&info);
  graphics_context_set_fill_color(ctx, color);
  gpath_draw_filled(ctx, path);
  gpath_destroy(path);
}

static void prv_lilo(GContext *ctx, GPoint c, double a, bool afloat) {
  // Its shadow on the water or the sand.
  GPoint sc = GPoint(c.x + 3, c.y + 4);
  GPoint shadow[] = {prv_at(sc, a, 30, -8), prv_at(sc, a, 30, 8), prv_at(sc, a, 33, 5),
                     prv_at(sc, a, -30, 11), prv_at(sc, a, -33, 0), prv_at(sc, a, -30, -11)};
  prv_fill(ctx, shadow, 6, afloat ? GColorCobaltBlue : GColorWindsorTan);
  GPoint mat[] = {prv_at(c, a, 33, -8), prv_at(c, a, 33, 8), prv_at(c, a, 30, 11), prv_at(c, a, -30, 11),
                  prv_at(c, a, -33, 8), prv_at(c, a, -33, -8), prv_at(c, a, -30, -11), prv_at(c, a, 30, -11)};
  prv_fill(ctx, mat, 8, GColorSunsetOrange);
  graphics_context_set_stroke_color(ctx, GColorWhite);
  graphics_context_set_stroke_width(ctx, 3);
  for (int s = -22; s <= 14; s += 12) graphics_draw_line(ctx, prv_at(c, a, s, -9), prv_at(c, a, s, 9));
  // The pillow.
  graphics_context_set_stroke_width(ctx, 5);
  graphics_draw_line(ctx, prv_at(c, a, 26, -7), prv_at(c, a, 26, 7));

  GColor skin = GColorMelon;
  // Legs, one bent.
  graphics_context_set_stroke_color(ctx, skin);
  graphics_context_set_stroke_width(ctx, 4);
  graphics_draw_line(ctx, prv_at(c, a, -2, -3), prv_at(c, a, -28, -4));
  graphics_draw_line(ctx, prv_at(c, a, -2, 3), prv_at(c, a, -14, 9));
  graphics_draw_line(ctx, prv_at(c, a, -14, 9), prv_at(c, a, -26, 4));
  // Arms behind the head.
  graphics_context_set_stroke_width(ctx, 3);
  graphics_draw_line(ctx, prv_at(c, a, 14, -6), prv_at(c, a, 22, -10));
  graphics_draw_line(ctx, prv_at(c, a, 22, -10), prv_at(c, a, 26, -3));
  graphics_draw_line(ctx, prv_at(c, a, 14, 6), prv_at(c, a, 22, 10));
  graphics_draw_line(ctx, prv_at(c, a, 22, 10), prv_at(c, a, 26, 3));
  graphics_context_set_stroke_width(ctx, 1);
  // A striped swimsuit.
  GPoint body[] = {prv_at(c, a, 16, -6), prv_at(c, a, 16, 6), prv_at(c, a, -4, 5), prv_at(c, a, -4, -5)};
  prv_fill(ctx, body, 4, GColorDukeBlue);
  graphics_context_set_stroke_color(ctx, GColorWhite);
  for (int s = -1; s <= 13; s += 5) graphics_draw_line(ctx, prv_at(c, a, s, -5), prv_at(c, a, s, 5));
  // Head, hair, sunglasses.
  GPoint head = prv_at(c, a, 22, 0);
  graphics_context_set_fill_color(ctx, GColorWindsorTan);
  graphics_fill_circle(ctx, prv_at(c, a, 24, 0), 6);
  graphics_context_set_fill_color(ctx, skin);
  graphics_fill_circle(ctx, head, 5);
  graphics_context_set_stroke_color(ctx, GColorBlack);
  graphics_context_set_stroke_width(ctx, 2);
  graphics_draw_line(ctx, prv_at(c, a, 22, -4), prv_at(c, a, 22, 4));
  graphics_context_set_stroke_width(ctx, 1);
}

static void prv_ball(GContext *ctx, GPoint p, int spin) {
  graphics_context_set_fill_color(ctx, GColorCobaltBlue);
  graphics_fill_circle(ctx, GPoint(p.x + 2, p.y + 3), 8);
  static const uint8_t colors[] = {GColorRedARGB8, GColorWhiteARGB8, GColorYellowARGB8, GColorWhiteARGB8,
                                   GColorBlueARGB8, GColorWhiteARGB8};
  GRect box = GRect(p.x - 8, p.y - 8, 17, 17);
  for (int i = 0; i < 6; i++) {
    graphics_context_set_fill_color(ctx, (GColor){.argb = colors[i]});
    int32_t a0 = DEG_TO_TRIGANGLE(spin + i * 60), a1 = DEG_TO_TRIGANGLE(spin + (i + 1) * 60);
    graphics_fill_radial(ctx, box, GOvalScaleModeFitCircle, 9, a0, a1);
  }
  graphics_context_set_fill_color(ctx, GColorWhite);
  graphics_fill_circle(ctx, p, 2);
}

static void prv_crab(GContext *ctx, GPoint p) {
  graphics_context_set_stroke_color(ctx, GColorDarkCandyAppleRed);
  for (int i = -1; i <= 1; i++) {
    graphics_draw_line(ctx, GPoint(p.x - 3, p.y + i * 2), GPoint(p.x - 8, p.y + i * 3 + 1));
    graphics_draw_line(ctx, GPoint(p.x + 3, p.y + i * 2), GPoint(p.x + 8, p.y + i * 3 + 1));
  }
  graphics_context_set_fill_color(ctx, GColorRed);
  graphics_fill_circle(ctx, GPoint(p.x - 6, p.y - 5), 2);
  graphics_fill_circle(ctx, GPoint(p.x + 6, p.y - 5), 2);
  graphics_fill_rect(ctx, GRect(p.x - 4, p.y - 3, 9, 6), 3, GCornersAll);
  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, GRect(p.x - 2, p.y - 4, 1, 1), 0, GCornerNone);
  graphics_fill_rect(ctx, GRect(p.x + 2, p.y - 4, 1, 1), 0, GCornerNone);
}

static void prv_mark(GContext *ctx, GPoint c, time_t when, const char *letter) {
  if (!when) return;
  struct tm *t = localtime(&when);
  double deg = (t->tm_hour % 12) * 30 + t->tm_min * 0.5;
  GPoint p = face_polar(c, (R + DISC) / 2, deg);
  graphics_context_set_fill_color(ctx, GColorDukeBlue);
  graphics_fill_circle(ctx, p, 7);
  face_text(ctx, letter, FONT_KEY_GOTHIC_14_BOLD, GRect(p.x - 7, p.y - 10, 14, 16), GTextAlignmentCenter, GColorWhite);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  // With Quick View over the bottom, the dial moves up, over the date and the weather.
  int visible = face_visible_height(layer);
  bool covered = visible < b.size.h;
  GPoint c = GPoint(CX, covered ? visible - R - 1 : CY);
  bool night = face_settings.theme == 0 && astro_sun_alt(now, face_lat(), face_lon()) < -6;

  // A boardwalk around it.
  face_gradient(ctx, b, night ? GColorBulgarianRose : GColorWindsorTan, night ? GColorBlack : GColorBulgarianRose);
  graphics_context_set_stroke_color(ctx, night ? GColorBlack : GColorBulgarianRose);
  for (int y = 6; y < b.size.h; y += 11) graphics_draw_line(ctx, GPoint(0, y), GPoint(w, y));

  // The rim: cream, with the hours.
  graphics_context_set_fill_color(ctx, night ? GColorLightGray : GColorPastelYellow);
  graphics_fill_circle(ctx, c, R);
  graphics_context_set_stroke_color(ctx, GColorBlack);
  graphics_draw_circle(ctx, c, R);
  for (int h = 0; h < 12; h++) graphics_draw_line(ctx, face_polar(c, DISC, h * 30), face_polar(c, R, h * 30));

  // Where the water reaches: low tide a quarter of the way in, high tide most of it.
  Tide tide = prv_tide(now);
  int range = tide.hi - tide.lo;
  int frac = range > 0 ? (tide.now - tide.lo) * 255 / range : 128;
  int shore = -31 + frac * 83 / 255;
  prv_beach(ctx, c, shore, tm.tm_min, night);
  graphics_context_set_stroke_color(ctx, GColorBlack);
  graphics_draw_circle(ctx, c, DISC);

  // A crab, out on the sand, if there's sand to be out on.
  if (shore < 50) {
    int along = (tm.tm_min % 20) * 2 - 20;
    int p = 53, q = along;
    GPoint at = GPoint(c.x + (p + q) * 181 / 256, c.y + (q - p) * 181 / 256);
    prv_crab(ctx, at);
  }

  prv_mark(ctx, c, tide.high, "H");
  prv_mark(ctx, c, tide.low, "L");

  // The minute: a beach ball. The hour: the lilo.
  double minute = tm.tm_min * 6, hour = (tm.tm_hour % 12) * 30 + tm.tm_min * 0.5;
  prv_ball(ctx, face_polar(c, DISC - 16, minute), tm.tm_min * 23);
  prv_lilo(ctx, c, hour, shore > 0);

  // Under the date and the weather, or in their place.
  face_draw_status(ctx, covered ? 6 : 32, GColorWhite, GColorYellow);
  if (covered) return;

  // The corners: date and weather above, the tide below.
  // Inside the screen's rounded corners.
  char buf[48];
  int top = face_inset(10, 14);
  GRect row = GRect(top, 4, w - 2 * top, 22);
  int room = row.size.w;
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, row, GTextAlignmentLeft, GColorWhite);
    room -= face_text_width(buf, FONT_KEY_GOTHIC_18_BOLD) + 8;
  }
  if (face_has_weather()) {
    // In words beside the date if there's room, else as a picture.
    face_weather_line(buf, sizeof(buf));
    if (face_text_width(buf, FONT_KEY_GOTHIC_18_BOLD) > room) {
      face_temp(buf, sizeof(buf), face_weather.temp);
      face_draw_cond(ctx, GPoint(w - top - face_text_width(buf, FONT_KEY_GOTHIC_18_BOLD) - 12, 16), 16, face_weather.cond, GColorWhite);
    }
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, row, GTextAlignmentRight, GColorWhite);
  }
  if (face_settings.opt1) {
    time_t next = tide.rising ? tide.high : tide.low;
    char when[12] = "--";
    if (next) face_clock_at(when, sizeof(when), next);
    bool feet = face_fahrenheit();
    int height = tide.now;
    if (s_estimated) {
      // Estimated from the moon.
      snprintf(buf, sizeof(buf), "%s, %s ~%s", tide.rising ? "Rising" : "Falling",
               tide.rising ? "high" : "low", when);
    } else if (feet) {
      int tenths = height * 10 / 30;
      snprintf(buf, sizeof(buf), "%s%d.%d ft, %s %s", tenths < 0 ? "-" : "",
               (tenths < 0 ? -tenths : tenths) / 10, (tenths < 0 ? -tenths : tenths) % 10, tide.rising ? "high" : "low", when);
    } else {
      int tenths = height / 10;
      snprintf(buf, sizeof(buf), "%s%d.%d m, %s %s", tenths < 0 ? "-" : "",
               (tenths < 0 ? -tenths : tenths) / 10, (tenths < 0 ? -tenths : tenths) % 10, tide.rising ? "high" : "low", when);
    }
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, face_row(b.size.h - 30, 22), GTextAlignmentCenter, GColorWhite);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
