#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
NEMO_ACTION_DIR="$HOME/.local/share/nemo/actions"
LOCAL_APPS_DIR="$HOME/.local/share/applications"

show_help() {
    cat << 'EOF'
hive - Manage remote GUI worker nodes over Xpra from Linux Mint

USAGE:
  hive install                          Set up the Linux Mint host and desktop integration
  hive add-worker <name> <ip> [user]    Register and provision a new remote worker node
  hive sync                             Refresh worker actions in Cinnamon menus
  hive run <worker> <target>            Launch an app, file, or .desktop shortcut on a worker
  hive --help                           Show this help and worker setup instructions

COMPATIBILITY SYMLINKS (created by 'hive install'):
  run-on-worker <worker> <target>       Alias for 'hive run'
  sync-worker-actions                   Alias for 'hive sync'

--------------------------------------------------------------------------------
WORKER NODE SETUP (Run on each new Ubuntu/Debian or WSL2 worker first)
--------------------------------------------------------------------------------
1. Install and start the OpenSSH daemon:
     sudo apt update && sudo apt install -y openssh-server
     sudo systemctl enable --now ssh          # Standard Linux / systemd
     sudo service ssh start                   # WSL2 without systemd

2. Allow SSH through the firewall (if UFW is enabled):
     sudo ufw allow ssh

3. Verify sshd is listening on port 22:
     ss -tlnp | grep :22

4. Find the worker's IP address:
     hostname -I | awk '{print $1}'
     (Note: For WSL2 without mirrored networking, use the Windows host LAN IP
      and ensure port 22 is forwarded to WSL2.)

5. Back on Linux Mint, register the worker:
     hive add-worker <Name> <IP> [remote-user]

   You will be prompted for the remote user's SSH password (to copy your key)
   and sudo password (to install Xpra, gtk3-nocsd, Mesa, and apply patches).
EOF
}

# Resolve modules from a checkout or a user-local installation.
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
if [[ -f "$SCRIPT_DIR/lib/hive/launch.sh" ]]; then
    HIVE_LIB_DIR="$SCRIPT_DIR/lib/hive"
else
    HIVE_LIB_DIR="$(readlink -f "$SCRIPT_DIR/../lib/hive")"
fi

if [[ ! -f "$HIVE_LIB_DIR/launch.sh" ]]; then
    echo "Hive modules not found. Use the complete repository or reinstall Hive." >&2
    exit 1
fi

source "$HIVE_LIB_DIR/launch.sh"
source "$HIVE_LIB_DIR/desktop.sh"
source "$HIVE_LIB_DIR/host.sh"
source "$HIVE_LIB_DIR/workers.sh"

# BusyBox-style dispatch for compatibility symlinks
INVOKED_AS="$(basename "$0")"
case "$INVOKED_AS" in
    run-on-worker)
        run_on_worker "$@"
        exit $?
        ;;
    sync-worker-actions)
        sync_worker_actions "$@"
        exit $?
        ;;
esac

# Standard 'hive' subcommand dispatch
case "${1:-}" in
    install)
        install_host
        ;;
    add-worker)
        shift
        add_worker "$@"
        ;;
    sync)
        sync_worker_actions
        ;;
    run)
        shift
        run_on_worker "$@"
        ;;
    -h|--help|help|"")
        show_help
        ;;
    *)
        echo "Unknown command: $1" >&2
        echo "Run 'hive --help' for usage." >&2
        exit 1
        ;;
esac
