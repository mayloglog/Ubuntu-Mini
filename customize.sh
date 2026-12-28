#!/bin/bash
# Terminal dialog for customizing the minimal Ubuntu Live base.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
ARGS_FILE="$SCRIPT_DIR/args.sh"
KEY_FILE="$SCRIPT_DIR/keys/custom-archive-keyring.gpg"
DIALOG=${DIALOG:-whiptail}

# shellcheck disable=SC1090
source "$SCRIPT_DIR/shared.sh"
restore_permissions "$SCRIPT_DIR"

for tool in "$DIALOG" curl gpg; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf 'Missing required tool: %s\n' "$tool" >&2
        exit 1
    fi
done

BACKUP_FILE="$SCRIPT_DIR/.customize-args.$$"
cp -- "$ARGS_FILE" "$BACKUP_FILE"
SAVED_CHANGES=false

cleanup() {
    if [ "$SAVED_CHANGES" != true ]; then
        cp -- "$BACKUP_FILE" "$ARGS_FILE"
    fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

get() {
    local key="$1"
    (
        # shellcheck disable=SC1090
        source "$ARGS_FILE"
        printf '%s\n' "${!key}"
    )
}

set_val() {
    local key="$1" val="$2" escaped
    escaped=$(printf '%s\n' "$val" | sed 's/[\/&]/\\&/g')
    if grep -q "^export ${key}=" "$ARGS_FILE"; then
        sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
    else
        # Older args.sh copies may lack newly added keys; append them.
        printf 'export %s="%s"\n' "$key" "$val" >> "$ARGS_FILE"
    fi
}

msg() {
    "$DIALOG" --title "$1" --msgbox "$2" 0 0
}

# whiptail does not support --form; use one --inputbox per field so the
# dialog works with both whiptail and dialog.
inputbox() {
    local title="$1" text="$2" init="$3"
    local rc=0
    result=$("$DIALOG" --title "$title" --inputbox "$text" 10 72 "$init" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

# whiptail/dialog both write --menu selection to stderr; swap the streams so
# command substitution can capture it.
menu_choice() {
    local title="$1" text="$2"
    shift 2
    local rc=0
    result=$("$DIALOG" --title "$title" --menu "$text" 14 78 2 "$@" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}

find_key_url() {
    local server="$1" name="$2" candidate raw cleaned
    local candidates=(
        "$server/artifacts/certs/$name"
        "$server/artifacts/certs/$name.asc"
        "$server/artifacts/certs/custom"
        "$server/apt-key.gpg"
        "$server/public.key"
        "$server/gpg.key"
        "$server/key.asc"
    )
    raw="$SCRIPT_DIR/.customize-key-raw.$$"
    cleaned="$SCRIPT_DIR/.customize-key-clean.$$"
    for candidate in "${candidates[@]}"; do
        # 404 is expected for most candidates; keep the probing quiet.
        if curl -fsSL --max-time 20 "$candidate" -o "$raw" 2>/dev/null \
            && gpg --batch --show-keys "$raw" >/dev/null 2>&1; then
            if ! gpg --batch --yes --dearmor --output "$cleaned" "$raw" 2>/dev/null; then
                cp -- "$raw" "$cleaned"
            fi
            mkdir -p "$SCRIPT_DIR/keys"
            cp -- "$cleaned" "$KEY_FILE"
            chmod 0644 "$KEY_FILE"
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

msg "Custom Ubuntu Base" "$DIALOG_KEYS_HINT\n\nEnter the identity of the generated ISO.\nLeave the APT server empty to use Ubuntu repositories only."

inputbox "System name" "Lowercase system name:" "$(get TARGET_NAME)" || exit 0
name=$(printf '%s' "$result" | tr -d '[:space:]')

inputbox "Display name" "Name shown in the boot menu and ISO metadata:" "$(get TARGET_BUSINESS_NAME)" || exit 0
display=$(printf '%s' "$result" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
[[ -n "$display" ]] || display="$name"

inputbox "System version" "Version string:" "$(get TARGET_BUILD_VERSION)" || exit 0
version=$(printf '%s' "$result" | tr -d '[:space:]')

# Ubuntu codename (e.g. resolute, tenacious) selects the debootstrap suite.
# Show the lookup hint in the prompt itself: the codename changes with each
# release and must be checked on ubuntu.com.
inputbox "Ubuntu codename" \
    "Ubuntu release codename for apt sources (e.g. tenacious).\nLook it up at https://launchpad.net/ubuntu/" \
    "$(get TARGET_UBUNTU_VERSION)" || exit 0
codename=$(printf '%s' "$result" | tr -d '[:space:]')

# Target architecture. Put this before the APT server step because the
# official Ubuntu source differs by architecture (archive vs ubuntu-ports).
arch_current=$(get TARGET_ARCH)
arch_text="Choose the CPU architecture of the generated ISO.\nCurrent: $arch_current\n\narm64 uses Ubuntu Ports and produces a UEFI-only ISO."
if [[ "$arch_current" == "arm64" ]]; then
    menu_choice "Target Architecture" "$arch_text" \
        arm64 "ARM 64-bit (Snapdragon, Apple Silicon, Raspberry Pi)" \
        amd64 "Intel / AMD 64-bit (x86_64)" || exit 0
else
    menu_choice "Target Architecture" "$arch_text" \
        amd64 "Intel / AMD 64-bit (x86_64)" \
        arm64 "ARM 64-bit (Snapdragon, Apple Silicon, Raspberry Pi)" || exit 0
fi
arch_value="$result"

inputbox "APT server" "Custom APT server URL (empty = Ubuntu only):" "$(get CUSTOM_APT_SERVER)" || exit 0
server=$(printf '%s' "$result" | tr -d '[:space:]')
server=${server%/}

inputbox "Downloaded Package Cache" \
    "Keep downloaded .deb files between builds?\n\nRecommended: y. An interrupted build can then reuse apt packages instead of downloading them again.\n\nEnter y or n (default: y):" \
    "y" || exit 0
case "$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    y|yes) keep_value=1 ;;
    n|no)  keep_value=0 ;;
    *) msg "Invalid input" "Enter y or n."; exit 1 ;;
esac

host_codename=unknown
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    host_codename=$(. /etc/os-release && printf '%s' "${UBUNTU_CODENAME:-${VERSION_CODENAME:-unknown}}")
fi
inputbox "Cross-version Build" \
    "Allow building a target Ubuntu codename different from this machine's?\n\nNeeded when customizing a newer ISO on an older Linux Mint host.\nThis machine's Ubuntu codename: $host_codename\n\nEnter y or n (default: y):" \
    "y" || exit 0
case "$(printf '%s' "$result" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    y|yes) cross_value=1 ;;
    n|no)  cross_value=0 ;;
    *) msg "Invalid input" "Enter y or n."; exit 1 ;;
esac

# Compression method for filesystem.squashfs. xz is first so it is the default.
menu_choice "SquashFS Compression" \
    "Choose the filesystem.squashfs compression method.\n\nxz gives the smallest image (slowest); zstd/gzip/lzo are faster but larger." \
    xz   "xz   - highest ratio, slowest (recommended)" \
    zstd "zstd - good ratio, much faster" \
    gzip "gzip - widest compatibility" \
    lzo  "lzo  - fastest, larger image" \
    lz4  "lz4  - fast, larger image" || exit 0
comp_value="$result"

if [[ ! "$name" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    msg "Invalid system name" "Use lowercase letters, digits, dot, underscore or hyphen."
    exit 1
fi
display_re='^[A-Za-z0-9][A-Za-z0-9 ._-]*$'
if [[ ! "$display" =~ $display_re ]]; then
    msg "Invalid display name" "Use letters, digits, spaces, dot, underscore or hyphen."
    exit 1
fi
if [[ ! "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    msg "Invalid version" "Use letters, digits, dot, underscore, plus or hyphen."
    exit 1
fi
if [[ ! "$codename" =~ ^[a-z]+$ ]]; then
    msg "Invalid Ubuntu codename" \
        "Use lowercase letters only, e.g. noble or tenacious.\nLook it up at https://launchpad.net/ubuntu/"
    exit 1
fi
if [[ -n "$server" && ! "$server" =~ ^https?://[^[:space:]]+$ ]]; then
    msg "Invalid APT server" "Enter an http:// or https:// URL, or leave it empty."
    exit 1
fi

# One URL can mean two different things: a drop-in Ubuntu mirror (uses the
# official Ubuntu keyring) or a third-party signed repository (needs a key).
# Ask which one, so plain mirrors such as mirrors.aliyun.com/ubuntu are NOT
# probed for artifact signing keys that do not exist.
server_type="custom"
if [[ -n "$server" ]]; then
    menu_choice "APT server type" \
        "How should this server be used?\n$server" \
        mirror "Ubuntu mirror - replace system source, no key needed" \
        custom "Custom signed repository - auto-import signing key" || exit 0
    server_type="$result"
fi

key_url=""
if [[ "$server_type" == "mirror" ]]; then
    if ! curl -fsSL --max-time 30 -o /dev/null "$server/dists/$codename/Release" 2>/dev/null; then
        msg "Mirror check failed" \
            "Could not find:\n$server/dists/$codename/Release\n\nCheck the URL, and confirm the codename at https://launchpad.net/ubuntu/.\nFor arm64, use an ubuntu-ports mirror such as http://ports.ubuntu.com/ubuntu-ports/."
        exit 1
    fi
elif [[ -n "$server" ]]; then
    if ! key_url=$(find_key_url "$server" "$name"); then
        msg "APT key not found" \
            "No signing key was found at the usual URLs under:\n$server\n\nUpdate APT server or place the key manually before building."
        exit 1
    fi
fi

# Official Ubuntu source must match the target architecture.
if [[ "$arch_value" == "arm64" ]]; then
    DEFAULT_APT_SOURCE="http://ports.ubuntu.com/ubuntu-ports/"
else
    DEFAULT_APT_SOURCE="http://archive.ubuntu.com/ubuntu/"
fi
set_val TARGET_ARCH "$arch_value"
set_val TARGET_NAME "$name"
set_val TARGET_BUSINESS_NAME "$display"
set_val TARGET_BUILD_VERSION "$version"
# Write the codename before CUSTOM_APT_SUITE is derived from it below.
set_val TARGET_UBUNTU_VERSION "$codename"
if [[ "$server_type" == "mirror" ]]; then
    set_val APT_SOURCE "$server/"
    set_val CUSTOM_APT_SERVER ""
    set_val CUSTOM_APT_KEY_URL ""
else
    set_val APT_SOURCE "$DEFAULT_APT_SOURCE"
    set_val CUSTOM_APT_SERVER "$server"
    set_val CUSTOM_APT_KEY_URL "$key_url"
fi
set_val CUSTOM_APT_REPO_PATH "artifacts/$name"
set_val CUSTOM_APT_SUITE "$(get TARGET_UBUNTU_VERSION)-addon"
set_val KEEP_DOWNLOADED_DEBS "$keep_value"
set_val ALLOW_CROSS_VERSION_BUILD "$cross_value"
set_val SQUASHFS_COMPRESSION "$comp_value"

SAVED_CHANGES=true
cache_text=$([[ "$keep_value" == "1" ]] && printf 'yes' || printf 'no')
cross_text=$([[ "$cross_value" == "1" ]] && printf 'yes' || printf 'no')
if [[ "$server_type" == "mirror" ]]; then
    msg "Configuration saved" \
        "System: $display ($name) $version\nArchitecture: $arch_value\nUbuntu codename: $codename\nUbuntu mirror: $server/\nKeep .deb cache: $cache_text\nAllow cross-version build: $cross_text\nSquashFS compression: $comp_value"
elif [[ -n "$key_url" ]]; then
    msg "Configuration saved" \
        "System: $display ($name) $version\nArchitecture: $arch_value\nUbuntu codename: $codename\nCustom APT server: $server\nKey imported from:\n$key_url\nKeep .deb cache: $cache_text\nAllow cross-version build: $cross_text\nSquashFS compression: $comp_value"
else
    msg "Configuration saved" \
        "System: $display ($name) $version\nArchitecture: $arch_value\nUbuntu codename: $codename\nAPT server: none (Ubuntu repositories only)\nKeep .deb cache: $cache_text\nAllow cross-version build: $cross_text\nSquashFS compression: $comp_value"
fi
