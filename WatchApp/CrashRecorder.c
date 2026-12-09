#include "CrashRecorder.h"

#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

// Everything the handler uses is ready before a crash: it may only call what's safe in a signal
// handler, so no allocating and no locks.

static char s_path[1024];
static char s_header[4096];
static char s_note[1024];

#define LOG_SIZE 8192
static char s_log[LOG_SIZE];
static atomic_size_t s_log_end;  // Total bytes ever written; the ring holds the last LOG_SIZE.

static const int s_signals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP, SIGSYS};
#define NUM_SIGNALS (sizeof(s_signals) / sizeof(s_signals[0]))
static struct sigaction s_previous[NUM_SIGNALS];
static atomic_int s_handling;

static void prv_write(int fd, const char *s) {
  size_t len = strlen(s);
  while (len > 0) {
    ssize_t n = write(fd, s, len);
    if (n <= 0) return;
    s += n;
    len -= (size_t)n;
  }
}

static void prv_write_number(int fd, long value) {
  char buf[24];
  int i = sizeof(buf) - 1;
  buf[i] = '\0';
  int negative = value < 0;
  unsigned long v = negative ? (unsigned long)(-value) : (unsigned long)value;
  do {
    buf[--i] = (char)('0' + v % 10);
    v /= 10;
  } while (v && i > 1);
  if (negative) buf[--i] = '-';
  prv_write(fd, &buf[i]);
}

static const char *prv_signal_name(int sig) {
  switch (sig) {
    case SIGABRT: return "SIGABRT (abort)";
    case SIGSEGV: return "SIGSEGV (bad memory access)";
    case SIGBUS: return "SIGBUS (bad memory access)";
    case SIGILL: return "SIGILL (illegal instruction)";
    case SIGFPE: return "SIGFPE (arithmetic error)";
    case SIGTRAP: return "SIGTRAP (Swift runtime error or trap)";
    case SIGSYS: return "SIGSYS (bad system call)";
    default: return "signal";
  }
}

static void prv_handler(int sig, siginfo_t *info, void *context) {
  if (atomic_exchange(&s_handling, 1) == 0) {
    int fd = open(s_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
      prv_write(fd, s_header);
      prv_write(fd, "Time: ");
      prv_write_number(fd, (long)time(NULL));
      prv_write(fd, "\nCrash: ");
      prv_write(fd, prv_signal_name(sig));
      prv_write(fd, " at address 0x");
      char hex[17];
      uintptr_t addr = (uintptr_t)(info ? info->si_addr : 0);
      for (int i = 15; i >= 0; i--) {
        hex[i] = "0123456789abcdef"[addr & 0xf];
        addr >>= 4;
      }
      hex[16] = '\0';
      prv_write(fd, hex);
      prv_write(fd, "\n");
      if (s_note[0]) {
        prv_write(fd, "Exception: ");
        prv_write(fd, s_note);
        prv_write(fd, "\n");
      }
      prv_write(fd, "\nBacktrace:\n");
      void *frames[64];
      int count = backtrace(frames, 64);
      backtrace_symbols_fd(frames, count, fd);

      prv_write(fd, "\nPebbleOS console:\n");
      size_t end = atomic_load(&s_log_end);
      size_t start = end > LOG_SIZE ? end - LOG_SIZE : 0;
      for (size_t i = start; i < end; i++) {
        char c = s_log[i % LOG_SIZE];
        if (write(fd, &c, 1) != 1) break;
      }
      prv_write(fd, "\n");
      close(fd);
    }
  }
  // Let the crash go on as it would have.
  for (size_t i = 0; i < NUM_SIGNALS; i++) {
    if (s_signals[i] == sig) {
      sigaction(sig, &s_previous[i], NULL);
      break;
    }
  }
  raise(sig);
}

void crash_recorder_install(const char *path, const char *header) {
  strlcpy(s_path, path, sizeof(s_path));
  strlcpy(s_header, header, sizeof(s_header));
  // Its first call loads what it needs, which mustn't happen in the handler.
  void *warm[1];
  backtrace(warm, 1);

  struct sigaction action = {0};
  action.sa_sigaction = prv_handler;
  action.sa_flags = SA_SIGINFO;
  sigemptyset(&action.sa_mask);
  for (size_t i = 0; i < NUM_SIGNALS; i++) {
    sigaction(s_signals[i], &action, &s_previous[i]);
  }
}

void crash_recorder_log(const void *bytes, size_t len) {
  const char *b = bytes;
  size_t end = atomic_fetch_add(&s_log_end, len);
  for (size_t i = 0; i < len; i++) {
    s_log[(end + i) % LOG_SIZE] = b[i];
  }
}

void crash_recorder_note(const char *text) {
  strlcpy(s_note, text, sizeof(s_note));
}
