#!/bin/sh
# Host test for the image profiles (rootfs/profiles/*.list, rootfs/profile.sh,
# rootfs/board-files.txt). It needs no compiler, no container and no panel. It
# runs the same profile.sh that mkrootfs.sh calls, and so checks what each
# image holds:
#   - every package is in exactly one list, and the lists and the package
#     files name the same packages
#   - tessera (the default) has the packages, services and users of the full
#     image and holds console
#   - console is the minimum: the board layer and the boot chain, no panel app,
#     no setup page, no panel control, no Home Assistant, no user
#   - the files that the image keeps (image.list): fstab, inittab, the profile
#     marker and the flag boot-verbose. The packages own all other files
#   - board-files.txt names all board files of rootfs/overlay
#   - mkrootfs.sh passes the profile to profile.sh
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
R=$HERE/rootfs
PS=$R/profile.sh
OV=$R/overlay
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
N=0 F=0
ok()  { N=$((N + 1)); echo "  ok: $*"; }
bad() { F=$((F + 1)); echo "  FAIL: $*"; }
eq() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

echo "== syntax =="
for f in profile.sh mkrootfs.sh check-image-modes.sh; do
	busybox sh -n "$R/$f" && ok "$f passes busybox sh -n" || bad "$f: busybox sh -n"
done
for p in console tessera; do
	eq "$(busybox sh "$PS" entries $p | md5sum)" "$(sh "$PS" entries $p | md5sum)" "busybox gives the same entries as sh for $p"
done

echo "== the lists hold only entries that the build uses =="
kinds=$(for l in console tessera; do awk '/^[ \t]*(#|$)/ { next } { print $1 }' "$R/profiles/$l.list"; done | sort -u | tr '\n' ' ')
eq "$kinds" "pkg step svc user " "the lists use the kinds pkg, step, svc and user"
for s in $(for l in console tessera; do awk '$1 == "step" { print $2 }' "$R/profiles/$l.list"; done | sort); do
	grep -q "\*\" $s \"\*" "$R/mkrootfs.sh" && ok "step $s is known" || bad "step $s: nothing in mkrootfs.sh asks for it"
done
for u in $(sh "$PS" entries tessera user); do
	grep -q "^		$u)" "$R/mkrootfs.sh" && ok "user $u has a rule in mkrootfs.sh" || bad "user $u: no rule in mkrootfs.sh"
done
for s in $(sh "$PS" entries tessera svc | awk '$1 != "boot" && $1 != "default" { print "bad runlevel in " $0 }'); do bad "$s"; done

echo "== every package is in exactly one list =="
for l in console tessera; do awk '$1 == "pkg" { print $2 }' "$R/profiles/$l.list"; done | sort > "$T/pkgs"
eq "$(uniq -d "$T/pkgs")" "" "no package is in two lists"
for f in packages.txt packages-tsx.txt; do grep -v '^#' "$R/$f" | sed 's/=.*//' | grep -v '^$'; done | sort > "$T/pkgfiles"
eq "$(comm -3 "$T/pkgs" "$T/pkgfiles" | tr -d '\t' | tr '\n' ' ')" "" "the lists and packages.txt, packages-tsx.txt name the same packages"

echo "== tessera: the full image =="
for f in packages.txt packages-tsx.txt; do
	grep -v '^#' "$R/$f" | grep -v '^$' > "$T/all.$f"
	sh "$PS" packages tessera "$R/$f" > "$T/t.$f"
	[ "$(sort "$T/all.$f")" = "$(sort "$T/t.$f")" ] && ok "$f: tessera installs every line" || bad "$f: tessera differs from the file"
done
want_default="dbus avahi-daemon tsx-cpufreq tsx-touch tsx-audio tsx-boot-ok tsx-autoupdate tsx-panel-app tsx-panelctl tsx-setup-helper tsx-setupd networking chronyd sshd crond watchdog local"
eq "$(sh "$PS" entries tessera svc | awk '$1 == "default" { print $2 }' | sort | tr '\n' ' ')" "$(echo $want_default | tr ' ' '\n' | sort | tr '\n' ' ')" "tessera: the services of the default runlevel"
eq "$(sh "$PS" entries tessera svc | awk '$1 == "boot" { print $2 }' | sort | tr '\n' ' ')" "consolefont tsx-config tsx-console tsx-data tsx-hostname tsx-setup " "tessera: the services of the boot runlevel"
eq "$(sh "$PS" entries tessera user | sort | tr '\n' ' ')" "tsx-panel-app tsx-setup " "tessera: the users"
for p in tsx-keys libdrm libjpeg-turbo libstdc++ font-terminus evtest htop; do
	sh "$PS" has tessera pkg $p && ok "tessera has package $p" || bad "tessera lacks package $p"
