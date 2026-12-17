EXTRA_OEMESON:append = " -Ddefault_library=static"
# LTO on pixman hides exports from static archives, breaking downstream
# linkers (qemu-system-native's ui/surface.h inline accessors fail to
# resolve pixman_image_get_*). Keep static default but build without LTO.
EXTRA_OEMESON:append = " -Db_lto=false"