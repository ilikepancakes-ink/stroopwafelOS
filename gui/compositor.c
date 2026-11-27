// StroopwafelOS implementacija kompozitora
// StroopwafelOS compositor implementation
// Low-level 5Desk layer: back buffer, VGA primitives, raw PS/2 keyboard,
// RTC and CPUID. See compositor.h for the design notes.

#include "compositor.h"

static volatile unsigned short *vga_buffer = (volatile unsigned short *)VGA_MEMORY;

// --- freestanding helpers -------------------------------------------------

int desk_strlen(const char *s) {
    int n = 0;
    while (s[n]) n++;
    return n;
}

int desk_strcmp(const char *a, const char *b) {
    int i = 0;
    while (a[i] && a[i] == b[i]) i++;
    return (unsigned char)a[i] - (unsigned char)b[i];
}

int desk_strncmp(const char *a, const char *b, int n) {
    int i = 0;
    while (i < n && a[i] && a[i] == b[i]) i++;
    if (i == n) return 0;
    return (unsigned char)a[i] - (unsigned char)b[i];
}

void desk_strcpy(char *dst, const char *src) {
    int i = 0;
    while (src[i]) { dst[i] = src[i]; i++; }
    dst[i] = 0;
}

void desk_strncpy(char *dst, const char *src, int n) {
    int i = 0;
    while (i < n && src[i]) { dst[i] = src[i]; i++; }
    while (i < n) { dst[i] = 0; i++; }
}

void *desk_memset(void *dst, int v, unsigned int n) {
    unsigned char *d = (unsigned char *)dst;
    unsigned int i;
    for (i = 0; i < n; i++) d[i] = (unsigned char)v;
    return dst;
}

