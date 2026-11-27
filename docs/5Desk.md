# 5Desk — StroopwafelOS Desktop Environment

[Srpski dokument](#5desk-na-srpskom)

`GUI` at the shell prompt starts **5Desk**, the StroopwafelOS desktop.
`setupGUI` starts it too. `Esc` (from the shell, not from an app that
uses it) returns to the CLI.

5Desk is a keyboard-driven desktop for the 80x25 VGA text mode. There is
no mouse driver, no graphics mode and no preemptive multitasking in this
kernel, so the design adapts modern desktop principles to what the
hardware actually gives us — and says so where it stops.

## Principles

- **The compositor owns the screen.** Apps never write to VGA directly.
  They draw into an 80x25 back buffer (`gui/compositor.c`); the shell
  composites the windows in z-order and presents the frame in one pass.
- **Windows, focus and stacking.** Every window has decorations, a title
  bar with `[-] [ ] [x]`, focus, and a place in the stacking order.
  `Tab` / `Shift+Tab` cycles focus and raises the focused window.
  `Alt+F4` closes, `F9` minimises to the taskbar, `F11` maximises.
  `Alt+arrows` moves, `Ctrl+arrows` resizes.
- **Shell, not just windows.** A top panel (logo, workspace switcher,
  focused app, RTC clock), a taskbar (launcher button, window buttons,
  key hints), a launcher, workspaces and notifications.
- **Workspaces.** Four virtual desktops, `Ctrl+1`–`Ctrl+4` to switch,
  `Ctrl+Shift+1`–`Ctrl+4` to move the focused window to another one.
  The taskbar shows only the current workspace's windows.
- **Single-instance apps.** Opening an app that is already open focuses
  its window (and switches to its workspace) instead of duplicating it.
- **Theming.** Dark, Light and Stroopwafel themes change the chrome
  (panel, taskbar, title bars, accents) at once, from Settings.
  Apps never know which theme is active.
- **Notifications.** A toast in the bottom-right corner, e.g. on launch
  and on theme change. It expires after a few seconds (RTC time).

## Keys

| Key | Action |
| --- | --- |
| `F1` or `Win` | Open/close the launcher |
| `Up`/`Down`, `Enter` | Pick an app in the launcher |
| `Tab` / `Shift+Tab` | Focus next / previous window |
| `Alt+F4` | Close focused window |
| `F9` | Minimise to taskbar |
| `F11` | Maximise / restore |
| `Alt+arrows` | Move focused window |
| `Ctrl+arrows` | Resize focused window |
| `Ctrl+1`–`4` | Switch workspace |
| `Ctrl+Shift+1`–`4` | Move window to workspace |
| `Esc` | Close launcher, or exit 5Desk |

## Apps

| App | What it does |
| --- | --- |
| Terminal | A small shell that really parses its line: `help`, `clear`, `date`, `time`, `version`, `about`, `echo <text>`. Up/Down recalls history, PgUp/PgDn scrolls. Unlike the kernel CLI, `echo hello` works here. |
| Files | The same two files the kernel CLI lists (`welcome.txt`, `readme.txt`) plus a `5desk/` folder. Enter opens a file, Esc goes back. Read-only: there is no disk filesystem yet. |
| System Monitor | Real data where the hardware gives it: CPUID vendor and brand, RTC clock and desktop uptime, kernel address, window and workspace counts. |
| Settings | Theme (Dark / Light / Stroopwafel) and 12/24-hour clock, applied immediately. |
| About 5Desk | What 5Desk is and what it is not. |

## What 5Desk is not

- **Not separate processes.** Apps are built-in applets with retained
  state, not tasks — there is no scheduler, so "running" an app means
  opening its window. System Monitor says this on screen.
- **Not a mouse desktop.** Input is a raw PS/2 keyboard driver
  (`gui/compositor.c`, ports `0x64`/`0x60`, scancode set 1) because the
  kernel's CLI keyboard path only returns ASCII and cannot express
  arrows, function keys or Alt/Tab.
- **Not a graphics desktop.** Everything is VGA text cells (80x25,
  16 colours). The wallpaper is a dotted pattern; window borders are
  CP437 box-drawing characters.
- **Not persistent.** Theme, workspace and window state live only for
  the session. Exiting with Esc discards them.

## Layout of the code

- `gui/compositor.h` / `gui/compositor.c` — back buffer, VGA primitives,
  raw PS/2 keyboard, RTC, CPUID, freestanding string/memory helpers.
  `compositor_init()` is kept for the kernel and starts 5Desk.
- `gui/fivedesk.h` / `gui/fivedesk.c` — window manager and shell:
  windows, focus, stacking, workspaces, panel, taskbar, launcher,
  notifications, and the `fivedesk_run()` event loop the kernel calls.
- `gui/apps.c` — the five apps: drawing, keys and state for each.
- `kernel/main.asm` — `GUI` / `setupGUI` spawn 5Desk as a Sysmain
  task (`gui_task_entry` calls `fivedesk_run()`, then `sysmain_exit`)
  and the CLI task waits for it to exit. The old "simple text-based
  compositor stub" (`compositor_demo`) is gone. See [Sysmain](Sysmain.md).
- `boot/boot.asm` — loads 64 sectors (32 KiB). `scripts/kernel.ld`
  aligns sections to 16 bytes instead of 4 KiB.

## Build notes — why the bootloader and linker changed

5Desk grew `kernel.bin` from 12 KiB to about 30 KiB. Two things had to
change, and both were already wrong:

1. **Boot load 32 → 64 sectors.** The old 32-sector load (16 KiB) no
   longer covered the kernel. A 128-sector load was tried first and
   failed with a BIOS disk error: a floppy DMA transfer may not cross
   the 64 KiB boundary, and 0x8000 + 64 KiB does. 64 sectors ends at
   0x10000, exactly on the boundary, and works.
2. **Linker alignment 4 KiB → 16 bytes.** Each section was padded to a
   page, wasting about 8 KiB in the flat binary. No paging is used, so
   16-byte alignment is enough and the image fits in 64 sectors with
   headroom (59 sectors at the time of writing).

Growing the kernel also exposed a pre-existing crash in
`kernel/network.asm`: `arp_cache_init` wrote 256 dwords (1024 bytes)
into a 256-byte cache, and `packet_buffers` was 16 bytes for 16
buffers of 1518 bytes each — both init routines overwrote the kernel
code that followed them. That was survivable by luck in the old,
smaller layout and fatal (boot crashed before the welcome message,
EIP=8) once 5Desk shifted the layout. The buffers now live in `.bss`
with their real sizes, the ARP clear writes 64 dwords, and
`network_init` zeroes the device table explicitly because the kernel
never clears `.bss`.

## Verified in QEMU

`make all` builds clean except one `ld` warning that the kernel has a LOAD segment with RWX permissions. That is a side effect of the 16-byte section alignment merging the segments; it is harmless here because the flat binary is loaded by the BIOS with no paging or permission enforcement. Booted
in QEMU, typed `GUI`, and checked: Terminal (`help`, `echo hi there`),
launcher, Files (list is clean after fixing an off-by-one in its
padding loop), System Monitor (CPUID vendor/brand), Settings (Light
theme applies, toast shows), workspace 2 empty and workspace 1 intact
on return, and Esc back to the CLI prompt.

## 5Desk na srpskom

`GUI` na komandnoj liniji pokreće **5Desk**, radno okruženje
StroopwafelOS-a. `setupGUI` ga takođe pokreće. `Esc` vraća na komandnu
liniju.

5Desk je radno okruženje za VGA tekstualni režim 80x25, upravljano
tastaturom. Nema drajvera za miš, grafičkog režima ni preemptivnog
multitaskinga u ovom jezgru, pa su moderni principi radnog okruženja
prilagođeni onome što hardver zaista nudi: kompozitor koji je vlasnik
ekrana, prozori sa fokusom i redosledom slaganja, školjka sa gornjom
trakom, trakom zadataka, pokretačem, radnim prostorima i obaveštenjima,
aplikacije koje se otvaraju samo jednom i teme.

Tasteri su: `F1` pokretač, `Tab` fokus, `Alt+F4` zatvaranje, `F9`
minimiziranje, `F11` maksimiziranje, `Alt+strelice` pomeranje,
`Ctrl+strelice` promena veličine, `Ctrl+1`–`4` radni prostori,
`Esc` izlaz. Aplikacije su Terminal, Fajlovi, Sistemski monitor,
Podešavanja i O 5Desk-u. Terminal zaista parsira unetu liniju, pa
`echo hello` radi, iako ga komandna linija jezgra odbija. Sistemski
monitor prikazuje prave podatke sa CPUID-a i RTC sata. Stanje se ne
čuva između sesija: izlazak sa `Esc` ga odbacuje.
