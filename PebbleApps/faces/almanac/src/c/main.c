// Almanac: the time, told. "It's almost twenty past ten on a cold, rainy
// Tuesday night. The sun rises in 8 hours. The moon is a waxing gibbous, 78%
// lit. 13 days until the winter solstice."
#include <pebble.h>
#include "astro.h"
#include "face.h"
#include "health.h"

// Clear of the Apple Watch's rounded corners at the top and bottom.
#define MARGIN (FACE_CORNER ? 22 : 12)

static const char *s_numbers[] = {"twelve", "one", "two", "three", "four", "five", "six",
                                  "seven", "eight", "nine", "ten", "eleven"};

static void prv_time_words(char *buf, size_t n, const struct tm *t, bool exact) {
  if (exact) {
    char clock[8];
    face_time(clock, sizeof(clock), t);
    snprintf(buf, n, "It's %s", clock);
    return;
  }
  int m = t->tm_min, h = t->tm_hour;
  int nearest = (m + 2) / 5 * 5;
  const char *hedge = m % 5 == 0 ? "" : (m % 5 <= 2 ? "just after " : "almost ");
  if (nearest > 30) h++;
  h %= 24;
  const char *hour = h == 0 ? "midnight" : h == 12 ? "noon" : s_numbers[h % 12];
  static const char *past[] = {"", "five past", "ten past", "quarter past", "twenty past",
                               "twenty-five past", "half past", "twenty-five to", "twenty to",
                               "quarter to", "ten to", "five to", ""};
  int k = nearest / 5;
  if (k == 0 || k == 12) {
    snprintf(buf, n, "It's %s%s%s", hedge, hour, (h == 0 || h == 12) ? "" : " o'clock");
  } else {
    snprintf(buf, n, "It's %s%s %s", hedge, past[k], hour);
  }
}

static const char *prv_feel(int c) {
  if (c < -10) return "bitter";
  if (c < 0) return "freezing";
  if (c < 8) return "cold";
  if (c < 14) return "chilly";
  if (c < 19) return "cool";
  if (c < 24) return "mild";
  if (c < 29) return "warm";
  if (c < 34) return "hot";
  return "sweltering";
}

static const char *prv_sky(uint8_t cond, bool night) {
  switch (cond) {
    case CondClear: return night ? "clear" : "bright";
    case CondPartly: return "fair";
    case CondCloudy: return "grey";
    case CondFog: return "foggy";
    case CondDrizzle: return "drizzly";
    case CondRain: return "rainy";
    case CondStorm: return "stormy";
    case CondSnow: return "snowy";
    default: return "";
  }
}

static const char *prv_part(int h) {
  if (h < 5) return "night";
  if (h < 12) return "morning";
  if (h < 17) return "afternoon";
  if (h < 21) return "evening";
  return "night";
}

static void prv_hours(char *buf, size_t n, int32_t s) {
  if (s < 0) s = -s;
  int h = (s + 1800) / 3600;
  if (s < 3600) snprintf(buf, n, "%d minutes", (int)(s / 60));
  else snprintf(buf, n, "%d hour%s", h, h == 1 ? "" : "s");
}

