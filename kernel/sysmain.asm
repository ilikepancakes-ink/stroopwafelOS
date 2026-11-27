; Sysmain — planer zadataka za StroopwafelOS
; Sysmain — the StroopwafelOS task scheduler.
;
; What it is: a preemptive, priority-aware round-robin scheduler
; for the 32-bit kernel. Each task is a Task Control Block (TCB)
; plus its own stack in .bss. There are no processes and no memory
; protection — a "task" here is a stack plus a saved register set,
; not an address space.
;
; Preemption comes from the PIT (kernel/interrupts.asm): IRQ0 fires
; at 100 Hz, and its handler calls sysmain_switch, which takes the
; CPU away from a task that never yields. A voluntary yield is a
; software interrupt — sysmain_yield() is just `int 0x80`, and the
; CPU builds the interrupt frame for it. Both paths resume the same
; way: popa, then iret. Every task stack therefore holds an
; interrupt frame (EIP, CS, EFLAGS) below the pusha registers, and
; the first run of a task is an iret into its entry point (with
; sysmain_exit as the return address, so a returned entry exits).
;
; sysmain_ticks is the PIT tick count (100 Hz wall time), incremented
; by the IRQ0 handler — not a switch count. Sleep is in real time:
; sleep(100) is one second.
;
; Critical sections: a task can defer preemption by setting its
; TCB's crit flag (sysmain_enter_crit / sysmain_leave_crit). The
; timer handler checks the current task's flag and skips the switch
; while it is set. The flag is per-task and travels with it, so a
; task that yields inside a critical section is still protected
; when it resumes. The filesystem uses this around its table and
; heap updates. Never sleep, wait for a key, or yield for a long
; time inside a critical section — the flag only defers the timer,
; it does not block the task itself.
;
; How a switch works: sysmain_switch (called from an interrupt
; handler, after pusha, with EAX = mode) saves the pusha-register
; pointer into the current TCB, picks the next ready task, loads
; its ESP, does popa and iret. POPA skips the saved ESP slot, so
; the switched ESP survives popa. The handler called the switch,
; so the pusha registers sit at ESP+4 (past its return address).
; A switch that happens never returns to the handler; a switch
; that does not happen (crit set, or nothing else ready) returns
; and the handler pops and irets into the interrupted task.
;
; Tasks Sysmain runs:
;   idle    prio 0 — always ready, yields forever (the scheduler never
;                    has nothing to run).
;   monitor prio 2 — counts cycles, sleeps 200 ticks between them.
;   net     prio 3 — initialises the network stack once, then sleeps
;                    100 ticks between maintenance passes.
;   cli     prio 5 — the shell command loop (kernel/main.asm).
;   gui     prio 6 — 5Desk, spawned on demand by `GUI`/`setupGUI`
;                    (kernel/main.asm); the CLI task waits for it to
;                    exit and then returns to the prompt.
;
; Calling convention for the C side: sysmain_yield() is a normal
; function (all registers preserved), so 5Desk calls it when it has no
; key to handle.

[BITS 32]

global sysmain_init
global sysmain_spawn
global sysmain_yield
global sysmain_switch
global sysmain_enter_crit
global sysmain_leave_crit
global sysmain_sleep
global sysmain_exit
global sysmain_run
global sysmain_task_state
global sysmain_list
global sysmain_idle_task
global sysmain_net_task
global sysmain_monitor_task
global sysmain_ticks
global monitor_cycles
global net_cycles
global task_idle_name
global task_monitor_name
global task_net_name

extern network_init
extern print_string
extern newline
extern print_number

; --- constants ---------------------------------------------------------------
SYSMAIN_MAX_TASKS equ 8
SYSMAIN_STACK_POOL equ 8 * 4096     ; 4 KiB per task, plus the GUI's 8 KiB
SYSMAIN_GUI_STACK equ 8192

