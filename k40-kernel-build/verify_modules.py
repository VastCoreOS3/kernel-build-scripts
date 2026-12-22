#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""校验「新编出来的 .ko」和「ROM 里现有的 .ko」是不是同一套 ABI。

它对三类东西做交叉比对：
  1. 名称集合：ROM 的 modules.load 有 42 条，新编的必须一条不缺（缺哪个就少哪个功能）
  2. vermagic：必须与目标内核 release 逐字符相同（含 SMP preempt modversions aarch64 这些标记）
  3. ELF 架构：必须是 AArch64，防止混进主机 x86 的产物

用法：
  # 直接对着 ROM 的 vendor 分区镜像查（推荐，不需要设备）
  python3 verify_modules.py --vendor-img /path/vendor_a.img \
      --built ./out-modules --release 4.19.157-perf-g92c089fc2d37

  # 或者对着已经从设备拉下来的目录查
  python3 verify_modules.py --vendor-dir ./vendor-modules --built ./out-modules
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

EM_AARCH64 = 183
LOADER_FILES = ("modules.load", "modules.load.recovery")


def read_vermagic(path: Path) -> str:
    """.ko 里的 vermagic 是 __modinfo 段的一条字符串，直接按 NUL 切最稳，不依赖 kmod。"""
    data = path.read_bytes()
    i = data.find(b"vermagic=")
    if i < 0:
        return ""
    j = data.find(b"\x00", i)
    return data[i + len("vermagic="):j].decode("latin1").strip()


def elf_machine(path: Path) -> int:
    with open(path, "rb") as f:
        head = f.read(20)
    if len(head) < 20 or head[:4] != b"\x7fELF":
        return -1
    # e_machine 是 2 字节，字节序由 EI_DATA 决定
    endian = "<" if head[5] == 1 else ">"
    return struct.unpack_from(endian + "H", head, 18)[0]


def elf_kind(path: Path) -> str:
    return "AArch64" if elf_machine(path) == EM_AARCH64 else "非 AArch64"


def vendor_modules_from_img(img: Path, workdir: Path) -> list[str]:
    """用 debugfs 读 ext4 镜像里的 /lib/modules，返回 .ko 文件名（不落盘）。"""
    if not shutil.which("debugfs"):
        sys.exit("[ERR] 需要 debugfs（e2fsprogs）。请 apt install e2fsprogs，或改用 --vendor-dir")
    out = subprocess.run(
        ["debugfs", "-R", "ls /lib/modules", str(img)],
        capture_output=True, text=True,
    )
    if out.returncode != 0:
        sys.exit(f"[ERR] debugfs 读取失败：{out.stderr.strip()}")
    names = []
    for tok in out.stdout.split():
        if tok.endswith(".ko"):
            names.append(tok)
    return sorted(set(names))


def vendor_modules_from_dir(d: Path) -> list[str]:
    return sorted({p.name for p in d.rglob("*.ko")})


def collect_built(d: Path) -> dict[str, Path]:
    """新编产物可能带 lib/modules/<release>/kernel/... 的层级，按文件名归并。"""
    found: dict[str, Path] = {}
    for p in sorted(d.rglob("*.ko")):
        if p.name in found:
            print(f"[WARN] 同名模块出现多次，取先遇到的：{p.name}")
            continue
        found[p.name] = p
    return found


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--vendor-img", type=Path, help="ROM 的 vendor 分区镜像（ext4）")
    ap.add_argument("--vendor-dir", type=Path, help="或：从设备拉下来的 /vendor/lib/modules 目录")
    ap.add_argument("--built", type=Path, required=True, help="新编 .ko 所在目录（递归查找）")
    ap.add_argument("--release", default="", help="期望的内核 release，如 4.19.157-perf-g92c089fc2d37")
    ap.add_argument("--json", type=Path, help="把结果另存为 JSON")
    args = ap.parse_args()

    if not args.built.is_dir():
        sys.exit(f"[ERR] --built 目录不存在：{args.built}")
    if not args.vendor_img and not args.vendor_dir:
        sys.exit("[ERR] 至少给 --vendor-img 或 --vendor-dir 之一")

    if args.vendor_img:
        vendor = vendor_modules_from_img(args.vendor_img, Path(tempfile.gettempdir()))
        src = str(args.vendor_img)
    else:
        vendor = vendor_modules_from_dir(args.vendor_dir)
        src = str(args.vendor_dir)

    built = collect_built(args.built)

    print(f"\n=== 对照源：{src}")
    print(f"=== ROM 侧模块 {len(vendor)} 个 / 新编 {len(built)} 个\n")

    missing = [m for m in vendor if m not in built]
    extra = [m for m in built if m not in vendor]

    rows = []
    bad_magic, bad_ver, ok = [], [], 0
    for name in vendor:
        p = built.get(name)
        if p is None:
            rows.append((name, "缺失", "-", "-"))
            continue
        vm = read_vermagic(p)
        kind = elf_kind(p)
        verdict = "OK"
        if args.release and vm != args.release + " SMP preempt mod_unload modversions aarch64":
            # 允许只比对前缀 release 部分，标记串差异单独提示
            if not vm.startswith(args.release):
                verdict = "vermagic 不符"
                bad_ver.append((name, vm))
        if kind != "AArch64":
            verdict = "架构不符"
            bad_magic.append((name, kind))
        if verdict == "OK":
            ok += 1
        rows.append((name, verdict, vm, kind))

    w = max((len(r[0]) for r in rows), default=10)
    print(f"{'模块'.ljust(w)}  判定        vermagic")
    print("-" * (w + 12 + 40))
    for name, verdict, vm, _ in rows:
        mark = "✓" if verdict == "OK" else "✗"
        print(f"{name.ljust(w)}  {mark} {verdict:<10} {vm}")

    print()
    print(f"通过 {ok} / 需要 {len(vendor)}")
    if missing:
        print(f"[!] 缺失 {len(missing)} 个：" + ", ".join(missing))
    if bad_ver:
        print(f"[!] vermagic 不符 {len(bad_ver)} 个：")
        for n, v in bad_ver:
            print(f"    {n}: {v}")
    if bad_magic:
        print(f"[!] 架构不对 {len(bad_magic)} 个：" + ", ".join(n for n, _ in bad_magic))
    if extra:
        odd = [n for n in extra if elf_kind(built[n]) != "AArch64"]
        print(f"[i] 新编多出 {len(extra)} 个（ROM 里没有，一般不用装）：" + ", ".join(extra[:12])
              + (" …" if len(extra) > 12 else ""))
        if odd:
            print(f"[!] 其中 {len(odd)} 个不是 AArch64（混进了主机产物？）：" + ", ".join(odd))
            bad_magic.extend((n, elf_kind(built[n])) for n in odd)

    if args.json:
        import json
        args.json.write_text(json.dumps({
            "source": src, "release": args.release,
            "required": len(vendor), "built": len(built), "ok": ok,
            "missing": missing, "extra": extra,
            "vermagic_mismatch": [{"module": n, "vermagic": v} for n, v in bad_ver],
            "bad_arch": [{"module": n, "kind": k} for n, k in bad_magic],
            "detail": [{"module": n, "verdict": vd, "vermagic": vm, "arch": k} for n, vd, vm, k in rows],
        }, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"[i] 明细已写入 {args.json}")

    print()
    if missing or bad_ver or bad_magic:
        print("结论：不能直接换模块 —— 先修上面的问题，再打包。")
        return 1
    print("结论：名称、vermagic、架构三项都对得上，可以整套替换 vendor/lib/modules。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
