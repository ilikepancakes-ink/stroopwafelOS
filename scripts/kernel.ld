/* StroopwafelOS kernel linker script
 * Sections are 16-byte aligned, not page aligned: the flat binary
 * must stay under 64 KiB (128 sectors). The bootloader loads it in two
 * BIOS reads — 64 sectors to 0x8000, then 64 sectors to 0x10000 —
 * because one read may not cross the 64 KiB DMA boundary
 * (see boot/boot.asm).
 * Jezgro mora biti smešteno na adresu na kojoj ga bootloader učitava.
 * The kernel must be located at the address used by the bootloader.
 */

ENTRY(_start)

SECTIONS
{
    /* Bootloader loads the kernel at 0x8000. */
    . = 0x8000;
    
    /* Text section (code) */
    .text ALIGN(16) : {
        *(.text)
        *(.text.*)
    }
    
    /* Read-only data */
    .rodata ALIGN(16) : {
        *(.rodata)
        *(.rodata.*)
    }
    
    /* Initialized data */
    .data ALIGN(16) : {
        *(.data)
        *(.data.*)
    }
    
    /* Uninitialized data */
    .bss ALIGN(16) : {
        *(COMMON)
        *(.bss)
        *(.bss.*)
    }
    
    /* Stack section */
    .stack ALIGN(16) : {
        . += 0x4000; /* 16KB stack */
    }
    
    /* End of kernel */
    kernel_end = .;
}
