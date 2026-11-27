; crt0.S — entry point for a StroopwafelOS .exc app.
; Ulazna tačka za .exc aplikaciju.
;
; The kernel loader (kernel/exc.asm) jumps here with:
;   EBX = pointer to the exc API table
;   ESP = the app's stack, whose return address is the kernel's
;         exc_return stub — so returning from _start returns to the
;         shell. There is no other way out; the app never returns to
;         a caller of its own.
;
; _start stores the API table, zeroes .bss, runs the global
; constructors in .init_array, calls main(), and returns.

[BITS 32]

global _start
global exc_api
extern __exc_init
extern main
extern __bss_start
extern __bss_end

section .text

_start:
    ; Zero .bss first (the flat binary has no .bss content). The API
    ; table pointer goes in only after that: exc_api itself lives in
    ; .bss, and zeroing it after storing EBX would wipe the pointer
    ; (that bug made the first .exc test hang with a blank screen).
    mov edi, __bss_start
    mov ecx, __bss_end
    sub ecx, edi
    jz .bss_done
    xor eax, eax
    rep stosb
.bss_done:
    mov [exc_api], ebx

    ; Run global constructors (C++ static objects).
    call __exc_init

    ; Run the app. main() returns an int, ignored here.
    call main

    ; Return to the kernel's exc_return stub (on the app stack).
    ret

section .bss
exc_api resd 1

; No executable stack is required.
section .note.GNU-stack noalloc noexec nowrite progbits