done
eq "$(sh "$PS" includes tessera)" "console tessera" "tessera holds console"

echo "== console =="
eq "$(sh "$PS" includes console)" console "console holds only itself"
for p in tsx-xx50-panel-app tsx-panel-app tsx-setup libdrm libjpeg-turbo libstdc++ tsx-rescue-ui evtest ethtool libgpiod htop dosfstools openssh-client-default; do
	sh "$PS" has console pkg $p && bad "console has package $p" || ok "console has no package $p"
done
eq "$(sh "$PS" entries console pkg | grep '^tsx-' | tr '\n' ' ')" "tsx-keys " "console names one tsx package: the keys (the meta package brings the others)"
for p in openssh-server busybox font-terminus alsa-utils python3 u-boot-tools i2c-tools chrony ifupdown-ng; do
	sh "$PS" has console pkg $p && ok "console keeps package $p" || bad "console lacks package $p"
done
eq "$(sh "$PS" entries console svc | awk '$1 == "default" { print $2 }' | sort | tr '\n' ' ')" "chronyd crond local networking sshd tsx-audio tsx-autoupdate tsx-boot-ok tsx-touch watchdog " "console: the services of the default runlevel"
eq "$(sh "$PS" entries console svc | awk '$1 == "boot" { print $2 }' | sort | tr '\n' ' ')" "consolefont tsx-config tsx-console tsx-data tsx-hostname tsx-setup " "console: the services of the boot runlevel"
for s in tsx-panelctl tsx-cpufreq tsx-panel-app tsx-setup-helper tsx-setupd; do
	sh "$PS" has console svc $s && bad "console starts $s" || ok "console does not start $s"
done
eq "$(sh "$PS" entries console user | tr '\n' ' ')" "" "console has no panel app or setup user"
sh "$PS" has console step gpu-firmware && ok "console: build step gpu-firmware (the board layer loads msm)" || bad "console lacks gpu-firmware"

echo "== image.list: the files that the image keeps =="
imgs=$(awk '/^[ \t]*(#|$)/ { next } $1 == "image" { print $2 }' "$R/profiles/image.list" | sort | tr '\n' ' ')
eq "$imgs" "etc/conf.d/consolefont etc/fstab etc/inittab etc/tsx/boot-verbose etc/tsx/profile " "image.list names consolefont, fstab, inittab, the profile marker and boot-verbose"
for f in $imgs; do [ -e "$OV/$f" ] || [ -e "$R/profiles/console/overlay/$f" ] || [ -e "$R/profiles/tessera/overlay/$f" ] || bad "image.list: $f is nowhere"; done
for p in console tessera; do
	rm -rf "$T/img-$p"; sh "$PS" stage $p "$T/img-$p" >/dev/null
	got=$(cd "$T/img-$p" && find . -type f | sed 's|^\./||' | sort | tr '\n' ' ')
	case $p in
	console) want="etc/conf.d/consolefont etc/fstab etc/inittab etc/tsx/boot-verbose etc/tsx/profile ";;
	tessera) want="etc/fstab etc/inittab etc/tsx/profile ";;
	esac
	eq "$got" "$want" "stage $p copies only the image files"
