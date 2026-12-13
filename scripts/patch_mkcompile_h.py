#!/usr/bin/env python3
"""把内核 scripts/mkcompile_h 里的 LINUX_COMPILER 固定成官核字符串。

原因：/proc/version 与 uname -v 会暴露真实 clang 版本，与官核特征不符。
固定成分发版官核里的
  clang version 10.0.7 for Android NDK, GNU ld (binutils-2.27-bd24d23f) 2.27.0.20170315
更贴近 stock。脚本是幂等的：已打过补丁（字符串已存在）直接跳过。

用法： python3 patch_mkcompile_h.py <内核源码目录>
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

FIXED = (
    "clang version 10.0.7 for Android NDK, "
    "GNU ld (binutils-2.27-bd24d23f) 2.27.0.20170315"
)

NEW_BLOCK = (
    "  # LD_VERSION=$($LD -v | head -n1 | sed 's/(compatible with [^)]*)//' \\\n"
    "  #\t\t      | sed 's/[[:space:]]*$//')\n"
    "  # printf '#define LINUX_COMPILER \"%s\"\\n' \"$CC_VERSION, $LD_VERSION\"\n"
    "  printf '#define LINUX_COMPILER \"%s\"\\n' \"" + FIXED + "\"\n"
)

PATTERN = re.compile(r"[ \t]*LD_VERSION=.*?LINUX_COMPILER[^\n]*\n", re.S)


def main() -> int:
    kernel_dir = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    target = kernel_dir / "scripts" / "mkcompile_h"
    if not target.is_file():
        print(f"[ERR] 找不到 {target}", file=sys.stderr)
        return 1

    text = target.read_text(encoding="utf-8")
    if FIXED in text:
        print("[SKIP] mkcompile_h 已固定 LINUX_COMPILER，跳过")
        return 0

    new_text, count = PATTERN.subn(lambda _m: NEW_BLOCK, text, count=1)
    if count != 1:
        print(
            "[ERR] mkcompile_h 里没找到 LD_VERSION/LINUX_COMPILER 代码块，内核版本可能不同",
            file=sys.stderr,
        )
        return 1

    target.write_text(new_text, encoding="utf-8")
    print("[OK] scripts/mkcompile_h 已打补丁")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
