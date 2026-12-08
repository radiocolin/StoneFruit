// Poe from STRAY SHEEP The Screen Mate, wandering a meadow under the time of day.
#include <pebble.h>

// Sprite sheet: 40×40 cells. Rows 0 and 1 face left and right: frames 0–1
// head tucked (asleep), 2–5 walking, 6 standing, 7 blinking. Row 2 faces
// front: 0, 1, 5 and 7 awake, 2 and 4 drowsy, 3 eyes shut, 6 bleating.
#define CELL 40
#define LEFT_X 4
#define RIGHT_X 156
#define TICK_MS 200

typedef enum { WALK, STAND, FRONT, BAA, JUMP, DOZE, SLEEP } Mood;

static Window *window;
static Layer *canvas;
static GBitmap *sprites;
static AppTimer *animation_timer;
static char time_text[8], date_text[24];
static int minutes;  // Since midnight.
static bool night;  // Poe's bedtime, 22:00–06:00.

static Mood mood = WALK;
static int x = 80, direction = -1, ticks_left = 30, frame;

static int roll(int n) { return rand() % n; }

static void set_mood(Mood next) {
  mood = next;
  frame = 0;
  switch (next) {
    case WALK: ticks_left = 15 + roll(40); if (roll(3) == 0) direction = -direction; break;
    case STAND: ticks_left = 8 + roll(12); break;
    case FRONT: ticks_left = 12 + roll(20); break;
    case BAA: ticks_left = 10; break;
    case JUMP: ticks_left = 8; break;
    case DOZE: ticks_left = 14; break;
    case SLEEP: ticks_left = 60 + roll(90); break;
  }
}

static void next_mood(void) {
  if (night) {
    set_mood(mood == SLEEP ? (roll(4) == 0 ? STAND : SLEEP) : (mood == DOZE ? SLEEP : DOZE));
    return;
  }
  int r = roll(20);
  if (mood != WALK) set_mood(r < 13 ? WALK : r < 16 ? FRONT : STAND);
  else set_mood(r < 7 ? STAND : r < 13 ? FRONT : r < 15 ? BAA : r < 16 ? DOZE : WALK);
}

static void update_time(void) {
  time_t now = time(NULL);
  struct tm *t = localtime(&now);
  bool h24 = clock_is_24h_style();
  strftime(time_text, sizeof(time_text), h24 ? "%H:%M" : "%I:%M", t);
  if (!h24 && time_text[0] == '0') memmove(time_text, time_text + 1, strlen(time_text));
  size_t n = strftime(date_text, sizeof(date_text), "%A, %B ", t);
  snprintf(date_text + n, sizeof(date_text) - n, "%d", t->tm_mday);
  minutes = t->tm_hour * 60 + t->tm_min;
  night = t->tm_hour >= 22 || t->tm_hour < 6;
}

// ── Scene ─────────────────────────────────────────────────────────────────

typedef enum { DAWN, DAY, DUSK, NIGHT } Period;

static Period period(void) {
  int h = minutes / 60;
  return h < 5 || h >= 20 ? NIGHT : h < 7 ? DAWN : h < 18 ? DAY : DUSK;
}

