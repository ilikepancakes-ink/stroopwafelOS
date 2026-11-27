# Sysmain — StroopwafelOS Task Scheduler

[Srpski dokument](#sysmain-na-srpskom)

**Sysmain** is the StroopwafelOS task scheduler (`kernel/sysmain.asm`).
It owns the CPU from `_start` onward: the shell, the network and
monitor tasks and the idle task are all Sysmain tasks, and 5Desk runs
as one too. See it live with the `tasks` command.

## What it is

- **Cooperative, priority-aware round-robin.** Each task is a Task
  Control Block (TCB) plus its own stack in `.bss`. A switch is
  `pusha`, store ESP in the TCB, pick the next ready task, load its
  ESP, `popa`, `ret`. The return address on the new stack is where
  that task last yielded — or its entry point, for a first run.
- **Priority with a starvation rule.** The picker takes the
  highest-priority ready task, scanning round-robin from after the
  current one — but the task that just yielded is skipped unless it is
  the only ready task. Without that rule the CLI, which never sleeps
  and is priority 5, would be re-picked on every yield and the
  monitor/net tasks would never run at all. The first QEMU test
  proved it: `Monitor cycles: 0, Net cycles: 0`. After the fix the
  counters climb (see Verified below).
- **Sleep.** `sysmain_sleep(ticks)` marks a task sleeping until a
  tick count. A tick is one scheduler switch, not wall time — the
  CLI's keyboard poll yields constantly, so ticks run fast.
- **Spawn, exit, reuse.** `sysmain_spawn(name, entry, priority,
  stack_size)` returns a task id or -1. A dead slot whose entry
  matches is reused first, so a repeatedly spawned task (the GUI)
  reuses its stack instead of leaking one per run. `sysmain_exit`
  marks the task dead and never returns.
- **No processes, no protection.** A task is a stack plus a saved
  register set, not an address space. Tasks share all memory and can
  corrupt each other, like everything else in this kernel.

## What it is not

- **Not preemptive.** There is no IDT/PIT driver in this kernel, so
  nothing forcibly takes the CPU from a task. A task runs until it
  yields, sleeps, or exits. The scheduler is built so a timer tick
  can become preemptive later: `sysmain_tick` is the one place a PIT
  interrupt handler would call, and sleep already uses the tick
  counter. A task that never yields still starves everyone else —
  that is a property of the design, not a bug to work around silently.

## Tasks

| Task | Prio | Stack | What it does |
| --- | --- | --- | --- |
| `idle` | 0 | 4 KiB | Always ready, yields forever. The scheduler never has nothing to run. |
| `monitor` | 2 | 4 KiB | Counts cycles, sleeps 200 ticks between them. |
| `net` | 3 | 4 KiB | Initialises the network stack once, then sleeps 100 ticks between maintenance passes. |
| `cli` | 5 | 4 KiB | The shell command loop (`kernel/main.asm`). Yields every 2048 keyboard polls while waiting for a key. |
| `gui` | 6 | 8 KiB | 5Desk, spawned on demand by `GUI` / `setupGUI`. The CLI task waits for it to exit, yielding meanwhile, so the monitor and net tasks keep running behind the desktop. |

## The `tasks` command

```
Sysmain tasks:
  [0] idle ready 0
  [1] monitor sleeping 2
  [2] net sleeping 3
  [3] cli running 5
Ticks: 64384
Monitor cycles: 322
Net cycles: 644
```

States are `ready`, `running`, `sleeping`, `dead` (a finished task
keeps its slot until it is reused). `Ticks` is the scheduler switch
count; the two cycle counters show the monitor and net tasks really
ran. Net cycles run about twice monitor cycles, matching the 100 vs
200 tick sleeps.

## How the pieces yield

- The CLI's `wait_for_key` yields every 2048 polls with no key, so
  the desktop and background tasks get CPU while the prompt waits.
- 5Desk's event loop (`gui/fivedesk.c`) calls `sysmain_yield()` when
  it has no key to handle, then paces itself with a short delay.
- `sysmain_yield()` is a normal function with all registers
  preserved, so C code can call it directly.

## Layout of the code

- `kernel/sysmain.asm` — TCBs, stacks, `sysmain_init/spawn/yield/
  sleep/exit/run`, `sysmain_task_state`, `sysmain_list`, and the
  built-in `idle`, `net` and `monitor` tasks.
- `kernel/main.asm` — `_start` initialises Sysmain, spawns the
  built-in tasks and calls `sysmain_run` (never returns); the CLI
  is `cli_task_entry`; `GUI`/`setupGUI` spawn `gui_task_entry`
  (which calls `fivedesk_run`, then `sysmain_exit`) and wait for it
  to die; `tasks` calls `sysmain_list`.
- `Makefile` — `build/sysmain.o` is in `ALL_OBJECTS`, like
  `build/network.o`.
- `kernel.bin` is 31,328 bytes (62 sectors); the bootloader loads
  64, so there are 2 sectors of headroom. Stacks are `.bss`, not in
  the file.

## Verified in QEMU

`make all` builds clean (only the known `ld` RWX warning from the
linker change). Booted in QEMU and checked:

- `tasks` lists all four built-in tasks with states and priorities,
  and the counters climb (Ticks 64384, Monitor 322, Net 644).
- `GUI` opens 5Desk; while it runs, the counters keep climbing
  (Monitor 322 → 528, Net 644 → 1055 across the desktop session),
  proving background tasks run behind the GUI.
- Esc returns to the CLI; `tasks` then shows `[4] gui dead 6`.
- Launching `GUI` twice still leaves a single `[4] gui` task — the
  slot and its 8 KiB stack are reused, not leaked.

## Sysmain na srpskom

**Sysmain** je planer zadataka StroopwafelOS-a
(`kernel/sysmain.asm`). Od `_start` nadalje on je vlasnik procesora:
komandna linija, mrežni i monitor zadatak i zadatak mirovanja su svi
Sysmain zadaci, a i 5Desk radi kao jedan. Stanje se vidi komandom
`tasks`.

U pitanju je kooperativni planer sa prioritetima i kružnim
raspoređivanjem: svaki zadatak je kontrolni blok (TCB) sa sopstvenim
stekom u `.bss` memoriji, a prebacivanje je `pusha`, čuvanje ESP-a u
TCB, izbor sledećeg spremnog zadatka, učitavanje njegovog ESP-a,
`popa`, `ret`. Zadatak koji je upravo prepustio procesor preskače se
osim ako je jedini spreman — bez tog pravila komandna linija, koja
nikada ne spava i ima prioritet 5, bila bi birana pri svakom
prepuštanju, a monitor i mreža nikada ne bi dobili procesor. Prvi
test u QEMU-u je to i dokazao (Monitor cycles: 0, Net cycles: 0).

Sysmain nije preemptivan: u jezgru nema IDT/PIT drajvera, pa ništa
nasilno ne oduzima procesor zadatku. Zadatak radi dok sam ne prepusti
procesor, ne zaspi ili ne završi. To je osobina dizajna, a ne greška.
Zadaci su `idle` (0), `monitor` (2), `net` (3), `cli` (5) i `gui`
(6). Komanda `tasks` prikazuje tabelu zadataka, broj tikova i
brojače ciklusa monitora i mreže.
