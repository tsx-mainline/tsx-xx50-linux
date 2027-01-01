# Build

This page tells how to build the card image and its parts from source. It
also lists the tests and the output of CI and of a release.

## Requirements

- Linux with docker. The rootfs step and the panel app compile run in armv7
  Alpine containers. An arm64 host runs them natively. Another host needs
  qemu-user binfmt support.
- python3 with venv (the panel app build and `image/check-card.py`), git,
  zstd.
- A dump of the stock SD card of the panel, for a TSS-752 card with the
  stock U-Boot ([install.md](install.md), "Make a dump of the stock card").
  A card with mainline U-Boot needs no dump.

## Full card image

1. Get the kernel tree of `kernel/KERNEL_REV`:
   `kernel/fetch-kernel.sh ../linux`
2. Get tsx-linux-common at the tag of `COMMON_REF` (the ramdisk uses its
   `splash/`, the rescue system its `rescue/`):
   `git clone -b <tag> https://github.com/tsx-mainline/tsx-linux-common ../tsx-linux-common`
3. Build the image:
   `TSX_COMMON=../tsx-linux-common ./build.sh ../linux stock-card.img out`

`build.sh` runs these steps:

| Step | Script | Output in `out/` |
|---|---|---|
| Kernel | `kernel/build-kernel.sh` | `kernel/uImage-tss752`, `kernel/uImage-tsw1050` (one kernel build, the DTB of each board appended), `kernel/zImage`, the DTBs, `kernel/modules/`, `kernel/kernel.release`. `BOARDS=tss752` builds one board only. |
| Root file system | `rootfs/mkrootfs.sh` | `work/rootfs.ext4`, `work/data.ext4`, `work/rootfs.manifest` |
| Ramdisk (boot splash) | `image/mkinitrd.sh` | `work/uInitrd` |
| Rescue system | `image/mkrescue.sh` | `work/tsx-xx50-rescue.img`, its `.sha256`, `work/rescue.manifest` |
| Card image | `image/mkcard.sh` | `tsx-xx50-tss752.img`, `.img.gz` and the `.sha256` files |
| Offline checks | `image/check-card.py` | none (it reports each check) |

Environment of `build.sh` and `rootfs/mkrootfs.sh`:

| Variable | Default | Function |
|---|---|---|
| `TSX_COMMON` | none (required) | A tsx-linux-common checkout. `image/mkinitrd.sh` compiles `tsx-splash` and renders the 800x480 splash from its `splash/` folder. `image/mkrescue.sh` takes the rescue tools from its `rescue/` folder. |
| `RESCUE_VERSION` | `git describe` | The version line of the rescue system. |
| `PROFILE` | `tessera` | `console` or `tessera`: the image profile ([userland.md](userland.md), "Profiles"). With `console`, `build.sh` names the image `tsx-xx50-tss752-console`. |
| `AUTHORIZED_KEYS` | none | A file with the ssh public keys for root. Without it, set the key on the setup page (tessera) or in the file `SSH-KEY.TXT` of TSXLOG (console). |
| `TSX_APK_LOCAL` | none | A local tsx-aports tree (`v3.24/common/armv7`, `v3.24/xx50/armv7`) for packages that are not published yet. |
| `TSX_APK_URL` | `https://tsx-aports.unexceptional.net` | The package repository of the image and of the panel. |
| `TSX_BOARD_FILES` | `package` | `repo` takes the files of `rootfs/board-files.txt` from this repository and not from the package tsx-xx50-board. The variant `tsw1050` does this always. |
| `TSX_DEBUG_OVERLAY` | none | A folder with files for a debug image (see "Root file system"). |
| `ROOTFS_MB`, `DATA_MB` | 1536, 512 | The sizes of p2 and p3 in MiB. |
| `TSX_VARIANT` | `tss752` | `tsw1050` makes the root file system of the TSW-1050 (see "Card with mainline U-Boot (TSW-1050)"). |
| `TSX_TZ` | none | The time zone of the panel for `image/mkcard.sh` (see [install.md](install.md), "Make the card image"). Without it, the script asks at a terminal and uses the time zone of the build computer as the default. |

The kernel must fit the 4 MiB kernel slot. `kernel/build-kernel.sh` stops
with an error when the uImage is larger, or when the kernel in memory
reaches the ramdisk at 0x70D00000 (see README.md, "Boot path").

## Card with mainline U-Boot (TSW-1050)

