#!/usr/bin/env bash
# ============================================================
#  HUAWEI MateBook 14s (HKF-WXX) — gbOS86 修复合集（声音 + 存储持久化 + 相机 + USB 外接存储 + 触摸板 + 网络验证）一键安装脚本
#
#  用法（在 Ubuntu / 任意能访问硬盘的 Linux 里，要有 root 权限）：
#      sudo bash install.sh
#
#  可选参数：
#      --force               机型不匹配也继续
#      --no-kernel           只装 codec 修复脚本，不换内核
#      --no-captive-portal   跳过 captive portal 修改（保留 Google 默认网络验证地址，国外用户用）
#      --captive-portal      不询问，直接改成国内网络验证地址（交互运行时会问 Y/n）
#      --droidspaces         不询问，装支持 droidspaces 的内核（kernel/BOOTX64.EFI，默认）
#      --no-droidspaces      不询问，装普通内核（kernel/BOOTX64-nodroidspaces.EFI，不含 droidspaces 选项）
#
#  它做的事：
#    1. 找到 GBOSSYS 分区（标签 GBOSSYS）
#    2. 备份 hook.sh 和原来的 BOOTX64.EFI 到家目录
#    3. 把 audio-fix.sh + hda-verb-static 放进 GBOSSYS/gbos/
#    4. 给 GBOSSYS/gbos/hook.sh 打补丁（加开机服务 gbos_hdafix）
#    5. 把内核放进 ESP 的 EFI/gbos86/BOOTX64.EFI（可选：支持 droidspaces 的版本 / 普通版本，交互时询问）
#    6. 补上 FROM=nvme（如果没设且硬盘有 GBOS_DATA 分区）→ /data 放硬盘，不再放内存
#    7. 相机桥接：v4l2loopback + 假 UVC 0408:4052（cam-bridge.sh、cam/*、kmod/v4l2loopback.ko）
#       + 给 hook.sh 加 gbos_cambridge 开机服务（懒加载 feeder：相机 App 用的时候才开摄像头）
#    8. USB 外接存储：改 hook.sh 的 vold USB 规则判断（只对 USB 启动盘删规则；NVMe 安装保留 → 外接 USB 存储可用）
#    9. 触摸板：给 hook.sh 的触摸板 IDC 加 Tap_Move_Distance=1.3 / Tap_Timeout=0.18 / Tap_Drag_Enable=1（对齐 Ubuntu libinput）
#   10. Captive portal：装 captive-portal.sh + 加 gbos_captiveportal 服务，网络验证地址换成国内 MIUI generate_204（去掉感叹号）
#   11. 触摸板 IDC：touchpad-idc.sh + gbos_touchpad_idc 服务（init 的 copy 拒绝 vfat 文件，改成 shell 写 /data/system/devices/idc）
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FORCE=0
NO_KERNEL=0
NO_CAPTIVE=0
CAPTIVE_SET=0
DROIDSPACES=1
DROIDSPACES_SET=0
for a in "$@"; do
  case "$a" in
    --force) FORCE=1 ;;
    --no-kernel) NO_KERNEL=1 ;;
    --no-captive-portal) NO_CAPTIVE=1; CAPTIVE_SET=1 ;;
    --captive-portal) NO_CAPTIVE=0; CAPTIVE_SET=1 ;;
    --droidspaces) DROIDSPACES=1; DROIDSPACES_SET=1 ;;
    --no-droidspaces) DROIDSPACES=0; DROIDSPACES_SET=1 ;;
    *) echo "未知参数: $a"; exit 1 ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "需要 root 权限，正在用 sudo 重新执行..."
  exec sudo bash "$0" "$@"
fi

say()  { echo "[gbos-audio] $*"; }
fail() { echo "[gbos-audio] 错误: $*" >&2; exit 1; }

