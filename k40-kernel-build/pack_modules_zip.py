#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把新编的 .ko 打成一个 Magisk / MamboSU / KernelSU 通用模块 zip。

为什么用模块而不是刷 vendor 分区：
  K40 的 vendor 在 super 动态分区里，直接写要 setrw + 可能触发 resize，风险高；
  systemless 模块只是把 /vendor/lib/modules 下的文件覆盖掉，卸载即恢复，可回滚。

用法：
  python3 pack_modules_zip.py --built ./out-modules \
      --release 4.19.157-perf-g92c089fc2d37 \
      --vendor-img /path/vendor_a.img      # 只装 ROM 里那 42 个（推荐）

  python3 pack_modules_zip.py --built ./out-modules --all   # 全部装
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

MODULE_ID = "k40_alioth_kernel_modules"
TARGET_DIR = "system/vendor/lib/modules"   # systemless 映射到 /vendor/lib/modules


MODULE_PROP = """id=%ID%
name=K40 内核模块（alioth）
version=%RELEASE%
versionCode=%CODE%
author=k40-kernel-build
description=替换 /vendor/lib/modules 下的内核模块，使其与当前 Image（%RELEASE%）的 vermagic / CRC 对齐。卸载即恢复原状。
"""

CUSTOMIZE = r"""#!/system/bin/sh
# Magisk / KernelSU 安装阶段执行
SKIPUNZIP=0

ui_print "- K40 内核模块包：%RELEASE%"
ui_print "- 将被覆盖到 /vendor/lib/modules（systemless，卸载即还原）"

count=$(ls "$MODPATH/%TARGET%"/*.ko 2>/dev/null | wc -l)
ui_print "- 待部署模块：$count 个"

if [ "$count" -eq 0 ]; then
  abort "! 包里没有 .ko，安装中止"
fi

set_perm_recursive "$MODPATH/%TARGET%" 0 0 0755 0644
ui_print "- 完成。重启后生效，可用 'lsmod' 与 dmesg 确认。"
"""

POST_FS_DATA = r"""#!/system/bin/sh
# 给覆盖上去的 .ko 打上和原厂一致的 SELinux 标签，否则 vendor_modprobe 可能被拒
MODDIR=${0%/*}
TARGET="$MODDIR/%TARGET%"

[ -d "$TARGET" ] || exit 0

if command -v chcon >/dev/null 2>&1; then
  chcon -R u:object_r:vendor_file:s0 "$TARGET" 2>/dev/null
fi

# 记录一份清单，排障时有用
ls "$TARGET" > /data/local/tmp/k40_modules_deployed.txt 2>/dev/null
"""

UNINSTALL = r"""#!/system/bin/sh
# 模块被卸载：Magisk 会撤掉 overlay，这里只清理痕迹
rm -f /data/local/tmp/k40_modules_deployed.txt 2>/dev/null
exit 0
"""


def vendor_names_from_img(img: Path) -> list[str]:
    if not shutil.which("debugfs"):
        sys.exit("[ERR] 需要 debugfs，或改用 --all / --vendor-dir")
    out = subprocess.run(["debugfs", "-R", "ls /lib/modules", str(img)],
                         capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"[ERR] debugfs 读取失败：{out.stderr.strip()}")
    return sorted({t for t in out.stdout.split() if t.endswith(".ko")})


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--built", type=Path, required=True, help="新编 .ko 目录（递归查找）")
    ap.add_argument("--release", default="unknown", help="内核 release 串，仅用于标注")
    ap.add_argument("--vendor-img", type=Path, help="ROM 的 vendor 分区镜像，用于限定模块清单")
    ap.add_argument("--vendor-dir", type=Path, help="或：已有的 /vendor/lib/modules 目录")
    ap.add_argument("--all", action="store_true", help="不做限定，把新编的全装")
    ap.add_argument("--out", type=Path, help="输出 zip 路径")
    args = ap.parse_args()

    if not args.built.is_dir():
        sys.exit(f"[ERR] 目录不存在：{args.built}")

    built = {}
    for p in sorted(args.built.rglob("*.ko")):
        built.setdefault(p.name, p)

    if args.all:
        names = sorted(built)
    else:
        if args.vendor_img:
            names = vendor_names_from_img(args.vendor_img)
        elif args.vendor_dir:
            names = sorted({p.name for p in args.vendor_dir.rglob("*.ko")})
        else:
            sys.exit("[ERR] 请给 --vendor-img / --vendor-dir，或加 --all")

    missing = [n for n in names if n not in built]
    if missing:
        sys.exit("[ERR] 新编产物缺这些模块，先补编再打包：\n  " + "\n  ".join(missing))

    stamp = time.strftime("%Y%m%d_%H%M%S")
    out = args.out or (args.built.parent / f"K40_kernel_modules_{stamp}.zip")
    code = int(time.strftime("%Y%m%d%H%M"))

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        def add(name: str, data: str, mode: int = 0o644):
            info = zipfile.ZipInfo(name, date_time=time.localtime()[:6])
            info.external_attr = (0o100000 | mode) << 16
            z.writestr(info, data)

        def fill(tpl: str) -> str:
            return (tpl.replace("%ID%", MODULE_ID)
                       .replace("%RELEASE%", args.release)
                       .replace("%CODE%", str(code))
                       .replace("%TARGET%", TARGET_DIR))

        add("module.prop", fill(MODULE_PROP))
        add("customize.sh", fill(CUSTOMIZE), 0o755)
        add("post-fs-data.sh", fill(POST_FS_DATA), 0o755)
        add("uninstall.sh", fill(UNINSTALL), 0o755)

        for n in names:
            src = built[n]
            info = zipfile.ZipInfo(f"{TARGET_DIR}/{n}", date_time=time.localtime()[:6])
            info.external_attr = (0o100000 | 0o644) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, src.read_bytes())

        manifest = {
            "release": args.release,
            "count": len(names),
            "modules": names,
            "built_at": stamp,
        }
        add("kernel_modules.json", json.dumps(manifest, ensure_ascii=False, indent=2))

    size = out.stat().st_size / 1024 / 1024
    print(f"[OK] {out}  ({len(names)} 个模块, {size:.1f} MB)")
    print("\n刷入方式：Magisk / MamboSU / KernelSU → 模块 → 从本地安装 → 选这个 zip → 重启")
    print("回滚：同一个界面里卸载该模块，重启即恢复原 vendor 模块。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
