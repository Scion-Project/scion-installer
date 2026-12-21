#!/bin/bash
# SPDX-License-Identifier: MIT-0
# universal/selftest.sh: the universal installer made from stand-ins and run against a pretend TWRP, on this computer.
# Nothing of Apple's or Samsung's: the "system image" is 64 KB with APFS's magic, the "kernels" and boot images are a few
# bytes, the partitions are files. update-binary runs as TWRP runs it (sh, its arguments, its output pipe), with only the
# places it looks for partitions, the check that they are block devices and blockdev's (a busybox applet would win
# over a stand-in on PATH) and /proc/self/fd (macOS has /dev/fd) changed (sed, into a copy).
#
#   [SH=busybox\ sh] [BIG=1] [UBLOCKS=N] universal/selftest.sh [-U]
#
#   -U         also formats a pretend USERDATA (needs mkfs.hfsplus, or newfs_hfs on a Mac: MKFS=), of UBLOCKS blocks
#   SH=mksh    the shell TWRP has, whose arithmetic and test count in 32 bits: the sizes below are past that
#   BIG=1      a stand-in system image over 2 GiB, as the real one is (2.6 GB of disk while it runs)
#
# What it checks: an S9, an S9+ and a Note9 each get their own boot image and the system image, read back right; a
# Duos (FD) model is taken; what the official TWRP says of a real phone (model "Galaxy S9") is taken; a Korean model, a
# Snapdragon S9 and an unknown phone are refused and nothing is written; a phone whose boot loader, model and device name
# disagree is refused, and so is a phone's name with no id beside it; EFS, RECOVERY, RADIO and every other partition never
# written are never touched, and a bent table (BOOT's or SYSTEM's link to one of them, BOOT and SYSTEM one device) is refused
# before the first write; with -U,
# USERDATA gets exactly the volume mkdatavol.py made, and a renamed zip refuses to format it.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
FORMAT=0
[ "${1:-}" = -U ] && FORMAT=1
T=$(mktemp -d "${TMPDIR:-/tmp}/scion-selftest.XXXXXX")
[ -n "${KEEP:-}" ] && echo "selftest: kept in $T" || trap 'rm -rf "$T"' EXIT
fail() { echo "selftest: FAIL: $*" >&2; exit 1; }

# a pretend kernel repository: each phone's mkimage.sh writes its arguments as the "boot image"
K=$T/k
mkdir -p "$K/tools" "$K/userland"
for d in starlte star2lte crownlte; do
	mkdir -p "$K/devices/$d"
	# (the S9's puts its defaults first, as the real one does with tools/hakios-config.py args --with, and says the line)
	defaults=; [ $d = starlte ] && defaults="cpus=6 bootcpu=2 ufs=3 "
	cat > "$K/devices/$d/mkimage.sh" <<EOF
#!/bin/bash
while getopts o:k:r:s:qU opt; do case \$opt in o) OUT=\$OPTARG ;; s) SECS=\$OPTARG ;; *) ;; esac; done
shift \$((OPTIND - 1))
# (its defaults come from tools/hakios-config.py args --with: what the installers look for)
printf 'BOOT %s secs=%s %s%s\n' $d "\$SECS" "$defaults" "\$*" > "\$OUT"
echo "mkimage.sh: boot-args: $defaults\$*; a pretend image"
EOF
	chmod +x "$K/devices/$d/mkimage.sh"
	echo "kernel $d" > "$T/kernel-$d"
done
[ "$FORMAT" = 0 ] || cp "$HERE/../../scion-kernel/tools/mkdatavol.py" "$K/tools/" 2>/dev/null ||
	cp "${SCION_KERNEL:?SCION_KERNEL: the kernel repository, for tools/mkdatavol.py}/tools/mkdatavol.py" "$K/tools/"
echo root > "$K/userland/root.apfs"
head -c 32 /dev/zero > "$T/system.apfs"; printf NXSB >> "$T/system.apfs"; head -c 65500 /dev/urandom >> "$T/system.apfs"
# (BIG=1: the real image's size; SYSTEM's room below is a phone's, past 32 bits either way)
[ -z "${BIG:-}" ] || dd if=/dev/zero of="$T/system.apfs" bs=1 count=0 seek=2504355840 2>/dev/null
SYSROOM=6442450944

