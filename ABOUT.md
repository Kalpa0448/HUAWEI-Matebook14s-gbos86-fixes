# 关于这个项目（给不熟悉电脑的朋友）

## 一句话

**在华为 MateBook 14s 上装了 gbOS86 之后没有声音、或者一重启东西全没了？这个项目一次把这两个问题都修好。**

- 🔊 **声音**：让扬声器出声
- 💾 **存储**：让 `/data` 存到硬盘上，重启不丢数据（gbOS86 默认把 `/data` 放在内存里）
- 📷 **相机**：让内置摄像头能在相机 App 里出画面（App 里要选 Camera2 API，见下）
- 🔌 **USB 外接存储**：让 U 盘 / 移动硬盘能被系统识别（FAT32 / exFAT；NTFS 不行）
- 🖱️ **触摸板**：调整轻点点击（tap-to-click）阈值，滑动不再被误识别为点击
- 🌐 **网络感叹号**：把网络验证地址从 Google 换成国内可访问的，联网后不再有感叹号（国外用户装的时候加 `--no-captive-portal` 跳过）
- 📦 **droidspaces**：内核打开了 droidspaces 需要的选项（命名空间 / IPC / devtmpfs 等），可以直接用它跑 Linux 容器

## 为什么没有声音

这台笔记本的声音硬件（HarmonyOS 时代的华为自己定制过）比较"怪"，有两层原因叠在一起：

1. **系统自带的 Linux 内核（gbOS86 的）没有把声音最终要用的那个"音量开关"真正写进硬件**
   —— 屏幕上的音量条明明调上去了，硬件那边的音量其实还是 0。
2. **华为这台机器的喇叭/耳机切换跟普通笔记本不一样**：
   按普通电脑的方式驱动，喇叭收不到声音信号，必须额外做几步"特殊设置"才行。

另外 gbOS86 默认用的声音驱动（SOF）在这台机器上也不出声，
换成老的驱动（`snd_hda_intel`）就没问题了。

## 为什么重启后东西都没了

gbOS86 **默认把用户数据（`/data`）放在内存里（tmpfs）** —— 内存一断电就没了，所以每次重启
你装的应用、设置、下载的东西都会消失。
修法：让系统改用硬盘上的 `GBOS_DATA` 分区（脚本会自动检测并设置）。

## 这个项目做了什么

| 改什么 | 干什么 | 为什么 |
|---|---|---|
| 换内核 | 把 ESP 分区里的 `BOOTX64.EFI` 换成重新编的内核 | 打开直接把"音量"写进硬件的通道（hwdep），并让系统用老的声音驱动 |
| 加脚本 | 往 GBOSSYS 分区放 `gbos/audio-fix.sh` | 开机后自动把那几步"特殊设置"设好，并每秒把音量顶住（不然系统会把音量清零）|
| 改启动脚本 | `gbos/hook.sh` 加一个 `gbos_hdafix` 服务 | 让上面那个脚本每次开机自动运行，不用手动点 |
| 改启动脚本 | `hook.sh` 里加 `FROM=nvme` | 让 `/data` 用硬盘上的 `GBOS_DATA` 分区，重启不丢数据 |
| 相机桥接 | `cam-bridge.sh` + `v4l2loopback` 假摄像头 | gbOS 的相机 HAL 不认这块摄像头，把它的画面喂给一个 HAL 认识的假 USB 摄像头 |
| 相机省电 | 懒加载 feeder | 只有相机 App 真的在用的时候才开摄像头（指示灯才亮），退出几秒后自动关 |
| 改启动脚本 | 修正 vold 的 USB 规则 | 原来为了 USB 启动盘的安全，把 Android 的 U 盘支持全关了；改成只在 U 盘启动时才关，装在硬盘上时正常支持 U 盘 |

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
   进去以后：放首歌试试有没有声音；装个 App 再重启一下，看数据还在不在。

实在不会操作命令行，也可以直接看仓库里的文件，让懂电脑的朋友照着 `README.md` 手动弄，
改动只有三个文件。

## 相机怎么用

打开相机 App 后，如果黑屏/没画面，去 App 的设置里找 **Camera API** 改成 **Camera2 API**（Open Camera 就是：设置 → Camera API → Camera2 API）。
设好之后：打开 App 相机灯亮、有画面；退出 App 几秒后相机灯灭。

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

Two fixes for gbOS86 on a HUAWEI MateBook 14s (HKF-WXX):

1. **Sound** — speaker works out of the box.
2. **Persistent storage** — `/data` lives on the `GBOS_DATA` ext4 partition instead of RAM (tmpfs),
   so apps/settings survive reboots.

Install from your Ubuntu installation:

```bash
sudo bash install.sh
```

Then reboot into gbOS86 — sound works and `/data` is on disk.

> After a gbOS86 system update (which restores `hook.sh` and `BOOTX64.EFI`), just run
> `sudo bash install.sh` again to re-apply both fixes.
An automatic backup is created in `~/gbos-audio-backup-<date>/` for rollback.

Only for MateBook 14s (HKF-WXX). Tested on gbOS86 kernel `6.18.21-gbos-whl`.