A card with mainline U-Boot needs no dump of a stock card. The TSW-1050
card is always of this kind. It has the card layout of the TSS-752. `build.sh`
makes the TSS-752 card with the stock U-Boot only. Build the TSW-1050 card in
single steps. The steps use `out/` for the output:

1. Kernel (one build gives both uImages):
   `kernel/build-kernel.sh <kernel-tree> out/kernel`
2. U-Boot (see [uboot.md](uboot.md), "Build"):
   `uboot/build-uboot.sh out/uboot-work out/uboot`
3. Ramdisk with the 1280x800 splash:
   `TSX_COMMON=<tsx-linux-common> SPLASH_SIZE=1280x800 image/mkinitrd.sh out/kernel out/work`
4. Rescue system:
   `TSX_COMMON=<tsx-linux-common> image/mkrescue.sh out/work`
5. Root file system (add `PROFILE=console` for the console profile):
   `TSX_VARIANT=tsw1050 rootfs/mkrootfs.sh out/kernel out/work`
6. Card image:
   `image/mkcard.sh --model tsw1050 --uboot out/uboot/u-boot-common.imx out/kernel out/work out`
7. Offline check:
   `python3 image/check-card.py --model tsw1050 --uboot out/uboot/u-boot-common.imx --cfg out/uboot/u-boot-common.dcd.cfg out/tsx-xx50-tsw1050.img`

The result is `out/tsx-xx50-tsw1050.img.gz`. The variable `NAME` sets another
name, for example for the console profile.

The sound card of the TSW-1050 has the ALSA id `tsw1050aic3204`. `board.sh`
selects it from the device tree compatible `crestron,tsw1050`.

## Root file system

`rootfs/mkrootfs.sh` installs the Alpine packages of `rootfs/packages.txt`,
the TSX packages of `rootfs/packages-tsx.txt` and the meta package of the
profile (`tsx-xx50-console` or `tsx-xx50-tessera`) from the package
repository. The meta package brings the other TSX packages of the profile.
So `apk upgrade` also brings a later dependency of the meta package to the
panel. `PROFILE` picks the lines of both files, the services and the
users (`rootfs/profiles/console.list` and `tessera.list`, read by
`rootfs/profile.sh`). The image owns only the files of
`rootfs/profiles/image.list`: `/etc/inittab`, `/etc/fstab`, the profile
marker `/etc/tsx/profile` and, for the console profile, the flag
`/etc/tsx/boot-verbose`. The packages own all other panel files (table below).

The image installs the kernel package tsx-xx50-kernel-lts only when the
package has the kernel release and the kernel commit of the kernel out folder
(`rootfs/kernel-pkg.sh`). Else the build copies the modules and prints a
WARNING ([userland.md](userland.md), "Kernel package"). Set
`TSX_KERNEL_PKG=no` for a kernel tree with changes that are not committed,
because `kernel.commit` does not show them.

| Package | Source |
|---|---|
| tsx-base, tsx-autoupdate (both profiles); tsx-setup, tsx-panel-app (tessera) | tsx-linux-common |
| tsx-xx50-board | the files of `rootfs/board-files.txt` in `rootfs/overlay` of this repository (tag `board-v<version>`) |
| tsx-xx50-panel-app (tessera) | the panel app programs (one for each board), built from the source archives of a release |

`TSX_DEBUG_OVERLAY=<folder>` adds the files of a folder to the image and reads
`<folder>/apply.sh` in the build shell, with the image tree in `$T`. Use it for
a debug build. The folder is not part of this repository.

The image also gets the GPU firmware `qcom/yamato_pm4.fw` and
`qcom/yamato_pfp.fw` from the Alpine package `linux-firmware-qcom`.

## Panel app program

```sh
BOARD=tss752 tessera/build.sh out/tessera-tss752
BOARD=tsw1050 tessera/build.sh out/tessera-tsw1050
```

The panel app is Tessera. `tessera/build.sh` gets Tessera at a pinned tag,
writes the ESPHome configuration of one board (`BOARD`: `tss752` or
`tsw1050`, a file of `tessera/boards/`) and compiles the program
`out/tessera-<board>/tsx-panel-app`. The components `tsx_runtime`, `tsx_drm`,
`tsx_evdev` and `tsx_leds` are in `panel-app/esphome` of tsx-linux-common.
`TSX_COMMON` names that checkout. The patches to the ESPHome core are in
`tessera/esphome-patches` of this repo.
`COMMON_REF` holds the tag of tsx-linux-common that CI and a release use.
See [tessera.md](tessera.md).

The build has three parts:

