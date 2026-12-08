// StoneFruit: a watchface drawn by a third-party (.pbw) app, which PebbleOS
// on the Apple Watch runs in its ARM interpreter. A peach for the hour, a
// pit orbiting for the minutes; shake the watch to see the accelerometer.
#include <pebble.h>

static Window *s_window;
static Layer *s_canvas;
static TextLayer *s_time;
static TextLayer *s_date;
static char s_time_buf[8];
static char s_date_buf[24];
static int s_shakes;

static void prv_draw(Layer *layer, GContext *ctx) {
  GRect b = layer_get_bounds(layer);
  GPoint c = GPoint(b.size.w / 2, b.size.h / 2 - 14);
  time_t now = time(NULL);
  struct tm *t = localtime(&now);

  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  // The fruit: the hour sweeps its blush.
  int r = b.size.w / 4;
  graphics_context_set_fill_color(ctx, PBL_IF_COLOR_ELSE(GColorRajah, GColorWhite));
  graphics_fill_circle(ctx, c, r);
  int32_t hour_angle = TRIG_MAX_ANGLE * ((t->tm_hour % 12) * 60 + t->tm_min) / 720;
  graphics_context_set_fill_color(ctx, PBL_IF_COLOR_ELSE(GColorSunsetOrange, GColorLightGray));
  graphics_fill_radial(ctx, GRect(c.x - r, c.y - r, 2 * r, 2 * r), GOvalScaleModeFitCircle, r / 2,
                       0, hour_angle);
  // The leaf.
  graphics_context_set_fill_color(ctx, PBL_IF_COLOR_ELSE(GColorIslamicGreen, GColorWhite));
  graphics_fill_rect(ctx, GRect(c.x - 2, c.y - r - 10, 4, 12), 1, GCornersAll);

  // The pit orbits with the minutes.
  int32_t min_angle = TRIG_MAX_ANGLE * t->tm_min / 60;
  int orbit = r + 14;
  GPoint pit = GPoint(c.x + sin_lookup(min_angle) * orbit / TRIG_MAX_RATIO,
                      c.y - cos_lookup(min_angle) * orbit / TRIG_MAX_RATIO);
  graphics_context_set_fill_color(ctx, PBL_IF_COLOR_ELSE(GColorWindsorTan, GColorWhite));
  graphics_fill_circle(ctx, pit, 6);

  if (s_shakes > 0) {
    graphics_context_set_stroke_color(ctx, GColorWhite);
    for (int i = 0; i < s_shakes && i < 12; i++) {
      graphics_draw_pixel(ctx, GPoint(8 + i * 6, 8));
      graphics_draw_circle(ctx, GPoint(8 + i * 6, 8), 2);
    }
  }
}

static void prv_tick(struct tm *t, TimeUnits changed) {
  strftime(s_time_buf, sizeof(s_time_buf), clock_is_24h_style() ? "%H:%M" : "%I:%M", t);
  strftime(s_date_buf, sizeof(s_date_buf), "%a %d %b", t);
  text_layer_set_text(s_time, s_time_buf[0] == '0' && !clock_is_24h_style() ? s_time_buf + 1 : s_time_buf);
  text_layer_set_text(s_date, s_date_buf);
  layer_mark_dirty(s_canvas);
}

static void prv_tap(AccelAxisType axis, int32_t direction) {
  s_shakes++;
  vibes_short_pulse();
  layer_mark_dirty(s_canvas);
}

static void prv_load(Window *window) {
  Layer *root = window_get_root_layer(window);
  GRect b = layer_get_bounds(root);
  s_canvas = layer_create(b);
  layer_set_update_proc(s_canvas, prv_draw);
  layer_add_child(root, s_canvas);

  s_time = text_layer_create(GRect(0, b.size.h - 62, b.size.w, 40));
  text_layer_set_background_color(s_time, GColorClear);
  text_layer_set_text_color(s_time, GColorWhite);
  text_layer_set_font(s_time, fonts_get_system_font(FONT_KEY_LECO_32_BOLD_NUMBERS));
  text_layer_set_text_alignment(s_time, GTextAlignmentCenter);
  layer_add_child(root, text_layer_get_layer(s_time));

  s_date = text_layer_create(GRect(0, b.size.h - 24, b.size.w, 22));
  text_layer_set_background_color(s_date, GColorClear);
  text_layer_set_text_color(s_date, PBL_IF_COLOR_ELSE(GColorRajah, GColorWhite));
  text_layer_set_font(s_date, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD));
  text_layer_set_text_alignment(s_date, GTextAlignmentCenter);
  layer_add_child(root, text_layer_get_layer(s_date));
}

static void prv_unload(Window *window) {
  text_layer_destroy(s_time);
  text_layer_destroy(s_date);
  layer_destroy(s_canvas);
}

int main(void) {
  s_window = window_create();
  window_set_window_handlers(s_window, (WindowHandlers){.load = prv_load, .unload = prv_unload});
  window_stack_push(s_window, true);
  time_t now = time(NULL);
  prv_tick(localtime(&now), MINUTE_UNIT);
  tick_timer_service_subscribe(MINUTE_UNIT, prv_tick);
  accel_tap_service_subscribe(prv_tap);
  app_event_loop();
  accel_tap_service_unsubscribe();
  tick_timer_service_unsubscribe();
  window_destroy(s_window);
}