UBLOCKS=${UBLOCKS:-262144}                       # a 1 GiB USERDATA, the smallest mkdatavol.py makes
ZIPNAME=scion-exynos9810-installer$(if [ "$FORMAT" = 1 ]; then echo -format-userdata; fi).zip
"$HERE/mkinstaller.sh" -K "$K" -s "$T/system.apfs" -k starlte="$T/kernel-starlte" -k star2lte="$T/kernel-star2lte" \
	-k crownlte="$T/kernel-crownlte" -a crownlte="usb_gadget=5 mali_gov=0" -o "$T/$ZIPNAME" \
	$(if [ "$FORMAT" = 1 ]; then echo "-U -u star2lte=$UBLOCKS"; fi) > "$T/make.log" 2>&1 || { cat "$T/make.log"; fail "mkinstaller.sh"; }
# (-U adds ufs_write=1 var_hfs=ufs_USERDATA_data, which the S9's defaults hold already)
UVAR=; [ "$FORMAT" = 0 ] || UVAR="ufs_write=1 var_hfs=ufs_USERDATA_data "
grep -qF "starlte: boot-args ${UVAR}system_apfs=ufs_SYSTEM (over the starlte defaults)" "$T/make.log" || fail "the S9's boot-args are not its defaults and the partition: $(grep starlte: "$T/make.log")"
grep -qF "  mkimage.sh: boot-args: cpus=6 bootcpu=2 ufs=3 ${UVAR}system_apfs=ufs_SYSTEM" "$T/make.log" || fail "the S9's image does not carry its defaults"
# the Note9: the set seen working on two of them, an argument given again in the place of the one it replaces, no time limit
grep -qF "crownlte: boot-args cpus=8 bootcpu=2 m3_prep=3 isa_floor=1 pan=0 ufs=2 tmu=3 esslog=1 exynos_keys=1 s6sy761=1 max77705=1 max77705_haptic=1 mali=9 mali_gov=0 cpufreq_gov=1 fb_zc=1 fb_dpp=1 ${UVAR}system_apfs=ufs_SYSTEM usb_gadget=5" "$T/make.log" ||
	fail "the Note9's boot-args: $(grep crownlte: "$T/make.log")"
[ "$(grep -c 'mali_gov=' <<< "$(grep '^mkinstaller.sh: crownlte: boot-args' "$T/make.log")")" = 1 ] && ! grep -q 'crownlte: boot-args.*mali_gov=1' "$T/make.log" ||
	fail "the Note9's mali_gov= was not replaced by the one given"
[ "$(wc -c < <(grep '^mkinstaller.sh: crownlte: boot-args' "$T/make.log" | sed 's/.*boot-args //'))" -lt 340 ] || fail "the Note9's line leaves the loader's words no room in the kernel's 607 characters"
unzip -tq "$T/$ZIPNAME" > /dev/null 2>&1 || python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); assert z.testzip() is None" "$T/$ZIPNAME" ||
	fail "the zip does not read back"

# the pretend TWRP: update-binary with its partitions in $T/dev, getprop from $T/props
sed -e "s|for d in /dev/block/by-name /dev/block/platform/\*/by-name /dev/block/bootdevice/by-name; do|for d in $T/dev; do|" \
	-e 's|\[ -b "\$2" \]|[ -f "$2" ]|' -e "s|blockdev --getsize64|$T/bin/blockdev --getsize64|" -e "s|/proc/self/fd/|/dev/fd/|g" "$HERE/update-binary" > "$T/update-binary"
