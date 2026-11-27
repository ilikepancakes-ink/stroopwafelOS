; StroopwafelOS main entry point
; Ovo je ulaz jezgra u 32-bitnom zaštićenom režimu.
; This is the kernel entry point in 32-bit protected mode.
; Obezbeđuje inicijalizaciju, VGA tekstualni prikaz i komandnu petlju.
; It provides initialization, VGA text output, and the command loop.
global _start
extern fivedesk_run
extern network_init
extern network_command
extern sysmain_init
extern sysmain_spawn
extern sysmain_yield
extern sysmain_run
extern sysmain_task_state
extern sysmain_exit
extern sysmain_list
extern sysmain_idle_task
extern exc_open

extern sysmain_net_task
extern sysmain_monitor_task
extern task_idle_name
extern task_monitor_name
extern task_net_name
extern fs_init
extern fs_load
extern fs_save
extern fs_list
extern fs_delete
extern fs_size
extern heap_init
extern heap_free_bytes
extern interrupts_init
extern sysmain_ticks

; Global symbols for network module
global input_buffer
global strcmp
global print_string
global newline
global print_char
global print_number
global clear_screen
global wait_for_key
global set_cursor
global set_text_attr
global wait_for_keycode

; Constants
VGA_MEMORY equ 0xB8000
VGA_WIDTH equ 80
VGA_HEIGHT equ 25
VGA_COLOR equ 0x0F  ; White on black (default text_attr)

_start:
    ; Kernel entry point. Sysmain owns the CPU from here: the shell,
    ; the network and monitor tasks and the idle task are all tasks,
    ; and sysmain_run never returns (see kernel/sysmain.asm).
    call clear_screen

    ; Initialize the kernel heap (the filesystem allocates from
    ; it), then the real filesystem (seeds welcome.txt, readme.txt).
    call heap_init
    call fs_init

    ; Initialize interrupts (IDT, PIC, PIT) before the scheduler
    ; starts. Interrupts stay disabled until the first task's
    ; interrupt frame enables them (see kernel/interrupts.asm).
    call interrupts_init

    ; Initialize the scheduler and spawn the built-in tasks.
    call sysmain_init
    mov esi, task_idle_name
    mov edi, sysmain_idle_task
    mov ecx, 0                  ; priority 0
    mov edx, 4096
    call sysmain_spawn
    mov esi, task_monitor_name
    mov edi, sysmain_monitor_task
    mov ecx, 2
    mov edx, 4096
    call sysmain_spawn
    mov esi, task_net_name
    mov edi, sysmain_net_task
    mov ecx, 3
    mov edx, 4096
    call sysmain_spawn
    mov esi, task_cli_name
    mov edi, cli_task_entry
    mov ecx, 5
    mov edx, 4096
    call sysmain_spawn

    ; Start scheduling (never returns)
    call sysmain_run
    jmp $                       ; unreachable safety net

; The CLI as a Sysmain task: print the banner, then the command loop.
cli_task_entry:
    mov esi, welcome_msg
    call print_string
    call newline
    call newline
    mov esi, debug_msg
    call print_string
    call newline
    jmp command_loop

debug_msg db 'Reached command loop initialization', 0

; Clear the entire screen
clear_screen:
    mov edi, VGA_MEMORY
    mov eax, 0x0F200F20  ; Two spaces with white on black
    mov ecx, (VGA_WIDTH * VGA_HEIGHT) / 2
    rep stosd

    ; Reset cursor position and the text attribute.
    mov dword [cursor_x], 0
    mov dword [cursor_y], 0
    mov byte [text_attr], VGA_COLOR
    call update_hw_cursor
    ret

; Print a null-terminated string
; ESI = pointer to string
print_string:
    pusha
.loop:
    lodsb                ; Load byte from [ESI] into AL
    test al, al          ; Check if null terminator
    jz .done
    call print_char
    jmp .loop
.done:
    popa
    ret

; Print a single character
; AL = character to print
print_char:
    pusha

    ; Check for newline
    cmp al, 10
    je .newline

    ; Calculate VGA memory position
    mov ebx, [cursor_y]
    imul ebx, VGA_WIDTH
    add ebx, [cursor_x]
    shl ebx, 1           ; Multiply by 2 (char + attribute)
    add ebx, VGA_MEMORY

    ; Write character and attribute (the current text_attr, so a
    ; full-screen app can draw inverse-video bars).
    mov [ebx], al
    mov ah, [text_attr]
    mov [ebx + 1], ah

    ; Advance cursor
    inc dword [cursor_x]
    cmp dword [cursor_x], VGA_WIDTH
    jl .done

.newline:
    mov dword [cursor_x], 0
    inc dword [cursor_y]

    ; Check if we need to scroll
    cmp dword [cursor_y], VGA_HEIGHT
    jl .done
    call scroll_screen
    dec dword [cursor_y]

.done:
    popa
    ret

; Move to next line
newline:
    mov dword [cursor_x], 0
    inc dword [cursor_y]

    ; Check if we need to scroll
    cmp dword [cursor_y], VGA_HEIGHT
    jl .done
    call scroll_screen
    dec dword [cursor_y]
.done:
    ret

; Scroll screen up by one line
scroll_screen:
    pusha

    ; Move all lines up
    mov esi, VGA_MEMORY + (VGA_WIDTH * 2)  ; Source: line 1
    mov edi, VGA_MEMORY                    ; Dest: line 0
    mov ecx, VGA_WIDTH * (VGA_HEIGHT - 1)  ; Copy all but last line
    rep movsw

    ; Clear last line
    mov edi, VGA_MEMORY + (VGA_WIDTH * (VGA_HEIGHT - 1) * 2)
    mov eax, 0x0F200F20  ; Two spaces
    mov ecx, VGA_WIDTH / 2
    rep stosd

    popa
    ret

; --- Screen positioning for full-screen apps ------------------------------
; The shell never needed these (it just prints and scrolls), but a
; text editor does: it places the cursor and draws inverse-video
; bars. The hardware cursor is programmed too, so the blinking
; cursor follows the editor instead of staying at the top-left
; where the BIOS left it.

; Update the hardware (CRT) cursor from cursor_x/cursor_y.
; Preserves all registers.
update_hw_cursor:
    pusha
    mov eax, [cursor_y]
    imul eax, VGA_WIDTH
    add eax, [cursor_x]
    mov ebx, eax
    mov dx, 0x3D4
    mov al, 0x0F                ; cursor location, low byte
    out dx, al
    mov dx, 0x3D5
    mov al, bl
    out dx, al
    mov dx, 0x3D4
    mov al, 0x0E                ; cursor location, high byte
    out dx, al
    mov dx, 0x3D5
    mov al, bh
    out dx, al
    popa
    ret

; Set the cursor position. EAX = x (0-79), EBX = y (0-24).
; Clamps out-of-range values. Preserves all registers.
set_cursor:
    pusha
    cmp eax, VGA_WIDTH - 1
    jle .x_ok
    mov eax, VGA_WIDTH - 1
.x_ok:
    cmp eax, 0
    jge .x_done
    mov eax, 0
.x_done:
    cmp ebx, VGA_HEIGHT - 1
    jle .y_ok
    mov ebx, VGA_HEIGHT - 1
.y_ok:
    cmp ebx, 0
    jge .y_done
    mov ebx, 0
