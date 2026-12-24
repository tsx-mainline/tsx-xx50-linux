# tsx-xx50-linux

Mainline Linux for the Crestron xx50 touch panels (NXP i.MX53, one
Cortex-A8 core). The supported panels are the TSS-752 and the TSW-1050. The
panel starts from an SD card. U-Boot on the card starts a mainline 6.18
kernel and an Alpine armv7 root file system. The root file system has the
shared TSX userland (tsx-linux-common), the xx50 board layer and, by the
profile, the panel app. The profile tessera (default) runs Tessera, which
shows Home Assistant tiles on the screen with no browser. The profile
console is a minimal system with a text login, for users who install their
own software ([docs/install.md](docs/install.md), "Choose the profile").

The card image does not change the panel. To go back to the Crestron
firmware, put the stock SD card back in the panel.

## What works

The table shows the TSS-752. The TSW-1050 has the same boot chain. Its parts and
their status are in [docs/hardware.md](docs/hardware.md), "TSW-1050", and in
[docs/compatibility.md](docs/compatibility.md).

| Part | Status |
|---|---|
| Boot | U-Boot starts the kernel and the ramdisk from the raw slots of the card. |
| Boot splash | The TSX splash shows 1.6 s after the kernel start and stays until the panel app shows its first frame. |
| Ethernet | 100 Mbit, the MAC address of the panel, DHCP, ssh, NTP. |
| Display | 800x480, DRM/KMS (`imx-drm`), PWM backlight. |
| Touch | FT5x06, five fingers. |
| Touch keys | Five keys right of the screen: `KEY_F13` to `KEY_F17`. |
| Light bars | Two RGB light bars (TLC59116), as multicolor LED devices. Blue is not checked by eye. |
| CPU frequency | 167 MHz to 1 GHz, `cpufreq-dt` with the vendor operating points. |
| GPU | Z430 (Adreno 200) with `drm/msm` and Mesa freedreno, OpenGL ES 2.0. |
| Audio playback | TLV320AIC3204 codec and the speaker amplifier, tested by ear. One volume for the setup page, Home Assistant and the settings overlay. The Sendspin player for Music Assistant is an optional package. |
| Audio capture | The digital microphone, tested at 16 kHz. No voice service uses it. |
| Panel app | Tessera: tiles, pages, camera tiles with a live view, screen standby, the light bars and the keys as Home Assistant entities. The Tessera add-on in Home Assistant sets the layout. See [docs/tessera.md](docs/tessera.md). |
| Setup page | Log in with Home Assistant or the pairing code on the screen, the panel settings, live screen and light controls. |
| Rescue system | Starts after two failed boots, from `tsx-boot-rescue`, from a `RESCUE` file on TSXLOG or with a touch held for 3 s at the boot splash. ssh login, repair tools, backup of the panel data. See [docs/recovery.md](docs/recovery.md). |
| Updates | Automatic package updates from the TSX package repository (`tsx-autoupdate`: automatic mode 03:00 to 05:00 with the screen dark, or manual mode with Install in Home Assistant). `image/write-card.sh` for the first card. `image/update-card.sh` for a new image on a card that keeps its data. |

The hardware details are in [docs/hardware.md](docs/hardware.md). The
models and their status are in [docs/compatibility.md](docs/compatibility.md).

## Documentation

- [docs/install.md](docs/install.md): choose the profile, make the card, write it and start the panel.
- [docs/userland.md](docs/userland.md): the services, the setup page, the
  panel app in Home Assistant, the data partition and the updates.
- [docs/update-card.md](docs/update-card.md): update a card on a PC and keep
  its data.
- [docs/recovery.md](docs/recovery.md): the rescue system, the repair tools
  and the way back to the stock firmware.
- [docs/hardware.md](docs/hardware.md): the parts of the TSS-752 and the
  TSW-1050 and how Linux uses them.
- [docs/uboot.md](docs/uboot.md): the U-Boot of the cards, the model
  detection and the change of a running TSS-752 to it.
- [docs/build.md](docs/build.md): build from source, the tests, CI and the
  release assets.
- [docs/compatibility.md](docs/compatibility.md): the xx50 models.
- [docs/tessera.md](docs/tessera.md): the panel app (Tessera): the build, the
  licence and what other services see.

## The card image

A card image has these parts:

- U-Boot and its env. A TSS-752 card can keep the stock U-Boot and its env
  from the stock SD card of the panel. This repository and its releases do
  not hold them. A card with mainline U-Boot needs no stock card. The TSW-1050
  card always has mainline U-Boot ([docs/uboot.md](docs/uboot.md)).
- The kernel, the ramdisk (the boot splash), the rescue system and the root
  file system. The release assets hold them for the TSS-752
  (`tsx-xx50-card-parts.tar.zst` for the profile tessera,
  `tsx-xx50-card-parts-console.tar.zst` for the profile console). For the
  TSW-1050, build them from source ([docs/build.md](docs/build.md)).

`image/mkcard.sh` puts the parts together on your machine. See
[docs/install.md](docs/install.md).

## Boot path

A card boots through one of two U-Boots: the stock Crestron U-Boot 2009.08
of the TSS-752 (its binary and env copied from a stock card, byte for byte),
or mainline U-Boot. Mainline U-Boot is one binary for all xx50 panels. It
finds the model from the product ID straps (0x26 TSS-752, 0x2f TSW-1050), see
[docs/uboot.md](docs/uboot.md). Both U-Boots use the same card layout, the
same env and the same retry counters. A TSS-752 card changes to mainline
U-Boot when only U-Boot is replaced (`tsx-uboot-install`). U-Boot reads fixed
raw areas of the card and runs `bootm`:

