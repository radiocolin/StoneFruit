// Meridian: an analog dial that is also the next twelve hours, and fills the screen. Clockwise from
// the hour hand, each hour's slice is what it will bring: a tile with the temperature, longer and
// redder the warmer it is, bars for the chance of rain, and an arc where you're busy. Around
// them the numbers are on a light ground by day and a dark one by night, out to the screen's edges.
// The ring around the hub is widest at high tide. The hub has the two complications picked in the
// settings, the minutes' marks lean with the wind, and steps run up inside the minute hand.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define W 200
#define R 100
// The dial's lengths, which are for a radius of R: it's smaller with Quick View.
static int s_r = R;
#define DIAL(x) (((x) * s_r + R / 2) / R)
static GPoint s_c;

#define HUB 27
#define TIDE 29
#define TILE 37        // and 17 to 25 long
#define RAIN 65        // three bars, 4 apart
#define BUSY 78
#define FACE_R 83      // the edge of the black
#define NUMBERS 91

#define HOUR (TRIG_MAX_ANGLE / 12)
#define AHEAD (12 * 3600)

// The colours picked in the settings, in their order there.
typedef struct {
  uint8_t day, night, day_mark, night_mark, rain, busy, tide, steps;
  uint8_t temps[9];  // from the coldest
} Palette;
static const Palette s_palettes[] = {
  // Sky
  {GColorVividCeruleanARGB8, GColorIndigoARGB8, GColorWhiteARGB8, GColorRichBrilliantLavenderARGB8, GColorVividCeruleanARGB8, GColorMagentaARGB8, GColorCyanARGB8, GColorFollyARGB8,
   {GColorLavenderIndigoARGB8, GColorBabyBlueEyesARGB8, GColorElectricBlueARGB8, GColorMediumSpringGreenARGB8, GColorScreaminGreenARGB8, GColorChromeYellowARGB8, GColorOrangeARGB8, GColorFollyARGB8, GColorRedARGB8}},
  // Coral
  {GColorSunsetOrangeARGB8, GColorImperialPurpleARGB8, GColorWhiteARGB8, GColorMelonARGB8, GColorElectricBlueARGB8, GColorChromeYellowARGB8, GColorVividVioletARGB8, GColorVividVioletARGB8,
   {GColorElectricUltramarineARGB8, GColorLavenderIndigoARGB8, GColorBabyBlueEyesARGB8, GColorRichBrilliantLavenderARGB8, GColorMelonARGB8, GColorRajahARGB8, GColorChromeYellowARGB8, GColorOrangeARGB8, GColorRedARGB8}},
  // Lagoon
  {GColorMediumAquamarineARGB8, GColorMidnightGreenARGB8, GColorDarkGreenARGB8, GColorMediumAquamarineARGB8, GColorPictonBlueARGB8, GColorSunsetOrangeARGB8, GColorTiffanyBlueARGB8, GColorSunsetOrangeARGB8,
   {GColorLavenderIndigoARGB8, GColorBabyBlueEyesARGB8, GColorElectricBlueARGB8, GColorMediumAquamarineARGB8, GColorMintGreenARGB8, GColorPastelYellowARGB8, GColorRajahARGB8, GColorOrangeARGB8, GColorRedARGB8}},
  // Arcade
  {GColorFashionMagentaARGB8, GColorDukeBlueARGB8, GColorWhiteARGB8, GColorCyanARGB8, GColorCyanARGB8, GColorYellowARGB8, GColorFashionMagentaARGB8, GColorFashionMagentaARGB8,
   {GColorElectricUltramarineARGB8, GColorVividVioletARGB8, GColorBlueMoonARGB8, GColorCyanARGB8, GColorMediumSpringGreenARGB8, GColorYellowARGB8, GColorChromeYellowARGB8, GColorOrangeARGB8, GColorRedARGB8}},
  // Sunshine
  {GColorYellowARGB8, GColorDukeBlueARGB8, GColorRedARGB8, GColorCyanARGB8, GColorVividCeruleanARGB8, GColorMagentaARGB8, GColorCyanARGB8, GColorFollyARGB8,
   {GColorElectricUltramarineARGB8, GColorLavenderIndigoARGB8, GColorVividCeruleanARGB8, GColorMediumSpringGreenARGB8, GColorSpringBudARGB8, GColorYellowARGB8, GColorChromeYellowARGB8, GColorOrangeARGB8, GColorRedARGB8}},
  // Slate
  {GColorLightGrayARGB8, GColorDarkGrayARGB8, GColorBlackARGB8, GColorLightGrayARGB8, GColorLightGrayARGB8, GColorOrangeARGB8, GColorDarkGrayARGB8, GColorOrangeARGB8,
   {GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8, GColorWhiteARGB8}},
};
static const Palette *s_pal = &s_palettes[0];
#define COLOR(name) ((GColor){.argb = s_pal->name})

