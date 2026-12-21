#!/bin/bash
# SPDX-License-Identifier: MIT-0
# build-installer.sh: a Scion installer for the Galaxy S9, S9+ and Note9, made in one command from your own IPSW.
#
#   ./build-installer.sh --ipsw /path/to/iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw
#   ./build-installer.sh --ipsw IPSW --format-userdata starlte=13615227
#
#   --ipsw PATH             your own iOS 16.5 (20F66) IPSW for iPhone10,3 / iPhone10,6, 6 165 698 198 bytes. It is
#                           checked (size, BuildManifest, SHA-256) before anything else. Nothing here downloads it.
#   --device NAME           all (the default: the Galaxy S9, S9+ and Note9 in one zip), or starlte, star2lte, crownlte
#                           or a list (starlte,crownlte) for a zip of fewer. The zip is universal/mkinstaller.sh's.
#   --format-userdata SIZE  the zip also formats USERDATA as HFS Plus for a persistent /private/var (ANDROID'S DATA IS
#                           LOST). SIZE is USERDATA's size in 4096-byte blocks (in TWRP: blockdev --getsize64
#                           /dev/block/by-name/USERDATA | awk '{ printf "%.0f\n", $1 / 4096 }'), for every phone built,
#                           or DEVICE=SIZE for one. Repeatable.
#   --work DIR              where the sources and the build go (./scion-build): about 10 GB, 15 at the most while it
#                           runs; 20 GB free is asked for, besides the IPSW
#   --out DIR               where the zip and its .sha256 go (./out)
#   --kernel-ref REF        the kernel repository's commit (default: the one pinned below, which the device
#                           repositories are pinned against in its devices/manifest.conf)
#   --jobs N                parallel jobs for the kernels (default: the number of CPUs)
#   --kernel DEVICE=FILE    use a kernel someone already built (make kernel's hakios-kernel) for that phone instead of
#                           building it here. It must come from the same kernel revision as --kernel-ref. Repeatable.
#   --from-source           build everything here, as before: the kernels, Mesa's OpenGL ES library and PanVK too. By
#                           default those are not built here but downloaded: the parts that come from no IPSW, which CI
#                           built from the pinned revision (this repository's release prebuilt-<its first 12 hex>, the
#                           prebuilt workflow), each checked against the SHA-256s pinned below. Then the machine needs no
#                           flex, bison, m4, autotools, meson, ninja or pkg-config. Used only for the pinned revision; with
#                           --kernel-ref, or while none is published for it, everything is built here, saying so.
#   --prebuilt-from DIR     the prebuilt parts from a directory (a copy of the release: SHA256SUMS and the .tar.xz it
#                           lists), each checked against DIR/SHA256SUMS; like --kernel, taken as given.
#   --prebuilt-kernel       (from before prebuilts were the default) stop unless every phone's kernel is prebuilt
#   --skip-hash             skip the IPSW's SHA-256 (the size and the BuildManifest are still checked)
#   --no-sileo              leave Sileo and the Procursus bootstrap out of the system image (they are fetched from
#                           their public releases, pinned by SHA-256, by the kernel repository's tools/mk-jb.sh)
#   --webclips              web apps on the home screen from the first boot (off by default): Wikipedia, Mastodon,
#                           Element, OpenStreetMap and a few more, as the web clips Safari's "Add to Home Screen" makes
#                           (the kernel repository's WEBCLIPS=1, tools/mk-webclips.py). Needs a kernel revision that has it.
#   --open                  no IPSW at all: the placeholder loader (no Apple data), a stand-in system image and the
#                           open small root. The zip installs, but iOS does not start: what CI runs.
#   -- ARGS...              extra boot-arguments, over the defaults (as for the mkinstaller.sh scripts)
#                           and mkinstaller.sh's own options: the Korean models (SM-G960N, G965N, N960N) need
#                           -N, as in ./build-installer.sh --ipsw IPSW -- -N (universal/mkinstaller.sh, -N)
#   --ios27                 iOS 27 for the Galaxy S9 (SM-G960F) instead, from your iPhone 11 IPSW (iPhone12,1, 27.2.1):
#                           every other argument goes to ios27/build-ios27.sh (./build-installer.sh --ios27 --help)
#
# On macOS: Xcode or the command-line tools, and from Homebrew: sevenzip lld llvm bison meson ninja.
# On Linux: theos's toolchain and iPhoneOS16.5.sdk (made in the work directory if $THEOS has none), and the packages
# listed by the prerequisite check (Debian/Ubuntu names). With the prebuilt parts: git curl xz-utils clang lld python3
# perl 7zip (and zstd for Sileo, llvm for the S9+'s Metal). Still compiled here: the loader (it carries your iPhone's
# identity from your IPSW), our programs in the small root (with clang, against the SDK), and for the S9+ metal2vulkan.
#
# The zip carries iOS's own files from your IPSW, and the loader your iPhone's identity: it is yours, never to be
# published. Nothing of Apple's is in this repository or in the kernel's; the project ships none and downloads none.
set -euo pipefail

# iOS 27 (Galaxy S9 SM-G960F only) is another build altogether: ios27/build-ios27.sh (its own --help) takes every argument.
for a in "$@"; do [ "$a" != --ios27 ] || { args=(); for b in "$@"; do [ "$b" = --ios27 ] || args+=("$b"); done
	exec "$(cd "$(dirname "$0")" && pwd)/ios27/build-ios27.sh" "${args[@]}"; }; done

# The kernel repository's commit this script builds: main of 22 Nov (273baa4). On top of 10 Nov's 13c4fce it has the PanVK
# patch order (panvk-darwin.patch applies after turnip-darwin.patch), builds with newer host compilers (clang 23: a Class passed
# as id; flex 2.7: -D_DARWIN_C_SOURCE for its scanners) and Mesa GL's hakios-drm declarations. Checked: a full build of all three
# phones from an IPSW on CachyOS (clang 23, flex 2.7.1), and that zip booted on a Galaxy S9 (SM-G960F/DS) with sound.
# Its devices/manifest.conf pins the device repositories (scion-starlte, scion-star2lte, scion-crownlte); tools/hakios-device.py
# sync checks them out there.
KERNEL_REPO=https://github.com/Scion-Project/scion-kernel.git
KERNEL_REV=273baa4dfeabcf000807769d93d8ce5aca1a6b42
# The parts the prebuilt workflow built from KERNEL_REV with no IPSW, published as this repository's release
# prebuilt-<its first 12 hex> (.github/workflows/prebuilt.yml says what is in it, and what is not and why). They move with
# KERNEL_REV: run the workflow for the new revision on main, then pin the three lines its notes print. PREBUILT_SUMS is the
# SHA-256 of the release's SHA256SUMS, which holds each archive's; PREBUILT_ITEMS what the release has (the S9+'s kernel
# is left out of it when it was built with its camera driver, and is then built here). Empty: none published for this
# revision yet, and everything is built here.
PREBUILT_TAG=
PREBUILT_SUMS=
PREBUILT_ITEMS=
PREL=https://github.com/Scion-Project/scion-installer/releases/download

