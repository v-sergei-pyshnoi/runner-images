#!/bin/bash -e
################################################################################
##  File:  configure-docker-image.sh
##  Desc:  Finalize the Docker filesystem before committing the image
################################################################################

set -euo pipefail

systemctl stop docker.socket docker.service
systemctl stop containerd.service
apt-get clean
rm /etc/sudoers.d/docker-image-builder

# Docker recreates this device at runtime; ADC imports reject device nodes.
rm -f -- /var/lib/docker/volumes/backingFsBlockDev
device_nodes=$(find / -xdev \( -type b -o -type c \) -print)
if [[ -n "$device_nodes" ]]; then
    printf 'Unsupported device nodes remain in the image filesystem:\n%s\n' "$device_nodes" >&2
    exit 1
fi
