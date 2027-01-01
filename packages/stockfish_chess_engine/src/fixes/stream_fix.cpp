// Taken from https://github.com/jusax23/flutter_stockfish_plugin

#include "stream_fix.h"

bool FakeStream::try_get_line(std::string& val) {
    std::unique_lock<std::mutex> lock(mutex_guard);
    if (string_queue.empty() || closed.load(std::memory_order_relaxed)) return false;
    val = string_queue.front();
    string_queue.pop();
    return true;
}

void FakeStream::close() {
    std::lock_guard<std::mutex> lock(mutex_guard);
    closed.store(true, std::memory_order_release);
    mutex_signal.notify_all();
}
void FakeStream::reopen() {
    std::lock_guard<std::mutex> lock(mutex_guard);
    if (!closed.load(std::memory_order_relaxed)) return;
    closed.store(false, std::memory_order_release);
    mutex_signal.notify_all();
}
void FakeStream::clear() {
    std::lock_guard<std::mutex> lock(mutex_guard);
    std::queue<std::string> empty;
    std::swap(string_queue, empty);
}
bool FakeStream::is_closed() { return closed.load(std::memory_order_acquire); }
void FakeStream::set_max_queue_size(size_t limit) {
    std::lock_guard<std::mutex> lock(mutex_guard);
    max_queue_size = limit;
}

std::streambuf* FakeStream::rdbuf() { return nullptr; }

std::streambuf* FakeStream::rdbuf(std::streambuf* buf) { return nullptr; }

bool std::getline(FakeStream& is, std::string& str) {
    if (is.is_closed()) return false;
    is >> str;
    if (is.is_closed()) return false;
    return true;
}

FakeStream fakeout;
FakeStream fakein;
FakeStream fakeerr;
std::string fakeendl("\n");