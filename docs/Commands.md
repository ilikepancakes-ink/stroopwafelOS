# Shell commands for FemboyOS/FemboyKernel

[Srpski dokument](#komandna-linija-na-srpskom)

## Commands

Once booted, the kernel provides these diagnostic commands:
- `disks` - List all storage devices
- `smart <device>` - Show SMART data for device
- `ramtest` - Run comprehensive RAM tests
- `cpuinfo` - Display CPU information
- `thermal` - Show CPU temperature
- `pci` - List PCI devices
- `meminfo` - Display memory information
- `help` - Show all commands

## Komandna linija na srpskom

Nakon uspešnog pokretanja, StroopwafelOS jezgro prihvata tekstualne komande. `disks` ispisuje pronađene skladišne uređaje, `smart` prikazuje SMART podatke za izabrani uređaj, a `ramtest` proverava RAM kroz više obrazaca podataka.

`cpuinfo` čita i prikazuje informacije procesora preko CPUID-a. `thermal` pokazuje temperaturu procesora kada je podržano, `pci` navodi PCI uređaje, a `meminfo` prikazuje informacije o memoriji. `help` ispisuje kompletan spisak dostupnih komandi.

Na vrhu dokumenta postoji veza koja vodi nazad do ovog srpskog dela. Nazivi i argumenti komandi moraju tačno da odgovaraju implementaciji jezgra.