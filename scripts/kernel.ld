/* StroopwafelOS kernel linker script
 * Sections are 16-byte aligned, not page aligned: the flat binary
 * must stay under 32 KiB so one BIOS disk read at 0x8000 does not
 * cross the 64 KiB DMA boundary (see boot/boot.asm).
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
