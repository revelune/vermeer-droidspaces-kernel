#!/usr/bin/env bash
# Target: Redmi K70 (vermeer) HyperOS OS4.0.2.0.XNKCNXM (android13-5.15, Full LTO + Droidspaces)
set -euo pipefail

MANIFEST_BRANCH="${MANIFEST_BRANCH:-common-android13-5.15-lts}"
KABI_SLOT_PATCH="${KABI_SLOT_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
LTO_MODE="${LTO_MODE:-full}"
BUILD_TIMESTAMP="${BUILD_TIMESTAMP:-Fri Jul 24 09:15:28 UTC 2026}"
STOCK_SUBLEVEL="${STOCK_SUBLEVEL:-197}"
STOCK_LOCALVERSION="${STOCK_LOCALVERSION:--android13-8-00017-g6a42d5ffa908-ab15936251}"
EXTRA_OPTIONS="${EXTRA_OPTIONS:-CONFIG_USER_NS=y
CONFIG_IP6_NF_NAT=y
CONFIG_IP6_NF_TARGET_MASQUERADE=y
CONFIG_MACVLAN=y}"

echo "=== 配置摘要 ==="
echo "MANIFEST_BRANCH    : $MANIFEST_BRANCH"
echo "KABI_SLOT_PATCH    : $KABI_SLOT_PATCH"
echo "LTO_MODE           : $LTO_MODE"
echo "BUILD_TIMESTAMP    : ${BUILD_TIMESTAMP:-<now>}"
echo "STOCK_RELEASE      : 5.15.${STOCK_SUBLEVEL}${STOCK_LOCALVERSION}"

# 1. 清理磁盘并配置 16G Swap（防 Full LTO OOM）
if [ "${GITHUB_ACTIONS:-false}" = "true" ]; then
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  sudo swapoff -a || true
  sudo fallocate -l 16G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  df -h
  free -h
fi

# 2. 安装依赖与 repo 工具
sudo apt-get update
sudo apt-get install -y git curl bc bison flex libssl-dev libelf-dev cpio python3 zip
mkdir -p "$HOME/bin"
curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$HOME/bin/repo"
chmod +x "$HOME/bin/repo"
export PATH="$HOME/bin:$PATH"

# 3. 拉取 AOSP GKI 5.15 源码与官方 Clang 工具链
mkdir -p "$HOME/gki"
cd "$HOME/gki"
git config --global user.name "builder"
git config --global user.email "builder@localhost"
repo init --depth=1 \
  -u https://android.googlesource.com/kernel/manifest \
  -b "$MANIFEST_BRANCH" \
  --repo-rev=v2.16
repo sync -c -j"$(nproc)" --no-tags --fail-fast

# 4. 应用 Droidspaces kABI 补丁与最小化 defconfig
rm -rf "$HOME/droidspaces"
git clone --depth=1 https://github.com/ravindu644/Droidspaces-OSS.git "$HOME/droidspaces"
PATCH_FILE="$HOME/droidspaces/Documentation/resources/kernel-patches/GKI/below-kernel-6.12/$KABI_SLOT_PATCH"
test -f "$PATCH_FILE" || { echo "未找到补丁: $PATCH_FILE"; ls -la "$(dirname "$PATCH_FILE")"; exit 1; }

cd "$HOME/gki/common"
patch -p1 < "$PATCH_FILE"

# 4.1 伪装/对齐官方内核版本号（uname -r / /proc/version）与编译时间
sed -i 's/-dirty//' scripts/setlocalversion
if [ -n "$STOCK_SUBLEVEL" ]; then
  sed -i -E "s/^SUBLEVEL = [0-9]+/SUBLEVEL = ${STOCK_SUBLEVEL}/" Makefile
fi
if [ -n "$STOCK_LOCALVERSION" ]; then
  cat > scripts/setlocalversion << EOF
#!/bin/sh
echo "${STOCK_LOCALVERSION}"
EOF
  chmod +x scripts/setlocalversion
fi

if [ -n "$BUILD_TIMESTAMP" ] && [ -f scripts/mkcompile_h ]; then
  perl -pi -e "s{UTS_VERSION=\"\\\$\(echo \\\$UTS_VERSION \\\$CONFIG_FLAGS \\\$TIMESTAMP \\| cut -b -\\\$UTS_LEN\)\"}{UTS_VERSION=\"#1 SMP PREEMPT ${BUILD_TIMESTAMP}\"}" scripts/mkcompile_h
