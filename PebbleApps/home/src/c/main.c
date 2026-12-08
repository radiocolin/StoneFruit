// Home: the scenes and accessories of the iPhone's Home app, from StoneFruit's Home plugin.
// Select runs a scene or switches an accessory; holding Select on a light sets its brightness.

#include <pebble.h>

#define MAX_ITEMS 64
#define MAX_SECTIONS 16
#define ICON_W 40

enum { KindScene = 0, KindDevice = 1 };
enum {
  FlagOn = 1 << 0,
  FlagSwitch = 1 << 1,
  FlagDim = 1 << 2,
  FlagLock = 1 << 3,
  FlagLocked = 1 << 4,
  FlagReachable = 1 << 5,
  FlagTemp = 1 << 6,
};
enum { CommandRefresh = 0, CommandActivate = 1, CommandLevel = 2 };

typedef struct {
  uint8_t kind;
  uint8_t flags;
  uint8_t level;
  bool pending;
  char name[32];
  char room[24];
  char state[24];
} Item;

typedef struct {
  int start;
  int count;
} Section;

static Window *s_window;
static StatusBarLayer *s_status_bar;
static MenuLayer *s_menu;
static TextLayer *s_message;
static Layer *s_toast;
static char s_toast_text[48];
static AppTimer *s_toast_timer;
static char s_status_text[96] = "Loading Home…";

static Item s_items[MAX_ITEMS];
static int s_count;
static Section s_sections[MAX_SECTIONS];
static int s_section_count;

static GColor s_accent;

// --- Sections: scenes first, then a section per room, in the order they come ----------------

static void prv_rebuild_sections(void) {
  s_section_count = 0;
  for (int i = 0; i < s_count; i++) {
    bool same = s_section_count > 0;
    if (same) {
      const Item *prev = &s_items[i - 1];
      same = prev->kind == s_items[i].kind &&
             (s_items[i].kind == KindScene || strcmp(prev->room, s_items[i].room) == 0);
    }
    if (!same) {
      if (s_section_count == MAX_SECTIONS) {
        break;
      }
      s_sections[s_section_count++] = (Section){.start = i, .count = 0};
    }
    s_sections[s_section_count - 1].count++;
  }
}

static Item *prv_item(MenuIndex *index) {
  if (index->section >= s_section_count) {
    return NULL;
  }
  const int i = s_sections[index->section].start + index->row;
  return i < s_count ? &s_items[i] : NULL;
}

static void prv_update_message(void) {
  const bool empty = s_count == 0;
  text_layer_set_text(s_message, s_status_text);
  layer_set_hidden(text_layer_get_layer(s_message), !empty);
  layer_set_hidden(menu_layer_get_layer(s_menu), empty);
}

// --- Toast -----------------------------------------------------------------------------------

static void prv_toast_hide(void *data) {
  s_toast_timer = NULL;
  layer_set_hidden(s_toast, true);
}

static void prv_show_toast(const char *text) {
  strncpy(s_toast_text, text, sizeof(s_toast_text) - 1);
  s_toast_text[sizeof(s_toast_text) - 1] = '\0';
  layer_set_hidden(s_toast, false);
  layer_mark_dirty(s_toast);
  if (s_toast_timer) {
    app_timer_reschedule(s_toast_timer, 1800);
  } else {
    s_toast_timer = app_timer_register(1800, prv_toast_hide, NULL);
  }
}

static void prv_toast_update(Layer *layer, GContext *ctx) {
  const GRect b = layer_get_bounds(layer);
  graphics_context_set_fill_color(ctx, GColorWhite);
  graphics_fill_rect(ctx, b, 8, GCornersAll);
  graphics_context_set_text_color(ctx, GColorBlack);
  graphics_draw_text(ctx, s_toast_text, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD),
                     GRect(6, 4, b.size.w - 12, b.size.h - 8), GTextOverflowModeTrailingEllipsis,
                     GTextAlignmentCenter, NULL);
}

// --- Icons -----------------------------------------------------------------------------------

static void prv_draw_scene(GContext *ctx, GPoint c, GColor fg, GColor bg) {
  graphics_context_set_fill_color(ctx, fg);
  graphics_fill_circle(ctx, c, 12);
  // A play triangle.
  const GPoint pts[] = {{c.x - 3, c.y - 6}, {c.x - 3, c.y + 6}, {c.x + 6, c.y}};
  GPathInfo info = {.num_points = 3, .points = (GPoint *)pts};
  GPath *path = gpath_create(&info);
  graphics_context_set_fill_color(ctx, bg);
  gpath_draw_filled(ctx, path);
  gpath_destroy(path);
}

