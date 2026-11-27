; heap.asm — kernel heap (dinamička memorija jezgra).
; A simple first-fit heap allocator for the kernel.
;
; Why this exists: until now the kernel only had static buffers in
; .bss and the filesystem's fixed bump pool. A bump pool never gives
; memory back — deleting a file leaked its data forever, and
; overwriting a file with a bigger one leaked the old chunk. A real
; OS reuses freed memory. This heap does: kmalloc finds a free
; block, splits it when it is much bigger than the request, and
; kfree returns a block and coalesces it with its free neighbours.
;
; Layout: the heap is 1 MiB at a fixed address, 0x200000 (2 MiB).
; That is clear of the kernel image, of the .exc app area (0x30000,
; stacks at 0x50000) and of the old filesystem pool at 0x100000
; (which the filesystem no longer uses — it allocates from here
; now). The machine has 128 MB, so 2 MiB is free and safe.
;
; Block header (16 bytes, at the start of every block):
;   +0  size  total block size in bytes, including the header
;   +4  free  1 = free, 0 = in use
;   +8  next  pointer to the next block in address order (0 = last)
;   +12 prev  pointer to the previous block (0 = first)
; Blocks are kept in one doubly-linked list in address order, so
; coalescing is a matter of looking at the neighbours.
;
; Concurrency: there is none to worry about yet — only the CLI
; task calls the filesystem, which is the heap's only user, and it
; holds a critical section (sysmain_enter_crit) while it does so.
; If a second task ever allocates, it must hold one too.
;
; Conventions: kmalloc(EAX = bytes) returns EAX = payload pointer
; or 0 when the heap is full; it preserves every register except
; EAX. kfree(EAX = payload pointer) preserves every register
; (freeing 0 is a no-op). heap_free_bytes() returns EAX = the free
; payload bytes, preserving every register except EAX.

[BITS 32]

global heap_init
global kmalloc
global kfree
global heap_free_bytes

HEAP_BASE equ 0x200000
HEAP_SIZE equ 0x100000          ; 1 MiB
HEAP_HDR equ 16                 ; header size
HEAP_MIN_BLOCK equ 32           ; smallest block worth splitting off

; Header offsets.
HDR_SIZE equ 0
HDR_FREE equ 4
HDR_NEXT equ 8
HDR_PREV equ 12

section .bss
heap_start resd 1

section .text

; --- heap_init -------------------------------------------------------------
; One free block covering the whole heap. Called once from _start,
; before fs_init (the filesystem allocates from the heap).
heap_init:
    pusha
    mov dword [heap_start], HEAP_BASE
    mov eax, HEAP_BASE
    mov dword [eax + HDR_SIZE], HEAP_SIZE
    mov dword [eax + HDR_FREE], 1
    mov dword [eax + HDR_NEXT], 0
    mov dword [eax + HDR_PREV], 0
    popa
    ret

; --- kmalloc ---------------------------------------------------------------
; EAX = bytes wanted. Returns EAX = payload pointer, or 0 when no
; free block is big enough. Preserves every register except EAX.
kmalloc:
    pusha
    ; Round the request up to a multiple of 4 and add the header.
    add eax, HEAP_HDR + 3
    and eax, ~3
    cmp eax, HEAP_MIN_BLOCK
    jae .size_ok
    mov eax, HEAP_MIN_BLOCK
.size_ok:
    mov [esp + 28], eax         ; keep the wanted size (pusha's EAX slot)
    ; First-fit scan from the start of the heap.
    mov ebx, [heap_start]
.scan:
    test ebx, ebx
    jz .nomem
    cmp dword [ebx + HDR_FREE], 0
    je .next
    mov eax, [esp + 28]
    cmp [ebx + HDR_SIZE], eax
    jae .found
.next:
    mov ebx, [ebx + HDR_NEXT]
    jmp .scan
.found:
    ; EBX = free block, EAX = wanted size. Split it when the
    ; leftover is big enough to be a block of its own.
    mov eax, [ebx + HDR_SIZE]
    sub eax, [esp + 28]         ; EAX = leftover
    cmp eax, HEAP_MIN_BLOCK
    jb .no_split
    ; New free block at EBX + wanted size.
    mov ecx, [esp + 28]
    mov edx, ebx
    add edx, ecx                ; EDX = new block
    mov [edx + HDR_SIZE], eax
    mov dword [edx + HDR_FREE], 1
    mov eax, [ebx + HDR_NEXT]
    mov [edx + HDR_NEXT], eax
    mov [edx + HDR_PREV], ebx
    test eax, eax
    jz .split_link
    mov [eax + HDR_PREV], edx
.split_link:
    mov [ebx + HDR_NEXT], edx
    mov eax, [esp + 28]
    mov [ebx + HDR_SIZE], eax
.no_split:
    mov dword [ebx + HDR_FREE], 0
    lea eax, [ebx + HEAP_HDR]   ; payload pointer
    mov [esp + 28], eax
    popa
    ret
.nomem:
    mov dword [esp + 28], 0
    popa
    ret

; --- kfree -----------------------------------------------------------------
; EAX = payload pointer (or 0, which is a no-op). Returns the block
; and coalesces it with free neighbours. Preserves all registers.
kfree:
    pusha
    test eax, eax
    jz .done
    sub eax, HEAP_HDR           ; EAX = block header
    mov dword [eax + HDR_FREE], 1
    ; Coalesce with the next block when it is free.
    mov ebx, [eax + HDR_NEXT]
    test ebx, ebx
    jz .coalesce_prev
    cmp dword [ebx + HDR_FREE], 0
    je .coalesce_prev
    mov ecx, [ebx + HDR_SIZE]
    add [eax + HDR_SIZE], ecx
    mov ecx, [ebx + HDR_NEXT]
    mov [eax + HDR_NEXT], ecx
    test ecx, ecx
    jz .coalesce_prev
    mov [ecx + HDR_PREV], eax
.coalesce_prev:
    ; Coalesce with the previous block when it is free.
    mov ebx, [eax + HDR_PREV]
    test ebx, ebx
    jz .done
    cmp dword [ebx + HDR_FREE], 0
    je .done
    mov ecx, [eax + HDR_SIZE]
    add [ebx + HDR_SIZE], ecx
    mov ecx, [eax + HDR_NEXT]
    mov [ebx + HDR_NEXT], ecx
    test ecx, ecx
    jz .done
    mov [ecx + HDR_PREV], ebx
.done:
    popa
    ret

; --- heap_free_bytes -------------------------------------------------------
; Returns EAX = the free payload bytes in the heap (free block
; sizes minus their headers). Preserves every register except EAX.
heap_free_bytes:
    pusha
    xor eax, eax
    mov ebx, [heap_start]
.loop:
    test ebx, ebx
    jz .done
    cmp dword [ebx + HDR_FREE], 0
    je .next
    mov ecx, [ebx + HDR_SIZE]
    sub ecx, HEAP_HDR
    add eax, ecx
.next:
    mov ebx, [ebx + HDR_NEXT]
    jmp .loop
.done:
    mov [esp + 28], eax
    popa
    ret

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
