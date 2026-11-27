/* exc.ld — linker script for StroopwafelOS .exc apps.
 *
 * Apps are flat binaries loaded at 0x30000 (see kernel/exc.asm).
 * _start is the first thing in .text (crt0.o is linked first), so the
 * payload starts at the entry point and entry_offset is 0.
 * .bss is not in the file; crt0.S zeroes it using __bss_start/end.
 * .init_array holds the global constructors __exc_init() runs.
 */

ENTRY(_start)

SECTIONS
{
    . = 0x30000;

    .text : {
        *(.text)
        *(.text.*)
    }

    .rodata : {
        *(.rodata)
        *(.rodata.*)
    }

    .data : {
        *(.data)
        *(.data.*)
    }

    .init_array : {
        __init_array_start = .;
        *(.init_array)
        *(.init_array.*)
        __init_array_end = .;
    }

    .bss : {
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        __bss_end = .;
    }
}
