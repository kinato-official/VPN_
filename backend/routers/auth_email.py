"""
==============================================================
  routers/auth_email.py — Email OTP авторизация

  Поток:
  1. POST /auth/email/send  — генерируем 6-значный код,
     сохраняем в Redis с TTL 5 минут, отправляем на email
  2. POST /auth/email/verify — сверяем код, выдаём JWT
==============================================================
"""

import hashlib
import hmac
import logging
import random
import string

import redis.asyncio as aioredis
from aiosmtplib import SMTP
from email.mime.text import MIMEText
from email.mime.multipart import MIMEMultipart
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from pydantic import BaseModel, EmailStr
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from config import settings
from db.database import User, get_db
from services.jwt_service import create_access_token

logger = logging.getLogger(__name__)
router = APIRouter()

# Redis клиент (lazy инициализация)
_redis: aioredis.Redis | None = None


def get_redis() -> aioredis.Redis:
    global _redis
    if _redis is None:
        _redis = aioredis.from_url(settings.REDIS_URL, decode_responses=True)
    return _redis


# ── Pydantic схемы ────────────────────────────────────────────

class EmailSendRequest(BaseModel):
    email: EmailStr


class EmailVerifyRequest(BaseModel):
    email: EmailStr
    code:  str


class AuthResponse(BaseModel):
    access_token:    str
    token_type:      str = "bearer"
    expires_in_days: int = 30
    user_id:         str


# ── Вспомогательные функции ───────────────────────────────────

def _generate_otp(length: int = 6) -> str:
    """Генерируем случайный числовой OTP"""
    return "".join(random.choices(string.digits, k=length))


async def _send_otp_email(to_email: str, otp: str) -> None:
    """
    Отправляем красивое HTML письмо с OTP кодом через SMTP.
    Использует aiosmtplib для асинхронной отправки.
    """
    if not settings.SMTP_USER or not settings.SMTP_PASSWORD:
        # В dev режиме — просто логируем код
        logger.warning(f"📧 [DEV] OTP для {to_email}: {otp}")
        return

    # HTML шаблон письма
    html_body = f"""
    <html><body style="font-family: sans-serif; background: #0a0a0f; color: #e2e8f0; padding: 40px;">
      <div style="max-width: 480px; margin: 0 auto; background: #12121a;
                  border: 1px solid #2a2a3a; border-radius: 16px; padding: 32px;">
        <h2 style="color: #3b82f6; margin-top: 0;">Код для входа в VPN</h2>
        <p style="color: #94a3b8;">Используйте этот код для авторизации:</p>
        <div style="font-size: 36px; font-weight: 800; letter-spacing: 8px;
                    color: #3b82f6; text-align: center; padding: 24px 0;">
          {otp}
        </div>
        <p style="color: #475569; font-size: 13px;">
          Код действителен {settings.OTP_EXPIRE_MINUTES} минут.<br>
          Если вы не запрашивали этот код — проигнорируйте письмо.
        </p>
      </div>
    </body></html>
    """

    msg = MIMEMultipart("alternative")
    msg["Subject"] = f"Ваш код: {otp}"
    msg["From"]    = settings.SMTP_USER
    msg["To"]      = to_email
    msg.attach(MIMEText(html_body, "html"))

    smtp = SMTP(
        hostname  = settings.SMTP_HOST,
        port      = settings.SMTP_PORT,
        use_tls   = False,
        start_tls = True,
    )
    await smtp.connect()
    await smtp.login(settings.SMTP_USER, settings.SMTP_PASSWORD)
    await smtp.send_message(msg)
    await smtp.quit()


async def _upsert_email_user(
    db: AsyncSession,
    email: str,
    remote_ip: str | None = None,
) -> User:
    """Создаём или обновляем пользователя по email"""
    email_hash = hashlib.sha256(email.encode()).hexdigest()[:12]
    user_id    = f"email_{email_hash}"

    result = await db.execute(select(User).where(User.email == email))
    user = result.scalar_one_or_none()

    if user is None:
        user = User(
            user_id     = user_id,
            auth_method = "email",
            email       = email,
            is_active   = True,
            last_ip     = remote_ip,
        )
        db.add(user)
        logger.info(f"✅ Новый пользователь Email: {user_id}")
    else:
        from datetime import datetime, timezone
        user.last_seen = datetime.now(timezone.utc)
        user.last_ip   = remote_ip
        logger.info(f"🔄 Повторный вход Email: {user_id}")

    await db.flush()
    return user


# ── Эндпоинты ─────────────────────────────────────────────────

@router.post("/send", summary="Отправить OTP код на email")
async def send_otp(request: Request, body: EmailSendRequest):
    """
    Генерируем 6-значный OTP и сохраняем в Redis с TTL.
    Ограничение: не более 3 запросов в час с одного email
    (защита от спама — проверяем счётчик в Redis).
    """
    redis = get_redis()
    email = str(body.email).lower().strip()

    # Защита от спама: проверяем счётчик запросов
    rate_key = f"otp_rate:{email}"
    attempts = await redis.get(rate_key)
    if attempts and int(attempts) >= 3:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Слишком много запросов. Подождите 1 час.",
        )

    # Генерируем и сохраняем OTP
    otp     = _generate_otp()
    otp_key = f"otp:{email}"
    ttl     = timedelta(minutes=settings.OTP_EXPIRE_MINUTES)

    await redis.setex(otp_key, ttl, otp)

    # Увеличиваем счётчик (сбрасывается через час)
    pipe = redis.pipeline()
    pipe.incr(rate_key)
    pipe.expire(rate_key, 3600)
    await pipe.execute()

    # Отправляем письмо
    try:
        await _send_otp_email(email, otp)
    except Exception as e:
        logger.error(f"Ошибка отправки OTP на {email}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Не удалось отправить письмо. Проверьте email и попробуйте снова.",
        )

    logger.info(f"📧 OTP отправлен: {email}")
    return {
        "message":            f"Код отправлен на {email}",
        "expires_in_minutes": settings.OTP_EXPIRE_MINUTES,
    }


@router.post("/verify", response_model=AuthResponse, summary="Проверить OTP и получить JWT")
async def verify_otp(
    request: Request,
    body: EmailVerifyRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Сверяем OTP из Redis с введённым пользователем.
    При совпадении: создаём пользователя в БД, выдаём JWT.
    """
    redis = get_redis()
    email   = str(body.email).lower().strip()
    otp_key = f"otp:{email}"

    stored_otp = await redis.get(otp_key)
    if not stored_otp:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Код истёк или не существует. Запросите новый.",
        )

    # Безопасное сравнение (защита от timing attacks)
    if not hmac.compare_digest(stored_otp, body.code.strip()):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Неверный код. Проверьте и попробуйте снова.",
        )

    # Удаляем использованный OTP — он одноразовый
    await redis.delete(otp_key)

    # Создаём / обновляем пользователя
    user = await _upsert_email_user(
        db        = db,
        email     = email,
        remote_ip = request.client.host if request.client else None,
    )

    # Выдаём JWT
    token = create_access_token(
        user_id = user.user_id,
        extra   = {"auth_method": "email"},
    )

    return AuthResponse(access_token=token, user_id=user.user_id)
