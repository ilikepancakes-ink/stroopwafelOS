# StroopwafelOS Makefile
# Glavno pravilo za izgradnju boot sektora i 32-bitnog jezgra.
# Central build rule for the boot sector and 32-bit kernel.

# Tools
ASM = nasm
CC = gcc
ifeq ($(shell uname -s),Darwin)
CC = clang
LD = x86_64-elf-ld
OBJCOPY = x86_64-elf-objcopy
else
LD = ld
OBJCOPY = objcopy
endif
STRIP = strip
QEMU = qemu-system-x86_64

# Directories
BOOT_DIR = boot
KERNEL_DIR = kernel
DRIVERS_DIR = drivers
INCLUDE_DIR = include
SCRIPTS_DIR = scripts
BUILD_DIR = build
GUI_DIR = gui

# Flags
ASM_FLAGS = -f elf32
ifeq ($(shell uname -s),Darwin)
CC_FLAGS = --target=i386-elf -ffreestanding -fno-stack-protector -fno-builtin -nostdlib -nostdinc -Wall -Wextra -fno-pie
else
CC_FLAGS = -m32 -ffreestanding -fno-stack-protector -fno-builtin -nostdlib -nostdinc -Wall -Wextra -fno-pie -ffreestanding
endif
LD_FLAGS = -T $(SCRIPTS_DIR)/kernel.ld -m elf_i386

