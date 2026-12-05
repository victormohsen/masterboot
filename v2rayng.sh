#!/usr/bin/env bash
set -Eeuo pipefail

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    echo "ERROR: Run this script as root."
    exit 1
fi

BACKUP_MODE=0
OLD_SERVER=""
DOMAIN=""
SSL_URL=""

show_menu() {
    echo "======================================"
    echo "        Server Installation Script"
    echo "======================================"
    echo "1) Install on a new server"
    echo "2) Migrate from an old server, then install"
    echo
    read -r -p "Choose an option (1 or 2): " INSTALL_CHOICE
    case "$INSTALL_CHOICE" in
        1) BACKUP_MODE=0 ;;
        2)
            BACKUP_MODE=1
            read -r -p "Enter old server IP/hostname: " OLD_SERVER
            if [[ ! "$OLD_SERVER" =~ ^[A-Za-z0-9.-]+$ ]]; then
                echo "ERROR: Invalid server IP/hostname."
                exit 1
            fi
            ;;
        *) echo "ERROR: Invalid selection."; exit 1 ;;
    esac
}

transfer_from_old_server() {
    local stage db_dir cert_dir cert_pub key_pub
    stage="$(mktemp -d /tmp/vray-migration.XXXXXX)"
    trap 'rm -rf "$stage"' RETURN
    mkdir -p "$stage/certs" /root/x-ui/db

    echo
    echo "===== Transfer database and SSL files from old server ====="
    echo "Copying x-ui.db..."
    scp -o StrictHostKeyChecking=accept-new "root@${OLD_SERVER}:/root/x-ui/db/x-ui.db" "$stage/x-ui.db"
    test -s "$stage/x-ui.db" || { echo "ERROR: Database file is missing or empty."; return 1; }

    echo "Copying fullchain.pem..."
    scp -o StrictHostKeyChecking=accept-new "root@${OLD_SERVER}:/etc/letsencrypt/live/masterboot.net/fullchain.pem" "$stage/certs/fullchain.pem"
    echo "Copying privkey.pem..."
    scp -o StrictHostKeyChecking=accept-new "root@${OLD_SERVER}:/etc/letsencrypt/live/masterboot.net/privkey.pem" "$stage/certs/privkey.pem"

    test -s "$stage/certs/fullchain.pem" || { echo "ERROR: fullchain.pem is missing or empty."; return 1; }
    test -s "$stage/certs/privkey.pem" || { echo "ERROR: privkey.pem is missing or empty."; return 1; }

    echo "Validating transferred SSL certificate and private key..."
    openssl x509 -in "$stage/certs/fullchain.pem" -noout -checkend 0 >/dev/null
    openssl pkey -in "$stage/certs/privkey.pem" -noout >/dev/null
    cert_pub="$(openssl x509 -in "$stage/certs/fullchain.pem" -pubkey -noout | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
    key_pub="$(openssl pkey -in "$stage/certs/privkey.pem" -pubout -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
    [[ -n "$cert_pub" && "$cert_pub" == "$key_pub" ]] || {
        echo "ERROR: The SSL certificate and private key do not match."
        return 1
    }

    db_dir="/root/x-ui/db"
    cert_dir="/etc/letsencrypt/live/masterboot.net"
    mkdir -p "$db_dir" "$cert_dir"

    if [[ -e "$db_dir/x-ui.db" ]]; then
        cp -a "$db_dir/x-ui.db" "$db_dir/x-ui.db.bak.$(date +%Y%m%d%H%M%S)"
    fi
    install -o root -g root -m 600 "$stage/x-ui.db" "$db_dir/x-ui.db"
    install -o root -g root -m 644 "$stage/certs/fullchain.pem" "$cert_dir/fullchain.pem"
    install -o root -g root -m 600 "$stage/certs/privkey.pem" "$cert_dir/privkey.pem"

    echo "Database and SSL files transferred and validated successfully."
}

