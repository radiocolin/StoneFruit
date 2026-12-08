// A small C bridge from Swift to QuickJS, for running Pebble apps' JavaScript on the watch.
#pragma once

#include <stddef.h>

typedef struct QJSHost QJSHost;

//! A call to `_native.<name>(...)`: its index in the names given to qjs_create, and its
//! arguments as a JSON array. Returns a malloc'd JSON value, or NULL for undefined.
typedef char *(*qjs_native_fn)(void *opaque, int index, const char *args_json);
//! An uncaught exception, with its stack.
typedef void (*qjs_error_fn)(void *opaque, const char *message);

QJSHost *qjs_create(const char *const *names, int count, qjs_native_fn native,
                    qjs_error_fn error, void *opaque);
void qjs_free(QJSHost *host);

//! Sets `_native.<name>` to a string.
void qjs_set_string(QJSHost *host, const char *name, const char *value);
//! Evaluates a script.
void qjs_eval(QJSHost *host, const char *source, const char *filename);
//! Calls a global function with the arguments in a JSON array.
void qjs_call(QJSHost *host, const char *function, const char *args_json);
