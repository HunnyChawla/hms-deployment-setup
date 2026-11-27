#!/usr/bin/env bash
# ==============================================================================
# HMS Multi-Environment Oracle Cloud VM Initialization Script
# ==============================================================================
# Run this once on the Oracle Cloud Linux VM as user 'ubuntu' (with sudo access).
# It prepares:
# 1. Host firewall rules (ports 80, 443, 22)
# 2. Docker daemon log-rotation defaults
# 3. Shared Docker network (hms-ingress-network) and environment networks
# 4. Directory structures for Develop, Sandbox, Production, and Ingress
# 5. Starts the central Caddy Ingress reverse proxy
# ==============================================================================

set -euo pipefail

echo "=========================================================="
echo "Starting HMS Multi-Environment Server Initialization..."
echo "=========================================================="

# 1. Open host firewall rules (Ubuntu / Oracle Linux)
echo "[1/5] Configuring host firewall..."
if command -v iptables &> /dev/null; then
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT 2>/dev/null || sudo iptables -I INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || true
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT 2>/dev/null || sudo iptables -I INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || true
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 22 -j ACCEPT 2>/dev/null || true
fi
if command -v netfilter-persistent &> /dev/null; then
    sudo netfilter-persistent save 2>/dev/null || true
fi
if command -v ufw &> /dev/null; then
    sudo ufw allow 22/tcp 2>/dev/null || true
    sudo ufw allow 80/tcp 2>/dev/null || true
    sudo ufw allow 443/tcp 2>/dev/null || true
fi
if command -v firewall-cmd &> /dev/null; then
    sudo firewall-cmd --permanent --add-port=80/tcp 2>/dev/null || true
    sudo firewall-cmd --permanent --add-port=443/tcp 2>/dev/null || true
    sudo firewall-cmd --reload 2>/dev/null || true
fi

# 2. Docker log rotation in /etc/docker/daemon.json
echo "[2/5] Configuring Docker daemon log rotation..."
DESIRED_DAEMON_JSON='{"log-driver":"json-file","log-opts":{"max-size":"10m","max-file":"3"}}'
if ! echo "$DESIRED_DAEMON_JSON" | sudo cmp -s - /etc/docker/daemon.json 2>/dev/null; then
    sudo mkdir -p /etc/docker
    echo "$DESIRED_DAEMON_JSON" | sudo tee /etc/docker/daemon.json > /dev/null
    sudo systemctl restart docker || true
fi

# 3. Create Docker Networks
echo "[3/5] Creating isolated and ingress Docker networks..."
sudo docker network create hms-ingress-network 2>/dev/null || true
sudo docker network create hms-dev-network 2>/dev/null || true
sudo docker network create hms-sbx-network 2>/dev/null || true
sudo docker network create hms-prod-network 2>/dev/null || true

# 4. Prepare deployment directories
echo "[4/5] Creating environment directory structures..."
USER_NAME="$(whoami)"
BASE_DEPLOY_DIR="/home/$USER_NAME/hms-deploy"

mkdir -p "$BASE_DEPLOY_DIR/ingress"
mkdir -p "$BASE_DEPLOY_DIR/develop/data/uploads" "$BASE_DEPLOY_DIR/develop/data/logs" "$BASE_DEPLOY_DIR/develop/bridge"
mkdir -p "$BASE_DEPLOY_DIR/sbx/data/uploads" "$BASE_DEPLOY_DIR/sbx/data/logs" "$BASE_DEPLOY_DIR/sbx/bridge"
mkdir -p "$BASE_DEPLOY_DIR/prod/data/uploads" "$BASE_DEPLOY_DIR/prod/data/logs" "$BASE_DEPLOY_DIR/prod/bridge"

echo "Directory hierarchy created at $BASE_DEPLOY_DIR"

# 5. Start / Reload Ingress Proxy
echo "[5/5] Checking Ingress Caddy..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INGRESS_DIR="$(cd "$SCRIPT_DIR/../ingress" && pwd)"

if [ -f "$INGRESS_DIR/Caddyfile" ] && [ -f "$INGRESS_DIR/docker-compose.yml" ]; then
    cp "$INGRESS_DIR/Caddyfile" "$BASE_DEPLOY_DIR/ingress/Caddyfile"
    cp "$INGRESS_DIR/docker-compose.yml" "$BASE_DEPLOY_DIR/ingress/docker-compose.yml"
    cd "$BASE_DEPLOY_DIR/ingress"
    if docker compose version &> /dev/null; then
        sudo docker compose up -d
    elif command -v docker-compose &> /dev/null; then
        sudo docker-compose up -d
    fi
    echo "hms-caddy-ingress started successfully."
else
    echo "Note: Copy Caddyfile and docker-compose.yml to $BASE_DEPLOY_DIR/ingress and run 'docker compose up -d'."
fi

echo "=========================================================="
echo "Initialization complete! Server is ready for GitHub Deployments."
echo "=========================================================="
