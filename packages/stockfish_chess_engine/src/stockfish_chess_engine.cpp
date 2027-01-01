#include "stockfish_chess_engine.h"

#include "fixes/fixes.h"
#include <atomic>
#include <string>

#include "Stockfish/src/main.h"

#define BUFFER_SIZE 1024
#define MAX_OUTPUT_QUEUE_SIZE 2048

const char *QUITOK = "quit\n";

int main(int, char **);

char buffer[BUFFER_SIZE + 1];
char errBuffer[BUFFER_SIZE + 1];
static std::atomic<bool> g_stockfish_running{false};

struct RunningGuard {
  ~RunningGuard() { g_stockfish_running.store(false, std::memory_order_release); }
};

FFI_PLUGIN_EXPORT int stockfish_main() {
  bool expected = false;
  if (!g_stockfish_running.compare_exchange_strong(
          expected, true, std::memory_order_acq_rel)) {
    return 2; // Previous native engine loop has not exited yet
  }
  RunningGuard guard;

  fakeout.set_max_queue_size(MAX_OUTPUT_QUEUE_SIZE);
  fakeerr.set_max_queue_size(MAX_OUTPUT_QUEUE_SIZE);
  fakein.clear();
  fakeout.clear();
  fakeerr.clear();
  fakeout.reopen();
  fakein.reopen();
  fakeerr.reopen();

  int argc = 1;
  char *argv[] = {(char *)""};
  int exitCode = main(argc, argv);

#if _WIN32
  Sleep(100);
#else
  usleep(100);
#endif

  fakeout.close();
  fakein.close();
  fakeerr.close();

  return exitCode;
}

FFI_PLUGIN_EXPORT ssize_t stockfish_stdin_write(char *data) {
  std::string val(data);
  fakein << val << fakeendl;
  return val.length();
}

FFI_PLUGIN_EXPORT char* stockfish_stdout_read() {
  std::string outputLine;
  if (fakeout.try_get_line(outputLine)) {
    size_t len = outputLine.length();
    size_t i;
    for (i = 0; i < len && i < BUFFER_SIZE; i++) {
      buffer[i] = outputLine[i];
    }
    buffer[i] = 0;
    return buffer;
  }
  return nullptr; // No data available
}

FFI_PLUGIN_EXPORT char* stockfish_stderr_read() {
  std::string errorLine;
  if (fakeerr.try_get_line(errorLine)) {
    size_t len = errorLine.length();
    size_t i;
    for (i = 0; i < len && i < BUFFER_SIZE; i++) {
      errBuffer[i] = errorLine[i];
    }
    errBuffer[i] = 0;
    return errBuffer;
  }
  return nullptr; // No data available
}
