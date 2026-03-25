"""
==============================================================
  routers/auth_telegram.py — Telegram Bot Deep Link авторизация

  Полный поток:
  ┌─────────────────────────────────────────────────────────┐
  │ 1. Приложение: POST /auth/telegram/init                  │
  │    → Получает {deep_link, state}                         │
  │                                                          │
  │ 2. Приложение открывает deep_link в Telegram             │
  │    (t.me/BOT?start=auth_STATE_TOKEN)                     │
  │                                                          │
  │ 3. Пользователь нажимает /start в боте                   │
  │                                                          │
  │ 4. Telegram отправляет webhook на наш сервер             │
  │    POST /auth/telegram/webhook                           │
  │    → Бот верифицирует, сохраняет user, пишет JWT в БД   │
  │    → Бот отправляет юзеру сообщение "Вы авторизованы"   │
  │                                                          │
  │ 5. Приложение поллит: GET /auth/telegram/check?state=   │
  │    → При confirmed=True получает JWT токен              │
  └─────────────────────────────────────────────────────────┘
==============================================================
"""

import hashlib
import hmac
import json
import logging
import secrets
from datetime import datetime, timedelta, timezone

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request, status
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from config import settings
from db.database import TelegramAuthSession, User, get_db
from services.jwt_service import create_access_token

logger = logging.getLogger(__name__)
router = APIRouter()


# ── Pydantic схемы ────────────────────────────────────────────

class TelegramInitResponse(BaseModel):
    """Ответ на инициализацию Telegram авторизации"""
    deep_link: str          # Ссылка для открытия в Telegram
    state:     str          # Токен для последующего поллинга


class TelegramCheckResponse(BaseModel):
    """Ответ на проверку статуса авторизации"""
    confirmed:    bool
    access_token: str | None = None
    user_id:      str | None = None


# ── Вспомогательные функции ───────────────────────────────────

async def _upsert_user(
    db: AsyncSession,
    tg_id: str,
    tg_username: str | None,
    tg_name: str | None,
    remote_ip: str | None = None,
) -> User:
    """
    Создаём нового пользователя или обновляем existing.
    Возвращает объект User из БД.
    """
    user_id = f"tg_{tg_id}"

    # Ищем существующего
    result = await db.execute(select(User).where(User.tg_id == tg_id))
    user = result.scalar_one_or_none()

    if user is None:
        # Создаём нового пользователя
        user = User(
            user_id     = user_id,
            auth_method = "telegram",
            tg_id       = tg_id,
            tg_username = tg_username,
            tg_name     = tg_name,
            is_active   = True,
            last_ip     = remote_ip,
        )
        db.add(user)
        logger.info(f"✅ Новый пользователь Telegram: {user_id} (@{tg_username})")
    else:
        # Обновляем данные существующего
        user.tg_username = tg_username
        user.tg_name     = tg_name
        user.last_seen   = datetime.now(timezone.utc)
        user.last_ip     = remote_ip
        logger.info(f"🔄 Повторный вход Telegram: {user_id} (@{tg_username})")

    await db.flush()
    return user


async def _send_telegram_message(chat_id: str | int, text: str) -> None:
    """Отправляем сообщение пользователю через Telegram Bot API"""
    try:
        async with httpx.AsyncClient(timeout=5) as client:
            await client.post(
                f"https://api.telegram.org/bot{settings.TELEGRAM_BOT_TOKEN}/sendMessage",
                json={
                    "chat_id":    chat_id,
                    "text":       text,
                    "parse_mode": "HTML",
                },
            )
    except Exception as e:
        logger.warning(f"Не удалось отправить сообщение в Telegram {chat_id}: {e}")


# ── Эндпоинты ─────────────────────────────────────────────────