# 在 hook.sh 的 boot_completed 段里加一行 "    start <服务名>"
# （新版 gbOS 的 hook.sh 把 start 行改成了变量/换过位置，所以按几个锚点依次找）
boot_start_add() {
  local svc="$1" line="    start $1" n anchor
  grep -qxF "$line" "$HOOK" && return 0
  for anchor in '    start gbos_ksu' '    start gbos_aidiag' '    start gbos_optimize' '    start gbos_devname'; do
    n=$(grep -nxF -m1 -- "$anchor" "$HOOK" | cut -d: -f1)
    if [ -n "$n" ]; then
      sed -i "${n}a\\$line" "$HOOK"
      say "已给 hook.sh 的 boot_completed 加: $line"
      return 0
    fi
  done
  say "警告: hook.sh 里找不到 boot_completed 的 start 锚点，请手动在 on property:sys.boot_completed=1 段加一行: $line"
  return 1
}

# ---------- 0. 检查机型 ----------
if [ -r /sys/class/dmi/id/product_name ]; then
  PROD="$(cat /sys/class/dmi/id/product_name)"
  say "检测到机型: $PROD"
  if ! echo "$PROD" | grep -qiE 'HKF|MateBook 14s'; then
    if [ "$FORCE" != 1 ]; then
      fail "机型不像 HUAWEI MateBook 14s (HKF-WXX)。如果你确定要装，加 --force 再运行。"
    fi
    say "--force: 机型不匹配也继续"
  fi
fi

# ---------- 1. 找到 GBOSSYS ----------
GBOSSYS="$(findmnt -n -o TARGET --source /dev/disk/by-label/GBOSSYS 2>/dev/null | head -n1 || true)"
MOUNTED_BY_US=0
if [ -z "$GBOSSYS" ]; then
  say "GBOSSYS 分区还没挂载，正在挂载..."
  mkdir -p /mnt/gbos-auto-mount
  mount /dev/disk/by-label/GBOSSYS /mnt/gbos-auto-mount 2>/dev/null \
    || fail "找不到标签为 GBOSSYS 的分区（/dev/disk/by-label/GBOSSYS）"
  GBOSSYS=/mnt/gbos-auto-mount
  MOUNTED_BY_US=1
fi
say "GBOSSYS: $GBOSSYS"

[ -f "$GBOSSYS/gbos/hook.sh" ] || fail "$GBOSSYS/gbos/hook.sh 不存在，这不是 gbOS86 的系统分区？"
[ -f "$GBOSSYS/gbos/hda-verb-static" ] || say "提示: $GBOSSYS/gbos/ 里没有 hda-verb-static，将安装仓库里的"

# ---------- 2. 找到 ESP（EFI 分区）----------
ESP=""
for p in /boot/efi /efi /boot; do
  if [ -f "$p/EFI/gbos86/BOOTX64.EFI" ]; then ESP="$p"; break; fi
done
if [ -z "$ESP" ] && [ "$NO_KERNEL" != 1 ]; then
  # 试着找所有已挂载的 vfat ESP
  ESP="$(findmnt -rn -o TARGET -t vfat | while read -r m; do
           [ -f "$m/EFI/gbos86/BOOTX64.EFI" ] && echo "$m" && break; done)"
fi
if [ -n "$ESP" ]; then say "ESP: $ESP (EFI/gbos86/BOOTX64.EFI 存在)"; else say "警告: 没找到 EFI/gbos86/BOOTX64.EFI（内核不进替换步骤）"; fi

# ---------- 3. 备份 ----------
# 备份放到"真实用户"的家目录（sudo 时 $HOME 是 /root）
if [ -n "${SUDO_USER:-}" ]; then
  BK_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
else
  BK_HOME="$HOME"
fi
BK="$BK_HOME/gbos-audio-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BK"
cp -f "$GBOSSYS/gbos/hook.sh" "$BK/hook.sh" || true
if [ -n "$ESP" ]; then cp -f "$ESP/EFI/gbos86/BOOTX64.EFI" "$BK/BOOTX64.EFI" || true; fi
say "已备份到: $BK"

