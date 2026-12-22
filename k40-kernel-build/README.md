# K40（alioth）内核构建 + 模块配套工具

针对移植包 `[Stable]_Alioth_A15_OS3.0.307.0.VKHCNXM.zip` 的内核侧配套流程。
上游 [kernel-build-scripts](https://github.com/VastCoreOS3/kernel-build-scripts) 只产 `Image`，
而这个 ROM 的 `vendor/lib/modules` 里有 42 个走 `modversions` 校验的 `.ko`（音频 26、WiFi 2、触控、exfat、lcd…），
所以这里补上「编模块 → 对齐校验 → 打包替换 → 实机体检」四步。

## 文件

| 文件 | 作用 |
|---|---|
| `build-with-modules.sh` | 在 kernel-build-scripts 仓库根目录跑，锁定版本串后编 `Image` + 全部 `.ko`，摊平到 `out-modules/` |
| `verify_modules.py` | 拿新编 `.ko` 和 ROM 的 `vendor_a.img` 比对：名称集合 / vermagic / 架构三项 |
| `pack_modules_zip.py` | 打成 Magisk / MamboSU / KernelSU 通用模块 zip（systemless 覆盖 `/vendor/lib/modules`，可卸载回滚） |
| `post-flash-check.sh` | adb 体检：版本串、lsmod 数量、dmesg 里的 CRC 报错、音频/WiFi/触摸抽查 |

## 两条不能破的约束

1. **版本串不许改**：`KERNEL_BASE_VERSION=4.19.157`、`LOCALVERSION=-g92c089fc2d37`。
   改任一个，`vermagic` 就不再等于 vendor 里 42 个模块的值。
2. **模块必须和 Image 同批**：`CONFIG_MODVERSIONS=y`，`.ko` 会校验符号 CRC。
   只换 Image 不换模块 = 赌 CRC 没变；变了就是「没声音、WiFi 打不开」。

## 用法

```bash
# 0. 准备（一次性）
git clone https://github.com/VastCoreOS3/kernel-build-scripts.git
cd kernel-build-scripts
git clone -b android15-lineage22-mod --depth 1 \
  https://github.com/VastCoreOS3/Kernel_Xiaomi_SM8250_A15.git kernel
export KERNEL_DIR="$PWD/kernel"
bash scripts/setup-env.sh
bash scripts/toolchain.sh

# 1. 编 Image + 模块（把本目录放到仓库根，或设 SCRIPTS_DIR）
cp -r /path/to/k40-kernel-build .
VERIFY_VENDOR_IMG=/path/to/vendor_a.img \
  bash k40-kernel-build/build-with-modules.sh

# 2. 只刷内核
bash scripts/pack.sh        # → Kernel_MIUI_alioth_*.zip，AnyKernel3 方式刷

# 3. 重启后先体检；确认模块挂了再换模块
bash k40-kernel-build/post-flash-check.sh

# 4. 需要换模块时
python3 k40-kernel-build/pack_modules_zip.py \
  --built out-modules \
  --release "$(cat kernel/out/include/config/kernel.release)" \
  --vendor-img /path/to/vendor_a.img
# → K40_kernel_modules_<时间戳>.zip，进 Magisk/KSU 模块页本地安装，重启
```

`vendor_a.img` 可以从移植包里用之前的 `lpunpack.py` 解 super 得到，也可以是设备上
`adb pull /dev/block/mapper/vendor_a`（只读镜像即可，脚本只用 debugfs 读文件名）。

## 判定标准

`verify_modules.py` 输出 `通过 42 / 需要 42` 才算能换；任何一项失败都会给出具体模块名。
`pack_modules_zip.py` 在缺模块时直接退出，不会产出半成品包。

## 不推荐

- 直接 `fastboot flash` 改 vendor 分区：K40 的 vendor 在 super 动态分区里，要 setrw/resize，风险远大于收益。
- 用 `LOCALVERSION=auto`：模块立刻全废。
- 刷 ROM 仓库里自编的 `dtbo`：已知锁屏瞬间亮度跳变，且没必要（原厂 dtbo 与这套内核是配套的）。

## 验证状态

脚本做过语法检查（`bash -n` / `py_compile`）和逻辑自测：
用 ROM 里真实的 42 个 `.ko` 跑过通过分支（42/42）与失败分支（缺 `lcd.ko` + 混入非 AArch64 文件）。
**未在真机上编译与刷入**——最终以 `post-flash-check.sh` 的实机输出为准。