fi

EXTRA_OPTIONS="$EXTRA_OPTIONS" python3 - << 'PY'
import os, re
from pathlib import Path

cfg_path = Path("arch/arm64/configs/gki_defconfig")
lines = cfg_path.read_text().splitlines()

required = [
    "CONFIG_SYSVIPC=y",
    "CONFIG_POSIX_MQUEUE=y",
    "CONFIG_IPC_NS=y",
    "CONFIG_PID_NS=y",
    "CONFIG_DEVTMPFS=y",
    "CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y",
]
extra = [
    l.strip()
    for l in os.environ.get("EXTRA_OPTIONS", "").splitlines()
    if l.strip() and not l.strip().startswith("#")
]

# 明确拦截会破坏 5.15 GKI kABI 的选项
blocked = {"CONFIG_CFS_BANDWIDTH", "CONFIG_CGROUP_PIDS"}
for item in required + extra:
    key, val = item.split("=", 1)
    if key in blocked and val == "y":
        raise SystemExit(f"禁止开启 {key}=y：会破坏 5.15 GKI kABI 并导致无限重启")
    pat = re.compile(rf"^(#\s*{re.escape(key)}\s+is\s+not\s+set|{re.escape(key)}=.*)$")
    replaced = False
    for i, line in enumerate(lines):
        if pat.match(line):
            lines[i] = f"{key}={val}"
            replaced = True
            break
    if not replaced:
        lines.append(f"{key}={val}")

cfg_path.write_text("\n".join(lines) + "\n")
PY

# 5. 编译纯净 GKI 内核
cd "$HOME/gki"
sed -i 's/check_defconfig//' common/build.config.gki
sed -i 's/BUILD_SYSTEM_DLKM=1/BUILD_SYSTEM_DLKM=0/' common/build.config.gki.aarch64
sed -i '/MODULES_ORDER=android\/gki_aarch64_modules/d' common/build.config.gki.aarch64
sed -i '/KMI_SYMBOL_LIST_STRICT_MODE/d' common/build.config.gki.aarch64

export KBUILD_BUILD_USER="build-user"
export KBUILD_BUILD_HOST="build-host"
export KBUILD_BUILD_VERSION="1"
if [ -n "$BUILD_TIMESTAMP" ]; then
  export KBUILD_BUILD_TIMESTAMP="$BUILD_TIMESTAMP"
fi
LTO="$LTO_MODE" BUILD_CONFIG=common/build.config.gki.aarch64 build/build.sh

IMG="$HOME/gki/out/android13-5.15/dist/Image"
test -f "$IMG"
KVER="$(strings "$IMG" | grep '^Linux version ' | grep -v '%s' | head -n1 | awk '{print $3}')"
KVER="${KVER:-5.15.${STOCK_SUBLEVEL}${STOCK_LOCALVERSION}}"
echo "=== Built kernel banner ==="
strings "$IMG" | grep '^Linux version ' | grep -v '%s' | head -n1 || true

# 6. 打包 AnyKernel3 直刷包（固定 boot 分区 + 分步进度提示）
rm -rf "$HOME/AnyKernel3"
git clone --depth=1 https://github.com/osm0sis/AnyKernel3.git "$HOME/AnyKernel3"
cd "$HOME/AnyKernel3"
rm -rf .git .github README.md modules patch ramdisk

cp "$IMG" ./Image

cat > anykernel.sh << 'EOF'
### AnyKernel3 Ramdisk Mod Script
properties() { '
kernel.string=Pure GKI 5.15 (Droidspaces + USER_NS)
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

ui_print " ";
ui_print "[1/4] 目标分区: $BLOCK (槽位: ${slot:-无})";
ui_print "[2/4] 正在解包当前 boot 分区...";
split_boot;
ui_print "[3/4] 解包完成，正在替换内核并回刷 boot...";
flash_boot;
ui_print "[4/4] 刷入完成！可以重启手机。";
ui_print " ";
EOF

ZIP_NAME="AnyKernel3-${KVER}-droidspaces-${LTO_MODE}.zip"
rm -f "$HOME/$ZIP_NAME"
zip -r9 "$HOME/$ZIP_NAME" ./*

if [ -n "${GITHUB_ENV:-}" ]; then
  echo "KVER=$KVER" >> "$GITHUB_ENV"
  echo "AK3_ZIP=$HOME/$ZIP_NAME" >> "$GITHUB_ENV"
fi

echo "Done: $HOME/$ZIP_NAME"
