# Sysmain — StroopwafelOS Task Scheduler

[Srpski dokument](#sysmain-na-srpskom)

**Sysmain** is the StroopwafelOS task scheduler (`kernel/sysmain.asm`).
It owns the CPU from `_start` onward: the shell, the network and
monitor tasks and the idle task are all Sysmain tasks, and 5Desk runs
as one too. See it live with the `tasks` command.

## What it is

- **Preemptive, priority-aware round-robin.** Each task is a Task
  Control Block (TCB) plus its own stack in `.bss`. A switch is
  `pusha`, store ESP in the TCB, pick the next ready task, load its
  ESP, `popa`, `iret`. Every task stack holds an interrupt frame
  (EIP, CS, EFLAGS) below the pusha registers, so the first run of
  a task is an `iret` into its entry point (with `sysmain_exit` as
  the return address, so a returned entry exits).
- **The timer does the preempting.** The PIT fires IRQ0 at 100 Hz
  (`kernel/interrupts.asm`), and its handler calls `sysmain_switch`.
  A task that never yields is taken off the CPU at the next tick —
  that used to starve everything, and it was the scheduler's own
  documented weakness. A voluntary yield is a software interrupt:
  `sysmain_yield()` is just `int 0x80`, and the CPU builds the
  interrupt frame for it, so the cooperative and preemptive paths
  resume the same way.
- **Ticks are wall time.** `sysmain_ticks` is the PIT tick count
  (100 Hz), incremented by the IRQ0 handler — not a switch count.
  Sleep is in real time: `sysmain_sleep(100)` is one second.
- **Priority with a starvation rule.** The picker takes the
  highest-priority ready task, scanning round-robin from after the
  current one — but the task that just yielded is skipped unless it is
  the only ready task. Without that rule the CLI, which never sleeps
  and is priority 5, would be re-picked on every yield and the
  monitor/net tasks would never run at all. The first QEMU test
  proved it: `Monitor cycles: 0, Net cycles: 0`. After the fix the
  counters climb (see Verified below).
- **Critical sections.** A task can defer preemption with
  `sysmain_enter_crit()` / `sysmain_leave_crit()`, which set a flag
  in its own TCB. The timer handler checks the current task's flag
  and skips the switch while it is set. The flag travels with the
  task, so a task that yields inside a critical section is still
  protected when it resumes. The filesystem holds one around its
  table and heap updates. Never sleep, wait for a key, or yield for
  a long time inside a critical section — it only defers the timer,
  it does not block the task itself.
- **Spawn, exit, reuse.** `sysmain_spawn(name, entry, priority,
  stack_size)` returns a task id or -1. A dead slot whose entry
  matches is reused first, so a repeatedly spawned task (the GUI)
  reuses its stack instead of leaking one per run. `sysmain_exit`
  marks the task dead and never returns. A new task's TCB state is
  set to READY only after its stack is built, so the timer can
  never pick a half-built task.
- **No processes, no protection.** A task is a stack plus a saved
  register set, not an address space. Tasks share all memory and can
  corrupt each other, like everything else in this kernel.

## What it is not

- **No memory protection, no separate address spaces, no users.**
  A crashing task crashes the kernel. There is no priority
  inheritance and no locking beyond the critical-section flag —
  two tasks that both touch the same data without one will still
  race. Only the CLI task touches the filesystem and the heap, so
  that does not happen today.

## Tasks

| Task | Prio | Stack | What it does |
| --- | --- | --- | --- |
| `idle` | 0 | 4 KiB | Always ready, yields forever. The scheduler never has nothing to run. |
| `monitor` | 2 | 4 KiB | Counts cycles, sleeps 200 ticks (2 s) between them. |
| `net` | 3 | 4 KiB | Initialises the network stack once, then sleeps 100 ticks (1 s) between maintenance passes. |
| `cli` | 5 | 4 KiB | The shell command loop (`kernel/main.asm`). Yields every 2048 keyboard polls while waiting for a key. |
| `gui` | 6 | 8 KiB | 5Desk, spawned on demand by `GUI` / `setupGUI`. The CLI task waits for it to exit, yielding meanwhile, so the monitor and net tasks keep running behind the desktop. |

## The `tasks` command

```
Sysmain tasks:
  [0] idle ready 0
  [1] monitor sleeping 2
  [2] net sleeping 3
  [3] cli running 5
Ticks: 1382
Monitor cycles: 7
Net cycles: 14
```

States are `ready`, `running`, `sleeping`, `dead` (a finished task
keeps its slot until it is reused). `Ticks` is the PIT tick count
(100 Hz wall time); the two cycle counters show the monitor and net
tasks really ran. Net cycles run about twice monitor cycles,
matching the 1 s vs 2 s sleeps.

## How the pieces yield

- The timer preempts every 10 ms, so no task needs to yield for
  the others to run — but yielding is still cheaper than waiting
  for a tick, so the prompt and the desktop still yield when idle.
- The CLI's `wait_for_key` yields every 2048 polls with no key, so
  the desktop and background tasks get CPU while the prompt waits.
- 5Desk's event loop (`gui/fivedesk.c`) calls `sysmain_yield()` when
  it has no key to handle, then paces itself with a short delay.
- `sysmain_yield()` is a software interrupt (`int 0x80`) with all
  registers preserved, so C code can call it directly.
- Interrupts are never enabled by the kernel itself (`interrupts_init`
  does not `sti`). The first task's interrupt frame carries EFLAGS
  with IF set, so interrupts turn on atomically when Sysmain switches
  into the first task.

## Layout of the code

- `kernel/sysmain.asm` — TCBs, stacks, `sysmain_init/spawn/yield/
  switch/sleep/exit/run`, `sysmain_enter_crit/leave_crit`,
  `sysmain_task_state`, `sysmain_list`, and the built-in `idle`,
  `net` and `monitor` tasks.
- `kernel/interrupts.asm` — the IDT (256 entries), the remapped
  8259 PIC (IRQ0-15 on vectors 0x20-0x2F, only IRQ0 unmasked), the
  PIT at 100 Hz, the IRQ0 handler (EOI, tick++, preemptive switch),
  the `int 0x80` yield handler, and the default IRQ/exception
  handlers. The old file of this name was 64-bit code and was never
  linked; this one replaces it.
- `kernel/heap.asm` — the kernel heap (`kmalloc`/`kfree`, 1 MiB at
  0x200000), which the filesystem allocates from.
- `kernel/main.asm` — `_start` initialises the heap, the filesystem
  and the interrupts, then Sysmain, spawns the built-in tasks and
  calls `sysmain_run` (never returns); the CLI is `cli_task_entry`;
  `GUI`/`setupGUI` spawn `gui_task_entry` (which calls
  `fivedesk_run`, then `sysmain_exit`) and wait for it to die;
  `tasks` calls `sysmain_list`.
- `Makefile` — `build/sysmain.o`, `build/interrupts.o` and
  `build/heap.o` are in `ALL_OBJECTS`, like `build/network.o`.
- `kernel.bin` is 53,858 bytes (106 sectors); the bootloader loads
  128, so there are 22 sectors of headroom. Stacks are `.bss`, not
  in the file.

## Verified in QEMU

`make all` builds clean (only the known `ld` RWX warning from the
linker change). Booted in QEMU and checked:

- `tasks` lists all four built-in tasks with states and priorities,
  and the counters climb (Ticks 556 → 1382 over ~8 s idle, Monitor
  3 → 7, Net 6 → 14 — the 1 s / 2 s sleeps, at 100 Hz).
- **Preemption, proved with a busy loop.** A temporary test app
  spun for 300 ticks (3 s) without ever yielding, and it exited on
  time with "Spin done. If you see this, preemption works." —
  before preemption it would have spun forever. While it spun, the
  monitor/net counters kept climbing (Monitor 14 → 22, Net 14 →
  44), so the timer was taking the CPU off the spinning task.
  (The test app was removed after the check; it is not shipped.)
- `open counter.exc` prints five tick counts exactly 100 apart
  (2665, 2765, 2865, 2965, 3065) — one second between prints.
- `uptime` prints real time ("0 days, 0 hours, 0 minutes,
  17 seconds"); `sysinfo` prints real RAM ("Memory: 128 MB") and
  the heap free space.
- `GUI` opens 5Desk; while it runs, the counters keep climbing.
  Esc returns to the CLI; `tasks` then shows `[4] gui dead 6`.
- Launching `GUI` twice still leaves a single `[4] gui` task — the
  slot and its 8 KiB stack are reused, not leaked.
- `nano` still edits and saves (the editor runs in the CLI task
  and is preempted and resumed like everything else).
- `shutdown` powers QEMU off (ACPI, PM1a control from the PIIX4
  PMBA); `reboot` resets through the keyboard controller and the
  machine boots again.

## Sysmain na srpskom

**Sysmain** je planer zadataka StroopwafelOS-a
(`kernel/sysmain.asm`). Od `_start` nadalje on je vlasnik procesora:
komandna linija, mrežni i monitor zadatak i zadatak mirovanja su svi
Sysmain zadaci, a i 5Desk radi kao jedan. Stanje se vidi komandom
`tasks`.

U pitanju je preemptivni planer sa prioritetima i kružnim
raspoređivanjem: svaki zadatak je kontrolni blok (TCB) sa sopstvenim
stekom u `.bss` memoriji, a prebacivanje je `pusha`, čuvanje ESP-a u
TCB, izbor sledećeg spremnog zadatka, učitavanje njegovog ESP-a,
`popa`, `iret`. Tajmer (PIT, 100 Hz, `kernel/interrupts.asm`)
preuzima procesor zadatku koji ga sam ne prepušta, a dobrovoljno
prepuštanje je softverski prekid (`int 0x80`). Tik je 10 ms zidnog
vremena, pa `sysmain_sleep(100)` znači jednu sekundu. Zadatak koji
je upravo prepustio procesor preskače se osim ako je jedini
spreman — bez tog pravila komandna linija, koja nikada ne spava i
ima prioritet 5, bila bi birana pri svakom prepuštanju, a monitor
i mreža nikada ne bi dobili procesor. Prvi test u QEMU-u je to i
dokazao (Monitor cycles: 0, Net cycles: 0).

Zadatak može da odloži preempciju kritičnom sekcijom
(`sysmain_enter_crit` / `sysmain_leave_crit`); tajmer proverava
zastavicu tekućeg zadatka pre prebacivanja. Zadaci su `idle` (0),
`monitor` (2), `net` (3), `cli` (5) i `gui` (6). Komanda `tasks`
prikazuje tabelu zadataka, broj tikova (100 Hz) i brojače ciklusa
monitora i mreže.