grep -q "for d in $T/dev; do" "$T/update-binary" || fail "the sed of update-binary missed"
mkdir -p "$T/bin"
cat > "$T/bin/getprop" <<EOF
#!/bin/sh
grep "^\$1=" "$T/props" | cut -d= -f2-
EOF
cat > "$T/bin/blockdev" <<'EOF'
#!/bin/sh
[ "$1" = --getsize64 ] && wc -c < "$2" | tr -d ' '
EOF
chmod +x "$T/bin/getprop" "$T/bin/blockdev"
# every partition update-binary and scion-install.sh never write (scion-install.sh's NEVER_NAMES), each a file saying so
PROTECTED="EFS SEC_EFS CPEFS RADIO CP_DEBUG RECOVERY PARAM UP_PARAM PERSISTENT STEADY BOTA0 BOTA1 DTB DTBO KEYSTORAGE NAD_REFER RPMB TIMA UH SBOOT BL2 ECT CM"
run() { # BOOTLOADER MODEL DEVICE ZIP: 0 if update-binary succeeded (BEND: shell commands run in the pretend by-name directory)
	rm -rf "$T/dev" && mkdir -p "$T/dev"
	# (8 MiB each, sparse: room for any image, so that only the checks can stop a write there, never its size)
	for p in $PROTECTED; do printf "%s untouched" "$p" > "$T/dev/$p"; dd if=/dev/zero of="$T/dev/$p" bs=1 count=0 seek=8388608 2>/dev/null; done
	head -c 1048576 /dev/zero > "$T/dev/BOOT"; dd if=/dev/zero of="$T/dev/SYSTEM" bs=1 count=0 seek=$SYSROOM 2>/dev/null
	dd if=/dev/zero of="$T/dev/USERDATA" bs=4096 count=0 seek=$UBLOCKS 2>/dev/null
	printf 'ro.boot.bootloader=%s\nro.product.model=%s\nro.product.device=%s\n' "$1" "$2" "$3" > "$T/props"
	[ -z "${BEND:-}" ] || (cd "$T/dev" && eval "$BEND")     # a bent table: links where partitions were
	# a pipe, as TWRP gives it: on Linux, update-binary's "> /dev/fd/1" on a file would truncate it at every line
	PATH="$T/bin:$PATH" ${SH:-sh} "$T/update-binary" 3 1 "$4" 2>&1 | cat > "$T/twrp.out"
}
untouched() {
	for p in $PROTECTED; do
		[ "$(head -c 64 "$T/dev/$p" | tr -d '\0')" = "$p untouched" ] && [ "$(wc -c < "$T/dev/$p" | tr -d ' ')" = 8388608 ] &&
			[ "$(tail -c +65 "$T/dev/$p" | tr -d '\0' | wc -c | tr -d ' ')" = 0 ] || fail "$p was written"
	done
	[ -L "$T/dev/BOOT" ] || cmp -s <(head -c 1048576 /dev/zero) "$T/dev/BOOT" || [ "${1:-}" = written ] || fail "BOOT was written"
	[ -L "$T/dev/SYSTEM" ] || [ "${1:-}" = written ] || [ "$(head -c 65536 "$T/dev/SYSTEM" | tr -d '\0' | wc -c)" = 0 ] || fail "SYSTEM was written"
}
check() { # DEVICE: BOOT and SYSTEM hold that phone's
	head -c "$(wc -c < "$T/system.apfs" | tr -d ' ')" "$T/dev/SYSTEM" | cmp -s - "$T/system.apfs" || fail "$1: SYSTEM is not the system image"
	grep -q "^BOOT $1 " "$T/dev/BOOT" || fail "$1: BOOT holds $(head -c 40 "$T/dev/BOOT")"
	untouched written
	echo "selftest: $1: BOOT and SYSTEM right, every protected partition untouched$(if [ "$FORMAT" = 1 ] && [ "$1" = star2lte ]; then echo ", USERDATA formatted"; fi)"
}
Z=$T/$ZIPNAME
if [ "$FORMAT" = 0 ]; then
	run G960FXXU9FUG1 SM-G960F starlte "$Z" || { cat "$T/twrp.out"; fail "an S9"; }; check starlte
	grep -q 'secs=0' "$T/dev/BOOT" || fail "the S9's run has a time limit"
	run G965FXXUFFUG2 SM-G965F star2lte "$Z" || { cat "$T/twrp.out"; fail "an S9+"; }; check star2lte
	grep -q 'secs=0 ' "$T/dev/BOOT" || fail "the S9+'s run has a time limit (it is made from its own defaults, as the S9's)"
	run N960FXXS9FVA1 SM-N960F crownlte "$Z" || { cat "$T/twrp.out"; fail "a Note9"; }; check crownlte
	grep -q 'secs=0 ' "$T/dev/BOOT" || fail "the Note9's run has a time limit (scion-kernel#978: 120 s is too short for a home screen)"
	run G965FXXUFFUG2 SM-G965FD star2lte "$Z" || { cat "$T/twrp.out"; fail "an S9+ Duos"; }; check star2lte
	run '' SM-N960F '' "$Z" || { cat "$T/twrp.out"; fail "a Note9 known by its model alone"; }; check crownlte
	# what a real phone's recovery says: phone 2 on the official twrp-3.7.0_9-0-starlte (the S9+'s and the Note9's names
	# as Samsung and TWRP's device trees give them; nobody here has one of those phones)
	run G960FXXSFFUB3 "Galaxy S9" starlte "$Z" || { cat "$T/twrp.out"; fail "a real S9 on TWRP"; }; check starlte
	grep -q -e '-> Galaxy S9$' "$T/twrp.out" || fail "the real S9 was not called one: $(grep -e '->' "$T/twrp.out")"
	run G965FXXUHFVB1 "Galaxy S9+" star2lte "$Z" || { cat "$T/twrp.out"; fail "an S9+ by its name"; }; check star2lte
	run N960FXXS9FVA1 "Galaxy Note9" crownlte "$Z" || { cat "$T/twrp.out"; fail "a Note9 by its name"; }; check crownlte
	run G960FXXSFFUB3 "" starlte "$Z" || { cat "$T/twrp.out"; fail "an S9 with no model"; }; check starlte
	run G960FXXSFFUB3 starlte starlte "$Z" || { cat "$T/twrp.out"; fail "an S9 whose model is free text"; }; check starlte
