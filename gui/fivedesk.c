// 5Desk — upravljač prozora i školjka
// 5Desk — window manager and shell.
//
// Principles, adapted to this kernel (see compositor.h):
//  - the compositor owns the screen: apps draw into a back buffer, the
//    shell composites windows in z-order and presents once per frame;
//  - windows have decorations, focus, stacking, minimise/maximise/close,
//    move and resize, and belong to a workspace;
//  - the shell is a top panel, a taskbar, a launcher, workspaces and
//    notifications; apps are single-instance and themeable.
// Keyboard only: there is no mouse driver in this kernel.

#include "fivedesk.h"

// Sysmain (kernel/sysmain.asm): a normal function, all registers
// preserved, so the desktop can call it when it has nothing to do.
extern void sysmain_yield(void);

desk_t desk;

static cell_t frame[VGA_WIDTH * VGA_HEIGHT];
static int last_second = -1;
static int z_top = 0;

// --- themes -----------------------------------------------------------------

const theme_t desk_themes[] = {
    {
        "Dark",
        ATTR(COL_BLUE, COL_WHITE), ATTR(COL_BLUE, COL_WHITE),
        ATTR(COL_BLACK, COL_LIGHT_GREY), ATTR(COL_BLACK, COL_LIGHT_GREY),
        ATTR(COL_BLACK, COL_DARK_GREY), ATTR(COL_BLACK, COL_DARK_GREY),
        ATTR(COL_BLUE, COL_WHITE), ATTR(COL_BLACK, COL_LIGHT_GREY),
        ATTR(COL_BLUE, COL_WHITE), ATTR(COL_BLACK, COL_DARK_GREY),
        ATTR(COL_BLACK, COL_WHITE), ATTR(COL_BLACK, COL_WHITE),
        ATTR(COL_BLACK, COL_LIGHT_CYAN),
        ATTR(COL_BLACK, COL_YELLOW), ATTR(COL_BLACK, COL_YELLOW),
    },
    {
        "Light",
        ATTR(COL_LIGHT_GREY, COL_BLACK), ATTR(COL_LIGHT_GREY, COL_BLACK),
        ATTR(COL_LIGHT_GREY, COL_BLACK), ATTR(COL_LIGHT_GREY, COL_BLACK),
        ATTR(COL_LIGHT_GREY, COL_DARK_GREY), ATTR(COL_LIGHT_GREY, COL_DARK_GREY),
        ATTR(COL_BLUE, COL_WHITE), ATTR(COL_LIGHT_GREY, COL_DARK_GREY),
        ATTR(COL_BLUE, COL_WHITE), ATTR(COL_LIGHT_GREY, COL_DARK_GREY),
        ATTR(COL_LIGHT_GREY, COL_BLACK), ATTR(COL_LIGHT_GREY, COL_BLACK),
        ATTR(COL_LIGHT_GREY, COL_BLUE),
        ATTR(COL_BLACK, COL_YELLOW), ATTR(COL_BLACK, COL_YELLOW),
    },
    {
        "Stroopwafel",
        ATTR(COL_BROWN, COL_YELLOW), ATTR(COL_BROWN, COL_YELLOW),
        ATTR(COL_BLACK, COL_BROWN), ATTR(COL_BLACK, COL_BROWN),
        ATTR(COL_BLACK, COL_BROWN), ATTR(COL_BLACK, COL_BROWN),
        ATTR(COL_BROWN, COL_WHITE), ATTR(COL_BLACK, COL_DARK_GREY),
        ATTR(COL_BROWN, COL_WHITE), ATTR(COL_BLACK, COL_DARK_GREY),
        ATTR(COL_BLACK, COL_LIGHT_GREY), ATTR(COL_BLACK, COL_LIGHT_GREY),
        ATTR(COL_BLACK, COL_YELLOW),
        ATTR(COL_BLACK, COL_YELLOW), ATTR(COL_BLACK, COL_YELLOW),
    },
};
const int desk_theme_count = 3;

