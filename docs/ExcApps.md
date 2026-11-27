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
Apps take arguments too: `open nano.exc welcome.txt` opens that
file in the editor, and the shell has a shortcut for it —
`nano welcome.txt` (or just `nano` for a new file).

A tick is one PIT interrupt (100 Hz wall time). `exc::ticks()`
returns the Sysmain tick count, and `exc::yield()` gives the CPU
to the next task — voluntarily, since the timer preempts anyway
(see [Sysmain](Sysmain.md)).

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
(`kernel/exc.asm`) copies it there, gives it a stack at `0x50000`,
passes the API table in EBX and the argument string in ESI
(`exc::args()` — the text after the app name, or `""`), and jumps
to it.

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
| `exc::read_keycode()` | Wait for a key, return the full event: bits 0-7 ASCII (Ctrl+letter → 1-26), bits 8-15 special key (`EXC_KEY_UP/DOWN/LEFT/RIGHT/HOME/END/PGUP/PGDN/DEL/INS`), bit 16 Ctrl, 17 Alt, 18 Shift |
| `exc::set_cursor(x, y)` | Move the cursor (and the hardware cursor) to column x, row y |
| `exc::set_attr(attr)` | Attribute byte later prints use (e.g. `0x07` normal, `0x70` inverse) |
| `exc::args()` | The argument string (`""` if none) |
| `exc::fs_load(name, buf, max)` | Read a file: bytes copied, -1 if missing, -2 if the buffer is too small |
| `exc::fs_save(name, buf, len)` | Write a file (create or overwrite): 0 on success, -1 on failure |
| `exc::fs_list(buf, max)` | File names, NUL-separated, double NUL at the end; returns the count |
| `exc::fs_delete(name)` | Delete a file: 0 on success, -1 if missing |
| `exc::yield()` | Give the CPU to Sysmain |
| `exc::ticks()` | Sysmain tick count (one per scheduler switch) |
| `exc::exit()` | Return to the shell immediately (never returns) |

Files live in the kernel's in-RAM filesystem (`kernel/fs.asm`):
up to 16 files, names up to 15 characters, data on the kernel heap
(`kernel/heap.asm`, 1 MiB at 0x200000 — `kmalloc`/`kfree`, first-fit
with splitting and coalescing). Deleting a file frees its block
and overwriting with a bigger file frees the old block, so space
is reused. They survive until reboot — there is no disk persistence
yet (that needs an ATA/floppy driver plus FAT12). The shell's `ls`,
`cat`, `touch`, `write` and `rm` use the same filesystem, and it
starts with two files: `welcome.txt` and `readme.txt`. The
filesystem holds a critical section around its table and heap
updates, so the timer cannot preempt the CLI task in the middle
of one (see [Sysmain](Sysmain.md)).

## What the runtime gives you, and what it does not

- **Global constructors run.** Static objects are constructed
  before `main()` (`__exc_init` walks `.init_array`). Static
  destructors do **not** run on exit (`__cxa_atexit` is a stub).
- **new / delete work, with a catch.** `new` allocates from a
  32 KiB bump arena in the app's own `.bss`. `delete` is a no-op:
  memory is never freed. A second run starts with a fresh arena,
  because the loader copies a fresh payload each time. If `new`
  runs out of arena it returns null. (That arena is the *app's*
  heap. The *kernel* heap is separate — `kernel/heap.asm`,
  `kmalloc`/`kfree`, 1 MiB — and the filesystem allocates from it.)
- **No exceptions, no RTTI, no standard library,
  no threads.** `excc` passes `-fno-exceptions -fno-rtti
  -fno-threadsafe-statics`. A pure virtual call prints a message
  and exits. File I/O exists, but only through the kernel's
  `fs_*` calls above — there is no stdio, no FILE, no fopen.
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
128-sector (64 KiB) boot load. The three small examples are ~4.4 KiB
together; nano is ~9.7 KiB; the kernel is currently about 52 KiB.

## nano — the default system editor

`apps/nano.cpp` is a nano-like text editor and a default system
binary: it ships in the kernel image, and `nano [file]` runs it.
It is not GNU nano (that needs ncurses, termios and a POSIX libc),
but it has nano's layout — title bar, text area, status bar, two
help lines — and its keys: `^O` write out, `^X` exit (asks to save
if the buffer changed), `^K` cut a line, `^U` paste it back,
`^W` search (wraps once), `^G` help, `^C` cursor position, arrows,
Home/End, PgUp/PgDn, `^A`/`^E` line start/end, `^Y`/`^V` page
up/down. Files are the in-RAM filesystem's files, so an edit made
in nano is visible to `cat` right away and gone after a reboot.

