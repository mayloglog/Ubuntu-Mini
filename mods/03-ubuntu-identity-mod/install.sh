#!/bin/bash

set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
#==========================
# Normalize Ubuntu identity
#==========================
# A debootstrap/minbase root can be detected as Debian by tools that read
# /etc/lsb-release or by Cubic-style distro probes when the Ubuntu LSB
# markers are missing. This module makes the image explicitly identify as
# Ubuntu while keeping ID_LIKE=debian, matching official Ubuntu Live media.

print_ok "Normalizing Ubuntu release identity for $TARGET_UBUNTU_VERSION..."

release_version=""
series_name=""

# distro-info-data ships the authoritative codename/version table. Prefer it
# over hardcoded values so new suites work as soon as the package knows them.
if [[ -r /usr/share/distro-info/ubuntu.csv ]]; then
    distro_row=$(awk -F, -v codename="$TARGET_UBUNTU_VERSION" \
        '$2 == codename || $3 == codename { print $1 "\t" $3; exit }' \
        /usr/share/distro-info/ubuntu.csv || true)
    if [[ -n "$distro_row" ]]; then
        IFS=$'\t' read -r release_version series_name <<< "$distro_row"
    fi
fi

# Fall back to the installed Ubuntu release metadata, but only when it is
# actually Ubuntu. A Debian base must not leak its VERSION_ID into this image.
if [[ -z "$release_version" ]] && command -v lsb_release >/dev/null 2>&1; then
    if [[ "$(lsb_release -is 2>/dev/null || true)" == "Ubuntu" ]]; then
        release_version=$(lsb_release -rs 2>/dev/null || true)
        detected_codename=$(lsb_release -cs 2>/dev/null || true)
        [[ -n "$series_name" || -z "$detected_codename" ]] || series_name="$detected_codename"
    fi
fi

# Last-resort map for suites newer than the installed distro-info-data.
if [[ -z "$release_version" ]]; then
    case "$TARGET_UBUNTU_VERSION" in
        jammy)     release_version="22.04"; series_name="Jammy Jellyfish" ;;
        kinetic)   release_version="22.10"; series_name="Kinetic Kudu" ;;
        lunar)     release_version="23.04"; series_name="Lunar Lobster" ;;
        mantic)    release_version="23.10"; series_name="Mantic Minotaur" ;;
        noble)     release_version="24.04"; series_name="Noble Numbat" ;;
        oracular)  release_version="24.10"; series_name="Oracular Oriole" ;;
        plucky)    release_version="25.04"; series_name="Plucky Puffin" ;;
        questing)  release_version="25.10"; series_name="Questing Quokka" ;;
        resolute)  release_version="26.04"; series_name="Resolute Raccoon" ;;
        tenacious) release_version="27.04"; series_name="Tenacious" ;;
    esac
fi

if [[ -z "$release_version" ]]; then
    print_error "Unable to determine the Ubuntu release number for $TARGET_UBUNTU_VERSION"
    exit 1
fi

lts_suffix=""
case "$release_version" in
    20.04|22.04|24.04|26.04|28.04) lts_suffix=" LTS" ;;
esac

description="Ubuntu $release_version$lts_suffix"
[[ -z "$series_name" ]] || description="$description ($series_name)"

cat > /etc/os-release <<EOF
PRETTY_NAME="Ubuntu $release_version$lts_suffix"
NAME="Ubuntu"
VERSION_ID="$release_version"
VERSION="$description"
VERSION_CODENAME="$TARGET_UBUNTU_VERSION"
ID=ubuntu
ID_LIKE=debian
HOME_URL="https://www.ubuntu.com/"
SUPPORT_URL="https://help.ubuntu.com/"
BUG_REPORT_URL="https://bugs.launchpad.net/ubuntu/"
PRIVACY_POLICY_URL="https://www.ubuntu.com/legal/terms-and-policies/privacy-policy"
UBUNTU_CODENAME="$TARGET_UBUNTU_VERSION"
LOGO=ubuntu-logo
EOF

cat > /etc/lsb-release <<EOF
DISTRIB_ID=Ubuntu
DISTRIB_RELEASE=$release_version
DISTRIB_CODENAME=$TARGET_UBUNTU_VERSION
DISTRIB_DESCRIPTION="Ubuntu $release_version$lts_suffix"
EOF

printf 'Ubuntu %s%s \\n \\l\n' "$release_version" "$lts_suffix" > /etc/issue
printf 'Ubuntu %s%s \\n\n' "$release_version" "$lts_suffix" > /etc/issue.net

judge "Normalize Ubuntu identity ($release_version $TARGET_UBUNTU_VERSION)"