# Source files
BOOT_SOURCES = $(BOOT_DIR)/boot.asm
KERNEL_SOURCES = $(KERNEL_DIR)/main.asm
C_SOURCES = $(wildcard $(GUI_DIR)/*.c)

# Object files
KERNEL_OBJECTS = $(patsubst %.asm,$(BUILD_DIR)/%.o,$(notdir $(KERNEL_SOURCES)))
C_OBJECTS = $(patsubst %.c,$(BUILD_DIR)/%.o,$(notdir $(C_SOURCES)))

ALL_OBJECTS = $(KERNEL_OBJECTS) $(C_OBJECTS) build/network.o build/sysmain.o build/exc.o build/apps_data.o build/fs.o build/interrupts.o build/heap.o

# .exc apps, built from C++ with tools/excc (see docs/ExcApps.md).
# Defined here, above the rules that use them: make expands explicit
# rule prerequisites when it reads the rule.
APPS_DIR = apps
APPS = $(APPS_DIR)/hello.exc $(APPS_DIR)/counter.exc $(APPS_DIR)/minimal.exc $(APPS_DIR)/nano.exc
EXC_RUNTIME = runtime/exc.h runtime/crt0.S runtime/api_wrappers.S runtime/excrt.cpp tools/exc.ld tools/mkexc.py

# Compile C files
$(BUILD_DIR)/%.o: $(GUI_DIR)/%.c | $(BUILD_DIR)
	$(CC) $(CC_FLAGS) -o $@ -c $<

# Targets
.PHONY: all clean run debug apps

all: $(BUILD_DIR)/femboykernel.img

# Create build directory
$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

# Bootloader
$(BUILD_DIR)/boot.bin: $(BOOT_SOURCES) | $(BUILD_DIR)
	$(ASM) -f bin -o $@ $<

# Kernel objects
$(BUILD_DIR)/main.o: $(KERNEL_DIR)/main.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/network.o: $(KERNEL_DIR)/network.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/sysmain.o: $(KERNEL_DIR)/sysmain.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# .exc app loader (kernel/exc.asm)
$(BUILD_DIR)/exc.o: $(KERNEL_DIR)/exc.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# In-RAM filesystem (kernel/fs.asm)
$(BUILD_DIR)/fs.o: $(KERNEL_DIR)/fs.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# Interrupts: IDT, PIC, PIT (kernel/interrupts.asm)
$(BUILD_DIR)/interrupts.o: $(KERNEL_DIR)/interrupts.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# Kernel heap (kernel/heap.asm)
$(BUILD_DIR)/heap.o: $(KERNEL_DIR)/heap.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# Built-in .exc apps, embedded in the kernel (needs the .exc files)
$(BUILD_DIR)/apps_data.o: $(KERNEL_DIR)/apps_data.asm $(APPS) | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(APPS_DIR)/hello.exc: $(APPS_DIR)/hello.cpp tools/excc $(EXC_RUNTIME)
	./tools/excc $< -o $@

$(APPS_DIR)/counter.exc: $(APPS_DIR)/counter.cpp tools/excc $(EXC_RUNTIME)
	./tools/excc $< -o $@

$(APPS_DIR)/minimal.exc: $(APPS_DIR)/minimal.cpp tools/excc $(EXC_RUNTIME)
	./tools/excc $< -o $@

$(APPS_DIR)/nano.exc: $(APPS_DIR)/nano.cpp tools/excc $(EXC_RUNTIME)
	./tools/excc $< -o $@

# Build just the .exc apps
apps: $(APPS)

$(BUILD_DIR)/memory.o: $(KERNEL_DIR)/memory.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/pci.o: $(KERNEL_DIR)/pci.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/ramtest.o: $(KERNEL_DIR)/ramtest.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/cpu.o: $(KERNEL_DIR)/cpu.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

$(BUILD_DIR)/cli.o: $(KERNEL_DIR)/cli.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# Driver objects
$(BUILD_DIR)/vga.o: $(DRIVERS_DIR)/vga.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# GDT object
$(BUILD_DIR)/gdt.o: $(BOOT_DIR)/gdt.asm | $(BUILD_DIR)
	$(ASM) $(ASM_FLAGS) -o $@ $<

# Create kernel ELF and binary
$(BUILD_DIR)/kernel.elf: $(ALL_OBJECTS) | $(BUILD_DIR)
	$(LD) $(LD_FLAGS) -o $@ $^

$(BUILD_DIR)/kernel.bin: $(BUILD_DIR)/kernel.elf | $(BUILD_DIR)
	$(OBJCOPY) -O binary $< $@

# Create disk image
$(BUILD_DIR)/femboykernel.img: $(BUILD_DIR)/boot.bin $(BUILD_DIR)/kernel.bin | $(BUILD_DIR)
	# Create 1.44MB floppy image
	dd if=/dev/zero of=$@ bs=512 count=2880 2>/dev/null || dd if=/dev/zero of=$@ bs=512 count=2880
	# Write bootloader to first sector
	dd if=$(BUILD_DIR)/boot.bin of=$@ bs=512 count=1 conv=notrunc 2>/dev/null || dd if=$(BUILD_DIR)/boot.bin of=$@ bs=512 count=1 conv=notrunc
	# Write kernel starting at sector 2
	dd if=$(BUILD_DIR)/kernel.bin of=$@ bs=512 seek=1 conv=notrunc 2>/dev/null || dd if=$(BUILD_DIR)/kernel.bin of=$@ bs=512 seek=1 conv=notrunc

# Run in QEMU
run: $(BUILD_DIR)/femboykernel.img
	$(QEMU) -fda $< -m 128M -boot a

# Debug in QEMU
debug: $(BUILD_DIR)/femboykernel.img
	$(QEMU) -fda $< -m 128M -boot a -s -S

# Run with verbose output
verbose: $(BUILD_DIR)/femboykernel.img
	$(QEMU) -fda $< -m 128M -boot a -d int,cpu_reset

# Clean build files
clean:
	rm -rf $(BUILD_DIR)

# Help
help:
	@echo "FemboyKernel Build System"
	@echo "========================"
	@echo ""
	@echo "Targets:"
	@echo "  all     - Build the complete kernel image"
	@echo "  run     - Build and run in QEMU"
	@echo "  debug   - Build and run in QEMU with GDB server"
	@echo "  clean   - Remove all build files"
	@echo "  help    - Show this help message"
	@echo ""
