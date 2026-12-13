#!/usr/bin/env bash
# 获取 proton-clang（优先本仓库 Release 资产，其次 fork，最后原作者），
# 有校验和就校验，最后解压、打印版本；CI 下写入 $GITHUB_PATH。
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

if [ -x "$CLANG_DIR/bin/clang" ]; then
  log "proton-clang 已就绪：$CLANG_DIR（跳过下载）"
else
  mkdir -p "$TOOLCHAIN_ROOT" "$TOOLCHAIN_DIR"
  TARBALL="$TOOLCHAIN_DIR/$TARBALL_NAME"
  SUM_FILE="$TOOLCHAIN_DIR/$TARBALL_NAME.sha256"

  check_sum() { # $1=文件 $2=strict(1/0)
    [ -f "$SUM_FILE" ] || { echo "[WARN] 没找到 $SUM_FILE，跳过 sha256 校验"; return 0; }
    local want got
    want="$(awk '{print $1}' "$SUM_FILE" | head -1)"
    got="$(sha256sum "$1" | awk '{print $1}')"
    if [ "$want" = "$got" ]; then
      echo "[OK] sha256 匹配（$got）"
      return 0
    fi
    if [ "$2" = "1" ]; then
      echo "[ERR] sha256 不匹配：期望 $want，实际 $got" >&2
      return 1
    fi
    echo "[WARN] sha256 与原包不同（归档包可能重新打包），继续使用"
    return 0
  }

  if [ -f "$TARBALL" ] && check_sum "$TARBALL" 1; then
    log "使用本地预置包：$TARBALL"
  else
    URLS=(
      "https://github.com/$MIRROR_REPO/releases/download/$RELEASE_TAG/$TARBALL_NAME"
      "https://github.com/$PROTON_FORK/archive/refs/tags/$PROTON_TAG.tar.gz"
      "https://github.com/$PROTON_UPSTREAM/archive/refs/tags/$PROTON_TAG.tar.gz"
    )
    LABELS=("本仓库 Release 资产" "fork: $PROTON_FORK" "上游: $PROTON_UPSTREAM")
    STRICT=(1 0 0)

    ok=0
    for i in "${!URLS[@]}"; do
      log "下载（${LABELS[$i]}）${URLS[$i]}"
      rm -f "$TARBALL.part"
      if ! wget -q --show-progress -O "$TARBALL.part" "${URLS[$i]}"; then
        echo "[WARN] 下载失败，换下一个源"
        rm -f "$TARBALL.part"
        continue
      fi
      if ! check_sum "$TARBALL.part" "${STRICT[$i]}"; then
        rm -f "$TARBALL.part"
        continue
      fi
      mv "$TARBALL.part" "$TARBALL"
      ok=1
      break
    done

    if [ "$ok" != "1" ]; then
      echo "[ERR] 所有源都拿不到可用的 proton-clang $PROTON_TAG" >&2
      echo "      可手动下载后放到：$TARBALL" >&2
      exit 1
    fi
  fi

  log "解压 $TARBALL"
  tar -xzf "$TARBALL" -C "$TOOLCHAIN_ROOT"
fi

export PATH="$CLANG_DIR/bin:$PATH"
if ! command -v clang >/dev/null 2>&1; then
  echo "[ERR] 解压后仍找不到 clang：$CLANG_DIR/bin" >&2
  exit 1
fi

log "工具链版本"
clang --version
( aarch64-linux-gnu-ld --version || true ) | head -1
( arm-linux-gnueabi-ld --version || true ) | head -1

if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$CLANG_DIR/bin" >> "$GITHUB_PATH"
fi