.y_done:
    mov [cursor_x], eax
    mov [cursor_y], ebx
    call update_hw_cursor
    popa
    ret

; Set the attribute byte print_char uses (e.g. 0x07 normal,
; 0x70 black on white for a status bar). EAX = attribute.
; Preserves all registers.
set_text_attr:
    pusha
    mov [text_attr], al
    popa
    ret

; Main command loop
command_loop:
    ; Print prompt
    mov esi, prompt_msg
    call print_string

    ; Clear input buffer
    mov dword [input_pos], 0
    mov edi, input_buffer
    mov ecx, 256
    xor eax, eax
    rep stosb

    ; Read command
    call read_line

    ; Process command
    call process_command

    ; Repeat
    jmp command_loop

; Read a line of input from keyboard
read_line:
    pusha
.loop:
    ; Wait for keyboard input
    call wait_for_key

    ; Check for Enter key
    cmp al, 13
    je .enter

    ; Check for Backspace
    cmp al, 8
    je .backspace

    ; Check if printable character
    cmp al, 32
    jl .loop
    cmp al, 126
    jg .loop

    ; Check buffer space
    mov ebx, [input_pos]
    cmp ebx, 255
    jge .loop

    ; Add to buffer
    mov edi, input_buffer
    add edi, ebx
    mov [edi], al
    inc dword [input_pos]

    ; Echo character
    call print_char
    jmp .loop

.backspace:
    ; Check if buffer is empty
    cmp dword [input_pos], 0
    je .loop

    ; Remove from buffer
    dec dword [input_pos]
    mov ebx, [input_pos]
    mov byte [input_buffer + ebx], 0

    ; Move cursor back and clear character
    dec dword [cursor_x]
    mov al, ' '
    call print_char
    dec dword [cursor_x]
    jmp .loop

.enter:
    call newline
    popa
    ret

; Wait for a key press and return it in AL
wait_for_key:
    pusha
.wait:
    ; Check keyboard status
    in al, 0x64
    test al, 1
    jz .no_key
    jmp .have_key
.no_key:
    ; No key yet: yield every 2048 polls so the monitor, net and
    ; idle tasks get CPU while the CLI waits for input.
    inc dword [kbd_poll_count]
    cmp dword [kbd_poll_count], 2048
    jl .wait
    mov dword [kbd_poll_count], 0
    call sysmain_yield
    jmp .wait
.have_key:

    ; Read scancode
    in al, 0x60

    ; Convert scancode to ASCII (simplified)
    call scancode_to_ascii
    mov [esp + 28], al  ; Store in AL on stack

    popa
    ret

