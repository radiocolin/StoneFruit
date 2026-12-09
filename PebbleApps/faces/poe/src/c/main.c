// Poe from STRAY SHEEP The Screen Mate, wandering a meadow under the time of day.
#include <pebble.h>
#include "astro.h"
#include "face.h"
#include "health.h"

#define CELL 40
#define LEFT_X 4
#define RIGHT_X 156
#define TICK_MS 200
#define ARC_H 70  // How high the sun and moon climb, clear of the text.

// Frames in the always-loaded sheet (see sprites.py). Poe faces left in all
// of them; frames are mirrored to face right.
enum {
  F_SLEEP = 0,    // 2 frames, head tucked
  F_WALK = 2,     // 4
  F_STAND = 6,    // standing, then blinking
  F_TURN = 8,     // 3: three-quarter left, front, three-quarter right
  F_AWAY = 11,    // 3: turning away, from behind, turning back
  F_FRONT = 14,   // sitting, facing out
  F_DROWSY = 15,
  F_SHUT = 16,
  F_BAA = 17,     // 3: mouth opening, head thrown back
  F_CHEER = 20,   // 2: hooves up
  F_LIE = 22,     // 2: lying down, blinking
};

typedef enum {
  WALK, STAND, FRONT, TURN, BAA, CHEER, LIE, GAZE, DOZE, SLEEP,
  // Events with their own sheet.
  TUMBLE, ROLL, GRAZE, FRIEND, FIRE, UFO, BATH,
} Mood;

// The extra sheet each mood needs, if any.
static const uint32_t *sheet_for(Mood m) {
  static const uint32_t tumble = RESOURCE_ID_POE_TUMBLE, roll = RESOURCE_ID_POE_ROLL, graze = RESOURCE_ID_POE_GRAZE,
                        friend = RESOURCE_ID_POE_FRIEND, fire = RESOURCE_ID_POE_FIRE, ufo = RESOURCE_ID_POE_UFO,
                        bath = RESOURCE_ID_POE_BATH;
  switch (m) {
    case TUMBLE: return &tumble;
    case ROLL: return &roll;
    case GRAZE: return &graze;
    case FRIEND: return &friend;
    case FIRE: return &fire;
    case UFO: return &ufo;
    case BATH: return &bath;
    default: return NULL;
  }
}

static Window *window;
static Layer *canvas;
static GBitmap *base, *extra, *scratch;
static uint32_t extra_id;
static AppTimer *animation_timer;
static char time_text[8], date_text[24], weather_text[32];
static int minutes;  // Since midnight.
static bool night;   // Poe's bedtime, 22:00–06:00.
static int frame;    // Ticks since the face started, for the scenery.

// The real moon where you are, worked out each minute.
static bool moon_up;
static GPoint moon_at;
static double moon_phase;

static Mood mood = WALK;
static int x = 80, direction = -1;
static int t, length;           // Ticks into the current mood, and how long it lasts.
static int other_x, other_dir;  // The visitor, the daisies, the UFO or the tub.

