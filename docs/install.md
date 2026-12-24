# Install on the TSS-752 and the TSW-1050

The card image starts mainline Linux on a Crestron TSS-752 or TSW-1050 from a
spare SD card. It does not change the panel. The stock SD card stays as it is. To go
back to the Crestron firmware, put the stock card back.

The panel has no serial console that you can use. After the start, use ssh
over the network, and the setup page of the profile tessera.

Two kinds of card exist:

| Card | Panel | U-Boot | Parts |
|---|---|---|---|
| Stock U-Boot | TSS-752 | The stock U-Boot and env of your stock card | The card parts of a release, and a dump of your stock card |
| Mainline U-Boot | TSS-752 and TSW-1050 | Mainline U-Boot of this project ([uboot.md](uboot.md)) | Built from source. No stock dump. |

The TSW-1050 always uses the card with mainline U-Boot. The sections up to
"Write the card on Linux" describe the TSS-752 card with the stock U-Boot.
The section "TSW-1050" tells what differs for the card with mainline U-Boot.
A running TSS-752 can change to mainline U-Boot without a new card
([uboot.md](uboot.md), "Change a running panel to mainline U-Boot"). The services and
the setup page are in [userland.md](userland.md).

## Choose the profile

The card has one of two profiles ([userland.md](userland.md), "Profiles"):

| Profile | The panel shows | Choose it when |
|---|---|---|
| `tessera` (default) | Tessera: Home Assistant tiles. The setup page sets the panel. | You use the panel with Home Assistant. |
| `console` | A text login on the LCD, with the address. ssh. No panel app. Only the parts that the panel needs to work, boot and update. | You want to install your own software on a plain system. |

The choice is made when the root file system is built. A release has one
set of card parts for each profile: `tsx-xx50-card-parts.tar.zst` (tessera)
and `tsx-xx50-card-parts-console.tar.zst` (console). A build from source
takes `PROFILE=console` or `PROFILE=tessera` ([build.md](build.md)). The rest
of this page is the same for both profiles. A step that is for one profile
says so.

## What you need

- The TSS-752 with PoE (for the TSW-1050, see the section "TSW-1050").
- The stock SD card of the panel.
- A spare SD card, 4 GB to 32 GB (SDHC). The write erases all data on it.
- A Linux PC with an SD card reader, docker, python3 and zstd.
- A checkout of this repository at the release tag.
- A DHCP server on the panel network (your router).

Keep the stock card in a safe place. Never write to the stock card.

## Make a dump of the stock card

The card image needs the stock U-Boot and its env. They are in the first
MiB of the stock card. Only your own card gives them. This repository and its
releases do not hold them.

1. Disconnect the PoE cable from the panel.
2. Remove the stock SD card from the panel.
3. Put the stock card in the card reader of the PC.
4. Find the device name of the card:
   `lsblk -o NAME,SIZE,MODEL,TRAN`
5. Read the first MiB (replace `sdX` with the device name):
   `sudo dd if=/dev/sdX of=stock-card.img bs=1M count=1`
6. Optional: read the full card as a second file, for a restore of the
   stock firmware without the stock card ([recovery.md](recovery.md)):
   `sudo dd if=/dev/sdX bs=4M status=progress | gzip > stock-card-full.img.gz`
7. Remove the stock card from the PC.

The dump holds the MAC address and the unit id of your panel. Keep it
private.

## Make the card image

Use the card parts of a release, or build all parts from source
([build.md](build.md)).

1. Download the card parts of your profile and `SHA256SUMS` from the release:
   `tsx-xx50-card-parts.tar.zst` (tessera) or
   `tsx-xx50-card-parts-console.tar.zst` (console).
2. Check the download:
   `sha256sum -c --ignore-missing SHA256SUMS`
3. Unpack the parts (replace the file name for the console profile):
   `mkdir parts && tar --zstd -xf tsx-xx50-card-parts.tar.zst -C parts`
4. Make the image (in the repository checkout):
   `image/mkcard.sh --tz America/Denver stock-card.img parts/kernel parts/work out`
5. Check the image:
   `python3 image/check-card.py out/tsx-xx50-tss752.img stock-card.img`

The option `--tz` sets the time zone of the panel. Without it, `image/mkcard.sh`
shows the time zone of your PC at a terminal and asks. Press Enter to use it.
Without a terminal, the script uses that zone and prints it. `--tz none`
writes no zone, and the panel runs on UTC until you save the setup page.
The update window of the panel (03:00 to 05:00) uses this zone. The script
writes the zone to the data partition (`/data/tsx/timezone`). It does not
write `panel.conf`, so the setup page and the pairing code stay open for the
first setup. The first save of the setup page writes `TZ_NAME`, and that
value wins. To change the zone of a running panel, use the setup page or
`tsx-config set TZ_NAME <zone>` and `tsx-config apply`.

