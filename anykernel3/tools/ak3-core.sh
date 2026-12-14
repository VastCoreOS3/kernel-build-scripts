### AnyKernel methods — 精简版（alioth / MIUI，只替换 boot 分区 Image）
## 基于 osm0sis AnyKernel3（kona 分支 @ 1ae369a）裁剪，裁剪内容：
##   - 只保留 magiskboot 路径：去掉 mkimage / unpackelf / elftool / mboot / rkcrc /
##     mkbootimg / mkmtkhdr / futility / AVB(boot_signer) / nandwrite / dumpimage 分支
##   - 去掉 vendor_boot、vendor_dlkm、dtbo 相关（flash_generic / flash_dtbo）
##   - 去掉 ramdisk 解包与重打包（本内核只换 Image，不碰 ramdisk）
##   - 去掉 patch_string / patch_fstab / patch_prop 等 ramdisk 文本改写函数
## 需要完整版时：git log 里 704f9d6 之前的 anykernel3/tools/ak3-core.sh，或上游 AnyKernel3

OUTFD=$1;

[ "$home" ] || home=$PWD;
bootimg=$home/boot.img;
bin=$home/tools;
split_img=$home/split_img;

### output/testing functions:
# ui_print "<text>" [...]
ui_print() {
  until [ ! "$1" ]; do
    echo "ui_print $1
      ui_print" >> /proc/self/fd/$OUTFD;
    shift;
  done;
}

# abort ["<text>" [...]]
abort() {
  ui_print " " "$@";
  exit 1;
}

###

### dump_boot functions:
# split_boot (dump and split image only)
split_boot() {
  # customdd 必须是全局：flash_boot 里要用（上游同样如此）
  local rc dumpfail;

  if [ ! -e "$(echo $block | cut -d\  -f1)" ]; then
    abort "Invalid partition. Aborting...";
  fi;
  if [ "$(echo $block | grep ' ')" ]; then
    customdd="$(echo $block | cut -d\  -f2-)";
    block="$(echo $block | cut -d\  -f1)";
  else
    customdd="bs=1048576";
  fi;

  dd if=$block of=$bootimg $customdd;
  [ $? != 0 ] && dumpfail=1;

  mkdir -p $split_img;
  cd $split_img;
  $bin/magiskboot unpack -h $bootimg; rc=$?;
  case $rc in
    1) dumpfail=1;;
    2) touch chromeos;;
  esac;
  cd $home;

  if [ "$rc" != 0 -o "$dumpfail" ]; then
    abort "Dumping/splitting image failed. Aborting...";
  fi;
}
###

