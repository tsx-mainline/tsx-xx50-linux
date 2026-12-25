# The xx50 userland

The xx50 runs the shared TSX userland of tsx-linux-common, as the other
panel families do. The xx50 has no browser kiosk. The card has one of two
profiles ("Profiles"): Tessera shows Home Assistant tiles on the screen, and
the console profile shows a text login. This page tells what runs on the
panel, how to set it up and what an update keeps.

## Profiles

A profile decides which packages, services and users the root file system
has. The build chooses the profile (`PROFILE` of `rootfs/mkrootfs.sh`, see
[build.md](build.md)). The file `/etc/tsx/profile` of the image names it. The
lists are in `rootfs/profiles/`, and `rootfs/profile.sh` reads them. The
profile `tessera` holds all of the profile `console`.

| Profile | What it has | The screen |
|---|---|---|
| `console` | The minimum for the panel to work: Alpine, DHCP, ssh, the hardware of the board, the boot chain, the automatic update. You install the software that the panel runs. | A text login on tty1. The serial console has a login too. |
| `tessera` (default) | `console` plus Tessera as the panel app, the setup page, the ESPHome device for Home Assistant, the panel control service | The boot splash, then Tessera. No login on tty1. |

The console profile has only these parts of this project. Each one is
required for the panel to work, to boot well, to update or to recover:

| Part | Why |
|---|---|
| `tsx-keys` | The apk key of tsx-aports. Updates need it. |
| `tsx-base`, services `tsx-setup`, `tsx-hostname`, `tsx-data`, `tsx-config` | The MAC of eth0 from the board data (the kernel has a random one, and the DHCP address would change at each boot), the host name, the state that moves to the data partition (so an image update keeps it), and `panel.conf` (the root key, the update settings, the repository). `tsx-base` also has the text of `/etc/issue` (the model and the address above the login). |
| `tsx-autoupdate` | The package updates, with the kernel. It needs `tsx-base`. |
| `tsx-xx50-board` | The board layer: `board.sh`, the kernel slot and U-Boot env tools (`tsx-kernel-slots`, `tsx-boot-rescue`, `tsx-boot-ok` and its service, the good-boot mark that U-Boot needs), `tsx-hw`, the GPU module list, the audio codec path (`tsx-audio` and its service, `/etc/asound.conf`), the touch controller mode (`tsx-touch` and its service), the watchdog setting, the serial login list and the touch device link. |
| service `tsx-console` | The ssh key file of TSXLOG (below), the console font, and on the console profile the idle state that lets `tsx-autoupdate` install. |

The console profile has no panel app, no setup page, no Home Assistant
device and no `tsx-panelctl`, `tsx-cpufreq` or `tsx-rescue-ui`. It uses the
stock tools of Alpine for the rest:

- The boot shows the text console and not the splash (the flag
  `/etc/tsx/boot-verbose`).
- The stock service `consolefont` loads a Terminus font (`font-terminus`):
  `ter-118b` on the 800x480 screen, `ter-132b` on the 1280x800 screen
  (`/etc/conf.d/consolefont`). The font is a board value: `TSX_CONSOLE_FONT`
  in `board.sh`, which picks the board from the device tree. The image build
  and the service `tsx-console` (at each boot, before `consolefont`) write it
  to `/etc/conf.d/consolefont`, so one image serves both boards.
- The login on tty1 is the stock `getty`.
- The root password is locked. The key for root comes from the build
  (`AUTHORIZED_KEYS`) or from the file `SSH-KEY.TXT` on the TSXLOG partition:
  one line with a public key. The service `tsx-console` reads the file at
  the next boot, stores the key (`tsx-config`, `SSH_AUTHORIZED_KEY`) and
  renames the file to `SSH-KEY.OK`. A file with no public key, or with a
  private key, becomes `SSH-KEY.BAD`. After the first login, set a password
  with `passwd`, and the login on the screen works too.
- The automatic update installs while the screen is lit, because nobody
  watches a console. On the console profile, `tsx-console` writes `blank` to
  `/run/tsx-idled.state` at each boot. The time window of `/etc/tsx/autoupdate.conf` (03:00 to
  05:00) and `UPDATE_MODE` still apply.
