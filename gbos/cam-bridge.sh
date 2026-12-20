#!/system/bin/sh
# gbOS86 相机桥接（HUAWEI MateBook 14s，LuxVision USB UVC 30c9:0041 → 假 UVC 0408:4052）
# 由 gbos.rc 的 gbos_cambridge 服务在 boot_completed 后启动（init namespace，root）。
# 改动：
#  1) insmod v4l2loopback (video64, 640x480)
#  2) 给 /sys/class/video4linux 建一个假 class 目录：video64 指向 fake USB 树（0408:4052 + 640x480 UVC 描述符）
#  3) bind-mount 去掉 VcEffects/AutoFraming 的 effect_config_usb.json（本机 EGL GLES3 建不起来）
#  4) 后台起 v4l2copy（懒加载：只有相机 App 在用时才读 /dev/video0，空闲 2s 就停，指示灯灭）
#  5) 重启 usb camera provider + cameraserver 让 HAL 重新枚举
G0=/postinstall/gbos
[ -d $G0 ] || G0=/gbos/gbos
CAM=$G0/cam
HW=/dev/video64
LOGDIR=$(ls -td $G0/logs/boot-* 2>/dev/null | head -1)
[ -d "$LOGDIR" ] || LOGDIR=/data/local/tmp
exec >> "$LOGDIR/cam-bridge.txt" 2>&1
echo "=== cam-bridge $(date) ==="

# ---------- 1. v4l2loopback ----------
if [ ! -e $HW ]; then
  insmod "$G0/kmod/v4l2loopback.ko" video_nr=64 card_label=GBOS_USB_Camera \
      exclusive_caps=1 min_width=640 max_width=640 min_height=480 max_height=480
  echo "insmod rc=$?"
  i=0; while [ ! -e $HW ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
fi

# ---------- 2. fake UVC sysfs ----------
if ! grep -q ' /sys/class/video4linux ' /proc/mounts; then
  FAKE=/data/local/tmp/camfake2
  rm -rf $FAKE
  mkdir -p $FAKE/class $FAKE/usb_dev/intf/video4linux/video64
  NODE=$FAKE/usb_dev/intf/video4linux/video64
  SRC=/sys/devices/virtual/video4linux/video64
  chmod 755 /data/local/tmp $FAKE $FAKE/class $FAKE/usb_dev $FAKE/usb_dev/intf \
        $FAKE/usb_dev/intf/video4linux $NODE
  for attr in $SRC/*; do
    [ -f "$attr" ] && cp -f "$attr" "$NODE/"
  done
  cp "$CAM/fake_uvc_desc-640x480.bin" "$FAKE/usb_dev/descriptors"
  chmod 644 "$FAKE/usb_dev/descriptors"
  {
    echo DRIVER=uvcvideo
    echo PRODUCT=408/4052/100
    echo TYPE=239/2/1
    echo INTERFACE=14/1/0
    echo MODALIAS=usb:v0408p4052d0100dcEFdsc02dp01ic0Eisc01ip00in00
  } > $FAKE/usb_dev/intf/uevent
  chmod 644 $FAKE/usb_dev/intf/uevent
  ln -sf $FAKE/usb_dev/intf $NODE/device
  ln -sf $NODE $FAKE/class/video64
  mount -o bind $FAKE/class /sys/class/video4linux
  echo "bind class rc=$?"
fi

# ---------- 3. effect config (no VcEffects/AutoFraming) ----------
cp "$CAM/effect_config_usb.json" /data/local/tmp/effect_config_usb.json
chmod 644 /data/local/tmp/effect_config_usb.json
grep -q ' /vendor/etc/camera/effect_config_usb.json ' /proc/mounts || \
  mount --bind /data/local/tmp/effect_config_usb.json /vendor/etc/camera/effect_config_usb.json

chmod 666 $HW 2>/dev/null
chown cameraserver:camera $HW 2>/dev/null

# ---------- 4. lazy feeder + restart HAL ----------
cp "$CAM/v4l2copy" /data/local/tmp/v4l2copy
chmod 755 /data/local/tmp/v4l2copy
pkill v4l2copy 2>/dev/null
/data/local/tmp/v4l2copy /dev/video0 $HW 640 480 2 > /data/local/tmp/v4l2copy.log 2>&1 &
sleep 1
stop vendor.camera.provider-usb
sleep 1
start vendor.camera.provider-usb
sleep 2
stop cameraserver
start cameraserver
echo "cam-bridge ready"

# keep the service alive; restart the feeder if it dies
while true; do
  sleep 30
  if ! pidof v4l2copy >/dev/null 2>&1; then
    echo "restart v4l2copy $(date)"
    /data/local/tmp/v4l2copy /dev/video0 $HW 640 480 2 > /data/local/tmp/v4l2copy.log 2>&1 &
  fi
done
