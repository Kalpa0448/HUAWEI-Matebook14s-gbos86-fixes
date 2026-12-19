#!/system/bin/sh
# gbOS86 声音排查 4：持续写回 amp + 完整 GPIO/EAPD/connect 序列
# 用法（root）：sh /postinstall/gbos/hda-test4.sh
OUT=/postinstall/gbos/hda-test4.txt
[ -d /postinstall/gbos ] || OUT=/gbos/gbos/hda-test4.txt
G0=$(dirname "$OUT")
FIFO=/data/local/tmp/hda-out.fifo
rm -f $FIFO
mkfifo $FIFO
tee "$OUT" < $FIFO &
TEEPID=$!
exec > $FIFO 2>&1
echo "=== gbOS hda test4 $(date) ==="
H=/data/local/tmp/hda-verb
mkdir -p /data/local/tmp
cp "$G0/hda-verb-static" $H && chmod 755 $H
HW=/dev/snd/hwC0D0
v() { $H $HW "$@" >/dev/null 2>&1; }
g() { $H $HW "$@" 2>/dev/null | sed -n 's/^value = //p'; }
state() {
  echo "state: conn16=$(g 0x16 0xf01 0) eapd17=$(g 0x17 0xf0c 0) gmask=$(g 0x1 0xf16 0) gdir=$(g 0x1 0xf17 0) gdata=$(g 0x1 0xf15 0) pinctl16=$(g 0x16 0xf07 0) pinctl17=$(g 0x17 0xf07 0) amp11=$(g 0x11 0xb00 0xa000) amp10=$(g 0x10 0xb00 0xa000)"
}
echo "== initial =="
state
echo "== set gpio mask/dir/data, 0x16 connsel, 0x17 eapd =="
v 0x1 0x716 0x2
v 0x1 0x717 0x2
v 0x1 0x715 0x2
v 0x16 0x701 0x1
v 0x17 0x70c 0x2
state
echo "== 现在开始播放音乐（60 秒 hammer 期间放歌） =="
i=0
while [ $i -lt 300 ]; do
  i=$((i+1))
  v 0x11 0x300 0xb04a
  v 0x10 0x300 0xb04a
  if [ $((i % 5)) -eq 0 ]; then state; fi
  sleep 0.2
done
echo "== done =="
state
cat /proc/asound/card0/codec#0 > /postinstall/gbos/hda-codec-dump4.txt 2>/dev/null
echo DONE
