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

if [ "$WITH_MAMBOSU" = "true" ] && [ "$WITH_KSU" = "true" ]; then
  err "WITH_MAMBOSU 与 WITH_KSU 不能同时开：两者都往 drivers/ 注入 kernelsu，只会互相打架"
  echo "      留一个跑：WITH_MAMBOSU=true 走 MamboSU，WITH_KSU=true 走 KernelSU" >&2
  exit 1
fi

if [ "$WITH_MAMBOSU" = "true" ]; then
  log "集成 MamboSU（hookless）"
  rm -rf KernelSU
  curl -LSs "$MAMBOSU_SETUP_URL" | bash -s "$MAMBOSU_BRANCH"
  scripts/config --file "arch/arm64/configs/$DEFCONFIG" \
    -e KSU -e KSU_TAMPER_SYSCALL_TABLE
elif [ "$WITH_KSU" = "true" ]; then
  log "集成 KernelSU（$KSU_REPO@$KSU_REF）"
  bash "$SCRIPT_DIR/ksu.sh"
else
  log "WITH_MAMBOSU=false 且 WITH_KSU=false，编纯净版"
fi

log "固定内核版本号（${KERNEL_BASE_VERSION:-保持自带}）"
python3 "$SCRIPT_DIR/patch_version.py" "$KERNEL_DIR"

log "固定 LINUX_COMPILER 字符串"
python3 "$SCRIPT_DIR/patch_mkcompile_h.py" "$KERNEL_DIR"
sh -n scripts/mkcompile_h

# 4.19 的 scripts/mkcompile_h 只认 KBUILD_COMPILER_STRING（没有 KBUILD_LINKER_STRING）
KBUILD_COMPILER_STRING="$(clang --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//')"
export KBUILD_COMPILER_STRING

log "编译信息"
say "内核版本     : ${KERNEL_BASE_VERSION:-内核自带}"
say "内核提交     : $KERNEL_COMMIT"
say "MamboSU      : $WITH_MAMBOSU"
say "KernelSU     : $WITH_KSU"
if [ "$WITH_KSU" = "true" ]; then
  say "KSU ref      : $KSU_REPO@$(cat "$KERNEL_DIR/.ksu_sha" 2>/dev/null || echo unknown)"
fi
say "LOCALVERSION : $LOCALVERSION"
say "Compiler     : $KBUILD_COMPILER_STRING"

T0=$SECONDS

log "生成配置（$DEFCONFIG）"
# shellcheck disable=SC2086
if ! make ${MAKE_ARGS} "$DEFCONFIG" 2>&1 | ts_filter | tee -a build.log; then
  err "生成配置失败，见 build.log"
  exit 1
fi
echo "[time] defconfig: $((SECONDS - T0))s" | tee -a build.log

if [ "$WITH_MAMBOSU" = "true" ] || [ "$WITH_KSU" = "true" ]; then
  if grep -q "^CONFIG_KSU=y" "$OUT_DIR/.config"; then
    echo "[OK] CONFIG_KSU=y 已生效" | tee -a build.log
  else
    err "CONFIG_KSU 没进 .config：Kconfig 依赖没满足，编出来不会带 root"
    exit 1
  fi
fi

# KPROBES 是 KernelSU 特有前提：MamboSU 走 hookless（不依赖 kprobe），不能一起查
if [ "$WITH_KSU" = "true" ]; then
  if grep -q "^CONFIG_KPROBES=y" "$OUT_DIR/.config"; then
    echo "[OK] CONFIG_KPROBES=y 已生效" | tee -a build.log
  else
    err "CONFIG_KPROBES 没进 .config：4.19 非 GKI 上 KSU 靠 kprobe 挂载，没有它等于空壳"
    exit 1
  fi
  if grep -q "^CONFIG_KPROBE_EVENTS=y" "$OUT_DIR/.config"; then
    echo "[OK] CONFIG_KPROBE_EVENTS=y 已生效" | tee -a build.log
  else
    echo "[WARN] CONFIG_KPROBE_EVENTS 未开，不影响 KSU 主流程" | tee -a build.log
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
