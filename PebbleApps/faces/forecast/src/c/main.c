// Forecast: a clock whose rim is the next twelve hours. Each hour's place on
// the dial is coloured by how warm it will be, and the ring inside it by the
// chance of rain, so the hour hand sweeps into the weather to come.
#include <pebble.h>
#include "face.h"
#include "health.h"

#define CX 100
#define CY (face_height() / 2)
// Inside the sides the watch shows.
#define R 84

static GColor prv_rain(int p) {
  if (p < 15) return GColorClear;
  if (p < 35) return GColorCeleste;
  if (p < 60) return GColorPictonBlue;
  if (p < 85) return GColorVividCerulean;
  return GColorBlue;
}

static void prv_hand(GContext *ctx, GPoint c, int len, double deg, int width, GColor color, GColor edge) {
  GPoint tip = face_polar(c, len, deg);
  graphics_context_set_stroke_color(ctx, edge);
  graphics_context_set_stroke_width(ctx, width + 2);
  graphics_draw_line(ctx, c, tip);
  graphics_context_set_stroke_color(ctx, color);
  graphics_context_set_stroke_width(ctx, width);
  graphics_draw_line(ctx, c, tip);
  graphics_context_set_stroke_width(ctx, 1);
}

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  int w = b.size.w;
  time_t now = face_now();
  struct tm tm = *localtime(&now);
  bool light = face_settings.theme == 1;
  GColor bg = light ? GColorWhite : GColorBlack;
  GColor fg = light ? GColorBlack : GColorWhite;
  GColor dim = light ? GColorDarkGray : GColorLightGray;
  GColor track = light ? GColorLightGray : GColorDarkGray;
  GPoint c = GPoint(CX, CY);
  GRect outer = GRect(CX - R, CY - R, 2 * R, 2 * R);
  GRect inner = grect_inset(outer, GEdgeInsets(17));

  graphics_context_set_fill_color(ctx, bg);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  // The empty dial.
  graphics_context_set_fill_color(ctx, track);
  graphics_fill_radial(ctx, outer, GOvalScaleModeFitCircle, 15, 0, TRIG_MAX_ANGLE);

  bool weather = face_has_weather();
  int rain_at = -1;
  if (weather) {
    // The hours from now on: those already past are left out.
    time_t hour0 = now - now % 3600;
    int skip = (int)((hour0 - face_weather.hourly_start) / 3600);
    if (skip < 0) skip = 0;
    for (int i = skip; i < FACE_HOURS; i++) {
      time_t at = face_weather.hourly_start + i * 3600;
      struct tm *ht = localtime(&at);
      int h = ht->tm_hour % 12;
      int32_t a0 = TRIG_MAX_ANGLE * h / 12, a1 = TRIG_MAX_ANGLE * (h + 1) / 12;
      int16_t temp = face_weather.hourly_temp[i];
      graphics_context_set_fill_color(ctx, face_temp_color(face_celsius(temp)));
      graphics_fill_radial(ctx, outer, GOvalScaleModeFitCircle, 15, a0 + 80, a1 - 80);
      // The rain inside it.
      int p = face_weather.hourly_precip[i];
      GColor rc = prv_rain(p);
      if (!gcolor_equal(rc, GColorClear)) {
        graphics_context_set_fill_color(ctx, rc);
        graphics_fill_radial(ctx, inner, GOvalScaleModeFitCircle, 2 + p / 15, a0 + 80, a1 - 80);
      }
      if (rain_at < 0 && p >= 40) rain_at = i;
      char t[6];
      snprintf(t, sizeof(t), "%d", temp);
      GPoint lp = face_polar(c, R - 8, (h + 0.5) * 30);
      face_text(ctx, t, FONT_KEY_GOTHIC_14_BOLD, GRect(lp.x - 14, lp.y - 10, 28, 16), GTextAlignmentCenter, GColorBlack);
    }
  }

  // Hour ticks.
  graphics_context_set_stroke_color(ctx, bg);
  graphics_context_set_stroke_width(ctx, 2);
  for (int h = 0; h < 12; h++) {
    graphics_draw_line(ctx, face_polar(c, R - 16, h * 30), face_polar(c, R + 1, h * 30));
  }
  graphics_context_set_stroke_width(ctx, 1);
  graphics_context_set_fill_color(ctx, dim);
  for (int m = 0; m < 60; m++) {
    if (m % 5) graphics_fill_rect(ctx, GRect(face_polar(c, R - 24, m * 6).x, face_polar(c, R - 24, m * 6).y, 1, 1), 0, GCornerNone);
  }

  // Now: the weather in the middle.
  char buf[32];
  if (weather) {
    face_draw_cond(ctx, GPoint(CX - 26, CY + 28), 22, face_weather.cond, dim);
    snprintf(buf, sizeof(buf), "%d°", face_weather.temp);
    face_text(ctx, buf, FONT_KEY_GOTHIC_28_BOLD, GRect(CX - 12, CY + 12, 60, 32), GTextAlignmentLeft, fg);
  }
  if (face_settings.show_date) {
    face_date(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(CX - 50, CY - 50, 100, 22), GTextAlignmentCenter, dim);
  }

  face_draw_health(ctx, GRect(CX - 50, CY + 40, 100, 18), FONT_KEY_GOTHIC_14_BOLD, GTextAlignmentCenter, dim,
                   GColorFolly, GColorClear);

  // The hands.
  double minute = tm.tm_min * 6 + tm.tm_sec * 0.1;
  double hour = (tm.tm_hour % 12) * 30 + tm.tm_min * 0.5;
  prv_hand(ctx, c, 52, hour, 6, fg, bg);
  prv_hand(ctx, c, 74, minute, 4, fg, bg);
  graphics_context_set_fill_color(ctx, GColorOrange);
  graphics_fill_circle(ctx, c, 5);
  graphics_context_set_fill_color(ctx, bg);
  graphics_fill_circle(ctx, c, 2);

  // The corners: the time in figures, the day's range and the next rain.
  if (face_settings.opt1) {
    face_time(buf, sizeof(buf), &tm);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(face_inset(10, 14), 4, 80, 22), GTextAlignmentLeft, fg);
  }
  if (weather) {
    snprintf(buf, sizeof(buf), "%d° / %d°", face_weather.high, face_weather.low);
    face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, GRect(w - 80 - face_inset(10, 14), 4, 80, 22), GTextAlignmentRight, dim);
    if (face_settings.opt2) {
      if (rain_at >= 0) {
        char when[12];
        face_clock_at(when, sizeof(when), face_weather.hourly_start + rain_at * 3600);
        snprintf(buf, sizeof(buf), "%s %d%% at %s", face_weather.cond == CondSnow ? "Snow" : "Rain",
                 face_weather.hourly_precip[rain_at], when);
      } else {
        snprintf(buf, sizeof(buf), "Dry for 12 hours");
      }
      face_text(ctx, buf, FONT_KEY_GOTHIC_18_BOLD, face_row(b.size.h - 28, 22), GTextAlignmentCenter,
                rain_at >= 0 ? GColorVividCerulean : dim);
    }
  }
}

int main(void) {
  static const FaceSpec spec = {
    .defaults = {.show_date = 1, .show_weather = 1, .theme = 0, .opt1 = 0, .opt2 = 1},
    .draw = prv_draw,
  };
  face_main(&spec);
}