static void prv_draw_bulb(GContext *ctx, GPoint c, bool on, GColor fg, GColor lit) {
  const GPoint glass = {c.x, c.y - 3};
  if (on) {
    graphics_context_set_fill_color(ctx, lit);
    graphics_fill_circle(ctx, glass, 8);
    // Rays.
    graphics_context_set_stroke_color(ctx, lit);
    graphics_context_set_stroke_width(ctx, 2);
    graphics_draw_line(ctx, GPoint(c.x - 13, c.y - 3), GPoint(c.x - 11, c.y - 3));
    graphics_draw_line(ctx, GPoint(c.x + 11, c.y - 3), GPoint(c.x + 13, c.y - 3));
    graphics_draw_line(ctx, GPoint(c.x, c.y - 16), GPoint(c.x, c.y - 14));
  } else {
    graphics_context_set_stroke_color(ctx, fg);
    graphics_context_set_stroke_width(ctx, 2);
    graphics_draw_circle(ctx, glass, 7);
  }
  graphics_context_set_fill_color(ctx, on ? lit : fg);
  graphics_fill_rect(ctx, GRect(c.x - 4, c.y + 6, 9, 3), 0, GCornerNone);
  graphics_fill_rect(ctx, GRect(c.x - 3, c.y + 10, 7, 2), 0, GCornerNone);
}

static void prv_draw_lock(GContext *ctx, GPoint c, bool locked, GColor fg) {
  graphics_context_set_stroke_color(ctx, fg);
  graphics_context_set_stroke_width(ctx, 3);
  // The shackle: closed, or lifted and swung open to the right.
  const int lift = locked ? 0 : 5;
  const int swing = locked ? 0 : 8;
  graphics_draw_round_rect(ctx, GRect(c.x - 6 + swing, c.y - 12 - lift, 13, 14), 6);
  graphics_context_set_fill_color(ctx, fg);
  graphics_fill_rect(ctx, GRect(c.x - 9, c.y - 2, 19, 13), 3, GCornersAll);
}

static void prv_draw_thermometer(GContext *ctx, GPoint c, GColor fg, GColor lit) {
  graphics_context_set_stroke_color(ctx, fg);
  graphics_context_set_stroke_width(ctx, 2);
  graphics_draw_round_rect(ctx, GRect(c.x - 3, c.y - 13, 7, 18), 3);
  graphics_context_set_fill_color(ctx, lit);
  graphics_fill_circle(ctx, GPoint(c.x, c.y + 7), 6);
  graphics_fill_rect(ctx, GRect(c.x - 1, c.y - 6, 3, 10), 0, GCornerNone);
}

static void prv_draw_icon(GContext *ctx, const Item *item, GPoint c, bool highlighted) {
  const bool reachable = item->kind == KindScene || (item->flags & FlagReachable);
  const GColor fg = highlighted ? GColorBlack : (reachable ? GColorLightGray : GColorDarkGray);
  const GColor bg = highlighted ? s_accent : GColorBlack;
  const GColor lit = highlighted ? GColorBlack : s_accent;
  if (item->kind == KindScene) {
    prv_draw_scene(ctx, c, highlighted ? GColorBlack : GColorVividCerulean, bg);
  } else if (item->flags & FlagLock) {
    const bool locked = item->flags & FlagLocked;
    prv_draw_lock(ctx, c, locked, locked ? fg : (highlighted ? GColorBlack : GColorOrange));
  } else if (item->flags & (FlagSwitch | FlagDim)) {
    prv_draw_bulb(ctx, c, item->flags & FlagOn, fg, lit);
  } else {
    prv_draw_thermometer(ctx, c, fg, highlighted ? GColorBlack : GColorRed);
  }
}

// --- Menu ------------------------------------------------------------------------------------

static uint16_t prv_num_sections(MenuLayer *menu, void *ctx) {
  return s_section_count;
}

static uint16_t prv_num_rows(MenuLayer *menu, uint16_t section, void *ctx) {
  return section < s_section_count ? s_sections[section].count : 0;
}

static int16_t prv_header_height(MenuLayer *menu, uint16_t section, void *ctx) {
  return 24;
}

