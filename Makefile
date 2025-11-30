#!/usr/bin/make -f
# Embedded Linux Build System
# Builds U-Boot, Linux kernel, and Debian rootfs for ARM32

# Configuration - Modify these as needed
UBOOT_VERSION ?= 2022.10
UBOOT_DEFCONFIG ?= mx53cx9020_defconfig
KERNEL_VERSION ?= 6.17.8
KERNEL_DEFCONFIG ?= 
DEVICE_TREE ?= nxp/imx/imx53-cx9020.dtb
CCAT_REF ?= bad66e0628c81b967783d678fc14aabeff9763d6
BUILD_CCAT ?= no
BUILD_ETHERCAT ?= yes
ETHERCAT_VERSION ?= 1.6.8
DEBIAN_RELEASE ?= trixie
ROOT_PASSWORD ?= root
LOCALE ?= en_US.UTF-8
TIMEZONE ?= UTC
FIRSTBOOT_PROMPT ?= no

# Additional packages to install in rootfs
EXTRA_PACKAGES ?= vim-nox wget i2c-tools usbutils \
	git build-essential curl autoconf automake libtool \
	pkg-config flex bison bc rustup

# Install kernel headers for on-device development
INSTALL_KERNEL_HEADERS ?= yes

# Install kernel sources to /usr/src/linux-$(KERNEL_VERSION)
# NOTE: We copy the .config, System.map and Module.symvers to allow
# out-of-tree module builds on the final image
INSTALL_KERNEL_SOURCES ?= yes

# Toolchain
CROSS_COMPILE ?= arm-linux-gnueabihf-
ARCH ?= arm

# Directories
BUILD_DIR := $(CURDIR)/build
DOWNLOAD_DIR := $(BUILD_DIR)/downloads
PATCH_DIR := $(CURDIR)/patches
BOOTFS_OVERLAY_DIR := $(CURDIR)/bootfs-overlay
ROOTFS_OVERLAY_DIR := $(CURDIR)/rootfs-overlay
OUTPUT_DIR := $(BUILD_DIR)/output
ROOTFS_DIR := $(BUILD_DIR)/rootfs
STATE_DIR := $(BUILD_DIR)/.state

UBOOT_SRC := $(BUILD_DIR)/u-boot-$(UBOOT_VERSION)
UBOOT_BUILD := $(BUILD_DIR)/u-boot-build
KERNEL_SRC := $(BUILD_DIR)/linux-$(KERNEL_VERSION)
KERNEL_BUILD := $(BUILD_DIR)/linux-build
CCAT_SRC := $(BUILD_DIR)/CCAT
ETHERCAT_SRC := $(BUILD_DIR)/ethercat-$(ETHERCAT_VERSION)
ETHERCAT_BUILD := $(BUILD_DIR)/ethercat-build

# Image configuration
IMAGE_FILE := $(OUTPUT_DIR)/sdcard.img
IMAGE_SIZE_MB ?= 4096
BOOT_SIZE_MB ?= 256
ROOT_SIZE_MB ?= 3584

SYSTEM_PACKAGES = systemd udev dbus ca-certificates locales \
	systemd-resolved systemd-timesyncd parted openssh-server

# Targets
.PHONY: all clean distclean uboot kernel rootfs image help

all: image

