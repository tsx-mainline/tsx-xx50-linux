#!/bin/sh
# Build the xx50 root file system (Alpine armv7, OpenRC, the shared tsx
# userland of tsx-linux-common, the xx50 board layer and, by the profile, the
# panel app) as an ext4 image.
#
#   [PROFILE=console|tessera] rootfs/mkrootfs.sh <kernel-out-dir> <out-dir>
#
# Env: PROFILE          tessera (default) or console. The profile decides the
#                       packages, the services and the users of the image
#                       (rootfs/profiles/*.list, docs/userland.md "Profiles").
#                       tessera: Tessera is the panel app, with the setup page.
#                       console: a text login on the LCD and ssh, no panel app.
#                       The file /etc/tsx/profile of the image names the profile.
#      AUTHORIZED_KEYS  optional, a file with the ssh public key(s) for root.
#                       Without it, the image has no root key. Set the key
#                       on the setup page (profile tessera), or with the file
#                       SSH-KEY.TXT on the TSXLOG partition (profile console,
#                       tsx-console-key).
#      TSX_APK_LOCAL    optional, a tsx-aports repository tree with
#                       v3.24/common/armv7 and v3.24/xx50/armv7 (signed
#                       packages and APKINDEX.tar.gz), for packages that are
#                       not published yet.
#      TSX_BOARD_FILES  repo: take the files of rootfs/board-files.txt from this
#                       repository and not from the package tsx-xx50-board
#                       (for a change that the package does not have yet). The
#                       variant tsw1050 does this always.
#      TSX_APK_URL      the repository URL that the panel lists (default
#                       https://tsx-aports.unexceptional.net). The build
#                       takes the packages from there (common and xx50).
#                       apk takes the newest version of all repositories.
#      ROOTFS_MB        size of the ext4 image in MiB (default 1536).
#      DATA_MB          size of the empty data partition image in MiB (default 512).
#      TSX_KERNEL_PKG   auto (default) or no. auto: the image installs the
#                       package tsx-xx50-kernel-lts when it has the kernel of
#                       <kernel-out-dir> (rootfs/kernel-pkg.sh). no: always
#                       copy the modules as files that no package owns.
#      ALPINE           Alpine branch (default v3.24).
#      TSX_REV          the repo revision for /etc/tsx/build.txt (default: git HEAD).
#      TSX_VARIANT      tss752 (default) or tsw1050. tsw1050 is the root file
#                       system of the TSW-1050. It uses the ALSA card id
#                       tsw1050aic3204 in /etc/asound.conf and takes the board
#                       files of rootfs/board-files.txt from rootfs/overlay (they
#                       know the TSW-1050; the tsx-xx50-board package of the
#                       release may not).
#      TSX_DEBUG_OVERLAY optional, a folder of files for a debug build. The
#                       build copies it into the image. When the folder has
#                       the file apply.sh, the build reads it with the root
#                       of the image tree in $T. The folder is not part of
#                       this repository.
#      TSX_PANEL_APP_BIN optional, a panel app program (tessera/build.sh
#                       of this repository) that replaces
#                       /usr/local/bin/tsx-panel-app and tsx-panel-app-<variant> of
#                       the package, for a test of a change before its release.
# The build runs in an armv7 Alpine container (docker, --platform linux/arm/v7;
# a host of another architecture needs qemu-user binfmt support).
# Output: <out-dir>/rootfs.ext4, rootfs.manifest (package versions) and
# data.ext4 (an empty ext4 "tsxdata" for p3: tsx-data moves the writable
# state there at the first boot).
# The root password is locked. Login is by ssh key only (AUTHORIZED_KEYS or
# the setup page).
set -eu
[ $# -eq 2 ] || { awk 'NR > 1 && !/^#/ {exit} NR > 1 {print}' "$0"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
KOUT=$(cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
KEYS=/dev/null
PAPP=/dev/null
DBG=/dev/null
if [ -n "${TSX_DEBUG_OVERLAY:-}" ]; then
	[ -d "$TSX_DEBUG_OVERLAY" ] || { echo "ERROR: TSX_DEBUG_OVERLAY $TSX_DEBUG_OVERLAY is not a folder" >&2; exit 1; }
	DBG=$(cd "$TSX_DEBUG_OVERLAY" && pwd)
fi
if [ -n "${TSX_PANEL_APP_BIN:-}" ]; then
	PAPP=$(cd "$(dirname "$TSX_PANEL_APP_BIN")" && pwd)/$(basename "$TSX_PANEL_APP_BIN")
	[ -s "$PAPP" ] || { echo "ERROR: TSX_PANEL_APP_BIN $PAPP is missing" >&2; exit 1; }
fi
if [ -n "${AUTHORIZED_KEYS:-}" ]; then
	KEYS=$(cd "$(dirname "$AUTHORIZED_KEYS")" && pwd)/$(basename "$AUTHORIZED_KEYS")
	grep -q -E '^(ssh-|ecdsa-|sk-)' "$KEYS" || { echo "ERROR: $KEYS holds no ssh public key" >&2; exit 1; }
	if grep -q 'PRIVATE KEY' "$KEYS"; then echo "ERROR: $KEYS is a private key" >&2; exit 1; fi
fi
APKS=
[ -z "${TSX_APK_LOCAL:-}" ] || APKS=$(cd "$TSX_APK_LOCAL" && pwd)
ROOTFS_MB=${ROOTFS_MB:-1536}
DATA_MB=${DATA_MB:-512}
ALPINE=${ALPINE:-v3.24}
IMAGE=${ALPINE_IMAGE:-alpine:3.24}
TSX_APK_URL=${TSX_APK_URL:-https://tsx-aports.unexceptional.net}
REL=$(cat "$KOUT/kernel.release")
REV=${TSX_REV:-$(git -C "$HERE/.." rev-parse --short HEAD 2>/dev/null || echo unknown)}
VARIANT=${TSX_VARIANT:-tss752}
case "$VARIANT" in tss752|tsw1050) ;; *) echo "ERROR: TSX_VARIANT must be tss752 or tsw1050" >&2; exit 1;; esac
BOARD_FILES=${TSX_BOARD_FILES:-package}
case "$BOARD_FILES" in package|repo) ;; *) echo "ERROR: TSX_BOARD_FILES must be package or repo" >&2; exit 1;; esac
[ "$VARIANT" != tsw1050 ] || BOARD_FILES=repo
# The profile picks the packages, the services and the users (rootfs/profiles).
PROFILE=${PROFILE:-tessera}
sh "$HERE/profile.sh" includes "$PROFILE" >/dev/null || exit 1
PKGS="$(sh "$HERE/profile.sh" packages "$PROFILE" "$HERE/packages.txt" | tr '\n' ' ') $(sh "$HERE/profile.sh" packages "$PROFILE" "$HERE/packages-tsx.txt" | tr '\n' ' ')"
# The meta package of the profile, as on the xx60. It pulls the packages of the
# profile, so apk upgrade also brings a later dependency of it to the panel.
PKGS="$PKGS tsx-xx50-$PROFILE"
SVC_BOOT=$(sh "$HERE/profile.sh" entries "$PROFILE" svc | awk '$1 == "boot" { print $2 }' | tr '\n' ' ')
SVC_DEFAULT=$(sh "$HERE/profile.sh" entries "$PROFILE" svc | awk '$1 == "default" { print $2 }' | tr '\n' ' ')
USERS=$(sh "$HERE/profile.sh" entries "$PROFILE" user | tr '\n' ' ')
STEPS=$(sh "$HERE/profile.sh" entries "$PROFILE" step | tr '\n' ' ')
if [ -n "$APKS" ]; then
	for c in common xx50; do
		[ -r "$APKS/$ALPINE/$c/armv7/APKINDEX.tar.gz" ] || { echo "ERROR: no $ALPINE/$c/armv7/APKINDEX.tar.gz in $APKS" >&2; exit 1; }
	done
