#!/usr/bin/env bash
# Installs Ollama with AMD GPU (Vulkan) acceleration, bound to all interfaces.
# Vulkan is used instead of ROCm: it's the reliable path for consumer RDNA3
# cards like the RX 7600 (gfx1102), which ROCm does not officially support.
# Run as root: sudo bash install-ollama.sh
set -euo pipefail

OLLAMA_PORT="11434"
DROPIN_DIR="/etc/systemd/system/ollama.service.d"
DROPIN_FILE="$DROPIN_DIR/gaming-server.conf"

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

# ── 1. Install ────────────────────────────────────────────────────────────────
# ollama-vulkan provides the Vulkan GPU backend. It conflicts with the plain
# (CPU-only) ollama package. Under --noconfirm the conflict-removal prompt
# defaults to "No", which aborts the install, so remove the old package first.
if pacman -Qq ollama &>/dev/null && ! pacman -Qq ollama-vulkan &>/dev/null; then
    echo "==> Removing CPU-only 'ollama' (conflicts with ollama-vulkan)..."
    pacman -Rdd --noconfirm ollama
fi
echo "==> Installing ollama-vulkan..."
pacman -S --noconfirm ollama-vulkan

# ── 2. GPU group membership ───────────────────────────────────────────────────
# /dev/kfd and /dev/dri/renderD128 are both group 'render' on this system.
echo "==> Adding ollama user to render group (GPU access)..."
usermod -aG render ollama

# ── 3. Systemd drop-in ───────────────────────────────────────────────────────
# - OLLAMA_HOST=0.0.0.0: listen on all interfaces (LAN + Tailscale + loopback)
# - OLLAMA_VULKAN=1: enable the Vulkan GPU backend (AMD RDNA3 acceleration)
# - OLLAMA_KEEP_ALIVE=5m: keep model in VRAM for 5 min after last use;
#   ollama-game-watcher evicts immediately when a Steam game starts
echo "==> Writing systemd drop-in to $DROPIN_FILE..."
mkdir -p "$DROPIN_DIR"
cat > "$DROPIN_FILE" << EOF
[Service]
Environment="OLLAMA_HOST=0.0.0.0:${OLLAMA_PORT}"
Environment="OLLAMA_VULKAN=1"
Environment="OLLAMA_KEEP_ALIVE=5m"
EOF

# ── 4. Enable and (re)start ────────────────────────────────────────────────────
# Use restart, not "enable --now": if ollama is already running (e.g. a re-run
# or an in-place upgrade), --now won't restart it, so the new drop-in env
# (OLLAMA_VULKAN, OLLAMA_HOST) would silently not take effect.
echo "==> Enabling and restarting ollama.service..."
systemctl daemon-reload
systemctl enable ollama.service
systemctl restart ollama.service

echo ""
LAN_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{print $7; exit}')"
echo "Done. Ollama is listening on 0.0.0.0:${OLLAMA_PORT}"
echo "  LAN: http://${LAN_IP}:${OLLAMA_PORT}"
echo ""
echo "Point OpenWebUI's Ollama URL at whichever address reaches this machine."
