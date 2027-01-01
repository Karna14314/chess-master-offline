// Taken from https://github.com/jusax23/flutter_stockfish_plugin

#ifndef _STREAM_FIX_H_
#define _STREAM_FIX_H_
#include <atomic>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <queue>
#include <sstream>

template <typename T>
inline std::string stringify(const T& input) {
    std::ostringstream output;  // from   www  .ja va  2s  . com
    output << input;
    return output.str();
}

inline bool is_protected_uci_token(const std::string& val) {
    return val.find("bestmove") != std::string::npos ||
           val.find("readyok") != std::string::npos ||
           val.find("uciok") != std::string::npos ||
           val.find(" ponder") != std::string::npos ||
           val.rfind("id ", 0) == 0 ||
           val.rfind("option ", 0) == 0;
}

class FakeStream {
   public:
    template <typename T>
    FakeStream& operator<<(const T& val) {
        if (closed.load(std::memory_order_acquire)) return *this;
        std::string text = stringify(val);
        std::lock_guard<std::mutex> lock(mutex_guard);
        if (closed.load(std::memory_order_relaxed)) return *this;
        if (max_queue_size > 0 && string_queue.size() >= max_queue_size) {
            if (!is_protected_uci_token(text) &&
                !is_protected_uci_token(string_queue.front())) {
                string_queue.pop();
            } else if (string_queue.size() >= max_queue_size * 2) {
                string_queue.pop();
            }
        }
        string_queue.push(std::move(text));
        mutex_signal.notify_one();
        return *this;
    };
    template <typename T>
    FakeStream& operator>>(T& val) {
        if (closed.load(std::memory_order_acquire)) return *this;
        std::unique_lock<std::mutex> lock(mutex_guard);
        mutex_signal.wait(lock, [this] {
            return !string_queue.empty() ||
                   closed.load(std::memory_order_relaxed);
        });
        if (closed.load(std::memory_order_relaxed)) return *this;
        val = string_queue.front();
        string_queue.pop();
        return *this;
    };

    bool try_get_line(std::string& val);

    void close();
    void reopen();
    void clear();
    bool is_closed();
    void set_max_queue_size(size_t limit);

    std::streambuf* rdbuf();
    std::streambuf* rdbuf(std::streambuf* __sb);

   private:
    std::atomic<bool> closed{false};
    size_t max_queue_size = 0;
    std::queue<std::string> string_queue;
    //std::string line;
    std::mutex mutex_guard;
    std::condition_variable mutex_signal;
};

namespace std {
bool getline(FakeStream& is, std::string& str);
}  // namespace std

// #define endl fakeendl
// #define cout fakeout
// #define cin fakein

extern FakeStream fakeout;
extern FakeStream fakein;
extern FakeStream fakeerr;
extern std::string fakeendl;

#endif