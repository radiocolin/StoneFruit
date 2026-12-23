// Meridian: an analog dial the shape of the screen that is also the next twelve hours. The hour hand is now, and going
// clockwise from it each place inside the minutes is what that hour will bring: a dim teal band
// swells with the tide, a block of blue for each hour is its chance of rain, grey arcs are when
// you're busy, and the hours' dots have the colour of the temperature and shrink at night. The
// minute hand's own ring has only the minutes.
// The hub is tonight's moon, the dots trail tails in the wind, and steps run up inside the minute
// hand. The time comes first: only the hands are large and white, and the rest is dimmer or smaller.
// In the middle, the two complications picked in its settings.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
#define CY 114
// The dial is a rectangle with round corners, inside the sides the watch shows. Bands follow its
// edge, so where they are is given as in a round dial of radius R: R is the edge, less is inside.
#define HALF_W 95
#define HALF_H 111
#define CORNER 62
#define R 84
#define PX 256  // lengths are in 256ths of a pixel
#define PXF(x) ((int)((x) * PX))

#define TICKS 60
#define TIDE_STEPS 120
// How much of the dial is ahead: the gap behind the hour hand is where the twelve hours end.
#define AHEAD (11 * 3600 + 1800)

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

// MARK: Drawing, straight into the frame buffer: finer than whole pixels, so ticks and hands
// are even at every angle.

static GBitmap *s_fb;
static GPoint s_c;
static int s_half_h = HALF_H;

static int prv_clamp(int v) { return v < 0 ? 0 : v > PX ? PX : v; }

static void prv_blend(GBitmapDataRowInfo *row, int x, uint8_t color, int cover) {
  if (cover <= 0 || x < row->min_x || x > row->max_x) return;
  uint8_t under = row->data[x], out = 0xC0;
  for (int shift = 0; shift < 6; shift += 2) {
    int a = under >> shift & 3, b = color >> shift & 3;
    out |= ((a * (PX - cover) + b * cover + PX / 2) / PX) << shift;
  }
  row->data[x] = out;
}

static int prv_sqrt(uint32_t v) {
  uint32_t r = 0, bit = 1u << 30;
  while (bit > v) bit >>= 2;
  for (; bit; bit >>= 2) {
    if (v >= r + bit) { v -= r + bit; r = (r >> 1) + bit; }
    else r >>= 1;
  }
  return (int)r;
}

// A bar from `from` to `to` along an angle, starting at an offset from the centre.
static void prv_bar(int ox, int oy, int32_t angle, int from, int to, int half, bool round, uint8_t color) {
  int s = sin_lookup(angle) / 4, c = cos_lookup(angle) / 4;
  int x0 = ox + s * (from / 4) / 4096, y0 = oy - c * (from / 4) / 4096;
  int x1 = ox + s * (to / 4) / 4096, y1 = oy - c * (to / 4) / 4096;
  int pad = half + 2 * PX;
  int left = ((x0 < x1 ? x0 : x1) - pad) / PX, right = ((x0 > x1 ? x0 : x1) + pad) / PX;
  int top = ((y0 < y1 ? y0 : y1) - pad) / PX, bottom = ((y0 > y1 ? y0 : y1) + pad) / PX;
  int height = gbitmap_get_bounds(s_fb).size.h;
  for (int y = top; y <= bottom; y++) {
    if (s_c.y + y < 0 || s_c.y + y >= height) continue;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(s_fb, s_c.y + y);
    for (int x = left; x <= right; x++) {
      int dx = x * PX - ox, dy = y * PX - oy;
      int along = (dx * s - dy * c) / 16384, across = (dx * c + dy * s) / 16384;
      if (across < 0) across = -across;
      if (across > half + PX) continue;
      int cover;
      if (round) {
        int past = along < from ? from - along : along > to ? along - to : 0;
        if (past > half + PX) continue;
        int d = past ? prv_sqrt((uint32_t)(past * past + across * across)) : across;
        cover = prv_clamp(half - d + PX / 2);
      } else {
        int end = along - from < to - along ? along - from : to - along;
        // Thinner than a pixel, a line is fainter rather than narrower.
        int side = prv_clamp(half - across + PX / 2);
        if (side > 2 * half) side = 2 * half;
        cover = side * prv_clamp(end + PX / 2) / PX;
      }
      prv_blend(&row, s_c.x + x, color, cover);
    }
  }
}

