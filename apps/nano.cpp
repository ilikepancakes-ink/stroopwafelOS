// apps/nano.cpp — a nano-like text editor for StroopwafelOS.
//
// Not GNU nano: that needs ncurses, termios, a POSIX libc and a real
// filesystem, none of which exist here. This is a small editor in
// the same spirit — the same screen layout (title bar, text area,
// status bar, two help lines) and the same keybindings (^O write,
// ^X exit, ^K cut, ^U uncut, ^W search, ^G help, arrows, PgUp/PgDn)
// — written against the .exc API: read_keycode for arrows and
// Ctrl+letter, set_cursor/set_attr for the screen, fs_load/fs_save
// for files. Run it with `nano [file]` or `open nano.exc [file]`;
// it is a default system binary, embedded in the kernel.
//
// The text is a plain array with memmove insert/delete (a gap buffer
// would be faster for large files, but 32 KiB is small enough that a
// shift per keystroke is unnoticeable). Tabs are stored as real tabs
// and drawn expanded to 4 columns. The buffer holds at most
// 32767 characters; the file size limit is the same.
//
// Screen layout (80x25, one column is left blank on every row —
// print_char wraps and scrolls if the 80th cell of the last row is
// written, so nothing is ever drawn in column 79):
//   row 0:    title bar (inverse) — "nano" and the filename
//   rows 1-21: text area (21 rows)
//   row 22:   status bar (inverse) — filename, Modified, position, messages
//   rows 23-24: help lines

#include "exc.h"

