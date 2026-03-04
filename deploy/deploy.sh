#!/bin/bash
# ============================================================
# Deploy ID Buzz Control to a VPS
#
# Prerequisites:
#   - A VPS with Debian 12 and SSH access
#   - A domain name pointed at the VPS IP (optional but recommended)
#
# Usage:
#   ./deploy.sh user@your-server-ip
# ============================================================

set -e

if [ -z "$1" ]; then
    echo "Usage: ./deploy.sh user@server-ip [domain]"
    echo ""
    echo "Examples:"
    echo "  ./deploy.sh root@49.12.34.56"
    echo "  ./deploy.sh root@49.12.34.56 ha.mydomain.com"
    exit 1
fi

SERVER="$1"
DOMAIN="${2:-}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOCAL_TEST="$SCRIPT_DIR/../local-test"
REMOTE_DIR="/opt/id-buzz-control"

echo "========================================"
echo " Deploying ID Buzz Control"
echo " Server: $SERVER"
echo "========================================"
echo ""

# --- Step 1: Install Docker on server ---
echo "Step 1: Installing Docker on server..."
ssh "$SERVER" << 'INSTALL_DOCKER'
if ! command -v docker &> /dev/null; then
    apt-get update
    apt-get install -y ca-certificates curl gnupg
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

# --- Step 2: Create remote directory ---
echo ""
echo "Step 2: Creating directory structure..."
ssh "$SERVER" "mkdir -p $REMOTE_DIR/{ha-config,mosquitto/{config,data,log},cc-config}"

# --- Step 3: Copy configs ---
echo ""
echo "Step 3: Copying configuration files..."

# Copy docker-compose and Caddy
scp "$SCRIPT_DIR/docker-compose.yml" "$SERVER:$REMOTE_DIR/"
scp "$SCRIPT_DIR/Caddyfile" "$SERVER:$REMOTE_DIR/"
scp "$SCRIPT_DIR/mosquitto/config/mosquitto.conf" "$SERVER:$REMOTE_DIR/mosquitto/config/"

# Copy HA configs from local-test (these have your VIN baked in)
scp "$LOCAL_TEST/ha-config/configuration.yaml" "$SERVER:$REMOTE_DIR/ha-config/"
scp "$LOCAL_TEST/ha-config/automations.yaml" "$SERVER:$REMOTE_DIR/ha-config/"
scp "$LOCAL_TEST/ha-config/scripts.yaml" "$SERVER:$REMOTE_DIR/ha-config/"
scp "$LOCAL_TEST/ha-config/lovelace-dashboard.yaml" "$SERVER:$REMOTE_DIR/ha-config/"

# Copy CarConnectivity config (has your credentials)
scp "$LOCAL_TEST/cc-config/carconnectivity.json" "$SERVER:$REMOTE_DIR/cc-config/"

# --- Step 4: Configure domain if provided ---
if [ -n "$DOMAIN" ]; then
    echo ""
    echo "Step 4: Configuring domain: $DOMAIN"
    ssh "$SERVER" "cat > $REMOTE_DIR/Caddyfile << EOF
$DOMAIN {
    reverse_proxy homeassistant:8123
}
EOF"
    echo "  Caddy will auto-provision Let's Encrypt HTTPS for $DOMAIN"
else
    echo ""
    echo "Step 4: No domain provided, using self-signed cert on IP"
fi

# --- Step 5: Open firewall ---
echo ""
echo "Step 5: Configuring firewall..."
ssh "$SERVER" << 'FIREWALL'
if command -v ufw &> /dev/null; then
    ufw allow 80/tcp
    ufw allow 443/tcp
    echo "UFW rules added."
fi
FIREWALL

# --- Step 6: Start services ---
echo ""
echo "Step 6: Starting services..."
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
    echo "  URL: https://$SERVER_IP"
fi
echo ""
echo "  1. Open the URL in your browser"
echo "  2. Create your Home Assistant account"
echo "  3. Add MQTT integration (broker: mosquitto, port: 1883)"
echo "  4. Install HA Companion on iPhone:"
echo "     App Store → 'Home Assistant'"
if [ -n "$DOMAIN" ]; then
    echo "     Connect to: https://$DOMAIN"
else
    echo "     Connect to: https://$SERVER_IP"
fi
echo ""
echo "  Monitor: ssh $SERVER 'cd $REMOTE_DIR && docker compose logs -f'"
echo ""