- The screen stays on. The kernel has no screen blanking (`consoleblank=0`).

### Package scripts of tsx-xx50-board

The package scripts must add only the services that the profile of the
image needs. The file `/etc/tsx/profile` has the profile name (`console` or
`tessera`). The scripts `post-install` and `post-upgrade` of tsx-aports do
this:

```sh
#!/bin/sh
# Add the services of the profile of this image to the default runlevel.
profile=$(cat /etc/tsx/profile 2>/dev/null || echo tessera)
svcs="tsx-touch tsx-boot-ok tsx-autoupdate tsx-audio"
[ "$profile" != tessera ] || svcs="$svcs tsx-panelctl"
for s in $svcs; do
	rc-update add $s default >/dev/null 2>&1 || true
done
rc-update add tsx-console boot >/dev/null 2>&1 || true
exit 0
```

The console profile has no `tsx-panelctl`. Both profiles have `tsx-console`
in the boot runlevel. It sets the idle state of the update only on the
console profile. A panel with no `/etc/tsx/profile`
is an older image and has the tessera profile. The file list in the APKBUILD
must match `rootfs/board-files.txt`. The new entries are
`usr/local/sbin/tsx-uboot-install`, `usr/local/sbin/tsx-console-key` and
`etc/init.d/tsx-console`.

A card changes its profile only with a new root file system: write a card of
the other profile, or use `image/update-card.sh` with it ([update-card.md](update-card.md)).
The data partition and its settings stay.

## Packages

The image installs the meta package of its profile, `tsx-xx50-console` or
`tsx-xx50-tessera`. The meta package holds no files. It pulls the other
packages of the profile.

An image from an older build does not have the meta package, and
`apk upgrade` does not add it. Add it one time:

1. Log in to the panel as root.
2. Run `apk update`.
3. Run `apk add "tsx-xx50-$(cat /etc/tsx/profile 2>/dev/null || echo tessera)"`.

A new root file system also has the meta package.

| Package | Source | Contents |
|---|---|---|
| tsx-base | tsx-linux-common `base/` | `tsx-config`, the boot services (`tsx-setup`, `tsx-hostname`, `tsx-data`, `tsx-config`), the clock, the console banner |
| tsx-setup | tsx-linux-common `setup/` | The setup page `tsx-setupd` and its root helper (profile tessera) |
| tsx-autoupdate | tsx-linux-common `autoupdate/` | The automatic update (see "Automatic update"). tsx-xx50-board depends on it. |
| tsx-panel-app | tsx-linux-common `panel-app/` | The service `tsx-panel-app`, which runs the panel app program (profile tessera) |
| tsx-xx50-board | this repo, `rootfs/overlay` | The board layer (see below) |
| tsx-xx50-panel-app | this repo, `tessera/` | The panel app programs for the xx50 (Tessera), one for each board (profile tessera) |
| tsx-xx50-kernel-lts | the kernel bundle of a release of this repo | The kernel, the ramdisk (the boot splash), the rescue system and the modules. The meta packages do not pull it. See "Kernel package". |
| tsx-sendspin | tsx-linux-common `sendspin/` | The Sendspin player for Music Assistant. Optional, see "Sendspin". |

The xx50 does not install tsx-kiosk and tsx-ha. Without tsx-kiosk, the setup
page has no page URL field. Without tsx-ha, the panel has no second ESPHome
device and no MQTT bridge. The panel app is the only Home Assistant device of
the panel.

## Board layer

