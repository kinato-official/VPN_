"""
==============================================================
  services/jwt_service.py — Утилиты JWT токенов
==============================================================
"""

from datetime import datetime, timedelta, timezone

import jwt
from fastapi import HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from config import settings

security = HTTPBearer()


def create_access_token(user_id: str, extra: dict | None = None) -> str:
    """Создаём подписанный JWT токен для пользователя"""
    now = datetime.now(timezone.utc)
    payload = {
        "sub":  user_id,
        "iat":  now,
        "exp":  now + timedelta(days=settings.JWT_EXPIRE_DAYS),
        "type": "vpn_access",
    }
    if extra:
        payload.update(extra)
    return jwt.encode(payload, settings.JWT_SECRET_KEY, algorithm=settings.JWT_ALGORITHM)


def decode_token(token: str) -> dict:
    """
    Декодируем и верифицируем JWT токен.
    Бросает HTTPException 401 при любой проблеме.
    """
    try:
        payload = jwt.decode(
            token,
            settings.JWT_SECRET_KEY,
            algorithms=[settings.JWT_ALGORITHM],
        )
        if payload.get("type") != "vpn_access":
            raise ValueError("Неверный тип токена")
        return payload
    except jwt.ExpiredSignatureError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Токен истёк. Войдите снова.",
            headers={"WWW-Authenticate": "Bearer"},
        )
    except (jwt.InvalidTokenError, ValueError) as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Недействительный токен: {e}",
            headers={"WWW-Authenticate": "Bearer"},
        )


async def get_current_user(
    credentials: HTTPAuthorizationCredentials = security,  # type: ignore[assignment]
) -> dict:
    """FastAPI Depends зависимость — проверяет Bearer токен, возвращает payload"""
    return decode_token(credentials.credentials)