# ---------- 4. 装 codec 修复脚本 ----------
cp -f "$SCRIPT_DIR/gbos/audio-fix.sh" "$GBOSSYS/gbos/audio-fix.sh"
cp -f "$SCRIPT_DIR/gbos/hda-verb-static" "$GBOSSYS/gbos/hda-verb-static" 2>/dev/null || true
chmod 755 "$GBOSSYS/gbos/audio-fix.sh" 2>/dev/null || true
say "已安装 $GBOSSYS/gbos/audio-fix.sh"

# ---------- 5. 给 hook.sh 打补丁（幂等） ----------
HOOK="$GBOSSYS/gbos/hook.sh"
if grep -q 'gbos_hdafix' "$HOOK"; then
  say "hook.sh 已有 gbos_hdafix 服务，跳过"
else
  say "正在给 hook.sh 添加 gbos_hdafix 服务..."
  # 服务定义：插在 "# Sound diagnostics" 注释行之前
  if ! grep -q '^# Sound diagnostics' "$HOOK"; then
    fail "hook.sh 里没找到 '# Sound diagnostics' 锚点，无法自动打补丁。请手动按 README 的说明添加 gbos_hdafix 服务。"
  fi
  sed -i '/^# Sound diagnostics/i\
# Huawei MateBook 14s (HKF-WXX) audio fix: hda-verb codec setup + amp keep-alive (see audio-fix.sh)\
service gbos_hdafix /system/bin/sh /postinstall/gbos/audio-fix.sh\
    user root\
    group root audio\
    seclabel u:r:shell:s0\
' "$HOOK"
  say "hook.sh 已打补丁（service gbos_hdafix）"
fi
boot_start_add gbos_hdafix || true

# ---------- 5b. 确保 /data 在硬盘上（FROM=nvme），不在内存里 ----------
# gbOS 默认把 /data 放 tmpfs（内存）。如果机器上有 GBOS_DATA 分区，就让 stage0 用它。
if ! grep -q 'FROM=nvme' "$HOOK"; then
  if [ -e /dev/disk/by-label/GBOS_DATA ]; then
    say "hook.sh 缺少 FROM=nvme（/data 持久化），正在补上..."
    sed -i '/^# Library patches/i\
# --- 让 stage0 用 NVMe 上的持久化 data（GBOS_DATA）+ metadata.img ---\
# stage0 通过变量 FROM 判断要不要挂持久化分区（FROM=nvme），否则它用 tmpfs。\
if [ -f "$G/metadata.img" ]; then\
  [ -e /dev/loop8 ] || mknod -m 600 /dev/loop8 b 7 8 2>/dev/null\
  losetup /dev/loop8 "$G/metadata.img" 2>/dev/null \&\& log "hook: metadata.img attached on /dev/loop8"\
fi\
FROM=nvme\
log "hook: FROM=nvme (persistent /data on GBOS_DATA)"\
' "$HOOK"
  else
    say "没有 GBOS_DATA 分区，跳过 FROM=nvme"
  fi
else
  say "hook.sh 已有 FROM=nvme，跳过"
fi

# ---------- 5b2. 内核版本选择（droidspaces 版 / 普通版） ----------
# 内核配置决定 module_layout 的 CRC：droidspaces 版要用配套的 v4l2loopback.ko（gbos/kmod/v4l2loopback.ko），
# 普通版用 gbos/kmod/v4l2loopback-nodroidspaces.ko（两者不能混用，否则 insmod 报 disagrees about version）。
if [ "$NO_KERNEL" != 1 ] && [ "$DROIDSPACES_SET" != 1 ] && [ -t 0 ]; then
  echo
  echo "============================================================"
  echo " 内核版本选择（droidspaces）"
  echo "   droidspaces 版：多了 CONFIG_SYSVIPC / PID_NS / IPC_NS / DEVTMPFS / USER_NS 等选项，"
  echo "                    可以直接跑 droidspaces 容器（推荐，默认）"
  echo "   普通版：        不含这些选项（和原版 gbOS 内核一样的网络/命名空间配置）"
  echo "   需要 droidspaces 选 Y -> 回车；不需要选 n"
  read -r -p " 安装支持 droidspaces 的内核？[Y/n] " _ans || _ans=""
  case "${_ans:-Y}" in
    n|N|no|No|NO) DROIDSPACES=0 ;;
  esac
  echo "============================================================"
