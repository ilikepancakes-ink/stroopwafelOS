; StroopwafelOS bootloader
; Učitava jezgro iz drugog sektora i prelazi iz 16-bitnog realnog režima u 32-bitni zaštićeni režim.
; Loads the kernel from sector two and switches from 16-bit real mode to 32-bit protected mode.

[BITS 16]
[ORG 0x7C00]

start:
    ; Clear interrupts and set up stack
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    
    ; Clear screen and print boot message
    mov ah, 0x00
    mov al, 0x03
    int 0x10
    
    mov si, boot_msg
    call print_string
    
    ; Load kernel from disk (simplified - loads 64 sectors)
    mov si, loading_msg
    call print_string

    mov ah, 0x02        ; Read sectors
    mov al, 64          ; Read 64 sectors (32 KiB) for the ELF-less flat kernel image.
    mov ch, 0           ; Cylinder
    mov cl, 2           ; Starting sector (sector 1 is boot sector)
    mov dh, 0           ; Head
    mov dl, 0x00        ; Drive (first floppy disk)
    mov bx, 0x8000      ; Load kernel at 0x8000 (32KB)
    int 0x13
    jc disk_error
    
    ; Enable A20 line before protected-mode addressing is used.
    call enable_a20

    ; Load GDT
    lgdt [gdt_descriptor]
    
    ; Enter protected mode
    mov si, mode_msg
    call print_string
    mov eax, cr0
    or eax, 1
    mov cr0, eax

    ; Jump to 32-bit code
    jmp 0x08:protected_mode

disk_error:
    mov si, disk_error_msg
    call print_string
    hlt

; Print string function (16-bit)
print_string:
    mov ah, 0x0E
.loop:
    lodsb
    cmp al, 0
    je .done
    int 0x10
    jmp .loop
.done:
    ret

; Enable A20 line
enable_a20:
    ; BIOS funkcija uključuje 20. adresnu liniju.
    ; Ask the BIOS to enable the 20th address line.
    mov ax, 0x2401
    int 0x15
    ret

; Messages
boot_msg db 'FemboyOS v0.0.1', 13, 10, 0
loading_msg db 'Loading...', 13, 10, 0
mode_msg db 'Mode OK', 13, 10, 0
disk_error_msg db 'Disk error!', 13, 10, 0

; GDT
gdt_start:
    ; Null descriptor
    dq 0

gdt_code:
    ; Code segment descriptor
    dw 0xFFFF       ; Limit low
    dw 0x0000       ; Base low
    db 0x00         ; Base middle
    db 10011010b    ; Access byte
    db 11001111b    ; Granularity
    db 0x00         ; Base high

gdt_data:
    ; Data segment descriptor
    dw 0xFFFF       ; Limit low
    dw 0x0000       ; Base low
    db 0x00         ; Base middle
    db 10010010b    ; Access byte
    db 11001111b    ; Granularity
    db 0x00         ; Base high

gdt_end:

gdt_descriptor:
    dw gdt_end - gdt_start - 1
    dd gdt_start

; Constants
CODE_SEG equ 0x08
DATA_SEG equ 0x10

[BITS 32]
protected_mode:
    ; Set up segments
    mov ax, DATA_SEG
    mov ds, ax
    mov ss, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Write success marker
    mov word [0xB8000 + 160], 0x0F33  ; '3' - reached 32-bit

    ; Jump to kernel at 0x8000
    jmp 0x8000

; Pad to 510 bytes and add boot signature
times 510-($-$$) db 0
dw 0xAA55
