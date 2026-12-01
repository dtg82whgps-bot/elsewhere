#!/bin/bash
# Sets up the Elsewhere proxy on a fresh Ubuntu server (DigitalOcean Droplet, etc.).
# Run as root with the password in the PASSWORD environment variable:
#   PASSWORD='your-password' bash vps-setup.sh
# It installs Node.js and Caddy, gets the code from GitHub, saves only a hash of the
# password, serves everything over HTTPS at https://<your-ip-with-dashes>.sslip.io,
# and turns on a firewall. Progress is written to /var/log/elsewhere-setup.log.
set -euo pipefail
exec >>/var/log/elsewhere-setup.log 2>&1
echo "=== Elsewhere setup started $(date) ==="

REPO="https://github.com/dtg82whgps-bot/elsewhere.git"
BRANCH="claude/quirky-volta-mcdhz7"
APP_DIR="/opt/elsewhere"
export DEBIAN_FRONTEND=noninteractive

if [ "${#PASSWORD}" -lt 8 ]; then
  echo "ERROR: PASSWORD must be at least 8 characters. Nothing was installed."
  exit 1
fi

# ---------- packages ----------
apt-get update -y
apt-get install -y git curl ufw ca-certificates gnupg

# Node.js 18 or newer (Ubuntu 24.04 ships 18; older Ubuntu gets Node 22 from NodeSource)
apt-get install -y nodejs npm || true
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 18 ]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi

# Caddy (handles HTTPS certificates automatically)
if ! apt-get install -y caddy; then
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -y
  apt-get install -y caddy
fi

# ---------- app ----------
id elsewhere >/dev/null 2>&1 || useradd --system --home "$APP_DIR" --shell /usr/sbin/nologin elsewhere
rm -rf "$APP_DIR"
git clone --depth 1 --branch "$BRANCH" "$REPO" "$APP_DIR"
cd "$APP_DIR/proxy"
npm ci --omit=dev

# Save only a salted scrypt hash of the password.
PASSWORD="$PASSWORD" node -e '
  const c = require("crypto"); const salt = c.randomBytes(16).toString("hex");
  process.stdout.write(JSON.stringify({ salt, hash: c.scryptSync(process.env.PASSWORD, salt, 64).toString("hex") }) + "\n");
' > password.json
chown -R elsewhere:elsewhere "$APP_DIR"
chmod 600 password.json

cat > /etc/systemd/system/elsewhere.service <<'EOF'
[Unit]
Description=Elsewhere personal proxy
After=network.target

[Service]
User=elsewhere
WorkingDirectory=/opt/elsewhere/proxy
Environment=PORT=8080
Environment=HOST=127.0.0.1
ExecStart=/usr/bin/env node server.js
Restart=always
RestartSec=3
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF

# ---------- HTTPS address ----------
IP="${PUBLIC_IP:-$(curl -fsS --max-time 5 http://169.254.169.254/metadata/v1/interfaces/public/0/ipv4/address || curl -fsS --max-time 10 https://api.ipify.org)}"
DOMAIN="${IP//./-}.sslip.io"
cat > /etc/caddy/Caddyfile <<EOF
$DOMAIN {
	encode gzip
	reverse_proxy 127.0.0.1:8080
}
EOF

# ---------- helper commands (run these in the Droplet Console) ----------
cat > /usr/local/bin/elsewhere-password <<'EOF'
#!/bin/bash
# Change the Elsewhere password.
set -e
cd /opt/elsewhere/proxy
sudo -u elsewhere node set-password.js
systemctl restart elsewhere
echo "Done. Log in again with your new password."
EOF
cat > /usr/local/bin/elsewhere-update <<'EOF'
#!/bin/bash
# Get the newest version of Elsewhere from GitHub.
set -e
cd /opt/elsewhere
sudo -u elsewhere git pull --ff-only
cd proxy && sudo -u elsewhere npm ci --omit=dev
systemctl restart elsewhere
echo "Updated."
EOF
chmod 755 /usr/local/bin/elsewhere-password /usr/local/bin/elsewhere-update

# ---------- firewall: only SSH and web ----------
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

systemctl daemon-reload
systemctl enable --now elsewhere
systemctl enable caddy
systemctl restart caddy

echo "https://$DOMAIN" > /root/elsewhere-url.txt
echo "=== Elsewhere is ready: https://$DOMAIN ==="
