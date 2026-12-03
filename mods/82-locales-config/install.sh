#!/bin/bash

set -e
set -o pipefail
set -u

# The minimal base does not carry the upstream 29-region Live policy. Only the
# builder locale declared in args.sh is generated inside the image.
print_ok "Generating en_US.UTF-8 locale..."
printf '%s\n' 'en_US.UTF-8 UTF-8' > /etc/locale.gen
locale-gen
judge "Generate en_US.UTF-8 locale"