fi

echo "== rootfs: profile $PROFILE, Alpine $ALPINE armv7, kernel modules $REL, ${ROOTFS_MB} MiB, variant $VARIANT"
docker run --rm --platform linux/arm/v7 \
	-v "$HERE:/src:ro" -v "$KOUT:/kout:ro" -v "$KEYS:/keys:ro" -v "$PAPP:/papp:ro" -v "$DBG:/dbg:ro" -v "${APKS:-$HERE}:/apks:ro" -v "$OUT:/out" \
	-e LOCAL_APKS="${APKS:+yes}" \
	-e VARIANT="$VARIANT" -e PROFILE="$PROFILE" -e BOARD_FILES="$BOARD_FILES" -e PKGS="$PKGS" -e SVC_BOOT="$SVC_BOOT" -e SVC_DEFAULT="$SVC_DEFAULT" \
	-e USERS="$USERS" -e STEPS="$STEPS" -e ALPINE="$ALPINE" -e ROOTFS_MB="$ROOTFS_MB" -e DATA_MB="$DATA_MB" -e REL="$REL" -e REV="$REV" -e OWNER="$(id -u):$(id -g)" \
	-e TSX_APK_URL="${TSX_APK_URL%/}" -e TSX_KERNEL_PKG="${TSX_KERNEL_PKG:-auto}" \
	"$IMAGE" sh -euc '
	printf "https://dl-cdn.alpinelinux.org/alpine/%s/main\nhttps://dl-cdn.alpinelinux.org/alpine/%s/community\n" $ALPINE $ALPINE > /etc/apk/repositories
	apk add -q --no-cache e2fsprogs figlet zstd >/dev/null
	T=/tmp/target
	mkdir -p $T/etc/apk/keys
	# The signing key of tsx-aports (the tsx-keys package ships the same file).
	cp /src/overlay/etc/apk/keys/*.rsa.pub /etc/apk/keys/
	cp -a /etc/apk/keys/. $T/etc/apk/keys/
	{
		[ -z "$LOCAL_APKS" ] || { echo /apks/$ALPINE/common; echo /apks/$ALPINE/xx50; }
		echo "$TSX_APK_URL/$ALPINE/common"; echo "$TSX_APK_URL/$ALPINE/xx50"
		cat /etc/apk/repositories
	} > /tmp/repositories
	echo "-- install packages"
	# A category that the public tree does not have yet (a local build with
	# TSX_APK_LOCAL) is not an error.
	apk add --root $T --initdb --update-cache -q --force-missing-repositories --keys-dir /etc/apk/keys --repositories-file /tmp/repositories $PKGS
	# The panel lists the repositories of this project first (tsx-config
	# apply keeps this block, panel.conf APK_URL changes it).
	{
		echo "# tsx-aports (tsx-config apply. panel.conf APK_URL)"
		echo "$TSX_APK_URL/$ALPINE/common"
		echo "$TSX_APK_URL/$ALPINE/xx50"
		cat /etc/apk/repositories
	} > $T/etc/apk/repositories
	printf "%s\n" "$TSX_APK_URL" > $T/etc/tsx/apk-url.default
	case " $STEPS " in *" gpu-firmware "*)
		echo "-- GPU firmware: yamato_pm4.fw and yamato_pfp.fw (Z430) from linux-firmware-qcom"
		mkdir -p /tmp/fw $T/lib/firmware/qcom
		(cd /tmp/fw && apk fetch -q --no-cache linux-firmware-qcom >/dev/null &&
			gzip -dc linux-firmware-qcom-*.apk | tar -x lib/firmware/qcom/yamato_pfp.fw.zst lib/firmware/qcom/yamato_pm4.fw.zst &&
			zstd -dq --rm lib/firmware/qcom/yamato_pfp.fw.zst lib/firmware/qcom/yamato_pm4.fw.zst)
		cp /tmp/fw/lib/firmware/qcom/yamato_pfp.fw /tmp/fw/lib/firmware/qcom/yamato_pm4.fw $T/lib/firmware/qcom/;;
	esac
	echo "-- image files, modules, keys"
	# The packages own the panel software. The image owns only the files of
	# profiles/image.list (fstab, inittab, the profile marker, boot-verbose).
	sh /src/profile.sh stage $PROFILE $T
	mkdir -p $T/lib/modules $T/data $T/mnt/tsxlog $T/var/lib/misc
	# The kernel package owns the modules when it has this kernel.
	sh /src/kernel-pkg.sh $T /kout /tmp/repositories
	mkdir -p $T/root/.ssh
	chmod 700 $T/root/.ssh
	if [ -s /keys ]; then
		cp /keys $T/root/.ssh/authorized_keys
		chmod 600 $T/root/.ssh/authorized_keys
	fi
	sed -i "s/^root:[^:]*:/root:*:/" $T/etc/shadow
	# The floor of the boot clock (swclock).
	touch $T/var/lib/misc/openrc-shutdowntime
	printf "xx50\nrepo: %s\nkernel: %s\nalpine: %s\nprofile: %s\nbuilt: %s\n" "$REV" "$REL" "$ALPINE" "$PROFILE" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > $T/etc/tsx/build.txt
	if [ "$VARIANT" = tsw1050 ]; then
		echo "-- TSW-1050: the board files of this repository"
		printf "variant: tsw1050\n" >> $T/etc/tsx/build.txt
		# The ALSA card id of the TSW-1050 (board.sh gives the same id).
		sed -i "s/tss752aic3204/tsw1050aic3204/g" $T/etc/asound.conf
	fi
	if [ "$BOARD_FILES" = repo ]; then
		echo "-- board files of this repository (rootfs/board-files.txt)"
		grep -v -e "^#" -e "^$" /src/board-files.txt | while read -r f; do
			install -D -m "$(stat -c %a /src/overlay/$f)" /src/overlay/$f $T/$f
			# A checkout with umask 002 has group-writable files.
			chmod go-w $T/$f
		done
	fi
	date -u +%Y%m%d%H%M > $T/etc/tsx/build-id
	echo "-- users and services"
	for u in $USERS; do
		case $u in
		tsx-setup) chroot $T /bin/sh -ec "getent passwd tsx-setup >/dev/null || adduser -D -H -s /sbin/nologin -g \"on-panel setup page\" tsx-setup
getent group tsx-setup-screen >/dev/null || addgroup -S tsx-setup-screen
addgroup tsx-setup tsx-setup-screen 2>/dev/null || true";;
		tsx-panel-app) chroot $T /bin/sh -ec "getent group tsx-panel-app >/dev/null || addgroup -S tsx-panel-app
getent passwd tsx-panel-app >/dev/null || adduser -S -D -H -h /dev/null -s /sbin/nologin -G tsx-panel-app -g \"panel app\" tsx-panel-app
for g in video input audio tsx-setup-screen; do addgroup tsx-panel-app \$g 2>/dev/null || true; done";;
		*) echo "ERROR: no rule for the user $u" >&2; exit 1;;
		esac
	done
	# A package can add a service to a runlevel in its post-install script. The
	# lists of the profile decide which tsx-* services an image has.
	for r in boot default; do
		for f in $T/etc/runlevels/$r/tsx-*; do
			[ -e "$f" ] || [ -L "$f" ] || continue
			n=${f##*/}
			case " $SVC_BOOT $SVC_DEFAULT " in *" $n "*) ;; *) echo "-- not in the profile $PROFILE: $n ($r)"; rm -f "$f";; esac
		done
	done
	chroot $T /bin/sh -e <<CH
