#!/bin/bash
# SPDX-License-Identifier: MIT-0
# One TWRP installer for the Exynos 9810 Galaxys: the S9 (SM-G960F, starlte), the S9+ (SM-G965F, star2lte) and the Note9
# (SM-N960F, crownlte). The zip carries a boot image for each phone it was made for and one iOS system image; in TWRP it
# finds out which phone it is on (update-binary: the boot loader's id, the model and the device name must agree), refuses
# any other, and writes that phone's boot image to BOOT and the system image to SYSTEM, each read back and checked by
# its SHA-256. It never writes anything else, unless it was made with -U (USERDATA, below).
#
#   universal/mkinstaller.sh -s system.apfs -k DEVICE=KERNEL [-k DEVICE=KERNEL ...] [-K kernel-repo] [-r root.apfs]
#                            [-a DEVICE="boot-args"] [-p PARTITION] [-t SECS] [-N] [-V]
#                            [-U -u DEVICE=BLOCKS ...] [-B] [-F] [-o installer.zip] [extra boot-args for every phone...]
#
#   -s  the iOS system image (userland/system.apfs of the kernel repo, built from your own IPSW): one for every phone
#   -k  a phone and its kernel (make DEVICE_defconfig && make kernel there, hakios-kernel copied away): one -k a phone;
#       DEVICE is starlte, star2lte or crownlte. The zip installs on the phones it has a kernel for, and no other.
#   -K  the kernel repository, with devices/starlte (and devices/star2lte, devices/crownlte for those) synced; default
#       $SCION_KERNEL, else ../scion-kernel beside this repository
#   -r  the small root (ALONE=1 RC=rc.launchd), the same for every phone; default the kernel repo's userland/root.apfs
#   -a  more boot-arguments for one phone only (repeatable), over its defaults
#   -p  the partition the system image goes to (SYSTEM)
#   -t  a test run's seconds, after which the loader keeps the log and restarts into TWRP. Default: 0 (no limit)
#   -N  also accept the Korean S9 and Note9 (SM-G960N, N960N): their boards' device trees were never read, so they
#       are refused unless the zip is made with this
#   -V  verbose: the kernel's log on the screen while it starts
#   -U  the zip also makes /private/var persistent: it formats USERDATA as HFS Plus (THIS ERASES ANDROID'S DATA) and
#       the boot images get ufs_write=1 var_hfs=ufs_USERDATA_data. Needs -u for every size it should handle, and in
#       TWRP it runs only when the zip's file name still contains "format-userdata" (the default -o name does)
#   -u  DEVICE=BLOCKS: a USERDATA of BLOCKS blocks of 4096 on that phone (TWRP: blockdev --getsize64
#       /dev/block/by-name/USERDATA | awk '{ printf "%.0f\n", $1 / 4096 }'; its shell's own arithmetic stops at 32 bits). The volume is made here (the kernel repo's tools/mkdatavol.py
#       --userdata, with mkfs.hfsplus or macOS's newfs_hfs: MKFS=...); a phone whose USERDATA has another size is told
#       the command to make its own and nothing is written. Repeatable: one per phone and storage size.
#   -B  a kernel-update zip: the boot images and no system image (the zip is a few tens of MB, not 2.5 GB). -s is still given: its
#       size and SHA-256 go in installer.prop, and scion-install.sh --mode kernel-update refuses a phone whose SYSTEM is not that
#       image. update-binary refuses such a zip (its installer.prop says version 3), so TWRP's Install cannot flash one by mistake.
#       The name defaults to ...-kernel-update.zip. Not with -U.
#   -F  before building: for each phone whose device repository has tools/fetch-firmware.sh, run its --check (the firmware in
#       place against its pinned sums) and stop if it fails; the SHA-256 of the pinned sums goes in installer.prop and in the log
#   -o  the zip (out/scion-exynos9810-installer.zip, or ...-format-userdata.zip with -U, ...-kernel-update.zip with -B)
#
# scion-install.sh (beside this script) is copied next to the zip: the verified way in from TWRP's terminal, a dry run unless
# --apply (README.md, "Verified install"). update-binary is the way in that TWRP's Install runs; neither replaces the other.
#
# The zip carries iOS's own files, from your IPSW, and the loader carries your iPhone's identity: it is yours to hand on
# privately, never to be published or committed (.gitignore keeps it out of this repository). Nothing of Apple's is in
# this repository: the system image is built from your IPSW.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
KREPO=${SCION_KERNEL:-$REPO/../scion-kernel}
[ -n "${SCION_KERNEL:-}" ] || [ -d "$KREPO" ] || [ ! -d "$REPO/../hackios-xnu-kernel" ] || KREPO=$REPO/../hackios-xnu-kernel   # a checkout from before the rename
SYSTEM= ROOT= PART=SYSTEM SECS= OUT= QUIET=-q KOREAN=0 FORMAT=0 BOOTONLY=0 FWCHECK=0
KERNEL_starlte= KERNEL_star2lte= KERNEL_crownlte= EXTRA_starlte= EXTRA_star2lte= EXTRA_crownlte=
UBLOCKS_starlte= UBLOCKS_star2lte= UBLOCKS_crownlte=
get() { eval "echo \"\${$1_$2:-}\""; }        # get KERNEL starlte (no associative arrays: macOS's bash is 3.2)
add_pair() { # NAME VALUE ARRAY
	local dev=${2%%=*} val=${2#*=}
	case "$dev" in starlte|star2lte|crownlte) ;; *) echo "mkinstaller.sh: -$1 $2: the phone is starlte, star2lte or crownlte" >&2; exit 2 ;; esac
	[ "$dev" != "$2" ] || { echo "mkinstaller.sh: -$1 $2: DEVICE=VALUE" >&2; exit 2; }
	case $1 in
	k) printf -v "KERNEL_$dev" %s "$val" ;;
	a) printf -v "EXTRA_$dev" %s "$(get EXTRA "$dev") $val" ;;
	u) case "$val" in *[!0-9]*|'') echo "mkinstaller.sh: -u $2: blocks, a number" >&2; exit 2 ;; esac
	   printf -v "UBLOCKS_$dev" %s "$(get UBLOCKS "$dev") $val" ;;
	esac
}
while getopts s:k:K:r:a:p:t:o:u:NVUBF opt; do
	case $opt in
	s) SYSTEM=$OPTARG ;; K) KREPO=$OPTARG ;; r) ROOT=$OPTARG ;; p) PART=$OPTARG ;; t) SECS=$OPTARG ;; o) OUT=$OPTARG ;;
	k|a|u) add_pair "$opt" "$OPTARG" ;;
	N) KOREAN=1 ;; V) QUIET= ;; U) FORMAT=1 ;; B) BOOTONLY=1 ;; F) FWCHECK=1 ;;
	*) sed -n 2,45p "$0"; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
