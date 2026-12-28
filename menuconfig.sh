#!/bin/bash
# menuconfig.sh — TUI for editing the Ubuntu base build configuration (args.sh)
set -euo pipefail

DIALOG=${DIALOG:-whiptail}
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"

# shellcheck disable=SC1090
source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"

ARGS_FILE="$SCRIPT_DIR/args.sh"
BACKUP_FILE=$(mktemp)
SAVE_CHANGES=false

cp -- "$ARGS_FILE" "$BACKUP_FILE"

cleanup() {
    if [ "$SAVE_CHANGES" != true ]; then
        cp -- "$BACKUP_FILE" "$ARGS_FILE"
    fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# ---------------------------------------------------------------------------
# Helpers: get current value, set new value
# ---------------------------------------------------------------------------
get() {
    local key="$1"
    (
        # Evaluate computed defaults without leaking args.sh environment
        # changes (HOME, locale, etc.) into the menuconfig process.
        # shellcheck disable=SC1090
        source "$ARGS_FILE"
        printf '%s\n' "${!key}"
    )
}
set_val() {
    local key="$1" val="$2"
    # Escape forward slashes for sed
    local escaped
    escaped=$(printf '%s\n' "$val" | sed 's/[\/&]/\\&/g')
    sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
}

# ---------------------------------------------------------------------------
# Dialog wrapper
# ---------------------------------------------------------------------------
inputbox() {
    local title="$1" text="$2" init="$3"
    local rc=0
    result=$($DIALOG --title "$title" --inputbox "$text" 10 60 "$init" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}
menubox() {
    local title="$1" text="$2"
    shift 2
    local rc=0
    result=$($DIALOG --title "$title" --menu "$text" 0 0 0 "$@" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}
msg() {
    $DIALOG --title "$1" --msgbox "$2" 0 0
}

# ---------------------------------------------------------------------------
# Sub-menus
# ---------------------------------------------------------------------------
edit_os() {
    while true; do
        result=""
        menubox "OS Information" "Select to edit:" \
            "codename"  "Ubuntu codename       [$(get TARGET_UBUNTU_VERSION)]" \
            "name"      "OS short name         [$(get TARGET_NAME)]" \
            "business"  "OS display name       [$(get TARGET_BUSINESS_NAME)]" \
            "version"   "Build version         [$(get TARGET_BUILD_VERSION)]" \
            "back"      "< Back"
        case "$result" in
            codename)
                inputbox "Ubuntu Codename" "Release codename (jammy/noble/oracular/plucky/questing/resolute):" "$(get TARGET_UBUNTU_VERSION)" || continue
                set_val TARGET_UBUNTU_VERSION "$result" ;;
            name)
                inputbox "OS Short Name" "Lowercase, no spaces/special chars:" "$(get TARGET_NAME)" || continue
                set_val TARGET_NAME "$result" ;;
            business)
                inputbox "OS Display Name" "Business name, no special chars:" "$(get TARGET_BUSINESS_NAME)" || continue
                set_val TARGET_BUSINESS_NAME "$result" ;;
            version)
                inputbox "Build Version" "Version string (e.g. 2.0.0, 2.0.0-beta1):" "$(get TARGET_BUILD_VERSION)" || continue
                set_val TARGET_BUILD_VERSION "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_repos() {
    while true; do
        result=""
        menubox "Repositories" "Select to edit:" \
            "apt"       "Ubuntu mirror         [$(get APT_SOURCE)]" \
            "custom"    "Custom APT server     [$(get CUSTOM_APT_SERVER)]" \
            "key"       "Custom key URL        [$(get CUSTOM_APT_KEY_URL)]" \
            "suite"     "Custom suite          [$(get CUSTOM_APT_SUITE)]" \
            "back"      "< Back"
        case "$result" in
            apt)
                inputbox "Ubuntu Mirror" "Ubuntu mirror URL:" "$(get APT_SOURCE)" || continue
                set_val APT_SOURCE "$result" ;;
            custom)
                inputbox "Custom APT Server" "Leave empty to disable:" "$(get CUSTOM_APT_SERVER)" || continue
                set_val CUSTOM_APT_SERVER "${result%/}" ;;
            key)
                inputbox "Custom Key URL" "Full URL of the signing key:" "$(get CUSTOM_APT_KEY_URL)" || continue
                set_val CUSTOM_APT_KEY_URL "$result" ;;
            suite)
                inputbox "Custom Suite" "Repository suite:" "$(get CUSTOM_APT_SUITE)" || continue
                set_val CUSTOM_APT_SUITE "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_build() {
    while true; do
        result=""
        menubox "Build Options" "Select to edit:" \
            "arch"  "Target architecture   [$(get TARGET_ARCH)]" \
            "cache" "Keep downloaded .deb  [$([[ "$(get KEEP_DOWNLOADED_DEBS)" == "1" ]] && printf yes || printf no)]" \
            "comp"  "SquashFS compression  [$(get SQUASHFS_COMPRESSION)]" \
            "back"  "< Back"
        case "$result" in
            arch)
                local choice old_source
                choice=$($DIALOG --title "Target Architecture" --menu "Choose CPU architecture:" 0 0 2 \
                    "amd64" "Intel / AMD 64-bit (x86_64)" \
                    "arm64" "ARM 64-bit (Snapdragon, Apple Silicon, Raspberry Pi)" 3>&1 1>&2 2>&3) || continue
                old_source=$(get APT_SOURCE)
                set_val TARGET_ARCH "$choice"
                # Keep the official Ubuntu source in sync with the architecture;
                # user-supplied mirrors are left untouched.
                case "$old_source" in
                    ""|http://archive.ubuntu.com/ubuntu/|https://archive.ubuntu.com/ubuntu/|http://ports.ubuntu.com/ubuntu-ports/|https://ports.ubuntu.com/ubuntu-ports/)
                        if [[ "$choice" == "arm64" ]]; then
                            set_val APT_SOURCE "http://ports.ubuntu.com/ubuntu-ports/"
                        else
                            set_val APT_SOURCE "http://archive.ubuntu.com/ubuntu/"
                        fi ;;
                esac
                ;;
            cache)
                local yn
                inputbox "Downloaded Package Cache" \
                    "Keep downloaded .deb files between builds?\n\nCurrent: $([[ "$(get KEEP_DOWNLOADED_DEBS)" == "1" ]] && printf yes || printf no).\nEnter y or n (default: y):" \
                    "y" || continue
                yn=$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
                case "$yn" in
                    y|yes) set_val KEEP_DOWNLOADED_DEBS 1 ;;
                    n|no)  set_val KEEP_DOWNLOADED_DEBS 0 ;;
                    *) msg "Invalid input" "Enter y or n." ;;
                esac
                ;;
            comp)
                local comp_choice
                comp_choice=$($DIALOG --title "SquashFS Compression" --menu "Choose filesystem.squashfs compression:" 0 0 5 \
                    "xz"   "xz   - highest ratio, slowest (recommended)" \
                    "zstd" "zstd - good ratio, much faster" \
                    "gzip" "gzip - widest compatibility" \
                    "lzo"  "lzo  - fastest, larger image" \
                    "lz4"  "lz4  - fast, larger image" 3>&1 1>&2 2>&3) && set_val SQUASHFS_COMPRESSION "$comp_choice"
                ;;
            back|"") return ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
while true; do
    result=""
    menubox "Ubuntu Base Build Configuration" "$DIALOG_KEYS_HINT\n\nmake menuconfig — edit args.sh" \
        "custom"    "Customize base (name / version / APT key)" \
        "os"        "OS Information" \
        "repos"     "Repositories" \
        "build"     "Build Options" \
        "save"      "Save & Exit" \
        "exit"      "Exit without saving"
    case "$result" in
        custom)
            bash "$SCRIPT_DIR/customize.sh" || continue
            SAVE_CHANGES=true
            msg "Saved" "Custom base configuration saved to args.sh."
            exit 0 ;;
        os)     edit_os ;;
        repos)  edit_repos ;;
        build)  edit_build ;;
        save)
            SAVE_CHANGES=true
            msg "Saved" "Configuration saved to args.sh.\nRun 'make' to build."
            exit 0 ;;
        exit|"")
            exit 0 ;;
    esac
done