1. ESPHome (in a Python venv on the host) writes the C++ project.
   ESPHome 2026.11 builds a host program with its own ninja generator and
   writes no `platformio.ini`. `tessera/generate.py` asks it for the
   PlatformIO files, so `compile.sh` and the package build stay as they are.
2. The script changes the paths of the host in the project to relative
   paths, or to the placeholder `@PROJECT_DIR@`.
3. `tessera/compile.sh` compiles the project with PlatformIO in an
   armv7 Alpine container. It links libdrm and libjpeg-turbo.

`tessera/mksource.sh` packs the project as
`tsx-xx50-panel-app-<board>-src-<version>.tar.gz`, with `LICENSE`, `NOTICE`
and the source for the AGPL. The package tsx-xx50-panel-app of tsx-aports
compiles the program of each board from its archive with `compile.sh`,
inside abuild.

The program holds no value of one panel. The service gives it the name, the
MAC and the API key at start ([userland.md](userland.md), "Panel app").

## Tests

| Test | What it checks | Needs |
|---|---|---|
| `ci/lint.sh` | `busybox sh -n` of the shell scripts, Python syntax, JSON, the doc links, the executable mode of the scripts | busybox, python3 |
| `tests/test-board.sh` | The board values from a made-up U-Boot env, `tsx-hw`, the panel app environment, the layouts, the apk repositories after `tsx-config apply`, the reboot rule of `tsx-autoupdate` for the xx50 packages | python3, a tsx-linux-common checkout (`TSX_COMMON`) |
| `tests/test-kernel-slots.sh` | `tsx-kernel-slots` on a card image file: the write to the normal slots, `promote`, `restore`, `check`, the rescue slot, the refusals, the model check (a uImage with the DTB of another board is refused, `--force`) | python3 |
| `tests/test-boot-ok.sh` | `tsx-boot-ok` on made-up U-Boot envs (the stock and the mainline U-Boot): the write, `--reset`, `--fallback`, the read-back, the refusals | docker (an armv7 Alpine container with u-boot-tools), python3 |
| `tests/test-uboot-tools.sh` | `uboot/dcd2imximage.py`, the U-Boot checks of `image/check-card.py` (the DCD, the env), `uboot/UBOOT_REV` | python3 |
| `tests/test-check-card-uboot.sh` | `image/check-card.py --uboot` on small made-up card images: a good card for each model, and bad cards (another U-Boot, a signature, a wrong DCD, the env, a kernel of the other model, a damaged CRC, the rescue slot, the labels, an overlap) | python3, device-tree-compiler |
| `tests/test-uboot-install.sh` | `tsx-uboot-install` on card image files: the write, the saved range, `--restore`, the refusals | busybox, python3 |
| `tests/test-init.sh` | The ramdisk program in its test mode: the U-Boot env, the rescue archive (files, links, devices, modes, damaged archives), the `RESCUE` file. With `RESCUE_IMG`, also the real rescue system | docker (an armv7 Alpine container with gcc), python3 |
| `tests/test-rescue-tools.sh` | `tsx-boot-rescue`, `tsx-boot-mainline` and `tsx-restore-stock` with fakes and card image files | busybox, python3 |
| `tests/test-card-tz.sh` | The time zone of a new card: `image/tz-select.sh` (the zone, `none`, the host default, the prompt), `image/data-tz.sh` (the file in the data partition, its modes, a card image file), the option `--tz` of `image/mkcard.sh` and the read of the file by `tsx-setup` | busybox, e2fsprogs, a tsx-linux-common checkout (`TSX_COMMON`) for the last check |
| `tests/test-install-rootfs.sh` | `tsx-install-rootfs` on file system image files | e2fsprogs, zstd |
| `tests/test-write-card.sh` | `image/write-card.sh` on small card image files and a made-up sysfs | none |
| `tests/test-update-card.sh` | `image/update-card.sh` on small card image files | e2fsprogs for the grow checks |
| `tests/test-armv7-retry.sh` | `ci/armv7-retry.sh`, the decision of the workflow `armv7-retry.yml`, on made-up job lists | jq |
| `tests/test-tsw1050.sh` | Not in CI. A test of a boot path that is not part of a release. | python3, device-tree-compiler, e2fsprogs, docker |
| `tests/test-profiles.sh` | The profile lists: every package in one list, the packages, services and users of each profile, the image files, `board-files.txt`, the use of the profile in `mkrootfs.sh` | busybox |
| `tests/test-kernel-pkg.sh` | `rootfs/kernel-pkg.sh` with a made-up apk: the kernel package for the same kernel release and commit, else copied modules and a WARNING | gzip |
| `tests/test-console.sh` | The console profile: the ssh key file of TSXLOG, the service `tsx-console`, the issue text for the login | busybox, gzip, a tsx-linux-common checkout (`TSX_COMMON`) |
| `tests/test-tessera-boards.sh` | The board files of Tessera (the glass, the grid, the light bars), the one `tsx-hw.yaml`, `gen.py` and `build.sh` for both boards, `TSX_BOARD_ID` of `board.sh` and the choice of the program `tsx-panel-app-<board>` | python3, a tsx-linux-common checkout (`TSX_COMMON`) |
| `tests/test-tessera-state.sh` | The screen state of Tessera (`tessera/tsx_tessera.h`, `tessera/tsx-hw.yaml`): every standby is a dark screen, the files `idled.state` and `screen.state`, and the read of `idled.state` by `tsx-autoupdate` | a C++ compiler (`CXX`, default `c++`), a tsx-linux-common checkout (`TSX_COMMON`) for the last check |
| `tests/qemu-image.sh` | A full card image in QEMU (vexpress-a9): OpenRC, the data partition, the setup page, the ssh login. With `INITRD` (the `initrd.cpio.gz` of `image/mkinitrd.sh`), also the boot through the ramdisk | a card image, a kernel from `tests/build-qemu-kernel.sh`, qemu-system-arm |

