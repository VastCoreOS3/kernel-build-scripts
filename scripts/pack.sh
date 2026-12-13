#!/usr/bin/env bash
# 用 AnyKernel3（仓库内 anykernel3/ 优先，否则 clone）把 Image 打成可刷入 zip
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

IMAGE="$KERNEL_DIR/$OUT_DIR/arch/arm64/boot/Image"
if [ ! -f "$IMAGE" ]; then
  echo "[ERR] 找不到 $IMAGE，请先跑 scripts/build.sh" >&2
  exit 1
fi

rm -rf "$AK_DIR"

if [ -f "$SRC_AK/anykernel.sh" ]; then
  log "使用仓库内 anykernel3/（离线）"
  mkdir -p "$AK_DIR"
  ( cd "$SRC_AK" && tar -cf - --exclude=.git . ) | ( cd "$AK_DIR" && tar -xf - )
else
  log "anykernel3/ 不存在，clone $AK_REPO（$AK_BRANCH @ ${AK_COMMIT:0:8}）"
  git clone -q -b "$AK_BRANCH" "$AK_REPO" "$AK_DIR"
  if ! git -C "$AK_DIR" checkout -q "$AK_COMMIT" 2>/dev/null; then
    git -C "$AK_DIR" fetch -q origin "$AK_COMMIT"
    git -C "$AK_DIR" checkout -q "$AK_COMMIT"
  fi
fi

KERNEL_SHORT="$(git -C "$KERNEL_DIR" rev-parse --short=8 HEAD 2>/dev/null || echo unknown)"
ZIP_NAME="${ZIP_NAME:-Kernel_MIUI_alioth_$(date +%Y%m%d_%H%M%S)_anykernel3_$KERNEL_SHORT.zip}"

log "打包 $ZIP_NAME"
mkdir -p "$AK_DIR/kernels"
cp "$IMAGE" "$AK_DIR/kernels/Image"
rm -f "$REPO_ROOT/$ZIP_NAME"
( cd "$AK_DIR" && zip -r9 "$REPO_ROOT/$ZIP_NAME" . -x '.git/*' > /dev/null )

ls -lh "$REPO_ROOT/$ZIP_NAME"
