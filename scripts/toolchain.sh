#!/usr/bin/env bash
# 下载并解压 proton-clang，打印版本；CI 下同时写入 $GITHUB_PATH
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

mkdir -p "$TOOLCHAIN_ROOT"
cd "$TOOLCHAIN_ROOT"

if [ ! -x "$CLANG_DIR/bin/clang" ]; then
  log "下载 proton-clang $PROTON_TAG"
  wget -q --show-progress \
    "https://github.com/kdrag0n/proton-clang/archive/refs/tags/$PROTON_TAG.tar.gz" \
    -O proton-clang.tar.gz
  tar -xzf proton-clang.tar.gz
  rm -f proton-clang.tar.gz
else
  log "proton-clang $PROTON_TAG 已存在，跳过下载"
fi

export PATH="$CLANG_DIR/bin:$PATH"

log "工具链版本"
clang --version
( aarch64-linux-gnu-ld --version || true ) | head -1
( arm-linux-gnueabi-ld --version || true ) | head -1

if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$CLANG_DIR/bin" >> "$GITHUB_PATH"
fi
