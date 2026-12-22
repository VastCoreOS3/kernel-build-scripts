#!/usr/bin/env bash
# 编译 alioth 内核的 Image + 全部 .ko，并做一次「能不能配得上这个 ROM」的自检。
#
# 为什么需要这个脚本：上游 kernel-build-scripts 的 build.sh 只 make Image，
# pack.sh 也只把 Image 塞进 AnyKernel3。而这个移植包的 vendor 分区里有 42 个
# 走 modversions 校验的 .ko（音频 26 个、WiFi 2 个、触控、exfat、lcd…），
# 只换 Image 不换模块时，一旦 CRC 变了就是「没声音、WiFi 打不开」。
#
# 用法（在 kernel-build-scripts 仓库根目录，旁边要有 kernel/ 源码）：
#   bash k40-kernel-build/build-with-modules.sh
#   VERIFY_VENDOR_IMG=/path/vendor_a.img bash build-with-modules.sh   # 顺带自检
#
# 环境变量（都有默认值）：
#   KERNEL_BASE_VERSION  默认 4.19.157（对外版本串，别改）
#   FIXED_LOCALVERSION   默认 -g92c089fc2d37（vermagic 后缀，别改）
#   MODULES_OUT          默认 ./out-modules
#   VERIFY_VENDOR_IMG    给了就在编完后跑 verify_modules.py
#   WITH_MAMBOSU         默认 false（与出货内核一致）

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- 1. 锁死版本串 ------------------------------------------------
export KERNEL_BASE_VERSION="${KERNEL_BASE_VERSION:-4.19.157}"
export FIXED_LOCALVERSION="${FIXED_LOCALVERSION:--g92c089fc2d37}"
export WITH_MAMBOSU="${WITH_MAMBOSU:-false}"

case "${LOCALVERSION:-}" in
  auto)
    echo "[ERR] LOCALVERSION=auto 会换成真实提交号，vendor 里 42 个 .ko 的 vermagic 立刻对不上。" >&2
    echo "      要么 unset LOCALVERSION，要么显式给成 $FIXED_LOCALVERSION。" >&2
    exit 1
    ;;
  "")
    export LOCALVERSION="$FIXED_LOCALVERSION"
    ;;
  *)
    if [ "$LOCALVERSION" != "$FIXED_LOCALVERSION" ]; then
      echo "[WARN] LOCALVERSION=$LOCALVERSION 与出货值 $FIXED_LOCALVERSION 不同，模块会配不上。" >&2
    fi
    ;;
esac

# ---- 2. 定位 kernel-build-scripts --------------------------------
if [ -f "$HERE/../scripts/env.sh" ]; then
  SCRIPTS_DIR="$(cd "$HERE/.." && pwd)"
elif [ -f "$PWD/scripts/env.sh" ]; then
  SCRIPTS_DIR="$PWD"
elif [ -n "${SCRIPTS_DIR:-}" ] && [ -f "$SCRIPTS_DIR/scripts/env.sh" ]; then
  SCRIPTS_DIR="$(cd "$SCRIPTS_DIR" && pwd)"
else
  echo "[ERR] 找不到 kernel-build-scripts 的 scripts/env.sh。" >&2
  echo "      把本脚本放到该仓库根目录，或 export SCRIPTS_DIR=/path/to/kernel-build-scripts" >&2
  exit 1
fi

# shellcheck disable=SC1091
source "$SCRIPTS_DIR/scripts/env.sh"

MODULES_OUT="${MODULES_OUT:-$SCRIPTS_DIR/out-modules}"
MODULES_STAGE="$SCRIPTS_DIR/.modules-stage"

echo "=== 配置"
echo "    仓库      : $SCRIPTS_DIR"
echo "    内核源码  : $KERNEL_DIR"
echo "    工具链    : $CLANG_DIR"
echo "    版本串    : $KERNEL_BASE_VERSION  LOCALVERSION=$LOCALVERSION"
echo "    MamboSU   : $WITH_MAMBOSU"

# ---- 3. 先出 Image（复用上游逻辑：补丁版本号、修 LINUX_COMPILER、防呆检查）----
cd "$SCRIPTS_DIR"
bash scripts/build.sh

# ---- 4. 再出模块 --------------------------------------------------
echo ""
echo "=== 编译模块（make modules）"
export PATH="$CLANG_DIR/bin:$PATH"
cd "$KERNEL_DIR"

# shellcheck disable=SC2086
make ${MAKE_ARGS} -j"$JOBS" modules

echo ""
echo "=== 收集模块（modules_install 到临时目录，再摊平）"
rm -rf "$MODULES_STAGE"
# shellcheck disable=SC2086
make ${MAKE_ARGS} INSTALL_MOD_PATH="$MODULES_STAGE" INSTALL_MOD_STRIP=0 modules_install

rm -rf "$MODULES_OUT"
mkdir -p "$MODULES_OUT"
find "$MODULES_STAGE/lib/modules" -name '*.ko' -print0 2>/dev/null \
  | while IFS= read -r -d '' f; do cp -f "$f" "$MODULES_OUT/"; done
rm -rf "$MODULES_STAGE"

RELEASE="$(cat "$OUT_DIR/include/config/kernel.release" 2>/dev/null || echo unknown)"
COUNT="$(find "$MODULES_OUT" -name '*.ko' | wc -l | tr -d ' ')"
{
  echo "release=$RELEASE"
  echo "count=$COUNT"
  echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "mambosu=$WITH_MAMBOSU"
} > "$MODULES_OUT/BUILD_INFO.txt"

echo ""
echo "=== 产物"
ls -lh "$KERNEL_DIR/$OUT_DIR/arch/arm64/boot/Image"
echo "    模块 $COUNT 个 → $MODULES_OUT （release=$RELEASE）"

if [ -n "${VERIFY_VENDOR_IMG:-}" ]; then
  echo ""
  echo "=== 与 ROM 的模块清单自检"
  python3 "$HERE/verify_modules.py" \
    --vendor-img "$VERIFY_VENDOR_IMG" \
    --built "$MODULES_OUT" \
    --release "$RELEASE" \
    --json "$MODULES_OUT/verify.json" || {
      echo "" >&2
      echo "[ERR] 自检没通过：别急着刷，先按上面的提示处理。" >&2
      exit 2
    }
fi

cat <<EOF

=== 下一步
  1) 只刷内核：cd $SCRIPTS_DIR && bash scripts/pack.sh
  2) 要连模块一起换：python3 $HERE/pack_modules_zip.py \\
       --built $MODULES_OUT --release "$RELEASE"
     然后把生成的 zip 当 Magisk / MamboSU 模块刷入（systemless 覆盖 /vendor/lib/modules）
EOF