The result is `out/tsx-xx50-tss752.img.gz` and its `.sha256` file. The image
holds your stock U-Boot and env, so keep it private too.

The card parts of a release have no ssh key for root. Profile tessera: set
the key on the setup page after the first start. Profile console: put the
key in a file on the card (see "Console profile: the ssh key"). A build from
source can add the key (`AUTHORIZED_KEYS`, see [build.md](build.md)).

## Write the card on Linux

`image/write-card.sh` writes the image to the card. It checks the image and
the target before the write, shows the progress, and reads the card back.

1. Insert the spare SD card in the PC.
2. Find the device name of the card:
   `lsblk -o NAME,SIZE,MODEL,TRAN`
   Look for a disk with the size of the card, for example `sdc` or `mmcblk0`.
3. If the system mounted partitions of the card, unmount them:
   `sudo umount /dev/sdX?*`
4. Check the image and the target. This step writes nothing:
   `sudo image/write-card.sh --dry-run out/tsx-xx50-tss752.img.gz /dev/sdX`
5. Read the size, the model and the partitions of the target in the output.
   Make sure that the target is the spare card. The next step erases the
   whole device.
6. Write the image (replace `sdX` with the device name):
   `sudo image/write-card.sh out/tsx-xx50-tss752.img.gz /dev/sdX`
7. Type `yes` at the question.
8. Wait for the line `done`. Then remove the card.

The script unpacks the `.gz` image into the temporary directory first. If
that directory is too small, give another one with `--tmpdir DIR`.

The script refuses a partition, a mounted or swap device, a device that LVM,
encryption or RAID uses, and a target that is smaller than the image. These
checks do not know which disk you want. Read the plan before you type `yes`.

To put a new image on a card that already runs, and keep its data, use
`image/update-card.sh` ([update-card.md](update-card.md)).

## Console profile: the ssh key

The console profile has no setup page, and the root password is locked. Give
the card a public key before the first start:

1. After the write, put the card in the PC again. The partition `TSXLOG`
   (FAT) opens on any PC.
2. Write a file `SSH-KEY.TXT` in it. The file has one line: your public key,
   for example the content of `~/.ssh/id_ed25519.pub`.
3. Remove the card, and start the panel.

The panel stores the key at the start, and renames the file to `SSH-KEY.OK`.
A file with no public key, or with a private key, is renamed to
`SSH-KEY.BAD`. A private key is never stored.

## Start the panel

1. Disconnect the PoE cable from the panel.
2. Remove the stock SD card from the SD card slot of the panel.
3. Insert the new card in the same slot.
4. Connect the PoE cable. The panel starts.
5. Wait about 2 minutes. At the first start, the panel moves its state to
   the data partition and makes its ssh host keys.

The stock U-Boot starts after about 3 seconds. The kernel starts after about
5 more seconds. The boot splash shows about 2 seconds after the kernel
start. The panel app shows its first picture about 20 seconds after the
kernel start.

## What to look for on the screen

Profile console:

- The kernel text, then the login on the screen. The stock U-Boot of the
  TSS-752 shows the Crestron logo first. The text above the prompt has the
  model, the address and the state of the root password. The address shows
  after DHCP gives it.
- Log in with ssh (`ssh root@<panel-ip>`). A login on the screen needs a
  keyboard, and the panel has no keyboard port that this project uses. The
  screen shows the state of the panel.

Profile tessera:

- The boot splash (Tux, "TSX-LINUX" and "starting"), then the panel app (Tessera). A new panel has no layout. The
  screen tells that Home Assistant has not set it up. The Tessera add-on sends
  the layout after you add the panel to Home Assistant.
- A bar at the top of the screen with the setup address and a code. A new
  panel shows it until the first save of the setup page.
- The boot splash stays: the kernel runs, but the panel app did not start.
  Log in with ssh and read `/var/log/tsx-panel-app.log`.
- Text on the screen and then a restart: the ramdisk did not find the root
  partition. The text gives the reason.
- The panel restarts again and again: a crash or the watchdog.

## First setup (profile tessera)

1. Open the address of the bar in a browser on the same network, for example
   `http://<panel-ip>:8080/setup`.
