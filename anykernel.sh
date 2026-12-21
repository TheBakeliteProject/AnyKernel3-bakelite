### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=
do.devicecheck=0
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties


### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

# boot shell variables
BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
KERNEL_XZ_RECOMPRESS=gzip; # gzip (bootloader-safe) or none (raw Image)

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
dump_boot; # use split_boot to skip ramdisk unpack, e.g. for devices with init_boot ramdisk

# init.rc
backup_file init.rc;
replace_string init.rc "cpuctl cpu,timer_slack" "mount cgroup none /dev/cpuctl cpu" "mount cgroup none /dev/cpuctl cpu,timer_slack";

# init.tuna.rc
backup_file init.tuna.rc;
insert_line init.tuna.rc "nodiratime barrier=0" after "mount_all /fstab.tuna" "\tmount ext4 /dev/block/platform/omap/omap_hsmmc.0/by-name/userdata /data remount nosuid nodev noatime nodiratime barrier=0";
append_file init.tuna.rc "bootscript" init.tuna;

# fstab.tuna
backup_file fstab.tuna;
patch_fstab fstab.tuna /system ext4 options "noatime,barrier=1" "noatime,nodiratime,barrier=0";
patch_fstab fstab.tuna /cache ext4 options "barrier=1" "barrier=0,nomblk_io_submit";
patch_fstab fstab.tuna /data ext4 options "data=ordered" "nomblk_io_submit,data=writeback";
append_file fstab.tuna "usbdisk" fstab;

# Ensure first-stage ramdisk fstab supports EROFS for logical partitions
# (e.g. Samsung M32 boot.img ramdisk ships ext4-only fstab.mt6768/fstab.mt6769t)
patch_erofs_fstab() {
  local fstab tmp;
  for fstab in "$RAMDISK"/fstab.* "$RAMDISK"/first_stage_ramdisk/fstab.*; do
    [ -f "$fstab" ] || continue;
    case "$(basename "$fstab")" in
      *~|*.bak|*.tmp) continue ;;
    esac;
    tmp="$fstab.erofs.tmp";
    awk '
      { lines[NR] = $0 }
      /^[ \t]*(system|system_ext|vendor|product|odm)[ \t]+\/(system|system_ext|vendor|product|odm)[ \t]+erofs[ \t]+/ {
        has_erofs[$2] = 1
      }
      END {
        added = 0
        for (i = 1; i <= NR; i++) {
          line = lines[i]
          if (line ~ /^[ \t]*(system|system_ext|vendor|product|odm)[ \t]+\/(system|system_ext|vendor|product|odm)[ \t]+ext4[ \t]+/) {
            split(line, f)
            mp = f[2]
            if (!has_erofs[mp]) {
              erofs_line = line
              sub(/[ \t]+ext4[ \t]+/, "\terofs\t", erofs_line)
              gsub(/,barrier=[01]|barrier=[01],/, "", erofs_line)
              print erofs_line
              has_erofs[mp] = 1
              added = 1
            }
          }
          print line
        }
        if (added) exit 0
        exit 2
      }
    ' "$fstab" > "$tmp";
    case $? in
      0)
        ui_print "Added EROFS entries to $(basename "$fstab")";
        mv -f "$tmp" "$fstab";
      ;;
      *)
        rm -f "$tmp";
      ;;
    esac;
  done;
}

patch_erofs_fstab;

# decompress XZ-packed kernel (Image.xz-dtb / Image.xz) before repacking boot
unpack_xz_kernel() {
  local src is_dtb tmpdir out_base;
  if [ -f "$AKHOME/Image.xz-dtb" ]; then
    src="$AKHOME/Image.xz-dtb";
    is_dtb=1;
  elif [ -f "$AKHOME/Image.xz" ]; then
    src="$AKHOME/Image.xz";
    is_dtb=0;
  else
    return 0;
  fi;

  ui_print "Decompressing XZ kernel image...";
  tmpdir="$AKHOME/xz_tmp";
  rm -rf "$tmpdir";
  mkdir -p "$tmpdir";
  cd "$tmpdir";

  if [ "$is_dtb" = "1" ]; then
    if ! magiskboot split -n "$src" >&2 || [ ! -s kernel ]; then
      cd "$AKHOME";
      rm -rf "$tmpdir";
      abort "Failed to split Image.xz-dtb. Aborting...";
    fi;
  else
    cp -f "$src" kernel;
  fi;

  if ! magiskboot decompress kernel Image >&2 || [ ! -s Image ]; then
    echo "magiskboot decompress failed, falling back to busybox xz..." >&2;
    rm -f Image;
    if ! xz -dc kernel > Image; then
      rm -f Image;
      if ! unxz -c kernel > Image; then
        cd "$AKHOME";
        rm -rf "$tmpdir";
        abort "Failed to decompress XZ kernel. Aborting...";
      fi;
    fi;
  fi;
  if [ ! -s Image ]; then
    cd "$AKHOME";
    rm -rf "$tmpdir";
    abort "Decompressed kernel image is empty. Aborting...";
  fi;
  rm -f kernel;

  case "${KERNEL_XZ_RECOMPRESS:-gzip}" in
    gzip|gz)
      ui_print "Recompressing kernel as gzip for bootloader compatibility...";
      if ! magiskboot compress=gzip Image Image.gz >&2 || [ ! -s Image.gz ]; then
        rm -f Image.gz;
        if ! gzip -9c Image > Image.gz; then
          cd "$AKHOME";
          rm -rf "$tmpdir";
          abort "Failed to gzip kernel. Aborting...";
        fi;
      fi;
      rm -f Image;
      out_base="Image.gz";
    ;;
    none|raw)
      out_base="Image";
    ;;
    *)
      cd "$AKHOME";
      rm -rf "$tmpdir";
      abort "Unsupported KERNEL_XZ_RECOMPRESS=$KERNEL_XZ_RECOMPRESS. Aborting...";
    ;;
  esac;

  if [ "$is_dtb" = "1" ] && [ -f kernel_dtb ]; then
    cat "$out_base" kernel_dtb > "$AKHOME/${out_base}-dtb";
    rm -f "$out_base" kernel_dtb;
  else
    mv -f "$out_base" "$AKHOME/$out_base";
  fi;

  rm -f "$src";
  cd "$AKHOME";
  rm -rf "$tmpdir";
}

unpack_xz_kernel;

write_boot;

