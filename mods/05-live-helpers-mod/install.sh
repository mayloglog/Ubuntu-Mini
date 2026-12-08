#!/bin/bash

set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error

wait_network

# The minimal Ubuntu payload is installed by mod 01. This module only adds
# hardware discovery helpers that are useful in a generic Live environment.
print_ok "Installing Ubuntu Live hardware discovery helpers..."
apt-get install -y --no-install-recommends \
    discover \
    laptop-detect \
    os-prober \
    keyutils \
    open-vm-tools
judge "Install Ubuntu Live hardware discovery helpers"
