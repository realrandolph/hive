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
1. Copy setup-worker.sh to the worker and run it as your normal Linux user:
     bash setup-worker.sh

   The script installs dependencies, starts SSH, and configures UFW if needed.

2. Back on Linux Mint, run the registration command printed by the script:
     hive add-worker <Name> <IP> [remote-user]

   You may be prompted for the worker's SSH and sudo passwords.
   The worker must be reachable over SSH from Mint. WSL2 may require
   Windows-side networking configuration.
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
