"""
==============================================================
  services/health_monitor.py — Мониторинг VPN нод
  Проверяет TCP доступность 72.56.24.230:443 каждые 60 секунд.
==============================================================
"""

import asyncio
import logging
import time
from datetime import datetime, timezone
from typing import Optional

import httpx

from config import settings

logger = logging.getLogger(__name__)


class NodeHealthMonitor:

    def __init__(self):
        self.nodes: list[dict] = settings.get_vpn_nodes()
        self._lock = asyncio.Lock()
        logger.info(f"Монитор инициализирован: {len(self.nodes)} нод(ы)")

    def get_active_node(self) -> Optional[dict]:
        """Возвращает первую здоровую ноду по приоритету"""
        healthy = [n for n in self.nodes if n.get("healthy") and n.get("active")]
        if not healthy:
            logger.error("⚠️ Все ноды недоступны, возвращаем первую как fallback")
            return self.nodes[0] if self.nodes else None
        return sorted(healthy, key=lambda n: n.get("priority", 99))[0]

    async def check_node(self, node: dict) -> bool:
        t0 = time.monotonic()
        try:
            reader, writer = await asyncio.wait_for(
                asyncio.open_connection(node["host"], node["port"]),
                timeout=settings.HEALTH_CHECK_TIMEOUT_SECONDS,
            )
            writer.close()
            await writer.wait_closed()
            node["latency_ms"] = int((time.monotonic() - t0) * 1000)
            node["last_check"] = datetime.now(timezone.utc).isoformat()
            logger.info(f"✅ [{node['tag']}] {node['host']}:{node['port']} — {node['latency_ms']}ms")
            return True
        except Exception as e:
            node["latency_ms"] = None
            node["last_check"] = datetime.now(timezone.utc).isoformat()
            logger.warning(f"❌ [{node['tag']}] {node['host']}:{node['port']} — {type(e).__name__}")
            return False

    async def start_monitoring(self):
        logger.info(f"Цикл мониторинга запущен (интервал: {settings.HEALTH_CHECK_INTERVAL_SECONDS}с)")
        while True:
            try:
                await self._run_checks()
            except Exception as e:
                logger.error(f"Ошибка мониторинга: {e}")
            await asyncio.sleep(settings.HEALTH_CHECK_INTERVAL_SECONDS)

    async def _run_checks(self):
        results = await asyncio.gather(
            *[self.check_node(n) for n in self.nodes],
            return_exceptions=True,
        )
        async with self._lock:
            for node, ok in zip(self.nodes, results):
                is_ok = ok if isinstance(ok, bool) else False
                if is_ok:
                    node["consecutive_failures"] = 0
                    node["healthy"] = True
                else:
                    node["consecutive_failures"] = node.get("consecutive_failures", 0) + 1
                    if node["consecutive_failures"] >= 3:
                        if node.get("healthy"):
                            logger.error(f"🚨 [{node['tag']}] заблокирована после 3 сбоев!")
                            await self._notify_admin(node)
                        node["healthy"] = False

    async def _notify_admin(self, node: dict):
        if not settings.ADMIN_TELEGRAM_CHAT_ID or not settings.TELEGRAM_BOT_TOKEN:
            return
        msg = (
            f"🚨 <b>VPN нода заблокирована!</b>\n"
            f"Тег: {node['tag']}\n"
            f"Хост: {node['host']}:{node['port']}\n"
            f"Время: {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')}"
        )
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                await client.post(
                    f"https://api.telegram.org/bot{settings.TELEGRAM_BOT_TOKEN}/sendMessage",
                    json={"chat_id": settings.ADMIN_TELEGRAM_CHAT_ID, "text": msg, "parse_mode": "HTML"},
                )
        except Exception as e:
            logger.error(f"Не удалось уведомить администратора: {e}")