; Convert scancode to ASCII (simplified mapping)
scancode_to_ascii:
    ; Check for key release (bit 7 set)
    test al, 0x80
    jnz .key_release

    ; Key press - check for shift keys first
    cmp al, 0x2A        ; Left Shift press
    je .left_shift_press
    cmp al, 0x36        ; Right Shift press
    je .right_shift_press

    ; Simple scancode to ASCII mapping
    cmp al, 0x1C        ; Enter
    je .enter
    cmp al, 0x0E        ; Backspace
    je .backspace
    cmp al, 0x39        ; Space
    je .space

    ; Letters (a-z)
    cmp al, 0x1E        ; A
    je .a
    cmp al, 0x30        ; B
    je .b
    cmp al, 0x2E        ; C
    je .c
    cmp al, 0x20        ; D
    je .d
    cmp al, 0x12        ; E
    je .e
    cmp al, 0x21        ; F
    je .f
    cmp al, 0x22        ; G
    je .g
    cmp al, 0x23        ; H
    je .h
    cmp al, 0x17        ; I
    je .i
    cmp al, 0x24        ; J
    je .j
    cmp al, 0x25        ; K
    je .k
    cmp al, 0x26        ; L
    je .l
    cmp al, 0x32        ; M
    je .m
    cmp al, 0x31        ; N
    je .n
    cmp al, 0x18        ; O
    je .o
    cmp al, 0x19        ; P
    je .p
    cmp al, 0x10        ; Q
    je .q
    cmp al, 0x13        ; R
    je .r
    cmp al, 0x1F        ; S
    je .s
    cmp al, 0x14        ; T
    je .t
    cmp al, 0x16        ; U
    je .u
    cmp al, 0x2F        ; V
    je .v
    cmp al, 0x11        ; W
    je .w
    cmp al, 0x2D        ; X
    je .x
    cmp al, 0x15        ; Y
    je .y
    cmp al, 0x2C        ; Z
    je .z

    ; Numbers (0-9)
    cmp al, 0x0B        ; 0
    je .num0
    cmp al, 0x02        ; 1
    je .num1
    cmp al, 0x03        ; 2
    je .num2
    cmp al, 0x04        ; 3
    je .num3
    cmp al, 0x05        ; 4
    je .num4
    cmp al, 0x06        ; 5
    je .num5
    cmp al, 0x07        ; 6
    je .num6
    cmp al, 0x08        ; 7
    je .num7
    cmp al, 0x09        ; 8
    je .num8
    cmp al, 0x0A        ; 9
    je .num9

    ; Punctuation
    cmp al, 0x34        ; Period (.)
    je .period
    cmp al, 0x33        ; Comma (,)
    je .comma
    cmp al, 0x35        ; Slash (/)
    je .slash
    cmp al, 0x27        ; Semicolon (;)
    je .semicolon
    cmp al, 0x28        ; Apostrophe (')
    je .apostrophe

.key_release:
    ; Handle key releases
    and al, 0x7F        ; Remove release bit
    cmp al, 0x2A        ; Left Shift release
    je .left_shift_release
    cmp al, 0x36        ; Right Shift release
    je .right_shift_release
    ; Ignore other key releases
    mov al, 0
    ret

.left_shift_press:
    mov byte [shift_pressed], 1
    mov al, 0
    ret

.right_shift_press:
    mov byte [shift_pressed], 1
    mov al, 0
    ret

.left_shift_release:
    mov byte [shift_pressed], 0
    mov al, 0
    ret

.right_shift_release:
    mov byte [shift_pressed], 0
    mov al, 0
    ret

.invalid:
    mov al, 0
    ret

.enter:
    mov al, 13
    ret
.backspace:
    mov al, 8
    ret
.space:
    mov al, 32
    ret
.a: cmp byte [shift_pressed], 1
    je .A_upper
    mov al, 'a'
    ret
.A_upper: mov al, 'A'
    ret
.b: cmp byte [shift_pressed], 1
    je .B_upper
    mov al, 'b'
    ret
.B_upper: mov al, 'B'
    ret
.c: cmp byte [shift_pressed], 1
    je .C_upper
    mov al, 'c'
    ret
.C_upper: mov al, 'C'
    ret
.d: cmp byte [shift_pressed], 1
    je .D_upper
    mov al, 'd'
    ret
.D_upper: mov al, 'D'
    ret
.e: cmp byte [shift_pressed], 1
    je .E_upper
    mov al, 'e'
    ret
.E_upper: mov al, 'E'
    ret
.f: cmp byte [shift_pressed], 1
    je .F_upper
    mov al, 'f'
    ret
.F_upper: mov al, 'F'
    ret
.g: cmp byte [shift_pressed], 1
    je .G_upper
    mov al, 'g'
    ret
.G_upper: mov al, 'G'
    ret
.h: cmp byte [shift_pressed], 1
    je .H_upper
    mov al, 'h'
    ret
.H_upper: mov al, 'H'
    ret
.i: cmp byte [shift_pressed], 1
    je .I_upper
    mov al, 'i'
    ret
.I_upper: mov al, 'I'
    ret
.j: cmp byte [shift_pressed], 1
    je .J_upper
    mov al, 'j'
    ret
.J_upper: mov al, 'J'
    ret
.k: cmp byte [shift_pressed], 1
    je .K_upper
    mov al, 'k'
    ret
.K_upper: mov al, 'K'
    ret
.l: cmp byte [shift_pressed], 1
    je .L_upper
    mov al, 'l'
    ret
.L_upper: mov al, 'L'
    ret
.m: cmp byte [shift_pressed], 1
    je .M_upper
    mov al, 'm'
    ret
.M_upper: mov al, 'M'
    ret
.n: cmp byte [shift_pressed], 1
    je .N_upper
    mov al, 'n'
    ret
.N_upper: mov al, 'N'
    ret
.o: cmp byte [shift_pressed], 1
    je .O_upper
    mov al, 'o'
    ret
.O_upper: mov al, 'O'
    ret
.p: cmp byte [shift_pressed], 1
    je .P_upper
    mov al, 'p'
    ret
.P_upper: mov al, 'P'
    ret
.q: cmp byte [shift_pressed], 1
    je .Q_upper
    mov al, 'q'
    ret
.Q_upper: mov al, 'Q'
    ret
.r: cmp byte [shift_pressed], 1
    je .R_upper
    mov al, 'r'
    ret
.R_upper: mov al, 'R'
    ret
.s: cmp byte [shift_pressed], 1
    je .S_upper
    mov al, 's'
    ret
.S_upper: mov al, 'S'
    ret
.t: cmp byte [shift_pressed], 1
    je .T_upper
    mov al, 't'
    ret
.T_upper: mov al, 'T'
    ret
.u: cmp byte [shift_pressed], 1
    je .U_upper
    mov al, 'u'
    ret
.U_upper: mov al, 'U'
    ret
.v: cmp byte [shift_pressed], 1
    je .V_upper
    mov al, 'v'
    ret
.V_upper: mov al, 'V'
    ret
.w: cmp byte [shift_pressed], 1
    je .W_upper
    mov al, 'w'
    ret
.W_upper: mov al, 'W'
    ret
.x: cmp byte [shift_pressed], 1
    je .X_upper
    mov al, 'x'
    ret
.X_upper: mov al, 'X'
    ret
.y: cmp byte [shift_pressed], 1
    je .Y_upper
    mov al, 'y'
    ret
.Y_upper: mov al, 'Y'
    ret
.z: cmp byte [shift_pressed], 1
    je .Z_upper
    mov al, 'z'
    ret
.Z_upper: mov al, 'Z'
    ret

; Numbers
.num0: mov al, '0'
    ret
.num1: mov al, '1'
    ret
.num2: mov al, '2'
    ret
.num3: mov al, '3'
    ret
.num4: mov al, '4'
    ret
.num5: mov al, '5'
    ret
.num6: mov al, '6'
    ret
.num7: mov al, '7'
    ret
.num8: mov al, '8'
    ret
.num9: mov al, '9'
    ret

; Punctuation
.period: mov al, '.'
    ret
.comma: mov al, ','
    ret
.slash: mov al, '/'
    ret
.semicolon: mov al, ';'
    ret
.apostrophe: mov al, "'"
    ret

; --- Extended keyboard input for full-screen apps -------------------------
; wait_for_key (above) returns one ASCII byte and drops everything
; else: arrows, Home/End, Delete and Ctrl+letter all come back as 0,
; because scancode_to_ascii has no E0 handling and no Ctrl state.
; A text editor needs exactly those keys, so this is a second,
; richer reader. The shell keeps using wait_for_key; apps use this.
;
; Returns EAX = key event:
;   bits 0-7:   ASCII (Ctrl+letter -> 1..26, 0 if the key has none)
;   bits 8-15:  special key: 1 Up, 2 Down, 3 Left, 4 Right, 5 Home,
;               6 End, 7 PgUp, 8 PgDn, 9 Delete, 10 Insert
;   bit 16: Ctrl held, bit 17: Alt held, bit 18: Shift held
; Modifier presses/releases and unknown keys (F-keys, Caps Lock)
; return no event — this function waits for a real key. It yields
; to Sysmain while polling, like wait_for_key does.
wait_for_keycode:
    pusha
.wait:
    in al, 0x64
    test al, 1
    jz .poll
    in al, 0x60
    cmp al, 0xE0
    je .e0_prefix
    test al, 0x80
    jnz .release
    ; --- key press, AL = make code ---
    cmp byte [kbd_e0], 1
    je .e0_press
    cmp al, 0x2A                ; left Shift
    je .shift_on
    cmp al, 0x36                ; right Shift
    je .shift_on
    cmp al, 0x1D                ; left Ctrl
    je .ctrl_on
    cmp al, 0x38                ; left Alt
    je .alt_on
    jmp .translate
.e0_press:
    mov byte [kbd_e0], 0
    cmp al, 0x1D                ; right Ctrl
    je .ctrl_on
    cmp al, 0x38                ; right Alt
    je .alt_on
    cmp al, 0x2A                ; fake shift the keypad sends — ignore
    je .wait
    cmp al, 0x36
    je .wait
    jmp .translate              ; E0 nav keys share the special table
.translate:
    movzx ebx, al
    movzx eax, byte [kbd_special + ebx]
    test eax, eax
    jnz .special_event
    cmp byte [shift_pressed], 1
    je .shifted
    movzx eax, byte [kbd_ascii + ebx]
    jmp .ascii_event
.shifted:
    movzx eax, byte [kbd_ascii_shift + ebx]
.ascii_event:
    ; Ctrl+letter -> control code 1..26.
    cmp byte [ctrl_pressed], 1
    jne .build
    cmp eax, 'a'
    jb .build
    cmp eax, 'z'
    ja .build
    and eax, 0x1F
.build:
    cmp byte [ctrl_pressed], 1
    jne .no_ctrl
    or eax, 0x10000
.no_ctrl:
    cmp byte [alt_pressed], 1
    jne .no_alt
    or eax, 0x20000
.no_alt:
    cmp byte [shift_pressed], 1
    jne .done
    or eax, 0x40000
.done:
    mov [esp + 28], eax
    popa
    ret
.special_event:
    shl eax, 8                  ; special id into bits 8-15
    jmp .build
.e0_prefix:
    mov byte [kbd_e0], 1
    jmp .wait
.release:
    and al, 0x7F
    cmp byte [kbd_e0], 1
    je .e0_release
    cmp al, 0x2A
    je .shift_off
    cmp al, 0x36
    je .shift_off
    cmp al, 0x1D
    je .ctrl_off
    cmp al, 0x38
    je .alt_off
    jmp .wait
.e0_release:
    mov byte [kbd_e0], 0
    cmp al, 0x1D
    je .ctrl_off
    cmp al, 0x38
    je .alt_off
    jmp .wait
.shift_on:
    mov byte [shift_pressed], 1
    jmp .wait
.shift_off:
    mov byte [shift_pressed], 0
    jmp .wait
.ctrl_on:
    mov byte [ctrl_pressed], 1
    jmp .wait
.ctrl_off:
    mov byte [ctrl_pressed], 0
    jmp .wait
.alt_on:
    mov byte [alt_pressed], 1
    jmp .wait
.alt_off:
    mov byte [alt_pressed], 0
    jmp .wait
.poll:
    inc dword [kbd_poll_count]
    cmp dword [kbd_poll_count], 2048
    jl .wait
    mov dword [kbd_poll_count], 0
    call sysmain_yield
    jmp .wait

section .rodata
; Scancode -> ASCII, US layout, set 1. Index = make code (0x00-0x7F).
; 0 means the key has no ASCII (modifier, F-key, keypad nav key).
kbd_ascii:
    db 0, 0, '1','2','3','4','5','6','7','8','9','0','-','=', 8, 9
    db 'q','w','e','r','t','y','u','i','o','p','[',']', 13, 0, 'a','s'
    db 'd','f','g','h','j','k','l',';', 39, 96, 0, 92, 'z','x','c','v'
    db 'b','n','m',',','.','/', 0, 0, 0, ' ', 0, 0, 0, 0, 0, 0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
kbd_ascii_shift:
    db 0, 0, '!','@','#','$','%','^','&','*','(',')','_','+', 8, 9
    db 'Q','W','E','R','T','Y','U','I','O','P','{','}', 13, 0, 'A','S'
    db 'D','F','G','H','J','K','L',':', 34, '~', 0, 124, 'Z','X','C','V'
    db 'B','N','M','<','>','?', 0, 0, 0, ' ', 0, 0, 0, 0, 0, 0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
; Scancode -> special key id (1 Up, 2 Down, 3 Left, 4 Right, 5 Home,
; 6 End, 7 PgUp, 8 PgDn, 9 Delete, 10 Insert). Covers both the E0
; arrows and the keypad keys (0x47-0x53) with NumLock off.
kbd_special:
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0, 5, 1, 7, 0, 3, 0, 4, 0, 6
    db 2, 8, 10, 9, 0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
    db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

section .text

; Match a command word at the start of the input line.
; ESI = input, EDI = command word (e.g. "cat").
; Returns EAX = 0 if the input is exactly the word or the word
; followed by a space (the word plus arguments), nonzero otherwise.
; Preserves ESI and EDI.
cmd_match:
    pusha
.loop:
    mov al, [edi]
    test al, al
    jz .word_done
    cmp al, [esi]
    jne .no
    inc esi
    inc edi
    jmp .loop
.word_done:
    ; The word ended. Match if the input is at NUL (exact) or ' '.
    cmp byte [esi], 0
    je .yes
    cmp byte [esi], ' '
    je .yes
.no:
    mov dword [esp + 28], 1
    popa
    ret
.yes:
    mov dword [esp + 28], 0
    popa
    ret

; Process the command in input_buffer
process_command:
    pusha

    ; Check if empty command
    cmp byte [input_buffer], 0
    je .done

    ; Check for "help" command
    mov esi, input_buffer
    mov edi, cmd_help
    call strcmp
    test eax, eax
    jz .help_cmd

    ; Check for "clear" command
    mov esi, input_buffer
    mov edi, cmd_clear
    call strcmp
    test eax, eax
    jz .clear_cmd

    ; Check for "version" command
    mov esi, input_buffer
    mov edi, cmd_version
    call strcmp
    test eax, eax
    jz .version_cmd

    ; Check for "listdisk" command
    mov esi, input_buffer
    mov edi, cmd_listdisk
    call strcmp
    test eax, eax
    jz .listdisk_cmd

    ; Check for "sysinfo" command
    mov esi, input_buffer
    mov edi, cmd_sysinfo
    call strcmp
    test eax, eax
    jz .sysinfo_cmd

    ; Check for "ls" command
    mov esi, input_buffer
    mov edi, cmd_ls
    call strcmp
    test eax, eax
    jz .ls_cmd

    ; Check for "dir" command (alias for ls)
    mov esi, input_buffer
    mov edi, cmd_dir
    call strcmp
    test eax, eax
    jz .ls_cmd

    ; Check for "pwd" command
    mov esi, input_buffer
    mov edi, cmd_pwd
    call strcmp
    test eax, eax
    jz .pwd_cmd

    ; Check for "date" command
    mov esi, input_buffer
    mov edi, cmd_date
    call strcmp
    test eax, eax
    jz .date_cmd

    ; Check for "time" command
    mov esi, input_buffer
    mov edi, cmd_time
    call strcmp
    test eax, eax
    jz .time_cmd

    ; Check for "uptime" command
    mov esi, input_buffer
    mov edi, cmd_uptime
    call strcmp
    test eax, eax
    jz .uptime_cmd

    ; Check for "whoami" command
    mov esi, input_buffer
    mov edi, cmd_whoami
    call strcmp
    test eax, eax
    jz .whoami_cmd

    ; Check for "echo" command (exact, or "echo ..." with text)
    mov esi, input_buffer
    mov edi, cmd_echo
    call cmd_match
    test eax, eax
    jz .echo_cmd

    ; Check for "reboot" command
    mov esi, input_buffer
    mov edi, cmd_reboot
    call strcmp
    test eax, eax
    jz .reboot_cmd

    ; Check for "shutdown" command
    mov esi, input_buffer
    mov edi, cmd_shutdown
    call strcmp
    test eax, eax
    jz .shutdown_cmd

    ; Check for "touch" command (exact, or "touch <file>")
    mov esi, input_buffer
    mov edi, cmd_touch
    call cmd_match
    test eax, eax
    jz .touch_cmd

    ; Check for "cat" command (exact, or "cat <file>")
    mov esi, input_buffer
    mov edi, cmd_cat
    call cmd_match
    test eax, eax
    jz .cat_cmd

    ; Check for "rm" command (exact, or "rm <file>")
    mov esi, input_buffer
    mov edi, cmd_rm
    call cmd_match
    test eax, eax
    jz .rm_cmd

    ; Check for "mkdir" command (exact, or "mkdir <dir>")
    mov esi, input_buffer
    mov edi, cmd_mkdir
    call cmd_match
    test eax, eax
    jz .mkdir_cmd

    ; Check for "write" command (exact, or "write <file> <text>")
    mov esi, input_buffer
    mov edi, cmd_write
    call cmd_match
    test eax, eax
    jz .write_cmd

    ; Check for "setupGUI" command
    mov esi, input_buffer
    mov edi, cmd_setupgui
    call strcmp
    test eax, eax
    jz .setupgui_cmd

    ; Check for "GUI" command
    mov esi, input_buffer
    mov edi, cmd_gui
    call strcmp
    test eax, eax
    jz .gui_cmd

    ; Check for "network <subcommand>" first: the dispatch uses exact
    ; strcmp, so "network status" would never match "network" alone.
    ; A prefix match lets the subcommand reach network_command.
    mov esi, input_buffer
    mov edi, cmd_network_prefix
    mov ecx, 8
.network_prefix_loop:
    mov al, [esi]
    cmp al, [edi]
    jne .check_network_exact
    inc esi
    inc edi
    loop .network_prefix_loop
    jmp .network_cmd
.check_network_exact:
    ; Check for "network" command
    mov esi, input_buffer
    mov edi, cmd_network
    call strcmp
    test eax, eax
    jz .network_cmd

    ; Check for "tasks" command
    mov esi, input_buffer
    mov edi, cmd_tasks
    call strcmp
    test eax, eax
    jz .tasks_cmd

    ; Check for "nano" / "nano <file>": a shell shortcut for
    ; "open nano.exc <file>". Exact "nano" runs the editor with no
    ; file; "nano <file>" opens that file.
    mov esi, input_buffer
    mov edi, cmd_nano
    call strcmp
    test eax, eax
    jz .nano_cmd
    mov esi, input_buffer
    mov edi, cmd_nano_prefix
    mov ecx, 5
.nano_prefix_loop:
    mov al, [esi]
    cmp al, [edi]
    jne .check_open
    inc esi
    inc edi
    loop .nano_prefix_loop
    jmp .nano_cmd
.check_open:
    ; Check for "open <file>.exc": a prefix match, like "network ".
    ; The filename starts right after the space.
    mov esi, input_buffer
    mov edi, cmd_open_prefix
    mov ecx, 5
.open_prefix_loop:
    mov al, [esi]
    cmp al, [edi]
    jne .unknown
    inc esi
    inc edi
    loop .open_prefix_loop
    jmp .open_cmd

.unknown:
    mov esi, unknown_msg
    call print_string
    call newline
    jmp .done

.help_cmd:
    mov esi, help_msg
    call print_string
    call newline
    jmp .done

.clear_cmd:
    call clear_screen
    jmp .done

.version_cmd:
    mov esi, version_msg
    call print_string
    call newline
    jmp .done

.listdisk_cmd:
    call list_disks
    jmp .done

.sysinfo_cmd:
    call show_sysinfo
    jmp .done

.ls_cmd:
    call list_files
    jmp .done

.pwd_cmd:
    call print_working_directory
    jmp .done

.date_cmd:
    call show_date
    jmp .done

.time_cmd:
    call show_time
    jmp .done

.uptime_cmd:
    call show_uptime
    jmp .done

.whoami_cmd:
    call show_whoami
    jmp .done

.echo_cmd:
    call echo_command
    jmp .done

.reboot_cmd:
    call reboot_system
    jmp .done

.shutdown_cmd:
    call shutdown_system
    jmp .done

.touch_cmd:
    call touch_file
    jmp .done

.cat_cmd:
    call cat_file
    jmp .done

.rm_cmd:
    call remove_file
    jmp .done

.mkdir_cmd:
    call make_directory
    jmp .done

.write_cmd:
    call write_file
    jmp .done

.setupgui_cmd:
    call setup_gui_mode
    jmp .done

.gui_cmd:
    call start_gui_mode
    jmp .done

.network_cmd:
    call network_command
    jmp .done

.tasks_cmd:
    call sysmain_list
    jmp .done

.open_cmd:
    ; ESI already points at the filename (input_buffer + 5).
    call exc_open
    jmp .done

.nano_cmd:
    ; Build "nano.exc" + the arguments in nano_cmd_buf and run it
    ; through exc_open, which splits the app name from the args.
    mov edi, nano_cmd_buf
    mov esi, nano_exc_name
.copy_name:
    lodsb
    test al, al
    jz .name_done
    stosb
    jmp .copy_name
.name_done:
    cmp byte [input_buffer + 4], ' '
    jne .run
    mov al, ' '
    stosb
    mov esi, input_buffer + 5
.copy_args:
    lodsb
    test al, al
    jz .run
    stosb
    jmp .copy_args
.run:
    mov byte [edi], 0
    mov esi, nano_cmd_buf
    call exc_open
    jmp .done

.done:
    popa
    ret

; Compare two null-terminated strings
; ESI = string1, EDI = string2
; Returns 0 in EAX if equal, non-zero if different
strcmp:
    pusha
.loop:
    mov al, [esi]
    mov bl, [edi]
    cmp al, bl
    jne .not_equal
    test al, al
    jz .equal
    inc esi
    inc edi
    jmp .loop
.equal:
    mov dword [esp + 28], 0  ; Set EAX to 0
    popa
    ret
.not_equal:
    mov dword [esp + 28], 1  ; Set EAX to 1
    popa
    ret

; List available disk drives
list_disks:
    pusha

    mov esi, listdisk_header
    call print_string
    call newline
    call newline

    ; Check floppy drives (0x00, 0x01)
    mov esi, floppy_msg
    call print_string
    call newline

    mov dl, 0x00  ; First floppy
    call check_drive
    test eax, eax
    jz .no_floppy_a
    mov esi, floppy_a_msg
    call print_string
    call newline
    jmp .check_floppy_b
.no_floppy_a:
    mov esi, floppy_a_none
    call print_string
    call newline

.check_floppy_b:
    mov dl, 0x01  ; Second floppy
    call check_drive
    test eax, eax
    jz .no_floppy_b
    mov esi, floppy_b_msg
    call print_string
    call newline
    jmp .check_hdd
.no_floppy_b:
    mov esi, floppy_b_none
    call print_string
    call newline

.check_hdd:
    call newline
    mov esi, hdd_msg
    call print_string
    call newline

    ; Check hard drives (0x80, 0x81, 0x82, 0x83)
    mov dl, 0x80  ; First hard drive
    call check_drive
    test eax, eax
    jz .no_hdd_0
    mov esi, hdd_0_msg
    call print_string
    call newline
    jmp .check_hdd_1
.no_hdd_0:
    mov esi, hdd_0_none
    call print_string
    call newline

.check_hdd_1:
    mov dl, 0x81  ; Second hard drive
    call check_drive
    test eax, eax
    jz .no_hdd_1
    mov esi, hdd_1_msg
    call print_string
    call newline
    jmp .done_disks
.no_hdd_1:
    mov esi, hdd_1_none
    call print_string
    call newline

.done_disks:
    call newline
    popa
    ret

; Check if a drive exists
; DL = drive number
; Returns 1 in EAX if drive exists, 0 if not
check_drive:
    pusha

    ; Try to get drive parameters
    mov ah, 0x08    ; Get drive parameters
    int 0x13
    jc .no_drive    ; Carry flag set = error

    ; Drive exists
    mov dword [esp + 28], 1  ; Set EAX to 1
    popa
    ret

.no_drive:
    mov dword [esp + 28], 0  ; Set EAX to 0
    popa
    ret

; Show system information (neofetch-like)
show_sysinfo:
    pusha

    ; ASCII art logo
    mov esi, sysinfo_logo1
    call print_string
    call newline
    mov esi, sysinfo_logo2
    call print_string
    call newline
    mov esi, sysinfo_logo3
    call print_string
    call newline
    mov esi, sysinfo_logo4
    call print_string
    call newline
    call newline

    ; System information
    mov esi, sysinfo_os
    call print_string
    call newline

    mov esi, sysinfo_kernel
    call print_string
    call newline

    mov esi, sysinfo_arch
    call print_string
    call newline

    mov esi, sysinfo_cpu
    call print_string
    call newline

    ; Get memory info
    call get_memory_info

    ; Uptime (real, from the PIT tick count)
    call show_uptime

    call newline
    popa
    ret

; Get memory information (real: CMOS memory size + heap free).
; CMOS 0x17/0x18 hold the KB above 1 MB (binary, not BCD), capped
; at 0xFFFF; when it is capped the memory above 16 MB is in
; 0x34/0x35, in 64 KB units. So: total = 1 MB + ext when ext is
; not capped, else 1 MB + 15 MB (the 1-16 MB region) + ext2 * 64 KB.
get_memory_info:
    pusha

    mov esi, sysinfo_memory
    call print_string

    mov al, 0x17
    call cmos_read
    movzx ebx, al
    mov al, 0x18
    call cmos_read
    movzx eax, al
    shl eax, 8
    or ebx, eax                 ; EBX = KB above 1 MB (capped at 0xFFFF)
    cmp ebx, 0xFFFF
    jne .not_capped
    ; Capped: use the above-16 MB count from 0x34/0x35.
    mov al, 0x34
    call cmos_read
    movzx ecx, al
    mov al, 0x35
    call cmos_read
    movzx eax, al
    shl eax, 8
    or ecx, eax                 ; ECX = 64 KB units above 16 MB
    shl ecx, 6                  ; ECX = KB above 16 MB
    mov ebx, 1024 + 15360       ; 1 MB + the 1-16 MB region
    add ebx, ecx                ; EBX = total KB
    jmp .have_kb
.not_capped:
    add ebx, 1024               ; EBX = total KB
.have_kb:
    mov eax, ebx
    xor edx, edx
    mov ecx, 1024
    div ecx                     ; EAX = total MB
    call print_number
    mov esi, mem_mb_suffix
    call print_string
    call newline

    mov esi, heap_free_msg
    call print_string
    call heap_free_bytes
    call print_number
    mov esi, mem_bytes_suffix
    call print_string
    call newline

    popa
    ret

; List files (real: reads the filesystem)
list_files:
    pusha

    mov esi, ls_header
    call print_string
    call newline

    mov edi, cat_buf
    mov ecx, 4096
    call fs_list
    mov ebp, eax                ; total file count
    mov edx, cat_buf            ; pointer to the first name
    mov ebx, ebp                ; files remaining
.list_loop:
    test ebx, ebx
    jz .total
    mov esi, ls_prefix
    call print_string
    mov esi, edx
    call print_string           ; the name
    mov esi, ls_size_open
    call print_string
    mov esi, edx
    call fs_size
    call print_number
    mov esi, ls_size_close
    call print_string
    call newline
    ; Advance EDX past the name's NUL.
.advance:
    cmp byte [edx], 0
    je .advanced
    inc edx
    jmp .advance
.advanced:
    inc edx
    dec ebx
    jmp .list_loop
.total:
    call newline
    mov esi, total_files_msg
    call print_string
    mov eax, ebp
    call print_number
    mov esi, files_found_suffix
    call print_string
    call newline

    popa
    ret

; Print working directory
print_working_directory:
    pusha
    mov esi, pwd_msg
    call print_string
    call newline
    popa
    ret

; Show current date
show_date:
    pusha

    ; Read year (assume 2000s)
    mov al, 0x09
    call cmos_read
    call bcd_to_bin
    movzx eax, al
    add eax, 2000     ; Add 2000 for 21st century
    push eax          ; Save full year

    ; Read month
    mov al, 0x08
    call cmos_read
    call bcd_to_bin
    movzx eax, al
    push eax          ; Save month

    ; Read day
    mov al, 0x07
    call cmos_read
    call bcd_to_bin
    movzx eax, al
    push eax          ; Save day

    ; Print "Date: "
    mov esi, date_prefix
    call print_string

    ; Print month
    pop eax
    call print_number

    mov al, '/'
    call print_char

    ; Print day
    pop eax
    call print_number

    mov al, '/'
    call print_char

    ; Print year
    pop eax
    call print_number

    call newline

    popa
    ret

; Show current time
show_time:
    pusha

    ; Read seconds
    mov al, 0x00
    call cmos_read
    call bcd_to_bin
    push eax          ; Save seconds

    ; Read minutes
    mov al, 0x02
    call cmos_read
    call bcd_to_bin
    push eax          ; Save minutes

    ; Read hours
    mov al, 0x04
    call cmos_read
    call bcd_to_bin
    push eax          ; Save hours

    ; Print "Time: "
    mov esi, time_prefix
    call print_string

    ; Print hours
    pop eax
    call print_number

    mov al, ':'
    call print_char

    ; Print minutes (with leading zero if necessary)
    pop eax  ; minutes
    push eax ; save for later
    cmp al, 10
    jl .leading_zero_min
    call print_number
    add esp, 4  ; remove saved
    jmp .print_sec

.leading_zero_min:
    mov al, '0'
    call print_char
    pop eax
    call print_number

.print_sec:
    mov al, ':'
    call print_char

    ; Print seconds
    pop eax  ; seconds
    cmp al, 10
    jl .leading_zero_sec
    call print_number
    jmp .done

.leading_zero_sec:
    mov al, '0'
    call print_char
    call print_number

.done:
    call newline

    popa
    ret

; Read from CMOS
; AL = index, returns AL = value
cmos_read:
    push dx
    out 0x70, al       ; Write index to CMOS address port
    in al, 0x71        ; Read data from CMOS data port
    pop dx
    ret

; Convert BCD to binary
; AL = BCD value, returns AL = binary
bcd_to_bin:
    push bx
    mov bl, al
    and bl, 0x0F      ; Lower digit
    shr al, 4         ; Higher digit
    mov bh, 10
    mul bh            ; AH = 0, AL = higher*10
    add al, bl        ; AL = higher*10 + lower
    pop bx
    ret

; Show system uptime (real: the PIT tick count is 100 Hz, so
; seconds = sysmain_ticks / 100).
show_uptime:
    pusha
    mov esi, uptime_prefix
    call print_string
    mov eax, [sysmain_ticks]
    xor edx, edx
    mov ecx, 100
    div ecx                     ; EAX = total seconds
    mov ebx, eax
    xor edx, edx
    mov ecx, 86400
    div ecx                     ; EAX = days, EDX = remainder
    call print_number
    mov esi, uptime_days
    call print_string
    mov eax, edx
    xor edx, edx
    mov ecx, 3600
    div ecx                     ; EAX = hours, EDX = remainder
    call print_number
    mov esi, uptime_hours
    call print_string
    mov eax, edx
    xor edx, edx
    mov ecx, 60
    div ecx                     ; EAX = minutes, EDX = seconds
    call print_number
    mov esi, uptime_minutes
    call print_string
    mov eax, edx
    call print_number
    mov esi, uptime_seconds
    call print_string
    call newline
    popa
    ret

; Show current user
show_whoami:
    pusha
    mov esi, whoami_msg
    call print_string
    call newline
    popa
    ret

; Echo command (print arguments)
echo_command:
    pusha

    ; Skip "echo " part (5 characters)
    mov esi, input_buffer
    add esi, 5

    ; Check if there are arguments
    cmp byte [esi], 0
    je .no_args

    ; Print the arguments
    call print_string
    call newline
    jmp .done

.no_args:
    call newline  ; Just print empty line

.done:
    popa
    ret

; Reboot the system (real: pulse the CPU reset line through the
; keyboard controller, port 0x64 command 0xFE). The old code
; triple-faulted by writing to address 0 — a crash, not a reboot.
reboot_system:
    pusha
    mov esi, reboot_msg
    call print_string
    call newline

    ; Wait for the controller's input buffer to drain, then send
    ; the reset command.
.wait:
    in al, 0x64
    test al, 0x02               ; input buffer full?
    jnz .wait
    mov al, 0xFE
    out 0x64, al

    ; If the reset did not happen, halt.
    cli
    hlt
    jmp $

; Shutdown the system (real: ACPI poweroff). The PM1a control
; register on QEMU/Bochs (PIIX4) is port 0x4004; writing 0x2000
; sets SLP_EN with SLP_TYP 0 (S5, soft off). On hardware that is
; not QEMU/Bochs this port is not the PM1a block, so if nothing
; powers off we fall back to halting (the old behaviour).
shutdown_system:
    pusha
    mov esi, shutdown_msg
    call print_string
    call newline

    ; ACPI poweroff: write SLP_EN (bit 13) with SLP_TYP 0 (S5) to
    ; the PM1a control register. Its port is not fixed — it comes
    ; from the PIIX4 power-management function's PMBA register
    ; (PCI bus 0, device 1, function 3, config offset 0x40), so
    ; read that first instead of assuming 0x4004. If the PMBA is
    ; unprogrammed, fall back to the usual QEMU/Bochs 0x4004.
    ; (Writing to the immediate port 0x4004 does not work: NASM
    ; silently truncates it to 0x04. The port must go through DX.)
    mov eax, 0x80000B40         ; PCI config address: bus 0, dev 1,
                                ; func 3, register 0x40 (PMBA)
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx                  ; EAX = PMBA (bit 0 = I/O space)
    and eax, 0xFFFE             ; clear the I/O-space flag
    cmp eax, 0
    jne .have_pmba
    mov eax, 0x4000             ; unprogrammed: assume QEMU/Bochs
.have_pmba:
    add eax, 4                  ; PM1a control register
    mov dx, ax
    mov ax, 0x2000              ; SLP_EN + SLP_TYP 0 (S5)
    out dx, ax

    ; Fallback: halt.
    cli
    hlt
    jmp $

; Simple print number function
print_number:
    pusha

    ; Handle zero case
    test eax, eax
    jnz .not_zero
    mov al, '0'
    call print_char
    jmp .done

.not_zero:
    ; Convert to string (simple method)
    mov ebx, 10
    mov ecx, 0  ; Digit counter

.convert_loop:
    xor edx, edx
    div ebx
    add dl, '0'
    push edx
    inc ecx
    test eax, eax
    jnz .convert_loop

.print_loop:
    pop eax
    call print_char
    loop .print_loop

.done:
    popa
    ret

; Get the argument after the command word.
; ECX = length of the command word (e.g. 3 for "cat").
; Returns ESI = pointer into input_buffer at the first argument
; character (spaces skipped), or at the NUL if there is no argument.
cmd_arg:
    mov esi, input_buffer
    add esi, ecx
.skip:
    cmp byte [esi], ' '
    jne .done
    inc esi
    jmp .skip
.done:
    ret

; Filesystem commands (real now — see kernel/fs.asm).
touch_file:
    pusha
    mov ecx, 5
    call cmd_arg
    cmp byte [esi], 0
    je .usage
    mov edi, 0
    mov ecx, 0
    call fs_save
    test eax, eax
    jnz .fail
    mov esi, file_created_msg
    call print_string
    call newline
    popa
    ret
.usage:
    mov esi, touch_usage_msg
    call print_string
    call newline
    popa
    ret
.fail:
    mov esi, fs_full_msg
    call print_string
    call newline
    popa
    ret

cat_file:
    pusha
    mov ecx, 3
    call cmd_arg
    cmp byte [esi], 0
    je .usage
    mov edx, esi                ; save the filename
    mov edi, cat_buf
    mov ecx, 4095               ; leave room for the NUL
    call fs_load
    cmp eax, -1
    je .not_found
    cmp eax, -2
    je .too_big
    mov ebx, eax
    mov byte [cat_buf + ebx], 0
    mov esi, cat_buf
    call print_string
    call newline
    popa
    ret
.usage:
    mov esi, cat_usage_msg
    call print_string
    call newline
    popa
    ret
.not_found:
    mov esi, file_notfound_msg
    call print_string
    mov esi, edx
    call print_string
    call newline
    popa
    ret
.too_big:
    mov esi, file_too_big_msg
    call print_string
    call newline
    popa
    ret

write_file:
    pusha
    mov ecx, 5
    call cmd_arg
    cmp byte [esi], 0
    je .usage
    ; ESI = "filename content...". Find the space after the filename.
    mov edi, esi
.scan:
    cmp byte [edi], 0
    je .usage                   ; no content given
    cmp byte [edi], ' '
    je .found
    inc edi
    jmp .scan
.found:
    mov byte [edi], 0           ; terminate the filename in place
    inc edi
.skip:
    cmp byte [edi], ' '
    jne .have_content
    inc edi
    jmp .skip
.have_content:
    ; ESI = filename, EDI = content. Length = input_pos minus the
    ; content's offset into the input buffer.
    mov eax, [input_pos]
    mov ebx, edi
    sub ebx, input_buffer
    sub eax, ebx
    mov ecx, eax
    call fs_save
    test eax, eax
    jnz .fail
    mov esi, file_written_msg
    call print_string
    call newline
    popa
    ret
.usage:
    mov esi, write_usage_msg
    call print_string
    call newline
    popa
    ret
.fail:
    mov esi, fs_full_msg
    call print_string
    call newline
    popa
    ret

; Remove file command
remove_file:
    pusha
    mov ecx, 2
    call cmd_arg
    cmp byte [esi], 0
    je .usage
    mov edx, esi                ; save the filename
    call fs_delete
    test eax, eax
    jnz .not_found
    mov esi, file_deleted_msg
    call print_string
    call newline
    popa
    ret
.usage:
    mov esi, rm_usage_msg
    call print_string
    call newline
    popa
    ret
.not_found:
    mov esi, file_notfound_msg
    call print_string
    mov esi, edx
    call print_string
    call newline
    popa
    ret

; Make directory command (stub)
make_directory:
    pusha
    mov esi, mkdir_not_implemented
    call print_string
    call newline
    popa
    ret

; String data
welcome_msg db 'FemboyOS - V0.0.5', 0
prompt_msg db 'host@femboyOS> ', 0
unknown_msg db 'Unknown command. Type "help" for available commands.', 0
help_msg db 'Available commands:', 10, '  help, clear, version, sysinfo, listdisk', 10, '  ls/dir, pwd, date, time, uptime, whoami', 10, '  echo [text], reboot, shutdown', 10, '  touch [file], cat [file], write [file] [content]', 10, '  rm [file]', 10, '  nano [file] - Text editor', 10, '  network [status|dhcp|devices] - Network management', 10, '  GUI - Start 5Desk desktop', 10, '  setupGUI - Configure GUI mode', 10, '  tasks - List Sysmain tasks', 10, '  open <file>.exc - Run a .exc app', 0
version_msg db 'FemboyOS version 1.0 - 32-bit operating system', 0
cmd_help db 'help', 0
cmd_clear db 'clear', 0
cmd_version db 'version', 0
cmd_listdisk db 'listdisk', 0
cmd_sysinfo db 'sysinfo', 0
cmd_ls db 'ls', 0
cmd_dir db 'dir', 0
cmd_pwd db 'pwd', 0
cmd_date db 'date', 0
cmd_time db 'time', 0
cmd_uptime db 'uptime', 0
cmd_whoami db 'whoami', 0
cmd_echo db 'echo', 0
cmd_reboot db 'reboot', 0
cmd_shutdown db 'shutdown', 0
cmd_touch db 'touch', 0
cmd_cat db 'cat', 0
cmd_rm db 'rm', 0
cmd_mkdir db 'mkdir', 0
cmd_write db 'write', 0
cmd_setupgui db 'setupGUI', 0
cmd_gui db 'GUI', 0
cmd_tasks db 'tasks', 0
cmd_network db 'network', 0
cmd_network_prefix db 'network ', 0
cmd_open_prefix db 'open ', 0

; Disk listing strings
listdisk_header db 'Available Storage Devices:', 0
floppy_msg db 'Floppy Drives:', 0
floppy_a_msg db '  A: - 3.5" Floppy Drive (1.44MB)', 0
floppy_a_none db '  A: - Not detected', 0
floppy_b_msg db '  B: - 3.5" Floppy Drive (1.44MB)', 0
floppy_b_none db '  B: - Not detected', 0
hdd_msg db 'Hard Drives:', 0
hdd_0_msg db '  C: - Primary Hard Drive', 0
hdd_0_none db '  C: - Not detected', 0
hdd_1_msg db '  D: - Secondary Hard Drive', 0
hdd_1_none db '  D: - Not detected', 0

; Sysinfo strings
sysinfo_logo1 db '    ___               _                ', 0
sysinfo_logo2 db '   / __\___ _ __ ___ | |__   ___  _   _ ', 0
sysinfo_logo3 db '  / _\/ _ \ "_ ` _ \| "_ \ / _ \| | | |', 0
sysinfo_logo4 db ' / / |  __/ | | | | | |_) | (_) | |_| |', 0
sysinfo_os db 'OS: FemboyOS V0.0.1', 0
sysinfo_kernel db 'Kernel: FemboyKernel V0.0.5 - 32-bit monolithic kernel', 0
sysinfo_arch db 'Architecture: x86 (i386)', 0
sysinfo_cpu db 'CPU: Intel/AMD x86 compatible', 0
sysinfo_memory db 'Memory: ', 0
mem_mb_suffix db ' MB', 0
heap_free_msg db 'Kernel heap free: ', 0
mem_bytes_suffix db ' bytes', 0

; New command strings
ls_header db 'Directory listing:', 0
ls_prefix db '  ', 0
ls_size_open db ' (', 0
ls_size_close db ' bytes)', 0
total_files_msg db 'Total: ', 0
files_found_suffix db ' files', 0
pwd_msg db '/root', 0
date_prefix db 'Date: ', 0
time_prefix db 'Time: ', 0
uptime_prefix db 'System uptime: ', 0
uptime_days db ' days, ', 0
uptime_hours db ' hours, ', 0
uptime_minutes db ' minutes, ', 0
uptime_seconds db ' seconds', 0
whoami_msg db 'root', 0
reboot_msg db 'Rebooting system...', 0
shutdown_msg db 'System halted. Safe to power off.', 0

; Filesystem messages
file_created_msg db 'File created.', 0
file_written_msg db 'File written.', 0
file_deleted_msg db 'File deleted.', 0
file_notfound_msg db 'File not found: ', 0
file_too_big_msg db 'File too large to display.', 0
fs_full_msg db 'Filesystem full (too many files, name too long, or no space).', 0
touch_usage_msg db 'Usage: touch <file>', 0
cat_usage_msg db 'Usage: cat <file>', 0
rm_usage_msg db 'Usage: rm <file>', 0
write_usage_msg db 'Usage: write <file> <content>', 0
mkdir_not_implemented db 'Directories are not supported yet.', 0
cmd_nano db 'nano', 0
cmd_nano_prefix db 'nano ', 0
nano_exc_name db 'nano.exc', 0

; GUI setup messages
gui_setup_msg db 'Setting up GUI mode...', 0
gui_setup_complete db 'GUI mode configured. Starting GUI...', 0
gui_reboot_msg db 'Starting 5Desk desktop environment...', 0
gui_starting_msg db 'Loading 5Desk desktop environment...', 0
gui_exit_message db 'Exited GUI mode. Welcome back to CLI!', 0

; Setup GUI mode function
setup_gui_mode:
    pusha

    ; Print setup message
    mov esi, gui_setup_msg
    call print_string
    call newline

    ; Set GUI mode flag
    mov dword [gui_mode_flag], 1

    ; Print completion message
    mov esi, gui_setup_complete
    call print_string
    call newline

    ; Print reboot message
    mov esi, gui_reboot_msg
    call print_string
    call newline
    call newline

    ; Spawn 5Desk as its own task and wait for it to exit. The CLI
    ; task yields while it waits, so the monitor and net tasks keep
    ; running behind the desktop.
    mov esi, task_gui_name
    mov edi, gui_task_entry
    mov ecx, 6                  ; priority 6, above the CLI
    mov edx, 8192
    call sysmain_spawn
    mov [gui_task_id], eax
.wait_gui:
    mov eax, [gui_task_id]
    call sysmain_task_state
    cmp eax, 4                  ; TASK_DEAD
    je .gui_done
    call sysmain_yield
    jmp .wait_gui
.gui_done:

    ; After GUI exits, clear screen and return to CLI
    call clear_screen
    mov esi, gui_exit_message
    call print_string
    call newline

    popa
    ret

; Start GUI mode directly (call C compositor)
start_gui_mode:
    pusha

    ; Print starting message
    mov esi, gui_starting_msg
    call print_string
    call newline

    ; Spawn 5Desk as its own task and wait for it to exit (see
    ; setup_gui_mode above for why the CLI task waits instead of
    ; calling the desktop directly).
    mov esi, task_gui_name
    mov edi, gui_task_entry
    mov ecx, 6
    mov edx, 8192
    call sysmain_spawn
    mov [gui_task_id], eax
.wait_gui:
    mov eax, [gui_task_id]
    call sysmain_task_state
    cmp eax, 4                  ; TASK_DEAD
    je .gui_done
    call sysmain_yield
    jmp .wait_gui
.gui_done:

    ; Return to CLI
    call clear_screen
    mov esi, gui_exit_message
    call print_string
    call newline

    popa
    ret




; 5Desk as a Sysmain task: run the desktop, then exit the task.
; fivedesk_run returns on Esc; sysmain_exit never returns.
gui_task_entry:
    call fivedesk_run
    call sysmain_exit

; Sysmain task names (the built-in idle/monitor/net names live in
; kernel/sysmain.asm).
task_cli_name db 'cli', 0
task_gui_name db 'gui', 0

; Variables
cursor_x dd 0
cursor_y dd 0
text_attr db 0x0F            ; attribute print_char uses (see set_text_attr)
input_buffer times 256 db 0
input_pos dd 0
gui_mode_flag dd 0  ; 0 = CLI mode, 1 = GUI mode
shift_pressed db 0  ; 0 = not pressed, 1 = pressed
ctrl_pressed db 0
alt_pressed db 0
kbd_e0 db 0                 ; 1 = the last byte was the 0xE0 prefix
gui_task_id dd -1
kbd_poll_count dd 0
cat_buf times 4096 db 0     ; scratch buffer for `cat`
nano_cmd_buf times 256 db 0 ; "nano.exc <args>" built by the nano command


; Jezgro ne zahteva izvršivi stek.
; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
