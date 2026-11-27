; api_wrappers.S — C-callable wrappers around the kernel API table.
;
; The kernel's functions take arguments in registers (print_string
; wants ESI, print_char wants AL, print_number wants EAX), but C++
; passes arguments on the stack. These wrappers translate: load the
; stack argument into the right register and call through the table
; the loader stored in exc_api (runtime/crt0.S).
;
; API table layout (kernel/exc.asm — keep in sync):
;   +0  print_string  (ESI = string)
;   +4  print_char    (AL = char)
;   +8  print_number  (EAX = number)
;   +12 clear_screen  ()
;   +16 read_key      () -> AL
;   +20 yield         ()
;   +24 ticks         () -> EAX
;   +28 exit          () — never returns

[BITS 32]

global exc_print_string
global exc_print_char
global exc_print_number
global exc_clear_screen
global exc_read_key
global exc_yield
global exc_ticks
global exc_exit
extern exc_api

section .text

exc_print_string:
    mov eax, [esp + 4]
    mov esi, eax
    mov edx, [exc_api]
    call [edx + 0]
    ret

exc_print_char:
    mov al, [esp + 4]
    mov edx, [exc_api]
    call [edx + 4]
    ret

exc_print_number:
    mov eax, [esp + 4]
    mov edx, [exc_api]
    call [edx + 8]
    ret

exc_clear_screen:
    mov edx, [exc_api]
    call [edx + 12]
    ret

exc_read_key:
    mov edx, [exc_api]
    call [edx + 16]
    ret

exc_yield:
    mov edx, [exc_api]
    call [edx + 20]
    ret

exc_ticks:
    mov edx, [exc_api]
    call [edx + 24]
    ret

exc_exit:
    mov edx, [exc_api]
    jmp [edx + 28]

; No executable stack is required.
section .note.GNU-stack noalloc noexec nowrite progbits
