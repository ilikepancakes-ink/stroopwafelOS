// minimal.cpp — the smallest .exc app: one print, then return.
// Used to isolate whether the loader/runtime or the C++ features fault.
#include "exc.h"
int main() {
    exc::println("minimal app here");
    return 0;
}
