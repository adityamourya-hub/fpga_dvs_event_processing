# make APP=../work/app      builds $(APP)/firmware.{elf,hex} using $(APP)/app.h
APP    ?= ../work/app
CROSS  ?= riscv64-unknown-elf-
CFLAGS := -march=rv32i -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -fno-builtin -nostdlib -nostartfiles \
          -Wl,--build-id=none -Wl,--no-warn-rwx-segments -I$(APP)

$(APP)/firmware.hex: start.S main.c link.ld makehex.py $(APP)/app.h
	$(CROSS)gcc $(CFLAGS) -T link.ld -o $(APP)/firmware.elf start.S main.c
	$(CROSS)objcopy -O binary $(APP)/firmware.elf $(APP)/firmware.bin
	$(CROSS)size $(APP)/firmware.elf
	python3 makehex.py $(APP)/firmware.bin 2048 > $@
