### AnyKernel3 Ramdisk Mod Script — RMX3700 / RMX3701 (realme GT Neo5 SE)
### Flashes ONLY the kernel Image inside boot partition — NEVER touches userdata or filesystems!

properties() { '
kernel.string=Obsidian Kernel | RMX3701 5.10.276 LTS + KernelSU-Next + SUSFS v2.4.0 + BBRv3
do.devicecheck=0
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=RMX3701
device.name2=RMX3700
device.name3=RE58D1L1
supported.versions=15-16
supported.patchlevels=
'; }

block=boot;
is_slot_device=1;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;

. tools/ak3-core.sh;

dump_boot;
write_boot;
