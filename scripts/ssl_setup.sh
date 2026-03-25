#!/bin/bash
# ==============================================================
#  ssl_setup.sh — Полная установка HTTPS на Ubuntu VPS
#  Домен:  myvpn-api.duckdns.org → 72.56.24.230
#  Стек:   Nginx (реверс-прокси) + Let's Encrypt (Certbot)
#
#  Запуск: bash ssl_setup.sh
#  Время:  ~10 минут
# ==============================================================

set -euo pipefail
DOMAIN="myvpn-api.duckdns.org"
EMAIL="ваш-email@example.com"   # ← замените на реальный (нужен для Certbot)
APP_PORT="8000"                  # порт FastAPI (uvicorn слушает localhost:8000)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}[✅]${NC} $*"; }
warn()  { echo -e "${YELLOW}[⚠️ ]${NC} $*"; }
error() { echo -e "${RED}[❌]${NC} $*"; exit 1; }

# ──────────────────────────────────────────────────────────────
# ШАГ 1: Проверяем что домен уже смотрит на нас
# ──────────────────────────────────────────────────────────────
info "Проверка DNS: $DOMAIN → 72.56.24.230"
RESOLVED=$(dig +short "$DOMAIN" A | tail -1)
if [ "$RESOLVED" != "72.56.24.230" ]; then
    warn "DNS ещё не обновился: $DOMAIN → $RESOLVED (ожидаем 72.56.24.230)"
    warn "Подождите несколько минут и запустите скрипт снова."
    warn "Проверка: dig +short $DOMAIN"
    # Не прерываем — Let's Encrypt сам проверит
fi

# ──────────────────────────────────────────────────────────────
# ШАГ 2: Системные пакеты
# ──────────────────────────────────────────────────────────────
info "Обновление пакетов..."
apt-get update -qq

info "Установка Nginx и Certbot..."
apt-get install -y nginx certbot python3-certbot-nginx curl

# Останавливаем Nginx на время получения сертификата (80 порт должен быть свободен)
systemctl stop nginx || true

# ──────────────────────────────────────────────────────────────
# ШАГ 3: Получение SSL сертификата Let's Encrypt
# ──────────────────────────────────────────────────────────────
info "Получение SSL сертификата для $DOMAIN..."

# --standalone: Certbot временно поднимает свой HTTP-сервер на порту 80
# для прохождения HTTP-01 challenge от Let's Encrypt
certbot certonly \
    --standalone \
    --non-interactive \
    --agree-tos \
    --email "$EMAIL" \
    --domain "$DOMAIN" \
    --preferred-challenges http

# Проверяем что сертификаты получены
CERT_PATH="/etc/letsencrypt/live/$DOMAIN"
if [ ! -f "$CERT_PATH/fullchain.pem" ]; then
    error "Сертификат не получен. Проверьте что порт 80 открыт в файрволе."
fi
info "Сертификат получен: $CERT_PATH/"
ls -la "$CERT_PATH/"

# ──────────────────────────────────────────────────────────────
# ШАГ 4: Настройка Nginx
# ──────────────────────────────────────────────────────────────
info "Настройка Nginx конфигурации..."

# Удаляем дефолтный сайт
rm -f /etc/nginx/sites-enabled/default

# Создаём конфиг для нашего домена
cat > /etc/nginx/sites-available/vpn-api << NGINX_EOF
# ==============================================================
#  Nginx конфигурация для myvpn-api.duckdns.org
#  Реверс-прокси к FastAPI (uvicorn на localhost:$APP_PORT)
# ==============================================================

# Блок 1: HTTP → перенаправление на HTTPS
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    # Перенаправляем весь HTTP на HTTPS (301 Permanent Redirect)
    return 301 https://\$host\$request_uri;
}

