# VPN Client

## Стек технологий

| Слой | Технология | Назначение |
|------|-----------|------------|
| Мобильное приложение | Flutter 3.16+ | UI, Platform Channels |
| VPN движок | sing-box (libbox) | TUN режим, VLESS-Reality |
| Backend API | FastAPI (Python) | Auth, конфиг генерация |
| Auth | JWT (HS256) | Защита API |
| Аутентификация 1 | Telegram Bot | Passwordless login |
| Аутентификация 2 | Email OTP | Резервный вход |
| Хранилище OTP | Redis | TTL-кэш кодов |
| VPN протокол | VLESS-Reality | Обход DPI/цензуры |
| Мониторинг нод | Asyncio фоновые задачи | Self-healing |

---

## Быстрый старт

### 1. Запуск Backend

```bash
cd backend
pip install -r requirements.txt

# Обязательные переменные среды
export JWT_SECRET_KEY="ваш-256-битный-секретный-ключ"
export TELEGRAM_BOT_TOKEN="токен-вашего-бота"
export REDIS_URL="redis://localhost:6379/0"
export VPN_NODES="node-1|1.2.3.4|443|uuid1|www.microsoft.com|pubkey1|shortid1;node-2|5.6.7.8|443|uuid2|www.amazon.com|pubkey2|shortid2"

uvicorn main:app --host 0.0.0.0 --port 8000 --reload
```

### 2. Запуск Flutter приложения

```bash
cd flutter_app
flutter pub get
flutter run
```

---

## Структура файлов

```
vpn_project/
├── backend/
│   ├── main.py                  # FastAPI приложение + lifecycle
│   ├── config.py                # Настройки из ENV переменных
│   ├── requirements.txt
│   ├── routers/
│   │   ├── auth_router.py       # Telegram + Email OTP аутентификация
│   │   └── config_router.py     # Защищённая выдача VPN конфига
│   └── services/
│       ├── health_monitor.py    # Self-healing мониторинг нод
│       └── config_generator.py  # Генератор sing-box JSON конфига
│
└── flutter_app/
    ├── pubspec.yaml
    ├── lib/
    │   ├── main.dart            # Точка входа
    │   ├── core/
    │   │   ├── app_theme.dart   # Тёмная тема
    │   │   ├── app_router.dart  # go_router навигация
    │   │   └── providers/
    │   │       ├── auth_provider.dart   # JWT хранение
    │   │       └── vpn_provider.dart    # VPN состояние
    │   └── screens/
    │       ├── auth/auth_screen.dart    # Экран входа
    │       └── home/home_screen.dart    # Главный экран
    └── android/app/src/main/kotlin/
        └── SingBoxVpnService.kt         # Android VPN сервис
```

---

## Переменные среды (Backend)

| Переменная | Описание | Пример |
|-----------|----------|--------|
| `JWT_SECRET_KEY` | 256-битный секрет для JWT | `openssl rand -hex 32` |
| `TELEGRAM_BOT_TOKEN` | Токен Telegram бота | `123456789:AAF...` |
| `REDIS_URL` | URL Redis сервера | `redis://localhost:6379/0` |
| `VPN_NODES` | Ноды через точку с запятой | см. формат ниже |
| `SMTP_HOST` | SMTP сервер для OTP | `smtp.gmail.com` |
| `SMTP_USER` | Email отправителя | `vpn@yourdomain.com` |
| `SMTP_PASSWORD` | Пароль SMTP | App password |

### Формат VPN_NODES:
```
TAG|HOST|PORT|UUID|SNI|PUBLIC_KEY|SHORT_ID
```
Несколько нод разделяются точкой с запятой `;`.

---

## Ключевые архитектурные решения

### 1. Нет хардкода IP в приложении
Приложение хранит только JWT токен. IP адреса нод живут исключительно
на бэкенде и обновляются автоматически при блокировке.

### 2. Self-Healing логика
- Фоновая задача asyncio проверяет TCP доступность каждой ноды каждые 60 секунд
- После 3 последовательных сбоев нода помечается как недоступная
- Все новые запросы /vpn/config автоматически получают конфиг со следующей здоровой нодой
- Администратор получает Telegram уведомление

### 3. Умный роутинг sing-box
Порядок правил (первое совпадение = конец обработки):
1. DNS трафик → dns-out
2. Приватные IP → direct
3. Рекламные домены → block
4. Список российских банков и госсервисов → direct
5. Домены .ru, .рф, .su → direct  
6. GeoIP: Россия → direct
7. GeoSite: Россия → direct
8. **Всё остальное → proxy (VLESS-Reality)**

### 4. sing-box интеграция в Flutter
Два рекомендованных подхода:
- **Быстрый старт**: пакет `flutter_v2ray` (pub.dev)
- **Продакшн**: ручная интеграция `libbox.aar` (Android) + XCFramework (iOS)
  через Platform Channels `com.yourapp.vpn/control`

---

## Следующие шаги

1. [ ] Сгенерировать UUID и ключи в 3X-UI
2. [ ] Настроить Telegram бота (@BotFather) и webhook
3. [ ] Подключить реальный SMTP для OTP
4. [ ] Собрать `libbox.aar` из исходников sing-box
5. [ ] Настроить Android VpnService permissions в AndroidManifest.xml
6. [ ] Настроить iOS NetworkExtension entitlements
7. [ ] Добавить GeoIP/GeoSite файлы в sing-box assets
8. [ ] Настроить deep link scheme (vpnapp://) для Telegram callback
9. [ ] Добавить мониторинг через Sentry или Grafana
10. [ ] Настроить Docker Compose для продакшн деплоя