// Four bands of sky, top to bottom, dithered into one another.
static void sky(GContext *ctx, GRect bounds, Period p) {
  static const uint8_t bands[4][4][3] = {
    [DAWN] = {{85, 0, 170}, {170, 85, 170}, {255, 170, 85}, {255, 255, 170}},
    [DAY] = {{0, 85, 170}, {0, 170, 255}, {85, 170, 255}, {170, 255, 255}},
    [DUSK] = {{0, 0, 85}, {85, 0, 85}, {170, 0, 85}, {255, 85, 0}},
    [NIGHT] = {{0, 0, 0}, {0, 0, 0}, {0, 0, 85}, {0, 0, 85}},
  };
  int h = 46;
  for (int i = 0; i < 4; i++) {
    const uint8_t *c = bands[p][i];
    graphics_context_set_fill_color(ctx, GColorFromRGB(c[0], c[1], c[2]));
    graphics_fill_rect(ctx, GRect(0, i * h, bounds.size.w, i == 3 ? bounds.size.h - 3 * h : h), 0, GCornerNone);
  }
  for (int i = 1; i < 4; i++) {
    const uint8_t *c = bands[p][i];
    graphics_context_set_stroke_color(ctx, GColorFromRGB(c[0], c[1], c[2]));
    for (int row = 0; row < 4; row++) {
      int y = i * h - 4 + row, step = row < 2 ? 4 : 2;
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

// Sun by day (06:00–20:00) and moon by night, rising over the left hill.
static void sky_body(GContext *ctx, Period p) {
  bool sun = p != NIGHT;
  int span = sun ? 14 * 60 : 10 * 60, since = sun ? minutes - 6 * 60 : (minutes - 20 * 60 + 24 * 60) % (24 * 60);
  if (since < 0 || since > span) return;
  int32_t s = sin_lookup(TRIG_MAX_ANGLE / 2 * since / span);
  GPoint at = GPoint(16 + 168 * since / span, 182 - 96 * s / TRIG_MAX_RATIO);
  if (sun) {
    graphics_context_set_fill_color(ctx, p == DAY ? GColorIcterine : GColorRajah);
    graphics_fill_circle(ctx, at, 15);
    graphics_context_set_fill_color(ctx, p == DAY ? GColorYellow : GColorIcterine);
    graphics_fill_circle(ctx, at, 11);
  } else {
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_circle(ctx, at, 10);
    graphics_context_set_fill_color(ctx, GColorLightGray);
    graphics_fill_circle(ctx, GPoint(at.x - 3, at.y - 2), 3);
    graphics_fill_circle(ctx, GPoint(at.x + 4, at.y + 3), 2);
    graphics_fill_circle(ctx, GPoint(at.x - 1, at.y + 5), 1);
  }
}

static void clouds(GContext *ctx, Period p) {
  if (p == NIGHT) return;
  static const int8_t ys[] = {96, 124, 110};
  static const uint8_t pace[] = {9, 5, 7}, start[] = {0, 110, 200};
  graphics_context_set_fill_color(ctx, p == DAY ? GColorWhite : GColorMelon);
  for (int i = 0; i < 3; i++) {
    int cx = (start[i] + frame / pace[i]) % 260 - 30, cy = ys[i];
    graphics_fill_circle(ctx, GPoint(cx, cy), 7);
    graphics_fill_circle(ctx, GPoint(cx + 9, cy - 4), 9);
    graphics_fill_circle(ctx, GPoint(cx + 19, cy), 7);
    graphics_fill_rect(ctx, GRect(cx, cy, 20, 8), 3, GCornersBottom);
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

static void hills(GContext *ctx, Period p) {
  bool dark = p == NIGHT, dim = p == DAWN || p == DUSK;
  graphics_context_set_fill_color(ctx, dark ? GColorDarkGreen : dim ? GColorArmyGreen : GColorMayGreen);
  graphics_fill_circle(ctx, GPoint(30, 290), 130);
  graphics_context_set_fill_color(ctx, dark ? GColorMidnightGreen : dim ? GColorDarkGreen : GColorIslamicGreen);
  graphics_fill_circle(ctx, GPoint(190, 280), 110);
  GColor meadow = dark ? GColorDarkGreen : dim ? GColorArmyGreen : GColorKellyGreen;
  graphics_context_set_fill_color(ctx, meadow);
  graphics_fill_circle(ctx, GPoint(MEADOW_CX, MEADOW_CY), MEADOW_R);
  // Tufts and flowers scattered over the meadow.
  static const GPoint tufts[] = {{18, 212}, {52, 204}, {88, 216}, {126, 206}, {162, 214}, {186, 204}, {36, 222}, {140, 222}};
  graphics_context_set_stroke_color(ctx, dark ? GColorBlack : GColorDarkGreen);
  for (unsigned i = 0; i < ARRAY_LENGTH(tufts); i++) {
    GPoint t = tufts[i];
    graphics_draw_line(ctx, GPoint(t.x - 2, t.y - 3), t);
    graphics_draw_line(ctx, GPoint(t.x, t.y - 4), t);
    graphics_draw_line(ctx, GPoint(t.x + 2, t.y - 3), t);
  }
  if (dark) return;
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

// ── Poe ───────────────────────────────────────────────────────────────────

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
    int phase = (frame + i * 8) % 24;
    int zx = poe.origin.x + 20 + side * (8 + phase), zy = poe.origin.y + 6 - phase;
    graphics_draw_text(ctx, z[i], fonts[phase / 8], GRect(zx - 10, zy - 8, 20, 26), GTextOverflowModeFill, GTextAlignmentCenter, NULL);
  }
}

static GPoint cell(void) {
  int row = direction < 0 ? 0 : 1;
  switch (mood) {
    case WALK: return GPoint(2 + frame % 4, row);
    case STAND: return GPoint(frame % 10 == 9 ? 7 : 6, row);
    case FRONT: {
      static const int8_t look[] = {0, 0, 0, 1, 1, 0, 3, 0, 0, 7, 7, 5, 5, 0, 0, 3};
      return GPoint(look[frame % 16], 2);
    }
    case BAA: return GPoint(6, 2);
    case JUMP: return GPoint(4, row);
    case DOZE: {
      static const int8_t drowse[] = {0, 2, 4, 2, 4, 3, 4, 3, 3, 3, 3, 3, 3, 3};
      return GPoint(drowse[frame < 14 ? frame : 13], 2);
    }
    case SLEEP: return GPoint((frame / 6) % 2, row);
  }
  return GPoint(6, row);
}

static void draw_poe(GContext *ctx) {
  if (!sprites) return;
  GPoint c = cell();
  int lift = 0;
  if (mood == JUMP) { int t = 8 - ticks_left; lift = t * (8 - t); }  // 0 → 16 → 0
  int floor = ground(x + CELL / 2);
  GRect at = GRect(x, floor - CELL + 3 - lift, CELL, CELL);
  // A shadow on the grass so Poe looks planted (or airborne).
  graphics_context_set_fill_color(ctx, period() == NIGHT ? GColorBlack : GColorDarkGreen);
  int sw = 28 - lift / 2;
  graphics_fill_rect(ctx, GRect(x + (CELL - sw) / 2, floor, sw, 3), 1, GCornersAll);
  GBitmap *sprite = gbitmap_create_as_sub_bitmap(sprites, GRect(c.x * CELL, c.y * CELL, CELL, CELL));
  if (sprite) {
    graphics_context_set_compositing_mode(ctx, GCompOpSet);
    graphics_draw_bitmap_in_rect(ctx, sprite, at);
    gbitmap_destroy(sprite);
  }
  if (mood == BAA) speech(ctx, at, "Baa!", true);
  if (mood == SLEEP || (mood == DOZE && frame >= 6)) zzz(ctx, at);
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
  sky(ctx, bounds, p);
  if (p == NIGHT) stars(ctx);
  sky_body(ctx, p);
  clouds(ctx, p);
  hills(ctx, p);
  shadowed_text(ctx, time_text, fonts_get_system_font(FONT_KEY_BITHAM_42_BOLD), GRect(0, 6, bounds.size.w, 50), 2);
  shadowed_text(ctx, date_text, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD), GRect(0, 54, bounds.size.w, 24), 1);
  draw_poe(ctx);
}

// ── Behaviour ─────────────────────────────────────────────────────────────

static void animate(void *context) {
  (void)context;
  frame++;
  if (mood == WALK) {
    x += direction * 3;
    if (x <= LEFT_X || x >= RIGHT_X) {
      x = x <= LEFT_X ? LEFT_X : RIGHT_X;
      direction = -direction;
      set_mood(roll(2) ? STAND : FRONT);
    }
  }
  if (--ticks_left <= 0) {
    if (mood == JUMP) set_mood(BAA);
    else next_mood();
  }
  layer_mark_dirty(canvas);
  // Sleeping sheep breathe slowly; no need to redraw five times a second.
  animation_timer = app_timer_register(mood == SLEEP ? TICK_MS * 3 : TICK_MS, animate, NULL);
}

static void tick(struct tm *t, TimeUnits units) {
  (void)units;
  bool was_night = night;
  update_time();
  if (night && !was_night && mood != SLEEP) set_mood(DOZE);
  if (!night && was_night) set_mood(STAND);
  else if (t->tm_min == 0 && !night) set_mood(BAA);  // Chime the hour.
  layer_mark_dirty(canvas);
}

static void tap(AccelAxisType axis, int32_t dir) {
  (void)axis; (void)dir;
  if (mood != JUMP) set_mood(JUMP);  // A wrist flick startles Poe, even out of sleep.
}

static void init(void) {
  srand(time(NULL));
  window = window_create();
  sprites = gbitmap_create_with_resource(RESOURCE_ID_POE);
  canvas = layer_create(layer_get_bounds(window_get_root_layer(window)));
  layer_set_update_proc(canvas, draw);
  layer_add_child(window_get_root_layer(window), canvas);
  update_time();
  if (night) set_mood(SLEEP);
  tick_timer_service_subscribe(MINUTE_UNIT, tick);
  accel_tap_service_subscribe(tap);
  animation_timer = app_timer_register(TICK_MS, animate, NULL);
  window_stack_push(window, true);
}

static void deinit(void) {
  tick_timer_service_unsubscribe();
  accel_tap_service_unsubscribe();
  if (animation_timer) app_timer_cancel(animation_timer);
  layer_destroy(canvas);
  if (sprites) gbitmap_destroy(sprites);
  window_destroy(window);
}

int main(void) { init(); app_event_loop(); deinit(); }
