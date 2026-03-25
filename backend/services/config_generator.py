"""
==============================================================
  services/config_generator.py — Генератор sing-box JSON конфига
  Реальные данные: 72.56.24.230, Reality ключи.
==============================================================
"""

import logging
from typing import Any

logger = logging.getLogger(__name__)

# ── Список доменов для прямого трафика (без VPN) ─────────────

BANKING_DOMAINS = [
    "sberbank.ru", "online.sberbank.ru", "sbol.ru", "sbrf.ru",
    "tinkoff.ru", "tcs.ru",
    "vtb.ru", "vtb24.ru",
    "alfabank.ru", "alfa-bank.ru",
    "raiffeisen.ru",
    "gazprombank.ru", "gpb.ru",
    "rshb.ru", "psbank.ru", "mtsbank.ru", "pochtabank.ru",
    "mkb.ru", "sovcombank.ru", "uralsib.ru", "otkritie.ru",
    "unicreditbank.ru", "rosbank.ru", "homecredit.ru",
    "mir.ru", "nspk.ru", "sbp.ru", "qiwi.com", "yoomoney.ru",
]

GOV_DOMAINS = [
    "gosuslugi.ru", "mos.ru", "nalog.ru", "nalog.gov.ru",
    "pfr.gov.ru", "sfr.gov.ru", "cbr.ru", "mfc.ru",
    "egrul.nalog.ru", "fss.ru", "rosreestr.gov.ru",
    "zakupki.gov.ru", "kremlin.ru", "government.ru",
    "mvd.ru", "rkn.gov.ru",
]

RU_SERVICES = [
    "ozon.ru", "wildberries.ru", "avito.ru", "cian.ru", "domclick.ru",
    "banki.ru", "sravni.ru",
    "yandex.ru", "yandex.com", "ya.ru",
    "mail.ru", "vk.com", "ok.ru",
    "2gis.ru", "hh.ru", "superjob.ru",
]

ALL_DIRECT_DOMAINS = BANKING_DOMAINS + GOV_DOMAINS + RU_SERVICES


class SingBoxConfigGenerator:

    def generate(self, node: dict, user_id: str) -> dict[str, Any]:
        logger.info(f"Генерация конфига: пользователь={user_id}, нода={node['tag']} ({node['host']})")
        return {
            "log":       self._log(),
            "dns":       self._dns(),
            "inbounds":  self._inbounds(),
            "outbounds": self._outbounds(node),
            "route":     self._route(),
        }

    @staticmethod
    def _log() -> dict:
        return {"level": "warn", "timestamp": True}

    @staticmethod
    def _dns() -> dict:
        return {
            "servers": [
                {
                    "tag":              "dns-proxy",
                    "address":          "https://1.1.1.1/dns-query",
                    "address_resolver": "dns-direct",
                    "detour":           "proxy",
                },
                {
                    "tag":     "dns-direct",
                    "address": "https://dns.yandex.ru/dns-query",
                    "detour":  "direct",
                },
                {"tag": "dns-local", "address": "local", "detour": "direct"},
            ],
            "rules": [
                {"domain_suffix": [".ru", ".рф", ".su"], "server": "dns-direct"},
                {"domain": ALL_DIRECT_DOMAINS,           "server": "dns-direct"},
                {"ip_is_private": True,                  "server": "dns-local"},
            ],
            "final":    "dns-proxy",
            "strategy": "ipv4_only",
        }

    @staticmethod
    def _inbounds() -> list:
        return [
            {
                "type":                       "tun",
                "tag":                        "tun-in",
                "inet4_address":              "172.19.0.1/30",
                "inet6_address":              "fdfe:dcba:9876::1/126",
                "mtu":                        9000,
                "auto_route":                 True,
                "strict_route":               True,
                "stack":                      "system",
                "sniff":                      True,
                "sniff_override_destination": True,
                "domain_strategy":            "ipv4_only",
            },
            {
                "type":        "socks",
                "tag":         "socks-in",
                "listen":      "127.0.0.1",
                "listen_port": 10808,
                "sniff":       True,
            },
        ]

    @staticmethod
    def _outbounds(node: dict) -> list:
        """
        VLESS-Reality исходящий с данными нашей ноды.
        Все поля заполняются из параметров node (берутся из БД/ENV).
        """
        return [
            {
                "type":        "vless",
                "tag":         "proxy",
                "server":      node["host"],        # 72.56.24.230
                "server_port": node["port"],         # 443
                "uuid":        node["uuid"],
                "flow":        "xtls-rprx-vision",
                "tls": {
                    "enabled":     True,
                    "server_name": node["sni"],      # www.microsoft.com
                    "utls": {
                        "enabled":     True,
                        "fingerprint": "chrome",
                    },
                    "reality": {
                        "enabled":    True,
                        "public_key": node["public_key"],   # azk0yUJJ...
                        "short_id":   node["short_id"],     # 34bcf6b5bfea
                    },
                },
                "multiplex": {
                    "enabled":         True,
                    "protocol":        "h2mux",
                    "max_connections": 4,
                    "min_streams":     4,
                    "padding":         False,
                },
            },
            {"type": "direct", "tag": "direct"},
            {"type": "block",  "tag": "block"},
            {"type": "dns",    "tag": "dns-out"},
        ]

    @staticmethod
    def _route() -> dict:
        return {
            "rules": [
                {"protocol": "dns",                           "outbound": "dns-out"},
                {"ip_is_private": True,                       "outbound": "direct"},
                {"rule_set": ["geosite-category-ads-all"],    "outbound": "block"},
                {"domain":   ALL_DIRECT_DOMAINS,              "outbound": "direct"},
                {"domain_suffix": [".ru",".рф",".su",".москва",".дети"], "outbound": "direct"},
                {"rule_set": ["geoip-ru"],                    "outbound": "direct"},
                {"rule_set": ["geosite-ru"],                  "outbound": "direct"},
            ],
            "final": "proxy",
            "rule_set": [
                {
                    "tag": "geoip-ru", "type": "remote", "format": "binary",
                    "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs",
                    "download_detour": "direct", "update_interval": "7d",
                },
                {
                    "tag": "geosite-ru", "type": "remote", "format": "binary",
                    "url": "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-ru.srs",
                    "download_detour": "direct", "update_interval": "7d",
                },
                {
                    "tag": "geosite-category-ads-all", "type": "remote", "format": "binary",
                    "url": "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs",
                    "download_detour": "proxy", "update_interval": "7d",
                },
            ],
        }
