# kernel/ — gbOS86 内核改动（最小改动）

基于 `linuxkid473/gbos-x86` 的 `kernel/build_kernel.sh` 改出 `build_kernel_min.sh`：

| 项 | 原 `build_kernel.sh` | `build_kernel_min.sh` |
|---|---|---|
| 配置 | `configure_whl.py --generic`（通用笔记本配置，多开 90+ 模块）| 跳过 `configure_whl.py`，直接用原版 config |
| config 追加 | — | `scripts/config -e SND_HDA_HWDEP -e SND_HDA_RECONFIG` |
| cmdline | `isa_emu_patch/generic_cmdline.txt` | `isa_emu_patch/shipped_cmdline.txt`（原版 + `snd_intel_dspcfg.dsp_driver=1`）|

## 需要先准备的基配置

`shipped.config` = 从原版 `BOOTX64.EFI`（或备份 `BOOTX64.EFI.old`）里提取的内嵌 config：

```bash
python3 tools/extract_ikconfig.py BOOTX64.EFI.old > shipped.config
```

## 用法

把 `build_kernel_min.sh` 放到 `gbos-x86/kernel/`，把 `shipped_cmdline.txt` 放到
`gbos-x86/kernel/isa_emu_patch/shipped_cmdline.txt`，然后：

```bash
cd gbos-x86/kernel
sudo env CLANG_DIR=/build/inputs/clang-r584948b \
    sh build_kernel_min.sh /path/to/shipped.config 12
```

（注意：`build_kernel.sh` 默认 `CLANG_DIR=/build/inputs/clang-r584948c` 实际目录名是 `...b`，
所以要用环境变量指对；`kernel/out/busybox` 若缺失，从 GBOSSYS 的 static busybox 拷一份。）

产物：
- `usb/out/BOOTX64.EFI` → `/boot/efi/EFI/gbos86/BOOTX64.EFI`
- `usb/modules/lib/modules/6.18.21-gbos-whl/` → `GBOSSYS/gbos/modules/lib/modules/6.18.21-gbos-whl/`
- `usb/kmod/` → `GBOSSYS/gbos/kmod/`

## shipped_cmdline.txt 内容

```
console=tty0 loglevel=8 ignore_loglevel printk.devkmsg=on printk.time=1 earlyprintk=efi,keep fbcon=nodefer panic=0 sysrq_always_enabled no_console_suspend rdinit=/init stack_depot_disable=on cgroup_disable=pressure androidboot.hardware=android-desktop androidboot.slot_suffix=_a androidboot.console=tty0 androidboot.verifiedbootstate=orange androidboot.selinux=permissive log_buf_len=16M consoleblank=0 gbos_permissive audit_backlog_limit=8192 ibt=off snd_intel_dspcfg.dsp_driver=1
```

关键追加项：`snd_intel_dspcfg.dsp_driver=1` — 强制 legacy `snd_hda_intel`（PCH）驱动，
不用 SOF；`/proc/asound/cards` 变为 `0 [PCH ]: HDA-Intel - HDA Intel PCH`。