// Draws text at y, if it fits above `bottom`; returns the y below it.
static int prv_para(GContext *ctx, const char *text, const char *font, int y, int bottom, GRect b,
                    GColor color) {
  GFont f = fonts_get_system_font(font);
  GRect box = GRect(MARGIN, y, b.size.w - 2 * MARGIN, bottom - y);
  GSize size = graphics_text_layout_get_content_size(text, f, GRect(0, 0, box.size.w, 400),
                                                     GTextOverflowModeWordWrap, GTextAlignmentLeft);
  if (y + size.h > bottom) return -1;
  graphics_context_set_text_color(ctx, color);
  graphics_draw_text(ctx, text, f, box, GTextOverflowModeWordWrap, GTextAlignmentLeft, NULL);
  return y + size.h + 4;
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  bool night_theme = face_settings.theme == 1;
  GColor bg = night_theme ? GColorBlack : GColorWhite;
  GColor fg = night_theme ? GColorWhite : GColorBlack;
  GColor accent = night_theme ? GColorRajah : GColorDarkCandyAppleRed;
  GColor dim = night_theme ? GColorLightGray : GColorDarkGray;
  graphics_context_set_fill_color(ctx, bg);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  face_draw_status(ctx, 5, dim, accent);

  double lat = face_lat(), lon = face_lon();
  char a[48], p[96], s[160], tmp[32];
  prv_time_words(a, sizeof(a), &tm, face_settings.opt3);

  // On what kind of day.
  char day[12];
  strftime(day, sizeof(day), "%A", &tm);
  const char *part = prv_part(tm.tm_hour);
  if (face_has_weather()) {
    const char *sky = prv_sky(face_weather.cond, part[0] == 'n' || part[0] == 'e');
    snprintf(p, sizeof(p), "on a %s%s%s %s %s", prv_feel(face_weather.temp_c), sky[0] ? ", " : "", sky, day, part);
  } else {
    snprintf(p, sizeof(p), "on %s %s", day, part);
  }
  if (face_settings.show_date) {
    char m[12];
    strftime(m, sizeof(m), "%B", &tm);
    int d = tm.tm_mday;
    const char *th = (d % 10 == 1 && d != 11) ? "st" : (d % 10 == 2 && d != 12) ? "nd" : (d % 10 == 3 && d != 13) ? "rd" : "th";
    snprintf(tmp, sizeof(tmp), ", the %d%s of %s", d, th, m);
    strncat(p, tmp, sizeof(p) - strlen(p) - 1);
  }
  strncat(p, ".", sizeof(p) - strlen(p) - 1);

  // The sun.
  // Today's and tomorrow's, worked out when the day or the place changes.
  static time_t day_start, rise, set, rise2, set2;
  static double day_lat, day_lon;
  time_t start = face_midnight(now);
  if (start != day_start || lat != day_lat || lon != day_lon) {
    day_start = start;
    day_lat = lat;
    day_lon = lon;
    astro_rise_set(AstroBodySun, start, lat, lon, -0.833, &rise, &set);
    astro_rise_set(AstroBodySun, start + 86400, lat, lon, -0.833, &rise2, &set2);
  }
  char hours[24];
  if (rise && now < rise) {
    prv_hours(hours, sizeof(hours), rise - now);
    snprintf(s, sizeof(s), "The sun rises in %s.", hours);
  } else if (set && now < set) {
    prv_hours(hours, sizeof(hours), set - now);
    snprintf(s, sizeof(s), "The sun sets in %s.", hours);
  } else if (rise2) {
    prv_hours(hours, sizeof(hours), rise2 - now);
    snprintf(s, sizeof(s), "The sun rises in %s.", hours);
  } else {
    snprintf(s, sizeof(s), "The sun won't rise today.");
  }
  // The moon.
  if (face_settings.opt1) {
    double phase = astro_moon_phase(now);
    const char *name = astro_phase_name(phase);
    int lit = (int)(astro_moon_lit(now) * 100 + 0.5);
    char moon[64];
    char lower[24];
    strncpy(lower, name, sizeof(lower));
    lower[sizeof(lower) - 1] = 0;
    for (char *c = lower; *c; c++) if (*c >= 'A' && *c <= 'Z') *c += 32;
    if (phase < 0.02 || phase > 0.98) snprintf(moon, sizeof(moon), " The moon is new.");
    else if (phase > 0.48 && phase < 0.52) snprintf(moon, sizeof(moon), " The moon is full.");
    else if (strcmp(lower + strlen(lower) - 7, "quarter") == 0) snprintf(moon, sizeof(moon), " The moon is at %s, %d%% lit.", lower, lit);
    else snprintf(moon, sizeof(moon), " The moon is a %s, %d%% lit.", lower, lit);
    strncat(s, moon, sizeof(s) - strlen(s) - 1);
  }
  // The season.
  char season[64] = "";
  if (face_settings.opt2) {
    double d = astro_days(now);
    double sun = astro_sun(d).lon;
    int next = ((int)(sun / 90) + 1) % 4;
    static const char *north[] = {"spring equinox", "summer solstice", "autumn equinox", "winter solstice"};
    int name = lat < 0 ? (next + 2) % 4 : next;
    int days = (int)(astro_days_until_sun_lon(d, next * 90) + 0.5);
    if (days == 0) snprintf(season, sizeof(season), "Today is the %s.", north[name]);
    else snprintf(season, sizeof(season), "%d day%s until the %s.", days, days == 1 ? "" : "s", north[name]);
  }

  int visible = face_visible_height(layer);
  int bottom = visible < b.size.h ? visible - 4 : b.size.h - 14;
  int y = 12;
  y = prv_para(ctx, a, FONT_KEY_GOTHIC_28_BOLD, y, bottom, b, accent);
  if (y > 0) y = prv_para(ctx, p, FONT_KEY_GOTHIC_24_BOLD, y - 4, bottom, b, fg);
  if (y > 0) {
    graphics_context_set_stroke_color(ctx, dim);
    graphics_draw_line(ctx, GPoint(MARGIN, y + 1), GPoint(MARGIN + 30, y + 1));
    y += 4;
    int y2 = prv_para(ctx, s, FONT_KEY_GOTHIC_18, y, bottom, b, dim);
    if (y2 < 0) {
      // Too long: the sun alone.
      for (char *c = s; *c; c++) {
        if (*c == '.') { c[1] = 0; break; }
      }
      y2 = prv_para(ctx, s, FONT_KEY_GOTHIC_18, y, bottom, b, dim);
    }
    // Steps and heart rate, which are off unless asked for, before the season.
    char body[96];
    face_health_words(body, sizeof(body));
    if (y2 > 0 && body[0]) {
      int y3 = prv_para(ctx, body, FONT_KEY_GOTHIC_18, y2 - 4, bottom, b, dim);
      if (y3 > 0) y2 = y3;
    }
    if (y2 > 0 && season[0]) prv_para(ctx, season, FONT_KEY_GOTHIC_18, y2 - 4, bottom, b, dim);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 0, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1, .opt3 = 0},
    .draw = prv_draw,
  };
  face_main(&spec);
}
