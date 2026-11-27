; Sysmain — planer zadataka za StroopwafelOS
; Sysmain — the StroopwafelOS task scheduler.
;
; What it is: a cooperative, priority-aware round-robin scheduler for the
; 32-bit kernel. Each task is a Task Control Block (TCB) plus its own
; stack in .bss. There are no processes and no memory protection — a
; "task" here is a stack plus a saved register set, not an address space.
;
; What it is not: preemptive multitasking. There is no IDT/PIT driver in
; this kernel, so nothing forcibly takes the CPU away from a task. A task
; runs until it yields, sleeps, or exits. The scheduler is built so a
; timer tick can become preemptive later: sysmain_tick() is the one
; place a PIT interrupt handler would call, and sleep already uses it.
;
; How a switch works: sysmain_yield() does pusha, stores ESP in the
; current TCB, picks the next ready task, loads its ESP, does popa and
; ret. The return address on the new stack is where that task last
; yielded (or its entry point, for a first run — see sysmain_spawn).
; POPA skips the saved ESP slot, so the switched ESP survives popa.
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

; TCB layout (32 bytes)
TCB_ESP equ 0
TCB_ENTRY equ 4
TCB_STATE equ 8
TCB_PRIO equ 12
TCB_WAKE equ 16
TCB_NAME equ 20
TCB_STACK equ 24
TCB_STACK_SIZE equ 28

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
task_table resb SYSMAIN_MAX_TASKS * 32
task_stack_pool resb SYSMAIN_STACK_POOL
task_stack_next resd 1
gui_stack resb SYSMAIN_GUI_STACK

section .text

; --- sysmain_init ------------------------------------------------------------
; Zero the table, the tick counter and the stack bump allocator.
sysmain_init:
    pusha
    mov edi, task_table
    mov ecx, SYSMAIN_MAX_TASKS * 32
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
    imul eax, 32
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
    imul eax, 32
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
    ; EDI = entry, ECX = priority. Fill the TCB.
    mov dword [eax + TCB_ENTRY], edi
    mov dword [eax + TCB_STATE], TASK_READY
    mov dword [eax + TCB_PRIO], ecx
    mov dword [eax + TCB_WAKE], 0
    mov dword [eax + TCB_NAME], esi
    mov dword [eax + TCB_STACK_SIZE], ebx
    ; Stack: reuse the slot's old stack when it has one, else bump-allocate.
    cmp dword [eax + TCB_STACK], 0
    jne .stack_ready
    mov esi, [task_stack_next]
    mov [eax + TCB_STACK], esi
    add esi, ebx
    mov [task_stack_next], esi
.stack_ready:
    ; Build the initial stack frame (see the header comment):
    ; top -> EDI, ESI, EBP, ESP, EBX, EDX, ECX, EAX, entry, sysmain_exit.
    mov esp, [eax + TCB_STACK]
    add esp, ebx                    ; ESP = stack top
    push sysmain_exit               ; return address for the entry point
    push edi                        ; EIP for the first switch (popa + ret)
    push 0                          ; EAX
    push 0                          ; ECX
    push 0                          ; EDX
    push 0                          ; EBX
    push 0                          ; ESP (discarded by popa)
    push 0                          ; EBP
    push 0                          ; ESI
    push 0                          ; EDI
    mov [eax + TCB_ESP], esp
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
    imul eax, 32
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
    imul eax, 32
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
    imul eax, 32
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
; Only a RUNNING task goes back to READY; a task that set itself
; SLEEPING or DEAD before yielding stays that way.
sysmain_yield:
    pusha
    inc dword [sysmain_ticks]
    mov eax, [sysmain_current]
    cmp eax, 0
    jl .pick
    imul eax, 32
    add eax, task_table
    cmp dword [eax + TCB_STATE], TASK_RUNNING
    jne .save_esp
    mov dword [eax + TCB_STATE], TASK_READY
.save_esp:
    mov [eax + TCB_ESP], esp
.pick:
    call sysmain_pick_next
    cmp eax, -1
    je .no_task                     ; idle is always ready; unreachable
    mov [sysmain_current], eax
    imul eax, 32
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_RUNNING
    mov esp, [eax + TCB_ESP]
    popa
    ret
.no_task:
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
    imul eax, 32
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
    imul eax, 32
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_DEAD
    call sysmain_yield
.hang:
    jmp .hang

; --- sysmain_run -------------------------------------------------------------
; Start scheduling. The boot context is abandoned: switch straight into
; the first picked task. Never returns.
sysmain_run:
    call sysmain_pick_next
    cmp eax, -1
    je .hang
    mov [sysmain_current], eax
    imul eax, 32
    add eax, task_table
    mov dword [eax + TCB_STATE], TASK_RUNNING
    mov esp, [eax + TCB_ESP]
    popa
    ret
.hang:
    jmp .hang

; --- sysmain_task_state ------------------------------------------------------
; EAX = task id. Returns its state in EAX, or -1 for a bad id.
sysmain_task_state:
    cmp eax, 0
    jl .bad
    cmp eax, SYSMAIN_MAX_TASKS
    jge .bad
    imul eax, 32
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
    imul eax, 32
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
    imul eax, 32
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
