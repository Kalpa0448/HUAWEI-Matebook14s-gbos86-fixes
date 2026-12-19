#!/system/bin/sh
# gbOS86 声音排查 2：设好音量后，播放时采样 codec / pcm 状态
# 用法（root）：sh /postinstall/gbos/hda-test2.sh
OUT=/postinstall/gbos/hda-test2.txt
[ -d /postinstall/gbos ] || OUT=/gbos/gbos/hda-test2.txt
G0=$(dirname "$OUT")
exec > "$OUT" 2>&1
echo "=== gbOS hda test2 $(date) ==="
echo "kernel: $(uname -r)"

H=/data/local/tmp/hda-verb
mkdir -p /data/local/tmp
cp "$G0/hda-verb-static" $H && chmod 755 $H || echo "cp hda-verb FAILED"

echo "== 写前 =="
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0x8000
$H /dev/snd/hwC0D0 0x10 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x10 GET_AMP_GAIN_MUTE 0x8000

echo "== 设 0x11 / 0x10 amp=0x4a =="
$H /dev/snd/hwC0D0 0x11 SET_AMP_GAIN_MUTE 0xb04a
$H /dev/snd/hwC0D0 0x10 SET_AMP_GAIN_MUTE 0xb04a

echo "== 读回 =="
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x10 GET_AMP_GAIN_MUTE 0xa000

echo
echo "############ 现在播放音乐，脚本会采样 25 秒 ############"
i=0
while [ $i -lt 25 ]; do
  i=$((i+1))
  echo "--- t=$i"
  grep -a "Amp-Out vals" /proc/asound/card0/codec#0 | head -4
  grep -a "Converter: stream" /proc/asound/card0/codec#0 | head -2
  cat /proc/asound/card0/pcm0p/sub0/status 2>/dev/null | head -2
  sleep 1
done

echo "== 采样结束，保存一次完整 codec dump =="
cat /proc/asound/card0/codec#0 > /postinstall/gbos/hda-codec-dump.txt 2>/dev/null
echo "== 最终 reads =="
$H /dev/snd/hwC0D0 0x11 GET_AMP_GAIN_MUTE 0xa000
$H /dev/snd/hwC0D0 0x10 GET_AMP_GAIN_MUTE 0xa000
echo DONE
