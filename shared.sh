#!/bin/bash

#==========================
# Color
#==========================
export Green="\033[32m"
export Red="\033[31m"
export Yellow="\033[33m"
export Blue="\033[36m"
export Font="\033[0m"
export GreenBG="\033[42;37m"
export RedBG="\033[41;37m"
export INFO="${Blue}[ INFO ]${Font}"
export OK="${Green}[  OK  ]${Font}"
export ERROR="${Red}[FAILED]${Font}"
export WARNING="${Yellow}[ WARN ]${Font}"

#==========================
# whiptail / newt dialog palette
#==========================
# Gray background with white text for normal dialog elements. Newt/whiptail
# uses actlistbox/actsellistbox/actbutton for the focused item, not
# "listboxselected"; using the wrong key leaves every row looking identical.
# Focused rows are blue, the active row/button is cyan, and OK/Cancel stay blue.
export NEWT_COLORS='
root=white,gray
window=white,gray
border=white,gray
title=white,gray
textbox=white,gray
button=white,blue
actbutton=white,cyan
compactbutton=white,blue
checkbox=white,gray
actcheckbox=white,blue
listbox=white,gray
actlistbox=white,blue
sellistbox=white,blue
actsellistbox=white,cyan
label=white,gray
'

#==========================
# Print Colorful Text
#==========================
function print_ok() {
  echo -e "${OK} ${Blue} $1 ${Font}"
}

function print_info() {
  echo -e "${INFO} ${Font} $1"
}

function print_error() {
  echo -e "${ERROR} ${Red} $1 ${Font}"
}

function print_warn() {
  echo -e "${WARNING} ${Yellow} $1 ${Font}"
}

function judge() {
  if [[ 0 -eq $? ]]; then
    print_ok "$1 succeeded"
    sleep 0.2
  else
    print_error "$1 failed"
    exit 1
  fi
}

# Files edited on Windows often lose the executable bit and gain CRLF endings.
# Restore both before any script is invoked directly.
function restore_permissions() {
    local root="$1" f
    [[ -d "$root" ]] || return 0
    for f in "$root"/*.sh "$root"/mods/*.sh "$root"/mods/*/install.sh; do
        [[ -e "$f" ]] || continue
        sed -i 's/\r$//' "$f" 2>/dev/null || true
        chmod +x "$f" 2>/dev/null || true
    done
}

function wait_network() {
    local wget_opts=(--spider -q --timeout=5 --tries=1)

    until wget "${wget_opts[@]}" https://github.com; do
        echo "Waiting for network (https://github.com) ... ETA: 25s"
        sleep 1
    done

    print_ok "Network is online. Continue..."
}

export -f print_ok print_error print_warn judge wait_network print_info restore_permissions
