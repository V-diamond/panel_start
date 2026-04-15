#!/usr/bin/env bash
# Ubuntu 24.04 only
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo bash deploy_stealth_panel.sh"
  exit 1
fi

echo "=== Stealth Nginx + 3x-ui bootstrap ==="
read -rp "DOMAIN (example.com): " DOMAIN
read -rp "SUB_PANEL (panel.example.com): " SUB_PANEL
read -rp "EMAIL (Let's Encrypt): " EMAIL
read -rsp "Cloudflare API token (DNS Edit for zone): " CF_API_TOKEN
echo
read -rp "SSH port [22]: " SSH_PORT
SSH_PORT="${SSH_PORT:-22}"
read -rp "VPN ports (comma-separated, e.g. 8443,2053) [8443]: " VPN_PORTS
VPN_PORTS="${VPN_PORTS:-8443}"

if [[ -z "${DOMAIN}" || -z "${SUB_PANEL}" || -z "${EMAIL}" || -z "${CF_API_TOKEN}" ]]; then
  echo "DOMAIN/SUB_PANEL/EMAIL/Cloudflare token are required."
  exit 1
fi

PANEL_PORT="$(shuf -i 20000-45000 -n 1)"
PANEL_PATH="secret_$(openssl rand -hex 6)"
HEADER_SECRET="$(openssl rand -hex 16)"
BASIC_USER="paneladmin"
BASIC_PASS="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 20)"
XUI_USER="admin$(openssl rand -hex 2)"
XUI_PASS="$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 18)"
WWW_ROOT="/var/www/${DOMAIN}"
HTPASSWD_FILE="/etc/nginx/.panel_htpasswd"
CF_CREDS="/root/.secrets/certbot/cloudflare.ini"

echo "[1/9] Installing packages..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx curl ufw fail2ban certbot python3-certbot-dns-cloudflare apache2-utils sqlite3 jq ca-certificates

echo "[2/9] Installing 3x-ui..."
if ! command -v x-ui >/dev/null 2>&1; then
  bash <(curl -Ls https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh)
fi

echo "[3/9] Configuring 3x-ui panel (port + credentials)..."
if command -v x-ui >/dev/null 2>&1; then
  x-ui setting -username "${XUI_USER}" -password "${XUI_PASS}" -port "${PANEL_PORT}" >/dev/null 2>&1 || true
fi

for DB in /etc/x-ui/x-ui.db /usr/local/x-ui/x-ui.db; do
  if [[ -f "$DB" ]]; then
    sqlite3 "$DB" "UPDATE settings SET value='${PANEL_PORT}' WHERE key IN ('webPort','WebPort','panelPort');" || true
    sqlite3 "$DB" "UPDATE settings SET value='127.0.0.1' WHERE key IN ('webListen','listenIP','webIp','panelListenIP');" || true
  fi
done
systemctl enable x-ui >/dev/null 2>&1 || true
systemctl restart x-ui || true

echo "[4/9] Building legit-looking decoy site..."
mkdir -p "${WWW_ROOT}"
cat > "${WWW_ROOT}/index.html" <<'HTML'
<!doctype html><html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Northwind Journal</title>
<link rel="icon" href="/favicon.ico"><link rel="stylesheet" href="/style.css">
</head><body>
<header><h1>Northwind Journal</h1><p>Notes on infrastructure, product, and remote work.</p></header>
<main>
<article><h2>Building reliable systems in 2026</h2><p>Practical notes on observability, backups, and incident response.</p></article>
<article><h2>Static-first publishing workflow</h2><p>Why small teams benefit from plain HTML, low complexity, and predictable deployments.</p></article>
<article><h2>Keeping Linux hosts healthy</h2><p>Patch cadence, service hardening, and minimal exposed surface area.</p></article>
</main>
<footer><p>© 2026 Northwind Journal</p></footer>
</body></html>
HTML

