#include "face.h"
#include "astro.h"

FaceSettings face_settings;
FaceWeather face_weather;
FaceTide face_tide;

#define KEY_SETTINGS 1
#define KEY_WEATHER 2
#define KEY_LOCATION 3
#define KEY_TIDE 4

typedef struct {
  int32_t lat, lon;  // degrees x 10000
  bool valid;
} Location;

static Location s_location;
static void (*s_changed)(void);
static time_t s_requested;
static const FaceSpec *s_spec;

bool face_message_int(DictionaryIterator *it, uint32_t key, int32_t *out) {
  Tuple *t = dict_find(it, key);
  if (!t) return false;
  switch (t->type) {
    case TUPLE_INT: *out = t->length == 1 ? t->value->int8 : t->length == 2 ? t->value->int16 : t->value->int32; break;
    case TUPLE_UINT: *out = t->length == 1 ? t->value->uint8 : t->length == 2 ? t->value->uint16 : (int32_t)t->value->uint32; break;
    case TUPLE_CSTRING: *out = atoi(t->value->cstring); break;
    default: return false;
  }
  return true;
}

static void prv_string(DictionaryIterator *it, uint32_t key, char *buf, size_t n) {
  Tuple *t = dict_find(it, key);
  if (t && t->type == TUPLE_CSTRING) {
    strncpy(buf, t->value->cstring, n - 1);
    buf[n - 1] = 0;
  }
}

static void prv_bytes(DictionaryIterator *it, uint32_t key, uint8_t *buf, size_t n) {
  Tuple *t = dict_find(it, key);
  if (t && t->type == TUPLE_BYTE_ARRAY) memcpy(buf, t->value->data, t->length < n ? t->length : n);
}

static void prv_inbox(DictionaryIterator *it, void *context) {
  int32_t v;
  bool settings = false, weather = false;
  uint8_t *fields[] = {&face_settings.clock, &face_settings.show_date, &face_settings.date_format,
                       &face_settings.show_weather, &face_settings.theme, &face_settings.opt1,
                       &face_settings.opt2, &face_settings.opt3, &face_settings.show_steps,
                       &face_settings.show_hr};
  uint32_t keys[] = {MESSAGE_KEY_Clock, MESSAGE_KEY_ShowDate, MESSAGE_KEY_DateFormat,
                     MESSAGE_KEY_ShowWeather, MESSAGE_KEY_Theme, MESSAGE_KEY_Opt1,
                     MESSAGE_KEY_Opt2, MESSAGE_KEY_Opt3, MESSAGE_KEY_ShowSteps,
                     MESSAGE_KEY_ShowHeartRate};
  for (size_t i = 0; i < ARRAY_LENGTH(keys); i++) {
    if (face_message_int(it, keys[i], &v)) { *fields[i] = (uint8_t)v; settings = true; }
  }
  int32_t lat, lon;
  if (face_message_int(it, MESSAGE_KEY_Lat, &lat) && face_message_int(it, MESSAGE_KEY_Lon, &lon)) {
    s_location = (Location){.lat = lat, .lon = lon, .valid = true};
    persist_write_data(KEY_LOCATION, &s_location, sizeof(s_location));
    weather = true;
  }
  if (face_message_int(it, MESSAGE_KEY_Temp, &v)) {
    FaceWeather *w = &face_weather;
    w->temp = v;
    if (face_message_int(it, MESSAGE_KEY_TempLow, &v)) w->low = v;
    if (face_message_int(it, MESSAGE_KEY_TempHigh, &v)) w->high = v;
    if (face_message_int(it, MESSAGE_KEY_TempC, &v)) w->temp_c = v;
    if (face_message_int(it, MESSAGE_KEY_Cond, &v)) w->cond = v;
    if (face_message_int(it, MESSAGE_KEY_Wind, &v)) w->wind = v;
    if (face_message_int(it, MESSAGE_KEY_WindKph, &v)) w->wind_kph = v;
    if (face_message_int(it, MESSAGE_KEY_WindDir, &v)) w->wind_dir = v;
    if (face_message_int(it, MESSAGE_KEY_Humidity, &v)) w->humidity = v;
    if (face_message_int(it, MESSAGE_KEY_Precip, &v)) w->precip = v;
    if (face_message_int(it, MESSAGE_KEY_HourlyStart, &v)) w->hourly_start = v;
    // Temperatures come offset by 128, to fit in bytes.
    uint8_t temps[FACE_HOURS] = {0};
    prv_bytes(it, MESSAGE_KEY_HourlyTemp, temps, FACE_HOURS);
    for (int i = 0; i < FACE_HOURS; i++) w->hourly_temp[i] = (int)temps[i] - 128;
    prv_bytes(it, MESSAGE_KEY_HourlyPrecip, w->hourly_precip, FACE_HOURS);
    prv_string(it, MESSAGE_KEY_WindUnit, w->wind_unit, sizeof(w->wind_unit));
    prv_string(it, MESSAGE_KEY_City, w->city, sizeof(w->city));
    w->updated = time(NULL);
    persist_write_data(KEY_WEATHER, w, sizeof(*w));
    weather = true;
  }
  if (face_message_int(it, MESSAGE_KEY_TideStart, &v)) {
    face_tide.start = v;
    // Levels come as bytes: centimetres / 4, offset by 128.
    uint8_t levels[FACE_TIDE_HOURS] = {0};
    prv_bytes(it, MESSAGE_KEY_TideLevels, levels, FACE_TIDE_HOURS);
    for (int i = 0; i < FACE_TIDE_HOURS; i++) face_tide.level[i] = ((int)levels[i] - 128) * 4;
    face_tide.updated = time(NULL);
    persist_write_data(KEY_TIDE, &face_tide, sizeof(face_tide));
    weather = true;
  }
#ifdef FACE_STORE
  if (face_message_int(it, MESSAGE_KEY_ShowBattery, &v)) { face_settings.show_battery = (uint8_t)v; settings = true; }
#endif
  bool own = s_spec && s_spec->inbox;
  if (own) s_spec->inbox(it);
  if (settings) persist_write_data(KEY_SETTINGS, &face_settings, sizeof(face_settings));
  if ((settings || weather || own) && s_changed) s_changed();
}

