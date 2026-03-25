# БЫСТРЫЙ СТАРТ — Пошаговый чеклист

## ШАГ 1: UUID из 3X-UI (5 минут)

Войдите в панель

1. Найдите ваш VLESS-Reality inbound
2. Нажмите "Clients" → скопируйте UUID клиента
3. Вставьте в `.env` файл: `VPN_NODES=node-main|xx.xx.xx.xxxx|xxxx|ВАШ-UUID|www.microsoft.com|xxxxxxxxxxxxxxxxxx|xxxxxxxx`


## ШАГ 2: Деплой Backend на VPS (10 минут)

# Создаём .env
cd /opt/vpn-backend
cp .env.example .env
nano .env
# Заполните: JWT_SECRET_KEY, VPN_NODES (с UUID), ADMIN_TELEGRAM_CHAT_ID

# Запускаем
bash deploy.sh
```

## ШАГ 3: Регистрация Telegram Webhook (1 минута)

```bash
# Выполнить один раз после деплоя:
curl -X POST http://xxx.xxx.xx.xxxx:xxxxx/api/v1/auth/telegram/set-webhook
```

Должно вернуть: `{"ok":true,"description":"Webhook was set"}`


## ШАГ 4: Скачать sing-box бинарник для Android (5 минут)

```bash
# На вашем компьютере:
VERSION="1.8.6"  # Проверьте актуальную версию на github.com/SagerNet/sing-box/releases
wget "https://github.com/SagerNet/sing-box/releases/download/v${VERSION}/sing-box-${VERSION}-android-arm64.tar.gz"
tar -xzf sing-box-*.tar.gz
# Копируем бинарник:
cp sing-box-*/sing-box flutter_app/assets/sing-box
```


## ШАГ 5: Сборка Flutter APK (15 минут)

```bash
cd flutter_app

# Установка зависимостей
flutter pub get

# Сборка debug APK для тестирования
flutter build apk --debug

# APK будет здесь:
# build/app/outputs/flutter-apk/app-debug.apk

# Установка на подключённое устройство:
flutter install
```


## ШАГ 6: Тестирование

1. Установите APK на Android устройство
2. Откройте приложение
3. Нажмите "Войти через Telegram" → откроется бот → нажмите Start
4. Вернитесь в приложение → должны перейти на главный экран
5. Нажмите большую кнопку "Подключить"
6. Проверьте: https://2ip.ru — должен показать IP xxx.xxxx.xxxx.xxxx
7. Откройте Сбербанк Онлайн — должен работать без VPN (прямой маршрут)


## Полезные команды на VPS

```bash
# Просмотр логов
journalctl -u vpn-backend -f

# Рестарт
systemctl restart vpn-backend

# Статус нод
curl -H "Authorization: Bearer ВАШ_JWT" http://xxx.xxx.xxx.xxxx:xxxxx/api/v1/vpn/nodes/status

# Проверка Redis
redis-cli ping          # → PONG
redis-cli keys "otp:*"  # → активные OTP сессии
```


## Известные ограничения MVP

| Ограничение | Решение для прода |
|-------------|-------------------|
| HTTP без SSL | Добавить домен + Let's Encrypt |
| Одна VPN нода | Добавить ноды через `;` в VPN_NODES |
| SQLite | Мигрировать на PostgreSQL |
| sing-box как subprocess | Собрать libbox.aar |
| iOS не поддерживается | NetworkExtension + Apple Developer |