| File | Function |
|---|---|
| `/usr/local/lib/tsx/board.sh` | The board values. The MAC, the model and the host name come from the stock U-Boot env on the card (0xC0000, read only). The serial console is `ttymxc0` |
| `/usr/local/sbin/tsx-hw` | The parts that the TSS-752 does not have (`/run/tsx/hw.conf`) |
| `/usr/local/sbin/tsx-kernel-slots` | Writes a uImage and a uInitrd into the normal raw slots of the boot card (it refuses a uImage whose appended DTB is for another board, `--force` skips this check), copies a kernel that booted well to the golden slots, and writes the rescue slot (see "Kernel package") |
| `/usr/local/sbin/tsx-boot-rescue` | Starts the rescue system at the next boot (`--golden`: through the golden slots of U-Boot). See [recovery.md](recovery.md) |
| `/etc/tsx/panel-board.conf` | The backlight range, the CPU governor, the CPU boost of the panel app and the touch controller mode |
| `/etc/init.d/tsx-cpufreq` | Sets the governor of `panel-board.conf` (`ondemand`, `up_threshold` 40, sampling rate 20 ms) after `tsx-setup` |
| `/etc/init.d/tsx-touch` | Keeps the FT5x06 touch controller in its active scan mode (`TOUCH_ALWAYS_ACTIVE`), as the factory driver did |
| `/etc/init.d/tsx-boot-ok`, `/usr/local/sbin/tsx-boot-ok` | 60 s after the start of the default runlevel, if the panel app or sshd runs: sets `boot_retry=8` and `golden_boot_retry=0` in the U-Boot env after a boot from the normal slots. It writes only when a value differs, and it checks the CRC and all other variables after the write. The result is in the system log (`tsx-boot-ok`). `tsx-boot-ok --status` shows the counters |
| `/etc/conf.d/watchdog` | busybox watchdog on the SoC watchdog, 60 s |
| `/etc/modules-load.d/tsx-xx50.conf` | Loads the GPU module `msm` |
| `/etc/modprobe.d/tsx-xx50-audio.conf` | Loads the speaker amplifier driver before the codec driver, so the amplifier is off when the codec starts (see "Speaker pops" in [hardware.md](hardware.md)) |
| `/etc/securetty` | The Alpine list plus `ttymxc0` |
| `/etc/tsx/buttons-board.conf` | The five touch keys (names `power`, `home`, `lights`, `up`, `down`) |
| `/etc/tsx/panel-app-board.conf` | The program of the board (`tsx-panel-app-tss752` or `-tsw1050`), the environment of the panel app (the display is `tsx_drm` on card0, the touch and keys `tsx_evdev`) and the device file that it waits for |
| `/etc/init.d/tsx-console`, `/usr/local/sbin/tsx-console-key` | The console profile: the ssh key file of TSXLOG and the idle state of the update (see "Profiles") |
| `/etc/udev/rules.d/60-tsx-xx50-touch.rules` | The link `/dev/input/tsx-touch` to the touch controller of the board |
| `/etc/asound.conf` | The PCMs of the codec: `default`/`speaker` and `media`, on a dmix that all users share (see "Audio and volume") |
| `/etc/init.d/tsx-audio`, `/usr/local/bin/tsx-audio`, `/etc/tsx/audio.conf` | At boot: the codec path to the speaker, the softvol controls `Master` and `Media` and the saved levels. At shutdown: saves the levels |

## Audio and volume

`tsx-audio init` (the service `tsx-audio`, at boot) sets the codec path: the DAC to the line out mixer and the line out driver to the speaker amplifier. It sets the DAC level `PCM` to -6 dB and the line out gain to 0 dB (`CODEC_PCM`, `CODEC_LO_GAIN` of `/etc/tsx/audio.conf`). These two gains are the cap of the speaker. The vendor firmware drives the line out at +20 dB.

The panel has one volume. The setup page (Panel section), the Home Assistant number "Volume" of the panel app, the volume slider of the settings overlay and `tsx-panelctl send volume N` set it.

- While the Sendspin player runs (see "Sendspin"), the volume of the panel is the player volume of Music Assistant. A change in Music Assistant shows on the panel, and a change on the panel shows in Music Assistant. The mute is the mute of the player. At each start, the service `tsx-sendspin` runs `tsx-audio fixed`: `Master` goes to `MASTER_SENDSPIN` of `/etc/tsx/audio.conf` (100 %, 0 dB) and stays there. The codec gains below stay the cap of the speaker.
- Without the player, the volume of the panel is the softvol `Master` (0 to 100 %, linear in dB from -50 dB to 0 dB, 0 % is silence). The default is 50 %. `tsx-audio volume [N]` reads or sets it from a shell. That panel has no mute.