static void prv_disc(int radius, uint8_t color) { prv_bar(0, 0, 0, 0, 0, radius, true, color); }

// Where a point is between the middle and the edge of the dial, as a radius.
static int prv_radius(int x, int y) {
  int qx = abs(x) - PXF(HALF_W - CORNER), qy = abs(y) - (s_half_h - CORNER) * PX;
  int d = qx > 0 && qy > 0 ? prv_sqrt((uint32_t)(qx * qx + qy * qy)) : qx > qy ? qx : qy;
  return d - PXF(CORNER) + PXF(R);
}

// How far from the centre a radius is at an angle.
static int prv_reach(int32_t angle, int radius) {
  int s = sin_lookup(angle) / 4, c = cos_lookup(angle) / 4;
  int from = 0, to = PXF(HALF_W + HALF_H);
  while (to - from > 4) {
    int middle = (from + to) / 2;
    if (prv_radius(s * (middle / 4) / 4096, c * (middle / 4) / 4096) < radius) from = middle;
    else to = middle;
  }
  return from;
}

// Calls for each pixel between two radii, with its own, its distance from the centre and its angle.
typedef void (*RingPixel)(GBitmapDataRowInfo *row, int x, int r, int dist, int32_t angle);
static void prv_ring(int inner, int outer, RingPixel pixel) {
  int height = gbitmap_get_bounds(s_fb).size.h;
  for (int y = -s_half_h; y <= s_half_h; y++) {
    if (s_c.y + y < 0 || s_c.y + y >= height) continue;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(s_fb, s_c.y + y);
    for (int x = -HALF_W; x <= HALF_W; x++) {
      int r = prv_radius(x * PX, y * PX);
      if (r < inner * PX || r > outer * PX) continue;
      pixel(&row, s_c.x + x, r, prv_sqrt((uint32_t)(x * x + y * y) << 16), atan2_lookup(x * 64, -y * 64) & 0xFFFF);
    }
  }
}

// MARK: The dial

static int32_t s_hour_angle;

// Where something so many seconds from now is on the dial.
static int32_t prv_angle(int32_t ahead) { return s_hour_angle + ahead * 256 / 675 * 4; }

static uint8_t prv_temp_color(int16_t temp) {
  int c = face_celsius(temp);
  // Violet below freezing: blue is rain.
  if (c < -10) return GColorLavenderIndigoARGB8;
  if (c < 0) return GColorBabyBlueEyesARGB8;
  return face_temp_color(c).argb;
}

static void prv_ticks(void) {
  for (int i = 0; i < TICKS; i++) {
    bool hour = i % 5 == 0;
    int32_t a = TRIG_MAX_ANGLE * i / TICKS;
    prv_bar(0, 0, a, prv_reach(a, PXF(hour ? 75 : 78)), prv_reach(a, PXF(83)), i == 0 ? PXF(2.2) : hour ? PXF(1.5) : PXF(0.8), false,
            hour ? GColorWhiteARGB8 : GColorLightGrayARGB8);
  }
}

// How far along the dial a time is from another, at a distance from the centre: 2 pi / 43200 a second.
static int prv_along(int32_t seconds, int r) { return seconds * r / 6875; }

static time_t s_now;
static void prv_rain_pixel(GBitmapDataRowInfo *row, int x, int r, int dist, int32_t angle) {
  int32_t ahead = ((angle - s_hour_angle) & 0xFFFF) * 675 / 1024;
  if (ahead > AHEAD) return;
  int32_t into = s_now + ahead - face_weather.hourly_start;
  if (into < 0 || into >= (FACE_HOURS + 1) * 3600) return;
  int h = into / 3600, part = into % 3600;
  int chance = face_weather.hourly_precip[h < FACE_HOURS ? h : FACE_HOURS - 1];
  if (chance < 10) return;
  // A pixel between one hour and the next.
  int edge = prv_along(part < 1800 ? part : 3600 - part, dist) - PX / 2;
  int end = prv_along(ahead < AHEAD - ahead ? ahead : AHEAD - ahead, dist);
  int side = prv_clamp((edge < end ? edge : end) + PX / 2);
  int outer = PXF(53.5) + chance * PXF(5.5) / 100;
  prv_blend(row, x, GColorBlueMoonARGB8, side * prv_clamp(outer - r + PX / 2) / PX * prv_clamp(r - PXF(52.3) + PX / 2) / PX);
}

