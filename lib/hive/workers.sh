add_worker() {
    local name="${1:-}"
    local ip="${2:-}"
    local remote_user="${3:-$USER}"

    if [[ -z "$name" || -z "$ip" ]]; then
        echo "Usage: hive add-worker <name> <ip> [remote-user]" >&2
        exit 1
    fi

    local host_alias="worker-${name,,}"

    mkdir -p "$HOME/.ssh"
    touch "$HOME/.ssh/config"
    if ! grep -q "^Host ${host_alias}$" "$HOME/.ssh/config"; then
        cat << SSH_EOF >> "$HOME/.ssh/config"

Host ${host_alias}
    HostName ${ip}
    User ${remote_user}
SSH_EOF
        echo "==> Added ${host_alias} to ~/.ssh/config"
    else
        echo "==> ${host_alias} already exists in ~/.ssh/config"
    fi

    echo "==> Copying SSH key to ${host_alias} (you will be prompted for the remote password)..."
    ssh-copy-id "${host_alias}"

    echo "==> Provisioning ${host_alias} (you will be prompted for the remote sudo password)..."
    ssh -t "${host_alias}" '
        if command -v add-apt-repository >/dev/null; then
            sudo add-apt-repository -y universe || true
        fi
        sudo apt-get update &&
        sudo apt-get install -y xpra gtk3-nocsd xdg-utils mesa-utils eog playerctl x11-apps &&
        DESK=$(basename "$(ls /usr/share/applications/*eog*.desktop | head -n1)") &&
        xdg-mime default "$DESK" image/png image/jpeg image/webp image/gif image/bmp &&
        if [ -f /etc/X11/Xsession.d/20x11-common_process-args ]; then
            sudo sed -i "s/command -v/which/g" /etc/X11/Xsession.d/20x11-common_process-args
        fi
    '

    mkdir -p "$NEMO_ACTION_DIR"
    cat << NEMO_EOF > "${NEMO_ACTION_DIR}/${host_alias}.nemo_action"
[Nemo Action]
Name=${name}
Comment=Run on ${host_alias} (${ip})
Exec=${BIN_DIR}/hive run ${host_alias} %F
Selection=s
Extensions=any;
Quote=double
NEMO_EOF

    sync_worker_actions
    echo "==> Done. Drag '${name}' into your 'Run on Worker' submenu in Nemo's Action Layout Editor."
}
