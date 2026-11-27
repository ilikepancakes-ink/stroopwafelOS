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
- [x] Cooperative priority-aware round-robin scheduler (`kernel/sysmain.asm`): TCBs, per-task stacks, pusha/ESP/pop a context switch, sleep, spawn/exit, slot reuse
- [x] Tasks: idle (0), monitor (2), net (3), cli (5), gui (6, spawned on demand, 8 KiB stack)
- [x] Starvation rule: the yielding task is skipped unless it is the only ready one (first test showed Monitor/Net cycles stuck at 0 without it)
- [x] `tasks` command lists states, priorities, ticks and monitor/net cycle counters
- [x] Verified in QEMU: counters climb at the prompt and behind 5Desk; two GUI launches leave a single reused gui slot
- [ ] Preemptive scheduling via a PIT timer tick (needs an IDT driver first)

### .exc apps (C++ runtime + compiler)
- [x] .exc format (32-byte header, magic EXC1, flat payload at 0x30000) and `tools/mkexc.py`
- [x] `tools/excc` compiler driver (g++ -m32 freestanding, links runtime, objcopy, wrap)
- [x] C++ runtime: crt0 (API table, .bss zero, constructors), 16 KiB bump heap, new/delete, pure-virtual/atexit stubs
- [x] Kernel loader + API table (`kernel/exc.asm`), `open <file>.exc` command, built-in apps in `kernel/apps_data.asm`
- [x] Example apps: hello (global constructor, new/delete) and counter (ticks, yield)
- [x] Bootloader loads the kernel in two reads (64 sectors to 0x8000, 32 to 0x10000); 96-sector / 48 KiB capacity
- [x] Verified in QEMU: open hello.exc, open counter.exc, open missing.exc, tasks still works
- [ ] A real on-disk filesystem so apps can be added without rebuilding the kernel
- [ ] Exceptions / RTTI in apps (needs unwind tables and a bigger runtime)

## Stanje projekta na srpskom

Osnovna struktura projekta je postavljena, bootloader je spojen sa izgradnjom diska i jezgro ima ulaznu tačku na adresi `0x8000`. Trenutna implementacija radi u 32-bitnom zaštitenom režimu; pun prelaz u 64-bitni režim još nije završen.

VGA izlaz i osnovna komandna petlja su prisutni u `kernel/main.asm`. C kompozitor i mrežni stub se nalaze u okviru GUI i mrežnog modula. Kompletnu GDT/IDT podršku, upravljanje memorijom, hardverske drajvere i dijagnostiku treba dovršiti i testirati u virtualnoj mašini.

Stabilnost pokretanja treba proveravati izgradnjom diska i pokretanjem `make run`. Ova sekcija prati planirane funkcije i ne sme se smatrati potvrdom da sve označene stavke rade u stvarnom hardveru.