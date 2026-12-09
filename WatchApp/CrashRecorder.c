#include "CrashRecorder.h"

#include <fcntl.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

// The file: the console's end (total bytes ever written), a note, and the console as a ring of
// its last LOG_SIZE bytes.
#define NOTE_SIZE 1024
#define LOG_SIZE 8192

typedef struct {
  _Atomic uint64_t end;
  char note[NOTE_SIZE];
  char log[LOG_SIZE];
} Record;

static Record *s_record;

static int prv_open(const char *path, int flags) {
  int fd = open(path, flags, 0644);
  if (fd < 0) return -1;
  if (ftruncate(fd, sizeof(Record)) != 0) {
    close(fd);
    return -1;
  }
  return fd;
}

bool crash_recorder_install(const char *path) {
  int fd = prv_open(path, O_RDWR | O_CREAT | O_TRUNC);
  if (fd < 0) return false;
  void *map = mmap(NULL, sizeof(Record), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  close(fd);
  if (map == MAP_FAILED) return false;
  s_record = map;
  return true;
}

void crash_recorder_log(const void *bytes, size_t len) {
  Record *r = s_record;
  if (!r) return;
  const char *b = bytes;
  uint64_t end = atomic_fetch_add(&r->end, len);
  for (size_t i = 0; i < len; i++) {
    r->log[(end + i) % LOG_SIZE] = b[i];
  }
}

void crash_recorder_note(const char *text) {
  if (s_record) strlcpy(s_record->note, text, NOTE_SIZE);
}

size_t crash_recorder_read(const char *path, char *out, size_t size) {
  int fd = open(path, O_RDONLY);
  if (fd < 0 || size == 0) return 0;
  Record r;
  ssize_t n = read(fd, &r, sizeof(r));
  close(fd);
  if (n != (ssize_t)sizeof(r)) return 0;
  size_t written = 0;
  r.note[NOTE_SIZE - 1] = '\0';
  size_t note = strlen(r.note);
  if (note > 0 && note + 1 < size) {
    memcpy(out, r.note, note);
    out[note] = '\n';
    written = note + 1;
  }
  uint64_t end = atomic_load(&r.end);
  uint64_t start = end > LOG_SIZE ? end - LOG_SIZE : 0;
  for (uint64_t i = start; i < end && written < size; i++) {
    out[written++] = r.log[i % LOG_SIZE];
  }
  return written;
}
