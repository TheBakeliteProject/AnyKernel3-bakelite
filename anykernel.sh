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

write_boot;