enum { LayerTemp, LayerRain, LayerBusy, LayerDaylight, LayerTide, LayerMoon, LayerWind, LayerSteps };
#define SHOWN(layer) (s_options.layers >> (layer) & 1)

#define KEY_OPTIONS 10
#define KEY_BUSY 11
#define KEY_COMPS 12

static struct {
  uint16_t layers;
  uint16_t goal;
} s_options = {0xFF, 10000};

#define BUSY_MAX 24
static struct {
  int32_t start;
  uint8_t count;
  uint8_t spans[BUSY_MAX * 2];  // from and to, in 5 minutes after start
} s_busy;

// Icons: a Cond, one of these, or ICON_BATTERY + the percentage.
#define ICON_CALENDAR 20
#define ICON_MUSIC 21
#define ICON_SUNRISE 22
#define ICON_SUNSET 23
#define ICON_DATE 24  // not an icon: the date, in words
#define ICON_BATTERY 100
static struct {
  time_t updated;
  int16_t icon;
  char text[16];
} s_comps[2];

// MARK: The dial

static int32_t s_hour_angle;

// Where something so many seconds from now is on the dial.
static int32_t prv_angle(int32_t ahead) { return s_hour_angle + (int32_t)((int64_t)ahead * TRIG_MAX_ANGLE / 43200); }

// And how long from now somewhere on the dial is.
static int32_t prv_ahead(int32_t angle) { return (int32_t)((int64_t)((angle - s_hour_angle) & 0xFFFF) * 43200 / TRIG_MAX_ANGLE); }

// Part of a ring, between two distances from the centre.
static void prv_arc(GContext *ctx, int inner, int outer, int32_t from, int32_t to, GColor color) {
  if (to <= from) return;
  graphics_context_set_fill_color(ctx, color);
  while (from >= TRIG_MAX_ANGLE) { from -= TRIG_MAX_ANGLE; to -= TRIG_MAX_ANGLE; }
  GRect box = GRect(s_c.x - outer, s_c.y - outer, 2 * outer + 1, 2 * outer + 1);
  if (to > TRIG_MAX_ANGLE) {
    graphics_fill_radial(ctx, box, GOvalScaleModeFitCircle, outer - inner, 0, to - TRIG_MAX_ANGLE);
    to = TRIG_MAX_ANGLE;
  }
  graphics_fill_radial(ctx, box, GOvalScaleModeFitCircle, outer - inner, from, to);
}

static void prv_disc(GContext *ctx, int r, GColor color) {
  graphics_context_set_fill_color(ctx, color);
  graphics_fill_circle(ctx, s_c, r);
}

static bool prv_night(time_t t) {
  return SHOWN(LayerDaylight) && astro_sun_alt(t, face_lat(), face_lon()) < -0.83;
}

// The ground under the numbers, as far as the screen's corners.
static void prv_ground(GContext *ctx, time_t now, GRect bounds) {
  // All of it as it is at 12 o'clock, then the rest, which has no seam there.
  bool twelve = prv_night(now + prv_ahead(0));
  graphics_context_set_fill_color(ctx, twelve ? COLOR(night) : COLOR(day));
  graphics_fill_rect(ctx, bounds, 0, GCornerNone);
  const int32_t step = TRIG_MAX_ANGLE / 144;
  int32_t from = -1;
  for (int i = 0; i <= 144; i++) {
    // Now is where the twelve hours meet, which needn't be at a step.
    int32_t a = i < 144 ? TRIG_MAX_ANGLE * i / 144 : TRIG_MAX_ANGLE;
    bool other = i < 144 && prv_night(now + prv_ahead(a)) != twelve;
    if (i && s_hour_angle > a - step && s_hour_angle <= a) a = s_hour_angle;
    if (other && from < 0) from = a;
    if (!other && from >= 0) {
      prv_arc(ctx, 0, 170, from, a, twelve ? COLOR(day) : COLOR(night));
      from = -1;
    }
  }
}

