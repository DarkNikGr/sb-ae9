# Out-of-tree build of snd-hda-core from v7.3.10 sources + the AE-9 posted-write fix.
# Builds against v7.0 and later; see the header probe below.
# Mirrors sound/hda/core/Makefile for this kernel's config (COMPONENT=y, I915=y).
snd-hda-core-y := hda_bus_type.o bus.o device.o sysfs.o \
	regmap.o controller.o stream.o array.o hdmi_chmap.o trace.o \
	component.o i915.o
CFLAGS_trace.o := -I$(src)
obj-m += snd-hda-core.o

# The unsol_disabled field and snd_hdac_device_disable_unsol() came with a
# stable fix.  Build them only when the target kernel's headers have them, so
# the module exports what that kernel's snd-hda-codec expects.
ifneq ($(KERNELRELEASE),)
ifneq ($(shell grep -s 'unsol_disabled' $(srctree)/include/sound/hdaudio.h),)
ccflags-y += -DAE9_HDAC_HAS_UNSOL_DISABLED
endif
endif
KDIR ?= /lib/modules/$(shell uname -r)/build
all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