static void prv_rain(time_t now) {
  if (!face_has_weather() || !face_weather.hourly_start) return;
  s_now = now;
  prv_ring(51, 61, prv_rain_pixel);
}

static int32_t s_arc_from, s_arc_span;
static void prv_busy_pixel(GBitmapDataRowInfo *row, int x, int r, int dist, int32_t angle) {
  int32_t in = (angle - s_arc_from) & 0xFFFF;
  // How far inside the arc's nearer end, along it: 2 pi / 65536 a step, and half a pixel's gap.
  int32_t end = in < s_arc_span - in ? in : s_arc_span - in;
  if (in > s_arc_span) {
    int32_t after = in - s_arc_span, before = 0x10000 - in;
    end = -(after < before ? after : before);
  }
  if (end > 2000) end = 2000;
  if (end < -2000) return;
  int cover = prv_clamp(end * (dist / 16) / 652 - PX / 4);
  int radial = prv_clamp(PXF(1.6) - abs(r - PXF(63)) + PX / 2);
  prv_blend(row, x, GColorLightGrayARGB8, cover * radial / PX);
}

static void prv_busy(time_t now) {
  for (int i = 0; i < s_busy.count; i++) {
    int32_t from = s_busy.start + s_busy.spans[2 * i] * 300 - now, to = s_busy.start + s_busy.spans[2 * i + 1] * 300 - now;
    if (from < 0) from = 0;
    if (to > AHEAD) to = AHEAD;
    if (to <= from) continue;
    s_arc_from = prv_angle(from) & 0xFFFF;
    s_arc_span = prv_angle(to) - prv_angle(from);
    prv_ring(60, 66, prv_busy_pixel);
  }
}

static int16_t s_tide[TIDE_STEPS + 1];  // the band's outer edge
static void prv_tide_pixel(GBitmapDataRowInfo *row, int x, int r, int dist, int32_t angle) {
  int32_t ahead = ((angle - s_hour_angle) & 0xFFFF) * 675 / 1024;
  if (ahead > AHEAD) return;
  int32_t at = ahead * TIDE_STEPS;
  int i = at / 43200, part = at % 43200 / 169;
  int outer = s_tide[i] + (s_tide[i + 1] - s_tide[i]) * part / 256;
  int cover = prv_clamp(outer - r + PX / 2) * prv_clamp(r - PXF(40) + PX / 2) / PX;
  prv_blend(row, x, GColorMidnightGreenARGB8, cover);
  // Its edge is what says high or low.
  prv_blend(row, x, GColorTiffanyBlueARGB8, prv_clamp(PXF(0.7) - abs(r - outer) + PX / 2));
}

static void prv_tide(time_t now) {
  int cm[TIDE_STEPS + 1], lo = 100000, hi = -100000;
  // Without the phone's sea levels, as inland, a guess from the moon.
  bool known = face_tide_at(now, &cm[0]);
  for (int i = 0; i <= TIDE_STEPS; i++) {
    time_t t = now + i * (43200 / TIDE_STEPS);
    if (!known) cm[i] = face_tide_guess(t);
    // Past the last hour known, as it was then.
    else if (!face_tide_at(t, &cm[i])) cm[i] = cm[i - 1];
    if (cm[i] < lo) lo = cm[i];
    if (cm[i] > hi) hi = cm[i];
  }
  // Under 20 cm there's no tide to speak of, and a flat sea shouldn't look like one.
  int range = hi - lo < 20 ? 20 : hi - lo;
  for (int i = 0; i <= TIDE_STEPS; i++) s_tide[i] = PXF(41.4) + (cm[i] - lo) * PXF(8.8) / range;
  prv_ring(38, 52, prv_tide_pixel);
}

// The hours: a dot each, with a tail pointing where the wind goes.
#define DOTS 69
static void prv_dot(int h, int *x, int *y) {
  int32_t a = TRIG_MAX_ANGLE * h / 12;
  int reach = prv_reach(a, PXF(DOTS));
  *x = sin_lookup(a) / 4 * (reach / 4) / 4096;
  *y = -cos_lookup(a) / 4 * (reach / 4) / 4096;
}

