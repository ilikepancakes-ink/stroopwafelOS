# StroopwafelOS

[Srpski opis](#srpski-opis)

<!--
StroopwafelOS je mali 32-bitni x86 boot system. `make all`
izgradi boot sektor i disk sliku u `build/`.
StroopwafelOS is a small 32-bit x86 boot system. `make all`
builds the boot sector and disk image in `build/`.
-->

<div align="center">
  <!-- Badges -->
  <p>
    <a href="https://github.com/ilikepancakes/femboykernel/">
      <img src="https://img.shields.io/github/languages/top/ilikepancakes-ink/femboykernel?logo=pastebin&label=" alt="Most used language">
    </a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-OSOSL%201.0-blue.svg" alt="License: OSOSL 1.0"></a>
    <a href="docs/Main.md"><img src="https://img.shields.io/badge/docs-available-brightgreen.svg" alt="Docs"></a>
    <img src="https://img.shields.io/badge/platform-x86__64-lightgrey.svg" alt="Platform: x86_64">
  </p>
</div>

A OS written from scratch in x86 ASM with advanced hardware management and diagnostic capabilities.

## Docs

All docs live in [`docs/`](docs/Main.md).

Licensed under the Open Source Operating System License, v1.0. See [LICENSE](LICENSE) for the full text.

## Srpski opis

StroopwafelOS je operativni sistem napravljen od nule za arhitekturu x86 u asembleru i C jeziku. Projekat sadrži bootloader koji se pokreće u 16-bitnom BIOS režimu, prelazi u 32-bitni zaštiteni režim i prebacuje izvršavanje na jezgro.

Jezgro u direktorijumu `kernel/` obezbeđuje VGA tekstualni prikaz, komandnu liniju i osnovne hardverske module. Grafički deo se nalazi u `gui/`: komanda `GUI` pokreće radno okruženje 5Desk (prozori, pokretač, radni prostori, teme), opisano u [docs/5Desk.md](docs/5Desk.md). C++ aplikacije sa ekstenzijom `.exc` pišu se u `apps/`, kompajliraju alatom `tools/excc` i pokreću komandom `open <fajl>.exc`, opisano u [docs/ExcApps.md](docs/ExcApps.md). Fajl sistem u RAM-u (`kernel/fs.asm`) čuva do 16 fajlova, a podrazumevani sistemski editor `nano` (`apps/nano.cpp`) se pokreće komandom `nano [fajl]`. Zajednički asembler fajlovi i konstante nalaze se u `include/`.

Za izgradnju koristi se `make all`; rezultat se nalazi u `build/femboykernel.img`. Slika se može pokrenuti u QEMU: `make run`. Detaljni koraci i opis alata nalaze se u [dokumentaciji](docs/Main.md).