fi
if [ "$DROIDSPACES" = 1 ]; then
  KNAME="droidspaces 版"; V4L2_KO="$SCRIPT_DIR/gbos/kmod/v4l2loopback.ko"
else
  KNAME="普通版（无 droidspaces）"; V4L2_KO="$SCRIPT_DIR/gbos/kmod/v4l2loopback-nodroidspaces.ko"
fi

# ---------- 5c. 相机桥接（v4l2loopback + 假 UVC 0408:4052 + 懒加载 feeder） ----------
mkdir -p "$GBOSSYS/gbos/cam" "$GBOSSYS/gbos/kmod"
cp -f "$SCRIPT_DIR/gbos/cam-bridge.sh" "$GBOSSYS/gbos/cam-bridge.sh"
cp -f "$SCRIPT_DIR/gbos/cam/v4l2copy" "$GBOSSYS/gbos/cam/v4l2copy"
cp -f "$SCRIPT_DIR/gbos/cam/fake_uvc_desc-640x480.bin" "$GBOSSYS/gbos/cam/fake_uvc_desc-640x480.bin"
cp -f "$SCRIPT_DIR/gbos/cam/effect_config_usb.json" "$GBOSSYS/gbos/cam/effect_config_usb.json"
if [ -f "$V4L2_KO" ]; then
  cp -f "$V4L2_KO" "$GBOSSYS/gbos/kmod/v4l2loopback.ko"
  say "已安装 v4l2loopback.ko（$KNAME 配套版本）"
else
  say "警告: 仓库里没有 $(basename "$V4L2_KO")，跳过 v4l2loopback.ko"
fi
chmod 755 "$GBOSSYS/gbos/cam-bridge.sh" "$GBOSSYS/gbos/cam/v4l2copy" 2>/dev/null || true
say "已安装相机桥接文件 (cam-bridge.sh, cam/v4l2copy, fake_uvc_desc, effect_config, v4l2loopback.ko)"

if grep -q 'gbos_cambridge' "$HOOK"; then
  say "hook.sh 已有 gbos_cambridge 服务，跳过"
else
  say "正在给 hook.sh 添加 gbos_cambridge 服务..."
  if ! grep -q '^# Sound diagnostics' "$HOOK"; then
    fail "hook.sh 里没找到 '# Sound diagnostics' 锚点，无法自动打补丁（相机）。"
  fi
  sed -i '/^# Sound diagnostics/i\
# Huawei MateBook 14s camera bridge: USB UVC camera -> fake UVC 0408:4052 via v4l2loopback (lazy feeder).\
service gbos_cambridge /system/bin/sh /postinstall/gbos/cam-bridge.sh\
    user root\
    group root audio camera usb\
    seclabel u:r:shell:s0\
' "$HOOK"
  say "hook.sh 已增加 gbos_cambridge 服务"
fi
boot_start_add gbos_cambridge || true

# ---------- 5d. USB 外接存储：NVMe 安装时保留 vold 的 USB 规则 ----------
# 原版 hook.sh 无条件把 /devices/*/usb* 的 voldmanaged=usb 规则从 fstab 里删掉（为了保护 USB 启动盘
# 不被 vold 的 fsck_msdos 动）。在 NVMe/内置盘安装时这会让 Android 完全看不到外接 USB 存储。
# 改成：只有真的从 USB 盘启动（STICK 非空，或 DEV 在 /sys 的 usb 路径下）才删规则，否则保留。
if grep -q 'gbos_vold_usb_ok' "$HOOK" || ( grep -q 'gbos_hide_boot_usb_from_vold' "$HOOK" && grep -q 'gbos_vold_boot_disk' "$HOOK" ); then
  say "hook.sh 已有新版 vold USB 规则判断（gbos-x86 上游逻辑），跳过"
