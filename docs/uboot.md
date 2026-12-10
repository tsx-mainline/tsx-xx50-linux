# Mainline U-Boot for the xx50 panels

One mainline U-Boot binary boots all xx50 panels (i.MX53). It uses the card
layout and the environment of the stock Crestron U-Boot 2009.08 of the
TSS-752. So the slots, the retry counters, the rescue system and the Linux
tools (`tsx-boot-ok`, `tsx-kernel-slots`, `tsx-boot-rescue`,
`image/update-card.sh`, the kernel package) work the same with both U-Boots.
No Crestron boot code is on a card with mainline U-Boot.

The TSS-752 and the TSW-1050 are tested on hardware. See "Hardware checks".

## Parts

The U-Boot source is the fork https://github.com/tsx-mainline/u-boot,
branch `tsx-xx50`: the upstream release (v2026.10) plus the xx50
commits. The branch moves to each new U-Boot release by a rebase. The
board code, the device tree, the DDR setups (`imximage-*.cfg`) and the
default environment are in `board/crestron/xx50` of the fork.

| File | Content |
|---|---|
| `uboot/UBOOT_REV` | The fork, the branch, the base release and the commit that the cards use |
| `uboot/fetch-uboot.sh` | Fetches that commit (shallow) |
| `uboot/build-uboot.sh` | Builds `u-boot-SET.imx` in docker from that commit or from a given checkout |
| `uboot/dcd2imximage.py` | Writes the DCD of a stock card as an `imximage.cfg`, for a new model |
| `image/mkcard.sh --uboot` | Assembles a card image with mainline U-Boot |
| `image/check-card.py --uboot` | Checks a card image without the panel |
| `tsx-uboot-install` | Writes a U-Boot to the card of a running panel (on the panel) |
| `tests/test-uboot-tools.sh`, `tests/test-uboot-install.sh` | Host tests |

## Build

1. Build U-Boot from the commit of `uboot/UBOOT_REV`:
   `uboot/build-uboot.sh <uboot-work> <uboot-out>`
   To build a local checkout of the fork, add `--src <u-boot-dir>`.
2. Build the kernel, the ramdisk, the rescue system and the root file
   system as for the TSS-752 card (see [build.md](build.md)). For a
   TSW-1050:
   - kernel: `kernel/build-kernel.sh` (one build gives `uImage-tss752`
     and `uImage-tsw1050`)
   - ramdisk: `SPLASH_SIZE=1280x800 image/mkinitrd.sh`
   - root file system: `TSX_VARIANT=tsw1050 rootfs/mkrootfs.sh`
3. Assemble the card:
   `image/mkcard.sh --model tsw1050 --uboot <uboot-out>/u-boot-common.imx <kernel-out> <work> <out>`
   Without `--model`, the model is `tss752`.

`build-uboot.sh` sets `SOURCE_DATE_EPOCH` to the commit time, so two
builds of one commit give the same `u-boot-common.imx`. To change U-Boot,
commit to the branch `tsx-xx50` of the fork, then put the new commit in
`uboot/UBOOT_REV`.

## Card layout

The layout of the stock TSS-752 card (README.md, "Card layout"):

| Card offset | Size | Content |
|---|---|---|
| 0x000000 | 512 B | MBR, disk id 0x7458a050 |
| 0x000400 | at most 0xbfc00 | `u-boot.imx`: IVT, boot data, DCD, U-Boot (about 363 KiB) |
| 0x0c0000 | 128 KiB | The environment, one copy (CRC32, then the variables) |
| 0x100000, 0x200000 | 384 KiB read | `uInitrd`, normal and golden slot |
| 0x300000 | 5 MiB | The rescue system |
| 0x800000, 0xc00000 | 4 MiB read | `uImage` (zImage with the board DTB appended), normal and golden slot |
| 16 MiB | 64 MiB | p1 FAT16 `TSXLOG` |
| 80 MiB | | p2 ext4 `tsxroot`, then p3 ext4 `tsxdata` |

U-Boot reads the kernel to 0x70800000 and the ramdisk to 0x70d00000, as the
stock U-Boot. `bootm` copies the zImage to 0x71000000 and leaves the
ramdisk where it is. The kernel gets ATAGs: the two memory banks and the
ramdisk. The decompressor merges them into the appended DTB. The kernel
uses its own fixed command line.

## Boot flow

1. The boot ROM runs the DCD and loads `u-boot.imx`.
2. U-Boot reads the product straps (GPIO6_7 to GPIO6_12) and selects the
   model: 0x26 TSS-752, 0x2f TSW-1050. For another value, it drives no
   board GPIO and boots the card as usual.
3. It turns on the FEC power and resets the PHY. On the TSW-1050 it also
   turns on the backlight. On the TSS-752 the screen stays dark until the
   ramdisk shows the splash.
4. It sets the MAC (see "MAC address"), runs the retry counters (see
   "Retry counters") and saves the environment.
5. `tsx_load` reads the kernel and the ramdisk of the selected slots.
6. `tsx_log` writes `UBOOT.TXT` to TSXLOG: the model, the product ID, the
   PMIC values, the MAC source, the slot, the counters and the load result.
7. `bootm` starts the kernel. If the load or `bootm` fails, U-Boot writes
   `UBOOTERR.TXT` and restarts the panel after 10 s. The retry counters
   then select the golden slots after two failures of the normal slots.

`bootdelay` is -2: U-Boot does not stop for a key on the serial port.
U-Boot does not start the watchdog, as the stock U-Boot. It turns off the
power-down counter of the watchdogs (16 s after reset).