; TCB layout (36 bytes)
TCB_ESP equ 0
TCB_ENTRY equ 4
TCB_STATE equ 8
TCB_PRIO equ 12
TCB_WAKE equ 16
TCB_NAME equ 20
TCB_STACK equ 24
TCB_STACK_SIZE equ 28
TCB_CRIT equ 32                  ; 1 = preemption deferred for this task
TCB_SIZE equ 36

; Task states
TASK_FREE equ 0
TASK_READY equ 1
TASK_RUNNING equ 2
TASK_SLEEPING equ 3
TASK_DEAD equ 4

; --- scheduler state ---------------------------------------------------------
section .bss
sysmain_ticks resd 1
sysmain_current resd 1
sysmain_spawn_result resd 1
sysmain_state_result resd 1
sysmain_caller_esp resd 1
monitor_cycles resd 1
net_cycles resd 1
task_table resb SYSMAIN_MAX_TASKS * TCB_SIZE
task_stack_pool resb SYSMAIN_STACK_POOL
task_stack_next resd 1
gui_stack resb SYSMAIN_GUI_STACK

section .text

; --- sysmain_init ------------------------------------------------------------
; Zero the table, the tick counter and the stack bump allocator.
sysmain_init:
    pusha
    mov edi, task_table
    mov ecx, SYSMAIN_MAX_TASKS * TCB_SIZE
    xor eax, eax
    rep stosb
    mov dword [sysmain_ticks], 0
    mov dword [sysmain_current], -1
    mov dword [monitor_cycles], 0
    mov dword [net_cycles], 0
    mov dword [task_stack_next], task_stack_pool
    popa
    ret

; --- sysmain_spawn -----------------------------------------------------------
; ESI = name pointer, EDI = entry point, ECX = priority, EDX = stack size.
; Returns the task id in EAX, or -1 when no slot is free.
; A dead slot whose entry matches is reused first, so a repeatedly
; spawned task (the GUI) reuses its stack instead of leaking one per run.
sysmain_spawn:
    pusha
    mov [sysmain_caller_esp], esp   ; ESP points at the pusha frame
    mov ebx, edx                    ; EBX = requested stack size
    ; Pass 1: a dead slot with the same entry point.
    xor edx, edx                    ; EDX = slot index
.find_dead:
    cmp edx, SYSMAIN_MAX_TASKS
    jge .find_free
    mov eax, edx
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_DEAD
    jne .next_dead
    cmp dword [eax + TCB_ENTRY], edi
    je .found
.next_dead:
    inc edx
    jmp .find_dead
    ; Pass 2: any free slot.
.find_free:
    xor edx, edx
.find_free_loop:
    cmp edx, SYSMAIN_MAX_TASKS
    jge .no_slot
    mov eax, edx
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_FREE
    je .found
    inc edx
    jmp .find_free_loop
.no_slot:
    mov dword [sysmain_spawn_result], -1
    popa
    mov eax, [sysmain_spawn_result]
    ret
.found:
    ; EAX = TCB pointer, EDX = slot index, EBX = stack size, ESI = name,
    ; EDI = entry, ECX = priority. Fill the TCB. STATE is set last,
    ; after the stack is built — the timer handler can pick a READY
    ; task at any moment, and it must never see one with no stack.
    mov dword [eax + TCB_ENTRY], edi
    mov dword [eax + TCB_PRIO], ecx
    mov dword [eax + TCB_WAKE], 0
    mov dword [eax + TCB_NAME], esi
    mov dword [eax + TCB_STACK_SIZE], ebx
    mov dword [eax + TCB_CRIT], 0
    ; Stack: reuse the slot's old stack when it has one, else bump-allocate.
    cmp dword [eax + TCB_STACK], 0
    jne .stack_ready
    mov esi, [task_stack_next]
    mov [eax + TCB_STACK], esi
    add esi, ebx
    mov [task_stack_next], esi