# The one IPSW the build is made for (sysimage/unpack.sh and select-system.py know only this one). These are facts
# about Apple's file, published with it; the file itself is never fetched here.
IPSW_NAME=iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw
IPSW_SIZE=6165698198
IPSW_SHA256=c1091c401f67e3aa7cdfeb2cc19e6c79be3c957aae4e097a019e9ccea07d52f2

HERE=$(cd "$(dirname "$0")" && pwd)
# launchd refuses a job file its group or others can write, and mkapfs.py keeps each file's mode: under a umask of 002
# (the default for users on many distributions) every LaunchDaemon comes out -rw-rw-r--, launchd refuses them all, and
# the phone boots the kernel and stays at the logo. So whatever this build writes is written 022.
umask 022
START=$(date +%s)
IPSW='' DEVICES=all SILEO=1 WEBCLIPS=0 WORK=$PWD/scion-build OUTDIR=$PWD/out JOBS='' SKIP_HASH=0 OPEN=0 PREBUILT=1 PREFROM='' KREF=$KERNEL_REV
UBLOCKS=()
KFILES=()
EXTRA=()

usage() { sed -n '2,/^set -e/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
die() { echo "build-installer: $*" >&2; exit 1; }
step() { printf '\n== %s (%s)\n' "$1" "$(elapsed)"; }
elapsed() { local s=$(($(date +%s) - START)); printf '%dh%02dm%02ds' $((s / 3600)) $((s / 60 % 60)) $((s % 60)); }
abs() { case "$1" in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }

while [ $# -gt 0 ]; do
	case "$1" in
	--ipsw) IPSW=${2:?--ipsw PATH}; shift 2 ;;
	--ipsw=*) IPSW=${1#*=}; shift ;;
	--device) DEVICES=${2:?--device NAME}; shift 2 ;;
	--device=*) DEVICES=${1#*=}; shift ;;
	--format-userdata) UBLOCKS+=("${2:?--format-userdata SIZE}"); shift 2 ;;
	--format-userdata=*) UBLOCKS+=("${1#*=}"); shift ;;
	--work) WORK=${2:?--work DIR}; shift 2 ;;
	--work=*) WORK=${1#*=}; shift ;;
	--out) OUTDIR=${2:?--out DIR}; shift 2 ;;
	--out=*) OUTDIR=${1#*=}; shift ;;
	--kernel-ref) KREF=${2:?--kernel-ref REF}; shift 2 ;;
	--kernel-ref=*) KREF=${1#*=}; shift ;;
	--jobs) JOBS=${2:?--jobs N}; shift 2 ;;
	--prebuilt-kernel) PREBUILT=2; shift ;;
	--from-source) PREBUILT=0; shift ;;
	--prebuilt-from) PREFROM=${2:?--prebuilt-from DIR}; shift 2 ;;
	--prebuilt-from=*) PREFROM=${1#*=}; shift ;;
	--kernel) KFILES+=("${2:?--kernel DEVICE=FILE}"); shift 2 ;;
	--kernel=*) KFILES+=("${1#*=}"); shift ;;
	--jobs=*) JOBS=${1#*=}; shift ;;
	--skip-hash) SKIP_HASH=1; shift ;;
	--no-sileo) SILEO=0; shift ;;
	--webclips) WEBCLIPS=1; shift ;;
	--open) OPEN=1; shift ;;
	-h | --help) usage; exit 0 ;;
	--) shift; EXTRA=("$@"); break ;;
	*) usage >&2; die "unknown argument: $1" ;;
	esac
done

# --- what is asked for ----------------------------------------------------------------------------------------------
case "$DEVICES" in all) DEVICES=starlte,star2lte,crownlte ;; esac
DEVLIST=
for d in $(echo "$DEVICES" | tr ',' ' '); do
	case "$d" in starlte | star2lte | crownlte) ;; *) die "--device $d: starlte (S9), star2lte (S9+), crownlte (Note9) or all" ;; esac
	case " $DEVLIST " in *" $d "*) ;; *) DEVLIST="$DEVLIST $d" ;; esac
done
DEVLIST=${DEVLIST# }
[ -n "$DEVLIST" ] || die "--device: at least one phone"
# -u for universal/mkinstaller.sh: SIZE for every phone built, or DEVICE=SIZE for one
UARGS=()
for u in ${UBLOCKS[@]+"${UBLOCKS[@]}"}; do
	case "$u" in
	*=*) d=${u%%=*} n=${u#*=}
	     case " $DEVLIST " in *" $d "*) ;; *) die "--format-userdata $u: $d is not among the phones built ($DEVLIST)" ;; esac
	     targets=$d ;;
	*) n=$u targets=$DEVLIST ;;
	esac
	case "$n" in '' | *[!0-9]*) die "--format-userdata $u: USERDATA's size in 4096-byte blocks, a number (TWRP: blockdev --getsize64 /dev/block/by-name/USERDATA, divided by 4096 with awk: its shell's arithmetic stops at 32 bits)" ;; esac
	[ "$n" -ge 262144 ] || die "--format-userdata $u: $n blocks is under 1 GiB; that is not a phone's USERDATA (it is counted in 4096-byte blocks)"
	for d in $targets; do UARGS+=(-u "$d=$n"); done
done
# --kernel DEVICE=FILE: a prebuilt kernel for that phone, in place of make kernel
KPRE=()   # DEVICE=ABSOLUTE-PATH (no associative arrays: macOS's bash is 3.2)
for k in ${KFILES[@]+"${KFILES[@]}"}; do
	case "$k" in *=*) ;; *) die "--kernel $k: DEVICE=FILE, e.g. --kernel starlte=hakios-kernel" ;; esac
	d=${k%%=*} f=${k#*=}
	case " $DEVLIST " in *" $d "*) ;; *) die "--kernel $k: $d is not among the phones built ($DEVLIST)" ;; esac
	[ -f "$f" ] || die "--kernel $k: no such file"
	KPRE+=("$d=$(abs "$f")")
done
kpre() { local e; for e in ${KPRE[@]+"${KPRE[@]}"}; do [ "${e%%=*}" != "$1" ] || { echo "${e#*=}"; return; }; done; }
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}
case "$JOBS" in '' | *[!0-9]*) die "--jobs $JOBS: a number" ;; esac
if [ "$OPEN" = 1 ]; then
	[ -z "$IPSW" ] || die "--open builds without an IPSW: leave out --ipsw"
	[ "$WEBCLIPS" = 0 ] || die "--webclips: --open makes no system image to put them in"
else
	[ -n "$IPSW" ] || { usage >&2; die "--ipsw PATH: your own $IPSW_NAME (nothing here downloads it); --open builds without one"; }
	[ -f "$IPSW" ] || die "--ipsw $IPSW: no such file"
	IPSW=$(cd "$(dirname "$IPSW")" && pwd)/$(basename "$IPSW")