`uboot/fetch-uboot.sh` has its own CI job (`tests.yml`, job `fetch-uboot`). It fetches the commit of `uboot/UBOOT_REV` from GitHub and checks the tree. CI runs every test of the table except `tests/test-tsw1050.sh` and `tests/qemu-image.sh`.

Run the shell tests with busybox sh, the shell of the panel:
`busybox sh tests/test-board.sh`. The panel app needs the panel. QEMU has no
i.MX53 machine, no display and no GPU, so `tests/qemu-image.sh` does not
check the panel app.

## Development tools

| File | Function |
|---|---|
| `tessera/inject.py` | Writes touch and key events into an input device: `tap`, `hold`, `mtap`, `swipe`, `drag`, `key`. Use it only on a test panel. A tap on a tile of Tessera sends its Home Assistant action. |
| `tessera/send-layout.py` | Sends a demo layout to the running program ([tessera.md](tessera.md)). |

## CI

The workflows run on the arm64 runner `ubuntu-24.04-arm`.

Most hosts of this runner run armv7 containers natively. Some hosts (Neoverse-V3)
have no AArch32 and fail with `exec format error`. The jobs that run armv7
containers start with the step `armv7 host check` (`ci/armv7-runner.sh`). It
logs the CPU and runs one armv7 Alpine container. On a host without AArch32 it
fails within seconds with an error annotation. The workflow `armv7-retry.yml`
then re-runs the failed jobs, but only when every failed job failed at that
step. A run that failed for another reason is not re-run. The workflow re-runs
a run up to 4 times (`ci/armv7-retry.sh`, test: `tests/test-armv7-retry.sh`).
The repository uses no emulation. A `workflow_run` workflow works only from the
default branch, so `armv7-retry.yml` has no effect before it is on `main`.

| Workflow | Trigger | Jobs |
|---|---|---|
| `tests.yml` | push, pull request, manual | `ci/lint.sh`, the host tests with busybox sh (and `test-update-card.sh` with dash) |
| `kernel.yml` | push, pull request, manual | The kernel of `kernel/KERNEL_REV` for both boards (one uImage and one DTB for each board, checked for the right DTB), the ramdisk and the rescue system |
| `panel-app.yml` | push, pull request, manual | The panel app program (Tessera) and its source archive |
| `tessera-watch.yml` | every day, manual | A new Tessera tag (below) |
| `release.yml` | tag `v*`, manual | The release assets (below) |

### Tessera watch

`tessera-watch.yml` runs once a day (05:23 UTC) from `main`. It reads the
highest `screens-v*` tag of the Tessera repository with
`tessera/bump.sh --check`. If that tag is newer than `TESSERA_TAG` in
`tessera/build.sh`, the job makes the branch `tessera/<tag>` from `main`,
runs `tessera/bump.sh <tag>`, commits, pushes and opens a pull request
against `main`. It does nothing if the branch or a pull request for it
exists, also a closed one.

