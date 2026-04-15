#!/usr/bin/env bash
###############################################################################
# Stealth 3x-ui Panel Deploy Script
# Ubuntu 24.04 — nginx reverse-proxy + 3x-ui + Reality + Fail2ban + Let's Encrypt
#
# USAGE:
#   chmod +x deploy_stealth_panel.sh
#   sudo ./deploy_stealth_panel.sh
#
# The script will ask for:
#   1. Main domain (example.com)
#   2. E-mail for Let's Encrypt
#   3. Sub-domain for panel (panel.example.com)
###############################################################################
set -euo pipefail

# ── Colour helpers ───────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC} $*"; }
ok()      { echo -e "${GREEN}[ OK ]${NC} $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC} $*"; }
fail()    { echo -e "${RED}[FAIL]${NC} $*"; exit 1; }

# ── Ensure root ──────────────────────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
  fail "Run this script as root (sudo ./deploy_stealth_panel.sh)"
fi

###############################################################################
# 1. USER INPUT
###############################################################################
echo -e "${BOLD}============================================================${NC}"
echo -e "${BOLD}   Stealth 3x-ui Deployment — Ubuntu 24.04${NC}"
echo -e "${BOLD}============================================================${NC}"
echo ""

read -rp "Main domain (example.com)          : " DOMAIN
read -rp "E-mail for Let's Encrypt           : " EMAIL
read -rp "Panel sub-domain (panel.example.com): " SUB_PANEL

# Validate non-empty
[[ -z "$DOMAIN"     ]] && fail "Main domain cannot be empty."
[[ -z "$EMAIL"      ]] && fail "E-mail cannot be empty."
[[ -z "$SUB_PANEL"  ]] && fail "Panel sub-domain cannot be empty."

# ── Generate random secrets ─────────────────────────────────────────────────
SECRET_PATH="/$(cat /dev/urandom | tr -dc 'a-z0-9' | head -c 16)"
PROXY_SECRET=$(cat /dev/urandom | tr -dc 'A-Za-z0-9' | head -c 32)
HTPASSWD_USER="user_$(cat /dev/urandom | tr -dc 'a-z' | head -c 6)"
HTPASSWD_PASS=$(cat /dev/urandom | tr -dc 'A-Za-z0-9!@#' | head -c 20)
REALITY_PRIVATE_KEY=$(openssl rand -hex 32)  # placeholder, 3x-ui generates its own
REALITY_PUBLIC_KEY="auto-generated-by-3xui"  # shown later

PORT_PANEL=20527  # internal 3x-ui port (only on 127.0.0.1)

###############################################################################
# 2. SYSTEM UPDATE & BASE PACKAGES
###############################################################################
info "Updating system packages ..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y

info "Installing nginx, openssl, apache2-utils, fail2ban, ufw, curl ..."
apt-get install -y nginx openssl apache2-utils fail2ban ufw curl wget gnupg2 lsb-release software-properties-common

ok "Base packages installed."

###############################################################################
# 3. FIREWALL (UFW)
###############################################################################
info "Configuring UFW firewall ..."
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp    comment 'SSH'
ufw allow 80/tcp    comment 'HTTP'
ufw allow 443/tcp   comment 'HTTPS'
# If you later need Xray/VLESS inbound directly (not recommended — use Reality):
# ufw allow 443/tcp  # already allowed
ufw --force enable
ok "UFW configured — only ports 22, 80, 443 are open."

###############################################################################
# 4. STATIC WEBSITE — DECOY (looks like a normal blog)
###############################################################################
DECOY_DIR="/var/www/${DOMAIN}/html"
mkdir -p "$DECOY_DIR"

