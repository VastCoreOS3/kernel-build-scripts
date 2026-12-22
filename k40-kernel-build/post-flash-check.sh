#!/usr/bin/env bash
# 刷完之后在手机上做一次体检：内核版本、模块是否真的加载、有没有 CRC 报错。
# 需要 adb（adb devices 能看到设备、已开 USB 调试）。
#
#   bash post-flash-check.sh
#
set -uo pipefail

EXPECT_RELEASE="${EXPECT_RELEASE:-4.19.157-perf-g92c089fc2d37}"
ADB="${ADB:-adb}"

say() { printf '\n\033[1m=== %s\033[0m\n' "$*"; }

if ! "$ADB" get-state >/dev/null 2>&1; then
  echo "[ERR] adb 连不上设备：$("$ADB" devices | tail -n +2)" >&2
  exit 1
fi

say "1. 内核版本"
REL="$("$ADB" shell uname -r | tr -d '\r')"
echo "   实机: $REL"
if [ "$REL" = "$EXPECT_RELEASE" ]; then
  echo "   ✓ 与 vendor 里 42 个 .ko 的 vermagic 前缀一致"
else
  echo "   ✗ 期望 $EXPECT_RELEASE —— 版本串不对，模块大概率加载不了"
fi

say "2. 已加载模块数"
N="$("$ADB" shell 'lsmod | tail -n +2 | wc -l' | tr -d '\r ')"
echo "   当前 lsmod: ${N:-0} 个（这套 ROM 正常应该在 30~42 之间，取决于是否用到 WiFi/外置卡）"

say "3. 模块加载报错（最关键）"
BAD="$("$ADB" shell 'dmesg | grep -iE "disagrees about version|invalid module format|Unknown symbol|version magic" | tail -30' | tr -d '\r')"
if [ -z "$BAD" ]; then
  echo "   ✓ dmesg 里没有 CRC / vermagic / 未定义符号 相关报错"
else
  echo "   ✗ 发现以下问题："
  echo "$BAD" | sed 's/^/     /'
  echo "   → 说明新 Image 与 vendor 里的 .ko 不是同一 ABI，需要按 pack_modules_zip.py 整套替换模块"
fi

say "4. 关键功能抽查"
echo -n "   音频 HAL: "; "$ADB" shell 'getprop init.svc.vendor.audio-hal' | tr -d '\r'
echo -n "   WiFi:     "; "$ADB" shell 'cmd wifi status 2>/dev/null | head -3' | tr -d '\r' | paste -sd' ' -
echo -n "   触摸:     "; if "$ADB" shell 'lsmod | grep -q fpc1540' 2>/dev/null; then echo "fpc1540 已加载"; else echo "fpc1540 未在 lsmod（若触摸正常可忽略，部分配置为内建）"; fi

say "5. 相机（手动）"
echo "   打开相机 App，依次确认：①预览 ②拍照 ③前后摄切换 ④录像 ⑤闪光灯"
echo "   任一项失败时抓日志：adb logcat -c && adb logcat | grep -iE 'camx|chi|mm-camera'"

say "汇总"
echo "   版本串与报错两项是硬指标；音频/WiFi/触摸任一异常，先看第 3 项的输出。"