elif ! grep -q 'voldmanaged=usb' "$HOOK"; then
  say "hook.sh 里没有 vold USB 相关代码，跳过 USB 外接存储修复"
else
  say "正在改 hook.sh：只有 USB 启动盘才删 vold 的 USB 规则（NVMe 安装保留 → 外接 USB 存储可用）..."
  command -v python3 >/dev/null 2>&1 || fail "需要 python3 来改 hook.sh 的 vold 段（或者按 README 第 11 节手动改）"
  python3 - "$HOOK" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
if "gbos_vold_usb_ok" in s:
    print("already patched")
    sys.exit(0)
old = '''# Keep vold off USB disks: its voldmanaged=usb rule picks up this stick, and its fsck_msdos
# "repairs" the FAT while stage0 has it mounted (LOST.DIR, lost/truncated logs, cross-linked
# clusters). The stick must only ever be mounted by stage0.
F=/new/vendor/etc/fstab.android-desktop
grep -v 'voldmanaged=usb' $F > /tmp/fstab.android-desktop \\
  && mount --bind /tmp/fstab.android-desktop $F && log "hook: vold USB rule removed from fstab"
'''
new = '''# Keep vold away from a USB gbOS boot stick only: vold's voldmanaged=usb rule would pick it up and
# its fsck_msdos "repairs" the FAT while stage0 has it mounted (LOST.DIR, lost/truncated logs,
# cross-linked clusters). A USB-booted stick must only ever be mounted by stage0.
# On an NVMe/eMMC install the boot disk is not on USB, so KEEP the rule: Android then sees
# external USB storage (vold mounts it as a public volume).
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
  grep -v 'voldmanaged=usb' $F > /tmp/fstab.android-desktop \\
    && mount --bind /tmp/fstab.android-desktop $F && log "hook: vold USB rule removed from fstab (USB boot disk protected)"
fi
'''
if old not in s:
    print("vold block not found")
    sys.exit(3)
s = s.replace(old, new, 1)
p.write_text(s)
print("vold block patched")
PYEOF
  say "hook.sh vold 段已修改（NVMe 安装保留 vold USB 规则）"
fi

# ---------- 5e. 触摸板：tap-to-click 阈值对齐 Ubuntu（libinput 默认 1.3mm / 0.18s）+ tap-and-drag ----------
# hook.sh 生成的 IDC 原有 gestureProp 只有 Drumroll_Suppression_Enable / Change_Timeout。
# libchrome-gestures 的默认 Tap Move Distance 2.0mm、Tap Timeout 0.2s 会让“滑一下”被识别成点击；
# 改成 Ubuntu/libinput 的默认值 1.3mm / 0.18s，并打开 Tap Drag（GNOME tap-and-drag=true）。
if grep -q 'gestureProp.Tap_Move_Distance' "$HOOK"; then
  say "hook.sh 已有触摸板 tap 调参，跳过"
elif grep -q 'gestureProp.Change_Timeout = 0.02' "$HOOK"; then
  command -v python3 >/dev/null 2>&1 || fail "需要 python3 来改 hook.sh 的触摸板 IDC 行（或按 README 第 12 节手动改）"
  say "正在改 hook.sh：触摸板 tap 阈值对齐 Ubuntu（1.3mm / 0.18s）+ tap-and-drag..."
  python3 - "$HOOK" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
if "gestureProp.Tap_Move_Distance" in s:
    print("already patched")
    sys.exit(0)
needle = r"gestureProp.Change_Timeout = 0.02\n"
if needle not in s:
    print("touchpad idc anchor not found")
    sys.exit(3)
