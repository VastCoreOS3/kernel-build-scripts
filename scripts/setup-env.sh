#!/usr/bin/env bash
# 安装编译依赖 + 建立 swap（Actions 的 7G 内存机器编 4.19 内核容易 OOM）
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

SUDO=""
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
  SUDO="sudo"
fi

log "安装编译依赖"
if command -v apt-get >/dev/null 2>&1; then
  $SUDO apt-get update -qq
  $SUDO apt-get install -y --no-install-recommends \
    git build-essential bc bison flex libssl-dev perl curl wget \
    zip unzip cpio python3 python-is-python3
else
  echo "[WARN] 非 apt 系统，请手动确认已装：git build-essential bc bison flex libssl-dev perl curl wget zip unzip cpio python3"
fi

SWAP_SIZE="${SWAP_SIZE:-5G}"
if [ "$SWAP_SIZE" = "0" ]; then
  log "SWAP_SIZE=0，跳过 swap"
else
  log "建立 $SWAP_SIZE swap"
  if [ -n "$SUDO" ] || [ "$(id -u)" -eq 0 ]; then
    $SUDO swapoff -a || true
    $SUDO rm -f /swapfile || true
    if ! $SUDO fallocate -l "$SWAP_SIZE" /swapfile 2>/dev/null; then
      $SUDO dd if=/dev/zero of=/swapfile bs=1M count=$(( ${SWAP_SIZE%G} * 1024 )) status=none
    fi
    $SUDO chmod 600 /swapfile
    $SUDO mkswap /swapfile >/dev/null
    $SUDO swapon /swapfile
    swapon --show || true
  else
    echo "[WARN] 没有 sudo，跳过 swap"
  fi
fi

df -h / || true
