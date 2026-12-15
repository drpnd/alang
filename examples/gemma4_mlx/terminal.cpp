// The terminal side of the MLX bridge (mlx_bridge.h): a line editor for
// the chat's messages, and the terminal during an answer.
//
// The editor keeps the line as UTF-8 bytes and moves by characters; it
// draws the prompt and the line again after every key, over as many rows
// as the line takes (a CJK character or an emoji takes two columns).  When
// the input is not a terminal, a line is read as it is.

#include "mlx_bridge.h"

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <vector>

#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

namespace {

struct termios g_saved;           // the terminal as the program found it
bool g_have_saved = false;
bool g_changed = false;           // g_saved must be put back
volatile sig_atomic_t g_int = 0;  // Ctrl-C during an answer
bool g_handlers = false;
std::vector<std::string> g_history;

void restore_terminal() {
    if (g_changed) {
        tcsetattr(STDIN_FILENO, TCSANOW, &g_saved);
        g_changed = false;
    }
}

void on_fatal(int sig) {
    restore_terminal();
    signal(sig, SIG_DFL);
    raise(sig);
}

void install_handlers() {
    if (g_handlers) return;
    g_handlers = true;
    atexit(restore_terminal);
    for (int s : {SIGTERM, SIGHUP, SIGQUIT})
        signal(s, on_fatal);
}

bool save_terminal() {
    if (!g_have_saved) {
        if (tcgetattr(STDIN_FILENO, &g_saved) != 0) return false;
        g_have_saved = true;
    }
    install_handlers();
    return true;
}

void out(const std::string &s) {
    size_t done = 0;
    while (done < s.size()) {
        ssize_t w = write(STDOUT_FILENO, s.data() + done, s.size() - done);
        if (w < 0 && errno == EINTR) continue;
        if (w <= 0) return;
        done += w;
    }
}

int read_byte() {
    unsigned char c;
    for (;;) {
        ssize_t r = read(STDIN_FILENO, &c, 1);
        if (r == 1) return c;
        if (r < 0 && errno == EINTR) continue;
        return -1;
    }
}

// Bytes of the UTF-8 character that starts with byte c.
int utf8_len(unsigned char c) {
    if (c < 0x80) return 1;
    if ((c & 0xE0) == 0xC0) return 2;
    if ((c & 0xF0) == 0xE0) return 3;
    if ((c & 0xF8) == 0xF0) return 4;
    return 1;
}

bool is_cont(unsigned char c) { return (c & 0xC0) == 0x80; }

// Columns of a character: two for the wide ones of East Asian scripts and
// for most emoji, none for combining marks, one otherwise.
int char_width(unsigned cp) {
    if (cp == 0) return 0;
    if ((cp >= 0x0300 && cp <= 0x036F) || (cp >= 0x200B && cp <= 0x200F) ||
        (cp >= 0xFE00 && cp <= 0xFE0F))
        return 0;
    if ((cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0x303E) ||
        (cp >= 0x3041 && cp <= 0x33FF) || (cp >= 0x3400 && cp <= 0x4DBF) ||
        (cp >= 0x4E00 && cp <= 0x9FFF) || (cp >= 0xA000 && cp <= 0xA4CF) ||
        (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF) ||
        (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60) ||
        (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1F64F) ||
        (cp >= 0x1F900 && cp <= 0x1F9FF) || (cp >= 0x20000 && cp <= 0x3FFFD))
        return 2;
    return 1;
}

// Columns of s[from, to).
int width(const std::string &s, size_t from, size_t to) {
    int w = 0;
    size_t i = from;
    while (i < to) {
        unsigned char c = s[i];
        int n = utf8_len(c);
        unsigned cp = n == 1 ? c : (c & (0x7F >> n));
        for (int k = 1; k < n && i + k < to; k++) cp = (cp << 6) | (s[i + k] & 0x3F);
        w += char_width(cp);
        i += n;
    }
    return w;
}

int columns() {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0) return ws.ws_col;
    return 80;
}

