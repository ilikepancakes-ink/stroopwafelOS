# OS/Kernel progress

[Srpski dokument](#stanje-projekta-na-srpskom)

### Core System
- [x] Basic project structure
- [ ] Bootloader (16-bit -> 32-bit -> 64-bit transition)
- [ ] Kernel entry point with proper initialization
- [ ] GDT/IDT setup for x64 mode
- [ ] Memory management with paging
- [ ] Interrupt handling system

### Hardware Management
- [ ] PCI bus enumeration and device discovery
- [ ] AHCI/SATA controller driver
- [ ] Disk enumeration and identification
- [ ] SMART monitoring and health checks
- [ ] CPU information via CPUID
- [ ] Thermal monitoring (CPU temperature)

### Diagnostic Functions
- [ ] Comprehensive RAM testing with multiple patterns
- [ ] Storage device health monitoring
- [ ] Hardware inventory and reporting
- [ ] Performance monitoring
- [ ] Error detection and logging

### User Interface
- [x] VGA text output system
- [x] Command-line interface
- [ ] Interactive diagnostic menu
- [x] Real-time status display

### 5Desk desktop environment
- [x] Compositor with back buffer and z-ordered windows (`gui/compositor.c`, `gui/fivedesk.c`)
- [x] Window manager: focus, stacking, minimise/maximise/close, move/resize
- [x] Shell: top panel, taskbar, launcher, 4 workspaces, notifications, 3 themes
- [x] Apps: Terminal, Files, System Monitor (CPUID), Settings, About
- [x] Raw PS/2 keyboard driver (arrows, F-keys, Alt/Tab) — the CLI path only returns ASCII
- [x] Verified in QEMU: `GUI`, Terminal, launcher, Files, Monitor, Settings theme, workspaces, Esc back to CLI
- [x] Bootloader loads 64 sectors; linker sections 16-byte aligned (kernel ~30 KiB, 59 sectors)
- [x] Fixed `kernel/network.asm` init overflows: packet buffers and ARP cache now live in `.bss` with real sizes (they used to overwrite the kernel code that followed them)

### Sysmain task scheduler
- [x] Cooperative priority-aware round-robin scheduler (`kernel/sysmain.asm`): TCBs, per-task stacks, pusha/ESP/popa context switch, sleep, spawn/exit, slot reuse
- [x] Tasks: idle (0), monitor (2), net (3), cli (5), gui (6, spawned on demand, 8 KiB stack)
- [x] Starvation rule: the yielding task is skipped unless it is the only ready one (first test showed Monitor/Net cycles stuck at 0 without it)
- [x] `tasks` command lists states, priorities, ticks and monitor/net cycle counters
- [x] Verified in QEMU: counters climb at the prompt and behind 5Desk; two GUI launches leave a single reused gui slot
- [x] Preemptive scheduling (`kernel/interrupts.asm`): real IDT (256 entries), remapped 8259 PIC (IRQ0-15 on 0x20-0x2F, only IRQ0 unmasked), PIT channel 0 at 100 Hz; IRQ0 handler ticks and switches; a voluntary yield is `int 0x80` (the CPU builds the interrupt frame); switches resume with popa + iret; the first task's frame enables interrupts atomically
- [x] Ticks are wall time now (100 Hz): sleep(100) is one second; monitor sleeps 2 s, net 1 s; `counter.exc` prints counts exactly 100 apart
- [x] Critical sections: per-task crit flag in the TCB (`sysmain_enter_crit`/`leave_crit`); the timer handler skips the switch while it is set; the filesystem holds one around its table/heap updates
- [x] Verified in QEMU: a busy-loop app that never yields exits after 3 s ("Spin done. If you see this, preemption works."), and the monitor/net counters climb while it spins
- [ ] Preemption-safe locking beyond the crit flag (a real mutex/spinlock) for shared data two tasks can touch

### Kernel heap and real time/power
- [x] Kernel heap (`kernel/heap.asm`): first-fit `kmalloc`/`kfree`, 1 MiB at 0x200000, block splitting and coalescing; the filesystem allocates file data from it, so delete/overwrite frees space (the old bump pool leaked both)
- [x] Real uptime (`uptime`): from the PIT tick count (100 Hz) — days/hours/minutes/seconds, not a static string
- [x] Real RAM size (`sysinfo`): CMOS 0x17/0x18 (KB above 1 MB, capped at 0xFFFF) and 0x34/0x35 (64 KB units above 16 MB) — "Memory: 128 MB"; also prints the heap free bytes
- [x] Real shutdown (`shutdown`): ACPI poweroff, PM1a control from the PIIX4 PMBA (PCI config) — powers QEMU off; the old code just halted
- [x] Real reboot (`reboot`): keyboard-controller reset (port 0x64, 0xFE) — the machine resets and boots again; the old code triple-faulted by writing to address 0
- [x] Real date/time already existed (CMOS reads); `date`/`time` were never simulated, only their dead message strings said so — those strings are gone

### .exc apps (C++ runtime + compiler)
- [x] .exc format (32-byte header, magic EXC1, flat payload at 0x30000) and `tools/mkexc.py`
- [x] `tools/excc` compiler driver (g++ -m32 freestanding, links runtime, objcopy, wrap)
- [x] C++ runtime: crt0 (API table, args, .bss zero, constructors), 32 KiB bump heap, new/delete, pure-virtual/atexit stubs
- [x] Kernel loader + API table (`kernel/exc.asm`), `open <file>.exc [args]` command, built-in apps in `kernel/apps_data.asm`
- [x] Example apps: hello (global constructor, new/delete) and counter (ticks, yield)
- [x] Bootloader loads the kernel in two reads (64 sectors to 0x8000, 64 to 0x10000); 128-sector / 64 KiB capacity
- [x] Verified in QEMU: open hello.exc, open counter.exc, open missing.exc, tasks still works
- [ ] A real on-disk filesystem so apps can be added without rebuilding the kernel
- [ ] Exceptions / RTTI in apps (needs unwind tables and a bigger runtime)

### In-RAM filesystem + nano editor
- [x] Real in-RAM filesystem (`kernel/fs.asm`): 16 files, names up to 15 chars, 256 KiB data pool at 0x100000, seeded with `welcome.txt` and `readme.txt`; `fs_load`/`fs_save`/`fs_list`/`fs_delete`/`fs_size`
- [x] Shell file commands are real now: `ls`, `cat`, `touch`, `write`, `rm` (the dispatcher matches the command word plus arguments via `cmd_match` — before this, `cat welcome.txt` said "Unknown command", and so did `echo hello`)
- [x] Extended keyboard input (`wait_for_keycode` in `kernel/main.asm`): E0 arrows/Home/End/PgUp/PgDn/Delete, Ctrl/Alt/Shift state, Ctrl+letter as control codes — the old `wait_for_key` returned ASCII only
- [x] Screen API for full-screen apps: `set_cursor` (also programs the hardware cursor), `set_text_attr` for inverse-video bars
- [x] `nano` — a nano-like text editor (`apps/nano.cpp`, default system binary, `nano [file]`): title/status/help bars, ^O write, ^X exit with save prompt, ^K cut, ^U uncut, ^W search, ^G help, ^C position, arrows/PgUp/PgDn
- [x] Verified in QEMU: edit + save `welcome.txt`, new file `notes.txt`, search/cut/paste/help, exit prompt, `cat`/`ls`/`tasks` afterwards
- [ ] Disk persistence (ATA PIO or floppy driver + FAT12) so files survive a reboot

## Stanje projekta na srpskom

Osnovna struktura projekta je postavljena, bootloader je spojen sa izgradnjom diska i jezgro ima ulaznu tačku na adresi `0x8000`. Trenutna implementacija radi u 32-bitnom zaštitenom režimu; pun prelaz u 64-bitni režim još nije završen.

VGA izlaz i osnovna komandna petlja su prisutni u `kernel/main.asm`. C kompozitor i mrežni stub se nalaze u okviru GUI i mrežnog modula. Kompletnu GDT/IDT podršku, upravljanje memorijom, hardverske drajvere i dijagnostiku treba dovršiti i testirati u virtualnoj mašini.

Stabilnost pokretanja treba proveravati izgradnjom diska i pokretanjem `make run`. Ova sekcija prati planirane funkcije i ne sme se smatrati potvrdom da sve označene stavke rade u stvarnom hardveru.