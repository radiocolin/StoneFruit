// Timeline Demo: press Select and the app's PebbleKit JS pushes a pin through the timeline
// web API, which StoneFruit's iPhone app serves locally.
#include <pebble.h>

static Window *s_window;
static TextLayer *s_text;
static char s_status[96] = "Press Select to\npush a pin";

static void prv_inbox(DictionaryIterator *iter, void *ctx) {
  Tuple *t = dict_find(iter, MESSAGE_KEY_PinStatus);
  if (t) {
    snprintf(s_status, sizeof(s_status), "%s", t->value->cstring);
    text_layer_set_text(s_text, s_status);
  }
}

static void prv_select(ClickRecognizerRef r, void *ctx) {
  DictionaryIterator *iter;
  if (app_message_outbox_begin(&iter) == APP_MSG_OK) {
    dict_write_uint8(iter, MESSAGE_KEY_PushPin, 1);
    app_message_outbox_send();
    text_layer_set_text(s_text, "Asking the phone…");
  }
}

static void prv_clicks(void *ctx) {
  window_single_click_subscribe(BUTTON_ID_SELECT, prv_select);
}

static void prv_load(Window *w) {
  Layer *root = window_get_root_layer(w);
  GRect b = layer_get_bounds(root);
  s_text = text_layer_create(GRect(8, b.size.h / 2 - 40, b.size.w - 16, 90));
  text_layer_set_font(s_text, fonts_get_system_font(FONT_KEY_GOTHIC_24_BOLD));
  text_layer_set_text_alignment(s_text, GTextAlignmentCenter);
  text_layer_set_text(s_text, s_status);
  layer_add_child(root, text_layer_get_layer(s_text));
}

int main(void) {
  s_window = window_create();
  window_set_click_config_provider(s_window, prv_clicks);
  window_set_window_handlers(s_window, (WindowHandlers){.load = prv_load});
  window_stack_push(s_window, true);
  app_message_register_inbox_received(prv_inbox);
  app_message_open(256, 64);
  app_event_loop();
  text_layer_destroy(s_text);
  window_destroy(s_window);
}
