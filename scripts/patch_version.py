#!/usr/bin/env python3
"""把内核 Makefile 顶部的主版本号改成指定值（例如 4.19.157）。

用途：本内核代码实际是 4.19.325，但设备上的 vendor 组件 / 老模块 / MIUI 侧判断按 4.19.157
看版本号，所以对外统一报 4.19.157。只改 Makefile 顶部的 VERSION / PATCHLEVEL / SUBLEVEL，
EXTRAVERSION 强制清空，其余不动。

目标版本来自环境变量 KERNEL_BASE_VERSION（默认 4.19.157）；设为空字符串则不修改。
幂等：已经是目标值时输出 SKIP 直接返回。
"""
import os
import re
import sys

TARGET_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")


def main() -> int:
    if len(sys.argv) != 2:
        print("[ERR] 用法: patch_version.py <内核源码目录>", file=sys.stderr)
        return 2

    root = sys.argv[1]
    target = os.environ.get("KERNEL_BASE_VERSION", "4.19.157").strip()
    if not target:
        print("[SKIP] KERNEL_BASE_VERSION 为空，保持内核自带版本号")
        return 0

    m = TARGET_RE.match(target)
    if not m:
        print(f"[ERR] KERNEL_BASE_VERSION 格式应为 X.Y.Z，实际：{target!r}", file=sys.stderr)
        return 1
    want = {"VERSION": m.group(1), "PATCHLEVEL": m.group(2), "SUBLEVEL": m.group(3)}

    path = os.path.join(root, "Makefile")
    if not os.path.isfile(path):
        print(f"[ERR] 找不到 {path}", file=sys.stderr)
        return 1

    with open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        lines = f.readlines()

    changed = {}
    seen = set()
    for i, line in enumerate(lines):
        hit = re.match(r"^(VERSION|PATCHLEVEL|SUBLEVEL|EXTRAVERSION)\s*=\s*(.*)$", line)
        if not hit:
            continue
        key = hit.group(1)
        # 只处理 Makefile 顶部那一段，避免误改后面同名变量
        if seen and key in seen:
            continue
        seen.add(key)
        if key == "EXTRAVERSION":
            new_line = "EXTRAVERSION =\n"
        else:
            new_line = f"{key} = {want[key]}\n"
        if line != new_line:
            changed[key] = (line.strip(), new_line.strip())
            lines[i] = new_line
        if len(seen) == 4:
            break

    if not seen:
        print("[ERR] Makefile 顶部没有 VERSION/PATCHLEVEL/SUBLEVEL，格式可能不同", file=sys.stderr)
        return 1

    if not changed:
        print(f"[SKIP] 内核版本已经是 {target}")
        return 0

    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.writelines(lines)

    for key, (old, new) in changed.items():
        print(f"[OK] {key}: {old} -> {new}")
    print(f"[OK] 内核版本已固定为 {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
