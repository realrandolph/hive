#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
NEMO_ACTION_DIR="$HOME/.local/share/nemo/actions"
LOCAL_APPS_DIR="$HOME/.local/share/applications"

show_help() {
    cat << 'EOF'
Hive - Run apps on other computers from your Linux Mint desktop.

COMMANDS
  hive add-worker <name> <ip> [user]   Register a prepared worker
  hive run <worker> <target>           Open an app, file or .desktop shortcut remotely
  hive sync                            Refresh Cinnamon and Nemo menus
  hive update [--insecure]             Upgrade to the latest stable release (verified by default)
  hive --version, -v                   Print the installed version
  hive --help                          Show these instructions

INSTALL OR UPGRADE THE HOST (Linux Mint 22+, Cinnamon)
  Download hive-linux.tar.gz from:
    https://github.com/realrandolph/hive/releases/latest
  In Nemo, right-click the archive and choose Extract Here.
  Double-click hive-linux.run and choose Run if prompted.
  Or open a terminal in its folder and run:
    bash hive-linux.run
  Run as your normal user, not with sudo. Existing workers are kept.
  Open a new terminal and run hive --help to verify installation.
  If hive is not found, run source ~/.bashrc and try again.

ADD A WORKER (Ubuntu, Debian or WSL2)
  Copy hive-linux.tar.gz to the worker's Linux home folder.
  Open a terminal there and run:
    tar -xzf hive-linux.tar.gz && bash hive-linux.run --worker

  The installer prepares the worker and prints its registration command.
  Run that command on your Mint host. For example:
    hive add-worker office 192.168.1.50 alice
  Enter passwords when prompted. The worker must be reachable over SSH;
  WSL2 may require Windows-side networking configuration.

  Test the connection on your host (replace office with your worker name):
    hive run worker-office xeyes
  A window with two eyes that follow your mouse should appear.

EVERYDAY USE
  Right-click an app in the Cinnamon menu to run it on a worker.
  Right-click a file in Nemo and choose Run on... to select a worker or
  Local (Mint). Hive configures these menus automatically.
  Files opened remotely use a temporary read-only mount of their original
  directory. Browse neighboring files without copying the whole directory.

  Examples:
    hive run worker-office xeyes
    hive run worker-office ~/Pictures/photo.jpg
    hive sync

SOURCE INSTALLATION AND COMPATIBILITY
  hive install                 Install from a source checkout
  run-on-worker <worker> <target>  Alias for hive run
  sync-worker-actions              Alias for hive sync
  Source-only worker setup: bash setup-worker.sh

More information: https://github.com/realrandolph/hive#readme
EOF
}

# Resolve modules from a checkout or a user-local installation.
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
if [[ -f "$SCRIPT_DIR/lib/hive/launch.sh" ]]; then
    HIVE_LIB_DIR="$SCRIPT_DIR/lib/hive"
    HIVE_VERSION_FILE="$SCRIPT_DIR/VERSION"
else
    HIVE_LIB_DIR="$(readlink -f "$SCRIPT_DIR/../lib/hive")"
    HIVE_VERSION_FILE="$HIVE_LIB_DIR/VERSION"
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
    update)
        shift
        python3 -I "$HIVE_LIB_DIR/update.py" "$HIVE_VERSION_FILE" "$@"
        ;;
    sync)
        sync_worker_actions
        ;;
    run)
        shift
        run_on_worker "$@"
        ;;
    -v|--version)
        if [[ ! -r "$HIVE_VERSION_FILE" ]]; then
            echo "Hive version file missing. Reinstall Hive." >&2
            exit 1
        fi
        cat "$HIVE_VERSION_FILE"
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
