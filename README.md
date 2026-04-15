# Stealth Nginx + 3x-ui Bootstrap

## 1) Push this folder to GitHub

```bash
cd /path/to/this/folder
git init
git add .
git commit -m "Add stealth nginx + 3x-ui deploy script"
git branch -M main
git remote add origin https://github.com/<YOUR_USER>/<YOUR_REPO>.git
git push -u origin main
```

## 2) Run on clean Ubuntu 24.04 server

```bash
sudo -i
apt update && apt install -y git
git clone https://github.com/<YOUR_USER>/<YOUR_REPO>.git
cd <YOUR_REPO>
chmod +x deploy_stealth_panel.sh
bash deploy_stealth_panel.sh
```

During run, script will ask:
- `DOMAIN` (main domain)
- `SUB_PANEL` (panel subdomain)
- `EMAIL` (Let's Encrypt email)
- `Cloudflare API token`

After install, script prints:
- hidden panel URL path
- required `X-Proxy-Secret` header
- Basic Auth login/pass
- 3x-ui login/pass

## 3) Required before запуск

- DNS A-record for `DOMAIN` -> your VPS IP
- DNS A-record for `SUB_PANEL` -> your VPS IP
- In Cloudflare set both records to **Proxied** (orange cloud)
- Cloudflare token must have `Zone:DNS:Edit` for your zone
