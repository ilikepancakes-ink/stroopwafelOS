// exc.h — StroopwafelOS .exc app API.
//
// An .exc app is freestanding C++: no standard library, no exceptions,
// no RTTI, no file I/O. It talks to the kernel through the API table the
// loader passes in EBX (see runtime/crt0.S and kernel/exc.asm). These
// wrappers are the only way an app reaches the kernel — there are no
// syscalls and no direct VGA access from an app.
//
// Freestanding note: this header uses no standard headers. Types are
// spelled out (unsigned int, char) so it compiles with -nostdinc.

#ifndef EXC_H
#define EXC_H

#ifdef __cplusplus
extern "C" {
#endif

// Raw kernel calls (implemented in runtime/api_wrappers.S).
void exc_print_string(const char* s);   // print a NUL-terminated string
void exc_print_char(char c);            // print one char; '\n' is a newline
void exc_print_number(unsigned int n);  // print an unsigned decimal number
void exc_clear_screen(void);
char exc_read_key(void);                // wait for a key, return its ASCII
void exc_yield(void);                   // give the CPU to Sysmain
unsigned int exc_ticks(void);            // Sysmain tick count (one per switch)
void exc_exit(void) __attribute__((noreturn));  // return to the shell

// Screen positioning (for full-screen apps such as an editor).
void exc_set_cursor(unsigned int x, unsigned int y);  // 0-79, 0-24
void exc_set_attr(unsigned int attr);  // attribute byte for later prints

// Full key events (arrows, Home/End, Ctrl+letter — see below).
//   bits 0-7:  ASCII (Ctrl+letter -> 1..26, 0 if the key has none)
//   bits 8-15: special key (EXC_KEY_* below, 0 if none)
//   bit 16: Ctrl held, bit 17: Alt held, bit 18: Shift held
#define EXC_KEY_UP    1
#define EXC_KEY_DOWN  2
#define EXC_KEY_LEFT  3
#define EXC_KEY_RIGHT 4
#define EXC_KEY_HOME  5
#define EXC_KEY_END   6
#define EXC_KEY_PGUP  7
#define EXC_KEY_PGDN  8
#define EXC_KEY_DEL   9
#define EXC_KEY_INS   10
unsigned int exc_read_keycode(void);

// Command-line arguments: the text after the app name in
// "open app.exc args..." ("" if there were none).
const char* exc_args(void);

// Files (kernel/fs.asm). Names are at most 15 characters.
//   fs_load: bytes copied, -1 if missing, -2 if the buffer is too small.
//   fs_save: 0 on success, -1 on failure.
//   fs_list: number of names written (NUL-separated, double NUL end).
//   fs_delete: 0 on success, -1 if missing.
int exc_fs_load(const char* name, char* buf, unsigned int max);
int exc_fs_save(const char* name, const char* buf, unsigned int len);
unsigned int exc_fs_list(char* buf, unsigned int max);
int exc_fs_delete(const char* name);

#ifdef __cplusplus
}

// Friendly C++ surface on top of the raw calls.
namespace exc {
    inline void print(const char* s) { exc_print_string(s); }
    inline void println(const char* s) {
        exc_print_string(s);
        exc_print_char('\n');
    }
    inline void println() { exc_print_char('\n'); }
    inline void print(char c) { exc_print_char(c); }
    inline void print_num(unsigned int n) { exc_print_number(n); }
    inline void clear() { exc_clear_screen(); }
    inline char read_key() { return exc_read_key(); }
    inline void yield() { exc_yield(); }
    inline unsigned int ticks() { return exc_ticks(); }
    [[noreturn]] inline void exit() { exc_exit(); }
    inline void set_cursor(unsigned int x, unsigned int y) { exc_set_cursor(x, y); }
    inline void set_attr(unsigned int attr) { exc_set_attr(attr); }
    inline unsigned int read_keycode() { return exc_read_keycode(); }
    inline const char* args() { return exc_args(); }
    inline int fs_load(const char* name, char* buf, unsigned int max) { return exc_fs_load(name, buf, max); }
    inline int fs_save(const char* name, const char* buf, unsigned int len) { return exc_fs_save(name, buf, len); }
    inline unsigned int fs_list(char* buf, unsigned int max) { return exc_fs_list(buf, max); }
    inline int fs_delete(const char* name) { return exc_fs_delete(name); }
}
#endif

#endif
