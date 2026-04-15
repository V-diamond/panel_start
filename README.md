# 🛡️ Stealth 3x-ui Panel — Anti-DPI Deployment

Полный скрипт для развёртывания **скрытой панели 3x-ui** с многоуровневой защитой от обнаружения и блокировки DPI (РКН) на Ubuntu 24.04.

---

## 📋 Что делает скрипт

| Компонент | Описание |
|---|---|
| **nginx** | Reverse-proxy с 6 слоями защиты |
| **3x-ui** | Панель управления Xray, привязана к `127.0.0.1` |
| **Decoy-сайт** | Статический блог-заглушка (выглядит как WordPress) |
| **Let's Encrypt** | TLS-сертификаты (HTTPS) |
| **Fail2ban** | Защита SSH и nginx от brute-force |
| **UFW** | Файрвол — только порты 22, 80, 443 |
| **Reality** | Протокол VLESS+Reality для обхода DPI |

---

## 🏗️ Архитектура защиты

```
┌─────────────────────────────────────────────────────────────┐
│                        INTERNET                              │
│                                                               │
│  Прямой IP ──────────→ nginx ───→ Decoy Blog (404 для всего) │
│  example.com ────────→ nginx ───→ Decoy Blog (HTTPS)         │
│  panel.example.com ─→ nginx ───→ 404 (без секретного пути)   │
│                                                               │
│  panel.example.com                                            │
│  + /secret_path                                               │
│  + X-Proxy-Secret header                                      │
│  + htpasswd auth                                              │
│  ──────────────────────→ nginx ───→ 3x-ui (127.0.0.1)        │
└─────────────────────────────────────────────────────────────┘
```

### 6 слоёв защиты панели:

1. **Secret URL path** — `/random_string_123` (без него — 404)
2. **X-Proxy-Secret header** — кастомный HTTP-заголовок (без него — 403)
3. **HTTP Basic Auth** (htpasswd) — логин + пароль
4. **User-Agent filter** (опционально) — только определённый UA
5. **Cloudflare IP whitelist** (опционально) — только IP Cloudflare
6. **Localhost binding** — 3x-ui слушает только `127.0.0.1`

---

## 🚀 Как загрузить на GitHub и запустить

### Шаг 1 — Создать репозиторий на GitHub

```bash
# 1. Зайди на https://github.com/new
# 2. Создай новый репозиторий (например: stealth-panel-deploy)
# 3. НЕ ставь галочку "Initialize with README"
```

### Шаг 2 — Запулить скрипт с локальной машины (Windows)

Открой **PowerShell** в папке `startpanel`:

```powershell
cd C:\Users\inter\Desktop\startpanel

# Инициализация git
git init
git add deploy_stealth_panel.sh README.md
git commit -m "Initial commit: stealth 3x-ui deploy script"

# Подключение к удалённому репозиторию
git remote add origin https://github.com/ТВОЙ_НИК/stealth-panel-deploy.git

# Отправка на GitHub
git branch -M main
git push -u origin main
```

### Шаг 3 — Скачать и запустить на сервере (Ubuntu 24.04)

```bash
# Подключиться к серверу
ssh root@YOUR_SERVER_IP

# Создать папку и скачать скрипт
mkdir -p /opt/stealth-panel && cd /opt/stealth-panel
wget https://raw.githubusercontent.com/ТВОЙ_НИК/stealth-panel-deploy/main/deploy_stealth_panel.sh

# Дать права на исполнение
chmod +x deploy_stealth_panel.sh

# Запустить
sudo ./deploy_stealth_panel.sh
```

### Шаг 4 — Ввести данные при запуске

Скрипт попросит:

| Параметр | Пример | Описание |
|---|---|---|
| Main domain | `example.com` | Основной домен (деко-сайт) |
| Email | `you@gmail.com` | Для Let's Encrypt |
| Panel sub-domain | `panel.example.com` | Поддомен панели |

---

## 🔑 Как создать VLESS+Reality конфиг для мобильных операторов РФ

### Почему Reality работает?

Reality — это протокол, который **маскирует трафик под обычный HTTPS** к легитимному сайту (google.com, yandex.ru, etc.). DPI видит обычный TLS-трафик и не может определить, что это прокси.

**Работает на:** МТС, Билайн, МегаФон, Tele2, Ростелеком, домашний WiFi — везде.

### Инструкция по настройке:

#### 1. Войди в панель

Открой в браузере с нужными заголовками:
```
https://panel.example.com/СЕКРЕТНЫЙ_ПУТЬ
```

#### 2. Создай Inbound

1. **Inbound List** → **Add** → **VLESS**
2. Настройки:

| Параметр | Значение |
|---|---|
| **Port** | `443` |
| **Protocol** | VLESS |
| **Transport** | TCP |
| **TLS** | Reality |
| **Reality SNI** | `google.com` (или `yandex.ru`, `microsoft.com`) |
| **Reality Private Key** |自动生成 (auto-generated) |
| **Short ID** |自动生成 (auto-generated) |

3. Нажми **Add**

