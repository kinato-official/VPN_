# ==============================================================
#  HTTPS ПЕРЕХОД — Все команды в одном файле
#  Домен: myvpn-api.duckdns.org → 72.56.24.230
# ==============================================================


# ════════════════════════════════════════════════════════════════
# БЛОК 1: На VPS — установка SSL (выполнять от root)
# ════════════════════════════════════════════════════════════════

# 1.1 Убедитесь что порт 80 открыт (Certbot делает HTTP challenge)
ufw allow 80/tcp
ufw allow 443/tcp
ufw status

# 1.2 Проверьте что домен уже резолвится на ваш IP
dig +short myvpn-api.duckdns.org
# Ожидаемый ответ: 72.56.24.230

# 1.3 Установите Nginx и Certbot
apt-get update
apt-get install -y nginx certbot python3-certbot-nginx

# 1.4 Остановите Nginx (нужен свободный порт 80 для challenge)
systemctl stop nginx

# 1.5 Получите сертификат (замените email на свой)
certbot certonly \
    --standalone \
    --non-interactive \
    --agree-tos \
    --email ВАШ-EMAIL@example.com \
    --domain myvpn-api.duckdns.org

# После успеха вы увидите:
# Certificate is saved at: /etc/letsencrypt/live/myvpn-api.duckdns.org/fullchain.pem
# Key is saved at:         /etc/letsencrypt/live/myvpn-api.duckdns.org/privkey.pem
# Valid until:             <дата через 90 дней>

# 1.6 Создайте конфиг Nginx
# (Содержимое — в файле nginx/vpn-api.conf этого архива)
cp nginx/vpn-api.conf /etc/nginx/sites-available/vpn-api
ln -sf /etc/nginx/sites-available/vpn-api /etc/nginx/sites-enabled/vpn-api
rm -f /etc/nginx/sites-enabled/default

# 1.7 Проверьте конфиг и запустите Nginx
nginx -t
systemctl start nginx
systemctl enable nginx
systemctl status nginx

# 1.8 Проверьте HTTPS
curl -I https://myvpn-api.duckdns.org/api/health
# Ожидаемый ответ: HTTP/2 200


# ════════════════════════════════════════════════════════════════
# БЛОК 2: Обновление FastAPI бэкенда
# ════════════════════════════════════════════════════════════════

# 2.1 Обновите файлы на сервере
scp -r ssl_upgrade/backend/* root@72.56.24.230:/opt/vpn-backend/
# Обновляются: config.py, main.py, .env.example

# 2.2 Обновите .env на сервере (критичные поля)
ssh root@72.56.24.230 "
cd /opt/vpn-backend
# Обновляем URL на HTTPS
sed -i 's|APP_BACKEND_URL=.*|APP_BACKEND_URL=https://myvpn-api.duckdns.org|' .env
sed -i 's|SERVER_HOST=.*|SERVER_HOST=127.0.0.1|' .env
# Добавляем домен если ещё нет
grep -q '^DOMAIN=' .env || echo 'DOMAIN=myvpn-api.duckdns.org' >> .env
# Проверяем результат
grep -E 'DOMAIN|APP_BACKEND_URL|SERVER_HOST' .env
"

# 2.3 Перезапустите бэкенд
ssh root@72.56.24.230 "systemctl restart vpn-backend"

# 2.4 Смотрим логи старта (там должна быть строка о webhook)
ssh root@72.56.24.230 "journalctl -u vpn-backend -n 30 --no-pager"
# Ожидаемые строки:
# ✅ Telegram webhook зарегистрирован → https://myvpn-api.duckdns.org/...


# ════════════════════════════════════════════════════════════════
# БЛОК 3: Регистрация Telegram Webhook (финал)
# ════════════════════════════════════════════════════════════════

# Вариант A: автоматически при старте main.py (уже встроено)
# — просто перезапустите бэкенд и webhook зарегистрируется сам

# Вариант B: вручную через curl
curl -X POST https://myvpn-api.duckdns.org/api/v1/auth/telegram/set-webhook

# Ожидаемый ответ:
# {"ok":true,"description":"Webhook was set"}

# Вариант C: напрямую через Telegram Bot API
curl "https://api.telegram.org/bot8782152258:AAGZrHvYqduq4EjuJsh672zJ-DTKApP-vBE/setWebhook" \
    -d "url=https://myvpn-api.duckdns.org/api/v1/auth/telegram/webhook" \
    -d "secret_token=ВАШ_TELEGRAM_WEBHOOK_SECRET" \
    -d "drop_pending_updates=true"

# Проверка что webhook зарегистрирован:
curl "https://api.telegram.org/bot8782152258:AAGZrHvYqduq4EjuJsh672zJ-DTKApP-vBE/getWebhookInfo"
# Ожидаемый ответ содержит:
# "url": "https://myvpn-api.duckdns.org/api/v1/auth/telegram/webhook"
# "pending_update_count": 0
# "last_error_message": ""  (пустое = всё хорошо)

# Или через наш эндпоинт:
curl https://myvpn-api.duckdns.org/api/webhook-info


# ════════════════════════════════════════════════════════════════
# БЛОК 4: Финальная проверка всей системы
# ════════════════════════════════════════════════════════════════

# 4.1 Health check
curl https://myvpn-api.duckdns.org/api/health
# {"status":"ok","domain":"myvpn-api.duckdns.org","active_node":"node-main",...}

# 4.2 SSL сертификат
curl -vI https://myvpn-api.duckdns.org/api/health 2>&1 | grep -E "SSL|subject|issuer|expire"

# 4.3 Перенаправление HTTP → HTTPS
curl -I http://myvpn-api.duckdns.org/api/health
# HTTP/1.1 301 Moved Permanently
# Location: https://myvpn-api.duckdns.org/api/health

# 4.4 Swagger UI
# Откройте в браузере: https://myvpn-api.duckdns.org/api/docs

# 4.5 Тест Email OTP
curl -X POST https://myvpn-api.duckdns.org/api/v1/auth/email/send \
    -H "Content-Type: application/json" \
    -d '{"email": "test@example.com"}'


# ════════════════════════════════════════════════════════════════
# БЛОК 5: Обновление Flutter приложения
# ════════════════════════════════════════════════════════════════

# 5.1 Замените файлы в проекте:
# flutter_app/lib/core/api_constants.dart  ← из ssl_upgrade/flutter/
# flutter_app/android/app/src/main/AndroidManifest.xml ← из ssl_upgrade/flutter/

# 5.2 Пересоберите APK
cd flutter_app
flutter pub get
flutter build apk --debug

# 5.3 Установите и протестируйте
flutter install
# После установки: войдите через Telegram → подключите VPN


# ════════════════════════════════════════════════════════════════
# БЛОК 6: Мониторинг и обслуживание
# ════════════════════════════════════════════════════════════════

# Логи Nginx
tail -f /var/log/nginx/vpn-api.access.log
tail -f /var/log/nginx/vpn-api.error.log

# Логи FastAPI
journalctl -u vpn-backend -f

# Статус SSL сертификата
certbot certificates
# Expiry Date: <дата> (VALID: <дней> days)

# Тест автообновления сертификата
certbot renew --dry-run

# Ручное обновление (если нужно)
certbot renew
systemctl reload nginx