static void prv_request(void) {
  DictionaryIterator *out;
  if (app_message_outbox_begin(&out) != APP_MSG_OK) return;
  dict_write_uint8(out, MESSAGE_KEY_Request, 1);
  app_message_outbox_send();
  s_requested = time(NULL);
}

void face_init(FaceSettings defaults, void (*changed)(void)) {
  s_changed = changed;
  face_settings = defaults;
  if (persist_exists(KEY_SETTINGS)) persist_read_data(KEY_SETTINGS, &face_settings, sizeof(face_settings));
  if (persist_exists(KEY_WEATHER)) persist_read_data(KEY_WEATHER, &face_weather, sizeof(face_weather));
  if (persist_exists(KEY_TIDE)) persist_read_data(KEY_TIDE, &face_tide, sizeof(face_tide));
  if (persist_exists(KEY_LOCATION)) persist_read_data(KEY_LOCATION, &s_location, sizeof(s_location));
  app_message_register_inbox_received(prv_inbox);
  app_message_open(512, 64);
  // The JS sends the weather when it starts; asking also wakes it if it runs already.
  s_requested = time(NULL) - 9 * 60;
}

void face_deinit(void) { app_message_deregister_callbacks(); }

void face_minute(void) {
  time_t now = time(NULL);
  if (face_settings.show_weather || !s_location.valid) {
    if (now - face_weather.updated > 30 * 60 && now - s_requested > 10 * 60) prv_request();
  }
}

bool face_has_weather(void) {
  return face_settings.show_weather && face_weather.updated && time(NULL) - face_weather.updated < 6 * 3600;
}

bool face_has_location(void) { return s_location.valid; }

double face_lat(void) { return s_location.valid ? s_location.lat / 10000.0 : 40.0; }

double face_lon(void) {
  if (s_location.valid) return s_location.lon / 10000.0;
  time_t now = time(NULL);
  struct tm *t = localtime(&now);
  return (t->tm_gmtoff - (t->tm_isdst > 0 ? 3600 : 0)) / 240.0;
}

bool face_24h(void) {
  return face_settings.clock == 2 || (face_settings.clock == 0 && clock_is_24h_style());
}

void face_time(char *buf, size_t n, const struct tm *t) {
  if (face_24h()) {
    strftime(buf, n, "%H:%M", t);
  } else {
    int h = t->tm_hour % 12;
    snprintf(buf, n, "%d:%02d", h ? h : 12, t->tm_min);
  }
}

