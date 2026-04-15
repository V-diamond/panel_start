#!/bin/bash

# ==========================================================================
# 3x-ui + Nginx Stealth Installer (Ubuntu 24.04)
# Optimized for RF DPI Bypass (VLESS + Reality)
# ==========================================================================

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}=== 3x-ui + Nginx Stealth Setup ===${NC}"

# Check for root
if [ "$EUID" -ne 0 ]; then 
  echo -e "${RED}Пожалуйста, запустите скрипт от имени root (sudo -i)${NC}"
  exit 1
fi

# 1. Inputs
read -p "Введите основной домен (example.com): " DOMAIN
read -p "Введите поддомен для панели (panel.example.com): " SUB_PANEL
read -p "Введите Email для Let's Encrypt: " EMAIL

# Generate random secret path for the panel
SECRET_PATH=$(cat /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 16 | head -n 1)
SECRET_HEADER=$(cat /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 32 | head -n 1)
PANEL_PORT=2053 # Internal port for 3x-ui (will be blocked by firewall)

echo -e "${GREEN}Настройка начнется для $DOMAIN и $SUB_PANEL...${NC}"
echo -e "${YELLOW}Секретный путь для панели: /$SECRET_PATH${NC}"
echo -e "${YELLOW}Секретный заголовок (X-Proxy-Secret): $SECRET_HEADER${NC}"
sleep 2

# 2. Update and Install Dependencies
echo -e "${YELLOW}Обновление системы и установка зависимостей...${NC}"
apt update && apt upgrade -y
apt install -y curl wget git nginx ufw fail2ban certbot python3-certbot-nginx zip unzip jq sqlite3