abs() { case "$1" in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
[ -n "$SYSTEM" ] || { echo "mkinstaller.sh: -s system.apfs is required" >&2; exit 2; }
[ -n "$KERNEL_starlte$KERNEL_star2lte$KERNEL_crownlte" ] || { echo "mkinstaller.sh: -k DEVICE=KERNEL, at least one" >&2; exit 2; }
[ "$BOOTONLY" = 0 ] || [ "$FORMAT" = 0 ] || { echo "mkinstaller.sh: -B (no system image) and -U (formats USERDATA) do not go together" >&2; exit 2; }
[ -n "$OUT" ] || OUT=$REPO/out/scion-exynos9810-installer$(if [ "$FORMAT" = 1 ]; then echo -format-userdata; fi)$(if [ "$BOOTONLY" = 1 ]; then echo -kernel-update; fi).zip
KREPO=$(cd "$KREPO" && pwd)
SYSTEM=$(abs "$SYSTEM") OUT=$(abs "$OUT") ROOT=$(abs "${ROOT:-$KREPO/userland/root.apfs}")
[ "$(dd if="$SYSTEM" bs=1 skip=32 count=4 2>/dev/null)" = NXSB ] || { echo "mkinstaller.sh: $SYSTEM is not an APFS container" >&2; exit 1; }
[ -f "$ROOT" ] || { echo "mkinstaller.sh: $ROOT is missing" >&2; exit 1; }
case "${SECS:-0}" in *[!0-9]*) echo "mkinstaller.sh: -t $SECS: seconds, a number" >&2; exit 2 ;; esac
case "$PART" in *[!A-Za-z0-9_]*|'') echo "mkinstaller.sh: -p $PART: a partition name, letters, digits and _" >&2; exit 2 ;; esac
# the partitions this installer never writes, whatever it is told (update-binary refuses them again)
case "$PART" in BOOT|RECOVERY|EFS|SEC_EFS|CPEFS|RADIO|CP_DEBUG|PARAM|PERSISTENT|STEADY|USERDATA|BOTA*|DTB*|KEYSTORAGE|NAD_REFER)
	echo "mkinstaller.sh: -p $PART: not a partition for the system image" >&2; exit 2 ;;
