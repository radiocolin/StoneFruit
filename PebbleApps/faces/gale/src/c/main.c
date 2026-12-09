// Gale: the wind where you are, as streaks blowing across the face, as fast,
// as long and as fierce in colour as the wind is strong. Flick your wrist and
// they blow for a few seconds. Its force on the Beaufort scale, in words.
#include <pebble.h>
#include "astro.h"
#include "health.h"
#include "face.h"

#define STREAKS 64
#define FRAME_MS 50
#define FRAMES 100

typedef struct {
  int16_t x, y;  // 1/16 pixel
  uint8_t speed; // 8ths
} Streak;

static Streak s_streaks[STREAKS];
static AppTimer *s_timer;
static int s_frames;

static const struct {
  uint8_t kph;
  const char *name;
} s_beaufort[] = {
  {1, "Calm"},         {6, "Light air"},  {12, "Light breeze"}, {20, "Gentle breeze"}, {29, "Moderate breeze"},
  {39, "Fresh breeze"}, {50, "Strong breeze"}, {62, "Near gale"}, {75, "Gale"}, {89, "Strong gale"},
  {103, "Storm"},       {118, "Violent storm"}, {255, "Hurricane force"},
};

static int prv_force(int kph) {
  for (int i = 0; i < 13; i++) if (kph < s_beaufort[i].kph) return i;
  return 12;
}

static GColor prv_force_color(int f) {
  static const uint8_t colors[] = {
    GColorLightGrayARGB8, GColorMintGreenARGB8, GColorMintGreenARGB8, GColorMediumAquamarineARGB8,
    GColorCyanARGB8, GColorVividCeruleanARGB8, GColorIcterineARGB8, GColorYellowARGB8,
    GColorChromeYellowARGB8, GColorOrangeARGB8, GColorRedARGB8, GColorFollyARGB8, GColorMagentaARGB8,
  };
  return (GColor){.argb = colors[f]};
}

static int prv_kph(void) { return face_has_weather() ? face_weather.wind_kph : 0; }

static void prv_seed(GRect b) {
  uint32_t s = 42;
  for (int i = 0; i < STREAKS; i++) {
    s_streaks[i].x = face_random(&s) % b.size.w * 16;
    s_streaks[i].y = face_random(&s) % b.size.h * 16;
    s_streaks[i].speed = 6 + face_random(&s) % 6;
  }
}

// Moves the streaks downwind, wrapping round the edges.
static void prv_step(GRect b, int frames) {
  int bearing = face_weather.wind_dir + 180;
  double kph = prv_kph();
  int vx = (int)(astro_sin(bearing) * (8 + kph * 1.4)), vy = (int)(-astro_cos(bearing) * (8 + kph * 1.4));
  int w = b.size.w * 16, h = b.size.h * 16;
  for (int i = 0; i < STREAKS; i++) {
    Streak *st = &s_streaks[i];
    st->x = ((st->x + vx * st->speed / 8 * frames) % w + w) % w;
    st->y = ((st->y + vy * st->speed / 8 * frames) % h + h) % h;
  }
}

static void prv_animate(void *data) {
  Layer *layer = face_layer();
  if (!layer) { s_timer = NULL; return; }
  prv_step(layer_get_bounds(layer), 1);
  layer_mark_dirty(layer);
  if (--s_frames > 0) s_timer = app_timer_register(FRAME_MS, prv_animate, NULL);
  else s_timer = NULL;
}

static void prv_blow(void) {
  if (!face_settings.opt1) return;
  s_frames = FRAMES;
  if (!s_timer) s_timer = app_timer_register(FRAME_MS, prv_animate, NULL);
}

