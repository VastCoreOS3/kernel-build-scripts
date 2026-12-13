#!/usr/bin/env bash
# 公共变量与默认值。所有脚本通过 source 引入本文件。
# 每个变量都可以用同名环境变量覆盖，便于本地与 CI 复用。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# ---------- 内核源码 ----------
# CI 里由 workflow 把内核仓库 checkout 到 ./kernel；本地可 export KERNEL_DIR=/path/to/kernel
KERNEL_DIR="${KERNEL_DIR:-$REPO_ROOT/kernel}"
KERNEL_REPO_URL="${KERNEL_REPO_URL:-https://github.com/VastCoreOS3/Kernel_Xiaomi_SM8250_A15.git}"
KERNEL_REF="${KERNEL_REF:-android15-lineage22-mod}"

# ---------- 工具链（proton-clang） ----------
PROTON_TAG="${PROTON_TAG:-20210522}"
TOOLCHAIN_ROOT="${TOOLCHAIN_ROOT:-$REPO_ROOT/.toolchain}"
# 本地预置的 tar.gz 放这里；vendor-deps 算出的 sha256 也提交在这
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$REPO_ROOT/toolchains}"
TARBALL_NAME="proton-clang-$PROTON_TAG.tar.gz"
CLANG_DIR="${CLANG_DIR:-$TOOLCHAIN_ROOT/proton-clang-$PROTON_TAG}"

# 下载源优先级：本仓库 Release 资产 > 自家 fork > 原作者
MIRROR_REPO="${MIRROR_REPO:-VastCoreOS3/kernel-build-scripts}"
RELEASE_TAG="${RELEASE_TAG:-toolchain-$PROTON_TAG}"
PROTON_FORK="${PROTON_FORK:-VastCoreOS3/proton-clang}"
PROTON_UPSTREAM="${PROTON_UPSTREAM:-kdrag0n/proton-clang}"

# ---------- 编译参数 ----------
OUT_DIR="${OUT_DIR:-out}"
DEFCONFIG="${DEFCONFIG:-alioth_defconfig}"
JOBS="${JOBS:-$(nproc --all 2>/dev/null || echo 4)}"

MAKE_ARGS="ARCH=arm64 SUBARCH=arm64 O=$OUT_DIR CC=clang \
  CROSS_COMPILE=aarch64-linux-gnu- \
  CROSS_COMPILE_ARM32=arm-linux-gnueabi- \
  CROSS_COMPILE_COMPAT=arm-linux-gnueabi- \
  CLANG_TRIPLE=aarch64-linux-gnu-"

# ---------- AnyKernel3 ----------
# 优先用仓库内的 anykernel3/（就不再联网）；没有才 clone
SRC_AK="${SRC_AK:-$REPO_ROOT/anykernel3}"
AK_DIR="${AK_DIR:-$REPO_ROOT/.anykernel}"
AK_REPO="${AK_REPO:-https://github.com/VastCoreOS3/AnyKernel3.git}"
AK_BRANCH="${AK_BRANCH:-kona}"
AK_COMMIT="${AK_COMMIT:-1ae369a5004c1a577e9d1aa68f49d0c4f8627fc6}"

# ---------- Root 方案（KSU） ----------
# KSU_TYPE: mambosu（MamboSU，hookless）| official（tiann/KernelSU）| none（纯净）
KSU_TYPE="${KSU_TYPE:-none}"
# 兼容旧变量
if [ "${WITH_MAMBOSU:-false}" = "true" ]; then KSU_TYPE="mambosu"; fi
export KSU_TYPE

MAMBOSU_SETUP_URL="${MAMBOSU_SETUP_URL:-https://raw.githubusercontent.com/VastCoreOS3/KernelSU/xxksu/kernel/setup.sh}"
MAMBOSU_BRANCH="${MAMBOSU_BRANCH:-xxksu}"

# 以下 KSU 分支：脚本与代码都钉到同一个 tag，避免上游 main 变动导致构建结果漂移
# 官方 KernelSU
KSU_REF="${KSU_REF:-v3.3.2}"
KSU_SETUP_URL="${KSU_SETUP_URL:-https://raw.githubusercontent.com/tiann/KernelSU/$KSU_REF/kernel/setup.sh}"
# BakaSU
BAKASU_REF="${BAKASU_REF:-v4.2.0-rc3}"  # rc1 起内置 KSU_SUSFS 开关
BAKASU_SETUP_URL="${BAKASU_SETUP_URL:-https://raw.githubusercontent.com/Baka-SU/BakaSU/$BAKASU_REF/kernel/setup.sh}"
# SukiSU
SUKISU_REF="${SUKISU_REF:-v3.0.0}"
SUKISU_SETUP_URL="${SUKISU_SETUP_URL:-https://raw.githubusercontent.com/SukiSU-Ultra/SukiSU-Ultra/$SUKISU_REF/kernel/setup.sh}"

# ---------- SUSFS（可选，需配合 KSU） ----------
# 内核侧补丁是本仓库自带的（已按 alioth 源码 rebase，-F0 可 100% 干净套用）
WITH_SUSFS="${WITH_SUSFS:-false}"
SUSFS_PATCH="${SUSFS_PATCH:-$REPO_ROOT/susfs/50_add_susfs_in_kernel-4.19.patch}"
# KSU 侧补丁：把 SUSFS 的能力接到 KernelSU。留空则只给内核打补丁（SUSFS 功能无法被 KSU 调用）
SUSFS_KSU_PATCH="${SUSFS_KSU_PATCH:-}"
export WITH_SUSFS SUSFS_PATCH SUSFS_KSU_PATCH

# ---------- 版本号 ----------
KERNEL_COMMIT="$(git -C "$KERNEL_DIR" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"

# 对外报的内核主版本号。内核代码实际是 4.19.325，这里统一改写成 4.19.157
# （由 patch_version.py 改 Makefile 顶部；设成空字符串则保留内核自带版本号）
KERNEL_BASE_VERSION="${KERNEL_BASE_VERSION:-4.19.157}"
export KERNEL_BASE_VERSION

# uname -r 固定为 4.19.<SUBLEVEL>-perf-g92c089fc2d37：-perf 来自 defconfig 的 CONFIG_LOCALVERSION，
# 后面这段由本变量提供。刻意写死，让版本串与历史构建保持一致。
#   想跟随真实提交号：export LOCALVERSION=auto
#   想完全自定义：    export LOCALVERSION=-g你的后缀
FIXED_LOCALVERSION="${FIXED_LOCALVERSION:--g92c089fc2d37}"
case "${LOCALVERSION:-}" in
  auto) LOCALVERSION="-g$KERNEL_COMMIT" ;;
  "")   LOCALVERSION="$FIXED_LOCALVERSION" ;;
esac
# 必须 export：scripts/setlocalversion 只从环境变量读它。没导出时它认为“没指定 LOCALVERSION”，
# 会走 CONFIG_LOCALVERSION_AUTO=n 的兜底分支，把版本号变成 4.19.x-perf+（丢掉提交号，只留加号）。
export LOCALVERSION
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-pangu-build-component-vendor-727090-8pdx4-w2b4x-lb74b}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-builder}"

log() { printf '\n=== %s ===\n' "$*"; }
