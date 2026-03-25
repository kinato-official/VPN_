"""
==============================================================
  routers/vpn_config.py — Защищённая выдача VPN конфига
  GET /vpn/config — только для авторизованных (JWT Bearer)
==============================================================
"""

import logging

from fastapi import APIRouter, Depends, HTTPException, status, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from db.database import User, get_db
from services.jwt_service import get_current_user
from services.health_monitor import NodeHealthMonitor
from services.config_generator import SingBoxConfigGenerator

logger = logging.getLogger(__name__)
router = APIRouter()

# Синглтоны — создаются при первом запросе и переиспользуются
_monitor   = NodeHealthMonitor()
_generator = SingBoxConfigGenerator()


@router.get("/config", summary="Получить персональный sing-box конфиг")
async def get_vpn_config(
    request:       Request,
    token_payload: dict          = Depends(get_current_user),
    db:            AsyncSession  = Depends(get_db),
):
    """
    Возвращает полный sing-box JSON конфиг.

    Требует: Authorization: Bearer <JWT>

    Логика:
    1. JWT верифицируется зависимостью get_current_user
    2. Проверяем, что пользователь активен и не забанен
    3. Берём текущую здоровую ноду от health monitor
    4. Генерируем sing-box JSON и возвращаем

    Конфиг не хранится в приложении — только скачивается перед Connect.
    """
    user_id = token_payload.get("sub", "unknown")

    # Проверяем пользователя в БД
    result = await db.execute(select(User).where(User.user_id == user_id))
    user = result.scalar_one_or_none()

    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Пользователь не найден. Войдите снова.",
        )
    if user.is_banned:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Аккаунт заблокирован. Обратитесь в поддержку.",
        )
    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Аккаунт деактивирован.",
        )

    # Получаем активную ноду
    node = _monitor.get_active_node()
    if node is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Все серверы временно недоступны. Попробуйте через несколько минут.",
        )

    # Генерируем конфиг
    config = _generator.generate(node=node, user_id=user_id)

    # Обновляем last_seen пользователя
    from datetime import datetime, timezone
    user.last_seen = datetime.now(timezone.utc)
    user.last_ip   = request.client.host if request.client else None

    logger.info(f"📤 Конфиг выдан: {user_id} → нода {node['tag']}")
    return config


@router.get("/nodes/status", summary="Статус нод (debug)")
async def nodes_status(token_payload: dict = Depends(get_current_user)):
    """Статус всех нод — только для авторизованных"""
    return {
        "nodes": [
            {
                "tag":      n["tag"],
                "host":     n["host"],
                "port":     n["port"],
                "healthy":  n.get("healthy"),
                "latency":  n.get("latency_ms"),
                "failures": n.get("consecutive_failures", 0),
                "checked":  n.get("last_check"),
            }
            for n in _monitor.nodes
        ],
        "active": _monitor.get_active_node()["tag"] if _monitor.get_active_node() else None,
    }
