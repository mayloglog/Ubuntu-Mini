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
    rm -f "$BACKUP_FILE"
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
    sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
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
        if curl -fsSL --max-time 20 "$candidate" -o "$raw" \
            && gpg --batch --show-keys "$raw" >/dev/null 2>&1; then
            if ! gpg --batch --yes --dearmor --output "$cleaned" "$raw" 2>/dev/null; then
                cp -- "$raw" "$cleaned"
            fi
            mkdir -p "$SCRIPT_DIR/keys"
            cp -- "$cleaned" "$KEY_FILE"
            chmod 0644 "$KEY_FILE"
            printf '%s\n' "$candidate"
            rm -f "$raw" "$cleaned"
            return 0
        fi
    done
    rm -f "$raw" "$cleaned"
    return 1
}

msg "Custom Ubuntu Base" "Enter the identity of the generated ISO.\nLeave the APT server empty to use Ubuntu repositories only."

inputbox "System name" "Lowercase system name:" "$(get TARGET_NAME)" || exit 0
name=$(printf '%s' "$result" | tr -d '[:space:]')

inputbox "Display name" "Name shown in the boot menu and ISO metadata:" "$(get TARGET_BUSINESS_NAME)" || exit 0
display=$(printf '%s' "$result" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
[[ -n "$display" ]] || display="$name"

inputbox "System version" "Version string:" "$(get TARGET_BUILD_VERSION)" || exit 0
version=$(printf '%s' "$result" | tr -d '[:space:]')

inputbox "APT server" "Custom APT server URL (empty = Ubuntu only):" "$(get CUSTOM_APT_SERVER)" || exit 0
server=$(printf '%s' "$result" | tr -d '[:space:]')
server=${server%/}

cache_opts=()
if [[ "$(get KEEP_DOWNLOADED_DEBS)" != "1" ]]; then
    cache_opts=(--defaultno)
fi
cache_rc=0
"$DIALOG" --title "Downloaded Package Cache" --yesno \
    "Keep downloaded .deb files between builds?\n\nRecommended: yes. An interrupted build can then reuse apt packages instead of downloading them again." \
    12 72 "${cache_opts[@]}" || cache_rc=$?
case "$cache_rc" in
    0) keep_value=1 ;;
    1) keep_value=0 ;;
    *) exit 0 ;;
esac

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
if [[ -n "$server" && ! "$server" =~ ^https?://[^[:space:]]+$ ]]; then
    msg "Invalid APT server" "Enter an http:// or https:// URL, or leave it empty."
    exit 1
fi
key_url=""
if [[ -n "$server" ]]; then
    if ! key_url=$(find_key_url "$server" "$name"); then
        msg "APT key not found" \
            "No signing key was found at the usual URLs under:\n$server\n\nUpdate APT server or place the key manually before building."
        exit 1
    fi
fi

set_val TARGET_NAME "$name"
set_val TARGET_BUSINESS_NAME "$display"
set_val TARGET_BUILD_VERSION "$version"
set_val CUSTOM_APT_SERVER "$server"
set_val CUSTOM_APT_KEY_URL "$key_url"
set_val CUSTOM_APT_REPO_PATH "artifacts/$name"
set_val CUSTOM_APT_SUITE "$(get TARGET_UBUNTU_VERSION)-addon"
set_val KEEP_DOWNLOADED_DEBS "$keep_value"

SAVED_CHANGES=true
cache_text=$([[ "$keep_value" == "1" ]] && printf 'yes' || printf 'no')
if [[ -n "$key_url" ]]; then
    msg "Configuration saved" \
        "System: $display ($name) $version\nAPT server: $server\nKey imported from:\n$key_url\nKeep .deb cache: $cache_text"
else
    msg "Configuration saved" \
        "System: $display ($name) $version\nAPT server: none (Ubuntu repositories only)\nKeep .deb cache: $cache_text"
fi
