// 5Desk aplikacije
// 5Desk apps: Terminal, Files, System Monitor, Settings, About.
//
// Each app is a single-instance applet with retained state. It draws only
// inside its window's interior and handles only its own keys; the window
// manager owns focus, stacking and the shell. Nothing here is a process:
// there is no scheduler in this kernel, so "running" an app means opening
// its window.

#include "fivedesk.h"

// --- shared helpers ---------------------------------------------------------

static void draw_text_clipped(cell_t *buf, int x, int y, int maxw, const char *s,
                              unsigned char attr) {
    int i = 0;
    while (s[i] && i < maxw) {
        desk_put(buf, x + i, y, (unsigned char)s[i], attr);
        i++;
    }
}

static void num_to_str(int v, char *out) {
    char tmp[12];
    int i = 0, j = 0;
    if (v == 0) { out[0] = '0'; out[1] = 0; return; }
    while (v > 0) { tmp[i++] = (char)('0' + (v % 10)); v /= 10; }
    while (i > 0) { i--; out[j++] = tmp[i]; }
    out[j] = 0;
}

static void num_to_str2(int v, char *out) {
    out[0] = (char)('0' + (v / 10) % 10);
    out[1] = (char)('0' + (v % 10));
    out[2] = 0;
}

// --- Terminal ---------------------------------------------------------------
// A small line-based shell. Unlike the kernel CLI, this one really parses
// its input line, so `echo hello` works here even though the kernel's
// exact-match dispatch would reject it.

#define TERM_LINES 40
#define TERM_COLS 72
#define TERM_HIST 8

static char term_lines[TERM_LINES][TERM_COLS + 1];
static int term_count = 0;
static int term_scroll = 0; // first visible line
static char term_input[TERM_COLS + 1];
static int term_input_len = 0;
static char term_hist[TERM_HIST][TERM_COLS + 1];
static int term_hist_count = 0;
static int term_hist_pos = -1;
static int term_started = 0;

static void term_print(const char *s) {
    int i;
    if (term_count < TERM_LINES) {
        desk_strncpy(term_lines[term_count], s, TERM_COLS);
        term_count++;
    } else {
        for (i = 1; i < TERM_LINES; i++)
            desk_strcpy(term_lines[i - 1], term_lines[i]);
        desk_strncpy(term_lines[TERM_LINES - 1], s, TERM_COLS);
    }
    term_scroll = term_count;
}

static void term_run(const char *line) {
    char buf[TERM_COLS + 1];
    char out[TERM_COLS + 1];
    rtc_time_t t;
    int i = 0, j = 0;
    desk_strncpy(buf, line, TERM_COLS);
    // Trim leading spaces.
    while (buf[i] == ' ') i++;
    if (buf[i] == 0) return;
    if (desk_strcmp(buf + i, "help") == 0) {
        term_print("help, clear, date, time, version, about");
        term_print("echo <text>  - print text");
    } else if (desk_strcmp(buf + i, "clear") == 0) {
        term_count = 0;
        term_scroll = 0;
    } else if (desk_strcmp(buf + i, "version") == 0) {
        term_print("StroopwafelOS 0.0.5 - 5Desk 1.0");
    } else if (desk_strcmp(buf + i, "about") == 0) {
        term_print("5Desk: a keyboard desktop for StroopwafelOS.");
    } else if (desk_strcmp(buf + i, "date") == 0) {
        rtc_read(&t);
        out[0] = 0;
        desk_strcpy(out, "Date: ");
        num_to_str(t.day, out + desk_strlen(out));
        desk_strcpy(out + desk_strlen(out), ".");
        num_to_str(t.month, out + desk_strlen(out));
        desk_strcpy(out + desk_strlen(out), ".");
        num_to_str(t.year, out + desk_strlen(out));
        term_print(out);
    } else if (desk_strcmp(buf + i, "time") == 0) {
        rtc_read(&t);
        desk_strcpy(out, "Time: ");
        num_to_str2(t.hour, out + desk_strlen(out));
        desk_strcpy(out + desk_strlen(out), ":");
        num_to_str2(t.minute, out + desk_strlen(out));
        desk_strcpy(out + desk_strlen(out), ":");
        num_to_str2(t.second, out + desk_strlen(out));
        term_print(out);
    } else if (desk_strncmp(buf + i, "echo ", 5) == 0) {
        term_print(buf + i + 5);
    } else if (desk_strcmp(buf + i, "echo") == 0) {
        term_print("");
    } else {
        desk_strcpy(out, "Unknown command: ");
        // Append the first word only.
        while (buf[i + j] && buf[i + j] != ' ' && j < 40) {
            int len = desk_strlen(out);
            out[len] = buf[i + j];
            out[len + 1] = 0;
            j++;
        }
        term_print(out);
    }
}

