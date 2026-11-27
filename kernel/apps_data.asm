; apps_data.asm — the built-in .exc apps, embedded in the kernel.
;
; The .exc files are built from apps/*.cpp by tools/excc (see the
; Makefile) and linked into the kernel with incbin. exc_app_table is
; what `open` searches: one 20-byte entry per app — 12 bytes of name
; (NUL-padded, e.g. "hello.exc"), a pointer to the .exc blob, and its
; size in bytes. Add a new app by adding its build rule to the
; Makefile and one entry here.
;
; Note the kernel size: the apps live inside kernel.bin, so they count
; toward the 128-sector (64 KiB) boot load. The three small example
; apps are about 5 KiB together; nano is the big one (~10 KiB).

[BITS 32]

global exc_app_table
global exc_app_count

section .rodata
exc_app_table:
    db 'hello.exc', 0, 0, 0
    dd hello_exc
    dd hello_exc_end - hello_exc
    db 'counter.exc', 0
    dd counter_exc
    dd counter_exc_end - counter_exc
    db 'minimal.exc', 0
    dd minimal_exc
    dd minimal_exc_end - minimal_exc
    db 'nano.exc', 0, 0, 0, 0
    dd nano_exc
    dd nano_exc_end - nano_exc

exc_app_count dd 4

hello_exc:
    incbin "apps/hello.exc"
hello_exc_end:

counter_exc:
    incbin "apps/counter.exc"
counter_exc_end:

minimal_exc:
    incbin "apps/minimal.exc"
minimal_exc_end:

nano_exc:
    incbin "apps/nano.exc"
nano_exc_end:

; The kernel object does not require an executable stack.
section .note.GNU-stack noalloc noexec nowrite progbits