cat > "${WWW_ROOT}/style.css" <<'CSS'
:root{--bg:#f6f7f9;--card:#fff;--txt:#1f2937;--muted:#6b7280;--line:#e5e7eb}
*{box-sizing:border-box}body{margin:0;font-family:Georgia,serif;background:var(--bg);color:var(--txt)}
header,main,footer{max-width:900px;margin:auto;padding:24px}
header h1{margin:0 0 8px;font-size:2rem}header p{margin:0;color:var(--muted)}
article{background:var(--card);border:1px solid var(--line);padding:18px;margin:14px 0;border-radius:12px}
h2{margin:0 0 8px;font-size:1.2rem}p{line-height:1.6}
footer{color:var(--muted);font-size:.95rem}
CSS

cat > "${WWW_ROOT}/robots.txt" <<'TXT'
User-agent: *
Allow: /
Sitemap: https://example.com/sitemap.xml
TXT

base64 -d > "${WWW_ROOT}/favicon.ico" <<'B64'
AAABAAEAEBAAAAAAIABoBAAAFgAAACgAAAAQAAAAIAAAAAEAGAAAAAAAAAMAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz
MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMw==
B64

echo "[5/9] Cloudflare real IP ranges..."
mkdir -p /etc/nginx/snippets
CFV4="$(curl -fsSL https://www.cloudflare.com/ips-v4)"
CFV6="$(curl -fsSL https://www.cloudflare.com/ips-v6)"

{
  echo "real_ip_header CF-Connecting-IP;"
  echo "real_ip_recursive on;"
  while read -r ip; do [[ -n "$ip" ]] && echo "set_real_ip_from $ip;"; done <<< "$CFV4"
  while read -r ip; do [[ -n "$ip" ]] && echo "set_real_ip_from $ip;"; done <<< "$CFV6"
} > /etc/nginx/snippets/cloudflare_realip.conf

{
  while read -r ip; do [[ -n "$ip" ]] && echo "allow $ip;"; done <<< "$CFV4"
  while read -r ip; do [[ -n "$ip" ]] && echo "allow $ip;"; done <<< "$CFV6"
  echo "deny all;"
} > /etc/nginx/snippets/cloudflare_allow_only.conf

echo "[6/9] Let's Encrypt via DNS-01..."
mkdir -p "$(dirname "$CF_CREDS")"
cat > "$CF_CREDS" <<EOF
dns_cloudflare_api_token = ${CF_API_TOKEN}
EOF
chmod 600 "$CF_CREDS"

certbot certonly \
  --dns-cloudflare \
  --dns-cloudflare-credentials "$CF_CREDS" \
  --agree-tos --non-interactive \
  -m "$EMAIL" \
  -d "$DOMAIN" -d "$SUB_PANEL"

echo "[7/9] Nginx config (decoy + hidden panel)..."
htpasswd -bc "$HTPASSWD_FILE" "$BASIC_USER" "$BASIC_PASS" >/dev/null

cat > /etc/nginx/snippets/ssl_hardening.conf <<'NG'
ssl_protocols TLSv1.2 TLSv1.3;
ssl_prefer_server_ciphers off;
ssl_session_timeout 1d;
ssl_session_cache shared:SSL:20m;
ssl_stapling on;
ssl_stapling_verify on;
resolver 1.1.1.1 1.0.0.1 8.8.8.8 2606:4700:4700::1111 valid=300s;
resolver_timeout 5s;
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
add_header X-Content-Type-Options nosniff always;
add_header X-Frame-Options SAMEORIGIN always;
add_header Referrer-Policy no-referrer-when-downgrade always;
NG

cat > /etc/nginx/sites-available/stealth.conf <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root ${WWW_ROOT};
    index index.html;
    location / { try_files \$uri \$uri/ /index.html; }
}

server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} www.${DOMAIN};
    return 301 https://${DOMAIN}\$request_uri;
}

server {
    listen 80;
    listen [::]:80;
    server_name ${SUB_PANEL};
    return 301 https://${SUB_PANEL}\$request_uri;
}

server {
    listen 443 ssl http2 default_server;
    listen [::]:443 ssl http2 default_server;
    server_name _;
    root ${WWW_ROOT};
    index index.html;
    ssl_certificate /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    include /etc/nginx/snippets/ssl_hardening.conf;
    location / { try_files \$uri \$uri/ /index.html; }
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN} www.${DOMAIN};
    root ${WWW_ROOT};
    index index.html;
    ssl_certificate /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    include /etc/nginx/snippets/ssl_hardening.conf;
    location / { try_files \$uri \$uri/ /index.html; }
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${SUB_PANEL};

    ssl_certificate /etc/letsencrypt/live/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${DOMAIN}/privkey.pem;
    include /etc/nginx/snippets/ssl_hardening.conf;
    include /etc/nginx/snippets/cloudflare_realip.conf;
    include /etc/nginx/snippets/cloudflare_allow_only.conf;

    access_log /var/log/nginx/panel_access.log;
    error_log  /var/log/nginx/panel_error.log warn;

    location = /${PANEL_PATH} { return 302 /${PANEL_PATH}/; }

    location ^~ /${PANEL_PATH}/ {
        auth_basic "Restricted";
        auth_basic_user_file ${HTPASSWD_FILE};

        if (\$http_x_proxy_secret != "${HEADER_SECRET}") { return 403; }

        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$realip_remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_pass http://127.0.0.1:${PANEL_PORT}/;
    }

    location / { return 404; }
}
EOF

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/stealth.conf /etc/nginx/sites-enabled/stealth.conf
nginx -t
systemctl restart nginx

echo "[8/9] UFW + firewall..."
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow "${SSH_PORT}/tcp"
ufw allow 80/tcp
ufw allow 443/tcp
IFS=',' read -ra EXTRA <<< "$VPN_PORTS"
for p in "${EXTRA[@]}"; do
  p="$(echo "$p" | xargs)"
  [[ -n "$p" ]] && ufw allow "${p}/tcp"
  [[ -n "$p" ]] && ufw allow "${p}/udp"
done
ufw deny "${PANEL_PORT}/tcp" || true
ufw --force enable

echo "[9/9] Fail2ban + cert renew hook..."
cat > /etc/fail2ban/jail.d/custom.local <<'F2B'
[sshd]
enabled = true
port = ssh
maxretry = 5
findtime = 10m
bantime = 1h

[nginx-http-auth]
enabled = true
port = http,https
logpath = /var/log/nginx/*access.log
maxretry = 6
findtime = 10m
bantime = 2h
F2B

systemctl enable fail2ban
systemctl restart fail2ban

mkdir -p /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh <<'HOOK'
#!/usr/bin/env bash
systemctl reload nginx
HOOK
chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
systemctl enable certbot.timer >/dev/null 2>&1 || true
systemctl restart certbot.timer >/dev/null 2>&1 || true

cat <<OUT

==================== DONE ====================
Decoy site:
  https://${DOMAIN}

Hidden panel (Cloudflare only):
  https://${SUB_PANEL}/${PANEL_PATH}/

Required header:
  X-Proxy-Secret: ${HEADER_SECRET}

Basic auth:
  user: ${BASIC_USER}
  pass: ${BASIC_PASS}

3x-ui panel creds:
  user: ${XUI_USER}
  pass: ${XUI_PASS}

3x-ui local panel upstream:
  127.0.0.1:${PANEL_PORT}
==============================================
OUT