static int term_key(window_t *win, const key_event_t *ev) {
    int ix, iy, iw, ih, vis, start, r;
    (void)win;
    if (ev->code == KEY_ENTER) {
        char line[TERM_COLS + 1];
        char prompt[TERM_COLS + 1];
        desk_strcpy(prompt, "5desk$ ");
        desk_strncpy(prompt + 7, term_input, TERM_COLS - 7);
        term_print(prompt);
        desk_strcpy(line, term_input);
        // Save history.
        if (term_hist_count < TERM_HIST) {
            desk_strcpy(term_hist[term_hist_count], line);
            term_hist_count++;
        } else {
            int i;
            for (i = 1; i < TERM_HIST; i++) desk_strcpy(term_hist[i - 1], term_hist[i]);
            desk_strcpy(term_hist[TERM_HIST - 1], line);
        }
        term_hist_pos = -1;
        term_input[0] = 0;
        term_input_len = 0;
        term_run(line);
        return 1;
    }
    if (ev->code == KEY_BACKSPACE) {
        if (term_input_len > 0) {
            term_input_len--;
            term_input[term_input_len] = 0;
        }
        return 1;
    }
    if (ev->code == KEY_UP || ev->code == KEY_DOWN) {
        if (ev->code == KEY_UP && term_hist_count > 0) {
            if (term_hist_pos < 0) term_hist_pos = term_hist_count - 1;
            else if (term_hist_pos > 0) term_hist_pos--;
            desk_strcpy(term_input, term_hist[term_hist_pos]);
            term_input_len = desk_strlen(term_input);
        } else if (ev->code == KEY_DOWN) {
            if (term_hist_pos >= 0 && term_hist_pos < term_hist_count - 1) {
                term_hist_pos++;
                desk_strcpy(term_input, term_hist[term_hist_pos]);
            } else {
                term_hist_pos = -1;
                term_input[0] = 0;
            }
            term_input_len = desk_strlen(term_input);
        }
        return 1;
    }
    if (ev->code == KEY_PAGEUP) { if (term_scroll > 0) term_scroll--; return 1; }
    if (ev->code == KEY_PAGEDOWN) { if (term_scroll < term_count) term_scroll++; return 1; }
    if (ev->code == KEY_CHAR && ev->ascii && term_input_len < TERM_COLS - 1) {
        term_input[term_input_len++] = ev->ascii;
        term_input[term_input_len] = 0;
        return 1;
    }
    ix = win->x + 1; iy = win->y + 1; iw = win->w - 2; ih = win->h - 2;
    vis = ih - 1;
    start = term_scroll - vis;
    if (start < 0) start = 0;
    r = 0;
    (void)ix; (void)iy; (void)iw; (void)ih; (void)vis; (void)start; (void)r;
    return 0;
}

static void term_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    int ix = win->x + 1, iy = win->y + 1, iw = win->w - 2, ih = win->h - 2;
    int vis = ih - 1, start, r;
    char line[TERM_COLS + 1];
    (void)focused;
    if (!term_started) {
        term_started = 1;
        term_print("5Desk Terminal - type help, date, time, echo");
        term_print("Up/Down: history. PgUp/PgDn: scroll.");
    }
    start = term_scroll - vis;
    if (start < 0) start = 0;
    for (r = 0; r < vis; r++) {
        if (start + r < term_count)
            draw_text_clipped(buf, ix, iy + r, iw, term_lines[start + r], th->body_text);
    }
    desk_strcpy(line, "5desk$ ");
    desk_strncpy(line + 7, term_input, TERM_COLS - 7);
    draw_text_clipped(buf, ix, iy + ih - 1, iw, line, th->accent);
    desk_put(buf, ix + 7 + term_input_len, iy + ih - 1, '_', th->accent);
}

// --- Files ------------------------------------------------------------------
// The same two files the kernel CLI lists, plus a 5Desk folder. Opening a
// file shows its contents in the window; there is no disk filesystem yet,
// so this is a read-only view of the built-in files.

static const char *file_names[] = { "welcome.txt", "readme.txt", "5desk/" };
static const char *file_meta[] = { "35 bytes", "42 bytes", "folder" };
static const char *file_body_welcome[] = {
    "Welcome to StroopwafelOS!",
    "This OS is written from scratch",
    "in x86 assembly and C.",
    "",
    "Type GUI at the prompt to",
    "start the 5Desk desktop.",
    0
};
static const char *file_body_readme[] = {
    "StroopwafelOS readme",
    "",
    "Build:  make all",
    "Run:    make run",
    "Docs:   docs/Main.md",
    "Desktop: GUI -> 5Desk",
    0
};
static int files_sel = 0;
static int files_open = -1; // -1 = list, else index into file_names