fi
WORK=$(abs "$WORK") OUTDIR=$(abs "$OUTDIR")
KREPO=$WORK/scion-kernel
[ ! -d "$WORK/hackios-xnu-kernel/.git" ] || [ -e "$KREPO" ] || KREPO=$WORK/hackios-xnu-kernel   # a work directory made before the rename
# What the S9 is given beyond the kernel's defaults, so that the installer's S9 is the daily's, for it alone (the S9+ has
# its own defaults, the Note9 the set in universal/mkinstaller.sh). Over the defaults: Bluetooth, the sensors and the microphone in iOS, seen working on
# the phone but left out of devices/starlte's defaults for want of room on the line; rtc_pmic= makes the room, as the
# daily does (all of it, with the loader's words, in the 607 characters the kernel holds, bt=7 last).
# In the small root (GL=1 ... below): BT=1, Bluetooth's jobs and libraries; DEVICE=starlte, the firmware of the S9's
# repository in fw/ (ABOX's for the speakers, Wi-Fi's, Bluetooth's patch, the sensor hub's), which the repository does not carry
# (only its sums): userland/build.sh runs the S9's tools/fetch-firmware.sh, which downloads the pinned public files, or takes them
# from a directory of your own, FIRMWARE_FROM=DIR in the environment. Both do nothing on
# the other two: their kernels start none of these drivers (bluetoothd finds no address and exits; launchd paces it).
S9_ARGS=
S9_USERLAND=()
case " $DEVLIST " in *" starlte "*)
	S9_ARGS="rtc_pmic= shub=6 bt=7"
	S9_USERLAND=(BT=1 DEVICE=starlte) ;;
esac
# Metal on the S9+ (star2lte): the plug-in on Vulkan (userland/build.sh METAL=vk), over PanVK, Mesa's Vulkan driver for the
# Mali-G72 (tools/mk-panvk.sh), and metal2vulkan's runtime (tools/metal/mk-metal2vulkan.sh, which build.sh runs; it installs its
# own pinned Rust toolchain under xnu-deps/rust). The S9+'s defaults (devices/star2lte, metal=2) show the device to applications,
# app extensions and the window server, which then draws with Metal; camtl=0 keeps the window server on OpenGL ES, and metal=
# (nothing after it) takes Metal out (the kernel repository's docs/metal.md, Phase 9). The S9 and the Note9 get the same image
# without metal=: their kernels name no plug-in, and nothing of it is loaded.
METAL_USERLAND=()
case " $DEVLIST " in *" star2lte "*)
	METAL_USERLAND=(METAL=vk METAL_ICD=/redwood/lib/libvulkan_panfrost.dylib "PANVK_DIR=$KREPO/xnu-deps/build/panvk/out") ;;
esac

# --- what is built here, and what is taken prebuilt -------------------------------------------------------------------
# The prebuilt parts are what comes from no IPSW: the kernels, Mesa's OpenGL ES library (mesa-gles-ios) and PanVK
# (panvk-ios). Everything made from your IPSW (the system image, the small root, the loader, the boot images) is made here.
PRE_ITEMS=   # what is taken prebuilt, of what is published
PRE_HOW=     # where from, for the messages
[ -z "$PREFROM" ] || [ "$PREBUILT" != 0 ] || die "--prebuilt-from and --from-source: one or the other"
if [ "$PREBUILT" = 0 ]; then
	PRE_HOW="--from-source: everything built here"
elif [ -n "$PREFROM" ]; then
	[ -f "$PREFROM/SHA256SUMS" ] || die "--prebuilt-from $PREFROM: no SHA256SUMS in it (a copy of a prebuilt-<rev> release)"
	PREFROM=$(cd "$PREFROM" && pwd)
	PRE_ITEMS=$(sed -n 's/^[0-9a-f]\{64\} [ *]\(.*\)\.tar\.xz$/\1/p' "$PREFROM/SHA256SUMS" | tr '\n' ' ')
	PRE_HOW="prebuilt from $PREFROM, as given (checked against its SHA256SUMS only)"
elif [ -z "$PREBUILT_SUMS" ]; then
	PRE_HOW="none published for ${KERNEL_REV:0:12} yet: everything built here"
elif [ "$KREF" != "$KERNEL_REV" ]; then
	PRE_HOW="--kernel-ref ${KREF:0:12}: the prebuilt parts are for ${KERNEL_REV:0:12} only, so everything is built here"
else
	PRE_ITEMS=$PREBUILT_ITEMS
	PRE_HOW="prebuilt: this repository's release $PREBUILT_TAG, checked against the SHA-256 pinned here"
fi
pre_has() { case " $PRE_ITEMS " in *" $1 "*) return 0 ;; esac; return 1; }
NEED_KBUILD=0   # a kernel is built here
for d in $DEVLIST; do
	[ -n "$(kpre "$d")" ] || pre_has "kernel-$d" || NEED_KBUILD=1
	if [ "$PREBUILT" = 2 ] && [ -z "$(kpre "$d")" ] && ! pre_has "kernel-$d"; then
		die "--prebuilt-kernel: no prebuilt $d kernel ($PRE_HOW): build it here, without the option"
	fi
done
NEED_MESA=0     # Mesa (tools/mk-mesa.sh) is built here, by userland/build.sh
[ "$OPEN" = 1 ] || pre_has mesa-gles-ios || NEED_MESA=1
NEED_PANVK=0    # PanVK (tools/mk-panvk.sh) is built here
[ "$OPEN" = 1 ] || [ ${#METAL_USERLAND[@]} = 0 ] || pre_has panvk-ios || NEED_PANVK=1

# --- prerequisites: every problem at once, each with what to do --------------------------------------------------------
case "$(uname -s)" in Darwin) HOST=macos ;; Linux) HOST=linux ;; *) die "this runs on macOS or Linux (on Windows: in WSL, in its own filesystem)" ;; esac
# Homebrew's keg-only LLVM and its lld are not on PATH by themselves
for p in /opt/homebrew/opt/lld/bin /opt/homebrew/opt/llvm/bin /usr/local/opt/lld/bin /usr/local/opt/llvm/bin /opt/homebrew/bin /usr/local/bin; do
	[ "$HOST" = macos ] && [ -d "$p" ] && case ":$PATH:" in *":$p:"*) ;; *) PATH=$PATH:$p ;; esac
done
# Debian's lld puts lld-link beside versioned names only sometimes
# Debian keeps mkfs.hfsplus (hfsprogs) in /usr/sbin, which is not on a user's PATH: apt says it is installed, the check
# below says it is missing
[ "$HOST" != linux ] || PATH=$PATH:/usr/sbin:/sbin
if [ "$HOST" = linux ] && ! command -v lld-link >/dev/null; then
	for p in /usr/lib/llvm-*/bin; do [ -x "$p/lld-link" ] && PATH=$PATH:$p && break; done
