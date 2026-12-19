# 关于这个项目（给不熟悉电脑的朋友）

## 一句话

**在华为 MateBook 14s 上装了 gbOS86 之后没有声音？这个项目就是用来把声音修好的。**

## 为什么没有声音

这台笔记本的声音硬件（HarmonyOS 时代的华为自己定制过）比较"怪"，有两层原因叠在一起：

1. **系统自带的 Linux 内核（gbOS86 的）没有把声音最终要用的那个"音量开关"真正写进硬件**
   —— 屏幕上的音量条明明调上去了，硬件那边的音量其实还是 0。
2. **华为这台机器的喇叭/耳机切换跟普通笔记本不一样**：
   按普通电脑的方式驱动，喇叭收不到声音信号，必须额外做几步"特殊设置"才行。

另外 gbOS86 默认用的声音驱动（SOF）在这台机器上也不出声，
换成老的驱动（`snd_hda_intel`）就没问题了。

## 这个项目做了什么

| 改什么 | 干什么 | 为什么 |
|---|---|---|
| 换内核 | 把 ESP 分区里的 `BOOTX64.EFI` 换成重新编的内核 | 打开直接把"音量"写进硬件的通道（hwdep），并让系统用老的声音驱动 |
| 加脚本 | 往 GBOSSYS 分区放 `gbos/audio-fix.sh` | 开机后自动把那几步"特殊设置"设好，并每秒把音量顶住（不然系统会把音量清零）|
| 改启动脚本 | `gbos/hook.sh` 加一个 `gbos_hdafix` 服务 | 让上面那个脚本每次开机自动运行，不用手动点 |

**只影响 gbOS86，不会动你 Ubuntu 里的东西**（Ubuntu 上声音是好好的）。
不改手机、不改 BIOS、不联网。

## 怎么用（小白版）

1. 用 **Ubuntu** 开机（或者任何能用硬盘的 Linux 系统）。
2. 从 GitHub 下载这个仓库（右上角 `Code` → `Download ZIP`，解压）。
3. 打开终端，进到解压出来的文件夹，然后依次输入：

   ```bash
   sudo bash install.sh
   ```

   （会问你要 Ubuntu 的登录密码，输入时屏幕不显示星号，输完按回车就行）
4. 看到 `[gbos-audio] 完成！` 之后重启电脑，在启动菜单里选 **gbOS86 (Googlebook OS)**，
   进去以后放首歌试试。

实在不会操作命令行，也可以直接看仓库里的文件，让懂电脑的朋友照着 `README.md` 手动弄，
改动只有三个文件。

## 更新 gbOS86 之后

gbOS86 系统更新（Update）会把改过的文件换回原版，所以更新完之后重新运行一次
`sudo bash install.sh` 就行（同一条命令，不用重新下载）。

## 装坏了怎么恢复

安装脚本会自动备份旧文件到你的家目录：`~/gbos-audio-backup-日期-时间/`。
里面有两个文件：

- `hook.sh` → 拷回 GBOSSYS 分区的 `gbos/` 文件夹（覆盖同名文件）
- `BOOTX64.EFI` → 拷回 EFI 分区的 `EFI/gbos86/` 文件夹（覆盖同名文件）

拷回去就完全恢复原样了。

## 什么设备能用

- ✅ HUAWEI MateBook 14s（型号 HKF-WXX / HKF_WXX_PCB，声卡 Conexant `0x14f11f87`）
- ❌ 其它笔记本：**没测过，别乱用**（不同型号的声卡不一样，改了可能没声）
- gbOS86 的版本：内核 `6.18.21-gbos-whl`（本仓库的 `kernel/BOOTX64.EFI` 就是针对它的）

脚本会自动检查机型，不对会劝退你。

---

## English (short)

**No sound on a HUAWEI MateBook 14s (HKF-WXX) running gbOS86?**

This repo fixes it: a rebuilt gbOS86 kernel (with `CONFIG_SND_HDA_HWDEP=y`,
`CONFIG_SND_HDA_RECONFIG=y` and cmdline `snd_intel_dspcfg.dsp_driver=1` to use the
legacy HDA driver) plus a boot service that sets the codec's Huawei-specific
GPIO/EAPD/connection-select verbs and keeps the amplifier volume at max via
`hda-verb` (working around an HDA regmap cache bug).

Install from your Ubuntu installation:

```bash
sudo bash install.sh
```

Then reboot into gbOS86 — sound should work out of the box.
An automatic backup is created in `~/gbos-audio-backup-<date>/` for rollback.

Only for MateBook 14s (HKF-WXX). Tested on gbOS86 kernel `6.18.21-gbos-whl`.