## Retry counters

U-Boot uses the rules of the stock U-Boot, with the same variables. See
README.md, "Boot path". `tsx-boot-ok` sets `boot_retry=8` and
`golden_boot_retry=0` after a good boot of the normal slots. After two
failed boots, U-Boot boots the golden slots with `golden=1`, and the
ramdisk starts the rescue system.

## Environment

A card that changed from the stock U-Boot keeps its environment: the MAC,
`tsid`, `product_name`, `lan_hostname` and the counters. Mainline U-Boot
ignores the stock boot variables (`bootcmd`, `bootdelay`, `bootcmd_SD2`).
It takes its own boot variables from its default environment at each
start and does not save them. So the stock U-Boot can boot the card again
after `tsx-uboot-install --restore`.

A new card gets the default environment of the build (`mkcard.sh --uboot`):
the counters at 0, no MAC. At the first start, U-Boot adds `ethaddr`,
`product_name` (for example `TSW-1050`) and `lan_hostname` and saves the
environment. Linux reads these values (`rootfs/overlay/usr/local/lib/tsx/board.sh`).

The variables that start with `tsx_` are for the boot and `UBOOT.TXT`
only. U-Boot removes them before it saves the environment.

## MAC address

U-Boot takes the MAC of the panel from the IIM fuses when they hold a valid
one, else from the board EEPROM (M24M01, I2C2 0x54: magic 0xdeadbabe at 0,
the MAC at 0x10). The fuses of the known panels are blank. On a TSS-752 the
EEPROM holds the same MAC as `ethaddr` of the stock environment.

`ethaddr` follows the MAC of the panel. If a card moves to another panel,
U-Boot writes the MAC of that panel to `ethaddr` and a new `lan_hostname`.
If the panel gives no MAC, `ethaddr` stays as it is. `UBOOT.TXT` shows the
source in `tsx_mac_src`.

## DDR setup

One DCD serves all panels (`imximage-common.cfg`). U-Boot keeps the clocks
of the boot ROM (DDR at 333 MHz). The set has the longer timings of the
two stock sets (TSS-752 and TSW-1050) and, for each byte, the read and
write delay half way between them. The header of the file has the
comparison. `build-uboot.sh --ddr tss752` or `--ddr tsw1050` builds the DCD
of one stock card, for a comparison on that model only.

## Change a running panel to mainline U-Boot

The card keeps its environment, its slots and its partitions. Only the
range 0x400 to the end of U-Boot changes.

1. Copy `u-boot-common.imx` to the panel.
2. Run `tsx-uboot-install u-boot-common.imx`.
3. Make sure that the script shows "read-back OK".
4. Run `reboot`.
5. Read `/mnt/tsxlog/UBOOT.TXT`: `tsx_model` and `tsx_mac_src` must have
   a value, and `tsx_stage` must be `bootm`.

The script saves the old range to `/root/tsx-uboot-saved-<time>.bin`. To go
back to the old U-Boot, run `tsx-uboot-install --restore <that file>`.

A TSW-1050 has no stock card with this layout. Write a card image
(`mkcard.sh --model tsw1050 --uboot`), or write the raw area of such an
image (0x400 to 16 MiB) from the running panel.

## Restore

If the panel does not start after a U-Boot change, U-Boot cannot help. Write
the card on a PC:

1. Remove the card from the panel and put it in a card reader.
2. Write the saved first 16 MiB of the card (a backup made before the
   change): `sudo dd if=card-16mib.bin of=/dev/sdX bs=1M conv=fsync`
3. Put the card back and start the panel.

A full card image (`mkcard.sh`) also works, but it replaces the data
partition.

## Hardware checks

TSS-752 (a card of the stock U-Boot, only U-Boot replaced):

| Test | Result |
|---|---|
| Normal boot after the change to mainline U-Boot | Boots, env kept, `tsx_mac_src=eeprom` (the EEPROM MAC is the env MAC), Ethernet with the same MAC and address |
| Common DCD | Boots, memory test without errors |
| `tsx-boot-ok` | Writes `boot_retry=8` after each normal boot |
| Kernel slot update (`tsx-kernel-slots restore`, `write`, `promote`) | The new kernel boots from the normal slots |
| Bad kernel image in the normal slot | Two restarts (`bootm` fails), then the golden slots and the rescue system, about 46 s from `reboot` to SSH |
| `tsx-boot-mainline` in the rescue system | Back to the normal system |
| `tsx-boot-rescue --golden` | The rescue system, about 26 s to SSH |
| `tsx-uboot-install` of a newer build | Read-back OK, the new U-Boot boots |

TSW-1050 (the raw area 0x400 to 16 MiB written from the running panel, the
partitions kept):

| Test | Result |
|---|---|
| Start with the default env | Product ID 0x2f, `tsx_mac_src=eeprom`, U-Boot adds `ethaddr`, `product_name=TSW-1050` and `lan_hostname`. Ethernet keeps its address. |
| Common DCD | Boots, memory test without errors |
| `tsx-boot-ok` | Writes `boot_retry=8` after a normal boot |
| `tsx-boot-rescue --golden` | The rescue system with the same address |
| `tsx-uboot-install` of a newer build | Read-back OK, the new U-Boot boots |

The rescue system has its own copy of `tsx-boot-ok`. The copy of a rescue
system from release 0.3.8 refuses the env of a card with a new env
(no `bootcmd_SD2`), so `tsx-boot-mainline` stops there. Build the rescue
system with `image/mkrescue.sh` of this repository for such a card.
