; exc.asm — the .exc app loader and kernel API table.
; Učitavač .exc aplikacija i tabela API poziva jezgra.
;
; A .exc file is a 32-byte header (magic "EXC1", payload size, entry
; offset, stack size, name) plus a flat binary payload linked at
; 0x30000 (see tools/mkexc.py and tools/exc.ld). `open hello.exc`
; finds the app in exc_app_table (kernel/apps_data.asm), copies its
; payload to 0x30000, and jumps to it on a fresh stack at 0x40000.
;
; How the app gets back: exc_run pushes exc_return as the return
; address on the app stack, and the API table's exit entry is
; exc_return too. exc_return restores the CLI task's stack (saved by
; exc_run's pusha) and returns to the `open` handler. The app runs
; inside the CLI task's timeslice: if it calls yield, Sysmain saves
; the app stack pointer in the CLI task's TCB and resumes the app
; later, exactly like any other yield. There is no protection — a
; crashing app crashes the kernel, like everything else here.
;
; API table layout (runtime/api_wrappers.S must match):
;   +0  print_string  (ESI = string)
;   +4  print_char    (AL = char)
;   +8  print_number  (EAX = number)
;   +12 clear_screen  ()
;   +16 read_key      () -> AL (wait_for_key)
;   +20 yield         () (sysmain_yield)
;   +24 ticks         () -> EAX (sysmain tick count)
;   +28 exit          () — never returns

[BITS 32]

global exc_open
global exc_run
global exc_return
global exc_api_table

extern print_string
extern print_char
extern print_number
extern clear_screen
extern newline
extern wait_for_key
extern sysmain_yield
extern sysmain_ticks
extern exc_app_table
extern exc_app_count

EXC_LOAD_ADDR equ 0x30000
EXC_STACK_TOP equ 0x40000
EXC_MAGIC equ 0x31435845        ; "EXC1" little-endian
EXC_HEADER_SIZE equ 32

section .bss
exc_saved_esp resd 1
exc_payload_size resd 1
exc_entry_off resd 1
exc_filename resd 1

section .text

; --- exc_get_ticks -----------------------------------------------------------
; Returns the Sysmain tick count in EAX.
exc_get_ticks:
    mov eax, [sysmain_ticks]
    ret

; --- exc_api_table -----------------------------------------------------------
section .data
exc_api_table:
    dd print_string
    dd print_char
    dd print_number
    dd clear_screen
    dd wait_for_key
    dd sysmain_yield
    dd exc_get_ticks
    dd exc_return

section .text

; --- exc_run ---------------------------------------------------------------
; ESI = pointer to a .exc blob (header + payload). Validates the magic,
; copies the payload to 0x30000, and jumps to its entry point with
; EBX = exc_api_table and the app stack set up to return to exc_return.
exc_run:
    pusha
    mov [exc_saved_esp], esp
    cmp dword [esi], EXC_MAGIC
    jne .bad
    mov eax, [esi + 8]          ; payload_size
    mov [exc_payload_size], eax
    mov eax, [esi + 12]         ; entry_offset
    mov [exc_entry_off], eax
    ; Copy the payload (blob + 32) to the load address.
    lea esi, [esi + EXC_HEADER_SIZE]
    mov edi, EXC_LOAD_ADDR
    mov ecx, [exc_payload_size]
    rep movsb
    ; App stack: return address is exc_return.
    mov esp, EXC_STACK_TOP
    push exc_return
    mov ebx, exc_api_table
    mov eax, EXC_LOAD_ADDR
    add eax, [exc_entry_off]
    jmp eax
.bad:
    mov esi, exc_bad_msg
    call print_string
    call newline
    mov esp, [exc_saved_esp]
    popa
    ret

; --- exc_return ------------------------------------------------------------
; The app is done. Restore the CLI task's stack and return to the
; caller of exc_run (the `open` handler).
exc_return:
    mov esp, [exc_saved_esp]
    popa
    ret

; --- exc_open --------------------------------------------------------------
; ESI = filename (the text after "open "). Finds the app by exact name
; in exc_app_table and runs it; on a miss, lists the available apps.
exc_open:
    pusha
    mov [exc_filename], esi
    mov ecx, [exc_app_count]
    mov edi, exc_app_table
.search:
    test ecx, ecx
    jz .not_found
    mov esi, [exc_filename]
    push ecx
    push edi
    mov ecx, 12
.cmp:
    mov al, [esi]
    cmp al, [edi]
    jne .no_match
    test al, al
    jz .match
    inc esi
    inc edi
    loop .cmp
    jmp .match
.no_match:
    pop edi
    pop ecx
    add edi, 20                 ; next entry: 12 name + 4 ptr + 4 size
    dec ecx
    jmp .search
.match:
    pop edi
    pop ecx
    mov esi, [edi + 12]         ; blob pointer
    call exc_run
    call newline
    jmp .done
.not_found:
    mov esi, exc_notfound_msg
    call print_string
    mov esi, [exc_filename]
    call print_string
    call newline
    mov esi, exc_available_msg
    call print_string
    call newline
    mov ecx, [exc_app_count]
    mov edi, exc_app_table
.list:
    test ecx, ecx
    jz .done
    push ecx
    push edi
    mov esi, exc_list_prefix
    call print_string
    pop edi
    mov esi, edi
    call print_string
    call newline
    pop ecx
    add edi, 20
    dec ecx
    jmp .list
.done:
    popa
    ret

; --- strings -----------------------------------------------------------------
exc_bad_msg db 'Bad .exc file (bad magic).', 0
exc_notfound_msg db 'File not found: ', 0
exc_available_msg db 'Available .exc apps:', 0
exc_list_prefix db '  ', 0

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
