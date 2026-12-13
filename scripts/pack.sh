#!/usr/bin/env bash
# 用 AnyKernel3（kona 分支）把 Image 打成可刷入 zip，产物输出到本仓库根目录
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

IMAGE="$KERNEL_DIR/$OUT_DIR/arch/arm64/boot/Image"
if [ ! -f "$IMAGE" ]; then
  echo "[ERR] 找不到 $IMAGE，请先跑 scripts/build.sh" >&2
  exit 1
fi

AK_REPO="${AK_REPO:-https://github.com/liyafe1997/AnyKernel3.git}"
AK_BRANCH="${AK_BRANCH:-kona}"
AK_COMMIT="${AK_COMMIT:-1ae369a5004c1a577e9d1aa68f49d0c4f8627fc6}"
AK_DIR="${AK_DIR:-$REPO_ROOT/.anykernel}"

if [ ! -d "$AK_DIR/.git" ]; then
  log "克隆 AnyKernel3（$AK_BRANCH）"
  rm -rf "$AK_DIR"
  git clone -q -b "$AK_BRANCH" "$AK_REPO" "$AK_DIR"
fi

if ! git -C "$AK_DIR" checkout -q "$AK_COMMIT" 2>/dev/null; then
  git -C "$AK_DIR" fetch -q origin "$AK_COMMIT"
  git -C "$AK_DIR" checkout -q "$AK_COMMIT"
fi

KERNEL_SHORT="$(git -C "$KERNEL_DIR" rev-parse --short=8 HEAD)"
ZIP_NAME="${ZIP_NAME:-Kernel_MIUI_alioth_$(date +%Y%m%d_%H%M%S)_anykernel3_$KERNEL_SHORT.zip}"

log "打包 $ZIP_NAME"
mkdir -p "$AK_DIR/kernels"
cp "$IMAGE" "$AK_DIR/kernels/Image"
rm -f "$REPO_ROOT/$ZIP_NAME"
( cd "$AK_DIR" && zip -r9 "$REPO_ROOT/$ZIP_NAME" . -x '.git/*' > /dev/null )

ls -lh "$REPO_ROOT/$ZIP_NAME"