rep = (r"gestureProp.Change_Timeout = 0.02\n"
       r"gestureProp.Tap_Move_Distance = 1.3\n"
       r"gestureProp.Tap_Timeout = 0.18\n"
       r"gestureProp.Tap_Drag_Enable = 1\n")
s = s.replace(needle, rep, 1)
p.write_text(s)
print("touchpad idc patched")
PYEOF
  say "hook.sh 触摸板 IDC 已更新"
else
  say "hook.sh 里没找到触摸板 IDC 的 Change_Timeout 锚点，跳过触摸板调参"
fi

# ---------- 5f. Captive portal（网络验证）地址改成国内（可选，--no-captive-portal 跳过） ----------
# 默认的 connectivitycheck.gstatic.com 在国内被墙 → 网络验证失败 → 状态栏/网络图标出现感叹号（"!"）。
# 装 captive-portal.sh，并给 hook.sh 加 gbos_captiveportal 开机服务：boot_completed 后用 settings 把
# captive_portal_http_url / https_url / fallback_url 设成小米 MIUI 的 generate_204。
# 国外用户传 --no-captive-portal 可跳过这一步（保留 Google 默认验证地址）。
# 没给 --captive-portal / --no-captive-portal 且是交互终端时，询问一下（国外用户可选 N）
if [ "$CAPTIVE_SET" != 1 ] && [ -t 0 ]; then
  echo
  echo "============================================================"
  echo " Captive portal（网络验证 / 网络图标感叹号）"
  echo "   把网络验证地址从 Google 默认（国内被墙）改成国内可访问的（小米 MIUI generate_204），"
  echo "   国内网络下可去掉网络图标的 '!'。"
  echo "   国内用户 -> Y    国外用户（不需要）-> n"
  read -r -p " 改成国内验证地址？[Y/n] " _ans || _ans=""
  case "${_ans:-Y}" in
    n|N|no|No|NO) NO_CAPTIVE=1 ;;
  esac
  echo "============================================================"
fi

if [ "$NO_CAPTIVE" = 1 ]; then
  say "跳过 captive portal（保留 Google 默认网络验证地址）"
else
cp -f "$SCRIPT_DIR/gbos/captive-portal.sh" "$GBOSSYS/gbos/captive-portal.sh"
chmod 755 "$GBOSSYS/gbos/captive-portal.sh" 2>/dev/null || true
say "已安装 captive-portal.sh"

if grep -q 'gbos_captiveportal' "$HOOK"; then
  say "hook.sh 已有 gbos_captiveportal 服务，跳过"
else
  say "正在给 hook.sh 添加 gbos_captiveportal 服务..."
  if ! grep -q '^# Sound diagnostics' "$HOOK"; then
    fail "hook.sh 里没找到 '# Sound diagnostics' 锚点，无法自动打补丁（captive portal）。"
  fi
  sed -i '/^# Sound diagnostics/i\
# Captive portal URLs -> domestic MIUI generate_204, so network validation does not fail behind the GFW ("!" icon).\
service gbos_captiveportal /system/bin/sh /postinstall/gbos/captive-portal.sh\
    user root\
    group root\
    seclabel u:r:shell:s0\
    oneshot\
' "$HOOK"
  say "hook.sh 已增加 gbos_captiveportal 服务"
fi
boot_start_add gbos_captiveportal || true
fi

# ---------- 5g. 触摸板 IDC 写入方式修复（init 的 copy 拒绝 vfat 文件） ----------
# hook.sh 里用 init 的 `copy` 命令把 IDC 从 /postinstall（vfat）复制到 /data/system/devices/idc，
# init 会拒绝: "Skipping insecure file"（vfat 权限 0777）→ 触摸板 IDC 从来没生效过。
# 改成 touchpad-idc.sh：post-fs-data 时由 root shell 直接 cat 写入。
cp -f "$SCRIPT_DIR/gbos/touchpad-idc.sh" "$GBOSSYS/gbos/touchpad-idc.sh"
chmod 755 "$GBOSSYS/gbos/touchpad-idc.sh" 2>/dev/null || true
say "已安装 touchpad-idc.sh"