void face_clock_at(char *buf, size_t n, time_t utc) {
  if (!utc) { snprintf(buf, n, "--:--"); return; }
  face_time(buf, n, localtime(&utc));
}

void face_date(char *buf, size_t n, const struct tm *t) {
  switch (face_settings.date_format) {
    case 1: {
      char m[16];
      strftime(m, sizeof(m), "%a, %b", t);
      snprintf(buf, n, "%s %d", m, t->tm_mday);
      break;
    }
    case 2: strftime(buf, n, "%Y-%m-%d", t); break;
    default: {
      char d[4], m[4];
      strftime(d, sizeof(d), "%a", t);
      strftime(m, sizeof(m), "%b", t);
      snprintf(buf, n, "%s %d %s", d, t->tm_mday, m);
    }
  }
}

void face_temp(char *buf, size_t n, int16_t temp) {
  if (!face_has_weather()) snprintf(buf, n, "--");
  else snprintf(buf, n, "%d°", temp);
}

const char *face_cond_name(uint8_t cond) {
  static const char *names[] = {"", "Clear", "Partly Cloudy", "Cloudy", "Fog", "Drizzle", "Rain",
                                "Storms", "Snow"};
  return cond < ARRAY_LENGTH(names) ? names[cond] : "";
}

void face_weather_line(char *buf, size_t n) {
  if (!face_has_weather()) { buf[0] = 0; return; }
  snprintf(buf, n, "%d° %s", face_weather.temp, face_cond_name(face_weather.cond));
}