`tsx-audio status` shows the levels and the codec gains. The service saves the levels at shutdown in `/var/lib/tsx/asound.state`.

The kernel turns the speaker path off 5 s after the last sound. The next sound turns it on again, with a small click of the amplifier. `PMDOWN_MS` of `/etc/tsx/audio.conf` sets this time at boot. `PMDOWN_MS=-1` keeps the path on after the first sound, so no click comes until the next boot. The codec and the amplifier then use power all the time. The CPU time does not change, because no stream runs.

When the player stops (`SENDSPIN=off`), `Master` is the volume of the panel again. It starts at the fixed level (100 %), the safe maximum of the speaker.

The PCMs of `/etc/asound.conf`:

| PCM | Path | Users |
|---|---|---|
| `default`, `speaker` | `Master` -> dmix | Sounds of the panel |
| `media` | `Media` -> `Master` -> dmix | The Sendspin player |

The dmix lets several users play at the same time (`ipc_perm 0666`). `Media` stays at 100 %. A voice feature can turn it down to make the music quieter.

## Sendspin

The package tsx-sendspin plays music from Music Assistant on the speaker. The image does not have it. To add it to a panel:

1. Run `apk add tsx-sendspin`.
2. Run `tsx-config set SENDSPIN on`.
3. Run `tsx-config apply`.