static void prv_tick(struct tm *t) {
  Layer *layer = face_layer();
  if (layer && !s_timer) prv_step(layer_get_bounds(layer), 20);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  static bool seeded;
  if (!seeded) { prv_seed(b); seeded = true; }
  int kph = prv_kph();
  int force = prv_force(kph);
  GColor accent = prv_force_color(force);
  bool paper = face_settings.theme == 1;
  GColor fg = paper ? GColorBlack : GColorWhite;
  GColor dim = paper ? GColorDarkGray : GColorLightGray;

  if (paper) {
    graphics_context_set_fill_color(ctx, GColorWhite);
    graphics_fill_rect(ctx, b, 0, GCornerNone);
  } else {
    GColor deep = force >= 8 ? GColorBulgarianRose : force >= 5 ? GColorOxfordBlue : GColorBlack;
    face_gradient(ctx, b, deep, GColorBlack);
  }

  // The streaks: a bright head, a fading tail. They part around the time.
  int bearing = face_weather.wind_dir + 180;
  double ux = astro_sin(bearing), uy = -astro_cos(bearing);
  int len = 3 + (kph > 60 ? 60 : kph) * 2 / 3;
  GColor tail = paper ? face_mix(accent, GColorWhite, 120) : face_mix(accent, GColorBlack, 150);
  GColor head = paper ? face_mix(accent, GColorBlack, 80) : accent;
  GRect hole = GRect(10, 58, w - 20, face_health_shown() ? 126 : 112);
  for (int i = 0; i < STREAKS; i++) {
    GPoint p = GPoint(s_streaks[i].x / 16, s_streaks[i].y / 16);
    if (grect_contains_point(&hole, &p)) continue;
    int l = len * s_streaks[i].speed / 9;
    GPoint mid = GPoint(p.x - (int)(ux * l / 2), p.y - (int)(uy * l / 2));
    GPoint end = GPoint(p.x - (int)(ux * l), p.y - (int)(uy * l));
    graphics_context_set_stroke_color(ctx, tail);
    graphics_draw_line(ctx, end, mid);
    graphics_context_set_stroke_color(ctx, head);
    graphics_context_set_stroke_width(ctx, kph > 40 ? 2 : 1);
    graphics_draw_line(ctx, mid, p);
    graphics_context_set_stroke_width(ctx, 1);
  }

  char buf[40];
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, face_row(2, 22), GTextAlignmentCenter, dim);
  }
  face_time(buf, sizeof(buf), &tm);
  face_text(ctx, buf, FONT_KEY_ROBOTO_BOLD_SUBSET_49, GRect(0, 60, w, 56), GTextAlignmentCenter, fg);
  if (face_has_weather()) {
    face_text(ctx, s_beaufort[force].name, FONT_KEY_GOTHIC_24_BOLD, face_row(114, 28), GTextAlignmentCenter,
              paper ? face_mix(accent, GColorBlack, 100) : accent);
    snprintf(buf, sizeof(buf), "%s %d %s  ·  %d°", face_compass(face_weather.wind_dir), face_weather.wind,
             face_weather.wind_unit, face_weather.temp);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18, face_row(140, 22), GTextAlignmentCenter, dim);
  } else {
    face_text(ctx, "Waiting for the wind", FONT_KEY_GOTHIC_18, face_row(120, 22), GTextAlignmentCenter, dim);
  }

  face_draw_health(ctx, face_row(164, 20), FONT_KEY_GOTHIC_18, GTextAlignmentCenter, dim,
                   paper ? GColorRed : GColorFolly, GColorClear);

  // A compass: the arrow points where the wind blows.
  if (face_settings.opt2 && face_has_weather()) {
    GPoint c = GPoint(w / 2, b.size.h - 26);
    graphics_context_set_fill_color(ctx, paper ? GColorWhite : GColorBlack);
    graphics_fill_circle(ctx, c, 19);
    graphics_context_set_stroke_color(ctx, dim);
    graphics_draw_circle(ctx, c, 19);
    face_text(ctx, "N", FONT_KEY_GOTHIC_14_BOLD, GRect(c.x - 6, c.y - 20, 12, 14), GTextAlignmentCenter, GColorRed);
    GPoint tip = face_polar(c, 14, bearing), back = face_polar(c, -12, bearing);
    GPathInfo arrow = {4, (GPoint[]){tip, face_polar(back, 6, bearing + 90), face_polar(c, -6, bearing),
                                       face_polar(back, 6, bearing - 90)}};
    GPath *path = gpath_create(&arrow);
    graphics_context_set_fill_color(ctx, paper ? GColorBlack : accent);
    gpath_draw_filled(ctx, path);
    gpath_destroy(path);
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1},
    .draw = prv_draw,
    .tap = prv_blow,
    .tick = prv_tick,
    .changed = prv_blow,
  };
  face_main(&spec);
}