static int roll(int n) { return rand() % n; }
static int clamp(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

// The weather where you are, or a clear sky without it.
static Cond weather(void) { return face_has_weather() ? (Cond)face_weather.cond : CondClear; }
static bool overcast(Cond c) { return c >= CondCloudy; }
static bool wet(Cond c) { return c == CondDrizzle || c == CondRain || c == CondStorm || c == CondSnow; }

static bool load_extra(const uint32_t *id) {
  if (id && extra && extra_id == *id) return true;
  if (extra) gbitmap_destroy(extra);
  extra = NULL;
  if (!id) return true;
  extra = gbitmap_create_with_resource(*id);
  extra_id = *id;
  return extra != NULL;
}

static void set_mood(Mood next) {
  if (!load_extra(sheet_for(next))) next = STAND;
  mood = next;
  t = 0;
  switch (next) {
    case WALK: length = 15 + roll(40); if (roll(3) == 0) direction = -direction; break;
    case STAND: length = 8 + roll(12); break;
    case FRONT: length = 12 + roll(20); break;
    case TURN: length = 6; break;
    case BAA: length = 12; break;
    case CHEER: length = 16; break;
    case LIE: length = 25 + roll(25); break;
    case GAZE: length = 25 + roll(20); break;
    case DOZE: length = 16; break;
    case SLEEP: length = 60 + roll(90); break;
    case TUMBLE: length = 34; break;
    case ROLL: length = 36; break;
    case GRAZE:
      other_x = direction < 0 ? x - 30 : x + 30;
      if (other_x < 0 || other_x > 160) { set_mood(TURN); return; }
      length = 36;
      break;
    case FRIEND:
      other_dir = x > 80 ? 1 : -1;
      other_x = other_dir > 0 ? -CELL : 200;
      direction = -other_dir;
      length = 400;
      break;
    case FIRE: length = 76; break;
    case UFO: other_x = x > 100 ? 30 : 130; length = 88; break;
    case BATH: length = 60; break;
  }
}

static bool is_event(Mood m) { return m >= TUMBLE; }

static void next_mood(void) {
  Mood was = mood;
  if (night) {
    if (was == SLEEP) set_mood(face_settings.opt2 && roll(25) == 0 ? UFO : roll(6) == 0 ? STAND : SLEEP);
    else set_mood(was == DOZE || was == UFO ? SLEEP : DOZE);
    return;
  }
  int h = minutes / 60;
  bool golden = (h >= 6 && h < 8) || (h >= 17 && h < 20), midday = h >= 11 && h < 15;
  if (was != WALK) {
    int r = roll(20);
    set_mood(r < 12 ? WALK : r < 15 ? FRONT : r < 18 ? STAND : LIE);
    return;
  }
  Cond c = weather();
  bool surprises = face_settings.opt2;
  if (midday && surprises && c == CondClear && roll(300) == 0) { set_mood(FIRE); return; }
  if (golden && roll(5) == 0) { set_mood(GAZE); return; }
  int r = roll(40);
  Mood m = r < 9 ? STAND : r < 16 ? FRONT : r < 20 ? BAA : r < 24 ? TURN : r < 27 ? LIE : r < 31 ? GRAZE
         : r < 34 ? ROLL : r < 36 ? FRIEND : WALK;
  if (wet(c) && (m == GRAZE || m == ROLL || m == LIE)) m = FRONT;  // Not in the wet.
  set_mood(m);
}

// Placed across the sky by its direction, higher as it climbs, the way you
// would see it looking towards the equator.
static void update_moon(time_t now) {
  double lat = face_lat(), lon = face_lon(), d = astro_days(now), alt, az;
  astro_altaz(astro_moon(d), d, lat, lon, &alt, &az);
  moon_phase = astro_moon_phase(now);
  moon_up = alt > 0;
  // Facing south, east (90°) is on the left; facing north, west (270°) is.
  double across = lat >= 0 ? (az - 90) / 180 : ((az < 180 ? az + 360 : az) - 270) / 180;
  if (across < 0) across = 0;
  if (across > 1) across = 1;
  int high = alt > 60 ? 60 : (int)alt;
  moon_at = GPoint(16 + (int)(168 * across), 182 - ARC_H * high / 60);
}

static void update_time(void) {
  time_t now = face_now();
  struct tm *tm = localtime(&now);
  face_time(time_text, sizeof(time_text), tm);
  date_text[0] = 0;
  if (face_settings.show_date) face_date(date_text, sizeof(date_text), tm);
  face_weather_line(weather_text, sizeof(weather_text));
  minutes = tm->tm_hour * 60 + tm->tm_min;
  update_moon(now);
  night = tm->tm_hour >= 22 || tm->tm_hour < 6;
}

// ── Scene ─────────────────────────────────────────────────────────────────

typedef enum { DAWN, DAY, DUSK, NIGHT } Period;

static Period period(void) {
  int h = minutes / 60;
  return h < 5 || h >= 20 ? NIGHT : h < 7 ? DAWN : h < 18 ? DAY : DUSK;
}

// Four bands of sky, top to bottom.
static const uint8_t *band(Period p, Cond c, int i) {
  static const uint8_t clear[4][4][3] = {
    [DAWN] = {{85, 0, 170}, {170, 85, 170}, {255, 170, 85}, {255, 255, 170}},
    [DAY] = {{0, 85, 170}, {0, 170, 255}, {85, 170, 255}, {170, 255, 255}},
    [DUSK] = {{0, 0, 85}, {85, 0, 85}, {170, 0, 85}, {255, 85, 0}},
    [NIGHT] = {{0, 0, 0}, {0, 0, 0}, {0, 0, 85}, {0, 0, 85}},
  };
  static const uint8_t grey[4][4][3] = {
    [DAWN] = {{85, 0, 85}, {85, 85, 85}, {170, 85, 85}, {170, 170, 170}},
    [DAY] = {{85, 85, 85}, {85, 85, 170}, {170, 170, 170}, {170, 170, 170}},
    [DUSK] = {{0, 0, 0}, {85, 0, 85}, {85, 85, 85}, {170, 85, 85}},
    [NIGHT] = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}, {0, 0, 85}},
  };
  static const uint8_t storm[4][3] = {{0, 0, 0}, {0, 0, 85}, {85, 85, 85}, {85, 85, 85}};
  static const uint8_t fog[4][3] = {{170, 170, 170}, {170, 170, 170}, {170, 170, 170}, {255, 255, 255}};
  if (c == CondStorm) return p == NIGHT ? grey[NIGHT][i] : storm[i];
  if (c == CondFog && p != NIGHT) return fog[i];
  return overcast(c) ? grey[p][i] : clear[p][i];
}

