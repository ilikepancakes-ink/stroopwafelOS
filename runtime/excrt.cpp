// excrt.cpp — C++ runtime for StroopwafelOS .exc apps.
//
// What this provides, and what it deliberately does not:
//   - Global constructors: __exc_init() walks .init_array (crt0.S
//     calls it before main). Static objects are constructed.
//   - Heap: operator new / new[] allocate from a 32 KiB bump arena.
//     operator delete / delete[] are no-ops — memory is never freed,
//     and the arena is reset when the app exits (the loader copies a
//     fresh payload each run, so a second run starts clean).
//   - Pure virtual calls and atexit: __cxa_pure_virtual prints and
//     exits; __cxa_atexit is a stub that accepts the registration and
//     never runs it (static destructors do not run on exit).
//   - No exceptions, no RTTI, no thread-safe statics (excc passes
//     -fno-exceptions -fno-rtti -fno-threadsafe-statics), no standard
//     library, no file I/O, no threads. If your code needs those, it
//     does not belong in a .exc app yet.

#include "exc.h"

extern "C" {

// --- heap: a 32 KiB bump arena -------------------------------------------
// The arena lives in the app's own .bss, so every run starts empty.
// 32 KiB (up from 16) because apps with real buffers (an editor
// holds a 32 KiB text buffer of its own) still need room for small
// allocations. The app stack sits at 0x50000 and the payload at
// 0x30000, so a 32 KiB heap plus the app's own .bss fits.
static unsigned char exc_heap[32768];
static unsigned int exc_heap_used = 0;

void* operator new(unsigned int size) throw() {
    // 8-byte alignment, bump allocation, no free.
    unsigned int aligned = (size + 7) & ~7u;
    if (exc_heap_used + aligned > sizeof(exc_heap)) return 0;
    void* p = exc_heap + exc_heap_used;
    exc_heap_used += aligned;
    return p;
}

void* operator new[](unsigned int size) throw() {
    return operator new(size);
}

void operator delete(void*) {
    // No-op by design: the arena is never freed (see the header).
}

void operator delete[](void*) {
    // No-op by design.
}

void operator delete(void*, unsigned int) {
    // Sized delete (C++14) — no-op by design.
}

void operator delete[](void*, unsigned int) {
    // Sized delete (C++14) — no-op by design.
}

unsigned int exc_heap_used_bytes() { return exc_heap_used; }

// --- global constructors --------------------------------------------------
typedef void (*init_func)();
extern init_func __init_array_start[];
extern init_func __init_array_end[];

void __exc_init() {
    for (init_func* f = __init_array_start; f < __init_array_end; f++) {
        (*f)();
    }
}

// --- the pieces g++ expects to exist ---------------------------------------
// Pure virtual call: tell the user and go back to the shell.
void __cxa_pure_virtual() {
    exc_print_string("Pure virtual function called.\n");
    exc_exit();
}

// atexit: accept the registration, never run it. Static destructors
// do not run when a .exc app exits.
int __cxa_atexit(void (*)(void*), void*, void*) { return 0; }

// The DSO handle g++ wants for atexit bookkeeping.
void* __dso_handle = 0;

}  // extern "C"