static void prv_minutes(GContext *ctx, time_t now) {
  int lean = 0;
  int32_t to = 0;
  if (SHOWN(LayerWind) && face_has_weather()) {
    lean = face_weather.wind_kph / 5;
    if (lean > 5) lean = 5;
    to = DEG_TO_TRIGANGLE((face_weather.wind_dir + 180) % 360);
  }
  int dx = sin_lookup(to) * lean / TRIG_MAX_RATIO, dy = -cos_lookup(to) * lean / TRIG_MAX_RATIO;
  for (int i = 0; i < 60; i++) {
    if (i % 5 == 0) continue;
    int32_t a = TRIG_MAX_ANGLE * i / 60;
    GPoint p = gpoint_from_polar(GRect(s_c.x - DIAL(NUMBERS), s_c.y - DIAL(NUMBERS), 2 * DIAL(NUMBERS) + 1, 2 * DIAL(NUMBERS) + 1), GOvalScaleModeFitCircle, a);
    graphics_context_set_stroke_color(ctx, prv_night(now + prv_ahead(a)) ? COLOR(night_mark) : COLOR(day_mark));
    graphics_context_set_stroke_width(ctx, 2);
    graphics_draw_line(ctx, GPoint(p.x - dx / 2, p.y - dy / 2), GPoint(p.x + dx - dx / 2, p.y + dy - dy / 2));
  }
}

static GPoint prv_at(int r, int32_t angle) {
  return GPoint(s_c.x + (sin_lookup(angle) * r + TRIG_MAX_RATIO / 2) / TRIG_MAX_RATIO,
                s_c.y - (cos_lookup(angle) * r + TRIG_MAX_RATIO / 2) / TRIG_MAX_RATIO);
}

static void prv_middle(GContext *ctx, const char *text, bool large, GPoint p, GColor color) {
  face_text(ctx, text, large ? FONT_KEY_GOTHIC_18_BOLD : FONT_KEY_GOTHIC_14_BOLD,
            large ? GRect(p.x - 20, p.y - 13, 41, 22) : GRect(p.x - 21, p.y - 10, 41, 18), GTextAlignmentCenter, color);
}

static void prv_numbers(GContext *ctx, time_t now) {
  // The moon takes the place of the number at the hour when it's highest in the dark.
  int moon = 0;
  double top = 0;
  for (int h = 1; h < 12 && SHOWN(LayerMoon); h++) {
    time_t t = now + prv_ahead(HOUR * h);
    double alt = astro_sun_alt(t, face_lat(), face_lon()) < -0.83 ? astro_moon_alt(t, face_lat(), face_lon()) : 0;
    if (alt > top) { top = alt; moon = h; }
  }
  for (int h = 0; h < 12; h++) {
    time_t t = now + prv_ahead(HOUR * h);
    struct tm tm = *localtime(&t);
    char text[4];
    // In 24 hours, the ones ahead.
    snprintf(text, sizeof(text), "%d", face_24h() ? (h + (tm.tm_hour >= 12 ? 12 : 0)) : h ? h : 12);
    GPoint p = prv_at(DIAL(NUMBERS), HOUR * h);
    // Two digits at the sides, a little in from the screen's edge.
    if (h % 6 == 3 && text[1]) p.x += h == 3 ? -2 : 2;
    if (moon && h == moon) {
      double phase = astro_moon_phase(now);
      // All but full is full, at this size.
      if (phase > 0.44 && phase < 0.56) phase = 0.5;
      face_draw_moon(ctx, p, 7, phase, GColorWhite, GColorCobaltBlue, face_lat() < 0);
      continue;
    }
    bool night = prv_night(t);
    // Around it, its own ground, where day and night meet in the middle of it.
    for (int i = 0; i < 4; i++) {
      GPoint q = GPoint(p.x + (i & 1 ? 1 : -1), p.y + (i & 2 ? 1 : -1));
      prv_middle(ctx, text, true, q, night ? COLOR(night) : COLOR(day));
    }
    prv_middle(ctx, text, true, p, night ? GColorWhite : GColorBlack);
  }
}

