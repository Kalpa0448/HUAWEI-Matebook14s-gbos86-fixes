# HUAWEI MateBook 14s (HKF-WXX) — gbOS86 fix patch

Fix patch for a **HUAWEI MateBook 14s** (HKF-WXX / M1010, Conexant HDA codec `0x14f11f87`)
running **gbOS86** (Googlebook OS, Android 17 x86_64, kernel `6.18.21-gbos-whl`):

### 1. Sound
Restore speaker output (kernel + codec verb script, sections 1-7)

### 2. Persistent storage
Move `/data` from RAM (tmpfs) to an on-disk `GBOS_DATA` partition, so data survives reboots (section 8)

### 3. Camera
Make the built-in USB camera work in camera apps (v4l2loopback fake-UVC bridge, section 9)

### 4. USB storage
Make external USB drives visible to Android (keep vold's USB rule on NVMe installs, section 10)

### 5. Touchpad
Fix tap-to-click thresholds (match Ubuntu libinput: 1.3 mm / 0.18 s, enable tap-and-drag) so a slide is not a click (section 11)

### 6. Captive portal (network validation)
Change the network validation URL from Google's default (`connectivitycheck.gstatic.com`, blocked in China) to a reachable domestic one (Xiaomi MIUI `generate_204`) so the "!" mark on the network icon disappears (section 12)

### 7. droidspaces kernel support
Kernel options required by droidspaces (namespaces / IPC / devtmpfs / network isolation) are enabled — run droidspaces containers directly (section 13)

After installation: everything happens automatically at boot — no manual scripts needed.

---

## 🚀 One-click install (recommended)

New to the command line? See [ABOUT.md](ABOUT.md) (Chinese, plain language).

Boot into Ubuntu (or any Linux that can access the disk), download this repo and unzip it:

```bash
cd  HUAWEI-Matebook14s-gbos86-fixes   # or whatever folder you unzipped to
sudo bash install.sh
```

What the script does automatically:
1. Locates the GBOSSYS partition and the EFI partition
2. Backs up your current `hook.sh` and `BOOTX64.EFI` to `~/gbos-audio-backup-<date>/`
3. Installs `gbos/audio-fix.sh` + `hda-verb-static`, adds the `gbos_hdafix` boot service
4. Adds `FROM=nvme` so `/data` lives on the disk (section 8)
5. Camera bridge: `gbos/cam-bridge.sh`, `gbos/cam/*`, `gbos/kmod/v4l2loopback.ko`, `gbos_cambridge` service (section 9)
6. USB storage: patches `hook.sh` so vold's USB rule is only removed for a USB boot stick (kept on NVMe installs, section 10)
7. Touchpad: tap-to-click tuning in the IDC (Ubuntu libinput values) + `gbos/touchpad-idc.sh` and `gbos_touchpad_idc` service (section 11)
8. Captive portal: `gbos/captive-portal.sh` + `gbos_captiveportal` service (asks Y/n; outside China choose n or pass `--no-captive-portal`, section 12)
9. Replaces the kernel: default `kernel/BOOTX64.EFI` (includes `snd_intel_dspcfg.dsp_driver=1`, HDA HWDEP, droidspaces options; interactively asks `安装支持 droidspaces 的内核？[Y/n]` — choosing n uses the plain `kernel/BOOTX64-nodroidspaces.EFI` without the droidspaces options)

> ⚠️ **After a gbOS86 system update**: an update overwrites `hook.sh` and `BOOTX64.EFI`.
> Simply run `sudo bash install.sh` again — it restores the sound fix,
> `/data` persistence (`FROM=nvme`), the camera bridge and USB storage.

Options: `--force` (continue even if the machine model doesn't match),
`--no-kernel` (install only the codec fix, keep the current kernel),
`--no-captive-portal` (skip the captive portal change, keep Google's default network validation URLs — **use this outside China**),
`--captive-portal` / `--droidspaces` / `--no-droidspaces` (no prompt, pick that choice directly).

Section 4 below has the manual steps for people who want the details.

---

## 1. Symptoms

- Playing music in gbOS86: the HAL opens the PCM fine (`hw:0,0`, 48 kHz stereo), the log shows
  `Apply path: Speaker`, data is flowing — but **no sound at all**.
- In `codec#0`, `Speaker Playback Volume` / `Headphone Playback Volume` `Amp-Out vals`
  is always `[0x00 0x00]` (volume 0). Editing kcontrols or `mixer_paths.xml` doesn't help.
- kprobe: `snd_hda_mixer_amp_volume_put` → `snd_hdac_regmap_update_raw(mask=0x7f, val=0x27)`
  returns 0 (the regmap cache says "no change" → no HDA verb is ever sent)
  → **the kernel's regmap cache is out of sync with the hardware**.

## 2. Root cause (three things stacked)

### 2.1 HDA regmap cache out of sync
Writes to the kcontrol (`Speaker Playback Volume`) are swallowed by the regmap cache, so the
hardware amp register stays at 0. When playback starts, the HAL also zeroes it again.

### 2.2 The Huawei MateBook 14s codec quirks
See [Smoren/huawei-ubuntu-sound-fix](https://github.com/Smoren/huawei-ubuntu-sound-fix) and
[thesofproject/linux#3350](https://github.com/thesofproject/linux/issues/3350).
Nodes of this codec:

| NID | Purpose |
|---|---|
| 0x01 | Audio Function Group (GPIO lives here) |
| 0x10 | Headphone DAC |
| 0x11 | Speaker DAC |
| 0x16 | Headphone Jack (pin) |
| 0x17 | Internal Speaker (pin) |

Quirks:
- **0x17 (internal speaker) ignores its own Connection Select** and actually uses the value
  of **0x16** (headphone jack);
- **0x16 is controlled by AFG 0x01 GPIO** (you must set all three verbs: mask / direction / data);
- **0x17 needs EAPD explicitly enabled** (verb 0x70C).

### 2.3 Driver choice: SOF doesn't work, legacy HDA does
gbOS86 loads the SOF driver by default (`sofhdadsp`, `snd_soc_skl_hda_dsp`).
Switching to the legacy `snd_hda_intel` (append `snd_intel_dspcfg.dsp_driver=1` to the cmdline)
makes `/proc/asound/cards` show `0 [PCH ]: HDA-Intel - HDA Intel PCH`, gbOS's `gbos-hda-pch`
audio configuration becomes active and sound works.
(This also matches the `kernel/configure_whl.py` comment in the gbos-x86 repo:
"legacy HDA ... needs snd_intel_dspcfg.dsp_driver=1 on the cmdline (isa_emu_patch/debug_cmdline.txt)".)

## 3. What's in the fix

### A. Kernel (changes on top of the gbos-x86 repo)

In the `kernel/` directory of `linuxkid473/gbos-x86`:

1. `build_kernel_min.sh` — a **minimal-change** build script derived from `build_kernel.sh`:
   - no longer calls `configure_whl.py --generic` (`--generic` is a "generic laptop" config that
     enables 90+ extra modules; on this machine it hangs at ~25 s into Android init:
     `vdc call failed with error code: 25` and then no more logs)
   - uses the **stock kernel config** (extracted from `BOOTX64.EFI.old` as `shipped.config`)
   - adds only two config options: `CONFIG_SND_HDA_HWDEP=y`, `CONFIG_SND_HDA_RECONFIG=y`
   - uses `shipped_cmdline.txt` (stock cmdline + `snd_intel_dspcfg.dsp_driver=1` at the end)

2. `shipped_cmdline.txt` — stock cmdline + `snd_intel_dspcfg.dsp_driver=1`

Example build command:

```bash
cd gbos-x86/kernel
sudo env CLANG_DIR=/build/inputs/clang-r584948b sh build_kernel_min.sh /path/to/shipped.config 12
```

Build outputs:
- `usb/out/BOOTX64.EFI` → copy to the ESP: `/boot/efi/EFI/gbos86/BOOTX64.EFI`
- `usb/modules/...` → sync to `GBOSSYS/gbos/modules/...`
- `usb/kmod/...` → sync to `GBOSSYS/gbos/kmod/`

### B. Codec verb fix script (runs forever in the background)

`gbos/audio-fix.sh` → copy to `GBOSSYS/gbos/audio-fix.sh`

What it does:
1. Waits for `/dev/snd/hwC0D0` to appear (up to 120 s)
2. One-time setup:
   ```
   hda-verb /dev/snd/hwC0D0 0x1  0x716 0x2   # SET_GPIO_MASK      (enable GPIO1)
   hda-verb /dev/snd/hwC0D0 0x1  0x717 0x2   # SET_GPIO_DIRECTION (GPIO1 output)
   hda-verb /dev/snd/hwC0D0 0x1  0x715 0x2   # SET_GPIO_DATA      (GPIO1 = 1)
   hda-verb /dev/snd/hwC0D0 0x16 0x701 0x1   # SET_CONNECT_SEL    (0x16 → index 1 = 0x11 Speaker DAC)
   hda-verb /dev/snd/hwC0D0 0x17 0x70c 0x2   # SET_EAPD_BTLENABLE (0x17 EAPD on)
   ```
3. Then, **every second**, pushes both DAC amp values back to `0xb04a` (74, max) —
   bypassing the regmap cache and counteracting the HAL's zeroing:
   ```
   hda-verb /dev/snd/hwC0D0 0x11 0x300 0xb04a
   hda-verb /dev/snd/hwC0D0 0x10 0x300 0xb04a
   ```
   `0x300` = SET_AMP_GAIN_MUTE; `0xb04a` = OUT(0x8000) | both channels(0x3000) | gain 0x4a.

Companion binary: `gbos/hda-verb-static` (statically linked x86_64 hda-verb, 870 KB) →
copy to `GBOSSYS/gbos/hda-verb-static`. The script copies it to `/data/local/tmp/hda-verb`
and chmods 755 before use.
(`/dev/snd/hwC0D0` is the hwdep device provided by `CONFIG_SND_HDA_HWDEP=y`; hwdep verb
read/write goes through `snd_hda_codec_read` → `snd_hdac_exec_verb`, **not through the regmap
cache**, so reads and writes hit the real hardware.)

### C. Autostart (hook.sh → gbos.rc)

`gbos/hook.sh.patch` — a small patch for `GBOSSYS/gbos/hook.sh`:

1. Adds an init service inside the `gbos.rc` heredoc:
   ```
   service gbos_hdafix /system/bin/sh /postinstall/gbos/audio-fix.sh
       user root
       group root audio
       seclabel u:r:shell:s0
   ```
2. Adds a `start gbos_hdafix` line in the `on property:sys.boot_completed=1` block

`hook.sh` is sourced by stage0 before `switch_root`; the `gbos.rc` it generates is overlaid
into Android's `/system/etc/init`.

## 4. Manual installation

Assuming GBOSSYS is mounted at `/run/media/$USER/GBOSSYS` (or `/postinstall` inside gbOS):

```bash
# 1) Kernel: replace BOOTX64.EFI on the ESP (back up the old one first)
sudo cp /boot/efi/EFI/gbos86/BOOTX64.EFI  ~/BOOTX64.EFI.old
sudo cp BOOTX64.EFI                        /boot/efi/EFI/gbos86/BOOTX64.EFI
# The matching modules also need to be synced to GBOSSYS/gbos/modules/6.18.21-gbos-whl/
rsync -a --delete usb/modules/lib/modules/6.18.21-gbos-whl/  $GBOSSYS/gbos/modules/lib/modules/6.18.21-gbos-whl/
rsync -a usb/kmod/  $GBOSSYS/gbos/kmod/

# 2) Codec fix script + hda-verb
cp gbos/audio-fix.sh     $GBOSSYS/gbos/
cp gbos/hda-verb-static  $GBOSSYS/gbos/
chmod 755 $GBOSSYS/gbos/audio-fix.sh

# 3) Patch hook.sh
cp $GBOSSYS/gbos/hook.sh $GBOSSYS/gbos/hook.sh.bak
patch -d $GBOSSYS/gbos -p1 < gbos/hook.sh.patch
# (or add the service and start lines manually, see above)

sync
```

Before patching `hook.sh`, compare the context (around lines ~300 and ~342) to make sure it matches.

## 5. Verification

1. Reboot → GRUB → `gbOS86 (Googlebook OS)`
2. Play a song — there should be sound (a few seconds after boot_completed the service kicks in)
3. Checks:
   - `/proc/asound/cards` → `0 [PCH ]: HDA-Intel - HDA Intel PCH` (no longer `sofhdadsp`)
   - `ps -ef | grep audio-fix` → `sh /postinstall/gbos/audio-fix.sh` is running
   - `cat /proc/asound/card0/codec#0 | grep -A1 "Amp-Out vals"` → for 0x10/0x11 should be `[0x4a 0x4a]`
   - hda-verb reads: `hda-verb /dev/snd/hwC0D0 0x1 0xf15 0` → `0x2` (GPIO data),
     `hda-verb /dev/snd/hwC0D0 0x16 0xf01 0` → `0x1` (connect sel),
     `hda-verb /dev/snd/hwC0D0 0x17 0xf0c 0` → `0x2` (EAPD)

## 6. Rollback

| Item | Rollback |
|---|---|
| Kernel | restore your backed-up `BOOTX64.EFI.old` to `/boot/efi/EFI/gbos86/BOOTX64.EFI` |
| hook.sh | restore `hook.sh.bak` (removes the gbos_hdafix service) |
| audio-fix.sh | delete `GBOSSYS/gbos/audio-fix.sh` (the service exits by itself) |

## 7. Pitfalls (learn from our mistakes)

1. **Do NOT rebuild with `configure_whl.py --generic`**: it enables 90+ extra modules
   (AMD audio, SPEAKUP, cameras, Surface, ...) and changes the cmdline (`loglevel=4`,
   `speakup.synth=soft`). On this machine it hangs at ~25 s into Android init
   (`vdc call failed with error code: 25`, then no logs).
   Use "stock config + only HWDEP/RECONFIG" instead (only 5 lines of config diff).
2. **`hda-verb` verb numbers**: GET_CONNECT_SEL is `0xf01` (`0xf02` is GET_CONNECT_LIST and
   returns a bitmap like 0x1110); others used: `0xf07` GET_PIN_WIDGET_CONTROL,
   `0xf0c` GET_EAPD_BTLENABLE, `0xf15` GET_GPIO_DATA, `0xf16` GET_GPIO_MASK, `0xf17` GET_GPIO_DIRECTION.
3. **GPIO needs three verbs**: writing `0x715` (data) alone does nothing — you must set
   `0x716` (mask) and `0x717` (direction) first, otherwise the dump shows `IO[1]: enable=0`
   and the write is ignored.
4. **The HAL zeroes the amp**: after manually setting 0x4a, the HAL writes it back to 0 as soon
   as playback starts (`Amp-Out vals` changes from 0x4a to 0x00) — hence the **keep-alive loop**
   in audio-fix.sh (once per second).
5. **`hda-verb` must go through hwdep** (`/dev/snd/hwC0D0`), not kcontrols: kcontrols go through
   the regmap cache and writes get swallowed; hwdep → `snd_hda_codec_read` → `snd_hdac_exec_verb`
   bypasses the cache.
6. When a test script redirects its output to a file, the terminal "looks dead" — use
   `mkfifo + tee` to show it on screen too.
7. `snd_intel_dspcfg.dsp_driver=1` must go into the **kernel CONFIG_CMDLINE** (gbOS's cmdline is
   compiled into the kernel, not passed by GRUB).

## 8. Persistent storage: put `/data` on the disk (`FROM=nvme`)

### Symptom

gbOS86 **puts `/data` in RAM (tmpfs) by default**: after every reboot all app data, settings and
downloads are gone, and several GB of RAM are consumed. The stage0 log shows:

```
gbos-stage0: data/metadata: tmpfs (not persistent)
```

### How it works

`GBOSSYS/gbos/hook.sh` is sourced by stage0 before `switch_root`; it can set the variable `FROM`.
stage0 uses `FROM` to decide which block device backs `/data` and `metadata`:

- `FROM` unset → tmpfs (RAM)
- `FROM=nvme` → find the **`GBOS_DATA`** partition (ext4) by label and use it as `/data`;
  `GBOSSYS/gbos/metadata.img` is attached to `/dev/loop8` and used as metadata

On success you will see:

```
gbos-stage0: data partition: /dev/nvme0n1p3 (found by label)
gbos-stage0: metadata: ext4 /dev/loop8
gbos-stage0: data: ext4 /dev/nvme0n1p3 (430.9G free)
```

### Prerequisite

There must be an **ext4** partition labeled **`GBOS_DATA`** on the disk
(on this machine: `/dev/nvme0n1p3`, 456 GB).
If you don't have one, create it from free space with GParted / `parted` + `mkfs.ext4 -L GBOS_DATA`.
(**Warning: formatting erases whatever was on that partition — make sure it's empty or unimportant.**)

```bash
sudo mkfs.ext4 -L GBOS_DATA /dev/nvme0n1p3   # example — check the device name first!
```

### Manual edit (install.sh does this automatically)

Insert this block in `GBOSSYS/gbos/hook.sh` right **before** the `# Library patches` comment:

```sh
# --- Make stage0 use persistent data on NVMe (GBOS_DATA) + metadata.img ---
# stage0 reads FROM to decide whether to mount the persistent partition (FROM=nvme); otherwise tmpfs.
if [ -f "$G/metadata.img" ]; then
  [ -e /dev/loop8 ] || mknod -m 600 /dev/loop8 b 7 8 2>/dev/null
  losetup /dev/loop8 "$G/metadata.img" 2>/dev/null && log "hook: metadata.img attached on /dev/loop8"
fi
FROM=nvme
log "hook: FROM=nvme (persistent /data on GBOS_DATA)"
```

(`$G` is a variable stage0 already sets = `/gbos/gbos`; `log` is a stage0 helper function.)

### ⚠️ Same as the sound fix: a gbOS update overwrites it

A gbOS86 update restores `hook.sh` to the stock version (and `FROM=nvme` is lost too).
Just run `sudo bash install.sh` again to restore both sound and persistent storage.

### Verify

After rebooting into gbOS, check `/postinstall/gbos/logs/boot-N/stage0-dmesg.txt`:

```bash
grep -E "data:|metadata:|FROM=nvme" /postinstall/gbos/logs/boot-N/stage0-dmesg.txt
# expected:
# gbos-stage0: metadata: ext4 /dev/loop8
# gbos-stage0: data: ext4 /dev/nvme0n1p3 (430.9G free)
```

Or simply create a file in `/data` and see whether it's still there after a reboot.

## 9. Camera (built-in USB UVC camera)

### Symptom

Camera apps (Open Camera, ...) cannot open the camera in gbOS86:

```
E Camera2-Parameters: generated preview size list is empty!!
E Camera2Client: initializeImpl: Camera 0: unable to build defaults: Invalid argument (-22)
E CameraService: connectHelper: Could not initialize client from HAL.
```

and the HAL log shows:

```
camera_hal_usb: camera_characteristics.rs:350: no available format on 30c9/0041/0005
camera_hal_usb: provider.rs:169: failed to get CameraCharacteristics (failed to init metadata)
```

In Ubuntu the camera works fine (kernel `uvcvideo`, `/dev/video0..3`).

### Root cause (several layers)

1. The camera is a **USB UVC camera** (LuxVision `30c9:0041`, USB Camera + IR Camera); the kernel
   uvcvideo driver works.
2. Google's USB camera HAL (Rust `hal_usb`,
   `android.hardware.camera.provider-usb-service.android-desktop`) reads the UVC descriptors/formats
   (YUYV + MJPG, 1280x720@10 ... 848x480@15 ... 640x480@30) but then fails with `no available format`
   -> `failed to init metadata`, so the registered camera metadata is incomplete and cannot be opened.
3. If the app uses the **Camera1 (legacy) API**, the camera service's api1 `Parameters` additionally
   filters preview sizes by `ANDROID_SCALER_AVAILABLE_MIN_FRAME_DURATIONS` (min frame duration must be
   <= 1e9/29.97 ~ 33.37 ms); failing that gives `generated preview size list is empty`.
   **Using the Camera2 API works around it** (Open Camera: Settings -> Camera API -> Camera2 API).
4. The video-chat effects pipeline **VcEffects** (MediaPipe) tries to create an EGL GLES3 context when
   a session starts and fails on this machine (`EGL_BAD_CONTEXT` -> `FAILED TO INITIALIZE`), so the
   session is closed immediately. Removing VcEffects/AutoFraming from `effect_config_usb.json`
   (keeping only the `common_post_process.json` Include) fixes that.

### Fix: v4l2loopback fake-UVC bridge

Same idea gbos-x86 uses for the Latitude 7320:

1. `insmod v4l2loopback.ko` (`/dev/video64`, 640x480, `exclusive_caps=1`)
2. Build a fake USB tree and make it the **whole `/sys/class/video4linux` directory** (not just a
   bind-mount of one node):
   ```
   /data/local/tmp/camfake2/
   ├── class/video64 → usb_dev/intf/video4linux/video64
   └── usb_dev/
       ├── descriptors              # 640x480 YUYV UVC descriptor (fake_uvc_desc-640x480.bin)
       └── intf/
           ├── uevent               # DRIVER=uvcvideo, PRODUCT=408/4052/100 ...
           └── video4linux/video64/  # name/index/dev + device→intf
   ```
   The HAL reads `/sys/class/video4linux/<node>/../../../descriptors` and `<node>/device/uevent`, so
   `video64` must be a **symlink to the real directory** (three levels up == `usb_dev/`).
   Fake identity `0408:4052` (Quanta YHVA-5, listed in the HAL's
   `/vendor/etc/camera/internal_usb_camera_info.txtpb` -> treated as a front camera, facing FRONT, LIMITED).
3. `cam/v4l2copy` copies 640x480 YUYV frames from `/dev/video0` to `/dev/video64`.
   **Lazy**: it polls v4l2loopback's read-only `readers_active` control
   (`(V4L2_CID_USER_BASE | 0xf000) + 4`) to see if an app is reading `/dev/video64`; with no reader it
   `STREAMOFF`s and closes `/dev/video0` (**camera LED off**) and restarts when an app opens it.
   Default idle timeout 2 s.
4. bind-mount the modified `effect_config_usb.json` (no VcEffects/AutoFraming) over
   `/vendor/etc/camera/effect_config_usb.json`
5. Restart `vendor.camera.provider-usb` and `cameraserver` so the HAL enumerates again.

### Important pitfall: mount namespace

**`mount` from the gbOS shell is only visible to that shell** (Android shells and init-started services
have different mount namespaces). The mounts must be done by a service running in the **init namespace**:

- add `service gbos_cambridge /system/bin/sh /postinstall/gbos/cam-bridge.sh` to `gbos.rc`
  (`user root`, `group root audio camera usb`, `seclabel u:r:shell:s0`)
- `start gbos_cambridge` in the `on property:sys.boot_completed=1` block
- the script (in init ns) does insmod / mounts / HAL restart, so the provider sees them

### Files

| Repo file | Goes to GBOSSYS |
|---|---|
| `gbos/cam-bridge.sh` | `gbos/cam-bridge.sh` |
| `gbos/cam/v4l2copy` (source `v4l2copy.c`) | `gbos/cam/v4l2copy` |
| `gbos/cam/fake_uvc_desc-640x480.bin` | `gbos/cam/` |
| `gbos/cam/effect_config_usb.json` | `gbos/cam/` |
| `gbos/kmod/v4l2loopback.ko` | `gbos/kmod/` |

`install.sh` installs all of them and adds the `gbos_cambridge` service to `hook.sh`.

### Usage

- The camera app must use the **Camera2 API** (Open Camera: Settings -> Camera API -> Camera2 API)
- The LED stays off at boot, turns on while the camera app is open, and turns off a few seconds after it closes

### Verify

- `dumpsys media.camera` -> one camera (`device@1.0/usb/0`, facing FRONT, LIMITED)
- logcat `camera_hal_usb`: `adding UVCDevice { id: 0, vendor_id: "0408", product_id: "4052", ... facing: "front" ... }`
- `/data/local/tmp/v4l2copy.log`: `src streaming on` / `src stopped (idle)`

## 10. USB storage (USB flash drives / external disks)

### Symptom

Plugging in a USB drive does nothing in gbOS86: no notification, not visible in the file manager.

### Root cause

The stock `hook.sh` has an unconditional USB-boot protection:

```sh
# Keep vold off USB disks: its voldmanaged=usb rule picks up this stick ...
F=/new/vendor/etc/fstab.android-desktop
grep -v 'voldmanaged=usb' $F > /tmp/fstab.android-desktop \
  && mount --bind /tmp/fstab.android-desktop $F && log "hook: vold USB rule removed from fstab"
```

It strips Android vold's USB rule (`/devices/*/usb* auto auto defaults voldmanaged=usb:auto`)
from `/vendor/etc/fstab.android-desktop`:

- Necessary when **booting from a USB stick** (otherwise vold's `fsck_msdos` "repairs" the FAT
  while stage0 still has it mounted)
- But on an **internal NVMe install** the rule is removed too -> vold never sees USB storage
  (stage0 log confirms: `hook: vold USB rule removed from fstab`)
- The kernel drivers are fine: `CONFIG_USB_STORAGE=y`, `CONFIG_USB_UAS=y`, VFAT/exFAT present

### Fix

Make the block depend on where the boot disk lives (ported from the newer gbos-x86 hook.sh):

```sh
F=/new/vendor/etc/fstab.android-desktop
gbos_vold_usb_ok=1
if [ -n "${STICK:-}" ]; then
  gbos_vold_usb_ok=0
elif [ -n "${DEV:-}" ]; then
  case $(readlink -f "/sys/class/block/${DEV##*/}" 2>/dev/null) in
    */usb*) gbos_vold_usb_ok=0 ;;
  esac
fi
if [ "$gbos_vold_usb_ok" = 1 ]; then
  log "hook: vold USB rule kept (boot disk is internal: external USB storage enabled)"
else
  grep -v 'voldmanaged=usb' $F > /tmp/fstab.android-desktop \
    && mount --bind /tmp/fstab.android-desktop $F && log "hook: vold USB rule removed from fstab (USB boot disk protected)"
fi
```

- **USB boot** (`STICK` set, or `DEV`'s sysfs path contains `/usb`) -> rule removed as before
- **NVMe/internal boot** -> rule kept -> vold mounts external USB drives as public volumes

`STICK` / `DEV` are set by `stage0_init.sh` and visible to `hook.sh` (sourced in the same shell).

### Verify

- stage0 log: `hook: vold USB rule kept (boot disk is internal: external USB storage enabled)`
- after plugging a drive, vold logs a mount; the file manager shows it

### ⚠️ Filesystems

The kernel does not have `CONFIG_NTFS3_FS` -> **NTFS drives will not mount**. Use **FAT32 / exFAT**.

## 11. Touchpad (tap-to-click thresholds)

### Symptom

Gliding the finger over the touchpad (to move the cursor) is sometimes taken as a click (left button).
No such problem in Ubuntu.

### Root cause

The touchpad is a Goodix GXTP7863 (`27C6:01E0`, I2C HID); Android handles it with the
`libchrome-gestures` gesture engine. Its tap-to-click defaults:

| Property | Default | Meaning |
|---|---|---|
| `Tap Move Distance` | 2.0 mm | a press/release moving <= 2 mm still counts as a tap -> click |
| `Tap Timeout` | 0.2 s | contact shorter than 0.2 s counts as a tap |
| `Tap Drag Enable` | false | tap-and-drag off by default (GNOME/Ubuntu: on) |

A short slide often falls inside that window and becomes a click.

### Fix

The touchpad IDC that `hook.sh` generates (`/data/system/devices/idc/Vendor_27c6_Product_01e0.idc`)
now also contains (matching Ubuntu/libinput defaults):

```
gestureProp.Tap_Move_Distance = 1.3
gestureProp.Tap_Timeout = 0.18
gestureProp.Tap_Drag_Enable = 1
```

i.e. libinput's `DEFAULT_TAP_MOVE_THRESHOLD` = 1.3 mm, `DEFAULT_TAP_TIMEOUT_PERIOD` = 180 ms and
GNOME's `tap-and-drag=true`.

Stricter: 0.8 / 0.12. To disable tap-to-click entirely add `gestureProp.Tap_Enable = 0`.

### A second bug: the IDC was never actually written

The stock `hook.sh` used init's `copy` command in post-fs-data to copy the IDC from `/postinstall` (vfat)
to `/data/system/devices/idc/`, but init refuses:

```
Command 'copy ...' failed: Could not read input file '...': Skipping insecure file
```

(vfat files are 0777, considered insecure) -> the directory stayed empty and InputReader logged
`No input device configuration file found for device 'GXTP7863:00 27C6:01E0 Touchpad'` -> all gesture
settings were the defaults (hence the inconsistent touchpad feel).

Now `gbos/touchpad-idc.sh` + the `gbos_touchpad_idc` service (root shell `cat` at post-fs-data) write the file.

### Verify

After boot `/data/system/devices/idc/Vendor_27c6_Product_01e0.idc` contains those three lines;
gliding no longer clicks, a quick tap still clicks.

## 12. Captive portal (network validation) — remove the "!" mark on the network icon

### Symptom

After connecting to the network gbOS86 says "Connected, but no internet" and the network icon / status bar shows an exclamation mark (`!`).

### Root cause

Android's captive portal / network validation probes Google by default:

```
http://connectivitycheck.gstatic.com/generate_204
https://www.google.com/generate_204
```

In China these are unreachable -> the probe fails -> ConnectivityService/NetworkMonitor marks the
network as "no internet access" -> the `!` mark.

### Fix

Use `settings` to point captive portal probing to a reachable domestic endpoint (Xiaomi MIUI):

```
captive_portal_http_url   = http://connect.rom.miui.com/generate_204
captive_portal_https_url  = https://connect.rom.miui.com/generate_204
captive_portal_fallback_url = http://connect.rom.miui.com/generate_204
captive_portal_other_fallback_urls = http://connect.rom.miui.com/generate_204
```

New script `gbos/captive-portal.sh` (boot service `gbos_captiveportal`, runs as root after boot_completed,
`oneshot`); it runs `settings put global ...` and writes the read-back values to `captive-portal.txt`
in the boot log directory. The gbos.rc service added to `hook.sh`:

```
service gbos_captiveportal /system/bin/sh /postinstall/gbos/captive-portal.sh
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
```

and `start gbos_captiveportal` in the `on property:sys.boot_completed=1` block.

To use another domestic endpoint (e.g. Huawei `http://connectivitycheck.platform.hicloud.com/generate_204`)
edit the two URLs in `captive-portal.sh`.

### Verify

- `captive-portal.txt` in the boot log dir shows `connect.rom.miui.com/generate_204`
- `settings get global captive_portal_http_url` returns that URL
- the `!` mark is gone after connecting

### Outside China

This step only makes sense behind the GFW (Google's validation URLs are unreachable there).
Outside China you do not need it.

- Running `sudo bash install.sh` interactively **asks once**: `改成国内验证地址？[Y/n]` —
  answer `n` to skip (keep Google defaults); Enter / `Y` switches to the domestic URL
- Or pass a flag explicitly (no prompt): `--no-captive-portal` skips; `--captive-portal` applies it
- Non-interactive runs (stdin is not a terminal, e.g. pipes/scripts) do not ask and default to `Y` (domestic)

```bash
sudo bash install.sh --no-captive-portal   # outside China
```

## 13. droidspaces kernel support

[droidspaces](https://github.com/ravindu644/Droidspaces-OSS) needs kernel options most Android kernels
leave out (namespaces / IPC / devtmpfs / network isolation). The stock gbOS kernel lacks many of them;
`kernel/BOOTX64.EFI` already enables them all.

**Required** (enabled in `build_kernel_ds.sh` via `-e`):

```
CONFIG_SYSVIPC  CONFIG_POSIX_MQUEUE  CONFIG_PID_NS  CONFIG_IPC_NS  CONFIG_DEVTMPFS  CONFIG_CGROUP_DEVICE
```

**Optional** (also enabled):

```
CONFIG_USER_NS  CONFIG_MACVLAN  CONFIG_IP6_NF_NAT  CONFIG_IP6_NF_TARGET_MASQUERADE
CONFIG_BRIDGE_NETFILTER  CONFIG_NF_TABLES  CONFIG_NETFILTER_XT_MATCH_ADDRTYPE
```

(`CONFIG_NAMESPACES` / `UTS_NS` / `NET_NS` / `SECCOMP` / `SECCOMP_FILTER` / `CGROUPS` / `MEMCG` / `CFS_BANDWIDTH` /
`CGROUP_PIDS` / `CPUSETS` / `OVERLAY_FS` / `TMPFS_POSIX_ACL` / `TMPFS_XATTR` / `VETH` / `BRIDGE` / `NF_CONNTRACK` /
`IP_NF_IPTABLES` / `NF_NAT` / `IP_NF_TARGET_MASQUERADE` etc. were already in the stock config.)

Build script: `kernel/build_kernel_ds.sh` (same as `build_kernel_min.sh` plus those `-e` options).

### Optional at install time

The kernel is a choice in `install.sh`:

- Interactive runs (`sudo bash install.sh`) ask **`安装支持 droidspaces 的内核？[Y/n]`**: Enter / Y -> `kernel/BOOTX64.EFI` (droidspaces); `n` -> `kernel/BOOTX64-nodroidspaces.EFI` (plain)
- Non-interactive runs default to the droidspaces kernel
- Or pass explicitly: `--droidspaces` / `--no-droidspaces` (no prompt); `--no-kernel` skips the kernel entirely

### Verify

After reboot run `droidspaces check` (or open the Droidspaces app) — required items should be green and
containers should start.

### ⚠️ Kernel config vs kernel modules (module_layout CRC)

Changing the kernel config (the options above) changes the CRC of the kernel's `module_layout` symbol
(droidspaces build `0xba345ab0`, plain build `0xd64c2ba2`). Companion `.ko` modules must be built with the
same config, otherwise loading fails with:

```
disagrees about version of symbol module_layout
```

The repo has a v4l2loopback module for each kernel:

| Kernel | Module |
|---|---|
| `kernel/BOOTX64.EFI` (droidspaces) | `gbos/kmod/v4l2loopback.ko` |
| `kernel/BOOTX64-nodroidspaces.EFI` (plain) | `gbos/kmod/v4l2loopback-nodroidspaces.ko` |

`install.sh` installs the right one as `GBOSSYS/gbos/kmod/v4l2loopback.ko` depending on the chosen kernel.
(If you swap kernels or change the kernel config yourself, rebuild the module tree in `gbos/modules` with
the same config too, or you get the same CRC mismatch.)

## 14. SukiSU-Nova (built-in root)

The built-in root solution is **SukiSU-Nova** (`github.com/SukiSU-Nova/SukiSU-Nova`, main branch):

- Hooks at runtime with kprobes/kretprobes + the `sys_enter` tracepoint (no kernel source patches); needs `CONFIG_KPROBES=y` and `CONFIG_EXT4_FS=y` (already set)
- Options used: `CONFIG_KSU=y`, `CONFIG_KSU_MANUAL_SU=y`, `CONFIG_KPM=y`, `CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y`
- Manager package: `com.sukisu.nova` (kernel matches the package name + signing hash); its ksud is `lib/x86_64/liblaapkjdiji.so` inside the manager APK
- Build: `kernel/apply_sukisu.sh` + `kernel/build_kernel_ds.sh`

On the stick (GBOSSYS/gbos/ksu/): `manager.apk` = SukiSU-Nova manager APK, `ksud` = Nova's ksud, `install.sh` has `PKG=com.sukisu.nova` (otherwise the boot-time script restores the old KernelSU manager and ksud).

Verify: after reboot `dmesg | grep -i -E 'ksu|sukisu'`, or open the SukiSU-Nova manager; `su -c id` returns `uid=0`.

## Changelog

### 2026-12-25 (2nd update)
- **SukiSU-Nova (root)**: the in-kernel root solution switched from tiann/KernelSU to SukiSU-Nova (`SukiSU-Nova/SukiSU-Nova`, main branch: kprobes + `sys_enter` tracepoint runtime hooks, no kernel source hooks)
  - Build: `kernel/apply_sukisu.sh` links `drivers/kernelsu` to SukiSU-Nova's `kernel/` (its `include/uapi` -> `../../uapi` symlink kept) and adds the in-tree `-DCONFIG_KSU_*` flags; `build_kernel_ds.sh` calls it
  - Config: `CONFIG_KSU=y`, `CONFIG_KSU_MANUAL_SU=y`, `CONFIG_KPM=y`, `CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y` (needs `KPROBES=y`, `EXT4_FS=y`, `KALLSYMS_ALL=y`, already in the config), KSU_VERSION 35198 (4202 commits + 30000 + 996)
  - Manager package name is **`com.sukisu.nova`**: `GBOSSYS/gbos/ksu/manager.apk` is the SukiSU-Nova manager, `gbos/ksu/ksud` is its bundled ksud (`lib/x86_64/liblaapkjdiji.so` from the APK), `gbos/ksu/install.sh` uses `PKG=com.sukisu.nova`, and `/data/adb/ksud` was replaced too (old KernelSU files kept as `*.kernelsu.bak`)
  - Rebuilt `kernel/BOOTX64.EFI` (droidspaces) and installed it to the ESP, synced `gbos/modules`; `v4l2loopback.ko` rebuilt identical (no change needed)
  - The plain kernel (`BOOTX64-nodroidspaces.EFI`) was not rebuilt with SukiSU-Nova yet (still old KernelSU)

### 2026-12-25
- **Adapt to the gbOS 2026-12-24 system update** (GBOSSYS moved from `nvme0n1p2` 8G to `nvme0n1p6` 12G; new `hook.sh` already includes upstream vold USB logic; new kernel config adds `ACCESSIBILITY` / `SPEAKUP` / IPU6 etc.)
- `install.sh`:
  - the new hook.sh has no literal `    start gbos_aidiag` line, so the old `start` insertion silently failed -> added a `boot_start_add` helper (tries `start gbos_ksu` etc.) and it also adds the previously-missed `start gbos_hdafix` / `gbos_cambridge` / `gbos_captiveportal`
  - step 5d now detects the upstream vold logic in the new hook.sh (`gbos_hide_boot_usb_from_vold`) and skips, instead of aborting the whole script on missing old text (which left the kernel step unexecuted -> droidspaces reported unsupported)
- Rebuilt `kernel/BOOTX64.EFI` from the new config (stock new config + `SND_HDA_HWDEP`/`SND_HDA_RECONFIG` + `dsp_driver=1` + droidspaces options); `kernel/shipped_cmdline.txt` updated to the new cmdline (`loglevel=4`, `speakup.synth=soft` + `snd_intel_dspcfg.dsp_driver=1`); `gbos/modules` tree synced (450 .ko); `gbos/kmod/v4l2loopback.ko` rebuilt for the new kernel
- Also rebuilt the plain kernel `kernel/BOOTX64-nodroidspaces.EFI` and its `gbos/kmod/v4l2loopback-nodroidspaces.ko` from the new config (module_layout CRC 0xd64c2ba2, matching the updated gbOS stock module tree)

### 2026-12-22
- **Camera**: after the droidspaces kernel (config change -> `module_layout` CRC changed) the old `v4l2loopback.ko`
  failed to load (`disagrees about version of symbol module_layout`) -> camera bridge dead, camera unusable;
  rebuilt `gbos/kmod/v4l2loopback.ko` for the droidspaces kernel and added `gbos/kmod/v4l2loopback-nodroidspaces.ko`
  for the plain kernel
- `install.sh`: the kernel-variant prompt now comes earlier and installs the matching `v4l2loopback.ko`

### 2026-12-21 (3rd update)
- `install.sh` / kernel: the droidspaces-enabled kernel is now a choice — interactive prompt `安装支持 droidspaces 的内核？[Y/n]`, or `--droidspaces` / `--no-droidspaces`; added the plain kernel `kernel/BOOTX64-nodroidspaces.EFI` (no droidspaces options); replacement decided by sha256 comparison

### 2026-12-21 (2nd update)
- **Touchpad (key fix)**: the gbos.rc used init's `copy` to copy the touchpad IDC from vfat, which init
  refused (`Skipping insecure file`) -> the IDC was never applied (gesture settings stayed at defaults).
  Added `gbos/touchpad-idc.sh` + the `gbos_touchpad_idc` service (root shell writes `/data/system/devices/idc` at post-fs-data)
- `install.sh`: new step 5g (touchpad IDC writer)

### 2026-12-21 (1st update)
- Touchpad: tap-to-click thresholds aligned with Ubuntu libinput (`Tap_Move_Distance=1.3`, `Tap_Timeout=0.18`, `Tap_Drag_Enable=1`)
- Captive portal: validation URLs switched to Xiaomi MIUI `generate_204`; `install.sh` asks Y/n and supports `--no-captive-portal` / `--captive-portal`
- Kernel: droidspaces options enabled (SYSVIPC, POSIX_MQUEUE, PID_NS, IPC_NS, DEVTMPFS, CGROUP_DEVICE, USER_NS, MACVLAN,
  IP6_NF_NAT, IP6_NF_TARGET_MASQUERADE, BRIDGE_NETFILTER, NF_TABLES, NETFILTER_XT_MATCH_ADDRTYPE); `kernel/BOOTX64.EFI`
  updated; added `kernel/build_kernel_ds.sh`
- USB storage: vold's USB rule kept on NVMe installs (unconditionally removed before -> Android saw no USB drives), `install.sh` step 5d
- `install.sh`: new steps 5e (touchpad), 5f (captive portal); numbered fix subheadings in README

### 2026-12-20
- Camera: v4l2loopback + fake UVC 0408:4052 bridge, lazy `v4l2copy` (camera LED off when idle), VcEffects/AutoFraming
  removed from `effect_config_usb.json`; `install.sh` step 5c
- English documentation `README.en.md` extended (sections 9-11)

### 2026-12-19
- Sound: minimal-change kernel rebuild (`CONFIG_SND_HDA_HWDEP=y`, `CONFIG_SND_HDA_RECONFIG=y`, cmdline `snd_intel_dspcfg.dsp_driver=1`), `gbos/audio-fix.sh`
- Persistent storage: `FROM=nvme` in `hook.sh` puts `/data` on the `GBOS_DATA` partition
- Added `install.sh`, `ABOUT.md`, prebuilt `kernel/BOOTX64.EFI`
