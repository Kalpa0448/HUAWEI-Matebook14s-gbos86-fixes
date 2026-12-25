#!/bin/sh
# Build SukiSU-Nova (github.com/SukiSU-Nova/SukiSU-Nova) into the kernel (CONFIG_KSU=y)
# instead of tiann/KernelSU. Run inside the build container, in the kernel source root
# (/build/src). Idempotent.
#
# SukiSU-Nova main branch hooks via kprobes/kretprobes + the sys_enter tracepoint at runtime,
# so no kernel source hooks are needed. Requirements: CONFIG_KPROBES=y and CONFIG_EXT4_FS=y
# (both are y in the gbOS config).
#
# The sources live in /build/inputs/SukiSU-Nova (a git checkout with the real commit history:
# its kernel/Kbuild derives KSU_VERSION from `git rev-list --count main`, and the manager
# app checks that number). kernel/include/uapi in the checkout is a symlink to ../../uapi.
set -e
P=${P:-/host/kernel/kernelsu}
SRC=${SUKISU_SRC:-/build/inputs/SukiSU-Nova}
cd /build/src

[ -d "$SRC/kernel" ] || { echo "SukiSU-Nova sources not found: $SRC" >&2; exit 1; }
[ -f "$SRC/uapi/ksu.h" ] || { echo "SukiSU-Nova uapi not found: $SRC/uapi" >&2; exit 1; }

# 1. the sources: a symlink into the SukiSU-Nova checkout (like its kernel/setup.sh does).
rm -rf drivers/kernelsu
ln -s ../../inputs/SukiSU-Nova/kernel drivers/kernelsu
[ -f drivers/kernelsu/Kbuild ] || { echo "drivers/kernelsu does not point at the SukiSU-Nova sources" >&2; exit 1; }
[ -f drivers/kernelsu/include/uapi/ksu.h ] || { echo "drivers/kernelsu/include/uapi missing (uapi symlink broken)" >&2; exit 1; }

# 2. in-tree build: Nova's Kbuild passes the -D option flags only under `ifdef KBUILD_EXTMOD`.
# An in-tree build sees autoconf.h in every file, but pass the enabled ones explicitly anyway
# (same as the KernelSU integration before). Idempotent block.
KB=drivers/kernelsu/Kbuild
python3 - "$KB" <<'EOF'
import sys

path = sys.argv[1]
begin = "# gbos: in-tree build (begin)"
end = "# gbos: in-tree build (end)"
block = """%s
# gbos: in-tree build gets these only via autoconf.h; Nova's Kbuild passes them as -D for
# external-module builds. Repeat them here for CONFIG_* = y (idempotent, managed by apply_sukisu.sh).
ifeq ($(CONFIG_KPM),y)
ccflags-y += -DCONFIG_KPM=1
endif
ifeq ($(CONFIG_KSU_DISABLE_MANAGER),y)
ccflags-y += -DCONFIG_KSU_DISABLE_MANAGER=1
endif
ifeq ($(CONFIG_KSU_DISABLE_POLICY),y)
ccflags-y += -DCONFIG_KSU_DISABLE_POLICY=1
endif
ifeq ($(CONFIG_KSU_DEBUG),y)
ccflags-y += -DCONFIG_KSU_DEBUG=1
endif
ifeq ($(CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER),y)
ccflags-y += -DCONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=1
endif
%s
""" % (begin, end)

text = open(path).read()
if begin in text:
    head = text[:text.index(begin)]
    tail = text[text.index(end) + len(end):]
    text = head + block + tail
else:
    text = text.rstrip("\n") + "\n\n" + block
open(path, "w").write(text)
EOF

# 3. drivers/Makefile and drivers/Kconfig
grep -q "kernelsu" drivers/Makefile || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig || \
  sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' drivers/Kconfig

# 4. report
n=$(cd "$SRC" && git rev-list --count main 2>/dev/null || true)
echo "sukisu-nova: $(ls drivers/kernelsu/ | tr '\n' ' ')"
echo "sukisu-nova: ${n:-?} commits on main -> KSU_VERSION $((30000 + ${n:-0} + 996))"
grep -c kernelsu drivers/Makefile
grep -c "drivers/kernelsu/Kconfig" drivers/Kconfig
