setenv ccatfile ccat.rbf
setenv extlinux_conf extlinux.conf
echo loading CCAT firmware from mmc ${devtype} ${devnum}:${distro_bootpart} ${ccatfile}
load ${devtype} ${devnum}:${distro_bootpart} ${loadaddr} ${ccatfile}
fpga load 0 ${loadaddr} ${filesize}

sysboot ${devtype} ${devnum}:${distro_bootpart} any ${pxefile_addr_r} ${extlinux_conf}