esac
if [ "$FORMAT" = 1 ]; then
	[ -n "$UBLOCKS_starlte$UBLOCKS_star2lte$UBLOCKS_crownlte" ] || { echo "mkinstaller.sh: -U needs -u DEVICE=BLOCKS for the USERDATA sizes it formats" >&2; exit 2; }
	case "$(basename "$OUT")" in *format-userdata*) ;; *)
		echo "mkinstaller.sh: -U: the zip's name must contain format-userdata (update-binary checks it again)" >&2; exit 2 ;;
	esac
elif [ -n "$UBLOCKS_starlte$UBLOCKS_star2lte$UBLOCKS_crownlte" ]; then
	echo "mkinstaller.sh: -u without -U: USERDATA is only formatted by a zip made with -U" >&2; exit 2
fi

# The S9's boot-arguments are its defaults, which devices/starlte/mkimage.sh puts on every image (the kernel repository's
# devices/starlte/configs/starlte.config; README.md there, "Defaults"): nothing is given
# for it here but the system image's partition and -a's. The S9+ (star2lte, SM-G965F and the Korean SM-G965N, run on
# the latter) is made the same way, from devices/star2lte/configs/star2lte.config.
S9_ARGS=
# The Note9: the set two owners reported working with this installer, added a step at a time, on an SM-N960F
# (scion-crownlte#2) and a Korean SM-N960N (#3): all eight cores (pan=0 is needed: with PAN on the M3s panic or hang on this
# phone), the flash through the loader, the thermal stop, the log kept for TWRP, keys, touch, battery, the vibration motor,
# the GPU and its display planes, and the two governors. They are also the phone's defaults in the kernel repository from
# scion-crownlte 58bf650 on (devices/crownlte/configs/crownlte.config); they are given here in full so that the image is the
# same with the kernel revision pinned before that, whose mkimage.sh takes a run's arguments instead of its defaults.
# The first image this installer made for a Note9 had cpus=2 and nothing of the board's, and went back to TWRP after
# 120 s: it reached the Apple logo and SpringBoard and no home screen (scion-kernel#978). -a crownlte="cpus=2 mali=0 ..."
# and -t 120 make that image again.
NOTE9_ARGS="cpus=8 bootcpu=2 m3_prep=3 isa_floor=1 pan=0 ufs=2 tmu=3 esslog=1 exynos_keys=1 s6sy761=1 max77705=1 max77705_haptic=1 mali=9 mali_gov=1 cpufreq_gov=1 fb_zc=1 fb_dpp=1"

# the arguments with each name once: the last value given, where the name first stood (cpus=8 ... cpus=2 is cpus=2 there)
last_wins() {
	printf '%s\n' "$@" | awk '{ n = $0; sub(/=.*/, "", n); if (!(n in at)) { at[n] = ++count; name[count] = n }; val[n] = $0 }
		END { for (i = 1; i <= count; i++) printf "%s%s", (i > 1 ? " " : ""), val[name[i]]; print "" }'
}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/scion-universal.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
MEMBERS=() DEVS=
PROP="# The installer's facts, read by update-binary (sourced: shell assignments only). Made by universal/mkinstaller.sh.
SCION_INSTALLER=$(if [ "$BOOTONLY" = 1 ]; then echo 3; else echo 2; fi)
SYSTEM_PART=$PART
KOREAN=$KOREAN
FORMAT_USERDATA=$FORMAT
SYSTEM_OFF=@SYSTEM_OFF@
SYSTEM_SIZE=@SYSTEM_SIZE@
SYSTEM_SHA256=@SYSTEM_SHA256@
"
if [ "$BOOTONLY" = 1 ]; then
	# no system.apfs member for storedzip.py to measure: its facts go in as they are, and its offset is 0 (nothing to copy)
	if command -v sha256sum > /dev/null 2>&1; then sys_sha=$(sha256sum "$SYSTEM" | cut -d' ' -f1); else sys_sha=$(shasum -a 256 "$SYSTEM" | cut -d' ' -f1); fi
	PROP=${PROP/SYSTEM_OFF=@SYSTEM_OFF@/SYSTEM_OFF=0}
	PROP=${PROP/SYSTEM_SIZE=@SYSTEM_SIZE@/SYSTEM_SIZE=$(wc -c < "$SYSTEM" | tr -d ' ')}
	PROP=${PROP/SYSTEM_SHA256=@SYSTEM_SHA256@/SYSTEM_SHA256=$sys_sha}
