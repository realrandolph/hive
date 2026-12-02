install_host() {
    echo "==> Installing host dependencies (Xpra, SSH, and desktop integration)..."
    sudo apt-get update
    sudo apt-get install -y xpra zenity openssh-client rclone curl python3 python3-venv python3-gi python3-dbus gir1.2-gtk-3.0 desktop-file-utils libnotify-bin

    mkdir -p "$BIN_DIR" "$NEMO_ACTION_DIR" "$LOCAL_APPS_DIR"

    # Install the supporting modules alongside the user-local launcher.
    local installed_lib="$HOME/.local/lib/hive"
    mkdir -p "$installed_lib"
    if [[ "$HIVE_LIB_DIR" != "$installed_lib" ]]; then
        install -m 644 "$HIVE_LIB_DIR/"*.sh "$HIVE_LIB_DIR/"*.py "$HIVE_LIB_DIR/sigstore-requirements.txt" "$installed_lib/"
    fi

    if [[ "$HIVE_VERSION_FILE" != "$installed_lib/VERSION" ]]; then
        install -m 644 "$HIVE_VERSION_FILE" "$installed_lib/VERSION"
    fi

    # Install hive itself into ~/.local/bin/hive
    local self_path
    self_path="$(readlink -f "$0")"
    if [[ "$self_path" != "$BIN_DIR/hive" ]]; then
        cp "$self_path" "$BIN_DIR/hive"
        chmod +x "$BIN_DIR/hive"
        echo "==> Installed hive to $BIN_DIR/hive"
    fi

    # Create backwards-compatibility symlinks
    ln -sf "$BIN_DIR/hive" "$BIN_DIR/run-on-worker"
    ln -sf "$BIN_DIR/hive" "$BIN_DIR/sync-worker-actions"
    echo "==> Linked run-on-worker and sync-worker-actions -> $BIN_DIR/hive"

    # Widen Cinnamon's draggable border for easier resizing
    if command -v gsettings >/dev/null; then
        gsettings set org.cinnamon.muffin draggable-border-width 20 || true
    fi

    # Ensure ~/.local/bin is in PATH
    if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
        echo "==> Added $BIN_DIR to ~/.bashrc (restart terminal or run: source ~/.bashrc)"
    fi

    sync_worker_actions
    echo "==> Hive host installation complete."
}
