// StroopwafelOS zaglavlje kompozitora
// StroopwafelOS compositor header
// Low-level layer of 5Desk: VGA text framebuffer, primitives, PS/2 keyboard,
// RTC clock and CPUID. It knows nothing about windows or apps; the window
// manager in fivedesk.h builds on top of it.
//
// 5Desk is a keyboard-driven desktop for the 80x25 VGA text mode. There is
// no mouse, no graphics mode and no preemptive multitasking in this kernel,
// so "modern desktop principles" here mean: a compositor that owns the
// screen, a window manager with focus and stacking, a shell (panel, taskbar,
// launcher, workspaces, notifications), single-instance apps, and theming —
// all drawn from retained app state, not from separate processes.

#ifndef COMPOSITOR_H
#define COMPOSITOR_H

// VGA constants
#define VGA_WIDTH 80
#define VGA_HEIGHT 25
#define VGA_MEMORY 0xB8000

// One screen cell: character + attribute byte (bg << 4 | fg).
typedef struct {
    unsigned char ch;
    unsigned char attr;
} cell_t;

// Make an attribute byte from a background (0-7) and foreground (0-15).
#define ATTR(bg, fg) ((unsigned char)(((bg) << 4) | (fg)))

// VGA colours
#define COL_BLACK 0
#define COL_BLUE 1
#define COL_GREEN 2
#define COL_CYAN 3
#define COL_RED 4
#define COL_MAGENTA 5
#define COL_BROWN 6
#define COL_LIGHT_GREY 7
#define COL_DARK_GREY 8
#define COL_LIGHT_BLUE 9
#define COL_LIGHT_GREEN 10
#define COL_LIGHT_CYAN 11
#define COL_LIGHT_RED 12
#define COL_LIGHT_MAGENTA 13
#define COL_YELLOW 14
#define COL_WHITE 15

// --- String / memory helpers (freestanding: no libc) ---
int desk_strlen(const char *s);
int desk_strcmp(const char *a, const char *b);
int desk_strncmp(const char *a, const char *b, int n);
void desk_strcpy(char *dst, const char *src);
void desk_strncpy(char *dst, const char *src, int n);
void *desk_memset(void *dst, int v, unsigned int n);
void *desk_memcpy(void *dst, const void *src, unsigned int n);
// Provided for the compiler, which may emit these for struct/array work.
void *memset(void *dst, int v, unsigned int n);
void *memcpy(void *dst, const void *src, unsigned int n);

// --- Back buffer / primitives ---
// The compositor draws into an 80x25 back buffer, then presents it to VGA
// in one pass. Nothing writes to VGA directly except desk_present().
void desk_clear(cell_t *buf, unsigned char ch, unsigned char attr);
void desk_put(cell_t *buf, int x, int y, unsigned char ch, unsigned char attr);
void desk_text(cell_t *buf, int x, int y, const char *s, unsigned char attr);
void desk_text_n(cell_t *buf, int x, int y, const char *s, int n, unsigned char attr);
void desk_fill(cell_t *buf, int x, int y, int w, int h, unsigned char ch, unsigned char attr);
void desk_hline(cell_t *buf, int x, int y, int w, unsigned char ch, unsigned char attr);
void desk_vline(cell_t *buf, int x, int y, int h, unsigned char ch, unsigned char attr);
void desk_box(cell_t *buf, int x, int y, int w, int h, unsigned char attr);
void desk_present(const cell_t *buf);
int desk_text_width(const char *s);

// --- Keyboard: raw PS/2 scancode set 1 ---
// The kernel's CLI keyboard path only returns ASCII, which cannot express
// arrows, function keys or Alt/Tab. 5Desk reads the controller itself
// (ports 0x64/0x60) and decodes scancodes, so the desktop gets real keys.
#define KEY_NONE 0
#define KEY_CHAR 1
#define KEY_ENTER 2
#define KEY_BACKSPACE 3
#define KEY_TAB 4
#define KEY_ESC 5
#define KEY_UP 6
#define KEY_DOWN 7
#define KEY_LEFT 8
#define KEY_RIGHT 9
#define KEY_HOME 10
#define KEY_END 11
#define KEY_PAGEUP 12
#define KEY_PAGEDOWN 13
#define KEY_DELETE 14
#define KEY_F1 15
#define KEY_F2 16
#define KEY_F3 17
#define KEY_F4 18
#define KEY_F5 19
#define KEY_F6 20
#define KEY_F7 21
#define KEY_F8 22
#define KEY_F9 23
#define KEY_F10 24
#define KEY_F11 25
#define KEY_F12 26
#define KEY_WIN 27

typedef struct {
    int code;       // one of KEY_* above
    char ascii;     // printable character, or 0
    int shift;
    int ctrl;
    int alt;
} key_event_t;

// Non-blocking poll: returns 1 and fills *ev when a key press arrived,
// 0 when nothing is waiting. Releases are consumed silently.
int kbd_poll(key_event_t *ev);
// Drain any pending scancodes (used on entry and exit).
void kbd_drain(void);
// Short busy-wait, used to pace the event loop so the clock can tick.
void desk_delay(int loops);

// --- RTC clock (CMOS, BCD) ---
typedef struct {
    int hour, minute, second;
    int day, month, year;
} rtc_time_t;
void rtc_read(rtc_time_t *t);
int rtc_seconds_since_midnight(const rtc_time_t *t);

// --- CPUID (real hardware info for System Monitor) ---
void cpuid_vendor(char *out12);   // 12 chars + NUL
void cpuid_brand(char *out48);    // up to 48 chars + NUL, or "" if unsupported

// --- Legacy compositor entry points, kept for the kernel ---
// compositor_init() now starts 5Desk; fivedesk_run() is the event loop and
// returns when the user exits the desktop (Esc from the shell).
void compositor_init(void);
void compositor_render(void);
void compositor_handle_input(int key);
void fivedesk_run(void);

#endif // COMPOSITOR_H
