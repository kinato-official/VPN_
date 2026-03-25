#!/bin/bash
# ==============================================================
#  deploy.sh — Деплой бэкенда на VPS 72.56.24.230
#  Запускать на сервере: bash deploy.sh
# ==============================================================

set -e
echo "🚀 Деплой VPN Backend..."

# ── 1. Системные зависимости ──────────────────────────────────
echo "📦 Установка зависимостей..."
apt-get update -qq
apt-get install -y python3 python3-pip python3-venv redis-server curl

# ── 2. Redis ──────────────────────────────────────────────────
echo "🔴 Запуск Redis..."
systemctl enable redis-server
systemctl start redis-server
echo "✅ Redis запущен: $(redis-cli ping)"

# ── 3. Python виртуальное окружение ──────────────────────────
cd /opt/vpn-backend 2>/dev/null || mkdir -p /opt/vpn-backend && cd /opt/vpn-backend

python3 -m venv venv
source venv/bin/activate

pip install --upgrade pip -q
pip install -r requirements.txt -q
echo "✅ Python зависимости установлены"

# ── 4. .env файл ──────────────────────────────────────────────
if [ ! -f .env ]; then
    echo "⚠️  Создайте файл .env на основе .env.example!"
    echo "   cp .env.example .env && nano .env"
    echo ""
    echo "   Обязательные поля:"
    echo "   - JWT_SECRET_KEY    (python -c \"import secrets; print(secrets.token_hex(32))\")"
    echo "   - VPN_NODES         (TAG|xx.xx.xx.xxxx|xxxx|UUID_ИЗ_3X_UI|www.microsoft.com|xxxxx...|xxxxxxxx)"
    echo "   - TELEGRAM_BOT_TOKEN (уже вставлен по умолчанию)"
    exit 1
fi

# ── 5. Systemd сервис ──────────────────────────────────────────
cat > /etc/systemd/system/vpn-backend.service << 'SERVICE'
[Unit]
Description=VPN Backend API
After=network.target redis.service

[Service]
Type=simple
User=root
WorkingDirectory=/opt/vpn-backend
Environment="PATH=/opt/vpn-backend/venv/bin"
ExecStart=/opt/vpn-backend/venv/bin/uvicorn main:app --host 0.0.0.0 --port 8000 --workers 1
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
SERVICE

systemctl daemon-reload
systemctl enable vpn-backend
systemctl restart vpn-backend
echo "✅ Systemd сервис настроен и запущен"

# ── 6. Проверка ────────────────────────────────────────────────
sleep 2
STATUS=$(curl -s http://localhost:8000/api/health | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','?'))" 2>/dev/null || echo "error")
echo ""
if [ "$STATUS" = "ok" ]; then
    echo "✅ Backend работает!
    echo ""
    echo "📌 Следующий шаг — зарегистрировать Telegram webhook:"
    echo "   curl -X POST "
    echo ""
    echo "📖 Swagger UI:"
else
    echo "❌ Backend не отвечает. Проверьте: journalctl -u vpn-backend -n 50"
fi
