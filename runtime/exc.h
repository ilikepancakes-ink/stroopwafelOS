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
}
#endif

#endif