static GColor prv_temp_color(int16_t temp) {
  int c = face_celsius(temp);
  static const int8_t below[] = {-10, 0, 7, 13, 19, 24, 28, 33};
  int i = 0;
  while (i < 8 && c >= below[i]) i++;
  return COLOR(temps[i]);
}

// About twelve hours from one high tide to the next is once around the dial: a disc off its centre,
// widest where the water is highest.
static void prv_tide(GContext *ctx, time_t now) {
  int high = -100000, low = 100000;
  int32_t when = 0;
  // Without the phone's sea levels, as inland, a guess from the moon.
  int cm;
  bool known = face_tide_at(now, &cm);
  for (int32_t at = 0; at < AHEAD; at += 600) {
    if (!known) cm = face_tide_guess(now + at);
    else if (!face_tide_at(now + at, &cm)) break;
    if (cm > high) { high = cm; when = at; }
    if (cm < low) low = cm;
  }
  // Under 20 cm there's no tide to speak of.
  int off = high - low < 20 ? 0 : 4;
  GPoint p = prv_at(off, prv_angle(when));
  graphics_context_set_fill_color(ctx, COLOR(tide));
  graphics_fill_circle(ctx, p, DIAL(TIDE) + 3);
}

static void prv_hours(GContext *ctx, time_t now) {
  if (!face_has_weather() || !face_weather.hourly_start) return;
  int lo = 127, hi = -128;
  for (int i = 0; i < FACE_HOURS; i++) {
    if (face_weather.hourly_temp[i] < lo) lo = face_weather.hourly_temp[i];
    if (face_weather.hourly_temp[i] > hi) hi = face_weather.hourly_temp[i];
  }
  int range = hi - lo < 8 ? 8 : hi - lo;
  time_t hour = now / 3600 * 3600;
  for (int h = 0; h < 12; h++) {
    int i = (hour + h * 3600 - face_weather.hourly_start) / 3600;
    if (i < 0 || i >= FACE_HOURS) continue;
    int32_t from = prv_angle(hour + h * 3600 - now), to = from + HOUR;
    if (from < 0) { from += TRIG_MAX_ANGLE; to += TRIG_MAX_ANGLE; }
    int temp = face_weather.hourly_temp[i], chance = face_weather.hourly_precip[i];
    // A gap between one hour and the next.
    int32_t gap = TRIG_MAX_ANGLE / 260;
    if (SHOWN(LayerTemp)) {
      prv_arc(ctx, DIAL(TILE), DIAL(TILE + 17) + (temp - lo) * DIAL(8) / range, from + gap, to - gap, prv_temp_color(temp));
      char text[6];
      snprintf(text, sizeof(text), "%d", temp);
      prv_middle(ctx, text, false, prv_at(DIAL(TILE + 9), from + HOUR / 2), gcolor_legible_over(prv_temp_color(temp)));
    }
    if (SHOWN(LayerRain)) {
      int bars = chance >= 70 ? 3 : chance >= 40 ? 2 : chance >= 15 ? 1 : 0;
      for (int b = 0; b < bars; b++) prv_arc(ctx, DIAL(RAIN + 4 * b), DIAL(RAIN + 4 * b) + 3, from + gap, to - gap, COLOR(rain));
    }
  }
}

static void prv_busy(GContext *ctx, time_t now) {
  for (int i = 0; i < s_busy.count; i++) {
    int32_t from = s_busy.start + s_busy.spans[2 * i] * 300 - now, to = s_busy.start + s_busy.spans[2 * i + 1] * 300 - now;
    if (from < 0) from = 0;
    if (to > AHEAD) to = AHEAD;
    if (to > from) prv_arc(ctx, DIAL(BUSY), DIAL(BUSY) + 4, prv_angle(from), prv_angle(to), COLOR(busy));
  }
}

static void prv_line(GContext *ctx, int32_t angle, int from, int to, int width, GColor color) {
  graphics_context_set_stroke_color(ctx, color);
  graphics_context_set_stroke_width(ctx, width);
  graphics_draw_line(ctx, prv_at(from, angle), prv_at(to, angle));
}

static void prv_hand(GContext *ctx, int32_t angle, int to, int width) {
  prv_line(ctx, angle, DIAL(HUB) - 6, to, width + 4, GColorBlack);
  prv_line(ctx, angle, DIAL(HUB) - 6, to, width, GColorWhite);
}