static int files_key(window_t *win, const key_event_t *ev) {
    (void)win;
    if (files_open >= 0) {
        if (ev->code == KEY_ESC || ev->code == KEY_BACKSPACE || ev->code == KEY_LEFT) {
            files_open = -1;
            return 1;
        }
        return 0;
    }
    if (ev->code == KEY_UP) { if (files_sel > 0) files_sel--; return 1; }
    if (ev->code == KEY_DOWN) { if (files_sel < 2) files_sel++; return 1; }
    if (ev->code == KEY_ENTER) { files_open = files_sel; return 1; }
    return 0;
}

static void files_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    int ix = win->x + 1, iy = win->y + 1, iw = win->w - 2, ih = win->h - 2;
    int i, r;
    char line[80];
    (void)focused;
    if (files_open >= 0) {
        const char **body = (files_open == 0) ? file_body_welcome : file_body_readme;
        if (files_open == 2) {
            draw_text_clipped(buf, ix, iy, iw, "5desk/ is empty.", th->body_text);
            draw_text_clipped(buf, ix, iy + 2, iw, "Apps live in gui/ in the repo.", th->body_text);
            return;
        }
        for (r = 0; body[r] && r < ih; r++)
            draw_text_clipped(buf, ix, iy + r, iw, body[r], th->body_text);
        draw_text_clipped(buf, ix, iy + ih - 1, iw, "[Esc] back to files", th->accent);
        return;
    }
    draw_text_clipped(buf, ix, iy, iw, "Name               Size", th->accent);
    for (i = 0; i < 3; i++) {
        unsigned char attr = (i == files_sel) ? ATTR(COL_BLUE, COL_WHITE) : th->body_text;
        desk_strcpy(line, file_names[i]);
        {
            int len = desk_strlen(line);
            while (len < 19) line[len++] = ' ';
            line[len] = 0;
        }
        desk_strcpy(line + 19, file_meta[i]);
        draw_text_clipped(buf, ix, iy + 1 + i, iw, line, attr);
    }
    draw_text_clipped(buf, ix, iy + ih - 1, iw, "Up/Down select, Enter open", th->accent);
}

// --- System Monitor ---------------------------------------------------------
// Real data where the hardware gives it: CPUID vendor/brand, RTC clock and
// uptime, kernel layout from the linker, window/workspace counts.

static void monitor_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    int ix = win->x + 1, iy = win->y + 1, iw = win->w - 2, ih = win->h - 2;
    char vendor[13], brand[49], line[80];
    rtc_time_t t;
    int up, r = 0;
    (void)focused; (void)ih;
    cpuid_vendor(vendor);
    cpuid_brand(brand);
    rtc_read(&t);
    up = rtc_seconds_since_midnight(&t) - desk.start_second;
    if (up < 0) up += 86400;
    draw_text_clipped(buf, ix, iy + r++, iw, "System Monitor", th->accent);
    desk_strcpy(line, "CPU vendor: ");
    desk_strcpy(line + desk_strlen(line), vendor);
    draw_text_clipped(buf, ix, iy + r++, iw, line, th->body_text);
    if (brand[0]) {
        // Brand string has leading spaces; show it trimmed by the drawer.
        draw_text_clipped(buf, ix, iy + r++, iw, brand, th->body_text);
    }
    desk_strcpy(line, "Kernel: 32-bit, loaded at 0x8000");
    draw_text_clipped(buf, ix, iy + r++, iw, line, th->body_text);
    desk_strcpy(line, "Memory: 128 MB (QEMU -m 128M)");
    draw_text_clipped(buf, ix, iy + r++, iw, line, th->body_text);
    desk_strcpy(line, "Desktop uptime: ");
    num_to_str(up / 60, line + desk_strlen(line));
    desk_strcpy(line + desk_strlen(line), " min ");
    num_to_str(up % 60, line + desk_strlen(line));
    desk_strcpy(line + desk_strlen(line), " s");
    draw_text_clipped(buf, ix, iy + r++, iw, line, th->body_text);
    desk_strcpy(line, "Windows open: ");
    num_to_str(desk.window_count, line + desk_strlen(line));
    desk_strcpy(line + desk_strlen(line), "  Workspace: ");
    num_to_str(desk.workspace + 1, line + desk_strlen(line));
    desk_strcpy(line + desk_strlen(line), " / 4");
    draw_text_clipped(buf, ix, iy + r++, iw, line, th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "No processes: apps are windows,", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "not separate tasks (yet).", th->body_text);
}

