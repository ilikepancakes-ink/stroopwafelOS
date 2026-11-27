; fs.asm — a simple in-RAM filesystem for StroopwafelOS.
; Jednostavan fajl sistem u RAM-u.
;
; Why this exists: the shell's file commands (ls, cat, touch, write,
; rm) used to be stubs that printed "(simulated)", and the .exc apps
; had no file I/O at all. A text editor cannot exist on that. This
; is a real filesystem, just a small one: up to 16 files, names up to
; 15 characters, file data in a fixed 256 KiB pool.
;
; Where the data lives: the file table is in .bss (small), and the
; file data lives on the kernel heap (kernel/heap.asm, 1 MiB at
; 0x200000). Each file's entry holds a capacity (the size of its
; heap block) and a data pointer. Deleting a file frees its block
; and overwriting with a bigger file frees the old block and
; allocates a new one, so space is reused — the old bump pool
; leaked both. The heap is clear of the kernel image, of the .exc
; app area (0x30000, stacks at 0x50000) and of everything else.
;
; Persistence: none. Files live for the session; rebooting loses
; them. Real persistence needs a disk driver (ATA PIO or floppy)
; plus FAT12, which is a later milestone — this API is designed so
; the disk backend can replace the pool without changing callers.
;
; Entry layout (28 bytes): name[16] (NUL-padded), size u32,
; capacity u32, data pointer u32. Deleted entries are removed by
; moving the last entry over them (swap-remove), and the data
; block is freed on the heap.
;
; Concurrency: fs_save and fs_delete hold a critical section
; (sysmain_enter_crit) while they update the table and the heap,
; so the timer cannot preempt the CLI task in the middle of one.
; fs_load and fs_list only read, so they do not need one.
;
; Conventions: names are matched exactly (case-sensitive). All
; functions preserve the caller's registers except the documented
; return in EAX. fs_save/fs_load use four .bss temporaries
; (fs_tmp_*) because the kernel is single-threaded here — no
; reentrancy to worry about.

[BITS 32]

global fs_init
global fs_load
global fs_save
global fs_list
global fs_delete
global fs_size

extern kmalloc
extern kfree
extern sysmain_enter_crit
extern sysmain_leave_crit

FS_MAX_FILES equ 16
FS_NAME_LEN equ 16
FS_ENTRY_SIZE equ 28

section .bss
fs_table resb FS_MAX_FILES * FS_ENTRY_SIZE
fs_count resd 1
fs_tmp_len resd 1
fs_tmp_data resd 1
fs_tmp_name resd 1
fs_tmp_ptr resd 1

section .rodata
fs_welcome_name db 'welcome.txt', 0
fs_welcome_data db 'Welcome to StroopwafelOS!', 10
                db 'Type "help" for commands, "nano welcome.txt" to edit this file.', 10, 0
FS_WELCOME_LEN equ $ - fs_welcome_data - 1
fs_readme_name db 'readme.txt', 0
fs_readme_data db 'StroopwafelOS readme.', 10
               db 'A tiny 32-bit OS: 5Desk desktop, Sysmain scheduler, .exc apps.', 10
               db 'Run "nano readme.txt" to edit this file.', 10, 0
FS_README_LEN equ $ - fs_readme_data - 1

section .text

; --- fs_init ---------------------------------------------------------------
; Seed the filesystem with the two default files. Called once from
; _start. (The old code just set file_count to 2 and ls printed
; hardcoded names; now the files are real.)
fs_init:
    pusha
    mov dword [fs_count], 0
    mov esi, fs_welcome_name
    mov edi, fs_welcome_data
    mov ecx, FS_WELCOME_LEN
    call fs_save
    mov esi, fs_readme_name
    mov edi, fs_readme_data
    mov ecx, FS_README_LEN
    call fs_save
    popa
    ret

; --- fs_find ---------------------------------------------------------------
; Internal. ESI = name. Returns EDI = entry pointer, or 0 if absent.
; Preserves every register except EDI (and EAX, which it uses).
fs_find:
    push esi
    push ecx
    push ebx
    mov ecx, [fs_count]
    mov edi, fs_table
