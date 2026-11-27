# Shell commands for StroopwafelOS

[Srpski dokument](#komandna-linija-na-srpskom)

## Commands

Once booted, the kernel's command loop in `kernel/main.asm` recognizes these commands. Matching is exact and case-sensitive, except for the commands that take arguments — those match the command word on its own or followed by a space (`cmd_match` in `kernel/main.asm`):

- `help` - Show all commands
- `clear` - Clear the screen
- `version` - Show the OS version
- `listdisk` - List detected drives
- `sysinfo` - Show system information: OS/kernel/arch/CPU, real RAM size from CMOS, kernel heap free bytes, and real uptime
- `ls` / `dir` - List files (real: reads the in-RAM filesystem)
- `pwd` - Show the working directory
- `date` - Show the date
- `time` - Show the time
- `uptime` - Show uptime (real: days/hours/minutes/seconds from the 100 Hz PIT tick count)
- `whoami` - Show the current user
- `echo [text]` - Print the text (or an empty line)
- `reboot` - Reboot the system (real: keyboard-controller reset, port 0x64 command 0xFE — the machine resets and boots again)
- `shutdown` - Shut down (real: ACPI poweroff via the PM1a control register, read from the PIIX4 PMBA — powers the machine off; on hardware where the PMBA is not programmed it falls back to halting)
- `touch <file>` - Create an empty file in the in-RAM filesystem
- `cat <file>` - Print a file's contents
- `write <file> <content>` - Write text into a file (create or overwrite)
- `rm <file>` - Delete a file
- `mkdir` - Not implemented (directories are not supported yet)
- `nano [file]` - The nano-like text editor (a default system binary). `nano` alone starts a new file. See [ExcApps](ExcApps.md).
- `GUI` - Start the 5Desk desktop (runs as a Sysmain task)
- `setupGUI` - Configure GUI mode
- `tasks` - List Sysmain tasks, with states, priorities, ticks and monitor/net cycle counters
- `open <file>.exc [args]` - Run a .exc app (e.g. `open hello.exc`, `open nano.exc welcome.txt`). The dispatch prefix-matches `open ` and passes the rest as the app name plus arguments, like `network <subcommand>`. See [ExcApps](ExcApps.md).
- `network [status|dhcp|devices]` - Network management. The dispatch prefix-matches `network ` (8 chars) before the exact check, so the subcommand reaches the parser in `kernel/network.asm`; bare `network` still reports an unknown subcommand.

The filesystem behind `ls`, `cat`, `touch`, `write`, `rm` and
nano is real now (`kernel/fs.asm`): up to 16 files, names up to 15
characters, 256 KiB of data in a pool at 0x100000, seeded with
`welcome.txt` and `readme.txt`. Files live for the session; a
reboot loses them — there is no disk persistence yet.

Not available at the prompt: `disks`, `smart`, `ramtest`, `cpuinfo`, `thermal`, `pci`, `meminfo`. Those live in `kernel/cli.asm`, `kernel/pci.asm` and the other kernel modules, which have build rules in the Makefile but are not in `ALL_OBJECTS` and are therefore not linked into the kernel.

## Komandna linija na srpskom

Nakon uspešnog pokretanja, StroopwafelOS jezgro prihvata tekstualne komande iz `kernel/main.asm`. Poređenje je tačno i osetljivo na velika i mala slova, osim za komande koje prihvataju argumente — one se poklapaju sa rečju komande samom ili praćenom razmakom (`cmd_match` u `kernel/main.asm`).

Dostupne komande su: `help`, `clear`, `version`, `listdisk`, `sysinfo`, `ls`/`dir`, `pwd`, `date`, `time`, `uptime`, `whoami`, `echo [tekst]`, `reboot`, `shutdown`, `touch <fajl>`, `cat <fajl>`, `write <fajl> <sadržaj>`, `rm <fajl>`, `mkdir`, `nano [fajl]`, `GUI`, `setupGUI`, `tasks`, `network` i `open <fajl>.exc [argumenti]`. Komanda `tasks` prikazuje tabelu Sysmain zadataka (stanje, prioritet, tikovi, brojači ciklusa). Komanda `open` prihvata argumente i pokreće .exc aplikaciju, a `nano` je podrazumevani sistemski editor teksta.

Komande `touch`, `cat`, `write` i `rm` rade sa pravim fajl sistemom u RAM-u (`kernel/fs.asm`, do 16 fajlova, 256 KiB podataka), koji počinje sa `welcome.txt` i `readme.txt`; fajlovi nestaju posle restarta. `mkdir` i dalje nije implementiran jer direktorijumi nisu podržani.

Komande `disks`, `smart`, `ramtest`, `cpuinfo`, `thermal`, `pci` i `meminfo` nisu dostupne na komandnoj liniji. Nalaze se u modulima `kernel/cli.asm`, `kernel/pci.asm` i sličnim fajlovima, koji se ne povezuju u jezgro jer nisu u `ALL_OBJECTS` u Makefile-u.

Veza na vrhu dokumenta vodi do ovog srpskog dela. Nazivi komandi moraju tačno da odgovaraju implementaciji jezgra.