const char *desk_app_name(int app) {
    switch (app) {
        case APP_TERMINAL: return "Terminal";
        case APP_FILES: return "Files";
        case APP_MONITOR: return "System Monitor";
        case APP_SETTINGS: return "Settings";
        case APP_ABOUT: return "About 5Desk";
        default: return "App";
    }
}

const char *desk_app_icon(int app) {
    switch (app) {
        case APP_TERMINAL: return ">_";
        case APP_FILES: return "[]";
        case APP_MONITOR: return "%";
        case APP_SETTINGS: return "*";
        case APP_ABOUT: return "i";
        default: return "?";
    }
}

// --- notifications ----------------------------------------------------------

void desk_notify(const char *msg) {
    rtc_time_t t;
    rtc_read(&t);
    desk_strncpy(desk.toast, msg, 71);
    desk.toast_until = rtc_seconds_since_midnight(&t) + 4;
}

// --- window manager ---------------------------------------------------------

static int visible_on_workspace(int idx) {
    return !desk.windows[idx].minimized &&
           desk.windows[idx].workspace == desk.workspace;
}

static void clamp_window(window_t *w) {
    if (w->w < 20) w->w = 20;
    if (w->w > VGA_WIDTH) w->w = VGA_WIDTH;
    if (w->h < 6) w->h = 6;
    if (w->h > DESK_AREA_BOTTOM - DESK_AREA_TOP + 1) w->h = DESK_AREA_BOTTOM - DESK_AREA_TOP + 1;
    if (w->x < 0) w->x = 0;
    if (w->y < DESK_AREA_TOP) w->y = DESK_AREA_TOP;
    if (w->x + w->w > VGA_WIDTH) w->x = VGA_WIDTH - w->w;
    if (w->y + w->h - 1 > DESK_AREA_BOTTOM) w->y = DESK_AREA_BOTTOM - w->h + 1;
}

void desk_raise(int idx) {
    if (idx < 0 || idx >= desk.window_count) return;
    desk.windows[idx].z = ++z_top;
    desk.focused = idx;
}

int desk_open_app(int app) {
    int i, idx;
    window_t *w;
    // Single-instance: focus the existing window instead of duplicating it.
    for (i = 0; i < desk.window_count; i++) {
        if (desk.windows[i].app == app) {
            desk.windows[i].minimized = 0;
            desk_switch_workspace(desk.windows[i].workspace);
            desk_raise(i);
            desk_notify(desk_app_name(app));
            return i;
        }
    }
    if (desk.window_count >= DESK_MAX_WINDOWS) {
        desk_notify("No free window slots");
        return -1;
    }
    idx = desk.window_count++;
    w = &desk.windows[idx];
    w->app = app;
    desk_strcpy(w->title, desk_app_name(app));
    w->workspace = desk.workspace;
    w->minimized = 0;
    w->maximized = 0;
    // Cascade new windows so the title bars stay visible.
    w->x = 4 + (idx % 4) * 4;
    w->y = 3 + (idx % 4) * 2;
    switch (app) {
        case APP_TERMINAL: w->w = 56; w->h = 16; break;
        case APP_MONITOR: w->w = 52; w->h = 14; break;
        case APP_FILES: w->w = 46; w->h = 14; break;
        case APP_SETTINGS: w->w = 46; w->h = 14; break;
        default: w->w = 48; w->h = 14; break;
    }
    w->sx = w->x; w->sy = w->y; w->sw = w->w; w->sh = w->h;
    clamp_window(w);
    desk_raise(idx);
    app_on_open(w);
    desk_notify(desk_app_name(app));
    return idx;
}

