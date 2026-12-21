<!-- SPDX-License-Identifier: MIT-0 -->
# scion-installer

Installers for Scion's phones. Each one is a single zip that a phone's recovery flashes: Scion's boot image and the iOS
system image, written to the phone's own partitions.

Only the tooling lives here. Everything an installer carries is built locally, from the kernel repository
([Scion-Project/scion-kernel](https://github.com/Scion-Project/scion-kernel)) and from your own IPSW:
- the iOS system image, which holds iOS's own files;
- the loader, which holds your iPhone's identity.

So an installer is yours, to hand on privately. It is never published and never committed; `.gitignore` keeps `*.zip`,
`*.img` and `*.apfs` out.

## iOS 27 on the Galaxy S9: `build-installer.sh --ios27`

iOS 16.5 is the zip below. **iOS 27.2.1** (experimental, Galaxy S9 **SM-G960F** only) is built differently: a boot image and
a raw system image (about 20 GiB) written to `BOOT` and `USERDATA` from TWRP over adb, with no zip (TWRP's zip reader has no
Zip64). It **erases Android's data**, and it can hang (the kernel returns to TWRP by itself 24 hours after every boot).
`--ios27` runs the kernel repository's page [iOS 27 on a Galaxy S9: build it and install it yourself](https://github.com/Scion-Project/scion-kernel/blob/main/docs/ios27/INSTALL-S9.md)
in order, at a pinned revision, and stops at the first step that fails. Read that page's "What works" and "Known problems"
first.

What you need, all of it yours:

| | |
|---|---|
| Phone | Galaxy S9 SM-G960F (Exynos), OEM unlock done, **TWRP in recovery**, charged |
| Mac | Apple silicon, about 110 GB free (the root build alone wants 62 GB when it starts) |
| Xcode 16.4 and the Kernel Debug Kit 26.5 (25F71) | from Apple's developer downloads; `export DEVELOPER_DIR=.../Xcode_16.4.app/Contents/Developer KDKROOT=.../KDK_26.5_25F71.kdk` |
| Restore image | **iPhone12,1, iOS 27.2.1, build 24B156**: `iPhone12,1_27.2.1_24B156_Restore.ipsw`, 10 977 415 204 bytes, from Apple (Finder, or `ipsw download ipsw --device iPhone12,1 --build 24B156`) |
| Tools | `git`, `jq`, Android's `adb`; a Python 3 with `numpy` and `ziglang` (`PY=`; else one is made in the work directory) |

```sh
# the phone in TWRP (Volume Up + Bixby + Power), on USB; SERIAL is what `adb devices` prints
./build-installer.sh --ios27 --ipsw ~/Downloads/iPhone12,1_27.2.1_24B156_Restore.ipsw --serial SERIAL --dry-run
```

1. It checks your IPSW against the kernel repository's `tools/ios27/builds/24B156.conf`: its size, its `BuildManifest.plist`
   (27.2.1, 24B156, iPhone12,1) and its SHA-256.
2. It builds the kernel (`OS_PROFILE=ios-27 make kernel`, with the S9's Wi-Fi driver).
3. It unpacks your inputs from the IPSW (`fetch-apple-inputs.sh`: three disk images and the iPhone 11's device tree).
4. It copies your phone's TWRP (read only) as the template, builds the loader and makes the boot image: the panel's own
   828 x 1702 screen and the line the project's test phones boot.
5. With `--dry-run` it stops here: `out/ios27/xnu-boot-ios27.img` and its SHA-256, nothing written to the phone.

Then the root: it needs the userland of INSTALL-S9.md section 4 laid out in a directory (`--overlay DIR`; that section has
no single command yet) and `sudo`. Run the same command without `--dry-run`, with `--overlay DIR`. Add `--flash SERIAL` to
install at the end: it keeps a copy of Android's boot partition, then writes the root to `USERDATA` (it asks for the word
`ERASE`) and the boot image to `BOOT`. Each write is read back and compared. Nothing else on the phone is written: not
`RECOVERY`, `EFS`, `RADIO` or `PARAM`. Without `--flash` it prints the two `flash.sh` commands. The way back is TWRP, and
then Android's own boot image (`out/ios27/android-boot-SERIAL.img`) and a data wipe.

`./build-installer.sh --ios27 --help` lists every option (`--kernel`, `--inputs`, `--template`, `--kernel-ref`, ...). The
images carry your IPSW's files and your iPhone's identity: never publish or share them.

## Build it in one command: `build-installer.sh`

You need your own copy of iOS 16.5 (20F66) for the iPhone X: `iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw`, 6 165 698 198
bytes. Nothing here downloads it, and nothing here holds a key or decrypts anything. Then, in a checkout of this repository:

```sh
./build-installer.sh --ipsw ~/Downloads/iPhone10,3,iPhone10,6_16.5_20F66_Restore.ipsw
# -> out/scion-exynos9810-installer.zip and its .sha256, for the Galaxy S9, S9+ and Note9
```

What it does, stopping at the first problem with what to do about it:
1. It checks that the machine has what the build needs, and lists everything that is missing at once.
2. It checks your IPSW: its size, its `BuildManifest.plist` (16.5, 20F66, iPhone10,3 and iPhone10,6) and its SHA-256.
3. It clones the kernel repository at the commit pinned in the script (one of 10 November: it does not have the S9's modem,
   which the kernel repository's iOS 16.5 build has had since 17 November and which has not been run under 16.5 yet), into `./scion-build`. Then it checks out the
   device repositories at the revisions that commit's `devices/manifest.conf` pins (`tools/hakios-device.py sync`).
4. It runs the build in the **Build** sections below: `sysimage/unpack.sh`, the identity, one kernel for each phone, the
   loader, the small root and the system image, with Sileo in it (**Sileo**, below). Then it runs
   `universal/mkinstaller.sh`.
5. It writes the zip and its SHA-256 to `./out`. Each step's log is in `scion-build/logs/`.

Options:
- `--device`: every build is the universal zip, with all three phones unless you give `starlte`, `star2lte`, `crownlte` or
  a list such as `starlte,crownlte`. One user has reported running this installer on an S9+ (scion-installer#36), and
  two on a Note9, an SM-N960F and a Korean SM-N960N (scion-crownlte#2, #3): both Note9s reached SpringBoard, with
  boot-arguments of their own over the Note9's defaults. The S9+ also runs Scion from its owner's own build (Anan Jaser,
  an SM-G965N: scion-star2lte's `device.conf`). For the Korean models, pass `-N` after `--`: `./build-installer.sh --ipsw
  IPSW -- -N`.
- `--no-sileo`: leave Sileo and the Procursus bootstrap out of the system image.
- `--webclips`: web apps on the home screen from the first boot (off by default): Wikipedia, Mastodon, Element,
  OpenStreetMap, Excalidraw, Jitsi Meet, Bluesky and Scion's own page, as the web clips that Safari's "Add to Home
  Screen" makes (no configuration profile, no account). The icons are drawn by the kernel repository's
  `tools/mk-webclips.py`, not the sites' logos. They open in Safari; nothing has been tried on a phone yet. It needs a
  kernel revision that has `WEBCLIPS=1` (`--kernel-ref`), and refuses one that does not.
- `--format-userdata BLOCKS` (or `DEVICE=BLOCKS`, repeatable): the zip also formats USERDATA for a persistent
  `/private/var`. **This erases Android's data.** BLOCKS is your phone's USERDATA size in 4096-byte blocks. In TWRP's
  terminal: `blockdev --getsize64 /dev/block/by-name/USERDATA | awk '{ printf "%.0f\n", $1 / 4096 }'` (its shell's own
  arithmetic stops at 32 bits). For example, 13615227 is a 64 GB S9.
- Extra boot-arguments go after `--`, over the defaults: `./build-installer.sh --ipsw ... -- fps_log=1`.
- For the S9 it also gives `rtc_pmic= shub=6 abox_mic=1 bt=7` over the defaults, the daily's line (Bluetooth, the sensors
  and the microphone in iOS; `rtc_pmic=` makes the room), and builds the small root with `BT=1 DEVICE=starlte` (Bluetooth's
  jobs and the firmware of the S9's repository). By hand, give the same: `-a "starlte=rtc_pmic= shub=6 abox_mic=1 bt=7"` for
  `universal/mkinstaller.sh`.
- `--work DIR`, `--out DIR`, `--jobs N`, `--kernel-ref REF` (another kernel commit, for developers), `--skip-hash`.
- `--kernel DEVICE=FILE`: a kernel someone already built (`make kernel`'s `hakios-kernel`) for that phone, instead of
  building it here; it has to come from the same kernel revision as `--kernel-ref`, which the binary cannot show, so
  that part is the giver's word. Repeatable.
- **Prebuilt by default**: the parts that come from no IPSW (the three phones' kernels, Mesa's OpenGL ES library and
  PanVK) are downloaded from this repository's release `prebuilt-<revision>` (the `prebuilt` workflow), each checked
  against the SHA-256 pinned in `build-installer.sh`, instead of being compiled here. Then the machine needs no flex,
  bison, m4, autotools, meson, ninja or pkg-config, about 6 GB less disk, and none of the kernel's or Mesa's build
  time. Each archive carries its licences (`LICENSES/`) and its exact sources (`SOURCE.md`). Only for the pinned
  revision; while none is published for it, or with `--kernel-ref`, everything is built here and the script says so.
  What is published, and what is not and why, is in [What is prebuilt](#what-is-prebuilt).
- `--from-source`: build everything here, as before. `--prebuilt-from DIR`: the prebuilt parts from a copy of the
  release in DIR, checked against DIR's `SHA256SUMS`. (`--prebuilt-kernel` is still accepted: it stops unless every
  phone's kernel is prebuilt.)

Run it again after a failure and it picks up where it stopped. The clone, the unpacked IPSW, XNU's tree and Mesa are
kept in `scion-build`. To start clean, delete `scion-build`.

What it takes:

| | macOS (Apple silicon or Intel) | Linux (x86_64) |
|---|---|---|
| Tools | Xcode or its command-line tools (`xcode-select --install`), and `brew install sevenzip lld llvm bison meson ninja zstd` | `sudo apt-get install build-essential git curl zstd clang lld python3 python3-venv perl xz-utils flex bison m4 autoconf automake libtool-bin uuid-dev llvm meson ninja-build pkg-config 7zip` (Ubuntu 24.04; 7-Zip must be 23 or newer) |
| Tools with the prebuilt parts (the default, once a release is pinned) | the same without `bison meson ninja` | `sudo apt-get install git curl zstd clang lld python3 perl xz-utils llvm 7zip` |
| `ldid` (optional) | `brew install ldid` | `sudo apt-get install ldid` (Ubuntu 22.04 and later; universe) |
| The iOS SDK the kernel is built against | fetched by `xnu-deps/setup.sh` | theos's Linux toolchain and `iPhoneOS16.5.sdk`, from `$THEOS` or `~/theos` when they are there, otherwise fetched into `scion-build/theos` |
| Disk | 20 GB free besides the IPSW: `scion-build` ends at about 10 GB (15 at most while it runs), the zip is 2.4 GB | the same, plus 1.5 GB for theos |
| Time, first run | 20 minutes on a Mac mini M1 that other builds were also using: about 1 to unpack, 5 for the kernel and its dependencies, 8 for Mesa, 4 for the images | not timed with an IPSW yet; the `--open` build (no Mesa, no system image) takes 6 minutes on GitHub's runners |

`--format-userdata` also needs `newfs_hfs` (part of macOS) or `mkfs.hfsplus` (Linux: `hfsprogs`). On Debian it lands in `/usr/sbin`, off a user's PATH; the script adds `/usr/sbin` and `/sbin` itself.

**What comes out is yours alone.** The zip carries iOS's own files from your IPSW, and the loader carries your iPhone's
identity. Do not publish it, upload it or commit it. Install it as **Install** below says.

CI (`.github/workflows/build-installer.yml`) runs the whole script on Linux on every change, with `--open`. In that
mode there is no IPSW: the loader gets the placeholder identity (`xnuloader/mkidentity.sh --placeholder`), the small
root is the open one, and the system image is an empty stand-in. CI also runs `universal/selftest.sh` and checks that
the script refuses anything but the 20F66 IPSW. The zip that comes out installs, but iOS does not start from it.

### What is prebuilt

The `prebuilt` workflow builds, from the pinned kernel revision and with **no IPSW**, what does not depend on one, and
publishes it as the release `prebuilt-<revision>` with `SHA256SUMS`:

| Archive | What | Licence | Why there is nothing of Apple's or a vendor's in it |
|---|---|---|---|
| `kernel-starlte`, `kernel-crownlte` | the kernels (`make <phone>_defconfig && make kernel`) | APSL 2.0 (XNU and `drivers/`), MIT / MIT-0 (Scion's files), ISC (the S9's brcmfmac) | XNU is Apple's open source, published under the APSL, with Scion's changes; compiled against the public SDK's headers. No firmware is built in. |
| `kernel-star2lte` | the S9+'s kernel, **only when it was built without its camera driver** | as above | With the camera driver it holds the sensors' setfiles made from Samsung's GPL headers (firmware in substance): then it is left out, and built on your machine. |
| `mesa-gles-ios` | Mesa 25.0.7's OpenGL ES library (`tools/mk-mesa.sh`) | MIT (Mesa's licence list inside) | Mesa and Scion's patches, compiled against the public SDK's headers and stubs. |
| `panvk-ios` | PanVK, Mesa's Vulkan driver for the Mali (`tools/mk-panvk.sh ios`) | MIT | as Mesa |

Still made on your machine, and never published: the system image and the small root (they hold files of your IPSW,
and launchd jobs made from its); the loader (it carries your iPhone's identity from the IPSW's device tree), so the
boot images that hold it; the phones' firmware (each device repository's `tools/fetch-firmware.sh` fetches it from its
own source, by its pinned SHA-256); and for the S9+, metal2vulkan (GPL-2.0-or-later OR LGPL-3.0-or-later: whether its
binary can be distributed is still open in the kernel repository's `COMPLIANCE.md`). The theos SDK and toolchain that
CI compiles with are fetched from theos at build time and are not in any archive.

### Troubleshooting

- **"this machine is missing what the build needs"**: run the command after each `->`, then run the script again.
  On a Mac, Homebrew's `lld` and `llvm` are keg-only. The script finds them in `/opt/homebrew/opt` itself, so you do not
  need to add them to `PATH`.
- **"N bytes, not 6165698198"** or **"SHA-256 ..., not ..."**: the IPSW is incomplete or a different file. Get it
  again. Only this one build works: `sysimage/select-system.py` knows its files.
- **"iOS x (y), not 16.5 (20F66)"** or **"for iPhoneN,M"**: a different IPSW. The S9 build needs the iPhone X's.
- **"... has local changes"**: something changed the kernel checkout in `scion-build`. Delete `scion-build`, or use
  another `--work`.
- **A step fails**: the script prints the last 60 lines of that step's log and the log's path (`scion-build/logs/`).
  - `kernel-*.log`: XNU's build always ends with some failures for kext symbol sets. `make kernel` ignores those and
    stops only on a real failure, which is the one to read.
  - `userland.log` while Mesa builds: the script also prints the first failure from Mesa's own logs. Mesa needs
    meson, ninja, `llvm-ar` (`brew install llvm`, Linux: `llvm`) and bison 3. macOS's `/usr/bin/bison` is 2.3
    (`invalid directive: '%code'`). The script finds Homebrew's keg-only bison by itself and uses it for this step only.
  - `unpack.log`: usually 7-Zip older than 23, or the disk filling up.
- **Disk**: the IPSW itself is 6.2 GB. In `scion-build`, measured on a Mac: the unpacked IPSW 5.7 GB, the images
  2.4 GB, XNU's tree 0.6 GB, its dependencies and Mesa 0.8 GB. While it unpacks, the IPSW's 4.7 GB root filesystem image
  is also there for a while. The zip is 2.4 GB. Once the zip is made you can delete `scion-build`, but the next build
  then starts from nothing.
- **Linux**: the script runs on x86_64 with theos's toolchain. CI runs it on Ubuntu 24.04, so that path is tested
  without an IPSW. The real build on Linux is the same as the one the S9's CI job runs (scion-starlte,
  `s9-installer`), but nobody has timed it on a desk machine yet. arm64 Linux has no theos toolchain here.
- **Windows**: run it in WSL (Ubuntu 24.04), with `--work` in WSL's own filesystem (`~/...`), not under `/mnt/c`.

## Verified install from TWRP's terminal (`universal/scion-install.sh`)

A second way in beside `update-binary` (which TWRP's Install runs, and which is unchanged). It is for the person who wants to see what
will happen first, and for updating the kernel without touching the system image. It runs in TWRP's terminal (`adb shell`):

```sh
adb push out/scion-exynos9810-installer.zip /sdcard/ && adb push out/scion-install.sh /tmp/     # scion-install.sh is copied beside the zip
adb shell sh /tmp/scion-install.sh --zip /sdcard/scion-exynos9810-installer.zip --zip-sha256 $(cut -d' ' -f1 out/scion-exynos9810-installer.zip.sha256)
adb shell sh /tmp/scion-install.sh --zip /sdcard/scion-exynos9810-installer.zip --apply          # after the dry run looks right
```

- **A dry run is the default.** Without `--apply` it does every check, prints the plan, and writes nothing. `--apply` writes.
- **`--mode kernel-update`** (the default) writes BOOT and nothing else. SYSTEM is read and its SHA-256 compared with the image the
  zip was made with: a phone whose SYSTEM is something else (Android, an older build) is refused, with what to do. BOOT is copied to
  RAM first and put back if what was written does not read back right.
- **`--mode full`** writes SYSTEM (the iOS system image) and then BOOT, after checking both images in the zip by SHA-256.
  SYSTEM has no copy to go back to: take your TWRP backup first.
- **Only BOOT, and SYSTEM in full mode, are ever written.** EFS, SEC_EFS, CPEFS, RADIO, CP_DEBUG, RECOVERY, PARAM, UP_PARAM,
  PERSISTENT, STEADY, BOTA0/1, DTB, DTBO, KEYSTORAGE, NAD_REFER, RPMB and TIMA are refused by name and by the block device their names
  resolve to. USERDATA is never written by this script (a zip made with `-U` and `update-binary` formats it). **RECOVERY is TWRP: it is
  never written**, and its SHA-256, and EFS's, are taken before and after, a change being reported as a failure.
- **A manifest for each phone** (`sh scion-install.sh --print-manifest starlte`; starlte, star2lte, crownlte): the partitions that
  must exist, each a different block device, the system partition's name, and bounds on BOOT's and SYSTEM's sizes. **The bounds are
  sanity limits, not measurements** (4 MiB to 256 MiB for BOOT, 1 GiB to 16 GiB for SYSTEM): no exact sizes are recorded yet. Every
  dry run's log prints the sizes it found, so that the first logs from each phone can fill them in.
- **A phone that is not the zip's**, a boot image or system image damaged in the zip (`--zip-sha256` checks the whole zip against the
  `.sha256` file), a table that is not the manifest's: refused before the first write, with what to do. The boot image's hash covers the
  small root and the S9's firmware in it (the firmware is fetched at build time against pinned sums: `mkinstaller.sh -F` also checks
  them, and records the hash of the sums).
- **A log**, `/tmp/scion-install-DATE.log` (and a copy in `/sdcard` when that is writable; `--log FILE`): the phone's ids, the
  partition table it saw, every hash compared, the decision. It holds no identity of yours: send it with a report.
- `universal/mkinstaller.sh -B` makes a **kernel-update zip**: the boot images and no system image (tens of MB, not 2.5 GB); `-s` still
  gives the system image whose hash `--mode kernel-update` expects on the phone. `update-binary` refuses such a zip, so TWRP's Install
  cannot flash one by mistake.

**Nothing here has been run on a phone.** `python3 -I tools/test_scion_install.py` runs the script on a computer against fake partition
files (`SHELLS="sh,mksh,busybox sh"` for TWRP's shell as well) and proves: the wrong phone is refused; a protected partition (a zip that
names EFS, a BOOT that is RECOVERY's device under another name, a missing or doubled partition) is refused; a hash mismatch is refused
before any write; in kernel-update mode only BOOT changes; a dry run changes nothing; a BOOT that reads back wrong is put back.
`universal/selftest.sh` checks the script against zips `mkinstaller.sh` really makes. The design (the hashes before any write, BOOT only
for kernel updates, RECOVERY untouched, RAM copy and rollback) is that of danstronics/ios-s9plus-exynos's installer, as scion-kernel's
`docs/star2lte-absorb.md` summarises it; nothing of its code or its hashes is used.

## Dual-boot partition plan, a dry run (`tools/gpt-plan.py`)

For a Galaxy S9 that is to keep Android beside iOS: reads a dump of LUN 0's partition table (`--image`, or `--head` and `--tail` made
with a read-only `dd`), and prints what the table would become. USERDATA keeps its first LBA and is shrunk; `SCIONSTORE`, `SCIONROOT` and
`SCIONVAR` are carved from its old tail, 1 MiB aligned. Every other entry stays byte for byte, and the tool refuses a table where a
protected partition (EFS, PARAM, PERSISTENT, STEADY, DTB and the rest of the list in the file) would move.

**It writes nothing, anywhere, and has no write mode.** Nothing here has been run on a phone. `python3 -I tools/test_gpt_plan.py` is its host test.
Its GPT readers are adapted from scion-blazer's `tools/dualboot.py` (MIT); see the file's header. The kernel side, `docs/dual-boot-s9.md`
in scion-kernel, has the order of tests and the way back.

## The Exynos 9810 Galaxys in one zip: S9, S9+, Note9 (`universal/`)

One zip for the Galaxy S9 (SM-G960F, `starlte`), the Galaxy S9+ (SM-G965F, `star2lte`) and the Galaxy Note9 (SM-N960F,
`crownlte`), with a boot image for each phone it was made for and one iOS system image. Few have reported running this
installer on an S9+ or a Note9 (one S9+, scion-installer#36; two Note9s, scion-crownlte#2 and #3). Their boot images borrow the S9's UEFI (no UEFI exists for them: scion-star2lte and scion-crownlte, README,
"The UEFI"), their first runs are tests, and their default boot-arguments start no driver of the board's.

What the zip does in TWRP (`universal/update-binary`, a shell script):
1. It finds out which phone it is on from the boot loader's id (`ro.boot.bootloader`: G960F..., G965F..., N960F...; the
   Duos FD models carry the F's), the model and the device name. Each that is set must name the same phone, and an id
   must be set: the boot loader's, or a model given as `SM-...`. The official TWRP gives the model as the phone's name
   (`Galaxy S9`): the name must agree, and it is not enough alone, since the Snapdragon S9 has it too. Anything else is
   refused before anything is written: another phone, a phone whose ids disagree, a phone the zip has no image for, and
   the Korean models (G960N, G965N, N960N) unless the zip was made with `-N` (their boards' device trees were never read).
2. It writes the iOS system image to `SYSTEM`, then that phone's boot image to `BOOT`, each read back and checked against
   its SHA-256.
3. Only a zip made with `-U`, and still named `*format-userdata*` when it is flashed, also formats `USERDATA` as HFS Plus
   for a persistent `/private/var` (**Android's data is lost**). USERDATA's size differs from phone to phone and with the
   storage (64 to 512 GB), so the volume is made at build time for each size given (`-u DEVICE=BLOCKS`, the kernel
   repository's `tools/mkdatavol.py --userdata`); a phone with a size the zip has no volume for is told the `-u` to build
   with, and nothing is written. Before writing, USERDATA must be unmounted and have no holder (no dm-crypt); after, the
   volume's head and tail are read back and checked.
4. It never writes `EFS`, `SEC_EFS`, `CPEFS`, `RADIO`, `RECOVERY` or the rest of the boot chain: they are refused by
   name, and by the block device they resolve to, before every write.

The boot-arguments:
- the S9's are its defaults, the kernel repository's `devices/starlte/configs/starlte.config`, put on by its
  `devices/starlte/mkimage.sh`: six cores, the kernel's own UFS driver and a persistent `/private/var`, touch, keys, the
  battery and vibration, the USB log and console, the GPU and both governors, the brightness slider, zero-copy display,
  the RTC, the front camera, the speakers and Wi-Fi. Extra boot-args go over them (`name=value` replaces one, `name=` drops
  it). Diagnostics are never defaults. The zip records the whole line the image carries;
- the S9+'s are its defaults, the kernel repository's `devices/star2lte/configs/star2lte.config`, as for the S9: eight
  cores, the flash through the loader, touch, keys, battery, USB, the GPU, the cameras, the speakers, Wi-Fi and Bluetooth,
  and Metal (`metal=2`): applications, app extensions and the window server draw with Metal on the Mali-G72, through PanVK
  and metal2vulkan, which `build-installer.sh` builds into the image when the S9+ is among the phones. `camtl=0` keeps the
  window server on OpenGL ES and `metal=` takes Metal out (the kernel repository's `docs/metal.md`, Phase 9);
- the Note9's are `cpus=8 bootcpu=2 m3_prep=3 isa_floor=1 pan=0 ufs=2 tmu=3 esslog=1 exynos_keys=1 s6sy761=1 max77705=1
  max77705_haptic=1 mali=9 mali_gov=1 cpufreq_gov=1 fb_zc=1 fb_dpp=1 system_apfs=ufs_SYSTEM`: the set two owners reported
  working with this installer, a step at a time (scion-crownlte#2 on an SM-N960F, #3 on an SM-N960N), and no time limit.
  `-a crownlte="name=value"` replaces one of them. Until scion-kernel#978 the Note9 got `cpus=2` with nothing of the board's
  and 120 s, which reaches the Apple logo and never a home screen; `-t 120 -a crownlte="cpus=2 mali=0 exynos_keys=0
  s6sy761=0"` still makes that cautious image. Wi-Fi, Bluetooth and the speakers are not in it (the phone's README, "Defaults").

### Build

In the kernel repository, with the three device repositories synced (`tools/hakios-device.py sync starlte star2lte
crownlte`), one kernel per phone:

```sh
make starlte_defconfig  && make kernel && cp hakios-kernel /tmp/k-starlte
make star2lte_defconfig && make kernel && cp hakios-kernel /tmp/k-star2lte
make crownlte_defconfig && make kernel && cp hakios-kernel /tmp/k-crownlte
make loader && make images && (source ./xnu-env.sh; cd userland && GL=1 NO_AIR=1 REST=1 ALONE=1 RC=rc.launchd BT=1 DEVICE=starlte bash build.sh)
```

Then here:

```sh
SCION_KERNEL=/path/to/scion-kernel universal/mkinstaller.sh -s /path/to/scion-kernel/userland/system.apfs \
    -k starlte=/tmp/k-starlte -k star2lte=/tmp/k-star2lte -k crownlte=/tmp/k-crownlte
# -> out/scion-exynos9810-installer.zip
# a persistent /private/var as well, for an S9 of 64 GB (USERDATA 13615227 blocks):
#   ... -U -u starlte=13615227      -> out/scion-exynos9810-installer-format-userdata.zip (MKFS=newfs_hfs on a Mac)
```

`universal/selftest.sh` (and `-U`, with `mkfs.hfsplus` or `MKFS=newfs_hfs`) makes the zip from stand-ins and runs it
against a pretend TWRP: each phone gets its own image, the refusals refuse, EFS and the rest stay untouched. It needs
nothing of Apple's or Samsung's. `SH="busybox sh"` runs update-binary under busybox's shell, as TWRP does.

**The system image is never in this repository or in the zip's sources.** It is built from your own IPSW. The S9's CI
job (scion-starlte, `s9-installer`) downloads the IPSW from Apple's CDN at run time, builds it, and uploads only an
encrypted archive.

The zip has no Zip64 (TWRP's reader): the system image and three boot images fit under 4 GiB with room to spare.

### How it boots

On the S9, whose kernel starts more than the other two:
1. The S-Boot boot loader starts Silicium's UEFI, then Scion's loader, then the XNU kernel on six cores: the A55s 2
   and 3 and the four Exynos M3s (`cpus=6 bootcpu=2 m3_prep=3 pan=0`; S-Boot parks core 1, the loader keeps core 0).
   The kernel's own UFS driver takes the flash after a self-test against the loader's reads (`ufs=3`).
2. The kernel starts from the small root inside the boot image.
3. Its init mounts the system image from `/dev/ufs_SYSTEM`, makes it the root (`system_apfs=ufs_SYSTEM`), keeps
   `/private/var` in USERDATA when that holds an HFS Plus volume (`ufs_write=1 var_hfs=ufs_USERDATA_data`; a memory
   filesystem otherwise), and goes on as a RAM boot does: iOS's launchd, then SpringBoard.

The system image is read from the flash, never loaded into memory: the S9 has 4 GB.

### Install

You need:
- a Galaxy S9 (SM-G960F), S9+ (SM-G965F) or Note9 (SM-N960F);
- an unlocked bootloader;
- TWRP in recovery.

Steps:
1. In TWRP, back up `Boot`, `System` and `EFS` (EFS holds the IMEI) and copy the backup off the phone.
2. Put the zip where TWRP can read it ("Getting the zip onto the phone", below), then Install > the zip > swipe.
3. Reboot > System.

To leave Scion, either:
- hold five fingers on the screen for 1.5 s. Control goes back to the loader, which keeps the log in RAM and restarts
  into TWRP;
- or force a restart with Vol Down + Power.

To get Android back, restore the `Boot` and `System` backups in TWRP.

### Getting the zip onto the phone

The zip is over 2 GiB, which decides how:
- **Not `adb sideload`.** The recovery's sideload host keeps the size in 32 bits: it saw -1697321647 bytes, and nothing
  was written.
- A microSD card is simplest: copy the zip to it on a computer, then Install > Select Storage > Micro SDCard. The card must
  hold a file over 2 GiB, which FAT32 can, up to 4 GiB.
- `adb push ZIP /sdcard/`, when TWRP has internal storage mounted and 3 GB free in it.
- With neither (`USERDATA` already HFS Plus, or Android's encrypted so that TWRP cannot read it), memory: `/tmp` is about
  1.8 GB until it is made bigger, and the phone has room for the zip while it installs:

  ```sh
  adb shell mount -o remount,size=3G /tmp
  adb push scion-exynos9810-installer.zip /tmp/
  adb shell twrp install /tmp/scion-exynos9810-installer.zip
  ```

  A copy in memory is gone at the next restart, and nothing is left behind.

## Sileo

The zip's system image carries [Sileo](https://github.com/Sileo/Sileo) (BSD-2-Clause) and the
[Procursus](https://github.com/ProcursusTeam/Procursus) rootless bootstrap (each package under its own licence). The build
fetches both from `apt.procurs.us`, checked against the SHA-256 pinned in the kernel repository's `tools/mk-jb.sh`. Neither
is in any repository, and neither is run at build time. No tweak injection, no App Store and no Apple ID are involved.

- **With a kept `/private/var`** (`USERDATA` formatted as HFS Plus, by a zip made with `--format-userdata` or as the S9's
  README says): at the first boot a background job copies the prefix to `/private/var/jb`, about 120 MB. Sileo's icon then
  appears on the second home screen page. What you install lasts across reboots and across later zips, which never touch
  `/private/var/jb`. To start over, delete it, and the next boot copies it again.
- **With `/private/var` in memory** (no such volume; so far also the S9+ and the Note9): skipped. No copy, no icon, and the
  boot does nothing for it. Sileo only appears on a phone that has somewhere to keep it.
- A failed copy costs a line on the console; iOS comes up the same, and the next boot tries again.

The default sources are Procursus, Havoc and Chariz. Join Wi-Fi in Settings first: Sileo refreshes them over the network.
