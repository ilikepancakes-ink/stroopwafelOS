# Compiling FemboyOS/FemboyKernel

[Srpski dokument](#izgradnja-na-srpskom)

## Prerequisites

- QEMU (for testing in virtual environment)
- NASM (for compiling .ASM files)
- GCC (for compiling .C files)
- Make (for compiling using the automatic way)

## Building

There are several ways to build FemboyOS/FemboyKernel:

### Using Make

> [!TIP]
> You can also get information by running `make help`

To only compile FemboyOS/FemboyKernel, run:
```bash
make all
```

to compile FemboyOS/FemboyKernel and run it in QEMU, run:
```bash
make run
```

to compile (using debug) FemboyOS/FemboyKernel, run:
```bash
make debug
```

## Izgradnja na srpskom

Izgradnja zahteva NASM asembler, odgovarajući 32-bitni linker i GCC ili kompatibilan Clang kompajler za C modula. Za pokretanje virtuelne mašine potreban je QEMU.

Osnovna naredba je `make all`. Ona sastavlja `boot/boot.asm` u boot sektor, prevodi jezgro i C kompozitor, povezuje ELF fajl i izrađuje 1.44 MB disketnu sliku u `build/femboykernel.img`.

Naredba `make run` prvo obavlja izgradnju, a zatim pokreće sliku u QEMU sa 128 MB RAM-a. `make debug` pokreće isti sistem u debug režimu sa GDB serverom. `make clean` uklanja generisani `build/` direktorijum. `make help` prikazuje sve dostupne Make ciljeve.

Na macOS-u Makefile automatski može koristiti Clang za i386 ELF izlaz i GNU `x86_64-elf-ld` linker. Ostali sistemski alati moraju biti dostupni u `PATH` promenljivoj okruženja.