// --- small libc stand-ins (freestanding: no standard library) --------
extern "C" {
void* memcpy(void* dst, const void* src, unsigned int n) {
    unsigned char* d = (unsigned char*)dst;
    const unsigned char* s = (const unsigned char*)src;
    for (unsigned int i = 0; i < n; i++) d[i] = s[i];
    return dst;
}
void* memmove(void* dst, const void* src, unsigned int n) {
    unsigned char* d = (unsigned char*)dst;
    const unsigned char* s = (const unsigned char*)src;
    if (d <= s) {
        for (unsigned int i = 0; i < n; i++) d[i] = s[i];
    } else {
        for (unsigned int i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}
void* memset(void* dst, int v, unsigned int n) {
    unsigned char* d = (unsigned char*)dst;
    for (unsigned int i = 0; i < n; i++) d[i] = (unsigned char)v;
    return dst;
}
}

static unsigned int str_len(const char* s) {
    unsigned int n = 0;
    while (s[n]) n++;
    return n;
}
static void str_copy(char* dst, const char* src, unsigned int max) {
    unsigned int i = 0;
    while (src[i] && i < max - 1) { dst[i] = src[i]; i++; }
    dst[i] = 0;
}

// --- configuration -------------------------------------------------------
static const unsigned int BUF_SIZE = 32768;
static const unsigned int CUT_SIZE = 8192;
static const int TEXT_ROWS = 21;      // rows 1..21
static const int STATUS_ROW = 22;
static const int HELP_ROW1 = 23;
static const int HELP_ROW2 = 24;
static const int COLS = 79;           // never draw in column 79 (see above)
static const unsigned char ATTR_NORMAL = 0x07;
static const unsigned char ATTR_INVERSE = 0x70;

// --- editor state ----------------------------------------------------------
static char text[BUF_SIZE];
static unsigned int text_len = 0;
static char filename[64];
static unsigned int cursor_pos = 0;
static unsigned int top_line = 0;     // first visible line (0-based)
static unsigned int want_col = 0;     // remembered column for up/down
static bool modified = false;
static char cut_buf[CUT_SIZE];
static unsigned int cut_len = 0;
static char msg[128];
static char search_str[64];

// --- line helpers (scan-based; the buffer is small) ------------------------
static unsigned int line_count() {
    unsigned int n = 1;
    for (unsigned int i = 0; i < text_len; i++) if (text[i] == '\n') n++;
    return n;
}
static unsigned int line_start(unsigned int line) {
    unsigned int l = 0, i = 0;
    while (i < text_len && l < line) { if (text[i] == '\n') l++; i++; }
    return i;
}
static unsigned int line_end(unsigned int line) {
    unsigned int i = line_start(line);
    while (i < text_len && text[i] != '\n') i++;
    return i;
}
static unsigned int pos_line(unsigned int pos) {
    unsigned int l = 0;
    for (unsigned int i = 0; i < pos && i < text_len; i++)
        if (text[i] == '\n') l++;
    return l;
}
// Display column of pos (tabs expand to the next multiple of 4).
static unsigned int pos_col(unsigned int pos) {
    unsigned int s = line_start(pos_line(pos));
    unsigned int col = 0;
    for (unsigned int i = s; i < pos; i++) {
        if (text[i] == '\t') col = (col + 4) & ~3u;
        else col++;
    }
    return col;
}
// Absolute position of the character at display column `col` on `line`
// (or the line end if the line is shorter).
static unsigned int line_col_pos(unsigned int line, unsigned int col) {
    unsigned int s = line_start(line), e = line_end(line);
    unsigned int c = 0;
    for (unsigned int i = s; i < e; i++) {
        unsigned int w = (text[i] == '\t') ? (4 - (c & 3)) : 1;
        if (c + w > col) return i;
        c += w;
    }
    return e;
}
static unsigned int count_lines() {
    // Lines as nano counts them for "Wrote N lines".
    if (text_len == 0) return 0;
    unsigned int n = 1;
    for (unsigned int i = 0; i < text_len; i++) if (text[i] == '\n') n++;
    if (text[text_len - 1] == '\n') n--;
    return n;
}

// --- message ---------------------------------------------------------------
static void set_msg(const char* s) { str_copy(msg, s, sizeof(msg)); }

// --- drawing ---------------------------------------------------------------
static unsigned int draw_str(const char* s, unsigned int col) {
    while (*s && col < (unsigned int)COLS) {
        exc_print_char(*s);
        s++;
        col++;
    }
    return col;
}
static void draw_padded(const char* s, unsigned char attr) {
    exc_set_attr(attr);
    unsigned int col = draw_str(s, 0);
    while (col < (unsigned int)COLS) { exc_print_char(' '); col++; }
}
// Print text[s..e) with tabs expanded, padded with spaces to COLS.
static void draw_text_line(unsigned int s, unsigned int e) {
    unsigned int col = 0;
    for (unsigned int i = s; i < e && col < (unsigned int)COLS; i++) {
        if (text[i] == '\t') {
            unsigned int n = 4 - (col & 3);
            for (unsigned int j = 0; j < n && col < (unsigned int)COLS; j++) {
                exc_print_char(' ');
                col++;
            }
        } else {
            exc_print_char(text[i]);
            col++;
        }
    }
    while (col < (unsigned int)COLS) { exc_print_char(' '); col++; }
}
static unsigned int append_str(char* dst, unsigned int pos, const char* src) {
    while (*src) dst[pos++] = *src++;
    return pos;
}
static unsigned int append_num(char* dst, unsigned int pos, unsigned int n) {
    char tmp[12];
    int i = 0;
    if (n == 0) tmp[i++] = '0';
    else while (n > 0) { tmp[i++] = (char)('0' + (n % 10)); n /= 10; }
    while (i > 0) dst[pos++] = tmp[--i];
    return pos;
}
static void ensure_visible() {
    unsigned int line = pos_line(cursor_pos);
    if (line < top_line) top_line = line;
    if (line >= top_line + (unsigned int)TEXT_ROWS)
        top_line = line - (unsigned int)TEXT_ROWS + 1;
}
static void draw_all() {
    ensure_visible();
    char buf[160];
    // Title bar.
    unsigned int p = 0;
    p = append_str(buf, p, "  nano  ");
    p = append_str(buf, p, filename[0] ? filename : "[ New File ]");
    buf[p] = 0;
    exc_set_cursor(0, 0);
    draw_padded(buf, ATTR_INVERSE);
    // Text area.
    exc_set_attr(ATTR_NORMAL);
    unsigned int nlines = line_count();
    for (int r = 0; r < TEXT_ROWS; r++) {
        unsigned int line = top_line + (unsigned int)r;
        exc_set_cursor(0, 1 + r);
        if (line < nlines) draw_text_line(line_start(line), line_end(line));
        else draw_text_line(0, 0);   // blank row, padded with spaces
    }
    // Status bar: a message wins; otherwise filename + position.
    p = 0;
    if (msg[0]) {
        p = append_str(buf, p, "  ");
        p = append_str(buf, p, msg);
    } else {
        p = append_str(buf, p, "  ");
        p = append_str(buf, p, filename[0] ? filename : "[ New File ]");
        if (modified) p = append_str(buf, p, "  [Modified]");
        p = append_str(buf, p, "   Line ");
        p = append_num(buf, p, pos_line(cursor_pos) + 1);
        p = append_str(buf, p, "/");
        p = append_num(buf, p, nlines);
        p = append_str(buf, p, ", Col ");
        p = append_num(buf, p, pos_col(cursor_pos) + 1);
    }
    buf[p] = 0;
    exc_set_cursor(0, STATUS_ROW);
    draw_padded(buf, ATTR_INVERSE);
    // Help lines.
    exc_set_cursor(0, HELP_ROW1);
    draw_padded("^G Get Help  ^O Write Out  ^W Where Is  ^K Cut  ^X Exit", ATTR_NORMAL);
    exc_set_cursor(0, HELP_ROW2);
    draw_padded("^Y Prev Pg   ^V Next Pg   ^U Uncut    ^C Cur Pos", ATTR_NORMAL);
    // The hardware cursor goes to the edit position.
    exc_set_attr(ATTR_NORMAL);
    exc_set_cursor(pos_col(cursor_pos), 1 + (int)(pos_line(cursor_pos) - top_line));
}

// --- prompts ---------------------------------------------------------------
// Read a line of input on the status row. Returns false on Ctrl+C.
static bool prompt_line(const char* label, char* out, unsigned int out_max,
                        const char* initial) {
    unsigned int len = 0;
    while (initial[len] && len < out_max - 1) { out[len] = initial[len]; len++; }
    out[len] = 0;
    while (1) {
        exc_set_cursor(0, STATUS_ROW);
        exc_set_attr(ATTR_INVERSE);
        unsigned int col = draw_str(label, 0);
        col = draw_str(out, col);
        while (col < (unsigned int)COLS) { exc_print_char(' '); col++; }
        exc_set_cursor(col, STATUS_ROW);
        exc_set_attr(ATTR_NORMAL);
        unsigned int ev = exc_read_keycode();
        unsigned int a = ev & 0xFF;
        unsigned int sp = (ev >> 8) & 0xFF;
        if (a == 3) return false;              // Ctrl+C cancels
        if (a == 13) return true;              // Enter confirms
        if (a == 8) { if (len > 0) out[--len] = 0; continue; }
        if (sp == EXC_KEY_DEL) continue;
        if (a >= 32 && a <= 126 && len < out_max - 1) {
            out[len++] = (char)a;
            out[len] = 0;
        }
    }
}
// Yes/No/Cancel prompt on the status row. 1 = yes, 0 = no, -1 = cancel.
static int prompt_yn(const char* label) {
    exc_set_cursor(0, STATUS_ROW);
    exc_set_attr(ATTR_INVERSE);
    unsigned int col = draw_str(label, 0);
    while (col < (unsigned int)COLS) { exc_print_char(' '); col++; }
    exc_set_cursor(col, STATUS_ROW);
    exc_set_attr(ATTR_NORMAL);
    while (1) {
        unsigned int ev = exc_read_keycode();
        unsigned int a = ev & 0xFF;
        if (a == 'y' || a == 'Y') return 1;
        if (a == 'n' || a == 'N') return 0;
        if (a == 'c' || a == 'C' || a == 3) return -1;
    }
}

// --- editing ---------------------------------------------------------------
static void insert_char(char c) {
    if (text_len >= BUF_SIZE - 1) { set_msg("Buffer full"); return; }
    msg[0] = 0;
    memmove(text + cursor_pos + 1, text + cursor_pos, text_len - cursor_pos);
    text[cursor_pos] = c;
    text_len++;
    cursor_pos++;
    want_col = pos_col(cursor_pos);
    modified = true;
}
static void backspace() {
    if (cursor_pos == 0) return;
    msg[0] = 0;
    memmove(text + cursor_pos - 1, text + cursor_pos, text_len - cursor_pos);
    text_len--;
    cursor_pos--;
    want_col = pos_col(cursor_pos);
    modified = true;
}
static void delete_key() {
    if (cursor_pos >= text_len) return;
    msg[0] = 0;
    memmove(text + cursor_pos, text + cursor_pos + 1, text_len - cursor_pos - 1);
    text_len--;
    modified = true;
}
static void move_left() {
    if (cursor_pos > 0) cursor_pos--;
    want_col = pos_col(cursor_pos);
}
static void move_right() {
    if (cursor_pos < text_len) cursor_pos++;
    want_col = pos_col(cursor_pos);
}
static void move_up() {
    unsigned int line = pos_line(cursor_pos);
    if (line == 0) return;
    cursor_pos = line_col_pos(line - 1, want_col);
}
static void move_down() {
    unsigned int line = pos_line(cursor_pos);
    if (line + 1 >= line_count()) return;
    cursor_pos = line_col_pos(line + 1, want_col);
}
static void move_home() {
    cursor_pos = line_start(pos_line(cursor_pos));
    want_col = 0;
}
static void move_end() {
    cursor_pos = line_end(pos_line(cursor_pos));
    want_col = pos_col(cursor_pos);
}
static void move_pgup() { for (int i = 0; i < TEXT_ROWS; i++) move_up(); }
static void move_pgdn() { for (int i = 0; i < TEXT_ROWS; i++) move_down(); }

static void do_cut() {
    unsigned int line = pos_line(cursor_pos);
    unsigned int s = line_start(line), e = line_end(line);
    unsigned int n = e - s;
    if (e < text_len && text[e] == '\n') n++;   // include the newline
    if (n > CUT_SIZE - 1) n = CUT_SIZE - 1;
    for (unsigned int i = 0; i < n; i++) cut_buf[i] = text[s + i];
    cut_len = n;
    cut_buf[cut_len] = 0;
    memmove(text + s, text + s + n, text_len - (s + n));
    text_len -= n;
    if (cursor_pos > s) cursor_pos = s;
    want_col = pos_col(cursor_pos);
    modified = true;
    msg[0] = 0;
}
static void do_uncut() {
    if (cut_len == 0) return;
    if (text_len + cut_len > BUF_SIZE - 1) { set_msg("Buffer full"); return; }
    msg[0] = 0;
    memmove(text + cursor_pos + cut_len, text + cursor_pos,
            text_len - cursor_pos);
    memcpy(text + cursor_pos, cut_buf, cut_len);
    text_len += cut_len;
    cursor_pos += cut_len;
    want_col = pos_col(cursor_pos);
    modified = true;
}
static unsigned int find_from(unsigned int from, const char* q) {
    unsigned int qlen = str_len(q);
    if (qlen == 0) return (unsigned int)-1;
    for (unsigned int i = from; i + qlen <= text_len; i++) {
        unsigned int j = 0;
        while (j < qlen && text[i + j] == q[j]) j++;
        if (j == qlen) return i;
    }
    return (unsigned int)-1;
}
static void do_search() {
    char q[64];
    if (!prompt_line("Search: ", q, sizeof(q), search_str)) {
        set_msg("Cancelled");
        return;
    }
    if (q[0] != 0) str_copy(search_str, q, sizeof(search_str));
    if (search_str[0] == 0) return;
    unsigned int found = find_from(cursor_pos + 1, search_str);
    if (found == (unsigned int)-1) {
        found = find_from(0, search_str);   // wrap around once
        if (found == (unsigned int)-1) { set_msg("Not found"); return; }
        set_msg("Search wrapped");
    } else {
        set_msg("");
    }
    cursor_pos = found;
    want_col = pos_col(found);
}
static void do_show_pos() {
    char b[128];
    unsigned int p = 0;
    p = append_str(b, p, "Line ");
    p = append_num(b, p, pos_line(cursor_pos) + 1);
    p = append_str(b, p, " of ");
    p = append_num(b, p, line_count());
    p = append_str(b, p, ", Col ");
    p = append_num(b, p, pos_col(cursor_pos) + 1);
    p = append_str(b, p, ", Char ");
    p = append_num(b, p, cursor_pos + 1);
    p = append_str(b, p, " of ");
    p = append_num(b, p, text_len);
    b[p] = 0;
    set_msg(b);
}
static void do_help() {
    static const char* lines[] = {
        "nano - a small text editor for StroopwafelOS",
        "",
        "Move: arrows, Home/End, PgUp/PgDn, ^A start of line,",
        "      ^E end of line, ^Y previous page, ^V next page.",
        "Edit: type to insert, Backspace and Delete to remove,",
        "      Tab inserts a tab.",
        "",
        "^O  Write Out - save the file (asks for a name if new).",
        "^X  Exit - asks to save first if the buffer changed.",
        "^K  Cut the current line.  ^U  Paste it back.",
        "^W  Search for text (wraps around once).",
        "^C  Show the cursor position.",
        "^G  This help.",
        "",
        "Files live in the in-RAM filesystem: they survive until",
        "reboot. `ls` lists them, `cat` prints one.",
        "",
        "Press any key to return to the editor.",
        0
    };
    exc_clear_screen();
    exc_set_attr(ATTR_NORMAL);
    int row = 0;
    for (int i = 0; lines[i] && row < 25; i++, row++) {
        exc_set_cursor(0, row);
        exc_print_string(lines[i]);
    }
    exc_read_keycode();
    draw_all();
}
static void do_save() {
    char name[64];
    if (!prompt_line("File Name to Write: ", name, sizeof(name), filename)) {
        set_msg("Cancelled");
        return;
    }
    if (name[0] == 0) { set_msg("Cancelled"); return; }
    if (exc_fs_save(name, text, text_len) != 0) {
        set_msg("Error writing file");
        return;
    }
    str_copy(filename, name, sizeof(filename));
    modified = false;
    char b[128];
    unsigned int p = 0;
    p = append_str(b, p, "Wrote ");
    p = append_num(b, p, count_lines());
    p = append_str(b, p, " lines");
    b[p] = 0;
    set_msg(b);
}
static void do_exit() {
    if (modified) {
        int r = prompt_yn("Save modified buffer? (Y/N/C) ");
        if (r < 0) { set_msg("Cancelled"); return; }
        if (r == 1) {
            do_save();
            if (modified) return;   // the save was cancelled
        }
    }
    exc_clear_screen();
    exc_exit();
}

// --- main --------------------------------------------------------------------
int main() {
    const char* args = exc_args();
    unsigned int i = 0;
    while (args[i] == ' ') i++;
    unsigned int j = 0;
    while (args[i] && args[i] != ' ' && j < sizeof(filename) - 1)
        filename[j++] = args[i++];
    filename[j] = 0;
    // Trim trailing spaces (the shell line may have them).
    while (j > 0 && filename[j - 1] == ' ') filename[--j] = 0;
    text_len = 0;
    cursor_pos = 0;
    top_line = 0;
    want_col = 0;
    modified = false;
    cut_len = 0;
    search_str[0] = 0;
    msg[0] = 0;
    if (filename[0]) {
        int r = exc_fs_load(filename, text, BUF_SIZE);
        if (r < 0) {
            if (r == -2) set_msg("File too large to edit");
            else set_msg("New File");
            text_len = 0;
        } else {
            text_len = (unsigned int)r;
        }
    }
    exc_clear_screen();
    draw_all();
    while (1) {
        unsigned int ev = exc_read_keycode();
        unsigned int a = ev & 0xFF;
        unsigned int sp = (ev >> 8) & 0xFF;
        if (sp == EXC_KEY_UP) move_up();
        else if (sp == EXC_KEY_DOWN) move_down();
        else if (sp == EXC_KEY_LEFT) move_left();
        else if (sp == EXC_KEY_RIGHT) move_right();
        else if (sp == EXC_KEY_HOME) move_home();
        else if (sp == EXC_KEY_END) move_end();
        else if (sp == EXC_KEY_PGUP) move_pgup();
        else if (sp == EXC_KEY_PGDN) move_pgdn();
        else if (sp == EXC_KEY_DEL) delete_key();
        else if (a == 13) insert_char('\n');
        else if (a == 8) backspace();
        else if (a == 9) insert_char('\t');
        else if (a >= 32 && a <= 126) insert_char((char)a);
        else if (a == 1) move_home();    // ^A
        else if (a == 5) move_end();     // ^E
        else if (a == 7) do_help();      // ^G
        else if (a == 11) do_cut();      // ^K
        else if (a == 15) do_save();     // ^O
        else if (a == 21) do_uncut();    // ^U
        else if (a == 22) move_pgdn();   // ^V
        else if (a == 23) do_search();   // ^W
        else if (a == 24) do_exit();     // ^X
        else if (a == 25) move_pgup();   // ^Y
        else if (a == 3) do_show_pos();  // ^C
        // Anything else (F-keys, Alt+key, ...) is ignored.
        draw_all();
    }
    return 0;
}