static GColor band_color(Period p, Cond c, int i) {
  const uint8_t *rgb = band(p, c, i);
  return GColorFromRGB(rgb[0], rgb[1], rgb[2]);
}

#define BAND_H 46

// Dithered into one another, or lit up by lightning.
static void sky(GContext *ctx, GRect bounds, Period p, Cond c, bool flash) {
  if (flash) {
    graphics_context_set_fill_color(ctx, GColorLightGray);
    graphics_fill_rect(ctx, bounds, 0, GCornerNone);
    return;
  }
  for (int i = 0; i < 4; i++) {
    graphics_context_set_fill_color(ctx, band_color(p, c, i));
    graphics_fill_rect(ctx, GRect(0, i * BAND_H, bounds.size.w, i == 3 ? bounds.size.h - 3 * BAND_H : BAND_H), 0, GCornerNone);
  }
  for (int i = 1; i < 4; i++) {
    graphics_context_set_stroke_color(ctx, band_color(p, c, i));
    for (int row = 0; row < 4; row++) {
      int y = i * BAND_H - 4 + row, step = row < 2 ? 4 : 2;
      for (int px = (row % 2) * (step / 2); px < bounds.size.w; px += step) graphics_draw_pixel(ctx, GPoint(px, y));
    }
  }
}

static void stars(GContext *ctx) {
  static const GPoint where[] = {{8, 6}, {58, 4}, {150, 8}, {192, 30}, {6, 46}, {186, 56}, {30, 84}, {84, 94}, {124, 82},
                                 {176, 96}, {12, 116}, {60, 124}, {104, 112}, {150, 128}, {192, 140}, {36, 150}, {120, 150}};
  for (unsigned i = 0; i < ARRAY_LENGTH(where); i++) {
    bool bright = (frame / 5 + i * 3) % 7 == 0;
    graphics_context_set_stroke_color(ctx, bright ? GColorWhite : GColorLightGray);
    graphics_draw_pixel(ctx, where[i]);
    if (bright) {
      graphics_draw_pixel(ctx, GPoint(where[i].x - 1, where[i].y));
      graphics_draw_pixel(ctx, GPoint(where[i].x + 1, where[i].y));
      graphics_draw_pixel(ctx, GPoint(where[i].x, where[i].y - 1));
      graphics_draw_pixel(ctx, GPoint(where[i].x, where[i].y + 1));
    }
  }
}

// The sun by day (06:00–20:00), rising over the left hill.
static void sun(GContext *ctx, Period p) {
  if (p == NIGHT) return;
  int span = 14 * 60, since = minutes - 6 * 60;
  if (since < 0 || since > span) return;
  int32_t s = sin_lookup(TRIG_MAX_ANGLE / 2 * since / span);
  GPoint at = GPoint(16 + 168 * since / span, 182 - ARC_H * s / TRIG_MAX_RATIO);
  graphics_context_set_fill_color(ctx, p == DAY ? GColorIcterine : GColorRajah);
  graphics_fill_circle(ctx, at, 15);
  graphics_context_set_fill_color(ctx, p == DAY ? GColorYellow : GColorIcterine);
  graphics_fill_circle(ctx, at, 11);
}

// The moon in its phase, where it really is. At night its dark part shows
// faintly, as earthshine; by day only a pale rim gives it away.
static void moon(GContext *ctx, Period p, Cond c) {
  if (!moon_up) return;
  GColor behind = band_color(p, c, clamp(moon_at.y / BAND_H, 0, 3));
  GColor dark = p == NIGHT ? GColorDarkGray : behind;
  face_draw_moon(ctx, moon_at, 11, moon_phase, GColorWhite, dark, face_lat() < 0);
  if (p != NIGHT) {
    graphics_context_set_stroke_color(ctx, GColorLightGray);
    graphics_draw_circle(ctx, moon_at, 11);
  }
}

static void cloud(GContext *ctx, int cx, int cy, int scale) {
  graphics_fill_circle(ctx, GPoint(cx, cy), 7 * scale / 2);
  graphics_fill_circle(ctx, GPoint(cx + 9 * scale / 2, cy - 4 * scale / 2), 9 * scale / 2);
  graphics_fill_circle(ctx, GPoint(cx + 19 * scale / 2, cy), 7 * scale / 2);
  graphics_fill_rect(ctx, GRect(cx, cy, 20 * scale / 2, 8 * scale / 2), 3, GCornersBottom);
}

static void clouds(GContext *ctx, Period p, Cond c) {
  static const int8_t ys[] = {96, 124, 110, 84, 136, 100};
  static const uint8_t pace[] = {9, 5, 7, 11, 6, 8}, start[] = {0, 110, 200, 60, 160, 240};
  int count = c == CondClear ? 3 : c == CondPartly ? 5 : c == CondFog ? 0 : 6;
  if (p == NIGHT && !overcast(c)) count = c == CondPartly ? 2 : 0;
  GColor fill = p == NIGHT || c == CondStorm ? GColorDarkGray
              : overcast(c) ? GColorLightGray
              : p == DAY ? GColorWhite : GColorMelon;
  graphics_context_set_fill_color(ctx, fill);
  for (int i = 0; i < count; i++) {
    int scale = overcast(c) ? 3 + i % 2 : 2;
    int cx = (start[i] + frame / pace[i]) % 280 - 40;
    cloud(ctx, cx, ys[i] - (overcast(c) ? 20 : 0), scale);
  }
}

