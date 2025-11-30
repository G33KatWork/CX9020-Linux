#!/bin/bash
# Resize root filesystem to fill SD card on first boot

set -e

FLAG_FILE="/var/lib/.rootfs_resized"

# Check if already resized
if [ -f "$FLAG_FILE" ]; then
    echo "Root filesystem already resized, skipping..."
    exit 0
fi

echo "Resizing root filesystem to fill SD card..."

# Detect root device
ROOT_DEV=$(findmnt -n -o SOURCE /)
if [ -z "$ROOT_DEV" ]; then
    echo "ERROR: Could not detect root device"
    exit 1
fi

# Extract device and partition number (e.g., /dev/mmcblk0p2 -> /dev/mmcblk0 and 2)
if [[ $ROOT_DEV =~ ^/dev/mmcblk[0-9]+p[0-9]+$ ]]; then
    # For mmcblk devices
    DISK_DEV=$(echo "$ROOT_DEV" | sed 's/p[0-9]*$//')
    PART_NUM=$(echo "$ROOT_DEV" | sed 's/.*p//')
elif [[ $ROOT_DEV =~ ^/dev/[a-z]+[0-9]+$ ]]; then
    # For sd* devices
    DISK_DEV=$(echo "$ROOT_DEV" | sed 's/[0-9]*$//')
    PART_NUM=$(echo "$ROOT_DEV" | sed 's/.*[a-z]//')
else
    echo "ERROR: Unsupported device format: $ROOT_DEV"
    exit 1
fi

echo "Root device: $ROOT_DEV"
echo "Disk device: $DISK_DEV"
echo "Partition number: $PART_NUM"

# Resize partition to fill disk
echo "Resizing partition $PART_NUM on $DISK_DEV to 100%..."
parted -s "$DISK_DEV" resizepart "$PART_NUM" 100%

# Wait a moment for kernel to update partition table
sleep 2

# Resize ext4 filesystem
echo "Resizing ext4 filesystem on $ROOT_DEV..."
resize2fs "$ROOT_DEV"

# Create flag file to prevent re-running
mkdir -p /var/lib
touch "$FLAG_FILE"

# Disable the service so it doesn't run again
systemctl disable resize-rootfs.service

echo "Root filesystem resize complete!"
df -h /
