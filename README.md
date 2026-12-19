# HUAWEI MateBook 14s (HKF-WXX) — gbOS86 无声修复

给 HUAWEI MateBook 14s（HKF-WXX / M1010，Conexant HDA codec `0x14f11f87`）在 **gbOS86**
（Googlebook OS，Android 17 x86_64，内核 `6.18.21-gbos-whl`）上恢复扬声器声音的完整方案。

修复后的状态：开机后自动生效，系统有声音（扬声器），无需手动运行任何脚本。

---

## 🚀 一键安装（推荐）

不熟悉命令行的话先看 [ABOUT.md](ABOUT.md)（大白话说明）。

用 Ubuntu（或任何能读写硬盘的 Linux）开机，下载本仓库解压后：

```bash
cd HUAWEI-Matebook14s-gbos86-sound-fix
sudo bash install.sh
```

脚本会自动：
1. 找到 GBOSSYS 分区和 EFI 分区
2. 备份原来的 `hook.sh` 和 `BOOTX64.EFI` 到 `~/gbos-audio-backup-<日期>/`
3. 安装 `gbos/audio-fix.sh` + `hda-verb-static`
4. 给 `hook.sh` 加上开机服务 `gbos_hdafix`
5. 换上带 `snd_intel_dspcfg.dsp_driver=1` 的内核（`kernel/BOOTX64.EFI`）

完成后重启 → GRUB 选 gbOS86 → 放歌，应该有声音了。

> ⚠️ **gbOS86 系统更新（Update）之后**：更新会覆盖 `hook.sh` 和 `BOOTX64.EFI`，
> 更新完请**再运行一次** `sudo bash install.sh` —— 它会同时恢复声音修复和 `/data` 持久化（`FROM=nvme`）。

参数：`--force`（机型不匹配也继续）、`--no-kernel`（只装 codec 修复，不换内核）。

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

## 8. 目录

```
README.md
ABOUT.md                   # 大白话说明（给非技术用户）
install.sh                 # 一键安装脚本
docs/diagnosis.md          # 排查日志、关键数据
kernel/BOOTX64.EFI         # 已编好的内核（含 HWDEP + dsp_driver=1）
kernel/build_kernel_min.sh # 最小改动内核构建脚本
kernel/shipped_cmdline.txt # 原版 cmdline + dsp_driver=1
gbos/audio-fix.sh          # codec verb 修复脚本（常驻）
gbos/hook.sh.patch         # hook.sh → gbos.rc 增加 gbos_hdafix 服务
gbos/hda-verb-static       # x86_64 静态 hda-verb
diagnostics/hda-test*.sh   # 排查用测试脚本（hda-volume-test / hda-test2/3/4）
```