void desk_close_focused(void) {
    int i, was;
    if (desk.focused < 0) return;
    was = desk.focused;
    app_on_close(&desk.windows[was]);
    for (i = was; i < desk.window_count - 1; i++)
        desk.windows[i] = desk.windows[i + 1];
    desk.window_count--;
    desk.focused = -1;
    // Focus the topmost visible window.
    for (i = 0; i < desk.window_count; i++) {
        if (visible_on_workspace(i) &&
            (desk.focused < 0 || desk.windows[i].z > desk.windows[desk.focused].z))
            desk.focused = i;
    }
}

void desk_minimize_focused(void) {
    int i;
    if (desk.focused < 0) return;
    desk.windows[desk.focused].minimized = 1;
    desk.focused = -1;
    for (i = 0; i < desk.window_count; i++) {
        if (visible_on_workspace(i) &&
            (desk.focused < 0 || desk.windows[i].z > desk.windows[desk.focused].z))
            desk.focused = i;
    }
    desk_notify("Minimized to taskbar");
}

void desk_maximize_focused(void) {
    window_t *w;
    if (desk.focused < 0) return;
    w = &desk.windows[desk.focused];
    if (w->maximized) {
        w->x = w->sx; w->y = w->sy; w->w = w->sw; w->h = w->sh;
        w->maximized = 0;
    } else {
        w->sx = w->x; w->sy = w->y; w->sw = w->w; w->sh = w->h;
        w->x = 0; w->y = DESK_AREA_TOP;
        w->w = VGA_WIDTH; w->h = DESK_AREA_BOTTOM - DESK_AREA_TOP + 1;
        w->maximized = 1;
    }
    clamp_window(w);
}

void desk_focus_next(int dir) {
    int i, best = -1, start;
    if (desk.window_count == 0) return;
    start = desk.focused;
    for (i = 0; i < desk.window_count; i++) {
        int idx;
        if (dir > 0) idx = (start + 1 + i) % desk.window_count;
        else idx = (start - 1 - i + desk.window_count * 2) % desk.window_count;
        if (visible_on_workspace(idx)) { best = idx; break; }
    }
    if (best >= 0) desk_raise(best);
}

void desk_move_focused(int dx, int dy) {
    window_t *w;
    if (desk.focused < 0) return;
    w = &desk.windows[desk.focused];
    if (w->maximized) return;
    w->x += dx; w->y += dy;
    clamp_window(w);
}

void desk_resize_focused(int dw, int dh) {
    window_t *w;
    if (desk.focused < 0) return;
    w = &desk.windows[desk.focused];
    if (w->maximized) return;
    w->w += dw; w->h += dh;
    clamp_window(w);
}

void desk_switch_workspace(int ws) {
    int i;
    if (ws < 0 || ws >= DESK_WORKSPACES) return;
    desk.workspace = ws;
    desk.focused = -1;
    for (i = 0; i < desk.window_count; i++) {
        if (visible_on_workspace(i) &&
            (desk.focused < 0 || desk.windows[i].z > desk.windows[desk.focused].z))
            desk.focused = i;
    }
}

void desk_move_focused_to_workspace(int ws) {
    if (desk.focused < 0 || ws < 0 || ws >= DESK_WORKSPACES) return;
    desk.windows[desk.focused].workspace = ws;
    desk_switch_workspace(ws);
}

// --- rendering --------------------------------------------------------------

static void draw_clock(cell_t *buf, const theme_t *th, int x, int y) {
    rtc_time_t t;
    char b[16];
    int h, i = 0;
    rtc_read(&t);
    h = t.hour;
    if (!desk.clock_24h) {
        if (h == 0) h = 12;
        else if (h > 12) h -= 12;
    }
    b[i++] = (char)('0' + (h / 10) % 10);
    b[i++] = (char)('0' + (h % 10));
    b[i++] = ':';
    b[i++] = (char)('0' + (t.minute / 10) % 10);
    b[i++] = (char)('0' + (t.minute % 10));
    b[i++] = ':';
    b[i++] = (char)('0' + (t.second / 10) % 10);
    b[i++] = (char)('0' + (t.second % 10));
    if (!desk.clock_24h) {
        b[i++] = ' ';
        b[i++] = (t.hour < 12) ? 'A' : 'P';
        b[i++] = 'M';
    }
    b[i] = 0;
    desk_text(buf, x, y, b, th->panel_text);
}