else
	run G965FXXUFFUG2 SM-G965F star2lte "$Z" || { cat "$T/twrp.out"; fail "an S9+ with USERDATA"; }; check star2lte
	# the volume as written: its header ('H+' or 'HX' at 1024) and the alternate one, 1024 bytes before the end
	sig=$(dd if="$T/dev/USERDATA" bs=1 skip=1024 count=2 2>/dev/null); [ "$sig" = HX ] || [ "$sig" = H+ ] || fail "USERDATA has no HFS Plus header ($sig)"
	sig=$(dd if="$T/dev/USERDATA" bs=1 skip=$((UBLOCKS * 4096 - 1024)) count=2 2>/dev/null); [ "$sig" = HX ] || [ "$sig" = H+ ] || fail "USERDATA has no alternate header"
	echo "selftest: star2lte: USERDATA holds the volume, both headers in place"
	run G960FXXU9FUG1 SM-G960F starlte "$Z" && fail "an S9 with a USERDATA size the zip has no volume for was formatted"
	grep -q "Make the zip again with: -u starlte=$UBLOCKS" "$T/twrp.out" || { cat "$T/twrp.out"; fail "no hint of the size"; }
	untouched; echo "selftest: starlte: no volume for its USERDATA size: refused, nothing written"
	cp "$Z" "$T/renamed.zip"
	run G965FXXUFFUG2 SM-G965F star2lte "$T/renamed.zip" && fail "a renamed zip formatted USERDATA"
	untouched; echo "selftest: a renamed format-userdata zip: refused, nothing written"
fi
run G960NKSU9FUG1 SM-G960N starltekor "$Z" && fail "a Korean S9 was taken without -N"
untouched; echo "selftest: SM-G960N: refused, nothing written"
run G973FXXU9FUG1 SM-G973F beyond1lte "$Z" && fail "a Galaxy S10 was taken"
untouched; echo "selftest: SM-G973F: refused, nothing written"
run G960FXXU9FUG1 SM-G960F crownlte "$Z" && fail "a phone whose ids disagree was taken"
untouched; echo "selftest: boot loader G960F, device crownlte: refused, nothing written"
refused() { # WHY BOOTLOADER MODEL DEVICE
	run "$2" "$3" "$4" "$Z" && fail "taken: $1"
	grep -q 'Nothing was written' "$T/twrp.out" || { cat "$T/twrp.out"; fail "$1: not refused before writing"; }
	untouched; echo "selftest: $1 ($2, \"$3\", $4): refused, nothing written"
}
refused "an S9 calling itself an S9+" G960FXXSFFUB3 "Galaxy S9+" starlte
refused "an S9+ calling itself an S9" G965FXXUHFVB1 "Galaxy S9" star2lte
refused "a Note9's name on an S9's boot loader" G960FXXSFFUB3 "Galaxy Note9" starlte
refused "the Snapdragon S9, same name" G960USQU9FUG1 "Galaxy S9" starqltesq
refused "the Snapdragon S9, no boot loader" '' "Galaxy S9" starqltesq
refused "an S10's name on an S9's boot loader" G960FXXSFFUB3 "Galaxy S10" starlte
refused "a Galaxy S10 on TWRP" G973FXXU9FUG1 "Galaxy S10" beyond1lte
refused "a phone's name and no id" '' "Galaxy S9" starlte
refused "another phone's device name" G960FXXSFFUB3 "Galaxy S9" beyond1lte
# a bent partition table (issue scion-kernel#436): each by-name link that leads BOOT, SYSTEM (or USERDATA) to a partition never
# written, or two of them to one device, is refused before the first write, every protected partition as it was
for victim in $PROTECTED; do
	BEND="rm BOOT && ln -s $victim BOOT" refused "BOOT's link to $victim" G960FXXU9FUG1 SM-G960F starlte
	BEND="rm SYSTEM && ln -s $victim SYSTEM" refused "SYSTEM's link to $victim" G960FXXU9FUG1 SM-G960F starlte
