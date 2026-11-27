// 5Desk — radno okruženje za StroopwafelOS
// 5Desk — the StroopwafelOS desktop environment
//
// Window manager + shell. Windows are retained app state drawn by the
// compositor in z-order; they are not processes (this kernel has no
// scheduler), and apps are built-in applets, each single-instance.

#ifndef FIVEDESK_H
#define FIVEDESK_H

#include "compositor.h"

#define FIVEDESK_VERSION "5Desk 1.0"
#define DESK_MAX_WINDOWS 8
#define DESK_WORKSPACES 4
#define DESK_TOPBAR 0
#define DESK_TASKBAR (VGA_HEIGHT - 1)
#define DESK_AREA_TOP 1
#define DESK_AREA_BOTTOM (VGA_HEIGHT - 2)

// Apps. Add a new app here, in apps.c (draw/key/state) and in the launcher.
#define APP_TERMINAL 0
#define APP_FILES 1
#define APP_MONITOR 2
#define APP_SETTINGS 3
#define APP_ABOUT 4
#define APP_COUNT 5

// Theme: one accent + a small palette. Themes change the chrome, never the
// content of a window, so an app never has to know which theme is active.
typedef struct {
    const char *name;
    unsigned char panel;        // top bar background
    unsigned char panel_text;
    unsigned char taskbar;
    unsigned char taskbar_text;
    unsigned char desktop;      // wallpaper
    unsigned char desktop_text;
    unsigned char title_active;
    unsigned char title_inactive;
    unsigned char border_active;
    unsigned char border_inactive;
    unsigned char body;         // window interior
    unsigned char body_text;
    unsigned char accent;
    unsigned char toast;
    unsigned char toast_text;
} theme_t;

extern const theme_t desk_themes[];
extern const int desk_theme_count;

typedef struct {
    int app;                    // APP_* or -1 for a plain window
    char title[32];
    int x, y, w, h;             // current geometry (cells)
    int sx, sy, sw, sh;         // saved geometry for maximise/restore
    int minimized;
    int maximized;
    int workspace;              // 0..DESK_WORKSPACES-1
    int z;                      // stacking order, higher is on top
} window_t;

// The shell owns the windows; apps only draw and handle keys.
typedef struct {
    window_t windows[DESK_MAX_WINDOWS];
    int window_count;
    int focused;                // index into windows[], or -1
    int workspace;
    int theme;                  // index into desk_themes
    int clock_24h;
    int launcher_open;
    int launcher_sel;
    char toast[72];
    int toast_until;            // RTC seconds; 0 = no toast
    int start_second;           // RTC seconds at session start
    int running;                // event loop flag
} desk_t;

extern desk_t desk;

// Window manager (gui/fivedesk.c)
int desk_open_app(int app);
void desk_close_focused(void);
void desk_minimize_focused(void);
void desk_maximize_focused(void);
void desk_focus_next(int dir);
void desk_raise(int idx);
void desk_move_focused(int dx, int dy);
void desk_resize_focused(int dw, int dh);
void desk_switch_workspace(int ws);
void desk_move_focused_to_workspace(int ws);
void desk_notify(const char *msg);
void desk_render(void);
void desk_render_into(cell_t *buf);
const char *desk_app_name(int app);
const char *desk_app_icon(int app);

// Apps (gui/apps.c)
void apps_init(void);
void app_draw(cell_t *buf, window_t *win, const theme_t *th, int focused);
int app_key(window_t *win, const key_event_t *ev);
void app_on_open(window_t *win);
void app_on_close(window_t *win);

#endif // FIVEDESK_H
