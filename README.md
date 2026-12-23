# kernel-build-scripts

alioth（SM8250 / kona）内核的构建逻辑集中放在这里：**源码在内核仓库，构建脚本与依赖在这个仓库**。

配套内核仓库：[VastCoreOS3/Kernel_Xiaomi_SM8250_A15](https://github.com/VastCoreOS3/Kernel_Xiaomi_SM8250_A15)（分支 `android15-lineage22-mod`）

## 目录结构

```
.
├── .github/workflows/
│   └── build.yml                 # 构建入口：手动触发，checkout 内核仓库后调脚本
├── anykernel3/                   # 仓库内的 AnyKernel3（精简版，离线用）
├── configs/
│   └── ksu.config                # 追加到 defconfig 的 KernelSU 配置片段（KPROBES 等）
├── toolchains/                   # proton-clang 的 sha256 校验和（tar 包不进 git）
├── scripts/
│   ├── env.sh                    # 公共变量与默认值（所有脚本 source 它）
│   ├── setup-env.sh              # 安装编译依赖 + 建 swap
│   ├── toolchain.sh              # 获取 proton-clang（三级源 + 校验）
│   ├── patch_mkcompile_h.py      # 固定 LINUX_COMPILER 为官核字符串（幂等）
│   ├── ksu.sh                    # KernelSU 注入 / 撤销（--cleanup），ref 可指定、幂等
│   ├── build.sh                  # 配置 + 编译（可选集成 KernelSU / MamboSU），产出 Image
│   └── pack.sh                   # 用 AnyKernel3 把 Image 打成可刷入 zip
└── README.md
```

## 依赖自持（防失效）

两个外部依赖都可能哪天被删，所以都做了“自有副本”，**仓库开箱即用，不需要额外初始化**：

| 依赖 | 体积 | 存放位置 |
|---|---|---|
| AnyKernel3（kona @ `1ae369a`，已精简） | 约 1.7 MB | 直接提交进仓库 `anykernel3/`（busybox + magiskboot），`pack.sh` 只用它，**完全离线** |
| proton-clang 20210522 | 约 448 MB | 太大不能进 git（单文件 100 MB 上限）→ 存为**本仓库 Release 资产** `toolchain-20210522`，仓库里提交它的 sha256 |

proton-clang 另有自家 fork（`VastCoreOS3/proton-clang`）作为取包兜底，上游删库也不影响。

`toolchain.sh` 的取包顺序（命中即停）：

1. `toolchains/proton-clang-20210522.tar.gz`（本地预置，**严格校验**）
2. 本仓库 Release 资产 `toolchain-20210522`（**严格校验**）
3. `VastCoreOS3/proton-clang` 的 tag 归档
4. `kdrag0n/proton-clang` 原仓库归档

> 3、4 是 GitHub 按需打包的归档，字节可能与原包不同，这种情况只告警不报错；1、2 是同一份文件（当前 sha256 `1ccc9561…72e8ed`），校验不过直接判失败。

`toolchains/` 里预置了同名 tar 包时优先用它，所以也能做到完全离线：把包放进去即可。

### anykernel3 精简说明

上游 AnyKernel3 是全平台通用的，这里只服务 alioth MIUI 的“只换 boot 分区 Image”，所以做了裁剪（3.0 MB → 1.7 MB，`-42%`）：

- 删掉用不上的工具：`tools/fec`、`tools/httools_static`、`tools/lptools_static`、`tools/magiskpolicy`（约 1.2 MB），以及上游的 `README.md`、`.github/`。
- `tools/ak3-core.sh` 只保留 magiskboot 路径：去掉 mkimage / unpackelf / elftool / mboot / rkcrc / mkbootimg / mkmtkhdr / futility / AVB 签名 / nandwrite / dumpimage 分支。
- 去掉 `vendor_boot`、`vendor_dlkm`、`dtbo` 相关（`flash_generic`、`flash_dtbo`）与 ramdisk 解包/重打包（本内核不碰 ramdisk），以及 `patch_*` 系列文本改写函数。
- `anykernel.sh` 去掉 6 种 ROM 的 `ro.build.flavor` 识别打印和注释掉的 vendor_boot 段落；`device.name` 只留 `alioth` / `aliothin`。
- 去掉与本包无关的分支：`do.modules` / `do.systemless`（不打任何 `.ko`，连带 `modules/` 占位目录与 Magisk 模块生成代码）、`supported.versions` / `supported.patchlevels` 检查（本内核不分版本）、32 位 busybox 目录探测、`patch/` 与 `ramdisk/` 占位目录。
- 保留：A/B 槽位探测、`boot` 分区路径解析、Magisk 已修补 ramdisk 时的内核同步处理（避免刷完丢 root）、镜像超分区大小校验。

> 副作用：**不支持**刷 dtb / dtbo / vendor_boot，也不支持在 ramdisk 里塞文件。需要这些能力时，从 git 历史里取 `704f9d6` 之前的 `anykernel3/`，或直接用上游 AnyKernel3。


依赖已实物入库，构建与打包都不依赖任何上游仓库存活。要换版本（例如升级 proton-clang）时手动替换 `anykernel3/` 与 `toolchains/*.sha256` 并重新上传 Release 资产即可，不设自动化流程——避免误跑时用上游完整版覆盖掉精简后的 `anykernel3/`。

## 用 GitHub Actions 构建

Actions 页面 → **Build Alioth Kernel** → Run workflow，参数：

| 参数 | 默认 | 说明 |
|---|---|---|
| `kernel_ref` | `android15-lineage22-mod` | 要编的内核分支 / tag / commit |
| `with_ksu` | `true` | 集成 KernelSU（kprobe 路线），与 `with_mambosu` 互斥 |
| `ksu_repo` | `KOWX712/KernelSU` | KernelSU 仓库；兜底 `tiann/KernelSU` |
| `ksu_ref` | `master` | KernelSU 的 ref；配合 `tiann/KernelSU` 时填 `v0.9.5` |
| `with_mambosu` | `false` | 集成 MamboSU（hookless KSU） |

两个 root 开关同时开会**在下载工具链之前**直接失败（workflow 里有一道 `Check root injection inputs`，`build.sh` 里还有一道守卫），不会白等 40 分钟。

产物（artifact）只有一个：

- `Alioth_AnyKernel3_<KSU|MamboSU|Stock>_<日期>-<短提交号>`：可刷入的 AnyKernel3 zip（`Image` 已打在里面，不再单独产出）
- 另附 `build-log`（完整编译日志，只在排错时需要）

下载下来解压一次即可得到刷机用的 zip。

工具链会缓存（`actions/cache`，key 跟着 sha256 走），不必每次重下 450 MB。

> workflow 在本仓库里，所以**内核仓库推送不会自动触发构建**（跨仓库自动触发需要 PAT + `repository_dispatch`）。要自动构建，需要手动 Run，或后面给本仓库加一个带 PAT 的 dispatch 监听。

## 本地构建

```bash
# 1. 取本仓库 + 内核源码
git clone https://github.com/VastCoreOS3/kernel-build-scripts.git
cd kernel-build-scripts
git clone -b android15-lineage22-mod --depth 1 \
  https://github.com/VastCoreOS3/Kernel_Xiaomi_SM8250_A15.git kernel
export KERNEL_DIR="$PWD/kernel"

# 2. 环境（装依赖 + swap；桌面机可 SWAP_SIZE=0 跳过 swap）
bash scripts/setup-env.sh

# 3. 工具链（Release 资产 → fork → 上游，命中即停）
bash scripts/toolchain.sh

# 4. 编译（WITH_KSU=true 走 KernelSU，WITH_MAMBOSU=true 走 MamboSU，两者默认都 false）
#    只编 Image，不建 modules；日志每行带 [HH:MM:SS]，末尾打印各阶段耗时
WITH_KSU=true JOBS=$(nproc) bash scripts/build.sh

# 4.1 只想单独注入 / 撤销 KernelSU（不动其它步骤）
bash scripts/ksu.sh            # 注入：拉 ref → 挂 drivers/ → 追加 configs/ksu.config
bash scripts/ksu.sh --cleanup  # 撤销：逐字节回到注入前的树

# 5. 打包可刷入 zip（可选）
bash scripts/pack.sh
```

想完全离线：把 `proton-clang-20210522.tar.gz` 放到 `toolchains/`，拉好 `anykernel3/`，再把 `.toolchain/proton-clang-20210522` 准备好即可。

## 环境变量

| 变量 | 默认 | 作用 |
|---|---|---|
| `KERNEL_DIR` | `./kernel` | 内核源码目录，必须存在 |
| `OUT_DIR` | `out` | 相对内核目录的输出目录 |
| `DEFCONFIG` | `alioth_defconfig` | 编译配置 |
| `JOBS` | `nproc` | 并行度 |
| `KERNEL_BASE_VERSION` | `4.19.157` | 对外报的主版本号（改 Makefile 顶部 `SUBLEVEL`）；空则用内核自带 |
| `LOCALVERSION` | `-g92c089fc2d37` | `uname -r` 后缀；设为 `auto` 则跟随真实提交号 |
| `PROTON_TAG` | `20210522` | proton-clang 版本 |
| `MIRROR_REPO` | `VastCoreOS3/kernel-build-scripts` | Release 资产所在仓库 |
| `TOOLCHAIN_DIR` | `./toolchains` | 本地 tar 包与校验和目录 |
| `SRC_AK` | `./anykernel3` | 仓库内 AnyKernel3 目录（缺失即报错） |
| `SWAP_SIZE` | `5G` | `setup-env.sh` 建的 swap，`0` 跳过 |
| `WITH_KSU` | `false` | 集成 KernelSU（kprobe 路线） |
| `KSU_REPO` | `KOWX712/KernelSU` | KernelSU 仓库 |
| `KSU_REF` | `master` | KernelSU 的 ref（分支 / tag / commit） |
| `KSU_CONFIG` | `./configs/ksu.config` | 追加到 defconfig 的配置片段 |
| `ZIP_NAME` | 自动 | 自定义 zip 名 |

## Root 方案

两套，互斥（都往 `drivers/kernelsu` 注入，同时开直接报错）：

### A. KernelSU（`WITH_KSU=true`，当前默认）

`scripts/ksu.sh` 做三件事，幂等、ref 可指定、可 `--cleanup` 逐字节回滚：

| 步骤 | 动作 |
|---|---|
| 取源码 | `git init KernelSU` + `fetch --depth 1 origin <KSU_REF>` + `checkout FETCH_HEAD`（分支 / tag / commit 都通） |
| 挂驱动 | `ln -sfn ../KernelSU/kernel drivers/kernelsu`；`drivers/Makefile` 追加 `obj-$(CONFIG_KSU) += kernelsu/`；`drivers/Kconfig` 在结尾 `endmenu` 前 `source "drivers/kernelsu/Kconfig"` |
| 配置 | 把 `configs/ksu.config` 用 BEGIN/END 标记追加到 `alioth_defconfig` |

三个必须知道的点：

1. **必须补 `CONFIG_KPROBES`。** `alioth_defconfig` 原文里没有这一条，而 4.19 非 GKI 上 KSU 只靠 kprobe 挂载，缺了就是空壳。`configs/ksu.config` 已写入 `CONFIG_KSU=y` / `CONFIG_KPROBES=y` / `CONFIG_KPROBE_EVENTS=y`，`build.sh` 在 defconfig 之后复查 `out/.config`，缺任一直接报错退出。
2. **KSU 版本有硬性上限。** 官方自 v1.0 起放弃非 GKI，最后一个支持 4.14+ 的是 `v0.9.5`。默认用 `KOWX712/KernelSU@master`（其 `kernel/Kconfig` 仍是 `depends on KPROBES && EXT4_FS`，保留 kprobe 路径）；`tiann/KernelSU@main` 走 GKI/BTF，4.19 上不要用。
3. **不走官方 `setup.sh`。** 那个脚本会全量 clone、`git pull`，且 `KOWX712/KernelSU` 一个 tag 都没有，无参调用时 `git describe --tags` 失败 + `set -eu` 直接退出。所以这里三步自己写。

### B. MamboSU（`WITH_MAMBOSU=true`）

`VastCoreOS3/MamboSU` 的 `xxksu` 分支，hookless（不依赖 kprobe），跑上游 `kernel/setup.sh` 挂进 `drivers/kernelsu`，再 `-e KSU -e KSU_TAMPER_SYSCALL_TABLE`。这条路径不检查 `CONFIG_KPROBES`（它本来就不用 kprobe）。

两者都关就是纯净内核，`CONFIG_KSU` 检查也随之跳过。

## 固定下来的几件事

1. **工具链固定 proton-clang 20210522**，`CC=clang`、`CLANG_TRIPLE=aarch64-linux-gnu-`，跟官核一致。
2. **版本号固定**：`uname -r` = `4.19.157-perf-g92c089fc2d37`。内核代码实际是 4.19.325，但设备侧 vendor 组件/老模块按 4.19.157 判断，所以 `patch_version.py` 会把 `Makefile` 顶部的 `SUBLEVEL` 改写成 157（已验证源码里所有 `KERNEL_VERSION(4, 19, x)` 阈值只有 0/1/110，改写不会翻转任何条件编译分支）。`-perf` 来自 defconfig 的 `CONFIG_LOCALVERSION`，`-g92c089fc2d37` 是 `env.sh` 里写死的 `LOCALVERSION`（`LOCALVERSION=auto` 可切回真实提交号）。这个变量必须 `export`，否则 `scripts/setlocalversion` 会认为未指定，退化成 `-perf+`。
3. **`scripts/mkcompile_h` 打补丁**：`LINUX_COMPILER` 固定输出 `clang version 10.0.7 for Android NDK, GNU ld (binutils-2.27-bd24d23f) 2.27.0.20170315`，避免 `/proc/version`、`uname -v` 暴露真实 clang 版本。

## 注意

- 只适用于 **MIUI / HyperOS**（alioth / 红米 K40 / POCO F3 / 小米 11X）。刷到 AOSP 系 ROM 会黑屏。
- 带 KernelSU 的包有 kprobe 风险：个别 QCOM 4.19 上 kprobe 实现有缺陷，KSU 初始化即崩 → 卡开机动画。刷前先 `dd if=/dev/block/bootdevice/by-name/boot of=/sdcard/boot-backup.img`；进了 bootloop 就换 `ksu_repo=tiann/KernelSU` + `ksu_ref=v0.9.5` 重编，或 `with_ksu=false` 出纯净版。
- 管理器版本要与内核里的 KSU 分支匹配（KOWX712 分支配其对应管理器，`v0.9.5` 配 0.9.x 管理器），错配表现为"已安装但无法授权 / 管理器闪退"。
- zip 只替换 `Image`，**不动 dtb / dtbo**。
- 本仓库不含内核源码；内核遵循 GPL-2.0，脚本同样 GPL-2.0。
- `anykernel3/` 里是 [@liyafe1997](https://github.com/liyafe1997/AnyKernel3) 的 AnyKernel3，proton-clang 来自 [@kdrag0n](https://github.com/kdrag0n/proton-clang)，均按原许可证分发。