| Path | Kernel (sector, count) | Ramdisk (sector, count) |
|---|---|---|
| normal | 0x4000, 0x2000 (4 MiB) | 0x0800, 0x300 (384 KiB) |
| golden | 0x6000, 0x2000 (4 MiB) | 0x1000, 0x300 (384 KiB) |

U-Boot selects the path at each start and saves its env. It adds 1 to
`boot_retry` and reads `golden_boot_retry`:

| `boot_retry` after the step | `golden_boot_retry` | Path | Saved values |
|---|---|---|---|
| 1 to 10 | any | normal | `boot_retry`, `golden_boot_retry=0` |
| 11 or more | 0 to 4 (adds 1) | golden | `boot_retry=11`, `golden_boot_retry` + 1 |
| 11 or more | 5 (adds 1) | normal | `boot_retry=9`, `golden_boot_retry=0` |

U-Boot sets `boot_retry` to 0 if it is larger than 12. Without a reset of
the counters, the panel boots the normal path 10 times. Then it boots the
golden path 5 times and the normal path 2 times, again and again.

The board service `tsx-boot-ok` sets `boot_retry=8` and `golden_boot_retry=0`
after a good boot from the normal path. So the next start boots the normal
path. If the normal path fails two times, U-Boot boots the golden path. The
ramdisk reads `golden=1` in the env and starts the rescue system of the
rescue slot (0x300000), not the root file system. So a failed boot ends in
the rescue system, as on the other TSX panels. `tsx-boot-mainline` in the
rescue system sets the counters back. See [docs/recovery.md](docs/recovery.md).

A new card has the same files in the normal and the golden slots. A kernel
update (`tsx-kernel-slots write`, the package tsx-xx50-kernel-lts or
`image/update-card.sh`) writes only the normal slots. So the golden slots
keep the last kernel that is known to boot, and the rescue system starts
with it. After good boots of the new kernel, `tsx-kernel-slots promote`
copies it to the golden slots.

Both U-Boots boot with ATAGs and no FDT (the stock U-Boot has no FDT
support and no `bootz`). The kernel is a zImage with the
board DTB appended (`CONFIG_ARM_APPENDED_DTB`), packed as a legacy uImage with
load and entry address 0x71000000. The decompressor merges the ATAG memory
banks into the DTB (`CONFIG_ARM_ATAG_DTB_COMPAT`). The command line of
U-Boot is an Android one, so the kernel uses its own fixed command line
(`CONFIG_CMDLINE_FORCE`) with `root=PARTUUID=7458a050-02` and `fbcon=map:1`.

Memory at boot:

| Address | Content |
|---|---|
| 0x70008000 | the kernel that the zImage unpacks, up to the end of its bss |
| 0x70800000 | the uImage as U-Boot reads it from the slot |
| 0x70D00000 | the uInitrd. U-Boot gives it to the kernel at this address. |
| 0x71000000 | the zImage. U-Boot copies it from the uImage. |

The kernel must end below 0x70D00000. `kernel/build-kernel.sh` stops with an
error if it does not. The zImage starts above the kernel, so it does not move
itself over the ramdisk.

The ramdisk shows the boot splash (`image/mkinitrd.sh`). Its `/init` draws the
splash of tsx-linux-common on the framebuffer, mounts the root partition and
starts `/sbin/init` there. On a rescue trigger, it unpacks the rescue system
of the rescue slot into RAM and starts it instead. The kernel keeps its text console off the LCD
(`fbcon=map:1`), so the splash stays on the screen until the panel app takes
the display. See [docs/hardware.md](docs/hardware.md), "Boot splash".

## Card layout

| Offset | Content |
|---|---|
| 0x000000 | MBR, disk id 0x7458a050 |
| 0x000400 | U-Boot: the stock U-Boot (from the stock card) or mainline U-Boot |
| 0x0C0000 | U-Boot env, 128 KiB (from the stock card, or the default env of mainline U-Boot) |
| 0x100000, 0x200000 | uInitrd, normal and golden slot |
| 0x300000 | the rescue slot, 5 MiB (the rescue system, `image/mkrescue.sh`) |
| 0x800000, 0xC00000 | uImage, normal and golden slot |
| 16 MiB | p1, FAT16 `TSXLOG`, 64 MiB |
| 80 MiB | p2, ext4 `tsxroot`, 1536 MiB |
| after p2 | p3, ext4 `tsxdata`, 512 MiB (`/data`) |

## Kernel

The kernel is the branch `tsx-xx50-lts` of
[tsx-mainline/linux](https://github.com/tsx-mainline/linux), on Linux
v6.18.54. `kernel/KERNEL_REV` names the commit that this repository builds.
The board DTS files are `arch/arm/boot/dts/nxp/imx/imx53-crestron-tss752.dts`
and `imx53-crestron-tsw1050.dts`. One kernel build serves both boards
(`kernel/build-kernel.sh`). It makes one uImage for each board, because the
DTB of the board is appended to the zImage: `uImage-tss752` and
`uImage-tsw1050`. A uImage of one board does not start on the other board.
`tsx-kernel-slots write` refuses it. The
config is `imx_v6_v7_defconfig` plus `arch/arm/configs/tsx-xx50.config`.

## Build

```sh
TSX_COMMON=<tsx-linux-common checkout> [AUTHORIZED_KEYS=<ssh public key file>] ./build.sh <kernel-tree> <stock-card-dump> [out-dir]
```

The build needs docker. Details, the single steps and the tests are in
[docs/build.md](docs/build.md).

## License

GPL-2.0-or-later, see [LICENSE](LICENSE).
