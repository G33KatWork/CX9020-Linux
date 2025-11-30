Linux on a Beckhoff CX9020 (without the special order code)
===========================================================

This repo contains everything you need to build a working Linux SD card image for a
Beckhoff CX9020 PLC. The PLC contains a Cortex-A8 (NXP i.MX53) and 1 GiB of RAM. 
It usually boots Windows CE from an SD card, however there is a special order code 
(CX9020-0100) available that ships with Linux support and Beckhoff also created a 
reference [Debian image builder](https://github.com/Beckhoff/CX9020) for it.

The main difference between the Windows CE and the Linux variant is that the
strapping pins on the CPU cause the ROM of the i.MX53 SoC to either load
a first stage bootloader from internal SPI flash (Windows CE version) or
from the SD card (Linux version). I have a Windows CE version here.

A few years ago, I reached out to Beckhoff support and asked them how to convert
a non-Linux version into a Linux version and was told that this isn't possible
because they had blown the appropriate fuses that set the boot sources for the ROM.
However, I think they didn't. As far as I could tell by poking at the SoC and its 
fuse controller, the fuses aren't blown. The CPU is just differently strapped
with resistors on the PCB.

Anyway, I don't particularly like being told by a device vendor that I cannot
possibly do something, so I sat down and did it anyway.

I built U-Boot and disguised it as an NK.bin file, which is normally the Windows CE 
kernel and pre-linked executables (think of it as an initramfs in the Linux world). 
This fake NK.bin now gets loaded by the Windows CE bootloader, which then hands off 
control to U-Boot, which boots Linux.

The build system automatically converts `u-boot-dtb.bin` to `NK.bin` using the 
`make_nk.py` script, which adds the proper headers and signatures that the Windows CE 
bootloader expects.

U-Boot also reads the SPI flash (which contains a config region for the CE loader) 
and grabs the MAC address from it to assign to the Ethernet peripheral.

I reverse engineered enough of the pinout to talk to the SPI flash, and I am using
a debug UART on a debug connector on the main PLC SoC board in the top left corner
next to the power LED as the main serial console.

The pinout (from top to bottom) is as follows:

```
(1)   3V3
(2)   
(3)   
(4)   TXD
[5]   RXD
(6)   GND
(7)   
(8)   
(9)   
[10]  
(11)  
(12)  
(13)  
(14)  
[15] 
```

The parentheses denote a round solder pad, the square brackets a rectangular pad.

I suspect the other pins to contain a JTAG interface, but I haven't tested
anything here. Pin 2 and 3 might be something like RTS or CTS - also untested.

**Serial Settings**: 115200 baud, 8N1, no flow control

Hardware Features
-----------------

### What's Working

- ✅ **Boot**: U-Boot loads from fake NK.bin, reads MAC from SPI flash
- ✅ **Serial Console**: UART on debug connector (115200 8N1)
- ✅ **Ethernet**: `end0` with DHCP
- ✅ **EtherCAT**: CCAT FPGA interface and drivers
- ✅ **GPIO**: Via CCAT GPIO driver
- ✅ **SRAM**: Via CCAT SRAM driver
- ✅ **Timesource**: Via CCAT timesource driver
- ✅ **Storage**: SD card (auto-resize on first boot)
- ✅ **USB**: All host ports working
- ✅ **DVI**: Display output working
- ✅ **LEDs**: Working via SoC and CCAT GPIOs

### Not Working / Unknown

- ❓ **I2C EEPROMs**: Location unknown (might be on CCAT FPGA)
- ❓ **UART2**: Possibly on expansion connector, untested
- ❓ **Display Subsystem**: Works but kernel throws use-after-free error during boot
- ❓ **KSZ8863 Switch Management**: SMI doesn't respond (likely hardware errata, MIIM works)
- ❓ **Expansion Modules**: Pinout unknown, no hardware to test
- ❓ **JTAG**: Suspected on debug connector but untested
- ❌ **PREEMPT_RT**: Kernel doesn't support it for aarch32 (would need RT patch)

Building
--------

### Quick Start

Simply run:
```bash
make
```

This will:
1. Download and build U-Boot 2022.10 (creates `NK.bin` for Windows CE bootloader)
2. Download and build Linux kernel 6.17.8
3. Download and build IgH EtherCAT Master 1.6.8 (default: enabled)
4. Create a Debian Trixie (armhf) rootfs using rootless debootstrap
5. Install kernel modules, headers, and full sources
6. Install packages and configure the system
7. Apply rootfs and bootfs overlays
8. Create a 4GB SD card image (`build/output/sdcard.img`)

**Default Configuration**:
- CCAT drivers: **Disabled** (`BUILD_CCAT=no`)
- IgH EtherCAT Master: **Enabled** (`BUILD_ETHERCAT=yes`)
- Kernel headers: Installed
- Kernel sources: Installed to `/usr/src/linux-6.17.8`
- Root password: `root`
- Locale: `en_US.UTF-8`, Timezone: `UTC`

To enable CCAT drivers instead:
```bash
make BUILD_CCAT=yes BUILD_ETHERCAT=no
```

### Build Requirements

- `debootstrap` - For creating the Debian base system
- `fakeroot` - For rootless rootfs operations
- `qemu-user-static` - For ARM emulation during rootfs setup
- `arm-linux-gnueabihf-` toolchain - For cross-compilation
- Python 3 - For U-Boot post-processing script
- Standard build tools: `make`, `gcc`, `bison`, `flex`, `libssl-dev`, `bc`, `wget`

On Debian/Ubuntu:
```bash
sudo apt install debootstrap fakeroot qemu-user-static \
    gcc-arm-linux-gnueabihf build-essential bc bison flex \
    wget python3
```

### Configuration Variables

You can customize the build by setting variables:

```bash
# Change root password (default: root)
make ROOT_PASSWORD=mysecurepassword

# Change locale and timezone
make LOCALE=de_DE.UTF-8 TIMEZONE=Europe/Berlin

# Add extra packages
make EXTRA_PACKAGES="htop tmux curl net-tools"

# Use different kernel/U-Boot versions (patches must apply)
make KERNEL_VERSION=6.6.10 UBOOT_VERSION=2023.10

# Interactive first-boot setup
make FIRSTBOOT_PROMPT=yes

# Control optional features
make BUILD_CCAT=no              # Disable Beckhoff CCAT drivers
make BUILD_ETHERCAT=yes         # Enable IgH EtherCAT Master
make INSTALL_KERNEL_HEADERS=no  # Skip kernel headers installation
make INSTALL_KERNEL_SOURCES=no  # Skip kernel sources installation

# IgH EtherCAT Master version
make ETHERCAT_VERSION=1.6.8

# CCAT driver commit reference
make CCAT_REF=bad66e0628c81b967783d678fc14aabeff9763d6
```

All variables can be combined:
```bash
make ROOT_PASSWORD=admin LOCALE=en_GB.UTF-8 BUILD_ETHERCAT=yes
```

You can also just edit the variables on the top of the `Makefile`

#### Build Options Reference

| Variable | Default | Description |
|----------|---------|-------------|
| `UBOOT_VERSION` | `2022.10` | U-Boot version to build |
| `UBOOT_DEFCONFIG` | `mx53cx9020_defconfig` | U-Boot board configuration |
| `KERNEL_VERSION` | `6.17.8` | Linux kernel version to build |
| `KERNEL_DEFCONFIG` | _(empty)_ | Kernel defconfig (uses custom config if unset) |
| `DEVICE_TREE` | `nxp/imx/imx53-cx9020.dtb` | Device tree blob to use |
| `BUILD_CCAT` | `no` | Build and install Beckhoff CCAT drivers |
| `BUILD_ETHERCAT` | `yes` | Build and install IgH EtherCAT Master |
| `ETHERCAT_VERSION` | `1.6.8` | IgH EtherCAT Master version |
| `CCAT_REF` | `bad66e06...` | Git commit/tag for CCAT drivers |
| `DEBIAN_RELEASE` | `trixie` | Debian release to use for rootfs |
| `ROOT_PASSWORD` | `root` | Root user password |
| `LOCALE` | `en_US.UTF-8` | System locale |
| `TIMEZONE` | `UTC` | System timezone |
| `FIRSTBOOT_PROMPT` | `no` | Prompt for configuration on first boot |
| `INSTALL_KERNEL_HEADERS` | `yes` | Install kernel headers for on-device compilation |
| `INSTALL_KERNEL_SOURCES` | `yes` | Install full kernel sources to `/usr/src/linux-*` |
| `EXTRA_PACKAGES` | _(see Makefile)_ | Additional Debian packages to install |
| `CROSS_COMPILE` | `arm-linux-gnueabihf-` | Cross-compiler prefix |
| `IMAGE_SIZE_MB` | `4096` | Total SD card image size in MB |

### Writing to SD Card

After building, write the image to an SD card:

```bash
# Find your SD card device (be careful!)
lsblk

# Write image (replace /dev/sdX with your SD card)
sudo dd if=build/output/sdcard.img of=/dev/sdX bs=4M status=progress conv=fsync
```

⚠️ **Warning**: Double-check the device name! `dd` will overwrite whatever device you specify.

### First Boot Behavior

On first boot, the system will:

1. **Resize root partition** - Expands the root partition and filesystem to use the entire SD card
2. **Set hostname** - Generates hostname from MAC address (e.g., `CX-A1B2C3`)
3. **Configure locale** - Generates the specified locale (default: `en_US.UTF-8`)
4. **Set timezone** - Configures system timezone (default: `UTC`)
5. **Set root password** - Sets the root password (default: `root`)
6. **Generate SSH host keys** - Creates unique SSH host keys for this device
7. **Configure network** - Starts systemd-networkd with DHCP on `end0`
8. **Load kernel modules** - Auto-loads CCAT modules (if `BUILD_CCAT=yes`)
9. **Remove firstboot service** - Disables itself after successful completion

If `FIRSTBOOT_PROMPT=yes`, the system will prompt for hostname, password, locale, and timezone during the first boot.

Default credentials: `root` / `root` (unless changed with `ROOT_PASSWORD=`)

The firstboot setup is implemented via:
- `/usr/local/bin/firstboot-setup.sh` - Main setup script
- `/usr/local/bin/set-hostname.sh` - Hostname configuration
- `firstboot-setup.service` - systemd service (one-shot)

### Network Configuration

The system uses systemd-networkd. The default configuration enables DHCP on the `end0` interface (EtherCAT master port).

To customize, edit `rootfs-overlay/etc/systemd/network/10-end0.network` before building, or modify `/etc/systemd/network/10-end0.network` on the running system.

Static IP example:
```ini
[Network]
Address=192.168.1.100/24
Gateway=192.168.1.1
DNS=8.8.8.8
```

### CCAT Drivers

The build automatically includes Beckhoff's CCAT drivers for EtherCAT fieldbus communication. The following modules are auto-loaded at boot:
- `ccat` - Core CCAT driver
- `ccat_netdev` - Network device support
- `ccat_gpio` - GPIO support
- `ccat_sram` - SRAM support  
- `ccat_systemtime` - System time synchronization
- `ccat_update` - FPGA update support

These are configured in `rootfs-overlay/etc/modules-load.d/ccat.conf`.

To disable CCAT drivers, build with:
```bash
make BUILD_CCAT=no
```

### IgH EtherCAT Master (Optional)

The build system can optionally include the IgH EtherCAT Master, which provides an alternative open-source EtherCAT stack with CCAT support.

#### Building with IgH EtherCAT Master

Enable during build:
```bash
make BUILD_ETHERCAT=yes
```

The master will be installed to `/opt/etherlab` with kernel modules in `/lib/modules/$(KERNEL_VERSION)/ethercat/`.

#### Important: Driver Conflict

⚠️ **Warning**: If you enable both `BUILD_CCAT=yes` and `BUILD_ETHERCAT=yes`, both the Beckhoff CCAT driver and the IgH EtherCAT Master's own CCAT driver will be installed. These drivers cannot be loaded simultaneously!

Before using the IgH EtherCAT Master, you must unload the Beckhoff CCAT modules:
```bash
rmmod ccat_update ccat_netdev ccat_gpio ccat_sram ccat_systemtime ccat
```

Then load the EtherCAT Master modules instead or use thercatctl to start the master after configuring it.

#### Configuration

The IgH EtherCAT Master requires configuration in `/opt/etherlab/etc/ethercat.conf`. You must:

1. **Set the driver to `ccat`**:
   ```
   MASTER0_DEVICE="ccat"
   ```

2. **Specify the CCAT interface by MAC address**:
   ```
   MASTER0_DEVICE="<MAC_ADDRESS_OF_CCAT_INTERFACE>"
   ```
   
   Example:
   ```
   MASTER0_DEVICE="00:01:05:12:34:56"
   ```

You can find the MAC address of your CCAT interface with:
```bash
modprobe ec_ccat
ip link show eth0
rmmod ec_ccat ec_master
```

This works, because the `ec_ccat` module will offer the device to a master, but as no master exists the offer is declined and the device is added to the system as a normal network interface. Once a master takes the offered device, the network interface will not show up.

Modify `/opt/etherlab/etc/ethercat.conf` with these settings before starting the EtherCAT master service.

#### Using the EtherCAT Master

After configuration:
```bash
# Start the master
systemctl start ethercat

# Enable at boot
systemctl enable ethercat

# Check status
ethercat master
ethercat slaves
```

For detailed IgH EtherCAT Master documentation, see: https://etherlab.org/en/ethercat/

### Build System Details

The build system uses marker files (stored in `build/.state/`) to track completion of each build stage:

**U-Boot stages:**
- `build/u-boot-build/.extracted` - Source tarball extracted
- `build/u-boot-build/.patched` - Patches applied
- `build/u-boot-build/.configured` - Defconfig applied
- `build/u-boot-build/u-boot.bin` - U-Boot binary built
- `build/u-boot-build/NK.bin` - Converted to Windows CE format

**Kernel stages:**
- `build/linux-build/.extracted` - Source tarball extracted
- `build/linux-build/.patched` - Patches applied
- `build/linux-build/.configured` - Kernel config applied
- `build/linux-build/arch/arm/boot/zImage` - Kernel, modules, and DTBs built

**CCAT stages (if `BUILD_CCAT=yes`):**
- `build/CCAT/.cloned` - Repository cloned
- `build/CCAT/.patched` - Patches applied
- `build/CCAT/.built` - Drivers compiled

**EtherCAT stages (if `BUILD_ETHERCAT=yes`):**
- `build/ethercat-1.6.8/.extracted` - Source tarball extracted
- `build/ethercat-1.6.8/.configured` - Configure script run
- `build/ethercat-1.6.8/.built` - Master and modules compiled

**Rootfs stages:**
- `build/.state/rootfs-base` - Initial debootstrap (first and second stage)
- `build/.state/rootfs-configured` - apt sources configured
- `build/.state/rootfs-packages` - System packages installed
- `build/.state/rootfs-modules` - Kernel modules, headers, and sources installed
- `build/.state/rootfs-overlay` - Overlay applied and firstboot configured

You can rebuild individual stages by removing the marker files:
```bash
rm build/.state/rootfs-overlay     # Reapply overlay
rm build/.state/rootfs-modules     # Reinstall kernel modules
rm build/linux-build/.configured   # Reconfigure kernel
make
```

### Kernel Development

#### Kernel Headers

By default, the build includes kernel headers in `/usr/include` for on-device compilation of userspace programs that need kernel interfaces. Disable with:

```bash
make INSTALL_KERNEL_HEADERS=no
```

#### Kernel Sources

The build also installs complete kernel sources to `/usr/src/linux-$(KERNEL_VERSION)` by default, enabling on-device kernel module development. This includes:

- Full kernel source tree
- `.config` - Kernel configuration used for the build
- `System.map` - Kernel symbol map
- `Module.symvers` - Module symbol versions
- Proper symlinks from `/lib/modules/$(KERNEL_VERSION)/build` and `source`

This allows you to build kernel modules directly on the CX9020:

```bash
# On the CX9020
cd /usr/src/linux-*
make modules_prepare  # If needed
cd /path/to/your/module
make -C /lib/modules/$(uname -r)/build M=$(pwd) modules
```

Disable kernel sources installation with:

```bash
make INSTALL_KERNEL_SOURCES=no
```

**Note**: The build system uses out-of-tree builds (`O=` parameter), so the source directory remains pristine while build artifacts go to separate build directories.

### Customizing the System

#### Add Files to the Root Filesystem

Place files in `rootfs-overlay/` - they will be copied to the rootfs:
```bash
rootfs-overlay/etc/myconfig.conf          → /etc/myconfig.conf
rootfs-overlay/usr/local/bin/myscript.sh  → /usr/local/bin/myscript.sh
```

The overlay includes by default:
- Network configuration (`/etc/systemd/network/10-end0.network`)
- CCAT module loading (`/etc/modules-load.d/ccat.conf`)
- Firstboot setup scripts (`/usr/local/bin/firstboot-setup.sh`, `/usr/local/bin/set-hostname.sh`)
- systemd service files for firstboot setup
- Optional: EtherCAT example code in `/root/ethercat_example/` (only if `BUILD_ETHERCAT=yes`)

#### Add Files to the Boot Partition

Place files in `bootfs-overlay/` - they will be copied to the FAT32 boot partition:
```bash
bootfs-overlay/myfile.txt  → /boot/myfile.txt (on boot partition)
```

The boot partition contains:
- `NK.bin` - U-Boot bootloader (disguised as Windows CE kernel)
- `zImage` - Linux kernel
- `imx53-cx9020.dtb` - Device tree blob
- `boot.scr` - U-Boot boot script (if `boot.cmd` exists)
- `uEnv.txt` - U-Boot environment variables (if exists)
- Any files from `bootfs-overlay/`

#### Add Kernel Patches

Place `.patch` files in `patches/kernel/` - they will be applied automatically during kernel extraction.

#### Add U-Boot Patches

Place `.patch` files in `patches/uboot/` - they will be applied automatically during U-Boot extraction.

#### Add CCAT Driver Patches

Place `.patch` files in `patches/ccat/` - they will be applied automatically after cloning the CCAT repository.

#### Change U-Boot Defconfig

```bash
make uboot-menuconfig  # Interactive configuration
# Save and exit
# Changes are saved to build/u-boot-*/configs/mx53cx9020_defconfig
```

#### Change Kernel Config

```bash
make menuconfig  # Interactive kernel configuration
# Save and exit
# The .config is used for subsequent builds
```

### Cleaning

```bash
make clean      # Remove build artifacts (keeps downloads)
make distclean  # Remove everything including downloads
```

Advanced Topics
---------------

### Building EtherCAT Master On-Device

If kernel sources are installed (`INSTALL_KERNEL_SOURCES=yes`), you can rebuild or modify the EtherCAT master directly on the CX9020:

This is helpful if you want to for example enable the debug network interface to sniff EtherCAT traffic that leaves the CCAT network interface with `--enable-debug-if`.

```bash
# On the CX9020
cd /usr/src/linux
make modules_prepare

cd /root
git clone https://gitlab.com/etherlab.org/ethercat.git
cd ethercat
./bootstrap
./configure --enable-generic --enable-ccat --enable-debug-if --prefix=/opt/etherlab
make all modules
make modules_install install
depmod
```

### Ethercrab (Rust EtherCAT Master)

For experimenting with the Rust-based Ethercrab stack:

1. Install Rust via rustup (included in `EXTRA_PACKAGES` by default)
2. Note: You may need to adjust `Cargo.toml`:
   ```toml
   io-uring = { version = "0.7.4", features = ["bindgen"] }
   ```
3. Update or remove `rust-toolchain.toml` (requires Rust 1.88+)

So far I couldn't get it to work with CCAT. Needs further investigation.

### EtherCAT Example Code

When building with `BUILD_ETHERCAT=yes`, an example EtherCAT application is included in `/root/ethercat_example/` on the target system. This demonstrates basic usage of the IgH EtherCAT Master API.

Known Issues
------------

1. I haven't tried running the Linux usermode TwinCAT yet
    * Starting point: https://github.com/Beckhoff/TC_XAR_Container_Sample
1. Unknown where the two I2C EEPROMs are connected to
    * Tried all pinmux combinations of I2C1 & 3, busses are always empty or boot hangs
    * Not sure why MX53_PAD_GPIO_16__I2C3_SDA is hogged in pinctrl
    * They might just be attached to the CCAT FPGA
1. Most of the pinout of the debug connector is unknown
1. No idea where UART2 ends up
    * Most likely the expansion module connector?
    * I don't have one
    * Generally it'd be interesting to know the pinout and how this works for the different modules
1. The kernel throws a use-after-free error related to the display subsytem
    * Everything works
    * Not sure where this comes from
1. The kernel doesn't support PREEMPT_RT for aarch32
    * I should use a kernel with RT patch, that should support it
1. The SMI management interface of the Micrel KSZ8863 doesn't respond. I tried for hours.
    * Most likely reason is an erratum that describes that if the SPISN pin isn't
      pulled high externally, the SMI interface doesn't work. MIIM isn't affected
      and that works fine. There is a small pad on the lower PCB that seems to
      break out this and a few other pins. I think otherwise the pin seems to be just
      floating as far as I could beep it out and it has an internal pull-down.
    * Instead I implemented the "link aggregator" module to make the link state
      behave like it does with Beckhoff's patch in their repo
    * I might bodge a pull-down on that pad and try the DSA variant again later
    * Errata: https://ww1.microchip.com/downloads/aemDocuments/documents/OTH/ProductDocuments/Errata/KSZ8863-Errata-DS80000829A.pdf

# Snippets for SMI switch management access in dts for later

NOTE: This doesn't work yet, see known issues above!

```
mdio: mdio {
    compatible = "microchip,mdio-smi0";
    pinctrl-names = "default";
    pinctrl-0 = <&pinctrl_mdio>;
    #address-cells = <1>;
    #size-cells = <0>;
    gpios = <&gpio1 31 GPIO_ACTIVE_HIGH>,
        <&gpio1 22 GPIO_ACTIVE_HIGH>;

    switch: switch@0 {
        compatible = "microchip,ksz8863";
        reset-gpios = <&gpio7 6 GPIO_ACTIVE_LOW>;
        reg = <0>;

        ports {
            #address-cells = <1>;
            #size-cells = <0>;

            lan1: ports@0 {
                reg = <0>;
                phy-mode = "internal";
                label = "X000";
            };

            lan2: ports@1 {
                reg = <1>;
                phy-mode = "internal";
                label = "X001";
            };

            ports@2 {
                reg = <2>;
                label = "cpu";
                ethernet = <&fec>;
                phy-mode = "rmii";

                fixed-link {
                    speed = <100>;
                    full-duplex;
                };
            };
        };
    };
};

pinctrl_mdio: mdiogrp {
    fsl,pins = <
        MX53_PAD_FEC_MDIO__GPIO1_22		0x1fc
        MX53_PAD_FEC_MDC__GPIO1_31			0x4
    >;
};

&fec {
	pinctrl-names = "default";
	pinctrl-0 = <&pinctrl_fec>;
	phy-mode = "rmii";
	status = "okay";

	fixed-link {
		speed = <100>;
		full-duplex;
	};
};
```

References and Resources
------------------------

### Official Beckhoff Resources

- [Beckhoff CX9020 Official Linux Image Builder](https://github.com/Beckhoff/CX9020) - Reference implementation for the CX9020-0100 (Linux order code variant)
- [Beckhoff CCAT Drivers](https://github.com/Beckhoff/CCAT) - EtherCAT FPGA drivers
- [TwinCAT Container Sample](https://github.com/Beckhoff/TC_XAR_Container_Sample) - TwinCAT/BSD runtime information

### Hardware Documentation

- [i.MX53 Reference Manual](https://www.nxp.com/docs/en/reference-manual/iMX53RM.pdf) - NXP i.MX53 SoC datasheet
- [KSZ8863 Errata](https://ww1.microchip.com/downloads/aemDocuments/documents/OTH/ProductDocuments/Errata/KSZ8863-Errata-DS80000829A.pdf) - Explains SMI management interface issue

### Technical Details

- **SoC**: NXP i.MX53 (Cortex-A8, ARMv7)
- **RAM**: 1 GiB
- **Storage**: SD Card (boot + root)
- **Boot Process**: Windows CE bootloader → U-Boot (fake NK.bin) → Linux
- **EtherCAT**: Beckhoff CCAT FPGA with custom drivers
- **Network Switch**: Microchip KSZ8863 (2-port, connected via RMII)

License
-------

This build system is provided as-is for educational and development purposes.

- U-Boot: GPL-2.0+
- Linux kernel: GPL-2.0
- CCAT drivers: GPL-2.0 (Beckhoff)
- Debian packages: Various (see individual package licenses)

Contributing
------------

Contributions welcome! If you figure out any of the unknown hardware features (I2C EEPROMs, expansion connector pinout, JTAG, etc.), please open an issue or pull request.

Acknowledgments
---------------

Thanks to Beckhoff for:
- Providing the reference Linux image builder
- Open-sourcing the CCAT drivers
- Making hardware that's fun to hack on