## How it fits together

- `tools/excc` — the compiler driver: compiles the app with
  `g++ -m32 -ffreestanding -nostdlib`, links it with
  `tools/exc.ld`, flattens it with `objcopy`, wraps it with
  `tools/mkexc.py`.
- `runtime/crt0.S` — app entry: stores the API table (EBX) and
  the argument string (ESI), zeroes `.bss`, runs constructors,
  calls `main()`, returns to the kernel's `exc_return` stub.
- `runtime/api_wrappers.S` — translates C++ stack arguments into
  the registers the kernel's functions expect.
- `runtime/excrt.cpp` — heap, `new`/`delete`, constructors,
  pure-virtual and atexit stubs.
- `kernel/exc.asm` — the loader and the API table (print, read
  key, yield, ticks, exit, cursor, attributes, key events, files),
  plus the `open` handler (splits the app name from its arguments).
- `kernel/apps_data.asm` — the table of built-in apps.
- `kernel/fs.asm` — the in-RAM filesystem (16 files, 256 KiB pool
  at 0x100000, seeded with `welcome.txt` and `readme.txt`).
- `kernel/main.asm` — the keyboard event reader
  (`wait_for_keycode`: E0 arrows, Ctrl/Alt/Shift state), the
  cursor and attribute calls, and the shell's file commands.
- `boot/boot.asm` — loads the kernel in two BIOS reads (64 sectors
  to `0x8000`, 64 more to `0x10000`) because one read may not cross
  the 64 KiB DMA boundary.

## Verified in QEMU

`make all` builds clean. Booted in QEMU and checked: `open
hello.exc` prints the constructor message, the greeting, the
squares and waits for a key, then returns to the prompt;
`open counter.exc` prints five tick counts exactly 100 apart
(2665, 2765, 2865, 2965, 3065 — one second between prints, since
a tick is 10 ms of wall time); `open minimal.exc` prints one
line; `open missing.exc` reports the file as missing and lists
the four apps; `tasks` still lists the Sysmain tasks afterwards.
For nano: `nano welcome.txt` opens the file, typing inserts,
`^O` + Enter saves ("Wrote 3 lines"), `^X` exits, and `cat
welcome.txt` shows the edit; `nano notes.txt` starts a new file
and saves it; `^W` finds text, `^K` cuts a line and `^U` pastes
it back, `^G` shows help, and `^X` on a modified buffer asks
"Save modified buffer? (Y/N/C)". The shell's `ls`, `cat`,
`touch`, `write`, `rm` and `echo` all take arguments now
(they never did before — the dispatcher only matched exact
commands, so `cat welcome.txt` used to say "Unknown command").
Deleting a file frees its heap block: `write t1.txt hello`,
`rm t1.txt`, `write t2.txt world` leaves the three expected
files in `ls`, and `sysinfo` shows the heap free space.

## .exc aplikacije na srpskom

**.exc aplikacija** je samostalan C++ program koji radi na
StroopwafelOS-u. Piše se na svom računaru, kompajlira se alatom
`tools/excc`, a u sistemu se pokreće komandom
`open <fajl>.exc`.

Format je ravni binarni fajl sa zaglavljem od 32 bajta
(`"EXC1"`, veličina, ulazna tačka, ime) i telom koje se učitava na
adresu `0x30000`. Aplikacija sa jezgrom razgovara samo preko tabele
API poziva koju joj učitavač prosleđuje: ispis, čitanje tastera,
prepuštanje procesora, tikovi i izlaz, a odnedavno i pozicioniranje
kursora, atributi, potpuni događaji tastera (strelice, Ctrl) i
datoteke iz RAM fajl sistema. Runtime daje globalne
konstruktore i `new`/`delete` nad arenom od 32 KiB (brisanje je
no-op, memorija se nikada ne oslobađa), ali nema izuzetaka, RTTI-ja,
standardne biblioteke ni niti. Nema zaštite: aplikacija
radi u vremenu CLI zadatka sa punim pristupom memoriji, pa njen
pad ruši jezgro. Nova aplikacija se dodaje u `apps/`, pravilo za
izgradnju u `Makefile` i jedan unos u `kernel/apps_data.asm`.
Podrazumevani sistemski editor je `nano` (`apps/nano.cpp`):
uređivač teksta u duhu GNU nano-a (`^O` snimanje, `^X` izlaz,
`^K` sečenje, `^U` lepljenje, `^W` pretraga, `^G` pomoć),
koji se pokreće komandom `nano [fajl]`.