static void prv_tails(void) {
  if (!SHOWN(LayerWind) || !face_has_weather() || face_weather.wind_kph <= 2) return;
  // A breeze already shows; a gale is as long as there's room for.
  int tail = PXF(3.5) + face_weather.wind_kph * PX / 9;
  if (tail > PXF(8)) tail = PXF(8);
  int32_t along = DEG_TO_TRIGANGLE((face_weather.wind_dir + 180) % 360);
  for (int h = 0; h < 12; h++) {
    int x, y;
    prv_dot(h, &x, &y);
    prv_bar(x, y, along, 0, tail, PXF(1), true, GColorDarkGrayARGB8);
  }
}

static void prv_dots(time_t now) {
  bool weather = SHOWN(LayerTemp) && face_has_weather() && face_weather.hourly_start;
  for (int h = 0; h < 12; h++) {
    int x, y;
    prv_dot(h, &x, &y);
    int32_t ahead = ((TRIG_MAX_ANGLE * h / 12 - s_hour_angle) & 0xFFFF) * 675 / 1024;
    // Just behind the hour hand, an hour that's over.
    bool over = ahead > AHEAD;
    time_t t = now + ahead;
    uint8_t color = over ? GColorDarkGrayARGB8 : GColorLightGrayARGB8;
    int32_t into = t - face_weather.hourly_start + 60;
    if (!over && weather && into >= 0 && into < (FACE_HOURS + 1) * 3600) {
      int i = into / 3600;
      color = prv_temp_color(face_weather.hourly_temp[i < FACE_HOURS ? i : FACE_HOURS - 1]);
    }
    bool night = SHOWN(LayerDaylight) && astro_sun_alt(t, face_lat(), face_lon()) < -0.83;
    prv_bar(x, y, 0, 0, 0, over || night ? PXF(1.7) : PXF(3), true, color);
  }
}

static void prv_moon(time_t now) {
  const int r = PXF(6.5);
  double phase = astro_moon_phase(now);
  int k = astro_cos(phase * 360) * PX;
  bool right = phase < 0.5;
  if (face_lat() < 0) right = !right;
  prv_disc(r, GColorDarkGrayARGB8);
  for (int y = -7; y <= 7; y++) {
    int rest = r * r - y * y * PX * PX;
    if (rest <= 0) continue;
    int w = prv_sqrt(rest);
    // Lit from the terminator to the limb.
    int edge = w * k / PX;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(s_fb, s_c.y + y);
    for (int x = -7; x <= 7; x++) {
      int at = right ? x * PX : -x * PX;
      prv_blend(&row, s_c.x + x, GColorPastelYellowARGB8, prv_clamp(at - edge + PX / 2) * prv_clamp(w - at + PX / 2) / PX);
    }
  }
}

static void prv_hand(int32_t angle, int length, int half, uint8_t color) {
  prv_bar(0, 0, angle, 0, length, half + PXF(1.8), true, GColorBlackARGB8);
  prv_bar(0, 0, angle, 0, length, half, true, color);
}

// MARK: Complications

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
  } else if (icon == CondClear) {
    // Rounder than the shared one at this size.
    s_fb = graphics_capture_frame_buffer(ctx);
    if (!s_fb) return;
    int x = (p.x - s_c.x) * PX, y = (p.y - s_c.y) * PX;
    prv_bar(x, y, 0, 0, 0, size * PX / 5, true, GColorChromeYellowARGB8);
    for (int i = 0; i < 8; i++) {
      prv_bar(x, y, TRIG_MAX_ANGLE * i / 8, size * PX / 3, size * PX / 2, PXF(0.7), false, GColorChromeYellowARGB8);
    }
    graphics_release_frame_buffer(ctx, s_fb);
  } else if (icon) {
    GColor color = icon == CondRain || icon == CondDrizzle ? GColorPictonBlue : GColorWhite;
    face_draw_cond(ctx, p, size, icon, color);
  }
}

