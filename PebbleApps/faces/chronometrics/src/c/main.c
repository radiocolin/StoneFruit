// Chronometrics: one moment, told eight ways. Your time, Greenwich's, the
// sun's at your longitude, the stars', the Unix epoch's, the Julian day,
// Swatch's beats, and how far through the year we are.
#include <pebble.h>
#include "astro.h"
#include "face.h"

typedef struct {
  uint8_t fg, dim, accent, bg;
} Theme;

static const Theme s_themes[] = {
  {GColorBrightGreenARGB8, GColorIslamicGreenARGB8, GColorMintGreenARGB8, GColorBlackARGB8},
  {GColorChromeYellowARGB8, GColorWindsorTanARGB8, GColorYellowARGB8, GColorBlackARGB8},
  {GColorWhiteARGB8, GColorPictonBlueARGB8, GColorCelesteARGB8, GColorOxfordBlueARGB8},
};

static void prv_hms(char *buf, size_t n, double hours, bool seconds) {
  while (hours < 0) hours += 24;
  int32_t s = (int32_t)(hours * 3600) % 86400;
  if (seconds) snprintf(buf, n, "%02d:%02d:%02d", (int)(s / 3600), (int)(s / 60 % 60), (int)(s % 60));
  else snprintf(buf, n, "%02d:%02d", (int)(s / 3600), (int)(s / 60 % 60));
}

// Rows and bars as wide as the screen's rounded corners allow at their height.
static void prv_row(GContext *ctx, int y, const char *label, const char *value, const Theme *t, int w) {
  int in = face_inset(y + 4, 16);
  face_text(ctx, label, FONT_KEY_GOTHIC_14_BOLD, GRect(in, y + 3, 80, 18), GTextAlignmentLeft, (GColor){.argb = t->dim});
  face_text(ctx, value, FONT_KEY_GOTHIC_18_BOLD, GRect(46 + in, y, w - 46 - 2 * in, 22), GTextAlignmentRight,
            (GColor){.argb = t->fg});
}