.loop:
    test ecx, ecx
    jz .miss
    ; Compare the name: up to 16 bytes, stop at the first NUL (both
    ; bytes 0 means equal) or the first difference.
    push esi
    push edi
    push ecx
    mov ecx, FS_NAME_LEN
.cmp:
    mov al, [esi]
    cmp al, [edi]
    jne .diff
    test al, al
    jz .same
    inc esi
    inc edi
    loop .cmp
.same:
    pop ecx
    pop edi
    pop esi
    pop ebx
    pop ecx
    pop esi
    ret
.diff:
    pop ecx
    pop edi
    pop esi
    add edi, FS_ENTRY_SIZE
    dec ecx
    jmp .loop
.miss:
    xor edi, edi
    pop ebx
    pop ecx
    pop esi
    ret

; --- fs_name_len -----------------------------------------------------------
; Internal. ESI = name. Returns EAX = length (no NUL). Preserves
; ESI and ECX.
fs_name_len:
    push esi
    push ecx
    xor ecx, ecx
.len:
    cmp byte [esi + ecx], 0
    je .done
    inc ecx
    jmp .len
.done:
    mov eax, ecx
    pop ecx
    pop esi
    ret

; --- fs_load ---------------------------------------------------------------
; ESI = name, EDI = buffer, ECX = buffer size.
; Returns EAX = bytes copied, -1 if the file does not exist,
; -2 if the buffer is too small.
fs_load:
    pusha
    mov [fs_tmp_data], edi
    call fs_find
    test edi, edi
    jz .not_found
    mov eax, [edi + 16]         ; size
    cmp eax, ecx
    ja .too_small
    ; Copy size bytes from the file's data to the caller's buffer.
    mov esi, [edi + 24]
    mov edi, [fs_tmp_data]
    mov ecx, eax
    rep movsb
    mov [esp + 28], eax         ; return value: bytes copied
    popa
    ret
.not_found:
    mov dword [esp + 28], -1
    popa
    ret
.too_small:
    mov dword [esp + 28], -2
    popa
    ret

; --- fs_save ---------------------------------------------------------------
; ESI = name, EDI = data, ECX = length. Creates the file or
; overwrites it. Returns EAX = 0 on success, -1 on failure
; (empty name, name too long, too many files, heap full). Holds a
; critical section while it updates the table and the heap. A new
; file allocates its data block on the heap; an overwrite reuses
; the block when the new data fits, else allocates a new block
; and frees the old one (so the old block is never leaked).
fs_save:
    pusha
    call sysmain_enter_crit
    mov [fs_tmp_len], ecx
    mov [fs_tmp_data], edi
    mov [fs_tmp_name], esi
    mov esi, [fs_tmp_name]
    call fs_name_len
    test eax, eax
    jz .fail                    ; empty name
    cmp eax, FS_NAME_LEN - 1
    ja .fail                    ; name too long (max 15 chars)
    mov esi, [fs_tmp_name]
    call fs_find
    test edi, edi
    jnz .exists
    ; New file: need a free slot.
    mov eax, [fs_count]
    cmp eax, FS_MAX_FILES
    jae .fail
    mov eax, [fs_tmp_len]
    call kmalloc
    test eax, eax
    jz .fail
    mov [fs_tmp_ptr], eax
    ; Build the entry at fs_table + fs_count * 28.
    mov ebx, [fs_count]
    imul ebx, FS_ENTRY_SIZE
    add ebx, fs_table
    ; Zero the name field, then copy the name into it.
    push edi
    mov edi, ebx
    mov ecx, FS_NAME_LEN
    xor eax, eax
    rep stosb
    pop edi
    mov esi, [fs_tmp_name]
    mov edi, ebx
    mov ecx, FS_NAME_LEN - 1
.copy_name:
    mov al, [esi]
    test al, al
    jz .name_done
    mov [edi], al
    inc esi
    inc edi
    loop .copy_name
.name_done:
    mov eax, [fs_tmp_len]
    mov [ebx + 16], eax         ; size
    mov [ebx + 20], eax         ; capacity
    mov eax, [fs_tmp_ptr]
    mov [ebx + 24], eax         ; data pointer
    inc dword [fs_count]
    jmp .copy_data