show_menu

echo
 echo "===== Update System ====="
apt update
DEBIAN_FRONTEND=noninteractive apt install -y certbot unzip curl ufw openssh-client openssl python3 util-linux

if [[ "$BACKUP_MODE" -eq 1 ]]; then
    transfer_from_old_server
fi

cat > /usr/local/sbin/update-gre.sh <<'EOF'
#!/bin/bash
set -euo pipefail

CONFIG="/etc/netplan/gre.yaml"
NEW_REMOTE="${1:-}"

if [[ ! "$NEW_REMOTE" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    echo "ERROR: Invalid IPv4"
    exit 1
fi

python3 -c 'import ipaddress,sys; ipaddress.IPv4Address(sys.argv[1])' "$NEW_REMOTE" || exit 1

if [[ ! -f "$CONFIG" ]]; then
    echo "ERROR: Config not found"
    exit 1
fi

if [[ $(grep -Ec '^[[:space:]]*remote:' "$CONFIG") -ne 1 ]]; then
    echo "ERROR: Invalid remote entry count"
    exit 1
fi

OLD_REMOTE=$(awk '/^[[:space:]]*remote:/ {print $2}' "$CONFIG")

if [[ "$OLD_REMOTE" == "$NEW_REMOTE" ]]; then
    echo "INFO: Already configured: $NEW_REMOTE"
    exit 0
fi

BACKUP="${CONFIG}.bak.$(date +%Y%m%d-%H%M%S)"
cp -a "$CONFIG" "$BACKUP"

TEMP=$(mktemp /etc/netplan/gre.yaml.XXXXXX)
trap 'rm -f "$TEMP"' EXIT

sed -E "s/^([[:space:]]*remote:[[:space:]]*).*/\1${NEW_REMOTE}/" "$CONFIG" > "$TEMP"
chmod 600 "$TEMP"
chown root:root "$TEMP"
mv "$TEMP" "$CONFIG"

if ! netplan generate; then
    cp -a "$BACKUP" "$CONFIG"
    netplan generate
    echo "ERROR: Validation failed; backup restored"
    exit 1
fi

if ! netplan apply; then
    cp -a "$BACKUP" "$CONFIG"
    netplan generate
    netplan apply
    echo "ERROR: Apply failed; backup restored"
    exit 1
fi

echo "SUCCESS: GRE remote updated"
EOF

chmod 700 /usr/local/sbin/update-gre.sh


echo
echo "===== Install and Configure SNMP ====="
apt-get install -y snmpd snmp
if [[ -f /etc/snmp/snmpd.conf ]]; then
    cp -a /etc/snmp/snmpd.conf "/etc/snmp/snmpd.conf.bak.$(date +%Y%m%d%H%M%S)"
fi
cat > /etc/snmp/snmpd.conf <<'SNMPEOF'
rocommunity fan@solar
syslocation "Your Location"
syscontact victor.mohsen@gmail.com
SNMPEOF
systemctl enable snmpd
systemctl restart snmpd
ufw allow 161/udp
ufw reload
echo "SNMP configured successfully."

echo
echo "===== Install Docker ====="
curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
bash /tmp/get-docker.sh
rm -f /tmp/get-docker.sh

echo
echo "===== Configure GRE Tunnel ====="
LOCAL_IP="$(ip -4 route get 8.8.8.8 | awk '{print $7; exit}')"
if [[ -z "$LOCAL_IP" ]]; then
    echo "ERROR: Could not detect local IPv4 address."
    exit 1
fi
echo "Detected Local IP: $LOCAL_IP"
read -r -p "Enter Iran Public IP (Remote): " REMOTE_IP
if [[ ! "$REMOTE_IP" =~ ^[A-Za-z0-9.-]+$ ]]; then
    echo "ERROR: Invalid remote IP/hostname."
    exit 1
fi

mkdir -p /etc/netplan
cat > /etc/netplan/gre.yaml <<EOF2
network:
  version: 2
  renderer: networkd
  ethernets:
    eth0:
      dhcp4: true
  tunnels:
    gre1:
      mode: gre
      local: $LOCAL_IP
      remote: $REMOTE_IP
      addresses:
        - 10.10.30.2/30
      mtu: 1400
EOF2

echo "Applying netplan..."
netplan generate
netplan apply

if [[ "$BACKUP_MODE" -eq 0 ]]; then
    echo
echo "===== SSL Certificate Selection ====="
    echo "1) Masterboot"
    read -r -p "Enter your choice (1): " DOMAIN_CHOICE
    case "$DOMAIN_CHOICE" in
        1)
            DOMAIN="Masterboot"
            SSL_URL="https://s3.ir-thr-at1.arvanstorage.ir/masterboot/letsencrypt.zip"
            ;;
        *)
            echo "WARNING: Invalid selection; skipping SSL certificate installation."
            DOMAIN=""
            SSL_URL=""
            ;;
    esac

    if [[ -n "$SSL_URL" ]]; then
        echo "Downloading SSL certificate archive..."
        SSL_FILE="/tmp/letsencrypt.zip"
        if curl -fL --connect-timeout 15 --max-time 60 "$SSL_URL" -o "$SSL_FILE"; then
            if unzip -t "$SSL_FILE" >/dev/null && unzip -Z1 "$SSL_FILE" | grep -q '^letsencrypt/'; then
                rm -rf /tmp/letsencrypt
                if unzip -o "$SSL_FILE" -d /tmp; then
                    if [[ -d /tmp/letsencrypt ]]; then
                        rm -rf /etc/letsencrypt
                        mv /tmp/letsencrypt /etc/letsencrypt
                        chmod -R 755 /etc/letsencrypt
                        echo "SSL certificates restored successfully."
                    else
                        echo "WARNING: letsencrypt directory not found in ZIP; skipping SSL installation."
                        DOMAIN=""
                    fi
                else
                    echo "WARNING: Failed to extract SSL certificate archive; skipping SSL installation."
                    DOMAIN=""
                fi
            else
                echo "WARNING: ZIP archive failed validation; skipping SSL installation."
                DOMAIN=""
            fi
        else
            echo "WARNING: Failed to download SSL certificate archive; skipping SSL installation."
            DOMAIN=""
        fi
        rm -f "$SSL_FILE"
    fi