class Editor {
  public:
    Editor(const std::string &prompt, size_t max) : prompt_(prompt), max_(max) {}

    // Returns 1 for a line, -1 at the end of the input, -2 for Ctrl-C.
    int run() {
        out(prompt_);
        cursor_row_ = 0;
        size_t hist = g_history.size();
        std::string draft;
        for (;;) {
            int c = read_byte();
            if (c < 0) return line_.empty() ? -1 : 1;
            switch (c) {
            case '\r':
            case '\n':
                end_of_line();
                return 1;
            case 3:  // Ctrl-C
                out("^C");
                end_of_line();
                line_.clear();
                return -2;
            case 4:  // Ctrl-D: the end on an empty line, else delete
                if (line_.empty()) {
                    end_of_line();
                    return -1;
                }
                del_forward();
                break;
            case 127:
            case 8:
                del_back();
                break;
            case 1: pos_ = 0; break;                   // Ctrl-A
            case 5: pos_ = line_.size(); break;        // Ctrl-E
            case 2: left(); break;                     // Ctrl-B
            case 6: right(); break;                    // Ctrl-F
            case 11: line_.erase(pos_); break;         // Ctrl-K
            case 21: line_.erase(0, pos_); pos_ = 0; break;  // Ctrl-U
            case 23: del_word(); break;                // Ctrl-W
            case 12: out("\x1b[H\x1b[2J"); cursor_row_ = 0; break;  // Ctrl-L
            case 27: {                                 // escape sequences
                int a = read_byte(), b = read_byte();
                if (a == '[' || a == 'O') {
                    if (b >= '0' && b <= '9') {
                        int t = read_byte();
                        if (t == '~') {
                            if (b == '3') del_forward();
                            else if (b == '1' || b == '7') pos_ = 0;
                            else if (b == '4' || b == '8') pos_ = line_.size();
                        }
                    } else if (b == 'D') {
                        left();
                    } else if (b == 'C') {
                        right();
                    } else if (b == 'H') {
                        pos_ = 0;
                    } else if (b == 'F') {
                        pos_ = line_.size();
                    } else if (b == 'A' || b == 'B') {
                        // earlier and later lines; the line being written
                        // is kept as the latest
                        if (hist == g_history.size()) draft = line_;
                        if (b == 'A' && hist > 0) hist--;
                        else if (b == 'B' && hist < g_history.size()) hist++;
                        line_ = hist == g_history.size() ? draft : g_history[hist];
                        pos_ = line_.size();
                    }
                }
                break;
            }
            default:
                if (c >= 32) insert(c);
                break;
            }
            refresh();
        }
    }

    const std::string &line() const { return line_; }

  private:
    std::string prompt_, line_;
    size_t max_, pos_ = 0;
    int cursor_row_ = 0;  // the row of the cursor below the prompt's

    void insert(int c) {
        std::string ch(1, (char)c);
        for (int k = 1; k < utf8_len((unsigned char)c); k++) {
            int d = read_byte();
            if (d < 0 || !is_cont((unsigned char)d)) return;  // not UTF-8: drop it
            ch += (char)d;
        }
        if (line_.size() + ch.size() >= max_) return;
        line_.insert(pos_, ch);
        pos_ += ch.size();
    }
    void left() {
        while (pos_ > 0) {
            pos_--;
            if (!is_cont((unsigned char)line_[pos_])) break;
        }
    }
    void right() {
        if (pos_ < line_.size()) pos_ += utf8_len((unsigned char)line_[pos_]);
        if (pos_ > line_.size()) pos_ = line_.size();
    }
    void del_back() {
        size_t end = pos_;
        left();
        line_.erase(pos_, end - pos_);
    }
    void del_forward() {
        size_t start = pos_;
        right();
        line_.erase(start, pos_ - start);
        pos_ = start;
    }
    void del_word() {
        size_t end = pos_;
        while (pos_ > 0 && line_[pos_ - 1] == ' ') pos_--;
        while (pos_ > 0 && line_[pos_ - 1] != ' ') pos_--;
        line_.erase(pos_, end - pos_);
    }

