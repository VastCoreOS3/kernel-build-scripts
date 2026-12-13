#!/usr/bin/env bash
# 生成配置 + 编译内核（可选集成 MamboSU），产出 $KERNEL_DIR/$OUT_DIR/arch/arm64/boot/Image
set -o pipefail
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

# 给日志每行加 [HH:MM:SS] 前缀，便于事后定位卡在哪一步
ts_filter() { perl -MPOSIX -pe 'BEGIN{$|=1} $_ = strftime("[%H:%M:%S] ", localtime()) . $_'; }

if [ ! -d "$KERNEL_DIR" ]; then
  echo "[ERR] 内核源码目录不存在：$KERNEL_DIR" >&2
  echo "      本地请先 git clone 内核仓库到该目录，或 export KERNEL_DIR=..." >&2
  exit 1
fi

export PATH="$CLANG_DIR/bin:$PATH"
if ! command -v clang >/dev/null 2>&1; then
  echo "[ERR] 找不到 clang，请先跑 scripts/toolchain.sh" >&2
  exit 1
fi

cd "$KERNEL_DIR"

# 所有脚本级信息都同时写进 build.log，产物自带完整上下文（否则 artifact 里只有 make 输出）
: > build.log
log() { printf '\n=== %s ===\n' "$*" | tee -a build.log; }
say() { echo "$@" | tee -a build.log; }
err() { echo "[ERR] $*" | tee -a build.log >&2; }

if [ "$WITH_MAMBOSU" = "true" ]; then
  log "集成 MamboSU（hookless）"
  rm -rf KernelSU
  curl -LSs "$MAMBOSU_SETUP_URL" | bash -s "$MAMBOSU_BRANCH"
  scripts/config --file "arch/arm64/configs/$DEFCONFIG" \
    -e KSU -e KSU_TAMPER_SYSCALL_TABLE
else
  log "WITH_MAMBOSU=false，编纯净版"
fi

log "固定内核版本号（${KERNEL_BASE_VERSION:-保持自带}）"
python3 "$SCRIPT_DIR/patch_version.py" "$KERNEL_DIR"

log "固定 LINUX_COMPILER 字符串"
python3 "$SCRIPT_DIR/patch_mkcompile_h.py" "$KERNEL_DIR"
sh -n scripts/mkcompile_h

KBUILD_COMPILER_STRING="$(clang --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//')"
KBUILD_LINKER_STRING="$(aarch64-linux-gnu-ld --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//' | sed 's/(compatible with [^)]*)//')"
export KBUILD_COMPILER_STRING KBUILD_LINKER_STRING

log "编译信息"
say "内核版本     : ${KERNEL_BASE_VERSION:-内核自带}"
say "内核提交     : $KERNEL_COMMIT"
say "MamboSU      : $WITH_MAMBOSU"
say "LOCALVERSION : $LOCALVERSION"
say "Compiler     : $KBUILD_COMPILER_STRING"
say "Linker       : $KBUILD_LINKER_STRING"

T0=$SECONDS

log "生成配置（$DEFCONFIG）"
# shellcheck disable=SC2086
if ! make ${MAKE_ARGS} "$DEFCONFIG" 2>&1 | ts_filter | tee -a build.log; then
  err "生成配置失败，见 build.log"
  exit 1
fi
echo "[time] defconfig: $((SECONDS - T0))s" | tee -a build.log

if [ "$WITH_MAMBOSU" = "true" ]; then
  if grep -q "^CONFIG_KSU=y" "$OUT_DIR/.config"; then
    echo "[OK] CONFIG_KSU=y 已生效" | tee -a build.log
  else
    err "CONFIG_KSU 没进 .config：Kconfig 依赖没满足，编出来不会带 root"
    exit 1
  fi
fi

log "编译（-j$JOBS）"
T1=$SECONDS
# 只编 Image：不建 modules，随即可打包（AnyKernel3 只刷 boot 分区 Image）
# shellcheck disable=SC2086
if ! make ${MAKE_ARGS} -j"$JOBS" Image 2>&1 | ts_filter | tee -a build.log; then
  err "编译失败，见 build.log"
  exit 1
fi
echo "[time] build: $((SECONDS - T1))s" | tee -a build.log

IMAGE="$OUT_DIR/arch/arm64/boot/Image"
if [ ! -f "$IMAGE" ]; then
  err "没有生成 $IMAGE"
  exit 1
fi

log "产物（总用时 $((SECONDS - T0))s）"
ls -lh "$IMAGE" | tee -a build.log
if [ -f "$OUT_DIR/include/config/kernel.release" ]; then
  say "uname -r     : $(cat "$OUT_DIR/include/config/kernel.release")"
fi
grep -i 'LINUX_COMPILER' "$OUT_DIR/include/generated/compile.h" || true
