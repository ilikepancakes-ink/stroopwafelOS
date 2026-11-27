# FemboyOS/FemboyKernel Project Root

[Srpski dokument](#struktura-projekta-na-srpskom)

## Introduction

This document is talking about FemboyOS (Operating System) and FemboyKernel (Kernel) source code root. Explaning the structure of FemboyOS/FemboyKernel.

```
femboykernel/
├── boot/           # Bootloader code
│   ├── boot.asm    # Main bootloader
│   └── gdt.asm     # GDT setup
├── kernel/         # Kernel source code
│   ├── main.asm    # Kernel entry point
│   ├── memory.asm  # Memory management
│   ├── interrupts.asm # Interrupt handlers
│   ├── pci.asm     # PCI bus functions
│   ├── ahci.asm    # SATA/AHCI driver
│   ├── smart.asm   # SMART monitoring
│   ├── ramtest.asm # RAM testing functions
│   ├── cpu.asm     # CPU information
│   ├── thermal.asm # Temperature monitoring
│   └── cli.asm     # Command interface
├── drivers/        # Hardware drivers
│   ├── vga.asm     # VGA text output
│   └── keyboard.asm # Keyboard input
├── include/        # Assembly include files
│   ├── constants.inc # System constants
│   ├── macros.inc   # Useful macros
│   └── structs.inc  # Data structures
├── build/          # Build output
└── scripts/        # Build scripts
    ├── Makefile    # Build system
    └── kernel.ld   # Linker script
```

## Struktura projekta na srpskom

Direktorijum `boot/` sadrži BIOS bootloader i GDT opisnike potrebne za prelazak u zaštiteni režim. `kernel/` sadrži ulaz jezgra, komandnu liniju i module za memoriju, prekide, PCI, RAM testove, procesor i mrežu. `drivers/` treba da sadrži hardverske drajvere, dok `gui/` sadrži C implementaciju grafičkog kompozitora.

Direktorijum `include/` čuva asembler konstante i makroe. `scripts/kernel.ld` određuje položaj i raspored ELF sekcija jezgra, a `Makefile` automatizuje prevod, povezivanje i izradu diska. Sadržaj `build/` je generisan i obično ne treba čuvati kao izvorni fajl.

U trenutnoj izgradnji jezgro se povezuje sa bootloaderom na adresu `0x8000`. Pri dodavanju novog modula potrebno ga je registrovati u Makefile-u i proveriti da učitani simboli odgovaraju oznakama deklarisanim u asembleru i C kodu.