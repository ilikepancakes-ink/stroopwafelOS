// hello.cpp — example .exc app: C++ features on StroopwafelOS.
//
// Shows what the runtime gives an app: a global object whose
// constructor runs before main, new/delete, and the exc:: API.
// Build with: tools/excc apps/hello.cpp
// Run with:   open hello.exc

#include "exc.h"

class Greeter {
public:
    Greeter() { exc::println("Greeter constructed (global C++ object)."); }
    void say() { exc::println("Hello from a .exc app!"); }
};

static Greeter greeter;  // constructed before main() runs

int main() {
    greeter.say();
    exc::println("main() running.");

    int* squares = new int[5];
    for (int i = 0; i < 5; i++) squares[i] = i * i;
    exc::print("Squares: ");
    for (int i = 0; i < 5; i++) {
        exc::print_num(squares[i]);
        exc::print(" ");
    }
    exc::println("");
    delete[] squares;  // no-op delete: the heap arena is never freed

    exc::println("Press any key to return to the shell...");
    exc::read_key();
    return 0;
}
