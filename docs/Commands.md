# Shell commands for StroopwafelOS

[Srpski dokument](#komandna-linija-na-srpskom)

## Commands

Once booted, the kernel's command loop in `kernel/main.asm` recognizes these commands. Matching is exact and case-sensitive, and no command takes an argument — the whole line must match exactly:

- `help` - Show all commands
- `clear` - Clear the screen
- `version` - Show the OS version
- `listdisk` - List detected drives
- `sysinfo` - Show system information
- `ls` / `dir` - List files
- `pwd` - Show the working directory
- `date` - Show the date
- `time` - Show the time
- `uptime` - Show uptime
- `whoami` - Show the current user
- `echo` - Print an empty line
- `reboot` - Reboot the system
- `shutdown` - Shut down
- `touch` - Print a demo "file created" message
- `cat` - Print a demo file message
- `write` - Print a demo "file written" message
- `rm` - Not implemented (prints a message)
- `mkdir` - Not implemented (prints a message)
- `GUI` - Start the graphical interface
- `setupGUI` - Configure GUI mode
- `network` - Tries network management, but always reports an unknown subcommand, because the dispatch never passes it an argument

The `help` text in the kernel lists `echo [text]`, `touch [file]`, `cat [file]`, `write [file] [content]` and `network [status|dhcp|devices]`, but the dispatch matches the whole line exactly, so those commands only work as bare words and their arguments are never passed. `network`'s own parser (`kernel/network.asm`) would accept `status`, `dhcp` and `devices`, but it is unreachable with an argument — bare `network` always falls through to "Unknown network subcommand."

Not available at the prompt: `disks`, `smart`, `ramtest`, `cpuinfo`, `thermal`, `pci`, `meminfo`. Those live in `kernel/cli.asm`, `kernel/pci.asm` and the other kernel modules, which have build rules in the Makefile but are not in `ALL_OBJECTS` and are therefore not linked into the kernel.

## Komandna linija na srpskom

Nakon uspešnog pokretanja, StroopwafelOS jezgro prihvata tekstualne komande iz `kernel/main.asm`. Poređenje je tačno i osetljivo na velika i mala slova, a nijedna komanda ne prihvata argument — cela uneta linija mora tačno da se poklopi.

Dostupne komande su: `help`, `clear`, `version`, `listdisk`, `sysinfo`, `ls`/`dir`, `pwd`, `date`, `time`, `uptime`, `whoami`, `echo`, `reboot`, `shutdown`, `touch`, `cat`, `write`, `rm`, `mkdir`, `GUI`, `setupGUI` i `network`.

Komande `touch`, `cat` i `write` samo ispisuju unapred pripremljene poruke, a `rm` i `mkdir` javljaju da nisu implementirane. Tekst komande `help` u jezgru navodi argumente poput `echo [tekst]` i `network [status|dhcp|devices]`, ali ih petlja za komande ne prihvata jer upoređuje celu unetu liniju. Samo `network` bez argumenta uvek javlja nepoznatu potkomandu, iako bi njegov parser u `kernel/network.asm` prihvatio `status`, `dhcp` i `devices` da mu argument ikada stigne.

Komande `disks`, `smart`, `ramtest`, `cpuinfo`, `thermal`, `pci` i `meminfo` nisu dostupne na komandnoj liniji. Nalaze se u modulima `kernel/cli.asm`, `kernel/pci.asm` i sličnim fajlovima, koji se ne povezuju u jezgro jer nisu u `ALL_OBJECTS` u Makefile-u.

Veza na vrhu dokumenta vodi do ovog srpskog dela. Nazivi komandi moraju tačno da odgovaraju implementaciji jezgra.