if grep -q 'service gbos_touchpad_idc' "$HOOK"; then
  say "hook.sh 已有 gbos_touchpad_idc 服务，跳过"
else
  say "正在改 hook.sh：触摸板 IDC 改为 shell 写入..."
  command -v python3 >/dev/null 2>&1 || fail "需要 python3 来改 hook.sh 的 IDCRC 段（或按 README 第 12 节手动改）"
  python3 - "$HOOK" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
if "gbos_touchpad_idc" in s:
    print("already patched")
    sys.exit(0)
old = """        && IDCRC="$IDCRC
    copy /postinstall/gbos/logs/boot-$N/$IDCN /data/system/devices/idc/$IDCN
    chown system system /data/system/devices/idc/$IDCN
    chmod 0644 /data/system/devices/idc/$IDCN" && log "hook: touchpad $tp: IDC with Change_Timeout=0.02 queued"
"""
new = """        && IDCRC="$IDCRC
    start gbos_touchpad_idc" && log "hook: touchpad $tp: IDC queued (gbos_touchpad_idc writes it)"
"""
if old not in s:
    print("IDCRC block not found")
    sys.exit(3)
p.write_text(s.replace(old, new, 1))
print("IDCRC block patched")
PYEOF
  if ! grep -q '^# Sound diagnostics' "$HOOK"; then
    fail "hook.sh 里没找到 '# Sound diagnostics' 锚点，无法添加 gbos_touchpad_idc 服务。"
  fi
  sed -i '/^# Sound diagnostics/i\
# Touchpad IDC writer: writes the IDC into /data/system/devices/idc (init copy refuses vfat: Skipping insecure file).\
service gbos_touchpad_idc /system/bin/sh /postinstall/gbos/touchpad-idc.sh\
    user root\
    group root system\
    seclabel u:r:shell:s0\
    oneshot\
' "$HOOK"
  say "hook.sh 已改为 gbos_touchpad_idc（shell 写 IDC）"
fi

# ---------- 6. 内核（可选：支持 droidspaces 的版本 / 普通版本） ----------
if [ "$NO_KERNEL" = 1 ]; then
  say "--no-kernel: 跳过内核替换"
elif [ -z "$ESP" ]; then
  say "跳过内核替换（找不到 ESP）"
else
  if [ "$DROIDSPACES" = 1 ]; then
    SRC_KERN="$SCRIPT_DIR/kernel/BOOTX64.EFI"; KNAME="droidspaces 版"
  else
    SRC_KERN="$SCRIPT_DIR/kernel/BOOTX64-nodroidspaces.EFI"; KNAME="普通版（无 droidspaces）"
  fi
  KERN="$ESP/EFI/gbos86/BOOTX64.EFI"
  if [ ! -f "$SRC_KERN" ]; then
    say "警告: 仓库里没有 $(basename "$SRC_KERN")，跳过内核替换。"
  elif [ "$(sha256sum "$SRC_KERN" | cut -d' ' -f1)" = "$(sha256sum "$KERN" | cut -d' ' -f1)" ]; then
    say "ESP 里的内核已经是 $KNAME（相同），跳过"
  else
    cp -f "$SRC_KERN" "$KERN"
    say "已替换内核（$KNAME）: $KERN"
  fi
fi

# ---------- 7. 收尾 ----------
sync || true
if [ "$MOUNTED_BY_US" = 1 ]; then
  umount "$GBOSSYS" 2>/dev/null || true
fi

cat <<'DONE'

============================================================
 完成！

 出问题还原：
   - 把备份目录里的 hook.sh 拷回 GBOSSYS/gbos/hook.sh
   - 把备份目录里的 BOOTX64.EFI 拷回 <ESP>/EFI/gbos86/BOOTX64.EFI
============================================================
DONE
