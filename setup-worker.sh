#!/usr/bin/env bash
set -euo pipefail

echo "Installing SSH server, Xpra, and GUI dependencies..."
sudo apt update
sudo apt install -y openssh-server sshfs xpra gtk3-nocsd xdg-utils mesa-utils eog playerctl x11-apps

# Ensure SSH service is running
if command -v systemctl >/dev/null && systemctl is-system-running >/dev/null 2>&1; then
    sudo systemctl enable --now ssh
else
    sudo service ssh start
fi

# Allow SSH through UFW if active
if command -v ufw >/dev/null && sudo ufw status | grep -q "Status: active"; then
    sudo ufw allow ssh
fi

# Set eog as default image viewer
DESK=$(basename "$(ls /usr/share/applications/*eog*.desktop | head -n1)")
xdg-mime default "$DESK" image/png image/jpeg image/webp image/gif image/bmp

# Patch Ubuntu Xsession bug ("true" not found popup)
if [ -f /etc/X11/Xsession.d/20x11-common_process-args ]; then
    sudo sed -i 's/command -v/which/g' /etc/X11/Xsession.d/20x11-common_process-args
fi

IP=$(hostname -I | awk '{print $1}')
echo ""
echo "Worker setup complete."
echo "Run this on Linux Mint to register this worker:"
echo "  hive add-worker $(hostname) ${IP} ${USER}"
