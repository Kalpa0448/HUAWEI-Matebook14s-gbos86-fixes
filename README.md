# HUAWEI MateBook 14s (HKF-WXX) — gbOS86 修复补丁

给 HUAWEI MateBook 14s（HKF-WXX / M1010，Conexant HDA codec `0x14f11f87`）在 **gbOS86**
（Googlebook OS，Android 17 x86_64，内核 `6.18.21-gbos-whl`）的修复补丁：

### 1. 声音
恢复扬声器输出（内核 + codec verb 脚本，见第 1–7 节）

### 2. 存储持久化
`/data` 从内存（tmpfs）改到硬盘的 `GBOS_DATA` 分区，重启不丢数据（见第 8 节）

### 3. 相机
让内置 USB 摄像头在相机 App 里能出画面（v4l2loopback 假 UVC 桥接，见第 9 节）

### 4. USB 外接存储
让 Android 能看到 U 盘/移动硬盘（NVMe 安装时保留 vold 的 USB 规则，见第 10 节）

### 5. 触摸板
修正 tap-to-click 阈值（对齐 Ubuntu libinput：1.3 mm / 0.18 s，并开启 tap-and-drag），滑动不再误触点击（见第 11 节）

### 6. Captive portal（网络验证）
网络验证地址从 Google 默认（`connectivitycheck.gstatic.com`，国内被墙）改成国内可访问的（小米 MIUI `generate_204`），去掉网络图标/状态栏的感叹号（见第 12 节）

### 7. droidspaces 内核支持
内核打开 droidspaces 所需的命名空间 / IPC / devtmpfs / 网络隔离选项，可直接用 droidspaces 跑容器（见第 13 节）

修复后：开机自动生效，无需手动运行任何脚本。

🌐 **English documentation: [README.en.md](README.en.md)**

---

## 🚀 一键安装（推荐）

不熟悉命令行的话先看 [ABOUT.md](ABOUT.md)（大白话说明）。

用 Ubuntu（或任何能读写硬盘的 Linux）开机，下载本仓库解压后：

```bash
cd  HUAWEI-Matebook14s-gbos86-fixes   # 换名字的话就是解压出来的那个文件夹
sudo bash install.sh
```

脚本会自动：
1. 找到 GBOSSYS 分区和 EFI 分区
2. 备份原来的 `hook.sh` 和 `BOOTX64.EFI` 到 `~/gbos-audio-backup-<日期>/`
3. 安装 `gbos/audio-fix.sh` + `hda-verb-static`，给 `hook.sh` 加上开机服务 `gbos_hdafix`
4. 补上 `FROM=nvme`（`/data` 持久化到硬盘，见第 8 节）
5. 相机桥接：装 `gbos/cam-bridge.sh`、`gbos/cam/*`、`gbos/kmod/v4l2loopback.ko`，给 `hook.sh` 加 `gbos_cambridge` 服务（见第 9 节）
6. USB 外接存储：改 `hook.sh` 里的 vold USB 规则判断，只对 USB 启动盘删规则（NVMe 安装保留 → 外接 USB 存储可用，见第 10 节）
7. 触摸板：给 `hook.sh` 的触摸板 IDC 加 tap 调参（对齐 Ubuntu libinput），并装 `gbos/touchpad-idc.sh` + `gbos_touchpad_idc` 服务（见第 11 节）
8. Captive portal：装 `gbos/captive-portal.sh` + `gbos_captiveportal` 服务（会询问 Y/n，国外用户可选 n 或加 `--no-captive-portal`，见第 12 节）
9. 换上内核：默认 `kernel/BOOTX64.EFI`（含 `snd_intel_dspcfg.dsp_driver=1`、HDA HWDEP、droidspaces 选项；交互时会问 `安装支持 droidspaces 的内核？[Y/n]`，选 n 则用不含 droidspaces 选项的 `kernel/BOOTX64-nodroidspaces.EFI`）

> ⚠️ **gbOS86 系统更新（Update）之后**：更新会覆盖 `hook.sh` 和 `BOOTX64.EFI`，
> 更新完请**再运行一次** `sudo bash install.sh` —— 它会同时恢复声音修复、`/data` 持久化（`FROM=nvme`）、相机桥接和 USB 外接存储。

参数：`--force`（机型不匹配也继续）、`--no-kernel`（只装 codec 修复，不换内核）、`--no-captive-portal`（跳过 captive portal 改动，保留 Google 默认网络验证地址——**国外用户请加这个**）、`--captive-portal` / `--droidspaces` / `--no-droidspaces`（不询问，直接选定该选项）。

下面第 4 节是手动安装步骤，供想了解细节的人参考。

---

## 1. 现象

- gbOS86 播放音乐时：HAL 正常打开 PCM（`hw:0,0` 48 kHz 立体声）、日志有 `Apply path: Speaker`、
  数据在送，但**没有任何声音**。
- `codec#0` 里 `Speaker Playback Volume` / `Headphone Playback Volume` 的 `Amp-Out vals`
  始终是 `[0x00 0x00]`（音量 0），手动用 kcontrol / mixer_paths 改也没用。
- kprobe：`snd_hda_mixer_amp_volume_put` → `snd_hdac_regmap_update_raw(mask=0x7f, val=0x27)`
  返回 0（regmap 缓存判"无变化"→ 根本不发 HDA verb）→ **内核 regmap 缓存与硬件不同步**。

## 2. 根因（三个叠加）

### 2.1 HDA regmap 缓存不同步
kcontrol（`Speaker Playback Volume`）的写入被 regmap 缓存吃掉，硬件 amp 寄存器一直是 0。
播放时 HAL 还会把它再清 0。

