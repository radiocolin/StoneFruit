#pragma once

#include <stdbool.h>
#include <stddef.h>

/// Keeps what a crash report needs in a file mapped into memory, which the kernel keeps when
/// StoneFruit crashes: watchOS ends an app that handles crash signals itself ("sigaction on fatal
/// signals is not supported"), so nothing can be written as it crashes.
///
/// Maps `path`, which holds the last of PebbleOS's console and any note. Returns false if it
/// couldn't.
bool crash_recorder_install(const char *path);

/// Keeps the most recent PebbleOS console output.
void crash_recorder_log(const void *bytes, size_t len);

/// Keeps `text`, such as an Objective-C exception's reason, for the report of a crash it causes.
void crash_recorder_note(const char *text);

/// Copies what the file kept, from the last run: the note, then the console, oldest first.
/// Returns the length written to `out`.
size_t crash_recorder_read(const char *path, char *out, size_t size);
