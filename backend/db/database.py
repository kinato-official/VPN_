"""
==============================================================
  db/database.py — SQLAlchemy async подключение + модели
  База данных: SQLite для MVP (файл vpn_app.db)
==============================================================
"""

from datetime import datetime

from sqlalchemy import Boolean, Column, DateTime, Integer, String, Text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase

from config import settings

# Async движок SQLite
engine = create_async_engine(
    settings.DATABASE_URL,
    echo=False,           # True для отладки SQL запросов
    connect_args={"check_same_thread": False},
)

# Фабрика сессий
AsyncSessionLocal = async_sessionmaker(
    bind=engine,
    class_=AsyncSession,
    expire_on_commit=False,
    autoflush=False,
    autocommit=False,
)


class Base(DeclarativeBase):
    pass


# ── Модели таблиц ─────────────────────────────────────────────

class User(Base):
    """
    Таблица пользователей VPN сервиса.
    Создаётся при первой успешной авторизации.
    """
    __tablename__ = "users"

    id          = Column(Integer, primary_key=True, autoincrement=True)
    # Уникальный идентификатор (tg_12345678 или email_abc123)
    user_id     = Column(String(64), unique=True, nullable=False, index=True)
    # Метод авторизации: "telegram" или "email"
    auth_method = Column(String(16), nullable=False)

    # Данные Telegram
    tg_id       = Column(String(32), nullable=True, unique=True, index=True)
    tg_username = Column(String(64), nullable=True)
    tg_name     = Column(String(128), nullable=True)

    # Данные Email
    email       = Column(String(256), nullable=True, unique=True, index=True)

    # Флаги доступа
    is_active   = Column(Boolean, default=True, nullable=False)
    is_banned   = Column(Boolean, default=False, nullable=False)

    # Временные метки
    created_at  = Column(DateTime, default=datetime.utcnow, nullable=False)
    last_seen   = Column(DateTime, default=datetime.utcnow, nullable=False)
    last_ip     = Column(String(45), nullable=True)  # IPv4/IPv6

    def __repr__(self) -> str:
        return f"<User {self.user_id} ({self.auth_method})>"


class TelegramAuthSession(Base):
    """
    Временная сессия ожидания Telegram авторизации.

    Поток:
    1. Приложение запрашивает deep-link → создаётся эта запись со state токеном
    2. Пользователь переходит в Telegram → бот подтверждает через webhook
    3. Webhook обновляет эту запись: confirmed=True, user_id заполнен
    4. Приложение поллит /auth/telegram/check?state=... → получает JWT
    """
    __tablename__ = "telegram_auth_sessions"

    id           = Column(Integer, primary_key=True, autoincrement=True)
    # Уникальный state токен для идентификации сессии
    state        = Column(String(64), unique=True, nullable=False, index=True)
    # Заполняется после подтверждения ботом
    user_id      = Column(String(64), nullable=True)
    tg_id        = Column(String(32), nullable=True)
    # Статус подтверждения
    confirmed    = Column(Boolean, default=False, nullable=False)
    # JWT токен (записывается при подтверждении, приложение заберёт его)
    jwt_token    = Column(Text, nullable=True)

    created_at   = Column(DateTime, default=datetime.utcnow, nullable=False)
    confirmed_at = Column(DateTime, nullable=True)
    # Сессия действительна 10 минут
    expires_at   = Column(DateTime, nullable=False)


# ── Утилиты ───────────────────────────────────────────────────

async def create_tables():
    """Создаём все таблицы при старте приложения (если не существуют)"""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)


async def get_db() -> AsyncSession:
    """FastAPI Depends зависимость — выдаёт сессию БД"""
    async with AsyncSessionLocal() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise
        finally:
            await session.close()
