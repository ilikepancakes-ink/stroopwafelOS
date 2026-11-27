# .exc Apps — C++ Apps for StroopwafelOS

[Srpski dokument](#exc-aplikacije-na-srpskom)

A **.exc app** is a freestanding C++ program that runs on
StroopwafelOS. You write it on your own machine, compile it with
`tools/excc`, and run it inside the OS with `open <file>.exc`.

## Quick start

```sh
# Write apps/hello.cpp (or copy the example)
tools/excc apps/hello.cpp -o apps/hello.exc
make all          # embeds the .exc files in the kernel
make run          # boot in QEMU
open hello.exc    # at the shell prompt
```

`open` runs the app and returns to the prompt when it finishes.
`open counter.exc` runs the tick counter, `open minimal.exc`
runs the smallest possible app (one print). `open missing.exc`
prints an error and lists the apps that are actually built in.

## What a .exc app is

A flat binary with a 32-byte header (see `tools/mkexc.py`):

| Offset | Field | Value |
| --- | --- | --- |
| 0 | magic | `"EXC1"` |
| 4 | version | 1 (u16) |
| 6 | header size | 32 (u16) |
| 8 | payload size | bytes after the header (u32) |
| 12 | entry offset | offset of `_start` in the payload (0 — the payload starts at the entry point) |
| 16 | stack size | bytes the loader reserves (u32, default 4096) |
| 20 | name | 8 bytes, NUL-padded |
| 28 | reserved | 0 |

The payload is linked at `0x30000` (`tools/exc.ld`) and the loader
(`kernel/exc.asm`) copies it there, gives it a stack at `0x40000`,
passes the API table in EBX, and jumps to it.

## Writing an app

```cpp
#include "exc.h"

class Greeter {
public:
    Greeter() { exc::println("Constructed before main."); }
    void say() { exc::println("Hello from a .exc app!"); }
};

static Greeter greeter;

int main() {
    greeter.say();
    int* squares = new int[5];
    for (int i = 0; i < 5; i++) squares[i] = i * i;
    exc::print("Squares: ");
    for (int i = 0; i < 5; i++) {
        exc::print_num(squares[i]);
        exc::print(" ");
    }
    exc::println("");
    delete[] squares;
    exc::read_key();   // wait for a key
    return 0;          // returning from main returns to the shell
}
```

The API (`runtime/exc.h` — the only header an app may include):

| Call | What it does |
| --- | --- |
| `exc::print(s)` / `exc::println(s)` | Print a string, with or without a newline |
| `exc::print(c)` / `exc::print_num(n)` | Print one char / one unsigned number |
| `exc::clear()` | Clear the screen |
| `exc::read_key()` | Wait for a key, return its ASCII code |
| `exc::yield()` | Give the CPU to Sysmain |
| `exc::ticks()` | Sysmain tick count (one per scheduler switch) |
| `exc::exit()` | Return to the shell immediately (never returns) |

## What the runtime gives you, and what it does not

- **Global constructors run.** Static objects are constructed
  before `main()` (`__exc_init` walks `.init_array`). Static
  destructors do **not** run on exit (`__cxa_atexit` is a stub).
- **new / delete work, with a catch.** `new` allocates from a
  16 KiB bump arena in the app's own `.bss`. `delete` is a no-op:
  memory is never freed. A second run starts with a fresh arena,
  because the loader copies a fresh payload each time. If `new`
  runs out of arena it returns null.
- **No exceptions, no RTTI, no standard library, no file I/O,
  no threads.** `excc` passes `-fno-exceptions -fno-rtti
  -fno-threadsafe-statics`. A pure virtual call prints a message
  and exits.
- **No protection.** An app runs inside the CLI task's timeslice
  with full access to all memory. A crashing app crashes the
  kernel. Yielding works (`exc::yield()` and `read_key` both hand
  the CPU to Sysmain), but an app that never yields starves the
  monitor and net tasks, like any task that never yields.

## Adding your own app

1. Write `apps/myapp.cpp` (include only `runtime/exc.h`).
2. Build it: `tools/excc apps/myapp.cpp -o apps/myapp.exc`.
3. Add its build rule to the `Makefile` (`APPS = ...`) and one
   20-byte entry to `kernel/apps_data.asm` (name, pointer, size).
4. `make all` and `open myapp.exc`.

Apps are embedded in the kernel image, so they count toward the
96-sector (48 KiB) boot load. The three examples are ~4.4 KiB
together; the kernel is currently about 35 KiB.

## How it fits together

- `tools/excc` — the compiler driver: compiles the app with
  `g++ -m32 -ffreestanding -nostdlib`, links it with
  `tools/exc.ld`, flattens it with `objcopy`, wraps it with
  `tools/mkexc.py`.
- `runtime/crt0.S` — app entry: stores the API table (EBX),
  zeroes `.bss`, runs constructors, calls `main()`, returns to
  the kernel's `exc_return` stub.
- `runtime/api_wrappers.S` — translates C++ stack arguments into
  the registers the kernel's functions expect.
- `runtime/excrt.cpp` — heap, `new`/`delete`, constructors,
  pure-virtual and atexit stubs.
- `kernel/exc.asm` — the loader and the API table (print, read
  key, yield, ticks, exit), plus the `open` handler.
- `kernel/apps_data.asm` — the table of built-in apps.
- `boot/boot.asm` — loads the kernel in two BIOS reads (64 sectors
  to `0x8000`, 32 more to `0x10000`) because one read may not cross
  the 64 KiB DMA boundary.

## Verified in QEMU

`make all` builds clean. Booted in QEMU and checked: `open
hello.exc` prints the constructor message, the greeting, the
squares and waits for a key, then returns to the prompt;
`open counter.exc` prints five rising tick counts (+20000 each);
`open minimal.exc` prints one line; `open missing.exc` reports
the file as missing and lists the three apps; `tasks` still lists
the Sysmain tasks afterwards.

## .exc aplikacije na srpskom

**.exc aplikacija** je samostalan C++ program koji radi na
StroopwafelOS-u. Piše se na svom računaru, kompajlira se alatom
`tools/excc`, a u sistemu se pokreće komandom
`open <fajl>.exc`.

Format je ravni binarni fajl sa zaglavljem od 32 bajta
(`"EXC1"`, veličina, ulazna tačka, ime) i telom koje se učitava na
adresu `0x30000`. Aplikacija sa jezgrom razgovara samo preko tabele
API poziva koju joj učitavač prosleđuje: ispis, čitanje tastera,
prepuštanje procesora, tikovi i izlaz. Runtime daje globalne
konstruktore i `new`/`delete` nad arenom od 16 KiB (brisanje je
no-op, memorija se nikada ne oslobađa), ali nema izuzetaka, RTTI-ja,
standardne biblioteke, datoteka ni niti. Nema zaštite: aplikacija
radi u vremenu CLI zadatka sa punim pristupom memoriji, pa njen
pad ruši jezgro. Nova aplikacija se dodaje u `apps/`, pravilo za
izgradnju u `Makefile` i jedan unos u `kernel/apps_data.asm`.