fi
for dev in starlte star2lte crownlte; do
	[ -n "$(get KERNEL $dev)" ] || continue
	k=$(abs "$(get KERNEL $dev)")
	[ -f "$k" ] || { echo "mkinstaller.sh: $dev's kernel $k is missing" >&2; exit 1; }
	[ -x "$KREPO/devices/$dev/mkimage.sh" ] || { echo "mkinstaller.sh: $KREPO/devices/$dev is not synced (tools/hakios-device.py sync $dev)" >&2; exit 1; }
	case "$dev" in starlte|star2lte)
		grep -q -- '--with' "$KREPO/devices/$dev/mkimage.sh" || {
			echo "mkinstaller.sh: $KREPO/devices/$dev is older than its defaults: tools/hakios-device.py sync $dev" >&2; exit 1; } ;;
	esac
	if [ "$FWCHECK" = 1 ]; then
		fwtool="$KREPO/devices/$dev/tools/fetch-firmware.sh"
		if [ -x "$fwtool" ]; then
			"$fwtool" --check > /dev/null 2>&1 || { echo "mkinstaller.sh: -F: $dev's firmware is not complete or not the pinned files: $fwtool, then --check" >&2; exit 1; }
			sums=$(find "$KREPO/devices/$dev/firmware" -name SHA256SUMS | sort | xargs cat)
			if [ -n "$sums" ]; then
				fw_sha=$(printf '%s\n' "$sums" | if command -v sha256sum > /dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1)
				PROP+="FW_$(echo "$dev" | tr a-z A-Z)_SUMS_SHA256=$fw_sha
"
				echo "mkinstaller.sh: $dev: firmware checked against its pinned sums (sums sha256 $fw_sha)"
			fi
		else
			echo "mkinstaller.sh: -F: $dev has no tools/fetch-firmware.sh: no pinned firmware to check"
		fi
	fi
	if [ "$dev" = starlte ]; then
		args="$S9_ARGS" secs=${SECS:-0} borrow=
	elif [ "$dev" = star2lte ]; then
		args="$S9_ARGS" secs=${SECS:-0} borrow=-U   # its own defaults; the S9's UEFI (devices/star2lte/README.md, "The UEFI")
	else
		args="$NOTE9_ARGS" secs=${SECS:-0} borrow=-U   # the S9's UEFI: devices/<name>/README.md, "The UEFI"
	fi
	# (the S9's defaults already keep /private/var in USERDATA: said again, it changes nothing there)
	[ "$FORMAT" = 1 ] && args="$args ufs_write=1 var_hfs=ufs_USERDATA_data"
	args=$(echo $args system_apfs=ufs_$PART$(get EXTRA $dev) $*)
	# the Note9's line is whole here (NOTE9_ARGS above), so an argument given again goes over the one before it, in its place
	[ "$dev" != crownlte ] || args=$(last_wins $args)
	over=; [ "$dev" != starlte ] && [ "$dev" != star2lte ] || over=" (over the $dev defaults)"
	echo "mkinstaller.sh: $dev: boot-args $args$over"
	made=$("$KREPO/devices/$dev/mkimage.sh" $borrow $QUIET -o "$WORK/boot_$dev.img" -k "$k" -r "$ROOT" -s "$secs" $args)
	echo "$made" | sed 's/^/  /'
	# what the image carries, as its mkimage.sh said it (the S9's: its defaults with these over them)
	effective=$(echo "$made" | sed -n 's/^mkimage.sh: boot-args: \(.*\); [^;]*$/\1/p')
	args=${effective:-$args}
	key=$(echo "$dev" | tr a-z A-Z)
	MEMBERS+=("boot_$dev.img=$WORK/boot_$dev.img")
	PROP+="BOOT_${key}_OFF=@BOOT_${key}_OFF@