static int isqrt(int n) {
  int r = 0;
  while ((r + 1) * (r + 1) <= n) r++;
  return r;
}

// The front meadow is a wide circle; Poe walks along its crown.
#define MEADOW_CX 100
#define MEADOW_CY 430
#define MEADOW_R 245
static int ground(int px) {
  int dx = px - MEADOW_CX;
  return MEADOW_CY - isqrt(MEADOW_R * MEADOW_R - dx * dx);
}

static void hills(GContext *ctx, Period p, Cond c) {
  bool dark = p == NIGHT, dim = p == DAWN || p == DUSK, snow = c == CondSnow;
  GColor back = snow ? (dark ? GColorDarkGray : GColorLightGray) : dark ? GColorDarkGreen : dim ? GColorArmyGreen : GColorMayGreen;
  GColor right = snow ? (dark ? GColorDarkGray : GColorLightGray) : dark ? GColorMidnightGreen : dim ? GColorDarkGreen : GColorIslamicGreen;
  GColor meadow = snow ? (dark ? GColorLightGray : GColorWhite) : dark ? GColorDarkGreen : dim ? GColorArmyGreen : GColorKellyGreen;
  graphics_context_set_fill_color(ctx, back);
  graphics_fill_circle(ctx, GPoint(30, 290), 130);
  graphics_context_set_fill_color(ctx, right);
  graphics_fill_circle(ctx, GPoint(190, 280), 110);
  graphics_context_set_fill_color(ctx, meadow);
  graphics_fill_circle(ctx, GPoint(MEADOW_CX, MEADOW_CY), MEADOW_R);
  // Tufts and flowers scattered over the meadow.
  static const GPoint tufts[] = {{18, 212}, {52, 204}, {88, 216}, {126, 206}, {162, 214}, {186, 204}, {36, 222}, {140, 222}};
  graphics_context_set_stroke_color(ctx, snow ? GColorDarkGray : dark ? GColorBlack : GColorDarkGreen);
  for (unsigned i = 0; i < ARRAY_LENGTH(tufts); i++) {
    GPoint t = tufts[i];
    graphics_draw_line(ctx, GPoint(t.x - 2, t.y - 3), t);
    graphics_draw_line(ctx, GPoint(t.x, t.y - 4), t);
    graphics_draw_line(ctx, GPoint(t.x + 2, t.y - 3), t);
  }
  if (dark || snow) return;
  static const GPoint flowers[] = {{30, 206}, {70, 220}, {108, 208}, {150, 218}, {176, 210}, {10, 220}};
  static const uint8_t petals[] = {GColorWhiteARGB8, GColorShockingPinkARGB8, GColorYellowARGB8};
  for (unsigned i = 0; i < ARRAY_LENGTH(flowers); i++) {
    GPoint f = flowers[i];
    graphics_context_set_stroke_color(ctx, (GColor){.argb = petals[i % 3]});
    graphics_draw_pixel(ctx, GPoint(f.x - 1, f.y));
    graphics_draw_pixel(ctx, GPoint(f.x + 1, f.y));
    graphics_draw_pixel(ctx, GPoint(f.x, f.y - 1));
    graphics_draw_pixel(ctx, GPoint(f.x, f.y + 1));
    graphics_context_set_stroke_color(ctx, GColorChromeYellow);
    graphics_draw_pixel(ctx, f);
  }
}

// A fixed scatter of points for rain and snow, each with its own speed.
static GPoint drop(int i, int speed, int h) {
  uint32_t r = (uint32_t)i * 2654435761u;
  int x = r % 200, y0 = (r >> 8) % h, v = speed + (int)((r >> 16) % 3);
  return GPoint(x, (y0 + frame * v) % h);
}

