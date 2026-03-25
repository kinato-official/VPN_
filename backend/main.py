"""
==============================================================
  main.py — Обновлённый для работы за Nginx HTTPS реверс-прокси

  Ключевые изменения:
  1. uvicorn слушает только localhost:8000 (Nginx проксирует снаружи)
  2. ProxyHeadersMiddleware — доверяем X-Forwarded-Proto от Nginx,
     чтобы request.url.scheme возвращал "https", а не "http"
  3. При старте автоматически регистрируем Telegram webhook
     на https://myvpn-api.duckdns.org/...
  4. Swagger UI корректно генерирует HTTPS ссылки

  Запуск на сервере:
    uvicorn main:app --host 127.0.0.1 --port 8000 --workers 1
    (Nginx принимает 443, проксирует на 127.0.0.1:8000)
==============================================================
"""

import asyncio
import logging
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request

from config import settings
from db.database import create_tables
from routers.auth_telegram import router as tg_router
from routers.auth_email    import router as email_router
from routers.vpn_config    import router as config_router, _monitor

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger(__name__)


# ── Middleware: доверяем заголовкам от Nginx ───────────────────
class ReverseProxyMiddleware(BaseHTTPMiddleware):
    """
    Когда Nginx проксирует запрос, он добавляет:
      X-Forwarded-Proto: https
      X-Real-IP: <реальный IP клиента>

    Этот middleware говорит Starlette/FastAPI доверять этим
    заголовкам, чтобы:
      - request.url.scheme == "https" (не "http")
      - request.client.host == реальный IP пользователя
    Это важно для корректной работы CORS, редиректов и логов.
    """
    async def dispatch(self, request: Request, call_next):
        # Подменяем scheme если пришёл заголовок от Nginx
        forwarded_proto = request.headers.get("X-Forwarded-Proto")
        if forwarded_proto:
            request.scope["scheme"] = forwarded_proto

        # Подменяем клиентский IP
        real_ip = request.headers.get("X-Real-IP")
        if real_ip and request.client:
            request.scope["client"] = (real_ip, request.client.port)

        return await call_next(request)


# ── Регистрация Telegram Webhook ───────────────────────────────
async def register_telegram_webhook() -> bool:
    """
    Регистрируем URL нашего HTTPS сервера как webhook в Telegram Bot API.
    Вызывается автоматически при старте приложения.

    Telegram будет слать POST запросы на:
    https://myvpn-api.duckdns.org/api/v1/auth/telegram/webhook

    Требования Telegram к webhook URL:
    ✓ Обязательно HTTPS (не HTTP)
    ✓ Порт 443, 80, 88 или 8443
    ✓ Валидный SSL сертификат (Let's Encrypt подходит)
    """
    webhook_url = settings.TELEGRAM_WEBHOOK_URL
    token       = settings.TELEGRAM_BOT_TOKEN

    if not token or token.startswith("замените"):
        logger.warning("⚠️  TELEGRAM_BOT_TOKEN не настроен — webhook не зарегистрирован")
        return False

    logger.info(f"📡 Регистрация Telegram webhook: {webhook_url}")

    try:
        async with httpx.AsyncClient(timeout=15) as client:
            resp = await client.post(
                f"https://api.telegram.org/bot{token}/setWebhook",
                json={
                    "url":             webhook_url,
                    "secret_token":    settings.TELEGRAM_WEBHOOK_SECRET,
                    "allowed_updates": ["message"],
                    # Максимальное количество одновременных подключений
                    "max_connections": 40,
                    # Откатываемся если Telegram не смог доставить за 60 сек
                    "drop_pending_updates": True,
                },
            )

        data = resp.json()
        if data.get("ok"):
            logger.info(f"✅ Telegram webhook зарегистрирован → {webhook_url}")
            # Запрашиваем информацию о текущем webhook для подтверждения
            info_resp = await (await httpx.AsyncClient(timeout=10).__aenter__()).get(
                f"https://api.telegram.org/bot{token}/getWebhookInfo"
            )
            info_data = info_resp.json().get("result", {})
            logger.info(
                f"   Webhook URL: {info_data.get('url')}\n"
                f"   Pending updates: {info_data.get('pending_update_count', 0)}\n"
                f"   Last error: {info_data.get('last_error_message', 'нет')}"
            )
            return True
        else:
            logger.error(f"❌ Ошибка регистрации webhook: {data.get('description')}")
            return False

    except Exception as e:
        logger.error(f"❌ Не удалось зарегистрировать webhook: {e}")
        return False