// MARK: The hub

static void prv_icon(GContext *ctx, GPoint p, int icon, int size) {
  graphics_context_set_stroke_width(ctx, 1);
  if (icon >= ICON_BATTERY) {
    int level = icon - ICON_BATTERY;
    graphics_context_set_fill_color(ctx, GColorLightGray);
    graphics_fill_rect(ctx, GRect(p.x - 8, p.y - 4, 15, 8), 1, GCornersAll);
    graphics_fill_rect(ctx, GRect(p.x + 7, p.y - 2, 2, 4), 0, GCornerNone);
    graphics_context_set_fill_color(ctx, GColorBlack);
    graphics_fill_rect(ctx, GRect(p.x - 7, p.y - 3, 13, 6), 0, GCornerNone);
    graphics_context_set_fill_color(ctx, level <= 20 ? GColorRed : GColorGreen);
    graphics_fill_rect(ctx, GRect(p.x - 6, p.y - 2, (level * 11 + 50) / 100, 4), 0, GCornerNone);
  } else if (icon == ICON_CALENDAR) {
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_rect(ctx, GRect(p.x - 5, p.y - 5, 11, 10), 1, GCornersAll);
    graphics_context_set_fill_color(ctx, GColorRed);
    graphics_fill_rect(ctx, GRect(p.x - 5, p.y - 5, 11, 3), 1, GCornersTop);
  } else if (icon == ICON_MUSIC) {
    graphics_context_set_fill_color(ctx, GColorShockingPink);
    graphics_fill_circle(ctx, GPoint(p.x - 2, p.y + 3), 2);
    graphics_fill_rect(ctx, GRect(p.x, p.y - 5, 1, 9), 0, GCornerNone);
    graphics_fill_rect(ctx, GRect(p.x, p.y - 5, 5, 2), 0, GCornerNone);
  } else if (icon == ICON_SUNRISE || icon == ICON_SUNSET) {
    // Half a sun on the horizon, and an arrow the way it's going.
    graphics_context_set_fill_color(ctx, GColorChromeYellow);
    for (int i = 0; i < 3; i++) {
      static const int8_t sun[] = {2, 4, 5};
      graphics_fill_rect(ctx, GRect(p.x - sun[i], p.y - 1 + i, 2 * sun[i] + 1, 1), 0, GCornerNone);
    }
    graphics_fill_rect(ctx, GRect(p.x - 9, p.y + 3, 19, 2), 0, GCornerNone);
    graphics_context_set_fill_color(ctx, GColorWhite);
    for (int i = 0; i < 3; i++) {
      int w = icon == ICON_SUNRISE ? i : 2 - i;
      graphics_fill_rect(ctx, GRect(p.x - w, p.y - 5 + i, 2 * w + 1, 1), 0, GCornerNone);
    }
  } else if (icon) {
    GColor color = icon == CondRain || icon == CondDrizzle ? GColorPictonBlue : GColorWhite;
    face_draw_cond(ctx, p, size, icon, color);
  }
}