// Rain, snow, mist and lightning, over everything but the time.
static void weather_front(GContext *ctx, GRect bounds, Period p, Cond c, bool flash) {
  int h = bounds.size.h;
  if (c == CondDrizzle || c == CondRain || c == CondStorm) {
    int n = c == CondDrizzle ? 14 : c == CondRain ? 30 : 40, len = c == CondDrizzle ? 3 : 6, slant = c == CondStorm ? 3 : 1;
    graphics_context_set_stroke_color(ctx, p == NIGHT || c == CondStorm ? GColorLightGray : GColorCobaltBlue);
    for (int i = 0; i < n; i++) {
      GPoint a = drop(i, c == CondDrizzle ? 5 : 9, h);
      a.x = (a.x - a.y * slant / 6 + 400) % 200;
      graphics_draw_line(ctx, a, GPoint(a.x - slant, a.y + len));
    }
  } else if (c == CondSnow) {
    graphics_context_set_fill_color(ctx, GColorWhite);
    for (int i = 0; i < 36; i++) {
      GPoint a = drop(i, 2, h);
      a.x = (a.x + (sin_lookup(TRIG_MAX_ANGLE * ((a.y + i * 7) % 60) / 60) * 3 / TRIG_MAX_RATIO) + 200) % 200;
      graphics_fill_rect(ctx, GRect(a.x, a.y, 2, 2), 0, GCornerNone);
    }
  } else if (c == CondFog) {
    // Banks of mist drifting over the hills.
    graphics_context_set_stroke_color(ctx, p == NIGHT ? GColorDarkGray : GColorWhite);
    for (int bank = 0; bank < 3; bank++) {
      int y0 = 150 + bank * 22, shift = frame / (4 + bank * 2);
      for (int y = y0; y < y0 + 12; y++) {
        int step = y - y0 < 3 || y - y0 > 8 ? 4 : 2;
        for (int x = (y + shift) % step; x < 200; x += step) graphics_draw_pixel(ctx, GPoint(x, y));
      }
    }
  }
  if (flash) {
    // A bolt from the clouds to the far hill.
    int bx = 30 + (frame * 37) % 140, y = 40;
    graphics_context_set_stroke_color(ctx, GColorWhite);
    graphics_context_set_stroke_width(ctx, 2);
    while (y < 170) {
      int nx = bx + ((y * 13 + frame) % 17) - 8, ny = y + 14;
      graphics_draw_line(ctx, GPoint(bx, y), GPoint(nx, ny));
      bx = nx;
      y = ny;
    }
    graphics_context_set_stroke_width(ctx, 1);
  }
}

// ── Poe ───────────────────────────────────────────────────────────────────

// Where a 40×40 sprite stands on the meadow, given its left edge.
static int stand_y(int px) { return ground(px + CELL / 2) - CELL + 3; }

// Copies frame `index` of an 8-bit sheet into the scratch bitmap, mirrored if
// asked, and draws it.
static void sprite(GContext *ctx, GBitmap *sheet, int index, int sx, int sy, bool flip) {
  if (!sheet || !scratch || gbitmap_get_format(sheet) != GBitmapFormat8Bit) return;
  const uint8_t *src = gbitmap_get_data(sheet);
  uint8_t *dst = gbitmap_get_data(scratch);
  int sstride = gbitmap_get_bytes_per_row(sheet), dstride = gbitmap_get_bytes_per_row(scratch);
  int cx = (index % 8) * CELL, cy = (index / 8) * CELL;
  for (int row = 0; row < CELL; row++) {
    const uint8_t *s = src + (cy + row) * sstride + cx;
    uint8_t *d = dst + row * dstride;
    if (flip) {
      for (int i = 0; i < CELL; i++) d[i] = s[CELL - 1 - i];
    } else {
      memcpy(d, s, CELL);
    }
  }
  graphics_context_set_compositing_mode(ctx, GCompOpSet);
  graphics_draw_bitmap_in_rect(ctx, scratch, GRect(sx, sy, CELL, CELL));
}

static void shadow(GContext *ctx, int px, int lift) {
  int sw = clamp(28 - lift / 3, 10, 28);
  graphics_context_set_fill_color(ctx, period() == NIGHT ? GColorBlack : weather() == CondSnow ? GColorLightGray : GColorDarkGreen);
  graphics_fill_rect(ctx, GRect(px + (CELL - sw) / 2, ground(px + CELL / 2), sw, 3), 1, GCornersAll);
}

static void speech(GContext *ctx, GRect poe, const char *text, bool left) {
  GRect b = GRect(left ? poe.origin.x - 38 : poe.origin.x + 34, poe.origin.y - 20, 40, 20);
  if (b.origin.x < 2) b.origin.x = poe.origin.x + 34;
  if (b.origin.x + b.size.w > 198) b.origin.x = poe.origin.x - 38;
  bool tail_right = b.origin.x < poe.origin.x;
  graphics_context_set_fill_color(ctx, GColorWhite);
  graphics_fill_rect(ctx, b, 6, GCornersAll);
  graphics_context_set_stroke_color(ctx, GColorBlack);
  graphics_draw_round_rect(ctx, b, 6);
  int tx = tail_right ? b.origin.x + b.size.w - 8 : b.origin.x + 8, ty = b.origin.y + b.size.h - 1;
  int px = tail_right ? tx + 7 : tx - 7;
  GPathInfo info = {3, (GPoint[]){{tx - 3, ty}, {tx + 3, ty}, {px, ty + 7}}};
  GPath *tail = gpath_create(&info);
  gpath_draw_filled(ctx, tail);
  graphics_draw_line(ctx, GPoint(tx - 3, ty), GPoint(px, ty + 7));
  graphics_draw_line(ctx, GPoint(tx + 3, ty), GPoint(px, ty + 7));
  gpath_destroy(tail);
  graphics_context_set_text_color(ctx, GColorBlack);
  graphics_draw_text(ctx, text, fonts_get_system_font(FONT_KEY_GOTHIC_14_BOLD), GRect(b.origin.x, b.origin.y + 1, b.size.w, 16),
                     GTextOverflowModeFill, GTextAlignmentCenter, NULL);
}