help:
	@echo "Embedded Linux Build System"
	@echo ""
	@echo "Available targets:"
	@echo "  all         - Build everything and create SD card image (default)"
	@echo "  uboot       - Download, patch, and compile U-Boot"
	@echo "  kernel      - Download, patch, and compile Linux kernel"
	@echo "  ccat        - Clone and build CCAT drivers"
	@echo "  rootfs      - Create and customize Debian rootfs"
	@echo "  image       - Create bootable SD card image"
	@echo "  clean       - Remove build artifacts (keep downloads)"
	@echo "  distclean   - Remove everything including downloads"
	@echo "  menuconfig  - Configure kernel"
	@echo "  uboot-menuconfig - Configure U-Boot"
	@echo ""
	@echo "Configuration variables:"
	@echo "  UBOOT_VERSION=$(UBOOT_VERSION)"
	@echo "  UBOOT_DEFCONFIG=$(UBOOT_DEFCONFIG)"
	@echo "  KERNEL_VERSION=$(KERNEL_VERSION)"
	@echo "  KERNEL_DEFCONFIG=$(KERNEL_DEFCONFIG)"
	@echo "  DEVICE_TREE=$(DEVICE_TREE)"
	@echo "  BUILD_CCAT=$(BUILD_CCAT) (yes/no)"
	@echo "  CCAT_REF=$(CCAT_REF)"
	@echo "  BUILD_ETHERCAT=$(BUILD_ETHERCAT) (yes/no)"
	@echo "  ETHERCAT_VERSION=$(ETHERCAT_VERSION)"
	@echo "  DEBIAN_RELEASE=$(DEBIAN_RELEASE)"
	@echo "  ROOT_PASSWORD=$(ROOT_PASSWORD)"
	@echo "  LOCALE=$(LOCALE)"
	@echo "  TIMEZONE=$(TIMEZONE)"
	@echo "  FIRSTBOOT_PROMPT=$(FIRSTBOOT_PROMPT) (yes to prompt user on first boot)"
	@echo "  EXTRA_PACKAGES=$(EXTRA_PACKAGES)"
	@echo "  INSTALL_KERNEL_HEADERS=$(INSTALL_KERNEL_HEADERS) (yes/no)"
	@echo "  INSTALL_KERNEL_SOURCES=$(INSTALL_KERNEL_SOURCES) (yes/no)"
	@echo "  CROSS_COMPILE=$(CROSS_COMPILE)"
	@echo "  IMAGE_SIZE_MB=$(IMAGE_SIZE_MB)"

# Configuration checks and warnings
ifeq ($(BUILD_CCAT),yes)
ifeq ($(BUILD_ETHERCAT),yes)
$(warning )
$(warning *** WARNING: Both BUILD_CCAT and BUILD_ETHERCAT are enabled ***)
$(warning *** The IgH EtherCAT Master includes its own CCAT driver. ***)
$(warning *** You must unload the Beckhoff CCAT module before using the EtherCAT Master: ***)
$(warning ***   rmmod ccat_update ccat_netdev ccat_gpio ccat_sram ccat_systemtime ccat ***)
$(warning *** Then load the EtherCAT Master modules instead or use ethercatctl after providing a config in /etc/ethercat.conf. ***)
$(warning )
endif
endif

# Create necessary directories
$(BUILD_DIR) $(DOWNLOAD_DIR) $(OUTPUT_DIR) $(ROOTFS_DIR) $(STATE_DIR):
	mkdir -p $@

# ============================================================================
# U-Boot
# ============================================================================

$(DOWNLOAD_DIR)/u-boot-$(UBOOT_VERSION).tar.bz2: | $(DOWNLOAD_DIR)
	@echo "==> Downloading U-Boot $(UBOOT_VERSION)..."
	wget -c -O $@ https://ftp.denx.de/pub/u-boot/u-boot-$(UBOOT_VERSION).tar.bz2

$(UBOOT_SRC)/.extracted: $(DOWNLOAD_DIR)/u-boot-$(UBOOT_VERSION).tar.bz2 | $(BUILD_DIR)
	@echo "==> Extracting U-Boot..."
	tar -xjf $< -C $(BUILD_DIR)
	touch $@

