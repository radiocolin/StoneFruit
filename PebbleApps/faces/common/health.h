// Today's steps and the heart rate, for faces that show them: their settings' Health toggles
// turn each on. Only faces that include this use the health API, and only they declare Health
// in build.py.
#pragma once
#include "face.h"

// Whether the settings show either.
static inline bool face_health_shown(void) { return face_settings.show_steps || face_settings.show_hr; }

// Asked of the health service at most every 30 seconds: Poe draws five times a second.
static int s_health_steps, s_health_hr;
static time_t s_health_at;

static inline void prv_health_read(void) {
  time_t now = time(NULL);
  if (s_health_at && now - s_health_at < 30 && now >= s_health_at) return;
  s_health_at = now;
  s_health_steps = (int)health_service_sum_today(HealthMetricStepCount);
  s_health_hr = (int)health_service_peek_current_value(HealthMetricHeartRateBPM);
}

// Today's steps, as "8,412".
static inline void face_steps_text(char *buf, size_t n) {
  prv_health_read();
  int s = s_health_steps;
  if (s < 0) s = 0;
  if (s >= 1000) snprintf(buf, n, "%d,%03d", s / 1000, s % 1000);
  else snprintf(buf, n, "%d", s);
}

// The heart rate measured in the last 15 minutes, or 0.
static inline int face_heart_rate(void) {
  prv_health_read();
  return s_health_hr;
}

static inline void prv_health_heart(GContext *ctx, int x, int y, GColor color) {
  // 9 x 8: two lobes and a point.
  graphics_context_set_fill_color(ctx, color);
  graphics_fill_circle(ctx, GPoint(x + 2, y + 2), 2);
  graphics_fill_circle(ctx, GPoint(x + 6, y + 2), 2);
  graphics_fill_rect(ctx, GRect(x, y + 2, 9, 2), 0, GCornerNone);
  for (int i = 0; i < 4; i++) graphics_fill_rect(ctx, GRect(x + 1 + i, y + 4 + i, 7 - 2 * i, 1), 0, GCornerNone);
}

static inline void prv_health_feet(GContext *ctx, int x, int y, GColor color) {
  // 9 x 11: two footprints, sole and heel, the right one ahead.
  static const char *const foot[] = {".###.", "#####", "#####", ".###.", ".....", ".##..", ".##.."};
  graphics_context_set_fill_color(ctx, color);
  for (int r = 0; r < 7; r++) {
    for (int c = 0; c < 5; c++) {
      if (foot[r][c] != '#') continue;
      graphics_fill_rect(ctx, GRect(x + c, y + 4 + r, 1, 1), 0, GCornerNone);
      graphics_fill_rect(ctx, GRect(x + 4 + c, y + r, 1, 1), 0, GCornerNone);
    }
  }
}

// The steps and heart rate as the settings ask, each after its icon, aligned in a row. `shadow`,
// unless clear, is drawn a pixel down and right behind it all. Returns false with neither on.
static inline bool face_draw_health(GContext *ctx, GRect box, const char *font, GTextAlignment align, GColor color,
                                    GColor heart, GColor shadow) {
  if (!face_health_shown()) return false;
  GFont f = fonts_get_system_font(font);
  char steps[12] = "", bpm[8] = "";
  if (face_settings.show_steps) face_steps_text(steps, sizeof(steps));
  if (face_settings.show_hr) {
    int hr = face_heart_rate();
    if (hr > 0) snprintf(bpm, sizeof(bpm), "%d", hr);
    else snprintf(bpm, sizeof(bpm), "--");
  }
  GRect measure = GRect(0, 0, 200, box.size.h);
  int sw = steps[0] ? graphics_text_layout_get_content_size(steps, f, measure, GTextOverflowModeFill, GTextAlignmentLeft).w : 0;
  int hw = bpm[0] ? graphics_text_layout_get_content_size(bpm, f, measure, GTextOverflowModeFill, GTextAlignmentLeft).w : 0;
  const int icon = 9, gap = 4, between = 12;
  int total = (steps[0] ? icon + gap + sw : 0) + (steps[0] && bpm[0] ? between : 0) + (bpm[0] ? icon + gap + hw : 0);
  int x = box.origin.x;
  if (align == GTextAlignmentCenter) x += (box.size.w - total) / 2;
  else if (align == GTextAlignmentRight) x += box.size.w - total;
  // The icons sit on the middle of the text's lowercase.
  int line = graphics_text_layout_get_content_size("0", f, measure, GTextOverflowModeFill, GTextAlignmentLeft).h;
  int iy = box.origin.y + line / 2 + 1;
  bool shaded = !gcolor_equal(shadow, GColorClear);
  for (int pass = shaded ? 0 : 1; pass < 2; pass++) {
    int d = pass ? 0 : 1, cx = x + d;
    GColor tc = pass ? color : shadow;
    graphics_context_set_text_color(ctx, tc);
    if (steps[0]) {
      prv_health_feet(ctx, cx, iy - 5 + d, tc);
      cx += icon + gap;
      graphics_draw_text(ctx, steps, f, GRect(cx, box.origin.y + d, sw + 2, box.size.h), GTextOverflowModeFill,
                         GTextAlignmentLeft, NULL);
      cx += sw + between;
    }
    if (bpm[0]) {
      prv_health_heart(ctx, cx, iy - 3 + d, pass ? heart : shadow);
      cx += icon + gap;
      graphics_context_set_text_color(ctx, tc);
      graphics_draw_text(ctx, bpm, f, GRect(cx, box.origin.y + d, hw + 2, box.size.h), GTextOverflowModeFill,
                         GTextAlignmentLeft, NULL);
    }
  }
  return true;
}

// The steps and heart rate in words, for Almanac: "8,412 steps so far today, and a pulse of 72."
// Empty with neither on.
static inline void face_health_words(char *buf, size_t n) {
  buf[0] = 0;
  char steps[12] = "";
  if (face_settings.show_steps) face_steps_text(steps, sizeof(steps));
  int hr = face_settings.show_hr ? face_heart_rate() : 0;
  const char *plural = strcmp(steps, "1") ? "s" : "";
  if (steps[0] && hr > 0) snprintf(buf, n, "%s step%s so far today, and a pulse of %d.", steps, plural, hr);
  else if (steps[0]) snprintf(buf, n, "%s step%s so far today.", steps, plural);
  else if (hr > 0) snprintf(buf, n, "A pulse of %d.", hr);
}
