// counter.cpp — example .exc app: Sysmain ticks and yielding.
//
// Prints the Sysmain tick count five times, yielding between prints so
// the monitor, net and CLI tasks run while it waits. A tick is one
// PIT interrupt (100 Hz wall time), so the numbers climb by about
// 100 per second.
// Build with: tools/excc apps/counter.cpp
// Run with:   open counter.exc

#include "exc.h"

int main() {
    exc::println("Counter - Sysmain ticks since boot:");
    for (int i = 0; i < 5; i++) {
        exc::print_num(exc::ticks());
        exc::println("");
        unsigned int start = exc::ticks();
        while (exc::ticks() - start < 100) exc::yield();
    }
    exc::println("Done. Returning to the shell.");
    return 0;
}