### 2.2 华为 MateBook 14s 的 codec 怪癖
参考：[Smoren/huawei-ubuntu-sound-fix](https://github.com/Smoren/huawei-ubuntu-sound-fix)、
[thesofproject/linux#3350](https://github.com/thesofproject/linux/issues/3350)。
这颗 codec 的节点：

| NID | 用途 |
|---|---|
| 0x01 | Audio Function Group（GPIO 在它上面）|
| 0x10 | Headphone DAC |
| 0x11 | Speaker DAC |
| 0x16 | Headphone Jack（Pin）|
| 0x17 | Internal Speaker（Pin）|

怪癖：
- **0x17 内建扬声器忽略自己的 Connection Select**，实际用 **0x16** 耳机口的选择值；
- **0x16 耳机口由 AFG 0x01 的 GPIO 控制**（mask / direction / data 三个 verb 都要设）；
- **0x17 要显式打开 EAPD**（verb 0x70C）。

### 2.3 驱动选择：SOF 不行，legacy HDA 行
gbOS86 默认加载 SOF 驱动（`sofhdadsp`，`snd_soc_skl_hda_dsp`）。
换成 legacy `snd_hda_intel`（cmdline 加 `snd_intel_dspcfg.dsp_driver=1`）后，
`/proc/asound/cards` 变成 `0 [PCH ]: HDA-Intel - HDA Intel PCH`，
gbOS 的 `gbos-hda-pch` 音频配置生效，声音恢复。
（这也和 gbos-x86 仓库 `kernel/configure_whl.py` 注释里写的
"legacy HDA ... needs snd_intel_dspcfg.dsp_driver=1 on the cmdline (isa_emu_patch/debug_cmdline.txt)" 一致。）

## 3. 方案组成

### A. 内核（gbos-x86 仓库改动）

在 `linuxkid473/gbos-x86` 的 `kernel/` 目录下：

1. `build_kernel_min.sh` —— 基于 `build_kernel.sh` 的**最小改动**构建脚本：
   - 不再调用 `configure_whl.py --generic`（`--generic` 是给"通用笔记本"的配置，会多开 90+ 个模块，
     实测会卡死在 Android init 第 25 秒：`vdc call failed with error code: 25` 之后再无日志）
   - 直接用**原版内核配置**（从 `BOOTX64.EFI.old` 提取的 `shipped.config`）作为基配置
   - 只加两项 config：`CONFIG_SND_HDA_HWDEP=y`、`CONFIG_SND_HDA_RECONFIG=y`
   - cmdline 用 `shipped_cmdline.txt`（原版 cmdline + 末尾 `snd_intel_dspcfg.dsp_driver=1`）

2. `shipped_cmdline.txt` —— 原版 cmdline + `snd_intel_dspcfg.dsp_driver=1`

构建命令（示例）：

```bash
cd gbos-x86/kernel
sudo env CLANG_DIR=/build/inputs/clang-r584948b sh build_kernel_min.sh /path/to/shipped.config 12
```

构建产物：
- `usb/out/BOOTX64.EFI` → 拷贝到 ESP 的 `/boot/efi/EFI/gbos86/BOOTX64.EFI`
- `usb/modules/...` → 同步到 GBOSSYS 的 `gbos/modules/...`
- `usb/kmod/...` → 同步到 GBOSSYS 的 `gbos/kmod/`

### B. codec verb 修复脚本（开机常驻）

`gbos/audio-fix.sh` → 放到 `GBOSSYS/gbos/audio-fix.sh`

它做的事：
1. 等 `/dev/snd/hwC0D0` 出现（最多 120 s）
2. 一次性设置：
   ```
   hda-verb /dev/snd/hwC0D0 0x1  0x716 0x2   # SET_GPIO_MASK      (GPIO1 使能)
   hda-verb /dev/snd/hwC0D0 0x1  0x717 0x2   # SET_GPIO_DIRECTION (GPIO1 输出)
   hda-verb /dev/snd/hwC0D0 0x1  0x715 0x2   # SET_GPIO_DATA      (GPIO1 = 1)
   hda-verb /dev/snd/hwC0D0 0x16 0x701 0x1   # SET_CONNECT_SEL    (0x16 → index 1 = 0x11 Speaker DAC)
   hda-verb /dev/snd/hwC0D0 0x17 0x70c 0x2   # SET_EAPD_BTLENABLE (0x17 EAPD 开)
   ```
3. 然后**每秒**把两个 DAC 的 amp 顶回 `0xb04a`（74，最大）——绕过 regmap 缓存、抵消 HAL 的清零：
   ```
   hda-verb /dev/snd/hwC0D0 0x11 0x300 0xb04a
   hda-verb /dev/snd/hwC0D0 0x10 0x300 0xb04a
   ```
   `0x300` = SET_AMP_GAIN_MUTE；`0xb04a` = OUT(0x8000) | 左右声道(0x3000) | 增益 0x4a。

配套二进制：`gbos/hda-verb-static`（x86_64 静态编译的 hda-verb，870 KB）→ 放 `GBOSSYS/gbos/hda-verb-static`。
脚本会把它拷到 `/data/local/tmp/hda-verb` 并 chmod 755 后使用。
（`/dev/snd/hwC0D0` 是 `CONFIG_SND_HDA_HWDEP=y` 提供的 hwdep 设备；hwdep 的 verb 读写走
`snd_hda_codec_read` → `snd_hdac_exec_verb`，**不经过 regmap 缓存**，所以读数/写入都是硬件真值。）

### C. 开机自启（hook.sh → gbos.rc）

`gbos/hook.sh.patch` —— 给 `GBOSSYS/gbos/hook.sh` 打的一个小补丁：

1. 在 `gbos.rc` heredoc 里新增 init 服务：
   ```
   service gbos_hdafix /system/bin/sh /postinstall/gbos/audio-fix.sh
       user root
       group root audio
       seclabel u:r:shell:s0
   ```
2. 在 `on property:sys.boot_completed=1` 块里加一行 `start gbos_hdafix`

`hook.sh` 是 stage0 在 `switch_root` 前 source 的脚本，它生成的 `gbos.rc` 会被 overlay 到
Android 的 `/system/etc/init`。

## 4. 安装步骤

假设 GBOSSYS 挂在 `/run/media/$USER/GBOSSYS`（或 gbOS 里的 `/postinstall`）：

```bash
# 1) 内核：替换 ESP 里的 BOOTX64.EFI（先备份原来的）
sudo cp /boot/efi/EFI/gbos86/BOOTX64.EFI  ~/BOOTX64.EFI.old
sudo cp BOOTX64.EFI                        /boot/efi/EFI/gbos86/BOOTX64.EFI
# 新内核自带的 modules 也要同步到 GBOSSYS/gbos/modules/6.18.21-gbos-whl/
rsync -a --delete usb/modules/lib/modules/6.18.21-gbos-whl/  $GBOSSYS/gbos/modules/lib/modules/6.18.21-gbos-whl/
rsync -a usb/kmod/  $GBOSSYS/gbos/kmod/

# 2) codec 修复脚本 + hda-verb
cp gbos/audio-fix.sh     $GBOSSYS/gbos/
cp gbos/hda-verb-static  $GBOSSYS/gbos/
chmod 755 $GBOSSYS/gbos/audio-fix.sh

# 3) hook.sh 补丁
cp $GBOSSYS/gbos/hook.sh $GBOSSYS/gbos/hook.sh.bak
patch -d $GBOSSYS/gbos -p1 < gbos/hook.sh.patch
# （或者手动在 gbos.rc 里加 service 和 start 行，见上）

sync
```

`hook.sh` 打补丁前请先用 `git diff` 或对比确认上下文一致（第 ~300 行、~342 行）。

## 5. 验证

1. 重启 → GRUB 选 `gbOS86 (Googlebook OS)`
2. 进系统直接放歌 → 应有声音（boot_completed 后几秒内服务生效）
3. 确认：
   - `/proc/asound/cards` → `0 [PCH ]: HDA-Intel - HDA Intel PCH`（不再是 `sofhdadsp`）
   - `ps -ef | grep audio-fix` → 有 `sh /postinstall/gbos/audio-fix.sh`
   - `cat /proc/asound/card0/codec#0 | grep -A1 "Amp-Out vals"` 的 0x10/0x11 应为 `[0x4a 0x4a]`
   - hda-verb 读：`hda-verb /dev/snd/hwC0D0 0x1 0xf15 0` → `0x2`（GPIO data）
     `hda-verb /dev/snd/hwC0D0 0x16 0xf01 0` → `0x1`（connect sel）
     `hda-verb /dev/snd/hwC0D0 0x17 0xf0c 0` → `0x2`（EAPD）

## 6. 回滚

| 项 | 回滚 |
|---|---|
| 内核 | 用备份的 `BOOTX64.EFI.old` 覆盖 `/boot/efi/EFI/gbos86/BOOTX64.EFI` |
| hook.sh | 用 `hook.sh.bak` 覆盖回去（去掉 gbos_hdafix 服务）|
| audio-fix.sh | 删掉 `GBOSSYS/gbos/audio-fix.sh`（服务会自行退出）|

## 7. 排查过程中的坑（避免重踩）

1. **别用 `configure_whl.py --generic` 重编**：它多开 90+ 个模块
   （AMD 音频、SPEAKUP、摄像头、Surface 等）并改了 cmdline（`loglevel=4`、加 `speakup.synth=soft`），
   在这台机器上会卡死在 Android init 约 25 s（`vdc call failed with error code: 25` 后无日志）。
   用"原版 config + 仅 HWDEP/RECONFIG"的最小改动即可（config 差异 5 行）。
2. **`hda-verb` 的 verb 编号**：GET_CONNECT_SEL 是 `0xf01`（`0xf02` 是 GET_CONNECT_LIST，
   返回 0x1110 这种 bitmap）；其它用到：`0xf07` GET_PIN_WIDGET_CONTROL、
   `0xf0c` GET_EAPD_BTLENABLE、`0xf15` GET_GPIO_DATA、`0xf16` GET_GPIO_MASK、`0xf17` GET_GPIO_DIRECTION。
3. **GPIO 需要三个 verb**：只写 `0x715`（data）没用，必须先把 `0x716`（mask）和 `0x717`（direction）设好，
   否则 dump 里 `IO[1]: enable=0`，写入被忽略。
4. **HAL 会清零 amp**：手动 venv 写完 0x4a 后，一开始播放 HAL 就又把它写成 0
   （`Amp-Out vals` 从 0x4a 变 0x00），所以需要**常驻循环**重写（audio-fix.sh 每秒一次）。
5. **`hda-verb` 必须走 hwdep**（`/dev/snd/hwC0D0`）而不是 kcontrol：kcontrol 经 regmap 缓存，
   写入会被吃掉；hwdep → `snd_hda_codec_read` → `snd_hdac_exec_verb`，绕过缓存。
6. 测试脚本输出重定向到文件时，终端会"看起来没反应"——用 `mkfifo+tee` 同时打到屏幕。
7. `snd_intel_dspcfg.dsp_driver=1` 需要写进 **内核 CONFIG_CMDLINE**（gbOS 的 cmdline 是编进内核的，
   不是 GRUB 传的）。

## 8. 存储持久化：`/data` 放硬盘（`FROM=nvme`）

### 现象

gbOS86 **默认把 `/data` 放在内存（tmpfs）里**：每次重启后所有应用数据、设置、下载的东西全部消失，
而且内存被占掉几 GB。stage0 日志里能看到：

```
gbos-stage0: data/metadata: tmpfs (not persistent)
```

### 原理

`GBOSSYS/gbos/hook.sh` 是 stage0 在 `switch_root` 前 source 的脚本，里面可以设变量 `FROM`。
stage0 根据 `FROM` 决定 `/data` 和 `metadata` 用哪个块设备：

- `FROM` 不设 → tmpfs（内存）
- `FROM=nvme` → 按标签找 **`GBOS_DATA`** 分区（ext4）当 `/data`，
  `GBOSSYS/gbos/metadata.img` 挂到 `/dev/loop8` 当 metadata

成功时会看到：

```
gbos-stage0: data partition: /dev/nvme0n1p3 (found by label)
gbos-stage0: metadata: ext4 /dev/loop8
gbos-stage0: data: ext4 /dev/nvme0n1p3 (430.9G free)
```

### 需要的前置条件

硬盘上要有一个 **ext4** 分区，标签为 **`GBOS_DATA`**（本机是 `/dev/nvme0n1p3`，456 GB）。
没有的话可以用 GParted / `parted` + `mkfs.ext4 -L GBOS_DATA` 从空闲空间建一个。
（**注意：格式化会清空那个分区原来的内容，先确认分区是空/不重要的。**）

```bash
sudo mkfs.ext4 -L GBOS_DATA /dev/nvme0n1p3   # 举例，先确认设备名！
```

### 手动加（install.sh 会自动做）

在 `GBOSSYS/gbos/hook.sh` 里、`# Library patches` 那行注释**之前**插入：

```sh
# --- 让 stage0 用 NVMe 上的持久化 data（GBOS_DATA）+ metadata.img ---
# stage0 通过变量 FROM 判断要不要挂持久化分区（FROM=nvme），否则它用 tmpfs。
if [ -f "$G/metadata.img" ]; then
  [ -e /dev/loop8 ] || mknod -m 600 /dev/loop8 b 7 8 2>/dev/null
  losetup /dev/loop8 "$G/metadata.img" 2>/dev/null && log "hook: metadata.img attached on /dev/loop8"
fi
FROM=nvme
log "hook: FROM=nvme (persistent /data on GBOS_DATA)"
```

（`$G` 是 stage0 已经设好的变量 = `/gbos/gbos`；`log` 也是 stage0 提供的函数。）

### ⚠️ 和声音修复一样：gbOS 更新会覆盖

gbOS86 更新会把 `hook.sh` 换回原版（`FROM=nvme` 也会丢）。
更新后重新运行 `sudo bash install.sh` 即可同时恢复声音 + 存储持久化。

### 验证

重启进 gbOS 后看 `/postinstall/gbos/logs/boot-N/stage0-dmesg.txt`：

```bash
grep -E "data:|metadata:|FROM=nvme" /postinstall/gbos/logs/boot-N/stage0-dmesg.txt
# 应看到：
# gbos-stage0: metadata: ext4 /dev/loop8
# gbos-stage0: data: ext4 /dev/nvme0n1p3 (430.9G free)
```

或直接看 `/data` 会不会重启后保留文件。

## 9. 相机（内置 USB UVC 摄像头）

### 现象

gbOS86 里相机 App（Open Camera 等）打不开相机：

```
E Camera2-Parameters: generated preview size list is empty!!
E Camera2Client: initializeImpl: Camera 0: unable to build defaults: Invalid argument (-22)
E CameraService: connectHelper: Could not initialize client from HAL.
```

HAL 日志则有：

```
camera_hal_usb: camera_characteristics.rs:350: no available format on 30c9/0041/0005
camera_hal_usb: provider.rs:169: failed to get CameraCharacteristics (failed to init metadata)
```

Ubuntu 里相机完全正常（内核 `uvcvideo` 认到 `/dev/video0..3`）。

### 根因（几层叠在一起）

1. 这台机器的相机是 **USB UVC 摄像头**（LuxVision `30c9:0041`，USB Camera + IR Camera），
   内核 uvcvideo 驱动正常。
2. gbOS 的 Google USB camera HAL（Rust `hal_usb`，`android.hardware.camera.provider-usb-service.android-desktop`）
   能读到 UVC 描述符/格式（YUYV + MJPG，1280x720@10 … 848x480@15 … 640x480@30），
   但 `getCameraCharacteristics` 时报 `no available format` → `failed to init metadata`
   → 注册出来的相机元数据不完整，打不开。
3. 相机 App 如果用 **Camera1 (legacy) API**：摄像头服务 api1 的 `Parameters` 还会按
   `ANDROID_SCALER_AVAILABLE_MIN_FRAME_DURATIONS` 过滤预览尺寸（要求最小帧时长 ≤ 1e9/29.97 ≈ 33.37 ms），
   过不了就会 `generated preview size list is empty`。**改用 Camera2 API 即可**（Open Camera：
   设置 → Camera API → Camera2 API）。
4. 视频聊天特效管道 **VcEffects**（MediaPipe）在会话建立时要创建 EGL GLES3 上下文，本机建不起来
   （`EGL_BAD_CONTEXT` → `FAILED TO INITIALIZE`）→ 会话马上被关。把 `effect_config_usb.json` 里的
   VcEffects/AutoFraming 去掉即可（只留 `common_post_process.json` 的 Include）。

### 解决：v4l2loopback 假 UVC 桥接

仿照 gbos-x86 给 Latitude 7320 做的办法：

1. `insmod v4l2loopback.ko`（`/dev/video64`，640x480，`exclusive_caps=1`）
2. 造一个假 USB 树并把它做成 **`/sys/class/video4linux` 目录**（不是只 bind 节点）：
   ```
   /data/local/tmp/camfake2/
   ├── class/video64 → usb_dev/intf/video4linux/video64
   └── usb_dev/
       ├── descriptors              # 640x480 YUYV 的 UVC 描述符 (fake_uvc_desc-640x480.bin)
       └── intf/
           ├── uevent               # DRIVER=uvcvideo, PRODUCT=408/4052/100 ...
           └── video4linux/video64/  # name/index/dev + device→intf
   ```
   - HAL 枚举时会读 `/sys/class/video4linux/<node>/../../../descriptors` 和 `<node>/device/uevent`，
     所以 `video64` 要是指向真实目录的**符号链接**（向上三级 == `usb_dev/`）
   - 假身份用 `0408:4052`（Quanta YHVA-5，在 HAL 的 `/vendor/etc/camera/internal_usb_camera_info.txtpb`
     里 → 被当作前置摄像头，facing FRONT，LIMITED）
3. `cam/v4l2copy` 把 `/dev/video0` 的 640x480 YUYV 帧喂给 `/dev/video64`
   - **懒加载**：用 v4l2loopback 的只读控制 `readers_active`（`(V4L2_CID_USER_BASE | 0xf000) + 4`）
     判断有没有 App 在读 `/dev/video64`；没人看就 `STREAMOFF` + 关 `/dev/video0`
     （**相机指示灯灭**），有 App 打开再自动开始。默认空闲 2 秒停。
4. bind-mount `effect_config_usb.json`（去掉 VcEffects/AutoFraming）到 `/vendor/etc/camera/effect_config_usb.json`
5. 重启 `vendor.camera.provider-usb` 和 `cameraserver` 让 HAL 重新枚举

### ⚠️ 关键坑：mount namespace

**在 gbOS 终端里 `mount` 只对终端自己可见**（Android 的 shell 与 init 启动的服务在不同 mount namespace）。
所以这些 mount 必须由 **init namespace 里运行的服务** 做：

- `gbos.rc` 里加 `service gbos_cambridge /system/bin/sh /postinstall/gbos/cam-bridge.sh`
  （`user root`，`group root audio camera usb`，`seclabel u:r:shell:s0`）
- 在 `on property:sys.boot_completed=1` 里 `start gbos_cambridge`
- 脚本在 init namespace 里 insmod / mount / 重启 HAL → provider 才看得到

（也可以用 `run.sh` 反向通道：gbos_sync 服务也是 init namespace 的——调试时用过。）

### 文件

| 仓库文件 | 放到 GBOSSYS |
|---|---|
| `gbos/cam-bridge.sh` | `gbos/cam-bridge.sh` |
| `gbos/cam/v4l2copy`（源码 `v4l2copy.c`）| `gbos/cam/v4l2copy` |
| `gbos/cam/fake_uvc_desc-640x480.bin` | `gbos/cam/` |
| `gbos/cam/effect_config_usb.json` | `gbos/cam/` |
| `gbos/kmod/v4l2loopback.ko` | `gbos/kmod/` |

`install.sh` 会自动装好这些文件并给 `hook.sh` 加 `gbos_cambridge` 服务。

### 使用

- 相机 App 要开 **Camera2 API**（Open Camera：设置 → Camera API → Camera2 API）
- 开机时指示灯不亮；打开相机时亮，退出相机后几秒灭

### 验证

- `dumpsys media.camera` → 1 个相机（`device@1.0/usb/0`，facing FRONT，hardware level LIMITED）
- logcat 里 `camera_hal_usb` 有 `adding UVCDevice { id: 0, vendor_id: "0408", product_id: "4052", ... facing: "front" ... }`
- `/data/local/tmp/v4l2copy.log`：`src streaming on` / `src stopped (idle)`

## 10. USB 外接存储（U 盘 / 移动硬盘）

### 现象

gbOS86 里插 U 盘/移动硬盘没反应：文件管理器、通知里都看不到外接存储。

### 根因

原版 `hook.sh` 里有一段**无条件生效**的 U 盘启动保护：

```sh
# Keep vold off USB disks: its voldmanaged=usb rule picks up this stick ...
F=/new/vendor/etc/fstab.android-desktop
grep -v 'voldmanaged=usb' $F > /tmp/fstab.android-desktop \
  && mount --bind /tmp/fstab.android-desktop $F && log "hook: vold USB rule removed from fstab"
```

它把 Android vold 的 USB 规则（`/devices/*/usb* auto auto defaults voldmanaged=usb:auto`）
从 `/vendor/etc/fstab.android-desktop` 里删掉了：

- **U 盘启动**时这是必要的：不然 vold 的 `fsck_msdos` 会在 stage0 还挂着 FAT 的时候去“修”它
- 但 gbOS 装在**内置 NVMe** 上时也被删了规则 → Android 的 vold 永远看不到 USB 存储
  （stage0 日志确认：`hook: vold USB rule removed from fstab`）
- 内核驱动没问题：`CONFIG_USB_STORAGE=y`、`CONFIG_USB_UAS=y`、VFAT/exFAT 都有

### 修复

把 hook.sh 的这段改成按启动盘所在总线判断（移植自新版 gbos-x86 hook.sh）：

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

- **U 盘启动**（`STICK` 非空，或 `DEV` 的 sysfs 路径含 `/usb`）→ 仍然删规则（原保护不变）
- **NVMe / 内置盘启动** → 保留规则 → vold 把外接 USB 存储挂成 public volume，文件管理器可见

`STICK` / `DEV` 是 `stage0_init.sh` 里设置、`hook.sh` 被同一 shell source 时能读到的变量。

### 验证

- stage0 日志：`hook: vold USB rule kept (boot disk is internal: external USB storage enabled)`
- 插 U 盘后 logcat 里 vold 有挂载动作；文件管理器能看到 U 盘

### ⚠️ 文件系统

内核没有开 `CONFIG_NTFS3_FS` → **NTFS 格式的盘挂载不了**，请用 **FAT32 / exFAT**。

## 11. 触摸板（tap-to-click 阈值）

### 现象

在触摸板上滑一下（移动光标），有时会被识别成点击（左键）。Ubuntu 上没这个问题。

### 根因

触摸板是 Goodix GXTP7863（`27C6:01E0`，I2C HID），Android 用 `libchrome-gestures` 手势引擎处理。
它的 tap-to-click 默认值：

| 属性 | 默认 | 说明 |
|---|---|---|
| `Tap Move Distance` | 2.0 mm | 按下到抬手之间位移 ≤ 2 mm 就当 tap → 点击 |
| `Tap Timeout` | 0.2 s | 接触时间 ≤ 0.2 s 就当 tap |
| `Tap Drag Enable` | false | tap-and-drag 默认关（GNOME/Ubuntu 是开） |

滑一下的位移/时间正好落在窗口里时，就被识别成点击。

### 修复

`hook.sh` 生成的触摸板 IDC（`/data/system/devices/idc/Vendor_27c6_Product_01e0.idc`）里加上（对齐 Ubuntu/libinput 默认值）：

```
gestureProp.Tap_Move_Distance = 1.3
gestureProp.Tap_Timeout = 0.18
gestureProp.Tap_Drag_Enable = 1
```

对应 libinput 的 `DEFAULT_TAP_MOVE_THRESHOLD` = 1.3 mm、`DEFAULT_TAP_TIMEOUT_PERIOD` = 180 ms，
以及 GNOME 的 `tap-and-drag=true`。

想更严可改成 0.8 / 0.12；想完全关掉 tap-to-click 可加 `gestureProp.Tap_Enable = 0`。

### ⚠️ 另一个坑：IDC 其实一直没写进去

原版 `hook.sh` 在 gbos.rc 的 post-fs-data 里用 init 的 `copy` 命令把 IDC 从 `/postinstall`（vfat）复制到
`/data/system/devices/idc/`，但 init 会拒绝：

```
Command 'copy ...' failed: Could not read input file '...': Skipping insecure file
```

（vfat 文件权限是 0777，被 init 判为 insecure）→ `/data/system/devices/idc/` 一直是空的，
InputReader 日志里 `No input device configuration file found for device 'GXTP7863:00 27C6:01E0 Touchpad'`
→ 手势参数全是默认值（所以触摸板“一会儿正常一会儿不正常”）。

现在改为 `gbos/touchpad-idc.sh` + `gbos_touchpad_idc` 服务（post-fs-data 时 root shell 直接 `cat` 写入该文件）。

### 验证

开机后 `/data/system/devices/idc/Vendor_27c6_Product_01e0.idc` 里有上面三行；滑动不再误触，轻点仍能点击。

## 12. Captive portal（网络验证）——去掉网络图标上的感叹号

### 现象

gbOS86 联网后系统提示“已连接，但无法访问互联网”，网络图标/状态栏出现感叹号（`!`）。

### 根因

Android 的 captive portal / 网络验证默认请求 Google 的探测地址：

```
http://connectivitycheck.gstatic.com/generate_204
https://www.google.com/generate_204
```

在国内这些地址访问不了 → 探测失败 → ConnectivityService/NetworkMonitor 认为网络“无互联网访问” → 打上 `!` 标记。

### 修复

用 `settings` 把 captive portal 的地址改成国内可访问的小米 MIUI 探测地址：

```
captive_portal_http_url   = http://connect.rom.miui.com/generate_204
captive_portal_https_url  = https://connect.rom.miui.com/generate_204
captive_portal_fallback_url = http://connect.rom.miui.com/generate_204
captive_portal_other_fallback_urls = http://connect.rom.miui.com/generate_204
```

新增脚本 `gbos/captive-portal.sh`（开机 `gbos_captiveportal` 服务，boot_completed 后以 root 运行，`oneshot`），
它会 `settings put global ...` 并在日志目录写 `captive-portal.txt` 记录读回值。
`hook.sh` 里加的 gbos.rc 服务：

```
service gbos_captiveportal /system/bin/sh /postinstall/gbos/captive-portal.sh
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
```

并在 `on property:sys.boot_completed=1` 里 `start gbos_captiveportal`。

想换别的国内探测地址（如华为 `http://connectivitycheck.platform.hicloud.com/generate_204`）改 `captive-portal.sh` 里那两行即可。

### 验证

- 看 boot 日志目录的 `captive-portal.txt`，`http_url` 等应为 `connect.rom.miui.com/generate_204`
- `settings get global captive_portal_http_url` 返回上面的值
- 联网后图标不再有感叹号

### 国外用户

这一步只对中国大陆网络环境有意义（Google 的验证地址在国内被墙）。在国外使用时不需要改。

- 直接运行 `sudo bash install.sh` 时（交互终端）会**询问一次**：
  `改成国内验证地址？[Y/n]` —— 选 `n` 就跳过（保留 Google 默认）；直接回车 / 选 `Y` 则改成国内地址
- 也可以显式传参（不询问）：`--no-captive-portal` 跳过；`--captive-portal` 直接改
- 非交互运行（stdin 不是终端，比如管道/脚本里）不会询问，默认按 `Y`（改国内）

```bash
sudo bash install.sh --no-captive-portal   # 国外用户
```

## 13. droidspaces 内核支持

[droidspaces](https://github.com/ravindu644/Droidspaces-OSS) 要求内核带一些 Android 默认内核没开的选项（命名空间 / IPC / devtmpfs / 网络隔离等）。原版 gbOS 内核缺了不少，`kernel/BOOTX64.EFI` 已经全部打开：

**必需**（`build_kernel_ds.sh` 里 `-e` 打开）：

```
CONFIG_SYSVIPC  CONFIG_POSIX_MQUEUE  CONFIG_PID_NS  CONFIG_IPC_NS  CONFIG_DEVTMPFS  CONFIG_CGROUP_DEVICE
```

**可选**（也开了）：

```
CONFIG_USER_NS  CONFIG_MACVLAN  CONFIG_IP6_NF_NAT  CONFIG_IP6_NF_TARGET_MASQUERADE
CONFIG_BRIDGE_NETFILTER  CONFIG_NF_TABLES  CONFIG_NETFILTER_XT_MATCH_ADDRTYPE
```

（`CONFIG_NAMESPACES` / `UTS_NS` / `NET_NS` / `SECCOMP` / `SECCOMP_FILTER` / `CGROUPS` / `MEMCG` / `CFS_BANDWIDTH` / `CGROUP_PIDS` / `CPUSETS` / `OVERLAY_FS` / `TMPFS_POSIX_ACL` / `TMPFS_XATTR` / `VETH` / `BRIDGE` / `NF_CONNTRACK` / `IP_NF_IPTABLES` / `NF_NAT` / `IP_NF_TARGET_MASQUERADE` 等原版配置里已有。）

构建脚本：`kernel/build_kernel_ds.sh`（在 `build_kernel_min.sh` 的基础上多开上面这些 `-e` 选项，其余相同）。

### 安装时可选

`install.sh` 里内核是可选的：

- 交互运行时（直接 `sudo bash install.sh`）会询问 **`安装支持 droidspaces 的内核？[Y/n]`**：回车 / Y → `kernel/BOOTX64.EFI`（droidspaces 版）；`n` → `kernel/BOOTX64-nodroidspaces.EFI`（普通版）
- 非交互运行默认装 droidspaces 版
- 也可显式传参：`--droidspaces` / `--no-droidspaces`（不询问）；`--no-kernel` 完全不换内核

### 验证

重启进 gbOS 后跑 `droidspaces check`（或打开 Droidspaces App），必需项应全绿，可以起容器。

### ⚠️ 内核配置与内核模块（module_layout CRC）

改内核配置（开/关上面这些选项）会让内核的 `module_layout` 符号 CRC 变化
（droidspaces 版 `0xba345ab0`，普通版 `0xd64c2ba2`）。配套的 `.ko` 模块必须用同一个内核配置编译，否则加载时报：

```
disagrees about version of symbol module_layout
```

仓库里两个 `v4l2loopback` 模块分别对应两种内核：

| 内核 | 配套模块 |
|---|---|
| `kernel/BOOTX64.EFI`（droidspaces 版）| `gbos/kmod/v4l2loopback.ko` |
| `kernel/BOOTX64-nodroidspaces.EFI`（普通版）| `gbos/kmod/v4l2loopback-nodroidspaces.ko` |

`install.sh` 会按你选的内核自动装对应那个到 `GBOSSYS/gbos/kmod/v4l2loopback.ko`。
（如果自己换内核/改内核配置，`gbos/modules` 里的模块树也要用同一配置重编，否则同样会 CRC 不匹配。）

## 14. SukiSU-Nova（内置 root）

内核内置的 root 方案是 **SukiSU-Nova**（`github.com/SukiSU-Nova/SukiSU-Nova`，main 分支）：

- 通过 kprobes/kretprobes + `sys_enter` tracepoint 在运行时挂钩（不需要改内核源码）；要求 `CONFIG_KPROBES=y`、`CONFIG_EXT4_FS=y`（原配置已有）
- 用到的选项：`CONFIG_KSU=y`、`CONFIG_KSU_MANUAL_SU=y`、`CONFIG_KPM=y`、`CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y`
- 管理器包名：`com.sukisu.nova`（内核按这个包名 + 签名哈希认管理器）；其 ksud 就是管理器 APK 里的 `lib/x86_64/liblaapkjdiji.so`
- 构建：`kernel/apply_sukisu.sh` + `kernel/build_kernel_ds.sh`

设备端（GBOSSYS/gbos/ksu/）：`manager.apk` = SukiSU-Nova 管理器 APK，`ksud` = Nova 的 ksud，`install.sh` 里 `PKG=com.sukisu.nova`（不换的话，开机时那段会把 `/data/adb/ksud` 和旧 KernelSU 管理器装回旧版）。

验证：重启后 `dmesg | grep -i -E 'ksu|sukisu'`，或打开 SukiSU-Nova 管理器（应该显示内核已工作）；`su -c id` 返回 `uid=0`。

## 更新日志

### 2026-12-25（第 2 次更新）
- **SukiSU-Nova（root）**：内核的 root 方案从 tiann/KernelSU 换成 SukiSU-Nova（`SukiSU-Nova/SukiSU-Nova` main 分支，kprobes + `sys_enter` tracepoint 运行时 hook，不需要改内核源码）
  - 构建：`kernel/apply_sukisu.sh`（把 `drivers/kernelsu` 链接到 SukiSU-Nova 的 `kernel/`，`include/uapi` → `../../uapi` 软链保持，并给 in-tree 构建补 `-DCONFIG_KSU_*`）——`build_kernel_ds.sh` 已改为调用它
  - 配置：`CONFIG_KSU=y`、`CONFIG_KSU_MANUAL_SU=y`、`CONFIG_KPM=y`、`CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y`（依赖 `KPROBES=y`、`EXT4_FS=y`、`KALLSYMS_ALL=y` 原配置已有），KSU_VERSION = 35198（4202 commits + 30000 + 996）
  - 管理器的包名是 **`com.sukisu.nova`**：`GBOSSYS/gbos/ksu/manager.apk` 换成 SukiSU-Nova 管理器，`gbos/ksu/ksud` 换成其内置 ksud（管理器 APK 的 `lib/x86_64/liblaapkjdiji.so`），`gbos/ksu/install.sh` 的 `PKG` 改为 `com.sukisu.nova`，`/data/adb/ksud` 也换成 Nova 版（旧 KernelSU 的 `ksud`/`manager.apk` 留了 `.kernelsu.bak`）
  - 重编 `kernel/BOOTX64.EFI`（droidspaces 版）并安装到 ESP，`gbos/modules` 同步；`v4l2loopback.ko` 重编结果与现有完全相同（无需更换）
  - 普通版内核（`BOOTX64-nodroidspaces.EFI`）还没用 SukiSU-Nova 重编，仍是旧 KernelSU

### 2026-12-25
- **适配 gbOS 2026-12-24 系统更新**（更新后 GBOSSYS 分区从 `nvme0n1p2` 8G 变成 `nvme0n1p6` 12G；`hook.sh` 换成新版，已自带上游的 vold USB 逻辑；内核配置新增 `ACCESSIBILITY` / `SPEAKUP` / IPU6 等选项）
- `install.sh`：
  - 新版 hook.sh 的 boot_completed 段里没有 `    start gbos_aidiag` 这一行（改成了变量），原来给它加 `start` 行的 sed 失效 → 新增 `boot_start_add` 助手，按多个锚点（`start gbos_ksu` 等）插入，并补加之前漏掉的 `start gbos_hdafix` / `gbos_cambridge` / `gbos_captiveportal`
  - 第 5d 步：检测到新版 hook.sh 已有上游 vold 逻辑（`gbos_hide_boot_usb_from_vold`）直接跳过，不再因找不到旧文本而中止整个脚本（之前会导致内核步骤根本没执行 → droidspaces 显示不支持）
- 用新配置重编内核 `kernel/BOOTX64.EFI`（原版新配置 + `SND_HDA_HWDEP`/`SND_HDA_RECONFIG` + `dsp_driver=1` + droidspaces 选项），`kernel/shipped_cmdline.txt` 同步成新 cmdline（`loglevel=4`、`speakup.synth=soft` + `snd_intel_dspcfg.dsp_driver=1`）；`gbos/modules` 模块树同步（450 个 .ko）；`gbos/kmod/v4l2loopback.ko` 按新内核重编
- 同时用新配置重编了普通版内核 `kernel/BOOTX64-nodroidspaces.EFI` 和配套的 `gbos/kmod/v4l2loopback-nodroidspaces.ko`（module_layout CRC 0xd64c2ba2，与更新后 gbOS 自带模块树一致）

### 2026-12-22
- **相机**：droidspaces 内核（配置变化 → `module_layout` CRC 变）后旧 `v4l2loopback.ko` 加载失败（`disagrees about version of symbol module_layout`）→ 相机桥接失效、相机打不开；重编了 droidspaces 版 `gbos/kmod/v4l2loopback.ko`，并新增普通版配套的 `gbos/kmod/v4l2loopback-nodroidspaces.ko`
- `install.sh`：内核版本选择（droidspaces / 普通版）提前询问，并按所选内核自动安装对应的 `v4l2loopback.ko`

### 2026-12-21（第 3 次更新）
- `install.sh` / 内核：把“支持 droidspaces 的内核”做成可选——交互时询问「安装支持 droidspaces 的内核？[Y/n]」，也可用 `--droidspaces` / `--no-droidspaces` 指定；新增普通版内核 `kernel/BOOTX64-nodroidspaces.EFI`（不含 droidspaces 选项），按 sha256 判断是否需要替换

### 2026-12-21（第 2 次更新）
- **触摸板（关键修复）**：gbos.rc 里原来用 init 的 `copy` 从 vfat 复制触摸板 IDC，被 init 以 `Skipping insecure file` 拒绝 → IDC 从未生效（手势参数一直是默认值）。新增 `gbos/touchpad-idc.sh` + `gbos_touchpad_idc` 服务（post-fs-data 时 root shell 直接写 `/data/system/devices/idc`）
- `install.sh`：新增步骤 5g（触摸板 IDC 写盘）

### 2026-12-21（第 1 次更新）
- 触摸板：tap-to-click 阈值对齐 Ubuntu libinput（`Tap_Move_Distance=1.3`、`Tap_Timeout=0.18`、`Tap_Drag_Enable=1`）
- Captive portal：网络验证地址改成国内小米 MIUI `generate_204`，去掉网络图标感叹号；`install.sh` 加交互询问和 `--no-captive-portal` / `--captive-portal`
- 内核：打开 droidspaces 所需选项（SYSVIPC、POSIX_MQUEUE、PID_NS、IPC_NS、DEVTMPFS、CGROUP_DEVICE、USER_NS、MACVLAN、IP6_NF_NAT、IP6_NF_TARGET_MASQUERADE、BRIDGE_NETFILTER、NF_TABLES、NETFILTER_XT_MATCH_ADDRTYPE），`kernel/BOOTX64.EFI` 更新，新增 `kernel/build_kernel_ds.sh`
- USB 外接存储：NVMe 安装时保留 vold 的 USB 规则（原来无条件删除导致 Android 看不到 U 盘），`install.sh` 步骤 5d
- `install.sh`：新增步骤 5e（触摸板）、5f（captive portal）；README 副标题加序号

### 2026-12-20
- 相机：v4l2loopback + 假 UVC 0408:4052 桥接，懒加载 `v4l2copy`（不用时相机指示灯灭），去掉 VcEffects/AutoFraming 的 `effect_config_usb.json`；`install.sh` 步骤 5c
- 英文文档 `README.en.md` 增补（第 9–11 节）

### 2026-12-19
- 声音：最小改动重编内核（`CONFIG_SND_HDA_HWDEP=y`、`CONFIG_SND_HDA_RECONFIG=y`，cmdline 末尾 `snd_intel_dspcfg.dsp_driver=1`），`gbos/audio-fix.sh`（GPIO/EAPD/connect sel + amp 持续写回）
- 存储持久化：`hook.sh` 加 `FROM=nvme`，`/data` 放硬盘 `GBOS_DATA` 分区
- 新增一键安装 `install.sh`、`ABOUT.md`、预编译 `kernel/BOOTX64.EFI`