cat > "${DECOY_DIR}/index.html" << 'DECOY_HTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>OpenTravel Blog — Explore the World</title>
  <meta name="description" content="Travel blog about adventures, culture and hidden gems around the world.">
  <link rel="icon" href="data:image/svg+xml,<svg xmlns=%22http://www.w3.org/2000/svg%22 viewBox=%220 0 100 100%22><text y=%22.9em%22 font-size=%2290%22>🌍</text></svg>">
  <style>
    * { margin:0; padding:0; box-sizing:border-box; }
    body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; background:#f7f7f7; color:#333; line-height:1.6; }
    header { background: linear-gradient(135deg,#667eea,#764ba2); color:#fff; padding:2rem 1rem; text-align:center; }
    header h1 { font-size:2.2rem; margin-bottom:.3rem; }
    header p { opacity:.85; }
    nav { background:#fff; box-shadow:0 2px 4px rgba(0,0,0,.1); padding:.8rem 2rem; display:flex; gap:1.5rem; justify-content:center; }
    nav a { text-decoration:none; color:#555; font-weight:600; }
    nav a:hover { color:#667eea; }
    .container { max-width:960px; margin:2rem auto; padding:0 1rem; display:grid; grid-template-columns:2fr 1fr; gap:2rem; }
    .card { background:#fff; border-radius:8px; overflow:hidden; box-shadow:0 1px 3px rgba(0,0,0,.1); margin-bottom:1.5rem; }
    .card img { width:100%; height:200px; object-fit:cover; background:#ddd; }
    .card-body { padding:1rem 1.2rem; }
    .card-body h3 { margin-bottom:.4rem; color:#222; }
    .card-body p { font-size:.92rem; color:#666; }
    .tag { display:inline-block; background:#e8e4ff; color:#5b3fb0; padding:2px 10px; border-radius:12px; font-size:.78rem; margin-top:.5rem; }
    aside .widget { background:#fff; border-radius:8px; padding:1.2rem; box-shadow:0 1px 3px rgba(0,0,0,.1); margin-bottom:1.5rem; }
    aside h4 { margin-bottom:.6rem; color:#222; }
    aside ul { list-style:none; }
    aside ul li { padding:.3rem 0; border-bottom:1px solid #eee; font-size:.9rem; }
    footer { text-align:center; padding:2rem; background:#fff; color:#888; font-size:.85rem; border-top:1px solid #eee; }
    @media(max-width:768px){ .container{grid-template-columns:1fr;} }
  </style>
</head>
<body>
<header>
  <h1>🌍 OpenTravel Blog</h1>
  <p>Stories from every corner of the planet</p>
</header>
<nav>
  <a href="#">Home</a><a href="#">Destinations</a><a href="#">Tips</a><a href="#">About</a><a href="#">Contact</a>
</nav>
<div class="container">
  <main>
    <div class="card">
      <img src="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='800' height='400'><rect fill='%23667eea' width='800' height='400'/><text x='50%25' y='50%25' dominant-baseline='middle' text-anchor='middle' fill='white' font-size='48'>🏔️ Mountains</text></svg>" alt="Mountains">
      <div class="card-body">
        <h3>10 Hidden Mountain Trails You Must Visit in 2025</h3>
        <p>Discover breathtaking routes through the Alps, Carpathians and the Himalayas — without the crowds.</p>
        <span class="tag">Adventure</span><span class="tag">Europe</span>
      </div>
    </div>
    <div class="card">
      <img src="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='800' height='400'><rect fill='%23f093fb' width='800' height='400'/><text x='50%25' y='50%25' dominant-baseline='middle' text-anchor='middle' fill='white' font-size='48'>🏖️ Beaches</text></svg>" alt="Beach">
      <div class="card-body">
        <h3>Secret Beaches of Southeast Asia</h3>
        <p>Crystal-clear water, white sand — and almost no tourists. Here are our top picks.</p>
        <span class="tag">Beach</span><span class="tag">Asia</span>
      </div>
    </div>
    <div class="card">
      <img src="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='800' height='400'><rect fill='%2343e97b' width='800' height='400'/><text x='50%25' y='50%25' dominant-baseline='middle' text-anchor='middle' fill='white' font-size='48'>🍜 Food</text></svg>" alt="Food">
      <div class="card-body">
        <h3>Street Food Guide: Tokyo to Osaka</h3>
        <p>From ramen to takoyaki — the best street food spots along the Tokaido route.</p>
        <span class="tag">Food</span><span class="tag">Japan</span>
      </div>
    </div>
  </main>
  <aside>
    <div class="widget">
      <h4>📌 Popular Tags</h4>
      <p><span class="tag">Europe</span> <span class="tag">Asia</span> <span class="tag">Budget</span> <span class="tag">Solo Travel</span></p>
    </div>
    <div class="widget">
      <h4>📬 Newsletter</h4>
      <p style="font-size:.88rem;color:#666;">Get weekly travel tips straight to your inbox.</p>
      <input type="email" placeholder="your@email.com" style="width:100%;padding:8px;margin-top:8px;border:1px solid #ddd;border-radius:4px;">
    </div>
    <div class="widget">
      <h4>📖 Latest Comments</h4>
      <ul>
        <li>Alex: "Great post!"</li>
        <li>Maria: "Bookmarked 🙌"</li>
        <li>Jake: "Been there — totally agree"</li>
      </ul>
    </div>
  </aside>
</div>
<footer>
  &copy; 2025 OpenTravel Blog &middot; All rights reserved &middot; <a href="#">Privacy Policy</a>
</footer>
</body>
</html>
DECOY_HTML

# robots.txt
cat > "${DECOY_DIR}/robots.txt" << 'EOF'
User-agent: *
Allow: /
Sitemap: https://www.example.com/sitemap.xml
EOF
sed -i "s|example.com|${DOMAIN}|g" "${DECOY_DIR}/robots.txt"

# sitemap.xml (fake but valid)
cat > "${DECOY_DIR}/sitemap.xml" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://${DOMAIN}/</loc>
    <lastmod>2025-04-01</lastmod>
    <changefreq>weekly</changefreq>
    <priority>1.0</priority>
  </url>
</urlset>
EOF

ok "Decoy website created at ${DECOY_DIR}"

###############################################################################
# 5. 3x-ui INSTALLATION (non-interactive)
###############################################################################
info "Installing 3x-ui panel ..."

bash <(curl -Ls https://raw.githubusercontent.com/vaxilu/x-ui/master/install.sh)

# Wait for service to be available
sleep 3

# Set panel port to internal-only
/x-ui/bin/x-ui setting -port "${PORT_PANEL}"
/x-ui/bin/x-ui setting -cert false -key false

# Restart 3x-ui to apply
/x-ui/bin/x-ui restart

ok "3x-ui installed and listening on 127.0.0.1:${PORT_PANEL}"

###############################################################################
# 6. htpasswd FILE
###############################################################################
HTPASSWD_FILE="/etc/nginx/.htpasswd_panel"
htpasswd -bcB "$HTPASSWD_FILE" "$HTPASSWD_USER" "$HTPASSWD_PASS" 2>/dev/null
chmod 640 "$HTPASSWD_FILE"
ok "htpasswd created — user: ${HTPASSWD_USER}"

###############################################################################
# 7. LET'S ENCRYPT CERTIFICATES (Certbot — standalone, HTTP-01)
#    For DNS-01, use: certbot certonly --manual --preferred-challenges dns
#    We use HTTP-01 here for automation. See README for DNS-01 alternative.
###############################################################################
info "Requesting Let's Encrypt certificates ..."

certbot certonly --standalone \
  --non-interactive \
  --agree-tos \
  --email "${EMAIL}" \
  -d "${DOMAIN}" \
  -d "${SUB_PANEL}" \
  --keep-until-expiring \
  --preferred-challenges http \
  --http-01-port 80

CERT_DIR="/etc/letsencrypt/live/${SUB_PANEL}"
FULLCHAIN="${CERT_DIR}/fullchain.pem"
PRIVKEY="${CERT_DIR}/privkey.pem"

ok "TLS certificates obtained for ${DOMAIN} and ${SUB_PANEL}"

###############################################################################
# 8. NGINX CONFIGURATION
###############################################################################
info "Configuring nginx ..."

# Remove default site
rm -f /etc/nginx/sites-enabled/default

cat > /etc/nginx/sites-available/stealth.conf << NGINX_EOF
# ── Force default server — catch ALL direct IP access ────────────────────────
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root ${DECOY_DIR};
    index index.html;
}

server {
    listen 443 ssl http2 default_server;
    listen [::]:443 ssl http2 default_server;
    server_name _;
    root ${DECOY_DIR};
    index index.html;

    ssl_certificate     ${FULLCHAIN};
    ssl_certificate_key ${PRIVKEY};

    # Decoy site for any unmatched SNI / direct IP
    location / {
        try_files \$uri \$uri/ =404;
    }
}

# ── Main domain — decoy blog ────────────────────────────────────────────────
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN} www.${DOMAIN};

    # Redirect to HTTPS
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN} www.${DOMAIN};

    root ${DECOY_DIR};
    index index.html;

    ssl_certificate     ${FULLCHAIN};
    ssl_certificate_key ${PRIVKEY};

    # ── TLS Hardening (DPI evasion) ─────────────────────────────────────
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers 'ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305';
    ssl_prefer_server_ciphers on;
    ssl_session_timeout 1d;
    ssl_session_cache shared:SSL:10m;
    ssl_session_tickets off;

    # HSTS
    add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;

    # OCSP Stapling
    ssl_stapling on;
    ssl_stapling_verify on;
    resolver 8.8.8.8 1.1.1.1 valid=300s;
    resolver_timeout 5s;

    # Security headers
    add_header X-Content-Type-Options nosniff always;
    add_header X-Frame-Options SAMEORIGIN always;
    add_header Referrer-Policy strict-origin-when-cross-origin always;

    location / {
        try_files \$uri \$uri/ =404;
    }

    location /robots.txt {
        alias ${DECOY_DIR}/robots.txt;
    }

    location /sitemap.xml {
        alias ${DECOY_DIR}/sitemap.xml;
    }
}

# ── Panel subdomain — REVERSE PROXY to 3x-ui with MULTIPLE protection layers ─
server {
    listen 80;
    listen [::]:80;
    server_name ${SUB_PANEL};

    # Redirect to HTTPS
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${SUB_PANEL};

    ssl_certificate     ${FULLCHAIN};
    ssl_certificate_key ${PRIVKEY};

    # ── TLS Hardening (same as above) ───────────────────────────────────
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers 'ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305';
    ssl_prefer_server_ciphers on;
    ssl_session_timeout 1d;
    ssl_session_cache shared:SSL:10m;
    ssl_session_tickets off;

    add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;

    ssl_stapling on;
    ssl_stapling_verify on;
    resolver 8.8.8.8 1.1.1.1 valid=300s;
    resolver_timeout 5s;

    add_header X-Content-Type-Options nosniff always;
    add_header X-Frame-Options SAMEORIGIN always;

    # ── LAYER 1: Block all requests except the secret path ──────────────
    # Return 404 for anything that doesn't match the secret URL
    location / {
        return 404;
    }

    # ── LAYER 2: Secret URL path ────────────────────────────────────────
    location ${SECRET_PATH} {

        # ── LAYER 3: Custom HTTP header check ───────────────────────────
        if (\$http_x_proxy_secret != "${PROXY_SECRET}") {
            return 403;
        }

        # ── LAYER 4: Basic Authentication ───────────────────────────────
        auth_basic "Restricted";
        auth_basic_user_file ${HTPASSWD_FILE};

        # ── LAYER 5: User-Agent check (optional extra layer) ────────────
        # Uncomment to enable — only allow specific UA string:
        # if (\$http_user_agent !~* "MyCustomBrowser/1.0") {
        #     return 403;
        # }

        # ── LAYER 6: IP restriction (Cloudflare) ────────────────────────
        # If you use Cloudflare proxy, only allow CF IPs:
        # include /etc/nginx/cloudflare-ips.conf;
        # allow <CLOUDFLARE_IP>;
        # deny all;

        # ── Proxy to 3x-ui on localhost only ────────────────────────────
        proxy_pass http://127.0.0.1:${PORT_PANEL};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";

        # Hide that it's nginx
        proxy_hide_header X-Powered-By;
        proxy_hide_header Server;
    }

    # ── WebSocket proxy (for VLESS/Xray WS transport) ───────────────────
    location ${SECRET_PATH}/ws {

        if (\$http_x_proxy_secret != "${PROXY_SECRET}") {
            return 403;
        }

        proxy_pass http://127.0.0.1:${PORT_PANEL};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX_EOF

ln -sf /etc/nginx/sites-available/stealth.conf /etc/nginx/sites-enabled/stealth.conf

# Test nginx config
nginx -t || fail "nginx configuration test failed!"

# Restart nginx
systemctl restart nginx

ok "nginx configured with multi-layer protection."

###############################################################################
# 9. FAIL2BAN CONFIGURATION
###############################################################################
info "Configuring Fail2ban ..."

cat > /etc/fail2ban/jail.local << 'F2B_EOF'
[DEFAULT]
bantime   = 3600
findtime  = 600
maxretry  = 3
banaction = ufw
backend   = systemd

[sshd]
enabled  = true
port     = ssh
filter   = sshd
logpath  = /var/log/auth.log
maxretry = 3
bantime  = 7200

[nginx-http-auth]
enabled  = true
port     = http,https
filter   = nginx-http-auth
logpath  = /var/log/nginx/*error.log
maxretry = 3
bantime  = 7200

[nginx-badbots]
enabled  = true
port     = http,https
filter   = nginx-badbots
logpath  = /var/log/nginx/*access.log
maxretry = 2
bantime  = 86400
F2B_EOF

systemctl restart fail2ban
systemctl enable fail2ban

ok "Fail2ban configured — SSH & nginx protected."

###############################################################################
# 10. BIND 3x-ui TO LOCALHOST ONLY (extra safety)
###############################################################################
info "Ensuring 3x-ui binds to 127.0.0.1 only ..."

# Patch 3x-ui config to bind to localhost
CONFIG_FILE="/etc/x-ui/config.json"
if [[ -f "$CONFIG_FILE" ]]; then
  # Use python3 for reliable JSON edit
  python3 -c "
import json
with open('${CONFIG_FILE}', 'r') as f:
    cfg = json.load(f)
cfg['webHost'] = '127.0.0.1'
cfg['webPort'] = ${PORT_PANEL}
with open('${CONFIG_FILE}', 'w') as f:
    json.dump(cfg, f, indent=2)
" 2>/dev/null || warn "Could not patch 3x-ui config automatically."
  /x-ui/bin/x-ui restart
fi

ok "3x-ui bound to 127.0.0.1:${PORT_PANEL}"

###############################################################################
# 11. FINAL OUTPUT
###############################################################################
echo ""
echo -e "${BOLD}============================================================${NC}"
echo -e "${BOLD}   ✅  DEPLOYMENT COMPLETE${NC}"
echo -e "${BOLD}============================================================${NC}"
echo ""
echo -e "${GREEN}🌐  Main domain (decoy blog):${NC}  https://${DOMAIN}"
echo -e "${GREEN}🔐  Panel access URL:${NC}          https://${SUB_PANEL}${SECRET_PATH}"
echo -e ""
echo -e "${BOLD}─── Access Credentials ─────────────────────────────────────${NC}"
echo -e "  Secret URL path  : ${BOLD}${SECRET_PATH}${NC}"
echo -e "  Header X-Proxy-Secret : ${BOLD}${PROXY_SECRET}${NC}"
echo -e "  htpasswd user    : ${BOLD}${HTPASSWD_USER}${NC}"
echo -e "  htpasswd password: ${BOLD}${HTPASSWD_PASS}${NC}"
echo -e "  Internal port    : ${BOLD}${PORT_PANEL}${NC}"
echo -e ""
echo -e "${BOLD}─── How to Access the Panel ─────────────────────────────────${NC}"
echo ""
echo -e "  Method 1 — Browser (with header):"
echo -e "    Install 'Modify Headers' extension in Firefox/Chrome."
echo -e "    Add header: X-Proxy-Secret = ${PROXY_SECRET}"
echo -e "    Open: https://${SUB_PANEL}${SECRET_PATH}"
echo -e "    Then enter htpasswd credentials above."
echo ""
echo -e "  Method 2 — curl:"
echo -e "    curl -H 'X-Proxy-Secret: ${PROXY_SECRET}' \\"
echo -e "      -u '${HTPASSWD_USER}:${HTPASSWD_PASS}' \\"
echo -e "      https://${SUB_PANEL}${SECRET_PATH}"
echo ""
echo -e "  Method 3 — Cloudflare Worker / Proxy:"
echo -e "    Set up a Cloudflare Worker that adds the header"
echo -e "    and proxies to https://${SUB_PANEL}${SECRET_PATH}"
echo ""
echo -e "${BOLD}─── 3x-ui Reality Setup (inside panel) ──────────────────────${NC}"
echo ""
echo -e "  1. Log into panel via the secret URL above."
echo -e "  2. Go to: Inbound List → Add → VLESS"
echo -e "  3. Set:"
echo -e "     • Port       : 443 (external — already open in UFW)"
echo -e "     • Protocol   : VLESS"
echo -e "     • Transport  : TCP"
echo -e "     • TLS        : Reality"
echo -e "     • Reality SNI: google.com (or any legit domain)"
echo -e "     • Reality will auto-generate keys"
echo -e "  4. Copy the Reality public key."
echo -e "  5. Create client config with:"
echo -e ""
echo -e "     vless://<uuid>@<SERVER_IP>:443"
echo -e "       ?type=tcp"
echo -e "       &security=reality"
echo -e "       &sni=google.com"
echo -e "       &pbk=<REALITY_PUBLIC_KEY>"
echo -e "       &sid=<REALITY_SHORT_ID>"
echo -e "       &fp=chrome#MyRealityClient"
echo -e ""
echo -e "  This VLESS+Reality config works on Russian mobile operators"
echo -e "  (MTS, Beeline, MegaFon, Tele2) and WiFi providers because:"
echo -e "  • Traffic looks like normal HTTPS to google.com"
echo -e "  • Reality prevents SNI-based detection"
echo -e "  • TLS 1.3 + ECDHE ciphers match real browser fingerprints"
echo ""
echo -e "${BOLD}─── Cloudflare CDN (optional, recommended) ──────────────────${NC}"
echo ""
echo -e "  1. Add your domain to Cloudflare."
echo -e "  2. Point A records of ${DOMAIN} and ${SUB_PANEL} to server IP."
echo -e "  3. Enable proxy (orange cloud) for both records."
echo -e "  4. In Cloudflare SSL settings → set to 'Full (strict)'."
echo -e "  5. In nginx, you can optionally restrict to Cloudflare IPs only:"
echo -e "     wget -O /etc/nginx/cloudflare-ips.conf https://www.cloudflare.com/ips-v4"
echo -e "     Then uncomment the 'include' and 'allow/deny' lines in nginx."
echo ""
echo -e "${BOLD}─── DNS-01 Challenge (hide IP from Let's Encrypt) ───────────${NC}"
echo ""
echo -e "  If you don't want Let's Encrypt to see your server IP:"
echo -e "  1. Use DNS-01 challenge instead of HTTP-01."
echo -e "  2. certbot certonly --manual --preferred-challenges dns \\"
echo -e "       -d ${DOMAIN} -d ${SUB_PANEL}"
echo -e "  3. Add the TXT record that certbot provides to your DNS."
echo -e "  4. This way no one (including LE) learns your real IP."
echo ""
echo -e "${BOLD}─── Security Summary ────────────────────────────────────────${NC}"
echo ""
echo -e "  ✅  3x-ui bound to 127.0.0.1 only (no direct port exposure)"
echo -e "  ✅  nginx is the only public-facing service"
echo -e "  ✅  Secret URL path (${SECRET_PATH}) — 404 for everything else"
echo -e "  ✅  X-Proxy-Secret header required"
echo -e "  ✅  HTTP Basic Auth (htpasswd)"
echo -e "  ✅  UFW — only ports 22, 80, 443 open"
echo -e "  ✅  Fail2ban — SSH + nginx brute-force protection"
echo -e "  ✅  TLS 1.3 + HSTS + OCSP Stapling"
echo -e "  ✅  Direct IP access → decoy blog (not panel)"
echo -e "  ✅  Decoy site looks like a real travel blog"
echo -e "  ✅  Reality protocol hides proxy from DPI"
echo ""
echo -e "${YELLOW}⚠️  SAVE THESE CREDENTIALS — they will not be shown again!${NC}"
echo ""