static void prv_draw_header(GContext *ctx, const Layer *cell, uint16_t section, void *data) {
  const GRect b = layer_get_bounds(cell);
  const Item *first = &s_items[s_sections[section].start];
  const char *title = first->kind == KindScene ? "Scenes" : (first->room[0] ? first->room : "Home");
  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);
  graphics_context_set_text_color(ctx, s_accent);
  graphics_draw_text(ctx, title, fonts_get_system_font(FONT_KEY_GOTHIC_18_BOLD),
                     GRect(8, 0, b.size.w - 16, b.size.h), GTextOverflowModeTrailingEllipsis,
                     GTextAlignmentLeft, NULL);
}

static int16_t prv_cell_height(MenuLayer *menu, MenuIndex *index, void *ctx) {
  return 52;
}

static void prv_draw_row(GContext *ctx, const Layer *cell, MenuIndex *index, void *data) {
  const Item *item = prv_item(index);
  if (!item) {
    return;
  }
  const GRect b = layer_get_bounds(cell);
  const bool highlighted = menu_cell_layer_is_highlighted(cell);
  const bool reachable = item->kind == KindScene || (item->flags & FlagReachable);

  prv_draw_icon(ctx, item, GPoint(8 + ICON_W / 2 - 4, b.size.h / 2 + 1), highlighted);

  const int x = ICON_W + 6;
  const int w = b.size.w - x - 6;
  GColor title = highlighted ? GColorBlack : (reachable ? GColorWhite : GColorLightGray);
  graphics_context_set_text_color(ctx, title);
  graphics_draw_text(ctx, item->name, fonts_get_system_font(FONT_KEY_GOTHIC_24_BOLD),
                     GRect(x, 0, w, 28), GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft,
                     NULL);
  const char *state = item->pending ? "…" : item->state;
  GColor sub = highlighted ? GColorBlack
                           : ((item->flags & FlagOn) ? s_accent : GColorLightGray);
  if (item->kind == KindDevice && (item->flags & FlagLock) && !(item->flags & FlagLocked) &&
      !highlighted) {
    sub = GColorOrange;
  }
  graphics_context_set_text_color(ctx, sub);
  graphics_draw_text(ctx, state, fonts_get_system_font(FONT_KEY_GOTHIC_18), GRect(x, 25, w, 22),
                     GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft, NULL);
}

static void prv_send(int command, int index, int level) {
  DictionaryIterator *out;
  if (app_message_outbox_begin(&out) != APP_MSG_OK) {
    prv_show_toast("iPhone busy, try again");
    return;
  }
  dict_write_uint8(out, MESSAGE_KEY_Command, command);
  dict_write_int16(out, MESSAGE_KEY_Index, index);
  dict_write_uint8(out, MESSAGE_KEY_Level, level);
  app_message_outbox_send();
}

static int prv_index_of(const Item *item) {
  return item - s_items;
}

static void prv_select(MenuLayer *menu, MenuIndex *index, void *ctx) {
  Item *item = prv_item(index);
  if (!item) {
    return;
  }
  if (item->kind == KindDevice && !(item->flags & (FlagSwitch | FlagDim | FlagLock))) {
    prv_show_toast(item->state);  // A sensor: nothing to switch.
    return;
  }
  if (item->kind == KindDevice && !(item->flags & FlagReachable)) {
    prv_show_toast("Not responding");
    return;
  }
  item->pending = true;
  menu_layer_reload_data(s_menu);
  prv_send(CommandActivate, prv_index_of(item), 0);
}

// --- Brightness ------------------------------------------------------------------------------

static Window *s_level_window;
static Layer *s_level_layer;
static int s_level_item;
static int s_level;