static void zzz(GContext *ctx, GRect poe) {
  // Three Zs drifting up and away, staggered.
  static const char *const z[] = {"z", "z", "Z"};
  GFont fonts[] = {fonts_get_system_font(FONT_KEY_GOTHIC_14_BOLD), fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD),
                   fonts_get_system_font(FONT_KEY_GOTHIC_24_BOLD)};
  int side = direction < 0 ? 1 : -1;
  graphics_context_set_text_color(ctx, period() == NIGHT ? GColorWhite : GColorOxfordBlue);
  for (int i = 0; i < 3; i++) {
    int phase = (t + i * 8) % 24;
    int zx = poe.origin.x + 20 + side * (8 + phase), zy = poe.origin.y + 6 - phase;
    graphics_draw_text(ctx, z[i], fonts[phase / 8], GRect(zx - 10, zy - 8, 20, 26), GTextOverflowModeFill, GTextAlignmentCenter, NULL);
  }
}

// Wisps of smoke curling up from a singed sheep.
static void smoke(GContext *ctx, GRect poe) {
  graphics_context_set_fill_color(ctx, GColorDarkGray);
  for (int i = 0; i < 3; i++) {
    int phase = (t + i * 5) % 15;
    graphics_fill_circle(ctx, GPoint(poe.origin.x + 12 + i * 8 + (phase / 4) % 2 * 2, poe.origin.y + 6 - phase * 2), 1 + phase / 6);
  }
}

// What Poe looks like right now: which sheet, which frame, mirrored or not,
// and how high off the ground.
typedef struct {
  GBitmap *sheet;
  int index, lift, wobble;
  bool flip, hidden;
} Pose;

static Pose pose(void) {
  bool right = direction > 0;
  Pose p = {base, F_STAND, 0, 0, right, false};
  switch (mood) {
    case WALK: p.index = F_WALK + t % 4; break;
    case STAND: p.index = F_STAND + (t % 10 == 9); break;
    case FRONT: p.index = t % 16 == 12 ? F_SHUT : F_FRONT; p.flip = false; break;
    case TURN: p.index = F_TURN + (right ? 2 - t / 2 : t / 2); p.flip = false; break;
    case BAA: p.index = t < 2 ? F_BAA : F_BAA + 1 + (t / 2) % 2; break;
    case CHEER: p.index = F_CHEER + (t / 2) % 2; p.lift = (t / 2) % 2 * 4; p.flip = false; break;
    case LIE: p.index = F_LIE + (t % 14 == 13); break;
    case GAZE: p.index = t < 2 || t >= length - 2 ? F_AWAY : F_AWAY + 1; break;
    case DOZE: {
      static const uint8_t drowse[] = {F_FRONT, F_FRONT, F_FRONT, F_DROWSY, F_DROWSY, F_FRONT, F_DROWSY, F_DROWSY, F_SHUT, F_DROWSY, F_SHUT};
      p.index = t < (int)sizeof(drowse) ? drowse[t] : F_SHUT;
      p.flip = false;
      break;
    }
    case SLEEP: case UFO: p.index = F_SLEEP + (t / 6) % 2; break;
    case TUMBLE:
      p.sheet = extra;
      if (t < 14) {  // Tossed up, tumbling over and over, falling back.
        p.index = t % 8;
        p.lift = t <= 5 ? 72 - (5 - t) * (5 - t) * 72 / 25 : 72 - (t - 5) * (t - 5) * 72 / 64;
      } else if (t < 17) {
        p.index = 8;  // Landing in a crouch.
      } else {
        p.index = (t / 3) % 2 ? 10 : 9;  // Seeing stars.
        p.wobble = (t / 2) % 2 ? 1 : -1;
      }
      break;
    case ROLL:
      p.sheet = extra;
      p.index = t < 10 ? t / 2 : t < 26 ? 5 + (t / 2) % 4 : 4 - (t - 26) / 2;
      break;
    case GRAZE:
      if (t >= 8 && t < 26) { p.sheet = extra; p.index = 5 + (t / 2) % 2; }
      else if (t >= 26) { p.sheet = extra; p.index = 7; }
      break;
    case FRIEND: {
      int d = other_dir * (x - other_x);
      if (d > 30 && d <= 80) p.index = F_BAA + 1 + (t / 2) % 2;
      break;
    }
    case FIRE:
      p.sheet = extra;
      p.index = t < 12 ? (t / 2) % 3 : t < 21 ? 3 + (t - 12) / 3 : t < 25 ? 6 : t < 52 ? 7 + (t - 25) / 3 : 16 + (t / 3) % 2;
      if (t >= 12 && t < 21) p.flip = false;  // From behind.
      break;
    case BATH: p.hidden = true; break;
  }
  return p;
}

