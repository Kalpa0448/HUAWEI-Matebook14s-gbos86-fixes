#!/system/bin/sh
# gbOS86 音频修复（HUAWEI HKF-WXX / MateBook 14s, Conexant codec 0x14f11f87）
# 背景：
# 1) 华为这颗 codec 有怪癖：0x17 扬声器忽略自己的 Connection Select，实际用 0x16 耳机口的选择值；
#    0x16 要靠 AFG 0x01 的 GPIO 控制；0x17 要显式开 EAPD。见 Smoren/huawei-ubuntu-sound-fix。
# 2) gbOS 内核里 HDA regmap 缓存与硬件不同步，HAL 写 "Speaker Playback Volume" 到不了硬件，
#    播放时还会把 amp 清成 0。所以这里直接用 hda-verb（走 hwdep，绕过 regmap）持续写回 0x4a。
# 由 hook.sh 生成的 gbos.rc 里 gbos_hdafix 服务在 boot_completed 后以 root 启动。
G=/postinstall/gbos
[ -d $G ] || G=/gbos/gbos
HW=/dev/snd/hwC0D0
H=/data/local/tmp/hda-verb
mkdir -p /data/local/tmp
cp $G/hda-verb-static $H 2>/dev/null
chmod 755 $H 2>/dev/null
[ -x $H ] || exit 0

# 等 codec hwdep 出现（最多 120 s）
i=0
while [ ! -e $HW ] && [ $i -lt 120 ]; do i=$((i+1)); sleep 1; done
[ -e $HW ] || exit 0

# 一次性设置：GPIO mask/dir/data、0x16 连接选择=1(0x11 扬声器 DAC)、0x17 EAPD=2
$H $HW 0x1  0x716 0x2 >/dev/null 2>&1
$H $HW 0x1  0x717 0x2 >/dev/null 2>&1
$H $HW 0x1  0x715 0x2 >/dev/null 2>&1
$H $HW 0x16 0x701 0x1 >/dev/null 2>&1
$H $HW 0x17 0x70c 0x2 >/dev/null 2>&1

# 持续把两个 DAC 的 amp 顶到 0x4a（74，最大），抵消 HAL 的清零/缓存不同步
while true; do
  if [ -e $HW ]; then
    $H $HW 0x11 0x300 0xb04a >/dev/null 2>&1
    $H $HW 0x10 0x300 0xb04a >/dev/null 2>&1
  fi
  sleep 1
done
