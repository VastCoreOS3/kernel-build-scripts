#!/usr/bin/env bash
# 公共变量与默认值。所有脚本通过 source 引入本文件。
# 每个变量都可以用同名环境变量覆盖，便于本地与 CI 复用。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# ---------- 内核源码 ----------
# CI 里由 workflow 把内核仓库 checkout 到 ./kernel；本地可 export KERNEL_DIR=/path/to/kernel
KERNEL_DIR="${KERNEL_DIR:-$REPO_ROOT/kernel}"
KERNEL_REPO_URL="${KERNEL_REPO_URL:-https://github.com/VastCoreOS3/kernel_xiaomi_sm8250_mod.git}"
KERNEL_REF="${KERNEL_REF:-android15-lineage22-mod}"

# ---------- 工具链 ----------
PROTON_TAG="${PROTON_TAG:-20210522}"
TOOLCHAIN_ROOT="${TOOLCHAIN_ROOT:-$REPO_ROOT/.toolchain}"
CLANG_DIR="${CLANG_DIR:-$TOOLCHAIN_ROOT/proton-clang/proton-clang-$PROTON_TAG}"

# ---------- 编译参数 ----------
OUT_DIR="${OUT_DIR:-out}"
DEFCONFIG="${DEFCONFIG:-alioth_defconfig}"
JOBS="${JOBS:-$(nproc --all 2>/dev/null || echo 4)}"

MAKE_ARGS="ARCH=arm64 SUBARCH=arm64 O=$OUT_DIR CC=clang \
  CROSS_COMPILE=aarch64-linux-gnu- \
  CROSS_COMPILE_ARM32=arm-linux-gnueabi- \
  CROSS_COMPILE_COMPAT=arm-linux-gnueabi- \
  CLANG_TRIPLE=aarch64-linux-gnu-"

# ---------- KSU（MamboSU，可选） ----------
WITH_MAMBOSU="${WITH_MAMBOSU:-false}"
MAMBOSU_SETUP_URL="${MAMBOSU_SETUP_URL:-https://raw.githubusercontent.com/VastCoreOS3/KernelSU/xxksu/kernel/setup.sh}"
MAMBOSU_BRANCH="${MAMBOSU_BRANCH:-xxksu}"

# ---------- 版本号 ----------
KERNEL_COMMIT="$(git -C "$KERNEL_DIR" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
# 默认 -g<12 位提交号>，与 uname -r 后缀一致；需要自定义就 export LOCALVERSION=...
LOCALVERSION="${LOCALVERSION:--g$KERNEL_COMMIT}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-pangu-build-component-vendor-727090-8pdx4-w2b4x-lb74b}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-builder}"

log() { printf '\n=== %s ===\n' "$*"; }
