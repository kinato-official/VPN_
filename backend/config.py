from functools import lru_cache
from typing import List

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    # ── Домен ─────────────────────────────────────────────────
    DOMAIN:          str = "myvpn-api.duckdns.org"
    APP_BACKEND_URL: str = "xxxxxxxxxxxxxxxx"

    # ── JWT ───────────────────────────────────────────────────
    JWT_SECRET_KEY:  str = "dev-insecure-key-replace-in-prod"
    JWT_ALGORITHM:   str = "HS256"
    JWT_EXPIRE_DAYS: int = 30

    # ── Telegram ──────────────────────────────────────────────
    TELEGRAM_BOT_TOKEN:      str = "xxxxxxxxxxxxxxxxxxxxxxxxx"
    TELEGRAM_WEBHOOK_SECRET: str = "dev-webhook-secret"
    TELEGRAM_BOT_USERNAME:   str = "your_bot_username"

    @property
    def TELEGRAM_WEBHOOK_URL(self) -> str:
        """URL всегда строится из домена — не из ручного поля."""
        return f"{self.APP_BACKEND_URL}/api/v1/auth/telegram/webhook"

    # ── Email OTP ─────────────────────────────────────────────
    SMTP_HOST:           str = "smtp.gmail.com"
    SMTP_PORT:           int = 587
    SMTP_USER:           str = ""
    SMTP_PASSWORD:       str = ""
    OTP_EXPIRE_MINUTES:  int = 5

    # ── База данных ───────────────────────────────────────────
    DATABASE_URL: str = "sqlite+aiosqlite:///./vpn_app.db"

    # ── Redis ─────────────────────────────────────────────────
    REDIS_URL: str = "redis://localhost:6379/0"

    # ── VPN Ноды ──────────────────────────────────────────────
    VPN_NODES: str = (
        "node-main|xx.xx.xx.xxx|xxx|PLACEHOLDER-UUID|"
        "www.microsoft.com|azk0yUJJOA4SgDAZ7v4LcLIsA0nZ3fYjUAlVmxFC4kg|34bcf6b5bfea"
    )

    # ── 3X-UI ─────────────────────────────────────────────────
    XRAY_UI_BASE_URL: str = "http://xx.xx.xx.xxx:xxxxx/xxxxxxxxxxxxxxx"
    XRAY_UI_USERNAME: str = "admin"
    XRAY_UI_PASSWORD: str = ""

    # ── Мониторинг ────────────────────────────────────────────
    HEALTH_CHECK_INTERVAL_SECONDS: int = 60
    HEALTH_CHECK_TIMEOUT_SECONDS:  int = 8
    ADMIN_TELEGRAM_CHAT_ID:        str = ""

    # ── Сервер ────────────────────────────────────────────────
    # После настройки Nginx: слушаем только localhost
    SERVER_HOST: str = "127.0.0.1"
    SERVER_PORT: int = 8000

    def get_vpn_nodes(self) -> List[dict]:
        nodes = []
        for idx, raw in enumerate(self.VPN_NODES.split(";")):
            raw = raw.strip()
            if not raw:
                continue
            parts = raw.split("|")
            if len(parts) != 7:
                continue
            tag, host, port_str, uuid, sni, public_key, short_id = parts
            nodes.append({
                "tag":                  tag.strip(),
                "host":                 host.strip(),
                "port":                 int(port_str.strip()),
                "uuid":                 uuid.strip(),
                "sni":                  sni.strip(),
                "public_key":           public_key.strip(),
                "short_id":             short_id.strip(),
                "priority":             idx + 1,
                "healthy":              True,
                "active":               True,
                "consecutive_failures": 0,
                "last_check":           None,
                "latency_ms":           None,
            })
        return nodes


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