static void draw_others(GContext *ctx) {
  switch (mood) {
    case GRAZE: {
      if (t >= 32) break;
      int i = t < 3 ? 0 : t < 6 ? 1 : t < 8 ? 2 : t < 26 ? 2 + (t - 8) / 6 : 0;
      sprite(ctx, extra, i, other_x, stand_y(other_x) + 2, false);
      break;
    }
    case FRIEND:
      shadow(ctx, other_x, 0);
      sprite(ctx, extra, t % 4, other_x, stand_y(other_x), other_dir > 0);
      break;
    case UFO: {
      int hover = stand_y(other_x) - 56, ufo_y;
      if (t < 20) ufo_y = -CELL + (hover + CELL) * t / 20;
      else if (t < 68) ufo_y = hover;
      else ufo_y = hover - (hover + CELL) * (t - 68) / 20;
      // The alien climbs down, dances beside the sleeping sheep, and goes home.
      if (t >= 20 && t < 68) {
        int floor = stand_y(other_x), alien_y;
        if (t < 28) alien_y = hover + (floor - hover) * (t - 20) / 8;
        else if (t < 60) alien_y = floor;
        else alien_y = floor - (floor - hover) * (t - 60) / 8;
        static const uint8_t dance[] = {8, 9, 10, 9};
        if (t >= 28 && t < 60) shadow(ctx, other_x, 0);
        sprite(ctx, extra, t >= 28 && t < 60 ? dance[(t / 2) % 4] : 8, other_x, alien_y, false);
      }
      sprite(ctx, extra, t < 20 || t >= 68 ? t % 2 : 2 + t % 6, other_x, ufo_y, false);
      break;
    }
    default: break;
  }
}

static void draw_poe(GContext *ctx) {
  draw_others(ctx);
  Pose p = pose();
  int y = stand_y(x);
  GRect at = GRect(x + p.wobble, y - p.lift, CELL, CELL);
  if (mood == BATH) {
    // Poe's face peeks over the rim of the tub, which splashes as it fills.
    int face = t >= length - 20 ? (t % 12 < 9 ? 4 : 5) : (t % 20 >= 17 ? 5 : 3);
    sprite(ctx, extra, face, x, y + 5, false);
    sprite(ctx, extra, t < 8 ? 1 + t % 2 : 0, x, y, false);
    if (t >= 10 && t < 24) speech(ctx, at, "Ahh~", direction < 0);
    return;
  }
  if (!p.hidden) {
    shadow(ctx, x, p.lift);
    sprite(ctx, p.sheet, p.index, at.origin.x, at.origin.y, p.flip);
  }
  switch (mood) {
    case BAA: if (t >= 2) speech(ctx, at, "Baa!", direction < 0); break;
    case CHEER: speech(ctx, at, "Baa!", direction < 0); break;
    case DOZE: if (t >= 10) zzz(ctx, at); break;
    case SLEEP: case UFO: zzz(ctx, at); break;
    case FIRE:
      if (t >= 21 && t < 25) speech(ctx, at, "!!", direction < 0);
      if (t >= 52) smoke(ctx, at);
      break;
    case FRIEND: {
      int d = other_dir * (x - other_x);
      if (d > 30 && d <= 80) speech(ctx, at, "Baa!", direction < 0);
      GRect them = GRect(other_x, stand_y(other_x), CELL, CELL);
      if (d > -20 && d <= 30) speech(ctx, them, "Meh.", other_dir < 0);
      break;
    }
    default: break;
  }
}

static void shadowed_text(GContext *ctx, const char *text, GFont font, GRect r, int depth) {
  graphics_context_set_text_color(ctx, GColorBlack);
  graphics_draw_text(ctx, text, font, GRect(r.origin.x + depth, r.origin.y + depth, r.size.w, r.size.h),
                     GTextOverflowModeFill, GTextAlignmentCenter, NULL);
  graphics_context_set_text_color(ctx, GColorWhite);
  graphics_draw_text(ctx, text, font, r, GTextOverflowModeFill, GTextAlignmentCenter, NULL);
}