static void draw_panel(cell_t *buf, const theme_t *th) {
    int i, x;
    desk_fill(buf, 0, DESK_TOPBAR, VGA_WIDTH, 1, ' ', th->panel);
    desk_text(buf, 1, DESK_TOPBAR, "5Desk", th->panel_text);
    // Workspace switcher.
    x = 9;
    for (i = 0; i < DESK_WORKSPACES; i++) {
        char ws[4];
        ws[0] = '['; ws[1] = (char)('1' + i); ws[2] = ']'; ws[3] = 0;
        desk_text(buf, x, DESK_TOPBAR, ws,
                  (i == desk.workspace) ? ATTR(COL_YELLOW, COL_BLACK) : th->panel_text);
        x += 4;
    }
    if (desk.focused >= 0)
        desk_text(buf, 28, DESK_TOPBAR, desk.windows[desk.focused].title, th->panel_text);
    draw_clock(buf, th, VGA_WIDTH - 11, DESK_TOPBAR);
}

static void draw_taskbar(cell_t *buf, const theme_t *th) {
    int i, x = 0;
    desk_fill(buf, 0, DESK_TASKBAR, VGA_WIDTH, 1, ' ', th->taskbar);
    desk_text(buf, 0, DESK_TASKBAR, "[=] 5Desk", th->taskbar_text);
    x = 11;
    for (i = 0; i < desk.window_count && x < 52; i++) {
        char label[16];
        int n;
        if (desk.windows[i].workspace != desk.workspace) continue;
        label[0] = desk.windows[i].minimized ? '(' : '[';
        desk_strncpy(label + 1, desk.windows[i].title, 10);
        n = desk_strlen(label);
        label[n++] = desk.windows[i].minimized ? ')' : ']';
        label[n] = 0;
        desk_text(buf, x, DESK_TASKBAR, label,
                  (i == desk.focused) ? ATTR(COL_YELLOW, COL_BLACK) : th->taskbar_text);
        x += n + 1;
    }
    desk_text(buf, 56, DESK_TASKBAR, "F1 apps | Tab focus | Esc exit", th->taskbar_text);
}

static void draw_window(cell_t *buf, window_t *w, const theme_t *th, int focused) {
    int i, tx;
    unsigned char title_attr = focused ? th->title_active : th->title_inactive;
    unsigned char border_attr = focused ? th->border_active : th->border_inactive;
    // Interior first, then frame on top.
    desk_fill(buf, w->x + 1, w->y + 1, w->w - 2, w->h - 2, ' ', th->body);
    desk_box(buf, w->x, w->y, w->w, w->h, border_attr);
    // Title bar.
    desk_fill(buf, w->x + 1, w->y, w->w - 2, 1, ' ', title_attr);
    desk_text(buf, w->x + 2, w->y, w->title, title_attr);
    // Window controls, right-aligned: minimise, maximise, close.
    tx = w->x + w->w - 13;
    if (tx > w->x + 2) {
        desk_text(buf, tx, w->y, "[-] [ ] [x]", title_attr);
        (void)i;
    }
    app_draw(buf, w, th, focused);
}