.stack_ready:
    ; Build the initial stack frame. From the top (lowest address):
    ; the pusha registers, then the interrupt frame (EIP, CS,
    ; EFLAGS), then sysmain_exit as the entry point's return address.
    ; The first switch does popa + iret into the entry, and when the
    ; entry returns it lands in sysmain_exit. EFLAGS is 0x202 (IF
    ; set), so interrupts turn on as the first task starts.
    mov esp, [eax + TCB_STACK]
    add esp, ebx                    ; ESP = stack top
    push sysmain_exit               ; return address for the entry point
    push dword 0x202                ; EFLAGS (interrupts enabled)
    push dword 0x08                 ; CS
    push edi                        ; EIP (entry point)
    push 0                          ; EAX
    push 0                          ; ECX
    push 0                          ; EDX
    push 0                          ; EBX
    push 0                          ; ESP (discarded by popa)
    push 0                          ; EBP
    push 0                          ; ESI
    push 0                          ; EDI
    mov [eax + TCB_ESP], esp
    mov dword [eax + TCB_STATE], TASK_READY
    mov [sysmain_spawn_result], edx
    mov esp, [sysmain_caller_esp]   ; back to the caller's stack
    popa
    mov eax, [sysmain_spawn_result]
    ret

; --- sysmain_pick_next -------------------------------------------------------
; Internal: wake sleeping tasks whose time has come, then pick the
; highest-priority ready task, scanning round-robin from after the
; current one. Returns the task id in EAX, or -1 when none is ready.
; Preserves all registers except EAX.
;
; Starvation rule: the task that just yielded is skipped unless it is
; the only ready task. Without this, the highest-priority ready task
; (the CLI, which never sleeps) would be re-picked on every yield and
; the monitor/net tasks would never run at all — that is exactly what
; the first QEMU test showed (Monitor cycles: 0, Net cycles: 0).
sysmain_pick_next:
    push ebx
    push ecx
    push edx
    push esi
    push edi
    ; Wake sleepers.
    xor edx, edx
.wake_loop:
    cmp edx, SYSMAIN_MAX_TASKS
    jge .wake_done
    mov eax, edx
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_SLEEPING
    jne .wake_next
    mov esi, [sysmain_ticks]
    cmp esi, [eax + TCB_WAKE]
    jl .wake_next
    mov dword [eax + TCB_STATE], TASK_READY
.wake_next:
    inc edx
    jmp .wake_loop
.wake_done:
    ; Scan for the best ready task other than the current one.
    ; ESI = best priority, EDI = best id.
    mov esi, -1
    mov edi, -1
    mov ecx, [sysmain_current]
    inc ecx                         ; start after the current task
    xor edx, edx                    ; scanned count
.scan_loop:
    cmp edx, SYSMAIN_MAX_TASKS
    jge .scan_done
    mov eax, ecx
    ; id = ecx mod MAX_TASKS (ecx stays small: current < 8, +8 scans)
    cmp eax, SYSMAIN_MAX_TASKS
    jl .id_ok
    sub eax, SYSMAIN_MAX_TASKS
.id_ok:
    cmp eax, [sysmain_current]
    je .scan_advance_id             ; skip the task that just yielded
    push eax
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_READY
    jne .scan_next
    mov ebx, [eax + TCB_PRIO]
    cmp ebx, esi
    jle .scan_next
    mov esi, ebx
    pop ebx                         ; EBX = id (restore the pushed id)
    mov edi, ebx
    jmp .scan_advance
.scan_next:
    pop eax                         ; discard the pushed id
.scan_advance_id:
    ; The skipped id still counts as a scanned slot.
.scan_advance:
    inc ecx
    cmp ecx, SYSMAIN_MAX_TASKS * 2
    jl .scan_keep
    mov ecx, 0
.scan_keep:
    inc edx
    jmp .scan_loop
.scan_done:
    ; Nothing else is ready: fall back to the current task if it is
    ; still ready (it is the only runnable task left).
    cmp edi, -1
    jne .have_pick
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .have_pick
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_READY
    jne .have_pick
    mov eax, [sysmain_current]
    mov edi, eax