The new pull request replaces the older ones, because each one moves the pin
from `main`. So the job then closes the older open pull requests that it made,
with a comment that names the new one. `ci/tessera-old-prs.sh` lists them. It
leaves out a pull request with a commit of a person. The branches stay.

A push and a pull request made with `GITHUB_TOKEN` start no workflow. So the
job starts `panel-app.yml` and `tests.yml` on the new branch with
`gh workflow run` (`workflow_dispatch` is the one event that `GITHUB_TOKEN`
may start). The pull request shows both runs. The kernel workflow does not
build Tessera and does not run. The job has the permissions `contents: write`,
`pull-requests: write` and `actions: write`.

The pull request moves the pin only. A person reads the changes of Tessera,
fixes the build if it fails, and updates `docs/tessera.md` ("Version"). The
commit of the bot has no signature. The landing commit on `main` is made again
and signed.

Set this once for the repository: Settings, Actions, General, "Allow GitHub
Actions to create and approve pull requests".

To test the job, start it by hand (`gh workflow run tessera-watch.yml --ref
<branch>`). The input `dry_run` is true by default. The job then prints what
it would do and changes nothing. The test of the tag logic is
`tests/test-tessera-bump.sh`. The test of the list of older pull requests is
`tests/test-tessera-old-prs.sh`.

## Release

A release has two tags on the same commit:

- `board-v<version>`: the source of the package tsx-xx50-board (the GitHub
  archive of the tag).
- `v<version>`: `release.yml` builds the release assets.

| Asset | Content | User |
|---|---|---|
| `tsx-xx50-kernel-lts-bundle.tar.zst` | `uImage-tss752`, `uImage-tsw1050`, uInitrd, `tsx-xx50-rescue.img`, the DTBs of both boards, the modules, `kernel.release`, `kernel.commit`, `CHECKSUMS.sha256` | the package tsx-xx50-kernel-lts |
| `tsx-xx50-panel-app-<board>-src-<version>.tar.gz` | the generated C++ project of the panel app (Tessera) for one board, `compile.sh`, `BUILDINFO`, `LICENSE`, `NOTICE`, the source for the AGPL | the package tsx-xx50-panel-app |
| `tsx-xx50-panel-app-<board>-<version>.tar.gz` | the program of one board that CI compiled, with `BUILDINFO` | a check |
| `tsx-xx50-card-parts.tar.zst`, `tsx-xx50-card-parts-console.tar.zst` | `kernel/uImage` (the `uImage-tss752`), `work/uInitrd`, `work/tsx-xx50-rescue.img`, `work/rootfs.ext4`, `work/data.ext4`, `rootfs.manifest`. The first has the profile tessera, the second the profile console. | `image/mkcard.sh` |
| `SHA256SUMS` | the sha256 of each asset | |

CI cannot build a full card image of the stock U-Boot kind. The image needs
the stock U-Boot and its env, and only the stock card of a panel holds them.
The user completes the card with the card parts and a dump of the stock card
([install.md](install.md)). The card parts are for the TSS-752. A TSW-1050
card is built from source (see "Card with mainline U-Boot (TSW-1050)").

The card parts need the xx50 packages of the release in the package
repository. The order of a release:

1. Push the tags. `release.yml` builds the kernel bundle and the panel app
   assets. It skips the card parts when the repository has no xx50 packages
   of the release.
2. Change the xx50 recipes of tsx-aports to the new tags and assets, with
   their checksums. Its CI builds and publishes the packages. The recipe of
   tsx-xx50-kernel-lts must move when `kernel/KERNEL_REV` changes. Else the
   card parts of step 3 have no kernel package.
3. Run `release.yml` again with the tag (images only):
   `gh workflow run release.yml -f tag=v<version>`. It builds the card parts
   from the kernel bundle of the release and the published packages.

### Test builds

The testing channel of tsx-aports can build a package from the archive of
one commit. The package tsx-xx50-panel-app cannot use that archive: its
source is the generated project of a release, and ESPHome does not run in
the armv7 package build. A test build of the panel app uses the tag
`v<next>_pre<YYYYMMDD>` (for example `v0.3.11_pre20261028`) and no
`board-v` tag.

- `release.yml` builds the assets of a release and marks the release as a
  pre-release. A pre-release is never the latest release.
- The run skips the card parts, because stable has no packages of that
  version.
- The recipe on the branch `testing` of tsx-aports uses the `pkgver`
  `<next>_pre<YYYYMMDD>`. apk sorts it after the last release and before
  `<next>`.
- Put the tags of the release `<next>` on the commit of the test build.
