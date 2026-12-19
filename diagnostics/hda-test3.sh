#!/system/bin/sh
# gbOS86 声音排查 3：按 Smoren/huawei-ubuntu-sound-fix 的华为 MateBook 14s 怪癖序列切到扬声器
# 用法（root）：sh /postinstall/gbos/hda-test3.sh
OUT=/postinstall/gbos/hda-test3.txt
[ -d /postinstall/gbos ] || OUT=/gbos/gbos/hda-test3.txt
G0=$(dirname "$OUT")
exec > "$OUT" 2>&1
echo "=== gbOS hda test3 $(date) ==="

H=/data/local/tmp/hda-verb
mkdir -p /data/local/tmp
cp "$G0/hda-verb-static" $H && chmod 755 $H || echo "cp hda-verb FAILED"
HW=/dev/snd/hwC0D0

echo "== 1) amp 音量 (0x11/0x10) =="
$H $HW 0x11 SET_AMP_GAIN_MUTE 0xb04a
$H $HW 0x10 SET_AMP_GAIN_MUTE 0xb04a
$H $HW 0x11 GET_AMP_GAIN_MUTE 0xa000
$H $HW 0x10 GET_AMP_GAIN_MUTE 0xa000

echo "== 2) 华为怪癖：切到扬声器 =="
$H $HW 0x16 0x701 0x0001     # SET_CONNECT_SEL 0x16 -> index1 (0x11 speaker DAC)
$H $HW 0x17 0x70C 0x0002     # SET_EAPD_BTLENABLE 0x17 = 2 (EAPD on)
$H $HW 0x1  0x715 0x0002     # SET_GPIO_DATA AFG = 2

echo "== 3) 读回连接/引脚状态 =="
echo "-- 0x16 connect sel:"; $H $HW 0x16 0x0f02 0x0000
echo "-- 0x17 EAPD:"; $H $HW 0x17 0x0f0c 0x0000
echo "-- 0x1 GPIO data:"; $H $HW 0x1 0x0f15 0x0000
echo "-- 0x16 pin ctl:"; $H $HW 0x16 0x0f07 0x0000
echo "-- 0x17 pin ctl:"; $H $HW 0x17 0x0f07 0x0000

echo
echo "########## 现在播放点音乐（采样 25 秒） ##########"
i=0
while [ $i -lt 25 ]; do
  i=$((i+1))
  echo "--- t=$i"
  grep -a "Amp-Out vals" /proc/asound/card0/codec#0 | head -2
  grep -a "Converter: stream" /proc/asound/card0/codec#0 | head -2
  cat /proc/asound/card0/pcm0p/sub0/status 2>/dev/null | head -1
  sleep 1
done

echo "== 保存 codec dump =="
cat /proc/asound/card0/codec#0 > /postinstall/gbos/hda-codec-dump3.txt 2>/dev/null
echo DONE