.exists:
    ; Overwrite: reuse the block if it fits, else allocate a new
    ; one and free the old one (allocate first, so a failed
    ; allocation leaves the old file intact).
    mov eax, [edi + 20]         ; capacity
    mov ecx, [fs_tmp_len]
    cmp ecx, eax
    jbe .reuse
    mov eax, [fs_tmp_len]
    call kmalloc
    test eax, eax
    jz .fail
    mov [fs_tmp_ptr], eax
    push edi
    mov eax, [edi + 24]         ; old data block
    call kfree
    pop edi
    mov eax, [fs_tmp_ptr]
    mov [edi + 24], eax         ; new data pointer
    mov eax, [fs_tmp_len]
    mov [edi + 20], eax         ; new capacity
.reuse:
    mov ebx, edi                ; entry pointer
.copy_data:
    mov esi, [fs_tmp_data]
    mov edi, [ebx + 24]
    mov ecx, [fs_tmp_len]
    rep movsb
    mov eax, [fs_tmp_len]
    mov [ebx + 16], eax         ; size
    jmp .ok
.fail:
    call sysmain_leave_crit
    mov dword [esp + 28], -1
    popa
    ret
.ok:
    call sysmain_leave_crit
    mov dword [esp + 28], 0
    popa
    ret

; --- fs_list ---------------------------------------------------------------
; EDI = buffer, ECX = buffer size. Fills the buffer with the file
; names, NUL-separated, double NUL at the end. Returns EAX = the
; number of names written.
fs_list:
    pusha
    xor ebx, ebx                ; names written
    mov edx, [fs_count]
    mov esi, fs_table
.next:
    test edx, edx
    jz .done
    ; Need room for a 15-char name, its NUL, and the final NUL.
    cmp ecx, FS_NAME_LEN + 1
    jb .done
    push esi                    ; entry start
    push edi                    ; buffer position
    mov ecx, FS_NAME_LEN - 1
.copy:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    test al, al
    jz .copied
    loop .copy
    mov byte [edi], 0           ; 15 chars, no NUL yet — add one
    inc edi
.copied:
    mov eax, edi
    sub eax, [esp]              ; bytes written for this name
    pop edi                     ; buffer position (start of name)
    add edi, eax
    sub ecx, eax
    pop esi                     ; entry start
    add esi, FS_ENTRY_SIZE
    inc ebx
    dec edx
    jmp .next
.done:
    cmp ecx, 1
    jb .no_room
    mov byte [edi], 0           ; double NUL terminator
.no_room:
    mov [esp + 28], ebx
    popa
    ret

; --- fs_delete -------------------------------------------------------------
; ESI = name. Returns EAX = 0 on success, -1 if not found. Holds a
; critical section; frees the file's data block on the heap.
fs_delete:
    pusha
    call sysmain_enter_crit
    call fs_find
    test edi, edi
    jz .not_found
    ; Free the data block, then swap-remove the entry.
    push edi
    mov eax, [edi + 24]
    call kfree
    pop edi
    ; Swap-remove: copy the last entry over this one.
    mov eax, [fs_count]
    dec eax
    mov [fs_count], eax
    imul eax, FS_ENTRY_SIZE
    add eax, fs_table            ; EAX = last entry
    cmp eax, edi
    je .done                     ; deleting the last entry already
    push esi
    push edi
    mov esi, eax
    mov ecx, FS_ENTRY_SIZE
    rep movsb
    pop edi
    pop esi
.done:
    call sysmain_leave_crit
    mov dword [esp + 28], 0
    popa
    ret
.not_found:
    call sysmain_leave_crit
    mov dword [esp + 28], -1
    popa
    ret

; --- fs_size ---------------------------------------------------------------
; ESI = name. Returns EAX = size, or -1 if the file does not exist.
fs_size:
    pusha
    call fs_find
    test edi, edi
    jz .not_found
    mov eax, [edi + 16]
    mov [esp + 28], eax
    popa
    ret
.not_found:
    mov dword [esp + 28], -1
    popa
    ret

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
