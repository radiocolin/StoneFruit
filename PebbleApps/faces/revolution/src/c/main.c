// Révolution: the time and date as the French Republic kept them from 1793:
// ten hours a day, a hundred minutes an hour, and a year of twelve months of
// thirty days that begins on the day of the autumn equinox in Paris.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
#define CY 74
#define R 62

static const char *s_months[] = {"Vendémiaire", "Brumaire", "Frimaire", "Nivôse", "Pluviôse", "Ventôse",
                                 "Germinal", "Floréal", "Prairial", "Messidor", "Thermidor", "Fructidor"};
static const char *s_days[] = {"Primidi", "Duodi", "Tridi", "Quartidi", "Quintidi",
                               "Sextidi", "Septidi", "Octidi", "Nonidi", "Décadi"};
static const char *s_festivals[] = {"Jour de la Vertu", "Jour du Génie", "Jour du Travail",
                                    "Jour de l'Opinion", "Jour des Récompenses", "Jour de la Révolution"};
static const char *s_seasons[] = {"Automne", "Hiver", "Printemps", "Été"};

static AppTimer *s_timer;

// Days from 1970-01-01 to a date (proleptic Gregorian).
static int32_t prv_days(int y, int m, int d) {
  y -= m <= 2;
  int32_t era = (y >= 0 ? y : y - 399) / 400;
  int yoe = y - era * 400;
  int doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  int doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + doe - 719468;
}

// The day (days since 1970, Paris time) of the autumn equinox in a year.
static int32_t prv_equinox(int year) {
  time_t start = (time_t)prv_days(year, 9, 18) * 86400;
  double ahead = astro_days_until_sun_lon(astro_days(start), 180);
  time_t eq = start + (time_t)(ahead * 86400);
  // Paris Observatory's meridian: 9 minutes 21 seconds east of Greenwich.
  return (eq + 561) / 86400;
}

typedef struct {
  int year, month, day;  // month 12: the extra days
} Republican;

static Republican prv_date(const struct tm *t) {
  int year = t->tm_year + 1900;
  int32_t today = prv_days(year, t->tm_mon + 1, t->tm_mday);
  int32_t start = prv_equinox(year);
  int ry = year - 1791;
  if (today < start) {
    start = prv_equinox(year - 1);
    ry--;
  }
  int n = today - start;
  return (Republican){.year = ry, .month = n / 30, .day = n % 30};
}

static void prv_roman(char *buf, size_t size, int n) {
  static const int values[] = {1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1};
  static const char *digits[] = {"M", "CM", "D", "CD", "C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"};
  buf[0] = 0;
  for (int i = 0; i < 13; i++) {
    while (n >= values[i]) {
      strncat(buf, digits[i], size - strlen(buf) - 1);
      n -= values[i];
    }
  }
}

// Decimal seconds since midnight: 100,000 a day.
static int32_t prv_decimal(time_t now, const struct tm *t) {
  int32_t s = t->tm_hour * 3600 + t->tm_min * 60 + t->tm_sec;
  return (int32_t)((int64_t)s * 100000 / 86400);
}