const char *face_compass(int16_t deg) {
  static const char *points[] = {"N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                                 "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"};
  return points[((deg % 360 + 360) % 360 * 16 + 180) / 360 % 16];
}

void face_duration(char *buf, size_t n, int32_t s) {
  if (s < 0) s = -s;
  int h = s / 3600, m = (s % 3600) / 60;
  if (h >= 48) snprintf(buf, n, "%dd %dh", h / 24, h % 24);
  else if (h) snprintf(buf, n, "%dh %dm", h, m);
  else snprintf(buf, n, "%dm", m);
}

int face_local_minutes(time_t utc) {
  struct tm *t = localtime(&utc);
  return t->tm_hour * 60 + t->tm_min;
}

time_t face_midnight(time_t now) {
  struct tm *t = localtime(&now);
  return now - t->tm_hour * 3600 - t->tm_min * 60 - t->tm_sec;
}

static void prv_cloud(GContext *ctx, GPoint c, int s, GColor fill) {
  graphics_context_set_fill_color(ctx, fill);
  graphics_fill_circle(ctx, GPoint(c.x - s / 4, c.y), s / 4);
  graphics_fill_circle(ctx, GPoint(c.x + s / 8, c.y - s / 8), s / 3);
  graphics_fill_rect(ctx, GRect(c.x - s / 2, c.y, s, s / 4), s / 8, GCornersBottom);
}

void face_draw_cond(GContext *ctx, GPoint c, int s, uint8_t cond, GColor fg) {
  graphics_context_set_stroke_color(ctx, fg);
  graphics_context_set_fill_color(ctx, fg);
  graphics_context_set_stroke_width(ctx, 1);
  switch (cond) {
    case CondClear:
    case CondPartly: {
      GPoint sc = cond == CondClear ? c : GPoint(c.x - s / 6, c.y - s / 6);
      int r = s / 5;
      graphics_fill_circle(ctx, sc, r);
      for (int i = 0; i < 8; i++) {
        int32_t a = TRIG_MAX_ANGLE * i / 8;
        GPoint p1 = GPoint(sc.x + sin_lookup(a) * (r + 2) / TRIG_MAX_RATIO, sc.y - cos_lookup(a) * (r + 2) / TRIG_MAX_RATIO);
        GPoint p2 = GPoint(sc.x + sin_lookup(a) * (r + s / 6) / TRIG_MAX_RATIO, sc.y - cos_lookup(a) * (r + s / 6) / TRIG_MAX_RATIO);
        graphics_draw_line(ctx, p1, p2);
      }
      if (cond == CondPartly) prv_cloud(ctx, GPoint(c.x + s / 8, c.y + s / 8), s * 3 / 4, fg);
      break;
    }
    case CondFog:
      for (int i = -1; i <= 1; i++) {
        graphics_fill_rect(ctx, GRect(c.x - s / 2 + (i & 1) * s / 8, c.y + i * s / 4 - 1, s - s / 8, 2), 1, GCornersAll);
      }
      break;
    case CondCloudy:
    case CondDrizzle:
    case CondRain:
    case CondStorm:
    case CondSnow: {
      GPoint cc = cond == CondCloudy ? c : GPoint(c.x, c.y - s / 6);
      prv_cloud(ctx, cc, s, fg);
      int y = cc.y + s / 4 + 3;
      for (int i = -1; i <= 1; i++) {
        int x = c.x + i * s / 4;
        if (cond == CondSnow) graphics_fill_circle(ctx, GPoint(x, y + 2 + (i & 1) * 2), 1);
        else if (cond == CondDrizzle) graphics_draw_pixel(ctx, GPoint(x, y + 2));
        else if (cond == CondRain) graphics_draw_line(ctx, GPoint(x, y), GPoint(x - 2, y + s / 5));
      }
      if (cond == CondStorm) {
        GPathInfo bolt = {.num_points = 5, .points = (GPoint[]){{2, 0}, {-3, 7}, {1, 7}, {-2, 13}, {5, 4}}};
        GPath *p = gpath_create(&bolt);
        gpath_move_to(p, GPoint(c.x - 1, y - 2));
        gpath_draw_filled(ctx, p);
        gpath_destroy(p);
      }
      break;
    }
    default:
      break;
  }
}

int face_height(void) {
  return face_layer() ? layer_get_bounds(face_layer()).size.h : 228;
}

int face_inset(int y, int h) {
  const int screen_h = face_height();
  // The row's end nearest the top or bottom edge.
  int d = y < screen_h - (y + h) ? y : screen_h - (y + h);
  int inset = FACE_SIDE;
  if (d < FACE_CORNER) {
    int dy = FACE_CORNER - (d < 0 ? 0 : d);
    int curve = FACE_CORNER - (int)astro_sqrt((double)(FACE_CORNER * FACE_CORNER - dy * dy));
    int corner = FACE_CROP + curve + 2;
    if (corner > inset) inset = corner;
  }
  return inset;
}

GRect face_row(int y, int h) {
  int inset = face_inset(y, h);
  return GRect(inset, y, 200 - 2 * inset, h);
}

void face_text(GContext *ctx, const char *text, const char *font, GRect box, GTextAlignment align,
               GColor color) {
  graphics_context_set_text_color(ctx, color);
  graphics_draw_text(ctx, text, fonts_get_system_font(font), box, GTextOverflowModeTrailingEllipsis, align, NULL);
}

int face_text_width(const char *text, const char *font) {
  return graphics_text_layout_get_content_size(text, fonts_get_system_font(font), GRect(0, 0, 400, 40),
                                               GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft).w;
}

void face_text_fit(GContext *ctx, const char *text, const char *font, const char *smaller, GRect box,
                   GTextAlignment align, GColor color) {
  if (face_text_width(text, font) > box.size.w) {
    font = smaller;
    // About the same baseline.
    box.origin.y += 3;
  }
  face_text(ctx, text, font, box, align, color);
}

GColor face_temp_color(int16_t c) {
  if (c < -10) return GColorLiberty;
  if (c < 0) return GColorPictonBlue;
  if (c < 8) return GColorCeleste;
  if (c < 14) return GColorMintGreen;
  if (c < 20) return GColorSpringBud;
  if (c < 25) return GColorIcterine;
  if (c < 30) return GColorRajah;
  if (c < 35) return GColorOrange;
  return GColorRed;
}

void face_shade_moon(GContext *ctx, GPoint c, int r, double phase, GColor shadow, bool flip) {
  double k = astro_cos(phase * 360);
  bool waxing = phase < 0.5;
  graphics_context_set_fill_color(ctx, shadow);
  for (int dy = -r; dy <= r; dy++) {
    double w = astro_sqrt((double)r * r - (double)dy * dy);
    // The lit span is [lo, hi]; shade the rest of [-w, w].
    double lo = waxing ? w * k : -w, hi = waxing ? w : -w * k;
    int16_t a0 = -w, a1 = lo, b0 = hi, b1 = w;
    if (flip) {
      int16_t t0 = -a1, t1 = -a0;
      a0 = -b1; a1 = -b0;
      b0 = t0; b1 = t1;
    }
    if (a1 > a0) graphics_fill_rect(ctx, GRect(c.x + a0, c.y + dy, a1 - a0, 1), 0, GCornerNone);
    if (b1 > b0) graphics_fill_rect(ctx, GRect(c.x + b0, c.y + dy, b1 - b0, 1), 0, GCornerNone);
  }
}

void face_draw_moon(GContext *ctx, GPoint c, int r, double phase, GColor lit, GColor shadow, bool flip) {
  graphics_context_set_fill_color(ctx, lit);
  graphics_fill_circle(ctx, c, r);
  face_shade_moon(ctx, c, r, phase, shadow, flip);
}

uint32_t face_random(uint32_t *state) {
  *state = *state * 1103515245u + 12345u;
  return (*state >> 8) & 0xffffff;
}

void face_draw_stars(GContext *ctx, GRect box, int count, uint32_t seed, GColor color) {
  uint32_t s = seed;
  graphics_context_set_stroke_color(ctx, color);
  for (int i = 0; i < count; i++) {
    int x = box.origin.x + face_random(&s) % box.size.w;
    int y = box.origin.y + face_random(&s) % box.size.h;
    graphics_draw_pixel(ctx, GPoint(x, y));
    if (face_random(&s) % 8 == 0) {
      graphics_draw_pixel(ctx, GPoint(x + 1, y));
      graphics_draw_pixel(ctx, GPoint(x, y + 1));
      graphics_draw_pixel(ctx, GPoint(x - 1, y));
      graphics_draw_pixel(ctx, GPoint(x, y - 1));
    }
  }
}

GPoint face_polar(GPoint c, int32_t r, double deg) {
  return GPoint(c.x + (int)(r * astro_sin(deg) + (r >= 0 ? 0.5 : -0.5)) ,
                c.y - (int)(r * astro_cos(deg) + (r >= 0 ? 0.5 : -0.5)));
}

int16_t face_celsius(int16_t t) {
  return face_fahrenheit() ? (t - 32) * 5 / 9 : t;
}

bool face_fahrenheit(void) {
  // Both are the temperature now, so they differ unless the user's is in Celsius too.
  return face_weather.temp != face_weather.temp_c;
}

static Window *s_window;
static Layer *s_layer;
static bool s_seconds;

Layer *face_layer(void) { return s_layer; }

int face_visible_height(Layer *layer) {
  GRect b = layer_get_unobstructed_bounds(layer);
  return b.origin.y + b.size.h;
}

// Once Quick View has settled: the faces are too slow to draw for each frame of its animation.
static void prv_unobstructed(void *context) {
  if (s_layer) layer_mark_dirty(s_layer);
}

static void prv_tick(struct tm *t, TimeUnits changed) {
  if (changed & MINUTE_UNIT) face_minute();
  if (s_spec->tick) s_spec->tick(t);
  layer_mark_dirty(s_layer);
}

void face_tick_seconds(bool seconds) {
  if (seconds == s_seconds && s_layer) return;
  s_seconds = seconds;
  tick_timer_service_subscribe(seconds ? SECOND_UNIT : MINUTE_UNIT, prv_tick);
}

static void prv_changed(void) {
  if (s_spec->changed) s_spec->changed();
  if (s_layer) layer_mark_dirty(s_layer);
}

static void prv_tap(AccelAxisType axis, int32_t direction) {
  if (s_spec->tap) s_spec->tap();
}

#ifdef FACE_TIMING
// Logs how long each drawing takes, for store.py's FACE_TIMING builds.
static uint32_t prv_ms(void) {
  time_t t;
  uint16_t ms = time_ms(&t, NULL);
  return (uint32_t)t * 1000 + ms;
}

static void prv_timed_draw(Layer *layer, GContext *ctx) {
  uint32_t t0 = prv_ms();
  for (volatile int i = 0; i < 1000000; i++) {}
  uint32_t t1 = prv_ms();
  s_spec->draw(layer, ctx);
  APP_LOG(APP_LOG_LEVEL_INFO, "draw %d ms; a million loops %d ms", (int)(prv_ms() - t1), (int)(t1 - t0));
}
#endif

#ifdef FACE_STORE
void face_draw_status(GContext *ctx, int y, GColor color, GColor low) {
  graphics_context_set_stroke_width(ctx, 1);
  if (!connection_service_peek_pebble_app_connection()) {
    int x = FACE_SIDE + 2;
    graphics_context_set_stroke_color(ctx, color);
    graphics_draw_round_rect(ctx, GRect(x, y, 8, FACE_STATUS_H), 1);
    graphics_draw_line(ctx, GPoint(x + 3, y + 9), GPoint(x + 4, y + 9));
    graphics_context_set_stroke_color(ctx, low);
    graphics_context_set_stroke_width(ctx, 2);
    graphics_draw_line(ctx, GPoint(x - 2, y + 10), GPoint(x + 9, y + 1));
    graphics_context_set_stroke_width(ctx, 1);
  }
  if (face_settings.show_battery) {
    BatteryChargeState b = battery_state_service_peek();
    int x = 200 - FACE_SIDE - 20;
    graphics_context_set_stroke_color(ctx, color);
    graphics_draw_round_rect(ctx, GRect(x, y + 1, 18, 10), 1);
    graphics_context_set_fill_color(ctx, color);
    graphics_fill_rect(ctx, GRect(x + 18, y + 4, 2, 4), 0, GCornerNone);
    int w = (b.charge_percent * 14 + 50) / 100;
    graphics_context_set_fill_color(ctx, b.charge_percent <= 20 && !b.is_charging ? low : color);
    graphics_fill_rect(ctx, GRect(x + 2, y + 3, w ? w : 1, 6), 0, GCornerNone);
  }
}

static void prv_connection(bool connected) {
  if (s_layer) layer_mark_dirty(s_layer);
}

static void prv_battery(BatteryChargeState charge) {
  if (s_layer && face_settings.show_battery) layer_mark_dirty(s_layer);
}
#endif

static void prv_load(Window *window) {
  Layer *root = window_get_root_layer(window);
  s_layer = layer_create(layer_get_bounds(root));
#ifdef FACE_TIMING
  layer_set_update_proc(s_layer, prv_timed_draw);
#else
  layer_set_update_proc(s_layer, s_spec->draw);
#endif
  layer_add_child(root, s_layer);
}

static void prv_unload(Window *window) {
  layer_destroy(s_layer);
  s_layer = NULL;
}

void face_main(const FaceSpec *spec) {
  s_spec = spec;
  face_init(spec->defaults, prv_changed);
  s_window = window_create();
  window_set_background_color(s_window, GColorBlack);
  window_set_window_handlers(s_window, (WindowHandlers){.load = prv_load, .unload = prv_unload});
  window_stack_push(s_window, false);
  s_seconds = false;
  tick_timer_service_subscribe(MINUTE_UNIT, prv_tick);
  unobstructed_area_service_subscribe((UnobstructedAreaHandlers){.did_change = prv_unobstructed}, NULL);
#ifdef FACE_STORE
  connection_service_subscribe((ConnectionHandlers){.pebble_app_connection_handler = prv_connection});
  battery_state_service_subscribe(prv_battery);
#endif
  if (spec->changed) spec->changed();
  if (spec->tap) accel_tap_service_subscribe(prv_tap);
  app_event_loop();
  if (spec->tap) accel_tap_service_unsubscribe();
#ifdef FACE_STORE
  battery_state_service_unsubscribe();
  connection_service_unsubscribe();
#endif
  unobstructed_area_service_unsubscribe();
  tick_timer_service_unsubscribe();
  face_deinit();
  window_destroy(s_window);
}

static const uint8_t s_bayer[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};

// One channel (0-3) of a mix of a and b, t 0-255, dithered against threshold.
static inline uint8_t prv_channel(int a, int b, int t, int threshold) {
  int v = a * 256 + (b - a) * t;
  int level = v >> 8, frac = v & 255;
  if (frac > threshold && level < 3) level++;
  return level;
}

static inline uint8_t prv_mix(uint8_t a, uint8_t b, int t, int threshold) {
  return 0xC0 | prv_channel((a >> 4) & 3, (b >> 4) & 3, t, threshold) << 4 |
         prv_channel((a >> 2) & 3, (b >> 2) & 3, t, threshold) << 2 |
         prv_channel(a & 3, b & 3, t, threshold);
}

GColor face_mix(GColor a, GColor b, int t) {
  return (GColor){.argb = prv_mix(a.argb, b.argb, t, 127)};
}

void face_gradient(GContext *ctx, GRect box, GColor top, GColor bottom) {
  GBitmap *fb = graphics_capture_frame_buffer(ctx);
  if (!fb) return;
  GRect fbb = gbitmap_get_bounds(fb);
  int y0 = box.origin.y < 0 ? 0 : box.origin.y;
  int y1 = box.origin.y + box.size.h;
  if (y1 > fbb.size.h) y1 = fbb.size.h;
  int h = box.size.h > 1 ? box.size.h - 1 : 1;
  for (int y = y0; y < y1; y++) {
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(fb, y);
    int t = (y - box.origin.y) * 255 / h;
    int x0 = box.origin.x > row.min_x ? box.origin.x : row.min_x;
    int x1 = box.origin.x + box.size.w - 1 < row.max_x ? box.origin.x + box.size.w - 1 : row.max_x;
    for (int x = x0; x <= x1; x++) {
      row.data[x] = prv_mix(top.argb, bottom.argb, t, s_bayer[y & 3][x & 3] * 16 + 8);
    }
  }
  graphics_release_frame_buffer(ctx, fb);
}

void face_glow(GContext *ctx, GPoint c, int inner, int outer, GColor color, int strength) {
  GBitmap *fb = graphics_capture_frame_buffer(ctx);
  if (!fb) return;
  GRect fbb = gbitmap_get_bounds(fb);
  int in2 = inner * inner, out2 = outer * outer;
  for (int y = c.y - outer; y <= c.y + outer; y++) {
    if (y < 0 || y >= fbb.size.h) continue;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(fb, y);
    int dy = y - c.y;
    for (int x = c.x - outer; x <= c.x + outer; x++) {
      if (x < row.min_x || x > row.max_x) continue;
      int dx = x - c.x, d2 = dx * dx + dy * dy;
      if (d2 >= out2) continue;
      // Falls off with the square of the distance past `inner`.
      int t = d2 <= in2 ? 255 : 255 - (d2 - in2) * 255 / (out2 - in2);
      t = t * t / 255 * strength / 255;
      row.data[x] = prv_mix(row.data[x], color.argb, t, s_bayer[y & 3][x & 3] * 16 + 8);
    }
  }
  graphics_release_frame_buffer(ctx, fb);
}

#ifndef FACE_SHIFT
#define FACE_SHIFT 0
#endif

time_t face_now(void) { return time(NULL) + (FACE_SHIFT); }

uint8_t face_mix_at(uint8_t a, uint8_t b, int t, int x, int y) {
  if (t <= 0) return a;
  if (t >= 255) return b;
  return prv_mix(a, b, t, s_bayer[y & 3][x & 3] * 16 + 8);
}

void face_radial(GContext *ctx, GPoint c, int r, GColor centre, GColor rim) {
  GBitmap *fb = graphics_capture_frame_buffer(ctx);
  if (!fb) return;
  GRect fbb = gbitmap_get_bounds(fb);
  int r2 = r * r;
  for (int y = c.y - r; y <= c.y + r; y++) {
    if (y < 0 || y >= fbb.size.h) continue;
    GBitmapDataRowInfo row = gbitmap_get_data_row_info(fb, y);
    int dy = y - c.y;
    for (int x = c.x - r; x <= c.x + r; x++) {
      if (x < row.min_x || x > row.max_x) continue;
      int dx = x - c.x, d2 = dx * dx + dy * dy;
      if (d2 > r2) continue;
      // Darkest overhead, brightening fast towards the horizon.
      int t = d2 * 255 / r2;
      row.data[x] = prv_mix(centre.argb, rim.argb, t * t / 255, s_bayer[y & 3][x & 3] * 16 + 8);
    }
  }
  graphics_release_frame_buffer(ctx, fb);
}

bool face_tide_at(time_t t, int *cm) {
  if (!face_tide.start) return false;
  int32_t off = t - face_tide.start;
  if (off < 0 || off >= (FACE_TIDE_HOURS - 1) * 3600) return false;
  int i = off / 3600, f = off % 3600;
  *cm = face_tide.level[i] + (face_tide.level[i + 1] - face_tide.level[i]) * f / 3600;
  return true;
}

int face_tide_guess(time_t t) {
  double d = astro_days(t);
  double h = astro_lst(d, face_lon()) - astro_moon(d).ra;
  return (int)(100 * astro_cos(2 * h));
}