done
eq "$(cat "$T/img-console/etc/tsx/profile")" console "console has the marker /etc/tsx/profile"
eq "$(cat "$T/img-tessera/etc/tsx/profile")" tessera "tessera has the marker /etc/tsx/profile"
[ ! -s "$T/img-console/etc/tsx/boot-verbose" ] && ok "console: boot-verbose is an empty flag file" || bad "console: boot-verbose is not empty"
[ ! -e "$T/img-tessera/etc/tsx/boot-verbose" ] && ok "tessera has no boot-verbose (the splash stays)" || bad "tessera has boot-verbose"
cmp -s "$T/img-console/etc/inittab" "$R/profiles/console/overlay/etc/inittab" && ok "console: the console inittab" || bad "console: wrong inittab"
cmp -s "$T/img-tessera/etc/inittab" "$OV/etc/inittab" && ok "tessera: the inittab of the overlay" || bad "tessera: wrong inittab"
cmp -s "$T/img-tessera/etc/fstab" "$OV/etc/fstab" && ok "fstab comes from the overlay" || bad "wrong fstab"
grep -Eq '^tty1::respawn:/sbin/getty 38400 tty1$' "$T/img-console/etc/inittab" && ok "console: the stock getty on tty1" || bad "console: no login on tty1"
grep -q '^consolefont="/usr/share/consolefonts/ter-118b.psf.gz"$' "$T/img-console/etc/conf.d/consolefont" && ok "console: the font of the 800x480 screen" || bad "console: consolefont"
[ ! -e "$T/img-tessera/etc/conf.d/consolefont" ] && ok "tessera: no consolefont file" || bad "tessera has consolefont"
grep -Eq '^ttymxc0::respawn:/sbin/getty ' "$T/img-console/etc/inittab" && ok "console: getty on the serial port" || bad "console: no serial getty"
grep -Eq '^tty[0-9]::' "$T/img-tessera/etc/inittab" && bad "tessera: a login on tty1" || ok "tessera: no login on tty1 (Tessera owns the screen)"
grep -Eq '^ttymxc0::respawn:/sbin/getty ' "$T/img-tessera/etc/inittab" && ok "tessera: serial getty stays" || bad "tessera: no serial getty"
for p in console tessera; do
	(umask 002; sh "$PS" stage $p "$T/real2-$p" >/dev/null)
	eq "$(find "$T/real2-$p" -type f -perm /022 | tr '\n' ' ')" "" "stage $p with umask 002: no image file is writable by the group or others"
done
mkdir -p "$T/pd/tessera/overlay/etc" "$T/ov/etc"; echo overlay > "$T/ov/etc/fstab"; echo profile > "$T/pd/tessera/overlay/etc/fstab"
printf 'image etc/fstab\nimage etc/missing\n' > "$T/pd/image.list"
TSX_PROFILE_DIR=$T/pd TSX_OVERLAY_DIR=$T/ov sh "$PS" stage tessera "$T/wins" 2>/dev/null
eq "$(cat "$T/wins/etc/fstab" 2>/dev/null)" "profile" "a file of the profile wins over the overlay"
eq "$(cd "$T/wins" && find . -type f | tr '\n' ' ')" "./etc/fstab " "a listed file that nobody has is skipped"

echo "== check-image-modes.sh =="
mkdir -p "$T/m/etc/tsx" "$T/m/etc/conf.d"; for f in etc/fstab etc/inittab etc/tsx/profile etc/tsx/boot-verbose etc/conf.d/consolefont; do : > "$T/m/$f"; chmod 644 "$T/m/$f"; done
id=$(id -u); gid=$(id -g)
TSX_IMAGE_UID=$id TSX_IMAGE_GID=$gid sh "$R/check-image-modes.sh" "$T/m" >/dev/null 2>&1 && ok "check-image-modes: good files" || bad "check-image-modes refused good files"
chmod 664 "$T/m/etc/inittab"
TSX_IMAGE_UID=$id TSX_IMAGE_GID=$gid sh "$R/check-image-modes.sh" "$T/m" >/dev/null 2>&1 && bad "check-image-modes accepted a group-writable inittab" || ok "check-image-modes refuses a group-writable inittab"

echo "== board-files.txt =="
grep -v -e '^#' -e '^$' "$R/board-files.txt" | sort > "$T/bf"
(cd "$OV" && find . -type f | sed 's|^\./||' | sort) | grep -v -e '^etc/fstab$' -e '^etc/inittab$' -e '^etc/apk/keys/' > "$T/ovf"
eq "$(comm -3 "$T/bf" "$T/ovf" | tr -d '\t' | tr '\n' ' ')" "" "board-files.txt names every board file of rootfs/overlay"
eq "$(uniq -d "$T/bf")" "" "board-files.txt has no line twice"