    // Draw the prompt and the line from the row the prompt starts on.
    void refresh() {
        int cols = columns();
        int pw = width(prompt_, 0, prompt_.size());
        int total = pw + width(line_, 0, line_.size());
        int at = pw + width(line_, 0, pos_);
        std::string s;
        if (cursor_row_ > 0) s += "\x1b[" + std::to_string(cursor_row_) + "A";
        s += "\r\x1b[J" + prompt_ + line_;
        // at the right edge the terminal waits to wrap: go to the next row
        if (total > 0 && total % cols == 0) s += "\r\n";
        int end_row = total / cols;
        int row = at / cols;
        if (end_row > row) s += "\x1b[" + std::to_string(end_row - row) + "A";
        s += "\r";
        if (at % cols) s += "\x1b[" + std::to_string(at % cols) + "C";
        cursor_row_ = row;
        out(s);
    }

    void end_of_line() {
        int cols = columns();
        int pw = width(prompt_, 0, prompt_.size());
        int total = pw + width(line_, 0, line_.size());
        int end_row = total / cols;
        if (end_row > cursor_row_) out("\x1b[" + std::to_string(end_row - cursor_row_) + "B");
        out("\r\n");
    }
};

int64_t copy_line(const std::string &line, char *buf, int64_t max) {
    size_t n = line.size();
    if ((int64_t)n > max - 1) {
        n = max - 1;
        while (n > 0 && is_cont((unsigned char)line[n])) n--;
        fprintf(stderr, "gemma4_mlx: the line was cut to %zu bytes\n", n);
    }
    memcpy(buf, line.data(), n);
    buf[n] = 0;
    return (int64_t)n;
}

void on_sigint(int) {
    if (g_int) {
        // a second Ctrl-C before the first was seen: stop
        restore_terminal();
        signal(SIGINT, SIG_DFL);
        raise(SIGINT);
        return;
    }
    g_int = 1;
}

}  // namespace

extern "C" {

int64_t gm_read_line(char *buf, int64_t max, const char *prompt) {
    if (max < 1) return -1;
    if (!isatty(STDIN_FILENO) || !save_terminal()) {
        std::string line;
        int c;
        while ((c = read_byte()) >= 0 && c != '\n') line += (char)c;
        if (c < 0 && line.empty()) return -1;
        if (!line.empty() && line.back() == '\r') line.pop_back();
        return copy_line(line, buf, max);
    }
    struct termios raw = g_saved;
    raw.c_iflag &= ~(ICRNL | IXON);
    raw.c_lflag &= ~(ECHO | ICANON | ISIG | IEXTEN);
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    tcsetattr(STDIN_FILENO, TCSANOW, &raw);
    g_changed = true;
    Editor ed(prompt ? prompt : "", (size_t)max);
    int r = ed.run();
    restore_terminal();
    if (r < 0) {
        buf[0] = 0;
        return r;
    }
    if (!ed.line().empty() && (g_history.empty() || g_history.back() != ed.line()))
        g_history.push_back(ed.line());
    return copy_line(ed.line(), buf, max);
}

int64_t gm_answer_begin(void) {
    g_int = 0;
    signal(SIGINT, on_sigint);
    if (isatty(STDIN_FILENO) && save_terminal()) {
        struct termios t = g_saved;
        t.c_lflag &= ~ECHO;  // what is typed meanwhile waits for the next line
        tcsetattr(STDIN_FILENO, TCSANOW, &t);
        g_changed = true;
    }
    return 0;
}

int64_t gm_answer_end(void) {
    if (g_changed) {
        tcsetattr(STDIN_FILENO, TCSANOW, &g_saved);
        g_changed = false;
    }
    signal(SIGINT, SIG_DFL);
    int64_t was = g_int;
    g_int = 0;
    return was;
}

int64_t gm_interrupted(void) { return g_int ? 1 : 0; }

int64_t gm_time_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

}  // extern "C"
