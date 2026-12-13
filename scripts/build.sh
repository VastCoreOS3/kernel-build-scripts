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

# 各 KSU 分支的集成方式一致：跑上游 setup.sh（把 kernel/ 挂进 drivers/），再打开对应 config
install_ksu() {
  local label="$1" url="$2" ref="$3"
  shift 3
  log "集成 $label（@ $ref）"
  rm -rf KernelSU
  curl -LSs "$url" | bash -s "$ref"
  if [ "$#" -gt 0 ]; then
    scripts/config --file "arch/arm64/configs/$DEFCONFIG" "$@"
  fi
}

case "$KSU_TYPE" in
  mambosu)
    install_ksu "MamboSU（hookless）" "$MAMBOSU_SETUP_URL" "$MAMBOSU_BRANCH" \
      -e KSU -e KSU_TAMPER_SYSCALL_TABLE
    ;;
  official)
    # 官方 KSU 的 Kconfig 依赖 KPROBES && EXT4_FS；本 defconfig 没有 KPROBES，必须一并打开
    install_ksu "官方 KernelSU" "$KSU_SETUP_URL" "$KSU_REF" -e KSU -e KPROBES
    ;;
  bakasu)
    # BakaSU 把 hooking 方式做成了 choice：默认 KSU_TRACEPOINT_HOOK 只支持 GKI2(5.10+)，
    # 4.19 非 GKI 必须切到 KSU_MANUAL_HOOK，否则编出来的内核没有可用的 syscall hook
    install_ksu "BakaSU" "$BAKASU_SETUP_URL" "$BAKASU_REF" -e KSU \
      -e KSU_MANUAL_HOOK -d KSU_TRACEPOINT_HOOK
    ;;
  sukisu)
    install_ksu "SukiSU" "$SUKISU_SETUP_URL" "$SUKISU_REF" -e KSU -e KPROBES
    ;;
  none)
    log "KSU_TYPE=none，编纯净版"
    ;;
  *)
    echo "[ERR] KSU_TYPE 只能是 mambosu / official / bakasu / sukisu / none，实际：$KSU_TYPE" >&2
    exit 1
    ;;
esac

if [ "$WITH_SUSFS" = "true" ]; then
  if [ ! -f "$SUSFS_PATCH" ] || [ ! -d "$REPO_ROOT/susfs/tree" ]; then
    echo "[ERR] SUSFS 文件缺失：$SUSFS_PATCH 或 $REPO_ROOT/susfs/tree" >&2
    exit 1
  fi
  log "复制 SUSFS 源文件（fs/susfs.c、include/linux/susfs*.h）"
  cp -a "$REPO_ROOT/susfs/tree/." "$KERNEL_DIR/" || {
    echo "[ERR] 复制 SUSFS 源文件失败" >&2; exit 1
  }
  if grep -q 'CONFIG_KSU_SUSFS' fs/Makefile; then
    echo "[SKIP] 内核已含 SUSFS 补丁"
  else
    log "打 SUSFS 内核补丁（$(basename "$SUSFS_PATCH")）"
    # -F0：不允许任何模糊匹配，一处打不上立刻失败，避免半套补丁进内核
    if ! patch -p1 -F0 --forward --batch < "$SUSFS_PATCH"; then
      echo "[ERR] SUSFS 内核补丁未能干净套用，请先 rebase 到当前内核版本" >&2
      exit 1
    fi
  fi
  # KSU 侧必须自己能认 SUSFS（内置开关），否则内核有了接口也没人调用
  if [ "$KSU_TYPE" = "bakasu" ]; then
    if grep -q 'config KSU_SUSFS' KernelSU/kernel/Kconfig 2>/dev/null; then
      scripts/config --file "arch/arm64/configs/$DEFCONFIG" -e KSU_SUSFS
      echo "[OK] 已打开 KSU_SUSFS（BakaSU 内置）"
    else
      echo "[ERR] 当前 BakaSU 版本没有内置 KSU_SUSFS，请用 BAKASU_REF>=v4.2.0-rc1" >&2
      exit 1
    fi
  elif [ "$KSU_TYPE" != "none" ] && [ -z "$SUSFS_KSU_PATCH" ]; then
    echo "[ERR] KSU_TYPE=$KSU_TYPE 没有内置 SUSFS，且未提供 SUSFS_KSU_PATCH" >&2
    echo "      可用组合：ksu=bakasu（内置 SUSFS）或 ksu=none（只给内核打补丁）" >&2
    exit 1
  fi

  if [ -n "$SUSFS_KSU_PATCH" ]; then
    log "打 KSU 侧 SUSFS 补丁（$(basename "$SUSFS_KSU_PATCH")）"
    if ! ( cd KernelSU && patch -p1 -F0 --forward --batch < "$SUSFS_KSU_PATCH" ); then
      echo "[ERR] KSU 侧 SUSFS 补丁套用失败（多半是 KSU 版本不匹配）" >&2
      exit 1
    fi
  elif [ "$KSU_TYPE" != "none" ] && [ "$KSU_TYPE" != "bakasu" ]; then
    echo "[WARN] 未提供 SUSFS_KSU_PATCH：内核有了 SUSFS 接口，但 KSU 无法调用" >&2
  fi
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