static void prv_wake(void *data) {
  s_timer = NULL;
  Layer *layer = face_layer();
  if (layer) layer_mark_dirty(layer);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  bool night = face_settings.theme == 1;
  GColor bg = night ? GColorBlack : GColorWhite;
  GColor fg = night ? GColorWhite : GColorBlack;
  GColor blue = night ? GColorVividCerulean : GColorDukeBlue;
  GColor red = night ? GColorSunsetOrange : GColorRed;
  GColor dim = night ? GColorLightGray : GColorDarkGray;
  graphics_context_set_fill_color(ctx, bg);
  graphics_fill_rect(ctx, b, 0, GCornerNone);
  // The tricolour, along the top, between the screen's rounded corners.
  GRect flag = face_row(0, 4);
  int third = flag.size.w / 3;
  graphics_context_set_fill_color(ctx, blue);
  graphics_fill_rect(ctx, GRect(flag.origin.x, 0, third, 4), 0, GCornerNone);
  graphics_context_set_fill_color(ctx, red);
  graphics_fill_rect(ctx, GRect(flag.origin.x + 2 * third, 0, third, 4), 0, GCornerNone);
  if (night) {
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_rect(ctx, GRect(flag.origin.x + third, 0, third, 4), 0, GCornerNone);
  }

  int32_t dec = prv_decimal(now, &tm);
  int dh = dec / 10000, dm = (dec / 100) % 100;
  GPoint c = GPoint(CX, CY);

  // The dial: ten hours, a hundred minutes.
  graphics_context_set_stroke_color(ctx, dim);
  graphics_draw_circle(ctx, c, R);
  for (int m = 0; m < 100; m++) {
    int len = m % 10 == 0 ? 7 : (m % 5 == 0 ? 4 : 2);
    graphics_context_set_stroke_color(ctx, m % 10 == 0 ? fg : dim);
    graphics_draw_line(ctx, face_polar(c, R - len, m * 3.6), face_polar(c, R, m * 3.6));
  }
  for (int h = 0; h < 10; h++) {
    char n[3];
    snprintf(n, sizeof(n), "%d", h == 0 ? 10 : h);
    GPoint p = face_polar(c, R - 17, h * 36);
    face_text(ctx, n, FONT_KEY_GOTHIC_18_BOLD, GRect(p.x - 12, p.y - 12, 24, 20), GTextAlignmentCenter, h == 0 ? red : fg);
  }
  // The hands.
  double hour_deg = dec * 360.0 / 100000, min_deg = (dec % 10000) * 360.0 / 10000;
  graphics_context_set_stroke_color(ctx, blue);
  graphics_context_set_stroke_width(ctx, 5);
  graphics_draw_line(ctx, c, face_polar(c, R - 30, hour_deg));
  graphics_context_set_stroke_color(ctx, red);
  graphics_context_set_stroke_width(ctx, 3);
  graphics_draw_line(ctx, c, face_polar(c, R - 8, min_deg));
  graphics_context_set_stroke_width(ctx, 1);
  graphics_context_set_fill_color(ctx, fg);
  graphics_fill_circle(ctx, c, 4);

  // The date of the Republic.
  Republican r = prv_date(&tm);
  char buf[48], roman[16];
  int y = CY + R + 6;
  if (face_settings.show_date) {
    if (r.month < 12) {
      snprintf(buf, sizeof(buf), "%s %d %s", s_days[r.day % 10], r.day + 1, s_months[r.month]);
    } else {
      snprintf(buf, sizeof(buf), "%s", s_festivals[r.day % 6]);
    }
    face_text(ctx, buf, FONT_KEY_GOTHIC_24_BOLD, face_row(y, 28), GTextAlignmentCenter, fg);
    prv_roman(roman, sizeof(roman), r.year);
    snprintf(buf, sizeof(buf), "%s de l'an %s", r.month < 12 ? s_seasons[r.month / 3] : "Sansculottides", roman);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18, face_row(y + 25, 22), GTextAlignmentCenter, dim);
  }

  // Decimal time in figures, then the ordinary time and the weather.
  snprintf(buf, sizeof(buf), "%d h %02d", dh, dm);
  // Inside the screen's rounded bottom corners.
  int by = b.size.h - 32;
  int in = face_inset(by + 4, 18);
  face_text(ctx, buf, FONT_KEY_GOTHIC_24_BOLD, GRect(in, by - 2, 90, 28), GTextAlignmentLeft, blue);
  buf[0] = 0;
  if (face_settings.opt1) face_time(buf, sizeof(buf), &tm);
  if (face_has_weather()) {
    char t[12];
    snprintf(t, sizeof(t), "%s%d°", buf[0] ? "  " : "", face_weather.temp);
    strncat(buf, t, sizeof(buf) - strlen(buf) - 1);
  }
  face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(w - 104 - in, by + 2, 104, 22), GTextAlignmentRight, dim);

  // Wake at the next decimal minute (86.4 seconds).
  if (!s_timer) {
    int32_t ms = (int32_t)(100 - dec % 100) * 864;
    s_timer = app_timer_register(ms + 50, prv_wake, NULL);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
