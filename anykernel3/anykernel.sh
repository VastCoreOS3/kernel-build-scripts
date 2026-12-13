# AnyKernel3 Ramdisk Mod Script — alioth 精简版
# 基于 osm0sis @ xda-developers 的 AnyKernel3（kona @ 1ae369a）裁剪
# 只服务 alioth 的 MIUI / HyperOS：只替换 boot 分区 Image，不碰 ramdisk / dtbo / vendor_boot

## AnyKernel setup
# begin properties
properties() { '
do.devicecheck=0
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=alioth
device.name2=aliothin
supported.versions=
supported.patchlevels=
'; } # end properties

# shell variables
block=boot;
is_slot_device=auto;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;
no_block_display=1

## AnyKernel methods (DO NOT CHANGE)
# import patching functions/variables - see for reference
. tools/ak3-core.sh;

## 只换 Image，不做 ROM 识别，也不写 dtb
mv $home/kernels/Image $home/Image;

# 需要连 dtb 一起刷（例如改了面板参数）时取消下面这行的注释；
# 默认不刷，避免动到设备树引起锁屏亮度跳变等问题
# mv $home/kernels/dtb $home/dtb;

## AnyKernel boot install
split_boot;
flash_boot;
## end boot install