void *desk_memcpy(void *dst, const void *src, unsigned int n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    unsigned int i;
    for (i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void *memset(void *dst, int v, unsigned int n) { return desk_memset(dst, v, n); }
void *memcpy(void *dst, const void *src, unsigned int n) { return desk_memcpy(dst, src, n); }

int desk_text_width(const char *s) { return desk_strlen(s); }

// --- back buffer primitives ----------------------------------------------

void desk_clear(cell_t *buf, unsigned char ch, unsigned char attr) {
    int i;
    for (i = 0; i < VGA_WIDTH * VGA_HEIGHT; i++) {
        buf[i].ch = ch;
        buf[i].attr = attr;
    }
}

void desk_put(cell_t *buf, int x, int y, unsigned char ch, unsigned char attr) {
    if (x < 0 || x >= VGA_WIDTH || y < 0 || y >= VGA_HEIGHT) return;
    buf[y * VGA_WIDTH + x].ch = ch;
    buf[y * VGA_WIDTH + x].attr = attr;
}

void desk_text(cell_t *buf, int x, int y, const char *s, unsigned char attr) {
    int i = 0;
    while (s[i]) {
        desk_put(buf, x + i, y, (unsigned char)s[i], attr);
        i++;
    }
}

void desk_text_n(cell_t *buf, int x, int y, const char *s, int n, unsigned char attr) {
    int i;
    for (i = 0; i < n && s[i]; i++)
        desk_put(buf, x + i, y, (unsigned char)s[i], attr);
}

void desk_fill(cell_t *buf, int x, int y, int w, int h, unsigned char ch, unsigned char attr) {
    int j, i;
    for (j = 0; j < h; j++)
        for (i = 0; i < w; i++)
            desk_put(buf, x + i, y + j, ch, attr);
}

void desk_hline(cell_t *buf, int x, int y, int w, unsigned char ch, unsigned char attr) {
    int i;
    for (i = 0; i < w; i++) desk_put(buf, x + i, y, ch, attr);
}

void desk_vline(cell_t *buf, int x, int y, int h, unsigned char ch, unsigned char attr) {
    int j;
    for (j = 0; j < h; j++) desk_put(buf, x, y + j, ch, attr);
}

// CP437 box-drawing characters.
void desk_box(cell_t *buf, int x, int y, int w, int h, unsigned char attr) {
    int i, j;
    if (w < 2 || h < 2) return;
    desk_put(buf, x, y, 0xDA, attr);                 // top-left
    desk_put(buf, x + w - 1, y, 0xBF, attr);         // top-right
    desk_put(buf, x, y + h - 1, 0xC0, attr);         // bottom-left
    desk_put(buf, x + w - 1, y + h - 1, 0xD9, attr); // bottom-right
    for (i = 1; i < w - 1; i++) {
        desk_put(buf, x + i, y, 0xC4, attr);
        desk_put(buf, x + i, y + h - 1, 0xC4, attr);
    }
    for (j = 1; j < h - 1; j++) {
        desk_put(buf, x, y + j, 0xB3, attr);
        desk_put(buf, x + w - 1, y + j, 0xB3, attr);
    }
}

void desk_present(const cell_t *buf) {
    int i;
    for (i = 0; i < VGA_WIDTH * VGA_HEIGHT; i++)
        vga_buffer[i] = (unsigned short)((buf[i].attr << 8) | buf[i].ch);
}

void desk_delay(int loops) {
    volatile int i;
    for (i = 0; i < loops; i++) { }
}

// --- port I/O ---------------------------------------------------------------

static unsigned char port_in(unsigned short port) {
    unsigned char v;
    __asm__ volatile ("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

static void port_out(unsigned short port, unsigned char v) {
    __asm__ volatile ("outb %0, %1" : : "a"(v), "Nd"(port));
}

// --- raw PS/2 keyboard ------------------------------------------------------

static int kbd_shift = 0;
static int kbd_ctrl = 0;
static int kbd_alt = 0;
static int kbd_ext = 0; // previous scancode was 0xE0

static char kbd_ascii(int sc, int shift) {
    // Letters.
    switch (sc) {
        case 0x10: return shift ? 'Q' : 'q';
        case 0x11: return shift ? 'W' : 'w';
        case 0x12: return shift ? 'E' : 'e';
        case 0x13: return shift ? 'R' : 'r';
        case 0x14: return shift ? 'T' : 't';
        case 0x15: return shift ? 'Y' : 'y';
        case 0x16: return shift ? 'U' : 'u';
        case 0x17: return shift ? 'I' : 'i';
        case 0x18: return shift ? 'O' : 'o';
        case 0x19: return shift ? 'P' : 'p';
        case 0x1E: return shift ? 'A' : 'a';
        case 0x1F: return shift ? 'S' : 's';
        case 0x20: return shift ? 'D' : 'd';
        case 0x21: return shift ? 'F' : 'f';
        case 0x22: return shift ? 'G' : 'g';
        case 0x23: return shift ? 'H' : 'h';
        case 0x24: return shift ? 'J' : 'j';
        case 0x25: return shift ? 'K' : 'k';
        case 0x26: return shift ? 'L' : 'l';
        case 0x2C: return shift ? 'Z' : 'z';
        case 0x2D: return shift ? 'X' : 'x';
        case 0x2E: return shift ? 'C' : 'c';
        case 0x2F: return shift ? 'V' : 'v';
        case 0x30: return shift ? 'B' : 'b';
        case 0x31: return shift ? 'N' : 'n';
        case 0x32: return shift ? 'M' : 'm';
        // Digits, shifted symbols on the number row.
        case 0x02: return shift ? '!' : '1';
        case 0x03: return shift ? '@' : '2';
        case 0x04: return shift ? '#' : '3';
        case 0x05: return shift ? '$' : '4';
        case 0x06: return shift ? '%' : '5';
        case 0x07: return shift ? '^' : '6';
        case 0x08: return shift ? '&' : '7';
        case 0x09: return shift ? '*' : '8';
        case 0x0A: return shift ? '(' : '9';
        case 0x0B: return shift ? ')' : '0';
        case 0x39: return ' ';
        case 0x27: return shift ? ':' : ';';
        case 0x28: return shift ? '"' : '\'';
        case 0x33: return shift ? '<' : ',';
        case 0x34: return shift ? '>' : '.';
        case 0x35: return shift ? '?' : '/';
        case 0x0C: return shift ? '_' : '-';
        case 0x0D: return shift ? '+' : '=';
        case 0x1A: return shift ? '{' : '[';
        case 0x1B: return shift ? '}' : ']';
        case 0x2B: return shift ? '|' : '\\';
        case 0x29: return shift ? '~' : '`';
        default: return 0;
    }
}

int kbd_poll(key_event_t *ev) {
    unsigned char sc;
    int release;
    ev->code = KEY_NONE;
    ev->ascii = 0;
    ev->shift = kbd_shift;
    ev->ctrl = kbd_ctrl;
    ev->alt = kbd_alt;

    // No data waiting.
    if ((port_in(0x64) & 1) == 0) return 0;
    sc = port_in(0x60);

    if (sc == 0xE0) { kbd_ext = 1; return 0; }
    if (sc == 0xE1) { return 0; } // Pause: multi-byte, ignore.

    release = (sc & 0x80) != 0;
    sc = (unsigned char)(sc & 0x7F);

    // Modifier press/release.
    if (sc == 0x2A || sc == 0x36) { if (!kbd_ext) kbd_shift = !release; kbd_ext = 0; return 0; }
    if (sc == 0x1D) { kbd_ctrl = !release; kbd_ext = 0; return 0; }
    if (sc == 0x38) { kbd_alt = !release; kbd_ext = 0; return 0; }
    if (release) { kbd_ext = 0; return 0; }

    ev->shift = kbd_shift;
    ev->ctrl = kbd_ctrl;
    ev->alt = kbd_alt;

    if (kbd_ext) {
        kbd_ext = 0;
        switch (sc) {
            case 0x48: ev->code = KEY_UP; return 1;
            case 0x50: ev->code = KEY_DOWN; return 1;
            case 0x4B: ev->code = KEY_LEFT; return 1;
            case 0x4D: ev->code = KEY_RIGHT; return 1;
            case 0x47: ev->code = KEY_HOME; return 1;
            case 0x4F: ev->code = KEY_END; return 1;
            case 0x49: ev->code = KEY_PAGEUP; return 1;
            case 0x51: ev->code = KEY_PAGEDOWN; return 1;
            case 0x53: ev->code = KEY_DELETE; return 1;
            case 0x5B: case 0x5C: ev->code = KEY_WIN; return 1;
            default: return 0;
        }
    }

    switch (sc) {
        case 0x01: ev->code = KEY_ESC; return 1;
        case 0x1C: ev->code = KEY_ENTER; return 1;
        case 0x0E: ev->code = KEY_BACKSPACE; return 1;
        case 0x0F: ev->code = KEY_TAB; return 1;
        case 0x3B: ev->code = KEY_F1; return 1;
        case 0x3C: ev->code = KEY_F2; return 1;
        case 0x3D: ev->code = KEY_F3; return 1;
        case 0x3E: ev->code = KEY_F4; return 1;
        case 0x3F: ev->code = KEY_F5; return 1;
        case 0x40: ev->code = KEY_F6; return 1;
        case 0x41: ev->code = KEY_F7; return 1;
        case 0x42: ev->code = KEY_F8; return 1;
        case 0x43: ev->code = KEY_F9; return 1;
        case 0x44: ev->code = KEY_F10; return 1;
        case 0x57: ev->code = KEY_F11; return 1;
        case 0x58: ev->code = KEY_F12; return 1;
        default: break;
    }

    ev->ascii = kbd_ascii(sc, kbd_shift);
    if (ev->ascii) {
        ev->code = KEY_CHAR;
        return 1;
    }
    return 0;
}

void kbd_drain(void) {
    key_event_t ev;
    int i;
    // Poll a bounded number of times; never spin forever on a stuck port.
    for (i = 0; i < 64; i++) {
        if (!kbd_poll(&ev)) break;
    }
    kbd_shift = 0;
    kbd_ctrl = 0;
    kbd_alt = 0;
    kbd_ext = 0;
}

// --- RTC --------------------------------------------------------------------

static unsigned char cmos_read(unsigned char idx) {
    port_out(0x70, idx);
    return port_in(0x71);
}

static int bcd_to_bin(unsigned char v) {
    return ((v >> 4) * 10) + (v & 0x0F);
}

void rtc_read(rtc_time_t *t) {
    t->second = bcd_to_bin(cmos_read(0x00));
    t->minute = bcd_to_bin(cmos_read(0x02));
    t->hour = bcd_to_bin(cmos_read(0x04));
    t->day = bcd_to_bin(cmos_read(0x07));
    t->month = bcd_to_bin(cmos_read(0x08));
    t->year = 2000 + bcd_to_bin(cmos_read(0x09));
}

int rtc_seconds_since_midnight(const rtc_time_t *t) {
    return t->hour * 3600 + t->minute * 60 + t->second;
}

// --- CPUID ------------------------------------------------------------------

static void cpuid_raw(unsigned int leaf, unsigned int *a, unsigned int *b,
                      unsigned int *c, unsigned int *d) {
    __asm__ volatile ("cpuid"
                      : "=a"(*a), "=b"(*b), "=c"(*c), "=d"(*d)
                      : "a"(leaf), "c"(0));
}

void cpuid_vendor(char *out12) {
    unsigned int a, b, c, d;
    cpuid_raw(0, &a, &b, &c, &d);
    ((unsigned int *)out12)[0] = b;
    ((unsigned int *)out12)[1] = d;
    ((unsigned int *)out12)[2] = c;
    out12[12] = 0;
}

void cpuid_brand(char *out48) {
    unsigned int a, b, c, d, maxext, i;
    unsigned int *dst = (unsigned int *)out48;
    cpuid_raw(0x80000000, &maxext, &b, &c, &d);
    if (maxext < 0x80000004) { out48[0] = 0; return; }
    for (i = 0; i < 3; i++) {
        cpuid_raw(0x80000002 + i, &a, &b, &c, &d);
        dst[i * 4 + 0] = a;
        dst[i * 4 + 1] = b;
        dst[i * 4 + 2] = c;
        dst[i * 4 + 3] = d;
    }
    out48[48] = 0;
}

// --- legacy entry points ----------------------------------------------------
// The kernel calls compositor_init() from start_gui_mode(); the real work
// lives in fivedesk_run() (gui/fivedesk.c). Kept so the old name still works.
void compositor_init(void) { fivedesk_run(); }
void compositor_render(void) { }
void compositor_handle_input(int key) { (void)key; }