### write_boot functions:
# flash_boot (build and write image only)
flash_boot() {
  local i kernel ramdisk comp magisk_patched rc;

  cd $home;
  kernel=$home/Image;
  [ -f "$kernel" ] || kernel=$(ls $split_img/kernel* 2>/dev/null | grep -v 'kernel_dtb' | tail -n1);
  ramdisk=$(ls $split_img/ramdisk.cpio* 2>/dev/null | tail -n1);

  cd $split_img;
  [ "$kernel" ] && [ "$kernel" != "$PWD/kernel" ] && cp -f $kernel kernel;
  [ "$ramdisk" ] && [ "$ramdisk" != "$PWD/ramdisk.cpio" ] && cp -f $ramdisk ramdisk.cpio;

  # Magisk 修补过 ramdisk 时同步处理内核，避免刷完丢 root
  case $kernel in
    *Image*)
      $bin/magiskboot cpio ramdisk.cpio test;
      magisk_patched=$?;
      if [ $((magisk_patched & 3)) -eq 1 ]; then
        ui_print " " "Magisk detected! Patching kernel so reflashing Magisk is not necessary...";
        comp=$($bin/magiskboot decompress kernel 2>&1 | grep -vE 'raw|zimage' | sed -n 's;.*\[\(.*\)\];\1;p');
        $bin/magiskboot split $kernel >/dev/null 2>&1 || $bin/magiskboot decompress $kernel kernel 2>/dev/null;
        $bin/magiskboot hexpatch kernel 736B69705F696E697472616D667300 77616E745F696E697472616D667300;
        if [ "$comp" ]; then
          if $bin/magiskboot compress=$comp kernel kernel.$comp; then
            mv -f kernel.$comp kernel;
          fi;
        fi;
        [ ! -f .magisk ] && $bin/magiskboot cpio ramdisk.cpio "extract .backup/.magisk .magisk";
        [ -f .magisk ] && export $(cat .magisk);
        for i in dtb extra kernel_dtb recovery_dtbo; do
          [ -f $i ] && $bin/magiskboot dtb $i patch;
        done;
      fi;
    ;;
  esac;

  # 不重打包 vbmeta flag：MIUI 上改它会让 AVB 状态和官方不一致
  export PATCHVBMETAFLAG=false;

  $bin/magiskboot repack $bootimg $home/boot-new.img; rc=$?;
  unset PATCHVBMETAFLAG;
  if [ "$rc" != 0 ]; then
    abort "Repacking image failed. Aborting...";
  fi;
  [ -f .magisk ] && touch $home/magisk_patched;

  cd $home;
  if [ ! -f boot-new.img ]; then
    abort "No repacked image found to flash. Aborting...";
  elif [ "$(wc -c < boot-new.img)" -gt "$(wc -c < boot.img)" ]; then
    abort "New image larger than target partition. Aborting...";
  fi;

  blockdev --setrw $block 2>/dev/null;
  if [ "$customdd" ]; then
    dd if=/dev/zero of=$block $customdd 2>/dev/null;
    dd if=boot-new.img of=$block $customdd;
  else
    cat boot-new.img /dev/zero > $block 2>/dev/null || true;
  fi;
  if [ $? != 0 ]; then
    abort "Flashing image failed. Aborting...";
  fi;
}

###

### configuration/setup functions:
# setup_ak
setup_ak() {
  local parttype name part target;

  # slot detection enabled by is_slot_device=1 or auto (from anykernel.sh)
  case $is_slot_device in
    1|auto)
      slot=$(getprop ro.boot.slot_suffix 2>/dev/null);
      [ "$slot" ] || slot=$(grep -o 'androidboot.slot_suffix=.*$' /proc/cmdline | cut -d\  -f1 | cut -d= -f2);
      if [ ! "$slot" ]; then
        slot=$(getprop ro.boot.slot 2>/dev/null);
        [ "$slot" ] || slot=$(grep -o 'androidboot.slot=.*$' /proc/cmdline | cut -d\  -f1 | cut -d= -f2);
        [ "$slot" ] && slot=_$slot;
      fi;
      if [ "$slot" ]; then
        if [ -d /postinstall/tmp -a ! "$slot_select" ]; then
          slot_select=inactive;
        fi;
        case $slot_select in
          inactive)
            case $slot in
              _a) slot=_b;;
              _b) slot=_a;;
            esac;
          ;;
        esac;
      fi;
      if [ ! "$slot" -a "$is_slot_device" == 1 ]; then
        abort "Unable to determine active slot. Aborting...";
      fi;
    ;;
  esac;

  # 只认 boot 分区：MIUI / HyperOS 的 kernel、ramdisk、dtb 都在 boot.img 里
  cd $home;
  parttype="ramdisk init_boot boot BOOT LNX android_boot bootimg";
  for name in $parttype; do
    for part in $name$slot $name; do
      if [ -e /dev/block/by-name/$part ]; then
        target=/dev/block/by-name/$part;
      elif [ -e /dev/block/bootdevice/by-name/$part ]; then
        target=/dev/block/bootdevice/by-name/$part;
      elif [ -e /dev/block/platform/*/by-name/$part ]; then
        target=/dev/block/platform/*/by-name/$part;
      elif [ -e /dev/block/platform/*/*/by-name/$part ]; then
        target=/dev/block/platform/*/*/by-name/$part;
      elif [ -e /dev/$part ]; then
        target=/dev/$part;
      fi;
      [ "$target" ] && break 2;
    done;
  done;
  [ "$target" ] || abort "Unable to determine $block partition. Aborting...";
  block=$(ls $target 2>/dev/null);
}
###

### end methods

setup_ak;