The player starts as the user `tsx-sendspin` and tells Music Assistant about itself over mDNS. Home Assistant shows it as a media player with the host name of the panel (or `PANEL_NAME`). `tsx-config set SENDSPIN off` and `tsx-config apply` stop it again. See [sendspin.md of tsx-linux-common](https://github.com/tsx-mainline/tsx-linux-common/blob/main/docs/sendspin.md).

## Users and root

The services of the panel run with the least privilege that they need. [security.md of tsx-linux-common](https://github.com/tsx-mainline/tsx-linux-common/blob/main/docs/security.md) lists the users, the groups and the commands of the root helper `tsx-panelctl`. On the xx50:

| Service | User | Why |
|---|---|---|
| `tsx-panel-app` (profile tessera) | `tsx-panel-app` | The program draws the screen and talks to Home Assistant. It needs the display, the touch, the keys, the sound, the backlight, the light bars and the CPU frequency limits (groups and sysfs write access, see `PANEL_APP_LEDS` in `/etc/tsx/panel-app-board.conf`). Reboot, the setup window, the screen times in `panel.conf` and the layout install go through `tsx-panelctl`. |
| `avahi-daemon` (profile tessera) | `avahi` | The announcement of the panel app API over mDNS (`docs/tessera.md`, "Home Assistant"). |
| `tsx-sendspin` | `tsx-sendspin` | The player needs only the sound and avahi. |
| `tsx-setupd` (profile tessera) | `tsx-setup` | The setup page. `tsx-setup-helper` does its root actions. |
| `tsx-panelctl`, `tsx-setup-helper` | root | The two root helpers. Each takes only a fixed list of commands. |
| `tsx-boot-ok` | root | It writes the retry counters of the stock U-Boot env on the card. |
| `tsx-boot-rescue`, `tsx-kernel-slots` | root (commands for an administrator) | They write the U-Boot env and the raw kernel slots of the card. |
| `tsx-autoupdate` | root | `apk upgrade` and the reboot after an update. The kernel package writes the kernel slots. |
| `tsx-touch` | root, once at boot | It writes two registers of the touch controller on its I2C bus. |
| `tsx-cpufreq` | root, once at boot | It sets the CPU governor. |
| `tsx-audio` | root, at boot and shutdown | It sets the codec and saves the levels in `/var/lib/tsx`. |
| `tsx-config`, `tsx-data`, `tsx-hostname`, `tsx-setup` | root, once at boot | `panel.conf`, the run-time files, the host name, the MAC and the mounts. |
| `watchdog`, `sshd`, `crond`, `syslogd`, `udhcpc`, `getty` | root | The system services of Alpine. `chronyd` runs as `chrony`, `avahi-daemon` as `avahi`. |

## Card layout

| Partition | Label | Mount point | Contents |
|---|---|---|---|
| p1 | TSXLOG | `/mnt/tsxlog` | FAT, readable on any PC |
| p2 | tsxroot | `/` | Alpine and the packages |
| p3 | tsxdata | `/data` | The settings and the state of the panel |

At the first boot, `tsx-data` moves `/var/lib/tsx`, `/var/log`, `/root` and
`/home` to `/data`, and then bind-mounts them back at each boot. `/data` also
holds `panel.conf` (`/data/tsx/panel.conf`). So these files stay when p2
changes:

- the identity of the panel app, `/var/lib/tsx/panel-app.conf`
- the API encryption key (`HA_API_KEY` in `panel.conf`)
- the ssh key of root, `/root/.ssh/authorized_keys`

A package update (`apk upgrade`) changes only p2, and the kernel slots for
tsx-xx50-kernel-lts. Do not write a full card image to keep the data: the
image also writes an empty p3.

A card with no p3 also works. Then `tsx-data` does nothing, and the state
stays on p2.

## Automatic update

The panel checks for package updates with `tsx-autoupdate` of
tsx-linux-common (its docs/autoupdate.md). The xx50 uses the defaults of
`/etc/tsx/autoupdate.conf`:

| Setting | Value |
|---|---|
| Mode | `MODE=auto`: the panel installs inside the window. `manual` only shows the update in Home Assistant. |
| Window | `WINDOW=03:00-05:00`, the local time of the panel (`TZ_NAME` of `panel.conf`, else the zone of the card tool in `/data/tsx/timezone`, else UTC) |
| Restart | `AUTO_RESTART=on`: a restart right after an install that needs one |
| Check | Every 15 minutes (`crond`), in both modes |

The Home Assistant select "Update mode" and switch "Automatic restart" and
the Panel section of the setup page change the mode and the restart. They
save `UPDATE_MODE` and `UPDATE_AUTO_RESTART` in `panel.conf`, which win over
the file.

An automatic install runs only while the screen is off. The panel app writes
the screen state for it (`/run/tsx-idled.state`). The screen counts as off
when Tessera is in standby with the standby brightness 0, or after a Sleep
from Home Assistant. With a standby brightness above 0, no automatic install
starts. Then install from Home Assistant or run `tsx-autoupdate now`.

The Home Assistant version of the panel is the version of `tsx-xx50-board`,
for example `0.3.6`. An update of tsx-xx50-board, tsx-xx50-panel-app,
tsx-xx50-kernel-lts or another `tsx-*` package needs a restart. With
`AUTO_RESTART=off`, Home Assistant shows "Restart required" until the panel
restarts. In the meantime the Update entity stays in the list of updates. Its
title says "Restart required to finish" and the new release, and the latest
version has the text "(restart required)". After the restart, `tsx-autoupdate`
checks the panel app: the service runs, the app drew its first frame and,
if it had Home Assistant before the restart, it connected again. The result
is in `tsx-autoupdate status` ("health") and in `/var/log/tsx-autoupdate.log`.

A kernel update writes only the normal kernel slots. `tsx-boot-ok` marks
each good boot. The golden slots keep the old kernel until you run
`tsx-kernel-slots promote` (see "Kernel package").

To install at once, use Install in Home Assistant or run
`tsx-autoupdate now`. Both ignore the window and the mode. To stop the
automatic installs, set the mode to `manual`.

A panel with tsx-xx50-board 0.3.1 or older has no automatic update. Run
`apk upgrade` one time, then reboot. The reboot starts the service.

### Repositories

`/etc/apk/repositories` of a new image lists the public tsx-aports
repositories `common` and `xx50`, then Alpine `main` and `community`.
`tsx-config apply` writes the tsx-aports lines at each boot from
`APK_URL` of `panel.conf`:

- No `APK_URL`: `https://tsx-aports.unexceptional.net`.
- `APK_URL=<url>`: a mirror or a local folder with the same tree.
- `APK_URL=off`: no tsx-aports lines.

`tsx-config apply` keeps the Alpine lines and every other line that you
added. Remove a test repository line by hand when you do not need it.

## Update a card

Use `image/update-card.sh` to put a new card image on a card that already
runs. The script keeps the data partition. The steps are in
[update-card.md](update-card.md).

## Setup page

The setup page is `http://<panel address>:8080/setup`. It works from a phone
or a PC on the same network. There are two logins:

- **Log in with Home Assistant**: an administrator of Home Assistant opens
  the page at any time, with no code. The panel needs the URL of its Home
  Assistant for this: the field "Home Assistant URL for the login on this
  page" (`HA_URL`). Set it once with the pairing code.
- The pairing code from the panel screen:
  1. Push the `power` key (the top key) of the panel, or tap the screen with
     five fingers. The settings overlay opens. Tap "Open setup". The pairing
     code works for 15 minutes. Over ssh, `tsx-config setup` does the same.
  2. Read the address and the code in the bar at the top of the panel screen.
  3. Open the address in a browser and type the code.

A new panel has no settings. Until the first save, the pairing code works
with no key push. The setup page sets these values: the API encryption key
of the panel app, the Home Assistant URL for the login, the panel name, the
time zone and the ssh key for root. Its
Panel section has live controls: the screen, the brightness, the dim and off
times and the light bars. See `docs/setup.md` of tsx-linux-common.

## Panel app

The service `tsx-panel-app` runs the program. Commands:

- `rc-service tsx-panel-app status | restart | stop`
- `tsx-panel-app-run --print`: the name, the MAC and the environment
- the log: `/var/log/tsx-panel-app.log`

To add the panel to Home Assistant:

1. Set the API encryption key on the setup page ("Make a new key", then
   copy the key).
2. In Home Assistant, go to Settings > Devices & services > Add integration >
   ESPHome.
3. Type the address of the panel and port 6053.
4. Paste the key.

The device name is the host name in lowercase, for example
`tss-752-00005e00532a`. The first start writes it to
`/var/lib/tsx/panel-app.conf`.

The panel app is Tessera ([tessera.md](tessera.md)). Its Home Assistant
entities are those of Tessera (the settings, Wake, Sleep, the memory sensors)
and, on the TSS-752, the light bars. The keys of both panels are event
entities. [tessera.md](tessera.md), "What other services see", tells which
functions of the setup page and of the other services Tessera does not have.

The panel app is not a browser. So it has no "Dark mode" switch and ignores
`KIOSK_DARK`.

The keys:

| Key | Action |
|---|---|
| `power` | Opens the settings page of Tessera, or closes it |
| `home` | Page 1 |
| `lights` | Light bars on or off (no Home Assistant call). The TSW-1050 has no light bars. |
| `up`, `down` | The previous or the next page |

Every key press sends the event `press` (or `long` after 0.8 s) to Home
Assistant. A key press on a dark or dim screen only wakes the screen.

## Kernel package

The card image has the kernel in its raw slots and the modules in p2. An
image update (`image/update-card.sh`) changes both. The package
tsx-xx50-kernel-lts gives later kernels and rescue systems through `apk`.

The meta packages do not depend on it. So a panel has the package only in
two cases:

- The image build installed it. `rootfs/mkrootfs.sh` does this when the
  package in the repository has the kernel release and the kernel commit of
  the image. Else it copies the modules as files that no package owns, and
  prints a WARNING.
- You added it on the panel.

Without the package, `apk upgrade` does not update the kernel or the rescue
system. To find out if a panel has it, run
`apk info -e tsx-xx50-kernel-lts`. The command prints the name only when the
package is installed.

To add the package on a panel:

1. Log in to the panel as root.
2. Run `apk update`.
3. Run `apk policy tsx-xx50-kernel-lts`. The version ends in the date of the
   kernel commit, for example `6.18.54_git20261212-r0`.
4. Run `apk add tsx-xx50-kernel-lts`. The package writes its kernel and its
   rescue system to the card at once. They can be older than those of your
   image. The golden slots keep the last good kernel.
5. Reboot the panel.

The package can come from an earlier release than the image, because a
release does not always publish a new kernel package. The package that the
image build installs then has the same kernel commit, and the image build
writes no slot. The card keeps the kernel and the rescue system of the image.
The files in `/boot` come from the package, so do not write them to the slots
by hand on such a panel. A later version of the package writes the slots with
its own files.

| File | Content |
|---|---|
| `/boot/uImage-lts-tss752`, `/boot/uImage-lts-tsw1050` | The kernel of each board (one kernel build, the DTB of the board appended) |
| `/boot/uInitrd-lts` | The ramdisk (the boot splash, the start of the rescue system). It is the same for both boards. |
| `/boot/tsx-xx50-rescue-lts.img` | The rescue system for the rescue slot |
| `/lib/modules/<release>/` | The modules |

At install and at upgrade on a panel, the package runs
`tsx-kernel-slots write /boot/uImage-lts-<board> /boot/uInitrd-lts`, but only
on a TSS-752 or a TSW-1050 that runs from its card. The hook takes the
uImage of the board from the first compatible string of the board
(`/proc/device-tree/compatible`). `tsx-kernel-slots write` checks that the
DTB in the uImage is the DTB of the running board and refuses a kernel of
the other board. The command writes the normal slots and
reads them back. The golden slots keep the last good kernel. The new kernel
starts at the next boot. If the command reports an error, run it again
before a reboot. Then the package runs
`tsx-kernel-slots rescue /boot/tsx-xx50-rescue-lts.img`. It writes the rescue
slot only when its content differs.

If the new kernel fails two times, U-Boot boots the golden slots, and the
rescue system starts (see [recovery.md](recovery.md)). After good boots of
the new kernel, copy it to the golden slots:

```sh
tsx-kernel-slots promote
```

The command copies only the kernel of the current boot, and only after
`tsx-boot-ok` marked the boot good (60 s after the start). It refuses after
a boot from the golden slots, and when the normal slots changed after the
start. `tsx-kernel-slots promote --force` skips these checks.

`tsx-kernel-slots show` prints the kernel name in each slot, whether the
golden slots hold the same files as the normal slots, and the version of the
rescue system. The golden ramdisk starts the rescue system only from 0.3.3
on. So run `tsx-kernel-slots promote` once after the first good boot of a
0.3.3 kernel.

## Panel app on the xx50

| Item | Value |
|---|---|
| Display | `tsx_drm` on `card0` (DRM/KMS, RGB565, page flips). No SDL, no Mesa. |
| Input | `tsx_evdev` on `/dev/input/tsx-touch`: touch, five fingers, the five keys. The udev rule `60-tsx-xx50-touch.rules` links it to the touch controller of the board (the FT5x06 of the TSS-752, the eGalax of the TSW-1050). |
| Light bars | `tsx_leds` on `/run/tsx/leds/lightbar-left` and `lightbar-right`. `tsx-hw detect` links them at boot to the LED devices, or to a placeholder on a board with no light bars (`TSX_LIGHTBARS=no` in `board.sh`, the TSW-1050). |
| Clock | The time and the time zone of Home Assistant (Home Assistant 2026.3 or newer sends the time zone). With an older Home Assistant, the clock shows UTC. |

CPU speed: the board service `tsx-cpufreq` sets `ondemand` with
`up_threshold` 40. Tessera has no CPU boost. The settings of the board are in
`/etc/tsx/panel-board.conf`.

The dark screen: Tessera turns the backlight off. The display output stays
on, so the panel shows no white frame at the wake. The first touch on a dark
or dim screen only wakes the screen.

The touch controller: `tsx-touch` keeps the FT5x06 in its active scan mode
(`TOUCH_ALWAYS_ACTIVE=yes`). In its monitor mode, the controller can lose a
short tap on a dark screen. `tsx-touch` writes the registers while the
driver owns the device. After a reload of the `edt-ft5x06` module, run
`rc-service tsx-touch restart`.
