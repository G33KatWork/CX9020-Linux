#!/bin/bash
# First boot setup - runs systemd-firstboot with MAC-based hostname

set -e

echo "Running first boot setup..."

# Load configuration
if [ -f /etc/default/firstboot-config ]; then
    source /etc/default/firstboot-config
else
    # Defaults if config file missing
    ROOT_PASSWORD="root"
    LOCALE="en_US.UTF-8"
    TIMEZONE="UTC"
    FIRSTBOOT_PROMPT="no"
    echo "WARNING: Using default configuration"
fi

# Determine hostname based on MAC address
IFACE=$(ip -o link show | awk -F': ' '$2 != "lo" {print $2; exit}')
if [ -n "$IFACE" ]; then
    MAC=$(cat /sys/class/net/$IFACE/address 2>/dev/null || echo "")
    if [ -n "$MAC" ]; then
        MAC_SUFFIX=$(echo "$MAC" | awk -F: '{print toupper($4 $5 $6)}')
        HOSTNAME="CX-$MAC_SUFFIX"
        echo "Setting hostname to: $HOSTNAME (from $IFACE MAC: $MAC)"
    else
        HOSTNAME="beckhoff-cx"
        echo "Could not read MAC, using default hostname: $HOSTNAME"
    fi
else
    HOSTNAME="beckhoff-cx"
    echo "No network interface found, using default hostname: $HOSTNAME"
fi

# Generate locale before setting it
if [ "$FIRSTBOOT_PROMPT" != "yes" ] && [ -n "$LOCALE" ]; then
    echo "Generating locale: $LOCALE"
    # Uncomment the locale in /etc/locale.gen
    if [ -f /etc/locale.gen ]; then
        # Remove comment from the line containing the locale
        sed -i "s/^# *\($LOCALE.*\)/\1/" /etc/locale.gen
        # Generate locales
        locale-gen
    fi
fi

if [ "$FIRSTBOOT_PROMPT" = "yes" ]; then
    # Interactive mode - prompt user for all values
    echo "=========================================="
    echo "First boot configuration (interactive)"
    echo "Default hostname will be: $HOSTNAME"
    echo "=========================================="
    # Note: User will need to generate locales manually after selecting one
    echo "After setup, run 'locale-gen' to generate selected locale"
    systemd-firstboot --force --prompt
else
    # Non-interactive mode - use configured values
    echo "Configuring system with preset values..."
    systemd-firstboot --force \
        --hostname="$HOSTNAME" \
        --root-password="$ROOT_PASSWORD" \
        --locale="$LOCALE" \
        --timezone="$TIMEZONE"
fi

# Clean up config file
rm -f /etc/default/firstboot-config

echo "First boot setup complete. Hostname: $HOSTNAME"
