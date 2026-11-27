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
;   +32 set_cursor    (EAX = x, EBX = y)
;   +36 set_attr      (EAX = attribute byte)
;   +40 read_keycode  () -> EAX (full key event, see main.asm)
;   +44 fs_load       (ESI = name, EDI = buffer, ECX = max)
;                       -> EAX = bytes, -1 missing, -2 too small
;   +48 fs_save       (ESI = name, EDI = data, ECX = length)
;                       -> EAX = 0 ok, -1 failure
;   +52 fs_list       (EDI = buffer, ECX = max) -> EAX = file count
;   +56 fs_delete     (ESI = name) -> EAX = 0 ok, -1 missing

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
extern set_cursor
extern set_text_attr
extern wait_for_keycode
extern fs_load
extern fs_save
extern fs_list
extern fs_delete
extern sysmain_yield
extern sysmain_ticks
extern exc_app_table
extern exc_app_count

EXC_LOAD_ADDR equ 0x30000
EXC_STACK_TOP equ 0x50000
EXC_MAGIC equ 0x31435845        ; "EXC1" little-endian
EXC_HEADER_SIZE equ 32

section .bss
exc_saved_esp resd 1
exc_payload_size resd 1
exc_entry_off resd 1
exc_filename resd 1
exc_args_ptr resd 1
exc_cmd_buf resb 256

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
    dd set_cursor
    dd set_text_attr
    dd wait_for_keycode
    dd fs_load
    dd fs_save
    dd fs_list
    dd fs_delete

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
    ; App stack: return address is exc_return. EBX = the API table,
    ; ESI = the argument string ("" if none) — crt0.S stores both.
    mov esp, EXC_STACK_TOP
    push exc_return
    mov ebx, exc_api_table
    mov esi, [exc_args_ptr]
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
; ESI = the text after "open " — "app.exc" or "app.exc args...".
; Splits the app name from the arguments, finds the app by exact
; name in exc_app_table and runs it; on a miss, lists the available
; apps. The argument string is passed to the app in ESI (see
; exc_run); the app reads it with exc_args().
exc_open:
    pusha
    ; Copy the command line into exc_cmd_buf (max 255 chars).
    mov edi, exc_cmd_buf
    mov ecx, 255
.copy:
    lodsb
    test al, al
    jz .copied
    stosb
    loop .copy
.copied:
    mov byte [edi], 0
    ; Split at the first space: the app name ends there, the rest
    ; (after skipping extra spaces) is the argument string.
    mov edi, exc_cmd_buf
    mov esi, exc_cmd_buf
.split:
    cmp byte [esi], 0
    je .no_args
    cmp byte [esi], ' '
    je .found_space
    inc esi
    jmp .split
.found_space:
    mov byte [esi], 0
    inc esi
.skip_spaces:
    cmp byte [esi], ' '
    jne .have_args
    inc esi
    jmp .skip_spaces
.have_args:
    mov [exc_args_ptr], esi
    jmp .search_setup
.no_args:
    mov dword [exc_args_ptr], exc_empty_args
.search_setup:
    mov [exc_filename], edi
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
exc_empty_args db 0

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