echo "== mkrootfs.sh uses the profile =="
grep -q 'PROFILE=${PROFILE:-tessera}' "$R/mkrootfs.sh" && ok "the default profile is tessera" || bad "mkrootfs.sh: default profile"
grep -q 'sh /src/profile.sh stage $PROFILE $T' "$R/mkrootfs.sh" && ok "mkrootfs.sh stages the image files of the profile" || bad "mkrootfs.sh: no stage"
grep -q 'profile: %s' "$R/mkrootfs.sh" && ok "build.txt names the profile" || bad "mkrootfs.sh: no profile in build.txt"
sh "$PS" includes nothing >/dev/null 2>&1 && bad "an unknown profile is accepted" || ok "an unknown profile is refused"
sh "$PS" stage nothing "$T/x" >/dev/null 2>&1 && bad "stage accepts an unknown profile" || ok "stage refuses an unknown profile"
echo 6.18.0 > "$T/kernel.release"
out=$(PROFILE=nothing sh "$R/mkrootfs.sh" "$T" "$T/out" 2>&1) && bad "mkrootfs.sh accepts an unknown profile" || { echo "$out" | grep -q "unknown profile 'nothing'" && ok "mkrootfs.sh refuses an unknown profile" || bad "mkrootfs.sh: $out"; }

echo "== mkrootfs.sh installs the meta package of the profile =="
# A fake docker prints the package list that mkrootfs.sh gives to the build
# container.
mkdir -p "$T/fake"
cat > "$T/fake/docker" <<'EOF'
#!/bin/sh
for a; do case $a in PKGS=*) echo "$a";; esac; done
EOF
chmod 755 "$T/fake/docker"
for p in console tessera; do
	pk=$(PATH="$T/fake:$PATH" PROFILE=$p sh "$R/mkrootfs.sh" "$T" "$T/out-$p" 2>&1 | sed -n 's/^PKGS=//p' | tr -s ' ' '\n')
	eq "$(echo "$pk" | grep -x -c "tsx-xx50-$p")" 1 "$p: mkrootfs.sh installs tsx-xx50-$p"
	eq "$(echo "$pk" | grep '^tsx-' | sort | tr '\n' ' ')" "tsx-keys tsx-xx50-$p " "$p: no other tsx package by name"
done

echo "== the console font =="
font() { TSX_DT_ROOT=$T/dt-$1 sh -c ". $OV/usr/local/lib/tsx/board.sh; echo \$TSX_CONSOLE_FONT"; }
mkdir -p "$T/dt-a" "$T/dt-b"; printf 'crestron,tss752\0' > "$T/dt-a/compatible"; printf 'crestron,tsw1050\0' > "$T/dt-b/compatible"
eq "$(font a)" ter-118b "board.sh: the font of the TSS-752 is ter-118b"
eq "$(font b)" ter-132b "board.sh: the font of the TSW-1050 is ter-132b"
cp "$R/profiles/console/overlay/etc/conf.d/consolefont" "$T/cf"
TSX_CONSOLEFONT_CONF=$T/cf TSX_BOARD_CONF=$OV/usr/local/lib/tsx/board.sh TSX_DT_ROOT=$T/dt-b sh -c '
	cf=$TSX_CONSOLEFONT_CONF; . "$TSX_BOARD_CONF"
	sed -i "s|^consolefont=.*|consolefont=\"/usr/share/consolefonts/$TSX_CONSOLE_FONT.psf.gz\"|" "$cf"'
grep -q '^consolefont="/usr/share/consolefonts/ter-132b.psf.gz"$' "$T/cf" && ok "the font line is rewritten for the TSW-1050" || bad "consolefont: $(cat "$T/cf")"
grep -q 'before tsx-config tsx-autoupdate consolefont' "$OV/etc/init.d/tsx-console" && ok "tsx-console runs before consolefont" || bad "tsx-console: order"
grep -q 'TSX_CONSOLE_FONT' "$OV/etc/init.d/tsx-console" && ok "tsx-console sets the font at boot" || bad "tsx-console: no font"

echo "$N passed, $F failed"
[ "$F" = 0 ]
