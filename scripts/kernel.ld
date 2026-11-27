/* StroopwafelOS kernel linker script
 * Jezgro mora biti smešteno na adresu na kojoj ga bootloader učitava.
 * The kernel must be located at the address used by the bootloader.
 */

ENTRY(_start)

SECTIONS
{
    /* Bootloader loads the kernel at 0x8000. */
    . = 0x8000;
    
    /* Text section (code) */
    .text ALIGN(4K) : {
        *(.text)
        *(.text.*)
    }
    
    /* Read-only data */
    .rodata ALIGN(4K) : {
        *(.rodata)
        *(.rodata.*)
    }
    
    /* Initialized data */
    .data ALIGN(4K) : {
        *(.data)
        *(.data.*)
    }
    
    /* Uninitialized data */
    .bss ALIGN(4K) : {
        *(COMMON)
        *(.bss)
        *(.bss.*)
    }
    
    /* Stack section */
    .stack ALIGN(4K) : {
        . += 0x4000; /* 16KB stack */
    }
    
    /* End of kernel */
    kernel_end = .;
}