#### 3. Создай клиента

1. В созданном Inbound нажми **Add Client**
2. Задай имя (например `myphone`)
3. Скопируй **UUID**

#### 4. Сформируй ссылку подключения

```
vless://<UUID>@<SERVER_IP>:443?type=tcp&security=reality&sni=google.com&pbk=<REALITY_PUBLIC_KEY>&sid=<REALITY_SHORT_ID>&fp=chrome#MyRealityClient
```

Где:
- `<UUID>` — UUID клиента из панели
- `<SERVER_IP>` — IP твоего VPS
- `<REALITY_PUBLIC_KEY>` — Public Key из настроек Reality в панели
- `<REALITY_SHORT_ID>` — Short ID из настроек Reality

#### 5. Импортируй в V2rayNG / NekoBox / Shadowrocket

- **Android (V2rayNG):** кнопка `+` → `Import config from clipboard`
- **iOS (Shadowrocket):** `+` → `Import` → вставить ссылку
- **Windows (NekoBox):** `Add` → `Manual` → вставить ссылку

---

## ☁️ Настройка Cloudflare (рекомендуется)

### Зачем?

Cloudflare **скрывает реальный IP сервера** от DPI и всех сканеров.

### Шаги:

1. Зарегистрируйся на [cloudflare.com](https://cloudflare.com)
2. Добавь домен `example.com`
3. Создай DNS-записи:

| Type | Name | Content | Proxy |
|---|---|---|---|
| A | `example.com` | `<SERVER_IP>` | 🟠 Proxied |
| A | `panel.example.com` | `<SERVER_IP>` | 🟠 Proxied |
| AAAA | `example.com` | `<IPv6>` | 🟠 Proxied |
| AAAA | `panel.example.com` | `<IPv6>` | 🟠 Proxied |

4. SSL/TLS → **Full (strict)**
5. Подожди 5-15 минут до применения DNS

### Cloudflare Worker (для автоматической подстановки заголовка)

```javascript
// Cloudflare Worker код
addEventListener('fetch', event => {
  event.respondWith(handleRequest(event.request))
})

async function handleRequest(request) {
  const url = new URL(request.url)
  
  // Перенаправляем на панель с секретным путём и заголовком
  if (url.pathname === '/go') {
    const newUrl = 'https://panel.example.com/СЕКРЕТНЫЙ_ПУТЬ'
    const newRequest = new Request(newUrl, {
      method: request.method,
      headers: {
        ...request.headers,
        'X-Proxy-Secret': 'ТВОЙ_СЕКРЕТ_ИЗ_СКРИПТА',
      },
    })
    return fetch(newRequest)
  }
  
  return fetch(request)
}
```

Теперь достаточно открыть `https://worker.example.workers.dev/go` — и ты в панели.

---

## 🔒 DNS-01 Challenge (скрыть IP от Let's Encrypt)

По умолчанию скрипт использует HTTP-01 challenge (Let's Encrypt видит IP).

Чтобы **скрыть IP** — используй DNS-01:

```bash
# Останови скрипт на этапе certbot
# Выполни вручную:
certbot certonly --manual --preferred-challenges dns \
  -d example.com -d panel.example.com

# Certbot попросит добавить TXT-запись в DNS
# После проверки — сертификаты будут получены
# Затем запусти остальную часть скрипта
```

---

## 📊 Итоговый чек-лист безопасности

- [x] 3x-ui на `127.0.0.1` — нет прямого доступа
- [x] nginx — единственный публичный сервис
- [x] Secret URL path — 404 без него
- [x] X-Proxy-Secret header — 403 без него
- [x] HTTP Basic Auth — дополнительный пароль
- [x] UFW — только 22, 80, 443
- [x] Fail2ban — банит brute-force
- [x] TLS 1.3 + HSTS + OCSP
- [x] Прямой IP → decoy-сайт
- [x] Reality — обход DPI
- [x] Cloudflare — скрытие IP (опционально)

---

## ⚠️ Важно

- **Сохрани все учётные данные** — скрипт показывает их только один раз!
- **Не публикуй скрипт с захардкоженными секретами** — каждый запуск генерирует новые
- **Регулярно обновляй** сервер: `apt update && apt upgrade`
- **Меняй секреты** периодически — перезапусти скрипт с новыми параметрами

---

## 📞 Troubleshooting

### Панель не открывается

```bash
# Проверь nginx
sudo nginx -t
sudo systemctl status nginx

# Проверь 3x-ui
sudo systemctl status x-ui
ss -tlnp | grep 20527

# Проверь логи
tail -f /var/log/nginx/error.log
```

### Сертификат не получен

```bash
# Проверь что домен указывает на сервер
dig panel.example.com +short

# Попробуй вручную
certbot renew --dry-run
```

### Мобильный оператор блокирует

- Убедись что **Reality** включён (не обычный TLS)
- Попробуй другой SNI: `yandex.ru`, `mail.ru`, `vk.com`
- Установи `fp=chrome` (browser fingerprint)
- Проверь что порт 443 открыт в UFW
