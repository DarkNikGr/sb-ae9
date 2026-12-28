# Out-of-tree build of snd-hda-codec-ca0132 from v7.0 sources (+ AE-9 quirk).
# The private headers follow v7.3.10; the layouts the driver relies on are
# supersets that also match v7.0 to v7.3.9.
snd-hda-codec-ca0132-y := ca0132.o
obj-m += snd-hda-codec-ca0132.o

# Probe the target kernel's headers, not its version: stable kernels pick up
# these API changes at different releases (7.3.10 upstream, earlier in some
# distribution kernels).
ifneq ($(KERNELRELEASE),)
ifneq ($(shell grep -s 'snd_ctl_add_vmaster_hook.struct snd_card' $(srctree)/include/sound/control.h),)
ccflags-y += -DAE9_VMASTER_HOOK_HAS_CARD
endif
endif
KDIR ?= /lib/modules/$(shell uname -r)/build
all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules
clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
