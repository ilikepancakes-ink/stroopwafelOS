# OS/Kernel progress

[Srpski dokument](#stanje-projekta-na-srpskom)

### Core System
- [x] Basic project structure
- [ ] Bootloader (16-bit -> 32-bit -> 64-bit transition)
- [ ] Kernel entry point with proper initialization
- [ ] GDT/IDT setup for x64 mode
- [ ] Memory management with paging
- [ ] Interrupt handling system

### Hardware Management
- [ ] PCI bus enumeration and device discovery
- [ ] AHCI/SATA controller driver
- [ ] Disk enumeration and identification
- [ ] SMART monitoring and health checks
- [ ] CPU information via CPUID
- [ ] Thermal monitoring (CPU temperature)

### Diagnostic Functions
- [ ] Comprehensive RAM testing with multiple patterns
- [ ] Storage device health monitoring
- [ ] Hardware inventory and reporting
- [ ] Performance monitoring
- [ ] Error detection and logging

### User Interface
- [ ] VGA text output system
- [ ] Command-line interface
- [ ] Interactive diagnostic menu
- [ ] Real-time status display

## Stanje projekta na srpskom

Osnovna struktura projekta je postavljena, bootloader je spojen sa izgradnjom diska i jezgro ima ulaznu tačku na adresi `0x8000`. Trenutna implementacija radi u 32-bitnom zaštitenom režimu; pun prelaz u 64-bitni režim još nije završen.

VGA izlaz i osnovna komandna petlja su prisutni u `kernel/main.asm`. C kompozitor i mrežni stub se nalaze u okviru GUI i mrežnog modula. Kompletnu GDT/IDT podršku, upravljanje memorijom, hardverske drajvere i dijagnostiku treba dovršiti i testirati u virtualnoj mašini.

Stabilnost pokretanja treba proveravati izgradnjom diska i pokretanjem `make run`. Ova sekcija prati planirane funkcije i ne sme se smatrati potvrdom da sve označene stavke rade u stvarnom hardveru.