for s in devfs dmesg udev udev-trigger udev-settle; do rc-update -q add \$s sysinit; done
for s in root localmount modules sysctl hostname bootmisc syslog swclock seedrng udev-postmount machine-id; do
	[ -e /etc/init.d/\$s ] && rc-update -q add \$s boot || echo "no service \$s"
done
for s in $SVC_BOOT; do
	[ -e /etc/init.d/\$s ] && rc-update -q add \$s boot || { echo "MISSING service \$s"; exit 1; }
done
for s in $SVC_DEFAULT; do
	[ -e /etc/init.d/\$s ] && rc-update -q add \$s default || { echo "MISSING service \$s"; exit 1; }
done
for s in mount-ro killprocs savecache; do rc-update -q add \$s shutdown; done
echo tsx-xx50 > /etc/hostname
printf "127.0.0.1\tlocalhost tsx-xx50\n::1\t\tlocalhost\n" > /etc/hosts
mkdir -p /etc/crontabs && touch /etc/crontabs/root
rm -f /etc/fw_env.config
CH
	# The console font of the screen: the board value TSX_CONSOLE_FONT of board.sh
	# (the board is picked by a made-up device tree compatible). tsx-console
	# sets the same file at boot, so one image can serve both boards.
	if [ -f $T/etc/conf.d/consolefont ]; then
		mkdir -p /tmp/dt
		printf "crestron,%s\0" "$VARIANT" > /tmp/dt/compatible
		F=$(TSX_DT_ROOT=/tmp/dt sh -c ". /src/overlay/usr/local/lib/tsx/board.sh; echo \$TSX_CONSOLE_FONT")
		[ -n "$F" ] || { echo "ERROR: board.sh has no TSX_CONSOLE_FONT" >&2; exit 1; }
		sed -i "s|^consolefont=.*|consolefont=\"/usr/share/consolefonts/$F.psf.gz\"|" $T/etc/conf.d/consolefont
	fi
	if [ -d /dbg ] && [ -n "$(ls -A /dbg 2>/dev/null)" ]; then
		echo "-- debug overlay"
		cp -a /dbg/. $T/
		if [ -f /dbg/apply.sh ]; then rm -f $T/apply.sh; . /dbg/apply.sh; fi
	fi
	if [ -s /papp ] && [ "$PROFILE" = tessera ]; then
		echo "-- the panel app program of TSX_PANEL_APP_BIN replaces the one of the package"
		install -m 755 /papp $T/usr/local/bin/tsx-panel-app
		install -m 755 /papp $T/usr/local/bin/tsx-panel-app-$VARIANT
	fi
	chown -R 0:0 $T/etc $T/usr/local $T/root $T/lib/modules
	chmod -R go-w $T/lib/modules
	sh /src/check-image-modes.sh $T
	rm -rf $T/var/cache/apk/*
	apk --root $T info -v 2>/dev/null | sort > /out/rootfs.manifest
	echo "-- ext4 image"
	rm -f /out/rootfs.ext4
	mkfs.ext4 -q -L tsxroot -d $T /out/rootfs.ext4 ${ROOTFS_MB}M
	du -sh $T | sed "s/^/rootfs content: /"
	rm -f /out/data.ext4
	mkfs.ext4 -q -L tsxdata /out/data.ext4 ${DATA_MB}M
	chown $OWNER /out/rootfs.ext4 /out/rootfs.manifest /out/data.ext4
'
echo "== done: $OUT/rootfs.ext4"