static void prv_bar(GContext *ctx, int y, int w, int per_mille, const Theme *t) {
  int in = face_inset(y, 3);
  GRect r = GRect(in, y, w - 2 * in, 3);
  graphics_context_set_fill_color(ctx, (GColor){.argb = t->dim});
  graphics_fill_rect(ctx, r, 0, GCornerNone);
  graphics_context_set_fill_color(ctx, (GColor){.argb = t->accent});
  graphics_fill_rect(ctx, GRect(r.origin.x, y, r.size.w * per_mille / 1000, 3), 0, GCornerNone);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  const Theme *t = &s_themes[face_settings.theme % ARRAY_LENGTH(s_themes)];
  bool sec = face_settings.opt1;
  face_tick_seconds(sec);

  face_gradient(ctx, b, (GColor){.argb = t->bg}, GColorBlack);
  // Scan lines, faintly.
  graphics_context_set_stroke_color(ctx, face_mix((GColor){.argb = t->bg}, (GColor){.argb = t->dim}, 70));
  for (int y = 0; y < b.size.h; y += 3) graphics_draw_line(ctx, GPoint(0, y), GPoint(w, y));

  char buf[32], big[16];
  face_time(big, sizeof(big), &tm);
  if (sec) {
    snprintf(buf, sizeof(buf), ":%02d", tm.tm_sec);
  }
  face_text(ctx, big, FONT_KEY_LECO_42_NUMBERS, GRect(4, 0, w - (sec ? 40 : 8), 48), sec ? GTextAlignmentLeft : GTextAlignmentCenter,
            (GColor){.argb = t->accent});
  if (sec) face_text(ctx, buf, FONT_KEY_LECO_20_BOLD_NUMBERS, GRect(w - 48, 20, 44, 24), GTextAlignmentRight, (GColor){.argb = t->fg});
  int y = 48;
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    if (face_has_weather()) {
      char wx[16];
      snprintf(wx, sizeof(wx), "  %d° %s", face_weather.temp, face_cond_name(face_weather.cond));
      strncat(buf, wx, sizeof(buf) - strlen(buf) - 1);
    }
    face_text(ctx, buf, FONT_KEY_GOTHIC_14_BOLD, GRect(8, y - 2, w - 16, 18), GTextAlignmentCenter, (GColor){.argb = t->dim});
    y += 14;
  }
  graphics_context_set_stroke_color(ctx, (GColor){.argb = t->dim});
  graphics_draw_line(ctx, GPoint(FACE_SIDE, y + 2), GPoint(w - FACE_SIDE, y + 2));
  y += 4;

  double d = astro_days(now);
  double lon = face_lon();
  double utc_h = (now % 86400) / 3600.0;
  const int step = face_settings.opt2 ? 18 : 21;

  prv_hms(buf, sizeof(buf), utc_h, sec);
  prv_row(ctx, y, "UTC", buf, t, w);
  y += step;
  // Apparent solar time: the sun is due south at noon.
  prv_hms(buf, sizeof(buf), utc_h + lon / 15 + astro_equation_of_time(d) / 60, sec);
  prv_row(ctx, y, "SOLAR", buf, t, w);
  y += step;
  prv_hms(buf, sizeof(buf), astro_lst(d, lon) / 15, sec);
  prv_row(ctx, y, "SIDEREAL", buf, t, w);
  y += step;
  snprintf(buf, sizeof(buf), "%ld", (long)now);
  prv_row(ctx, y, "UNIX", buf, t, w);
  y += step;
  double jd = astro_julian(now);
  int32_t whole = (int32_t)jd;
  snprintf(buf, sizeof(buf), "%ld.%04d", (long)whole, (int)((jd - whole) * 10000));
  prv_row(ctx, y, "JULIAN", buf, t, w);
  y += step;
  // Swatch Internet Time: Biel's mean time, UTC+1, in thousandths of a day.
  int32_t bmt = (now + 3600) % 86400;
  if (sec) snprintf(buf, sizeof(buf), "@%03d.%02d", (int)(bmt * 10 / 864), (int)(bmt * 1000 / 864 % 100));
  else snprintf(buf, sizeof(buf), "@%03d", (int)(bmt * 10 / 864));
  prv_row(ctx, y, "BEATS", buf, t, w);
  y += step;
  // Through the year and through the day.
  int year = tm.tm_year + 1900;
  bool leap = (year % 4 == 0 && year % 100) || year % 400 == 0;
  int days = leap ? 366 : 365;
  int32_t into = tm.tm_yday * 86400 + tm.tm_hour * 3600 + tm.tm_min * 60 + tm.tm_sec;
  int year_pm = (int)((int64_t)into * 1000 / ((int32_t)days * 86400));
  snprintf(buf, sizeof(buf), "%d / %d  %d.%d%%", tm.tm_yday + 1, days, year_pm / 10, year_pm % 10);
  prv_row(ctx, y, "YEAR", buf, t, w);
  y += step;
  if (face_settings.opt2) {
    prv_bar(ctx, y + 1, w, year_pm, t);
    int day_pm = (tm.tm_hour * 3600 + tm.tm_min * 60 + tm.tm_sec) * 1000 / 86400;
    int in = face_inset(y + 8, 12);
    face_text(ctx, "DAY", FONT_KEY_GOTHIC_14_BOLD, GRect(in, y + 5, 40, 18), GTextAlignmentLeft, (GColor){.argb = t->dim});
    snprintf(buf, sizeof(buf), "%d.%d%%", day_pm / 10, day_pm % 10);
    face_text(ctx, buf, FONT_KEY_GOTHIC_14_BOLD, GRect(w - 62 - in, y + 5, 62, 18), GTextAlignmentRight, (GColor){.argb = t->fg});
    prv_bar(ctx, y + 22, w, day_pm, t);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 0, .opt2 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
