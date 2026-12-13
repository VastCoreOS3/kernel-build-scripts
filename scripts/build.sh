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

case "$KSU_TYPE" in
  mambosu)
    log "集成 MamboSU（hookless，$MAMBOSU_BRANCH）"
    rm -rf KernelSU
    curl -LSs "$MAMBOSU_SETUP_URL" | bash -s "$MAMBOSU_BRANCH"
    scripts/config --file "arch/arm64/configs/$DEFCONFIG" \
      -e KSU -e KSU_TAMPER_SYSCALL_TABLE
    ;;
  official)
    log "集成官方 KernelSU（tiann/KernelSU @ $KSU_REF）"
    rm -rf KernelSU
    curl -LSs "$KSU_SETUP_URL" | bash -s "$KSU_REF"
    # 官方 KSU 的 Kconfig 依赖 KPROBES && EXT4_FS；本 defconfig 没有 KPROBES，必须一并打开，
    # 否则 CONFIG_KSU 会被 Kconfig 静默丢弃，编出来是个没有 root 的“假 KSU”内核。
    scripts/config --file "arch/arm64/configs/$DEFCONFIG" -e KSU -e KPROBES
    ;;
  none)
    log "KSU_TYPE=none，编纯净版"
    ;;
  *)
    echo "[ERR] KSU_TYPE 只能是 mambosu / official / none，实际：$KSU_TYPE" >&2
    exit 1
    ;;
esac

log "固定内核版本号（${KERNEL_BASE_VERSION:-保持自带}）"
python3 "$SCRIPT_DIR/patch_version.py" "$KERNEL_DIR"

log "固定 LINUX_COMPILER 字符串"
python3 "$SCRIPT_DIR/patch_mkcompile_h.py" "$KERNEL_DIR"
sh -n scripts/mkcompile_h

KBUILD_COMPILER_STRING="$(clang --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//')"
KBUILD_LINKER_STRING="$(aarch64-linux-gnu-ld --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//' | sed 's/(compatible with [^)]*)//')"
export KBUILD_COMPILER_STRING KBUILD_LINKER_STRING

log "编译信息"
echo "内核版本     : ${KERNEL_BASE_VERSION:-内核自带}"
echo "内核提交     : $KERNEL_COMMIT"
echo "KSU 方案     : $KSU_TYPE"
echo "LOCALVERSION : $LOCALVERSION"
echo "Compiler     : $KBUILD_COMPILER_STRING"
echo "Linker       : $KBUILD_LINKER_STRING"

: > build.log

T0=$SECONDS

log "生成配置（$DEFCONFIG）"
# shellcheck disable=SC2086
if ! make ${MAKE_ARGS} "$DEFCONFIG" 2>&1 | ts_filter | tee -a build.log; then
  echo "[ERR] 生成配置失败，见 build.log" >&2
  exit 1
fi
echo "[time] defconfig: $((SECONDS - T0))s" | tee -a build.log

if [ "$KSU_TYPE" != "none" ]; then
  if grep -q "^CONFIG_KSU=y" "$OUT_DIR/.config"; then
    echo "[OK] CONFIG_KSU=y 已生效（$KSU_TYPE）" | tee -a build.log
  else
    echo "[ERR] CONFIG_KSU 没进 .config：Kconfig 依赖没满足，编出来不会带 root" >&2
    exit 1
  fi
fi

log "编译（-j$JOBS）"
T1=$SECONDS
# 只编 Image：不建 modules，随即可打包（AnyKernel3 只刷 boot 分区 Image）
# shellcheck disable=SC2086
if ! make ${MAKE_ARGS} -j"$JOBS" Image 2>&1 | ts_filter | tee -a build.log; then
  echo "[ERR] 编译失败，见 build.log" >&2
  exit 1
fi
echo "[time] build: $((SECONDS - T1))s" | tee -a build.log

IMAGE="$OUT_DIR/arch/arm64/boot/Image"
if [ ! -f "$IMAGE" ]; then
  echo "[ERR] 没有生成 $IMAGE" >&2
  exit 1
fi

log "产物（总用时 $((SECONDS - T0))s）"
ls -lh "$IMAGE"
if [ -f "$OUT_DIR/include/config/kernel.release" ]; then
  echo "uname -r     : $(cat "$OUT_DIR/include/config/kernel.release")"
fi
grep -i 'LINUX_COMPILER' "$OUT_DIR/include/generated/compile.h" || true