$(UBOOT_SRC)/.patched: $(UBOOT_SRC)/.extracted
	@echo "==> Patching U-Boot..."
	@if [ -d $(PATCH_DIR)/uboot ]; then \
		for patch in $(PATCH_DIR)/uboot/*.patch; do \
			if [ -f "$$patch" ]; then \
				echo "Applying $$patch"; \
				patch -d $(UBOOT_SRC) -p1 < "$$patch"; \
			fi; \
		done; \
	else \
		echo "No U-Boot patches found in $(PATCH_DIR)/uboot/"; \
	fi
	touch $@

$(UBOOT_SRC)/.configured: $(UBOOT_SRC)/.patched
	@echo "==> Configuring U-Boot..."
	@mkdir -p $(UBOOT_BUILD)
	@if [ -f $(CURDIR)/uboot.config ]; then \
		echo "Using custom uboot.config"; \
		cp $(CURDIR)/uboot.config $(UBOOT_BUILD)/.config; \
		$(MAKE) -C $(UBOOT_SRC) O=$(UBOOT_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) olddefconfig; \
	elif [ -n "$(UBOOT_DEFCONFIG)" ]; then \
		echo "Using defconfig: $(UBOOT_DEFCONFIG)"; \
		$(MAKE) -C $(UBOOT_SRC) O=$(UBOOT_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) $(UBOOT_DEFCONFIG); \
	else \
		echo "ERROR: Please set UBOOT_DEFCONFIG, create uboot.config, or run 'make uboot-menuconfig' first"; \
		exit 1; \
	fi
	touch $@

$(UBOOT_BUILD)/u-boot.bin: $(UBOOT_SRC)/.configured
	@echo "==> Building U-Boot..."
	$(MAKE) -C $(UBOOT_SRC) O=$(UBOOT_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) -j$(shell nproc)

$(UBOOT_BUILD)/NK.bin: $(UBOOT_BUILD)/u-boot.bin
	@echo "==> Post-processing U-Boot (creating NK.bin)..."
	cd $(UBOOT_BUILD) && $(UBOOT_SRC)/make_nk.py u-boot-dtb.bin NK.bin

uboot: $(UBOOT_BUILD)/NK.bin
	@echo "==> U-Boot build complete (output: NK.bin)"

uboot-menuconfig: $(UBOOT_SRC)/.patched
	@mkdir -p $(UBOOT_BUILD)
	$(MAKE) -C $(UBOOT_SRC) O=$(UBOOT_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) menuconfig
	cp $(UBOOT_BUILD)/.config $(CURDIR)/uboot.config

# ============================================================================
# Linux Kernel
# ============================================================================

$(DOWNLOAD_DIR)/linux-$(KERNEL_VERSION).tar.xz: | $(DOWNLOAD_DIR)
	@echo "==> Downloading Linux kernel $(KERNEL_VERSION)..."
	wget -c -O $@ https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$(KERNEL_VERSION).tar.xz

$(KERNEL_SRC)/.extracted: $(DOWNLOAD_DIR)/linux-$(KERNEL_VERSION).tar.xz | $(BUILD_DIR)
	@echo "==> Extracting Linux kernel..."
	tar -xJf $< -C $(BUILD_DIR)
	touch $@

$(KERNEL_SRC)/.patched: $(KERNEL_SRC)/.extracted
	@echo "==> Patching Linux kernel..."
	@if [ -d $(PATCH_DIR)/kernel ]; then \
		for patch in $(PATCH_DIR)/kernel/*.patch; do \
			if [ -f "$$patch" ]; then \
				echo "Applying $$patch"; \
				patch -d $(KERNEL_SRC) -p1 < "$$patch"; \
			fi; \
		done; \
	else \
		echo "No kernel patches found in $(PATCH_DIR)/kernel/"; \
	fi
	touch $@

$(KERNEL_SRC)/.configured: $(KERNEL_SRC)/.patched
	@echo "==> Configuring Linux kernel..."
	@mkdir -p $(KERNEL_BUILD)
	@if [ -f $(CURDIR)/kernel.config ]; then \
		echo "Using custom kernel.config"; \
		cp $(CURDIR)/kernel.config $(KERNEL_BUILD)/.config; \
		$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) olddefconfig; \
	elif [ -n "$(KERNEL_DEFCONFIG)" ]; then \
		echo "Using defconfig: $(KERNEL_DEFCONFIG)"; \
		$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) $(KERNEL_DEFCONFIG); \
	else \
		echo "ERROR: Please set KERNEL_DEFCONFIG, create kernel.config, or run 'make menuconfig' first"; \
		exit 1; \
	fi
	touch $@

$(KERNEL_BUILD)/arch/arm/boot/zImage: $(KERNEL_SRC)/.configured
	@echo "==> Building Linux kernel..."
	$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) zImage modules dtbs -j$(shell nproc)

kernel: $(KERNEL_BUILD)/arch/arm/boot/zImage
	@echo "==> Kernel build complete"

menuconfig: $(KERNEL_SRC)/.patched
	@mkdir -p $(KERNEL_BUILD)
	$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) menuconfig
	cp $(KERNEL_BUILD)/.config $(CURDIR)/kernel.config

# ============================================================================
# CCAT Drivers
# ============================================================================

ifeq ($(BUILD_CCAT),yes)

$(CCAT_SRC)/.cloned:
	@echo "==> Cloning CCAT drivers (ref: $(CCAT_REF))..."
	git clone https://github.com/Beckhoff/CCAT.git $(CCAT_SRC)
	cd $(CCAT_SRC) && git checkout $(CCAT_REF)
	touch $@

$(CCAT_SRC)/.patched: $(CCAT_SRC)/.cloned
	@echo "==> Patching CCAT drivers..."
	@if [ -d $(PATCH_DIR)/ccat ]; then \
		for patch in $(PATCH_DIR)/ccat/*.patch; do \
			if [ -f "$$patch" ]; then \
				echo "Applying $$patch"; \
				patch -d $(CCAT_SRC) -p1 < "$$patch"; \
			fi; \
		done; \
	else \
		echo "No CCAT patches found in $(PATCH_DIR)/ccat/"; \
	fi
	touch $@

$(CCAT_SRC)/.built: $(KERNEL_BUILD)/arch/arm/boot/zImage $(CCAT_SRC)/.patched
	@echo "==> Building CCAT drivers..."
	$(MAKE) -C $(CCAT_SRC) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) KDIR=$(KERNEL_BUILD)
	touch $@

ccat: $(CCAT_SRC)/.built
	@echo "==> CCAT drivers build complete"

else

# Dummy targets when CCAT is disabled
$(CCAT_SRC)/.built:
	@echo "==> Skipping CCAT drivers (BUILD_CCAT=no)"
	@mkdir -p $(CCAT_SRC)
	touch $@

ccat:
	@echo "==> CCAT drivers disabled (BUILD_CCAT=no)"

endif

# ============================================================================
# IgH EtherCAT Master
# ============================================================================

ifeq ($(BUILD_ETHERCAT),yes)

$(DOWNLOAD_DIR)/ethercat-$(ETHERCAT_VERSION).tar.gz: | $(DOWNLOAD_DIR)
	@echo "==> Downloading IgH EtherCAT Master $(ETHERCAT_VERSION)..."
	wget -c -O $@ https://gitlab.com/etherlab.org/ethercat/-/archive/$(ETHERCAT_VERSION)/ethercat-$(ETHERCAT_VERSION).tar.gz

$(ETHERCAT_SRC)/.extracted: $(DOWNLOAD_DIR)/ethercat-$(ETHERCAT_VERSION).tar.gz | $(BUILD_DIR)
	@echo "==> Extracting IgH EtherCAT Master..."
	tar -xzf $< -C $(BUILD_DIR)
	touch $@

$(ETHERCAT_SRC)/.configured: $(ETHERCAT_SRC)/.extracted $(KERNEL_BUILD)/arch/arm/boot/zImage
	@echo "==> Configuring IgH EtherCAT Master..."
	cd $(ETHERCAT_SRC) && ./bootstrap
	cd $(ETHERCAT_SRC) && ./configure \
		--host=arm-linux-gnueabihf \
		--prefix=/opt/etherlab \
		--with-linux-dir=$(KERNEL_BUILD) \
		--with-module-dir=ethercat \
		--enable-generic \
		--enable-ccat \
		--disable-eoe \
		--disable-8139too \
		--disable-e100 \
		--disable-e1000 \
		--disable-e1000e \
		--disable-igb \
		--disable-r8169 \
		CROSS_COMPILE=$(CROSS_COMPILE) \
		CFLAGS="-I$(KERNEL_BUILD)/include"
	touch $@

$(ETHERCAT_SRC)/.built: $(ETHERCAT_SRC)/.configured
	@echo "==> Building IgH EtherCAT Master..."
	$(MAKE) -C $(ETHERCAT_SRC) -j$(shell nproc) \
		CROSS_COMPILE=$(CROSS_COMPILE)
	@echo "==> Building IgH EtherCAT Master kernel modules..."
	$(MAKE) -C $(ETHERCAT_SRC) modules -j$(shell nproc) \
		CROSS_COMPILE=$(CROSS_COMPILE) \
		ARCH=$(ARCH)
	touch $@

ethercat: $(ETHERCAT_SRC)/.built
	@echo "==> IgH EtherCAT Master build complete"

else

# Dummy targets when EtherCAT is disabled
$(ETHERCAT_SRC)/.built:
	@echo "==> Skipping IgH EtherCAT Master (BUILD_ETHERCAT=no)"
	@mkdir -p $(ETHERCAT_SRC)
	touch $@

ethercat:
	@echo "==> IgH EtherCAT Master disabled (BUILD_ETHERCAT=no)"

endif

# ============================================================================
# Debian Rootfs
# magic taken from here: https://muxup.com/2024q4/rootless-cross-architecture-debootstrap
# ============================================================================

$(STATE_DIR)/rootfs-base: | $(ROOTFS_DIR) $(STATE_DIR)
	@echo "==> Creating Debian $(DEBIAN_RELEASE) rootfs (rootless)..."
	@if ! command -v debootstrap >/dev/null 2>&1; then \
		echo "ERROR: debootstrap not found. Please install it."; \
		echo "  sudo apt-get install debootstrap qemu-user-static fakeroot"; \
		exit 1; \
	fi
	@echo "==> First stage debootstrap..."
	@TMP_FAKEROOT_ENV=$$(mktemp) && \
	fakeroot -s "$$TMP_FAKEROOT_ENV" debootstrap --include=fakeroot --arch=armhf --foreign $(DEBIAN_RELEASE) $(ROOTFS_DIR) http://deb.debian.org/debian && \
	mv "$$TMP_FAKEROOT_ENV" $(ROOTFS_DIR)/.fakeroot.env || \
	{ echo "ERROR: First stage debootstrap failed"; exit 1; }
	@echo "==> Extracting fakeroot for target..."
	@cd $(ROOTFS_DIR) && fakeroot -i .fakeroot.env -s .fakeroot.env bash -e -c ' \
		for deb in ./var/cache/apt/archives/{libfakeroot_,fakeroot_}*.deb; do \
		  tarball_ext=$$(ar t $$deb | sed -n "/^data\.tar\.[^.]*$$/s/.*\.//p"); \
		  case "$$tarball_ext" in \
		    gz) decomp_flag=--gzip ;; \
		    xz) decomp_flag=--xz ;; \
		    zst) decomp_flag=--zstd ;; \
		    *) echo "Unknown tarball extension"; exit 1 ;; \
		  esac; \
		  ar p "$$deb" "data.tar.$$tarball_ext" | tar x $$decomp_flag; \
		done; \
		ln -s fakeroot-sysv ./usr/bin/fakeroot \
	' || { echo "ERROR: Failed to extract fakeroot for target"; exit 1; }
	@echo "==> Installing qemu-arm-static..."
	cp /usr/bin/qemu-arm-static $(ROOTFS_DIR)/usr/bin/
	@echo "==> Creating _enter helper script..."
	@printf '#!/bin/sh\n' > $(ROOTFS_DIR)/_enter
	@printf 'export PATH=/usr/sbin:/sbin:$$PATH\n' >> $(ROOTFS_DIR)/_enter
	@printf 'FAKEROOTDONTTRYCHOWN=1 unshare -fpr --mount-proc -R "$$(dirname "$$0")" \\\n' >> $(ROOTFS_DIR)/_enter
	@printf '\tfakeroot -i .fakeroot.env -s .fakeroot.env \\\n' >> $(ROOTFS_DIR)/_enter
	@printf '\t"$$@"\n' >> $(ROOTFS_DIR)/_enter
	@chmod +x $(ROOTFS_DIR)/_enter
	@echo "==> Second stage debootstrap..."
	$(ROOTFS_DIR)/_enter /debootstrap/debootstrap --second-stage
	touch $@

$(STATE_DIR)/rootfs-configured: $(STATE_DIR)/rootfs-base
	@echo "==> Configuring rootfs..."
	# Configure apt sources
	echo "deb http://deb.debian.org/debian $(DEBIAN_RELEASE) main contrib non-free non-free-firmware" > $(ROOTFS_DIR)/etc/apt/sources.list
	echo "deb http://deb.debian.org/debian $(DEBIAN_RELEASE)-updates main contrib non-free non-free-firmware" >> $(ROOTFS_DIR)/etc/apt/sources.list
	echo "deb http://security.debian.org/debian-security $(DEBIAN_RELEASE)-security main contrib non-free non-free-firmware" >> $(ROOTFS_DIR)/etc/apt/sources.list
	touch $@

$(STATE_DIR)/rootfs-packages: $(STATE_DIR)/rootfs-configured
	@echo "==> Installing additional packages..."
	$(ROOTFS_DIR)/_enter apt-get update
	DEBIAN_FRONTEND=noninteractive $(ROOTFS_DIR)/_enter apt-get install -y --no-install-recommends \
		$(SYSTEM_PACKAGES) \
		$(EXTRA_PACKAGES)
	$(ROOTFS_DIR)/_enter apt-get clean
	touch $@

$(STATE_DIR)/rootfs-modules: $(KERNEL_BUILD)/arch/arm/boot/zImage $(CCAT_SRC)/.built $(ETHERCAT_SRC)/.built $(STATE_DIR)/rootfs-packages
	@echo "==> Installing kernel modules..."
	$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) INSTALL_MOD_PATH=$(ROOTFS_DIR) modules_install
ifeq ($(BUILD_CCAT),yes)
	@echo "==> Installing CCAT drivers..."
	$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) M=$(CCAT_SRC) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) INSTALL_MOD_PATH=$(ROOTFS_DIR) modules_install
else
	@echo "==> Skipping CCAT drivers installation (BUILD_CCAT=no)"
endif
ifeq ($(BUILD_ETHERCAT),yes)
	@echo "==> Installing IgH EtherCAT Master..."
	$(MAKE) -C $(ETHERCAT_SRC) DESTDIR=$(ROOTFS_DIR) install
	$(MAKE) -C $(ETHERCAT_SRC) INSTALL_MOD_PATH=$(ROOTFS_DIR) DEPMOD=/bin/true modules_install
	@echo "==> Configuring EtherLab paths..."
	@mkdir -p $(ROOTFS_DIR)/etc/profile.d
	@echo '# Add IgH EtherCAT Master tools to PATH' > $(ROOTFS_DIR)/etc/profile.d/etherlab.sh
	@echo 'export PATH="/opt/etherlab/bin:/opt/etherlab/sbin:$$PATH"' >> $(ROOTFS_DIR)/etc/profile.d/etherlab.sh
	@mkdir -p $(ROOTFS_DIR)/etc/ld.so.conf.d
	@echo '# IgH EtherCAT Master libraries' > $(ROOTFS_DIR)/etc/ld.so.conf.d/etherlab.conf
	@echo '/opt/etherlab/lib' >> $(ROOTFS_DIR)/etc/ld.so.conf.d/etherlab.conf
else
	@echo "==> Skipping IgH EtherCAT Master installation (BUILD_ETHERCAT=no)"
endif
	@echo "==> Generating module dependencies..."
	depmod -a -b $(ROOTFS_DIR) $(KERNEL_VERSION)
ifeq ($(INSTALL_KERNEL_HEADERS),yes)
	@echo "==> Installing kernel headers..."
	$(MAKE) -C $(KERNEL_SRC) O=$(KERNEL_BUILD) CROSS_COMPILE=$(CROSS_COMPILE) ARCH=$(ARCH) INSTALL_HDR_PATH=$(ROOTFS_DIR)/usr headers_install
else
	@echo "==> Skipping kernel headers (INSTALL_KERNEL_HEADERS=no)"
endif
ifeq ($(INSTALL_KERNEL_SOURCES),yes)
	@echo "==> Installing kernel sources to /usr/src/linux-$(KERNEL_VERSION)..."
	@mkdir -p $(ROOTFS_DIR)/usr/src/linux-$(KERNEL_VERSION)
	@cp -a $(KERNEL_SRC)/* $(ROOTFS_DIR)/usr/src/linux-$(KERNEL_VERSION)/
	@cp -a $(KERNEL_BUILD)/.config $(ROOTFS_DIR)/usr/src/linux-$(KERNEL_VERSION)/.config
	@if [ -f $(KERNEL_BUILD)/System.map ]; then \
		cp -a $(KERNEL_BUILD)/System.map $(ROOTFS_DIR)/usr/src/linux-$(KERNEL_VERSION)/System.map; \
	fi
	@if [ -f $(KERNEL_BUILD)/Module.symvers ]; then \
		cp -a $(KERNEL_BUILD)/Module.symvers $(ROOTFS_DIR)/usr/src/linux-$(KERNEL_VERSION)/Module.symvers; \
	fi
	@ln -sf linux-$(KERNEL_VERSION) $(ROOTFS_DIR)/usr/src/linux
	@echo "==> Fixing module build/source symlinks..."
	@rm -f $(ROOTFS_DIR)/lib/modules/$(KERNEL_VERSION)/build
	@rm -f $(ROOTFS_DIR)/lib/modules/$(KERNEL_VERSION)/source
	@ln -sf /usr/src/linux-$(KERNEL_VERSION) $(ROOTFS_DIR)/lib/modules/$(KERNEL_VERSION)/build
	@ln -sf /usr/src/linux-$(KERNEL_VERSION) $(ROOTFS_DIR)/lib/modules/$(KERNEL_VERSION)/source
	@echo "Kernel sources installed to /usr/src/linux-$(KERNEL_VERSION)"
else
	@echo "==> Skipping kernel sources (INSTALL_KERNEL_SOURCES=no)"
endif
	touch $@

$(STATE_DIR)/rootfs-overlay: $(STATE_DIR)/rootfs-modules
	@echo "==> Applying rootfs overlay..."
	@if [ -d $(ROOTFS_OVERLAY_DIR) ] && [ -n "$$(ls -A $(ROOTFS_OVERLAY_DIR) 2>/dev/null)" ]; then \
		cp -av $(ROOTFS_OVERLAY_DIR)/* $(ROOTFS_DIR)/; \
	else \
		echo "No overlay files found in $(ROOTFS_OVERLAY_DIR) (skipping)"; \
	fi
ifneq ($(BUILD_CCAT),yes)
	@echo "==> Removing CCAT module config (BUILD_CCAT=no)..."
	@rm -f $(ROOTFS_DIR)/etc/modules-load.d/ccat.conf
endif
ifneq ($(BUILD_ETHERCAT),yes)
	@echo "==> Removing EtherCAT example (BUILD_ETHERCAT=no)..."
	@rm -rf $(ROOTFS_DIR)/root/ethercat_example
endif
	@echo "==> Preparing for systemd-firstboot on device..."
	# Remove files so systemd-firstboot will configure them on actual first boot
	rm -f $(ROOTFS_DIR)/etc/machine-id
	rm -f $(ROOTFS_DIR)/var/lib/dbus/machine-id
	rm -f $(ROOTFS_DIR)/etc/hostname
	rm -f $(ROOTFS_DIR)/etc/localtime
	rm -f $(ROOTFS_DIR)/etc/locale.conf
	# Remove SSH host keys so they get regenerated on first boot
	rm -f $(ROOTFS_DIR)/etc/ssh/ssh_host_*
	# Store firstboot configuration
	@echo "==> Storing firstboot configuration..."
	@mkdir -p $(ROOTFS_DIR)/etc/default
	@echo "ROOT_PASSWORD=$(ROOT_PASSWORD)" > $(ROOTFS_DIR)/etc/default/firstboot-config
	@echo "LOCALE=$(LOCALE)" >> $(ROOTFS_DIR)/etc/default/firstboot-config
	@echo "TIMEZONE=$(TIMEZONE)" >> $(ROOTFS_DIR)/etc/default/firstboot-config
	@echo "FIRSTBOOT_PROMPT=$(FIRSTBOOT_PROMPT)" >> $(ROOTFS_DIR)/etc/default/firstboot-config
	@chmod 600 $(ROOTFS_DIR)/etc/default/firstboot-config
	@echo "==> Cleaning up rootless build artifacts..."
	rm -f $(ROOTFS_DIR)/.fakeroot.env $(ROOTFS_DIR)/_enter
	touch $@

rootfs: $(STATE_DIR)/rootfs-overlay
	@echo "==> Rootfs creation complete"

# ============================================================================
# SD Card Image
# ============================================================================

# Compile boot script if boot.cmd exists
$(OUTPUT_DIR)/boot.scr: $(CURDIR)/boot.cmd | $(OUTPUT_DIR)
	@echo "==> Compiling boot script..."
	mkimage -A arm -O linux -T script -C none -n "Boot Script" -d $< $@

# Conditionally add boot.scr dependency if boot.cmd exists
BOOT_DEPS := $(KERNEL_BUILD)/arch/arm/boot/zImage $(UBOOT_BUILD)/NK.bin
ifneq ($(wildcard $(CURDIR)/boot.cmd),)
  BOOT_DEPS += $(OUTPUT_DIR)/boot.scr
endif

$(OUTPUT_DIR)/boot.vfat: $(BOOT_DEPS) | $(OUTPUT_DIR)
	@echo "==> Creating boot partition image..."
	dd if=/dev/zero of=$@ bs=1M count=$(BOOT_SIZE_MB)
	mkfs.vfat -F 32 -n BECKHOFF $@
	# Use mtools to copy files without mounting
	mcopy -i $@ $(KERNEL_BUILD)/arch/arm/boot/zImage ::zImage
	@if [ -n "$(DEVICE_TREE)" ] && [ -f "$(KERNEL_BUILD)/arch/arm/boot/dts/$(DEVICE_TREE)" ]; then \
		mcopy -i $@ $(KERNEL_BUILD)/arch/arm/boot/dts/$(DEVICE_TREE) ::$$(basename $(DEVICE_TREE)); \
	fi
	mcopy -i $@ $(UBOOT_BUILD)/NK.bin ::NK.bin
	@if [ -f $(OUTPUT_DIR)/boot.scr ]; then \
		mcopy -i $@ $(OUTPUT_DIR)/boot.scr ::boot.scr; \
	elif [ -f $(CURDIR)/boot.scr ]; then \
		mcopy -i $@ $(CURDIR)/boot.scr ::boot.scr; \
	fi
	@if [ -f $(CURDIR)/uEnv.txt ]; then \
		mcopy -i $@ $(CURDIR)/uEnv.txt ::uEnv.txt; \
	fi
	@if [ -d $(BOOTFS_OVERLAY_DIR) ] && [ -n "$$(ls -A $(BOOTFS_OVERLAY_DIR) 2>/dev/null)" ]; then \
		echo "==> Applying bootfs overlay..."; \
		for file in $(BOOTFS_OVERLAY_DIR)/*; do \
			if [ -f "$$file" ]; then \
				mcopy -i $@ "$$file" ::"$$(basename $$file)"; \
			fi; \
		done; \
	fi

$(OUTPUT_DIR)/rootfs.ext4: $(STATE_DIR)/rootfs-overlay | $(OUTPUT_DIR)
	@echo "==> Creating root filesystem image..."
	# Use fakeroot to create the ext4 image with proper ownership
	fakeroot mkfs.ext4 -F -L rootfs -d $(ROOTFS_DIR) $@ $(ROOT_SIZE_MB)M

$(IMAGE_FILE): $(OUTPUT_DIR)/boot.vfat $(OUTPUT_DIR)/rootfs.ext4
	@echo "==> Creating SD card image..."
	dd if=/dev/zero of=$@ bs=1M count=$(IMAGE_SIZE_MB)
	# Create partition table
	parted -s $@ mklabel msdos
	parted -s $@ mkpart primary fat32 2048s $(shell echo $$(($(BOOT_SIZE_MB) * 2048 + 2048)))s
	parted -s $@ mkpart primary ext4 $(shell echo $$(($(BOOT_SIZE_MB) * 2048 + 2048 + 1)))s 100%
	parted -s $@ set 1 boot on
	# Copy partition images
	dd if=$(OUTPUT_DIR)/boot.vfat of=$@ bs=512 seek=2048 conv=notrunc
	dd if=$(OUTPUT_DIR)/rootfs.ext4 of=$@ bs=512 seek=$(shell echo $$(($(BOOT_SIZE_MB) * 2048 + 2048 + 1))) conv=notrunc
	@echo "==> SD card image created: $@"
	@echo "==> Write to SD card with: sudo dd if=$@ of=/dev/sdX bs=4M status=progress oflag=sync"

image: $(IMAGE_FILE)

# ============================================================================
# Clean targets
# ============================================================================

clean:
	@echo "==> Cleaning build artifacts..."
	rm -rf $(UBOOT_SRC) $(UBOOT_BUILD)
	rm -rf $(KERNEL_SRC) $(KERNEL_BUILD)
	rm -rf $(CCAT_SRC)
	rm -rf $(ETHERCAT_SRC)
	rm -rf $(ROOTFS_DIR)
	rm -rf $(OUTPUT_DIR)

distclean: clean
	@echo "==> Removing all downloads..."
	rm -rf $(BUILD_DIR)

.PHONY: all clean distclean uboot kernel ccat rootfs image help menuconfig uboot-menuconfig
