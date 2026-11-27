# FemboyOS/FemboyKernel Documentation

[Srpski dokument](#dokumentacija-na-srpskom)

## Sections

- [Build](Build.md) - how to build FemboyOS/FemboyKernel
- [Progress](Progress.md) - progress report
- [Commands](Commands.md) - shell command for FemboyKernel/FemboyOS
- [Project root](Project-root.md) - source code explanation
- [5Desk](5Desk.md) - the 5Desk desktop environment (`GUI`)
- [Sysmain](Sysmain.md) - the Sysmain task scheduler (`tasks`): preemptive, PIT timer at 100 Hz, IDT/PIC, critical sections
- [ExcApps](ExcApps.md) - C++ .exc apps and the excc compiler (`open <file>.exc`), the in-RAM filesystem, the kernel heap, and the `nano` editor (`nano [file]`)

> [!TIP]
> If you want to understand the system, read the code.

## Dokumentacija na srpskom

Ovaj direktorijum sadrži tehničku dokumentaciju StroopwafelOS projekta. Dokument [Build](Build.md) opisuje preduslove i naredbe za izgradnju. Dokument [Commands](Commands.md) daje pregled dostupnih naredbi komandne linije. Dokument [Progress](Progress.md) prati trenutno stanje razvoja, dok [Project root](Project-root.md) objašnjava organizaciju izvornog koda.

Preporučeni redosled čitanja je: prvo Build, zatim Project root, pa Commands i na kraju Progress. Dokument [5Desk](5Desk.md) opisuje radno okruženje koje se pokreće komandom `GUI`. Nakon izrade boot sektora i jezgra, `make run` pokreće rezultujuću disketnu sliku u QEMU emulatoru.
