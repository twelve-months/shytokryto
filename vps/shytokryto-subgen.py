#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Universal zero-dependency sing-box 1.14+ & Mihomo Meta profile generator for shytokryto.

Runs both:
  1) On VPS (via systemd timer `shytokryto-subgen.timer` reading `/etc/shytokryto/subgen.json`)
     to serve auto-updating Remote Profiles (`/sub-<token>/sing-box.json` & `mihomo.yaml`)
     over Caddy HTTPS for iOS / Android / Apple TV / Mac.
  2) Locally on macOS (reading `~/Library/Application Support/shytokryto/config_state.json`
     + optional `secrets_runtime.json` overlay) to generate local `sing-box.json` / `mihomo.yaml`
     and standalone mobile/TV export files.

Supports Schema v2:
  - Profiles (`profiles` + `activeProfileId`, flattening active profile while preserving root VPS fields)
  - Secrets runtime overlay (`secrets_runtime.json`)
  - Multi-subscription (`subscriptions` + `subUrlsById`, per-sub cache, collision suffixing, status rollup)
  - Simultaneous directions (`RU`, `BY`, `AZ`) & per-direction `forbidDirectByDirection`
  - Canonical `VPS` naming + legacy `Proxy AZ` tag normalization
  - Clash API Bearer secret + loopback CORS lock
  - Zero-leak `vpn_only` stripping of all VPS fields

Never prints secret values to stdout/stderr.
"""
import argparse
import base64
import concurrent.futures
import copy
import hashlib
import ipaddress
import json
import os
import pathlib
import re
import shutil
import socket
import ssl
import subprocess
import sys
import time
import urllib.parse
import urllib.request

SUPPORTED_DIRECTIONS = ("RU", "BY", "AZ")

LEGACY_ROUTE_TAG_MAP = {
    "Proxy AZ": "VPS",
    "Proxy AZ (Hysteria2)": "VPS (Hysteria2)",
    "VPN Авто → Proxy AZ": "VPN Авто → VPS",
    "VPN Ручной → Proxy AZ": "VPN Ручной → VPS",
    "VPN Авто (AZ)": "VPN Авто (VPS)",
    "VPN Белые списки Авто": "VPN (БС) Авто",
    "VPN (БС) → VPS": "VPN (БС) Авто → VPS",
}

VPS_SECRET_FIELDS = (
    "serverIp",
    "uuid",
    "publicKey",
    "shortId",
    "hy2Password",
    "serverName",
    "savedCustomSniDomain",
    "foreignSniDomain",
    "sniFallbackDomain",
    "fallbackVisionPort",
    "xhttpPath",
    "panelPort",
    "panel3xuiPath",
    "panel3xuiUsername",
    "panel3xuiPassword",
    "remoteSingBoxUrl",
    "remoteMihomoUrl",
    "rulesBaseUrl",
)

OVERLAY_SECRET_STR_KEYS = (
    "uuid",
    "publicKey",
    "shortId",
    "hy2Password",
    "vpnSubUrl",
    "remoteSingBoxUrl",
    "panel3xuiPath",
    "clashApiSecret",
)

EXCLUDE_PATTERN = (
    r"(?i)Ukraine|Украин|Киев|Kyiv|Kiev|Україн|Київ|乌克兰|🇺🇦|\bUA\b|"
    r"Осталось\s*:|Истекает\s*:|Тариф\s*:|Подписка\s*:|Traffic\s*:|Expire\s*:|Remaining\s*:|t\.me/|https?://|网站|剩余|过期|"
    r"подписка\s+не\s*активн|подписка\s+истекл|subscription\s+inactive|subscription\s+expired|account\s+disabled|"
    r"не\s+поддержива|not\s+supported|unsupported\s+app|app\s+not\s+supported|update\s+your\s+app"
)
EXCLUDE_RE = re.compile(EXCLUDE_PATTERN)

TORRENT_NODE_PATTERN = r"(?i)\b(?:torrent|p2p)\b|торрент"
TORRENT_NODE_RE = re.compile(TORRENT_NODE_PATTERN)

TORRENT_PROCESS_NAMES = (
    "qBittorrent", "qbittorrent", "qbittorrent-nox",
    "Transmission", "transmission-daemon", "transmission-cli", "transmission-gtk", "transmission-qt",
    "uTorrent", "uTorrent Web", "utweb",
    "BitTorrent", "BitTorrent Web",
    "WebTorrent", "WebTorrent Helper", "aria2c",
    "Deluge", "deluged", "deluge-gtk",
    "BiglyBT", "Vuze", "Folx", "Motrix", "Tribler", "FrostWire", "Tixati", "PicoTorrent",
    "rTorrent", "rtorrent", "Flood",
    "TorrServer", "torrserver",
    "Ace Link", "acestream", "acestreamengine", "ace_engine",
    "Stremio", "stremio", "stremio-runtime", "stremio-service",
    "Zona", "MediaGet", "mediaget",
)
TORRENT_DESKTOP_PATH_REGEX = (
    r"(?i)(?:^|[/\\])(?:[^/\\]*(?:torrent|torrserv|acestream|biglybt|vuze|frostwire|stremio|mediaget|tribler|tixati|motrix)"
    r"|ace\s*link\.app|zona\.app)"
)
TORRENT_DESKTOP_PROC_REGEX_MH = (
    r"(?i)torrent|torrserv|acestream|biglybt|vuze|frostwire|stremio|mediaget|tribler|tixati|motrix|zona|ace\s*link"
)
TORRENT_ANDROID_PACKAGES = (
    "ru.yourok.torrserve",
    "ru.yourok.torrserve.df",
    "com.delphicoder.flud",
    "com.delphicoder.flud.paid",
    "com.delphicoder.flud2",
    "org.proninyaroslav.libretorrent",
    "com.utorrent.client",
    "com.utorrent.client.pro",
    "com.utorrent.web",
    "com.bittorrent.client",
    "com.bittorrent.client.pro",
    "hu.tagsoft.ttorrent.lite",
    "hu.tagsoft.ttorrent.pro",
    "hu.tagsoft.ttorrent.noads",
    "com.mobilityflow.torrent",
    "com.mobilityflow.torrent.pro",
    "com.biglybt.android.client",
    "com.vuze.torrent.downloader",
    "com.frostwire.android",
    "com.stremio.one",
    "org.acestream.node",
    "org.acestream.core",
    "org.acestream.core.atv",
    "org.acestream.media",
    "org.acestream.media.atv",
    "org.acestream.engine",
    "ru.zona",
    "ru.zona.android",
    "mobi.zona.lite",
    "com.mediaget.android",
    "co.we.torrent",
    "com.wetorrent.app",
    "intelligems.torrdroid",
    "com.teeonsoft.ztorrent",
    "com.teeonsoft.ztorrent.pro",
)
TORRENT_ANDROID_PACKAGE_REGEX = (
    r"(?i)(?:torrent|torrserve|acestream|biglybt|vuze|frostwire|stremio|mediaget|torrdroid)"
)
# DHT bootstrap hosts + public & RuNet tracker/announce endpoints ONLY (never web portals like rutracker.org/rutor.info)
TORRENT_TRACKER_DOMAINS = (
    # BitTorrent DHT bootstrap nodes
    "router.bittorrent.com",
    "dht.transmissionbt.com",
    "router.utorrent.com",
    "dht.aelitis.com",
    "dht.libtorrent.org",
    "dht.anacrolix.link",
    "dht.wifi.pps.jsr",
    "router.bitcomet.com",
    "dht.bitcomet.com",
    "router.silotis.us",
    # RuNet & CIS trackers (strictly tracker/announce hosts)
    "t-ru.org",
    "bt.rutor.org",
    "bt.rutor.is",
    "bt.firebit.org",
    "bt.kinozal.tv",
    "bt.kinozal.me",
    "bt.nnm-club.info",
    "bt.nnm-club.me",
    "bt.nnmclub.to",
    "bt.tapochek.net",
    "bt.rustorka.com",
    "retracker.hq.ertelecom.ru",
    "retracker.lanta-net.ru",
    "retracker.ip.ncnet.ru",
    "retracker.mgts.by",
    "retracker.hotplug.ru",
    "retracker.krs-ix.ru",
    "retracker.spark-rostov.ru",
    "retracker.netbynet.ru",
    "retracker.sevstar.net",
    "retracker01-msk-virt.corbina.net",
    # Global public trackers & AceStream P2P trackers
    "opentrackr.org",
    "openbittorrent.com",
    "publicbt.com",
    "explodie.org",
    "exodus.desync.com",
    "open.stealth.si",
    "internetwarriors.net",
    "cyberia.is",
    "opentor.net",
    "opentor.org",
    "open.demonii.com",
    "open.demonoid.ch",
    "p4p.arenabg.com",
    "tr.cili001.com",
    "t.nyaatracker.com",
    "open.acgnxtracker.com",
    "nyaa.tracker.wf",
    "open.dstud.io",
    "utracker.ghostchu-services.top",
    "t.acestream.net",
    "peer.acestream.net",
    "api.acestream.me",
    "tracker.acestream.me",
)
TORRENT_TRACKER_REGEX = (
    r"(?i)(?:^|\.)(?:tracker\d*|tracker-udp|retracker\d*|announce\d*|bt\d+|dht\d*|udp-tracker|publictracker|bittorrent|opentracker)\."
)
TORRENT_SAFE_TRACKER_EXCLUSIONS = (
    "tracker.yandex.ru",
    "tracker.yandex.net",
    "tracker.vk.com",
    "tracker.tbank.ru",
    "tracker.wildberries.ru",
    "tracker.cdek.ru",
    "tracker.ozon.ru",
    "tracker.avito.ru",
    "tracker.sberbank.ru",
    "tracker.gg",
    "tracker.debian.org",
    "tracker.archlinux.org",
    "tracker.ubuntu.com",
    "tracker.fedoraproject.org",
    "tracker.mozilla.org",
    "tracker.moodle.org",
    "tracker.gitlab.com",
)
TORRENT_PORT_RANGE_SB = "6881:6999"
TORRENT_PORT_RANGE_MH = "6881-6999"
TORRENT_EXTRA_PORTS = (8621, 51413)

RU_PATTERN = (
    r"(?i)Россия|Russia|Москва|Moscow|Санкт-Петербург|Saint[\s-]?Petersburg|\bSPB\b|"
    r"Новосибирск|Екатеринбург|Казань|Калининград|Краснодар|Самара|Владивосток|"
    r"俄罗斯|🇷🇺|\bRU\b|\bMOW\b|\bLED\b"
)
RU_RE = re.compile(RU_PATTERN)

FAST_EU_PATTERN = (
    r"(?i)Франкфурт|Frankfurt|Амстердам|Amsterdam|Варшав|Warsaw|Цюрих|Zurich|Стокгольм|Stockholm|"
    r"Вена|Vienna|Прага|Prague|Хельсинки|Helsinki|"
    r"Рига|Riga|Таллин|Tallinn|Вильнюс|Vilnius|Лондон|London|Берлин|Berlin|Милан|Milan|Париж|Paris|Братислав|Bratislava|"
    r"Брюссель|Brussels|Копенгаген|Copenhagen|Осло|Oslo|Будапешт|Budapest|Мадрид|Madrid|Дублин|Dublin|"
    r"Germany|Герман|Deutschland|🇩🇪|\bDE\b|Netherlands|Нидерланд|🇳🇱|\bNL\b|"
    r"Poland|Польш|🇵🇱|\bPL\b|Switzerland|Швейцар|🇨🇭|\bCH\b|Sweden|Швец|🇸🇪|\bSE\b|Austria|Австри|🇦🇹|\bAT\b|"
    r"Czech|Чех|🇨🇿|\bCZ\b|Finland|Финлянд|🇫🇮|\bFI\b|Latvia|Латв|🇱🇻|\bLV\b|Estonia|Эстон|🇪🇪|\bEE\b|Lithuania|Литв|🇱🇹|\bLT\b|"
    r"Belgium|Бельг|🇧🇪|\bBE\b|Denmark|Дани|🇩🇰|\bDK\b|Norway|Норвег|🇳🇴|\bNO\b|Hungary|Венгр|🇭🇺|\bHU\b|Spain|Испан|🇪🇸|\bES\b|Ireland|Ирланд|🇮🇪|\bIE\b|"
    r"United Kingdom|Великобритан|🇬🇧|\bGB\b|\bUK\b|France|Франц|🇫🇷|\bFR\b|Italy|Итали|🇮🇹|\bIT\b|Slovakia|Словак|🇸🇰|\bSK\b"
)
FAST_EU_RE = re.compile(FAST_EU_PATTERN)

NEAR_RESERVE_PATTERN = (
    r"(?i)Бухарест|Bucharest|Румын|Romania|🇷🇴|\bRO\b|София|Sofia|Болгар|Bulgaria|🇧🇬|\bBG\b|"
    r"Алматы|Almaty|Астана|Astana|Казахстан|Kazakhstan|🇰🇿|\bKZ\b|Стамбул|Istanbul|Турц|Turkey|Türkiye|🇹🇷|\bTR\b|"
    r"Афины|Athens|Грец|Greece|🇬🇷|\bGR\b|Загреб|Zagreb|Хорват|Croatia|🇭🇷|\bHR\b|Молдов|Moldova|Кишин|Chisinau|🇲🇩|\bMD\b|"
    r"Лиссабон|Lisbon|Португал|Portugal|🇵🇹|\bPT\b|Кипр|Cyprus|🇨🇾|\bCY\b|Серб|Serbia|Белград|Belgrade|🇷🇸|\bRS\b|"
    r"Словен|Slovenia|🇸🇮|\bSI\b|Груз|Georgia|Тбилиси|Tbilisi|🇬🇪|\bGE\b|Армен|Armenia|Ереван|Yerevan|🇦🇲|\bAM\b|"
    r"Дубай|Dubai|Фуджейр|Fujairah|ОАЭ|UAE|🇦🇪|\bAE\b|Израил|Israel|Тель-Авив|Tel[\s-]?Aviv|🇮🇱|\bIL\b"
)
NEAR_RESERVE_RE = re.compile(NEAR_RESERVE_PATTERN)

WHITELIST_NODE_PATTERN = r"(?i)\bwhite[\s_-]?list\d*\b|бел[ыо][ейх]\s*спис|\bбс\d*\b|\bwl\d*\b|\bобход\b|\bcdn[\s_-]?обход"
WHITELIST_NODE_RE = re.compile(WHITELIST_NODE_PATTERN)

COUNTRY_NODE_PATTERNS = {
    "RU": re.compile(RU_PATTERN),
    "BY": re.compile(r"(?i)Беларус|Белорусс|Belarus|Минск|Minsk|🇧🇾|\bBY\b"),
    "AZ": re.compile(r"(?i)Азербайджан|Azerbaijan|Баку|Baku|Bakı|🇦🇿|\bAZ\b"),
}

COUNTRY_NODE_PATTERN_STRINGS = {
    "RU": RU_PATTERN,
    "BY": r"(?i)Беларус|Белорусс|Belarus|Минск|Minsk|🇧🇾|\bBY\b",
    "AZ": r"(?i)Азербайджан|Azerbaijan|Баку|Baku|Bakı|🇦🇿|\bAZ\b",
}

DIRECTION_META = {
    "RU": {
        "category_tag": "🇷🇺 РФ",
        "mobile_category": "Россия",
        "vpn_tag": "VPN РФ",
        "vpn_auto_tag": "VPN РФ Авто",
        "mobile_vpn_tag": "VPN Россия",
        "mobile_vpn_auto_tag": "VPN Россия Авто",
        "default_keys": ("ru", "RU"),
        "hc_url": "https://ya.ru",
    },
    "BY": {
        "category_tag": "🇧🇾 РБ",
        "mobile_category": "Беларусь",
        "vpn_tag": "VPN РБ",
        "vpn_auto_tag": "VPN РБ Авто",
        "mobile_vpn_tag": "VPN Беларусь",
        "mobile_vpn_auto_tag": "VPN Беларусь Авто",
        "default_keys": ("by", "BY"),
        "hc_url": "http://captive.apple.com/hotspot-detect.html",
    },
    "AZ": {
        "category_tag": "🇦🇿 АЗ",
        "mobile_category": "Азербайджан",
        "vpn_tag": "VPN АЗ",
        "vpn_auto_tag": "VPN АЗ Авто",
        "mobile_vpn_tag": "VPN Азербайджан",
        "mobile_vpn_auto_tag": "VPN Азербайджан Авто",
        "default_keys": ("az", "AZ"),
        "hc_url": "http://captive.apple.com/hotspot-detect.html",
    },
}

LAN_DOMAINS = ["local", "lan", "home.arpa", "internal", "localdomain", "localhost"]
LAN_EXACT_DOMAINS = ["host.docker.internal"]
LAN_ALWAYS_EXCLUDE_CIDRS = [
    "169.254.0.0/16",
    "224.0.0.0/4",
    "255.255.255.255/32",
]
LAN_CIDRS = [
    "10.0.0.0/8",
    # Exclude 172.19.0.0/16 (sing-box/mihomo TUN 172.19.0.1/30 & Apple NEDNSSettings 172.19.0.2)
    "172.16.0.0/15",
    "172.18.0.0/16",
    "172.20.0.0/14",
    "172.24.0.0/13",
    "192.168.0.0/16",
    "100.64.0.0/10",
    "169.254.0.0/16",
    "224.0.0.0/4",
    "255.255.255.255/32",
]
# Never exclude fc00::/7 (so TUN IPv6 fdfe:dcba:9876::1/126 traps & rejects direct-IPv6 leaks)
# and never exclude loopback ::1/128 (Android VpnService.Builder.excludeRoute throws "Bad address" on loopback)
LAN_IPV6_EXCLUDE_CIDRS = [
    "fe80::/10",
    "ff00::/8",
]
LAN_DIRECT_CIDRS = [
    "127.0.0.0/8",
    "10.0.0.0/8",
    "172.16.0.0/15",
    "172.18.0.0/16",
    "172.20.0.0/14",
    "172.24.0.0/13",
    "192.168.0.0/16",
    "100.64.0.0/10",
    "224.0.0.0/4",
    "255.255.255.255/32",
]

PUSH_DOMAINS = [
    # Apple APNs (iOS / macOS / PushKit VoIP; push.apple.com matches courier/init/api subdomains)
    "push.apple.com",
    "push-apple.com.akadns.net",
    "courier-push-apple.com.akadns.net",
    "itunes-apple.com.akadns.net",
    "bag.itunes.apple.com",
    "bag.itunes.g.aaplimg.com",
    # Google FCM / Android Play Services MCS
    "mtalk.google.com",
    "mtalk4.google.com",
    "mtalk-staging.google.com",
    "mtalk-dev.google.com",
    "alt1-mtalk.google.com",
    "alt2-mtalk.google.com",
    "alt3-mtalk.google.com",
    "alt4-mtalk.google.com",
    "alt5-mtalk.google.com",
    "alt6-mtalk.google.com",
    "alt7-mtalk.google.com",
    "alt8-mtalk.google.com",
    "mobile-gtalk.l.google.com",
    "mtalk.l.google.com",
    "fcm.googleapis.com",
    "fcmconnection.googleapis.com",
    "fcmregistrations.googleapis.com",
    "gcm-http.googleapis.com",
    "android.googleapis.com",
    "firebaseinstallations.googleapis.com",
    "device-provisioning.googleapis.com",
    "android.clients.google.com",
    "checkin.gstatic.com",
    # OEM Android Push (Huawei HMS / Xiaomi MiPush / Samsung SPP / OPPO / Vivo)
    "push-api.cloud.huawei.com",
    "push.hicloud.com",
    "push.dbankcloud.com",
    "push.dbankcloud.cn",
    "xmpush.xiaomi.com",
    "xmpush.global.xiaomi.com",
    "msg.xiaomi.net",
    "msg.global.xiaomi.net",
    "chat.xiaomi.net",
    "chat.global.xiaomi.net",
    "push.xiaomi.com",
    "mi-msg.com",
    "push.samsungosp.com",
    "spp.samsung.com",
    "push.samsung.com",
    "push.heytapmobi.com",
    "push.oppomobile.com",
    "push.coloros.com",
    "push.vivoglobal.com",
    "push.vivo.com.cn",
    # Desktop WebPush (Firefox / Windows WNS)
    "push.services.mozilla.com",
    "notify.windows.com",
    "wns.windows.com",
]
RU_PUSH_DOMAINS = [
    "push.vk.com",
    "pns.vk.com",
    "vkpns.vk.com",
    "vkpns.vk.ru",
    "push.my.com",
    "vkpns-topics.rustore.ru",
    "vkpns.rustore.ru",
    "push.rustore.ru",
    "push.yandex.net",
]
# Explicit Apple APNs subnets (intentionally excludes 17.253.0.0/16 Apple media CDN; 17.0.0.0/8 push ports 5223/2195-2197 matched separately)
PUSH_IP_CIDRS = [
    "17.57.144.0/22",
    "17.188.128.0/18",
    "17.188.192.0/19",
    "17.242.216.0/21",
    "17.248.128.0/18",
    "17.249.0.0/16",
    "17.250.0.0/16",
    "17.252.0.0/16",
]
PUSH_TCP_PORTS = [5223, 2195, 2196, 2197, 5228, 5229, 5230]

CAPTIVE_DOMAINS = [
    "captive.apple.com",
    "connectivitycheck.gstatic.com",
    "connectivitycheck.android.com",
    "clients3.google.com",
    "connectivitycheck.platform.hicloud.com",
    "connect.rom.miui.com",
    "msftconnecttest.com",
    "msftncsi.com",
    "detectportal.firefox.com",
]
NTP_DOMAINS = [
    "time.apple.com",
    "time.euro.apple.com",
    "time.asia.apple.com",
    "time.google.com",
    "time.android.com",
    "time.cloudflare.com",
    "time.windows.com",
    "time.nist.gov",
    "pool.ntp.org",
    "ntp.ubuntu.com",
    "ntp.msk-ix.ru",
]
VOWIFI_DOMAINS = [
    "pub.3gppnetwork.org",
]
LOCAL_SYSTEM_DNS_DOMAINS = list(dict.fromkeys([*VOWIFI_DOMAINS, *CAPTIVE_DOMAINS, *NTP_DOMAINS]))
DIAG_DIRECT_REAL_IP_DOMAINS = [
    "api4.ipify.org",
    "api.ipify.org",
]

STEAM_DOMAINS = [
    "steampowered.com",
    "steamcommunity.com",
    "steamstatic.com",
    "steamcontent.com",
    "steamserver.net",
    "steamgames.com",
    "steamusercontent.com",
    "steam-api.com",
    "steam-chat.com",
    "valvesoftware.com",
    "s.team",
]

MLBB_TRIGGER_DOMAINS = (
    "mobilelegends.com",
    "moonton.com",
    "youngjoygame.com",
    "mlbb.com",
)
MLBB_COMPANION_DOMAINS = (
    "mobilelegends.com",
    "moonton.com",
    "youngjoygame.com",
    "mlbb.com",
    "mlbb.io",
    "mtgames.com",
    "moba-legends.com",
    "mobilelegends.net",
    "viztagames.com",
    "moonton.net",
    "youngjoygame.net",
    "montoon.com",
    "mlbb.gg",
    "mtgames.net",
    "viztagame.com",
    "moonton.cn",
    "youngjoygame.cn",
    "skystone.games",
    "nvsgames.com",
    "oasgames.com",
)
GAME_ANDROID_PACKAGES = (
    "com.mobile.legends",
    "com.mobile.legends.usa",
    "com.mobilelegends.mi",
    "com.vng.mlbbvn",
    "com.tencent.ig",
    "com.pubg.krmobile",
    "com.rekoo.pubgm",
    "com.vng.pubgmobile",
    "com.pubg.imobile",
    "com.supercell.brawlstars",
    "com.supercell.clashroyale",
    "com.supercell.clashofclans",
    "com.supercell.squad",
    "com.riotgames.league.wildrift",
    "com.riotgames.league.teamfighttactics",
    "com.activision.callofduty.shooter",
    "com.garena.game.codm",
    "com.roblox.client",
    "com.miHoYo.GenshinImpact",
    "com.HoYoverse.hkrpgoversea",
    "com.HoYoverse.Nap",
    "com.axlebolt.standoff2",
    "com.dts.freefireth",
    "com.dts.freefiremax",
    "com.mojang.minecraftpe",
    "net.wargaming.wot.blitz",
    "com.ea.gp.fifamobile",
)
GAME_DESKTOP_PROCESS_NAMES = (
    "steam_osx",
    "Steam",
    "RobloxPlayer",
    "RobloxStudio",
    "LeagueofLegends",
    "cs2",
    "dota2",
    "Battle.net",
    "EpicGamesLauncher",
)
# Carve around SIP 5060-5061, WhatsApp/TG TCP 5222, Apple Push TCP 5223, FCM TCP 5228-5230, Viber UDP 5242-5243, STUN/TURN TLS/DTLS 5349, Postgres TCP 5432, and BitTorrent 6881-6999
GAME_UDP_PORT_RANGES_SB = ("4001:4009", "5000:5059", "5062:5241", "5244:5348", "5350:5700", "7000:7881", "7883:8010", "9000:9010", "20000:20002", "27000:27250", "30000:31000")
GAME_UDP_PORT_RANGES_MH = ("4001-4009", "5000-5059", "5062-5241", "5244-5348", "5350-5700", "7000-7881", "7883-8010", "9000-9010", "20000-20002", "27000-27250", "30000-31000")
GAME_UDP_SINGLE_PORTS = (3074, 4380, 9339, 9992, 10003, 17000, 17500)
GAME_TCP_PORT_RANGES_SB = ("5000:5059", "5062:5221", "5224:5227", "5231:5348", "5350:5431", "5433:5700", "9000:9010", "30000:31000")
GAME_TCP_PORT_RANGES_MH = ("5000-5059", "5062-5221", "5224-5227", "5231-5348", "5350-5431", "5433-5700", "9000-9010", "30000-31000")
GAME_TCP_SINGLE_PORTS = (9339, 9443, 10003)
VOIP_DESKTOP_ALL_PROTO_PROCESSES = (
    "CallsMediaHelper",
    "avconferenced",
)
VOIP_DESKTOP_PROCESS_NAMES = (
    "Telegram",
    "Telegram Lite",
    "Telegram Desktop",
    "WhatsApp",
    "Discord",
    "Discord Helper",
    "Discord Helper (Plugin)",
    "Discord Helper (Renderer)",
    "zoom.us",
    "CptHost",
    "Signal",
    "Viber",
    "Slack",
    "Slack Helper",
    "Slack Helper (Plugin)",
    "Slack Helper (Renderer)",
    "Figma",
    "Figma Helper",
    "Figma Helper (Renderer)",
    "Miro",
    "Miro Helper",
    "Miro Helper (Renderer)",
    "MSTeams",
    "Microsoft Teams",
    "Webex",
    "Cisco Webex Meetings",
    "identityservicesd",
)
VOIP_ANDROID_PACKAGES = (
    "org.telegram.messenger",
    "org.telegram.messenger.web",
    "org.thunderdog.challegram",
    "tw.nekomimi.nekogram",
    "nekox.messenger",
    "xyz.nextalone.nagram",
    "com.whatsapp",
    "com.whatsapp.w4b",
    "com.discord",
    "us.zoom.videomeetings",
    "org.thoughtcrime.securesms",
    "com.viber.voip",
    "com.Slack",
    "com.microsoft.teams",
    "com.google.android.apps.tachyon",
    "com.google.android.apps.meetings",
)


def _collect_game_domains(eff: dict) -> list[str]:
    game_domains = []
    seen = set()
    has_mlbb = False
    disabled_domains = set()
    games_raw = eff.get("games") or []
    for g in games_raw:
        if not isinstance(g, dict) or g.get("enabled") is False:
            continue
        for d in (g.get("domains") or []):
            ds = str(d).strip().lstrip(".")
            dl = ds.lower()
            if ds and dl not in seen:
                seen.add(dl)
                game_domains.append(dl)
                if any(dl == trig or dl.endswith("." + trig) for trig in MLBB_TRIGGER_DOMAINS):
                    has_mlbb = True
    for g in games_raw:
        if isinstance(g, dict) and g.get("enabled") is False:
            for d in (g.get("domains") or []):
                dl = str(d).strip().lstrip(".").lower()
                if dl and dl not in seen:
                    disabled_domains.add(dl)
    if has_mlbb:
        for md in MLBB_COMPANION_DOMAINS:
            mdl = md.lower()
            if mdl not in seen:
                seen.add(mdl)
                game_domains.append(mdl)
    for sd in STEAM_DOMAINS:
        sdl = sd.lower()
        if sdl not in seen and sdl not in disabled_domains:
            seen.add(sdl)
            game_domains.append(sdl)
    return game_domains

TG_MTPROTO_CIDRS = [
    "91.105.192.0/23",
    "91.108.4.0/22",
    "91.108.8.0/22",
    "91.108.12.0/22",
    "91.108.16.0/22",
    "91.108.20.0/22",
    "91.108.24.0/21",
    "91.108.32.0/19",
    "91.108.56.0/22",
    "149.154.160.0/20",
    "185.76.151.0/24",
    "95.161.64.0/20",
    "5.28.192.0/18",
    "109.239.140.0/24",
]

WHATSAPP_VOIP_CIDRS = [
    "57.144.0.0/14",
    "129.134.0.0/16",
    "163.70.128.0/17",
    "157.240.0.0/16",
    "31.13.64.0/18",
    "31.13.24.0/21",
    "185.60.216.0/22",
    "179.60.192.0/22",
]

GOOGLE_MEET_CIDRS = [
    "74.125.250.0/24",
    "142.250.82.0/24",
]

TEAMS_VOIP_CIDRS = [
    "52.112.0.0/14",
    "52.120.0.0/14",
]

DISCORD_VOIP_CIDRS = [
    "66.22.192.0/18",
]

AWS_CHIME_VOIP_CIDRS = [
    "99.77.128.0/18",
]

RU_VOIP_DOMAINS = [
    "telemost.yandex.ru",
    "telemost.yandex.com",
    "rtc.yandex.net",
    "strm.yandex.net",
    "salutejazz.ru",
    "sberjazz.ru",
    "jazz.sber.ru",
    "calls.vk.com",
    "calls.okcdn.ru",
    "vksdk.com",
    "kontur-talk.ru",
    "ktalk.ru",
    "mts-link.ru",
    "webinar.ru",
    "trueconf.ru",
    "trueconf.com",
    "dion.vc",
    "max.ru",
    "oneme.ru",
]

WORLD_VOIP_DOMAINS = [
    # Telegram (signaling + media reflectors + web/CDN)
    "telegram.org",
    "t.me",
    "telegram.me",
    "telegram.dog",
    "telegram.space",
    "cdn-telegram.org",
    "telegram-cdn.org",
    "telesco.pe",
    "tdesktop.com",
    "tg.dev",
    "tx.me",
    "stel.com",
    "telegra.ph",
    "graph.org",
    "contest.com",
    "fragment.com",
    # WhatsApp
    "whatsapp.net",
    "whatsapp.com",
    "wa.me",
    # Apple FaceTime & iMessage identity bootstrap
    "ess.apple.com",
    "facetime.apple.com",
    "relay.apple.com",
    "ice.icloud.com",
    "stun.icloud.com",
    "gateway.icloud.com",
    "ids.apple.com",
    "identity.apple.com",
    # Discord
    "discord.gg",
    "discord.media",
    "discord.co",
    # Zoom
    "zoom.us",
    "zoom.com",
    "zoomgov.com",
    "zoomcdn.com",
    # Google Meet & STUN
    "meet.google.com",
    "meet.googleapis.com",
    "call.google.com",
    "stun.l.google.com",
    "stun1.l.google.com",
    "stun2.l.google.com",
    "stun3.l.google.com",
    "stun4.l.google.com",
    # Signal
    "signal.org",
    "whispersystems.org",
    "signal.art",
    "signal.group",
    "signal.link",
    "signal.me",
    # Teams / Viber / Slack Huddles (AWS Chime) / Jitsi / WebRTC infrastructure
    "teams.microsoft.com",
    "teams.live.com",
    "teams.cdn.office.net",
    "viber.com",
    "viber.co",
    "vb-cdn.com",
    "slack-calls.com",
    "chime.aws",
    "jitsi.org",
    "meet.jit.si",
    "livekit.cloud",
    "livekit.io",
    "agora.io",
    "agoralab.co",
    "sd-rtn.com",
    "tokbox.com",
    "opentok.com",
    "100ms.live",
    "whereby.com",
    "webex.com",
    "wbx2.com",
    "daily.co",
    "stun.cloudflare.com",
    "twilio.com",
]

VOIP_REAL_IP_DOMAINS = list(dict.fromkeys([*WORLD_VOIP_DOMAINS, *RU_VOIP_DOMAINS]))
VOIP_STUN_REGEX = r"(?i)(^|\.)(stun\d*|turn\d*|rtc\d*|voip\d*|sip\d*|calls?)\."
NON_META_VOIP_CIDRS = [*TG_MTPROTO_CIDRS, *GOOGLE_MEET_CIDRS, *TEAMS_VOIP_CIDRS, *DISCORD_VOIP_CIDRS, *AWS_CHIME_VOIP_CIDRS]
VOIP_UDP_PORTS = [
    596, 597, 598, 599,
    1400,
    3478, 3479, 3480, 3481,
    5349,
    7882,
    8801, 8802, 8803, 8804, 8805, 8806, 8807, 8808, 8809, 8810,
    19302, 19303, 19304, 19305, 19306, 19307, 19308, 19309,
    5242, 5243,
    22466,
]
VOIP_UDP_PORT_RANGES_SB = ("32000:32500",)
VOIP_UDP_PORT_RANGES_MH = ("32000-32500",)
VOIP_TCP_PORTS = [5222, 5349, 7881, 8801, 8802]
FACETIME_UDP_PORTS = [
    *range(16384, 16388),
    *range(16393, 16403),
    *range(3478, 3498),
]
MI_HOME_REAL_IP_DOMAINS = [
    "ot.io.mi.com",
    "ott.io.mi.com",
    "p2p.io.mi.com",
    "miss.io.mi.com",
]
REAL_IP_DOH_DOMAINS = list(dict.fromkeys([
    *VOIP_REAL_IP_DOMAINS,
    *PUSH_DOMAINS,
    *RU_PUSH_DOMAINS,
    *MI_HOME_REAL_IP_DOMAINS,
    *DIAG_DIRECT_REAL_IP_DOMAINS,
]))
YOUTUBE_STATIC_THUMB_DOMAINS = ["ytimg.com", "ggpht.com"]
STATIC_MEDIA_CDN_DOMAINS = [
    *YOUTUBE_STATIC_THUMB_DOMAINS,
    "app-site-association.cdn-apple.com",
    "static.xx.fbcdn.net",
    "static-cdn.jtvnw.net",
    "assets.twitch.tv",
    "pbs.twimg.com",
    "abs.twimg.com",
    "cdn.discordapp.com",
    "media.discordapp.net",
    "i.scdn.co",
    "i.redd.it",
    "preview.redd.it",
    "redditstatic.com",
    "githubassets.com",
    "avatars.githubusercontent.com",
    "upload.wikimedia.org",
    "mzstatic.com",
    "miro.medium.com",
    "i.vimeocdn.com",
    "i1.sndcdn.com",
]

GLOBAL_STREAMING_DOMAINS = [
    # YouTube & Google media CDNs
    "youtube.com",
    "youtu.be",
    "yt.be",
    "googlevideo.com",
    "youtubekids.com",
    "youtube-nocookie.com",
    "accounts.google.com",
    "gvt1.com",
    "gvt2.com",
    "widevine.com",
    "photos.google.com",
    "googleusercontent.com",
    "photos.app.goo.gl",
    "drive.google.com",
    # Global social & voice/video platforms
    "instagram.com",
    "instagr.am",
    "ig.me",
    "cdninstagram.com",
    "facebook.com",
    "fbcdn.net",
    "fbsbx.com",
    "facebook.net",
    "fb.com",
    "fb.me",
    "fb.watch",
    "fb.gg",
    "m.me",
    "messenger.com",
    "threads.net",
    "threads.com",
    "meta.com",
    "linkedin.com",
    "licdn.com",
    "x.com",
    "twitter.com",
    "twimg.com",
    "discord.com",
    "discordapp.com",
    "tiktok.com",
    "tiktokcdn.com",
    "tiktokcdn-eu.com",
    "tiktokcdn-us.com",
    "tiktokv.com",
    "tiktokv.eu",
    "tiktokw.eu",
    "tiktokw.us",
    "ttwstatic.com",
    "byteoversea.com",
    "ibytedtos.com",
    "muscdn.com",
    # Streaming & Twitch
    "twitch.tv",
    "ttvnw.net",
    "jtvnw.net",
    "netflix.com",
    "nflxvideo.net",
    "spotify.com",
    "scdn.co",
    # Design & work SaaS
    "figma.com",
    "figma.net",
    "notion.so",
    "notion.com",
    "notion.site",
    "notion-static.com",
    "miro.com",
    "canva.com",
    "loom.com",
    "linear.app",
    "slack.com",
    "slack-edge.com",
    "atlassian.com",
    "atlassian.net",
    "github.com",
    "githubusercontent.com",
    "gitlab.com",
    "docker.com",
    "docker.io",
    "posthog.com",
    "stripe.com",
    # AI platforms
    "chatgpt.com",
    "openai.com",
    "oaistatic.com",
    "oaiusercontent.com",
    "claude.ai",
    "anthropic.com",
    "ai.google.dev",
    "clients6.google.com",
    "gemini.google.com",
    "aistudio.google.com",
    "googleapis.com",
    "perplexity.ai",
    "cursor.com",
    "cursor.sh",
]

# Gemini Live / Google App bidirectional Cronet HTTP/3 streaming endpoints.
# Exempted above QUIC REJECT whenever 🌍 World exits via personal VPS (2-hop or direct VPS),
# because empirical QUICv1 checks pass cleanly via VPS while commercial VPN egress may drop UDP/443.
GEMINI_LIVE_DOMAINS = [
    "gemini.google.com",
    "aistudio.google.com",
    "ai.google.dev",
    "clients6.google.com",
    "robinfrontend-pa.googleapis.com",
    "generativelanguage.googleapis.com",
    "assistant-s3-pa.googleapis.com",
    "geller-pa.googleapis.com",
    "gemini-pa.googleapis.com",
]

# Meta control, GraphQL API, and deep-link / push-tap redirector endpoints.
# Exempted strictly on UDP/443 above QUIC REJECT whenever 🌍 Мир exits via personal VPS
# (2-hop or direct VPS), eliminating mvfst/HTTP3 silent-drop stalls without touching bulk CDNs (fbcdn.net/cdninstagram.com).
META_CONTROL_QUIC_DOMAINS = [
    "facebook.com",
    "fb.com",
    "fb.me",
    "fb.watch",
    "fb.gg",
    "facebook.net",
    "fbsbx.com",
    "instagram.com",
    "instagr.am",
    "ig.me",
    "m.me",
    "messenger.com",
    "threads.net",
    "threads.com",
    "meta.com",
]

GOOGLE_PHOTOS_QUIC_DOMAINS = [
    "photos.google.com",
    "photosdata-pa.googleapis.com",
    "photoslibrary.googleapis.com",
    "googleusercontent.com",
    "photos.app.goo.gl",
]
MOBILE_MEDIA_QUIC_DOMAINS = [
    "youtubei.googleapis.com",
    "instagram.com",
    "cdninstagram.com",
    "fbcdn.net",
    "maps.googleapis.com",
    "drive.google.com",
]
VPS_QUIC_EXEMPT_DOMAINS = list(
    dict.fromkeys([*GEMINI_LIVE_DOMAINS, *GOOGLE_PHOTOS_QUIC_DOMAINS, *MOBILE_MEDIA_QUIC_DOMAINS])
)

MI_HOME_DOMAINS = [
    "io.mi.com",
    "home.mi.com",
    "mi-img.com",
    "miot-spec.org",
    "fds.api.xiaomi.com",
    "appmifile.com",
    "account.xiaomi.com",
    "mijia.tech",
    "miwifi.com",
]

RU_BLOCKED_DOMAINS = [
    "4pda.ru",
    "4pda.to",
    "4pda.ws",
    "habr.com",
    "habrastorage.org",
    "rutracker.org",
    "rutracker.ru",
    "jut.su",
    "seasonvar.ru",
    "novayagazeta.ru",
    "theins.ru",
    "7x7-journal.ru",
    "paperpaper.ru",
    "meduza.io",
    "zona.media",
    "ovdinfo.org",
    "bbc.com",
    "bbc.co.uk",
    "dw.com",
    "svoboda.org",
    "currenttime.tv",
    "holod.media",
    "verstka.media",
    "importantstories.org",
    "istories.media",
    "flibusta.is",
    "nnmclub.to",
    "kinozal.tv",
    "rutor.info",
    "ntc.party",
    "proton.me",
    "protonmail.com",
    "soundcloud.com",
    "medium.com",
    "patreon.com",
    "chess.com",
]
VK_AD_BLOCK_DOMAINS = []
RU_DOMAINS = [
    "ru",
    "su",
    "xn--p1ai",
    "avito.st",
    "avito.com",
    "avito.tech",
    "avito.pro",
    "qrator.net",
    "ddos-guard.net",
    "stormwall.pro",
    "cdnnow.pro",
    "clstorage.net",
    "tildacdn.info",
    "tildacdn.com",
    "tildacdn.net",
    "tilda.ws",
    "tildaapi.com",
    "tcdn.me",
    "sberdevices.com",
    "start.tv",
    "pobeda.aero",
    "ozonusercontent.com",
    "ozon.com",
    "ozon.app",
    "wbstatic.net",
    "wbcontent.net",
    "paywb.com",
    "yastatic.net",
    "yastat.net",
    "yandex.net",
    "yandex.com",
    "yandex.st",
    "yandex.cloud",
    "yadi.sk",
    "ya.cc",
    "turbopages.org",
    "yandex-bank.net",
    "vk.com",
    "vk.me",
    "vk.cc",
    "userapi.com",
    "vk-cdn.net",
    "vk-cdn.me",
    "mycdn.me",
    "vkuservideo.net",
    "vkuseraudio.net",
    "vkuser.net",
    "vk-portal.net",
    "cdn-vk.net",
    "vkcache.com",
    "vk-apps.com",
    "mvk.com",
    "vkpay.com",
    "vkuserlive.net",
    "vkuserphoto.net",
    "vk.audio",
    "my.com",
    "tbank-online.com",
    "tinkoff.ai",
    "sberbank.com",
    "sbercloud.tech",
    "sberauto.com",
    "alfabank.st",
    "vtb.com",
    "gazprombank.com",
    "2gis.com",
    "okko.tv",
    "okkoapi.tv",
    "ivi.tv",
    "ivicdn.tv",
    "premier.one",
    "aviasales.com",
    "ngenix.net",
    "selcdn.net",
    "trbcdn.net",
    "cdnvideohub.com",
    "dns-shop.com",
    "diginetica.net",
    "retailrocket.net",
    "flocktory.com",
    "gcdn.co",
    "cdnvideo.net",
    "cian.site",
    "servicepipe.tech",
    "vtbglobalperspectives.com",
    "vtb-direct.com",
    "sber.world",
    "sber.ws",
    "sbercoin.com",
    "pvubank.com",
    "alefbank.com",
    "bank131.com",
    "korona.com",
    "tilda.cc",
    "kinescope.io",
    "kinescopecdn.net",
    "mradx.net",
    "dzen.com",
    "dzeninfra.com",
    "vk.link",
    "yandex",
    "samokat.tech",
    "dodopizza.info",
    "maxim.taxi",
    "drivee.com",
    "whoosh.bike",
    "taxsee.com",
    "taxsee.pro",
    "wheely.com",
    "taxovichkoff.com",
    "magnit.tech",
    "magnit.com",
    "magnit.app",
    "magnit.delivery",
    "yandexcloud.net",
    "terratraf.io",
]
DZEN_DOMAINS = [
    "dzen.ru",
    "dzeninfra.ru",
    "zen.yandex.ru",
    "sso.passport.yandex.ru",
    "dzen.com",
    "dzeninfra.com",
    "zen.yandex.com",
    "zen.yandex.net",
]
DZEN_ANDROID_PACKAGES = (
    "ru.zen.android",
    "com.yandex.zen",
)
MAGNIT_REAL_IP_DOMAINS = [
    "magnit.ru",
    "magnit.tech",
    "magnit.com",
    "magnit.app",
    "magnit.delivery",
    "tander.ru",
    "mgc-loyalty.ru",
]
MAGNIT_ANDROID_PACKAGES = ("ru.tander.magnit",)
BY_DOMAINS = [
    "by",
    "xn--90ais",
    "belavia.com",
    "bepaid.com",
    "beltelecom.com",
]
AZ_DOMAINS = [
    "az",
    "rabitabank.com",
    "azericard.com",
    "bankofbaku.com",
    "flyazal.com",
    "bakcell.com",
    "azercell.com",
    "delta-telecom.net",
    "baku.ws",
]
BY_BLOCKED_DOMAINS = [
    "nashaniva.com",
    "zerkalo.io",
    "spring96.org",
    "reform.news",
    "euroradio.fm",
    "charter97.org",
    "svaboda.org",
    "belsat.eu",
    "kyky.org",
    "devby.io",
    "mostmedia.io",
    "malanka.media",
    "citydog.io",
    "pozirk.online",
    "salidarnasc.org",
    "gazetaby.com",
]
AZ_BLOCKED_DOMAINS = [
    "azadliq.org",
    "meydan.tv",
    "abzas.info",
    "turan.az",
    "mikroskopmedia.com",
    "oc-media.org",
    "jam-news.net",
    "azadliq.info",
    "xeber.org",
    "arqument.az",
    "toplum.tv",
]
MIHOMO_OVERRIDE_EXTRA_PATTERN = r"(?i)(?:,\s*Extra|\s+EXTRA)\b"
MIHOMO_OVERRIDE_US_PATTERN = r"(?i)Соедин[её]нные\s+Штаты(?:\s+Америки)?"


def normalize_route_tag(tag: str) -> str:
    s = str(tag or "").strip()
    return LEGACY_ROUTE_TAG_MAP.get(s, s)


def resolve_vps_country(state: dict) -> str:
    raw = str(state.get("vpsCountryCode") or "").strip().upper()
    if re.fullmatch(r"[A-Z]{2}", raw):
        return raw
    return "DE"


def resolve_secondary_country(state: dict) -> str:
    raw = state.get("secondaryCountryCode")
    if raw is not None:
        val = str(raw).strip().upper()
        return val if val in ("RU", "BY") else "NONE"
    had_setup = bool(
        str(state.get("serverIp") or "").strip()
        or str(state.get("vpnSubUrl") or "").strip()
    )
    return "RU" if had_setup else "NONE"


def resolve_enabled_directions(state: dict) -> list:
    raw_dirs = state.get("enabledDirections")
    if isinstance(raw_dirs, list):
        out = []
        for item in raw_dirs:
            code = str(item or "").strip().upper()
            if code in SUPPORTED_DIRECTIONS and code not in out:
                out.append(code)
        return out
    dirs = []
    sec = resolve_secondary_country(state)
    if sec in ("RU", "BY"):
        dirs.append(sec)
    if resolve_vps_country(state) == "AZ" and "AZ" not in dirs:
        dirs.append("AZ")
    return dirs


def resolve_forbid_direct_map(state: dict) -> dict:
    raw = state.get("forbidDirectByDirection")
    out = {d: True for d in SUPPORTED_DIRECTIONS}
    if isinstance(raw, dict):
        for k, v in raw.items():
            ku = str(k or "").strip().upper()
            if ku in out:
                out[ku] = bool(v)
    return out


def resolve_enabled_subscriptions(state: dict, ignore_profile_filter: bool = False) -> list:
    subs = state.get("subscriptions")
    sub_urls_by_id = state.get("subUrlsById") if isinstance(state.get("subUrlsById"), dict) else {}
    sub_urls_lower = {
        str(k).strip().lower(): str(v or "").strip()
        for k, v in sub_urls_by_id.items()
        if str(k).strip() and str(v or "").strip()
    }
    enabled_ids_raw = state.get("enabledSubscriptionIds")
    filter_ids = (
        {str(x).strip().lower() for x in enabled_ids_raw if str(x).strip()}
        if not ignore_profile_filter and isinstance(enabled_ids_raw, list) and len(enabled_ids_raw) > 0
        else None
    )

    if isinstance(subs, list) and len(subs) > 0:
        resolved = []
        for idx, sub in enumerate(subs):
            if not isinstance(sub, dict):
                continue
            if sub.get("enabled", True) is False:
                continue
            sid = str(sub.get("id") or "").strip()
            if filter_ids is not None and sid.lower() not in filter_ids:
                continue
            url = str(sub.get("url") or "").strip()
            if not url and sid:
                url = str(sub_urls_by_id.get(sid) or sub_urls_lower.get(sid.lower()) or "").strip()
            if not url and len(subs) == 1:
                url = str(state.get("vpnSubUrl") or "").strip()
            if not url:
                continue
            name = str(sub.get("name") or sid or f"Sub {idx + 1}").strip()
            resolved.append({
                "id": sid or f"sub_{idx}",
                "name": name,
                "url": url,
                "is_legacy": False,
            })
        return resolved

    legacy_url = str(state.get("vpnSubUrl") or "").strip()
    if legacy_url:
        return [{
            "id": "",
            "name": "",
            "url": legacy_url,
            "is_legacy": True,
        }]
    return []


def _strip_vps_fields(eff: dict):
    for k in VPS_SECRET_FIELDS:
        eff.pop(k, None)
    eff["selfSniEnabled"] = False
    eff["sniFallbackEnabled"] = False


def _apply_runtime_secrets(state: dict, rt: dict):
    if not isinstance(rt, dict):
        return
    for key in OVERLAY_SECRET_STR_KEYS:
        if not str(state.get(key) or "").strip():
            val = str(rt.get(key) or "").strip()
            if val:
                state[key] = val
    rt_map = rt.get("subUrlsById")
    if isinstance(rt_map, dict):
        cur_map = dict(state.get("subUrlsById")) if isinstance(state.get("subUrlsById"), dict) else {}
        for k, v in rt_map.items():
            ks = str(k).strip()
            vs = str(v or "").strip()
            if ks and vs and not str(cur_map.get(ks) or "").strip():
                cur_map[ks] = vs
        if cur_map:
            state["subUrlsById"] = cur_map


def resolve_effective_state(raw_state: dict, runtime_secrets: dict = None, profile_id: str = None) -> dict:
    eff = copy.deepcopy(raw_state) if isinstance(raw_state, dict) else {}
    if runtime_secrets:
        _apply_runtime_secrets(eff, runtime_secrets)

    has_explicit_directions = isinstance(eff.get("enabledDirections"), list)
    profiles = eff.get("profiles")
    if isinstance(profiles, list):
        target_pid = (
            str(profile_id).strip()
            if profile_id is not None and str(profile_id).strip()
            else str(eff.get("activeProfileId") or "").strip()
        )
        chosen = None
        if target_pid:
            for p in profiles:
                if isinstance(p, dict) and str(p.get("id") or "").strip() == target_pid:
                    chosen = p
                    break
            if chosen is None:
                target_pid_low = target_pid.lower()
                for p in profiles:
                    if isinstance(p, dict) and str(p.get("id") or "").strip().lower() == target_pid_low:
                        chosen = p
                        break
        if chosen is None:
            for p in profiles:
                if isinstance(p, dict):
                    chosen = p
                    break
        if chosen is not None:
            if isinstance(chosen.get("enabledDirections"), list):
                has_explicit_directions = True
            for key in (
                "remoteSubToken",
                "subToken",
                "routingMode",
                "enabledSubscriptionIds",
                "enabledDirections",
                "forbidDirectByDirection",
                "autoFallback",
                "vpnFallbackToVps",
                "strictVpsIpLock",
                "lanBypass",
                "defaults",
                "games",
                "rules",
                "secondaryCountryCode",
            ):
                if key in chosen and chosen[key] is not None:
                    eff[key] = copy.deepcopy(chosen[key])
            if chosen.get("id"):
                eff["activeProfileId"] = str(chosen["id"])

    if isinstance(runtime_secrets, dict):
        tok_map = runtime_secrets.get("remoteSubTokensByProfileId")
        pid_key = str(eff.get("activeProfileId") or "").strip()
        rt_tok = ""
        if isinstance(tok_map, dict) and pid_key:
            rt_tok = str(tok_map.get(pid_key) or "").strip()
            if not rt_tok:
                pid_low = pid_key.lower()
                for tk, tv in tok_map.items():
                    if str(tk or "").strip().lower() == pid_low and str(tv or "").strip():
                        rt_tok = str(tv).strip()
                        break
        if not rt_tok:
            rt_tok = str(runtime_secrets.get("remoteSubToken") or "").strip()
        if rt_tok:
            eff["remoteSubToken"] = rt_tok
            eff["subToken"] = rt_tok
    cur_rtok = str(eff.get("remoteSubToken") or "").strip()
    cur_stok = str(eff.get("subToken") or "").strip()
    if cur_rtok and not cur_stok:
        eff["subToken"] = cur_rtok
    elif cur_stok and not cur_rtok:
        eff["remoteSubToken"] = cur_stok

    # Migrate v1 BY secondaryCountryCode defaults/rules into BY direction when enabledDirections was absent
    if not has_explicit_directions and resolve_secondary_country(eff) == "BY":
        d = eff.get("defaults")
        if isinstance(d, dict) and not d.get("by") and d.get("ru"):
            ru_val = normalize_route_tag(str(d.get("ru") or ""))
            if ru_val == "VPN РФ":
                ru_val = "VPN РБ"
            elif ru_val == "VPN РФ Авто":
                ru_val = "VPN РБ Авто"
            d["by"] = ru_val
        r_list = eff.get("rules")
        if isinstance(r_list, list):
            for r in r_list:
                if isinstance(r, dict):
                    tgt = normalize_route_tag(str(r.get("target") or ""))
                    if tgt == "🇷🇺 РФ":
                        r["target"] = "🇧🇾 РБ"
                    elif tgt == "VPN РФ":
                        r["target"] = "VPN РБ"

    # Normalize legacy tags in defaults and rules
    if isinstance(eff.get("defaults"), dict):
        for dk, dv in list(eff["defaults"].items()):
            if isinstance(dv, str):
                eff["defaults"][dk] = normalize_route_tag(dv)
    if isinstance(eff.get("rules"), list):
        for r in eff["rules"]:
            if isinstance(r, dict) and isinstance(r.get("target"), str):
                r["target"] = normalize_route_tag(r["target"])

    # Neutral default country code
    eff["vpsCountryCode"] = resolve_vps_country(eff)

    # Enforce vpn_only zero-VPS strip or resolve default routingMode
    raw_mode = str(eff.get("routingMode") or "").strip()
    if raw_mode == "vpn_only":
        _strip_vps_fields(eff)
        eff["routingMode"] = "vpn_only"
    elif not raw_mode:
        has_vps = bool(
            str(eff.get("serverIp") or "").strip()
            and str(eff.get("uuid") or "").strip()
            and str(eff.get("publicKey") or "").strip()
        )
        has_vpn = bool(resolve_enabled_subscriptions(eff))
        if has_vps and has_vpn:
            eff["routingMode"] = "dual"
        elif has_vps:
            eff["routingMode"] = "vps_only"
        elif has_vpn:
            eff["routingMode"] = "vpn_only"
            _strip_vps_fields(eff)
        else:
            eff["routingMode"] = "dual"

    return eff


def load_effective_state(cfg_path, profile_id: str = None) -> dict:
    p = pathlib.Path(cfg_path).expanduser()
    raw_state = {}
    if p.exists():
        raw_txt = p.read_text(encoding="utf-8")
        if raw_txt.strip():
            try:
                loaded = json.loads(raw_txt)
            except Exception as exc:
                raise RuntimeError(f"Corrupt state JSON in {p}: {exc}") from exc
            if not isinstance(loaded, dict):
                raise RuntimeError(f"Invalid state root type in {p}: expected object")
            raw_state = loaded

    rt = None
    rt_path = p.parent / "secrets_runtime.json"
    if rt_path.exists():
        rt_txt = rt_path.read_text(encoding="utf-8")
        if rt_txt.strip():
            try:
                loaded_rt = json.loads(rt_txt)
            except Exception as exc:
                raise RuntimeError(f"Corrupt runtime secrets JSON in {rt_path}: {exc}") from exc
            if not isinstance(loaded_rt, dict):
                raise RuntimeError(f"Invalid runtime secrets type in {rt_path}: expected object")
            rt = loaded_rt

    return resolve_effective_state(raw_state, runtime_secrets=rt, profile_id=profile_id)


def mobile_display_tag_map(cc: str) -> dict:
    """1-to-1 mirror of desktop->mobile user-facing names for SFI / SFA / SFT & RabbitHole / Clash Mi."""
    code = (cc or "DE").strip().upper() or "DE"
    return {
        "🌍 Мир": "Весь мир",
        "🇷🇺 РФ": "Россия",
        "🇧🇾 РБ": "Беларусь",
        "🇦🇿 АЗ": "Азербайджан",
        "Звонки Авто": "Звонки Авто",
        "Звонки (БС)": "Звонки (БС)",
        "VPS Доступ Авто": "VPS Доступ Авто",
        "🎮 Игры": "Игры",
        "🔔 Push": "Push",
        "🧲 Торренты": "Торренты",
        "⭐ Исключения": "Другие правила",
        "VPN Авто": "VPN Авто",
        "VPN Авто (VPS)": f"VPN Авто · {code}",
        "VPN Ручной": "VPN Ручной",
        "VPN Игры": "VPN Игры",
        "VPN Торренты": "VPN Торренты",
        "VPN Торренты Авто": "VPN Торренты Авто",
        "VPN РФ": "VPN Россия",
        "VPN РФ Авто": "VPN Россия Авто",
        "VPN РБ": "VPN Беларусь",
        "VPN РБ Авто": "VPN Беларусь Авто",
        "VPN АЗ": "VPN Азербайджан",
        "VPN АЗ Авто": "VPN Азербайджан Авто",
        "VPN Игры Авто": "VPN Игры Авто",
        "VPN Быстрый Авто": "VPN Быстрый Авто",
        "VPN Резерв Авто": "VPN Резерв Авто",
        "VPN (БС) Авто": "VPN (БС) Авто",
        "VPN Авто → VPS": f"VPN Авто → VPS {code} · Vision",
        "VPN (БС) Авто → VPS": f"VPN (БС) Авто → VPS {code} · Vision",
        "VPN Авто → VPS · Основной": f"VPN Авто → VPS {code} · Основной",
        "VPN Авто → VPS (Fallback SNI)": f"VPN Авто → VPS {code} · Fallback SNI",
        "VPN Ручной → VPS": f"VPN Ручной → VPS {code} · Vision",
        "VPN Ручной → VPS · Основной": f"VPN Ручной → VPS {code} · Основной",
        "VPN Ручной → VPS (Fallback SNI)": f"VPN Ручной → VPS {code} · Fallback SNI",
        "VPS": f"VPS {code} · Vision",
        "VPS · Основной": f"VPS {code} · Основной",
        "VPS (Fallback SNI)": f"VPS {code} · Fallback SNI",
        "VPS (Hysteria2)": f"VPS {code} · Hysteria2",
        "DIRECT": "DIRECT",
        "REJECT": "REJECT",
    }


def unescape_yaml_str(raw: str) -> str:
    s = raw.strip()
    if len(s) >= 2 and ((s[0] == '"' and s[-1] == '"') or (s[0] == "'" and s[-1] == "'")):
        quote = s[0]
        s = s[1:-1]
        if quote == '"':
            s = re.sub(r"\\U([0-9A-Fa-f]{8})", lambda m: chr(int(m.group(1), 16)), s)
            s = re.sub(r"\\u([0-9A-Fa-f]{4})", lambda m: chr(int(m.group(1), 16)), s)
            s = s.replace('\\"', '"').replace("\\\\", "\\")
    return s


def _split_yaml_flow_items(body: str) -> list:
    parts = []
    cur = []
    depth = 0
    in_q = None
    esc = False
    for ch in body:
        if esc:
            cur.append(ch)
            esc = False
            continue
        if ch == "\\" and in_q == '"':
            cur.append(ch)
            esc = True
            continue
        if in_q:
            cur.append(ch)
            if ch == in_q:
                in_q = None
            continue
        if ch in ('"', "'"):
            in_q = ch
            cur.append(ch)
        elif ch in "{[":
            depth += 1
            cur.append(ch)
        elif ch in "}]":
            depth = max(0, depth - 1)
            cur.append(ch)
        elif ch == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    tail = "".join(cur).strip()
    if tail:
        parts.append(tail)
    return parts


def _parse_yaml_flow_dict(raw: str) -> dict:
    s = raw.strip()
    if not (s.startswith("{") and s.endswith("}")):
        return {}
    out = {}
    for part in _split_yaml_flow_items(s[1:-1]):
        if ":" in part:
            k, v = part.split(":", 1)
            key = unescape_yaml_str(k)
            val_s = v.strip()
            if val_s.startswith("{") and val_s.endswith("}"):
                out[key] = _parse_yaml_flow_dict(val_s)
            elif val_s.startswith("[") and val_s.endswith("]"):
                out[key] = [unescape_yaml_str(x) for x in _split_yaml_flow_items(val_s[1:-1]) if x.strip()]
            else:
                out[key] = unescape_yaml_str(val_s)
    return out


_PROVIDER_SUFFIX_RE = re.compile(r"\s*(?:·\s*)?\[[^\]]+\](?:\s*#\d+)?$")
_DEPRIORITIZE_RAW_RE = re.compile(r"(?i)\b(?:torrent|p2p|extra)\b|торрент")
_VALID_UTLS_FPS = {"chrome", "firefox", "safari", "ios", "android", "edge", "360", "qq", "random", "randomized"}
_REALITY_SID_RE = re.compile(r"^[0-9a-fA-F]{0,16}$")
_REALITY_PK_RE = re.compile(r"^[A-Za-z0-9_-]+={0,2}$")


def _strip_provider_suffix(name: str) -> str:
    return _PROVIDER_SUFFIX_RE.sub("", str(name or "").strip()).strip()


def _is_truthy_flag(val) -> bool:
    if isinstance(val, bool):
        return val
    return str(val or "").strip().lower() in ("true", "1", "yes")


def _b64_decode_text(raw_b64: str) -> str:
    s = re.sub(r"\s+", "", str(raw_b64 or "")).replace("-", "+").replace("_", "/").rstrip("=")
    if not s or len(s) % 4 == 1:
        return ""
    s += "=" * (-len(s) % 4)
    try:
        return base64.b64decode(s.encode("ascii")).decode("utf-8", errors="ignore")
    except Exception:
        return ""


def _normalize_vless_flow(flow_val) -> str:
    raw = str(flow_val or "").strip().lower()
    if raw in ("xtls-rprx-vision", "xtls-rprx-vision-udp443"):
        return "xtls-rprx-vision"
    return ""


def _whitelist_fp(fp_val, default: str = "chrome") -> str:
    raw = str(fp_val or "").strip().lower()
    if raw in _VALID_UTLS_FPS:
        return raw
    return default


def _validate_reality_opts(entry: dict):
    """Validate reality-opts when present. Returns (is_valid, (pk, sid) | None)."""
    if "reality-opts" not in entry or entry.get("reality-opts") is None:
        return True, None
    ropts = entry.get("reality-opts")
    if not isinstance(ropts, dict):
        return False, None
    pk = str(ropts.get("public-key") or "").strip()
    sid = str(ropts.get("short-id") or "").strip()
    if not _REALITY_SID_RE.fullmatch(sid) or (len(sid) % 2 != 0):
        return False, None
    if not pk or not _REALITY_PK_RE.fullmatch(pk):
        return False, None
    try:
        raw_pk = base64.urlsafe_b64decode(pk + "=" * (-len(pk) % 4))
    except Exception:
        return False, None
    if len(raw_pk) != 32:
        return False, None
    return True, (pk, sid)


def clean_node_name(name: str) -> str:
    s = re.sub(r",\s*Extra\b", "", name, flags=re.I)
    s = re.sub(r"\s+EXTRA\b", "", s, flags=re.I)
    s = re.sub(r"(?i)Соедин[её]нные\s+Штаты(?:\s+Америки)?", "США", s)
    return s.strip()


def _strip_yaml_comment(raw: str) -> str:
    in_q = None
    esc = False
    for idx, ch in enumerate(raw):
        if esc:
            esc = False
            continue
        if ch == "\\" and in_q == '"':
            esc = True
            continue
        if in_q:
            if ch == in_q:
                in_q = None
            continue
        if ch in ('"', "'"):
            in_q = ch
        elif ch == "#" and (idx == 0 or raw[idx - 1].isspace()):
            return raw[:idx].rstrip()
    return raw.rstrip()


def _normalize_ip_cidr(val: str) -> str:
    s = str(val or "").strip()
    if not s:
        return ""
    try:
        return str(ipaddress.ip_network(s, strict=False))
    except ValueError:
        return ""


_PROXY_TYPE_ALIASES = {
    "hy2": "hysteria2",
    "shadowsocks": "ss",
    "shadow-tls": "shadowtls",
    "socks": "socks5",
    "socks5h": "socks5",
    "wg": "wireguard",
    "https": "http",
}
_AWG_INT_KEYS = ("jc", "jmin", "jmax", "s1", "s2", "h1", "h2", "h3", "h4")
_MIERU_MULTIPLEX_VALUES = ("MULTIPLEXING_OFF", "MULTIPLEXING_LOW", "MULTIPLEXING_MIDDLE", "MULTIPLEXING_HIGH")


def _stat_inc(stats: dict = None, key: str = "", count: int = 1) -> None:
    if isinstance(stats, dict) and key and count > 0:
        stats[key] = int(stats.get(key) or 0) + int(count)


def _merge_stats(dst: dict, src: dict) -> None:
    if isinstance(dst, dict) and isinstance(src, dict):
        for k, v in src.items():
            try:
                _stat_inc(dst, str(k), int(v or 0))
            except Exception:
                pass


def _parse_valid_port_range(val) -> str:
    raw = str(val or "").strip()
    if not raw:
        return ""
    parts = [p.strip() for p in raw.split(",") if p.strip()]
    if not parts:
        return ""
    norm = []
    for p in parts:
        m = re.fullmatch(r"(\d{1,5})-(\d{1,5})", p)
        if not m:
            return ""
        a, b = int(m.group(1)), int(m.group(2))
        if not (1 <= a <= b <= 65535):
            return ""
        norm.append(f"{a}-{b}")
    return ",".join(norm)


def _extract_shadowtls_opts(entry: dict):
    if not isinstance(entry, dict):
        return None
    plugin = str(entry.get("plugin") or "").strip().lower()
    raw_opts = None
    if plugin == "shadow-tls":
        raw_opts = entry.get("plugin-opts")
    elif isinstance(entry.get("shadow-tls-opts"), dict):
        raw_opts = entry.get("shadow-tls-opts")
    if not isinstance(raw_opts, dict):
        return None
    host = _unwrap_scalar_or_first(raw_opts.get("host") or raw_opts.get("sni") or entry.get("sni") or entry.get("servername") or "").strip()
    pw = str(raw_opts.get("password") or "").strip()
    ver_raw = str(raw_opts.get("version") or "3").strip()
    try:
        ver = int(ver_raw)
    except Exception:
        ver = 3
    if ver not in (1, 2, 3):
        ver = 3
    out = {"version": ver}
    if host:
        out["host"] = host
    if pw:
        out["password"] = pw
    fp_val = str(raw_opts.get("client-fingerprint") or raw_opts.get("fp") or entry.get("client-fingerprint") or "").strip()
    if fp_val:
        out["client-fingerprint"] = fp_val
    alpn_raw = raw_opts.get("alpn")
    if isinstance(alpn_raw, list):
        alpn_vals = [str(a).strip() for a in alpn_raw if str(a).strip()]
        if alpn_vals:
            out["alpn"] = alpn_vals
    elif isinstance(alpn_raw, str) and alpn_raw.strip():
        out["alpn"] = [a.strip() for a in alpn_raw.split(",") if a.strip()]
    if _is_truthy_flag(raw_opts.get("skip-cert-verify") or raw_opts.get("allowInsecure")):
        out["skip-cert-verify"] = True
    return out


def _attach_ss_plugin_opts(ss_ent: dict, qs: dict, is_insecure: bool = False) -> None:
    if not isinstance(ss_ent, dict) or not isinstance(qs, dict):
        return
    plugin_raw = str(qs.get("plugin") or "").strip()
    if plugin_raw:
        parts = [p.strip() for p in plugin_raw.split(";") if p.strip()]
        if parts and parts[0].lower() in ("shadow-tls", "shadowtls"):
            popts = {"version": 3}
            for kv in parts[1:]:
                if "=" not in kv:
                    continue
                k, v = kv.split("=", 1)
                kl, vv = k.strip().lower(), v.strip()
                if kl in ("host", "sni") and vv:
                    popts["host"] = vv
                elif kl == "password" and vv:
                    popts["password"] = vv
                elif kl == "version" and vv.isdigit():
                    vi = int(vv)
                    popts["version"] = vi if vi in (1, 2, 3) else 3
                elif kl in ("fp", "client-fingerprint") and vv:
                    popts["client-fingerprint"] = vv
                elif kl == "alpn" and vv:
                    popts["alpn"] = [a.strip() for a in vv.split(",") if a.strip()]
                elif kl in ("insecure", "skip-cert-verify") and _is_truthy_flag(vv):
                    popts["skip-cert-verify"] = True
            if "host" not in popts and ss_ent.get("server"):
                popts["host"] = str(ss_ent["server"])
            ss_ent["plugin"] = "shadow-tls"
            ss_ent["plugin-opts"] = popts
    st_b64 = str(qs.get("shadow-tls") or "").strip()
    if st_b64 and ss_ent.get("plugin") != "shadow-tls":
        dec_st = _b64_decode_text(st_b64)
        if dec_st.lstrip().startswith("{"):
            try:
                st_obj = json.loads(dec_st)
                if isinstance(st_obj, dict):
                    popts = {"version": int(st_obj.get("version") or 3) if str(st_obj.get("version") or "3").isdigit() else 3}
                    if popts["version"] not in (1, 2, 3):
                        popts["version"] = 3
                    host = str(st_obj.get("host") or st_obj.get("sni") or ss_ent.get("server") or "").strip()
                    if host:
                        popts["host"] = host
                    if st_obj.get("password"):
                        popts["password"] = str(st_obj["password"]).strip()
                    if st_obj.get("fp") or st_obj.get("client-fingerprint"):
                        popts["client-fingerprint"] = str(st_obj.get("fp") or st_obj.get("client-fingerprint")).strip()
                    ss_ent["plugin"] = "shadow-tls"
                    ss_ent["plugin-opts"] = popts
            except Exception:
                pass
    if is_insecure:
        ss_ent["skip-cert-verify"] = "true"


def _is_non_tcp_probe_node(entry: dict) -> bool:
    if not isinstance(entry, dict):
        return True
    ntype = _normalize_proxy_type(entry.get("type"))
    if ntype in ("hysteria2", "tuic", "wireguard", "shadowtls"):
        return True
    if ntype == "mieru":
        tr_v = str(entry.get("transport") or "TCP").strip().upper()
        return tr_v == "UDP" or not _parse_valid_port(entry.get("port"))
    return False


def _normalize_proxy_type(raw_type) -> str:
    pt = str(raw_type or "").strip().lower()
    return _PROXY_TYPE_ALIASES.get(pt, pt)


def _parse_wg_reserved(val) -> list:
    if val is None or val == "":
        return []
    if isinstance(val, (list, tuple)):
        try:
            nums = [int(x) for x in val]
            return nums if len(nums) == 3 and all(0 <= n <= 255 for n in nums) else []
        except Exception:
            return []
    s = str(val).strip()
    if not s:
        return []
    if "," in s:
        try:
            nums = [int(x.strip()) for x in s.split(",") if x.strip()]
            return nums if len(nums) == 3 and all(0 <= n <= 255 for n in nums) else []
        except Exception:
            return []
    try:
        b_in = re.sub(r"\s+", "", s).replace("-", "+").replace("_", "/").rstrip("=")
        if b_in and len(b_in) % 4 != 1:
            raw_b = base64.b64decode((b_in + "=" * (-len(b_in) % 4)).encode("ascii"))
            if len(raw_b) == 3:
                return list(raw_b)
    except Exception:
        pass
    return []


def _extract_amnezia_wg_opts(raw) -> dict:
    if not isinstance(raw, dict):
        return {}
    out = {}
    for k in _AWG_INT_KEYS:
        if k in raw and raw[k] is not None and str(raw[k]).strip() != "":
            try:
                iv = int(str(raw[k]).strip())
                if iv >= 0:
                    out[k] = iv
            except Exception:
                pass
    return out


def _split_wg_addresses(raw_addrs) -> tuple:
    """Return `(ipv4_bare, ipv6_bare, cidr_list)` from WireGuard ip/ipv6/address values."""
    items = []
    if isinstance(raw_addrs, list):
        items.extend(str(x).strip() for x in raw_addrs if str(x or "").strip())
    elif raw_addrs:
        items.extend(x.strip() for x in str(raw_addrs).split(",") if x.strip())
    v4_bare, v6_bare, cidrs = "", "", []
    for raw in items:
        try:
            iface = ipaddress.ip_interface(raw)
        except ValueError:
            continue
        if iface.version == 4:
            if not v4_bare:
                v4_bare = str(iface.ip)
            cidr = str(iface) if "/" in raw else f"{iface.ip}/32"
        else:
            if not v6_bare:
                v6_bare = str(iface.ip)
            cidr = str(iface) if "/" in raw else f"{iface.ip}/128"
        if cidr not in cidrs:
            cidrs.append(cidr)
    return v4_bare, v6_bare, cidrs


def _finalize_clash_entry(entry: dict) -> dict:
    raw_type = str(entry.get("type") or "").strip().lower()
    if raw_type == "https" and "tls" not in entry:
        entry["tls"] = "true"
    norm_type = _normalize_proxy_type(raw_type)
    if norm_type:
        entry["type"] = norm_type
    if norm_type == "ss":
        if str(entry.get("plugin") or "").strip().lower() == "shadowtls":
            entry["plugin"] = "shadow-tls"
        elif isinstance(entry.get("shadow-tls-opts"), dict) and not entry.get("plugin"):
            entry["plugin"] = "shadow-tls"
            entry["plugin-opts"] = dict(entry["shadow-tls-opts"])
        st_norm = _extract_shadowtls_opts(entry)
        if st_norm is not None:
            entry["plugin"] = "shadow-tls"
            entry["plugin-opts"] = st_norm
    if norm_type == "mieru":
        tr_m = str(entry.get("transport") or "TCP").strip().upper()
        entry["transport"] = "UDP" if tr_m == "UDP" else "TCP"
        mx_m = str(entry.get("multiplexing") or "MULTIPLEXING_LOW").strip().upper()
        if mx_m not in _MIERU_MULTIPLEX_VALUES:
            mx_m = "MULTIPLEXING_LOW"
        entry["multiplexing"] = mx_m
        if not entry.get("port-range") and entry.get("port_range"):
            entry["port-range"] = str(entry["port_range"]).strip()
    if norm_type == "wireguard":
        peers = entry.get("peers")
        if isinstance(peers, list) and peers:
            p0 = next((p for p in peers if isinstance(p, dict)), None)
            if p0:
                for dst_k, src_k in (
                    ("server", "server"),
                    ("port", "port"),
                    ("public-key", "public-key"),
                    ("pre-shared-key", "pre-shared-key"),
                    ("reserved", "reserved"),
                ):
                    if not entry.get(dst_k) and p0.get(src_k):
                        entry[dst_k] = p0[src_k]
                if not entry.get("public-key") and p0.get("public_key"):
                    entry["public-key"] = p0["public_key"]
        if not entry.get("ip") and entry.get("address"):
            v4_b, v6_b, _ = _split_wg_addresses(entry.get("address"))
            if v4_b:
                entry["ip"] = v4_b
            if v6_b and not entry.get("ipv6"):
                entry["ipv6"] = v6_b
    net_raw = str(entry.get("network") or "").strip().lower()
    if net_raw == "splithttp":
        entry["network"] = "xhttp"
        if isinstance(entry.get("splithttp-opts"), dict) and not isinstance(entry.get("xhttp-opts"), dict):
            entry["xhttp-opts"] = entry["splithttp-opts"]
    hopts = entry.get("http-opts")
    if isinstance(hopts, dict):
        if isinstance(hopts.get("path"), list):
            hopts["path"] = next((str(x).strip() for x in hopts["path"] if str(x or "").strip()), "/")
        hdrs = hopts.get("headers")
        if isinstance(hdrs, dict):
            for hk in list(hdrs.keys()):
                if str(hk).strip().lower() == "host" and isinstance(hdrs[hk], list):
                    hdrs[hk] = next((str(x).strip() for x in hdrs[hk] if str(x or "").strip()), "")
    return entry


def _yaml_flow_delta(raw: str) -> int:
    depth = 0
    in_q = None
    esc = False
    for ch in raw:
        if esc:
            esc = False
            continue
        if ch == "\\" and in_q == '"':
            esc = True
            continue
        if in_q:
            if ch == in_q:
                in_q = None
            continue
        if ch in ('"', "'"):
            in_q = ch
        elif ch in "{[":
            depth += 1
        elif ch in "}]":
            depth -= 1
    return depth


def _yaml_extract_anchor(val_s: str):
    """Split optional leading `&anchor` token from a YAML value expression."""
    m = re.match(r"^&([A-Za-z0-9_.-]+)(?:\s+(.*))?$", val_s)
    if not m:
        return None, val_s
    return m.group(1), (m.group(2) or "").strip()


def _yaml_resolve_scalar_or_alias(val_s: str, anchors: dict):
    s = val_s.strip()
    if re.fullmatch(r"\*[A-Za-z0-9_.-]+", s):
        a_name = s[1:]
        if a_name in anchors:
            return copy.deepcopy(anchors[a_name])
    return unescape_yaml_str(s)


def _yaml_apply_merge(target: dict, val_s: str, anchors: dict):
    if not isinstance(target, dict):
        return
    s = val_s.strip()
    refs = []
    if s.startswith("[") and s.endswith("]"):
        refs = [x.strip() for x in _split_yaml_flow_items(s[1:-1]) if x.strip()]
    else:
        refs = [s]
    for ref in refs:
        if ref.startswith("*"):
            src = anchors.get(ref[1:].strip())
            if isinstance(src, dict):
                for mk, mv in src.items():
                    if mk not in target:
                        target[mk] = copy.deepcopy(mv)


def _yaml_assign_map_value(target_map: dict, key: str, raw_val: str, anchors: dict, anchor_name: str = None):
    if key == "<<":
        _yaml_apply_merge(target_map, raw_val, anchors)
        return
    if raw_val.startswith("{") and raw_val.endswith("}"):
        parsed_val = _parse_yaml_flow_dict(raw_val)
    elif raw_val.startswith("[") and raw_val.endswith("]"):
        parsed_val = [_yaml_resolve_scalar_or_alias(x, anchors) for x in _split_yaml_flow_items(raw_val[1:-1]) if x.strip()]
    else:
        parsed_val = _yaml_resolve_scalar_or_alias(raw_val, anchors)
    target_map[key] = parsed_val
    if anchor_name:
        anchors[anchor_name] = parsed_val


def parse_clash_yaml_proxies(text: str, stats: dict = None):
    """Pure-Python parser for Clash/Mihomo `proxies:` blocks (supports multiline flow maps and YAML anchors)."""
    idx = re.search(r"(?m)^proxies:\s*(?:#.*)?$", text)
    if not idx:
        return []
    lines = text[idx.end():].splitlines()
    entries = []
    anchors = {}
    cur = None
    cur_anchor = None
    item_indent = None
    prop_indent = None
    sub_key = None
    sub_indent = None
    nested_key = None
    nested_indent = None
    deep_key = None
    deep_indent = None

    # State for multiline flow map/list accumulation (`{ ... \n ... }` / `[ ... \n ... ]`)
    flow_buf = None
    flow_depth = 0
    flow_mode = None  # "item" | "top_prop" | "sub_prop" | "nested_prop"
    flow_key = None
    flow_anchor = None

    def _flush_cur():
        nonlocal cur, cur_anchor
        if cur is not None:
            fin = _finalize_clash_entry(cur)
            if cur_anchor:
                anchors[cur_anchor] = fin
            entries.append(fin)
        cur = None
        cur_anchor = None

    for raw in lines:
        if flow_buf is not None:
            exp_flow = raw.replace("\t", "  ")
            if exp_flow.strip() and not exp_flow.lstrip().startswith("#") and not exp_flow.startswith((" ", "-")):
                flow_buf = None
                flow_depth = 0
                flow_mode = None
                flow_key = None
                flow_anchor = None
                break
            s_part = _strip_yaml_comment(exp_flow.strip())
            if s_part:
                flow_buf.append(s_part)
                flow_depth += _yaml_flow_delta(s_part)
            if flow_depth <= 0:
                joined = " ".join(flow_buf).strip()
                flow_buf = None
                flow_depth = 0
                if flow_mode == "item":
                    if joined.startswith("{") and joined.endswith("}"):
                        cur = _parse_yaml_flow_dict(joined)
                    elif cur is not None:
                        _yaml_assign_map_value(cur, flow_key, joined, anchors, flow_anchor)
                    if cur is not None and cur_anchor:
                        anchors[cur_anchor] = cur
                elif flow_mode == "top_prop" and cur is not None:
                    _yaml_assign_map_value(cur, flow_key, joined, anchors, flow_anchor)
                elif flow_mode == "sub_prop" and cur is not None and isinstance(cur.get(sub_key), dict):
                    _yaml_assign_map_value(cur[sub_key], flow_key, joined, anchors, flow_anchor)
                elif (
                    flow_mode == "nested_prop"
                    and cur is not None
                    and isinstance(cur.get(sub_key), dict)
                    and isinstance(cur[sub_key].get(nested_key), dict)
                ):
                    _yaml_assign_map_value(cur[sub_key][nested_key], flow_key, joined, anchors, flow_anchor)
                flow_mode = None
                flow_key = None
                flow_anchor = None
            continue

        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        expanded = raw.replace("\t", "  ")
        if not expanded.startswith((" ", "-")):
            break
        stripped = _strip_yaml_comment(expanded.strip())
        if not stripped:
            continue
        indent = len(expanded) - len(expanded.lstrip(" "))

        if stripped == "-" or stripped.startswith("- "):
            item_body = stripped[1:].strip() if stripped == "-" else stripped[2:].strip()
            item_anc, item_rest = _yaml_extract_anchor(item_body)
            is_top_item_shape = (
                stripped == "-"
                or item_rest.startswith("{")
                or item_rest.startswith("*")
                or ":" in item_rest
                or (item_anc is not None and not item_rest)
            )
            if (item_indent is None or indent <= item_indent) and is_top_item_shape:
                _flush_cur()
                cur = {}
                cur_anchor = item_anc
                item_indent = indent
                prop_indent = None
                sub_key = None
                sub_indent = None
                nested_key = None
                nested_indent = None
                deep_key = None
                deep_indent = None
                if item_rest.startswith("*") and item_rest[1:].strip() in anchors:
                    cloned = copy.deepcopy(anchors[item_rest[1:].strip()])
                    if isinstance(cloned, dict):
                        cur.update(cloned)
                        if cur_anchor:
                            anchors[cur_anchor] = cur
                    continue
                if item_rest.startswith("{"):
                    if _yaml_flow_delta(item_rest) > 0:
                        flow_buf = [item_rest]
                        flow_depth = _yaml_flow_delta(item_rest)
                        flow_mode = "item"
                        flow_anchor = cur_anchor
                        continue
                    if item_rest.endswith("}"):
                        cur.update(_parse_yaml_flow_dict(item_rest))
                        if cur_anchor:
                            anchors[cur_anchor] = cur
                        continue
                if ":" in item_rest:
                    k, v = item_rest.split(":", 1)
                    k_u = unescape_yaml_str(k)
                    v_anc, v_rest = _yaml_extract_anchor(v.strip())
                    if v_rest and v_rest[0] in "{[" and _yaml_flow_delta(v_rest) > 0:
                        flow_buf = [v_rest]
                        flow_depth = _yaml_flow_delta(v_rest)
                        flow_mode = "item"
                        flow_key = k_u
                        flow_anchor = v_anc
                        continue
                    _yaml_assign_map_value(cur, k_u, v_rest, anchors, v_anc)
                continue
            if (
                cur is not None
                and sub_key
                and nested_key
                and deep_key
                and deep_indent is not None
                and indent >= deep_indent
                and isinstance(cur.get(sub_key), dict)
                and isinstance(cur[sub_key].get(nested_key), dict)
                and isinstance(cur[sub_key][nested_key].get(deep_key), list)
            ):
                cur[sub_key][nested_key][deep_key].append(_yaml_resolve_scalar_or_alias(item_body, anchors))
                continue
            if (
                cur is not None
                and sub_key
                and nested_key
                and nested_indent is not None
                and indent >= nested_indent
                and isinstance(cur.get(sub_key), dict)
            ):
                if isinstance(cur[sub_key].get(nested_key), dict) and not cur[sub_key][nested_key]:
                    cur[sub_key][nested_key] = []
                if isinstance(cur[sub_key].get(nested_key), list):
                    cur[sub_key][nested_key].append(_yaml_resolve_scalar_or_alias(item_body, anchors))
                continue
            if cur is not None and sub_key and sub_indent is not None and indent >= sub_indent:
                if isinstance(cur.get(sub_key), dict) and not cur[sub_key]:
                    cur[sub_key] = []
                if isinstance(cur.get(sub_key), list):
                    cur[sub_key].append(_yaml_resolve_scalar_or_alias(item_body, anchors))
                continue

        if cur is None:
            continue

        if (prop_indent is None or indent <= prop_indent) and ":" in stripped and not stripped.startswith("- "):
            prop_indent = indent
            k, v = stripped.split(":", 1)
            k = unescape_yaml_str(k)
            v_anc, v_str = _yaml_extract_anchor(v.strip())
            nested_key = None
            nested_indent = None
            deep_key = None
            deep_indent = None
            if not v_str:
                sub_key = k
                sub_indent = indent
                cur[sub_key] = {}
                if v_anc:
                    anchors[v_anc] = cur[sub_key]
            else:
                sub_key = None
                sub_indent = None
                if v_str[0] in "{[" and _yaml_flow_delta(v_str) > 0:
                    flow_buf = [v_str]
                    flow_depth = _yaml_flow_delta(v_str)
                    flow_mode = "top_prop"
                    flow_key = k
                    flow_anchor = v_anc
                    continue
                _yaml_assign_map_value(cur, k, v_str, anchors, v_anc)
        elif sub_key and sub_indent is not None and indent > sub_indent and ":" in stripped:
            sk, sv = stripped.split(":", 1)
            sk_u = unescape_yaml_str(sk)
            sv_anc, sv_str = _yaml_extract_anchor(sv.strip())
            if (
                nested_key
                and nested_indent is not None
                and indent > nested_indent
                and isinstance(cur.get(sub_key), dict)
                and isinstance(cur[sub_key].get(nested_key), dict)
            ):
                if not sv_str:
                    deep_key = sk_u
                    deep_indent = indent
                    cur[sub_key][nested_key][deep_key] = []
                    if sv_anc:
                        anchors[sv_anc] = cur[sub_key][nested_key][deep_key]
                elif sv_str[0] in "{[" and _yaml_flow_delta(sv_str) > 0:
                    flow_buf = [sv_str]
                    flow_depth = _yaml_flow_delta(sv_str)
                    flow_mode = "nested_prop"
                    flow_key = sk_u
                    flow_anchor = sv_anc
                    continue
                else:
                    deep_key = None
                    deep_indent = None
                    _yaml_assign_map_value(cur[sub_key][nested_key], sk_u, sv_str, anchors, sv_anc)
            elif isinstance(cur.get(sub_key), dict):
                nested_key = None
                nested_indent = None
                deep_key = None
                deep_indent = None
                if not sv_str:
                    nested_key = sk_u
                    nested_indent = indent
                    cur[sub_key][nested_key] = {}
                    if sv_anc:
                        anchors[sv_anc] = cur[sub_key][nested_key]
                elif sv_str[0] in "{[" and _yaml_flow_delta(sv_str) > 0:
                    flow_buf = [sv_str]
                    flow_depth = _yaml_flow_delta(sv_str)
                    flow_mode = "sub_prop"
                    flow_key = sk_u
                    flow_anchor = sv_anc
                    continue
                else:
                    _yaml_assign_map_value(cur[sub_key], sk_u, sv_str, anchors, sv_anc)

    _flush_cur()
    return entries


def parse_uri_lines(text: str, stats: dict = None):
    """Parse vless://, trojan://, vmess://, hysteria2:// / hy2://, tuic://, ss:// (+shadow-tls), anytls://, wireguard://, socks5://, http(s)://, shadowtls://, mieru:// URIs."""
    raw = text.strip()
    if "://" not in raw:
        raw = _b64_decode_text(raw)
        if not raw or "://" not in raw:
            return []
    nodes = []
    for line in raw.splitlines():
        line = line.strip()
        if not line or "://" not in line:
            continue
        try:
            u = urllib.parse.urlsplit(line)
            scheme = u.scheme.lower()
            raw_qs = {k.lower(): v for k, v in urllib.parse.parse_qsl(u.query)}
            raw_insec = any(
                str(raw_qs.get(k) or "").strip().lower() in ("1", "true", "yes")
                for k in ("insecure", "allowinsecure", "allow_insecure", "skip-cert-verify")
            )
            if scheme == "vmess":
                raw_vm = line.split("://", 1)[1].strip()
                vm_b64_body = raw_vm.split("#", 1)[0].split("?", 1)[0].strip()
                if "@" not in vm_b64_body:
                    decoded_vm = _b64_decode_text(vm_b64_body)
                    if decoded_vm.lstrip().startswith("{"):
                        try:
                            vm_obj = json.loads(decoded_vm)
                        except Exception:
                            vm_obj = {}
                        if isinstance(vm_obj, dict) and vm_obj.get("add") and vm_obj.get("id"):
                            vm_srv = str(vm_obj.get("add") or "").strip()
                            vm_prt = _parse_valid_port(vm_obj.get("port"))
                            if vm_srv and vm_prt:
                                vm_raw_nm = str(vm_obj.get("ps") or urllib.parse.unquote(u.fragment or "") or vm_srv).strip()
                                vm_net = str(vm_obj.get("net") or "tcp").strip().lower()
                                if vm_net == "h2":
                                    vm_net = "http"
                                if vm_net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
                                    _stat_inc(stats, "unsupported_transport")
                                    continue
                                vm_tls = str(vm_obj.get("tls") or "").strip().lower() in ("tls", "1", "true", "xtls")
                                vm_sni = str(vm_obj.get("sni") or vm_obj.get("host") or vm_srv).strip()
                                vm_ent = {
                                    "name": clean_node_name(vm_raw_nm),
                                    "type": "vmess",
                                    "server": vm_srv,
                                    "port": str(vm_prt),
                                    "uuid": str(vm_obj["id"]).strip(),
                                    "alterId": int(vm_obj.get("aid") or 0),
                                    "cipher": str(vm_obj.get("scy") or "auto").strip() or "auto",
                                    "network": vm_net,
                                    "tls": "true" if vm_tls else "false",
                                    "servername": vm_sni,
                                    "client-fingerprint": str(vm_obj.get("fp") or "chrome").strip() or "chrome",
                                }
                                if _DEPRIORITIZE_RAW_RE.search(vm_raw_nm):
                                    vm_ent["_deprioritized"] = True
                                if _is_truthy_flag(vm_obj.get("skip-cert-verify") or vm_obj.get("allowInsecure")):
                                    vm_ent["skip-cert-verify"] = "true"
                                vm_alpn_raw = str(vm_obj.get("alpn") or "").strip()
                                if vm_alpn_raw:
                                    vm_ent["alpn"] = [a.strip() for a in vm_alpn_raw.split(",") if a.strip()]
                                vm_host = str(vm_obj.get("host") or "").strip()
                                vm_path = str(vm_obj.get("path") or "/").strip() or "/"
                                if vm_net == "ws":
                                    vm_ws = {"path": vm_path}
                                    if vm_host:
                                        vm_ws["headers"] = {"Host": vm_host}
                                    vm_ent["ws-opts"] = vm_ws
                                elif vm_net == "grpc":
                                    vm_ent["grpc-opts"] = {"grpc-service-name": vm_path.lstrip("/")}
                                elif vm_net == "httpupgrade":
                                    vm_hu = {"path": vm_path}
                                    if vm_host:
                                        vm_hu["headers"] = {"Host": vm_host}
                                    vm_ent["http-opts"] = vm_hu
                                elif vm_net == "http":
                                    vm_http = {"path": vm_path}
                                    if vm_host:
                                        vm_http["host"] = [h.strip() for h in vm_host.split(",") if h.strip()]
                                    vm_ent["http-opts"] = vm_http
                                nodes.append(vm_ent)
                            else:
                                _stat_inc(stats, "invalid_fields")
                        else:
                            _stat_inc(stats, "invalid_fields")
                    continue
            raw_name = urllib.parse.unquote(u.fragment or u.hostname or "Node")
            is_dep = bool(_DEPRIORITIZE_RAW_RE.search(raw_name))
            name = clean_node_name(raw_name)
            qs = raw_qs
            host = u.hostname or ""
            port = u.port or 443
            user = urllib.parse.unquote(u.username or "")
            is_insecure = raw_insec
            if scheme == "ss":
                raw_body = line.split("://", 1)[1].split("#", 1)[0].split("?", 1)[0]
                if "@" not in raw_body:
                    decoded_ss = _b64_decode_text(raw_body)
                    if "@" in decoded_ss and ":" in decoded_ss:
                        cred_part, addr_part = decoded_ss.rsplit("@", 1)
                        if ":" in cred_part and ":" in addr_part:
                            method, pw = cred_part.split(":", 1)
                            if addr_part.startswith("[") and "]:" in addr_part:
                                ss_host, ss_port = addr_part[1:].split("]:", 1)
                            else:
                                ss_host, ss_port = addr_part.rsplit(":", 1)
                            ss_host = ss_host.strip()
                            ss_port = ss_port.strip()
                            if ss_host and ss_port.isdigit():
                                ss_raw_name = urllib.parse.unquote(u.fragment or "") or ss_host
                                ss_ent = {
                                    "name": clean_node_name(ss_raw_name),
                                    "type": "ss",
                                    "server": ss_host,
                                    "port": ss_port,
                                    "cipher": method.strip(),
                                    "password": pw.strip(),
                                }
                                _attach_ss_plugin_opts(ss_ent, qs, is_insecure)
                                if _DEPRIORITIZE_RAW_RE.search(ss_raw_name):
                                    ss_ent["_deprioritized"] = True
                                nodes.append(ss_ent)
                            else:
                                _stat_inc(stats, "invalid_fields")
                        else:
                            _stat_inc(stats, "invalid_fields")
                    else:
                        _stat_inc(stats, "invalid_fields")
                    continue
                if not host:
                    _stat_inc(stats, "invalid_fields")
                    continue
                cred = user
                if ":" not in cred and cred:
                    cred = _b64_decode_text(cred)
                if ":" in cred:
                    method, pw = cred.split(":", 1)
                    ss_ent = {
                        "name": name,
                        "type": "ss",
                        "server": host,
                        "port": str(port),
                        "cipher": method.strip(),
                        "password": pw.strip(),
                    }
                    _attach_ss_plugin_opts(ss_ent, qs, is_insecure)
                    if is_dep:
                        ss_ent["_deprioritized"] = True
                    nodes.append(ss_ent)
                else:
                    _stat_inc(stats, "invalid_fields")
                continue
            if scheme in ("shadowtls", "shadow-tls") and "@" not in line.split("://", 1)[1].split("#", 1)[0].split("?", 1)[0]:
                raw_st_b64 = line.split("://", 1)[1].split("#", 1)[0].split("?", 1)[0].strip()
                dec_st = _b64_decode_text(raw_st_b64)
                if dec_st.lstrip().startswith("{"):
                    st_obj = json.loads(dec_st)
                    st_srv = str(st_obj.get("server") or st_obj.get("host") or "").strip()
                    st_prt = _parse_valid_port(st_obj.get("port"))
                    st_pw = str(st_obj.get("password") or "").strip()
                    st_sni = str(st_obj.get("sni") or st_obj.get("servername") or st_srv).strip()
                    st_ver = int(st_obj.get("version") or 3) if str(st_obj.get("version") or "3").isdigit() else 3
                    st_ver = st_ver if st_ver in (1, 2, 3) else 3
                    st_nm = clean_node_name(str(st_obj.get("name") or st_obj.get("ps") or urllib.parse.unquote(u.fragment or "") or st_srv))
                    ss_sub = st_obj.get("ss") or st_obj.get("shadowsocks")
                    if st_srv and st_prt and isinstance(ss_sub, dict) and ss_sub.get("method") and ss_sub.get("password"):
                        ss_ent = {
                            "name": st_nm,
                            "type": "ss",
                            "server": st_srv,
                            "port": str(st_prt),
                            "cipher": str(ss_sub["method"]).strip(),
                            "password": str(ss_sub["password"]).strip(),
                            "plugin": "shadow-tls",
                            "plugin-opts": {"host": st_sni, "version": st_ver, **({"password": st_pw} if st_pw else {})},
                        }
                        nodes.append(ss_ent)
                    elif st_srv and st_prt:
                        nodes.append({
                            "name": st_nm,
                            "type": "shadowtls",
                            "server": st_srv,
                            "port": str(st_prt),
                            "password": st_pw,
                            "sni": st_sni,
                            "version": st_ver,
                        })
                    else:
                        _stat_inc(stats, "invalid_fields")
                    continue
            if not host:
                _stat_inc(stats, "invalid_fields")
                continue
            if scheme == "vless":
                sec = (qs.get("security") or "").strip().lower()
                net = (qs.get("type") or "tcp").strip().lower()
                if net == "splithttp":
                    net = "xhttp"
                elif net == "h2":
                    net = "http"
                if net not in ("tcp", "ws", "grpc", "http", "httpupgrade", "xhttp"):
                    continue
                entry = {
                    "name": name,
                    "type": "vless",
                    "server": host,
                    "port": str(port),
                    "uuid": user,
                    "network": net,
                    "tls": "true" if sec in ("tls", "reality") else "false",
                    "servername": qs.get("sni") or qs.get("host") or host,
                    "flow": qs.get("flow", ""),
                    "client-fingerprint": qs.get("fp", "chrome"),
                }
                if is_dep:
                    entry["_deprioritized"] = True
                if is_insecure:
                    entry["skip-cert-verify"] = "true"
                if qs.get("alpn"):
                    alpn_parts = [a.strip() for a in qs["alpn"].split(",") if a.strip()]
                    if alpn_parts:
                        entry["alpn"] = alpn_parts
                if net == "ws":
                    ws_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        ws_opts["headers"] = {"Host": qs["host"].strip()}
                    entry["ws-opts"] = ws_opts
                elif net == "grpc":
                    entry["grpc-opts"] = {"grpc-service-name": qs.get("servicename") or qs.get("path") or ""}
                elif net == "httpupgrade":
                    hu_opts = {}
                    if qs.get("path"):
                        hu_opts["path"] = qs.get("path")
                    if qs.get("host"):
                        hu_opts["headers"] = {"Host": qs["host"].strip()}
                    if hu_opts:
                        entry["http-opts"] = hu_opts
                elif net == "http":
                    http_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        http_opts["host"] = [h.strip() for h in qs["host"].split(",") if h.strip()]
                    entry["http-opts"] = http_opts
                elif net == "xhttp":
                    xh_opts = {"path": (qs.get("path") or "/").strip() or "/"}
                    if qs.get("mode"):
                        xh_opts["mode"] = qs["mode"].strip()
                    if qs.get("host"):
                        xh_opts["host"] = qs["host"].strip()
                    extra_raw = qs.get("extra") or ""
                    if extra_raw:
                        try:
                            extra_obj = json.loads(extra_raw)
                        except Exception:
                            extra_obj = {}
                        if isinstance(extra_obj, dict):
                            xpad = str(extra_obj.get("xPaddingBytes") or extra_obj.get("x-padding-bytes") or "").strip()
                            if xpad:
                                xh_opts["x-padding-bytes"] = xpad
                            if _is_truthy_flag(extra_obj.get("noGRPCHeader") or extra_obj.get("no-grpc-header")):
                                xh_opts["no-grpc-header"] = True
                    entry["xhttp-opts"] = xh_opts
                if sec == "reality":
                    entry["reality-opts"] = {
                        "public-key": qs.get("pbk", ""),
                        "short-id": qs.get("sid", ""),
                    }
                nodes.append(entry)
            elif scheme in ("hysteria2", "hy2"):
                hy_pw = f"{user}:{urllib.parse.unquote(u.password)}" if u.password is not None else (user or qs.get("password", ""))
                hy_ent = {
                    "name": name,
                    "type": "hysteria2",
                    "server": host,
                    "port": str(port),
                    "password": hy_pw,
                    "sni": qs.get("sni") or host,
                }
                if is_dep:
                    hy_ent["_deprioritized"] = True
                if is_insecure:
                    hy_ent["skip-cert-verify"] = "true"
                if qs.get("obfs"):
                    hy_ent["obfs"] = qs.get("obfs")
                if qs.get("obfs-password"):
                    hy_ent["obfs-password"] = qs.get("obfs-password")
                nodes.append(hy_ent)
            elif scheme == "trojan":
                net = (qs.get("type") or "tcp").strip().lower()
                if net == "h2":
                    net = "http"
                if net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
                    continue
                ent = {
                    "name": name,
                    "type": "trojan",
                    "server": host,
                    "port": str(port),
                    "password": user,
                    "network": net,
                    "sni": qs.get("sni") or host,
                    "client-fingerprint": qs.get("fp") or "",
                }
                if is_dep:
                    ent["_deprioritized"] = True
                if is_insecure:
                    ent["skip-cert-verify"] = "true"
                if qs.get("alpn"):
                    alpn_parts = [a.strip() for a in qs["alpn"].split(",") if a.strip()]
                    if alpn_parts:
                        ent["alpn"] = alpn_parts
                if net == "ws":
                    ws_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        ws_opts["headers"] = {"Host": qs["host"].strip()}
                    ent["ws-opts"] = ws_opts
                elif net == "grpc":
                    ent["grpc-opts"] = {"grpc-service-name": qs.get("servicename") or qs.get("path") or ""}
                elif net == "httpupgrade":
                    hu_opts = {}
                    if qs.get("path"):
                        hu_opts["path"] = qs.get("path")
                    if qs.get("host"):
                        hu_opts["headers"] = {"Host": qs["host"].strip()}
                    if hu_opts:
                        ent["http-opts"] = hu_opts
                elif net == "http":
                    http_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        http_opts["host"] = [h.strip() for h in qs["host"].split(",") if h.strip()]
                    ent["http-opts"] = http_opts
                nodes.append(ent)
            elif scheme == "vmess":
                net = (qs.get("type") or "tcp").strip().lower()
                if net == "h2":
                    net = "http"
                if net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
                    continue
                sec = (qs.get("security") or "").strip().lower()
                ent = {
                    "name": name,
                    "type": "vmess",
                    "server": host,
                    "port": str(port),
                    "uuid": user,
                    "alterId": int(qs.get("aid") or 0),
                    "cipher": (qs.get("encryption") or "auto").strip() or "auto",
                    "network": net,
                    "tls": "true" if sec in ("tls", "xtls") or _is_truthy_flag(qs.get("tls")) else "false",
                    "servername": qs.get("sni") or qs.get("host") or host,
                    "client-fingerprint": qs.get("fp") or "chrome",
                }
                if is_dep:
                    ent["_deprioritized"] = True
                if is_insecure:
                    ent["skip-cert-verify"] = "true"
                if qs.get("alpn"):
                    alpn_parts = [a.strip() for a in qs["alpn"].split(",") if a.strip()]
                    if alpn_parts:
                        ent["alpn"] = alpn_parts
                if net == "ws":
                    ws_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        ws_opts["headers"] = {"Host": qs["host"].strip()}
                    ent["ws-opts"] = ws_opts
                elif net == "grpc":
                    ent["grpc-opts"] = {"grpc-service-name": qs.get("servicename") or qs.get("path") or ""}
                elif net == "httpupgrade":
                    hu_opts = {}
                    if qs.get("path"):
                        hu_opts["path"] = qs.get("path")
                    if qs.get("host"):
                        hu_opts["headers"] = {"Host": qs["host"].strip()}
                    if hu_opts:
                        ent["http-opts"] = hu_opts
                elif net == "http":
                    http_opts = {"path": qs.get("path") or "/"}
                    if qs.get("host"):
                        http_opts["host"] = [h.strip() for h in qs["host"].split(",") if h.strip()]
                    ent["http-opts"] = http_opts
                nodes.append(ent)
            elif scheme == "tuic":
                tu_uid = user
                tu_pw = urllib.parse.unquote(u.password or qs.get("password") or "")
                if ":" in tu_uid and not tu_pw:
                    tu_uid, tu_pw = tu_uid.split(":", 1)
                if not tu_uid or not tu_pw:
                    continue
                tu_ent = {
                    "name": name,
                    "type": "tuic",
                    "server": host,
                    "port": str(port),
                    "uuid": tu_uid,
                    "password": tu_pw,
                    "sni": qs.get("sni") or host,
                    "congestion-controller": (qs.get("congestion_control") or qs.get("congestion-controller") or "bbr").strip(),
                    "udp-relay-mode": (qs.get("udp_relay_mode") or qs.get("udp-relay-mode") or "native").strip(),
                }
                if is_dep:
                    tu_ent["_deprioritized"] = True
                if is_insecure:
                    tu_ent["skip-cert-verify"] = "true"
                if qs.get("alpn"):
                    alpn_parts = [a.strip() for a in qs["alpn"].split(",") if a.strip()]
                    if alpn_parts:
                        tu_ent["alpn"] = alpn_parts
                nodes.append(tu_ent)
            elif scheme == "anytls":
                any_pw = f"{user}:{urllib.parse.unquote(u.password)}" if u.password is not None else (user or qs.get("password", ""))
                if not any_pw:
                    continue
                any_ent = {
                    "name": name,
                    "type": "anytls",
                    "server": host,
                    "port": str(port),
                    "password": any_pw,
                    "sni": qs.get("sni") or host,
                    "client-fingerprint": qs.get("fp") or "chrome",
                }
                if is_dep:
                    any_ent["_deprioritized"] = True
                if is_insecure:
                    any_ent["skip-cert-verify"] = "true"
                if qs.get("alpn"):
                    alpn_parts = [a.strip() for a in qs["alpn"].split(",") if a.strip()]
                    if alpn_parts:
                        any_ent["alpn"] = alpn_parts
                for ik in ("idle-session-check-interval", "idle-session-timeout", "min-idle-session"):
                    qk = ik.replace("-", "_")
                    iv_raw = qs.get(ik) or qs.get(qk)
                    if iv_raw and str(iv_raw).strip().isdigit():
                        any_ent[ik] = int(str(iv_raw).strip())
                nodes.append(any_ent)
            elif scheme in ("wireguard", "wg"):
                wg_priv = (
                    f"{user}:{urllib.parse.unquote(u.password)}"
                    if u.password is not None
                    else (user or qs.get("privatekey") or qs.get("private_key") or qs.get("secretkey") or "")
                ).strip()
                wg_pub = (qs.get("publickey") or qs.get("public_key") or qs.get("peerpublickey") or "").strip()
                if not wg_priv or not wg_pub:
                    continue
                wg_port = u.port or 51820
                wg_v4, wg_v6, wg_cidrs = _split_wg_addresses(qs.get("address") or qs.get("ip") or "")
                if not wg_cidrs:
                    continue
                wg_ent = {
                    "name": name,
                    "type": "wireguard",
                    "server": host,
                    "port": str(wg_port),
                    "private-key": wg_priv,
                    "public-key": wg_pub,
                }
                if wg_v4:
                    wg_ent["ip"] = wg_v4
                if wg_v6:
                    wg_ent["ipv6"] = wg_v6
                wg_ent["address"] = wg_cidrs
                if is_dep:
                    wg_ent["_deprioritized"] = True
                wg_psk = (qs.get("presharedkey") or qs.get("pre_shared_key") or qs.get("pre-shared-key") or qs.get("psk") or "").strip()
                if wg_psk:
                    wg_ent["pre-shared-key"] = wg_psk
                wg_res = _parse_wg_reserved(qs.get("reserved"))
                if wg_res:
                    wg_ent["reserved"] = wg_res
                wg_mtu_s = str(qs.get("mtu") or "").strip()
                if wg_mtu_s.isdigit() and 576 <= int(wg_mtu_s) <= 9000:
                    wg_ent["mtu"] = int(wg_mtu_s)
                awg_opts = _extract_amnezia_wg_opts({k: qs.get(k) for k in _AWG_INT_KEYS if k in qs})
                if awg_opts:
                    wg_ent["amnezia-wg-option"] = awg_opts
                nodes.append(wg_ent)
            elif scheme in ("socks5", "socks", "socks5h"):
                sk_port = u.port or 1080
                sk_user = user
                sk_pw = urllib.parse.unquote(u.password) if u.password is not None else ""
                if sk_user and u.password is None and ":" not in sk_user and len(sk_user) >= 8 and len(sk_user) % 4 == 0 and re.fullmatch(r"[A-Za-z0-9+/_-]+={0,2}", sk_user):
                    dec_sk = _b64_decode_text(sk_user)
                    if dec_sk and ":" in dec_sk and dec_sk.isascii() and all(32 <= ord(ch) <= 126 for ch in dec_sk):
                        sk_user, sk_pw = dec_sk.split(":", 1)
                sec = (qs.get("security") or "").strip().lower()
                sk_tls = sec in ("tls", "xtls") or _is_truthy_flag(qs.get("tls"))
                sk_ent = {
                    "name": name,
                    "type": "socks5",
                    "server": host,
                    "port": str(sk_port),
                }
                if sk_user:
                    sk_ent["username"] = sk_user
                if sk_pw:
                    sk_ent["password"] = sk_pw
                if sk_tls:
                    sk_ent["tls"] = "true"
                    sk_ent["sni"] = qs.get("sni") or host
                if is_insecure:
                    sk_ent["skip-cert-verify"] = "true"
                if is_dep:
                    sk_ent["_deprioritized"] = True
                nodes.append(sk_ent)
            elif scheme in ("http", "https"):
                hp_port = _parse_valid_port(u.port)
                if not hp_port or (u.path or "") not in ("", "/"):
                    _stat_inc(stats, "invalid_fields")
                    continue
                sec = (qs.get("security") or "").strip().lower()
                hp_tls = (scheme == "https") or sec in ("tls", "xtls") or _is_truthy_flag(qs.get("tls"))
                hp_ent = {
                    "name": name,
                    "type": "http",
                    "server": host,
                    "port": str(hp_port),
                }
                if user:
                    hp_ent["username"] = user
                if u.password is not None:
                    hp_ent["password"] = urllib.parse.unquote(u.password)
                if hp_tls:
                    hp_ent["tls"] = "true"
                    hp_ent["sni"] = qs.get("sni") or host
                if is_insecure:
                    hp_ent["skip-cert-verify"] = "true"
                if is_dep:
                    hp_ent["_deprioritized"] = True
                nodes.append(hp_ent)
            elif scheme in ("shadowtls", "shadow-tls"):
                st_pw = urllib.parse.unquote(u.password) if u.password is not None else (user or qs.get("password", ""))
                st_ver_s = str(qs.get("version") or "3").strip()
                st_ver = int(st_ver_s) if st_ver_s.isdigit() and int(st_ver_s) in (1, 2, 3) else 3
                st_sni = str(qs.get("sni") or qs.get("host") or host).strip()
                if st_ver >= 2 and not st_pw:
                    _stat_inc(stats, "invalid_fields")
                    continue
                ss_spec = str(qs.get("ss") or qs.get("shadowsocks") or "").strip()
                if ss_spec:
                    if ":" not in ss_spec:
                        ss_spec = _b64_decode_text(ss_spec)
                    if ":" in ss_spec:
                        ss_c, ss_p = ss_spec.split(":", 1)
                        ss_ent = {
                            "name": name,
                            "type": "ss",
                            "server": host,
                            "port": str(port),
                            "cipher": ss_c.strip(),
                            "password": ss_p.strip(),
                            "plugin": "shadow-tls",
                            "plugin-opts": {
                                "host": st_sni,
                                "version": st_ver,
                                **({"password": st_pw} if st_pw else {}),
                            },
                        }
                        if qs.get("fp"):
                            ss_ent["plugin-opts"]["client-fingerprint"] = qs["fp"].strip()
                        if is_insecure:
                            ss_ent["skip-cert-verify"] = "true"
                        if is_dep:
                            ss_ent["_deprioritized"] = True
                        nodes.append(ss_ent)
                        continue
                st_ent = {
                    "name": name,
                    "type": "shadowtls",
                    "server": host,
                    "port": str(port),
                    "password": st_pw,
                    "sni": st_sni,
                    "version": st_ver,
                }
                if is_insecure:
                    st_ent["skip-cert-verify"] = "true"
                if is_dep:
                    st_ent["_deprioritized"] = True
                nodes.append(st_ent)
            elif scheme == "mieru":
                mr_user = user
                mr_pw = urllib.parse.unquote(u.password) if u.password is not None else str(qs.get("password") or "").strip()
                if mr_user and not mr_pw and ":" not in mr_user and len(mr_user) >= 8 and len(mr_user) % 4 == 0 and re.fullmatch(r"[A-Za-z0-9+/_-]+={0,2}", mr_user):
                    dec_mr = _b64_decode_text(mr_user)
                    if dec_mr and ":" in dec_mr and dec_mr.isascii() and all(32 <= ord(ch) <= 126 for ch in dec_mr):
                        mr_user, mr_pw = dec_mr.split(":", 1)
                mr_prt = _parse_valid_port(u.port or qs.get("port"))
                mr_pr_range = _parse_valid_port_range(qs.get("port-range") or qs.get("port_range") or "")
                if not mr_user or not mr_pw or (not mr_prt and not mr_pr_range):
                    _stat_inc(stats, "invalid_fields")
                    continue
                mr_tr = str(qs.get("transport") or qs.get("protocol") or "TCP").strip().upper()
                mr_tr = "UDP" if mr_tr == "UDP" else "TCP"
                mr_mx = str(qs.get("multiplexing") or "MULTIPLEXING_LOW").strip().upper()
                if mr_mx not in _MIERU_MULTIPLEX_VALUES:
                    mr_mx = "MULTIPLEXING_LOW"
                mr_ent = {
                    "name": name,
                    "type": "mieru",
                    "server": host,
                    "transport": mr_tr,
                    "username": mr_user,
                    "password": mr_pw,
                    "multiplexing": mr_mx,
                }
                if mr_prt:
                    mr_ent["port"] = str(mr_prt)
                if mr_pr_range:
                    mr_ent["port-range"] = mr_pr_range
                mr_hs = str(qs.get("handshake-mode") or qs.get("handshake_mode") or "").strip().upper()
                if mr_hs in ("HANDSHAKE_STANDARD", "HANDSHAKE_NO_WAIT"):
                    mr_ent["handshake-mode"] = mr_hs
                if is_dep:
                    mr_ent["_deprioritized"] = True
                nodes.append(mr_ent)
            else:
                if re.fullmatch(r"[a-z0-9][a-z0-9+.-]{0,20}", scheme):
                    _stat_inc(stats, f"unsupported_{scheme}")
        except Exception:
            _stat_inc(stats, "invalid_fields")
            continue
    return nodes


def parse_singbox_json_outbounds(raw_txt: str, stats: dict = None):
    s = (raw_txt or "").strip()
    if not s.startswith("{"):
        return []
    try:
        obj = json.loads(s)
    except Exception:
        return []
    outs = obj.get("outbounds")
    if not isinstance(outs, list):
        return []
    shadowtls_by_tag = {}
    for o in outs:
        if isinstance(o, dict) and str(o.get("type") or "").strip().lower() == "shadowtls":
            tname = str(o.get("tag") or "").strip()
            if tname and str(o.get("server") or "").strip() and _parse_valid_port(o.get("server_port")):
                shadowtls_by_tag[tname] = o
    referenced_st_tags = set()
    _sb_known_types = {
        "vless", "hysteria2", "trojan", "shadowsocks", "vmess",
        "tuic", "anytls", "socks", "http", "wireguard", "shadowtls",
    }
    _sb_utility_types = {"direct", "block", "dns", "selector", "urltest"}
    nodes = []
    for o in outs:
        if not isinstance(o, dict):
            continue
        ot = str(o.get("type") or "").strip().lower()
        if ot in _sb_utility_types or ot == "shadowtls":
            continue
        srv = str(o.get("server") or "").strip()
        prt = str(o.get("server_port") or "").strip()
        nm = str(o.get("tag") or srv).strip()
        st_helper = None
        if ot == "shadowsocks":
            dt_tag = str(o.get("detour") or "").strip()
            if dt_tag and dt_tag in shadowtls_by_tag:
                st_helper = shadowtls_by_tag[dt_tag]
                referenced_st_tags.add(dt_tag)
                if not srv:
                    srv = str(st_helper.get("server") or "").strip()
                if not prt:
                    prt = str(st_helper.get("server_port") or "").strip()
                if not nm:
                    nm = str(o.get("tag") or srv).strip()
        if ot not in _sb_known_types:
            if re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,24}", ot):
                _stat_inc(stats, f"unsupported_{ot}")
            else:
                _stat_inc(stats, "unsupported_protocol")
            continue
        if not srv or not prt:
            _stat_inc(stats, "invalid_fields")
            continue
        tls = o.get("tls") if isinstance(o.get("tls"), dict) else {}
        sni = str(tls.get("server_name") or srv).strip()
        if ot == "vless" and o.get("uuid"):
            tr_obj = o.get("transport") if isinstance(o.get("transport"), dict) else {}
            net = str(tr_obj.get("type") or "tcp")
            ent = {
                "name": nm,
                "type": "vless",
                "server": srv,
                "port": prt,
                "uuid": str(o["uuid"]),
                "network": net,
                "tls": "true" if tls.get("enabled") else "false",
                "servername": sni,
                "flow": str(o.get("flow") or ""),
                "client-fingerprint": str((tls.get("utls") or {}).get("fingerprint") or "chrome"),
            }
            if _is_truthy_flag(tls.get("insecure")):
                ent["skip-cert-verify"] = "true"
            if _is_truthy_flag(tls.get("fragment")):
                ent["tls-fragment"] = "true"
            if isinstance(tls.get("alpn"), list) and tls["alpn"]:
                ent["alpn"] = [str(a).strip() for a in tls["alpn"] if str(a).strip()]
            if net == "ws":
                ws_opts = {"path": str(tr_obj.get("path") or "/")}
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    ws_opts["headers"] = {
                        ("Host" if str(hk).strip().lower() == "host" else str(hk).strip()): str(hv).strip()
                        for hk, hv in tr_obj["headers"].items()
                        if str(hk).strip() and str(hv or "").strip()
                    }
                ent["ws-opts"] = ws_opts
            elif net == "grpc" and tr_obj.get("service_name"):
                ent["grpc-opts"] = {"grpc-service-name": str(tr_obj["service_name"])}
            elif net == "httpupgrade":
                hu_opts = {}
                if tr_obj.get("path"):
                    hu_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    hu_opts["headers"] = {"Host": str(tr_obj["host"]).strip()}
                if hu_opts:
                    ent["http-opts"] = hu_opts
            elif net == "http":
                http_opts = {}
                if tr_obj.get("path"):
                    http_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    http_opts["host"] = tr_obj["host"] if isinstance(tr_obj["host"], list) else [str(tr_obj["host"]).strip()]
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    http_opts["headers"] = dict(tr_obj["headers"])
                if http_opts:
                    ent["http-opts"] = http_opts
            rl = tls.get("reality") if isinstance(tls.get("reality"), dict) else {}
            if rl.get("enabled") and rl.get("public_key"):
                ent["reality-opts"] = {"public-key": str(rl["public_key"]), "short-id": str(rl.get("short_id") or "")}
            nodes.append(ent)
        elif ot == "hysteria2" and o.get("password"):
            hy_ent = {"name": nm, "type": "hysteria2", "server": srv, "port": prt, "password": str(o["password"]), "sni": sni}
            if tls.get("insecure"):
                hy_ent["skip-cert-verify"] = "true"
            obfs_obj = o.get("obfs") if isinstance(o.get("obfs"), dict) else {}
            if obfs_obj.get("type"):
                hy_ent["obfs"] = str(obfs_obj["type"])
                if obfs_obj.get("password"):
                    hy_ent["obfs-password"] = str(obfs_obj["password"])
            nodes.append(hy_ent)
        elif ot == "trojan" and o.get("password"):
            tr_obj = o.get("transport") if isinstance(o.get("transport"), dict) else {}
            net = str(tr_obj.get("type") or "tcp")
            ent = {
                "name": nm,
                "type": "trojan",
                "server": srv,
                "port": prt,
                "password": str(o["password"]),
                "network": net,
                "sni": sni,
                "client-fingerprint": str((tls.get("utls") or {}).get("fingerprint") or ""),
            }
            if _is_truthy_flag(tls.get("insecure")):
                ent["skip-cert-verify"] = "true"
            if _is_truthy_flag(tls.get("fragment")):
                ent["tls-fragment"] = "true"
            if isinstance(tls.get("alpn"), list) and tls["alpn"]:
                ent["alpn"] = [str(a).strip() for a in tls["alpn"] if str(a).strip()]
            if net == "ws":
                ws_opts = {"path": str(tr_obj.get("path") or "/")}
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    ws_opts["headers"] = {
                        ("Host" if str(hk).strip().lower() == "host" else str(hk).strip()): str(hv).strip()
                        for hk, hv in tr_obj["headers"].items()
                        if str(hk).strip() and str(hv or "").strip()
                    }
                ent["ws-opts"] = ws_opts
            elif net == "grpc" and tr_obj.get("service_name"):
                ent["grpc-opts"] = {"grpc-service-name": str(tr_obj["service_name"])}
            elif net == "httpupgrade":
                hu_opts = {}
                if tr_obj.get("path"):
                    hu_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    hu_opts["headers"] = {"Host": str(tr_obj["host"]).strip()}
                if hu_opts:
                    ent["http-opts"] = hu_opts
            elif net == "http":
                http_opts = {}
                if tr_obj.get("path"):
                    http_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    http_opts["host"] = tr_obj["host"] if isinstance(tr_obj["host"], list) else [str(tr_obj["host"]).strip()]
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    http_opts["headers"] = dict(tr_obj["headers"])
                if http_opts:
                    ent["http-opts"] = http_opts
            nodes.append(ent)
        elif ot == "shadowsocks" and o.get("method") and o.get("password"):
            ss_ent = {
                "name": nm,
                "type": "ss",
                "server": srv,
                "port": prt,
                "cipher": str(o["method"]),
                "password": str(o["password"]),
            }
            if st_helper is not None:
                st_tls = st_helper.get("tls") if isinstance(st_helper.get("tls"), dict) else {}
                st_sni = str(st_tls.get("server_name") or srv).strip()
                try:
                    st_ver = int(st_helper.get("version") or 3)
                except Exception:
                    st_ver = 3
                if st_ver not in (1, 2, 3):
                    st_ver = 3
                st_pw = str(st_helper.get("password") or "").strip()
                popts = {"host": st_sni, "version": st_ver}
                if st_pw:
                    popts["password"] = st_pw
                if _is_truthy_flag(st_tls.get("insecure")):
                    popts["skip-cert-verify"] = True
                if isinstance(st_tls.get("alpn"), list) and st_tls["alpn"]:
                    popts["alpn"] = [str(a).strip() for a in st_tls["alpn"] if str(a).strip()]
                fp_st = str((st_tls.get("utls") or {}).get("fingerprint") or "").strip()
                if fp_st:
                    popts["client-fingerprint"] = fp_st
                ss_ent["plugin"] = "shadow-tls"
                ss_ent["plugin-opts"] = popts
            nodes.append(ss_ent)
        elif ot == "vmess" and o.get("uuid"):
            tr_obj = o.get("transport") if isinstance(o.get("transport"), dict) else {}
            net = str(tr_obj.get("type") or "tcp").strip().lower()
            ent = {
                "name": nm,
                "type": "vmess",
                "server": srv,
                "port": prt,
                "uuid": str(o["uuid"]),
                "alterId": int(o.get("alter_id") or 0),
                "cipher": str(o.get("security") or "auto"),
                "network": net,
                "tls": "true" if tls.get("enabled") else "false",
                "servername": sni,
                "client-fingerprint": str((tls.get("utls") or {}).get("fingerprint") or "chrome"),
            }
            if _is_truthy_flag(tls.get("insecure")):
                ent["skip-cert-verify"] = "true"
            if isinstance(tls.get("alpn"), list) and tls["alpn"]:
                ent["alpn"] = [str(a).strip() for a in tls["alpn"] if str(a).strip()]
            if net == "ws":
                ws_opts = {"path": str(tr_obj.get("path") or "/")}
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    ws_opts["headers"] = {
                        ("Host" if str(hk).strip().lower() == "host" else str(hk).strip()): str(hv).strip()
                        for hk, hv in tr_obj["headers"].items()
                        if str(hk).strip() and str(hv or "").strip()
                    }
                ent["ws-opts"] = ws_opts
            elif net == "grpc" and tr_obj.get("service_name"):
                ent["grpc-opts"] = {"grpc-service-name": str(tr_obj["service_name"])}
            elif net == "httpupgrade":
                hu_opts = {}
                if tr_obj.get("path"):
                    hu_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    hu_opts["headers"] = {"Host": str(tr_obj["host"]).strip()}
                if hu_opts:
                    ent["http-opts"] = hu_opts
            elif net == "http":
                http_opts = {}
                if tr_obj.get("path"):
                    http_opts["path"] = str(tr_obj["path"])
                if tr_obj.get("host"):
                    http_opts["host"] = tr_obj["host"] if isinstance(tr_obj["host"], list) else [str(tr_obj["host"]).strip()]
                if isinstance(tr_obj.get("headers"), dict) and tr_obj["headers"]:
                    http_opts["headers"] = dict(tr_obj["headers"])
                if http_opts:
                    ent["http-opts"] = http_opts
            nodes.append(ent)
        elif ot == "tuic" and o.get("uuid") and o.get("password"):
            tu_ent = {
                "name": nm,
                "type": "tuic",
                "server": srv,
                "port": prt,
                "uuid": str(o["uuid"]),
                "password": str(o["password"]),
                "sni": sni,
                "congestion-controller": str(o.get("congestion_control") or "bbr"),
                "udp-relay-mode": str(o.get("udp_relay_mode") or "native"),
            }
            if _is_truthy_flag(tls.get("insecure")):
                tu_ent["skip-cert-verify"] = "true"
            if isinstance(tls.get("alpn"), list) and tls["alpn"]:
                tu_ent["alpn"] = [str(a).strip() for a in tls["alpn"] if str(a).strip()]
            nodes.append(tu_ent)
        elif ot == "anytls" and o.get("password"):
            any_ent = {
                "name": nm,
                "type": "anytls",
                "server": srv,
                "port": prt,
                "password": str(o["password"]),
                "sni": sni,
                "client-fingerprint": str((tls.get("utls") or {}).get("fingerprint") or "chrome"),
            }
            if _is_truthy_flag(tls.get("insecure")):
                any_ent["skip-cert-verify"] = "true"
            if isinstance(tls.get("alpn"), list) and tls["alpn"]:
                any_ent["alpn"] = [str(a).strip() for a in tls["alpn"] if str(a).strip()]
            nodes.append(any_ent)
        elif ot == "socks":
            sk_ent = {"name": nm, "type": "socks5", "server": srv, "port": prt}
            if o.get("username"):
                sk_ent["username"] = str(o["username"])
            if o.get("password"):
                sk_ent["password"] = str(o["password"])
            if tls.get("enabled"):
                sk_ent["tls"] = "true"
                sk_ent["sni"] = sni
            if _is_truthy_flag(tls.get("insecure")):
                sk_ent["skip-cert-verify"] = "true"
            nodes.append(sk_ent)
        elif ot == "http":
            hp_ent = {"name": nm, "type": "http", "server": srv, "port": prt}
            if o.get("username"):
                hp_ent["username"] = str(o["username"])
            if o.get("password"):
                hp_ent["password"] = str(o["password"])
            if tls.get("enabled"):
                hp_ent["tls"] = "true"
                hp_ent["sni"] = sni
            if _is_truthy_flag(tls.get("insecure")):
                hp_ent["skip-cert-verify"] = "true"
            nodes.append(hp_ent)
        elif ot == "wireguard" and o.get("private_key") and o.get("peer_public_key"):
            v4_b, v6_b, cidrs = _split_wg_addresses(o.get("local_address"))
            if cidrs:
                wg_ent = {
                    "name": nm,
                    "type": "wireguard",
                    "server": srv,
                    "port": prt,
                    "private-key": str(o["private_key"]),
                    "public-key": str(o["peer_public_key"]),
                    "address": cidrs,
                }
                if v4_b:
                    wg_ent["ip"] = v4_b
                if v6_b:
                    wg_ent["ipv6"] = v6_b
                if o.get("pre_shared_key"):
                    wg_ent["pre-shared-key"] = str(o["pre_shared_key"])
                res_v = _parse_wg_reserved(o.get("reserved"))
                if res_v:
                    wg_ent["reserved"] = res_v
                if str(o.get("mtu") or "").isdigit():
                    wg_ent["mtu"] = int(o["mtu"])
                nodes.append(wg_ent)
        else:
            _stat_inc(stats, "invalid_fields")

    for tname, st_ob in shadowtls_by_tag.items():
        if tname in referenced_st_tags:
            continue
        st_tls = st_ob.get("tls") if isinstance(st_ob.get("tls"), dict) else {}
        try:
            st_ver = int(st_ob.get("version") or 3)
        except Exception:
            st_ver = 3
        st_ent = {
            "name": tname,
            "type": "shadowtls",
            "server": str(st_ob["server"]).strip(),
            "port": str(st_ob["server_port"]).strip(),
            "password": str(st_ob.get("password") or "").strip(),
            "sni": str(st_tls.get("server_name") or st_ob["server"]).strip(),
            "version": st_ver if st_ver in (1, 2, 3) else 3,
        }
        if _is_truthy_flag(st_tls.get("insecure")):
            st_ent["skip-cert-verify"] = "true"
        nodes.append(st_ent)

    eps = obj.get("endpoints")
    if isinstance(eps, list):
        for ep in eps:
            if not isinstance(ep, dict) or str(ep.get("type") or "").lower() != "wireguard":
                continue
            peers = ep.get("peers")
            p0 = next((p for p in peers if isinstance(p, dict)), None) if isinstance(peers, list) else None
            if not p0:
                continue
            ep_srv = str(p0.get("address") or "").strip()
            ep_prt = str(p0.get("port") or "").strip()
            ep_pub = str(p0.get("public_key") or "").strip()
            ep_priv = str(ep.get("private_key") or "").strip()
            if not ep_srv or not ep_prt or not ep_pub or not ep_priv:
                continue
            v4_b, v6_b, cidrs = _split_wg_addresses(ep.get("address"))
            if not cidrs:
                continue
            ep_nm = str(ep.get("tag") or ep_srv).strip()
            wg_ent = {
                "name": ep_nm,
                "type": "wireguard",
                "server": ep_srv,
                "port": ep_prt,
                "private-key": ep_priv,
                "public-key": ep_pub,
                "address": cidrs,
            }
            if v4_b:
                wg_ent["ip"] = v4_b
            if v6_b:
                wg_ent["ipv6"] = v6_b
            if p0.get("pre_shared_key"):
                wg_ent["pre-shared-key"] = str(p0["pre_shared_key"])
            res_v = _parse_wg_reserved(p0.get("reserved"))
            if res_v:
                wg_ent["reserved"] = res_v
            if str(ep.get("mtu") or "").isdigit():
                wg_ent["mtu"] = int(ep["mtu"])
            nodes.append(wg_ent)
    return nodes


_XRAY_BANNER_REMARK_RE = re.compile(r"^\s*[⬇️⬆️⬇⬆👇👆—–\-=]+")


def parse_xray_json_array_nodes(raw_txt: str, whitelist_only: bool = False, stats: dict = None) -> list:
    """Extract VLESS/Trojan entries from Xray/v2rayNG JSON-array profiles (e.g. hidden БС/WL bypasses)."""
    s = (raw_txt or "").strip()
    if not s.startswith("["):
        return []
    try:
        items = json.loads(s)
    except Exception:
        return []
    if not isinstance(items, list):
        return []

    nodes = []
    for item in items:
        if not isinstance(item, dict):
            continue
        raw_rem = str(item.get("remarks") or item.get("ps") or "").strip()
        if not raw_rem or _XRAY_BANNER_REMARK_RE.match(raw_rem):
            continue
        if EXCLUDE_RE.search(_strip_provider_suffix(raw_rem)):
            _stat_inc(stats, "excluded_stub")
            continue
        is_dep = bool(_DEPRIORITIZE_RAW_RE.search(raw_rem))
        rem = clean_node_name(raw_rem)
        rem_base = _strip_provider_suffix(rem)
        if not rem or not rem_base or EXCLUDE_RE.search(rem_base):
            _stat_inc(stats, "excluded_stub")
            continue
        if whitelist_only and not WHITELIST_NODE_RE.search(rem_base):
            continue

        obs = item.get("outbounds")
        if not isinstance(obs, list):
            _stat_inc(stats, "invalid_fields")
            continue
        cands = [
            o for o in obs
            if isinstance(o, dict)
            and str(o.get("protocol") or "").strip().lower() in ("vless", "trojan")
            and "decoy" not in str(o.get("tag") or "").strip().lower()
        ]
        if not cands:
            other_protos = [
                str(o.get("protocol") or "").strip().lower()
                for o in obs
                if isinstance(o, dict)
                and str(o.get("protocol") or "").strip().lower() not in ("", "freedom", "blackhole", "dns", "loopback")
            ]
            if other_protos:
                op = other_protos[0]
                _stat_inc(stats, f"unsupported_{op}" if re.fullmatch(r"[a-z0-9_-]{1,24}", op) else "unsupported_protocol")
            continue

        if whitelist_only or WHITELIST_NODE_RE.search(rem):
            def _wl_prio(ob):
                otag = str(ob.get("tag") or "").lower()
                onet = str((ob.get("streamSettings") or {}).get("network") or "tcp").strip().lower()
                if onet == "splithttp":
                    onet = "xhttp"
                is_wl_tag = ("wl" in otag or "whitelist" in otag)
                net_rank = 0 if onet == "xhttp" else (1 if onet in ("ws", "httpupgrade", "grpc") else 2)
                return (0 if is_wl_tag else 1, net_rank)
            cands.sort(key=_wl_prio)

        emitted_item = False
        had_bad_net = False
        for o in cands:
            proto = str(o.get("protocol") or "").strip().lower()
            ss = o.get("streamSettings") if isinstance(o.get("streamSettings"), dict) else {}
            net = str(ss.get("network") or "tcp").strip().lower()
            if net == "splithttp":
                net = "xhttp"
            allowed_nets = ("tcp", "ws", "grpc", "http", "httpupgrade", "xhttp") if proto == "vless" else ("tcp", "ws", "grpc", "http", "httpupgrade")
            if net not in allowed_nets:
                had_bad_net = True
                continue

            settings = o.get("settings") if isinstance(o.get("settings"), dict) else {}
            if proto == "vless":
                vnext = settings.get("vnext")
                if not isinstance(vnext, list) or not vnext or not isinstance(vnext[0], dict):
                    continue
                srv_obj = vnext[0]
                users = srv_obj.get("users")
                if not isinstance(users, list) or not users or not isinstance(users[0], dict):
                    continue
                srv = str(srv_obj.get("address") or "").strip()
                prt = _parse_valid_port(srv_obj.get("port"))
                uid = str(users[0].get("id") or "").strip()
                flow = str(users[0].get("flow") or "").strip()
                if not srv or not prt or not uid:
                    continue
                ent = {
                    "name": rem,
                    "type": "vless",
                    "server": srv,
                    "port": prt,
                    "uuid": uid,
                    "network": net,
                    "flow": flow,
                }
            else:
                servers = settings.get("servers")
                if not isinstance(servers, list) or not servers or not isinstance(servers[0], dict):
                    continue
                srv_obj = servers[0]
                srv = str(srv_obj.get("address") or "").strip()
                prt = _parse_valid_port(srv_obj.get("port"))
                pw = str(srv_obj.get("password") or "").strip()
                if not srv or not prt or not pw:
                    continue
                ent = {
                    "name": rem,
                    "type": "trojan",
                    "server": srv,
                    "port": prt,
                    "password": pw,
                    "network": net,
                }

            sec = str(ss.get("security") or "").strip().lower()
            if sec == "reality":
                ro = ss.get("realitySettings") if isinstance(ss.get("realitySettings"), dict) else {}
                sni_val = str(ro.get("serverName") or srv).strip()
                fp_val = str(ro.get("fingerprint") or "chrome").strip() or "chrome"
                ent["tls"] = "true"
                if proto == "vless":
                    ent["servername"] = sni_val
                else:
                    ent["sni"] = sni_val
                ent["client-fingerprint"] = fp_val
                pbk = str(ro.get("publicKey") or "").strip()
                if pbk:
                    ent["reality-opts"] = {"public-key": pbk, "short-id": str(ro.get("shortId") or "").strip()}
            elif sec == "tls":
                to = ss.get("tlsSettings") if isinstance(ss.get("tlsSettings"), dict) else {}
                sni_val = str(to.get("serverName") or srv).strip()
                verify_name = str(to.get("verifyPeerCertByName") or "").strip()
                fp_val = str(to.get("fingerprint") or "chrome").strip() or "chrome"
                ent["tls"] = "true"
                if proto == "vless":
                    ent["servername"] = sni_val
                else:
                    ent["sni"] = sni_val
                ent["client-fingerprint"] = fp_val
                if isinstance(to.get("alpn"), list):
                    alpn_vals = [str(a).strip() for a in to["alpn"] if str(a).strip()]
                    if alpn_vals:
                        ent["alpn"] = alpn_vals
                allow_insec = str(to.get("allowInsecure") or "").strip().lower() in ("true", "1", "yes")
                if allow_insec or (verify_name and verify_name.lower() != sni_val.lower()):
                    ent["skip-cert-verify"] = "true"
            else:
                ent["tls"] = "false"

            fm = ss.get("finalmask")
            if isinstance(fm, dict) and isinstance(fm.get("tcp"), list):
                if any(isinstance(x, dict) and str(x.get("type") or "").strip().lower() == "fragment" for x in fm["tcp"]):
                    ent["tls-fragment"] = "true"

            if net == "ws":
                wso = ss.get("wsSettings") if isinstance(ss.get("wsSettings"), dict) else {}
                ws_opts = {"path": str(wso.get("path") or "/")}
                hdrs = {}
                raw_hdrs = wso.get("headers")
                if isinstance(raw_hdrs, dict):
                    for hk, hv in raw_hdrs.items():
                        hks = str(hk or "").strip()
                        hvs = str(hv or "").strip()
                        if hks and hvs:
                            hdrs["Host" if hks.lower() == "host" else hks] = hvs
                host_val = str(wso.get("host") or "").strip()
                if host_val and "Host" not in hdrs:
                    hdrs["Host"] = host_val
                if hdrs:
                    ws_opts["headers"] = hdrs
                ent["ws-opts"] = ws_opts
            elif net == "grpc":
                go = ss.get("grpcSettings") if isinstance(ss.get("grpcSettings"), dict) else {}
                ent["grpc-opts"] = {"grpc-service-name": str(go.get("serviceName") or go.get("path") or "")}
            elif net == "httpupgrade":
                huo = ss.get("httpupgradeSettings") if isinstance(ss.get("httpupgradeSettings"), dict) else (ss.get("wsSettings") if isinstance(ss.get("wsSettings"), dict) else {})
                hu_opts = {}
                if huo.get("path"):
                    hu_opts["path"] = str(huo.get("path"))
                hu_host = str(huo.get("host") or "").strip()
                if hu_host:
                    hu_opts["headers"] = {"Host": hu_host}
                if hu_opts:
                    ent["http-opts"] = hu_opts
            elif net == "http":
                ho = ss.get("httpSettings") if isinstance(ss.get("httpSettings"), dict) else {}
                http_opts = {"path": str(ho.get("path") or "/")}
                raw_hosts = ho.get("host")
                if isinstance(raw_hosts, list) and raw_hosts:
                    http_opts["host"] = [str(x).strip() for x in raw_hosts if str(x or "").strip()]
                elif isinstance(raw_hosts, str) and raw_hosts.strip():
                    http_opts["host"] = [raw_hosts.strip()]
                ent["http-opts"] = http_opts
            elif net == "xhttp":
                xho = (
                    ss.get("xhttpSettings")
                    if isinstance(ss.get("xhttpSettings"), dict)
                    else (ss.get("splithttpSettings") if isinstance(ss.get("splithttpSettings"), dict) else {})
                )
                xh_opts = {"path": str(xho.get("path") or "/").strip() or "/"}
                x_mode = str(xho.get("mode") or "").strip()
                if x_mode:
                    xh_opts["mode"] = x_mode
                x_host = str(xho.get("host") or "").strip()
                if x_host:
                    xh_opts["host"] = x_host
                x_extra = xho.get("extra") if isinstance(xho.get("extra"), dict) else {}
                xpad = str(xho.get("xPaddingBytes") or x_extra.get("xPaddingBytes") or "").strip()
                if xpad:
                    xh_opts["x-padding-bytes"] = xpad
                if _is_truthy_flag(xho.get("noGRPCHeader") or x_extra.get("noGRPCHeader")):
                    xh_opts["no-grpc-header"] = True
                ent["xhttp-opts"] = xh_opts

            if is_dep:
                ent["_deprioritized"] = True
            if whitelist_only:
                ent["_supplementary_wl"] = True
            nodes.append(ent)
            emitted_item = True
            break
        if not emitted_item:
            _stat_inc(stats, "unsupported_transport" if had_bad_net else "invalid_fields")

    return nodes


def _extract_transport_path_or_service(n: dict) -> str:
    for key, subkeys in (
        ("ws-opts", ("path",)),
        ("grpc-opts", ("grpc-service-name", "service-name", "serviceName")),
        ("xhttp-opts", ("path",)),
        ("http-opts", ("path",)),
        ("h2-opts", ("path",)),
    ):
        opts = n.get(key)
        if isinstance(opts, dict):
            for sk in subkeys:
                val = opts.get(sk)
                if isinstance(val, list) and val:
                    val = val[0]
                s = str(val or "").strip()
                if s:
                    return s
    for direct_key in ("path", "serviceName", "service_name"):
        s = str(n.get(direct_key) or "").strip()
        if s:
            return s
    return ""


def _unwrap_scalar_or_first(val) -> str:
    if isinstance(val, list):
        return next((str(x).strip() for x in val if str(x or "").strip()), "")
    return str(val or "").strip()


def _extract_transport_host(n: dict) -> str:
    for opts_key in ("ws-opts", "http-opts", "h2-opts"):
        opts = n.get(opts_key)
        if isinstance(opts, dict):
            hdrs = opts.get("headers")
            if isinstance(hdrs, dict):
                for hk, hv in hdrs.items():
                    if str(hk).strip().lower() == "host":
                        hv_s = _unwrap_scalar_or_first(hv)
                        if hv_s:
                            return hv_s
            for wk, wv in opts.items():
                if str(wk).strip().lower() == "host":
                    wv_s = _unwrap_scalar_or_first(wv)
                    if wv_s:
                        return wv_s
    xopts = n.get("xhttp-opts")
    if isinstance(xopts, dict):
        xh = str(xopts.get("host") or xopts.get("Host") or "").strip()
        if xh:
            return xh
    top_h = str(n.get("host") or n.get("Host") or "").strip()
    return top_h


def _build_ws_transport(p: dict) -> dict:
    wopts = p.get("ws-opts") if isinstance(p.get("ws-opts"), dict) else {}
    raw_path = _unwrap_scalar_or_first(wopts.get("path")) or "/"
    ed_match = re.search(r"([?&])ed=(\d+)(&|$)", raw_path)
    clean_path = raw_path
    ed_val = None
    if ed_match:
        ed_val = int(ed_match.group(2))
        clean_path = re.sub(r"([?&])ed=\d+(&|$)", lambda m: m.group(1) if (m.group(1) == "?" and m.group(2) == "&") else "", raw_path).rstrip("?&") or "/"
    ws_tr = {"type": "ws", "path": clean_path}
    if ed_val is not None and ed_val > 0:
        ws_tr["max_early_data"] = ed_val
        ws_tr["early_data_header_name"] = "Sec-WebSocket-Protocol"
    ws_hdrs = {}
    raw_hdrs = wopts.get("headers")
    if isinstance(raw_hdrs, dict):
        for hk, hv in raw_hdrs.items():
            hs = str(hk or "").strip()
            vs = _unwrap_scalar_or_first(hv)
            if hs and vs:
                ws_hdrs["Host" if hs.lower() == "host" else hs] = vs
    ws_host = _extract_transport_host(p)
    if ws_host and "Host" not in ws_hdrs:
        ws_hdrs["Host"] = ws_host
    if ws_hdrs:
        ws_tr["headers"] = ws_hdrs
    return ws_tr


def _build_http_or_httpupgrade_transport(p: dict, net: str) -> dict:
    if net == "httpupgrade":
        tr = {"type": "httpupgrade"}
        hu_path = _extract_transport_path_or_service(p)
        hu_host = _extract_transport_host(p)
        if hu_host:
            tr["host"] = hu_host
        if hu_path:
            tr["path"] = hu_path
        return tr
    hopts = p.get("http-opts") if isinstance(p.get("http-opts"), dict) else (p.get("h2-opts") if isinstance(p.get("h2-opts"), dict) else {})
    tr = {"type": "http"}
    h_path = _unwrap_scalar_or_first(hopts.get("path")) or _extract_transport_path_or_service(p)
    if h_path:
        tr["path"] = h_path
    raw_hosts = hopts.get("host")
    hosts_list = []
    if isinstance(raw_hosts, list):
        hosts_list = [str(h).strip() for h in raw_hosts if str(h or "").strip()]
    elif isinstance(raw_hosts, str) and raw_hosts.strip():
        hosts_list = [raw_hosts.strip()]
    else:
        ext_h = _extract_transport_host(p)
        if ext_h:
            hosts_list = [ext_h]
    if hosts_list:
        tr["host"] = hosts_list
    raw_hdrs = hopts.get("headers")
    if isinstance(raw_hdrs, dict):
        hdrs = {}
        for hk, hv in raw_hdrs.items():
            hks = str(hk or "").strip()
            if not hks:
                continue
            key_norm = "Host" if hks.lower() == "host" else hks
            val_norm = _unwrap_scalar_or_first(hv) if isinstance(hv, list) else str(hv or "").strip()
            if val_norm:
                hdrs[key_norm] = val_norm
        if hdrs:
            tr["headers"] = hdrs
    return tr


def deduplicate_nodes(nodes: list, stats: dict = None) -> list:
    seen = set()
    unique = []
    for n in nodes:
        ropts = n.get("reality-opts")
        pub_k = str(ropts.get("public-key") or "").strip() if isinstance(ropts, dict) else ""
        sid = str(ropts.get("short-id") or "").strip() if isinstance(ropts, dict) else ""
        eff_sni = str(n.get("servername") or n.get("sni") or "").strip().lower()
        net_v = str(n.get("network") or "tcp").strip().lower() or "tcp"
        if net_v == "splithttp":
            net_v = "xhttp"
        wopts = n.get("ws-opts") if isinstance(n.get("ws-opts"), dict) else {}
        if net_v == "ws" and _is_truthy_flag(wopts.get("v2ray-http-upgrade")):
            net_v = "httpupgrade"
        flow_v = _normalize_vless_flow(n.get("flow")) or str(n.get("flow") or "").strip().lower()
        tls_v = bool(_is_truthy_flag(n.get("tls")) or isinstance(ropts, dict))
        frag_v = bool(_is_truthy_flag(n.get("tls-fragment")))
        cipher_v = str(n.get("cipher") or "").strip().lower()
        obfs_raw = n.get("obfs")
        obfs_type = str(obfs_raw.get("type") if isinstance(obfs_raw, dict) else (obfs_raw or "")).strip().lower()
        obfs_pw = str(n.get("obfs-password") or (obfs_raw.get("password") if isinstance(obfs_raw, dict) else "") or "").strip()
        xopts = n.get("xhttp-opts") if isinstance(n.get("xhttp-opts"), dict) else {}
        xmode_v = str(xopts.get("mode") or "auto").strip().lower() if net_v == "xhttp" else ""
        alpn_raw = n.get("alpn")
        alpn_v = ",".join(str(a).strip().lower() for a in alpn_raw) if isinstance(alpn_raw, list) else str(alpn_raw or "").strip().lower()
        awg_opts = _extract_amnezia_wg_opts(n.get("amnezia-wg-option"))
        awg_sig = tuple(sorted(awg_opts.items()))
        st_opts = _extract_shadowtls_opts(n)
        st_sig = (
            str(st_opts.get("host") or "").strip().lower(),
            int(st_opts.get("version") or 3),
            str(st_opts.get("password") or "").strip(),
        ) if isinstance(st_opts, dict) else ()
        ntype_v = _normalize_proxy_type(n.get("type"))
        mr_sig = (
            str(n.get("transport") or "TCP").strip().upper(),
            _parse_valid_port_range(n.get("port-range") or n.get("port_range")),
            str(n.get("multiplexing") or "MULTIPLEXING_LOW").strip().upper(),
            str(n.get("handshake-mode") or "").strip().upper(),
        ) if ntype_v == "mieru" else ()
        key = (
            ntype_v,
            str(n.get("server") or "").strip().lower(),
            str(n.get("port") or "").strip(),
            str(n.get("uuid") or n.get("password") or n.get("private-key") or "").strip(),
            flow_v,
            eff_sni,
            pub_k,
            sid,
            net_v,
            _extract_transport_path_or_service(n),
            _extract_transport_host(n).lower(),
            xmode_v,
            alpn_v,
            tls_v,
            frag_v,
            cipher_v,
            obfs_type,
            obfs_pw,
            str(n.get("username") or n.get("public-key") or "").strip(),
            str(n.get("pre-shared-key") or "").strip(),
            awg_sig,
            st_sig,
            mr_sig,
        )
        if key in seen:
            _stat_inc(stats, "duplicate")
            continue
        seen.add(key)
        unique.append(n)
    return unique


_SKIP_TCP_PROBE_HOSTS = {"localhost", "example.com", "invalid"}
_TEST_IPV4_NETS = (
    ipaddress.ip_network("192.0.2.0/24"),
    ipaddress.ip_network("198.51.100.0/24"),
    ipaddress.ip_network("203.0.113.0/24"),
)


def _is_skippable_probe_host(host: str) -> bool:
    h = str(host or "").strip().lower().rstrip(".")
    if not h:
        return True
    if h in _SKIP_TCP_PROBE_HOSTS or h.endswith((".example.com", ".invalid", ".local")):
        return True
    try:
        ip_obj = ipaddress.ip_address(h)
        if ip_obj.is_private or ip_obj.is_loopback or ip_obj.is_link_local or ip_obj.is_reserved or ip_obj.is_multicast:
            return True
        if ip_obj.version == 4 and any(ip_obj in net for net in _TEST_IPV4_NETS):
            return True
    except ValueError:
        pass
    return False


def probe_nodes_tcp_liveness(entries: list, timeout: float = 1.5, max_workers: int = 16) -> set:
    """Fast parallel TCP connect pre-check for subscription nodes during online subgen.

    Returns unreachable `(host.lower(), int(port))` tuples. Fail-safe: skips non-routable /
    RFC 5737 test targets and returns an empty set if zero targets succeed (e.g. offline host).
    """
    targets = []
    seen = set()
    for entry in (entries or []):
        if not isinstance(entry, dict):
            continue
        if _is_non_tcp_probe_node(entry):
            continue
        srv = str(entry.get("server") or "").strip().lower()
        try:
            prt = int(entry.get("port") or 0)
        except Exception:
            continue
        if not srv or prt <= 0 or _is_skippable_probe_host(srv):
            continue
        key = (srv, prt)
        if key not in seen:
            seen.add(key)
            targets.append(key)

    if not targets:
        return set()

    def _probe_one(target: tuple) -> tuple:
        host, port = target
        try:
            with socket.create_connection((host, port), timeout=timeout):
                return (target, True)
        except Exception:
            return (target, False)

    alive_count = 0
    dead = set()
    workers = max(1, min(int(max_workers or 1), len(targets)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        for target, ok in pool.map(_probe_one, targets):
            if ok:
                alive_count += 1
            else:
                dead.add(target)

    if alive_count == 0:
        return set()
    return dead


def _ws_wl_target(entry: dict):
    """Return `(key_tuple, whost, sni, skip_verify)` for TLS WebSocket БС/Whitelist nodes, or None."""
    if not isinstance(entry, dict):
        return None
    ntype = str(entry.get("type") or "").strip().lower()
    if ntype not in ("vless", "trojan"):
        return None
    nm = _strip_provider_suffix(clean_node_name(str(entry.get("name") or "")))
    if not nm or not WHITELIST_NODE_RE.search(nm):
        return None
    net = str(entry.get("network") or "tcp").strip().lower()
    wopts = entry.get("ws-opts") if isinstance(entry.get("ws-opts"), dict) else {}
    if net != "ws" or _is_truthy_flag(wopts.get("v2ray-http-upgrade")):
        return None
    if isinstance(entry.get("reality-opts"), dict) and entry["reality-opts"].get("public-key"):
        return None
    tls_on = _is_truthy_flag(entry.get("tls")) or ntype == "trojan"
    if not tls_on:
        return None
    srv = str(entry.get("server") or "").strip()
    prt = _parse_valid_port(entry.get("port"))
    if not srv or not prt or _is_skippable_probe_host(srv):
        return None
    whost = (_extract_transport_host(entry) or srv).strip().replace("\r", "").replace("\n", "")
    wpath = (_unwrap_scalar_or_first(wopts.get("path")) or _extract_transport_path_or_service(entry) or "/").strip() or "/"
    wpath = re.sub(r"([?&])ed=\d+(&|$)", lambda m: m.group(1) if (m.group(1) == "?" and m.group(2) == "&") else "", wpath).rstrip("?&") or "/"
    if not wpath.startswith("/"):
        wpath = "/" + wpath
    wpath = wpath.replace("\r", "").replace("\n", "")
    sni = str(entry.get("servername") or entry.get("sni") or srv).strip() or srv
    skip_v = _is_truthy_flag(entry.get("skip-cert-verify"))
    key = (srv.lower(), prt, whost.lower(), wpath, sni.lower())
    return key, whost, sni, skip_v


def probe_wl_ws_liveness(entries: list, timeout: float = 2.5, max_workers: int = 8) -> set:
    """Verify TLS + HTTP/1.1 WebSocket 101 upgrade on WS БС/Whitelist nodes.

    Keys by `(server.lower(), port, host.lower(), path, sni.lower())` so shared CDN IPs
    are evaluated per backend. Fail-safe: returns empty set when 0 nodes pass.
    """
    targets = []
    seen = set()
    for entry in (entries or []):
        parsed = _ws_wl_target(entry)
        if not parsed:
            continue
        key, whost, sni, skip_v = parsed
        if key not in seen:
            seen.add(key)
            targets.append((key, whost, sni, skip_v))

    if not targets:
        return set()

    ctx_verified = ssl.create_default_context()
    ctx_verified.set_alpn_protocols(["http/1.1"])
    ctx_unverified = ssl._create_unverified_context()
    ctx_unverified.set_alpn_protocols(["http/1.1"])

    def _probe_ws_one(item: tuple) -> tuple:
        key, whost, sni, skip_v = item
        host, port, _, wpath, _ = key
        try:
            ctx = ctx_unverified if skip_v else ctx_verified
            with socket.create_connection((host, port), timeout=timeout) as sock:
                with ctx.wrap_socket(sock, server_hostname=sni) as ssock:
                    ssock.settimeout(timeout)
                    ws_nonce = base64.b64encode(os.urandom(16)).decode("ascii")
                    req = (
                        f"GET {wpath} HTTP/1.1\r\n"
                        f"Host: {whost}\r\n"
                        "User-Agent: Mozilla/5.0\r\n"
                        "Upgrade: websocket\r\n"
                        "Connection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {ws_nonce}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n"
                    ).encode("ascii", errors="ignore")
                    ssock.sendall(req)
                    resp = ssock.recv(512).decode("latin1", errors="ignore")
                    first_line = resp.splitlines()[0].strip().upper() if resp else ""
                    ok = first_line.startswith(("HTTP/1.1 101", "HTTP/1.0 101"))
                    return (key, ok)
        except Exception:
            return (key, False)

    alive_count = 0
    dead = set()
    workers = max(1, min(int(max_workers or 1), len(targets)))
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        for key, ok in pool.map(_probe_ws_one, targets):
            if ok:
                alive_count += 1
            else:
                dead.add(key)

    if alive_count == 0:
        return set()
    return dead


_SB_TCP_DIAL_FIELDS = {
    "tcp_keep_alive": "25s",
    "tcp_keep_alive_interval": "10s",
    "connect_timeout": "5s",
}
_SB_MOBILE_TCP_DIAL_FIELDS = {
    "tcp_keep_alive": "30s",
    "tcp_keep_alive_interval": "10s",
    "connect_timeout": "5s",
}


def _parse_valid_port(raw_port) -> int:
    if isinstance(raw_port, bool) or raw_port is None:
        return 0
    if isinstance(raw_port, int):
        return raw_port if 1 < raw_port <= 65535 else 0
    s = str(raw_port).strip()
    if not s:
        return 0
    try:
        prt = int(s)
    except ValueError:
        return 0
    return prt if 1 < prt <= 65535 else 0


def convert_entry_to_singbox(
    p: dict,
    used_tags: set,
    mobile: bool = False,
    aux_outbounds: list = None,
    skip_stats: dict = None,
):
    ptype = _normalize_proxy_type(p.get("type"))
    raw_name = clean_node_name(str(p.get("name") or ""))
    base_name = _strip_provider_suffix(raw_name)
    if not raw_name or not base_name or EXCLUDE_RE.search(base_name):
        _stat_inc(skip_stats, "excluded_stub")
        return None
    if ptype == "mieru":
        _stat_inc(skip_stats, "mieru")
        return None
    if ptype == "shadowtls":
        _stat_inc(skip_stats, "shadowtls_no_inner")
        return None
    if ptype not in ("vless", "hysteria2", "trojan", "ss", "vmess", "tuic", "anytls", "socks5", "http", "wireguard"):
        key_p = f"unsupported_{ptype}" if re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,24}", ptype) else "unsupported_protocol"
        _stat_inc(skip_stats, key_p)
        return None
    if mobile:
        raw_name = re.sub(r"\s*,\s*", " · ", raw_name)
    server = str(p.get("server") or "").strip()
    port = _parse_valid_port(p.get("port"))
    if not server or server in ("127.0.0.1", "0.0.0.0", "localhost", "::1") or not port:
        _stat_inc(skip_stats, "invalid_fields")
        return None

    tag = raw_name
    idx = 2
    while tag in used_tags:
        tag = f"{raw_name} #{idx}"
        idx += 1

    dial_fields = _SB_MOBILE_TCP_DIAL_FIELDS if mobile else _SB_TCP_DIAL_FIELDS

    if ptype == "vless":
        net = str(p.get("network") or "tcp").strip().lower()
        wopts = p.get("ws-opts") if isinstance(p.get("ws-opts"), dict) else {}
        if net == "ws" and _is_truthy_flag(wopts.get("v2ray-http-upgrade")):
            net = "httpupgrade"
        if net == "xhttp":
            _stat_inc(skip_stats, "xhttp")
            return None
        if net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
            _stat_inc(skip_stats, "unsupported_transport")
            return None
        uid = str(p.get("uuid") or "").strip()
        if not uid:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        ropts_ok, ropts_pair = _validate_reality_opts(p)
        if not ropts_ok:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        out = {
            "type": "vless",
            "tag": tag,
            "server": server,
            "server_port": port,
            "uuid": uid,
            "packet_encoding": "xudp",
            **dial_fields,
        }
        flow = _normalize_vless_flow(p.get("flow"))
        if flow and net == "tcp":
            out["flow"] = flow
        tls_on = _is_truthy_flag(p.get("tls")) or ropts_pair is not None
        if tls_on:
            sni = str(p.get("servername") or p.get("sni") or server).strip()
            fp = _whitelist_fp(p.get("client-fingerprint"), default="chrome")
            tls_obj = {
                "enabled": True,
                "server_name": sni,
                "utls": {"enabled": True, "fingerprint": fp},
            }
            if ropts_pair is not None:
                pk, sid = ropts_pair
                tls_obj["reality"] = {
                    "enabled": True,
                    "public_key": pk,
                    "short_id": sid,
                }
            else:
                if net in ("ws", "httpupgrade"):
                    # CDN WebSocket/HTTPUpgrade domain-fronting fails with EOF when h2 ALPN is negotiated inside sing-box
                    tls_obj["alpn"] = ["http/1.1"]
                elif isinstance(p.get("alpn"), list):
                    alpn_vals = [str(a).strip() for a in p["alpn"] if str(a).strip()]
                    if alpn_vals:
                        tls_obj["alpn"] = alpn_vals
                if _is_truthy_flag(p.get("skip-cert-verify")):
                    tls_obj["insecure"] = True
            if _is_truthy_flag(p.get("tls-fragment")):
                tls_obj["fragment"] = True
            out["tls"] = tls_obj
        if net == "ws":
            out["transport"] = _build_ws_transport(p)
        elif net == "grpc":
            gopts = p.get("grpc-opts") if isinstance(p.get("grpc-opts"), dict) else {}
            out["transport"] = {"type": "grpc", "service_name": str(gopts.get("grpc-service-name") or "")}
        elif net in ("http", "httpupgrade"):
            out["transport"] = _build_http_or_httpupgrade_transport(p, net)
        used_tags.add(tag)
        return out

    if ptype == "hysteria2":
        pw = str(p.get("password") or "").strip()
        if not pw:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        sni = str(p.get("sni") or server).strip()
        hy_tls = {"enabled": True, "server_name": sni, "alpn": ["h3"]}
        if _is_truthy_flag(p.get("skip-cert-verify")):
            hy_tls["insecure"] = True
        out = {
            "type": "hysteria2",
            "tag": tag,
            "server": server,
            "server_port": port,
            "password": pw,
            "connect_timeout": "6s",
            "tls": hy_tls,
        }
        obfs_raw = p.get("obfs")
        obfs_type = str(obfs_raw.get("type") if isinstance(obfs_raw, dict) else (obfs_raw or "")).strip().lower()
        obfs_pw = str(p.get("obfs-password") or (obfs_raw.get("password") if isinstance(obfs_raw, dict) else "") or "").strip()
        if obfs_type == "salamander" and obfs_pw:
            out["obfs"] = {"type": "salamander", "password": obfs_pw}
        used_tags.add(tag)
        return out

    if ptype == "trojan":
        pw = str(p.get("password") or "").strip()
        if not pw:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        net = str(p.get("network") or "tcp").strip().lower()
        wopts = p.get("ws-opts") if isinstance(p.get("ws-opts"), dict) else {}
        if net == "ws" and _is_truthy_flag(wopts.get("v2ray-http-upgrade")):
            net = "httpupgrade"
        if net == "xhttp":
            _stat_inc(skip_stats, "xhttp")
            return None
        if net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
            _stat_inc(skip_stats, "unsupported_transport")
            return None
        sni = str(p.get("sni") or p.get("servername") or server).strip()
        tls_obj = {"enabled": True, "server_name": sni}
        fp_raw = str(p.get("client-fingerprint") or "").strip()
        if fp_raw:
            tls_obj["utls"] = {"enabled": True, "fingerprint": _whitelist_fp(fp_raw, default="chrome")}
        if net in ("ws", "httpupgrade"):
            # CDN WebSocket/HTTPUpgrade domain-fronting fails with EOF when h2 ALPN is negotiated inside sing-box
            tls_obj["alpn"] = ["http/1.1"]
        elif isinstance(p.get("alpn"), list):
            alpn_vals = [str(a).strip() for a in p["alpn"] if str(a).strip()]
            if alpn_vals:
                tls_obj["alpn"] = alpn_vals
        if _is_truthy_flag(p.get("skip-cert-verify")):
            tls_obj["insecure"] = True
        if _is_truthy_flag(p.get("tls-fragment")):
            tls_obj["fragment"] = True
        out = {
            "type": "trojan",
            "tag": tag,
            "server": server,
            "server_port": port,
            "password": pw,
            **dial_fields,
            "tls": tls_obj,
        }
        if net == "ws":
            out["transport"] = _build_ws_transport(p)
        elif net == "grpc":
            gopts = p.get("grpc-opts") if isinstance(p.get("grpc-opts"), dict) else {}
            out["transport"] = {"type": "grpc", "service_name": str(gopts.get("grpc-service-name") or "")}
        elif net in ("http", "httpupgrade"):
            out["transport"] = _build_http_or_httpupgrade_transport(p, net)
        used_tags.add(tag)
        return out

    if ptype == "ss":
        cipher = str(p.get("cipher") or "").strip()
        pw = str(p.get("password") or "").strip()
        if not cipher or not pw:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        st_opts = _extract_shadowtls_opts(p)
        if st_opts is not None:
            st_host = str(st_opts.get("host") or server).strip()
            st_ver = int(st_opts.get("version") or 3)
            st_pw = str(st_opts.get("password") or "").strip()
            if not st_host or (st_ver >= 2 and not st_pw) or aux_outbounds is None:
                _stat_inc(skip_stats, "invalid_fields")
                return None
            used_tags.add(tag)
            helper_base = f"{tag} · ShadowTLS"
            helper_tag = helper_base
            h_idx = 2
            while helper_tag in used_tags:
                helper_tag = f"{helper_base} #{h_idx}"
                h_idx += 1
            used_tags.add(helper_tag)
            st_tls = {
                "enabled": True,
                "server_name": st_host,
                "utls": {
                    "enabled": True,
                    "fingerprint": _whitelist_fp(
                        st_opts.get("client-fingerprint") or p.get("client-fingerprint"),
                        default="chrome",
                    ),
                },
            }
            if isinstance(st_opts.get("alpn"), list) and st_opts["alpn"]:
                st_tls["alpn"] = list(st_opts["alpn"])
            if st_opts.get("skip-cert-verify") or _is_truthy_flag(p.get("skip-cert-verify")):
                st_tls["insecure"] = True
            helper_ob = {
                "type": "shadowtls",
                "tag": helper_tag,
                "server": server,
                "server_port": port,
                "version": st_ver,
                **({"password": st_pw} if st_ver >= 2 else {}),
                **dial_fields,
                "tls": st_tls,
            }
            if server and ":" not in server and not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", server):
                helper_ob["domain_resolver"] = "dns-local"
            aux_outbounds.append(helper_ob)
            return {
                "type": "shadowsocks",
                "tag": tag,
                "method": cipher,
                "password": pw,
                "detour": helper_tag,
            }
        out = {
            "type": "shadowsocks",
            "tag": tag,
            "server": server,
            "server_port": port,
            "method": cipher,
            "password": pw,
            **dial_fields,
        }
        used_tags.add(tag)
        return out

    if ptype == "vmess":
        uid = str(p.get("uuid") or "").strip()
        if not uid:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        net = str(p.get("network") or "tcp").strip().lower()
        if net == "h2":
            net = "http"
        wopts = p.get("ws-opts") if isinstance(p.get("ws-opts"), dict) else {}
        if net == "ws" and _is_truthy_flag(wopts.get("v2ray-http-upgrade")):
            net = "httpupgrade"
        if net not in ("tcp", "ws", "grpc", "http", "httpupgrade"):
            _stat_inc(skip_stats, "unsupported_transport")
            return None
        try:
            aid = max(0, int(p.get("alterId") or 0))
        except Exception:
            aid = 0
        out = {
            "type": "vmess",
            "tag": tag,
            "server": server,
            "server_port": port,
            "uuid": uid,
            "security": str(p.get("cipher") or "auto").strip() or "auto",
            "alter_id": aid,
            **dial_fields,
        }
        if _is_truthy_flag(p.get("tls")):
            sni = str(p.get("servername") or p.get("sni") or server).strip()
            fp = _whitelist_fp(p.get("client-fingerprint"), default="chrome")
            tls_obj = {
                "enabled": True,
                "server_name": sni,
                "utls": {"enabled": True, "fingerprint": fp},
            }
            if net in ("ws", "httpupgrade"):
                tls_obj["alpn"] = ["http/1.1"]
            elif isinstance(p.get("alpn"), list):
                alpn_vals = [str(a).strip() for a in p["alpn"] if str(a).strip()]
                if alpn_vals:
                    tls_obj["alpn"] = alpn_vals
            if _is_truthy_flag(p.get("skip-cert-verify")):
                tls_obj["insecure"] = True
            if _is_truthy_flag(p.get("tls-fragment")):
                tls_obj["fragment"] = True
            out["tls"] = tls_obj
        if net == "ws":
            out["transport"] = _build_ws_transport(p)
        elif net == "grpc":
            gopts = p.get("grpc-opts") if isinstance(p.get("grpc-opts"), dict) else {}
            out["transport"] = {"type": "grpc", "service_name": str(gopts.get("grpc-service-name") or "")}
        elif net in ("http", "httpupgrade"):
            out["transport"] = _build_http_or_httpupgrade_transport(p, net)
        used_tags.add(tag)
        return out

    if ptype == "tuic":
        uid = str(p.get("uuid") or "").strip()
        pw = str(p.get("password") or "").strip()
        if not uid or not pw:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        sni = str(p.get("sni") or p.get("servername") or server).strip()
        cc_mode = str(p.get("congestion-controller") or p.get("congestion-control") or "bbr").strip().lower()
        if cc_mode not in ("cubic", "new_reno", "bbr"):
            cc_mode = "bbr"
        udp_mode = str(p.get("udp-relay-mode") or "native").strip().lower()
        if udp_mode not in ("native", "quic"):
            udp_mode = "native"
        tu_tls = {"enabled": True, "server_name": sni}
        if isinstance(p.get("alpn"), list):
            alpn_vals = [str(a).strip() for a in p["alpn"] if str(a).strip()]
            if alpn_vals:
                tu_tls["alpn"] = alpn_vals
        if _is_truthy_flag(p.get("skip-cert-verify")):
            tu_tls["insecure"] = True
        out = {
            "type": "tuic",
            "tag": tag,
            "server": server,
            "server_port": port,
            "uuid": uid,
            "password": pw,
            "congestion_control": cc_mode,
            "udp_relay_mode": udp_mode,
            "connect_timeout": "6s",
            "tls": tu_tls,
        }
        used_tags.add(tag)
        return out

    if ptype == "anytls":
        pw = str(p.get("password") or "").strip()
        if not pw:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        sni = str(p.get("servername") or p.get("sni") or server).strip()
        fp = _whitelist_fp(p.get("client-fingerprint"), default="chrome")
        tls_obj = {
            "enabled": True,
            "server_name": sni,
            "utls": {"enabled": True, "fingerprint": fp},
        }
        if isinstance(p.get("alpn"), list):
            alpn_vals = [str(a).strip() for a in p["alpn"] if str(a).strip()]
            if alpn_vals:
                tls_obj["alpn"] = alpn_vals
        if _is_truthy_flag(p.get("skip-cert-verify")):
            tls_obj["insecure"] = True
        out = {
            "type": "anytls",
            "tag": tag,
            "server": server,
            "server_port": port,
            "password": pw,
            **dial_fields,
            "tls": tls_obj,
        }
        used_tags.add(tag)
        return out

    if ptype == "socks5":
        out = {
            "type": "socks",
            "tag": tag,
            "server": server,
            "server_port": port,
            "version": "5",
            **dial_fields,
        }
        if p.get("username"):
            out["username"] = str(p["username"])
        if p.get("password"):
            out["password"] = str(p["password"])
        used_tags.add(tag)
        return out

    if ptype == "http":
        out = {
            "type": "http",
            "tag": tag,
            "server": server,
            "server_port": port,
            **dial_fields,
        }
        if p.get("username"):
            out["username"] = str(p["username"])
        if p.get("password"):
            out["password"] = str(p["password"])
        if _is_truthy_flag(p.get("tls")):
            tls_obj = {
                "enabled": True,
                "server_name": str(p.get("servername") or p.get("sni") or server).strip(),
            }
            if _is_truthy_flag(p.get("skip-cert-verify")):
                tls_obj["insecure"] = True
            out["tls"] = tls_obj
        used_tags.add(tag)
        return out

    if ptype == "wireguard":
        if _extract_amnezia_wg_opts(p.get("amnezia-wg-option")):
            _stat_inc(skip_stats, "amnezia_wg")
            return None
        priv_k = str(p.get("private-key") or "").strip()
        pub_k = str(p.get("public-key") or "").strip()
        raw_addrs = []
        if p.get("address"):
            raw_addrs = p["address"] if isinstance(p["address"], list) else [str(p["address"])]
        else:
            if p.get("ip"):
                raw_addrs.append(str(p["ip"]))
            if p.get("ipv6"):
                raw_addrs.append(str(p["ipv6"]))
        _, _, addrs = _split_wg_addresses(raw_addrs)
        if not priv_k or not pub_k or not addrs:
            _stat_inc(skip_stats, "invalid_fields")
            return None
        peer_obj = {
            "address": server,
            "port": port,
            "public_key": pub_k,
            "allowed_ips": ["0.0.0.0/0", "::/0"],
        }
        psk_v = str(p.get("pre-shared-key") or "").strip()
        if psk_v:
            peer_obj["pre_shared_key"] = psk_v
        res_v = _parse_wg_reserved(p.get("reserved"))
        if res_v:
            peer_obj["reserved"] = res_v
        ep = {
            "type": "wireguard",
            "tag": tag,
            "address": addrs,
            "private_key": priv_k,
            "peers": [peer_obj],
        }
        mtu_s = str(p.get("mtu") or "").strip()
        if mtu_s.isdigit() and 576 <= int(mtu_s) <= 9000:
            ep["mtu"] = int(mtu_s)
        used_tags.add(tag)
        return ep

    return None


def _parse_subscription_userinfo(hdr_val: str) -> dict:
    info = {"expireAt": 0, "usedBytes": 0, "totalBytes": 0}
    if not hdr_val:
        return info
    kv = {}
    for part in str(hdr_val).split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            try:
                kv[k.strip().lower()] = int(float(v.strip()))
            except Exception:
                pass
    info["expireAt"] = max(0, kv.get("expire", 0))
    info["usedBytes"] = max(0, kv.get("upload", 0) + kv.get("download", 0))
    info["totalBytes"] = max(0, kv.get("total", 0))
    return info


def _atomic_write_text(path: pathlib.Path, text: str, mode: int = 0o600) -> bool:
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        if path.exists() and path.read_text(encoding="utf-8") == text:
            try:
                path.chmod(mode)
            except Exception:
                pass
            return False
    except Exception:
        pass
    tmp = path.with_name(f"{path.name}.{os.getpid()}.tmp")
    data = text.encode("utf-8")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    try:
        view = memoryview(data)
        while view:
            n = os.write(fd, view)
            if n <= 0:
                raise OSError("short write")
            view = view[n:]
        try:
            os.fchmod(fd, mode)
        except Exception:
            pass
    except Exception:
        try:
            os.close(fd)
        except Exception:
            pass
        try:
            tmp.unlink(missing_ok=True)
        except Exception:
            pass
        raise
    os.close(fd)
    os.replace(tmp, path)
    return True


def _is_excluded_sub_node(node: dict) -> bool:
    if not isinstance(node, dict):
        return True
    raw_nm = str(node.get("name") or "").strip()
    base_nm = _strip_provider_suffix(clean_node_name(raw_nm))
    if not raw_nm or not base_nm or bool(EXCLUDE_RE.search(raw_nm)) or bool(EXCLUDE_RE.search(base_nm)):
        return True
    uid = str(node.get("uuid") or "").strip().lower()
    if uid == "00000000-0000-0000-0000-000000000000":
        return True
    srv = str(node.get("server") or "").strip().lower()
    if srv in ("127.0.0.1", "0.0.0.0", "localhost"):
        return True
    return False


def _resolve_client_hwid(state: dict = None) -> str:
    if isinstance(state, dict):
        for k in ("clientInstanceId", "_clientInstanceId"):
            cand = str(state.get(k) or "").strip()
            if re.fullmatch(r"[A-Za-z0-9]{12,32}", cand):
                return cand.lower()
    try:
        inst_p = pathlib.Path.home() / ".config" / "shytokryto" / "instance.id"
        if inst_p.exists():
            cand = inst_p.read_text(encoding="utf-8", errors="ignore").strip()
            if re.fullmatch(r"[A-Za-z0-9]{12,32}", cand):
                return cand.lower()
    except Exception:
        pass
    seed = socket.gethostname() or "shytokryto"
    try:
        mid_p = pathlib.Path("/etc/machine-id")
        if mid_p.exists():
            mid = mid_p.read_text(encoding="utf-8", errors="ignore").strip()
            if mid:
                seed = mid
    except Exception:
        pass
    return hashlib.sha256(f"shytokryto-hwid:{seed}".encode("utf-8")).hexdigest()[:16]


def _atomic_write_json(path: pathlib.Path, obj, indent=2, mode=0o600):
    text = json.dumps(obj, indent=indent, ensure_ascii=False)
    if indent is not None:
        text += "\n"
    return _atomic_write_text(path, text, mode=mode)


def _fetch_single_subscription(
    url: str,
    sub_cache_path: pathlib.Path = None,
    prev_status: dict = None,
    sub_name: str = "",
    offline_cache: bool = False,
    reuse_recent_secs: int = 0,
    client_hwid: str = "",
):
    now_ts = int(time.time())
    prev_ok_ts = int((prev_status or {}).get("lastLiveSuccessAt") or 0)
    prev_ui = {
        "expireAt": int((prev_status or {}).get("expireAt") or 0),
        "usedBytes": int((prev_status or {}).get("usedBytes") or 0),
        "totalBytes": int((prev_status or {}).get("totalBytes") or 0),
    }

    prev_raw_reasons = (prev_status or {}).get("skippedReasons")
    prev_reasons = {
        str(k): int(v)
        for k, v in (prev_raw_reasons.items() if isinstance(prev_raw_reasons, dict) else ())
        if str(k) and isinstance(v, (int, float)) and int(v) > 0
    }
    prev_skip = {
        "skippedNodes": int((prev_status or {}).get("skippedNodes") or sum(prev_reasons.values())),
        "skippedReasons": prev_reasons,
    }

    if not url:
        return [], {
            "name": sub_name,
            "ok": False,
            "usedCacheFallback": False,
            "nodeCount": 0,
            "updatedAt": now_ts,
            "lastLiveSuccessAt": prev_ok_ts,
            "viaTunnel": False,
            **prev_ui,
            "skippedNodes": 0,
            "skippedReasons": {},
        }

    if sub_cache_path is not None and sub_cache_path.exists():
        use_cached_now = bool(offline_cache)
        if not use_cached_now and reuse_recent_secs > 0:
            try:
                age = now_ts - int(sub_cache_path.stat().st_mtime)
                if 0 <= age <= reuse_recent_secs:
                    use_cached_now = True
            except Exception:
                pass
        if use_cached_now:
            try:
                cached = json.loads(sub_cache_path.read_text(encoding="utf-8"))
                if isinstance(cached, list):
                    cached = [n for n in cached if not _is_excluded_sub_node(n)]
                if isinstance(cached, list) and cached:
                    is_prev_fallback = bool((prev_status or {}).get("usedCacheFallback", False))
                    offline_ok = True if (reuse_recent_secs > 0 or not is_prev_fallback) else bool((prev_status or {}).get("ok", False))
                    return cached, {
                        "name": sub_name,
                        "ok": offline_ok,
                        "usedCacheFallback": False if reuse_recent_secs > 0 else is_prev_fallback,
                        "nodeCount": len(cached),
                        "updatedAt": now_ts,
                        "lastLiveSuccessAt": prev_ok_ts or now_ts,
                        "viaTunnel": bool((prev_status or {}).get("viaTunnel", False)),
                        **prev_ui,
                        **prev_skip,
                    }
            except Exception:
                pass
    if offline_cache:
        return [], {
            "name": sub_name,
            "ok": False,
            "usedCacheFallback": bool(sub_cache_path is not None and sub_cache_path.exists()),
            "nodeCount": 0,
            "updatedAt": now_ts,
            "lastLiveSuccessAt": prev_ok_ts,
            "viaTunnel": False,
            **prev_ui,
            **prev_skip,
        }

    ctx = ssl.create_default_context()
    hwid_hdr = client_hwid or _resolve_client_hwid()

    def _try_download(proxy_url: str = "", uas=None, timeout: int = 12):
        handlers = [urllib.request.HTTPSHandler(context=ctx)]
        if proxy_url:
            handlers.insert(0, urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url}))
        opener = urllib.request.build_opener(*handlers)
        ua_list = uas or ("clash.meta/1.19.34", "ClashMetaForAndroid/2.11.0", "v2rayNG/1.8.38")
        for ua in ua_list:
            try:
                ua_l = ua.lower()
                if "android" in ua_l or "v2rayng" in ua_l or "nekobox" in ua_l:
                    dev_os, ver_os, dev_model = "Android", "14", "Pixel"
                else:
                    dev_os, ver_os, dev_model = "macOS", "15.0", "Mac"
                req = urllib.request.Request(
                    url,
                    headers={
                        "User-Agent": ua,
                        "Accept": "*/*",
                        "x-hwid": hwid_hdr,
                        "x-device-os": dev_os,
                        "x-ver-os": ver_os,
                        "x-device-model": dev_model,
                    },
                )
                with opener.open(req, timeout=timeout) as resp:
                    hdr_ui = resp.headers.get("Subscription-Userinfo") or resp.headers.get("subscription-userinfo") or ""
                    data = resp.read().decode("utf-8", errors="ignore")
                    if data and len(data) > 32:
                        return data, _parse_subscription_userinfo(hdr_ui), ua
            except Exception:
                continue
        return "", {"expireAt": 0, "usedBytes": 0, "totalBytes": 0}, ""

    via_tunnel = False
    raw_txt, userinfo, used_ua = "", {"expireAt": 0, "usedBytes": 0, "totalBytes": 0}, ""
    try:
        with socket.create_connection(("127.0.0.1", 7890), timeout=0.3):
            raw_txt, userinfo, used_ua = _try_download("http://127.0.0.1:7890")
            if raw_txt:
                via_tunnel = True
    except Exception:
        pass
    if not raw_txt:
        raw_txt, userinfo, used_ua = _try_download()

    if raw_txt:
        prev_wl_nodes = []
        if sub_cache_path is not None and sub_cache_path.exists():
            try:
                prev_cached = json.loads(sub_cache_path.read_text(encoding="utf-8"))
                if isinstance(prev_cached, list):
                    prev_wl_nodes = [
                        n for n in prev_cached
                        if isinstance(n, dict) and n.get("_supplementary_wl") is True and not _is_excluded_sub_node(n)
                    ]
            except Exception:
                prev_wl_nodes = []

        parse_stats = {}
        parsed = []
        for parser_fn in (
            parse_clash_yaml_proxies,
            parse_singbox_json_outbounds,
            parse_xray_json_array_nodes,
            parse_uri_lines,
        ):
            fmt_stats = {}
            cand_parsed = parser_fn(raw_txt, stats=fmt_stats)
            if cand_parsed or fmt_stats:
                parsed = cand_parsed
                parse_stats = fmt_stats
                break
        raw_deduped = deduplicate_nodes(parsed, stats=parse_stats)
        excluded_cnt = sum(1 for n in raw_deduped if _is_excluded_sub_node(n))
        if excluded_cnt:
            _stat_inc(parse_stats, "excluded_stub", excluded_cnt)
        parsed = [n for n in raw_deduped if not _is_excluded_sub_node(n)]
        has_wl_primary = any(
            WHITELIST_NODE_RE.search(_strip_provider_suffix(clean_node_name(str(n.get("name") or ""))))
            for n in parsed
        )
        extra_wl = []
        if (
            parsed
            and used_ua
            and not used_ua.lower().startswith("v2rayng")
            and not has_wl_primary
        ):
            extra_txt = ""
            if via_tunnel:
                extra_txt, _, _ = _try_download(
                    proxy_url="http://127.0.0.1:7890",
                    uas=("v2rayNG/1.9.0",),
                    timeout=10,
                )
            if not extra_txt:
                extra_txt, _, _ = _try_download(
                    proxy_url="",
                    uas=("v2rayNG/1.9.0",),
                    timeout=10,
                )
            if extra_txt:
                if extra_txt.lstrip().startswith("["):
                    extra_wl = parse_xray_json_array_nodes(extra_txt, whitelist_only=True)
                else:
                    extra_wl = []
                    for n in parse_uri_lines(extra_txt):
                        nm_wl = _strip_provider_suffix(clean_node_name(str(n.get("name") or "")))
                        if WHITELIST_NODE_RE.search(nm_wl) and not EXCLUDE_RE.search(nm_wl):
                            nc = dict(n)
                            nc["_supplementary_wl"] = True
                            extra_wl.append(nc)
        if extra_wl:
            parsed = deduplicate_nodes(parsed + extra_wl)
        elif parsed and not has_wl_primary and prev_wl_nodes:
            parsed = deduplicate_nodes(parsed + prev_wl_nodes)
        if parsed:
            if sub_cache_path is not None:
                try:
                    wrote = _atomic_write_json(sub_cache_path, parsed, indent=None, mode=0o600)
                    if not wrote:
                        os.utime(sub_cache_path, None)
                except Exception:
                    pass
            ui = userinfo if any(userinfo.values()) else prev_ui
            clean_reasons = {k: int(v) for k, v in sorted(parse_stats.items()) if int(v or 0) > 0}
            return parsed, {
                "name": sub_name,
                "ok": True,
                "usedCacheFallback": False,
                "nodeCount": len(parsed),
                "updatedAt": now_ts,
                "lastLiveSuccessAt": now_ts,
                "viaTunnel": via_tunnel,
                "expireAt": int(ui.get("expireAt") or 0),
                "usedBytes": int(ui.get("usedBytes") or 0),
                "totalBytes": int(ui.get("totalBytes") or 0),
                "skippedNodes": sum(clean_reasons.values()),
                "skippedReasons": clean_reasons,
            }

    if sub_cache_path is not None and sub_cache_path.exists():
        try:
            cached = json.loads(sub_cache_path.read_text(encoding="utf-8"))
            if isinstance(cached, list):
                cached = [n for n in cached if not _is_excluded_sub_node(n)]
            if isinstance(cached, list) and cached:
                return cached, {
                    "name": sub_name,
                    "ok": False,
                    "usedCacheFallback": True,
                    "nodeCount": len(cached),
                    "updatedAt": now_ts,
                    "lastLiveSuccessAt": prev_ok_ts,
                    "viaTunnel": False,
                    **prev_ui,
                    **prev_skip,
                }
        except Exception:
            pass

    live_reasons = {k: int(v) for k, v in sorted(parse_stats.items()) if int(v or 0) > 0} if raw_txt else {}
    return [], {
        "name": sub_name,
        "ok": False,
        "usedCacheFallback": False,
        "nodeCount": 0,
        "updatedAt": now_ts,
        "lastLiveSuccessAt": prev_ok_ts,
        "viaTunnel": False,
        **prev_ui,
        "skippedNodes": sum(live_reasons.values()) if raw_txt else prev_skip["skippedNodes"],
        "skippedReasons": live_reasons if raw_txt else prev_skip["skippedReasons"],
    }


def _write_aggregate_provider_status(cache_path: pathlib.Path, sub_statuses: dict, total_count: int):
    if cache_path is None:
        return
    status_path = cache_path.parent / "provider_status.json"
    now_ts = int(time.time())
    prev_ok_ts = 0
    prev_engine_skipped = {}
    if status_path.exists():
        try:
            prev = json.loads(status_path.read_text(encoding="utf-8"))
            prev_ok_ts = int(prev.get("lastLiveSuccessAt") or 0)
            if isinstance(prev.get("engineSkipped"), dict):
                prev_engine_skipped = prev["engineSkipped"]
        except Exception:
            prev_ok_ts = 0

    st_vals = list(sub_statuses.values())
    all_ok = bool(st_vals) and all(bool(s.get("ok")) for s in st_vals)
    used_cache = any(bool(s.get("usedCacheFallback")) for s in st_vals)
    via_tunnel = any(bool(s.get("viaTunnel")) for s in st_vals)
    exp_list = [int(s.get("expireAt") or 0) for s in st_vals if int(s.get("expireAt") or 0) > 0]
    future_exp = [e for e in exp_list if e > now_ts]
    expire_at = min(future_exp) if future_exp else (max(exp_list) if exp_list else 0)
    used_bytes = sum(int(s.get("usedBytes") or 0) for s in st_vals)
    sub_totals = [int(s.get("totalBytes") or 0) for s in st_vals]
    total_bytes = sum(sub_totals) if (sub_totals and all(t > 0 for t in sub_totals)) else 0
    agg_reasons = {}
    for s in st_vals:
        if isinstance(s, dict):
            _merge_stats(agg_reasons, s.get("skippedReasons"))
    agg_reasons = {k: int(v) for k, v in sorted(agg_reasons.items()) if int(v or 0) > 0}
    agg_skipped = max(
        sum(int(s.get("skippedNodes") or 0) for s in st_vals if isinstance(s, dict)),
        sum(agg_reasons.values()),
    )

    payload = {
        "ok": bool(all_ok),
        "usedCacheFallback": bool(used_cache),
        "nodeCount": int(total_count),
        "updatedAt": now_ts,
        "lastLiveSuccessAt": now_ts if all_ok else prev_ok_ts,
        "viaTunnel": bool(via_tunnel),
        "expireAt": int(expire_at),
        "usedBytes": int(used_bytes),
        "totalBytes": int(total_bytes),
        "skippedNodes": int(agg_skipped),
        "skippedReasons": agg_reasons,
        "engineSkipped": prev_engine_skipped,
        "subscriptions": sub_statuses,
    }
    try:
        _atomic_write_json(status_path, payload, indent=2, mode=0o600)
    except Exception:
        pass


def _cache_path_for_sub(base_cache: pathlib.Path, sub: dict) -> pathlib.Path:
    if base_cache is None:
        return None
    cache_dir = base_cache.parent.parent if base_cache.parent.name == "profiles" else base_cache.parent
    sid = str(sub.get("id") or "").strip()
    if sid and not sub.get("is_legacy"):
        safe_id = re.sub(r"[^A-Za-z0-9._-]", "_", sid)
        return cache_dir / f"provider_cache_{safe_id}.json"
    return cache_dir / base_cache.name


def fetch_all_subscriptions(
    state: dict,
    cache_path: pathlib.Path = None,
    offline_cache: bool = False,
    reuse_recent_secs: int = 0,
    refresh_all_enabled: bool = False,
    write_shared_cache: bool = True,
):
    profile_subs = resolve_enabled_subscriptions(state)
    subs_to_fetch = (
        resolve_enabled_subscriptions(state, ignore_profile_filter=True)
        if (refresh_all_enabled and not offline_cache)
        else profile_subs
    )
    if not subs_to_fetch:
        return [], {}

    prev_subs = {}
    prev_root = {}
    if cache_path is not None:
        st_path = cache_path.parent / "provider_status.json"
        if st_path.exists():
            try:
                prev = json.loads(st_path.read_text(encoding="utf-8"))
                if isinstance(prev, dict):
                    prev_root = prev
                    if isinstance(prev.get("subscriptions"), dict):
                        prev_subs = prev["subscriptions"]
            except Exception:
                pass

    configured_subs = state.get("subscriptions")
    known_sub_ids = {
        str(s.get("id") or f"sub_{idx}").strip()
        for idx, s in enumerate(configured_subs if isinstance(configured_subs, list) else [])
        if isinstance(s, dict)
    }
    merged_sub_statuses = {}
    for k, v in prev_subs.items():
        if isinstance(v, dict) and (not known_sub_ids or k in known_sub_ids):
            merged_sub_statuses[k] = v

    all_raw_by_sub = {}
    sub_statuses = {}

    client_hwid = _resolve_client_hwid(state)

    def _fetch_one_sub(sub: dict):
        sub_key = sub["id"] or "default"
        sub_name = sub["name"] or sub_key
        sub_cache = _cache_path_for_sub(cache_path, sub)
        prev_st = prev_subs.get(sub_key) if isinstance(prev_subs.get(sub_key), dict) else (prev_root if len(subs_to_fetch) == 1 else {})
        nodes, st = _fetch_single_subscription(
            sub["url"],
            sub_cache_path=sub_cache,
            prev_status=prev_st,
            sub_name=sub_name,
            offline_cache=offline_cache,
            reuse_recent_secs=reuse_recent_secs,
            client_hwid=client_hwid,
        )
        if not nodes and cache_path is not None and sub_cache != cache_path and cache_path.exists():
            try:
                base_cached = json.loads(cache_path.read_text(encoding="utf-8"))
                if isinstance(base_cached, list) and base_cached:
                    suffix_tag = f"[{sub_name}]"
                    matched = [
                        n for n in base_cached
                        if isinstance(n, dict) and str(n.get("name") or "").strip().endswith(suffix_tag) and not _is_excluded_sub_node(n)
                    ]
                    if matched or sub.get("is_legacy"):
                        nodes = matched if matched else base_cached
                        st["nodeCount"] = len(nodes)
                        st["ok"] = False
                        st["usedCacheFallback"] = True
            except Exception:
                pass
        return sub_key, nodes, st

    if len(subs_to_fetch) > 1 and not offline_cache:
        with concurrent.futures.ThreadPoolExecutor(max_workers=min(4, len(subs_to_fetch))) as sub_pool:
            for sub_key, nodes, st in sub_pool.map(_fetch_one_sub, subs_to_fetch):
                all_raw_by_sub[sub_key] = nodes
                sub_statuses[sub_key] = st
    else:
        for sub in subs_to_fetch:
            sub_key, nodes, st = _fetch_one_sub(sub)
            all_raw_by_sub[sub_key] = nodes
            sub_statuses[sub_key] = st

    merged_sub_statuses.update(sub_statuses)

    raw_by_sub = {}
    combined = []
    multi_sub = len(profile_subs) > 1
    for sub in profile_subs:
        sub_key = sub["id"] or "default"
        sub_name = sub["name"] or sub_key
        nodes = all_raw_by_sub.get(sub_key, [])
        if multi_sub:
            updated_nodes = []
            suffix_tag = f"[{sub_name}]"
            for n in nodes:
                raw_nm = str(n.get("name") or "")
                nm = clean_node_name(raw_nm)
                nm_base = _strip_provider_suffix(nm)
                if not nm or not nm_base or EXCLUDE_RE.search(nm_base):
                    updated_nodes.append(n)
                    continue
                nc = dict(n)
                if _DEPRIORITIZE_RAW_RE.search(nm_base):
                    nc["_deprioritized"] = True
                if not nm.endswith(suffix_tag):
                    nc["name"] = f"{nm} {suffix_tag}"
                else:
                    nc["name"] = nm
                updated_nodes.append(nc)
            raw_by_sub[sub_key] = updated_nodes
            combined.extend(updated_nodes)
        else:
            raw_by_sub[sub_key] = nodes
            combined.extend(nodes)

    merged = deduplicate_nodes(combined)
    if merged and cache_path is not None and write_shared_cache:
        try:
            _atomic_write_json(cache_path, merged, indent=None, mode=0o600)
        except Exception:
            pass
    if cache_path is not None and write_shared_cache:
        agg_count = (
            sum(int(v.get("nodeCount") or 0) for v in merged_sub_statuses.values() if isinstance(v, dict))
            if len(merged_sub_statuses) > len(profile_subs)
            else len(merged)
        )
        _write_aggregate_provider_status(cache_path, merged_sub_statuses, agg_count)
    return merged, raw_by_sub


def _resolve_rules_dir(rules_dir: pathlib.Path = None) -> pathlib.Path:
    if rules_dir is not None:
        p = pathlib.Path(rules_dir).expanduser()
        if p.exists():
            return p
    vps_rules = pathlib.Path("/var/www/shytokryto/rules")
    if vps_rules.exists():
        return vps_rules
    if rules_dir is not None:
        return pathlib.Path(rules_dir).expanduser()
    return pathlib.Path.home() / "Library/Application Support/shytokryto/rules"


def _find_local_rule_file(rules_dir: pathlib.Path, tag: str, ext: str):
    if not rules_dir or not rules_dir.exists():
        return None
    candidates = [f"{tag}.{ext}"]
    if tag == "category-ru":
        candidates.extend([f"geosite-category-ru.{ext}", f"geosite-ru.{ext}"])
    for name in candidates:
        p = rules_dir / name
        if p.exists() and p.is_file():
            return p
    return None


_FOREIGN_SNI_SUFFIXES = (
    "microsoft.com", "apple.com", "icloud.com", "cloudflare.com",
    "yahoo.com", "google.com", "gstatic.com", "amazon.com", "amazonaws.com",
    "mozilla.org", "amd.com",
)
_HOSTED_RULE_TAGS = (
    "ru-blocked", "ru-blocked-ip", "by-blocked", "by-domains", "az-blocked", "az-domains",
    "geosite-ru", "category-ru", "geoip-ru", "geoip-by", "geoip-az",
)


def _is_foreign_sni_host(sni: str) -> bool:
    low = str(sni or "").strip().lower()
    if not low:
        return True
    return any(low == suf or low.endswith("." + suf) for suf in _FOREIGN_SNI_SUFFIXES)


def _resolve_rules_base_url(state: dict, sni: str, ext: str, tag: str, rules_dir: pathlib.Path = None) -> str:
    if state.get("selfSniEnabled", True) is False:
        return ""
    explicit = str(state.get("rulesBaseUrl") or "").strip().rstrip("/")
    if explicit:
        return explicit
    if sni and not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", sni) and not _is_foreign_sni_host(sni):
        tok = str(state.get("remoteSubToken") or state.get("subToken") or "").strip()
        vps_root = pathlib.Path("/var/www/shytokryto")
        if vps_root.exists():
            if tok and (vps_root / f"sub-{tok}" / "rules" / f"{tag}.{ext}").exists():
                return f"https://{sni}/sub-{tok}/rules"
            vps_file = vps_root / "rules" / f"{tag}.{ext}"
            if vps_file.exists():
                return f"https://{sni}/rules"
            return ""
        # On Mac exports with active custom Self-SNI, reference hosted VPS rules URL cleanly
        if ext in ("srs", "mrs", "yaml"):
            if ext == "mrs":
                has_local_mrs = rules_dir is not None and _find_local_rule_file(rules_dir, tag, "mrs") is not None
                if not has_local_mrs:
                    if rules_dir is not None and _find_local_rule_file(rules_dir, tag, "yaml") is not None:
                        return ""
                    if tag not in ("category-ru", "geosite-ru", "geoip-ru", "geoip-by", "geoip-az", "ru-blocked-ip"):
                        return ""
            if (rules_dir is not None and _find_local_rule_file(rules_dir, tag, ext) is not None) or tag in _HOSTED_RULE_TAGS:
                return f"https://{sni}/sub-{tok}/rules" if tok else f"https://{sni}/rules"
    return ""


def _prepare_routing_context(state: dict, raw_nodes=None, mobile: bool = False):
    eff = resolve_effective_state(state)
    vps = eff
    ip = str(vps.get("serverIp") or "").strip()
    try:
        vision_port = int(str(vps.get("visionPort") or vps.get("serverPort") or "443").strip())
    except ValueError:
        vision_port = 443
    try:
        xhttp_port = int(str(vps.get("xhttpPort") or "8443").strip())
    except ValueError:
        xhttp_port = 8443
    try:
        fallback_vision_port = int(str(vps.get("fallbackVisionPort") or "8444").strip())
    except ValueError:
        fallback_vision_port = 8444
    raw_server_name = str(vps.get("serverName") or "").strip()
    self_sni_enabled = eff.get("selfSniEnabled", True) is not False
    foreign_sni = str(vps.get("foreignSniDomain") or "").strip()
    sni = (raw_server_name or foreign_sni) if self_sni_enabled else (foreign_sni or raw_server_name or "www.microsoft.com")
    sni_fallback_enabled = eff.get("sniFallbackEnabled", False) is True
    fallback_sni = str(vps.get("sniFallbackDomain") or "").strip() or "dl.google.com"
    cc = resolve_vps_country(eff)
    uuid_val = str(vps.get("uuid") or "").strip()
    pub_key = str(vps.get("publicKey") or "").strip()
    short_id = str(vps.get("shortId") or "").strip()
    fp = str(vps.get("fingerprint") or "chrome").strip() or "chrome"
    xpath = str(vps.get("xhttpPath") or "/api/v2/stream").strip() or "/api/v2/stream"
    transport = str(vps.get("transport") or "tcp").strip().lower()
    hy2_pass = str(vps.get("hy2Password") or "").strip()

    subs = resolve_enabled_subscriptions(eff)
    sub_hosts = []
    sub_ips = []
    for s in subs:
        h = (urllib.parse.urlsplit(s["url"]).hostname or "").strip().lower().rstrip(".")
        if not h:
            continue
        try:
            ip_obj = ipaddress.ip_address(h)
            cidr = f"{ip_obj}/32" if ip_obj.version == 4 else f"{ip_obj}/128"
            if cidr not in sub_ips:
                sub_ips.append(cidr)
        except ValueError:
            if h not in sub_hosts:
                sub_hosts.append(h)

    lan_bypass = eff.get("lanBypass", True) is not False
    has_vps = bool(ip and uuid_val and pub_key)
    has_hy2 = bool(has_vps and self_sni_enabled and hy2_pass)
    has_vpn_url = bool(subs)

    mode = str(eff.get("routingMode") or "dual").strip()
    if mode == "vpn_only":
        has_vps = False
        has_hy2 = False
    elif mode == "dual" and not (has_vps and has_vpn_url):
        mode = "vps_only" if has_vps else ("vpn_only" if has_vpn_url else "dual")
    elif mode == "vps_only" and not has_vps and has_vpn_url:
        mode = "vpn_only"

    if mode == "vpn_only":
        _strip_vps_fields(eff)
        eff["routingMode"] = "vpn_only"
        has_vps = False
        has_hy2 = False
        self_sni_enabled = False
        sni_fallback_enabled = False
        raw_server_name = ""
        ip = ""
        uuid_val = ""
        pub_key = ""
        short_id = ""
        hy2_pass = ""
        sni = ""

    use_vps = mode in ("dual", "vps_only") and has_vps
    use_vpn = mode in ("dual", "vpn_only") and has_vpn_url
    vps_hosts = []
    if use_vps:
        vps_cands = [
            urllib.parse.urlsplit(str(eff.get("remoteSingBoxUrl") or "")).hostname or "",
            urllib.parse.urlsplit(str(eff.get("remoteMihomoUrl") or "")).hostname or "",
        ]
        if self_sni_enabled and raw_server_name and not _is_foreign_sni_host(raw_server_name):
            vps_cands.insert(0, raw_server_name)
        for cand in vps_cands:
            h = str(cand or "").strip().lower().rstrip(".")
            if not h or ":" in h or re.fullmatch(r"\d+\.\d+\.\d+\.\d+", h):
                continue
            if _is_foreign_sni_host(h):
                continue
            if h not in vps_hosts:
                vps_hosts.append(h)
    effective_primary_sni = sni or ip
    use_sni_fallback = bool(
        use_vps
        and sni_fallback_enabled
        and fallback_sni
        and fallback_sni.lower() != effective_primary_sni.lower()
    )
    enabled_directions = resolve_enabled_directions(eff)
    forbid_by_dir = resolve_forbid_direct_map(eff)
    defaults_cfg = eff.get("defaults") if isinstance(eff.get("defaults"), dict) else {}

    flat_nodes = None
    if isinstance(raw_nodes, dict):
        flat_nodes = [n for lst in raw_nodes.values() if isinstance(lst, list) for n in lst]
    elif isinstance(raw_nodes, list):
        flat_nodes = raw_nodes

    return {
        "state": eff,
        "ip": ip,
        "vision_port": vision_port,
        "xhttp_port": xhttp_port,
        "fallback_vision_port": fallback_vision_port,
        "sni": effective_primary_sni,
        "raw_sni": raw_server_name if self_sni_enabled else "",
        "self_sni_enabled": self_sni_enabled,
        "sni_fallback_enabled": sni_fallback_enabled,
        "use_sni_fallback": use_sni_fallback,
        "fallback_sni": fallback_sni,
        "cc": cc,
        "uuid": uuid_val,
        "public_key": pub_key,
        "short_id": short_id,
        "fp": fp,
        "xhttp_path": xpath,
        "transport": transport,
        "hy2_pass": hy2_pass,
        "subs": subs,
        "sub_hosts": sub_hosts,
        "sub_ips": sub_ips,
        "vps_hosts": vps_hosts,
        "lan_bypass": lan_bypass,
        "has_vps": has_vps,
        "has_hy2": has_hy2,
        "has_vpn_url": has_vpn_url,
        "mode": mode,
        "use_vps": use_vps,
        "use_vpn": use_vpn,
        "enabled_directions": enabled_directions,
        "forbid_by_dir": forbid_by_dir,
        "defaults": defaults_cfg,
        "flat_nodes": flat_nodes,
        "tag_map": mobile_display_tag_map(cc) if mobile else {},
    }


def _base_route_choices(
    use_vps: bool,
    use_vpn: bool,
    has_hy2: bool,
    enabled_directions: list,
    *,
    has_games_auto: bool = False,
    dir_auto_dirs=None,
    has_wl_chain: bool = False,
    has_wl_auto: bool = False,
) -> list:
    opts = []
    if use_vps and use_vpn:
        opts.append("VPN Авто → VPS")
        if has_wl_chain:
            opts.append("VPN (БС) Авто → VPS")
    if use_vpn:
        opts.append("VPN Авто")
        if has_wl_auto:
            opts.append("VPN (БС) Авто")
    if use_vps:
        opts.append("VPS")
        if has_hy2:
            opts.append("VPS (Hysteria2)")
    if use_vps and use_vpn:
        opts.append("VPN Ручной → VPS")
    if use_vpn:
        if has_games_auto:
            opts.append("VPN Игры Авто")
        auto_dir_set = set(enabled_directions) if dir_auto_dirs is None else set(dir_auto_dirs)
        for d in enabled_directions:
            if d in auto_dir_set:
                opts.append(DIRECTION_META[d]["vpn_auto_tag"])
        opts.extend(["VPN Ручной", "VPN Игры"])
        for d in enabled_directions:
            opts.append(DIRECTION_META[d]["vpn_tag"])
    opts.append("DIRECT")
    return opts


def _direction_fallback_default(dir_code: str, use_vps: bool, use_vpn: bool, cc: str, has_dir_nodes: bool, forbid_direct: bool) -> str:
    vpn_auto_tag = DIRECTION_META[dir_code]["vpn_auto_tag"]
    vps_matches = use_vps and (cc == dir_code)
    if forbid_direct:
        if vps_matches and not (use_vpn and has_dir_nodes):
            return "VPS"
        if use_vpn and has_dir_nodes:
            return vpn_auto_tag
        if vps_matches:
            return "VPS"
        if use_vpn:
            return "VPN Авто"
        if use_vps:
            return "VPS"
        return "REJECT"
    if vps_matches:
        return "VPS"
    if dir_code == "AZ":
        if use_vpn and has_dir_nodes:
            return vpn_auto_tag
        return "DIRECT"
    if use_vpn and has_dir_nodes:
        return vpn_auto_tag
    if use_vpn:
        return "VPN Авто"
    if use_vps:
        return "VPS"
    return "DIRECT"


def _pick_default_choice(choices: list, pref: str, fallback: str) -> str:
    if pref in choices:
        return pref
    if fallback in choices:
        return fallback
    return choices[0] if choices else "DIRECT"


def _world_uses_vps(use_vps: bool, degraded_no_nodes: bool, resolved_world_route: str) -> bool:
    if not use_vps or degraded_no_nodes:
        return False
    return "VPS" in str(resolved_world_route or "")


def _world_is_direct_vps(world_route: str, mode: str) -> bool:
    return mode in ("dual", "vps_only") and normalize_route_tag(str(world_route or "")) in ("VPS", "VPS (Hysteria2)")


def _classify_routing_pools(
    all_tags: list,
    tag_base: dict,
    tag_to_type: dict,
    enabled_directions: list,
    *,
    dead_tags: set,
    dep_tags: set,
    udp_types: tuple = ("hysteria2", "tuic", "wireguard"),
    sort_dir_dead: bool = False,
) -> dict:
    """Shared node-pool partitioning helper (RoutingPlan) for sing-box & Mihomo builders."""
    torrent_tags = [t for t in all_tags if TORRENT_NODE_RE.search(tag_base[t])]
    non_torrent_tags = [t for t in all_tags if not TORRENT_NODE_RE.search(tag_base[t])] or all_tags
    non_ru_tags = [t for t in non_torrent_tags if not RU_RE.search(tag_base[t])] or non_torrent_tags
    whitelist_non_ru_tags = sorted(
        [t for t in non_ru_tags if WHITELIST_NODE_RE.search(tag_base[t])],
        key=lambda t: (1 if t in dead_tags else 0, 1 if t in dep_tags else 0),
    )
    normal_non_ru_tags = [t for t in non_ru_tags if not WHITELIST_NODE_RE.search(tag_base[t])] or non_ru_tags
    tcp_normal_non_ru_tags = sorted(
        [t for t in normal_non_ru_tags if tag_to_type.get(t) not in udp_types] or normal_non_ru_tags,
        key=lambda t: 1 if t in dead_tags else 0,
    )
    tcp_non_ru_tags = sorted(
        [t for t in non_ru_tags if tag_to_type.get(t) not in udp_types] or non_ru_tags,
        key=lambda t: 1 if t in dead_tags else 0,
    )
    fast_eu_tags = sorted(
        [t for t in tcp_normal_non_ru_tags if FAST_EU_RE.search(tag_base[t])] or tcp_normal_non_ru_tags,
        key=lambda t: 1 if t in dead_tags else 0,
    )
    games_eu_tags = [t for t in normal_non_ru_tags if FAST_EU_RE.search(tag_base[t])] or normal_non_ru_tags
    dir_matched_tags = {
        d: sorted(
            [t for t in non_torrent_tags if COUNTRY_NODE_PATTERNS[d].search(tag_base[t])],
            key=(
                (lambda x: (1 if WHITELIST_NODE_RE.search(tag_base[x]) else 0, 1 if x in dead_tags else 0))
                if sort_dir_dead
                else (lambda x: 1 if WHITELIST_NODE_RE.search(tag_base[x]) else 0)
            ),
        )
        for d in enabled_directions
    }
    return {
        "torrent": torrent_tags,
        "non_torrent": non_torrent_tags,
        "non_ru": non_ru_tags,
        "whitelist": whitelist_non_ru_tags,
        "normal_world": normal_non_ru_tags,
        "tcp_normal_world": tcp_normal_non_ru_tags,
        "tcp_non_ru": tcp_non_ru_tags,
        "fast_eu": fast_eu_tags,
        "games_eu": games_eu_tags,
        "dirs": dir_matched_tags,
    }


def build_singbox_config(
    state: dict,
    raw_nodes: list,
    mobile: bool = False,
    api_secret: str = "",
    rules_dir: pathlib.Path = None,
    ios: bool = False,
    emit_stats: dict = None,
) -> dict:
    ctx = _prepare_routing_context(state, raw_nodes=raw_nodes, mobile=mobile)
    eff = ctx["state"]
    ip = ctx["ip"]
    vision_port = ctx["vision_port"]
    fallback_vision_port = ctx["fallback_vision_port"]
    sni = ctx["sni"]
    use_sni_fallback = ctx["use_sni_fallback"]
    fallback_sni = ctx["fallback_sni"]
    cc = ctx["cc"]
    uuid_val = ctx["uuid"]
    pub_key = ctx["public_key"]
    short_id = ctx["short_id"]
    fp = ctx["fp"]
    hy2_pass = ctx["hy2_pass"]
    sub_hosts = ctx["sub_hosts"]
    sub_ips = ctx["sub_ips"]
    vps_hosts = ctx["vps_hosts"]
    real_ip_exact_hosts = list(dict.fromkeys([*sub_hosts, *vps_hosts]))
    lan_bypass = ctx["lan_bypass"]
    has_hy2 = ctx["has_hy2"]
    has_vpn_url = ctx["has_vpn_url"]
    use_vps = ctx["use_vps"]
    use_vpn = ctx["use_vpn"]
    auto_fallback = bool(eff.get("autoFallback", True))
    enabled_directions = ctx["enabled_directions"]
    forbid_by_dir = ctx["forbid_by_dir"]
    defaults_cfg = ctx["defaults"]
    tag_map = ctx["tag_map"]
    resolved_rules_dir = _resolve_rules_dir(rules_dir)
    secret_val = str(api_secret or eff.get("clashApiSecret") or "").strip()

    reserved = [
        "DIRECT", "REJECT", "PROXY",
        "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)",
        "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)",
        "VPN (БС) Авто → VPS",
        "VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)",
        "VPN Авто", "VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто",
        "VPN Торренты", "VPN Торренты Авто", "VPN Авто (VPS)", "VPN Ручной", "VPN Игры", "VPN Игры Авто",
        "VPN РФ", "VPN РФ Авто",
        "VPN РБ", "VPN РБ Авто",
        "VPN АЗ", "VPN АЗ Авто",
        "VPS (Звонки)", "Звонки Авто", "Звонки (БС)", "VPS Доступ Авто",
        "🌍 Мир", "🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ", "📞 Звонки", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения",
    ] + list(LEGACY_ROUTE_TAG_MAP.keys()) + list(tag_map.values())
    used_tags = set(reserved)

    vpn_outbounds = []
    vpn_endpoints = []
    aux_shadowtls_outbounds = []
    deprioritized_tags = set()
    dead_tcp_tags = set()
    if use_vpn:
        for entry in (ctx["flat_nodes"] or []):
            is_dep = bool(entry.get("_deprioritized")) or bool(_DEPRIORITIZE_RAW_RE.search(_strip_provider_suffix(str(entry.get("name") or ""))))
            sb = convert_entry_to_singbox(
                entry,
                used_tags,
                mobile=mobile,
                aux_outbounds=aux_shadowtls_outbounds,
                skip_stats=emit_stats,
            )
            if sb is not None:
                if sb.get("type") == "wireguard":
                    ep_srv = str(((sb.get("peers") or [{}])[0]).get("address") or "").strip()
                    if ep_srv and ":" not in ep_srv and not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", ep_srv):
                        sb["domain_resolver"] = "dns-local"
                    vpn_endpoints.append(sb)
                else:
                    srv_val = str(sb.get("server") or "").strip()
                    if srv_val and ":" not in srv_val and not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", srv_val):
                        sb["domain_resolver"] = "dns-local"
                    vpn_outbounds.append(sb)
                if is_dep:
                    deprioritized_tags.add(sb["tag"])
                if entry.get("_dead_tcp"):
                    dead_tcp_tags.add(sb["tag"])
        if not vpn_outbounds and not vpn_endpoints:
            use_vpn = False

    all_vpn_items = vpn_outbounds + vpn_endpoints
    all_vpn_tags = [o["tag"] for o in all_vpn_items]
    tag_base = {t: _strip_provider_suffix(t) for t in all_vpn_tags}
    tag_to_type = {o["tag"]: str(o.get("type") or "").strip().lower() for o in all_vpn_items}
    _sb_plan = _classify_routing_pools(
        all_vpn_tags,
        tag_base,
        tag_to_type,
        enabled_directions if use_vpn else [],
        dead_tags=dead_tcp_tags,
        dep_tags=deprioritized_tags,
        udp_types=("hysteria2", "tuic", "wireguard"),
        sort_dir_dead=False,
    )
    torrent_vpn_tags = _sb_plan["torrent"]
    non_torrent_vpn_tags = _sb_plan["non_torrent"]
    non_ru_tags = _sb_plan["non_ru"]
    whitelist_non_ru_tags = _sb_plan["whitelist"]
    tcp_normal_non_ru_tags = _sb_plan["tcp_normal_world"]
    tcp_non_ru_tags = _sb_plan["tcp_non_ru"]
    fast_eu_tags = _sb_plan["fast_eu"]
    games_eu_tags = _sb_plan["games_eu"]
    dir_matched_tags = {d: (_sb_plan["dirs"].get(d, []) if use_vpn else []) for d in enabled_directions}

    def make_vless_vps(tag: str, detour: str = None, port: int = None, sni_name: str = None):
        dial_fields = _SB_MOBILE_TCP_DIAL_FIELDS if mobile else _SB_TCP_DIAL_FIELDS
        obj = {
            "type": "vless",
            "tag": tag,
            "server": ip,
            "server_port": port if port is not None else vision_port,
            "uuid": uuid_val,
            "flow": "xtls-rprx-vision",
            "packet_encoding": "xudp",
            **dial_fields,
            "tls": {
                "enabled": True,
                "server_name": sni_name if sni_name else sni,
                "utls": {"enabled": True, "fingerprint": fp},
                "reality": {
                    "enabled": True,
                    "public_key": pub_key,
                    "short_id": short_id,
                },
            },
        }
        if detour:
            obj["detour"] = detour
            obj["connect_timeout"] = "8s"
        return obj

    idle_active = {"idle_timeout": "15m"}
    idle_standby = {"idle_timeout": "10m"} if mobile else {"idle_timeout": "5m"}
    active_interval = "2m" if mobile else "3m"
    standby_interval = "5m"

    def make_sni_failover_group(group_tag: str, primary_tag: str, fallback_tag: str):
        if mobile:
            return {
                "type": "urltest",
                "tag": group_tag,
                "outbounds": [primary_tag, fallback_tag],
                "url": "http://captive.apple.com/hotspot-detect.html",
                "interval": "2m",
                "tolerance": 3000,
                **idle_active,
                "interrupt_exist_connections": False,
            }
        return {
            "type": "selector",
            "tag": group_tag,
            "outbounds": [primary_tag, fallback_tag],
            "default": primary_tag,
            "interrupt_exist_connections": True,
        }

    def _node_country_key(tag: str) -> str:
        s = _strip_provider_suffix(tag)
        m_flag = _SB_FLAG_RE.search(s)
        if m_flag:
            return m_flag.group(0)
        m_code = _SB_CODE_RE.search(s)
        if m_code:
            return m_code.group(0)
        parts = [p.strip() for p in re.split(r"[·,]", s) if p.strip()]
        return parts[-1].lower() if parts else s.lower()

    def _node_provider_key(tag: str) -> str:
        m_p = _SB_PROV_RE.search(str(tag or "").strip())
        return m_p.group(1).strip().lower() if m_p else ""

    tag_to_server = {
        o["tag"]: str(
            o.get("server") or ((o.get("peers") or [{}])[0]).get("address") or ""
        ).strip().lower()
        for o in all_vpn_items
    }

    def pick_priority_chain_nodes(candidates: list, limit: int = 6) -> list:
        def _clean_first(items: list) -> list:
            return sorted(
                items,
                key=lambda x: 1 if (x in deprioritized_tags or _DEPRIORITIZE_TAG_RE.search(tag_base.get(x, x))) else 0,
            )

        picked, seen_countries, seen_servers = [], set(), set()

        def _pick_tier_group(group_cands: list):
            if not group_cands or len(picked) >= limit:
                return
            t1_core = _clean_first([t for t in group_cands if _SB_TIER1_CORE_RE.search(tag_base.get(t, t))])
            t1_sec = _clean_first([
                t for t in group_cands
                if not _SB_TIER1_CORE_RE.search(tag_base.get(t, t)) and _TIER1_SEC_RE.search(tag_base.get(t, t))
            ])
            t1b = _clean_first([
                t for t in group_cands
                if not _SB_TIER1_CORE_RE.search(tag_base.get(t, t))
                and not _TIER1_SEC_RE.search(tag_base.get(t, t))
                and _TIER1B_RE.search(tag_base.get(t, t))
            ])
            t2 = _clean_first([
                t for t in group_cands
                if not _SB_TIER1_CORE_RE.search(tag_base.get(t, t))
                and not _TIER1_SEC_RE.search(tag_base.get(t, t))
                and not _TIER1B_RE.search(tag_base.get(t, t))
                and _TIER2_RE.search(tag_base.get(t, t))
            ])
            rest = _clean_first([
                t for t in group_cands
                if not _SB_TIER1_CORE_RE.search(tag_base.get(t, t))
                and not _TIER1_SEC_RE.search(tag_base.get(t, t))
                and not _TIER1B_RE.search(tag_base.get(t, t))
                and not _TIER2_RE.search(tag_base.get(t, t))
            ])
            ordered = list(dict.fromkeys(t1_core + t1_sec + t1b + t2 + rest))

            prov_order = []
            queues = {}
            for t in ordered:
                pk = _node_provider_key(t)
                if pk not in queues:
                    prov_order.append(pk)
                    queues[pk] = []
                queues[pk].append(t)

            # Pass 1: distinct country AND distinct entry server IP, round-robin across enabled providers
            while len(picked) < limit:
                progressed = False
                for pk in prov_order:
                    if len(picked) >= limit:
                        break
                    q = queues[pk]
                    idx = next(
                        (
                            i for i, cand in enumerate(q)
                            if _node_country_key(cand) not in seen_countries
                            and (not tag_to_server.get(cand, "") or tag_to_server.get(cand, "") not in seen_servers)
                        ),
                        -1,
                    )
                    if idx >= 0:
                        chosen = q.pop(idx)
                        seen_countries.add(_node_country_key(chosen))
                        srv = tag_to_server.get(chosen, "")
                        if srv:
                            seen_servers.add(srv)
                        picked.append(chosen)
                        progressed = True
                if not progressed:
                    break

            # Pass 2: distinct countries (if unique entry IPs are exhausted), round-robin across enabled providers
            while len(picked) < limit:
                progressed = False
                for pk in prov_order:
                    if len(picked) >= limit:
                        break
                    q = queues[pk]
                    idx = next((i for i, cand in enumerate(q) if _node_country_key(cand) not in seen_countries), -1)
                    if idx >= 0:
                        chosen = q.pop(idx)
                        seen_countries.add(_node_country_key(chosen))
                        picked.append(chosen)
                        progressed = True
                if not progressed:
                    break

            # Pass 3: remaining overflow slots, round-robin across providers
            while len(picked) < limit:
                progressed = False
                for pk in prov_order:
                    if len(picked) >= limit:
                        break
                    q = queues[pk]
                    if q:
                        picked.append(q.pop(0))
                        progressed = True
                if not progressed:
                    break

        alive_cands = [t for t in candidates if t not in dead_tcp_tags]
        dead_cands = [t for t in candidates if t in dead_tcp_tags]
        _pick_tier_group(alive_cands)
        if dead_cands and len(picked) < limit:
            _pick_tier_group(dead_cands)

        return picked[:limit]

    if mobile:
        for _d in enabled_directions:
            if dir_matched_tags[_d]:
                dir_matched_tags[_d] = pick_priority_chain_nodes(dir_matched_tags[_d], limit=4 if ios else 6)

    has_normal_non_ru = bool([t for t in non_ru_tags if not WHITELIST_NODE_RE.search(tag_base[t])])
    show_wl_pool = bool(whitelist_non_ru_tags)
    fast_pool_nodes = pick_priority_chain_nodes(fast_eu_tags, limit=6) if mobile else fast_eu_tags
    fast_eu_set = set(fast_eu_tags)
    fast_pool_set = set(fast_pool_nodes)
    non_eu_reserve_tags = [t for t in tcp_normal_non_ru_tags if t not in fast_eu_set]
    near_reserve_tags = [t for t in non_eu_reserve_tags if NEAR_RESERVE_RE.search(tag_base[t])]
    overflow_eu_reserve_tags = [t for t in tcp_normal_non_ru_tags if t not in fast_pool_set]
    reserve_tags = (
        near_reserve_tags
        if len(near_reserve_tags) >= 3
        else (non_eu_reserve_tags or overflow_eu_reserve_tags or tcp_normal_non_ru_tags)
    )
    has_reserve_pool = bool(reserve_tags)
    res_limit = 2 if (ios and len(all_vpn_tags) > 28) else (4 if mobile else len(reserve_tags))
    reserve_pool_nodes = (
        (pick_priority_chain_nodes(reserve_tags, limit=res_limit) if mobile else reserve_tags)
        if has_reserve_pool
        else []
    )
    wl_limit = 4 if (ios and len(all_vpn_tags) > 28) else (5 if mobile else len(whitelist_non_ru_tags))
    wl_pool_nodes = (
        (pick_priority_chain_nodes(whitelist_non_ru_tags, limit=wl_limit) if mobile else whitelist_non_ru_tags)
        if show_wl_pool
        else []
    )
    torrent_pool_nodes = (
        (pick_priority_chain_nodes(torrent_vpn_tags, limit=4) if mobile else torrent_vpn_tags)
        if torrent_vpn_tags
        else []
    )
    chain_sources = []
    wl_chain_sources = []
    if use_vps and use_vpn:
        if mobile:
            chain_limit = 4
            chain_sources = pick_priority_chain_nodes(fast_eu_tags, limit=chain_limit)
            if len(chain_sources) >= 2:
                fast0 = fast_pool_nodes[0] if fast_pool_nodes else ""
                fast0_prov = _node_provider_key(fast0)
                fast0_srv = tag_to_server.get(fast0, "")
                alt_idx = next(
                    (
                        i for i, cand in enumerate(chain_sources)
                        if cand != fast0
                        and (not fast0_srv or tag_to_server.get(cand, "") != fast0_srv)
                        and (not fast0_prov or _node_provider_key(cand) == fast0_prov)
                    ),
                    next(
                        (
                            i for i, cand in enumerate(chain_sources)
                            if cand != fast0 and (not fast0_prov or _node_provider_key(cand) == fast0_prov)
                        ),
                        1 if chain_sources[0] == fast0 else 0,
                    ),
                )
                if alt_idx > 0:
                    chain_sources = [chain_sources[alt_idx]] + chain_sources[:alt_idx] + chain_sources[alt_idx + 1:]
            if whitelist_non_ru_tags and has_normal_non_ru:
                wl_chain_sources = pick_priority_chain_nodes(whitelist_non_ru_tags, limit=3)
        elif whitelist_non_ru_tags and has_normal_non_ru and len(wl_pool_nodes) >= 2:
            wl_chain_sources = pick_priority_chain_nodes(whitelist_non_ru_tags, limit=3)
    calls_eu = []
    if mobile and use_vpn and use_vps:
        calls_eu_limit = 4
        calls_eu = pick_priority_chain_nodes(fast_eu_tags, limit=calls_eu_limit)
        if len(calls_eu) >= 3:
            calls_eu = calls_eu[2:] + calls_eu[:2]
        elif len(calls_eu) >= 2:
            calls_eu = calls_eu[1:] + calls_eu[:1]

    if ios and use_vpn and len(all_vpn_tags) > 28:
        ios_keep_set = set()

        def _add_ios_keep(items: list):
            for it in items:
                if len(ios_keep_set) >= 28:
                    break
                ios_keep_set.add(it)

        for grp in (fast_pool_nodes, reserve_pool_nodes, wl_pool_nodes, chain_sources, wl_chain_sources, calls_eu, torrent_pool_nodes[:2]):
            _add_ios_keep(grp)
        for _idx in range(4):
            for _d in enabled_directions:
                if _idx < len(dir_matched_tags[_d]):
                    _add_ios_keep([dir_matched_tags[_d][_idx]])
        if len(ios_keep_set) < 28:
            _add_ios_keep(pick_priority_chain_nodes(all_vpn_tags, limit=28))
        if len(ios_keep_set) < 28:
            _add_ios_keep(all_vpn_tags)

        vpn_outbounds = [ob for ob in vpn_outbounds if ob["tag"] in ios_keep_set]
        vpn_endpoints = [ep for ep in vpn_endpoints if ep["tag"] in ios_keep_set]
        if aux_shadowtls_outbounds:
            surviving_detours = {str(ob.get("detour") or "").strip() for ob in vpn_outbounds if ob.get("detour")}
            aux_shadowtls_outbounds = [
                hb for hb in aux_shadowtls_outbounds
                if str(hb.get("tag") or "").strip() in surviving_detours
            ]
        all_vpn_tags = [t for t in all_vpn_tags if t in ios_keep_set]
        non_torrent_vpn_tags = [t for t in non_torrent_vpn_tags if t in ios_keep_set] or all_vpn_tags
        non_ru_tags = [t for t in non_ru_tags if t in ios_keep_set] or non_torrent_vpn_tags
        fast_eu_tags = [t for t in fast_eu_tags if t in ios_keep_set] or non_torrent_vpn_tags
        games_eu_tags = [t for t in games_eu_tags if t in ios_keep_set] or non_torrent_vpn_tags
        fast_pool_nodes = [t for t in fast_pool_nodes if t in ios_keep_set] or fast_eu_tags[:6]
        reserve_pool_nodes = [t for t in reserve_pool_nodes if t in ios_keep_set]
        wl_pool_nodes = [t for t in wl_pool_nodes if t in ios_keep_set]
        chain_sources = [t for t in chain_sources if t in ios_keep_set]
        wl_chain_sources = [t for t in wl_chain_sources if t in ios_keep_set]
        calls_eu = [t for t in calls_eu if t in ios_keep_set]
        torrent_pool_nodes = [t for t in torrent_pool_nodes if t in ios_keep_set]
        for _d in enabled_directions:
            dir_matched_tags[_d] = [t for t in dir_matched_tags[_d] if t in ios_keep_set]

    leaf_outbounds = []
    manual_groups = []
    auto_pool_groups = []
    vps_has_2hop_fb = use_vps and use_vpn and auto_fallback
    wl_chain_tags = []
    if use_vps:
        mobile_chain_tags = []
        if use_vpn:
            if mobile:
                for idx, node_tag in enumerate(chain_sources):
                    ch_tag = f"VPN → VPS #{idx + 1}"
                    while ch_tag in used_tags:
                        ch_tag += "_"
                    used_tags.add(ch_tag)
                    leaf_outbounds.append(make_vless_vps(ch_tag, detour=node_tag))
                    mobile_chain_tags.append(ch_tag)
            if wl_chain_sources:
                for idx, node_tag in enumerate(wl_chain_sources):
                    wl_ch_tag = f"VPN → VPS (БС) #{idx + 1}"
                    while wl_ch_tag in used_tags:
                        wl_ch_tag += "_"
                    used_tags.add(wl_ch_tag)
                    wl_ob = make_vless_vps(wl_ch_tag, detour=node_tag)
                    wl_ob["connect_timeout"] = "10s"
                    leaf_outbounds.append(wl_ob)
                    wl_chain_tags.append(wl_ch_tag)

        if use_vpn:
            if mobile and mobile_chain_tags:
                auto_pool_groups.append({
                    "type": "urltest",
                    "tag": "VPN Авто → VPS",
                    "outbounds": mobile_chain_tags,
                    "url": "http://captive.apple.com/hotspot-detect.html",
                    "interval": "1m",
                    "tolerance": 80,
                    **idle_active,
                    "interrupt_exist_connections": False,
                })
            else:
                leaf_outbounds.append(make_vless_vps("VPN Авто → VPS", detour="VPN Авто (VPS)"))
            if wl_chain_tags:
                auto_pool_groups.append({
                    "type": "urltest",
                    "tag": "VPN (БС) Авто → VPS",
                    "outbounds": wl_chain_tags,
                    "url": "http://captive.apple.com/hotspot-detect.html",
                    "interval": "3m" if mobile else "1m",
                    "tolerance": 200 if mobile else 150,
                    **(idle_standby if mobile else idle_active),
                    "interrupt_exist_connections": False,
                })
            elif (not mobile) and show_wl_pool and wl_pool_nodes:
                leaf_outbounds.append(make_vless_vps("VPN (БС) Авто → VPS", detour="VPN (БС) Авто"))
            leaf_outbounds.append(make_vless_vps("VPN Ручной → VPS", detour="VPN Ручной"))

        if use_sni_fallback or vps_has_2hop_fb:
            leaf_outbounds.append(make_vless_vps("VPS · Основной"))
            if use_sni_fallback:
                leaf_outbounds.append(make_vless_vps("VPS (Fallback SNI)", port=fallback_vision_port, sni_name=fallback_sni))
            if vps_has_2hop_fb and ((not mobile) or mobile_chain_tags):
                vps_fb_outbounds = (
                    ["VPS · Основной"]
                    + (["VPS (Fallback SNI)"] if use_sni_fallback else [])
                    + (mobile_chain_tags if mobile else ["VPN Авто → VPS"])
                )
                vps_is_primary = (not use_vpn) or normalize_route_tag(str(defaults_cfg.get("world") or "")) == "VPS"
                vps_interval = "2m" if vps_is_primary else standby_interval
                auto_pool_groups.append({
                    "type": "urltest",
                    "tag": "VPS",
                    "outbounds": vps_fb_outbounds,
                    "url": "http://captive.apple.com/hotspot-detect.html",
                    "interval": vps_interval,
                    "tolerance": 120,
                    **(idle_active if vps_is_primary else idle_standby),
                    "interrupt_exist_connections": False,
                })
            elif use_sni_fallback:
                auto_pool_groups.append(make_sni_failover_group("VPS", "VPS · Основной", "VPS (Fallback SNI)"))
            else:
                auto_pool_groups.append({
                    "type": "selector",
                    "tag": "VPS",
                    "outbounds": ["VPS · Основной"],
                    "default": "VPS · Основной",
                    "interrupt_exist_connections": True,
                })
        else:
            leaf_outbounds.append(make_vless_vps("VPS"))
        if has_hy2:
            leaf_outbounds.append({
                "type": "hysteria2",
                "tag": "VPS (Hysteria2)",
                "server": ip,
                "server_port": 443,
                "password": hy2_pass,
                "connect_timeout": "6s",
                "tls": {"enabled": True, "server_name": sni, "alpn": ["h3"]},
            })

    if use_vpn:
        leaf_outbounds.extend(vpn_outbounds)
        if aux_shadowtls_outbounds:
            used_st_detours = {str(ob.get("detour") or "").strip() for ob in vpn_outbounds if ob.get("detour")}
            leaf_outbounds.extend(
                hb for hb in aux_shadowtls_outbounds
                if str(hb.get("tag") or "").strip() in used_st_detours
            )
        manual_groups.append({
            "type": "selector",
            "tag": "VPN Ручной",
            "outbounds": non_torrent_vpn_tags,
            "default": fast_eu_tags[0],
            "interrupt_exist_connections": True,
        })
        gaming_manual_def = next(
            (t for t in non_torrent_vpn_tags if "🎮" in t or "gaming" in tag_base[t].lower()),
            games_eu_tags[0],
        )
        manual_groups.append({
            "type": "selector",
            "tag": "VPN Игры",
            "outbounds": non_torrent_vpn_tags,
            "default": gaming_manual_def,
            "interrupt_exist_connections": True,
        })
        if torrent_pool_nodes:
            manual_groups.append({
                "type": "selector",
                "tag": "VPN Торренты",
                "outbounds": torrent_pool_nodes,
                "default": torrent_pool_nodes[0],
                "interrupt_exist_connections": True,
            })

        for d in enabled_directions:
            meta = DIRECTION_META[d]
            matched = dir_matched_tags[d]
            sel_def = matched[0] if matched else fast_eu_tags[0]
            manual_groups.append({
                "type": "selector",
                "tag": meta["vpn_tag"],
                "outbounds": non_torrent_vpn_tags,
                "default": sel_def,
                "interrupt_exist_connections": True,
            })

        vpn_auto_outbounds = ["VPN Быстрый Авто"]
        if has_reserve_pool and reserve_pool_nodes:
            vpn_auto_outbounds.append("VPN Резерв Авто")
        if show_wl_pool and wl_pool_nodes and (not has_normal_non_ru):
            vpn_auto_outbounds.append("VPN (БС) Авто")
        auto_pool_groups.append({
            "type": "urltest",
            "tag": "VPN Авто",
            "outbounds": vpn_auto_outbounds,
            "url": "http://captive.apple.com/hotspot-detect.html",
            "interval": active_interval,
            "tolerance": 80 if mobile else 40,
            **idle_active,
            "interrupt_exist_connections": False,
        })
        if use_vps and not mobile:
            auto_pool_groups.append({
                "type": "selector",
                "tag": "VPN Авто (VPS)",
                "outbounds": ["VPN Авто"] + tcp_non_ru_tags,
                "default": "VPN Авто",
                "interrupt_exist_connections": False,
            })
        if not mobile:
            auto_pool_groups.append({
                "type": "urltest",
                "tag": "VPN Игры Авто",
                "outbounds": games_eu_tags,
                "url": "http://captive.apple.com/hotspot-detect.html",
                "interval": standby_interval,
                "tolerance": 150,
                **idle_standby,
                "interrupt_exist_connections": False,
            })
        for d in enabled_directions:
            matched = dir_matched_tags[d]
            if matched:
                meta = DIRECTION_META[d]
                auto_pool_groups.append({
                    "type": "urltest",
                    "tag": meta["vpn_auto_tag"],
                    "outbounds": matched,
                    "url": meta["hc_url"],
                    "interval": standby_interval,
                    "tolerance": 50,
                    **idle_standby,
                    "interrupt_exist_connections": False,
                })
        auto_pool_groups.append({
            "type": "urltest",
            "tag": "VPN Быстрый Авто",
            "outbounds": fast_pool_nodes,
            "url": "http://captive.apple.com/hotspot-detect.html",
            "interval": active_interval,
            "tolerance": 100,
            **idle_active,
            "interrupt_exist_connections": False,
        })
        if has_reserve_pool and reserve_pool_nodes:
            auto_pool_groups.append({
                "type": "urltest",
                "tag": "VPN Резерв Авто",
                "outbounds": reserve_pool_nodes,
                "url": "http://captive.apple.com/hotspot-detect.html",
                "interval": standby_interval,
                "tolerance": 60,
                **idle_standby,
                "interrupt_exist_connections": False,
            })
        if show_wl_pool and wl_pool_nodes:
            auto_pool_groups.append({
                "type": "urltest",
                "tag": "VPN (БС) Авто",
                "outbounds": wl_pool_nodes,
                "url": "http://captive.apple.com/hotspot-detect.html",
                "interval": "3m",
                "tolerance": 200,
                **idle_standby,
                "interrupt_exist_connections": False,
            })
        if torrent_pool_nodes:
            auto_pool_groups.append({
                "type": "urltest",
                "tag": "VPN Торренты Авто",
                "outbounds": torrent_pool_nodes,
                "url": "http://captive.apple.com/hotspot-detect.html",
                "interval": standby_interval,
                "tolerance": 100,
                **idle_standby,
                "interrupt_exist_connections": False,
            })

    direct_vps_tag = "VPS · Основной" if (use_vps and (use_sni_fallback or vps_has_2hop_fb)) else "VPS"
    vps_calls_tags = [direct_vps_tag] + (["VPS (Fallback SNI)"] if use_sni_fallback else [])
    if mobile and use_vpn and use_vps:
        # Flat 1-hop TCP-first pool (zero nested urltest cascades, zero UDP Hysteria2 stall during Pocket/Sleep wake)
        calls_1hop = calls_eu + [direct_vps_tag]
    elif use_vpn and use_vps:
        # Desktop dual: TCP-only 1-hop failover (VPN Авто -> VPS · Основной, never letting Hysteria2 UDP or 2-hop chain stall signaling)
        calls_1hop = ["VPN Авто"] + vps_calls_tags
    elif use_vpn:
        calls_1hop = ["VPN Авто"]
    elif use_vps:
        calls_1hop = vps_calls_tags + (["VPS (Hysteria2)"] if has_hy2 else [])
    else:
        calls_1hop = []
    calls_1hop = list(dict.fromkeys(calls_1hop))

    if len(calls_1hop) >= 2:
        auto_pool_groups.append({
            "type": "urltest",
            "tag": "Звонки Авто",
            "outbounds": calls_1hop,
            "url": "http://captive.apple.com/hotspot-detect.html",
            "interval": "1m" if mobile else "5m",
            "tolerance": 60,
            **idle_active,
            "interrupt_exist_connections": False,
        })
        calls_target = "Звонки Авто"
    elif len(calls_1hop) == 1:
        calls_target = calls_1hop[0]
    else:
        calls_target = "DIRECT"

    has_wl_auto_sb = bool(use_vpn and has_normal_non_ru and show_wl_pool and wl_pool_nodes)
    if has_wl_auto_sb and calls_target not in ("DIRECT", "REJECT", "VPN (БС) Авто"):
        manual_groups.append({
            "type": "selector",
            "tag": "Звонки (БС)",
            "outbounds": [calls_target, "VPN (БС) Авто"],
            "default": calls_target,
            "interrupt_exist_connections": True,
        })
        calls_target = "Звонки (БС)"

    if use_vps and use_vpn and vps_hosts:
        vps_access_hops = [t for t in fast_pool_nodes if t not in {"REJECT", "DIRECT"}][:4 if mobile else 6]
        vps_access_members = list(dict.fromkeys([
            "VPN Авто",
            *vps_access_hops,
            *(["VPN Резерв Авто"] if (has_reserve_pool and reserve_pool_nodes) else []),
            *(["VPN (БС) Авто"] if (show_wl_pool and wl_pool_nodes) else []),
        ]))
        if len(vps_access_members) >= 2:
            auto_pool_groups.append({
                "type": "urltest",
                "tag": "VPS Доступ Авто",
                "outbounds": vps_access_members,
                "url": f"https://{vps_hosts[0]}/",
                "interval": "3m" if mobile else "1m",
                "tolerance": 100,
                **idle_active,
                "interrupt_exist_connections": False,
            })
            vps_access_tag = "VPS Доступ Авто"
        else:
            vps_access_tag = "VPN Авто"
    else:
        vps_access_tag = "VPN Авто" if use_vpn else ("VPS" if use_vps else "DIRECT")

    leaf_outbounds.append({
        "type": "direct",
        "tag": "DIRECT",
        "tcp_keep_alive": "30s" if mobile else "25s",
        "tcp_keep_alive_interval": "10s",
        "connect_timeout": "5s",
    })
    leaf_outbounds.append({
        "type": "block",
        "tag": "REJECT",
    })

    sb_dir_auto_dirs = [d for d in enabled_directions if dir_matched_tags[d]]
    has_wl_chain_sb = bool(use_vps and use_vpn and has_normal_non_ru and (wl_chain_tags if mobile else (wl_chain_tags or (show_wl_pool and wl_pool_nodes))))
    choices = _base_route_choices(
        use_vps,
        use_vpn,
        has_hy2,
        enabled_directions,
        has_games_auto=(use_vpn and not mobile),
        dir_auto_dirs=sb_dir_auto_dirs,
        has_wl_chain=has_wl_chain_sb,
        has_wl_auto=has_wl_auto_sb,
    )
    has_torrent_pool = bool(use_vpn and torrent_pool_nodes)
    category_groups = []

    def add_category(tag: str, pref: str, fb: str, allowed_opts: list = None):
        opts = list(allowed_opts) if allowed_opts else list(choices)
        if not opts:
            opts = ["DIRECT"]
        d = _pick_default_choice(opts, normalize_route_tag(pref), fb)
        ordered = [d] + [c for c in opts if c != d]
        category_groups.append({
            "type": "selector",
            "tag": tag,
            "outbounds": ordered,
            "default": d,
            "interrupt_exist_connections": True,
        })

    degraded_no_nodes = has_vpn_url and not use_vps and not use_vpn
    degraded_static_reject = not use_vps and not use_vpn
    degraded_world_reject = degraded_static_reject and str(defaults_cfg.get("world") or "") != "DIRECT"
    degraded_games_reject = degraded_world_reject or (degraded_static_reject and str(defaults_cfg.get("games") or "") != "DIRECT")
    degraded_push_reject = degraded_world_reject or (degraded_static_reject and str(defaults_cfg.get("push") or "") != "DIRECT")
    degraded_ex_reject = degraded_world_reject or (degraded_static_reject and str(defaults_cfg.get("exceptions") or "") != "DIRECT")

    w_fb = "VPN Авто → VPS" if (use_vps and use_vpn) else ("VPS" if use_vps else ("VPN Авто" if use_vpn else ("REJECT" if degraded_world_reject else "DIRECT")))
    gm_fb = ("VPN Игры Авто" if not mobile else "VPN Авто") if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_games_reject else "DIRECT"))
    push_fb = "VPN Авто" if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_push_reject else "DIRECT"))
    tor_opts = (["VPN Торренты Авто", "VPN Торренты"] if has_torrent_pool else []) + ["REJECT", "DIRECT"]
    tor_fb = "VPN Торренты Авто" if has_torrent_pool else ("REJECT" if (use_vpn or use_vps or degraded_static_reject) else "DIRECT")
    ex_fb = "VPN Авто" if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_ex_reject else "DIRECT"))

    w_opts = ["REJECT"] if degraded_world_reject else None
    add_category("🌍 Мир", str(defaults_cfg.get("world") or ""), w_fb, allowed_opts=w_opts)

    resolved_ru_route = ""
    for d in enabled_directions:
        meta = DIRECTION_META[d]
        forbid_d = forbid_by_dir[d]
        dir_opts = [c for c in choices if c != "DIRECT"] if forbid_d else list(choices)
        if not dir_opts:
            dir_opts = ["REJECT"] if (forbid_d or degraded_static_reject) else ["DIRECT"]
        pref_val = ""
        for dk in meta["default_keys"]:
            if defaults_cfg.get(dk):
                pref_val = str(defaults_cfg.get(dk) or "")
                break
        fb = _direction_fallback_default(
            d, use_vps, use_vpn, cc, bool(dir_matched_tags[d]), forbid_d
        )
        if d == "RU":
            resolved_ru_route = "REJECT" if (degraded_static_reject and forbid_d) else _pick_default_choice(dir_opts, normalize_route_tag(pref_val), fb)
        add_category(meta["category_tag"], pref_val, fb, allowed_opts=dir_opts)

    add_category("🎮 Игры", str(defaults_cfg.get("games") or ""), gm_fb, allowed_opts=(["REJECT"] if degraded_games_reject else None))
    add_category("🔔 Push", str(defaults_cfg.get("push") or ""), push_fb, allowed_opts=(["REJECT"] if degraded_push_reject else None))
    add_category("🧲 Торренты", str(defaults_cfg.get("torrents") or ""), tor_fb, allowed_opts=tor_opts)
    add_category("⭐ Исключения", str(defaults_cfg.get("exceptions") or ""), ex_fb, allowed_opts=(["REJECT"] if degraded_ex_reject else None))

    outbounds = category_groups + manual_groups + auto_pool_groups + leaf_outbounds

    # Rule sets: prefer local .srs on desktop when present; remote sets detour via VPS Доступ Авто when hosted on VPS Self-SNI (hairpin-free & SNI-verified)
    dl_detour = "VPN Авто" if use_vpn else ("🌍 Мир" if use_vps else "")
    vps_dl_detour = vps_access_tag if (use_vps and vps_hosts) else ("VPN Авто" if use_vpn else ("VPS" if use_vps else dl_detour))
    rule_sets = []
    added_rs_tags = set()

    def add_rule_set(tag: str, remote_url: str = "") -> bool:
        if degraded_world_reject:
            return False
        if tag in added_rs_tags:
            return True
        if not mobile:
            local_p = _find_local_rule_file(resolved_rules_dir, tag, "srs")
            if local_p is not None:
                rule_sets.append({
                    "tag": tag,
                    "type": "local",
                    "format": "binary",
                    "path": str(local_p),
                })
                added_rs_tags.add(tag)
                return True
        rbase = _resolve_rules_base_url(eff, ctx["raw_sni"], "srs", tag, resolved_rules_dir)
        url = f"{rbase}/{tag}.srs" if rbase else remote_url
        if url:
            rs_obj = {
                "tag": tag,
                "type": "remote",
                "format": "binary",
                "url": url,
            }
            rs_detour = vps_dl_detour if rbase else dl_detour
            if rs_detour:
                rs_obj["http_client"] = {"detour": rs_detour}
            rule_sets.append(rs_obj)
            added_rs_tags.add(tag)
            return True
        return False

    # Pre-process custom user rules so private-IP IP-CIDR rules run above ip_is_private (keeping 172.19.0.0/30 & 127.0.0.0/8 above)
    valid_targets = {o["tag"] for o in outbounds}
    blocked_dir_targets = {
        DIRECTION_META[d]["category_tag"]
        for d in enabled_directions
        if degraded_static_reject and forbid_by_dir.get(d, False)
    }
    sb_custom_direct_domains = []
    sb_custom_direct_suffixes = []
    sb_private_ip_rules = []
    sb_other_custom_rules = []
    for r in (eff.get("rules") or []):
        if not isinstance(r, dict) or r.get("enabled") is False:
            continue
        mt = str(r.get("matchType") or "").strip().upper()
        val = str(r.get("value") or "").strip()
        tgt = normalize_route_tag(str(r.get("target") or "").strip())
        if tgt in ("📞 Звонки", "VPS (Звонки)", "Звонки Авто"):
            tgt = calls_target
        if not val:
            continue
        if tgt == "REJECT" or tgt in blocked_dir_targets or (tgt == "🌍 Мир" and degraded_world_reject):
            rule_action = {"action": "reject"}
        elif tgt in valid_targets:
            rule_action = {"outbound": tgt}
        else:
            continue

        if tgt == "DIRECT":
            if mt == "DOMAIN":
                clean_d = val.lower()
                if clean_d not in sb_custom_direct_domains:
                    sb_custom_direct_domains.append(clean_d)
            elif mt == "DOMAIN-SUFFIX":
                clean_s = val.lstrip(".").lower()
                if clean_s and clean_s not in sb_custom_direct_suffixes:
                    sb_custom_direct_suffixes.append(clean_s)

        if mt == "DOMAIN-SUFFIX":
            sb_other_custom_rules.append({"domain_suffix": [val.lstrip(".")], **rule_action})
        elif mt == "DOMAIN":
            sb_other_custom_rules.append({"domain": [val], **rule_action})
        elif mt == "DOMAIN-KEYWORD":
            sb_other_custom_rules.append({"domain_keyword": [val], **rule_action})
        elif mt == "DOMAIN-REGEX":
            sb_other_custom_rules.append({"domain_regex": [val], **rule_action})
        elif mt in ("IP-CIDR", "IP-CIDR6"):
            norm_cidr = _normalize_ip_cidr(val)
            if not norm_cidr:
                continue
            rule_obj = {"ip_cidr": [norm_cidr], **rule_action}
            net_obj = ipaddress.ip_network(norm_cidr, strict=False)
            if net_obj.is_private or net_obj.is_link_local:
                sb_private_ip_rules.append(rule_obj)
            else:
                sb_other_custom_rules.append(rule_obj)
        elif mt == "PROCESS-NAME" and not mobile:
            sb_other_custom_rules.append({"process_name": [val], **rule_action})

    resolved_games_route = _pick_default_choice(choices, normalize_route_tag(str(defaults_cfg.get("games") or "")), gm_fb)
    game_domains = _collect_game_domains(eff)
    resolved_world_route = _pick_default_choice(choices, normalize_route_tag(str(defaults_cfg.get("world") or "")), w_fb)

    # Route rules: hijack local DNS, reject IPv6 & TUN loopback BEFORE ip_is_private, allow LAN, skip sniffing raw MTProto IPs
    route_rules = [
        {"port": [53], "action": "hijack-dns"},
        {"ip_version": 6, "action": "reject", "method": "default"},
        {"ip_cidr": ["172.19.0.0/30"], "action": "reject", "method": "default"},
        {"ip_cidr": ["127.0.0.0/8"], "outbound": "DIRECT"},
        *(sb_private_ip_rules if not degraded_world_reject else []),
        *([{"ip_is_private": True, "outbound": "DIRECT"}] if lan_bypass else [{"ip_cidr": ["169.254.0.0/16"], "outbound": "DIRECT"}]),
        {"ip_cidr": ["255.255.255.255/32", "224.0.0.0/4"], "outbound": "DIRECT"},
        {"ip_cidr": TG_MTPROTO_CIDRS, "invert": True, "action": "sniff", "timeout": "50ms"},
        {"protocol": "dns", "action": "hijack-dns"},
        *([] if degraded_world_reject else [{"domain": ["retracker.local"], "outbound": "🧲 Торренты"}]),
        {"domain_suffix": LAN_DOMAINS, "outbound": "DIRECT"},
        {"domain": LAN_EXACT_DOMAINS, "outbound": "DIRECT"},
    ]
    if sub_hosts:
        route_rules.append({"domain": sub_hosts, "outbound": "🌍 Мир" if (use_vps or use_vpn) else "DIRECT"})
    if sub_ips:
        route_rules.append({"ip_cidr": sub_ips, "outbound": "🌍 Мир" if (use_vps or use_vpn) else "DIRECT"})
    if (not mobile) and use_vps:
        if ip and re.fullmatch(r"\d+\.\d+\.\d+\.\d+", ip):
            route_rules.append({"ip_cidr": [f"{ip}/32"], "port": [22], "outbound": "DIRECT"})
        if vps_hosts:
            route_rules.append({"domain": vps_hosts, "port": [22], "outbound": "DIRECT"})
    if use_vps and vps_hosts:
        route_rules.append({"domain": vps_hosts, "outbound": vps_access_tag})

    def _coalesce_singbox_rules(rules_list: list) -> list:
        coalescable_keys = ("domain_suffix", "domain", "domain_keyword", "domain_regex", "ip_cidr", "process_name")
        merged_rules = []
        for rule in rules_list:
            if not isinstance(rule, dict):
                merged_rules.append(rule)
                continue
            keys = set(rule.keys())
            match_key = next((k for k in coalescable_keys if k in keys), None)
            target_key = "outbound" if "outbound" in keys else ("action" if "action" in keys else None)
            can_merge = (
                match_key is not None
                and target_key is not None
                and keys == {match_key, target_key}
                and isinstance(rule.get(match_key), list)
            )
            if can_merge and merged_rules:
                prev = merged_rules[-1]
                if (
                    isinstance(prev, dict)
                    and set(prev.keys()) == {match_key, target_key}
                    and prev.get(target_key) == rule.get(target_key)
                    and isinstance(prev.get(match_key), list)
                ):
                    combined_vals = list(dict.fromkeys([*prev[match_key], *rule[match_key]]))
                    prev[match_key] = combined_vals
                    continue
            merged_rules.append(copy.deepcopy(rule))
        return merged_rules

    # Block 1: Custom user rules (highest priority so user overrides win even when world degrades to REJECT)
    route_rules.extend(_coalesce_singbox_rules(sb_other_custom_rules))

    if degraded_world_reject:
        route_rules.append({"action": "reject"})
    else:
        # Block 1a: Multi-layer BitTorrent/P2P routing via controllable «🧲 Торренты» category
        # (protocol + desktop/Android app rules + DHT/tracker domains & regex + P2P ports; never regular VPN/VPS)
        route_rules.append({"protocol": ["bittorrent"], "outbound": "🧲 Торренты"})
        if not mobile:
            route_rules.append({"process_name": list(TORRENT_PROCESS_NAMES), "outbound": "🧲 Торренты"})
            route_rules.append({"process_path_regex": [TORRENT_DESKTOP_PATH_REGEX], "outbound": "🧲 Торренты"})
        elif not ios:
            route_rules.append({"package_name": list(TORRENT_ANDROID_PACKAGES), "outbound": "🧲 Торренты"})
            route_rules.append({"package_name_regex": [TORRENT_ANDROID_PACKAGE_REGEX], "outbound": "🧲 Торренты"})
        route_rules.append({"domain_suffix": list(TORRENT_TRACKER_DOMAINS), "outbound": "🧲 Торренты"})
        route_rules.append({
            "type": "logical",
            "mode": "and",
            "rules": [
                {"domain_regex": [TORRENT_TRACKER_REGEX]},
                {"domain_suffix": list(TORRENT_SAFE_TRACKER_EXCLUSIONS), "invert": True},
            ],
            "outbound": "🧲 Торренты",
        })
        route_rules.append({"port_range": [TORRENT_PORT_RANGE_SB], "outbound": "🧲 Торренты"})
        route_rules.append({"port": list(TORRENT_EXTRA_PORTS), "outbound": "🧲 Торренты"})

        # Block 1b: Captive Portals, NTP, & Carrier VoWiFi / IMS (bypass proxy cleanly)
        route_rules.append({"domain_suffix": LOCAL_SYSTEM_DNS_DOMAINS, "outbound": "DIRECT"})
        route_rules.append({"network": ["udp"], "port": [123, 500, 4500], "outbound": "DIRECT"})

        # Block 2: Push notifications (Apple APNs, Google FCM, OEM Android Push, WebPush + RU Push)
        route_rules.append({"domain_suffix": PUSH_DOMAINS, "outbound": "🔔 Push"})
        route_rules.append({"ip_cidr": PUSH_IP_CIDRS, "outbound": "🔔 Push"})
        route_rules.append({"network": ["tcp"], "port": PUSH_TCP_PORTS, "outbound": "🔔 Push"})
        ru_voip_action = {"action": "reject"} if (degraded_static_reject and forbid_by_dir.get("RU", False)) else {"outbound": "🇷🇺 РФ"}
        if "RU" in enabled_directions:
            route_rules.append({"domain_suffix": RU_PUSH_DOMAINS, **ru_voip_action})
        else:
            route_rules.append({"domain_suffix": RU_PUSH_DOMAINS, "outbound": "🔔 Push"})

        # Block 2a: Universal VoIP / STUN / DTLS / TURN / Messaging signaling (above QUIC reject so UDP/443 TURN works cleanly)
        if "RU" in enabled_directions:
            route_rules.append({"domain_suffix": RU_VOIP_DOMAINS, **ru_voip_action})
        for d_code, d_tlds in (("RU", ["ru", "su", "xn--p1ai"]), ("BY", ["by", "xn--90ais"]), ("AZ", ["az"])):
            if d_code in enabled_directions:
                d_act = {"action": "reject"} if (degraded_static_reject and forbid_by_dir.get(d_code, False)) else {"outbound": DIRECTION_META[d_code]["category_tag"]}
                route_rules.append({
                    "type": "logical",
                    "mode": "and",
                    "rules": [{"domain_suffix": d_tlds}, {"domain_regex": [VOIP_STUN_REGEX]}],
                    **d_act,
                })
        world_streaming_action = {"outbound": "🌍 Мир"}
        calls_action = {"outbound": calls_target}
        if not mobile:
            route_rules.append({"process_name": list(VOIP_DESKTOP_ALL_PROTO_PROCESSES), **calls_action})
            route_rules.append({"process_name": list(VOIP_DESKTOP_PROCESS_NAMES), "network": ["udp"], **calls_action})
        elif not ios:
            route_rules.append({"package_name": list(VOIP_ANDROID_PACKAGES), "network": ["udp"], **calls_action})
        route_rules.append({"domain_suffix": WORLD_VOIP_DOMAINS, **calls_action})
        route_rules.append({"domain_regex": [VOIP_STUN_REGEX], **calls_action})
        route_rules.append({"ip_cidr": NON_META_VOIP_CIDRS, **calls_action})
        # Scope WhatsApp AS32934 CIDRs UDP!=443 so Meta Instagram/Facebook HTTPS/HTTP3 keep 🌍 World IP Lock (TCP/5222 covered below)
        route_rules.append({
            "type": "logical",
            "mode": "and",
            "rules": [{"ip_cidr": WHATSAPP_VOIP_CIDRS}, {"network": ["udp"]}, {"port": [443], "invert": True}],
            **calls_action,
        })
        # WhatsApp Noise (e1..e16 AWS IPs without SNI), Telegram TCP/5222 & STUNS/TURNS TCP/5349 fallback (placed after Push Xiaomi 5222 domains)
        route_rules.append({"network": ["tcp"], "port": VOIP_TCP_PORTS, **calls_action})
        if not mobile:
            route_rules.append({"process_name": list(GAME_DESKTOP_PROCESS_NAMES), "outbound": "🎮 Игры"})
        elif not ios:
            route_rules.append({"package_name": list(GAME_ANDROID_PACKAGES), "outbound": "🎮 Игры"})
        if "RU" in enabled_directions and add_rule_set("geoip-ru", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs"):
            route_rules.append({"network": ["udp"], "port": [3478, 3479, 3480, 3481], "rule_set": ["geoip-ru"], **ru_voip_action})
        route_rules.append({"network": ["udp"], "port": VOIP_UDP_PORTS, **calls_action})
        route_rules.append({"network": ["udp"], "port_range": list(VOIP_UDP_PORT_RANGES_SB), **calls_action})
        route_rules.append({"ip_cidr": ["17.0.0.0/8"], "network": ["udp"], "port": FACETIME_UDP_PORTS, **calls_action})
        # Block 2a2: Games domains & raw-IP battle ports (above stun/dtls & UDP/443 REJECT so match traffic shares lobby IP)
        if game_domains:
            route_rules.append({"domain_suffix": game_domains, "outbound": "🎮 Игры"})
        route_rules.append({"network": ["udp"], "port_range": list(GAME_UDP_PORT_RANGES_SB), "outbound": "🎮 Игры"})
        route_rules.append({"network": ["udp"], "port": list(GAME_UDP_SINGLE_PORTS), "outbound": "🎮 Игры"})
        route_rules.append({"network": ["tcp"], "port_range": list(GAME_TCP_PORT_RANGES_SB), "outbound": "🎮 Игры"})
        route_rules.append({"network": ["tcp"], "port": list(GAME_TCP_SINGLE_PORTS), "outbound": "🎮 Игры"})
        route_rules.append({"protocol": ["stun", "dtls"], **calls_action})

        # Block 2b0: Allow Gemini Live + Meta control/deep-link UDP/443 (all VPS modes) + Google Photos / media HTTP/3 (direct 1-hop VPS only) above QUIC REJECT
        if use_vps and not degraded_static_reject and _world_is_direct_vps(resolved_world_route, ctx["mode"]):
            route_rules.append({"domain_suffix": VPS_QUIC_EXEMPT_DOMAINS, **world_streaming_action})
        elif _world_uses_vps(use_vps, degraded_static_reject, resolved_world_route):
            route_rules.append({"domain_suffix": GEMINI_LIVE_DOMAINS, **world_streaming_action})
        if _world_uses_vps(use_vps, degraded_static_reject, resolved_world_route):
            route_rules.append({
                "network": ["udp"],
                "port": [443],
                "domain_suffix": META_CONTROL_QUIC_DOMAINS,
                **world_streaming_action,
            })

        # Block 2b: Drop browser HTTP/3 QUIC (UDP/443) without blocking non-QUIC WebRTC/STUN/TURN UDP/443
        route_rules.append({"protocol": ["quic"], "network": ["udp"], "port": [443], "action": "reject"})

        # Block 3a0: Cookieless static thumbnails/avatars/media CDNs (1-hop HTTP/2 TCP below QUIC REJECT, above GLOBAL_STREAMING_DOMAINS)
        fast_thumb_target = (
            "DIRECT"
            if resolved_world_route == "DIRECT"
            else ("VPN Авто" if use_vpn else ("VPS" if use_vps else "DIRECT"))
        )
        route_rules.append({"domain_suffix": STATIC_MEDIA_CDN_DOMAINS, "outbound": fast_thumb_target})

        # Block 3a: Global streaming & YouTube CDN (never route googlevideo into regional pools via GeoDNS/GeoIP)
        route_rules.append({"domain_suffix": GLOBAL_STREAMING_DOMAINS, **world_streaming_action})

        # Block 3b: Xiaomi Mi Home (fast 1-hop route instead of 2-hop World chain)
        mi_home_target = "VPN Авто" if use_vpn else ("VPS" if use_vps else "DIRECT")
        route_rules.append({"domain_suffix": MI_HOME_DOMAINS, "outbound": mi_home_target})

        # Block 3c: VK Video / VK Music ad endpoints (empty by default so VK ecosystem is never partially REJECT-blocked)
        if VK_AD_BLOCK_DOMAINS:
            route_rules.append({"domain_suffix": VK_AD_BLOCK_DOMAINS, "action": "reject"})

        # Block 4: Directions (RU, BY, AZ) — emit ALL domain rules first (AZ/BY/RU), then ALL IP rules
        az_action = {"action": "reject"} if (degraded_static_reject and forbid_by_dir["AZ"]) else {"outbound": "🇦🇿 АЗ"}
        ru_action = {"action": "reject"} if (degraded_static_reject and forbid_by_dir["RU"]) else {"outbound": "🇷🇺 РФ"}
        by_action = {"action": "reject"} if (degraded_static_reject and forbid_by_dir["BY"]) else {"outbound": "🇧🇾 РБ"}

        if "AZ" in enabled_directions:
            if add_rule_set("az-blocked"):
                route_rules.append({"rule_set": ["az-blocked"], "outbound": "🌍 Мир"})
            else:
                route_rules.append({"domain_suffix": AZ_BLOCKED_DOMAINS, "outbound": "🌍 Мир"})
            if add_rule_set("az-domains"):
                route_rules.append({"rule_set": ["az-domains"], **az_action})
            else:
                route_rules.append({"domain_suffix": AZ_DOMAINS, **az_action})

        if "BY" in enabled_directions:
            if add_rule_set("by-blocked"):
                route_rules.append({"rule_set": ["by-blocked"], "outbound": "🌍 Мир"})
            else:
                route_rules.append({"domain_suffix": BY_BLOCKED_DOMAINS, "outbound": "🌍 Мир"})
            if add_rule_set("by-domains"):
                route_rules.append({"rule_set": ["by-domains"], **by_action})
            else:
                route_rules.append({"domain_suffix": BY_DOMAINS, **by_action})

        if "RU" in enabled_directions:
            if mobile and not ios:
                route_rules.append({"package_name": list(DZEN_ANDROID_PACKAGES), **ru_action})
            route_rules.append({"domain_suffix": DZEN_DOMAINS, **ru_action})
            if add_rule_set("ru-blocked"):
                route_rules.append({"rule_set": ["ru-blocked"], "outbound": "🌍 Мир"})
            else:
                route_rules.append({"domain_suffix": RU_BLOCKED_DOMAINS, "outbound": "🌍 Мир"})
            route_rules.append({"domain_suffix": RU_DOMAINS, **ru_action})
            if add_rule_set("category-ru", "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ru.srs"):
                route_rules.append({"rule_set": ["category-ru"], **ru_action})

        if "RU" in enabled_directions and add_rule_set(
            "ru-blocked-ip",
            "https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/srs/re-filter.srs",
        ):
            route_rules.append({"rule_set": ["ru-blocked-ip"], "outbound": "🌍 Мир"})
        if "AZ" in enabled_directions and add_rule_set("geoip-az", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-az.srs"):
            route_rules.append({"network": ["tcp"], "rule_set": ["geoip-az"], **az_action})
        if "BY" in enabled_directions and add_rule_set("geoip-by", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-by.srs"):
            route_rules.append({"network": ["tcp"], "rule_set": ["geoip-by"], **by_action})
        if "RU" in enabled_directions and add_rule_set("geoip-ru", "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs"):
            route_rules.append({"network": ["tcp"], "rule_set": ["geoip-ru"], **ru_action})

        # Block 4a2: Ephemeral WebRTC / SFU / P2P ICE UDP ports (LiveKit 50000-60000, Teams 50000-50059,
        # Discord 50000-65535, Chrome/Safari/iOS ephemeral ICE 49152-65535) above game UDP catch-all so an
        # EIM-NAT call socket is never hijacked to DIRECT / Games when probing or opening P2P links.
        route_rules.append({"network": ["udp"], "port_range": ["49152:65535"], **calls_action})

        # Block 4b: Universal raw-IP registered non-443 UDP catch-all (1-49151) -> 🎮 Игры (all known VoIP relays/CIDRs/ports,
        # desktop/Android messenger UDP processes, Torrents, and UDP/443 QUIC REJECT are matched above;
        # any remaining dynamic game battle-server UDP port keeps exact lobby IP affinity on iOS/Android/Mac).
        route_rules.append({"network": ["udp"], "outbound": "🎮 Игры"})

    sb_v4_excl = list(LAN_CIDRS) if lan_bypass else list(LAN_ALWAYS_EXCLUDE_CIDRS)
    if mobile and not ios:
        sb_v4_excl = [c for c in sb_v4_excl if c != "255.255.255.255/32"]

    tun_inbound = {
        "type": "tun",
        "tag": "tun-in",
        "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
        "mtu": 1400 if mobile else 1500,
        "auto_route": True,
        "strict_route": False,
        "stack": ("system" if ios else "gvisor") if mobile else "mixed",
        "udp_timeout": "5m",
        "udp_mapping": "endpoint_independent",
        "udp_filtering": "endpoint_independent",
        "route_exclude_address": sb_v4_excl + list(LAN_IPV6_EXCLUDE_CIDRS),
    }
    if mobile and not ios and "RU" in enabled_directions and resolved_ru_route == "DIRECT":
        tun_inbound["exclude_package"] = list(MAGNIT_ANDROID_PACKAGES)

    inbounds = [tun_inbound]
    if not mobile:
        inbounds.insert(0, {
            "type": "mixed",
            "tag": "mixed-in",
            "listen": "127.0.0.1",
            "listen_port": 7890,
        })

    clash_api = {
        "external_controller": "127.0.0.1:9090",
        "default_mode": "Rule",
        "access_control_allow_origin": ["http://127.0.0.1"],
        "access_control_allow_private_network": False,
    }
    if secret_val:
        clash_api["secret"] = secret_val

    dns_rules = [
        {"domain_suffix": LAN_DOMAINS, "server": "dns-local"},
        {"domain": ["localhost", "host.docker.internal"], "server": "dns-local"},
        {"domain_suffix": ["in-addr.arpa", "ip6.arpa"], "server": "dns-local"},
        {"query_type": ["AAAA", "HTTPS", "SVCB"], "action": "predefined", "rcode": "NOERROR"},
    ]
    real_ip_eval_subrules = []
    if real_ip_exact_hosts:
        real_ip_eval_subrules.append({"domain": real_ip_exact_hosts})
    sb_real_ip_doh_suffixes = list(REAL_IP_DOH_DOMAINS)
    if "RU" in enabled_directions and resolved_ru_route != "DIRECT":
        sb_real_ip_doh_suffixes = list(dict.fromkeys([*sb_real_ip_doh_suffixes, *DZEN_DOMAINS, *MAGNIT_REAL_IP_DOMAINS]))
    if game_domains and resolved_games_route != "DIRECT":
        sb_real_ip_doh_suffixes = list(dict.fromkeys([*sb_real_ip_doh_suffixes, *game_domains]))
    real_ip_eval_subrules.extend([
        {"domain_regex": [VOIP_STUN_REGEX]},
        {"domain_suffix": sb_real_ip_doh_suffixes},
    ])
    if degraded_world_reject:
        if sub_hosts:
            dns_rules.append({"domain": sub_hosts, "server": "dns-local"})
        dns_rules.append({"action": "predefined", "rcode": "REFUSED"})
    else:
        dns_rules.extend([
            {"domain_suffix": LOCAL_SYSTEM_DNS_DOMAINS, "server": "dns-local"},
            *([{"domain": sb_custom_direct_domains, "server": "dns-local"}] if sb_custom_direct_domains else []),
            *([{"domain_suffix": sb_custom_direct_suffixes, "server": "dns-local"}] if sb_custom_direct_suffixes else []),
            *([{"domain_suffix": game_domains, "server": "dns-local"}] if ((not degraded_no_nodes) and game_domains and resolved_games_route == "DIRECT") else []),
            *([{"domain_suffix": list(dict.fromkeys([*DZEN_DOMAINS, *MAGNIT_REAL_IP_DOMAINS])), "server": "dns-local"}] if ((not degraded_no_nodes) and "RU" in enabled_directions and resolved_ru_route == "DIRECT") else []),
        ])
        if has_wl_auto_sb:
            servfail_or_refused_subrules = [
                {"match_response": True, "response_rcode": "SERVFAIL"},
                {"match_response": True, "response_rcode": "REFUSED"},
            ]
            dns_rules.extend([
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": real_ip_eval_subrules,
                    "action": "evaluate",
                    "server": "dns-controld",
                    "timeout": "4s",
                },
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": servfail_or_refused_subrules,
                    "action": "evaluate",
                    "server": "dns-rethink",
                    "timeout": "4s",
                },
                {"match_response": True, "response_rcode": "SERVFAIL", "action": "route", "server": "dns-bs"},
                {"match_response": True, "response_rcode": "REFUSED", "action": "route", "server": "dns-bs"},
                {"match_response": True, "action": "respond"},
                # Network-error fallback for Real-IP / subscription & VPS domains -> Rethink -> БС Auto
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": real_ip_eval_subrules,
                    "action": "evaluate",
                    "server": "dns-rethink",
                    "timeout": "4s",
                },
                {"match_response": True, "response_rcode": "SERVFAIL", "action": "route", "server": "dns-bs"},
                {"match_response": True, "response_rcode": "REFUSED", "action": "route", "server": "dns-bs"},
                {"match_response": True, "action": "respond"},
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": real_ip_eval_subrules,
                    "server": "dns-bs",
                },
                {"query_type": ["A"], "server": "dns-fakeip"},
            ])
        else:
            dns_rules.extend([
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": real_ip_eval_subrules,
                    "action": "evaluate",
                    "server": "dns-controld",
                    "timeout": "4s",
                },
                {"match_response": True, "response_rcode": "SERVFAIL", "action": "route", "server": "dns-rethink"},
                {"match_response": True, "response_rcode": "REFUSED", "action": "route", "server": "dns-rethink"},
                {"match_response": True, "action": "respond"},
                # Network-error fallback for Real-IP / subscription & VPS domains so they NEVER leak into dns-fakeip
                {
                    "type": "logical",
                    "mode": "or",
                    "rules": real_ip_eval_subrules,
                    "server": "dns-rethink",
                },
                {"query_type": ["A"], "server": "dns-fakeip"},
            ])

    final_tag = "🌍 Мир"
    if mobile and tag_map:
        def tr_tag(t: str) -> str:
            return tag_map.get(t, t)

        for ob in outbounds:
            if "tag" in ob:
                ob["tag"] = tr_tag(ob["tag"])
            if "outbounds" in ob and isinstance(ob["outbounds"], list):
                ob["outbounds"] = [tr_tag(x) for x in ob["outbounds"]]
            if "default" in ob:
                ob["default"] = tr_tag(ob["default"])
            if "detour" in ob:
                ob["detour"] = tr_tag(ob["detour"])
        for rs in rule_sets:
            hc = rs.get("http_client")
            if isinstance(hc, dict) and "detour" in hc:
                hc["detour"] = tr_tag(hc["detour"])
        for rr in route_rules:
            if "outbound" in rr:
                rr["outbound"] = tr_tag(rr["outbound"])
        final_tag = tr_tag(final_tag)

    dial_fields = _SB_MOBILE_TCP_DIAL_FIELDS if mobile else _SB_TCP_DIAL_FIELDS
    controld_raw = "VPN Авто" if use_vpn else ("VPS" if use_vps else "")
    rethink_raw = "VPS" if (use_vpn and use_vps) else controld_raw
    controld_detour = (tag_map.get(controld_raw, controld_raw) if (mobile and tag_map) else controld_raw) if controld_raw else ""
    rethink_detour = (tag_map.get(rethink_raw, rethink_raw) if (mobile and tag_map) else rethink_raw) if rethink_raw else ""
    controld_srv = {
        "type": "https",
        "tag": "dns-controld",
        "server": "76.76.2.11",
        "server_port": 443,
        "path": "/p0",
        "tls": {"enabled": True, "server_name": "p0.freedns.controld.com"},
        **dial_fields,
    }
    rethink_srv = {
        "type": "https",
        "tag": "dns-rethink",
        "server": "172.67.70.254",
        "server_port": 443,
        "path": "/dns-query",
        "tls": {"enabled": True, "server_name": "sky.rethinkdns.com"},
        **dial_fields,
    }
    if controld_detour:
        controld_srv["detour"] = controld_detour
    if rethink_detour:
        rethink_srv["detour"] = rethink_detour

    dns_servers_list = [
        {
            "type": "local",
            "tag": "dns-local",
        },
        controld_srv,
        rethink_srv,
    ]
    if has_wl_auto_sb:
        bs_dns_detour = tag_map.get("VPN (БС) Авто", "VPN (БС) Авто") if (mobile and tag_map) else "VPN (БС) Авто"
        dns_servers_list.append({
            "type": "https",
            "tag": "dns-bs",
            "server": "76.76.2.11",
            "server_port": 443,
            "path": "/p0",
            "tls": {"enabled": True, "server_name": "p0.freedns.controld.com"},
            **dial_fields,
            "detour": bs_dns_detour,
        })
    dns_servers_list.append({
        "type": "fakeip",
        "tag": "dns-fakeip",
        "inet4_range": "198.18.0.0/15",
    })

    cache_seed = json.dumps(
        {
            "platform": "ios" if ios else ("android" if mobile else "desktop"),
            "mode": ctx["mode"],
            "token": str(eff.get("remoteSubToken") or state.get("remoteSubToken") or eff.get("id") or state.get("id") or "")[:16],
            "defaults": {g["tag"]: g.get("default") for g in category_groups},
            "real_ip_hash": hashlib.sha256(
                json.dumps(
                    {
                        "custom_dom": sb_custom_direct_domains,
                        "custom_suf": sb_custom_direct_suffixes,
                        "games": game_domains,
                        "dzen": DZEN_DOMAINS if ("RU" in enabled_directions and resolved_ru_route == "DIRECT") else [],
                        "magnit": MAGNIT_REAL_IP_DOMAINS if ("RU" in enabled_directions and resolved_ru_route == "DIRECT") else [],
                        "hosts": real_ip_exact_hosts,
                        "wl_dns": has_wl_auto_sb,
                        "degraded": degraded_world_reject,
                    },
                    sort_keys=True,
                    ensure_ascii=False,
                ).encode("utf-8")
            ).hexdigest()[:16],
        },
        sort_keys=True,
        ensure_ascii=False,
    )
    cache_file_obj = {
        "enabled": True,
        "store_fakeip": False,
        "store_dns": True,
        "cache_id": "sk-" + hashlib.sha256(cache_seed.encode("utf-8")).hexdigest()[:12],
    }
    experimental_obj = {
        "cache_file": cache_file_obj,
    }
    if not mobile:
        experimental_obj["clash_api"] = clash_api

    return {
        "log": {"level": "error", "timestamp": True},
        "experimental": experimental_obj,
        "dns": {
            "reverse_mapping": True,
            "servers": dns_servers_list,
            "rules": dns_rules,
            "final": "dns-controld",
            "strategy": "ipv4_only",
        },
        "inbounds": inbounds,
        **({"endpoints": vpn_endpoints} if vpn_endpoints else {}),
        "outbounds": outbounds,
        "route": {
            "auto_detect_interface": True,
            **({"find_process": True} if not ios else {}),
            "default_domain_resolver": "dns-local",
            "rule_set": rule_sets,
            "rules": route_rules,
            "final": final_tag,
        },
    }


_SB_FLAG_RE = re.compile("[\U0001F1E6-\U0001F1FF]{2}")
_SB_CODE_RE = re.compile(r"\b(?:NL|DE|FI|IT|SE|SK|CH|AT|FR|PL|CZ|GB|UK|RO|BG|KZ|TR|BE|DK|NO|HU|ES|IE|LT|LV|EE|AE|GE|US)\b")
_SB_PROV_RE = re.compile(r"\[([^\]]+)\](?:\s*#\d+)?\s*$")
_SB_TIER1_CORE_RE = re.compile(
    r"(?i)\b(?:DE|NL|CH)\b|"
    r"Герман|Нидерланд|Швейцар|"
    r"Франкфурт|Frankfurt|Берлин|Berlin|Амстердам|Amsterdam|Цюрих|Zurich"
)


def _yq(val: str) -> str:
    return json.dumps(str(val), ensure_ascii=False)


_TIER1_DE_RE = re.compile(r"(?i)\bDE\b|Герман|Germany|Deutschland|🇩🇪|Франкфурт|Frankfurt|Берлин|Berlin")
_TIER1_NL_RE = re.compile(r"(?i)\bNL\b|Нидерланд|Netherlands|🇳🇱|Амстердам|Amsterdam")
_TIER1_CH_RE = re.compile(r"(?i)\bCH\b|Швейцар|Switzerland|🇨🇭|Цюрих|Zurich")
_TIER1_SEC_RE = re.compile(
    r"(?i)\b(?:FI|IT|SK)\b|"
    r"Финлянд|Итали|Словак|"
    r"Оулу|Oulu|Хельсинки|Helsinki|Милан|Milan|Братислав|Bratislava"
)
_TIER1B_RE = re.compile(
    r"(?i)\b(?:AT|FR|PL|CZ|GB|UK|SE|BE|DK|NO|HU|ES|IE)\b|"
    r"Австри|Франц|Польш|Чех|Великобритан|Швец|Бельг|Дани|Норвег|Венгр|Испан|Ирланд|"
    r"Вена|Vienna|Париж|Paris|Варшав|Warsaw|Прага|Prague|Лондон|London|Стокгольм|Stockholm|"
    r"Брюссель|Brussels|Копенгаген|Copenhagen|Осло|Oslo|Будапешт|Budapest|Мадрид|Madrid|Дублин|Dublin"
)
_TIER2_RE = re.compile(
    r"(?i)\b(?:RO|BG|KZ|TR|LT|LV|EE)\b|"
    r"Румын|Болгар|Казахстан|Турц|Алматы|Стамбул|Бухарест|София"
)
_DEPRIORITIZE_TAG_RE = re.compile(r"(?i)\b(?:torrent|extra)\b")


def _tag_provider_key(tag: str) -> str:
    """Extracts `[Provider]` suffix from a node tag."""
    m = _SB_PROV_RE.search(str(tag))
    return m.group(1).strip() if m else ""


def _tag_country_key(tag: str) -> str:
    """Extracts country flag, ISO code, or normalized text prefix for node diversification."""
    base = _strip_provider_suffix(str(tag)).strip()
    m_flag = _SB_FLAG_RE.search(base)
    if m_flag:
        return m_flag.group(0)
    m_code = _SB_CODE_RE.search(base)
    if m_code:
        return m_code.group(0).upper()
    toks = re.findall(r"[A-Za-zА-Яа-я]+", base)
    return toks[0][:6].lower() if toks else base[:6].lower()


def _sort_tags_by_priority(
    candidates: list,
    tag_base: dict,
    deprioritized_tags: set = None,
    dead_tcp_tags: set = None,
) -> list:
    dep_set = deprioritized_tags or set()
    dead_set = dead_tcp_tags or set()

    def _score(t: str) -> tuple:
        base = tag_base.get(t, t)
        dead_k = 1 if t in dead_set else 0
        if _TIER1_DE_RE.search(base):
            tier_k = 0
        elif _TIER1_NL_RE.search(base):
            tier_k = 1
        elif _TIER1_CH_RE.search(base):
            tier_k = 2
        elif _TIER1_SEC_RE.search(base):
            tier_k = 3
        elif _TIER1B_RE.search(base):
            tier_k = 4
        elif _TIER2_RE.search(base):
            tier_k = 5
        else:
            tier_k = 6
        dep_k = 1 if (t in dep_set or _DEPRIORITIZE_TAG_RE.search(base)) else 0
        return (dead_k, tier_k, dep_k)

    return sorted(candidates, key=_score)


def build_mihomo_config(
    state: dict,
    raw_nodes_by_sub=None,
    mobile: bool = False,
    api_secret: str = "",
    rules_dir: pathlib.Path = None,
    cache_path: pathlib.Path = None,
    degraded_no_nodes: bool = False,
    mihomo_rules_rel_prefix: str = "./rules",
    local_rules_only: bool = False,
    ios: bool = False,
    emit_stats: dict = None,
) -> str:
    ctx = _prepare_routing_context(state, raw_nodes=raw_nodes_by_sub, mobile=mobile)
    eff = ctx["state"]
    ip = ctx["ip"]
    vision_port = ctx["vision_port"]
    xhttp_port = ctx["xhttp_port"]
    sni = ctx["sni"]
    use_sni_fallback = ctx["use_sni_fallback"]
    fallback_sni = ctx["fallback_sni"]
    fallback_vision_port = ctx["fallback_vision_port"]
    cc = ctx["cc"]
    uuid_val = ctx["uuid"]
    pub_key = ctx["public_key"]
    short_id = ctx["short_id"]
    fp = ctx["fp"]
    xpath = ctx["xhttp_path"]
    is_tcp = mobile or (str(ctx.get("transport") or "tcp").lower() != "xhttp")
    hy2_pass = ctx["hy2_pass"]
    subs = ctx["subs"]
    sub_hosts = ctx["sub_hosts"]
    sub_ips = ctx["sub_ips"]
    vps_hosts = ctx["vps_hosts"]
    lan_bypass = ctx["lan_bypass"]
    has_hy2 = ctx["has_hy2"]
    use_vps = ctx["use_vps"]
    use_vpn = ctx["use_vpn"]
    auto_fallback = bool(eff.get("autoFallback", True))
    vps_has_2hop_fb = use_vps and use_vpn and auto_fallback
    enabled_directions = ctx["enabled_directions"]
    forbid_by_dir = ctx["forbid_by_dir"]
    defaults_cfg = ctx["defaults"]
    tag_map = ctx["tag_map"]
    resolved_rules_dir = _resolve_rules_dir(rules_dir)
    secret_val = str(api_secret or eff.get("clashApiSecret") or "").strip()

    def tr_tag(t: str) -> str:
        return tag_map.get(t, t) if (mobile and tag_map) else t

    bg_int = 180
    standby_lazy = "true"

    # Determine whether cached/passed subscription nodes are available for universal inline normalization
    probe_nodes = None
    if isinstance(raw_nodes_by_sub, dict):
        multi_sub_dict = len(subs) > 1
        sub_name_by_id = {
            (s.get("id") or "default"): (s.get("name") or s.get("id") or "VPN")
            for s in subs
        }
        collected = []
        used_sub_keys = set()
        for s in subs:
            sk = s.get("id") or "default"
            if sk in raw_nodes_by_sub and isinstance(raw_nodes_by_sub[sk], list):
                used_sub_keys.add(sk)
                sname = sub_name_by_id.get(sk, "")
                for n in raw_nodes_by_sub[sk]:
                    if not isinstance(n, dict):
                        continue
                    nc = dict(n)
                    raw_nm = str(nc.get("name") or "")
                    nm_clean = clean_node_name(raw_nm)
                    if _DEPRIORITIZE_RAW_RE.search(_strip_provider_suffix(nm_clean)):
                        nc["_deprioritized"] = True
                    if multi_sub_dict and sname:
                        cnm = nm_clean
                        if cnm and not cnm.endswith(f"[{sname}]"):
                            nc["name"] = f"{cnm} [{sname}]"
                    collected.append(nc)
        for sk, lst in raw_nodes_by_sub.items():
            if sk not in used_sub_keys and isinstance(lst, list):
                for n in lst:
                    if isinstance(n, dict):
                        collected.append(n)
        probe_nodes = deduplicate_nodes(collected)
    else:
        probe_nodes = ctx["flat_nodes"]

    if probe_nodes is None and cache_path is not None:
        cp = pathlib.Path(cache_path)
        if cp.exists():
            try:
                loaded_c = json.loads(cp.read_text(encoding="utf-8"))
                if isinstance(loaded_c, list):
                    probe_nodes = loaded_c
            except Exception:
                probe_nodes = None

    eff_probe_nodes = None if (probe_nodes is None or len(probe_nodes) == 0) else probe_nodes

    def _probe_name(n) -> str:
        if isinstance(n, dict):
            return _strip_provider_suffix(clean_node_name(str(n.get("name") or "")))
        return _strip_provider_suffix(clean_node_name(str(n or "")))

    def _probe_type(n) -> str:
        return _normalize_proxy_type(n.get("type")) if isinstance(n, dict) else ""

    probe_pairs = [(_probe_name(n), _probe_type(n)) for n in (eff_probe_nodes or [])] if eff_probe_nodes is not None else []
    probe_names = [nm for nm, _ in probe_pairs]
    has_non_torrent_nodes = (eff_probe_nodes is None) or any(
        nm and not EXCLUDE_RE.search(nm) and not TORRENT_NODE_RE.search(nm)
        for nm in probe_names
    )
    excl_non_torrent_pat = (EXCLUDE_PATTERN + "|" + TORRENT_NODE_PATTERN) if has_non_torrent_nodes else EXCLUDE_PATTERN
    excl_world_pat = excl_non_torrent_pat + "|" + RU_PATTERN

    dir_has_nodes = {}
    for d in enabled_directions:
        if not use_vpn:
            dir_has_nodes[d] = False
        elif eff_probe_nodes is None:
            dir_has_nodes[d] = True
        else:
            pat = COUNTRY_NODE_PATTERNS[d]
            dir_has_nodes[d] = any(
                nm
                and not EXCLUDE_RE.search(nm)
                and ((not has_non_torrent_nodes) or (not TORRENT_NODE_RE.search(nm)))
                and pat.search(nm)
                for nm in probe_names
            )

    has_torrent_nodes = any(
        isinstance(n, dict)
        and TORRENT_NODE_RE.search(_strip_provider_suffix(clean_node_name(str(n.get("name") or ""))))
        and not _is_excluded_sub_node(n)
        for n in (probe_nodes or [])
    )
    has_torrent_pool_m = bool(use_vpn and has_torrent_nodes)

    mh_dir_auto_dirs = [d for d in enabled_directions if dir_has_nodes[d]]
    choices = _base_route_choices(
        use_vps,
        use_vpn,
        has_hy2,
        enabled_directions,
        has_games_auto=(use_vpn and not mobile),
        dir_auto_dirs=mh_dir_auto_dirs,
    )

    def fmt_group_opts(pref: str, fb: str, allowed_opts: list = None) -> str:
        opts = list(allowed_opts) if allowed_opts else list(choices)
        if not opts:
            opts = ["DIRECT"]
        first = _pick_default_choice(opts, normalize_route_tag(pref), fb)
        ordered = [first] + [x for x in opts if x != first]
        return "\n".join(f"      - {_yq(tr_tag(x))}" for x in ordered)

    def vless_blk(name: str, dialer: str = "", port_override: int = None, sni_override: str = "", force_tcp: bool = False) -> str:
        eff_tcp = is_tcp or force_tcp
        pnum = port_override if port_override is not None else (vision_port if eff_tcp else xhttp_port)
        eff_sni = sni_override if sni_override else sni
        lines = [
            f"  - name: {_yq(tr_tag(name))}",
            "    type: vless",
            f"    server: {_yq(ip)}",
            f"    port: {pnum}",
            f"    uuid: {_yq(uuid_val)}",
            "    tls: true",
            "    udp: true",
            "    packet-encoding: xudp",
            f"    servername: {_yq(eff_sni)}",
            f"    client-fingerprint: {_yq(fp)}",
            "    reality-opts:",
            f"      public-key: {_yq(pub_key)}",
            f"      short-id: {_yq(short_id)}",
            "      support-x25519mlkem768: true",
        ]
        if eff_tcp:
            lines.extend(["    network: tcp", "    flow: xtls-rprx-vision"])
        else:
            lines.extend([
                "    network: xhttp",
                "    xhttp-opts:",
                f"      path: {_yq(xpath)}",
                f"      host: {_yq(eff_sni)}",
                "      mode: auto",
            ])
        if dialer:
            lines.append(f"    dialer-proxy: {_yq(tr_tag(dialer))}")
        return "\n".join(lines)

    proxies = []
    if use_vps:
        if use_sni_fallback or vps_has_2hop_fb:
            proxies.append(vless_blk("VPS · Основной"))
            if use_sni_fallback:
                proxies.append(vless_blk("VPS (Fallback SNI)", port_override=fallback_vision_port, sni_override=fallback_sni, force_tcp=True))
        else:
            proxies.append(vless_blk("VPS"))
        if has_hy2:
            proxies.append("\n".join([
                f'  - name: {_yq(tr_tag("VPS (Hysteria2)"))}',
                "    type: hysteria2",
                f"    server: {_yq(ip)}",
                "    port: 443",
                f"    password: {_yq(hy2_pass)}",
                f"    sni: {_yq(sni)}",
                "    alpn:",
                "      - h3",
                "    skip-cert-verify: false",
            ]))

    direct_vps_tag_m = "VPS · Основной" if (use_vps and (use_sni_fallback or vps_has_2hop_fb)) else "VPS"
    providers_blk = ""
    provider_names = []
    will_inline_comm = bool(use_vpn and isinstance(probe_nodes, list) and probe_nodes)
    if use_vpn and not will_inline_comm:
        prov_lines = ["proxy-providers:"]
        multi_sub = len(subs) > 1
        for idx, sub in enumerate(subs):
            pname = f"vpn_{idx}"
            provider_names.append(pname)
            prov_lines.extend([
                f"  {pname}:",
                "    type: http",
                f"    url: {_yq(sub['url'])}",
                f"    path: ./providers/{pname}.yaml",
                "    interval: 3600",
                "    health-check:",
                "      enable: true",
                "      url: http://captive.apple.com/hotspot-detect.html",
                f"      interval: {300 if mobile else 180}",
                *(
                    [f"    proxy: {_yq(tr_tag(direct_vps_tag_m))}"]
                    if use_vps
                    else []
                ),
                "    override:",
                "      udp: true",
            ])
            if multi_sub:
                prov_lines.append(f"      additional-suffix: {_yq(' · [' + sub['name'] + ']')}")
            prov_lines.extend([
                "      proxy-name:",
                f"        - pattern: {_yq(MIHOMO_OVERRIDE_EXTRA_PATTERN)}",
                '          target: ""',
                f"        - pattern: {_yq(MIHOMO_OVERRIDE_US_PATTERN)}",
                '          target: "США"',
            ])
        providers_blk = "\n".join(prov_lines) + "\n\n"

    has_whitelist_nodes = bool(eff_probe_nodes) and any(
        nm and WHITELIST_NODE_RE.search(nm) and not RU_RE.search(nm) and not EXCLUDE_RE.search(nm)
        and ((not has_non_torrent_nodes) or (not TORRENT_NODE_RE.search(nm)))
        for nm in probe_names
    )
    has_normal_non_ru = (eff_probe_nodes is None) or any(
        nm and not WHITELIST_NODE_RE.search(nm) and not RU_RE.search(nm) and not EXCLUDE_RE.search(nm)
        and ((not has_non_torrent_nodes) or (not TORRENT_NODE_RE.search(nm)))
        for nm in probe_names
    )
    show_wl_pool = bool(has_whitelist_nodes)
    udp_mh_types = ("hysteria2", "tuic", "wireguard", "mieru_udp")
    if eff_probe_nodes is None:
        has_fast_eu = True
        has_non_eu_reserve = True
        has_tcp_fast_eu = True
        has_tcp_reserve = True
    else:
        eligible_world_pairs = [
            (nm, tp) for nm, tp in probe_pairs
            if nm
            and not EXCLUDE_RE.search(nm)
            and ((not has_non_torrent_nodes) or (not TORRENT_NODE_RE.search(nm)))
            and not RU_RE.search(nm)
            and ((not has_normal_non_ru) or (not WHITELIST_NODE_RE.search(nm)))
        ]
        eligible_world_names = [nm for nm, _ in eligible_world_pairs]
        has_fast_eu = any(FAST_EU_RE.search(nm) for nm in eligible_world_names)
        has_non_eu_reserve = any(not FAST_EU_RE.search(nm) for nm in eligible_world_names)
        has_tcp_fast_eu = any(
            tp not in udp_mh_types and FAST_EU_RE.search(nm) for nm, tp in eligible_world_pairs
        )
        if not has_fast_eu:
            has_tcp_fast_eu = any(tp not in udp_mh_types for _, tp in eligible_world_pairs)
        if has_non_eu_reserve:
            has_tcp_reserve = any(
                tp not in udp_mh_types and not FAST_EU_RE.search(nm) for nm, tp in eligible_world_pairs
            )
        else:
            has_tcp_reserve = any(tp not in udp_mh_types for _, tp in eligible_world_pairs)
    show_reserve_pool = True
    excl_world_normal_pat = (excl_world_pat + "|" + WHITELIST_NODE_PATTERN) if has_normal_non_ru else excl_world_pat

    def _entry_to_mihomo_yaml(entry: dict, pname: str, skip_stats: dict = None) -> tuple:
        raw_ptype = str(entry.get("type") or "").strip().lower()
        ptype = _normalize_proxy_type(raw_ptype)
        if ptype == "shadowtls":
            _stat_inc(skip_stats, "shadowtls_no_inner")
            return "", ""
        if ptype not in ("vless", "trojan", "hysteria2", "tuic", "ss", "vmess", "anytls", "wireguard", "socks5", "http", "mieru"):
            key_p = f"unsupported_{ptype}" if re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,24}", ptype) else "unsupported_protocol"
            _stat_inc(skip_stats, key_p)
            return "", ""
        srv = str(entry.get("server") or "").strip()
        prt = _parse_valid_port(entry.get("port"))
        prt_range = _parse_valid_port_range(entry.get("port-range") or entry.get("port_range")) if ptype == "mieru" else ""
        if (
            not srv
            or srv in ("127.0.0.1", "0.0.0.0", "localhost", "::1")
            or (not prt and not (ptype == "mieru" and prt_range))
        ):
            _stat_inc(skip_stats, "invalid_fields")
            return "", ""

        lines = [
            f"  - name: {_yq(pname)}",
            f"    type: {ptype}",
            f"    server: {_yq(srv)}",
        ]
        if prt:
            lines.append(f"    port: {prt}")
        elif prt_range:
            lines.append(f"    port-range: {_yq(prt_range)}")
        if ptype == "mieru":
            m_user = str(entry.get("username") or "").strip()
            m_pw = str(entry.get("password") or "").strip()
            if not m_user or not m_pw:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            m_tr = "UDP" if str(entry.get("transport") or "TCP").strip().upper() == "UDP" else "TCP"
            m_mx = str(entry.get("multiplexing") or "MULTIPLEXING_LOW").strip().upper()
            if m_mx not in _MIERU_MULTIPLEX_VALUES:
                m_mx = "MULTIPLEXING_LOW"
            lines.extend([
                f"    transport: {m_tr}",
                f"    username: {_yq(m_user)}",
                f"    password: {_yq(m_pw)}",
                f"    multiplexing: {m_mx}",
                "    udp: true",
            ])
            m_hs = str(entry.get("handshake-mode") or entry.get("handshake_mode") or "").strip().upper()
            if m_hs in ("HANDSHAKE_STANDARD", "HANDSHAKE_NO_WAIT"):
                lines.append(f"    handshake-mode: {m_hs}")
            return "\n".join(lines), ("mieru_udp" if m_tr == "UDP" else "mieru")

        if ptype == "anytls":
            pw = str(entry.get("password") or "").strip()
            if not pw:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            sni_v = str(entry.get("servername") or entry.get("sni") or srv).strip()
            fp_v = _whitelist_fp(entry.get("client-fingerprint"), default="chrome")
            lines.extend([
                f"    password: {_yq(pw)}",
                f"    sni: {_yq(sni_v)}",
                f"    client-fingerprint: {_yq(fp_v)}",
                "    udp: true",
            ])
            if isinstance(entry.get("alpn"), list):
                alpn_vals = [str(a).strip() for a in entry["alpn"] if str(a).strip()]
                if alpn_vals:
                    lines.append("    alpn:")
                    lines.extend(f"      - {_yq(a)}" for a in alpn_vals)
            if _is_truthy_flag(entry.get("skip-cert-verify")):
                lines.append("    skip-cert-verify: true")
            for ik in ("idle-session-check-interval", "idle-session-timeout", "min-idle-session"):
                if str(entry.get(ik) or "").strip().isdigit():
                    lines.append(f"    {ik}: {int(str(entry[ik]).strip())}")
            return "\n".join(lines), "anytls"

        if ptype == "wireguard":
            priv_k = str(entry.get("private-key") or "").strip()
            pub_k = str(entry.get("public-key") or "").strip()
            ip4, ip6, _ = _split_wg_addresses(
                entry.get("address") or ([x for x in (entry.get("ip"), entry.get("ipv6")) if x])
            )
            if not ip4 and entry.get("ip"):
                ip4, _, _ = _split_wg_addresses(entry.get("ip"))
            if not ip6 and entry.get("ipv6"):
                _, ip6, _ = _split_wg_addresses(entry.get("ipv6"))
            if not priv_k or not pub_k or (not ip4 and not ip6):
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            if ip4:
                lines.append(f"    ip: {_yq(ip4)}")
            if ip6:
                lines.append(f"    ipv6: {_yq(ip6)}")
            lines.extend([
                f"    private-key: {_yq(priv_k)}",
                f"    public-key: {_yq(pub_k)}",
                "    udp: true",
            ])
            psk_v = str(entry.get("pre-shared-key") or "").strip()
            if psk_v:
                lines.append(f"    pre-shared-key: {_yq(psk_v)}")
            res_v = _parse_wg_reserved(entry.get("reserved"))
            if res_v:
                lines.append(f"    reserved: [{', '.join(str(x) for x in res_v)}]")
            mtu_s = str(entry.get("mtu") or "").strip()
            if mtu_s.isdigit() and 576 <= int(mtu_s) <= 9000:
                lines.append(f"    mtu: {int(mtu_s)}")
            awg_opts = _extract_amnezia_wg_opts(entry.get("amnezia-wg-option"))
            if awg_opts:
                lines.append("    amnezia-wg-option:")
                for k in _AWG_INT_KEYS:
                    if k in awg_opts:
                        lines.append(f"      {k}: {awg_opts[k]}")
            return "\n".join(lines), "wireguard"

        if ptype in ("socks5", "http"):
            if entry.get("username"):
                lines.append(f"    username: {_yq(str(entry['username']))}")
            if entry.get("password"):
                lines.append(f"    password: {_yq(str(entry['password']))}")
            tls_on = _is_truthy_flag(entry.get("tls")) or raw_ptype == "https"
            if tls_on:
                sni_v = str(entry.get("servername") or entry.get("sni") or srv).strip()
                lines.extend(["    tls: true", f"    sni: {_yq(sni_v)}"])
            if _is_truthy_flag(entry.get("skip-cert-verify")):
                lines.append("    skip-cert-verify: true")
            if ptype == "socks5":
                lines.append("    udp: true")
            return "\n".join(lines), ptype

        if ptype == "ss":
            cipher = str(entry.get("cipher") or entry.get("method") or "").strip()
            pw = str(entry.get("password") or "").strip()
            if not cipher or not pw:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            st_opts = _extract_shadowtls_opts(entry)
            if st_opts is not None:
                st_ver = int(st_opts.get("version") or 3)
                st_pw = str(st_opts.get("password") or "").strip()
                st_host = str(st_opts.get("host") or srv).strip()
                if not st_host or (st_ver >= 2 and not st_pw):
                    _stat_inc(skip_stats, "invalid_fields")
                    return "", ""
            lines.extend([
                f"    cipher: {_yq(cipher)}",
                f"    password: {_yq(pw)}",
                "    udp: true",
            ])
            if st_opts is not None:
                lines.extend([
                    "    plugin: shadow-tls",
                    "    plugin-opts:",
                    f"      host: {_yq(st_host)}",
                    f"      version: {st_ver}",
                ])
                if st_pw:
                    lines.append(f"      password: {_yq(st_pw)}")
                if st_opts.get("skip-cert-verify"):
                    lines.append("      skip-cert-verify: true")
                if isinstance(st_opts.get("alpn"), list) and st_opts["alpn"]:
                    lines.append("      alpn:")
                    lines.extend(f"        - {_yq(a)}" for a in st_opts["alpn"])
                fp_v = str(st_opts.get("client-fingerprint") or entry.get("client-fingerprint") or "").strip()
                if fp_v:
                    lines.append(f"    client-fingerprint: {_yq(_whitelist_fp(fp_v, default='chrome'))}")
            return "\n".join(lines), "ss"

        if ptype == "hysteria2":
            pw = str(entry.get("password") or "").strip()
            if not pw:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            sni_v = str(entry.get("sni") or entry.get("servername") or srv).strip()
            lines.extend([
                f"    password: {_yq(pw)}",
                f"    sni: {_yq(sni_v)}",
                "    alpn:",
                "      - h3",
            ])
            if _is_truthy_flag(entry.get("skip-cert-verify")):
                lines.append("    skip-cert-verify: true")
            obfs_raw = entry.get("obfs")
            obfs_type = str(obfs_raw.get("type") if isinstance(obfs_raw, dict) else (obfs_raw or "")).strip().lower()
            obfs_pw = str(entry.get("obfs-password") or (obfs_raw.get("password") if isinstance(obfs_raw, dict) else "") or "").strip()
            if obfs_type == "salamander" and obfs_pw:
                lines.extend(["    obfs: salamander", f"    obfs-password: {_yq(obfs_pw)}"])
            return "\n".join(lines), "hysteria2"

        if ptype == "tuic":
            uid = str(entry.get("uuid") or "").strip()
            pw = str(entry.get("password") or "").strip()
            if not uid or not pw:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            sni_v = str(entry.get("sni") or entry.get("servername") or srv).strip()
            cc_v = str(entry.get("congestion-controller") or entry.get("congestion-control") or "bbr").strip().lower() or "bbr"
            udp_v = str(entry.get("udp-relay-mode") or "native").strip().lower() or "native"
            lines.extend([
                f"    uuid: {_yq(uid)}",
                f"    password: {_yq(pw)}",
                f"    sni: {_yq(sni_v)}",
                f"    congestion-controller: {_yq(cc_v)}",
                f"    udp-relay-mode: {_yq(udp_v)}",
            ])
            if isinstance(entry.get("alpn"), list):
                alpn_vals = [str(a).strip() for a in entry["alpn"] if str(a).strip()]
                if alpn_vals:
                    lines.append("    alpn:")
                    lines.extend(f"      - {_yq(a)}" for a in alpn_vals)
            if _is_truthy_flag(entry.get("skip-cert-verify")):
                lines.append("    skip-cert-verify: true")
            return "\n".join(lines), "tuic"

        net = str(entry.get("network") or "tcp").strip().lower()
        if net == "splithttp":
            net = "xhttp"
        wopts = entry.get("ws-opts") if isinstance(entry.get("ws-opts"), dict) else {}
        is_hu = (net == "httpupgrade") or (net == "ws" and _is_truthy_flag(wopts.get("v2ray-http-upgrade")))
        allowed_mh_nets = ("tcp", "ws", "grpc", "http", "httpupgrade", "xhttp") if ptype == "vless" else ("tcp", "ws", "grpc", "http", "httpupgrade")
        if net not in allowed_mh_nets:
            _stat_inc(skip_stats, "unsupported_transport")
            return "", ""

        if ptype == "vmess":
            uid = str(entry.get("uuid") or "").strip()
            if not uid:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            try:
                aid = int(entry.get("alterId") or 0)
            except Exception:
                aid = 0
            cipher_v = str(entry.get("cipher") or "auto").strip() or "auto"
            lines.extend([
                f"    uuid: {_yq(uid)}",
                f"    alterId: {aid}",
                f"    cipher: {_yq(cipher_v)}",
                "    udp: true",
            ])
            if _is_truthy_flag(entry.get("tls")):
                sni_v = str(entry.get("servername") or entry.get("sni") or srv).strip()
                lines.extend(["    tls: true", f"    servername: {_yq(sni_v)}"])
                fp_v = _whitelist_fp(entry.get("client-fingerprint"), default="chrome")
                lines.append(f"    client-fingerprint: {_yq(fp_v)}")
                if _is_truthy_flag(entry.get("skip-cert-verify")):
                    lines.append("    skip-cert-verify: true")
                if net in ("ws", "httpupgrade"):
                    lines.extend(["    alpn:", "      - http/1.1"])
                elif isinstance(entry.get("alpn"), list):
                    alpn_vals = [str(a).strip() for a in entry["alpn"] if str(a).strip()]
                    if alpn_vals:
                        lines.append("    alpn:")
                        lines.extend(f"      - {_yq(a)}" for a in alpn_vals)
            mh_net = "ws" if net in ("ws", "httpupgrade") else net
            lines.append(f"    network: {mh_net}")
        else:
            ropts_ok, ropts_pair = _validate_reality_opts(entry)
            if ptype == "vless" and not ropts_ok:
                _stat_inc(skip_stats, "invalid_fields")
                return "", ""
            if ptype == "vless":
                uid = str(entry.get("uuid") or "").strip()
                if not uid:
                    _stat_inc(skip_stats, "invalid_fields")
                    return "", ""
                lines.append(f"    uuid: {_yq(uid)}")
                lines.append("    udp: true")
                lines.append("    packet-encoding: xudp")
                tls_on = _is_truthy_flag(entry.get("tls")) or ropts_pair is not None
                if tls_on:
                    lines.append("    tls: true")
                    sni_v = str(entry.get("servername") or entry.get("sni") or srv).strip()
                    lines.append(f"    servername: {_yq(sni_v)}")
                    fp_v = _whitelist_fp(entry.get("client-fingerprint"), default="chrome")
                    lines.append(f"    client-fingerprint: {_yq(fp_v)}")
            else:
                pw = str(entry.get("password") or "").strip()
                if not pw:
                    _stat_inc(skip_stats, "invalid_fields")
                    return "", ""
                lines.append(f"    password: {_yq(pw)}")
                lines.append("    udp: true")
                sni_v = str(entry.get("sni") or entry.get("servername") or srv).strip()
                lines.append(f"    sni: {_yq(sni_v)}")
                fp_raw = str(entry.get("client-fingerprint") or "").strip()
                if fp_raw:
                    lines.append(f"    client-fingerprint: {_yq(_whitelist_fp(fp_raw, default='chrome'))}")
            if ptype == "vless" and ropts_pair is not None:
                pk_v, sid_v = ropts_pair
                lines.extend([
                    "    reality-opts:",
                    f"      public-key: {_yq(pk_v)}",
                    f"      short-id: {_yq(sid_v)}",
                ])
            else:
                has_tls_alpn = True if ptype != "vless" else tls_on
                if _is_truthy_flag(entry.get("skip-cert-verify")):
                    lines.append("    skip-cert-verify: true")
                if has_tls_alpn and net in ("ws", "httpupgrade"):
                    lines.extend(["    alpn:", "      - http/1.1"])
                elif has_tls_alpn and isinstance(entry.get("alpn"), list):
                    alpn_vals = [str(a).strip() for a in entry["alpn"] if str(a).strip()]
                    if alpn_vals:
                        lines.append("    alpn:")
                        lines.extend(f"      - {_yq(a)}" for a in alpn_vals)
            mh_net = "ws" if net in ("ws", "httpupgrade") else net
            lines.append(f"    network: {mh_net}")
            flow_v = _normalize_vless_flow(entry.get("flow"))
            if ptype == "vless" and net == "tcp" and flow_v:
                lines.append(f"    flow: {_yq(flow_v)}")

        if net in ("ws", "httpupgrade"):
            wpath = _unwrap_scalar_or_first(wopts.get("path")) or _extract_transport_path_or_service(entry) or "/"
            lines.extend(["    ws-opts:", f"      path: {_yq(wpath)}"])
            if is_hu:
                lines.append("      v2ray-http-upgrade: true")
            raw_whdrs = wopts.get("headers") if isinstance(wopts.get("headers"), dict) else {}
            if not raw_whdrs and isinstance(entry.get("http-opts"), dict):
                raw_whdrs = entry["http-opts"].get("headers") if isinstance(entry["http-opts"].get("headers"), dict) else {}
            whdrs = {}
            for hk, hv in raw_whdrs.items():
                hks = str(hk or "").strip()
                hvs = _unwrap_scalar_or_first(hv)
                if hks and hvs:
                    whdrs["Host" if hks.lower() == "host" else hks] = hvs
            whost = _extract_transport_host(entry)
            if whost and "Host" not in whdrs:
                whdrs["Host"] = whost
            if whdrs:
                lines.append("      headers:")
                for hk, hv in whdrs.items():
                    lines.append(f"        {_yq(hk)}: {_yq(hv)}")
        elif net == "grpc":
            gopts = entry.get("grpc-opts") if isinstance(entry.get("grpc-opts"), dict) else {}
            sname = str(gopts.get("grpc-service-name") or "").strip()
            if sname:
                lines.extend(["    grpc-opts:", f"      grpc-service-name: {_yq(sname)}"])
        elif net == "http":
            hopts = entry.get("http-opts") if isinstance(entry.get("http-opts"), dict) else {}
            h_path = _unwrap_scalar_or_first(hopts.get("path")) or "/"
            lines.extend(["    http-opts:", "      path:", f"        - {_yq(h_path)}"])
            raw_hosts = hopts.get("host")
            h_list = [str(x).strip() for x in raw_hosts if str(x or "").strip()] if isinstance(raw_hosts, list) else ([str(raw_hosts).strip()] if str(raw_hosts or "").strip() else [])
            if not h_list:
                ext_h = _extract_transport_host(entry)
                if ext_h:
                    h_list = [ext_h]
            if h_list:
                lines.extend(["      headers:", "        Host:"])
                lines.extend(f"          - {_yq(hv)}" for hv in h_list)
        elif net == "xhttp":
            xopts = entry.get("xhttp-opts") if isinstance(entry.get("xhttp-opts"), dict) else {}
            xpath_v = _unwrap_scalar_or_first(xopts.get("path")) or _extract_transport_path_or_service(entry) or "/"
            lines.extend(["    xhttp-opts:", f"      path: {_yq(xpath_v)}"])
            xmode_v = str(xopts.get("mode") or "").strip()
            if xmode_v:
                lines.append(f"      mode: {_yq(xmode_v)}")
            xhost_v = _unwrap_scalar_or_first(xopts.get("host")) or _extract_transport_host(entry)
            if xhost_v:
                lines.append(f"      host: {_yq(xhost_v)}")
            xpad_v = str(xopts.get("x-padding-bytes") or xopts.get("xPaddingBytes") or "").strip()
            if xpad_v:
                lines.append(f"      x-padding-bytes: {_yq(xpad_v)}")
            if _is_truthy_flag(xopts.get("no-grpc-header") or xopts.get("noGRPCHeader")):
                lines.append("      no-grpc-header: true")
        return "\n".join(lines), ptype

    reserved_mh_tags = [
        "DIRECT", "REJECT", "PROXY",
        "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)",
        "VPN Авто → VPS", "VPN → VPS (Основной)", "VPN → VPS #1", "VPN → VPS #2", "VPN → VPS #3",
        "VPN → VPS (Авто)", "VPN → VPS (Резерв)", "VPN → VPS (БС)",
        "VPN (БС) Авто → VPS", "VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3",
        "VPN Ручной → VPS",
        "VPN Авто", "VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто",
        "VPN Торренты", "VPN Торренты Авто", "VPN Авто (VPS)", "VPN Ручной", "VPN Игры", "VPN Игры Авто",
        "VPN РФ", "VPN РФ Авто", "VPN РБ", "VPN РБ Авто", "VPN АЗ", "VPN АЗ Авто",
        "Звонки Авто", "VPS Доступ Авто", "🌍 Мир", "🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения",
    ] + list(LEGACY_ROUTE_TAG_MAP.keys()) + list(tag_map.values())
    used_mh_names = set(reserved_mh_tags) | {tr_tag(t) for t in reserved_mh_tags}

    inline_comm_tags = []
    comm_yml_by_tag = {}
    inline_tag_type = {}
    inline_tag_net = {}
    inline_tag_has_frag = set()
    inline_tag_is_reality = set()
    inline_server_is_ip = {}
    inline_tag_server = {}
    inline_dep_tags = set()
    inline_dead_tags = set()
    supp_wl_names = []
    if use_vpn and isinstance(probe_nodes, list):
        for pn in probe_nodes:
            if not isinstance(pn, dict) or _is_excluded_sub_node(pn):
                continue
            cand_nm = clean_node_name(str(pn.get("name") or ""))
            cand_base = _strip_provider_suffix(cand_nm)
            if not cand_nm or not cand_base or EXCLUDE_RE.search(cand_base):
                continue
            if mobile:
                cand_nm = re.sub(r"\s*,\s*", " · ", cand_nm)
            uniq_nm = cand_nm
            n_idx = 2
            while uniq_nm in used_mh_names:
                uniq_nm = f"{cand_nm} #{n_idx}"
                n_idx += 1
            yml_blk, norm_ptype = _entry_to_mihomo_yaml(pn, uniq_nm, skip_stats=emit_stats)
            if yml_blk:
                used_mh_names.add(uniq_nm)
                comm_yml_by_tag[uniq_nm] = yml_blk
                inline_comm_tags.append(uniq_nm)
                inline_tag_type[uniq_nm] = norm_ptype
                pn_net = str(pn.get("network") or "tcp").strip().lower()
                if pn_net == "splithttp":
                    pn_net = "xhttp"
                inline_tag_net[uniq_nm] = pn_net
                if _is_truthy_flag(pn.get("tls-fragment")):
                    inline_tag_has_frag.add(uniq_nm)
                if isinstance(pn.get("reality-opts"), dict) and str(pn["reality-opts"].get("public-key") or "").strip():
                    inline_tag_is_reality.add(uniq_nm)
                inline_server_is_ip[uniq_nm] = bool(re.fullmatch(r"\d+\.\d+\.\d+\.\d+", str(pn.get("server") or "").strip()))
                inline_tag_server[uniq_nm] = str(pn.get("server") or "").strip().lower()
                if bool(pn.get("_deprioritized")) or _DEPRIORITIZE_RAW_RE.search(_strip_provider_suffix(clean_node_name(str(pn.get("name") or "")))):
                    inline_dep_tags.add(uniq_nm)
                if pn.get("_dead_tcp"):
                    inline_dead_tags.add(uniq_nm)
                if pn.get("_supplementary_wl"):
                    supp_wl_names.append(uniq_nm)

    all_probe_excluded = bool(use_vpn and isinstance(probe_nodes, list) and probe_nodes and not inline_comm_tags)
    degraded_static_reject = bool(degraded_no_nodes) or (not use_vps and not use_vpn) or (
        use_vpn and not use_vps and isinstance(probe_nodes, list) and not inline_comm_tags
    )
    if degraded_static_reject:
        use_vpn = False
        use_inline_comm = False
        providers_blk = ""
        provider_names = []
        has_whitelist_nodes = False
        show_wl_pool = False
        has_torrent_nodes = False
        has_torrent_pool_m = False
        mh_dir_auto_dirs = []
        choices = ["REJECT", "DIRECT"]
    elif all_probe_excluded:
        use_vpn = False
        use_inline_comm = False
        providers_blk = ""
        provider_names = []
        has_whitelist_nodes = False
        show_wl_pool = False
        has_torrent_nodes = False
        has_torrent_pool_m = False
        mh_dir_auto_dirs = []
    else:
        use_inline_comm = bool(use_vpn and inline_comm_tags)
        if use_inline_comm:
            providers_blk = ""
            provider_names = []
        elif isinstance(probe_nodes, list) and len(probe_nodes) == 0:
            has_torrent_nodes = False
            has_torrent_pool_m = False

    inline_tag_base = {t: _strip_provider_suffix(t) for t in inline_comm_tags}
    _mh_plan = (
        _classify_routing_pools(
            inline_comm_tags,
            inline_tag_base,
            inline_tag_type,
            enabled_directions,
            dead_tags=inline_dead_tags,
            dep_tags=inline_dep_tags,
            udp_types=udp_mh_types,
            sort_dir_dead=True,
        )
        if use_inline_comm
        else None
    )
    mh_torrent_tags = _mh_plan["torrent"] if _mh_plan else []
    mh_non_torrent_tags = _mh_plan["non_torrent"] if _mh_plan else []
    mh_non_ru_tags = _mh_plan["non_ru"] if _mh_plan else []
    mh_wl_world_tags = (
        sorted(
            _sort_tags_by_priority(
                _mh_plan["whitelist"],
                inline_tag_base,
                inline_dep_tags,
                inline_dead_tags,
            ),
            key=lambda t: (
                1 if t in inline_dead_tags else 0,
                0 if (inline_tag_net.get(t) == "xhttp" and t in inline_tag_is_reality) else (1 if t not in inline_tag_has_frag else 2),
                1 if t in inline_dep_tags else 0,
            ),
        )
        if _mh_plan
        else []
    )
    mh_normal_world_tags = _mh_plan["normal_world"] if _mh_plan else []
    mh_tcp_normal_world_tags = _mh_plan["tcp_normal_world"] if _mh_plan else []
    def _rr_cap_by_provider(tags: list, limit: int) -> list:
        alive = [t for t in tags if t not in inline_dead_tags]
        dead = [t for t in tags if t in inline_dead_tags]
        if limit <= 0 or len(tags) <= limit:
            return alive + dead

        def _rr_pick(pool: list, cap: int) -> list:
            if cap <= 0 or not pool:
                return []
            buckets = {}
            order = []
            for t in pool:
                m = re.search(r"\[([^\]]+)\](?:\s*#\d+)?\s*$", t)
                key = m.group(1) if m else ""
                if key not in buckets:
                    buckets[key] = []
                    order.append(key)
                buckets[key].append(t)
            res = []
            while len(res) < cap:
                progressed = False
                for key in order:
                    if buckets[key]:
                        res.append(buckets[key].pop(0))
                        progressed = True
                        if len(res) >= cap:
                            break
                if not progressed:
                    break
            return res

        out = _rr_pick(alive, limit)
        if len(out) < limit and dead:
            out.extend(_rr_pick(dead, limit - len(out)))
        return out

    def _pick_diverse_ios_fast(tags: list, limit: int = 4) -> list:
        """Selects up to `limit` fast EU nodes balancing providers and distinct countries."""
        if limit <= 0 or len(tags) <= limit:
            return [t for t in tags if t not in inline_dead_tags] + [t for t in tags if t in inline_dead_tags]
        alive = [t for t in tags if t not in inline_dead_tags]
        dead = [t for t in tags if t in inline_dead_tags]
        picked, picked_set = [], set()
        used_countries, used_prov_countries = set(), set()

        def _fill_diverse(pool: list):
            by_prov, order = {}, []
            for t in pool:
                pk = _tag_provider_key(t)
                if pk not in by_prov:
                    order.append(pk)
                    by_prov[pk] = []
                by_prov[pk].append(t)
            for req_global_country, req_prov_country in ((True, True), (False, True), (False, False)):
                progressed = True
                while len(picked) < limit and progressed:
                    progressed = False
                    for pk in order:
                        if len(picked) >= limit:
                            break
                        for cand in by_prov[pk]:
                            if cand in picked_set:
                                continue
                            ck = _tag_country_key(cand)
                            if req_global_country and ck in used_countries:
                                continue
                            if req_prov_country and (pk, ck) in used_prov_countries:
                                continue
                            picked.append(cand)
                            picked_set.add(cand)
                            used_countries.add(ck)
                            used_prov_countries.add((pk, ck))
                            progressed = True
                            break

        _fill_diverse(alive)
        if len(picked) < limit and dead:
            _fill_diverse(dead)
        return picked[:limit]

    mh_fast_eu_raw = (
        [t for t in mh_tcp_normal_world_tags if FAST_EU_RE.search(inline_tag_base[t])] or mh_tcp_normal_world_tags
    ) if use_inline_comm else []
    mh_fast_eu_tags = _sort_tags_by_priority(mh_fast_eu_raw, inline_tag_base, inline_dep_tags, inline_dead_tags) if use_inline_comm else []
    if ios and use_inline_comm:
        mh_fast_eu_sorted = list(mh_fast_eu_tags)
        mh_fast_eu_tags = _pick_diverse_ios_fast(mh_fast_eu_tags, 4)
        if mh_fast_eu_tags and not inline_server_is_ip.get(mh_fast_eu_tags[0], False):
            ip_idx = next((idx for idx, t in enumerate(mh_fast_eu_tags) if inline_server_is_ip.get(t, False) and t not in inline_dead_tags), -1)
            if ip_idx < 0:
                extra_ip = next((t for t in mh_fast_eu_sorted if t not in set(mh_fast_eu_tags) and inline_server_is_ip.get(t, False) and t not in inline_dead_tags), None)
                if extra_ip is not None:
                    mh_fast_eu_tags = [extra_ip] + mh_fast_eu_tags[:-1]
            elif ip_idx > 0:
                mh_fast_eu_tags = [mh_fast_eu_tags[ip_idx]] + mh_fast_eu_tags[:ip_idx] + mh_fast_eu_tags[ip_idx + 1:]
    mh_fast_eu_set = set(mh_fast_eu_tags)
    mh_non_eu_reserve_raw = [t for t in mh_tcp_normal_world_tags if t not in mh_fast_eu_set] if use_inline_comm else []
    mh_near_reserve_raw = [t for t in mh_non_eu_reserve_raw if NEAR_RESERVE_RE.search(inline_tag_base[t])]
    mh_reserve_tags = _sort_tags_by_priority(
        mh_near_reserve_raw if len(mh_near_reserve_raw) >= 3 else mh_non_eu_reserve_raw,
        inline_tag_base, inline_dep_tags, inline_dead_tags,
    ) if use_inline_comm else []
    mh_dir_tags = _mh_plan["dirs"] if _mh_plan else {}
    mh_games_eu_raw = _mh_plan["games_eu"] if _mh_plan else []
    mh_games_eu_tags = _sort_tags_by_priority(mh_games_eu_raw, inline_tag_base, inline_dep_tags, inline_dead_tags) if use_inline_comm else []

    if ios and use_inline_comm:
        mh_reserve_tags = _rr_cap_by_provider(mh_reserve_tags, 1)
        mh_wl_world_tags = sorted(
            _rr_cap_by_provider(mh_wl_world_tags, 5),
            key=lambda t: (
                1 if t in inline_dead_tags else 0,
                0 if (inline_tag_net.get(t) == "xhttp" and t in inline_tag_is_reality) else (1 if t not in inline_tag_has_frag else 2),
                1 if t in inline_dep_tags else 0,
            ),
        )
        for d in enabled_directions:
            mh_dir_tags[d] = _rr_cap_by_provider(mh_dir_tags[d], 2)
        mh_torrent_tags = _rr_cap_by_provider(mh_torrent_tags, 2)
        ios_dir_one = [t for d in enabled_directions for t in mh_dir_tags[d][:1]]
        ios_dir_two = [t for d in enabled_directions for t in mh_dir_tags[d][1:2]]
        ios_keep_list = list(dict.fromkeys([
            *mh_fast_eu_tags[:4],
            *mh_reserve_tags[:1],
            *mh_wl_world_tags[:5],
            *ios_dir_one,
            *mh_torrent_tags[:1],
            *ios_dir_two,
            *mh_torrent_tags[:2],
            *mh_fast_eu_tags,
            *mh_wl_world_tags,
            *mh_reserve_tags,
            *[t for d in enabled_directions for t in mh_dir_tags[d]],
            *inline_comm_tags,
        ]))[:14]
        ios_keep_set = set(ios_keep_list)
        inline_comm_tags = [t for t in inline_comm_tags if t in ios_keep_set]
        mh_fast_eu_tags = [t for t in mh_fast_eu_tags if t in ios_keep_set]
        mh_reserve_tags = [t for t in mh_reserve_tags if t in ios_keep_set]
        mh_wl_world_tags = [t for t in mh_wl_world_tags if t in ios_keep_set]
        for d in enabled_directions:
            mh_dir_tags[d] = [t for t in mh_dir_tags[d] if t in ios_keep_set]
        mh_torrent_tags = [t for t in mh_torrent_tags if t in ios_keep_set]
        mh_non_torrent_tags = [t for t in mh_non_torrent_tags if t in ios_keep_set]
        mh_non_ru_tags = [t for t in mh_non_ru_tags if t in ios_keep_set]
        mh_normal_world_tags = [t for t in mh_normal_world_tags if t in ios_keep_set]
        mh_tcp_normal_world_tags = [t for t in mh_tcp_normal_world_tags if t in ios_keep_set]
        mh_games_eu_tags = [t for t in mh_games_eu_tags if t in ios_keep_set]
    elif mobile and use_inline_comm:
        mh_reserve_tags = _rr_cap_by_provider(mh_reserve_tags, 8)

    if use_inline_comm:
        for t in inline_comm_tags:
            proxies.append(comm_yml_by_tag[t])
        has_torrent_nodes = bool(mh_torrent_tags)
        has_torrent_pool_m = bool(mh_torrent_tags)
        dir_has_nodes = {d: bool(mh_dir_tags.get(d)) for d in enabled_directions}
        show_wl_pool = bool(mh_wl_world_tags)
        show_reserve_pool = bool(mh_reserve_tags)
        mh_dir_auto_dirs = [d for d in enabled_directions if dir_has_nodes[d]]

    def _pick_diverse_mh_chain_hops(candidates: list, dead_set: set, limit: int = 3) -> list:
        if not candidates or limit <= 0:
            return []
        alive_pool = [t for t in candidates if t not in dead_set]
        pool = alive_pool or list(candidates)
        if not pool:
            return []

        prov_order = []
        by_prov = {}
        for t in pool:
            pk = _tag_provider_key(t)
            if pk not in by_prov:
                prov_order.append(pk)
                by_prov[pk] = []
            by_prov[pk].append(t)

        picked = []
        picked_set = set()
        used_provs = set()
        used_countries = set()
        used_servers = set()

        def _try_add(cand: str, require_new_prov: bool, require_new_country: bool, require_new_srv: bool) -> bool:
            if cand in picked_set:
                return False
            pk = _tag_provider_key(cand)
            ck = _tag_country_key(cand)
            sk = inline_tag_server.get(cand, "")
            if require_new_prov and pk and pk in used_provs:
                return False
            if require_new_country and ck and ck in used_countries:
                return False
            if require_new_srv and sk and sk in used_servers:
                return False
            picked.append(cand)
            picked_set.add(cand)
            if pk:
                used_provs.add(pk)
            if ck:
                used_countries.add(ck)
            if sk:
                used_servers.add(sk)
            return True

        # Pass 1: distinct provider + distinct country + distinct server (round-robin across providers)
        progressed = True
        while len(picked) < limit and progressed:
            progressed = False
            for pk in prov_order:
                if len(picked) >= limit:
                    break
                for cand in by_prov[pk]:
                    if _try_add(cand, True, True, True):
                        progressed = True
                        break
        # Pass 2: distinct country + distinct server (any provider)
        if len(picked) < limit:
            for cand in pool:
                if len(picked) >= limit:
                    break
                _try_add(cand, False, True, True)
        # Pass 3: distinct server, then any remaining alive / fallback candidates
        for req_srv in (True, False):
            if len(picked) >= limit:
                break
            for cand in pool + list(candidates):
                if len(picked) >= limit:
                    break
                _try_add(cand, False, False, req_srv)
        return picked[:limit]

    def _pick_diverse_wl_chain_hops(candidates: list, dead_set: set, limit: int = 3) -> list:
        if not candidates or limit <= 0:
            return []
        alive_pool = [t for t in candidates if t not in dead_set]
        pool = alive_pool or list(candidates)
        if not pool:
            return []

        picked = []
        picked_set = set()
        used_nets = set()
        used_provs = set()
        used_servers = set()

        def _try_add(cand: str, req_net: bool, req_prov: bool, req_srv: bool) -> bool:
            if cand in picked_set:
                return False
            nt = inline_tag_net.get(cand, "")
            pk = _tag_provider_key(cand)
            sk = inline_tag_server.get(cand, "")
            if req_net and nt and nt in used_nets:
                return False
            if req_prov and pk and pk in used_provs:
                return False
            if req_srv and sk and sk in used_servers:
                return False
            picked.append(cand)
            picked_set.add(cand)
            if nt:
                used_nets.add(nt)
            if pk:
                used_provs.add(pk)
            if sk:
                used_servers.add(sk)
            return True

        _try_add(pool[0], False, False, False)
        for cand in pool:
            if len(picked) >= limit:
                break
            _try_add(cand, True, True, True)
        for cand in pool:
            if len(picked) >= limit:
                break
            _try_add(cand, True, False, True)
        for req_prov, req_srv in ((True, True), (False, True), (False, False)):
            for cand in pool + list(candidates):
                if len(picked) >= limit:
                    break
                _try_add(cand, False, req_prov, req_srv)
        return picked[:limit]

    has_wl_chain_mh = bool((not degraded_static_reject) and use_vps and use_vpn and show_wl_pool)
    has_wl_auto_mh = bool((not degraded_static_reject) and use_vpn and show_wl_pool)
    use_mh_multi_chain = bool((not degraded_static_reject) and use_vps and use_vpn and use_inline_comm and mh_fast_eu_tags)
    use_mh_wl_multi_chain = bool(
        has_wl_chain_mh and use_inline_comm and (not ios) and len(mh_wl_world_tags) >= 2
    )
    mh_chain_members = []
    mh_wl_chain_members = []
    if not degraded_static_reject:
        if use_vps and use_vpn:
            emitted_wl_dialer_leaf = False
            if use_mh_multi_chain:
                mh_chain_hops = _pick_diverse_mh_chain_hops(mh_fast_eu_tags, inline_dead_tags, limit=3)
                if not mobile:
                    proxies.append(vless_blk("VPN → VPS (Основной)", "VPN Авто (VPS)"))
                    mh_chain_members.append("VPN → VPS (Основной)")
                for ci, hop_tag in enumerate(mh_chain_hops, 1):
                    c_tag = f"VPN → VPS #{ci}"
                    proxies.append(vless_blk(c_tag, hop_tag))
                    mh_chain_members.append(c_tag)
                if mobile:
                    proxies.append(vless_blk("VPN → VPS (Авто)", "VPN Авто"))
                    mh_chain_members.append("VPN → VPS (Авто)")
            else:
                proxies.append(vless_blk("VPN Авто → VPS", "VPN Авто" if mobile else "VPN Авто (VPS)"))
            if has_wl_chain_mh:
                if use_mh_wl_multi_chain:
                    mh_wl_hops = _pick_diverse_wl_chain_hops(mh_wl_world_tags, inline_dead_tags, limit=3)
                    for ci, hop_tag in enumerate(mh_wl_hops, 1):
                        c_tag = f"VPN → VPS (БС) #{ci}"
                        proxies.append(vless_blk(c_tag, hop_tag))
                        mh_wl_chain_members.append(c_tag)
                    if not emitted_wl_dialer_leaf:
                        proxies.append(vless_blk("VPN → VPS (БС)", "VPN (БС) Авто"))
                        emitted_wl_dialer_leaf = True
                    mh_wl_chain_members.append("VPN → VPS (БС)")
                else:
                    proxies.append(vless_blk("VPN (БС) Авто → VPS", "VPN (БС) Авто"))
            proxies.append(vless_blk("VPN Ручной → VPS", "VPN Ручной"))
        choices = _base_route_choices(
            use_vps,
            use_vpn,
            has_hy2,
            enabled_directions,
            has_games_auto=(use_vpn and not mobile),
            dir_auto_dirs=mh_dir_auto_dirs,
            has_wl_chain=bool(has_wl_chain_mh and has_normal_non_ru),
            has_wl_auto=bool(has_wl_auto_mh and has_normal_non_ru),
        )

    proxies_blk = ("proxies:\n" + "\n".join(proxies) + "\n\n") if proxies else ""
    supp_wl_world_names = [sn for sn in supp_wl_names if not RU_RE.search(_strip_provider_suffix(sn))]

    use_list_yaml = "[" + ", ".join(provider_names) + "]"

    # Category proxy-groups
    degraded_world_reject_early = degraded_static_reject and str(defaults_cfg.get("world") or "") != "DIRECT"
    degraded_games_reject_early = degraded_world_reject_early or (
        degraded_static_reject and str(defaults_cfg.get("games") or "") != "DIRECT"
    )
    degraded_push_reject_early = degraded_world_reject_early or (
        degraded_static_reject and str(defaults_cfg.get("push") or "") != "DIRECT"
    )
    degraded_ex_reject_early = degraded_world_reject_early or (
        degraded_static_reject and str(defaults_cfg.get("exceptions") or "") != "DIRECT"
    )
    w_fb = "VPN Авто → VPS" if (use_vps and use_vpn) else ("VPS" if use_vps else ("VPN Авто" if use_vpn else ("REJECT" if degraded_world_reject_early else "DIRECT")))
    resolved_world_route = "REJECT" if degraded_world_reject_early else _pick_default_choice(choices, normalize_route_tag(str(defaults_cfg.get("world") or "")), w_fb)
    gm_fb = ("VPN Игры Авто" if not mobile else "VPN Авто") if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_games_reject_early else "DIRECT"))
    resolved_games_route = "REJECT" if degraded_games_reject_early else _pick_default_choice(choices, normalize_route_tag(str(defaults_cfg.get("games") or "")), gm_fb)
    push_fb = "VPN Авто" if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_push_reject_early else "DIRECT"))
    ex_fb = "VPN Авто" if use_vpn else ("VPS" if use_vps else ("REJECT" if degraded_ex_reject_early else "DIRECT"))

    group_blocks = [
        f"  - name: {_yq(tr_tag('🌍 Мир'))}\n    type: select\n    proxies:\n"
        + fmt_group_opts(
            str(defaults_cfg.get("world") or ""),
            w_fb,
            allowed_opts=(["REJECT"] if degraded_world_reject_early else None),
        )
    ]

    resolved_ru_route_mh = ""
    any_dir_uses_vps = False
    for d in enabled_directions:
        meta = DIRECTION_META[d]
        forbid_d = forbid_by_dir[d]
        dir_opts = [c for c in choices if c != "DIRECT"] if forbid_d else list(choices)
        if not dir_opts:
            dir_opts = ["REJECT"] if (forbid_d or degraded_static_reject) else ["DIRECT"]
        pref_val = ""
        for dk in meta["default_keys"]:
            if defaults_cfg.get(dk):
                pref_val = str(defaults_cfg.get(dk) or "")
                break
        fb = "REJECT" if (degraded_static_reject and (forbid_d or str(defaults_cfg.get("world") or "") != "DIRECT")) else _direction_fallback_default(d, use_vps, use_vpn, cc, dir_has_nodes[d], forbid_d)
        resolved_dir_mh = "REJECT" if (degraded_static_reject and forbid_d) else _pick_default_choice(dir_opts, normalize_route_tag(pref_val), fb)
        if d == "RU":
            resolved_ru_route_mh = resolved_dir_mh
        if resolved_dir_mh == "VPS":
            any_dir_uses_vps = True
        group_blocks.append(
            f"  - name: {_yq(tr_tag(meta['category_tag']))}\n    type: select\n    proxies:\n"
            + fmt_group_opts(pref_val, fb, allowed_opts=dir_opts)
        )

    group_blocks.append(
        f"  - name: {_yq(tr_tag('🎮 Игры'))}\n    type: select\n    proxies:\n"
        + fmt_group_opts(
            str(defaults_cfg.get("games") or ""),
            gm_fb,
            allowed_opts=(["REJECT"] if degraded_games_reject_early else None),
        )
    )
    tor_opts_m = (["VPN Торренты Авто", "VPN Торренты"] if has_torrent_pool_m else []) + ["REJECT", "DIRECT"]
    tor_fb_m = "VPN Торренты Авто" if has_torrent_pool_m else ("REJECT" if (use_vpn or use_vps or degraded_static_reject) else "DIRECT")
    group_blocks.append(
        f"  - name: {_yq(tr_tag('🔔 Push'))}\n    type: select\n    proxies:\n"
        + fmt_group_opts(
            str(defaults_cfg.get("push") or ""),
            push_fb,
            allowed_opts=(["REJECT"] if degraded_push_reject_early else None),
        )
    )
    group_blocks.append(
        f"  - name: {_yq(tr_tag('🧲 Торренты'))}\n    type: select\n    proxies:\n"
        + fmt_group_opts(str(defaults_cfg.get("torrents") or ""), tor_fb_m, allowed_opts=tor_opts_m)
    )
    group_blocks.append(
        f"  - name: {_yq(tr_tag('⭐ Исключения'))}\n    type: select\n    proxies:\n"
        + fmt_group_opts(
            str(defaults_cfg.get("exceptions") or ""),
            ex_fb,
            allowed_opts=(["REJECT"] if degraded_ex_reject_early else None),
        )
    )

    vps_calls_tags_m = [direct_vps_tag_m] + (["VPS (Fallback SNI)"] if use_sni_fallback else [])
    if use_vpn and use_vps:
        # TCP-first 1-hop failover for calls & messaging signaling (Fast EU -> direct 1-hop VPS -> VPN Авто / БС; avoid UDP Hysteria2 stalling TCP PushKit/Noise)
        calls_1hop = ["VPN Быстрый Авто"] + vps_calls_tags_m + ["VPN Авто"]
    elif use_vpn:
        calls_1hop = ["VPN Авто"]
    elif use_vps:
        calls_1hop = vps_calls_tags_m + (["VPS (Hysteria2)"] if has_hy2 else [])
    else:
        calls_1hop = []
    calls_1hop = list(dict.fromkeys(calls_1hop))

    if len(calls_1hop) >= 2:
        group_blocks.append("\n".join([
            f"  - name: {_yq(tr_tag('Звонки Авто'))}",
            "    type: fallback",
            "    hidden: true",
            "    url: http://captive.apple.com/hotspot-detect.html",
            *([] if mobile else ["    expected-status: 200"]),
            "    interval: 25",
            "    timeout: 4000",
            "    max-failed-times: 2",
            "    lazy: false",
            "    proxies:",
            *[f"      - {_yq(tr_tag(px))}" for px in calls_1hop],
        ]))
        calls_target = "Звонки Авто"
    elif len(calls_1hop) == 1:
        calls_target = calls_1hop[0]
    else:
        calls_target = "DIRECT"

    if use_mh_multi_chain and mh_chain_members:
        chain_lazy = (
            "false"
            if ((not ios) or ("AZ" in enabled_directions) or resolved_world_route in ("VPN Авто → VPS", "VPS"))
            else "true"
        )
        group_blocks.append("\n".join([
            f"  - name: {_yq(tr_tag('VPN Авто → VPS'))}",
            "    type: url-test",
            "    hidden: true",
            "    url: http://captive.apple.com/hotspot-detect.html",
            *([] if mobile else ["    expected-status: 200"]),
            "    interval: 30",
            "    timeout: 3000",
            "    max-failed-times: 1",
            "    tolerance: 100",
            f"    lazy: {chain_lazy}",
            "    proxies:",
            *[f"      - {_yq(tr_tag(px))}" for px in mh_chain_members],
        ]))

    if use_mh_wl_multi_chain and mh_wl_chain_members:
        group_blocks.append("\n".join([
            f"  - name: {_yq(tr_tag('VPN (БС) Авто → VPS'))}",
            "    type: url-test",
            "    hidden: true",
            "    url: http://captive.apple.com/hotspot-detect.html",
            *([] if mobile else ["    expected-status: 200"]),
            f"    interval: {45 if mobile else 30}",
            "    timeout: 4000",
            "    max-failed-times: 1",
            "    tolerance: 150",
            f"    lazy: {'true' if mobile else 'false'}",
            "    proxies:",
            *[f"      - {_yq(tr_tag(px))}" for px in mh_wl_chain_members],
        ]))

    eff_vps_2hop_fb = vps_has_2hop_fb and use_vpn
    if use_vps and (use_sni_fallback or vps_has_2hop_fb):
        vps_fb_proxies = ["VPS · Основной"]
        if use_sni_fallback:
            vps_fb_proxies.append("VPS (Fallback SNI)")
        if eff_vps_2hop_fb:
            vps_fb_proxies.append("VPN Авто → VPS")
            if has_wl_chain_mh and has_normal_non_ru:
                vps_fb_proxies.append("VPN (БС) Авто → VPS")
        vps_lazy = "false" if ((not ios) or resolved_world_route == "VPS" or any_dir_uses_vps) else "true"
        group_blocks.append("\n".join([
            f"  - name: {_yq(tr_tag('VPS'))}",
            "    type: fallback",
            "    hidden: true",
            "    url: http://captive.apple.com/hotspot-detect.html",
            *([] if mobile else ["    expected-status: 200"]),
            "    interval: 25",
            "    timeout: 3000",
            "    max-failed-times: 1",
            f"    lazy: {vps_lazy}",
            "    proxies:",
            *[f"      - {_yq(tr_tag(px))}" for px in vps_fb_proxies],
        ]))

    emitted_vps_access_mh = False
    if use_vpn:
        mh_auto_proxies = [f"      - {_yq(tr_tag('VPN Быстрый Авто'))}"]
        if show_reserve_pool:
            mh_auto_proxies.append(f"      - {_yq(tr_tag('VPN Резерв Авто'))}")
        if show_wl_pool:
            mh_auto_proxies.append(f"      - {_yq(tr_tag('VPN (БС) Авто'))}")
        group_blocks.append("\n".join([
            f"  - name: {_yq(tr_tag('VPN Авто'))}",
            "    type: fallback",
            "    hidden: true",
            "    url: http://captive.apple.com/hotspot-detect.html",
            *([] if mobile else ["    expected-status: 200"]),
            "    interval: 25",
            "    timeout: 3000",
            "    max-failed-times: 2",
            "    lazy: false",
            "    proxies:",
            *mh_auto_proxies,
        ]))
        if use_inline_comm:
            group_blocks.append("\n".join([
                f"  - name: {_yq(tr_tag('VPN Быстрый Авто'))}",
                "    type: url-test",
                "    hidden: true",
                "    proxies:",
                *[f"      - {_yq(t)}" for t in mh_fast_eu_tags],
                "      - REJECT",
                "    url: http://captive.apple.com/hotspot-detect.html",
                *([] if mobile else ["    expected-status: 200"]),
                f"    interval: {60 if mobile else 30}",
                "    timeout: 3000",
                f"    max-failed-times: {1 if mobile else 2}",
                "    tolerance: 100",
                "    lazy: false",
            ]))
            if show_reserve_pool:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Резерв Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in mh_reserve_tags],
                    "      - REJECT",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {bg_int if mobile else 90}",
                    "    timeout: 3000",
                    "    max-failed-times: 1",
                    "    tolerance: 60",
                    f"    lazy: {standby_lazy if mobile else 'false'}",
                ]))
            if show_wl_pool:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN (БС) Авто'))}",
                    "    type: fallback",
                    "    hidden: true",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in mh_wl_world_tags],
                    "      - REJECT",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {45 if mobile else 30}",
                    "    timeout: 3000",
                    "    max-failed-times: 1",
                    f"    lazy: {'true' if mobile else 'false'}",
                ]))
            if mh_torrent_tags:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Торренты'))}",
                    "    type: select",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in mh_torrent_tags],
                ]))
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Торренты Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in mh_torrent_tags],
                    "      - REJECT",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {bg_int}",
                    "    timeout: 3000",
                    "    tolerance: 100",
                    f"    lazy: {standby_lazy}",
                ]))
            if use_vps and not mobile:
                dialer_normal_tcp = _sort_tags_by_priority(
                    [t for t in mh_tcp_normal_world_tags if t not in set(mh_wl_world_tags)],
                    inline_tag_base,
                    inline_dep_tags,
                    inline_dead_tags,
                )
                mh_wl_tcp_tags = [t for t in mh_wl_world_tags if inline_tag_type.get(t) not in udp_mh_types]
                dialer_list = list(dict.fromkeys([tr_tag("VPN Авто"), *dialer_normal_tcp, *mh_wl_tcp_tags]))
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Авто (VPS)'))}",
                    "    type: select",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in dialer_list],
                ]))
            if use_vps and vps_hosts:
                vps_acc_hops = [t for t in mh_fast_eu_tags if t not in ("REJECT", "DIRECT")][:4 if mobile else 6]
                vps_acc_list = list(dict.fromkeys([
                    tr_tag("VPN Авто"),
                    *vps_acc_hops,
                    *([tr_tag("VPN Резерв Авто")] if show_reserve_pool else []),
                    *([tr_tag("VPN (БС) Авто")] if show_wl_pool else []),
                ]))
                if len(vps_acc_list) >= 2:
                    vps_acc_lines = [
                        f"  - name: {_yq(tr_tag('VPS Доступ Авто'))}",
                        "    type: fallback",
                        "    hidden: true",
                        "    proxies:",
                        *[f"      - {_yq(t)}" for t in vps_acc_list],
                        f"    url: {_yq(f'https://{vps_hosts[0]}/')}",
                        *([] if mobile else ["    expected-status: 200-399"]),
                        f"    interval: {180 if mobile else 60}",
                        "    timeout: 3500",
                        "    max-failed-times: 1",
                        f"    lazy: {'true' if mobile else 'false'}",
                    ]
                    group_blocks.append("\n".join(vps_acc_lines))
                    emitted_vps_access_mh = True
            ordered_manual = _sort_tags_by_priority(
                [t for t in mh_non_torrent_tags if not WHITELIST_NODE_RE.search(inline_tag_base[t]) and not RU_RE.search(inline_tag_base[t])],
                inline_tag_base,
                inline_dep_tags,
                inline_dead_tags,
            )
            manual_list = list(dict.fromkeys([*ordered_manual, *mh_non_torrent_tags]))
            group_blocks.append("\n".join([
                f"  - name: {_yq(tr_tag('VPN Ручной'))}",
                "    type: select",
                "    proxies:",
                *[f"      - {_yq(t)}" for t in manual_list],
            ]))
            games_first = [t for t in mh_non_torrent_tags if "🎮" in t or "gaming" in inline_tag_base[t].lower()]
            games_list = list(dict.fromkeys([*games_first, *manual_list]))
            group_blocks.append("\n".join([
                f"  - name: {_yq(tr_tag('VPN Игры'))}",
                "    type: select",
                "    proxies:",
                *[f"      - {_yq(t)}" for t in games_list],
            ]))
            if not mobile:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Игры Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in mh_games_eu_tags],
                    "      - REJECT",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {bg_int}",
                    "    timeout: 3000",
                    "    tolerance: 60",
                    f"    lazy: {standby_lazy}",
                ]))
            for d in enabled_directions:
                meta = DIRECTION_META[d]
                forbid_d = forbid_by_dir[d]
                dir_sel_list = list(dict.fromkeys([*mh_dir_tags[d], *manual_list]))
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag(meta['vpn_tag']))}",
                    "    type: select",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in dir_sel_list],
                ]))
                if dir_has_nodes[d]:
                    dir_auto_lines = [
                        f"  - name: {_yq(tr_tag(meta['vpn_auto_tag']))}",
                        "    type: url-test",
                        "    hidden: true",
                        "    proxies:",
                        *[f"      - {_yq(t)}" for t in mh_dir_tags[d]],
                    ]
                    if forbid_d:
                        dir_auto_lines.append("      - REJECT")
                    dir_auto_lines.extend([
                        f"    url: {meta['hc_url']}",
                        *([] if mobile else [f"    expected-status: {'200-399' if d == 'RU' else '200'}"]),
                        f"    interval: {bg_int}",
                        "    timeout: 3000",
                        "    tolerance: 50",
                        f"    lazy: {standby_lazy}",
                    ])
                    group_blocks.append("\n".join(dir_auto_lines))
        else:
            fast_group_lines = [
                f"  - name: {_yq(tr_tag('VPN Быстрый Авто'))}",
                "    type: url-test",
                "    hidden: true",
                f"    use: {use_list_yaml}",
                "    proxies:",
                "      - REJECT",
            ]
            if has_fast_eu:
                fast_group_lines.append(f"    filter: {_yq(FAST_EU_PATTERN)}")
            if has_tcp_fast_eu:
                fast_group_lines.append('    exclude-type: "hysteria2|tuic"')
            fast_group_lines.extend([
                f"    exclude-filter: {_yq(excl_world_normal_pat)}",
                "    url: http://captive.apple.com/hotspot-detect.html",
                f"    interval: {60 if mobile else 30}",
                "    timeout: 3000",
                f"    max-failed-times: {1 if mobile else 2}",
                "    tolerance: 100",
                "    lazy: false",
            ])
            group_blocks.append("\n".join(fast_group_lines))
            if show_reserve_pool:
                res_excl_pat = (excl_world_normal_pat + "|" + FAST_EU_PATTERN) if has_non_eu_reserve else excl_world_normal_pat
                res_group_lines = [
                    f"  - name: {_yq(tr_tag('VPN Резерв Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    f"    use: {use_list_yaml}",
                    "    proxies:",
                    "      - REJECT",
                ]
                if has_tcp_reserve:
                    res_group_lines.append('    exclude-type: "hysteria2|tuic"')
                res_group_lines.extend([
                    f"    exclude-filter: {_yq(res_excl_pat)}",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    f"    interval: {bg_int if mobile else 90}",
                    "    timeout: 3000",
                    "    tolerance: 60",
                    f"    lazy: {standby_lazy if mobile else 'false'}",
                ])
                group_blocks.append("\n".join(res_group_lines))
            if show_wl_pool:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN (БС) Авто'))}",
                    "    type: fallback",
                    "    hidden: true",
                    f"    use: {use_list_yaml}",
                    "    proxies:",
                    *[f"      - {_yq(sn)}" for sn in supp_wl_world_names],
                    "      - REJECT",
                    f"    filter: {_yq(WHITELIST_NODE_PATTERN)}",
                    f"    exclude-filter: {_yq(excl_world_pat)}",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {45 if mobile else 30}",
                    "    timeout: 3000",
                    "    max-failed-times: 1",
                    f"    lazy: {'true' if mobile else 'false'}",
                ]))
            if has_torrent_nodes:
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Торренты'))}",
                    "    type: select",
                    f"    use: {use_list_yaml}",
                    f"    filter: {_yq(TORRENT_NODE_PATTERN)}",
                    f"    exclude-filter: {_yq(EXCLUDE_PATTERN)}",
                ]))
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag('VPN Торренты Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    f"    use: {use_list_yaml}",
                    "    proxies:",
                    "      - REJECT",
                    f"    filter: {_yq(TORRENT_NODE_PATTERN)}",
                    f"    exclude-filter: {_yq(EXCLUDE_PATTERN)}",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    f"    interval: {bg_int}",
                    "    timeout: 3000",
                    "    tolerance: 100",
                    f"    lazy: {standby_lazy}",
                ]))
            if use_vps and not mobile:
                vps_dialer_lines = [
                    f"  - name: {_yq(tr_tag('VPN Авто (VPS)'))}",
                    "    type: select",
                    "    proxies:",
                    f"      - {_yq(tr_tag('VPN Авто'))}",
                    *[f"      - {_yq(sn)}" for sn in supp_wl_world_names],
                    f"    use: {use_list_yaml}",
                ]
                if has_tcp_fast_eu or has_tcp_reserve:
                    vps_dialer_lines.append('    exclude-type: "hysteria2|tuic"')
                vps_dialer_lines.append(f"    exclude-filter: {_yq(excl_world_pat)}")
                group_blocks.append("\n".join(vps_dialer_lines))
            if use_vps and vps_hosts:
                vps_acc_proxies = list(dict.fromkeys([
                    tr_tag("VPN Авто"),
                    *([tr_tag("VPN Резерв Авто")] if show_reserve_pool else []),
                    *([tr_tag("VPN (БС) Авто")] if show_wl_pool else []),
                ]))
                vps_acc_lines = [
                    f"  - name: {_yq(tr_tag('VPS Доступ Авто'))}",
                    "    type: fallback",
                    "    hidden: true",
                    "    proxies:",
                    *[f"      - {_yq(t)}" for t in vps_acc_proxies],
                    f"    use: {use_list_yaml}",
                ]
                if has_tcp_fast_eu or has_tcp_reserve:
                    vps_acc_lines.append('    exclude-type: "hysteria2|tuic"')
                vps_acc_lines.extend([
                    f"    exclude-filter: {_yq(excl_world_normal_pat)}",
                    f"    url: {_yq(f'https://{vps_hosts[0]}/')}",
                    *([] if mobile else ["    expected-status: 200-399"]),
                    f"    interval: {180 if mobile else 60}",
                    "    timeout: 3500",
                    "    max-failed-times: 1",
                    f"    lazy: {'true' if mobile else 'false'}",
                ])
                group_blocks.append("\n".join(vps_acc_lines))
                emitted_vps_access_mh = True
            manual_lines = [
                f"  - name: {_yq(tr_tag('VPN Ручной'))}",
                "    type: select",
            ]
            if supp_wl_names:
                manual_lines.append("    proxies:")
                manual_lines.extend(f"      - {_yq(sn)}" for sn in supp_wl_names)
            manual_lines.extend([
                f"    use: {use_list_yaml}",
                f"    exclude-filter: {_yq(excl_non_torrent_pat)}",
            ])
            group_blocks.append("\n".join(manual_lines))
            group_blocks.append("\n".join([
                f"  - name: {_yq(tr_tag('VPN Игры'))}",
                "    type: select",
                f"    use: {use_list_yaml}",
                f"    exclude-filter: {_yq(excl_non_torrent_pat)}",
            ]))
            if not mobile:
                games_auto_lines = [
                    f"  - name: {_yq(tr_tag('VPN Игры Авто'))}",
                    "    type: url-test",
                    "    hidden: true",
                    f"    use: {use_list_yaml}",
                    "    proxies:",
                    "      - REJECT",
                ]
                if has_fast_eu:
                    games_auto_lines.append(f"    filter: {_yq(FAST_EU_PATTERN)}")
                games_auto_lines.extend([
                    f"    exclude-filter: {_yq(excl_world_normal_pat)}",
                    "    url: http://captive.apple.com/hotspot-detect.html",
                    *([] if mobile else ["    expected-status: 200"]),
                    f"    interval: {bg_int}",
                    "    timeout: 3000",
                    "    tolerance: 60",
                    f"    lazy: {standby_lazy}",
                ])
                group_blocks.append("\n".join(games_auto_lines))
            for d in enabled_directions:
                meta = DIRECTION_META[d]
                group_blocks.append("\n".join([
                    f"  - name: {_yq(tr_tag(meta['vpn_tag']))}",
                    "    type: select",
                    f"    use: {use_list_yaml}",
                    f"    exclude-filter: {_yq(excl_non_torrent_pat)}",
                ]))
                if dir_has_nodes[d]:
                    dir_auto_lines = [
                        f"  - name: {_yq(tr_tag(meta['vpn_auto_tag']))}",
                        "    type: url-test",
                        "    hidden: true",
                        f"    use: {use_list_yaml}",
                        "    proxies:",
                        "      - REJECT",
                    ]
                    dir_auto_lines.extend([
                        f"    filter: {_yq(COUNTRY_NODE_PATTERN_STRINGS[d])}",
                        f"    exclude-filter: {_yq(excl_non_torrent_pat)}",
                        f"    url: {meta['hc_url']}",
                        f"    interval: {bg_int}",
                        "    timeout: 3000",
                        "    tolerance: 50",
                        f"    lazy: {standby_lazy}",
                    ])
                    group_blocks.append("\n".join(dir_auto_lines))

    vps_access_mh_tag = tr_tag("VPS Доступ Авто") if emitted_vps_access_mh else (tr_tag("VPN Авто") if use_vpn else tr_tag("VPS"))

    valid_targets = {
        "DIRECT", "REJECT", "🌍 Мир", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения",
    }
    if calls_target != "DIRECT":
        valid_targets.add(calls_target)
    for d in enabled_directions:
        valid_targets.add(DIRECTION_META[d]["category_tag"])
        if use_vpn:
            valid_targets.add(DIRECTION_META[d]["vpn_tag"])
            if dir_has_nodes[d]:
                valid_targets.add(DIRECTION_META[d]["vpn_auto_tag"])
    if use_vps:
        valid_targets.add("VPS")
        if has_hy2:
            valid_targets.add("VPS (Hysteria2)")
        if use_vpn:
            valid_targets.update({"VPN Авто → VPS", "VPN Ручной → VPS"})
            if has_wl_chain_mh:
                valid_targets.add("VPN (БС) Авто → VPS")
    if use_vpn:
        valid_targets.update({"VPN Авто", "VPN Ручной", "VPN Игры"})
        if has_wl_auto_mh:
            valid_targets.add("VPN (БС) Авто")
        if not mobile:
            valid_targets.add("VPN Игры Авто")
        if has_torrent_nodes:
            valid_targets.update({"VPN Торренты", "VPN Торренты Авто"})

    degraded_world_reject = degraded_static_reject and str(defaults_cfg.get("world") or "") != "DIRECT"

    # Rule-providers (prefer local .mrs on desktop / offline zip exports, else remote HTTPS)
    rp_entries = []
    added_rp_tags = set()
    rp_proxy_tag = tr_tag("VPN Авто") if use_vpn else (tr_tag("VPS") if use_vps else "")
    vps_rp_proxy_tag = vps_access_mh_tag if (use_vps and vps_hosts) else (tr_tag("VPN Авто") if use_vpn else (tr_tag("VPS") if use_vps else rp_proxy_tag))

    def add_rule_provider(tag: str, behavior: str, remote_url: str = "") -> bool:
        if degraded_world_reject:
            return False
        if tag in added_rp_tags:
            return True
        if (not mobile) or local_rules_only:
            for fmt in ("mrs", "yaml"):
                local_p = _find_local_rule_file(resolved_rules_dir, tag, fmt)
                if local_p is not None:
                    rel_prefix = (mihomo_rules_rel_prefix or "./rules").rstrip("/")
                    rp_entries.append("\n".join([
                        f"  {tag}:",
                        "    type: file",
                        f"    behavior: {behavior}",
                        f"    format: {fmt}",
                        f"    path: {_yq(f'{rel_prefix}/{local_p.name}')}",
                    ]))
                    added_rp_tags.add(tag)
                    return True
        url = ""
        fmt = "mrs"
        is_vps_hosted = False
        for cand_fmt in ("mrs", "yaml"):
            rbase = _resolve_rules_base_url(eff, ctx["raw_sni"], cand_fmt, tag, resolved_rules_dir)
            if rbase:
                url = f"{rbase}/{tag}.{cand_fmt}"
                fmt = cand_fmt
                is_vps_hosted = True
                break
        if not url:
            url = remote_url
        if url:
            ent_lines = [
                f"  {tag}:",
                "    type: http",
                f"    behavior: {behavior}",
                f"    format: {fmt}",
                f"    url: {_yq(url)}",
                f"    path: ./rules/{tag}.{fmt}",
                "    interval: 86400",
            ]
            chosen_rp_proxy = vps_rp_proxy_tag if is_vps_hosted else rp_proxy_tag
            if chosen_rp_proxy:
                ent_lines.append(f"    proxy: {_yq(chosen_rp_proxy)}")
            rp_entries.append("\n".join(ent_lines))
            added_rp_tags.add(tag)
            return True
        return False

    custom_lines = []
    private_ip_custom_lines = []
    mh_custom_direct_domains = []
    mh_custom_direct_suffixes = []
    for r in (eff.get("rules") or []):
        if not isinstance(r, dict) or r.get("enabled") is False:
            continue
        mt = str(r.get("matchType") or "").strip().upper()
        val = re.sub(r"[\r\n]+", " ", str(r.get("value") or "")).strip()
        tgt = normalize_route_tag(str(r.get("target") or "").strip())
        if tgt in ("📞 Звонки", "VPS (Звонки)", "Звонки Авто"):
            tgt = calls_target
        if not val or tgt not in valid_targets:
            continue
        if mt != "DOMAIN-REGEX" and "," in val:
            continue
        if mt == "PROCESS-NAME" and mobile:
            continue
        if mt not in ("DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "IP-CIDR", "IP-CIDR6", "PROCESS-NAME"):
            continue
        if mt == "DOMAIN-SUFFIX":
            val = val.lstrip(".")
        is_private_cidr = False
        if mt in ("IP-CIDR", "IP-CIDR6"):
            norm_cidr = _normalize_ip_cidr(val)
            if not norm_cidr:
                continue
            val = norm_cidr
            net_obj = ipaddress.ip_network(norm_cidr, strict=False)
            is_private_cidr = net_obj.is_private or net_obj.is_link_local
        if tgt == "DIRECT":
            if mt == "DOMAIN":
                clean_d = val.lower()
                if clean_d not in mh_custom_direct_domains:
                    mh_custom_direct_domains.append(clean_d)
            elif mt == "DOMAIN-SUFFIX":
                clean_s = val.lower()
                if clean_s and clean_s not in mh_custom_direct_suffixes:
                    mh_custom_direct_suffixes.append(clean_s)
        sfx = ",no-resolve" if mt in ("IP-CIDR", "IP-CIDR6") else ""
        note = re.sub(r"[\r\n]+", " ", str(r.get("note") or "")).strip()
        cmt = f" # {note}" if (note and not ios) else ""
        tgt_disp = tgt if tgt in ("DIRECT", "REJECT") else tr_tag(tgt)
        rule_body = f"{mt},{val},{tgt_disp}{sfx}"
        needs_quote = any(
            ch in rule_body for ch in ("#", ":", '"', "'", "{", "}", "[", "]", "*", "&", "!", "|", ">", "%", "@", "`")
        ) or rule_body.startswith(("-", "?", " "))
        rule_line = f"  - {_yq(rule_body)}{cmt}" if needs_quote else f"  - {rule_body}{cmt}"
        if is_private_cidr:
            private_ip_custom_lines.append(rule_line)
        else:
            custom_lines.append(rule_line)

    def _mh_rule_line(rule_body: str, cmt: str = "") -> str:
        needs_quote = any(
            ch in rule_body for ch in ("#", ":", '"', "'", "{", "}", "[", "]", "*", "&", "!", "|", ">", "%", "@", "`")
        ) or rule_body.startswith(("-", "?", " "))
        return f"  - {_yq(rule_body)}{cmt}" if needs_quote else f"  - {rule_body}{cmt}"

    game_lines = []
    seen_game_domains = set()
    game_tgt = (
        "REJECT"
        if (degraded_world_reject or (degraded_static_reject and str(defaults_cfg.get("games") or "") != "DIRECT"))
        else tr_tag("🎮 Игры")
    )
    for g in (eff.get("games") or []):
        if isinstance(g, dict) and g.get("enabled") is not False:
            gname = re.sub(r"[\r\n]+", " ", str(g.get("name") or "")).strip()
            for d in (g.get("domains") or []):
                ds = re.sub(r"[\r\n]+", "", str(d).strip()).lstrip(".").lower()
                if ds and "," not in ds and ds not in seen_game_domains:
                    seen_game_domains.add(ds)
                    game_cmt = f" # {gname}" if (gname and not ios) else ""
                    game_lines.append(_mh_rule_line(f"DOMAIN-SUFFIX,{ds},{game_tgt}", game_cmt))
    mh_game_domains = _collect_game_domains(eff)
    for gd in mh_game_domains:
        if gd not in seen_game_domains:
            seen_game_domains.add(gd)
            game_lines.append(_mh_rule_line(f"DOMAIN-SUFFIX,{gd},{game_tgt}"))
    _mh_game_udp_ports = "/".join([*GAME_UDP_PORT_RANGES_MH, *(str(pt) for pt in GAME_UDP_SINGLE_PORTS)])
    _mh_game_tcp_ports = "/".join([*GAME_TCP_PORT_RANGES_MH, *(str(pt) for pt in GAME_TCP_SINGLE_PORTS)])
    game_lines.append(_mh_rule_line(f"AND,((NETWORK,udp),(DST-PORT,{_mh_game_udp_ports})),{game_tgt}"))
    game_lines.append(_mh_rule_line(f"AND,((NETWORK,tcp),(DST-PORT,{_mh_game_tcp_ports})),{game_tgt}"))

    dir_rules_lines = []
    world_disp = tr_tag("🌍 Мир")
    streaming_tgt = "REJECT" if degraded_world_reject else world_disp
    fast_thumb_tgt = (
        "REJECT"
        if degraded_world_reject
        else ("DIRECT" if resolved_world_route == "DIRECT" else tr_tag("VPN Авто" if use_vpn else ("VPS" if use_vps else "DIRECT")))
    )
    if not degraded_world_reject:
        for ytd in STATIC_MEDIA_CDN_DOMAINS:
            dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{ytd},{fast_thumb_tgt}")
        for gs in GLOBAL_STREAMING_DOMAINS:
            dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{gs},{streaming_tgt}")
        mi_home_tgt = tr_tag("VPN Авто" if use_vpn else ("VPS" if use_vps else "DIRECT"))
        for mh in MI_HOME_DOMAINS:
            dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{mh},{mi_home_tgt}")
        if VK_AD_BLOCK_DOMAINS:
            for vad in VK_AD_BLOCK_DOMAINS:
                dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{vad},REJECT")
        az_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir["AZ"]) else tr_tag("🇦🇿 АЗ")
        ru_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir["RU"]) else tr_tag("🇷🇺 РФ")
        by_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir["BY"]) else tr_tag("🇧🇾 РБ")

        if "AZ" in enabled_directions:
            if add_rule_provider("az-blocked", "domain"):
                dir_rules_lines.append(f"  - RULE-SET,az-blocked,{world_disp}")
            else:
                for abd in AZ_BLOCKED_DOMAINS:
                    dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{abd},{world_disp}")
            if add_rule_provider("az-domains", "domain"):
                dir_rules_lines.append(f"  - RULE-SET,az-domains,{az_tgt}")
            else:
                for ad in AZ_DOMAINS:
                    dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{ad},{az_tgt}")

        if "BY" in enabled_directions:
            if add_rule_provider("by-blocked", "domain"):
                dir_rules_lines.append(f"  - RULE-SET,by-blocked,{world_disp}")
            else:
                for bbd in BY_BLOCKED_DOMAINS:
                    dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{bbd},{world_disp}")
            if add_rule_provider("by-domains", "domain"):
                dir_rules_lines.append(f"  - RULE-SET,by-domains,{by_tgt}")
            else:
                for bd in BY_DOMAINS:
                    dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{bd},{by_tgt}")

        if "RU" in enabled_directions:
            if mobile and not ios:
                for dpkg in DZEN_ANDROID_PACKAGES:
                    dir_rules_lines.append(f"  - PROCESS-NAME,{dpkg},{ru_tgt}")
            for dz in DZEN_DOMAINS:
                dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{dz},{ru_tgt}")
            if add_rule_provider("ru-blocked", "domain"):
                dir_rules_lines.append(f"  - RULE-SET,ru-blocked,{world_disp}")
            else:
                for rbd in RU_BLOCKED_DOMAINS:
                    dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{rbd},{world_disp}")
            for rd in RU_DOMAINS:
                dir_rules_lines.append(f"  - DOMAIN-SUFFIX,{rd},{ru_tgt}")
            if add_rule_provider("category-ru", "domain", "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ru.mrs"):
                dir_rules_lines.append(f"  - RULE-SET,category-ru,{ru_tgt}")

        if "RU" in enabled_directions and add_rule_provider(
            "ru-blocked-ip",
            "ipcidr",
            "https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/mrs/re-filter.mrs",
        ):
            dir_rules_lines.append(f"  - RULE-SET,ru-blocked-ip,{streaming_tgt},no-resolve")
        if "AZ" in enabled_directions and add_rule_provider("geoip-az", "ipcidr", "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/az.mrs"):
            dir_rules_lines.append(f"  - AND,((NETWORK,tcp),(RULE-SET,geoip-az,no-resolve)),{az_tgt}")
        if "BY" in enabled_directions and add_rule_provider("geoip-by", "ipcidr", "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/by.mrs"):
            dir_rules_lines.append(f"  - AND,((NETWORK,tcp),(RULE-SET,geoip-by,no-resolve)),{by_tgt}")
        if "RU" in enabled_directions and add_rule_provider("geoip-ru", "ipcidr", "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/ru.mrs"):
            dir_rules_lines.append(f"  - AND,((NETWORK,tcp),(RULE-SET,geoip-ru,no-resolve)),{ru_tgt}")

    rule_providers_blk = ("rule-providers:\n" + "\n".join(rp_entries) + "\n\n") if rp_entries else ""
    if degraded_no_nodes or not (use_vps or use_vpn):
        sub_tgt = "DIRECT"
    elif (not use_inline_comm) and use_vps:
        sub_tgt = tr_tag(direct_vps_tag_m)
    else:
        sub_tgt = world_disp
    sub_direct_lines = (
        "".join(f"  - DOMAIN,{sh},{sub_tgt}\n" for sh in sub_hosts)
        + "".join(
            f"  - {'IP-CIDR6' if ':' in sc else 'IP-CIDR'},{sc},{sub_tgt},no-resolve\n"
            for sc in sub_ips
        )
    )
    vps_ssh_lines = []
    if (not mobile) and use_vps:
        if ip and re.fullmatch(r"\d+\.\d+\.\d+\.\d+", ip):
            vps_ssh_lines.append(f"  - AND,((IP-CIDR,{ip}/32,no-resolve),(DST-PORT,22)),DIRECT\n")
        for vh in vps_hosts:
            vps_ssh_lines.append(f"  - AND,((DOMAIN,{vh}),(DST-PORT,22)),DIRECT\n")
    vps_ssh_direct_line = "".join(vps_ssh_lines)
    vps_host_lines = (
        "".join(f"  - DOMAIN,{vh},{vps_access_mh_tag}\n" for vh in vps_hosts)
        if (use_vps and vps_hosts)
        else ""
    )
    mh_v4_excl = list(LAN_CIDRS) if lan_bypass else list(LAN_ALWAYS_EXCLUDE_CIDRS)
    if mobile and not ios:
        mh_v4_excl = [c for c in mh_v4_excl if c != "255.255.255.255/32"]
    excl_cidrs = [*mh_v4_excl, *LAN_IPV6_EXCLUDE_CIDRS]
    lan_excl = (
        "  route-exclude-address:\n"
        + "".join(f"    - {cidr}\n" for cidr in excl_cidrs)
    )

    desktop_ctrl = ""
    if not mobile:
        ctrl_parts = [
            "find-process-mode: always",
            "external-controller: 127.0.0.1:9090",
        ]
        if secret_val:
            ctrl_parts.append(f"secret: {_yq(secret_val)}")
        ctrl_parts.extend([
            "external-controller-cors:",
            "  allow-origins:",
            '    - "http://127.0.0.1"',
            "  allow-private-network: false",
        ])
        desktop_ctrl = "\n".join(ctrl_parts) + "\n"

    system_bypass_lines = "\n".join(
        [f"  - DOMAIN-SUFFIX,{sd},DIRECT" for sd in LOCAL_SYSTEM_DNS_DOMAINS]
        + [
            "  - AND,((NETWORK,udp),(DST-PORT,123/500/4500)),DIRECT",
        ]
    ) + "\n"

    push_disp = tr_tag("🔔 Push")
    ru_push_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir.get("RU", False)) else (tr_tag("🇷🇺 РФ") if "RU" in enabled_directions else push_disp)
    push_lines = "\n".join(
        [f"  - DOMAIN-SUFFIX,{pd},{push_disp}" for pd in PUSH_DOMAINS]
        + [f"  - IP-CIDR,{pc},{push_disp},no-resolve" for pc in PUSH_IP_CIDRS]
        + [
            f"  - AND,((NETWORK,tcp),(DST-PORT,5223/5228-5230/2195-2197)),{push_disp}",
        ]
        + [f"  - DOMAIN-SUFFIX,{rpd},{ru_push_tgt}" for rpd in RU_PUSH_DOMAINS]
    )
    voip_lines_list = []
    if "RU" in enabled_directions:
        ru_voip_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir["RU"]) else tr_tag("🇷🇺 РФ")
        for vd in RU_VOIP_DOMAINS:
            voip_lines_list.append(f"  - DOMAIN-SUFFIX,{vd},{ru_voip_tgt}")
    for d_code, d_tlds in (("RU", ("ru", "su", "xn--p1ai")), ("BY", ("by", "xn--90ais")), ("AZ", ("az",))):
        if d_code in enabled_directions:
            d_tgt = "REJECT" if (degraded_static_reject and forbid_by_dir.get(d_code, False)) else tr_tag(DIRECTION_META[d_code]["category_tag"])
            for tld in d_tlds:
                voip_lines_list.append(_mh_rule_line(f"AND,((DOMAIN-SUFFIX,{tld}),(DOMAIN-REGEX,{VOIP_STUN_REGEX})),{d_tgt}"))
    calls_tgt = "REJECT" if degraded_world_reject else tr_tag(calls_target)
    if not mobile:
        for vp_all in VOIP_DESKTOP_ALL_PROTO_PROCESSES:
            voip_lines_list.append(f"  - PROCESS-NAME,{vp_all},{calls_tgt}")
        for vp in VOIP_DESKTOP_PROCESS_NAMES:
            voip_lines_list.append(f"  - AND,((PROCESS-NAME,{vp}),(NETWORK,udp)),{calls_tgt}")
    elif not ios:
        for vp in VOIP_ANDROID_PACKAGES:
            voip_lines_list.append(f"  - AND,((PROCESS-NAME,{vp}),(NETWORK,udp)),{calls_tgt}")
    for wd in WORLD_VOIP_DOMAINS:
        voip_lines_list.append(f"  - DOMAIN-SUFFIX,{wd},{calls_tgt}")
    voip_lines_list.append(_mh_rule_line(f"DOMAIN-REGEX,{VOIP_STUN_REGEX},{calls_tgt}"))
    for vc in NON_META_VOIP_CIDRS:
        voip_lines_list.append(f"  - IP-CIDR,{vc},{calls_tgt},no-resolve")
    wa_or = ",".join(f"(IP-CIDR,{wc},no-resolve)" for wc in WHATSAPP_VOIP_CIDRS)
    voip_lines_list.append(f"  - AND,((OR,({wa_or})),(NETWORK,UDP),(NOT,((DST-PORT,443)))),{calls_tgt}")
    voip_lines_list.append(f"  - AND,((NETWORK,tcp),(DST-PORT,5222/5349/7881/8801-8802)),{calls_tgt}")
    if not mobile:
        for proc in GAME_DESKTOP_PROCESS_NAMES:
            voip_lines_list.append(f"  - PROCESS-NAME,{proc},{game_tgt}")
    elif not ios:
        for pkg in GAME_ANDROID_PACKAGES:
            voip_lines_list.append(f"  - PROCESS-NAME,{pkg},{game_tgt}")
    if "RU" in enabled_directions and not degraded_world_reject and add_rule_provider("geoip-ru", "ipcidr", "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/ru.mrs"):
        voip_lines_list.append(f"  - AND,((RULE-SET,geoip-ru,no-resolve),(NETWORK,udp),(DST-PORT,3478-3481)),{ru_voip_tgt}")
    voip_lines_list.extend([
        f"  - AND,((NETWORK,udp),(DST-PORT,596-599/1400/3478-3481/5349/7882/8801-8810/19302-19309/5242-5243/22466/{'/'.join(VOIP_UDP_PORT_RANGES_MH)})),{calls_tgt}",
        f"  - AND,((IP-CIDR,17.0.0.0/8,no-resolve),(NETWORK,udp),(DST-PORT,16384-16387/16393-16402/3478-3497)),{calls_tgt}",
    ])
    voip_lines = ("\n".join(voip_lines_list) + "\n") if voip_lines_list else ""
    mh_real_ip_domains = list(dict.fromkeys([
        *REAL_IP_DOH_DOMAINS,
        *LOCAL_SYSTEM_DNS_DOMAINS,
        *mh_game_domains,
        *mh_custom_direct_suffixes,
        *(DZEN_DOMAINS if "RU" in enabled_directions else []),
        *(MAGNIT_REAL_IP_DOMAINS if "RU" in enabled_directions else []),
    ]))
    mh_exact_real_hosts = list(dict.fromkeys([*sub_hosts, *vps_hosts, *mh_custom_direct_domains]))
    real_ip_fake_ip_filter_lines = "".join(
        [f"    - {_yq(f'+.{dom}')}\n" for dom in mh_real_ip_domains]
        + [f"    - {_yq(host)}\n" for host in mh_exact_real_hosts]
    )
    final_target = "REJECT" if degraded_world_reject else world_disp
    controld_disp = tr_tag("VPN Авто") if use_vpn else (tr_tag("VPS") if use_vps else "")
    rethink_disp = tr_tag("VPS") if (use_vpn and use_vps) else controld_disp
    if degraded_world_reject:
        nameserver_lines = '    - "rcode://refused"\n'
        direct_policy_val = '"rcode://refused"'
        direct_nameserver_lines = '    - "rcode://refused"\n'
        default_nameserver_lines = "    - system\n"
        proxy_server_nameserver_lines = '    - "rcode://refused"\n'
    else:
        ns1 = f'    - "https://freedns.controld.com/p0#{controld_disp}"\n' if (controld_disp and controld_disp != "DIRECT") else "    - https://freedns.controld.com/p0\n"
        ns2 = f'    - "https://sky.rethinkdns.com/dns-query#{rethink_disp}"\n' if (rethink_disp and rethink_disp != "DIRECT") else "    - https://sky.rethinkdns.com/dns-query\n"
        nameserver_lines = ns1 + ns2
        direct_doh_1 = (
            f'"https://freedns.controld.com/p0#{controld_disp}"'
            if (controld_disp and controld_disp != "DIRECT" and not degraded_static_reject)
            else '"https://freedns.controld.com/p0#DIRECT"'
        )
        direct_doh_2 = (
            f'"https://sky.rethinkdns.com/dns-query#{rethink_disp}"'
            if (rethink_disp and rethink_disp != "DIRECT" and not degraded_static_reject)
            else '"https://sky.rethinkdns.com/dns-query#DIRECT"'
        )
        direct_policy_servers = list(dict.fromkeys(["system", direct_doh_1, direct_doh_2]))
        direct_policy_val = "[" + ", ".join(direct_policy_servers) + "]"
        direct_nameserver_lines = "".join(f"    - {srv}\n" for srv in direct_policy_servers)
        default_nameserver_lines = "    - system\n    - 76.76.2.0\n    - 76.76.10.0\n"
        proxy_server_nameserver_lines = "    - system\n    - https://freedns.controld.com/p0\n    - https://sky.rethinkdns.com/dns-query\n"
    mh_ka_idle = 30 if mobile else 15
    mh_ka_int = 10 if mobile else 15
    mh_mtu = (1280 if ios else 1400) if mobile else 1500
    mh_stack = ("mips" if ios else "gvisor") if mobile else "mixed"
    mh_auto_detect = "false" if ios else "true"
    mh_geodata_line = "geodata-loader: memconservative\n" if ios else ""
    mh_log_level = "error"
    mh_store_fake_ip = "false"
    mh_find_proc_line = "find-process-mode: off\n" if ios else ("find-process-mode: always\n" if mobile else "")
    mh_tcp_concurrent = "false" if ios else "true"
    mh_dns_hijack = (
        "  dns-hijack:\n    - 0.0.0.0:53\n    - any:53\n    - tcp://any:53\n\n"
        if mobile
        else "  dns-hijack:\n    - any:53\n    - tcp://any:53\n\n"
    )
    # Keep ONLY true LAN / local-only names strictly `system`-only; public Captive / NTP / VoWiFi and DIRECT / Real-IP
    # domains must race `system` with pinned DoH fallbacks (`direct_policy_val`) so iOS NEPacketTunnelProvider / Android
    # VpnService never stalls on TUN when Mihomo's Go `system` resolver has no reachable /etc/resolv.conf.
    lan_policy_tokens = list(dict.fromkeys([
        *(f"+.{dom}" for dom in LAN_DOMAINS),
        "+.in-addr.arpa",
        "+.ip6.arpa",
        *LAN_EXACT_DOMAINS,
        "localhost",
        *(list(dict.fromkeys(sub_hosts)) if degraded_world_reject else []),
    ]))
    lan_policy_set = set(lan_policy_tokens)
    public_policy_tokens = [
        tok
        for tok in dict.fromkeys([
            *(f"+.{dom}" for dom in LOCAL_SYSTEM_DNS_DOMAINS),
            *(f"+.{dom}" for dom in mh_custom_direct_suffixes),
            *mh_custom_direct_domains,
            *(f"+.{dom}" for dom in (mh_game_domains if resolved_games_route == "DIRECT" else [])),
            *(f"+.{dom}" for dom in (DZEN_DOMAINS if ("RU" in enabled_directions and resolved_ru_route_mh == "DIRECT") else [])),
            *(f"+.{dom}" for dom in (MAGNIT_REAL_IP_DOMAINS if ("RU" in enabled_directions and resolved_ru_route_mh == "DIRECT") else [])),
            *([] if (use_vps or use_vpn or degraded_world_reject) else dict.fromkeys(sub_hosts)),
        ])
        if tok not in lan_policy_set
    ]
    policy_lines_out = [
        f"    {_yq(','.join(lan_policy_tokens[i:i + 16]))}: system\n"
        for i in range(0, len(lan_policy_tokens), 16)
    ]
    policy_lines_out.extend(
        f"    {_yq(','.join(public_policy_tokens[i:i + 12]))}: {direct_policy_val}\n"
        for i in range(0, len(public_policy_tokens), 12)
    )
    nameserver_policy_lines = "".join(policy_lines_out)
    if use_vps and not degraded_no_nodes and _world_is_direct_vps(resolved_world_route, ctx["mode"]):
        quic_exempt_list = VPS_QUIC_EXEMPT_DOMAINS
    elif _world_uses_vps(use_vps, degraded_no_nodes, resolved_world_route):
        quic_exempt_list = GEMINI_LIVE_DOMAINS
    else:
        quic_exempt_list = []
    meta_quic_or = ",".join(f"(DOMAIN-SUFFIX,{d})" for d in META_CONTROL_QUIC_DOMAINS)
    mh_meta_quic_line = (
        f"  - AND,((NETWORK,udp),(DST-PORT,443),(OR,({meta_quic_or}))),{final_target}\n"
        if (_world_uses_vps(use_vps, degraded_no_nodes, resolved_world_route) and not degraded_world_reject)
        else ""
    )
    mh_torrent_tgt = "REJECT" if degraded_world_reject else tr_tag("🧲 Торренты")
    mh_torrent_rules = []
    if not mobile:
        mh_torrent_rules.extend(
            f"  - PROCESS-NAME,{proc},{mh_torrent_tgt}" for proc in TORRENT_PROCESS_NAMES
        )
        mh_torrent_rules.append(
            f"  - {_yq(f'PROCESS-NAME-REGEX,{TORRENT_DESKTOP_PROC_REGEX_MH},{mh_torrent_tgt}')}"
        )
        mh_torrent_rules.append(
            f"  - {_yq(f'PROCESS-PATH-REGEX,{TORRENT_DESKTOP_PATH_REGEX},{mh_torrent_tgt}')}"
        )
    elif not ios:
        mh_torrent_rules.extend(
            f"  - PROCESS-NAME,{pkg},{mh_torrent_tgt}" for pkg in TORRENT_ANDROID_PACKAGES
        )
        mh_torrent_rules.append(
            f"  - {_yq(f'PROCESS-NAME-REGEX,{TORRENT_ANDROID_PACKAGE_REGEX},{mh_torrent_tgt}')}"
        )
    mh_torrent_rules.extend(
        f"  - DOMAIN-SUFFIX,{td},{mh_torrent_tgt}" for td in TORRENT_TRACKER_DOMAINS
    )
    not_excl_mh = ",".join(f"(NOT,((DOMAIN-SUFFIX,{d})))" for d in TORRENT_SAFE_TRACKER_EXCLUSIONS)
    mh_torrent_rules.append(
        f"  - {_yq(f'AND,((DOMAIN-REGEX,{TORRENT_TRACKER_REGEX}),{not_excl_mh}),{mh_torrent_tgt}')}"
    )
    mh_torrent_rules.append(f"  - DST-PORT,{TORRENT_PORT_RANGE_MH},{mh_torrent_tgt}")
    mh_torrent_rules.extend(
        f"  - DST-PORT,{pt},{mh_torrent_tgt}" for pt in TORRENT_EXTRA_PORTS
    )
    mh_torrent_rules_block = "\n".join(mh_torrent_rules) + "\n"
    mh_exclude_pkgs = (
        "  exclude-package:\n" + "".join(f"    - {pkg}\n" for pkg in MAGNIT_ANDROID_PACKAGES)
        if (mobile and not ios and "RU" in enabled_directions and resolved_ru_route_mh == "DIRECT")
        else ""
    )
    # Update rule_providers_blk if geoip-ru was registered inside voip_lines_list
    rule_providers_blk = ("rule-providers:\n" + "\n".join(rp_entries) + "\n\n") if rp_entries else ""

    mh_mixed_port_line = "" if mobile else "mixed-port: 7890\n"
    return (
        "# Generated by shytokryto v0.1.5\n"
        f"{mh_mixed_port_line}"
        "allow-lan: false\n"
        "mode: rule\n"
        f"log-level: {mh_log_level}\n"
        f"{mh_find_proc_line}"
        f"{mh_geodata_line}"
        "ipv6: true\n"
        "unified-delay: true\n"
        f"tcp-concurrent: {mh_tcp_concurrent}\n"
        f"keep-alive-idle: {mh_ka_idle}\n"
        f"keep-alive-interval: {mh_ka_int}\n"
        f"{desktop_ctrl}\n"
        "profile:\n"
        "  store-selected: true\n"
        f"  store-fake-ip: {mh_store_fake_ip}\n\n"
        "sniffer:\n"
        "  enable: true\n"
        "  force-dns-mapping: true\n"
        "  override-destination: false\n"
        "  parse-pure-ip: true\n"
        "  sniff:\n"
        "    HTTP:\n"
        "      ports: [80, 8080, 8880]\n"
        "      override-destination: true\n"
        "    TLS:\n"
        "      ports: [443, 8443, 5223, 2197, 5228-5230]\n"
        "      override-destination: true\n"
        "    QUIC:\n"
        "      ports: [443]\n"
        "      override-destination: true\n"
        "  skip-domain:\n"
        '    - "Mijia Cloud"\n'
        '    - "+.push.apple.com"\n'
        '    - "+.courier-push-apple.com.akadns.net"\n'
        '    - "+.push-apple.com.akadns.net"\n'
        '    - "mtalk.google.com"\n'
        '    - "+.mtalk.google.com"\n'
        '    - "mtalk4.google.com"\n'
        '    - "alt1-mtalk.google.com"\n'
        '    - "alt2-mtalk.google.com"\n'
        '    - "alt3-mtalk.google.com"\n'
        '    - "alt4-mtalk.google.com"\n'
        '    - "alt5-mtalk.google.com"\n'
        '    - "alt6-mtalk.google.com"\n'
        '    - "alt7-mtalk.google.com"\n'
        '    - "alt8-mtalk.google.com"\n'
        '    - "mobile-gtalk.l.google.com"\n'
        '    - "+.mobile-gtalk.l.google.com"\n'
        '    - "mtalk.l.google.com"\n'
        '    - "cloudflare-ech.com"\n'
        "  skip-dst-address:\n"
        "    - 127.0.0.0/8\n"
        "    - 10.0.0.0/8\n"
        "    - 172.16.0.0/15\n"
        "    - 172.18.0.0/16\n"
        "    - 172.20.0.0/14\n"
        "    - 172.24.0.0/13\n"
        "    - 192.168.0.0/16\n"
        "    - 100.64.0.0/10\n"
        "    - 169.254.0.0/16\n"
        "    - 224.0.0.0/4\n"
        "    - ::/0\n"
        + "".join(f"    - {c}\n" for c in TG_MTPROTO_CIDRS)
        + "\n"
        "tun:\n"
        "  enable: true\n"
        f"  stack: {mh_stack}\n"
        f"  mtu: {mh_mtu}\n"
        "  auto-route: true\n"
        "  strict-route: false\n"
        f"  auto-detect-interface: {mh_auto_detect}\n"
        "  endpoint-independent-nat: true\n"
        "  inet4-address:\n"
        "    - 172.19.0.1/30\n"
        "  inet6-address:\n"
        "    - fdfe:dcba:9876::1/126\n"
        f"{lan_excl}"
        f"{mh_exclude_pkgs}"
        f"{mh_dns_hijack}"
        "hosts:\n"
        "  freedns.controld.com: [76.76.2.11, 76.76.10.11]\n"
        "  p0.freedns.controld.com: [76.76.2.11, 76.76.10.11]\n"
        "  sky.rethinkdns.com: [172.67.70.254, 104.21.83.62]\n\n"
        "dns:\n"
        "  enable: true\n"
        "  ipv6: false\n"
        "  use-hosts: true\n"
        "  use-system-hosts: true\n"
        "  listen: 127.0.0.1:1053\n"
        "  enhanced-mode: fake-ip\n"
        "  fake-ip-range: 198.18.0.1/15\n"
        "  fake-ip-filter:\n"
        '    - "+.lan"\n'
        '    - "+.local"\n'
        '    - "+.home.arpa"\n'
        '    - "+.internal"\n'
        '    - "+.localdomain"\n'
        '    - "localhost"\n'
        '    - "+.localhost"\n'
        '    - "host.docker.internal"\n'
        '    - "+.stun.*"\n'
        '    - "stun.*"\n'
        '    - "+.stun.*.*"\n'
        '    - "+.stun.*.*.*"\n'
        '    - "+.turn.*"\n'
        '    - "turn.*"\n'
        '    - "+.turn.*.*"\n'
        '    - "+.turn.*.*.*"\n'
        '    - "+.rtc.*"\n'
        '    - "rtc.*"\n'
        '    - "+.rtc.*.*"\n'
        '    - "+.rtc.*.*.*"\n'
        '    - "+.voip.*"\n'
        '    - "voip.*"\n'
        '    - "+.voip.*.*"\n'
        '    - "+.voip.*.*.*"\n'
        '    - "+.sip.*"\n'
        '    - "sip.*"\n'
        '    - "+.sip.*.*"\n'
        '    - "+.sip.*.*.*"\n'
        '    - "+.calls.*"\n'
        '    - "+.calls.*.*"\n'
        '    - "+.call.*"\n'
        '    - "call.*"\n'
        '    - "+.call.*.*"\n'
        '    - "+.call.*.*.*"\n'
        '    - "+.3gppnetwork.org"\n'
        '    - "+.pool.ntp.org"\n'
        '    - "+.time.apple.com"\n'
        + real_ip_fake_ip_filter_lines
        + '    - "time.*.com"\n'
        '    - "ntp.*.com"\n'
        "  default-nameserver:\n"
        + default_nameserver_lines
        + "  direct-nameserver-follow-policy: true\n"
        "  direct-nameserver:\n"
        + direct_nameserver_lines
        + "  nameserver-policy:\n"
        + nameserver_policy_lines
        + "  nameserver:\n"
        + nameserver_lines
        + "  proxy-server-nameserver:\n"
        + proxy_server_nameserver_lines
        + "\n"
        f"{providers_blk}{proxies_blk}"
        "proxy-groups:\n"
        + "\n\n".join(group_blocks)
        + "\n\n"
        + rule_providers_blk
        + "rules:\n"
        "  # === BLOCK 1: LOCAL & INFRA ===\n"
        "  - IP-CIDR6,::/0,REJECT,no-resolve\n"
        + sub_direct_lines
        + vps_ssh_direct_line
        + vps_host_lines
        + ("  - DOMAIN,retracker.local," + mh_torrent_tgt + "\n" if not degraded_world_reject else "")
        + "".join(f"  - DOMAIN-SUFFIX,{ld},DIRECT\n" for ld in LAN_DOMAINS)
        + "".join(f"  - DOMAIN,{ed},DIRECT\n" for ed in LAN_EXACT_DOMAINS)
        + "  - IP-CIDR,172.19.0.0/30,REJECT,no-resolve\n"
        + "  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve\n"
        + (("\n".join(private_ip_custom_lines) + "\n") if (private_ip_custom_lines and not degraded_world_reject) else "")
        + ("".join(f"  - IP-CIDR,{lc},DIRECT,no-resolve\n" for lc in LAN_DIRECT_CIDRS if lc != "127.0.0.0/8") if lan_bypass else "")
        + "  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve\n"
        + (
            "  - MATCH,REJECT\n\n  # === BLOCK 2: CUSTOM SITES & EXCEPTIONS ===\n"
            if degraded_world_reject
            else (
                "\n  # === BLOCK 2: CUSTOM SITES & EXCEPTIONS ===\n"
                + ("\n".join(custom_lines) + "\n" if custom_lines else "")
                + mh_torrent_rules_block
                + "\n  # === BLOCK 2A: CAPTIVE / NTP / VOWIFI ===\n"
                + system_bypass_lines
                + "\n  # === BLOCK 2B: PUSH (ABOVE UDP/443 REJECT) ===\n"
                + push_lines
                + "\n\n  # === BLOCK 2C: VOIP / MESSENGERS (ABOVE UDP/443 QUIC REJECT) ===\n"
                + voip_lines
                + "\n  # === BLOCK 2C2: GAMES (ABOVE UDP/443 QUIC REJECT) ===\n"
                + ("\n".join(game_lines) + "\n" if game_lines else "")
                + (
                    (
                        "\n  # === BLOCK 2D: GEMINI LIVE, META QUIC & GOOGLE PHOTOS HTTP/3 OVER VPS (ABOVE UDP/443 QUIC REJECT) ===\n"
                        + "".join(f"  - DOMAIN-SUFFIX,{d},{final_target}\n" for d in quic_exempt_list)
                    )
                    if quic_exempt_list
                    else ""
                )
                + mh_meta_quic_line
                + "  - AND,((NETWORK,udp),(DST-PORT,443)),REJECT\n"
                + "\n\n  # === BLOCK 5: DIRECTIONS (RU / BY / AZ) ===\n"
                + ("\n".join(dir_rules_lines) + "\n" if dir_rules_lines else "")
                + "\n  # === BLOCK 6: DEFAULT WORLD ===\n"
                + f"  - AND,((NETWORK,udp),(DST-PORT,49152-65535)),{calls_tgt}\n"
                + f"  - NETWORK,udp,{game_tgt}\n"
                + f"  - MATCH,{final_target}\n"
            )
        )
    )


_CYRIL_SLUG_MAP = {
    "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
    "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
    "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts",
    "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
}


def _profile_title_slug(name: str) -> str:
    out = []
    for ch in str(name or "").strip().lower():
        if ch in _CYRIL_SLUG_MAP:
            out.append(_CYRIL_SLUG_MAP[ch])
        elif ch.isascii() and ch.isalnum():
            out.append(ch)
        elif ch in (" ", "-", "_"):
            if out and out[-1] != "-":
                out.append("-")
    cleaned = "".join(out).strip("-")[:24]
    return cleaned or "profile"


def sync_caddy_profile_titles(
    caddy_path: str = "/etc/caddy/Caddyfile",
    titles_path: str = "/etc/caddy/shytokryto-titles.caddy",
    profiles_dir: str = "/etc/shytokryto/profiles",
    main_cfg: str = "/etc/shytokryto/subgen.json",
) -> None:
    caddy_p = pathlib.Path(caddy_path)
    if not caddy_p.exists():
        return
    token_titles = {}

    def _collect_from_file(p: pathlib.Path):
        if not p.exists():
            return
        try:
            obj = json.loads(p.read_text(encoding="utf-8"))
        except Exception:
            return
        if not isinstance(obj, dict):
            return
        sub_dir = ""
        for k in ("outputMihomoPath", "outputPath"):
            val = str(obj.get(k) or "").strip()
            m = re.search(r"/(sub-[A-Za-z0-9_-]+)/", val)
            if m and re.fullmatch(r"sub-[A-Za-z0-9_-]+", m.group(1)):
                sub_dir = m.group(1)
                break
        if not sub_dir:
            tok = str(obj.get("remoteSubToken") or obj.get("subToken") or "").strip()
            if tok and re.fullmatch(r"[A-Za-z0-9_-]+", tok):
                sub_dir = f"sub-{tok}"
        if not sub_dir:
            return
        raw_slug = str(obj.get("profileSlug") or "").strip()
        raw_name = str(obj.get("profileName") or obj.get("name") or "").strip()
        if not raw_name and isinstance(obj.get("profiles"), list):
            aid = str(obj.get("activeProfileId") or "").strip()
            chosen = next(
                (pr for pr in obj["profiles"] if isinstance(pr, dict) and str(pr.get("id") or "").strip() == aid),
                next((pr for pr in obj["profiles"] if isinstance(pr, dict)), None),
            )
            if isinstance(chosen, dict):
                raw_name = str(chosen.get("name") or "").strip()
        slug = re.sub(r"[^a-z0-9-]", "", raw_slug.lower()).strip("-")[:24] if raw_slug else (_profile_title_slug(raw_name) if raw_name else "")
        if slug:
            token_titles[sub_dir] = f"shytokryto-{slug}"

    _collect_from_file(pathlib.Path(main_cfg))
    prof_d = pathlib.Path(profiles_dir)
    if prof_d.is_dir():
        for pf in sorted(prof_d.glob("*.json")):
            _collect_from_file(pf)

    lines = ["# Managed by shytokryto-subgen.py"]
    for sub_dir in sorted(token_titles):
        h8 = hashlib.sha256(sub_dir.encode("utf-8")).hexdigest()[:8]
        title = token_titles[sub_dir]
        lines.append(f"@title_{h8} path /{sub_dir}/*")
        lines.append(f'header @title_{h8} >profile-title "{title}"')
    content = "\n".join(lines) + "\n"

    titles_p = pathlib.Path(titles_path)
    had_old = titles_p.exists()
    old_content = titles_p.read_text(encoding="utf-8", errors="ignore") if had_old else ""
    if had_old and old_content == content:
        return

    def _rollback_titles():
        try:
            if had_old:
                _atomic_write_text(titles_p, old_content, mode=0o644)
            else:
                titles_p.unlink(missing_ok=True)
        except Exception:
            pass

    try:
        _atomic_write_text(titles_p, content, mode=0o644)
        caddy_txt = caddy_p.read_text(encoding="utf-8", errors="ignore")
        if str(titles_p) in caddy_txt and shutil.which("caddy"):
            chk = subprocess.run(
                ["caddy", "validate", "--config", str(caddy_p), "--adapter", "caddyfile"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=10,
            )
            if chk.returncode == 0:
                subprocess.run(
                    ["systemctl", "reload", "caddy"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                )
            else:
                _rollback_titles()
    except Exception:
        _rollback_titles()


def main():
    ap = argparse.ArgumentParser(description="shytokryto sing-box 1.14+ & Mihomo profile generator")
    ap.add_argument("--config", default="/etc/shytokryto/subgen.json", help="Input state/subgen JSON")
    ap.add_argument("--out", default="", help="Output sing-box JSON path (overrides outputPath in config)")
    ap.add_argument("--out-mihomo", default="", help="Output Mihomo YAML path (overrides outputMihomoPath in config)")
    ap.add_argument("--cache", default="", help="Optional subscription node cache path")
    ap.add_argument("--profile", "--profile-id", dest="profile", default="", help="Optional Schema v2 profile ID")
    ap.add_argument("--mobile", action="store_true", help="Generate mobile/TV profile (SFI / SFA / SFT / RabbitHole / Clash Mi)")
    ap.add_argument("--ios", action="store_true", help="Generate iOS profile (sing-box stack=system <=28 nodes; RabbitHole/Clash Mi stack=mips <=14 nodes)")
    ap.add_argument("--offline-cache", action="store_true", help="Use cached subscription nodes only without HTTP downloads")
    ap.add_argument("--refresh-all-subs", action="store_true", help="Refresh all globally enabled subscriptions into cache and provider_status.json")
    ap.add_argument("--reuse-recent-cache", type=int, default=0, help="Reuse cached subscription nodes if newer than N seconds")
    ap.add_argument("--merge-stdin", action="store_true", help="Merge JSON from stdin into --config before generating")
    ap.add_argument("--secret", default="", help="Optional local clash_api Bearer secret (desktop)")
    ap.add_argument("--mihomo-rules-prefix", default="./rules", help="Relative rule-provider path prefix inside Mihomo YAML")
    ap.add_argument("--local-rules", action="store_true", help="Emit local file rule-providers inside Mihomo YAML (for offline zip archives)")
    args = ap.parse_args()

    cfg_path = pathlib.Path(args.config).expanduser()
    if not cfg_path.exists() and not args.merge_stdin:
        print(f"[ERROR] Config file not found: {cfg_path}", file=sys.stderr)
        return 1

    if args.merge_stdin:
        raw_cfg = {}
        if cfg_path.exists():
            try:
                raw_cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
            except Exception:
                raw_cfg = {}
        incoming = json.loads(sys.stdin.read() or "{}")
        if isinstance(incoming, dict):
            raw_cfg.update(incoming)
            _atomic_write_json(cfg_path, raw_cfg, indent=2, mode=0o600)

    is_non_active_profile = False
    try:
        root_cfg = json.loads(cfg_path.read_text(encoding="utf-8")) if cfg_path.exists() else {}
        if isinstance(root_cfg, dict):
            req_pid = str(args.profile or "").strip()
            root_active = str(root_cfg.get("activeProfileId") or "").strip()
            if req_pid and isinstance(root_cfg.get("profiles"), list) and root_active and req_pid != root_active:
                is_non_active_profile = True
            elif cfg_path.parent.name == "profiles" and (cfg_path.parent.parent / "provider_status.json").exists():
                is_non_active_profile = True
    except Exception:
        is_non_active_profile = False

    state = load_effective_state(cfg_path, profile_id=(args.profile or None))
    if cfg_path.parent.name == "profiles" and "__" in cfg_path.stem:
        stem_inst = cfg_path.stem.split("__", 1)[0].strip()
        if re.fullmatch(r"[A-Za-z0-9]{12,32}", stem_inst) and not str(state.get("clientInstanceId") or "").strip():
            state["clientInstanceId"] = stem_inst.lower()
    is_mobile = args.mobile or bool(args.ios) or bool(state.get("mobile", False))
    out_str = args.out or str(state.get("outputPath") or "")
    mihomo_out_str = args.out_mihomo or str(state.get("outputMihomoPath") or "")

    out_path = pathlib.Path(out_str).expanduser() if out_str else None
    if not mihomo_out_str and is_mobile and out_path is not None and (not args.out or out_path.name == "sing-box.json"):
        mihomo_out_str = str(out_path.with_name("mihomo.yaml"))

    if out_path is None and not mihomo_out_str:
        print("[ERROR] Output path not specified (--out / outputPath or --out-mihomo)", file=sys.stderr)
        return 1

    default_cache_dir = cfg_path.parent.parent if cfg_path.parent.name == "profiles" else cfg_path.parent
    cache_path = pathlib.Path(args.cache).expanduser() if args.cache else (default_cache_dir / "provider_cache.json")
    rules_dir = cfg_path.parent / "rules"
    api_secret = args.secret or str(state.get("clashApiSecret") or "")

    mode = str(state.get("routingMode") or "dual").strip()
    subs = resolve_enabled_subscriptions(state)
    if (subs and mode != "vps_only") or (bool(args.refresh_all_subs) and not bool(args.offline_cache)):
        fetched_nodes, fetched_by_sub = fetch_all_subscriptions(
            state,
            cache_path=cache_path,
            offline_cache=bool(args.offline_cache),
            reuse_recent_secs=int(args.reuse_recent_cache or 0),
            refresh_all_enabled=bool(args.refresh_all_subs),
            write_shared_cache=not is_non_active_profile,
        )
        if subs and mode != "vps_only":
            raw_nodes, raw_by_sub = fetched_nodes, fetched_by_sub
        else:
            raw_nodes, raw_by_sub = [], {}
    else:
        raw_nodes, raw_by_sub = [], {}

    if raw_nodes and not bool(args.offline_cache) and os.environ.get("SHYTOKRYTO_SKIP_TCP_PROBE") != "1":
        reuse_liveness_secs = max(0, int(args.reuse_recent_cache or 0))
        liveness_cache_path = cache_path.parent / "liveness_cache.json"
        live_doc = {}
        if reuse_liveness_secs > 0 and liveness_cache_path.exists():
            try:
                loaded_live = json.loads(liveness_cache_path.read_text(encoding="utf-8"))
                if isinstance(loaded_live, dict):
                    live_doc = loaded_live
            except Exception:
                live_doc = {}

        def _safe_live_ts(entry) -> int:
            try:
                return int((entry or {}).get("ts") or 0) if isinstance(entry, dict) else 0
            except (TypeError, ValueError):
                return 0

        tcp_sig_items = sorted({
            f"{str(n.get('server') or '').strip().lower()}:{int(str(n.get('port') or '').strip())}"
            for n in raw_nodes
            if isinstance(n, dict)
            and not _is_non_tcp_probe_node(n)
            and str(n.get("server") or "").strip()
            and str(n.get("port") or "").strip().isdigit()
        })
        tcp_sig = hashlib.sha256("\n".join(tcp_sig_items).encode("utf-8")).hexdigest()[:24]
        cached_tcp_dead = None
        now_live_ts = int(time.time())
        tcp_sets = dict(live_doc.get("tcpSets") or {}) if isinstance(live_doc.get("tcpSets"), dict) else {}
        if reuse_liveness_secs > 0 and tcp_sig in tcp_sets and isinstance(tcp_sets[tcp_sig], dict):
            ent_tcp = tcp_sets[tcp_sig]
            live_age = now_live_ts - _safe_live_ts(ent_tcp)
            if 0 <= live_age <= reuse_liveness_secs:
                cached_tcp_dead = {
                    (str(x[0]).lower(), int(x[1]))
                    for x in (ent_tcp.get("dead") or [])
                    if isinstance(x, list) and len(x) == 2
                }

        dead_tcp_endpoints = cached_tcp_dead if cached_tcp_dead is not None else probe_nodes_tcp_liveness(raw_nodes)
        if dead_tcp_endpoints:
            demoted_cnt = 0
            for n in raw_nodes:
                if not isinstance(n, dict) or _is_non_tcp_probe_node(n):
                    continue
                srv = str(n.get("server") or "").strip().lower()
                try:
                    prt = int(n.get("port") or 0)
                except Exception:
                    continue
                if (srv, prt) in dead_tcp_endpoints:
                    n["_dead_tcp"] = True
                    demoted_cnt += 1
            if demoted_cnt:
                print(f"[INFO] TCP liveness: {demoted_cnt} unreachable node(s) demoted")
            for sub_lst in raw_by_sub.values():
                if not isinstance(sub_lst, list):
                    continue
                for n in sub_lst:
                    if not isinstance(n, dict) or n.get("_dead_tcp") or _is_non_tcp_probe_node(n):
                        continue
                    srv = str(n.get("server") or "").strip().lower()
                    try:
                        prt = int(n.get("port") or 0)
                    except Exception:
                        continue
                    if (srv, prt) in dead_tcp_endpoints:
                        n["_dead_tcp"] = True

        live_for_ws = [n for n in raw_nodes if isinstance(n, dict) and not n.get("_dead_tcp")]
        ws_sig_items = sorted({
            "|".join(str(part).lower() for part in parsed[0])
            for n in live_for_ws
            for parsed in [_ws_wl_target(n)]
            if parsed
        })
        ws_sig = hashlib.sha256("\n".join(ws_sig_items).encode("utf-8")).hexdigest()[:24]
        cached_ws_dead = None
        ws_sets = dict(live_doc.get("wsSets") or {}) if isinstance(live_doc.get("wsSets"), dict) else {}
        if reuse_liveness_secs > 0 and ws_sig in ws_sets and isinstance(ws_sets[ws_sig], dict):
            ent_ws = ws_sets[ws_sig]
            ws_age = now_live_ts - _safe_live_ts(ent_ws)
            if 0 <= ws_age <= reuse_liveness_secs:
                cached_ws_dead = {
                    (str(x[0]).lower(), int(x[1]), str(x[2]).lower(), str(x[3]), str(x[4]).lower())
                    for x in (ent_ws.get("dead") or [])
                    if isinstance(x, list) and len(x) == 5
                }

        dead_ws_wl = cached_ws_dead if cached_ws_dead is not None else probe_wl_ws_liveness(live_for_ws)
        if reuse_liveness_secs > 0 and (cached_tcp_dead is None or cached_ws_dead is None):
            try:
                max_keep_age = max(reuse_liveness_secs * 2, 3600)
                tcp_sets = {
                    k: v for k, v in tcp_sets.items()
                    if isinstance(v, dict) and 0 <= (now_live_ts - _safe_live_ts(v)) <= max_keep_age
                }
                ws_sets = {
                    k: v for k, v in ws_sets.items()
                    if isinstance(v, dict) and 0 <= (now_live_ts - _safe_live_ts(v)) <= max_keep_age
                }
                if cached_tcp_dead is None:
                    tcp_sets[tcp_sig] = {"ts": now_live_ts, "dead": [list(x) for x in sorted(dead_tcp_endpoints)]}
                if cached_ws_dead is None:
                    ws_sets[ws_sig] = {"ts": now_live_ts, "dead": [list(x) for x in sorted(dead_ws_wl)]}
                _atomic_write_json(
                    liveness_cache_path,
                    {
                        "updatedAt": now_live_ts,
                        "tcpSets": dict(sorted(tcp_sets.items(), key=lambda kv: _safe_live_ts(kv[1]))[-32:]),
                        "wsSets": dict(sorted(ws_sets.items(), key=lambda kv: _safe_live_ts(kv[1]))[-32:]),
                    },
                    indent=None,
                    mode=0o600,
                )
            except Exception:
                pass
        if dead_ws_wl:
            ws_demoted = 0
            for n in raw_nodes:
                parsed_ws = _ws_wl_target(n)
                if parsed_ws and parsed_ws[0] in dead_ws_wl and not n.get("_dead_tcp"):
                    n["_dead_tcp"] = True
                    ws_demoted += 1
            if ws_demoted:
                print(f"[INFO] WS БС liveness: {ws_demoted} HTTP-error/unreachable WS БС node(s) demoted")
            for sub_lst in raw_by_sub.values():
                if not isinstance(sub_lst, list):
                    continue
                for n in sub_lst:
                    if not isinstance(n, dict) or n.get("_dead_tcp"):
                        continue
                    parsed_ws = _ws_wl_target(n)
                    if parsed_ws and parsed_ws[0] in dead_ws_wl:
                        n["_dead_tcp"] = True

    def _output_mode(p: pathlib.Path) -> int:
        if is_mobile:
            try:
                resolved_s = str(p.resolve())
            except Exception:
                resolved_s = str(p)
            if resolved_s.startswith("/var/www/shytokryto/") or str(p).startswith("/var/www/shytokryto/"):
                return 0o644
        return 0o600

    has_vps_raw = bool(str(state.get("serverIp") or "").strip() and str(state.get("uuid") or "").strip() and str(state.get("publicKey") or "").strip())
    eff_mode = "vpn_only" if (mode == "vpn_only" or (mode in ("dual", "vps_only") and not has_vps_raw and bool(subs))) else mode
    degraded_no_nodes = bool(subs) and eff_mode == "vpn_only" and len(raw_nodes) == 0

    sb_skip_stats = {}
    mh_skip_stats = {}

    if out_path is not None:
        sb_cfg = build_singbox_config(
            state,
            raw_nodes,
            mobile=is_mobile,
            api_secret=api_secret,
            rules_dir=rules_dir,
            ios=bool(args.ios),
            emit_stats=sb_skip_stats,
        )
        _atomic_write_json(out_path, sb_cfg, indent=2, mode=_output_mode(out_path))
        print(f"[OK] Generated sing-box profile ({len(raw_nodes)} provider nodes, mobile={is_mobile}, ios={bool(args.ios)}) -> {out_path.name}")
        if is_mobile and (not args.ios) and (not args.out or out_path.name == "sing-box.json"):
            sb_ios_cfg = build_singbox_config(
                state,
                raw_nodes,
                mobile=True,
                api_secret=api_secret,
                rules_dir=rules_dir,
                ios=True,
            )
            ios_out_path = out_path.with_name("sing-box-ios.json")
            _atomic_write_json(ios_out_path, sb_ios_cfg, indent=2, mode=_output_mode(ios_out_path))
            print(f"[OK] Generated sing-box iOS profile (stack=system) -> {ios_out_path.name}")

    if mihomo_out_str:
        mh_path = pathlib.Path(mihomo_out_str).expanduser()
        mh_yaml = build_mihomo_config(
            state,
            raw_nodes_by_sub=raw_by_sub if subs else None,
            mobile=is_mobile,
            api_secret=api_secret,
            rules_dir=rules_dir,
            cache_path=cache_path,
            degraded_no_nodes=degraded_no_nodes,
            mihomo_rules_rel_prefix=(args.mihomo_rules_prefix or "./rules"),
            local_rules_only=bool(args.local_rules),
            ios=bool(args.ios),
            emit_stats=mh_skip_stats,
        )
        _atomic_write_text(mh_path, mh_yaml, mode=_output_mode(mh_path))
        print(f"[OK] Generated mihomo profile (mobile={is_mobile}, ios={bool(args.ios)}) -> {mh_path.name}")
        if is_mobile and (not args.ios) and (not args.out_mihomo or mh_path.name == "mihomo.yaml"):
            mh_ios_yaml = build_mihomo_config(
                state,
                raw_nodes_by_sub=raw_by_sub if subs else None,
                mobile=True,
                api_secret=api_secret,
                rules_dir=rules_dir,
                cache_path=cache_path,
                degraded_no_nodes=degraded_no_nodes,
                mihomo_rules_rel_prefix=(args.mihomo_rules_prefix or "./rules"),
                local_rules_only=bool(args.local_rules),
                ios=True,
            )
            mh_ios_path = mh_path.with_name("mihomo-ios.yaml")
            _atomic_write_text(mh_ios_path, mh_ios_yaml, mode=_output_mode(mh_ios_path))
            print(f"[OK] Generated mihomo iOS profile (stack=mips) -> {mh_ios_path.name}")

    if not is_non_active_profile and cache_path is not None:
        status_p = cache_path.parent / "provider_status.json"
        if status_p.exists():
            try:
                st_doc = json.loads(status_p.read_text(encoding="utf-8"))
                if isinstance(st_doc, dict):
                    eng_skip = {}
                    for eng_k, raw_es in (("singbox", sb_skip_stats), ("mihomo", mh_skip_stats)):
                        cleaned = {
                            str(rk): int(rv)
                            for rk, rv in (raw_es or {}).items()
                            if str(rk) and int(rv or 0) > 0
                        }
                        if cleaned:
                            eng_skip[eng_k] = dict(sorted(cleaned.items()))
                    if st_doc.get("engineSkipped") != eng_skip:
                        st_doc["engineSkipped"] = eng_skip
                        _atomic_write_json(status_p, st_doc, indent=2, mode=0o600)
            except Exception:
                pass

    if is_mobile:
        for _chk_out in (out_path, pathlib.Path(mihomo_out_str).expanduser() if mihomo_out_str else None):
            if _chk_out is not None:
                try:
                    _res_out = str(_chk_out.resolve())
                except Exception:
                    _res_out = str(_chk_out)
                if _res_out.startswith("/var/www/shytokryto/") or str(_chk_out).startswith("/var/www/shytokryto/"):
                    sync_caddy_profile_titles()
                    break

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
