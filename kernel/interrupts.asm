; interrupts.asm — prekidi za StroopwafelOS.
; Interrupts for StroopwafelOS (32-bit).
;
; This is the piece that makes the kernel a real OS kernel instead of
; a cooperative loop: a real IDT, a remapped 8259 PIC, and a PIT
; timer ticking at 100 Hz. The timer interrupt (IRQ0, vector 0x20)
; is what makes Sysmain preemptive — it takes the CPU away from a
; task that never yields. Before this file, a task that never yielded
; starved everything; the scheduler's own header said so.
;
; What it sets up (interrupts_init, called once from _start):
;   - IDT with 256 entries (interrupt gates, selector 0x08).
;     Vectors 0x00-0x1F (CPU exceptions) point at exception_handler
;     (prints a message and halts — there is no recovery yet).
;     Vector 0x20 (IRQ0, the PIT) points at irq0_handler.
;     Vector 0x80 is the software yield: sysmain_yield() is just
;     `int 0x80`, and the CPU builds the interrupt frame for it.
;     Every other vector points at a default handler that sends EOI
;     and returns (master IRQs EOI the master PIC, slave IRQs EOI
;     both). Nothing else is unmasked, so those never fire.
;   - PIC remapped so IRQ0-15 land on vectors 0x20-0x2F instead of
;     colliding with the CPU exceptions (0x00-0x1F). Only IRQ0 is
;     unmasked; the keyboard stays polled (kernel/main.asm and the
;     5Desk driver read port 0x60 directly), so IRQ1 stays masked.
;   - PIT channel 0, mode 3 (square wave), divisor 11932, i.e.
;     1193182 / 11932 = 100 Hz. One tick = 10 ms.
;
; What it does not do: it never enables interrupts itself (no sti).
; The first task's interrupt frame carries EFLAGS with IF set, so
; interrupts turn on atomically when Sysmain switches into the first
; task. Enabling them earlier would let the timer fire while the
; scheduler is still being set up.
;
; The IRQ0 handler: pusha, EOI, tick++, then sysmain_switch (mode 1,
; preempt — it respects the current task's crit flag). If the switch
; happens it never comes back here (it irets into the next task);
; if it does not switch it returns and this handler pops and irets.
; The yield handler (int 0x80) is the same shape with mode 0
; (always switch — a voluntary yield ignores crit).
;
; Replaces the old kernel/interrupts.asm, which was 64-bit code
; ([BITS 64], iretq, r8-r15, calls to vga_print/kernel_panic that do
; not exist in this 32-bit kernel) and was never linked.

[BITS 32]

global interrupts_init

extern sysmain_switch
extern sysmain_ticks
extern print_string
extern newline

; PIT: 1193182 Hz base clock, 100 Hz tick.
PIT_HZ equ 1193182
PIT_DIVISOR equ 11932          ; 1193182 / 11932 = 100.00 Hz

section .bss
idt_entries resb 256 * 8

section .data
idt_ptr:
    dw 256 * 8 - 1
    dd idt_entries

section .text

; --- interrupts_init -------------------------------------------------------
; Build the IDT, remap the PIC, program the PIT. Preserves registers.
; Does not enable interrupts (see the header comment).
interrupts_init:
    pusha
    ; Fill all 256 entries with the default master-IRQ handler.
    xor eax, eax
.fill_loop:
    cmp eax, 256
    jge .fill_done
    mov edx, irq_default_master
    call idt_set_entry
    inc eax
    jmp .fill_loop
.fill_done:
    ; CPU exceptions (0x00-0x1F) -> the exception handler.
    xor eax, eax
.exc_loop:
    cmp eax, 0x20
    jge .exc_done
    mov edx, exception_handler
    call idt_set_entry
    inc eax
    jmp .exc_loop
.exc_done:
    ; IRQ0 (the timer) -> irq0_handler.
    mov eax, 0x20
    mov edx, irq0_handler
    call idt_set_entry
    ; Slave IRQs (0x28-0x2F) -> the slave default handler (EOI both).
    mov eax, 0x28
.slave_loop:
    cmp eax, 0x30
    jge .slave_done
    mov edx, irq_default_slave
    call idt_set_entry
    inc eax
    jmp .slave_loop
.slave_done:
    ; The software yield (int 0x80) -> yield_handler.
    mov eax, 0x80
    mov edx, yield_handler
    call idt_set_entry
    ; Load the IDT.
    lidt [idt_ptr]
    ; Remap the PIC and program the PIT.
    call pic_init
    call pit_init
    popa
    ret

; --- idt_set_entry ---------------------------------------------------------
; EAX = vector, EDX = handler address. Fills one 8-byte IDT entry
; (interrupt gate, selector 0x08, present, DPL 0).
idt_set_entry:
    push ebx
    mov ebx, eax
    shl ebx, 3
    add ebx, idt_entries
    mov [ebx], dx               ; offset low
    shr edx, 16
    mov [ebx + 6], dx           ; offset high
    mov word [ebx + 2], 0x08    ; code selector
    mov byte [ebx + 4], 0       ; reserved
    mov byte [ebx + 5], 0x8E    ; present, DPL 0, 32-bit interrupt gate
    pop ebx
    ret

; --- pic_init --------------------------------------------------------------
; Remap the 8259 PICs: master IRQ0-7 -> vectors 0x20-0x27, slave
; IRQ8-15 -> vectors 0x28-0x2F. Mask everything except IRQ0 (timer).
; The keyboard stays polled, so IRQ1 stays masked.
pic_init:
    push eax
    ; Master: ICW1 (init + ICW4), ICW2 (vector base), ICW3 (slave on
    ; IRQ2), ICW4 (8086 mode).
    mov al, 0x11
    out 0x20, al
    call io_wait
    mov al, 0x20
    out 0x21, al
    call io_wait
    mov al, 0x04
    out 0x21, al
    call io_wait
    mov al, 0x01
    out 0x21, al
    call io_wait
    ; Slave: same, vector base 0x28, slave ID 2.
    mov al, 0x11
    out 0xA0, al
    call io_wait
    mov al, 0x28
    out 0xA1, al
    call io_wait
    mov al, 0x02
    out 0xA1, al
    call io_wait
    mov al, 0x01
    out 0xA1, al
    call io_wait
    ; Masks: master 0xFE (only IRQ0 unmasked), slave 0xFF (all masked).
    mov al, 0xFE
    out 0x21, al
    call io_wait
    mov al, 0xFF
    out 0xA1, al
    call io_wait
    pop eax
    ret

; --- pit_init --------------------------------------------------------------
; PIT channel 0, mode 3 (square wave), divisor 11932 -> 100 Hz.
pit_init:
    push eax
    mov al, 0x36                ; channel 0, lobyte/hibyte, mode 3
    out 0x43, al
    call io_wait
    mov al, PIT_DIVISOR & 0xFF  ; divisor low
    out 0x40, al
    call io_wait
    mov al, PIT_DIVISOR >> 8    ; divisor high
    out 0x40, al
    call io_wait
    pop eax
    ret

; --- io_wait ---------------------------------------------------------------
; A tiny I/O delay (writing to the unused port 0x80). The PIC and
; PIT need a beat between command writes.
io_wait:
    push eax
    mov al, 0
    out 0x80, al
    pop eax
    ret

; --- irq0_handler ----------------------------------------------------------
; Vector 0x20, IRQ0 (PIT). The CPU already pushed EFLAGS/CS/EIP;
; pusha completes the frame. EOI, tick++, then the preemptive
; switch. If the switch happens this never returns (it irets into
; the next task); if it does not (crit set, or nothing else ready)
; it returns here and we pop and iret into the interrupted task.
; No pushes happen between pusha and the call, so sysmain_switch
; finds the pusha registers at ESP+4 (past its return address).
irq0_handler:
    pusha
    mov al, 0x20
    out 0x20, al                ; EOI to the master PIC
    inc dword [sysmain_ticks]    ; the scheduler's tick (100 Hz wall time)
    mov eax, 1                  ; mode 1 = preempt (respects crit)
    call sysmain_switch
    popa
    iret

; --- yield_handler ---------------------------------------------------------
; Vector 0x80, the software yield. sysmain_yield() is `int 0x80`;
; the CPU built the interrupt frame (EIP = the instruction after
; the int), so the switch resumes the task right after its int.
; Mode 0 = always switch: a voluntary yield ignores crit.
yield_handler:
    pusha
    xor eax, eax                ; mode 0 = yield (always switch)
    call sysmain_switch
    popa
    iret

; --- irq_default_master ----------------------------------------------------
; An IRQ on the master PIC that has no handler (vectors 0x21-0x27
; and 0x30-0xFF). Acknowledge it and return. Never fires in
; practice — only IRQ0 is unmasked.
irq_default_master:
    pusha
    mov al, 0x20
    out 0x20, al
    popa
    iret

; --- irq_default_slave -----------------------------------------------------
; An IRQ on the slave PIC (vectors 0x28-0x2F). EOI both PICs.
; Never fires in practice — the slave is fully masked.
irq_default_slave:
    pusha
    mov al, 0x20
    out 0xA0, al
    out 0x20, al
    popa
    iret

; --- exception_handler -----------------------------------------------------
; A CPU exception (vectors 0x00-0x1F): divide error, page fault,
; general protection, and the rest. There is no recovery yet, so
; print a message and halt. The error code some exceptions push
; does not matter — this never returns.
exception_handler:
    cli
    mov esi, exc_msg
    call print_string
    call newline
.hang:
    hlt
    jmp .hang

section .rodata
exc_msg db 'CPU exception - halting.', 0

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
