#!/usr/bin/env bash
# 把 KernelSU 注入内核源码树。
# 等价于 KernelSU 官方 kernel/setup.sh 的三步，但：可指定 ref（分支/tag/commit）、
# 单 ref 浅取不 clone 全量、幂等、可 --cleanup 回退、失败点明确。
#
# 用法：
#   bash scripts/ksu.sh              # 注入（$KSU_REPO@$KSU_REF）
#   bash scripts/ksu.sh --cleanup    # 撤销注入（软链、Makefile/Kconfig 条目、KernelSU 目录、defconfig 追加块）
#
# 依赖 env.sh 的：KERNEL_DIR / DEFCONFIG / KSU_REPO / KSU_REF / KSU_CONFIG
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

# env.sh 只提供 log；本脚本单独跑时也要有 say
say() { echo "$@"; }

[ -d "$KERNEL_DIR" ] || {
  echo "[ERR] 内核源码目录不存在：$KERNEL_DIR" >&2
  echo "      本地请先 clone 内核仓库到该目录，或 export KERNEL_DIR=..." >&2
  exit 1
}

cd "$KERNEL_DIR"

MARK_BEGIN="# ===== KernelSU BEGIN（scripts/ksu.sh，勿手改）====="
MARK_END="# ===== KernelSU END ====="

# ---------------- cleanup ----------------
if [ "${1:-}" = "--cleanup" ]; then
  log "撤销 KernelSU 注入"
  [ -L drivers/kernelsu ] && rm -f drivers/kernelsu && echo "[-] drivers/kernelsu 软链已删除"
  if grep -q 'CONFIG_KSU' drivers/Makefile 2>/dev/null; then
    sed -i '/obj-.*CONFIG_KSU.*kernelsu/d' drivers/Makefile
    echo "[-] drivers/Makefile 条目已删除"
  fi
  if grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig 2>/dev/null; then
    sed -i '/source "drivers\/kernelsu\/Kconfig"/d' drivers/Kconfig
    echo "[-] drivers/Kconfig 条目已删除"
  fi
  D="arch/arm64/configs/$DEFCONFIG"
  if [ -f "$D" ] && grep -qF "$MARK_BEGIN" "$D"; then
    python3 - "$D" "$MARK_BEGIN" "$MARK_END" <<'PY'
import sys
path, begin, end = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(path).read().splitlines(True)
out, skip = [], False
for ln in lines:
    if ln.rstrip('\n') == begin:
        skip = True
        # 顺手吃掉块前那个我们加的空行，保证 --cleanup 后与原始文件逐字节一致
        if out and out[-1].strip() == '':
            out.pop()
        continue
    if skip and ln.rstrip('\n') == end:
        skip = False
        continue
    if skip:
        continue
    out.append(ln)
open(path, 'w').write(''.join(out))
PY
    echo "[-] $DEFCONFIG 里的追加块已删除"
  fi
  rm -rf KernelSU .ksu_sha
  echo "[-] KernelSU 目录 / .ksu_sha 已删除"
  exit 0
fi

# ---------------- 1. 取源码 ----------------
log "拉取 KernelSU：$KSU_REPO@$KSU_REF"
rm -rf KernelSU
git init -q KernelSU
git -C KernelSU remote add origin "https://github.com/${KSU_REPO}.git"
# 单 ref 浅取：分支 / tag / commit 都支持；KOWX712/KernelSU 没有任何 tag，
# 所以绝不能用 `git describe --tags`（官方 setup.sh 在无参时会这么干并直接退出）
git -C KernelSU fetch -q --depth 1 origin "$KSU_REF"
git -C KernelSU checkout -q FETCH_HEAD
KSU_SHA="$(git -C KernelSU rev-parse --short=10 HEAD)"
say "KSU 提交：$KSU_SHA"

[ -f KernelSU/kernel/Kbuild ] || {
  echo "[ERR] 没有 KernelSU/kernel/Kbuild，KSU_REF=$KSU_REF 可能不对" >&2
  exit 1
}
[ -f KernelSU/kernel/Kconfig ] || {
  echo "[ERR] 没有 KernelSU/kernel/Kconfig，KSU_REF=$KSU_REF 可能不对" >&2
  exit 1
}

# ---------------- 2. 挂进 drivers/ ----------------
log "挂进 drivers/"
ln -sfn "$(realpath --relative-to=drivers KernelSU/kernel)" drivers/kernelsu
ls -l drivers/kernelsu

if grep -q 'kernelsu' drivers/Makefile; then
  echo "[SKIP] drivers/Makefile 已含 kernelsu"
else
  # 补一个换行（避免与上一行粘在一起），追加的行本身不带前导空行，--cleanup 后不留残留
  [ -n "$(tail -c1 drivers/Makefile)" ] && printf '\n' >> drivers/Makefile
  printf 'obj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
  echo "[OK] drivers/Makefile 追加 obj-\$(CONFIG_KSU) += kernelsu/"
fi

if grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig; then
  echo "[SKIP] drivers/Kconfig 已 source kernelsu"
else
  # 用 python 而不是 sed：drivers/Kconfig 只有结尾一个 endmenu，插在它前面
  python3 - <<'PY'
path = 'drivers/Kconfig'
src = open(path).read()
idx = src.rfind('endmenu')
assert idx > 0, 'drivers/Kconfig 里找不到 endmenu'
src = src[:idx] + 'source "drivers/kernelsu/Kconfig"\n' + src[idx:]
open(path, 'w').write(src)
PY
  echo "[OK] drivers/Kconfig 已 source kernelsu"
fi
say "$(tail -n 3 drivers/Kconfig)"

# ---------------- 3. 配置 ----------------
D="arch/arm64/configs/$DEFCONFIG"
[ -f "$D" ] || {
  echo "[ERR] 找不到 defconfig：$KERNEL_DIR/$D" >&2
  exit 1
}
[ -f "$KSU_CONFIG" ] || {
  echo "[ERR] 找不到 KSU 配置片段：$KSU_CONFIG" >&2
  exit 1
}

log "追加 KSU 配置到 $DEFCONFIG"
if grep -qF "$MARK_BEGIN" "$D"; then
  echo "[SKIP] $D 已含 KSU 追加块（要重来先跑 bash scripts/ksu.sh --cleanup）"
else
  {
    echo ""
    echo "$MARK_BEGIN"
    cat "$KSU_CONFIG"
    echo "$MARK_END"
  } >> "$D"
  echo "[OK] 已追加 $(wc -l < "$KSU_CONFIG") 行配置"
fi
say "$(grep -nE '^CONFIG_(KSU|KPROBES|KPROBE_EVENTS)=' "$D" || echo '[WARN] defconfig 里没搜到 KSU/KPROBES 行')"

# 供 pack.sh / workflow 命名与日志引用
echo "$KSU_SHA" > "$KERNEL_DIR/.ksu_sha"
echo "KSU_SHA=$KSU_SHA" >> "${GITHUB_ENV:-/dev/null}"
log "KernelSU 就绪：$KSU_REPO@$KSU_SHA"
