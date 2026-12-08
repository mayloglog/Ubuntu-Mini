#!/bin/bash

set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error

# All file-cleanup commands have been removed from the build chain. Only
# `make clean` (clean_all.sh) performs cleanup now, so downloaded .deb files
# and other build artifacts survive every build. What remains here are the
# image-finalization steps that do not delete files.

# Truncate machine id
print_ok "Truncating machine id..."
truncate -s 0 /etc/machine-id || true
truncate -s 0 /var/lib/dbus/machine-id || true
judge "Truncate machine id"

# Ubuntu enables ssh.socket when openssh-server is first installed. The Live
# image must not expose a listener merely because it carries the payload.
for unit in ssh.service ssh.socket; do
    if [[ -e "/etc/systemd/system/$unit" ]] \
        || [[ -e "/run/systemd/system/$unit" ]] \
        || [[ -e "/lib/systemd/system/$unit" ]] \
        || [[ -e "/usr/lib/systemd/system/$unit" ]]; then
        systemctl disable "$unit" >/dev/null 2>&1 || true
    fi
done
judge "Disable Live Secure Shell listeners"

export HISTSIZE=0