done
BEND="mv EFS EFS.real && ln -s EFS.real EFS && rm BOOT && ln -s EFS BOOT" refused "BOOT a link to a link" G960FXXU9FUG1 SM-G960F starlte
BEND="rm BOOT && ln -s SYSTEM BOOT" refused "BOOT and SYSTEM one device" G960FXXU9FUG1 SM-G960F starlte
# scion-install.sh, the verified install (a dry run unless --apply; kernel-update writes BOOT only): the zips made above, and a
# kernel-update zip (-B), on a pretend phone whose partitions are files of the sizes its manifest allows. The cases in detail are
# tools/test_scion_install.py's; this is that the script and mkinstaller.sh agree.
if [ "$FORMAT" = 0 ]; then
	N=$T/verified
	newphone() { # fresh partitions; SYSTEM holds the system image, as after a full install
		rm -rf "$N/dev" "$N/share"; mkdir -p "$N/dev" "$N/share"
		head -c 4194304 /dev/urandom > "$N/dev/RECOVERY"; head -c 1048576 /dev/urandom > "$N/dev/EFS"; head -c 1048576 /dev/urandom > "$N/dev/USERDATA"
		head -c 8388608 /dev/zero > "$N/dev/BOOT"
		dd if=/dev/zero of="$N/dev/SYSTEM" bs=1 count=0 seek=$SYSROOM 2>/dev/null
		dd if="$T/system.apfs" of="$N/dev/SYSTEM" conv=notrunc 2>/dev/null
	}
	vsnap() { for p in RECOVERY EFS USERDATA BOOT; do (cat "$N/dev/$p"; echo "$p") | cksum; done; head -c 1048576 "$N/dev/SYSTEM" | cksum; }
	install_v() { # ZIP ARGS...: scion-install.sh on the pretend phone (an S9)
		printf 'ro.boot.bootloader=G960FXXU9FUG1\nro.product.model=SM-G960F\nro.product.device=starlte\n' > "$T/props"
		z=$1; shift
		SCION_TEST_FILES=1 SCION_TEST_BYNAME=$N/dev SCION_TEST_GETPROP=$T/bin/getprop SCION_SHARE_DIR=$N/share SCION_LOG_DIR=$N \
			${SH:-sh} "$HERE/scion-install.sh" --zip "$z" "$@" > "$N/out" 2>&1
	}
	"$HERE/mkinstaller.sh" -B -K "$K" -s "$T/system.apfs" -k starlte="$T/kernel-starlte" -k star2lte="$T/kernel-star2lte" \
		-k crownlte="$T/kernel-crownlte" -o "$T/scion-kernel-update.zip" > "$T/make-ku.log" 2>&1 || { cat "$T/make-ku.log"; fail "mkinstaller.sh -B"; }
	[ "$(wc -c < "$T/scion-kernel-update.zip")" -lt "$(wc -c < "$T/system.apfs")" ] || fail "the kernel-update zip carries the system image"
	[ -x "$T/scion-install.sh" ] || [ -x "$(dirname "$Z")/scion-install.sh" ] || fail "mkinstaller.sh did not put scion-install.sh beside the zip"
	newphone; before=$(vsnap)
	install_v "$Z" || { cat "$N/out"; fail "scion-install.sh dry run"; }
	grep -q 'DRY RUN' "$N/out" || fail "no dry run said"; [ "$(vsnap)" = "$before" ] || fail "a dry run wrote"
	echo "selftest: scion-install.sh: dry run is the default, nothing written"
	install_v "$T/scion-kernel-update.zip" --apply || { cat "$N/out"; fail "scion-install.sh --apply on the kernel-update zip"; }
	grep -q '^BOOT starlte ' "$N/dev/BOOT" || fail "kernel update: BOOT does not hold the S9's image"
	[ "$(vsnap | sed -n 1,3p)" = "$(echo "$before" | sed -n 1,3p)" ] && [ "$(vsnap | sed -n 5p)" = "$(echo "$before" | sed -n 5p)" ] || fail "kernel update wrote more than BOOT"
	echo "selftest: scion-install.sh --apply, kernel-update zip: BOOT written, RECOVERY EFS USERDATA SYSTEM untouched"
	newphone; before=$(vsnap)
	install_v "$Z" --apply --mode full || { cat "$N/out"; fail "scion-install.sh --apply --mode full"; }
	grep -q '^BOOT starlte ' "$N/dev/BOOT" && head -c "$(wc -c < "$T/system.apfs" | tr -d ' ')" "$N/dev/SYSTEM" | cmp -s - "$T/system.apfs" || fail "full: BOOT and SYSTEM not right"
	[ "$(vsnap | sed -n 1,3p)" = "$(echo "$before" | sed -n 1,3p)" ] || fail "full install wrote RECOVERY, EFS or USERDATA"
	echo "selftest: scion-install.sh --apply --mode full: SYSTEM and BOOT written, RECOVERY EFS USERDATA untouched"
	newphone; before=$(vsnap)
	install_v "$T/scion-kernel-update.zip" --apply --mode full && fail "--mode full on a zip with no system image"
	grep -q 'no system image' "$N/out" && [ "$(vsnap)" = "$before" ] || fail "full mode on a kernel-update zip: not refused cleanly"
	dd if=/dev/zero of="$N/dev/SYSTEM" bs=1 count=64 conv=notrunc 2>/dev/null; before=$(vsnap)
	install_v "$T/scion-kernel-update.zip" --apply && fail "kernel update on a phone whose SYSTEM is not the image"
	grep -q 'SYSTEM on this phone is not the iOS system image' "$N/out" && [ "$(vsnap)" = "$before" ] || fail "wrong SYSTEM: not refused cleanly"
	echo "selftest: scion-install.sh: no system image in the zip, or the wrong SYSTEM on the phone: refused, nothing written"
	# TWRP's Install cannot flash a kernel-update zip: update-binary does not take its installer.prop
	run G960FXXU9FUG1 SM-G960F starlte "$T/scion-kernel-update.zip" && fail "update-binary took a kernel-update zip"
	grep -q 'not one of universal/mkinstaller.sh' "$T/twrp.out" || { cat "$T/twrp.out"; fail "update-binary's refusal"; }
	untouched; echo "selftest: update-binary refuses a kernel-update zip, nothing written"
	# -F: the firmware checked against its pinned sums before the build, the sums' hash in installer.prop; a failing check stops it
	mkdir -p "$K/devices/starlte/tools" "$K/devices/starlte/firmware/wifi"
	echo "0000000000000000000000000000000000000000000000000000000000000000  wifi.bin" > "$K/devices/starlte/firmware/wifi/SHA256SUMS"
	printf '#!/bin/sh\n[ "$1" = --check ] && [ ! -f "%s/fw-bad" ]\n' "$T" > "$K/devices/starlte/tools/fetch-firmware.sh"; chmod +x "$K/devices/starlte/tools/fetch-firmware.sh"
	"$HERE/mkinstaller.sh" -F -B -K "$K" -s "$T/system.apfs" -k starlte="$T/kernel-starlte" -o "$T/fw.zip" > "$T/make-fw.log" 2>&1 || { cat "$T/make-fw.log"; fail "mkinstaller.sh -F"; }
	grep -q 'starlte: firmware checked against its pinned sums' "$T/make-fw.log" || fail "-F: no word of the firmware"
	python3 -c "import zipfile,sys; p=zipfile.ZipFile(sys.argv[1]).read('scion/installer.prop').decode(); assert 'FW_STARLTE_SUMS_SHA256=' in p and 'SCION_INSTALLER=3' in p, p" "$T/fw.zip" || fail "-F: the sums' hash is not in installer.prop"
	touch "$T/fw-bad"
	"$HERE/mkinstaller.sh" -F -B -K "$K" -s "$T/system.apfs" -k starlte="$T/kernel-starlte" -o "$T/fw2.zip" > "$T/make-fw2.log" 2>&1 && fail "-F built with firmware that fails its check"
	grep -q "firmware is not complete or not the pinned files" "$T/make-fw2.log" && [ ! -e "$T/fw2.zip" ] || fail "-F: no refusal"
	rm -f "$T/fw-bad"
	echo "selftest: mkinstaller.sh -F: firmware checked against its pinned sums; a bad one stops the build"
fi
echo "selftest: all passed"