BOOT_${key}_SIZE=@BOOT_${key}_SIZE@
BOOT_${key}_SHA256=@BOOT_${key}_SHA256@
BOOT_${key}_ARGS=\"$(echo $args | tr -d '"$`\\')\"
"
	DEVS="$DEVS $dev"
	for blocks in $(get UBLOCKS $dev); do
		u="$WORK/ud-$dev-$blocks"
		python3 "$KREPO/tools/mkdatavol.py" --userdata "$blocks" "$u" ${MKFS:-mkfs.hfsplus} | sed 's/^/  /'
		head_blocks=$(sed -n 's/^head: blocks 0\.\.\([0-9]*\) .*/\1/p' "$u/userdata.txt")
		head_sha=$(sed -n 's/^head: .* sha256 \([0-9a-f]*\)$/\1/p' "$u/userdata.txt")
		tail_seek=$(sed -n 's/^tail: .*(seek=\([0-9]*\))$/\1/p' "$u/userdata.txt")
		[ -n "$head_blocks" ] && [ -n "$head_sha" ] && [ -n "$tail_seek" ] || { echo "mkinstaller.sh: $u/userdata.txt reads oddly" >&2; exit 1; }
		mv "$u/userdata-head.img.gz" "$WORK/uhead_${dev}_$blocks.img.gz"
		mv "$u/userdata-tail.img" "$WORK/utail_${dev}_$blocks.img"
		MEMBERS+=("uhead_${dev}_$blocks.img.gz=$WORK/uhead_${dev}_$blocks.img.gz" "utail_${dev}_$blocks.img=$WORK/utail_${dev}_$blocks.img")
		h="UHEAD_${key}_$blocks" t="UTAIL_${key}_$blocks"
		PROP+="${h}_OFF=@${h}_OFF@
${h}_SIZE=@${h}_SIZE@
${h}_BLOCKS=$((head_blocks + 1))
${h}_DATA_SHA256=$head_sha
${t}_OFF=@${t}_OFF@
${t}_SIZE=@${t}_SIZE@
${t}_SHA256=@${t}_SHA256@
${t}_SEEK=$tail_seek
"
	done
done
for dev in starlte star2lte crownlte; do
	[ -z "$(get UBLOCKS $dev)" ] || [ -n "$(get KERNEL $dev)" ] || { echo "mkinstaller.sh: -u $dev=...: no -k $dev" >&2; exit 2; }
done
BUILD="Scion $(git -C "$KREPO" describe --always --dirty 2>/dev/null || echo '?'), $(date -u +%Y-%m-%d), for$DEVS, system on $PART$(if [ "$FORMAT" = 1 ]; then echo ", formats USERDATA"; fi)$(if [ "$BOOTONLY" = 1 ]; then echo ", kernel update only"; fi)"
PROP+="DEVICES=\"${DEVS# }\"
SCION_BUILD=\"$BUILD\"
"
printf '%s' "$PROP" > "$WORK/installer.prop.in"
mkdir -p "$(dirname "$OUT")"
if [ "$BOOTONLY" = 1 ]; then SYSMEMBER=(); else SYSMEMBER=(system.apfs="$SYSTEM"); fi
python3 "$REPO/tools/storedzip.py" "$OUT" "$WORK/installer.prop.in" \
	META-INF/com/google/android/update-binary="$HERE/update-binary" \
	META-INF/com/google/android/updater-script="$HERE/updater-script" \
	"${MEMBERS[@]}" ${SYSMEMBER[@]+"${SYSMEMBER[@]}"}
cp "$HERE/scion-install.sh" "$(dirname "$OUT")/scion-install.sh"
echo "mkinstaller.sh: $OUT: $(( $(wc -c < "$OUT") / 1048576 )) MB, for$DEVS, the system image to $PART$(if [ "$FORMAT" = 1 ]; then echo "; formats USERDATA"; fi)"
echo "mkinstaller.sh: yours only (iOS's files and your iPhone's identity are in it): hand it on privately"