else
    DOMAIN="Masterboot (transferred)"
    echo
    echo "Skipping SSL ZIP download because certificates were transferred from the old server."
fi

echo
echo "===== Install 3X-UI ====="
mkdir -p /root/x-ui/db
cd /root/x-ui
cat > docker-compose.yml <<'COMPOSEEOF'
version: '3.9'
services:
  xui:
    image: ghcr.io/mhsanaei/3x-ui:v2.8.8
    container_name: x-ui
    volumes:
      - /root/x-ui/db/:/etc/x-ui/
      - /etc/letsencrypt/:/etc/letsencrypt/
    restart: unless-stopped
    network_mode: host
COMPOSEEOF

echo "Starting 3X-UI..."
if command -v docker-compose >/dev/null 2>&1; then
    docker-compose up -d
else
    docker compose up -d
fi
echo "======================================"
echo "public-key"
echo "======================================"
mkdir -p /root/.ssh
chmod 700 /root/.ssh

cat >> /root/.ssh/authorized_keys <<'EOF'
ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCij7LN3YPUy+d6cYwR0RP3tJes4sMCz+zoVPkoRahQmIVV6i2bSQSjGfSZPx6ps0qA3pf7MZMSO3tdXiJwOTXcwtkK9bSSn68jS3obLfHgeLxVEZYhiD33KnhF+qOETiH6FUzZm3U8fr4DO9LvjECcFuQBToz6jj7WvK6g7XHxcRwxHoIB9wBFCb+C9uaD4WvuORIZEwLuMAraGP/vUuXOTBZAT/pRaw0uKOr42bnDJwbkOkq9Img9Gxr9HzuUq5j37mXsreyUC9sYbLotVXG33KcyivvGqvZy0lbUWBHILzvu1rTjvVM42s1YRFuSCNsScZeGTOtFC/02y0Dz4zoB12HD4BYbpLRkpX0jVlgMtTUQWlFtZX61qMDWtHE+/SNeGSOGFgTc5hIdS9tvFZFJDj3XHjAWsbsiGKL8MwnR0tzuuFEE9fTPfYw0+G+ivW5IYJ5t3TADpxo+uJVTSptucM+wgRhYoztEW/6VFLR1dRM/EmWNb3cboDf6/1ibp/5KgI4cMWsDDzX4zt0os5p5vyh5uIe4hOoFP7z/xWJvWVfZVrqT9bTPlpAKIEoehhMx2JN0Z2n0KMqXZbioeoCv7eThW3QAHCjgh6TV7jLBraccnyRyMWgxwqia7LcdN6sj8/flip0oRYklMcw9hqOvWrVm9qsuLEJ6FHhgsMHPBw== serverkey
EOF
chmod 600 /root/.ssh/authorized_keys
echo "======================================"
echo "update-gre-remote"
echo "======================================"

