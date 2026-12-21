#!/system/bin/sh
# 把触摸板 IDC 写进 /data/system/devices/idc/
# 背景：gbos.rc 里原来用 init 的 `copy` 命令从 /postinstall（vfat）复制 IDC，init 会以
#   "Could not read input file ...: Skipping insecure file" 拒绝（vfat 文件权限 0777，算 insecure）
#   → IDC 从来没写进去 → Android 的触摸板手势一直用默认参数。
# 这里用 root shell 直接 cat。由 gbos.rc 的 gbos_touchpad_idc 服务在 post-fs-data 时启动（oneshot）。
G0=/postinstall/gbos
[ -d "$G0" ] || G0=/gbos/gbos
LOGDIR=$(ls -td "$G0"/logs/boot-* 2>/dev/null | head -1)
[ -n "$LOGDIR" ] || exit 0

DST_DIR=/data/system/devices/idc
mkdir -p "$DST_DIR" 2>/dev/null

wrote=0
for f in "$LOGDIR"/Vendor_*.idc; do
  [ -f "$f" ] || continue
  n=${f##*/}
  cat "$f" > "$DST_DIR/$n" 2>/dev/null || continue
  chown system system "$DST_DIR/$n" 2>/dev/null
  chmod 0644 "$DST_DIR/$n" 2>/dev/null
  wrote=$((wrote+1))
done

# 记录到 boot 日志目录，方便排查
echo "$(date) touchpad-idc: wrote $wrote file(s) from $LOGDIR: $(ls "$DST_DIR" 2>/dev/null | tr '\n' ' ')" >> "$LOGDIR/touchpad-idc.txt"
