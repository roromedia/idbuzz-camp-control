#!/bin/bash
# ============================================================
# Deploy ID Buzz Camp Control to a VPS
#
# Prerequisites:
#   - A VPS with Debian 12+ and SSH access (e.g., Hetzner CX22)
#   - A domain name pointed at the VPS IP (optional)
#
# Usage:
#   ./deploy.sh user@your-server-ip [domain]
# ============================================================

set -e

if [ -z "$1" ]; then
    echo "Usage: ./deploy.sh user@server-ip [domain]"
    echo ""
    echo "Examples:"
    echo "  ./deploy.sh root@49.12.34.56"
    echo "  ./deploy.sh root@49.12.34.56 buzz.mydomain.com"
    exit 1
fi

SERVER="$1"
DOMAIN="${2:-}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REMOTE_DIR="/opt/id-buzz-control"

echo "========================================"
echo " Deploying ID Buzz Camp Control"
echo " Server: $SERVER"
echo "========================================"
echo ""

# --- Step 1: Install Docker on server ---
echo "Step 1: Installing Docker on server..."
ssh "$SERVER" << 'INSTALL_DOCKER'
if ! command -v docker &> /dev/null; then
    apt-get update
    apt-get install -y ca-certificates curl gnupg git
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
    echo "Docker installed."
else
    echo "Docker already installed."
fi
INSTALL_DOCKER

# --- Step 2: Clone or update repo ---
echo ""
echo "Step 2: Setting up repository..."
ssh "$SERVER" << REPO
if [ -d "$REMOTE_DIR/.git" ]; then
    cd $REMOTE_DIR && git pull
    echo "Repository updated."
else
    git clone https://github.com/YOUR_USERNAME/idbuzz-camp-control.git $REMOTE_DIR
    echo "Repository cloned."
fi
REPO

# --- Step 3: Create directories and credentials ---
echo ""
echo "Step 3: Creating data directories..."
ssh "$SERVER" "mkdir -p $REMOTE_DIR/mosquitto/{data,log}"

echo ""
echo "Step 3b: Checking CarConnectivity config..."
ssh "$SERVER" << 'CHECK_CONFIG'
REMOTE_DIR="/opt/id-buzz-control"
if [ ! -f "$REMOTE_DIR/cc-config/carconnectivity.json" ]; then
    cp "$REMOTE_DIR/cc-config/carconnectivity.json.example" "$REMOTE_DIR/cc-config/carconnectivity.json"
    echo ""
    echo "!! IMPORTANT: Edit $REMOTE_DIR/cc-config/carconnectivity.json"
    echo "   with your VW credentials before starting!"
    echo ""
fi
CHECK_CONFIG

# --- Step 4: Use the right docker-compose ---
echo ""
echo "Step 4: Setting up docker-compose..."
ssh "$SERVER" "cp $REMOTE_DIR/deploy/docker-compose.yml $REMOTE_DIR/docker-compose.yml"

# --- Step 5: Configure domain if provided ---
if [ -n "$DOMAIN" ]; then
    echo ""
    echo "Step 5: Configuring domain: $DOMAIN"
    ssh "$SERVER" "cat > $REMOTE_DIR/Caddyfile << EOF
$DOMAIN {
    reverse_proxy homeassistant:8123
}
EOF"
    echo "  Caddy will auto-provision Let's Encrypt HTTPS for $DOMAIN"
fi

# --- Step 6: Open firewall ---
echo ""
echo "Step 6: Configuring firewall..."
ssh "$SERVER" << 'FIREWALL'
if command -v ufw &> /dev/null; then
    ufw allow 8123/tcp
    echo "UFW rule added for port 8123."
fi
FIREWALL

# --- Step 7: Start services ---
echo ""
echo "Step 7: Starting services..."
ssh "$SERVER" "cd $REMOTE_DIR && docker compose up -d"

# --- Done ---
SERVER_IP=$(echo "$SERVER" | cut -d@ -f2)
echo ""
echo "========================================"
echo " Deployment Complete!"
echo "========================================"
echo ""
if [ -n "$DOMAIN" ]; then
    echo "  URL: https://$DOMAIN"
else
    echo "  URL: http://$SERVER_IP:8123"
fi
echo ""
echo "  Next steps:"
echo "  1. Edit cc-config/carconnectivity.json with your VW credentials"
echo "  2. Replace YOUR_VIN_HERE in ha-config/*.yaml with your VIN"
echo "  3. Open the URL and create your HA admin account"
echo "  4. Add MQTT integration (broker: mosquitto, port: 1883)"
echo "  5. Wait ~2 min for CarConnectivity to discover your vehicle"
echo "  6. Install HA Companion App on your phone"
echo ""
echo "  Monitor: ssh $SERVER 'cd $REMOTE_DIR && docker compose logs -f'"
echo ""