static void draw(Layer *layer, GContext *ctx) {
  GRect bounds = layer_get_bounds(layer);
  Period p = period();
  Cond c = weather();
  bool flash = c == CondStorm && (frame % 47 == 0 || frame % 47 == 2);
  sky(ctx, bounds, p, c, flash);
  if (p == NIGHT && !overcast(c)) stars(ctx);
  if (!overcast(c)) {
    moon(ctx, p, c);
    sun(ctx, p);
  }
  clouds(ctx, p, c);
  hills(ctx, p, c);
  draw_poe(ctx);
  weather_front(ctx, bounds, p, c, flash);
  shadowed_text(ctx, time_text, fonts_get_system_font(FONT_KEY_BITHAM_42_BOLD), GRect(0, 6, bounds.size.w, 50), 2);
  int y = 54;
  if (date_text[0]) {
    shadowed_text(ctx, date_text, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD), GRect(0, y, bounds.size.w, 24), 1);
    y += 20;
  }
  if (weather_text[0]) {
    shadowed_text(ctx, weather_text, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD), GRect(0, y, bounds.size.w, 24), 1);
    y += 20;
  }
  face_draw_health(ctx, GRect(0, y, bounds.size.w, 24), FONT_KEY_GOTHIC_18_BOLD, GTextAlignmentCenter, GColorWhite,
                   GColorRed, GColorBlack);
}

// ── Behaviour ─────────────────────────────────────────────────────────────

static void step(void) {
  switch (mood) {
    case WALK:
      x += direction * 3;
      if (x <= LEFT_X || x >= RIGHT_X) {
        x = clamp(x, LEFT_X, RIGHT_X);
        set_mood(TURN);
      }
      break;
    case ROLL:
      if (t < 10) x += direction * 2;
      else if (t >= 26) x -= direction * 2;
      x = clamp(x, LEFT_X, RIGHT_X);
      break;
    case FRIEND:
      other_x += other_dir * 2;
      if (other_dir * (x - other_x) <= 0) direction = other_dir;  // Watch them go.
      if (other_x < -CELL || other_x > 200) length = 0;
      break;
    case FIRE:
      if (t >= 25 && t < 52) {  // Running in circles, ablaze.
        x += direction * 6;
        if (x <= LEFT_X || x >= RIGHT_X) { x = clamp(x, LEFT_X, RIGHT_X); direction = -direction; }
      }
      break;
    default: break;
  }
}

static void animate(void *context) {
  (void)context;
  frame++;
  t++;
  step();
  if (t >= length) {
    if (mood == TURN) { direction = -direction; next_mood(); }
    else next_mood();
  }
  layer_mark_dirty(canvas);
  // Sleeping sheep breathe slowly; no need to redraw five times a second.
  animation_timer = app_timer_register(mood == SLEEP ? TICK_MS * 3 : TICK_MS, animate, NULL);
}

static void tick(struct tm *tm, TimeUnits units) {
  (void)units;
  bool was_night = night;
  update_time();
  face_minute();
  if (is_event(mood) && mood != TUMBLE) {
    // Let it finish.
  } else if (night && !was_night) {
    set_mood(DOZE);
  } else if (!night && was_night) {
    set_mood(STAND);
  } else if (tm->tm_min == 0 && tm->tm_hour == 21) {
    set_mood(BATH);
  } else if (tm->tm_min == 0 && !night) {
    set_mood(CHEER);  // Chime the hour.
  }
  layer_mark_dirty(canvas);
}

static void tap(AccelAxisType axis, int32_t dir) {
  (void)axis; (void)dir;
  // A wrist flick tosses Poe into the air, even out of sleep.
  if (face_settings.opt1 && mood != TUMBLE && mood != UFO && mood != BATH) set_mood(TUMBLE);
}

static void changed(void) {
  update_time();
  layer_mark_dirty(canvas);
}

static void init(void) {
  srand(time(NULL));
  // Clock as the watch has it, date as "Tue, Dec 8", weather on, wrist flicks and surprises on.
  face_init((FaceSettings){.clock = 0, .show_date = 1, .date_format = 1, .show_weather = 1, .opt1 = 1, .opt2 = 1}, changed);
  window = window_create();
  base = gbitmap_create_with_resource(RESOURCE_ID_POE);
  scratch = gbitmap_create_blank(GSize(CELL, CELL), GBitmapFormat8Bit);
  canvas = layer_create(layer_get_bounds(window_get_root_layer(window)));
  layer_set_update_proc(canvas, draw);
  layer_add_child(window_get_root_layer(window), canvas);
  update_time();
  set_mood(night ? SLEEP : WALK);
  tick_timer_service_subscribe(MINUTE_UNIT, tick);
  accel_tap_service_subscribe(tap);
  animation_timer = app_timer_register(TICK_MS, animate, NULL);
  window_stack_push(window, true);
}

static void deinit(void) {
  face_deinit();
  tick_timer_service_unsubscribe();
  accel_tap_service_unsubscribe();
  if (animation_timer) app_timer_cancel(animation_timer);
  layer_destroy(canvas);
  load_extra(NULL);
  if (scratch) gbitmap_destroy(scratch);
  if (base) gbitmap_destroy(base);
  window_destroy(window);
}

int main(void) { init(); app_event_loop(); deinit(); }