.have_pick:
    mov eax, edi
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; --- sysmain_yield -----------------------------------------------------------
; Give the CPU to the next ready task. Preserves all registers.
; This is a software interrupt: `int 0x80` makes the CPU push the
; interrupt frame (EIP = the instruction after the int), the yield
; handler does pusha and calls sysmain_switch, and the task resumes
; at the ret below when it is picked again. Only a RUNNING task
; goes back to READY; a task that set itself SLEEPING or DEAD
; before yielding stays that way (that is handled in the switch).
sysmain_yield:
    int 0x80
    ret

; --- sysmain_switch --------------------------------------------------------
; Switch to the next ready task. Called from an interrupt handler
; (the timer IRQ0, mode 1, or the yield interrupt 0x80, mode 0)
; after pusha, with EAX = mode. The stack on entry is
; [return address][pusha registers][interrupt frame], so the
; task's ESP is ESP+4. Clobbers registers freely — the task's
; registers live in the pusha frame on its stack, and the resume
; restores them with popa. Runs with interrupts disabled (both
; callers are interrupt gates), so it cannot be re-entered.
;
; If it switches, it never returns: it loads the next task's ESP
; and does popa + iret into it. If it does not switch (preempt
; mode with the current task in a critical section, or nothing
; else ready), it returns and the handler pops and irets into the
; interrupted task.
sysmain_switch:
    lea ebx, [esp + 4]          ; EBX = the task's ESP (pusha regs)
    cmp eax, 1
    jne .save
    ; Preempt mode: defer the switch while the current task holds
    ; a critical section.
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .save
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_CRIT], 0
    jne .ret
.save:
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .pick
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_RUNNING
    jne .save_esp
    mov dword [eax + TCB_STATE], TASK_READY
.save_esp:
    mov [eax + TCB_ESP], ebx
.pick:
    call sysmain_pick_next
    cmp eax, -1
    je .no_pick
    mov [sysmain_current], eax
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_RUNNING
    mov esp, [eax + TCB_ESP]
    popa
    iret
.no_pick:
    ; Nothing else is ready (unreachable — idle is always ready).
    ; Put the current task back to RUNNING and return to the
    ; handler, which pops and irets into it.
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .ret
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_RUNNING
.ret:
    ret

; --- sysmain_enter_crit / sysmain_leave_crit -------------------------------
; Defer / allow preemption for the current task. Sets the TCB's
; crit flag, which the timer handler checks before switching.
; A no-op when the scheduler has not started yet (no RUNNING
; task) — fs_init runs before sysmain_init and calls the FS, which
; uses these. Preserves all registers.
sysmain_enter_crit:
    pusha
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .done
    cmp eax, SYSMAIN_MAX_TASKS
    jge .done
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_RUNNING
    jne .done
    mov dword [eax + TCB_CRIT], 1
.done:
    popa
    ret

sysmain_leave_crit:
    pusha
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .done
    cmp eax, SYSMAIN_MAX_TASKS
    jge .done
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_CRIT], 0
.done:
    popa
    ret

; --- sysmain_sleep -----------------------------------------------------------
; EAX = ticks to sleep. Marks the current task sleeping and yields.
sysmain_sleep:
    push ebx
    mov ebx, [sysmain_ticks]
    add ebx, eax
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .done
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_SLEEPING
    mov [eax + TCB_WAKE], ebx
    pop ebx
    call sysmain_yield
    ret
.done:
    pop ebx
    ret

; --- sysmain_exit ------------------------------------------------------------
; The current task is finished. Mark it dead and never come back.
sysmain_exit:
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .hang
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_DEAD
    call sysmain_yield
.hang:
    jmp .hang

; --- sysmain_run -------------------------------------------------------------
; Start scheduling. The boot context is abandoned: switch straight into
; the first picked task. Never returns. The first task's interrupt
; frame carries EFLAGS with IF set, so interrupts turn on atomically
; as the first task starts (see kernel/interrupts.asm).
sysmain_run:
    call sysmain_pick_next
    cmp eax, -1
    je .hang
    mov [sysmain_current], eax
    imul eax, TCB_SIZE
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_RUNNING
    mov esp, [eax + TCB_ESP]
    popa
    iret
.hang:
    jmp .hang