static void prv_comp(GContext *ctx, int i, time_t now) {
  // Inside the bands, less room with Quick View.
  int side = i ? 1 : -1, room = s_half_h - (R - 40);
  bool large = room > 60;
  const char *big = large ? FONT_KEY_GOTHIC_24_BOLD : FONT_KEY_GOTHIC_18_BOLD;
  const char *small = large ? FONT_KEY_GOTHIC_18_BOLD : FONT_KEY_GOTHIC_14_BOLD;
  int half = large ? 15 : 12;
#define TEXT_AT(middle) GRect(s_c.x - 42, (middle) - half, 84, 2 * half + 2)
  if (s_comps[i].icon == ICON_DATE) {
    char day[12], date[16];
    struct tm tm = *localtime(&now);
    strftime(day, sizeof(day), "%a", &tm);
    snprintf(date, sizeof(date), "%s %d", day, tm.tm_mday);
    face_text_fit(ctx, date, big, small, TEXT_AT(s_c.y + side * room / 2), GTextAlignmentCenter, GColorWhite);
    return;
  }
  // Old news is no news.
  if (!s_comps[i].updated || now - s_comps[i].updated > 2 * 3600) return;
  const char *text = s_comps[i].text;
  if (!text[0]) {
    prv_icon(ctx, GPoint(s_c.x, s_c.y + side * room / 2), s_comps[i].icon, large ? 28 : 22);
    return;
  }
  bool icon = s_comps[i].icon != 0;
  int middle = s_c.y + side * (icon ? room * 42 / 100 : room / 2);
  if (icon) prv_icon(ctx, GPoint(s_c.x, s_c.y + side * room * 3 / 4), s_comps[i].icon, large ? 20 : 16);
  // Names go smaller before they're cut short.
  if (graphics_text_layout_get_content_size(text, fonts_get_system_font(small), GRect(0, 0, 400, 40),
                                            GTextOverflowModeFill, GTextAlignmentLeft).w > 84) {
    big = FONT_KEY_GOTHIC_18_BOLD;
    small = FONT_KEY_GOTHIC_14_BOLD;
  }
  face_text_fit(ctx, text, big, small, TEXT_AT(middle), GTextAlignmentCenter, GColorWhite);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  // With Quick View over the bottom, the dial is shorter.
  int visible = face_visible_height(layer);
  bool covered = visible < b.size.h;
  s_half_h = covered ? visible / 2 - 2 : HALF_H;
  s_c = GPoint(CX, covered ? visible / 2 : CY);
  s_hour_angle = TRIG_MAX_ANGLE * ((tm.tm_hour % 12) * 60 + tm.tm_min) / 720;
  int32_t minute = TRIG_MAX_ANGLE * tm.tm_min / 60;

  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  s_fb = graphics_capture_frame_buffer(ctx);
  if (!s_fb) return;
  if (SHOWN(LayerTide)) prv_tide(now);
  prv_tails();
  if (SHOWN(LayerRain)) prv_rain(now);
  if (SHOWN(LayerBusy)) prv_busy(now);
  prv_dots(now);
  prv_ticks();
  graphics_release_frame_buffer(ctx, s_fb);

  prv_comp(ctx, 0, now);
  prv_comp(ctx, 1, now);

  s_fb = graphics_capture_frame_buffer(ctx);
  if (!s_fb) return;
  // To the minutes at the sides.
  int length = (s_half_h < HALF_W ? s_half_h : HALF_W) * PX - PXF(9);
  prv_hand(s_hour_angle, length * 66 / 100, PXF(4), GColorWhiteARGB8);
  prv_hand(minute, length, PXF(2.6), GColorWhiteARGB8);
  if (SHOWN(LayerSteps)) {
    int steps = (int)health_service_sum_today(HealthMetricStepCount);
    if (steps > s_options.goal) steps = s_options.goal;
    // Inside the hand, which stays white around it. From the hub's edge, so the first steps show.
    if (steps > 0) prv_bar(0, 0, minute, 0, PXF(8) + (int)((int64_t)steps * (length - PXF(11)) / s_options.goal), PXF(1.1), true, GColorBrilliantRoseARGB8);
  }
  prv_disc(PXF(8.4), GColorBlackARGB8);
  if (SHOWN(LayerMoon)) prv_moon(now);
  else prv_disc(PXF(5.5), GColorWhiteARGB8);
  graphics_release_frame_buffer(ctx, s_fb);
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
