#!/system/bin/sh
# gbOS86 声音排查：直接用 HDA verb 设 Speaker 音量；输出同时存到 GBOSSYS 供 Ubuntu 侧读取
# 用法（root）：sh /postinstall/gbos/hda-volume-test.sh
OUT=/postinstall/gbos/hda-test.txt
[ -d /postinstall/gbos ] || OUT=/gbos/gbos/hda-test.txt
G=$(dirname "$OUT")
# 全部输出同时写文件
exec > "$OUT" 2>&1
echo "=== gbOS hda test $(date) ==="
echo "kernel: $(uname -r)"

H=/data/local/tmp/hda-verb
G0=/postinstall/gbos
[ -d "$G0" ] || G0=/gbos/gbos
mkdir -p /data/local/tmp
cp "$G0/hda-verb-static" $H
echo "cp rc=$?"
chmod 755 $H
echo "chmod rc=$?"
ls -l $H

echo "== /dev/snd 列表 =="
ls -l /dev/snd/ 2>&1
echo "== /proc/asound/hwdep =="
cat /proc/asound/hwdep 2>&1
echo "== cards =="
cat /proc/asound/cards 2>&1

echo "== 读 Node 0x11 Speaker 输出音量（当前） =="
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0x8000

echo "== 写 Node 0x11 Speaker 输出音量 = 0x4a (74) 双声道 =="
$H /dev/snd/hwC0D0 0x11 SET_AMP_GAIN_MUTE 0xb04a

echo "== 写 Node 0x10 Headphone 输出音量 = 0x4a =="
$H /dev/snd/hwC0D0 0x10 SET_AMP_GAIN_MUTE 0xb04a

echo "== codec dump：Speaker/Headphone Volume 段 =="
grep -B1 -A4 "Speaker Playback Volume" /proc/asound/card0/codec#0 2>&1 | head -30
grep -B1 -A4 "Headphone Playback Volume" /proc/asound/card0/codec#0 2>&1 | head -30

echo "== 再读一次（写完后）=="
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0x8000

echo "== dmesg 尾 =="
dmesg | tail -20

echo "DONE"
