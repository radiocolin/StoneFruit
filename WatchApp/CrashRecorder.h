#pragma once

#include <stddef.h>

/// Records a crash where the watch can find it next launch: watchOS keeps no crash reports an
/// app can read. On a fatal signal it writes `header`, the signal, a backtrace and the last of
/// PebbleOS's console to `path`, then lets the crash go on.
void crash_recorder_install(const char *path, const char *header);

/// Keeps the most recent PebbleOS console output, for a crash report.
void crash_recorder_log(const void *bytes, size_t len);

/// Writes `text`, an Objective-C exception's reason, ahead of the crash it causes.
void crash_recorder_note(const char *text);