// --- Settings ---------------------------------------------------------------

static int settings_sel = 0;

static int settings_key(window_t *win, const key_event_t *ev) {
    (void)win;
    if (ev->code == KEY_UP) { if (settings_sel > 0) settings_sel--; return 1; }
    if (ev->code == KEY_DOWN) { if (settings_sel < 1) settings_sel++; return 1; }
    if (ev->code == KEY_ENTER || ev->code == KEY_RIGHT || ev->code == KEY_LEFT) {
        if (settings_sel == 0) {
            desk.theme = (desk.theme + 1) % desk_theme_count;
            desk_notify("Theme changed");
        } else {
            desk.clock_24h = !desk.clock_24h;
        }
        return 1;
    }
    return 0;
}

static void settings_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    int ix = win->x + 1, iy = win->y + 1, iw = win->w - 2, ih = win->h - 2;
    char line[80];
    int i;
    (void)focused; (void)ih;
    draw_text_clipped(buf, ix, iy, iw, "Settings - changes apply at once", th->accent);
    for (i = 0; i < 2; i++) {
        unsigned char attr = (i == settings_sel) ? ATTR(COL_BLUE, COL_WHITE) : th->body_text;
        if (i == 0) {
            desk_strcpy(line, "Theme: ");
            desk_strcpy(line + desk_strlen(line), desk_themes[desk.theme].name);
        } else {
            desk_strcpy(line, "Clock: ");
            desk_strcpy(line + desk_strlen(line), desk.clock_24h ? "24-hour" : "12-hour");
        }
        draw_text_clipped(buf, ix, iy + 2 + i, iw, line, attr);
    }
    draw_text_clipped(buf, ix, iy + 5, iw, "Themes: Dark, Light, Stroopwafel.", th->body_text);
    draw_text_clipped(buf, ix, iy + 6, iw, "Up/Down select, Enter change.", th->body_text);
    draw_text_clipped(buf, ix, iy + 8, iw, "No mouse yet: 5Desk is keyboard-", th->body_text);
    draw_text_clipped(buf, ix, iy + 9, iw, "driven by design, not by accident.", th->body_text);
}

// --- About ------------------------------------------------------------------

static void about_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    int ix = win->x + 1, iy = win->y + 1, iw = win->w - 2, ih = win->h - 2;
    int r = 0;
    (void)focused; (void)ih;
    draw_text_clipped(buf, ix, iy + r++, iw, "5Desk 1.0", th->accent);
    draw_text_clipped(buf, ix, iy + r++, iw, "The StroopwafelOS desktop.", th->body_text);
    r++;
    draw_text_clipped(buf, ix, iy + r++, iw, "Built on modern DE principles,", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "adapted to a 80x25 text mode:", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "- compositor owns the screen", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "- windows, focus and stacking", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "- shell: panel, taskbar, launcher", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "- workspaces and notifications", th->body_text);
    draw_text_clipped(buf, ix, iy + r++, iw, "- single-instance apps, theming", th->body_text);
    r++;
    draw_text_clipped(buf, ix, iy + r++, iw, "Keyboard only. No mouse (yet).", th->body_text);
}

// --- app registry -----------------------------------------------------------

void apps_init(void) {
    term_started = 0;
    term_count = 0;
    term_scroll = 0;
    term_input[0] = 0;
    term_input_len = 0;
    term_hist_count = 0;
    term_hist_pos = -1;
    files_sel = 0;
    files_open = -1;
    settings_sel = 0;
}

void app_on_open(window_t *win) {
    if (win->app == APP_TERMINAL && !term_started) {
        term_print("5Desk Terminal - type help, date, time, echo");
        term_print("Up/Down: history. PgUp/PgDn: scroll.");
        term_started = 1;
    }
}

void app_on_close(window_t *win) { (void)win; }

void app_draw(cell_t *buf, window_t *win, const theme_t *th, int focused) {
    switch (win->app) {
        case APP_TERMINAL: term_draw(buf, win, th, focused); break;
        case APP_FILES: files_draw(buf, win, th, focused); break;
        case APP_MONITOR: monitor_draw(buf, win, th, focused); break;
        case APP_SETTINGS: settings_draw(buf, win, th, focused); break;
        case APP_ABOUT: about_draw(buf, win, th, focused); break;
        default: break;
    }
}

int app_key(window_t *win, const key_event_t *ev) {
    switch (win->app) {
        case APP_TERMINAL: return term_key(win, ev);
        case APP_FILES: return files_key(win, ev);
        case APP_SETTINGS: return settings_key(win, ev);
        default: return 0;
    }
}
