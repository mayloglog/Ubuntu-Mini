# Makefile —— Ubuntu Live base build orchestrator
SHELL         := /usr/bin/env bash
.DEFAULT_GOAL := current

DEPS_COMMON := \
  binutils \
  curl \
  debootstrap \
  fonts-unifont \
  gnupg \
  isomd5sum \
  squashfs-tools \
  sbsigntool \
  xorriso \
  grub2-common \
  mtools \
  dosfstools \
  util-linux

# Pick arch-specific GRUB packages at run time so the same Makefile works on
# both amd64 and arm64 build hosts. amd64 uses grub-pc-bin for its El Torito
# image. Signed EFI payloads are ISO build inputs, downloaded from Ubuntu
# repositories and independent of the host's installed boot stack.
DEPS_amd64 := \
  grub-pc-bin

# Both architectures obtain official signed Live EFI inputs in the separate
# Ubuntu workshop. ARM64 needs no target-EFI packages on the build host.
DEPS_arm64 :=

HOST_ARCH ?= $(shell dpkg --print-architecture)
TARGET_ARCH ?= $(shell env -u TARGET_ARCH bash -c 'source ./args.sh; printf "%s\n" "$$TARGET_ARCH"')
DEPS_CROSS :=
ifneq ($(HOST_ARCH),$(TARGET_ARCH))
DEPS_CROSS += qemu-user-binfmt
endif
DEPS := $(DEPS_COMMON) $(DEPS_$(TARGET_ARCH)) $(DEPS_CROSS)

.PHONY: current clean bootstrap menuconfig customize chroot iso fix-perms buildtorrent help

# Windows-edited files can lose +x and gain CRLF line endings.
# Restore both before any script is invoked.
fix-perms:
	@echo "[MAKE] Restoring executable permissions and Unix line endings..."
	@sed -i 's/\r$$//' ./*.sh mods/*.sh mods/*/install.sh 2>/dev/null || true
	@chmod +x ./*.sh mods/*.sh mods/*/install.sh 2>/dev/null || true

help:
	@echo "Usage:"
	@echo "  make          (or make current)   Build current language"
	@echo "  make customize                    Set name, version, APT server and deb cache (TUI)"
	@echo "  make chroot                       Enter Live chroot; rebuilds casper initrd on exit"
	@echo "  make iso                          Repackage from customized chroot; rebuilds initrd again"
	@echo "  make fix-perms                    Restore executable bits and Unix line endings"
	@echo "  make menuconfig                   Configure build options (TUI)"
	@echo "  make clean                        Remove build artifacts"
	@echo "  make bootstrap                    Validate environment and deps"
	@echo "  make buildtorrent                 Generate torrents for dist/*.iso"

