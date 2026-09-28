#!/bin/bash

# Luks-Decrypt-Script
# Author: Michael Janssen <m.janssen@lyrah.net>
# License: GPLv3 (See README.md for details)

MAPPER_NAME="nasdrive"
LUKS_DEVICE=( "fffffffff-ffff-ffff-ffff-fffffffffff" )
MOUNT_POINT="/media/nas_storage"

# Read password securely from stdin
read -r -s -p "LUKS Password: " LUKS_PASSWORD
echo ""
#LUKS_PASSWORD="XXXXXXXX"

j=0

for i in "${LUKS_DEVICE[@]}"; do
    ((j++))
    CURRENT_MAPPER="${MAPPER_NAME}_${j}"
    CURRENT_MOUNT="${MOUNT_POINT}_${j}"

    # Open LUKS device with given password
    echo -n "$LUKS_PASSWORD" | cryptsetup open /dev/disk/by-uuid/"$i" "$CURRENT_MAPPER"

    # Check if device was opened successfully
    if [ $? -ne 0 ]; then
        echo "ERROR : unable to open LUKS-Device : $i !" >&2
        exit 1
    fi

    sleep 3

    # Create mount point and mount the device
    mkdir -p "$CURRENT_MOUNT"
    mount /dev/mapper/"$CURRENT_MAPPER" "$CURRENT_MOUNT"

    # Check if mounting was successful
    if [ $? -ne 0 ]; then
        echo "ERROR : Device $i could not be mounted." >&2
        # Close LUKS device on failure
        cryptsetup close "$CURRENT_MAPPER"
        exit 2
    fi

    echo "LUKS-Drive $i mounted under $CURRENT_MOUNT"
done

# Restart services after all devices are mounted successfully
systemctl reload lighttpd
systemctl restart smbd nmbd
systemctl restart polaris

# Optional services:
#systemctl restart nfs-server
#systemctl restart nfs-kernel-server
#systemctl restart minidlna

exit 0
