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
;   +32 set_cursor    (EAX = x, EBX = y)
;   +36 set_attr      (EAX = attribute byte)
;   +40 read_keycode  () -> EAX (full key event)
;   +44 fs_load       (ESI = name, EDI = buffer, ECX = max)
;                       -> EAX = bytes, -1 missing, -2 too small
;   +48 fs_save       (ESI = name, EDI = data, ECX = length)
;                       -> EAX = 0 ok, -1 failure
;   +52 fs_list       (EDI = buffer, ECX = max) -> EAX = file count
;   +56 fs_delete     (ESI = name) -> EAX = 0 ok, -1 missing

[BITS 32]

global exc_print_string
global exc_print_char
global exc_print_number
global exc_clear_screen
global exc_read_key
global exc_yield
global exc_ticks
global exc_exit
global exc_set_cursor
global exc_set_attr
global exc_read_keycode
global exc_fs_load
global exc_fs_save
global exc_fs_list
global exc_fs_delete
global exc_args
extern exc_api
extern exc_args_ptr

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

exc_set_cursor:
    mov eax, [esp + 4]
    mov ebx, [esp + 8]
    mov edx, [exc_api]
    call [edx + 32]
    ret

exc_set_attr:
    mov eax, [esp + 4]
    mov edx, [exc_api]
    call [edx + 36]
    ret

exc_read_keycode:
    mov edx, [exc_api]
    call [edx + 40]
    ret

exc_fs_load:
    mov esi, [esp + 4]
    mov edi, [esp + 8]
    mov ecx, [esp + 12]
    mov edx, [exc_api]
    call [edx + 44]
    ret

exc_fs_save:
    mov esi, [esp + 4]
    mov edi, [esp + 8]
    mov ecx, [esp + 12]
    mov edx, [exc_api]
    call [edx + 48]
    ret

exc_fs_list:
    mov edi, [esp + 4]
    mov ecx, [esp + 8]
    mov edx, [exc_api]
    call [edx + 52]
    ret

exc_fs_delete:
    mov esi, [esp + 4]
    mov edx, [exc_api]
    call [edx + 56]
    ret

exc_args:
    mov eax, [exc_args_ptr]
    ret

; No executable stack is required.
section .note.GNU-stack noalloc noexec nowrite progbits
