# kernel-build-scripts

alioth（SM8250 / kona）内核的构建逻辑集中放在这里：**源码在内核仓库，构建脚本与依赖在这个仓库**。

配套内核仓库：[VastCoreOS3/Kernel_Xiaomi_SM8250_A15](https://github.com/VastCoreOS3/Kernel_Xiaomi_SM8250_A15)（分支 `android15-lineage22-mod`）

## 目录结构

```
.
├── .github/workflows/
│   ├── build.yml                 # 构建入口：手动触发，checkout 内核仓库后调脚本
│   └── vendor-deps.yml           # 维护用：把依赖“搬进本仓库”（防上游失效）
├── anykernel3/                   # 仓库内的 AnyKernel3（由 vendor-deps 生成）
├── toolchains/                   # proton-clang 的 sha256 校验和（tar 包不进 git）
├── scripts/
│   ├── env.sh                    # 公共变量与默认值（所有脚本 source 它）
│   ├── setup-env.sh              # 安装编译依赖 + 建 swap
│   ├── toolchain.sh              # 获取 proton-clang（三级源 + 校验）
│   ├── patch_mkcompile_h.py      # 固定 LINUX_COMPILER 为官核字符串（幂等）
│   ├── build.sh                  # 配置 + 编译（可选集成 MamboSU），产出 Image
│   └── pack.sh                   # 用 AnyKernel3 把 Image 打成可刷入 zip
└── README.md
```

## 依赖自持（防失效）

两个外部依赖都可能哪天被删，所以都做了“自有副本”，**仓库开箱即用，不需要额外初始化**：

| 依赖 | 体积 | 存放位置 |
|---|---|---|
| AnyKernel3（kona @ `1ae369a`，已精简） | 约 1.7 MB | 直接提交进仓库 `anykernel3/`（busybox + magiskboot），`pack.sh` 优先用它，**完全离线** |
| proton-clang 20210522 | 约 448 MB | 太大不能进 git（单文件 100 MB 上限）→ 存为**本仓库 Release 资产** `toolchain-20210522`，仓库里提交它的 sha256 |

另外两个上游都已 fork 到自己账号（`VastCoreOS3/AnyKernel3`、`VastCoreOS3/proton-clang`），上游删库也不影响。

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
- 保留：A/B 槽位探测、`boot` 分区路径解析、Magisk 已修补 ramdisk 时的内核同步处理（避免刷完丢 root）、镜像超分区大小校验。

> 副作用：**不支持**刷 dtb / dtbo / vendor_boot，也不支持在 ramdisk 里塞文件。需要这些能力时，从 git 历史里取 `704f9d6` 之前的 `anykernel3/`，或直接用上游 AnyKernel3。


依赖已实物入库，构建不再依赖任何上游仓库存活。要换版本（例如升级 proton-clang）时手动替换 `anykernel3/` 与 `toolchains/*.sha256` 并重新上传 Release 资产即可，不设自动化流程——避免误跑时用上游完整版覆盖掉精简后的 `anykernel3/`。

## 用 GitHub Actions 构建

Actions 页面 → **Build Alioth Kernel** → Run workflow，参数：

| 参数 | 默认 | 说明 |
|---|---|---|
| `kernel_ref` | `android15-lineage22-mod` | 要编的内核分支 / tag / commit |
| `ksu` | `mambosu` | root 方案：`mambosu` / `official`（tiann/KernelSU）/ `none` |

产物（artifact）只有一个：

- `alioth-<MamboSU|KernelSU|Stock>-<日期>-<短提交号>`：可刷入的 AnyKernel3 zip（`Image` 已打在里面，不再单独产出）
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

# 3. 工具链（自动三级源回退）
bash scripts/toolchain.sh

# 4. 编译（WITH_MAMBOSU=true 则集成 MamboSU，默认 false）
#    只编 Image，不建 modules；日志每行带 [HH:MM:SS]，末尾打印各阶段耗时
WITH_MAMBOSU=false JOBS=$(nproc) bash scripts/build.sh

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
| `KSU_TYPE` | `none` | Root 方案：`mambosu` / `official` / `none` |
| `KSU_REF` | `v3.3.2` | 官方 KernelSU 的 tag（脚本与代码同版本） |
| `WITH_SUSFS` | `false` | 是否打 SUSFS 内核补丁 |
| `SUSFS_KSU_PATCH` | 空 | KSU 侧 SUSFS 补丁路径（需自行移植） |
| `KERNEL_BASE_VERSION` | `4.19.157` | 对外报的主版本号（改 Makefile 顶部 `SUBLEVEL`）；空则用内核自带 |
| `LOCALVERSION` | `-g92c089fc2d37` | `uname -r` 后缀；设为 `auto` 则跟随真实提交号 |
| `PROTON_TAG` | `20210522` | proton-clang 版本 |
| `MIRROR_REPO` | `VastCoreOS3/kernel-build-scripts` | Release 资产所在仓库 |
| `TOOLCHAIN_DIR` | `./toolchains` | 本地 tar 包与校验和目录 |
| `SRC_AK` | `./anykernel3` | 仓库内 AnyKernel3 目录 |
| `AK_REPO` / `AK_COMMIT` | fork / `1ae369a` | 没有 `anykernel3/` 时的 clone 兜底 |
| `SWAP_SIZE` | `5G` | `setup-env.sh` 建的 swap，`0` 跳过 |
| `ZIP_NAME` | 自动 | 自定义 zip 名 |

## Root 方案（`KSU_TYPE`）

| 值 | 来源 | 额外打开的 config |
|---|---|---|
| `mambosu` | `VastCoreOS3/KernelSU` @ `xxksu`（hookless） | `KSU`、`KSU_TAMPER_SYSCALL_TABLE` |
| `official` | `tiann/KernelSU` @ `v3.3.2` | `KSU`、`KPROBES` |
| `bakasu` | `Baka-SU/BakaSU` @ `v4.2.0-rc3` | `KSU`、`KSU_MANUAL_HOOK`（关掉 GKI 专用的 `KSU_TRACEPOINT_HOOK`） |
| `sukisu` | `SukiSU-Ultra/SukiSU-Ultra` @ `v3.0.0` | `KSU`、`KPROBES` |
| `none` | — | 纯净内核，不带 root |

四者集成方式一致：跑上游 `kernel/setup.sh` 把 `kernel/` 挂进 `drivers/kernelsu`，再改 defconfig。官方 KernelSU 与 SukiSU 的 `Kconfig` 依赖 `KPROBES && EXT4_FS`，而本 defconfig 原本没有 `KPROBES`，所以这两项会自动 `-e KPROBES`；如果依赖没满足导致 `CONFIG_KSU` 没进 `.config`，脚本直接报错退出，不会产出“名义上有 KSU、实际没有”的内核。

### SUSFS（`susfs` 开关 / `WITH_SUSFS=true`）

内核侧补丁已入库：`susfs/50_add_susfs_in_kernel-4.19.patch`（19 个文件、686 行），取自 `susfs4ksu` 的 `kernel-4.19` 分支，并已按本内核源码 rebase（原版在 `fs/namei.c`、`fs/proc/task_mmu.c`、`include/linux/sched.h` 三处打不上）。套用用 `patch -p1 -F0`，**任何一处模糊匹配都会立刻失败退出**，不会把半套补丁编进内核。配套源文件 `fs/susfs.c`、`include/linux/susfs.h`、`include/linux/susfs_def.h` 放在 `susfs/tree/` 下，构建时复制进内核树。

**各 KSU 的 SUSFS 支持情况（实测 Kconfig 符号）：**

| KSU | 版本 | 内置 `KSU_SUSFS` | 结论 |
|---|---|---|---|
| `bakasu` | `v4.2.0-rc1` 起 | ✅ | 可用组合：`ksu=bakasu` + `susfs=true` |
| `official` | `v3.3.2` | ❌ | 只能靠外部 KSU 侧补丁，见下 |
| `sukisu` | `v3.0.0` | ❌ | 同上 |
| `mambosu` | `xxksu` | ❌ | 同上 |

BakaSU 的 `KSU_SUSFS` 帮助文字写得很直白：“This KSU driver support it for 4.3+ in KSU side, But the kernel side susfs compatibility MUST completed by yourself” —— 正好由本仓库的内核侧补丁补上。注意它的 hook 方式是 `choice`，默认 `KSU_TRACEPOINT_HOOK` 只支持 GKI2(5.10+)，脚本已自动切到 `KSU_MANUAL_HOOK`。

**已知缺口：其余 KSU 的侧补丁还没适配。** `susfs4ksu` 提供的 `10_enable_susfs_for_ksu.patch` 是针对老版 KernelSU 写的，实测对 `tiann/KernelSU v3.3.2`、`Baka-SU`、`VastCoreOS3` 的 `xxksu` 分支都大面积失败（`kernel/Makefile`、`kernel/selinux/*` 结构已变）。所以现在打开 `WITH_SUSFS` 只能得到内核接口，KSU 无法调用、`ksu_susfs` 工具也用不上。

需要时用 `SUSFS_KSU_PATCH=/path/to/xxx.patch` 挂上自己移植的 KSU 侧补丁，脚本会在 KSU 源码目录里以同样的 `-F0` 严格套用。

## 固定下来的几件事

1. **工具链固定 proton-clang 20210522**，`CC=clang`、`CLANG_TRIPLE=aarch64-linux-gnu-`，跟官核一致。
2. **版本号固定**：`uname -r` = `4.19.157-perf-g92c089fc2d37`。内核代码实际是 4.19.325，但设备侧 vendor 组件/老模块按 4.19.157 判断，所以 `patch_version.py` 会把 `Makefile` 顶部的 `SUBLEVEL` 改写成 157（已验证源码里所有 `KERNEL_VERSION(4, 19, x)` 阈值只有 0/1/110，改写不会翻转任何条件编译分支）。`-perf` 来自 defconfig 的 `CONFIG_LOCALVERSION`，`-g92c089fc2d37` 是 `env.sh` 里写死的 `LOCALVERSION`（`LOCALVERSION=auto` 可切回真实提交号）。这个变量必须 `export`，否则 `scripts/setlocalversion` 会认为未指定，退化成 `-perf+`。
3. **`scripts/mkcompile_h` 打补丁**：`LINUX_COMPILER` 固定输出 `clang version 10.0.7 for Android NDK, GNU ld (binutils-2.27-bd24d23f) 2.27.0.20170315`，避免 `/proc/version`、`uname -v` 暴露真实 clang 版本。

## 注意

- 只适用于 **MIUI / HyperOS**（alioth / 红米 K40 / POCO F3 / 小米 11X）。刷到 AOSP 系 ROM 会黑屏。
- zip 只替换 `Image`，**不动 dtb / dtbo**。
- 本仓库不含内核源码；内核遵循 GPL-2.0，脚本同样 GPL-2.0。
- `anykernel3/` 里是 [@liyafe1997](https://github.com/liyafe1997/AnyKernel3) 的 AnyKernel3，proton-clang 来自 [@kdrag0n](https://github.com/kdrag0n/proton-clang)，均按原许可证分发。
