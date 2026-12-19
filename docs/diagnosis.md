# 排查记录与关键数据

## 0. 设备信息

- 机型：HUAWEI MateBook 14s，`HKF-WXX` / `HKF_WXX_PCB` M1010
- gbOS86 内核：`6.18.21-gbos-whl`（`linuxkid473/gbos-x86`，kernel/common android17-6.18）
- Codec：`Conexant Generic`，Vendor Id `0x14f11f87`，Subsystem Id `0x19e53285`，Revision `0x100100`
- AFG `0x01`，GPIO: io=5

## 1. 现象与初步定位（旧内核，SOF 驱动）

- 卡片：`0 [sofhdadsp]: sof-hda-dsp`
- 播放时 PCM 打开正常、`Apply path: Speaker` 有日志，但无声。
- codec dump：
  ```
  Node 0x10 [Audio Output] ... Headphone Playback Volume/Switch
    Amp-Out caps: ofs=0x4a, nsteps=0x4a, stepsize=0x03, mute=1
    Amp-Out vals:  [0x00 0x00]
  Node 0x11 [Audio Output] ... Speaker Playback Volume/Switch
    Amp-Out caps: ofs=0x4a, nsteps=0x4a, stepsize=0x03, mute=1
    Amp-Out vals:  [0x00 0x00]
  ```
- kprobe（Eta agent）：`snd_hda_mixer_amp_volume_put → snd_hdac_regmap_update_raw(mask=0x7f, val=0x27)`
  返回 0 —— 缓存认为无变化，`snd_hdac_bus_exec_verb` 没被调用。→ regmap 缓存与硬件不同步。
- 改 mixer_paths.xml / dras_tool 注入均无效（写入被 regmap 缓存吃掉）。

## 2. 开 HWDEP + 最小改动内核

### 2.1 首次尝试（`--generic` 配置）——卡死

- 用 `build_kernel.sh --generic` 编出的内核：98 行 config 差异
  （`CONFIG_A11Y_BRAILLE_CONSOLE`、`SPEAKUP`、AMD 音频与摄像头一堆、SND_HDA_HWDEP/RECONFIG 等），
  cmdline 变成 `loglevel=4` 且加了 `speakup.synth=soft`。
- 结果：内核能启动到 Android init（keystore2/vold 都起来了），
  kmsg 停在 25 s 的 `vdc call failed with error code: 25`，之后再无日志、无 panic。
- 结论：`--generic` 配置在这台机器上不适用。

### 2.2 最小改动版（最终采用）

- 基配置 = 原版 `BOOTX64.EFI.old` 内嵌 config（`shipped.config`）
- 只加 `CONFIG_SND_HDA_HWDEP=y`、`CONFIG_SND_HDA_RECONFIG=y`
- cmdline = 原版 cmdline（`loglevel=8 ignore_loglevel ... ibt=off`）
- 配置差异仅 5 行：
  ```
  CONFIG_CC_VERSION_TEXT                (clang 小版本号不同)
  CONFIG_HID_IPTS                      旧=- 新=n
  CONFIG_SND_HDA_HWDEP                 旧=n 新=y
  CONFIG_SND_HDA_RECONFIG              旧=n 新=y
  CONFIG_SND_HDA_SCODEC_MAX98390_I2C   旧=- 新=n
  ```
- boot-12 正常启动到桌面。

### 2.3 hwdep 验证（hda-test）

- `/dev/snd/` 出现 `hwC0D0`、`hwC0D2`；`/proc/asound/hwdep`：
  ```
  00-02: HDA Codec 2
  00-00: HDA Codec 0
  ```
- hda-verb 读写（绕过 regmap）：
  ```
  GET 0x11 amp 0xa000 → 0x0
  SET 0x11 0x300 0xb04a
  GET 0x11 amp 0xa000 → 0x4a   ← 硬件真值
  ```
- 但播放还是没声。

## 3. 播放时采样（hda-test3 / hda-test4）

- 手动设完 amp 0x4a 后：t=1~12 保持 0x4a，**t=13 变回 0x0**（开始播放时 HAL 又写了 0）。
- `Converter: stream=0`（DAC 没拿到 stream；boot 时 dump 是 stream=1）。
- `0x16` connect sel 读回 `0x0`（用错 verb 0xf02 读到 0x1110，是 connect list）。
- 按 Smoren 脚本的华为 14s 序列：
  ```
  0x16 0x701 1  (connect sel → 0x11)
  0x17 0x70c 2  (EAPD)
  0x1  0x715 2  (GPIO data)
  ```
  但 GPIO mask/dir 都是 0（`IO[i]: enable=0`）→ 0x715 写入无效；
  dump 里 `0x16` connect 仍是 `0x10*`。
- 补全 GPIO：
  ```
  0x1 0x716 2   (mask)
  0x1 0x717 2   (direction)
  0x1 0x715 2   (data)
  ```
  之后 state: `conn16=0x1 eapd17=0x2 gmask=0x2 gdir=0x2 gdata=0x2 pinctl16=0xc0 pinctl17=0x40`
  dump：`IO[1]: enable=1, dir=1, data=1`。
- hammer（每 0.2 s 重写 amp）60 s：`amp11=0x4a amp10=0x4a` 全程保持……
  **但仍然没声**、`Converter: stream=0`。

## 4. 换驱动：legacy HDA（最终奏效）

- `gbos-x86/kernel/configure_whl.py` 注释 & `isa_emu_patch/debug_cmdline.txt`：
  legacy HDA 音频需要 `snd_intel_dspcfg.dsp_driver=1`。
- cmdline 末尾追加 `snd_intel_dspcfg.dsp_driver=1` 重编（增量）→ 安装。
- boot-16：`0 [PCH ]: HDA-Intel - HDA Intel PCH`，`audio config gbos-hda-pch active`。
- 跑 hda-test4（设 amp + 华为序列 + hammer）→ **有声音了** ✅

## 5. 持久化

1. 内核 cmdline（`snd_intel_dspcfg.dsp_driver=1`）已固化在 `BOOTX64.EFI` 的 `CONFIG_CMDLINE`。
2. `GBOSSYS/gbos/audio-fix.sh` + `hook.sh` 加 `gbos_hdafix` 服务（boot_completed 启动）：
   - 一次：GPIO mask/dir/data、0x16 connect sel、0x17 EAPD
   - 每秒重写 0x11/0x10 amp = 0xb04a

## 6. 验证状态（boot-16 之后）

- 初始（未跑脚本）：`conn16=0x0 gmask=0x0 gdir=0x0 gdata=0x0 amp11=0x0 amp10=0x0`
- 跑脚本后：`conn16=0x1 eapd17=0x2 gmask=0x2 gdir=0x2 gdata=0x2 amp11=0x4a amp10=0x4a` → 出声
