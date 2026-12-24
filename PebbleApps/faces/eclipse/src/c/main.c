// Eclipse: the sun is the hour hand and the moon the minute hand, on the same
// track. Eleven times a day the moon passes in front of the sun: the sky goes
// dark, the stars come out, and the corona shows. The sky between is the real
// one, by the sun's height where you are; the moon is in its real phase.
#include <pebble.h>
#include "astro.h"
#include "face.h"

#define CX 100
#define CY (face_height() / 2)
#define TRACK 64
#define SUN_R 20
#define MOON_R 19

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  GPoint c = GPoint(CX, CY);

  double hour = (tm.tm_hour % 12) * 30 + tm.tm_min * 0.5;
  double minute = tm.tm_min * 6;
  GPoint sun = face_polar(c, TRACK, hour), moon = face_polar(c, TRACK, minute);
  int dx = sun.x - moon.x, dy = sun.y - moon.y;
  int dist = (int)astro_sqrt(dx * dx + dy * dy);
  // 0 apart, 255 the moon right over the sun.
  int cover = dist >= SUN_R + MOON_R ? 0 : 255 - dist * 255 / (SUN_R + MOON_R);

  // The sky.
  double alt = astro_sun_alt(now, face_lat(), face_lon());
  GColor top, bottom;
  if (face_settings.theme == 1 || alt < -12) { top = GColorBlack; bottom = GColorOxfordBlue; }
  else if (alt < -4) { top = GColorOxfordBlue; bottom = GColorImperialPurple; }
  else if (alt < 4) { top = GColorDukeBlue; bottom = GColorOrange; }
  else { top = GColorCobaltBlue; bottom = GColorPictonBlue; }
  // Totality darkens it.
  top = face_mix(top, GColorBlack, cover);
  bottom = face_mix(bottom, GColorBlack, cover * 3 / 4);
  face_gradient(ctx, b, top, bottom);
  bool dark = gcolor_equal(top, GColorBlack) || cover > 150;
  if (dark) face_draw_stars(ctx, b, cover > 150 ? 50 : 30, 9, GColorLightGray);

  // The track and the hours.
  graphics_context_set_stroke_color(ctx, face_mix(bottom, GColorWhite, 80));
  graphics_draw_circle(ctx, c, TRACK);
  for (int h = 0; h < 12; h++) {
    GPoint p = face_polar(c, TRACK + 30, h * 30);
    graphics_context_set_fill_color(ctx, h % 3 ? face_mix(bottom, GColorWhite, 140) : GColorWhite);
    graphics_fill_circle(ctx, p, h % 3 ? 1 : 2);
  }

  // The sun, its glow, and in eclipse its corona.
  if (cover > 120) {
    face_glow(ctx, sun, SUN_R - 2, SUN_R + 26, GColorCeleste, cover);
    graphics_context_set_stroke_color(ctx, GColorWhite);
    for (int i = 0; i < 16; i++) {
      int len = 6 + (i * 7) % 11;
      graphics_draw_line(ctx, face_polar(sun, SUN_R + 1, i * 22.5), face_polar(sun, SUN_R + len * cover / 255, i * 22.5));
    }
  } else {
    face_glow(ctx, sun, SUN_R - 4, SUN_R + 18, GColorYellow, 200 - cover);
  }
  graphics_context_set_fill_color(ctx, GColorYellow);
  graphics_fill_circle(ctx, sun, SUN_R);
  graphics_context_set_fill_color(ctx, GColorPastelYellow);
  graphics_fill_circle(ctx, sun, SUN_R - 6);
  graphics_context_set_fill_color(ctx, GColorWhite);
  graphics_fill_circle(ctx, sun, SUN_R - 12);

  // The moon: in its phase when apart, dark against the sun when near.
  double phase = astro_moon_phase(now);
  if (cover > 0) {
    graphics_context_set_fill_color(ctx, GColorBlack);
    graphics_fill_circle(ctx, moon, MOON_R);
    if (cover > 200) {
      // The diamond ring.
      GPoint edge = face_polar(moon, MOON_R, astro_atan2(dx, -dy));
      face_glow(ctx, edge, 1, 9, GColorWhite, 255);
    }
  } else {
    face_glow(ctx, moon, MOON_R - 2, MOON_R + 8, GColorLightGray, (int)(astro_moon_lit(now) * 120));
    face_draw_moon(ctx, moon, MOON_R, phase, GColorWhite, face_mix(top, GColorBlack, 128), face_lat() < 0);
    graphics_context_set_stroke_color(ctx, GColorDarkGray);
    graphics_draw_circle(ctx, moon, MOON_R);
  }

  // Above: the date and the weather. Below: the time, or the next eclipse.
  char buf[40];
  GColor text = GColorWhite;
  // Inside the screen's rounded corners.
  int edge = face_inset(12, 14);
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(edge, 6, 110, 22), GTextAlignmentLeft, text);
  }
  if (face_has_weather()) {
    face_temp(buf, sizeof(buf), face_weather.temp);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(w - 54 - edge, 6, 54, 22), GTextAlignmentRight, text);
    face_draw_cond(ctx, GPoint(w - 58 - edge, 18), 16, face_weather.cond, text);
  }
  int by = b.size.h - 30;
  int in = face_inset(by + 6, 14);
  if (face_settings.opt1) {
    face_time(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(in, by, 80, 22), GTextAlignmentLeft, text);
  }
  if (face_settings.opt2) {
    // The hands meet every 12/11 hours from 12:00.
    int into = (tm.tm_hour % 12) * 60 + tm.tm_min;
    int k = into * 11 / 720 + 1;
    int at = k * 720 / 11;
    if (cover > 200) {
      snprintf(buf, sizeof(buf), "Totality");
    } else {
      time_t when = now - into * 60 - tm.tm_sec + at * 60;
      char clock[8];
      face_clock_at(clock, sizeof(clock), when);
      snprintf(buf, sizeof(buf), "Next eclipse %s", clock);
    }
    face_text(ctx, buf, FONT_KEY_GOTHIC_18, GRect(w - 144 - in, by, 144, 22), GTextAlignmentRight, face_mix(text, bottom, 60));
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 1, .opt2 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
