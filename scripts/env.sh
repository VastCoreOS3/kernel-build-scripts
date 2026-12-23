#!/usr/bin/env bash
# 公共变量与默认值。所有脚本通过 source 引入本文件。
# 每个变量都可以用同名环境变量覆盖，便于本地与 CI 复用。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# ---------- 内核源码 ----------
# CI 里由 workflow 把内核仓库 checkout 到 ./kernel；本地可 export KERNEL_DIR=/path/to/kernel
KERNEL_DIR="${KERNEL_DIR:-$REPO_ROOT/kernel}"

# ---------- 工具链（proton-clang） ----------
PROTON_TAG="${PROTON_TAG:-20210522}"
TOOLCHAIN_ROOT="${TOOLCHAIN_ROOT:-$REPO_ROOT/.toolchain}"
# 本地预置的 tar.gz 与对应 .sha256 放这里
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

# CROSS_COMPILE_COMPAT 不能省：defconfig 里 CONFIG_COMPAT_VDSO=y，
# arch/arm64/kernel/vdso32 用 $(CROSS_COMPILE_COMPAT)gcc 编 32 位 vdso
MAKE_ARGS="ARCH=arm64 O=$OUT_DIR CC=clang \
  CROSS_COMPILE=aarch64-linux-gnu- \
  CROSS_COMPILE_COMPAT=arm-linux-gnueabi- \
  CLANG_TRIPLE=aarch64-linux-gnu-"

# ---------- AnyKernel3 ----------
# AnyKernel3 已入库，打包全程离线；缺了就报错，不去网上找
SRC_AK="${SRC_AK:-$REPO_ROOT/anykernel3}"
AK_DIR="${AK_DIR:-$REPO_ROOT/.anykernel}"

# ---------- KSU（MamboSU，可选） ----------
WITH_MAMBOSU="${WITH_MAMBOSU:-false}"
MAMBOSU_SETUP_URL="${MAMBOSU_SETUP_URL:-https://raw.githubusercontent.com/VastCoreOS3/MamboSU/xxksu/kernel/setup.sh}"
MAMBOSU_BRANCH="${MAMBOSU_BRANCH:-xxksu}"

# ---------- KernelSU（tiann / 社区 fork，可选） ----------
# 与 WITH_MAMBOSU 互斥：两者都往 drivers/ 注入 kernelsu，同时开会直接报错退出
WITH_KSU="${WITH_KSU:-false}"
# 本内核是 4.19.325 非 GKI，只能选仍保留 kprobe 挂载路径的 ref：
#   KOWX712/KernelSU@master —— 社区分支，kernel/Kconfig 仍是 depends on KPROBES && EXT4_FS
#   tiann/KernelSU@v0.9.5   —— 官方最后支持非 GKI 的版本；tiann@main 走 GKI/BTF，4.19 上不可用
KSU_REPO="${KSU_REPO:-KOWX712/KernelSU}"
KSU_REF="${KSU_REF:-master}"
KSU_CONFIG="${KSU_CONFIG:-$REPO_ROOT/configs/ksu.config}"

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