; --- sysmain_task_state ------------------------------------------------------
; EAX = task id. Returns its state in EAX, or -1 for a bad id.
sysmain_task_state:
    cmp eax, 0
    jl .bad
    cmp eax, SYSMAIN_MAX_TASKS
    jge .bad
    imul eax, TCB_SIZE
    add eax, task_table
    mov eax, [eax + TCB_STATE]
    ret
.bad:
    mov eax, -1
    ret

; --- built-in tasks ----------------------------------------------------------

sysmain_idle_task:
    call sysmain_yield
    jmp sysmain_idle_task

sysmain_net_task:
    call network_init
.loop:
    inc dword [net_cycles]
    mov eax, 100
    call sysmain_sleep
    jmp .loop

sysmain_monitor_task:
.loop:
    inc dword [monitor_cycles]
    mov eax, 200
    call sysmain_sleep
    jmp .loop

; --- sysmain_list ------------------------------------------------------------
; Print the task table: "Sysmain tasks:", one line per live task
; ("  [id] name state prio"), then "Ticks: N" and "Monitor cycles: N".
; Runs in the CLI task; no other task prints.
sysmain_list:
    pusha
    mov esi, sysmain_list_header
    call print_string
    call newline
    xor ebx, ebx                    ; EBX = slot index
.list_loop:
    cmp ebx, SYSMAIN_MAX_TASKS
    jge .list_done
    mov eax, ebx
    imul eax, TCB_SIZE
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_FREE
    je .list_next
    push eax
    push ebx
    mov esi, sysmain_list_prefix
    call print_string
    pop ebx
    mov eax, ebx
    call print_number
    mov esi, sysmain_list_mid
    call print_string
    pop eax
    mov esi, [eax + TCB_NAME]
    call print_string
    mov esi, sysmain_list_mid
    call print_string
    ; State name.
    mov eax, [eax + TCB_STATE]
    cmp eax, TASK_READY
    je .st_ready
    cmp eax, TASK_RUNNING
    je .st_running
    cmp eax, TASK_SLEEPING
    je .st_sleeping
    cmp eax, TASK_DEAD
    je .st_dead
    mov esi, sysmain_state_unknown
    jmp .st_print
.st_ready:
    mov esi, sysmain_state_ready
    jmp .st_print
.st_running:
    mov esi, sysmain_state_running
    jmp .st_print
.st_sleeping:
    mov esi, sysmain_state_sleeping
    jmp .st_print
.st_dead:
    mov esi, sysmain_state_dead
.st_print:
    call print_string
    mov esi, sysmain_list_mid
    call print_string
    ; Priority: reload the TCB (EAX was clobbered by the state check).
    mov eax, ebx
    imul eax, TCB_SIZE
    add eax, task_table
    mov eax, [eax + TCB_PRIO]
    call print_number
    call newline
.list_next:
    inc ebx
    jmp .list_loop
.list_done:
    mov esi, sysmain_list_ticks
    call print_string
    mov eax, [sysmain_ticks]
    call print_number
    call newline
    mov esi, sysmain_list_monitor
    call print_string
    mov eax, [monitor_cycles]
    call print_number
    call newline
    mov esi, sysmain_list_net
    call print_string
    mov eax, [net_cycles]
    call print_number
    call newline
    popa
    ret

; --- strings -----------------------------------------------------------------
sysmain_list_header db 'Sysmain tasks:', 0
sysmain_list_prefix db '  [', 0
sysmain_list_mid db ' ', 0
sysmain_list_ticks db 'Ticks: ', 0
sysmain_list_monitor db 'Monitor cycles: ', 0
sysmain_list_net db 'Net cycles: ', 0
sysmain_state_ready db 'ready', 0
sysmain_state_running db 'running', 0
sysmain_state_sleeping db 'sleeping', 0
sysmain_state_dead db 'dead', 0
sysmain_state_unknown db '?', 0
task_idle_name db 'idle', 0
task_monitor_name db 'monitor', 0
task_net_name db 'net', 0

; Sysmain ne zahteva izvršivi stek.
; Sysmain does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