static void prv_level_update(Layer *layer, GContext *ctx) {
  const GRect b = layer_get_bounds(layer);
  const Item *item = &s_items[s_level_item];
  graphics_context_set_fill_color(ctx, GColorBlack);
  graphics_fill_rect(ctx, b, 0, GCornerNone);

  graphics_context_set_text_color(ctx, GColorWhite);
  graphics_draw_text(ctx, item->name, fonts_get_system_font(FONT_KEY_GOTHIC_24_BOLD),
                     GRect(10, 18, b.size.w - 64, 56), GTextOverflowModeTrailingEllipsis,
                     GTextAlignmentLeft, NULL);

  char text[8];
  snprintf(text, sizeof(text), "%d%%", s_level);
  graphics_context_set_text_color(ctx, s_level ? s_accent : GColorLightGray);
  graphics_draw_text(ctx, s_level ? text : "Off", fonts_get_system_font(FONT_KEY_BITHAM_42_BOLD),
                     GRect(10, b.size.h / 2 - 28, b.size.w - 64, 50),
                     GTextOverflowModeTrailingEllipsis, GTextAlignmentLeft, NULL);

  graphics_context_set_text_color(ctx, GColorLightGray);
  graphics_draw_text(ctx, "Select to set", fonts_get_system_font(FONT_KEY_GOTHIC_18),
                     GRect(10, b.size.h - 34, b.size.w - 64, 24), GTextOverflowModeTrailingEllipsis,
                     GTextAlignmentLeft, NULL);

  // The level as a bar by Up and Down.
  const GRect track = GRect(b.size.w - 44, 24, 28, b.size.h - 48);
  graphics_context_set_fill_color(ctx, GColorDarkGray);
  graphics_fill_rect(ctx, track, 6, GCornersAll);
  const int fill_h = track.size.h * s_level / 100;
  if (fill_h > 0) {
    graphics_context_set_fill_color(ctx, s_accent);
    graphics_fill_rect(ctx,
                       GRect(track.origin.x, track.origin.y + track.size.h - fill_h, track.size.w,
                             fill_h),
                       6, GCornersAll);
  }
}

static void prv_level_step(int delta) {
  s_level += delta;
  if (s_level < 0) {
    s_level = 0;
  }
  if (s_level > 100) {
    s_level = 100;
  }
  layer_mark_dirty(s_level_layer);
}

static void prv_level_up(ClickRecognizerRef r, void *ctx) {
  prv_level_step(10);
}

static void prv_level_down(ClickRecognizerRef r, void *ctx) {
  prv_level_step(-10);
}

static void prv_level_select(ClickRecognizerRef r, void *ctx) {
  s_items[s_level_item].pending = true;
  prv_send(CommandLevel, s_level_item, s_level);
  window_stack_pop(true);
  menu_layer_reload_data(s_menu);
}

static void prv_level_clicks(void *ctx) {
  window_single_repeating_click_subscribe(BUTTON_ID_UP, 120, prv_level_up);
  window_single_repeating_click_subscribe(BUTTON_ID_DOWN, 120, prv_level_down);
  window_single_click_subscribe(BUTTON_ID_SELECT, prv_level_select);
}

static void prv_level_load(Window *window) {
  Layer *root = window_get_root_layer(window);
  s_level_layer = layer_create(layer_get_bounds(root));
  layer_set_update_proc(s_level_layer, prv_level_update);
  layer_add_child(root, s_level_layer);
}

static void prv_level_unload(Window *window) {
  layer_destroy(s_level_layer);
  window_destroy(s_level_window);
  s_level_window = NULL;
}

static void prv_select_long(MenuLayer *menu, MenuIndex *index, void *ctx) {
  Item *item = prv_item(index);
  if (!item || item->kind != KindDevice || !(item->flags & FlagDim)) {
    prv_select(menu, index, ctx);
    return;
  }
  s_level_item = prv_index_of(item);
  s_level = (item->flags & FlagOn) ? item->level : 0;
  s_level_window = window_create();
  window_set_background_color(s_level_window, GColorBlack);
  window_set_click_config_provider(s_level_window, prv_level_clicks);
  window_set_window_handlers(s_level_window,
                             (WindowHandlers){.load = prv_level_load, .unload = prv_level_unload});
  window_stack_push(s_level_window, true);
}

// --- Messages from the iPhone ----------------------------------------------------------------

static void prv_copy(char *dst, size_t size, const Tuple *t) {
  if (!t) {
    dst[0] = '\0';
    return;
  }
  strncpy(dst, t->value->cstring, size - 1);
  dst[size - 1] = '\0';
}