fi
export PATH
PROBLEMS=()
have() { command -v "$1" >/dev/null 2>&1; }
sha256() { if have sha256sum; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
missing() { PROBLEMS+=("$1|$2"); }
if [ "$HOST" = macos ]; then
	B="brew install"
	xcode-select -p >/dev/null 2>&1 || missing "Xcode command-line tools" "xcode-select --install"
else
	B="sudo apt-get install"
fi
for t in git curl tar xz make perl patch awk; do have $t || missing "$t" "$B $t"; done
# the kernel's build (xnu-deps/setup.sh: mig, tcsh)
[ "$NEED_KBUILD" = 0 ] || for t in flex bison m4; do have $t || missing "$t (the kernel's build)" "$B $t"; done
have cc || have clang || missing "a C compiler" "$B clang"
have clang || missing "clang (the loader is built with it)" "$B clang"
if have python3 && python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' 2>/dev/null; then :; else missing "python3 3.8 or newer" "$B python3"; fi
SEVENZ=
for z in 7zz 7z; do
	have $z || continue
	v=$($z i 2>/dev/null | head -3 | grep -oE '[0-9]+\.[0-9]+' | head -1 || true)
	[ -n "$v" ] || v=$($z 2>&1 | head -3 | grep -oE '[0-9]+\.[0-9]+' | head -1 || true)
	if [ -n "$v" ] && [ "${v%%.*}" -ge 23 ]; then SEVENZ=$z; break; fi
done
if [ "$OPEN" = 0 ] && [ -z "$SEVENZ" ]; then
	if [ "$HOST" = macos ]; then missing "7-Zip 23 or newer (it reads APFS; p7zip's 16 does not)" "brew install sevenzip"
	else missing "7-Zip 23 or newer (it reads APFS; p7zip's 16 does not)" "sudo apt-get install 7zip (Ubuntu 24.04+), or 7zz from https://7-zip.org on PATH"; fi
fi
have lld-link || missing "lld-link (the loader, an EFI application)" "$([ "$HOST" = macos ] && echo "brew install lld" || echo "sudo apt-get install lld")"
BISON3=
if [ "$OPEN" = 0 ]; then   # Mesa, for the S9's GPU (GL=1)
	# Sileo and the Procursus bootstrap (the kernel repository's tools/mk-jb.sh)
	if [ "$SILEO" = 1 ]; then
		have zstd || missing "zstd (the Procursus bootstrap; or --no-sileo)" "$B zstd"
		have ar || missing "ar (Sileo's package; or --no-sileo)" "$B binutils"
	fi
	# Mesa and PanVK, when they are built here (not prebuilt)
	if [ "$NEED_MESA" = 1 ] || [ "$NEED_PANVK" = 1 ]; then
		have meson || missing "meson (Mesa, the S9's OpenGL ES)" "$B meson"
		have ninja || missing "ninja (Mesa)" "$B $([ "$HOST" = macos ] && echo ninja || echo ninja-build)"
		have llvm-ar || missing "llvm-ar (Mesa)" "$B llvm"
		have pkg-config || [ "$HOST" = macos ] || missing "pkg-config (Mesa)" "$B pkg-config"
		python3 -c 'import venv, ensurepip' 2>/dev/null || missing "python3's venv (Mesa's Mako goes into one)" "$B python3-venv"
		# Mesa's parsers want bison 3; macOS's own is 2.3 (and the kernel is built with that one: Homebrew's goes on PATH
		# for the userland step alone)
		for b in "$(command -v bison 2>/dev/null)" /opt/homebrew/opt/bison/bin/bison /usr/local/opt/bison/bin/bison; do
			[ -n "$b" ] && [ -x "$b" ] || continue
			v=$("$b" --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9.]+' | head -1 || true)
			if [ -n "$v" ] && [ "${v%%.*}" -ge 3 ]; then BISON3=$(dirname "$b"); break; fi
		done
		[ -n "$BISON3" ] || missing "bison 3 or newer (Mesa; macOS's /usr/bin/bison is 2.3)" "$B bison"
	fi
	# Metal on the S9+: metal_tri's hand-written AIR shaders are assembled by llvm-as (userland/build.sh METAL=vk)
	[ ${#METAL_USERLAND[@]} = 0 ] || have llvm-as || missing "llvm-as (Metal on the S9+: metal_tri's shaders)" "$B llvm"
	# ... and on macOS metal2vulkan's self-test shaders are compiled by Xcode's Metal compiler (not on Linux, where they are left out)
	if [ ${#METAL_USERLAND[@]} -gt 0 ] && [ "$HOST" = macos ] && ! xcrun -sdk iphoneos metal -v >/dev/null 2>&1; then
		missing "Xcode's Metal compiler (Metal on the S9+: metal2vulkan's self-test)" "Xcode, then xcodebuild -downloadComponent MetalToolchain"
	fi
fi
if [ "$HOST" = linux ] && [ "$NEED_KBUILD" = 1 ]; then   # the kernel's build (xnu-deps/setup.sh)
	for t in autoconf automake; do have $t || missing "$t" "$B $t"; done
	have libtoolize || missing "libtool" "$B libtool-bin"
	[ -e /usr/include/uuid/uuid.h ] || missing "libuuid's headers" "$B uuid-dev"
fi
if [ ${#UARGS[@]} -gt 0 ]; then
	if [ "$HOST" = macos ]; then have newfs_hfs || missing "newfs_hfs" "it is part of macOS: /sbin on PATH"
	else have mkfs.hfsplus || missing "mkfs.hfsplus (--format-userdata)" "sudo apt-get install hfsprogs"; fi
fi
# disk: the sources and the build (kernel trees, Mesa, the unpacked IPSW, the images) and the zip
need_gb=$([ "$OPEN" = 1 ] && echo 8 || echo 20)
# with the kernels and Mesa prebuilt: no kernel trees, no Mesa tree
[ "$NEED_KBUILD" = 1 ] || [ "$NEED_MESA" = 1 ] || need_gb=$([ "$OPEN" = 1 ] && echo 4 || echo 14)
# Metal on the S9+: PanVK's tree, the Rust toolchain and metal2vulkan's build, about 4 GB more (2 with PanVK prebuilt)
[ "$OPEN" = 1 ] || [ ${#METAL_USERLAND[@]} = 0 ] || need_gb=$((need_gb + $([ "$NEED_PANVK" = 1 ] && echo 4 || echo 2)))
mkdir -p "$WORK" "$OUTDIR"
free_gb=$(df -Pk "$WORK" | awk 'NR == 2 { print int($4 / 1048576) }')
used_gb=$(du -sk "$WORK" 2>/dev/null | awk '{ print int($1 / 1048576) }')
[ $((free_gb + used_gb)) -ge "$need_gb" ] || missing "disk: $free_gb GB free at $WORK, about $need_gb GB wanted" "free some space, or --work somewhere bigger"
if [ ${#PROBLEMS[@]} -gt 0 ]; then
	echo "build-installer: this machine is missing what the build needs:" >&2
	for p in "${PROBLEMS[@]}"; do printf '  - %s\n      -> %s\n' "${p%%|*}" "${p#*|}" >&2; done
	exit 1
fi
# launchd refuses any job file others can write, and mkapfs.py keeps a file's mode: a work directory on a filesystem with
# no Unix permissions (WSL's /mnt/c, exFAT, NTFS) makes a phone that boots the kernel and stops at the logo, every job refused
mkdir -p "$WORK"; _pc=$WORK/.perm-check; rm -f "$_pc"; : > "$_pc"; chmod 644 "$_pc"
case $(ls -l "$_pc" | cut -c1-10) in
-rw-r--r--) rm -f "$_pc" ;;
*) rm -f "$_pc"; die "$WORK does not keep Unix permissions (WSL's /mnt/c, or NTFS/exFAT?). Build on a native filesystem, e.g. --work ~/scion-build" ;;
esac

# ldid is not needed: without it userland/build.sh says "no ldid: X is unsigned" for a few test programs and goes on
if [ "$OPEN" = 0 ] && ! have ldid; then
	echo "build-installer: no ldid: a few test programs (passcoded, keychain_test, battery_test, record_test, HakiosTriangle) are left unsigned, and userland/build.sh says so;" >&2
	echo "  the build goes on. Without it, passcoded cannot change the passcode and the keychain refuses keychain_test. To sign them: $([ "$HOST" = macos ] && echo "brew install ldid" || echo "sudo apt-get install ldid")" >&2
fi
echo "build-installer: $HOST, $JOBS jobs, ${SEVENZ:-no 7-Zip (--open)}, $free_gb GB free at $WORK"
echo "build-installer: for $DEVLIST$([ ${#UARGS[@]} = 0 ] || echo ", formats USERDATA (${UARGS[*]})")"
echo "build-installer: $PRE_HOW${PRE_ITEMS:+ (${PRE_ITEMS% })}"

# --- the IPSW: the one build this is made for ---------------------------------------------------------------------------
if [ "$OPEN" = 0 ]; then
	step "Checking your IPSW"
	python3 - "$IPSW" "$IPSW_SIZE" <<'EOF' || exit 1
import os, plistlib, sys, zipfile
path, size = sys.argv[1], int(sys.argv[2])
def bad(msg):
    print("build-installer: %s: %s" % (path, msg), file=sys.stderr)
    print("build-installer: the build needs iOS 16.5 (20F66) for iPhone10,3 / iPhone10,6, the file "
          "iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw that you get yourself", file=sys.stderr)
    sys.exit(1)
got = os.path.getsize(path)
if got != size:
    bad("%d bytes, not %d%s" % (got, size, " (still downloading, or cut short?)" if got < size else ""))
try:
    z = zipfile.ZipFile(path)
except zipfile.BadZipFile as e:
    bad("not an IPSW (not a zip: %s)" % e)
names = set(z.namelist())
if "BuildManifest.plist" not in names:
    bad("no BuildManifest.plist: not an IPSW")
m = plistlib.loads(z.read("BuildManifest.plist"))
build, version, types = m.get("ProductBuildVersion"), m.get("ProductVersion"), m.get("SupportedProductTypes", [])
if build != "20F66" or version != "16.5":
    bad("iOS %s (%s), not 16.5 (20F66)" % (version, build))
if "iPhone10,3" not in types or "iPhone10,6" not in types:
    bad("for %s, not iPhone10,3 / iPhone10,6" % ", ".join(types))
want = ["096-04088-077.dmg", "096-04666-078.dmg", "096-03536-083.dmg", "Firmware/all_flash/DeviceTree.d22ap.im4p"]
lost = [n for n in want if n not in names]
if lost:
    bad("lacks %s" % ", ".join(lost))
print("build-installer: %s: iOS %s (%s) for %s, %d bytes" % (os.path.basename(path), version, build, ", ".join(types), got))
EOF
	stamp=$WORK/.ipsw-checked
	id="$IPSW $(wc -c < "$IPSW" | tr -d ' ') $(python3 -c 'import os,sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$IPSW")"
	if [ "$SKIP_HASH" = 1 ]; then
		echo "build-installer: --skip-hash: its SHA-256 is not checked"
	elif [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$id" ]; then
		echo "build-installer: SHA-256 checked before (same file, same size and time)"
	else
		echo "build-installer: SHA-256 of 6.2 GB (a minute or so)"
		sum=$(python3 -c '
import hashlib, sys
h = hashlib.sha256()
with open(sys.argv[1], "rb") as f:
    for b in iter(lambda: f.read(1 << 22), b""):
        h.update(b)
print(h.hexdigest())' "$IPSW")
		[ "$sum" = "$IPSW_SHA256" ] || die "$IPSW: SHA-256 $sum, not $IPSW_SHA256: a damaged or altered copy; get it again"
		echo "$id" > "$stamp"
		echo "build-installer: SHA-256 $sum: the 20F66 IPSW"
	fi
fi

# --- the sources, at their pinned revisions ------------------------------------------------------------------------------
step "Sources: the kernel repository at ${KREF:0:12}, the device repositories its manifest pins"
if [ -d "$KREPO/.git" ]; then
	git -C "$KREPO" diff --quiet HEAD -- 2>/dev/null || die "$KREPO has local changes: commit or drop them, or use another --work"
	git -C "$KREPO" cat-file -e "$KREF^{commit}" 2>/dev/null || git -C "$KREPO" fetch -q origin || die "cannot fetch $KERNEL_REPO"
else
	git clone -q --filter=blob:none "$KERNEL_REPO" "$KREPO" || die "cannot clone $KERNEL_REPO"
fi
git -C "$KREPO" cat-file -e "$KREF^{commit}" 2>/dev/null || git -C "$KREPO" fetch -q origin "$KREF" || die "no commit $KREF in $KERNEL_REPO"
git -C "$KREPO" -c advice.detachedHead=false checkout -q "$KREF" 2>/dev/null || git -C "$KREPO" -c advice.detachedHead=false checkout -q FETCH_HEAD
# The other 9810 phones' images borrow the S9's prebuilt UEFI (devices/starlte/prebuilt/SILICIUM_UEFI.fd),
# so the S9's repository is synced too when it isn't being built itself: --device crownlte alone died in mkimage.sh
SYNC=$DEVLIST
case " $DEVLIST " in *" starlte "*) ;; *) SYNC="$DEVLIST starlte" ;; esac
(cd "$KREPO" && python3 tools/hakios-device.py sync $SYNC) | sed 's/^/  /'
for d in $DEVLIST; do [ -x "$KREPO/devices/$d/mkimage.sh" ] || die "devices/$d did not sync (tools/hakios-device.py sync $d)"; done
# The kernel's tree is laid out once (make kernel: xnu/apply.sh when there is none), and XNU's patches are not re-read after
# that: a --work used before with another commit gets a fresh one, and the Wi-Fi driver's objects made against the old.
LAYOUT=$KREPO/xnu-src/.scion-layout
if [ -d "$KREPO/xnu-src" ] && [ "$(cat "$LAYOUT" 2>/dev/null)" != "$(git -C "$KREPO" rev-parse HEAD)" ]; then
	echo "  the kernel's tree was laid out from another commit: it is laid out again"
	rm -rf "$KREPO/xnu-src" "$KREPO/xnu-deps/build/brcmfmac/obj" "$KREPO/xnu-deps/build/brcmfmac/out"
fi
echo "  scion-kernel $(git -C "$KREPO" rev-parse --short=12 HEAD)"
for d in $DEVLIST; do echo "  devices/$d $(git -C "$KREPO/devices/$d" rev-parse --short=12 HEAD)"; done
echo "  scion-installer $(git -C "$HERE" rev-parse --short=12 HEAD 2>/dev/null || echo '?')$(git -C "$HERE" diff --quiet HEAD -- 2>/dev/null || echo ' (with local changes)')"
[ "$HOST" = macos ] && export PATH="$KREPO/tools/macos-bin:$PATH"   # flock, GNU timeout and stat, sha256sum

# --- Linux: theos (its cctools linker and iPhoneOS16.5.sdk), as the S9's CI lays it out --------------------------------
if [ "$HOST" = linux ]; then
	if [ -z "${THEOS:-}" ]; then
		if [ -x "$HOME/theos/toolchain/linux/iphone/bin/ld" ] && [ -d "$HOME/theos/sdks/iPhoneOS16.5.sdk" ]; then THEOS=$HOME/theos; else THEOS=$WORK/theos; fi
	fi
	export THEOS
	if [ ! -x "$THEOS/toolchain/linux/iphone/bin/ld" ]; then
		step "theos's toolchain for Linux, into $THEOS"
		TC=$WORK/tc.part && rm -rf "$TC" && mkdir -p "$TC" "$THEOS/toolchain/linux"
		curl -L --fail --retry 3 -s https://github.com/L1ghtmann/llvm-project/releases/latest/download/iOSToolchain-x86_64.tar.xz | tar -xJ -C "$TC"
		LD=$(find "$TC" -path '*/bin/ld' \( -type f -o -type l \) | head -1)
		[ -n "$LD" ] || die "the toolchain's archive has no bin/ld"
		rm -rf "$THEOS/toolchain/linux/iphone" && mv "$(dirname "$(dirname "$LD")")" "$THEOS/toolchain/linux/iphone" && rm -rf "$TC"
	fi
	if [ ! -d "$THEOS/sdks/iPhoneOS16.5.sdk/usr/include" ]; then
		step "theos's iPhoneOS16.5.sdk, into $THEOS/sdks"
		S=$WORK/sdks.part && rm -rf "$S" && git init -q "$S" && git -C "$S" remote add origin https://github.com/theos/sdks.git
		git -C "$S" sparse-checkout set iPhoneOS16.5.sdk
		git -C "$S" fetch -q --depth 1 --filter=blob:none origin HEAD && git -C "$S" checkout -q FETCH_HEAD
		mkdir -p "$THEOS/sdks" && rm -rf "$THEOS/sdks/iPhoneOS16.5.sdk" && mv "$S/iPhoneOS16.5.sdk" "$THEOS/sdks/" && rm -rf "$S"
	fi
fi

cd "$KREPO"
LOGS=$WORK/logs && mkdir -p "$LOGS"
run() { # LOG CMD...: the command's output to its log; its tail on failure
	local log=$LOGS/$1; shift
	if ! "$@" > "$log" 2>&1; then
		tail -60 "$log" >&2
		die "failed: $* (the whole log: $log)"
	fi
}

# --- the prebuilt parts: fetched (or taken from --prebuilt-from), checked, unpacked ----------------------------------
PREDIR=$WORK/prebuilt
fetch_pre() { # ITEM: ITEM.tar.xz checked against SHA256SUMS (itself checked against PREBUILT_SUMS) and unpacked into $PREDIR/ITEM
	local item=$1 a want got
	mkdir -p "$PREDIR"
	if [ -n "$PREFROM" ]; then
		cp "$PREFROM/SHA256SUMS" "$PREDIR/SHA256SUMS"
	else
		curl -L --fail --retry 3 -s -o "$PREDIR/SHA256SUMS" "$PREL/$PREBUILT_TAG/SHA256SUMS" || die "$PREL/$PREBUILT_TAG/SHA256SUMS could not be fetched (or --from-source)"
		got=$(sha256 "$PREDIR/SHA256SUMS")
		[ "$got" = "$PREBUILT_SUMS" ] || { rm -f "$PREDIR/SHA256SUMS"; die "$PREBUILT_TAG's SHA256SUMS has SHA-256 $got, not the pinned $PREBUILT_SUMS: not what CI published"; }
	fi
	want=$(awk -v f="$item.tar.xz" '$2 == f || $2 == "*" f { print $1 }' "$PREDIR/SHA256SUMS")
	[ -n "$want" ] || die "$item.tar.xz is not in $PREDIR/SHA256SUMS"
	a=$PREDIR/$item.tar.xz
	if [ ! -f "$a" ] || [ "$(sha256 "$a")" != "$want" ]; then
		if [ -n "$PREFROM" ]; then cp "$PREFROM/$item.tar.xz" "$a" || die "--prebuilt-from: no $item.tar.xz in $PREFROM"
		else curl -L --fail --retry 3 -s -o "$a" "$PREL/$PREBUILT_TAG/$item.tar.xz" || die "$PREL/$PREBUILT_TAG/$item.tar.xz could not be fetched (or --from-source)"; fi
	fi
	got=$(sha256 "$a")
	[ "$got" = "$want" ] || { rm -f "$a"; die "$item.tar.xz has SHA-256 $got, not $want (SHA256SUMS): damaged, or not what was published"; }
	rm -rf "${PREDIR:?}/$item" && tar -xJf "$a" -C "$PREDIR" && [ -d "$PREDIR/$item" ] || die "$item.tar.xz: no $item/ in it"
	echo "  $item.tar.xz: SHA-256 $got, as SHA256SUMS says (its licences and sources: $PREDIR/$item/LICENSES, SOURCE.md)"
}
# With no kernel built here, xnu-deps/setup.sh (which builds mig and tcsh for the kernel, with autotools, flex and bison)
# is not run: the loader and our programs need only the cross compiler's links to theos's cctools, made here as setup.sh
# makes them. On macOS setup.sh's first stage is run as before (Xcode's tools, links, the SDK; nothing to compile).
if [ "$NEED_KBUILD" = 0 ] && [ ! -e xnu-deps/host/bin/ld64 ]; then
	step "The cross compiler's links (no kernel is built here)"
	if [ "$HOST" = macos ]; then
		run setup.log xnu-deps/setup.sh --stage1
	else
		CCT=$THEOS/toolchain/linux/iphone/bin
		for t in nm otool strip lipo libtool nmedit ctf_insert codesign_allocate install_name_tool; do
			[ ! -e "$CCT/$t" ] || ln -sfn "$CCT/$t" "xnu-deps/host/bin/$t"
		done
		ln -sfn "$CCT/ld" xnu-deps/host/bin/ld64
		ln -sfn xnu-clang xnu-deps/host/bin/xnu-clang++
		echo "  xnu-deps/host/bin: ld64 and the cctools from $CCT"
	fi
fi

# --- the IPSW unpacked, the loader's identity ------------------------------------------------------------------------
if [ "$OPEN" = 0 ]; then
	step "Unpacking your IPSW (sysimage/unpack.sh; a few minutes the first time)"
	# unpack.sh finds 7z by that name
	# the chosen 7zz goes ahead of any `7z` on PATH: Debian ships p7zip 16 as 7z, which cannot read the IPSW's APFS image
	if [ "$SEVENZ" = 7zz ]; then mkdir -p "$WORK/bin" && ln -sf "$(command -v 7zz)" "$WORK/bin/7z" && export PATH="$WORK/bin:$PATH"; fi
	# (a second run finds what it unpacked before and does not read the IPSW again for it)
	run unpack.log sysimage/unpack.sh "$IPSW"
	tail -2 "$LOGS/unpack.log" | sed 's/^/  /'
	run identity.log xnuloader/mkidentity.sh
else
	step "No IPSW (--open): the placeholder identity"
	run identity.log xnuloader/mkidentity.sh --placeholder
fi
sed -n 1p "$LOGS/identity.log" | sed 's/^/  /'

# --- the kernels, one per phone ---------------------------------------------------------------------------------------
KDIR=$WORK/kernels && mkdir -p "$KDIR"
for d in $DEVLIST; do
	pre=$(kpre "$d")
	if [ -z "$pre" ] && pre_has "kernel-$d"; then
		step "The $d kernel: CI's (kernel-$d.tar.xz)"
		fetch_pre "kernel-$d"
		pre=$PREDIR/kernel-$d/kernel-$d
		[ -f "$pre" ] || die "kernel-$d.tar.xz: no kernel-$d in it"
	fi
	if [ -n "$pre" ]; then
		step "The $d kernel: prebuilt, not built here"
		run "defconfig-$d.log" make "${d}_defconfig"
		cp "$pre" "$KDIR/kernel-$d"
		# the binary does not say which kernel revision it was built from (hakios_kver comes in as a boot-argument), so
		# that it matches --kernel-ref is the giver's word; what can be checked is that it is a Darwin kernel at all
		kv=$(grep -aoE 'Darwin Kernel Version [^/]*' "$KDIR/kernel-$d" | head -1)
		[ -n "$kv" ] || die "--kernel $d=$pre: not a Darwin kernel (no version string in it)"
		echo "  $kv"
		if [ "$d" = starlte ] && ! grep -aq 'lx: brcmfmac 2:' "$KDIR/kernel-$d"; then
			echo "  build-installer: $pre has no Wi-Fi driver in it (brcmfmac.o was not linked when it was built)" >&2
		fi
		echo "  $KDIR/kernel-$d: $(wc -c < "$KDIR/kernel-$d" | tr -d ' ') bytes, SHA-256 $(sha256 "$KDIR/kernel-$d")"
		continue
	fi
	step "The $d kernel (make ${d}_defconfig && make kernel; the first takes longest: XNU's tree and its dependencies)"
	rm -f hakios-kernel
	run "defconfig-$d.log" make "${d}_defconfig"
	# The S9's Wi-Fi is Linux's brcmfmac, an object of its own that the kernel links when it is there and goes without,
	# saying nothing, when it is not (xnu-build.sh). It is compiled against the kernel's tree, so that comes first.
	if [ "$d" = starlte ]; then
		[ -d xnu-src/xnu-8796.121.2 ] || run layout.log xnu/apply.sh
		[ -e xnu-deps/host/bin/ld64 ] || run setup.log xnu-deps/setup.sh
		run mk-brcmfmac.log tools/mk-brcmfmac.sh
		tail -1 "$LOGS/mk-brcmfmac.log" | sed 's/^/  /'
	fi
	run "kernel-$d.log" make kernel JOBS="$JOBS"
	[ -f hakios-kernel ] || die "make kernel left no hakios-kernel (the log: $LOGS/kernel-$d.log)"
	git rev-parse HEAD > "$LAYOUT"
	if [ "$d" = starlte ] && ! grep -aq 'lx: brcmfmac 2:' hakios-kernel; then
		die "the S9's kernel has no Wi-Fi driver in it: brcmfmac.o was not linked (the logs: $LOGS/mk-brcmfmac.log, $LOGS/kernel-$d.log)"
	fi
	cp hakios-kernel "$KDIR/kernel-$d"
	echo "  $(grep -a 'drivers built in' "$LOGS/kernel-$d.log" | tail -1 || true)"
	echo "  $KDIR/kernel-$d: $(wc -c < "$KDIR/kernel-$d" | tr -d ' ') bytes"
done
# the S9's configuration last, for devices/starlte/mkimage.sh's defaults (it reads them from .config when it is the S9's)
case " $DEVLIST " in *" starlte "*) [ "${DEVLIST##* }" = starlte ] || run defconfig-starlte.log make starlte_defconfig ;; esac

step "The loader (make loader)"
rm -f xnuloader/loader.efi
run loader.log make loader
echo "  xnuloader/loader.efi: $(wc -c < xnuloader/loader.efi | tr -d ' ') bytes"

# --- the small root and the system image ------------------------------------------------------------------------------
if [ "$OPEN" = 0 ]; then
	# Sileo and Procursus's bootstrap, from their public releases, never committed: into jb/, whence userland/build.sh
	# puts them in the system image as /jb. JB_KEPT_ONLY: a job copies them once to a kept /private/var at the first boot;
	# on a /private/var in memory (no --format-userdata, the S9+ and the Note9 so far) the phone boots as if they were not
	# there, and shows no icon for them. Bootstrap and Sileo alone: no tweak injection, no OpenSSH.
	if [ "$SILEO" = 1 ]; then
		step "Sileo and the Procursus bootstrap (tools/mk-jb.sh)"
		# (should a release go away or change from its pin, this stops here: --no-sileo builds without them)
		run mk-jb.log env PREINSTALL= ELLEKIT= tools/mk-jb.sh
	elif [ -d jb ]; then
		rm -rf jb
		rm -f userland/system.apfs
	fi
	# files checked out or unpacked before this script set its umask (a clone made by hand under 002, a work directory
	# kept from an earlier run) keep their group write bit, and launchd would refuse the jobs made from them
	find "$KREPO" -xdev ! -type l \( -perm -020 -o -perm -002 \) -exec chmod go-w {} + 2>/dev/null || true
	if [ ${#METAL_USERLAND[@]} -gt 0 ] && [ "$NEED_PANVK" = 0 ]; then
		step "PanVK, Mesa's Vulkan driver for the Mali, for Metal on the S9+: CI's (panvk-ios.tar.xz)"
		fetch_pre panvk-ios
		# what userland/build.sh and tools/mk-panvk.sh call its sources; built from others, it is not this revision's
		want=$(shopt -s nullglob; cat tools/mesa/*.patch tools/mesa/panvk/*.patch tools/mesa/hakios-drm/* | sha256sum)
		[ "$(cat "$PREDIR/panvk-ios/built-from")" = "$want" ] || die "panvk-ios.tar.xz was built from other Mesa patches than this kernel revision's (--from-source builds it here)"
		mkdir -p xnu-deps/build/panvk/out
		find "$PREDIR/panvk-ios" -maxdepth 1 -type f -exec cp {} xnu-deps/build/panvk/out/ \;
	elif [ ${#METAL_USERLAND[@]} -gt 0 ]; then
		step "PanVK, Mesa's Vulkan driver for the Mali, for Metal on the S9+ (tools/mk-panvk.sh: 5 to 15 minutes)"
		run panvk.log env BISON3="$BISON3" bash -c 'export PATH="$BISON3:$PATH" && tools/mk-panvk.sh ios'
	fi
	if [ "$NEED_MESA" = 0 ]; then
		step "Mesa's OpenGL ES library, for the GPU: CI's (mesa-gles-ios.tar.xz)"
		fetch_pre mesa-gles-ios
		# userland/build.sh builds Mesa again (tools/mk-mesa.sh) unless out/built-from is its sources' hash: checked here,
		# where the remedy can be said
		want=$(cat tools/mesa/*.patch tools/mesa/hakios-drm/* | sha256sum)
		[ "$(cat "$PREDIR/mesa-gles-ios/built-from")" = "$want" ] || die "mesa-gles-ios.tar.xz was built from other Mesa patches than this kernel revision's (--from-source builds it here)"
		rm -rf xnu-deps/build/mesa/out && mkdir -p xnu-deps/build/mesa/out
		find "$PREDIR/mesa-gles-ios" -maxdepth 1 -type f -exec cp {} xnu-deps/build/mesa/out/ \;
	fi
	step "The small root and the iOS system image (userland/build.sh, with Mesa the first time: 10 to 30 minutes$([ ${#METAL_USERLAND[@]} = 0 ] || echo "; with metal2vulkan and its Rust toolchain the first time, 20 more"))"
	if [ "$WEBCLIPS" = 1 ]; then
		# a kernel revision without it would ignore the variable, and the person would look for icons that are not there
		grep -q 'WEBCLIPS' userland/build.sh || die "--webclips: this kernel revision (${KREF:0:12}) has no WEBCLIPS in userland/build.sh; give --kernel-ref a revision that has"
	fi
	if ! env ${S9_USERLAND[@]+"${S9_USERLAND[@]}"} ${METAL_USERLAND[@]+"${METAL_USERLAND[@]}"} "JB_KEPT_ONLY=$([ "$SILEO" = 1 ] && echo 1)" "WEBCLIPS=$([ "$WEBCLIPS" = 1 ] && echo 1)" BISON3="$BISON3" bash -c 'source ./xnu-env.sh && { [ -z "$BISON3" ] || export PATH="$BISON3:$PATH"; } && cd userland && GL=1 NO_AIR=1 REST=1 ALONE=1 RC=rc.launchd bash build.sh' > "$LOGS/userland.log" 2>&1; then
		tail -40 "$LOGS/userland.log" >&2
		M=xnu-deps/build/mesa
		for f in $M/meson-setup.log $M/ninja.log; do
			[ -f "$f" ] && grep -qE 'FAILED|ERROR' "$f" && { echo "-- Mesa: $KREPO/$f" >&2; grep -E -A8 -m3 'FAILED|ERROR' "$f" >&2; }
		done
		die "failed: userland/build.sh (the whole log: $LOGS/userland.log)"
	fi
	SYSTEM=$KREPO/userland/system.apfs
else
	step "The open small root (userland/build.sh, no Darwin) and a stand-in system image"
	run userland.log bash -c 'source ./xnu-env.sh && cd userland && ALONE=1 RC=rc.launchd bash build.sh'
	# an APFS container with nothing of Apple's in it: the installer checks for one, the phone would find no iOS on it
	SB=$WORK/standin-system && rm -rf "$SB" && mkdir -p "$SB/sysroot"
	echo "A stand-in system image, made by build-installer.sh --open: no iOS here." > "$SB/sysroot/README"
	run standin.log python3 tools/apfs/mkapfs.py -o "$SB/system.apfs" System="$SB/sysroot"
	SYSTEM=$SB/system.apfs
fi
ROOT=$KREPO/userland/root.apfs
for f in "$ROOT" "$SYSTEM"; do [ -f "$f" ] || die "userland/build.sh left no $f (the log: $LOGS/userland.log)"; done
echo "  root.apfs $(wc -c < "$ROOT" | tr -d ' ') bytes, system.apfs $(( $(wc -c < "$SYSTEM") / 1048576 )) MB"

# --- the installer ------------------------------------------------------------------------------------------------------
step "The installer (universal/mkinstaller.sh)"
MKFAIL=
ZIP=$OUTDIR/scion-exynos9810-installer$([ ${#UARGS[@]} = 0 ] || echo -format-userdata).zip
KARGS=()
for d in $DEVLIST; do KARGS+=(-k "$d=$KDIR/kernel-$d"); done
[ ${#UARGS[@]} = 0 ] || KARGS+=(-U "${UARGS[@]}")
[ -z "$S9_ARGS" ] || KARGS+=(-a "starlte=$S9_ARGS")
MKFSV=; [ "$HOST" = macos ] && MKFSV=newfs_hfs
MKFS=${MKFS:-${MKFSV:-mkfs.hfsplus}} SCION_KERNEL=$KREPO "$HERE/universal/mkinstaller.sh" -K "$KREPO" -s "$SYSTEM" "${KARGS[@]}" -r "$ROOT" \
	-o "$ZIP" ${EXTRA[@]+"${EXTRA[@]}"} > "$LOGS/mkinstaller.log" 2>&1 || MKFAIL=1
sed 's/^/  /' "$LOGS/mkinstaller.log"
[ -z "$MKFAIL" ] && [ -f "$ZIP" ] || die "universal/mkinstaller.sh failed (the log: $LOGS/mkinstaller.log)"
SUM=$(python3 -c '
import hashlib, sys
h = hashlib.sha256()
with open(sys.argv[1], "rb") as f:
    for b in iter(lambda: f.read(1 << 22), b""):
        h.update(b)
print(h.hexdigest())' "$ZIP")
echo "$SUM  $(basename "$ZIP")" > "$ZIP.sha256"
# what to tell whoever is handed the zip
[ ${#UARGS[@]} -gt 0 ] || cp "$HERE/universal/TESTING.txt" "$OUTDIR/TESTING.txt"

cat <<EOF

== Done in $(elapsed)
  $ZIP
  $(( $(wc -c < "$ZIP") / 1048576 )) MB, sha256 $SUM ($(basename "$ZIP").sha256 beside it)
  for $DEVLIST; kernel repository $(git -C "$KREPO" rev-parse --short=12 HEAD)$(for d in $DEVLIST; do printf ', %s %s' "$d" "$(git -C "$KREPO/devices/$d" rev-parse --short=12 HEAD)"; done)
EOF
if [ "$OPEN" = 1 ]; then
	echo "  --open: a stand-in system image and the placeholder loader. It installs; iOS does not start."
else
	echo "  Yours only: it carries iOS's files from your IPSW and your iPhone's identity. Do not publish it."
	echo "  To install: the README's \"Install\" (TWRP: back up Boot, System and EFS first)."
fi