@router.post(
    "/init",
    response_model=TelegramInitResponse,
    summary="Шаг 1: Инициализировать Telegram авторизацию",
)
async def telegram_auth_init(db: AsyncSession = Depends(get_db)):
    """
    Приложение вызывает этот эндпоинт при нажатии кнопки
    «Войти через Telegram». Возвращаем deep-link для открытия бота.
    """
    # Генерируем криптографически случайный state токен
    state = secrets.token_urlsafe(32)

    # Вычисляем время истечения (10 минут)
    expires_at = datetime.now(timezone.utc) + timedelta(minutes=10)

    # Сохраняем сессию ожидания в БД
    session = TelegramAuthSession(
        state      = state,
        confirmed  = False,
        expires_at = expires_at,
    )
    db.add(session)
    await db.flush()

    # Формируем deep-link: t.me/BOT_USERNAME?start=auth_STATE
    deep_link = (
        f"https://t.me/{settings.TELEGRAM_BOT_USERNAME}"
        f"?start=auth_{state}"
    )

    logger.info(f"🔗 Создана Telegram сессия: state={state[:8]}...")
    return TelegramInitResponse(deep_link=deep_link, state=state)


@router.post(
    "/webhook",
    summary="Шаг 2: Webhook от Telegram (вызывается ботом)",
    include_in_schema=False,  # Скрываем из Swagger — внутренний эндпоинт
)
async def telegram_webhook(
    request: Request,
    db: AsyncSession = Depends(get_db),
):
    """
    Telegram отправляет сюда все обновления (сообщения, callback'и).
    Мы обрабатываем только команду /start с параметром auth_STATE.

    Верификация подлинности webhook:
    Telegram добавляет заголовок X-Telegram-Bot-Api-Secret-Token,
    который мы сравниваем с нашим TELEGRAM_WEBHOOK_SECRET.
    """
    # Верификация секрета webhook
    secret_header = request.headers.get("X-Telegram-Bot-Api-Secret-Token", "")
    if settings.TELEGRAM_WEBHOOK_SECRET and not hmac.compare_digest(
        secret_header, settings.TELEGRAM_WEBHOOK_SECRET
    ):
        # Возвращаем 200 чтобы Telegram не ретраил
        return {"ok": True}

    body = await request.json()
    logger.debug(f"Webhook body: {json.dumps(body, ensure_ascii=False)[:200]}")

    # Достаём сообщение (если есть)
    message = body.get("message")
    if not message:
        return {"ok": True}

    text    = message.get("text", "")
    chat    = message.get("chat", {})
    from_   = message.get("from", {})

    chat_id     = chat.get("id")
    tg_id       = str(from_.get("id", ""))
    tg_username = from_.get("username")
    first_name  = from_.get("first_name", "")
    last_name   = from_.get("last_name", "")
    tg_name     = f"{first_name} {last_name}".strip()

    # Обрабатываем только /start auth_STATE
    if not text.startswith("/start auth_"):
        # Обычное сообщение — отвечаем подсказкой
        if text.startswith("/start"):
            await _send_telegram_message(
                chat_id,
                "👋 Привет!\n\nЭтот бот используется для авторизации в VPN приложении.\n"
                "Откройте приложение и нажмите «Войти через Telegram»."
            )
        return {"ok": True}

    # Извлекаем state из команды: /start auth_STATE_TOKEN
    state = text.replace("/start auth_", "").strip()
    if not state:
        return {"ok": True}

    # Ищем сессию в БД
    result = await db.execute(
        select(TelegramAuthSession).where(TelegramAuthSession.state == state)
    )
    auth_session = result.scalar_one_or_none()

    # Проверяем валидность сессии
    if auth_session is None:
        await _send_telegram_message(chat_id, "❌ Ссылка недействительна. Попробуйте войти снова.")
        return {"ok": True}

    if auth_session.confirmed:
        await _send_telegram_message(chat_id, "✅ Вы уже авторизованы в приложении!")
        return {"ok": True}

    now = datetime.now(timezone.utc)
    # Сравниваем aware datetime
    expires = auth_session.expires_at
    if expires.tzinfo is None:
        from datetime import timezone as tz
        expires = expires.replace(tzinfo=tz.utc)

    if now > expires:
        await _send_telegram_message(chat_id, "⏰ Ссылка устарела. Откройте приложение и попробуйте снова.")
        return {"ok": True}

    # Создаём / обновляем пользователя в БД
    user = await _upsert_user(
        db          = db,
        tg_id       = tg_id,
        tg_username = tg_username,
        tg_name     = tg_name,
        remote_ip   = request.client.host if request.client else None,
    )

    # Генерируем JWT токен
    jwt_token = create_access_token(
        user_id = user.user_id,
        extra   = {"auth_method": "telegram", "tg_id": tg_id},
    )

    # Помечаем сессию как подтверждённую
    auth_session.confirmed    = True
    auth_session.user_id      = user.user_id
    auth_session.tg_id        = tg_id
    auth_session.jwt_token    = jwt_token
    auth_session.confirmed_at = now

    await db.flush()

    # Отправляем подтверждение пользователю в Telegram
    await _send_telegram_message(
        chat_id,
        f"✅ <b>Авторизация успешна!</b>\n\n"
        f"Добро пожаловать{', ' + first_name if first_name else ''}!\n"
        f"Вернитесь в приложение — оно подключится автоматически."
    )

    logger.info(f"✅ Telegram авторизация подтверждена: {user.user_id}")
    return {"ok": True}