static void prv_inbox(DictionaryIterator *in, void *ctx) {
  bool reload = false;
  const Tuple *count = dict_find(in, MESSAGE_KEY_Count);
  if (count) {
    s_count = count->value->int32 < MAX_ITEMS ? count->value->int32 : MAX_ITEMS;
    memset(s_items, 0, sizeof(s_items));
    reload = true;
  }
  const Tuple *index = dict_find(in, MESSAGE_KEY_Index);
  if (index && index->value->int32 >= 0 && index->value->int32 < s_count) {
    Item *item = &s_items[index->value->int32];
    const Tuple *t;
    item->kind = (t = dict_find(in, MESSAGE_KEY_Kind)) ? t->value->uint8 : KindDevice;
    item->flags = (t = dict_find(in, MESSAGE_KEY_Flags)) ? t->value->uint8 : 0;
    item->level = (t = dict_find(in, MESSAGE_KEY_Level)) ? t->value->uint8 : 0;
    item->pending = false;
    prv_copy(item->name, sizeof(item->name), dict_find(in, MESSAGE_KEY_Name));
    prv_copy(item->room, sizeof(item->room), dict_find(in, MESSAGE_KEY_Room));
    prv_copy(item->state, sizeof(item->state), dict_find(in, MESSAGE_KEY_State));
    reload = true;
  }
  const Tuple *status = dict_find(in, MESSAGE_KEY_Status);
  if (status) {
    prv_copy(s_status_text, sizeof(s_status_text), status);
    if (!s_status_text[0]) {
      strncpy(s_status_text, "Nothing in Home", sizeof(s_status_text));
    }
    reload = true;
  }
  const Tuple *toast = dict_find(in, MESSAGE_KEY_Toast);
  if (toast) {
    for (int i = 0; i < s_count; i++) {
      s_items[i].pending = false;
    }
    const char *text = (const char *)toast->value;
    if (text[0]) {
      prv_show_toast(text);
    }
    reload = true;
  }
  if (reload) {
    prv_rebuild_sections();
    menu_layer_reload_data(s_menu);
    prv_update_message();
  }
}

static void prv_outbox_failed(DictionaryIterator *out, AppMessageResult reason, void *ctx) {
  for (int i = 0; i < s_count; i++) {
    s_items[i].pending = false;
  }
  menu_layer_reload_data(s_menu);
  prv_show_toast("iPhone not reachable");
}

// --- Window ----------------------------------------------------------------------------------

static void prv_window_load(Window *window) {
  Layer *root = window_get_root_layer(window);
  const GRect bounds = layer_get_bounds(root);

  s_status_bar = status_bar_layer_create();
  status_bar_layer_set_colors(s_status_bar, GColorBlack, GColorWhite);
  layer_add_child(root, status_bar_layer_get_layer(s_status_bar));

  const GRect content = GRect(0, STATUS_BAR_LAYER_HEIGHT, bounds.size.w,
                              bounds.size.h - STATUS_BAR_LAYER_HEIGHT);
  s_menu = menu_layer_create(content);
  menu_layer_set_normal_colors(s_menu, GColorBlack, GColorWhite);
  menu_layer_set_highlight_colors(s_menu, s_accent, GColorBlack);
  menu_layer_set_callbacks(s_menu, NULL,
                           (MenuLayerCallbacks){
                             .get_num_sections = prv_num_sections,
                             .get_num_rows = prv_num_rows,
                             .get_header_height = prv_header_height,
                             .draw_header = prv_draw_header,
                             .get_cell_height = prv_cell_height,
                             .draw_row = prv_draw_row,
                             .select_click = prv_select,
                             .select_long_click = prv_select_long,
                           });
  menu_layer_set_click_config_onto_window(s_menu, window);
  layer_add_child(root, menu_layer_get_layer(s_menu));

  s_message = text_layer_create(GRect(16, bounds.size.h / 2 - 50, bounds.size.w - 32, 100));
  text_layer_set_background_color(s_message, GColorClear);
  text_layer_set_text_color(s_message, GColorLightGray);
  text_layer_set_font(s_message, fonts_get_system_font(FONT_KEY_GOTHIC_24_BOLD));
  text_layer_set_text_alignment(s_message, GTextAlignmentCenter);
  layer_add_child(root, text_layer_get_layer(s_message));

  s_toast = layer_create(GRect(12, bounds.size.h - 44, bounds.size.w - 24, 34));
  layer_set_update_proc(s_toast, prv_toast_update);
  layer_set_hidden(s_toast, true);
  layer_add_child(root, s_toast);

  prv_update_message();
}

static void prv_window_unload(Window *window) {
  layer_destroy(s_toast);
  text_layer_destroy(s_message);
  menu_layer_destroy(s_menu);
  status_bar_layer_destroy(s_status_bar);
}

static void prv_init(void) {
  s_accent = GColorChromeYellow;
  s_window = window_create();
  window_set_background_color(s_window, GColorBlack);
  window_set_window_handlers(s_window,
                             (WindowHandlers){.load = prv_window_load, .unload = prv_window_unload});
  window_stack_push(s_window, true);

  app_message_register_inbox_received(prv_inbox);
  app_message_register_outbox_failed(prv_outbox_failed);
  app_message_open(512, 64);
}

static void prv_deinit(void) {
  window_destroy(s_window);
}

int main(void) {
  prv_init();
  app_event_loop();
  prv_deinit();
}