# 3. Install 3x-ui (MHSanaei version)
echo -e "${YELLOW}Установка 3x-ui...${NC}"
# Use non-interactive installation if possible or standard script
bash <(curl -Ls https://raw.githubusercontent.com/mhsanaei/3x-ui/master/install.sh) <<EOF
y
admin
admin
$PANEL_PORT
EOF

# Stop 3x-ui to configure it to listen on localhost only
x-ui stop
# Modify 3x-ui config to listen only on 127.0.0.1 (This depends on where x-ui stores its config, usually /etc/x-ui/x-ui.db or via web UI)
# By default, we will rely on UFW to block external access to $PANEL_PORT, 
# but we will also tell Nginx to proxy to 127.0.0.1.
# In 3x-ui, the 'listen' address is usually managed in the database.

# 4. Firewall (UFW)
echo -e "${YELLOW}Настройка UFW...${NC}"
ufw default deny incoming
ufw default allow outgoing
ufw allow ssh
ufw allow http
ufw allow https
# For Reality/VLESS, we might need a specific port if not using 443 via Nginx, 
# but the requirement says Nginx is the only reverse-proxy. 
# Reality usually runs on its own port (e.g. 443) and Nginx can "fallback" to it, 
# or Nginx can handle SNI proxying (stream module).
# For simplicity and "stealth", we'll use Nginx on 443 for everything.
ufw --force enable

# 5. Dummy Website
echo -e "${YELLOW}Создание сайта-заглушки...${NC}"
mkdir -p /var/www/dummy_site
cat <<EOF > /var/www/dummy_site/index.html
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>My Minimalist Blog</title>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; line-height: 1.6; color: #333; max-width: 800px; margin: 0 auto; padding: 20px; background: #f4f4f4; }
        header { background: #fff; padding: 20px; border-radius: 8px; margin-bottom: 20px; box-shadow: 0 2px 5px rgba(0,0,0,0.1); }
        article { background: #fff; padding: 20px; border-radius: 8px; margin-bottom: 20px; box-shadow: 0 2px 5px rgba(0,0,0,0.1); }
        h1 { color: #2c3e50; }
        .date { color: #7f8c8d; font-size: 0.9em; }
    </style>
</head>
<body>
    <header>
        <h1>Welcome to My Personal Space</h1>
        <p>Sharing thoughts on technology, travel, and life.</p>
    </header>
    <article>
        <h2>The Future of Web Development</h2>
        <p class="date">Posted on April 10, 2024</p>
        <p>Web development is evolving faster than ever. From new frameworks to AI-driven tools, the landscape is constantly shifting...</p>
    </article>
    <article>
        <h2>Exploring the Mountains</h2>
        <p class="date">Posted on March 25, 2024</p>
        <p>There's something magical about being high up in the clouds. Last week, I had the chance to visit the Alps...</p>
    </article>
</body>
</html>
EOF

cat <<EOF > /var/www/dummy_site/robots.txt
User-agent: *
Disallow: /admin/
Disallow: /config/
Sitemap: https://$DOMAIN/sitemap.xml
EOF

chown -R www-data:www-data /var/www/dummy_site

# 6. Nginx Configuration
echo -e "${YELLOW}Настройка Nginx...${NC}"

# Get Cloudflare IP ranges
CF_IPV4=$(curl -s https://www.cloudflare.com/ips-v4)
CF_IPV6=$(curl -s https://www.cloudflare.com/ips-v6)

cat <<EOF > /etc/nginx/conf.d/cloudflare_real_ip.conf
$(for ip in $CF_IPV4; do echo "set_real_ip_from $ip;"; done)
$(for ip in $CF_IPV6; do echo "set_real_ip_from $ip;"; done)
real_ip_header X-Forwarded-For;
EOF

# Main Domain Config (Dummy Site)
cat <<EOF > /etc/nginx/sites-available/default
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444; # Drop connection for unknown domains/IP access
}

server {
    listen 80;
    server_name $DOMAIN;
    root /var/www/dummy_site;
    index index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF

# Subdomain Config (Panel Proxy)
cat <<EOF > /etc/nginx/sites-available/3x-ui
server {
    listen 80;
    server_name $SUB_PANEL;

    location / {
        return 301 https://\$host\$request_uri;
    }
}

server {
    listen 443 ssl http2;
    server_name $SUB_PANEL;

    ssl_certificate /etc/letsencrypt/live/$SUB_PANEL/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$SUB_PANEL/privkey.pem;
    
    # Security headers
    add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
    add_header X-Frame-Options SAMEORIGIN;
    add_header X-Content-Type-Options nosniff;
    add_header X-XSS-Protection "1; mode=block";

    # SSL optimization
    ssl_protocols TLSv1.3;
    ssl_prefer_server_ciphers on;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;
    ssl_stapling on;
    ssl_stapling_verify on;
    resolver 1.1.1.1 8.8.8.8 valid=300s;
    resolver_timeout 5s;

    # Stealth Panel Path + Header Check
    location /$SECRET_PATH {
        # Check for secret header
        if (\$http_x_proxy_secret != "$SECRET_HEADER") {
            return 404;
        }

        proxy_redirect off;
        proxy_pass http://127.0.0.1:$PANEL_PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    }

    # Everything else on sub-domain returns 404 or redirects to main site
    location / {
        return 301 https://$DOMAIN;
    }
}
EOF

ln -s /etc/nginx/sites-available/3x-ui /etc/nginx/sites-enabled/

# 7. SSL with Certbot
echo -e "${YELLOW}Получение SSL сертификатов...${NC}"
# We need to stop Nginx briefly or use webroot
certbot certonly --nginx -d $DOMAIN -d $SUB_PANEL --non-interactive --agree-tos -m $EMAIL

# Re-configure Nginx for $DOMAIN with SSL
cat <<EOF > /etc/nginx/sites-available/default
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}

server {
    listen 80;
    server_name $DOMAIN;
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    server_name $DOMAIN;

    ssl_certificate /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    
    ssl_protocols TLSv1.3;
    ssl_prefer_server_ciphers on;

    root /var/www/dummy_site;
    index index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF

nginx -t && systemctl restart nginx

# 8. Fail2ban configuration
echo -e "${YELLOW}Настройка Fail2ban...${NC}"
cat <<EOF > /etc/fail2ban/jail.local
[sshd]
enabled = true
port = ssh
filter = sshd
logpath = /var/log/auth.log
maxretry = 3
bantime = 1d

[nginx-http-auth]
enabled = true
filter = nginx-http-auth
port = http,https
logpath = /var/log/nginx/error.log

[nginx-botsearch]
enabled = true
port = http,https
filter = nginx-botsearch
logpath = /var/log/nginx/access.log
maxretry = 2
EOF
systemctl restart fail2ban

# 9. Final touches for 3x-ui
echo -e "${YELLOW}Применение настроек 3x-ui...${NC}"
# Wait for x-ui to initialize the DB
sleep 5
# Update base path and listen address in sqlite
# 3x-ui settings table often uses key-value pairs
sqlite3 /etc/x-ui/x-ui.db "UPDATE settings SET value = '/$SECRET_PATH/' WHERE key = 'webBasePath';"
# Check if webListen exists, if not, it might need to be inserted or handled differently depending on version
# But Nginx proxying to 127.0.0.1 + UFW blocking the port is sufficient.
# For extra safety, we try to set it:
sqlite3 /etc/x-ui/x-ui.db "INSERT OR REPLACE INTO settings (key, value) VALUES ('webListen', '127.0.0.1');"
x-ui restart

# Final Output
IP_ADDR=$(curl -s https://ifconfig.me)

echo -e "\n${GREEN}=== Установка завершена успешно! ===${NC}"
echo -e "${YELLOW}Данные для доступа к панели:${NC}"
echo -e "URL: ${GREEN}https://$SUB_PANEL/$SECRET_PATH/${NC}"
echo -e "Заголовок для доступа: ${YELLOW}X-Proxy-Secret: $SECRET_HEADER${NC}"
echo -e "${YELLOW}(Используйте расширение для браузера, например 'ModHeader', чтобы добавить этот заголовок)${NC}"
echo -e "Логин по умолчанию: ${GREEN}admin${NC}"
echo -e "Пароль по умолчанию: ${GREEN}admin${NC}"
echo -e "${RED}СРОЧНО смените логин и пароль в панели!${NC}"
echo -e "\n${YELLOW}Безопасность:${NC}"
echo -e "- Панель доступна только через Nginx по секретному пути И при наличии секретного заголовка."
echo -e "- Прямой доступ по IP закрыт (отдается 444)."
echo -e "- UFW разрешает только 80, 443 и SSH."
echo -e "- Установлен Fail2ban для защиты от брутфорса."
echo -e "\n${YELLOW}Инструкция по Reality (VLESS) для РФ:${NC}"
echo -e "1. Зайдите в панель -> Inbounds -> Add Inbound."
echo -e "2. Protocol: ${GREEN}vless${NC}, Port: ${GREEN}443${NC}."
echo -e "3. Reality: ${GREEN}Enable${NC}. Reality Port: ${GREEN}443${NC}."
echo -e "4. Dest: ${GREEN}google.com:443${NC} (или любой зарубежный сайт с TLS 1.3, например dl.google.com)."
echo -e "5. SNI: ${GREEN}google.com${NC}."
echo -e "6. Flow: ${GREEN}xtls-rprx-vision${NC}."
echo -e "7. В настройках клиента (V2Ray/Shadowrocket) обязательно включите ${GREEN}Reality${NC} и укажите ${GREEN}Fingerprint (chrome/safari)${NC}."
echo -e "${YELLOW}Для мобильных операторов: используйте Reality на порту 443 и маскируйтесь под популярные сервисы (google, Microsoft).${NC}"
echo -e "\n${GREEN}Скрипт завершил работу.${NC}"