# Блок 2: HTTPS → реверс-прокси к FastAPI
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name $DOMAIN;

    # ── SSL сертификаты от Let's Encrypt ────────────────────
    ssl_certificate     /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;

    # ── Современные настройки SSL ────────────────────────────
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_ciphers         ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305;
    ssl_prefer_server_ciphers off;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;

    # HSTS — принудительно HTTPS на 6 месяцев (добавьте после проверки работы)
    # add_header Strict-Transport-Security "max-age=15768000" always;

    # ── Лимиты ──────────────────────────────────────────────
    client_max_body_size 1m;

    # ── Заголовки безопасности ──────────────────────────────
    add_header X-Frame-Options        "SAMEORIGIN"    always;
    add_header X-Content-Type-Options "nosniff"       always;
    add_header X-XSS-Protection       "1; mode=block" always;

    # ── Логи ────────────────────────────────────────────────
    access_log /var/log/nginx/vpn-api.access.log;
    error_log  /var/log/nginx/vpn-api.error.log;

    # ── Реверс-прокси к FastAPI ─────────────────────────────
    location / {
        proxy_pass         http://127.0.0.1:$APP_PORT;
        proxy_http_version 1.1;

        # Важные заголовки для FastAPI (чтобы request.client.host работал)
        proxy_set_header Host              \$host;
        proxy_set_header X-Real-IP         \$remote_addr;
        proxy_set_header X-Forwarded-For   \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;

        # WebSocket поддержка (если понадобится в будущем)
        proxy_set_header Upgrade           \$http_upgrade;
        proxy_set_header Connection        "upgrade";

        # Таймауты
        proxy_connect_timeout 10s;
        proxy_send_timeout    30s;
        proxy_read_timeout    30s;
    }
}
NGINX_EOF

# Активируем сайт
ln -sf /etc/nginx/sites-available/vpn-api /etc/nginx/sites-enabled/vpn-api

# Проверяем синтаксис конфига
info "Проверка конфигурации Nginx..."
nginx -t && info "Конфигурация Nginx корректна"

# ──────────────────────────────────────────────────────────────
# ШАГ 5: Автообновление сертификата
# ──────────────────────────────────────────────────────────────
info "Настройка автообновления сертификата (cron)..."

# Let's Encrypt выдаёт сертификаты на 90 дней.
# Certbot автоматически обновит при наличии cron/systemd timer.
# Проверяем что таймер активен:
systemctl enable certbot.timer 2>/dev/null || true
systemctl start  certbot.timer 2>/dev/null || true

# Добавляем хук: после обновления сертификата — перезагружаем Nginx
mkdir -p /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh << 'HOOK_EOF'
#!/bin/bash
systemctl reload nginx
echo "$(date): Nginx перезагружен после обновления сертификата" >> /var/log/certbot-reload.log
HOOK_EOF
chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
info "Хук автообновления → nginx reload настроен"

# Тест обновления (dry-run, не трогает реальный сертификат)
info "Проверка механизма автообновления (dry-run)..."
certbot renew --dry-run --quiet && info "Автообновление работает корректно"

# ──────────────────────────────────────────────────────────────
# ШАГ 6: Запуск Nginx
# ──────────────────────────────────────────────────────────────
info "Запуск Nginx..."
systemctl enable nginx
systemctl start  nginx
systemctl status nginx --no-pager -l | head -5

# ──────────────────────────────────────────────────────────────
# ШАГ 7: Открываем порты (ufw)
# ──────────────────────────────────────────────────────────────
if command -v ufw &> /dev/null; then
    info "Настройка файрвола (ufw)..."
    ufw allow 80/tcp  comment "HTTP (Certbot challenge + redirect)"
    ufw allow 443/tcp comment "HTTPS"
    # Порт 8000 закрываем — FastAPI теперь слушает только localhost
    # ufw deny 8000/tcp  # раскомментируйте если ранее открывали
    info "Порты 80 и 443 открыты"
fi

# ──────────────────────────────────────────────────────────────
# ИТОГ
# ──────────────────────────────────────────────────────────────
echo ""
echo "============================================================"
info "SSL настройка завершена!"
echo ""
echo "  🌐 API доступен по адресу: https://$DOMAIN"
echo "  📖 Swagger UI:             https://$DOMAIN/api/docs"
echo "  💊 Health check:           https://$DOMAIN/api/health"
echo ""
echo "  📌 Следующий шаг — зарегистрировать Telegram webhook:"
echo ""
echo "  curl -X POST https://$DOMAIN/api/v1/auth/telegram/set-webhook"
echo ""
echo "  📅 Сертификат действителен 90 дней."
echo "     Certbot автоматически обновит его через 60 дней."
echo "     Проверить: certbot certificates"
echo "============================================================"