static void prv_comp(GContext *ctx, int i, time_t now, int y) {
  char text[16];
  int icon = s_comps[i].icon;
  if (icon == ICON_DATE) {
    struct tm tm = *localtime(&now);
    char day[8];
    strftime(day, sizeof(day), "%a", &tm);
    snprintf(text, sizeof(text), "%s %d", day, tm.tm_mday);
    icon = 0;
  } else {
    // Old news is no news.
    if (!s_comps[i].updated || now - s_comps[i].updated > 2 * 3600) return;
    strcpy(text, s_comps[i].text);
  }
  const char *font = FONT_KEY_GOTHIC_14_BOLD;
  int room = 2 * DIAL(HUB) - 10, w = text[0] ? face_text_width(text, font) + 1 : 0;
  // The words come first.
  int space = icon == ICON_SUNRISE || icon == ICON_SUNSET ? 20 : 18;
  if (icon && w + space > room && w) icon = 0;
  if (w > room) w = room;
  int x = s_c.x - (w + (icon ? w ? space : 16 : 0)) / 2;
  if (icon) { prv_icon(ctx, GPoint(x + 8, y), icon, 16); x += space; }
  if (w) face_text(ctx, text, font, GRect(x, y - 10, w + 2, 18), GTextAlignmentLeft, GColorWhite);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  int visible = face_visible_height(layer);
  s_r = visible < 2 * R ? visible / 2 : R;
  s_c = GPoint(W / 2, visible / 2);
  s_pal = &s_palettes[face_settings.theme % ARRAY_LENGTH(s_palettes)];
  s_hour_angle = TRIG_MAX_ANGLE * ((tm.tm_hour % 12) * 60 + tm.tm_min) / 720;
  int32_t minute = TRIG_MAX_ANGLE * tm.tm_min / 60;

  prv_ground(ctx, now, b);
  prv_disc(ctx, DIAL(FACE_R), GColorBlack);
  prv_minutes(ctx, now);
  prv_numbers(ctx, now);
  if (SHOWN(LayerTide)) prv_tide(ctx, now);
  prv_hours(ctx, now);
  if (SHOWN(LayerBusy)) prv_busy(ctx, now);

  prv_hand(ctx, s_hour_angle, DIAL(58), 9);
  prv_hand(ctx, minute, DIAL(93), 7);
  if (SHOWN(LayerSteps)) {
    int steps = (int)health_service_sum_today(HealthMetricStepCount);
    if (steps > s_options.goal) steps = s_options.goal;
    int from = DIAL(HUB) + 2;
    if (steps > 0) prv_line(ctx, minute, from, from + (int)((int64_t)steps * (DIAL(93) - from) / s_options.goal), 3, COLOR(steps));
  }
  prv_disc(ctx, DIAL(HUB), GColorWhite);
  prv_disc(ctx, DIAL(HUB) - 2, GColorBlack);
  prv_comp(ctx, 0, now, s_c.y - 8);
  prv_comp(ctx, 1, now, s_c.y + 9);
}

// MARK: From the phone

static void prv_inbox(DictionaryIterator *it) {
  int32_t v;
  bool options = false;
  if (face_message_int(it, MESSAGE_KEY_Layers, &v)) { s_options.layers = v; options = true; }
  if (face_message_int(it, MESSAGE_KEY_StepGoal, &v) && v > 0) { s_options.goal = v; options = true; }
  if (options) persist_write_data(KEY_OPTIONS, &s_options, sizeof(s_options));

  if (face_message_int(it, MESSAGE_KEY_BusyStart, &v)) {
    Tuple *t = dict_find(it, MESSAGE_KEY_Busy);
    s_busy.start = v;
    s_busy.count = 0;
    if (t && t->type == TUPLE_BYTE_ARRAY) {
      int n = t->length / 2 < BUSY_MAX ? t->length / 2 : BUSY_MAX;
      memcpy(s_busy.spans, t->value->data, n * 2);
      s_busy.count = n;
    }
    persist_write_data(KEY_BUSY, &s_busy, sizeof(s_busy));
  }

  if (face_message_int(it, MESSAGE_KEY_CompSlot, &v) && v >= 0 && v < 2) {
    int slot = v;
    Tuple *t = dict_find(it, MESSAGE_KEY_CompText);
    s_comps[slot].text[0] = 0;
    if (t && t->type == TUPLE_CSTRING) {
      strncpy(s_comps[slot].text, t->value->cstring, sizeof(s_comps[slot].text) - 1);
      s_comps[slot].text[sizeof(s_comps[slot].text) - 1] = 0;
    }
    s_comps[slot].icon = face_message_int(it, MESSAGE_KEY_CompIcon, &v) ? v : 0;
    s_comps[slot].updated = time(NULL);
    persist_write_data(KEY_COMPS, s_comps, sizeof(s_comps));
  }
}

int main(void) {
  if (persist_exists(KEY_OPTIONS)) persist_read_data(KEY_OPTIONS, &s_options, sizeof(s_options));
  if (persist_exists(KEY_BUSY)) persist_read_data(KEY_BUSY, &s_busy, sizeof(s_busy));
  if (persist_exists(KEY_COMPS)) persist_read_data(KEY_COMPS, s_comps, sizeof(s_comps));
  static const FaceSpec spec = {
    .defaults = {.show_weather = 1},
    .draw = prv_draw,
    .inbox = prv_inbox,
  };
  face_main(&spec);
}