2. Type the code of the bar.
3. Set the panel name, the time zone (the page shows `no change` until you
   choose one) and the ssh key for root.
4. Make the API encryption key of the panel app, and copy it.
5. Save.
6. Add the panel to Home Assistant ([tessera.md](tessera.md), "Home Assistant").

## Log in with ssh

`ssh root@<panel-ip>`

The root password is locked. Only an ssh key works: the key of the setup
page (profile tessera), the key of the file `SSH-KEY.TXT` (profile console),
or the key of `AUTHORIZED_KEYS` in a build from source.

## Logs

The logs are in `/var/log` on the panel: `messages`, `rc.log`,
`tsx-panel-app.log`, `tsx-setupd.log`. The FAT partition `TSXLOG` is at
`/mnt/tsxlog`. Use it to move files between a PC and the panel.

## Go back to the stock card

1. Disconnect the PoE cable.
2. Remove the new card.
3. Insert the stock SD card in the slot.
4. Connect the PoE cable. The panel starts the Crestron firmware.

The stock U-Boot saves its settings on the card that it starts from. So the
new card does not change the stock card. If the stock card is lost, see
[recovery.md](recovery.md), "Go back to the stock firmware".

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `image/mkcard.sh` stops with "is not a time zone of this computer" | The name is not in `/usr/share/zoneinfo` of the PC, or it has a wrong character. | Use a name like `America/Denver`, or `--tz none`. |
| `image/mkcard.sh` stops with "the stock dump is too short" | The dump is smaller than 1 MiB. | Read the first MiB of the stock card again. |
| `image/check-card.py` reports the U-Boot env CRC | The dump is not from a stock card, or the read failed. | Read the dump again from the stock card. |
| No DHCP lease and no picture | The kernel did not start. | Write the card again. Check the image with `image/check-card.py` first. |
| The rescue screen shows in place of the panel app | Two boots failed, or a rescue trigger was there. | Log in and read the reason. See [recovery.md](recovery.md). |
| The setup bar does not show | The panel has settings already. | Push the top key (`power`), then tap "Open setup". |
| ssh refuses the login | The image has no root key. | Set the key on the setup page. |

## TSW-1050

The TSW-1050 starts mainline Linux from a spare SD card through mainline
U-Boot ([uboot.md](uboot.md)). The stock card of the panel holds Crestron
EBOOT. The new card holds no Crestron boot code. It needs no dump of the stock
card. It has the card layout of the TSS-752 card, with kernel slots and the
rescue system ([recovery.md](recovery.md)). The profiles, the update of
a card and the logs work as on the TSS-752. The release card parts are for the
TSS-752, so build the card from source.

### What you need

- The TSW-1050 with PoE.
- The stock SD card of the panel. Keep it in a safe place.
- A spare SD card, 4 GB to 32 GB (SDHC). The write erases all data on it.
- A Linux PC with an SD card reader, docker, python3, git and zstd.
- A checkout of this repository, the kernel tree of `kernel/KERNEL_REV` and
  tsx-linux-common at the tag of `COMMON_REF` ([build.md](build.md)).
- A DHCP server on the panel network.

### Make the card image

Follow the steps of [build.md](build.md), "Card with mainline U-Boot
(TSW-1050)". The steps build the kernel, U-Boot, the ramdisk with the
1280x800 splash, the rescue system and the root file system, then the card
image and its check. Use `PROFILE=console` for the console profile. The
option `--tz` of `image/mkcard.sh` works as for the TSS-752 card.

The image holds no MAC. U-Boot reads the MAC from the board EEPROM of the
panel. Do not write this image to a TSS-752 card. The kernel of the card is
the `uImage-tsw1050`, and `tsx-kernel-slots` refuses a kernel of another
board.

### Write the card and start the panel

1. Write the image as in "Write the card on Linux" (the file is
   `out/tsx-xx50-tsw1050.img.gz`).
2. Disconnect the PoE cable from the panel.
3. Replace the stock SD card with the new card.
4. Connect the PoE cable. The panel starts.

U-Boot turns on the backlight. The kernel starts, and the 1280x800 boot
splash shows. For the profile console, set the ssh key as in "Console
profile: the ssh key". For the profile tessera, set the key and the panel
on the setup page ("First setup"). If the screen stays dark, U-Boot did not
start. Write the card again. If the backlight is on but no kernel starts,
read `UBOOT.TXT` on the FAT partition `TSXLOG` in a PC. See
[uboot.md](uboot.md), "Boot flow".

To go back to the stock firmware, put the stock card back in the panel.