static void draw_launcher(cell_t *buf, const theme_t *th) {
    int x = 20, y = 5, w = 40, h = 13, i;
    desk_fill(buf, x, y, w, h, ' ', th->body);
    desk_box(buf, x, y, w, h, th->border_active);
    desk_text(buf, x + 2, y, " 5Desk Launcher ", th->title_active);
    for (i = 0; i < APP_COUNT; i++) {
        char line[40];
        unsigned char attr = (i == desk.launcher_sel) ? ATTR(COL_BLUE, COL_WHITE) : th->body_text;
        desk_strcpy(line, desk_app_icon(i));
        desk_strcpy(line + desk_strlen(line), "  ");
        desk_strcpy(line + desk_strlen(line), desk_app_name(i));
        desk_text(buf, x + 2, y + 2 + i, line, attr);
    }
    desk_text(buf, x + 2, y + h - 2, "Up/Down + Enter, Esc close", th->accent);
}

static void draw_toast(cell_t *buf, const theme_t *th) {
    int len, x, y;
    rtc_time_t t;
    if (!desk.toast[0] || desk.toast_until == 0) return;
    rtc_read(&t);
    {
        int now = rtc_seconds_since_midnight(&t);
        int since_expiry = (now - desk.toast_until + 86400) % 86400;
        if (since_expiry > 0 && since_expiry < 3600) return;
    }
    len = desk_strlen(desk.toast);
    x = VGA_WIDTH - len - 4;
    y = DESK_AREA_BOTTOM - 1;
    if (x < 0) x = 0;
    desk_fill(buf, x, y, len + 4, 1, ' ', th->toast);
    desk_text(buf, x + 2, y, desk.toast, th->toast_text);
}

void desk_render_into(cell_t *buf) {
    const theme_t *th = &desk_themes[desk.theme];
    int order[DESK_MAX_WINDOWS];
    int n = 0, i, j, tmp, x, y;
    // Wallpaper: subtle dotted pattern on the desktop area.
    desk_clear(buf, ' ', th->desktop);
    for (y = DESK_AREA_TOP; y <= DESK_AREA_BOTTOM; y++)
        for (x = 0; x < VGA_WIDTH; x++)
            if ((x % 8 == 0) && (y % 4 == 0))
                desk_put(buf, x, y, 0xB0, th->desktop_text);
    // Windows in z-order (lowest first).
    for (i = 0; i < desk.window_count; i++)
        if (visible_on_workspace(i)) order[n++] = i;
    for (i = 0; i < n; i++)
        for (j = i + 1; j < n; j++)
            if (desk.windows[order[j]].z < desk.windows[order[i]].z) {
                tmp = order[i]; order[i] = order[j]; order[j] = tmp;
            }
    for (i = 0; i < n; i++)
        draw_window(buf, &desk.windows[order[i]], th, order[i] == desk.focused);
    draw_panel(buf, th);
    draw_taskbar(buf, th);
    if (desk.launcher_open) draw_launcher(buf, th);
    draw_toast(buf, th);
}

void desk_render(void) {
    desk_render_into(frame);
    desk_present(frame);
}

// --- input ------------------------------------------------------------------

static int launcher_key(const key_event_t *ev) {
    if (ev->code == KEY_UP) {
        desk.launcher_sel = (desk.launcher_sel + APP_COUNT - 1) % APP_COUNT;
        return 1;
    }
    if (ev->code == KEY_DOWN) {
        desk.launcher_sel = (desk.launcher_sel + 1) % APP_COUNT;
        return 1;
    }
    if (ev->code == KEY_ENTER) {
        int app = desk.launcher_sel;
        desk.launcher_open = 0;
        desk_open_app(app);
        return 1;
    }
    if (ev->code == KEY_CHAR && ev->ascii) {
        int i;
        for (i = 0; i < APP_COUNT; i++) {
            const char *name = desk_app_name(i);
            char c = ev->ascii;
            if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
            if (name[0] >= 'A' && name[0] <= 'Z') {
                if ((char)(name[0] - 'A' + 'a') == c) { desk.launcher_sel = i; return 1; }
            } else if (name[0] == c) { desk.launcher_sel = i; return 1; }
        }
    }
    return 0;
}