# ── Lifecycle ──────────────────────────────────────────────────
@asynccontextmanager
async def lifespan(app: FastAPI):
    logger.info("🚀 Запуск VPN Backend (HTTPS режим)...")
    logger.info(f"   Домен:  {settings.DOMAIN}")
    logger.info(f"   API URL: {settings.APP_BACKEND_URL}")

    # 1. Создаём таблицы БД
    await create_tables()
    logger.info("✅ База данных готова")

    # 2. Запускаем мониторинг нод
    monitor_task = asyncio.create_task(_monitor.start_monitoring())
    logger.info(f"✅ Мониторинг нод запущен (каждые {settings.HEALTH_CHECK_INTERVAL_SECONDS}с)")

    # 3. Регистрируем Telegram webhook автоматически
    #    Небольшая задержка — даём uvicorn полностью запуститься
    await asyncio.sleep(2)
    webhook_ok = await register_telegram_webhook()
    if not webhook_ok:
        logger.warning(
            "⚠️  Webhook не зарегистрирован автоматически.\n"
            f"   Зарегистрируйте вручную:\n"
            f"   curl -X POST {settings.APP_BACKEND_URL}/api/v1/auth/telegram/set-webhook"
        )

    yield  # ← приложение работает

    # Остановка
    logger.info("🛑 Остановка сервера...")
    monitor_task.cancel()
    try:
        await monitor_task
    except asyncio.CancelledError:
        pass


# ── Инициализация FastAPI ──────────────────────────────────────
app = FastAPI(
    title="VPN Control API",
    description="Backend VPN клиента — VLESS-Reality @ myvpn-api.duckdns.org",
    version="1.1.0",
    lifespan=lifespan,
    docs_url="/api/docs",
    redoc_url=None,
    # root_path важен когда Nginx проксирует в подпапку
    # Если проксируете в корень — оставьте пустым
    root_path="",
    # Swagger будет использовать HTTPS схему
    servers=[{"url": settings.APP_BACKEND_URL, "description": "Production HTTPS"}],
)

# ── Middleware (порядок важен: первый = внешний слой) ──────────

# 1. Доверяем заголовкам от Nginx (X-Forwarded-Proto, X-Real-IP)
app.add_middleware(ReverseProxyMiddleware)

# 2. Доверяем только нашему домену (защита от Host header injection)
app.add_middleware(
    TrustedHostMiddleware,
    allowed_hosts=[
        settings.DOMAIN,
        "localhost",
        "127.0.0.1",
    ],
)

# 3. CORS — мобильное приложение обращается с любого IP
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],       # В проде можно ограничить
    allow_credentials=True,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["*"],
)

# ── Роутеры ───────────────────────────────────────────────────
app.include_router(tg_router,     prefix="/api/v1/auth/telegram", tags=["Telegram Auth"])
app.include_router(email_router,  prefix="/api/v1/auth/email",    tags=["Email OTP Auth"])
app.include_router(config_router, prefix="/api/v1/vpn",           tags=["VPN Config"])


# ── Системные эндпоинты ────────────────────────────────────────
@app.get("/api/health", tags=["System"])
async def health_check():
    node = _monitor.get_active_node()
    return {
        "status":        "ok",
        "domain":        settings.DOMAIN,
        "active_node":   node["tag"] if node else "none",
        "nodes_healthy": sum(1 for n in _monitor.nodes if n.get("healthy")),
        "nodes_total":   len(_monitor.nodes),
    }


@app.get("/api/webhook-info", tags=["System"])
async def webhook_info():
    """Проверить текущий статус Telegram webhook"""
    try:
        async with httpx.AsyncClient(timeout=10) as client:
            resp = await client.get(
                f"https://api.telegram.org/bot{settings.TELEGRAM_BOT_TOKEN}/getWebhookInfo"
            )
        return resp.json().get("result", {})
    except Exception as e:
        return {"error": str(e)}