bootstrap: fix-perms
	@if [ "$$(id -u)" -eq 0 ]; then \
	  echo "Error: Do not run as root"; \
	  exit 1; \
	fi
	@# Accept Ubuntu, Debian, Tuxedo and derivatives (Linux Mint, Pop!_OS, ...).
	@os_id=""; os_like=""; \
	if [ -r /etc/os-release ]; then \
	  os_id="$$( . /etc/os-release; printf '%s' "$${ID:-}" )"; \
	  os_like="$$( . /etc/os-release; printf '%s' "$${ID_LIKE:-}" )"; \
	fi; \
	if [ -z "$$os_id" ] && command -v lsb_release >/dev/null 2>&1; then \
	  os_id="$$(lsb_release -i 2>/dev/null | sed 's/.*:[[:space:]]*//' | tr '[:upper:]' '[:lower:]')"; \
	fi; \
	case " $$os_id $$os_like " in \
	  *ubuntu*|*debian*|*tuxedo*) ;; \
	  *) \
	    message="Unsupported OS: $${os_id:-unknown}\\n\\nThis builder uses debootstrap and apt. Supported:\\n  Ubuntu, Debian, Tuxedo and derivatives (e.g. Linux Mint).\\n\\nDetected ID: $${os_id:-unknown}\\nID_LIKE: $${os_like:-none}\\n\\nRebuild on an Ubuntu/Debian-based machine."; \
	    if command -v whiptail >/dev/null 2>&1; then \
	      . ./shared.sh; \
	      whiptail --title "Unsupported OS" --msgbox "$$message" 14 76 2>/dev/null || true; \
	    fi; \
	    printf '%b\\n' "$$message" >&2; \
	    exit 1 ;; \
	esac
	@# Mint reports its own codename via lsb_release -cs; prefer the Ubuntu one.
	@host=""; \
	if [ -r /etc/os-release ]; then \
	  host="$$( . /etc/os-release; printf '%s' "$${UBUNTU_CODENAME:-}" )"; \
	  [ -n "$$host" ] || host="$$( . /etc/os-release; printf '%s' "$${VERSION_CODENAME:-}" )"; \
	fi; \
	if [ -z "$$host" ] && command -v lsb_release >/dev/null 2>&1; then \
	  host="$$(lsb_release -cs 2>/dev/null)"; \
	fi; \
	target=$$(grep -oP 'export TARGET_UBUNTU_VERSION="\K[^"]+' args.sh); \
	allow_cross=$$(grep -E '^[[:space:]]*export[[:space:]]+ALLOW_CROSS_VERSION_BUILD=' args.sh | sed -E 's/^[^=]*=//; s/^["'"'"']//; s/["'"'"'][[:space:]]*$$//' | head -1 || true); \
	if [ "$$host" != "$$target" ]; then \
	  if [ "$$allow_cross" = "1" ]; then \
	    echo "[MAKE] Warning: host codename '$$host' != target '$$target'; cross-version build allowed."; \
	  else \
	    echo "Error: Host codename '$$host' != target '$$target'"; \
	    echo "Build machine must run the same Ubuntu release as the target ISO."; \
	    echo "To override, set ALLOW_CROSS_VERSION_BUILD=1 in args.sh."; \
	    exit 1; \
	  fi; \
	fi

	@missing="" ; \
	for pkg in $(DEPS); do \
	  if ! dpkg -s $$pkg >/dev/null 2>&1; then \
	    missing="$$missing $$pkg"; \
	  fi; \
	done; \
	if [ -n "$$missing" ]; then \
	  echo "Missing packages:$$missing"; \
	  echo "Installing missing dependencies..."; \
	  sudo apt-get update && sudo apt-get install -y$$missing; \
	else \
	  echo "[MAKE] All required packages are already installed."; \
	fi

menuconfig: fix-perms
	@bash ./menuconfig.sh

customize: fix-perms
	@bash ./customize.sh

chroot: fix-perms
	@bash ./enter-chroot.sh

# Repackage an already customized chroot. Deliberately does NOT depend on
# bootstrap (no codename re-check) and does NOT call clean (keeps the rootfs).
iso: fix-perms
	@BUILD_STAGE=iso bash ./build.sh

current: bootstrap
	@echo "[MAKE] Building minimal Ubuntu base..."
	@bash ./build.sh

buildtorrent:
	@if [ ! -d dist ]; then \
	  echo "[ERROR] dist/ directory not found. Run 'make' first."; \
	  exit 1; \
	fi; \
	shopt -s nullglob; isos=(dist/*.iso); \
	if [ $${#isos[@]} -eq 0 ]; then \
	  echo "[ERROR] No ISO files found in dist/."; \
	  exit 1; \
	fi; \
	if ! command -v mktorrent &>/dev/null; then \
	  echo "[MAKE] Installing mktorrent..."; \
	  sudo apt-get update && sudo apt-get install -y mktorrent; \
	fi; \
	tracker=$$(mktemp); \
	curl -fsSL -o "$$tracker" https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_best.txt; \
	mapfile -t raw < "$$tracker"; \
	rm "$$tracker"; \
	announce_args=(); \
	for t in "$${raw[@]}"; do \
	  [ -n "$$t" ] && announce_args+=(-a "$$t"); \
	done; \
	for iso in "$${isos[@]}"; do \
	  base="$${iso%.iso}"; \
	  echo "[MAKE] Generating torrent for $$(basename "$$iso")..."; \
	  rm -f "$${base}.torrent"; \
	  mktorrent "$${announce_args[@]}" -o "$${base}.torrent" "$$iso"; \
	done; \
	echo "[MAKE] Torrent generation complete."

clean: fix-perms
	@echo "[MAKE] Cleaning build artifacts..."
	@bash ./clean_all.sh
	@echo "[MAKE] Clean complete."
