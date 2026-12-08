#include "QuickJSBridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "quickjs.h"

struct QJSHost {
  JSRuntime *rt;
  JSContext *ctx;
  JSValue native;
  qjs_native_fn native_fn;
  qjs_error_fn error_fn;
  void *opaque;
};

static void prv_report(QJSHost *host) {
  JSValue exc = JS_GetException(host->ctx);
  const char *msg = JS_ToCString(host->ctx, exc);
  JSValue stack = JS_GetPropertyStr(host->ctx, exc, "stack");
  const char *trace = JS_IsUndefined(stack) ? NULL : JS_ToCString(host->ctx, stack);
  size_t len = (msg ? strlen(msg) : 0) + (trace ? strlen(trace) : 0) + 4;
  char *text = malloc(len);
  if (text) {
    snprintf(text, len, "%s\n%s", msg ? msg : "?", trace ? trace : "");
    host->error_fn(host->opaque, text);
    free(text);
  }
  if (trace) JS_FreeCString(host->ctx, trace);
  if (msg) JS_FreeCString(host->ctx, msg);
  JS_FreeValue(host->ctx, stack);
  JS_FreeValue(host->ctx, exc);
}

// Promise reactions and other jobs queued by the last call.
static void prv_run_jobs(QJSHost *host) {
  JSContext *ctx;
  for (;;) {
    int r = JS_ExecutePendingJob(host->rt, &ctx);
    if (r == 0) break;
    if (r < 0) prv_report(host);
  }
}

static JSValue prv_native(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv,
                          int magic, JSValueConst *data) {
  QJSHost *host = JS_GetContextOpaque(ctx);
  JSValue args = JS_NewArray(ctx);
  for (int i = 0; i < argc; i++) {
    JS_SetPropertyUint32(ctx, args, (uint32_t)i, JS_DupValue(ctx, argv[i]));
  }
  JSValue json = JS_JSONStringify(ctx, args, JS_UNDEFINED, JS_UNDEFINED);
  JS_FreeValue(ctx, args);
  if (JS_IsException(json)) return json;
  const char *text = JS_ToCString(ctx, json);
  char *result = host->native_fn(host->opaque, magic, text ? text : "[]");
  if (text) JS_FreeCString(ctx, text);
  JS_FreeValue(ctx, json);
  if (!result) return JS_UNDEFINED;
  JSValue value = JS_ParseJSON(ctx, result, strlen(result), "<native>");
  free(result);
  return value;
}

QJSHost *qjs_create(const char *const *names, int count, qjs_native_fn native,
                    qjs_error_fn error, void *opaque) {
  QJSHost *host = calloc(1, sizeof(QJSHost));
  if (!host) return NULL;
  host->rt = JS_NewRuntime();
  JS_SetMemoryLimit(host->rt, 24 * 1024 * 1024);
  JS_SetMaxStackSize(host->rt, 256 * 1024);
  host->ctx = JS_NewContext(host->rt);
  host->native_fn = native;
  host->error_fn = error;
  host->opaque = opaque;
  JS_SetContextOpaque(host->ctx, host);

  host->native = JS_NewObject(host->ctx);
  for (int i = 0; i < count; i++) {
    JSValue fn = JS_NewCFunctionData(host->ctx, prv_native, 0, i, 0, NULL);
    JS_SetPropertyStr(host->ctx, host->native, names[i], fn);
  }
  JSValue global = JS_GetGlobalObject(host->ctx);
  JS_SetPropertyStr(host->ctx, global, "_native", JS_DupValue(host->ctx, host->native));
  JS_FreeValue(host->ctx, global);
  return host;
}

void qjs_free(QJSHost *host) {
  if (!host) return;
  JS_UpdateStackTop(host->rt);
  JS_FreeValue(host->ctx, host->native);
  JS_FreeContext(host->ctx);
  JS_FreeRuntime(host->rt);
  free(host);
}

void qjs_set_string(QJSHost *host, const char *name, const char *value) {
  JS_SetPropertyStr(host->ctx, host->native, name, JS_NewString(host->ctx, value));
}

void qjs_eval(QJSHost *host, const char *source, const char *filename) {
  JS_UpdateStackTop(host->rt);
  JSValue r = JS_Eval(host->ctx, source, strlen(source), filename, JS_EVAL_TYPE_GLOBAL);
  if (JS_IsException(r)) prv_report(host);
  JS_FreeValue(host->ctx, r);
  prv_run_jobs(host);
}

void qjs_call(QJSHost *host, const char *function, const char *args_json) {
  JS_UpdateStackTop(host->rt);
  JSValue global = JS_GetGlobalObject(host->ctx);
  JSValue fn = JS_GetPropertyStr(host->ctx, global, function);
  if (JS_IsFunction(host->ctx, fn)) {
    JSValue args = JS_ParseJSON(host->ctx, args_json, strlen(args_json), "<call>");
    int argc = 0;
    JSValue argv[12];
    if (!JS_IsException(args)) {
      JSValue length = JS_GetPropertyStr(host->ctx, args, "length");
      int32_t n = 0;
      JS_ToInt32(host->ctx, &n, length);
      JS_FreeValue(host->ctx, length);
      for (argc = 0; argc < n && argc < 12; argc++) {
        argv[argc] = JS_GetPropertyUint32(host->ctx, args, (uint32_t)argc);
      }
    }
    JSValue r = JS_Call(host->ctx, fn, global, argc, argv);
    if (JS_IsException(r)) prv_report(host);
    JS_FreeValue(host->ctx, r);
    for (int i = 0; i < argc; i++) JS_FreeValue(host->ctx, argv[i]);
    JS_FreeValue(host->ctx, args);
  }
  JS_FreeValue(host->ctx, fn);
  JS_FreeValue(host->ctx, global);
  prv_run_jobs(host);
}
