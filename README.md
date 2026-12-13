# kernel-build-scripts

alioth（SM8250 / kona）内核的构建逻辑集中放在这里：**源码在内核仓库，构建脚本在这个仓库**。

配套内核仓库：[VastCoreOS3/kernel_xiaomi_sm8250_mod](https://github.com/VastCoreOS3/kernel_xiaomi_sm8250_mod)（分支 `android15-lineage22-mod`）

## 目录结构

```
.
├── .github/workflows/build.yml   # 唯一构建入口：手动触发，先 checkout 内核仓库再调用脚本
├── scripts/
│   ├── env.sh                    # 公共变量与默认值（所有脚本 source 它）
│   ├── setup-env.sh              # 安装编译依赖 + 建 swap
│   ├── toolchain.sh              # 下载 proton-clang 20210522
│   ├── patch_mkcompile_h.py      # 固定 LINUX_COMPILER 为官核字符串（幂等）
│   ├── build.sh                  # 配置 + 编译（可选集成 MamboSU），产出 Image
│   └── pack.sh                   # 用 AnyKernel3(kona) 把 Image 打成可刷入 zip
├── .gitignore
└── README.md
```

## 用 GitHub Actions 构建

Actions 页面 → **Build Alioth Kernel** → Run workflow，参数：

| 参数 | 默认 | 说明 |
|---|---|---|
| `kernel_ref` | `android15-lineage22-mod` | 要编的内核分支 / tag / commit |
| `with_mambosu` | `true` | 是否集成 MamboSU（hookless KSU） |
| `make_zip` | `true` | 是否额外打 AnyKernel3 可刷入 zip |

产物（artifact）：

- `Alioth_Kernel_<MamboSU|Stock>_<日期>-<短提交号>`：`Image`
- `Alioth_AnyKernel3_<MamboSU|Stock>_<日期>-<短提交号>`：可刷入 zip（`make_zip` 打开时）
- `build-log`：完整编译日志

> workflow 在本仓库里，所以**内核仓库推送不会自动触发构建**（跨仓库自动触发需要 PAT + `repository_dispatch`）。要么手动 Run，要么后续给本仓库加一个带凭据的 dispatch 监听。

## 本地构建

```bash
# 1. 取本仓库 + 内核源码
git clone https://github.com/VastCoreOS3/kernel-build-scripts.git
cd kernel-build-scripts
git clone -b android15-lineage22-mod --depth 1 \
  https://github.com/VastCoreOS3/kernel_xiaomi_sm8250_mod.git kernel
export KERNEL_DIR="$PWD/kernel"

# 2. 环境（装依赖 + swap；桌面机可 SWAP_SIZE=0 跳过 swap）
bash scripts/setup-env.sh

# 3. 工具链
bash scripts/toolchain.sh

# 4. 编译（WITH_MAMBOSU=true 则集成 MamboSU，默认 false）
WITH_MAMBOSU=false JOBS=$(nproc) bash scripts/build.sh

# 5. 打包可刷入 zip（可选）
bash scripts/pack.sh
```

## 脚本与环境变量

| 变量 | 默认 | 作用 |
|---|---|---|
| `KERNEL_DIR` | `./kernel` | 内核源码目录，必须存在 |
| `OUT_DIR` | `out` | 相对内核目录的输出目录 |
| `DEFCONFIG` | `alioth_defconfig` | 编译配置 |
| `JOBS` | `nproc` | 并行度 |
| `WITH_MAMBOSU` | `false` | 是否集成 MamboSU |
| `LOCALVERSION` | `-g<12 位提交号>` | `uname -r` 后缀 |
| `PROTON_TAG` | `20210522` | proton-clang 版本 |
| `SWAP_SIZE` | `5G` | `setup-env.sh` 建的 swap，`0` 跳过 |
| `ZIP_NAME` | 自动 | 自定义 zip 名 |

## 固定下来的两件事

1. **工具链固定 proton-clang 20210522**，`CC=clang`、`CLANG_TRIPLE=aarch64-linux-gnu-`，跟官核一致。
2. **`scripts/mkcompile_h` 打补丁**：`LINUX_COMPILER` 固定输出 `clang version 10.0.7 for Android NDK, GNU ld (binutils-2.27-bd24d23f) 2.27.0.20170315`，避免 `/proc/version`、`uname -v` 暴露真实 clang 版本。

## 注意

- 只适用于 **MIUI / HyperOS**（alioth / 红米 K40 / POCO F3 / 小米 11X）。刷到 AOSP 系 ROM 会黑屏。
- zip 只替换 `Image`，**不动 dtb / dtbo**。
- 本仓库不含内核源码；内核遵循 GPL-2.0，脚本同样 GPL-2.0。