static void handle_key(const key_event_t *ev) {
    // Launcher first: it captures almost everything while open.
    if (desk.launcher_open) {
        if (ev->code == KEY_ESC || ev->code == KEY_F1 || ev->code == KEY_WIN) {
            desk.launcher_open = 0;
            return;
        }
        launcher_key(ev);
        return;
    }
    if (ev->code == KEY_F1 || ev->code == KEY_WIN) {
        desk.launcher_open = 1;
        desk.launcher_sel = 0;
        return;
    }
    // Workspace switching: Ctrl+1..4, move window with Ctrl+Shift+1..4.
    if (ev->ctrl && ev->code == KEY_CHAR && ev->ascii >= '1' && ev->ascii <= '4') {
        int ws = ev->ascii - '1';
        if (ev->shift) desk_move_focused_to_workspace(ws);
        else desk_switch_workspace(ws);
        return;
    }
    // Window management.
    if (ev->alt && ev->code == KEY_F4) { desk_close_focused(); return; }
    if (ev->code == KEY_F9) { desk_minimize_focused(); return; }
    if (ev->code == KEY_F11) { desk_maximize_focused(); return; }
    if (ev->alt && ev->code == KEY_UP) { desk_move_focused(0, -1); return; }
    if (ev->alt && ev->code == KEY_DOWN) { desk_move_focused(0, 1); return; }
    if (ev->alt && ev->code == KEY_LEFT) { desk_move_focused(-1, 0); return; }
    if (ev->alt && ev->code == KEY_RIGHT) { desk_move_focused(1, 0); return; }
    if (ev->ctrl && ev->code == KEY_UP) { desk_resize_focused(0, -1); return; }
    if (ev->ctrl && ev->code == KEY_DOWN) { desk_resize_focused(0, 1); return; }
    if (ev->ctrl && ev->code == KEY_LEFT) { desk_resize_focused(-1, 0); return; }
    if (ev->ctrl && ev->code == KEY_RIGHT) { desk_resize_focused(1, 0); return; }
    if (ev->code == KEY_TAB) { desk_focus_next(ev->shift ? -1 : 1); return; }
    // Esc exits the desktop (unless the focused app consumed it, below).
    if (ev->code == KEY_ESC) { desk.running = 0; return; }
    // Otherwise the focused app gets the key.
    if (desk.focused >= 0) {
        if (app_key(&desk.windows[desk.focused], ev)) return;
        // App did not consume Esc: Files uses it to go back, Terminal
        // ignores it, so reaching here with Esc means exit.
        if (ev->code == KEY_ESC) desk.running = 0;
    }
}

// --- entry point ------------------------------------------------------------

void fivedesk_run(void) {
    rtc_time_t t;
    key_event_t ev;
    kbd_drain();
    apps_init();
    desk.window_count = 0;
    desk.focused = -1;
    desk.workspace = 0;
    desk.theme = 0;
    desk.clock_24h = 1;
    desk.launcher_open = 0;
    desk.launcher_sel = 0;
    desk.toast[0] = 0;
    desk.toast_until = 0;
    desk.running = 1;
    z_top = 0;
    rtc_read(&t);
    desk.start_second = rtc_seconds_since_midnight(&t);
    last_second = t.second;
    desk_open_app(APP_TERMINAL);
    desk_notify("Welcome to 5Desk - F1 for apps");
    desk_render();
    while (desk.running) {
        if (kbd_poll(&ev)) {
            handle_key(&ev);
            desk_render();
        } else {
            // No key: only re-render when the clock ticked.
            rtc_read(&t);
            if (t.second != last_second) {
                last_second = t.second;
                desk_render();
            } else {
                // No key: hand the CPU to Sysmain so the monitor, net
                // and idle tasks run while the desktop waits. The
                // clock re-render above already happened when the
                // second changed; yield, then pace the loop.
                sysmain_yield();
                desk_delay(2000);
            }
        }
    }
    kbd_drain();
}