cat > /usr/local/sbin/update-gre-remote <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

NETPLAN_FILE="/etc/netplan/gre.yaml"
LOCK_FILE="/run/update-gre-remote.lock"

log() {
    printf 'GRE-SYNC: %s\n' "$*"
}

# The latest MikroTik script calls this program without an IP argument.
# OpenSSH provides the actual SSH peer as:
# SSH_CONNECTION="CLIENT_IP CLIENT_PORT SERVER_IP SERVER_PORT"
if [[ $# -ne 0 ]]; then
    log "ERROR: This updater accepts no arguments; the SSH source IP is detected automatically."
    exit 2
fi

SSH_PEER_IP=""

if [[ -n "${SSH_CONNECTION:-}" ]]; then
    read -r SSH_PEER_IP _SSH_CLIENT_PORT _SSH_SERVER_IP _SSH_SERVER_PORT <<< "$SSH_CONNECTION"
elif [[ -n "${SSH_CLIENT:-}" ]]; then
    # Fallback for SSH environments that export SSH_CLIENT instead.
    read -r SSH_PEER_IP _SSH_CLIENT_PORT _SSH_CLIENT_REST <<< "$SSH_CLIENT"
else
    log "ERROR: SSH_CONNECTION and SSH_CLIENT are missing; cannot detect MikroTik source IP."
    exit 1
fi

if [[ -z "$SSH_PEER_IP" ]]; then
    log "ERROR: SSH source IP is empty."
    exit 1
fi

# Strict IPv4 validation.
if ! python3 - "$SSH_PEER_IP" <<'PYVALID'
import ipaddress
import sys

try:
    ipaddress.IPv4Address(sys.argv[1])
except (ValueError, IndexError):
    print("GRE-SYNC: ERROR: SSH peer is not a valid IPv4 address.", file=sys.stderr)
    raise SystemExit(1)
PYVALID
then
    log "ERROR: Invalid SSH peer IPv4 address: $SSH_PEER_IP"
    exit 1
fi

MIKROTIK_PUBLIC_IP="$SSH_PEER_IP"

if ! command -v flock >/dev/null 2>&1; then
    log "ERROR: flock is unavailable."
    exit 1
fi

if ! command -v netplan >/dev/null 2>&1; then
    log "ERROR: netplan is unavailable."
    exit 1
fi

if [[ ! -f "$NETPLAN_FILE" ]]; then
    log "ERROR: Netplan file not found: $NETPLAN_FILE"
    exit 1
fi

# Prevent concurrent executions. A busy lock returns a non-zero status so
# MikroTik can detect that this run did not complete.
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "ERROR: Another GRE update is already running; retry on the next scheduler cycle."
    exit 75
fi

# Exactly one active GRE remote entry must exist in this Netplan file.
REMOTE_COUNT="$(grep -Ec '^[[:space:]]*remote:[[:space:]]*[^#[:space:]]+' "$NETPLAN_FILE" || true)"
if [[ "$REMOTE_COUNT" -ne 1 ]]; then
    log "ERROR: Expected exactly one active GRE remote entry; found $REMOTE_COUNT."
    exit 1
fi

CURRENT_REMOTE="$(awk '/^[[:space:]]*remote:[[:space:]]*/ {print $2; exit}' "$NETPLAN_FILE")"

if [[ "$CURRENT_REMOTE" == "$MIKROTIK_PUBLIC_IP" ]]; then
    log "GRE remote address is already $MIKROTIK_PUBLIC_IP"
    exit 0
fi

# Create a timestamped backup before changing Netplan.
BACKUP_FILE="${NETPLAN_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
if ! cp -a "$NETPLAN_FILE" "$BACKUP_FILE"; then
    log "ERROR: Could not create Netplan backup."
    exit 1
fi

TMP_FILE="$(mktemp "${NETPLAN_FILE}.tmp.XXXXXX")"
cleanup() {
    rm -f "$TMP_FILE"
}
trap cleanup EXIT

# Change only the remote: value; keep local, addresses, MTU and other
# Netplan settings unchanged.
if ! sed -E \
    "s/^([[:space:]]*remote:[[:space:]]*).*/\\1${MIKROTIK_PUBLIC_IP}/" \
    "$NETPLAN_FILE" > "$TMP_FILE"; then
    log "ERROR: Failed to prepare the updated Netplan file."
    exit 1
fi

UPDATED_COUNT="$(grep -Ec "^[[:space:]]*remote:[[:space:]]*${MIKROTIK_PUBLIC_IP}[[:space:]]*$" "$TMP_FILE" || true)"
if [[ "$UPDATED_COUNT" -ne 1 ]]; then
    log "ERROR: Could not safely replace the GRE remote entry; original file was not changed."
    exit 1
fi

# Preserve original ownership and permissions, then atomically replace file.
chown --reference="$NETPLAN_FILE" "$TMP_FILE"
chmod --reference="$NETPLAN_FILE" "$TMP_FILE"

if ! mv -f "$TMP_FILE" "$NETPLAN_FILE"; then
    log "ERROR: Could not install the updated Netplan file."
    exit 1
fi

if ! netplan generate; then
    cp -a "$BACKUP_FILE" "$NETPLAN_FILE"
    netplan generate || true
    log "ERROR: Netplan validation failed; original configuration restored."
    exit 1
fi

if ! netplan apply; then
    cp -a "$BACKUP_FILE" "$NETPLAN_FILE"
    netplan generate || true
    netplan apply || true
    log "ERROR: Netplan apply failed; original configuration restored."
    exit 1
fi

log "Updated GRE remote address from SSH peer $MIKROTIK_PUBLIC_IP"
log "Backup saved as $BACKUP_FILE"
exit 0
EOF

chmod 700 /usr/local/sbin/update-gre-remote


echo "======================================"
echo "Installation completed successfully!"
echo "======================================"
echo "GRE Local IP : $LOCAL_IP"
echo "GRE Remote IP: $REMOTE_IP"
echo "Tunnel IP    : 10.10.30.2/30"
echo "SSL Domain   : ${DOMAIN:-Not installed}"
echo "SNMP         : Configured"
echo "3X-UI        : Started"
echo "======================================"
echo
echo "Installation completed."
read -r -p "Reboot in 10 seconds? Type YES to confirm: " REBOOT_CONFIRM
if [[ "$REBOOT_CONFIRM" == "YES" ]]; then
    sleep 10
    reboot
else
    echo "Reboot skipped."
fi