@router.get(
    "/check",
    response_model=TelegramCheckResponse,
    summary="Шаг 3: Проверить статус авторизации (поллинг)",
)
async def telegram_auth_check(
    state: str,
    db:    AsyncSession = Depends(get_db),
):
    """
    Приложение вызывает этот эндпоинт каждые 2-3 секунды
    пока пользователь проходит авторизацию в Telegram.

    При confirmed=True — возвращаем JWT токен.
    """
    result = await db.execute(
        select(TelegramAuthSession).where(TelegramAuthSession.state == state)
    )
    auth_session = result.scalar_one_or_none()

    if auth_session is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Сессия не найдена")

    # Проверяем истечение срока
    now = datetime.now(timezone.utc)
    expires = auth_session.expires_at
    if expires.tzinfo is None:
        expires = expires.replace(tzinfo=timezone.utc)

    if now > expires and not auth_session.confirmed:
        raise HTTPException(
            status_code=status.HTTP_408_REQUEST_TIMEOUT,
            detail="Время ожидания авторизации истекло. Попробуйте снова.",
        )

    if not auth_session.confirmed:
        return TelegramCheckResponse(confirmed=False)

    # Очищаем JWT из сессии после выдачи (одноразовый pick-up)
    token = auth_session.jwt_token
    auth_session.jwt_token = None  # Уничтожаем после выдачи

    return TelegramCheckResponse(
        confirmed    = True,
        access_token = token,
        user_id      = auth_session.user_id,
    )


@router.post(
    "/set-webhook",
    summary="Зарегистрировать webhook у Telegram (вызвать один раз)",
    include_in_schema=True,
)
async def set_webhook():
    """
    Регистрируем URL нашего сервера как webhook в Telegram.
    Вызвать один раз после деплоя бэкенда.
    """
    webhook_url = f"{settings.TELEGRAM_WEBHOOK_URL}"
    async with httpx.AsyncClient(timeout=10) as client:
        resp = await client.post(
            f"https://api.telegram.org/bot{settings.TELEGRAM_BOT_TOKEN}/setWebhook",
            json={
                "url":          webhook_url,
                "secret_token": settings.TELEGRAM_WEBHOOK_SECRET,
                "allowed_updates": ["message"],
            },
        )
    data = resp.json()
    if data.get("ok"):
        logger.info(f"✅ Telegram webhook установлен: {webhook_url}")
        return {"ok": True, "description": data.get("description")}
    else:
        raise HTTPException(status_code=500, detail=f"Ошибка установки webhook: {data}")
