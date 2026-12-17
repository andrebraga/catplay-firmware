# Under the uninative gcc+ld combo in this build, qemu-system-native's LTO
# link fails to see pixman-native's exports from the static-inline wrappers
# in include/ui/surface.h. Disable LTO on the native build.
EXTRA_OEMESON += "-Db_lto=false"
