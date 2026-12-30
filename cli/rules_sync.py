#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Clean rule-sets pipeline for shytokryto (macOS desktop + VPS mobile profiles).

Builds clean `.srs` (using `sing-box rule-set compile`) and `.yaml`/list rule-sets in:
  - Mac: `~/Library/Application Support/shytokryto/rules/`
  - VPS: `/var/www/shytokryto/rules/` (when `--out-dir` specified)

Key guarantees:
  1. Never includes IP-checker domains (`ipify`, `ifconfig`, `2ip`, etc.) in `ru-blocked` or country lists.
  2. Excludes banking / ERIP / gov domains (`raschet.by`, `gov.by`, etc.) from `by-blocked`.
  3. Includes curated `.az` banking/gov/telecom domains (`az-domains`) and CitizenLab `az-blocked` so zero
     personal `.az` domain lists are needed in Swift source defaults.
  4. Always ships embedded offline baseline lists so core boot succeeds with zero network access.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import csv
import hashlib
import io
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
import urllib.error
import urllib.parse
import urllib.request

_HERE = pathlib.Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

try:
    from _common import SUPPORT_DIR  # type: ignore
except ImportError:
    _SANDBOX_DIR = (os.environ.get("SHYTOKRYTO_SANDBOX_DIR") or "").strip()
    SUPPORT_DIR = (pathlib.Path(_SANDBOX_DIR) / "support") if _SANDBOX_DIR else (pathlib.Path.home() / "Library/Application Support/shytokryto")
DEFAULT_RULES_DIR = SUPPORT_DIR / "rules"
STATUS_FILE_NAME = "rules_status.json"

IP_CHECKER_BLOCKLIST = (
    "ipify.org",
    "ifconfig.me",
    "ifconfig.co",
    "icanhazip.com",
    "checkip.amazonaws.com",
    "ident.me",
    "2ip.ru",
    "2ip.io",
    "ipinfo.io",
    "ipleak.net",
    "browserleaks.com",
    "whoer.net",
    "whatismyipaddress.com",
)

RU_BLOCKED_BASELINE = [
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
    "youtube.com",
    "youtu.be",
    "googlevideo.com",
    "ytimg.com",
    "ggpht.com",
    "youtubei.googleapis.com",
    "instagram.com",
    "cdninstagram.com",
    "facebook.com",
    "fbcdn.net",
    "x.com",
    "twitter.com",
    "twimg.com",
    "discord.com",
    "discord.gg",
    "discordapp.com",
    "linkedin.com",
    "signal.org",
    "viber.com",
    "torproject.org",
]

BY_DOMAINS_BASELINE = [
    "by",
    "xn--90ais",
    "belavia.com",
    "bepaid.com",
    "beltelecom.com",
    "belarusbank.by",
    "raschet.by",
    "nbrb.by",
    "gov.by",
    "nalog.gov.by",
    "portal.gov.by",
    "pravo.by",
    "nces.by",
    "belpost.by",
    "alfabank.by",
    "priorbank.by",
    "mtbank.by",
    "bnb.by",
    "belapb.by",
    "belinvestbank.by",
    "belgazprombank.by",
    "belveb.by",
    "sber-bank.by",
    "vtb.by",
    "bankdabrabyt.by",
    "paritetbank.by",
    "statusbank.by",
    "technobank.by",
    "bsb.by",
    "zepterbank.by",
    "rbank.by",
    "bta.by",
    "neobank.by",
    "bepaid.by",
    "webpay.by",
    "assist.by",
    "oplati.by",
    "imbanking.by",
    "cardcenter.by",
    "bpc.by",
    "beltelecom.by",
    "rw.by",
    "mts.by",
    "a1.by",
    "life.com.by",
    "cosmos-telecom.by",
    "21vek.by",
    "onliner.by",
    "kufar.by",
    "5element.by",
    "e-dostavka.by",
    "edostavka.by",
    "emall.by",
    "av.by",
    "realt.by",
    "deal.by",
    "ticketpro.by",
    "kvitki.by",
    "relax.by",
    "wildberries.by",
    "ozon.by",
    "yandex.by",
]

BY_BLOCKED_BASELINE = [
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

BY_BANK_GOV_SAFE = (
    "raschet.by", "gov.by", "portal.gov.by", "nbrb.by", "nalog.gov.by", "nces.by", "belpost.by",
    "belarusbank.by", "alfabank.by", "priorbank.by", "mtbank.by", "belgazprombank.by", "belveb.by",
    "sber-bank.by", "vtb.by", "bankdabrabyt.by", "paritetbank.by", "statusbank.by", "technobank.by",
    "bsb.by", "zepterbank.by", "rbank.by", "bta.by", "neobank.by", "webpay.by", "assist.by",
    "oplati.by", "imbanking.by", "cardcenter.by", "bpc.by",
    "beltelecom.by", "beltelecom.com", "mts.by", "a1.by", "life.com.by", "cosmos-telecom.by",
    "5element.by", "belarus.by", "pravo.by", "21vek.by", "onliner.by", "kufar.by",
    "e-dostavka.by", "edostavka.by", "emall.by", "av.by", "realt.by", "deal.by",
    "belavia.com", "rw.by", "bnb.by", "belapb.by", "belinvestbank.by", "bepaid.by", "bepaid.com",
    "wildberries.by", "ozon.by", "yandex.by",
    "gov.ua", "gov.lv", "wiktionary.org", "wikipedia.org",
    "ru", "su", "xn--p1ai",
)
AZ_SAFE_EXCLUDE = (
    "abb-bank.az", "kapitalbank.az", "birbank.az", "pashabank.az", "leobank.az", "unibank.az", "ubank.az", "m10.az",
    "rabitabank.com", "rabitabank.az", "yelo.az", "expressbank.az", "atb.az", "accessbank.az", "bankrespublika.az",
    "neo.az", "bankofbaku.com", "turanbank.az", "xalqbank.az", "ibar.az", "premiumbank.az", "afb.az", "vtb.az", "ziraatbank.az",
    "azericard.com", "millikart.az", "million.az", "emanat.az", "hesab.az", "goldenpay.az", "epul.az", "e-pul.az", "portmanat.az",
    "gov.az", "asan.gov.az", "mygov.az", "e-gov.az", "taxes.gov.az", "e-taxes.gov.az", "customs.gov.az", "e-customs.gov.az",
    "e-social.az", "dim.gov.az", "azerpost.az", "azal.az", "flyazal.com", "butaairways.az", "ady.az", "bakikart.az",
    "azerishig.az", "azeriqaz.az", "azersu.az",
    "bakcell.com", "azercell.com", "nar.az", "citynet.az", "katv1.az", "aztelekom.az", "baktelecom.az", "delta-telecom.net",
    "aztv.az", "apa.az", "report.az", "trend.az", "oxu.az", "baku.ws", "baku.tv", "1news.az", "day.az",
    "haqqin.az", "minval.az", "caliber.az", "azernews.az",
    "turbo.az", "tap.az", "bina.az", "boss.az", "lalafo.az", "umico.az", "birmarket.az", "ozio.az", "arazmarket.az",
    "bravosupermarket.az", "neptun.az", "bazarstore.az", "kontakt.az", "irshad.az", "bakuelectronics.az", "soliton.az",
    "iticket.az", "parkcinema.az", "cinemaplus.az",
    "gov.ua", "gov.lv", "wiktionary.org", "wikipedia.org",
    "ru", "su", "xn--p1ai",
)
CITIZENLAB_BLOCKED_CATEGORIES = {
    "NEWS", "HUMR", "POLR", "MMED", "COMT", "ANON", "PROV", "SNS", "MILX", "GMB", "PORN", "XED", "LGBT", "REL",
}

AZ_DOMAINS_BASELINE = [
    "az",
    "abb-bank.az",
    "kapitalbank.az",
    "birbank.az",
    "pashabank.az",
    "leobank.az",
    "unibank.az",
    "ubank.az",
    "m10.az",
    "rabitabank.com",
    "rabitabank.az",
    "yelo.az",
    "expressbank.az",
    "atb.az",
    "accessbank.az",
    "bankrespublika.az",
    "neo.az",
    "bankofbaku.com",
    "turanbank.az",
    "xalqbank.az",
    "ibar.az",
    "premiumbank.az",
    "afb.az",
    "vtb.az",
    "ziraatbank.az",
    "azericard.com",
    "millikart.az",
    "million.az",
    "emanat.az",
    "hesab.az",
    "goldenpay.az",
    "epul.az",
    "e-pul.az",
    "portmanat.az",
    "gov.az",
    "asan.gov.az",
    "mygov.az",
    "e-gov.az",
    "taxes.gov.az",
    "e-taxes.gov.az",
    "customs.gov.az",
    "e-customs.gov.az",
    "e-social.az",
    "dim.gov.az",
    "azerpost.az",
    "azal.az",
    "flyazal.com",
    "butaairways.az",
    "ady.az",
    "bakikart.az",
    "azerishig.az",
    "azeriqaz.az",
    "azersu.az",
    "bakcell.com",
    "azercell.com",
    "nar.az",
    "citynet.az",
    "katv1.az",
    "aztelekom.az",
    "baktelecom.az",
    "delta-telecom.net",
    "aztv.az",
    "apa.az",
    "report.az",
    "trend.az",
    "oxu.az",
    "baku.ws",
    "baku.tv",
    "1news.az",
    "day.az",
    "haqqin.az",
    "minval.az",
    "caliber.az",
    "azernews.az",
    "turbo.az",
    "tap.az",
    "bina.az",
    "boss.az",
    "lalafo.az",
    "umico.az",
    "birmarket.az",
    "ozio.az",
    "arazmarket.az",
    "bravosupermarket.az",
    "neptun.az",
    "bazarstore.az",
    "kontakt.az",
    "irshad.az",
    "bakuelectronics.az",
    "soliton.az",
    "iticket.az",
    "parkcinema.az",
    "cinemaplus.az",
]

AZ_BLOCKED_BASELINE = [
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

DOMAIN_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+$")
TLD_RE = re.compile(r"^(?:[a-z]{2,24}|xn--[a-z0-9-]{2,59})$")

REMOTE_SOURCES = {
    "ru-blocked": {
        "kind": "refilter_lst",
        "url": "https://raw.githubusercontent.com/1andrevich/Re-filter-lists/main/domains_all.lst",
        "baseline": RU_BLOCKED_BASELINE,
    },
    "ru-blocked-ip": {
        "kind": "binary_file",
        "filename": "ru-blocked-ip.srs",
        "url": "https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/srs/re-filter.srs",
    },
    "ru-blocked-ip-mrs": {
        "kind": "binary_file",
        "filename": "ru-blocked-ip.mrs",
        "url": "https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/mrs/re-filter.mrs",
    },
    "by-blocked": {
        "kind": "citizenlab_csv",
        "url": "https://raw.githubusercontent.com/citizenlab/test-lists/master/lists/by.csv",
        "baseline": BY_BLOCKED_BASELINE,
    },
    "az-blocked": {
        "kind": "citizenlab_csv",
        "url": "https://raw.githubusercontent.com/citizenlab/test-lists/master/lists/az.csv",
        "baseline": AZ_BLOCKED_BASELINE,
    },
    "geoip-ru": {
        "kind": "binary_file",
        "filename": "geoip-ru.srs",
        "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-ru.srs",
    },
    "geosite-ru": {
        "kind": "binary_file",
        "filename": "geosite-ru.srs",
        "url": "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ru.srs",
    },
    "geoip-by": {
        "kind": "binary_file",
        "filename": "geoip-by.srs",
        "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-by.srs",
    },
    "geoip-az": {
        "kind": "binary_file",
        "filename": "geoip-az.srs",
        "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-az.srs",
    },
    "category-ru-mrs": {
        "kind": "binary_file",
        "filename": "category-ru.mrs",
        "url": "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ru.mrs",
    },
    "geoip-ru-mrs": {
        "kind": "binary_file",
        "filename": "geoip-ru.mrs",
        "url": "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/ru.mrs",
    },
    "geoip-by-mrs": {
        "kind": "binary_file",
        "filename": "geoip-by.mrs",
        "url": "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/by.mrs",
    },
    "geoip-az-mrs": {
        "kind": "binary_file",
        "filename": "geoip-az.mrs",
        "url": "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/az.mrs",
    },
}

# Strictly separated per-country multi-source GeoIP pipelines (MaxMind + GeoFeed/Whois/ASN + DB-IP Lite + RU Yandex ASN)
MULTI_GEOIP_SOURCES = {
    "ru": {
        "min_networks": 5000,
        "urls": [
            "https://raw.githubusercontent.com/Loyalsoldier/geoip/release/text/ru.txt",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/geo-whois-asn-country-ipv4/ru.lst",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/dbip-country-ipv4/ru.lst",
            "https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/text/yandex.txt",
        ],
    },
    "by": {
        "min_networks": 200,
        "urls": [
            "https://raw.githubusercontent.com/Loyalsoldier/geoip/release/text/by.txt",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/geo-whois-asn-country-ipv4/by.lst",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/dbip-country-ipv4/by.lst",
        ],
    },
    "az": {
        "min_networks": 200,
        "urls": [
            "https://raw.githubusercontent.com/Loyalsoldier/geoip/release/text/az.txt",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/geo-whois-asn-country-ipv4/az.lst",
            "https://raw.githubusercontent.com/hydraponique/countrydb/main/output/dbip-country-ipv4/az.lst",
        ],
    },
}

_RFC5737_NETS = (
    ipaddress.ip_network("192.0.2.0/24"),
    ipaddress.ip_network("198.51.100.0/24"),
    ipaddress.ip_network("203.0.113.0/24"),
)


def _find_singbox() -> str:
    for c in (shutil.which("sing-box"), "/opt/homebrew/bin/sing-box", "/usr/local/bin/sing-box"):
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return ""


def _find_mihomo() -> str:
    for c in (shutil.which("mihomo"), "/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo"):
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return ""


def _has_local_proxy() -> bool:
    try:
        with socket.create_connection(("127.0.0.1", 7890), timeout=0.3):
            return True
    except Exception:
        return False


def _jsdelivr_mirror_url(url: str) -> str | None:
    """Convert raw.githubusercontent.com/<org>/<repo>/<branch>/<path> into cdn.jsdelivr.net mirror URL."""
    m = re.match(r"^https://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$", str(url or "").strip())
    if not m:
        return None
    org, repo, branch, rel = m.groups()
    return f"https://cdn.jsdelivr.net/gh/{org}/{repo}@{branch}/{rel}"


def _http_fetch(url: str, etag: str = "", timeout: int = 12, use_proxy: bool = None):
    ctx = ssl.create_default_context()

    def _do(fetch_url: str, proxy_url: str = "", send_etag: bool = True):
        handlers = [urllib.request.HTTPSHandler(context=ctx)]
        if proxy_url:
            handlers.insert(0, urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url}))
        opener = urllib.request.build_opener(*handlers)
        headers = {"User-Agent": "shytokryto-rules/0.1"}
        if send_etag and etag:
            headers["If-None-Match"] = etag
        req = urllib.request.Request(fetch_url, headers=headers)
        with opener.open(req, timeout=timeout) as resp:
            return resp.status, dict(resp.headers), resp.read()

    if use_proxy is None:
        use_proxy = _has_local_proxy()
    candidates = [(url, True)]
    mirror = _jsdelivr_mirror_url(url)
    if mirror:
        candidates.append((mirror, False))

    for cand_url, allow_etag in candidates:
        if use_proxy:
            try:
                return _do(cand_url, "http://127.0.0.1:7890", allow_etag)
            except urllib.error.HTTPError as he:
                if he.code == 304:
                    return 304, {}, b""
            except Exception:
                pass
        try:
            return _do(cand_url, "", allow_etag)
        except urllib.error.HTTPError as he:
            if he.code == 304:
                return 304, {}, b""
        except Exception:
            pass
    return 0, {}, b""


def _is_clean_domain(host: str, strip_list=IP_CHECKER_BLOCKLIST, allow_tlds: bool = False) -> bool:
    h = host.strip().lower().lstrip(".")
    if not h:
        return False
    if not (DOMAIN_RE.fullmatch(h) or (allow_tlds and TLD_RE.fullmatch(h))):
        return False
    for blocked in strip_list:
        if h == blocked or h.endswith("." + blocked):
            return False
    return True


def _is_valid_ruleset_binary(fname: str, raw: bytes) -> bool:
    if not raw or len(raw) < 4:
        return False
    if fname.endswith(".srs"):
        return raw[:3] == b"SRS" and raw[3] in (1, 2, 3, 4)
    if fname.endswith(".mrs"):
        return raw[:4] == b"\x28\xb5\x2f\xfd"
    return True


def _filter_clean_baseline(baseline: list, exclude_suffixes=(), exclude_ru_tlds: bool = False, allow_tlds: bool = False) -> list:
    out = set()
    for d in baseline:
        ds = str(d or "").strip().lower().lstrip(".")
        if not _is_clean_domain(ds, allow_tlds=allow_tlds):
            continue
        if exclude_ru_tlds and ds.endswith((".ru", ".su", ".xn--p1ai")):
            continue
        if exclude_suffixes and any(ds == s or ds.endswith("." + s) for s in exclude_suffixes):
            continue
        out.add(ds)
    return sorted(out)


def _extract_ru_blocked_checked(raw_bytes: bytes):
    remote_domains = set()
    text = raw_bytes.decode("utf-8", errors="ignore")
    for line in text.splitlines():
        d = line.strip().lower().lstrip(".")
        if not d or d.startswith("#"):
            continue
        if not (d.endswith(".ru") or d.endswith(".su") or d.endswith(".xn--p1ai")):
            continue
        if _is_clean_domain(d):
            remote_domains.add(d)
    if not remote_domains:
        return None, 0
    base_clean = set(_filter_clean_baseline(RU_BLOCKED_BASELINE))
    return sorted(base_clean | remote_domains), len(remote_domains)


def _extract_citizenlab_checked(raw_bytes: bytes, baseline: list, exclude_suffixes=(), allowed_tlds=()):
    text = raw_bytes.decode("utf-8", errors="ignore")
    reader = csv.DictReader(io.StringIO(text))
    fields = {str(f).strip() for f in (reader.fieldnames or []) if f}
    if "url" not in fields or "category_code" not in fields:
        return None, 0
    remote_domains = set()
    for row in reader:
        cat = str(row.get("category_code") or "").strip().upper()
        if not cat or cat not in CITIZENLAB_BLOCKED_CATEGORIES:
            continue
        raw_url = str(row.get("url") or "").strip()
        if not raw_url:
            continue
        host = urllib.parse.urlsplit(raw_url).hostname or ""
        host = host.lower().strip(".")
        if host.startswith("www.") and len(host) > 4:
            host = host[4:]
        if not _is_clean_domain(host):
            continue
        if host.endswith((".ru", ".su", ".xn--p1ai")):
            continue
        if any(host == s or host.endswith("." + s) for s in exclude_suffixes):
            continue
        if allowed_tlds and not any(host.endswith(t) for t in allowed_tlds):
            continue
        remote_domains.add(host)
    if not remote_domains:
        return None, 0
    base_clean = set(_filter_clean_baseline(baseline, exclude_suffixes=exclude_suffixes, exclude_ru_tlds=True))
    return sorted(base_clean | remote_domains), len(remote_domains)


def _write_private(path: pathlib.Path, data: bytes, mode: int = 0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name("." + path.name + f".{os.getpid()}.tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    try:
        view = memoryview(data)
        while view:
            n = os.write(fd, view)
            if n <= 0:
                raise OSError("short write")
            view = view[n:]
        os.fchmod(fd, mode)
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
    path.chmod(mode)


def _compile_domain_srs(tag: str, domains: list, out_dir: pathlib.Path, sb_bin: str, mh_bin: str, file_mode: int) -> dict:
    src_obj = {"version": 3, "rules": [{"domain_suffix": sorted(set(domains))}]}
    json_path = out_dir / f"{tag}.json"
    srs_path = out_dir / f"{tag}.srs"
    yaml_path = out_dir / f"{tag}.yaml"
    mrs_path = out_dir / f"{tag}.mrs"

    json_bytes = (json.dumps(src_obj, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    try:
        json_changed = (not json_path.exists()) or (json_path.read_bytes() != json_bytes)
    except Exception:
        json_changed = True
    _write_private(json_path, json_bytes, mode=file_mode)

    yaml_lines = ["payload:"] + [f"  - '+.{d}'" for d in src_obj["rules"][0]["domain_suffix"]]
    yaml_bytes = ("\n".join(yaml_lines) + "\n").encode("utf-8")
    try:
        yaml_changed = (not yaml_path.exists()) or (yaml_path.read_bytes() != yaml_bytes)
    except Exception:
        yaml_changed = True
    _write_private(yaml_path, yaml_bytes, mode=file_mode)

    compiled_ok = False
    if sb_bin:
        tmp_srs = out_dir / f".{tag}.srs.{os.getpid()}.tmp"
        try:
            r = subprocess.run([sb_bin, "rule-set", "compile", str(json_path), "-o", str(tmp_srs)], capture_output=True, text=True, timeout=30)
            if r.returncode == 0 and tmp_srs.exists() and _is_valid_ruleset_binary(srs_path.name, tmp_srs.read_bytes()):
                tmp_srs.chmod(file_mode)
                os.replace(tmp_srs, srs_path)
                compiled_ok = True
            else:
                tmp_srs.unlink(missing_ok=True)
        except Exception:
            tmp_srs.unlink(missing_ok=True)

    compiled_mrs = False
    if mh_bin:
        tmp_mrs = out_dir / f".{tag}.mrs.{os.getpid()}.tmp"
        try:
            rm = subprocess.run([mh_bin, "convert-ruleset", "domain", "yaml", str(yaml_path), str(tmp_mrs)], capture_output=True, text=True, timeout=30)
            if rm.returncode == 0 and tmp_mrs.exists() and _is_valid_ruleset_binary(mrs_path.name, tmp_mrs.read_bytes()):
                tmp_mrs.chmod(file_mode)
                os.replace(tmp_mrs, mrs_path)
                compiled_mrs = True
            else:
                tmp_mrs.unlink(missing_ok=True)
        except Exception:
            tmp_mrs.unlink(missing_ok=True)

    if sb_bin and json_changed and not compiled_ok:
        srs_path.unlink(missing_ok=True)
    if mh_bin and yaml_changed and not compiled_mrs:
        mrs_path.unlink(missing_ok=True)

    sha = hashlib.sha256((srs_path.read_bytes() if srs_path.exists() else json_bytes)).hexdigest()
    return {
        "count": len(src_obj["rules"][0]["domain_suffix"]),
        "compiledSrs": bool(compiled_ok),
        "compiledMrs": bool(compiled_mrs),
        "sha256": sha[:16],
        "updatedAt": int(time.time()),
    }


def _parse_and_collapse_cidrs(raw_blobs: list) -> list:
    """Parse CIDR/IP text blobs, strip private/reserved/test ranges, and collapse IPv4 & IPv6."""
    v4 = []
    v6 = []
    for blob in raw_blobs:
        text = blob.decode("utf-8", errors="ignore") if isinstance(blob, (bytes, bytearray)) else str(blob or "")
        for line in text.splitlines():
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            try:
                net = ipaddress.ip_network(s, strict=False)
            except Exception:
                continue
            if (
                not net.is_global
                or net.is_private
                or net.is_loopback
                or net.is_link_local
                or net.is_multicast
                or net.is_reserved
                or net.is_unspecified
            ):
                continue
            if net.version == 4 and any(net.overlaps(t) for t in _RFC5737_NETS):
                continue
            (v4 if net.version == 4 else v6).append(net)
    return [str(n) for n in ipaddress.collapse_addresses(v4)] + [str(n) for n in ipaddress.collapse_addresses(v6)]


def _compile_ipcidr_ruleset(tag: str, cidrs: list, out_dir: pathlib.Path, sb_bin: str, mh_bin: str, file_mode: int) -> dict:
    """Compile collapsed IPv4/IPv6 CIDRs into atomic .srs and .mrs files without keeping bulky text artifacts."""
    srs_path = out_dir / f"{tag}.srs"
    mrs_path = out_dir / f"{tag}.mrs"
    tmp_json = out_dir / f".{tag}.{os.getpid()}.tmp.json"
    tmp_yaml = out_dir / f".{tag}.{os.getpid()}.tmp.yaml"
    tmp_srs = out_dir / f".{tag}.srs.{os.getpid()}.tmp"
    tmp_mrs = out_dir / f".{tag}.mrs.{os.getpid()}.tmp"

    compiled_srs = False
    compiled_mrs = False
    srs_bytes_len = 0
    mrs_bytes_len = 0
    srs_sha = ""
    mrs_sha = ""
    try:
        if sb_bin:
            tmp_json.write_text(json.dumps({"version": 3, "rules": [{"ip_cidr": cidrs}]}), encoding="utf-8")
            r = subprocess.run([sb_bin, "rule-set", "compile", str(tmp_json), "-o", str(tmp_srs)], capture_output=True, text=True, timeout=45)
            if r.returncode == 0 and tmp_srs.exists():
                raw_s = tmp_srs.read_bytes()
                if _is_valid_ruleset_binary(srs_path.name, raw_s):
                    tmp_srs.chmod(file_mode)
                    os.replace(tmp_srs, srs_path)
                    compiled_srs = True
                    srs_bytes_len = len(raw_s)
                    srs_sha = hashlib.sha256(raw_s).hexdigest()[:16]
        if mh_bin:
            tmp_yaml.write_text("payload:\n" + "".join(f"  - '{c}'\n" for c in cidrs), encoding="utf-8")
            rm = subprocess.run([mh_bin, "convert-ruleset", "ipcidr", "yaml", str(tmp_yaml), str(tmp_mrs)], capture_output=True, text=True, timeout=45)
            if rm.returncode == 0 and tmp_mrs.exists():
                raw_m = tmp_mrs.read_bytes()
                if _is_valid_ruleset_binary(mrs_path.name, raw_m):
                    tmp_mrs.chmod(file_mode)
                    os.replace(tmp_mrs, mrs_path)
                    compiled_mrs = True
                    mrs_bytes_len = len(raw_m)
                    mrs_sha = hashlib.sha256(raw_m).hexdigest()[:16]
    finally:
        for fp in (tmp_json, tmp_yaml, tmp_srs, tmp_mrs):
            try:
                fp.unlink(missing_ok=True)
            except Exception:
                pass

    return {
        "count": len(cidrs),
        "compiledSrs": compiled_srs,
        "compiledMrs": compiled_mrs,
        "srsBytes": srs_bytes_len,
        "mrsBytes": mrs_bytes_len,
        "srsSha256": srs_sha,
        "mrsSha256": mrs_sha,
        "updatedAt": int(time.time()),
    }


def sync_rules(out_dir: pathlib.Path, status_path: pathlib.Path, force: bool = False, offline: bool = False, file_mode: int = 0o600) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    if file_mode == 0o600:
        out_dir.chmod(0o700)
    else:
        out_dir.chmod(0o755)

    sb_bin = _find_singbox()
    mh_bin = _find_mihomo()
    prev_status = {}
    if status_path.exists():
        try:
            prev_status = json.loads(status_path.read_text(encoding="utf-8"))
        except Exception:
            prev_status = {}
    prev_sets = prev_status.get("sets") if isinstance(prev_status.get("sets"), dict) else {}

    sets_info = dict(prev_sets)
    any_updated = False
    online_ok_count = 0

    # Always write local curated baselines first so desktop & mobile work offline immediately
    for tag, baseline in (("by-domains", BY_DOMAINS_BASELINE), ("az-domains", AZ_DOMAINS_BASELINE)):
        clean_bl = _filter_clean_baseline(baseline, allow_tlds=True)
        bl_hash = hashlib.sha256(
            json.dumps({"baseline": clean_bl, "ip_checkers": sorted(set(IP_CHECKER_BLOCKLIST))}, sort_keys=True).encode("utf-8")
        ).hexdigest()[:16]
        cur_bl_meta = dict(sets_info.get(tag) or {})
        need_build = (
            force
            or cur_bl_meta.get("baselineSha256") != bl_hash
            or not (out_dir / f"{tag}.json").exists()
            or not (out_dir / f"{tag}.yaml").exists()
            or (bool(sb_bin) and not (out_dir / f"{tag}.srs").exists())
            or (bool(mh_bin) and not (out_dir / f"{tag}.mrs").exists())
        )
        if need_build:
            meta = _compile_domain_srs(tag, clean_bl, out_dir, sb_bin, mh_bin, file_mode)
            compile_failed = (bool(sb_bin) and not meta.get("compiledSrs")) or (bool(mh_bin) and not meta.get("compiledMrs"))
            sets_info[tag] = {
                **cur_bl_meta,
                **meta,
                "baselineSha256": cur_bl_meta.get("baselineSha256", "") if compile_failed else bl_hash,
                "source": "builtin",
            }

    fetched_remote = {}
    fetched_multi_geoip = {}
    if not offline:
        proxy_avail = _has_local_proxy()
        fetch_jobs = {}
        multi_jobs = {}
        skip_multi_tags = set()
        for _cc in MULTI_GEOIP_SOURCES:
            if sb_bin:
                skip_multi_tags.add(f"geoip-{_cc}")
            if mh_bin:
                skip_multi_tags.add(f"geoip-{_cc}-mrs")
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            for tag, spec in REMOTE_SOURCES.items():
                if tag in skip_multi_tags:
                    continue
                cur_meta = dict(sets_info.get(tag) or {})
                etag = "" if force else str(cur_meta.get("etag") or "")
                kind = spec["kind"]
                if kind in ("refilter_lst", "citizenlab_csv"):
                    excl = BY_BANK_GOV_SAFE if tag == "by-blocked" else (AZ_SAFE_EXCLUDE if tag == "az-blocked" else ())
                    allowed_tlds = (".by", ".xn--90ais") if tag == "by-blocked" else ((".az",) if tag == "az-blocked" else ())
                    bl_payload = {
                        "baseline": sorted(set(spec["baseline"])),
                        "excl": sorted(set(excl)),
                        "allowed_tlds": list(allowed_tlds),
                        "ip_checkers": sorted(set(IP_CHECKER_BLOCKLIST)),
                        "categories": sorted(CITIZENLAB_BLOCKED_CATEGORIES) if kind == "citizenlab_csv" else [],
                    }
                    bl_hash = hashlib.sha256(json.dumps(bl_payload, sort_keys=True).encode("utf-8")).hexdigest()[:16]
                    bl_changed = cur_meta.get("baselineSha256") != bl_hash
                    req_etag = etag if ((out_dir / f"{tag}.json").exists() and not bl_changed) else ""
                    fetch_jobs[tag] = pool.submit(_http_fetch, spec["url"], req_etag, 12, proxy_avail)
                elif kind == "binary_file":
                    fname = spec.get("filename") or f"{tag}.srs"
                    target = out_dir / fname
                    fetch_jobs[tag] = pool.submit(_http_fetch, spec["url"], etag if target.exists() else "", 12, proxy_avail)
            if sb_bin or mh_bin:
                for cc, mspec in MULTI_GEOIP_SOURCES.items():
                    multi_jobs[cc] = [
                        pool.submit(_http_fetch, u, "", 15, proxy_avail)
                        for u in mspec["urls"]
                    ]
            for tag, fut in fetch_jobs.items():
                fetched_remote[tag] = fut.result()
            for cc, futs in multi_jobs.items():
                fetched_multi_geoip[cc] = [f.result() for f in futs]

    multi_compiled = set()
    if not offline and (sb_bin or mh_bin):
        now_geo = int(time.time())
        for cc, mspec in MULTI_GEOIP_SOURCES.items():
            results = fetched_multi_geoip.get(cc) or []
            ok_blobs = [raw for code, _hdrs, raw in results if code == 200 and raw]
            maxmind_ok = bool(results and results[0][0] == 200 and results[0][2])
            if not ok_blobs or (len(ok_blobs) < 2 and not maxmind_ok):
                continue
            collapsed = _parse_and_collapse_cidrs(ok_blobs)
            if len(collapsed) < int(mspec.get("min_networks") or 0):
                continue
            geo_tag = f"geoip-{cc}"
            cmeta = _compile_ipcidr_ruleset(geo_tag, collapsed, out_dir, sb_bin, mh_bin, file_mode)
            if cmeta.get("compiledSrs"):
                multi_compiled.add(geo_tag)
                cur_srs = dict(sets_info.get(geo_tag) or {})
                sets_info[geo_tag] = {
                    **cur_srs,
                    "etag": "",
                    "sha256": cmeta["srsSha256"],
                    "bytes": cmeta["srsBytes"],
                    "count": cmeta["count"],
                    "sourcesOk": len(ok_blobs),
                    "updatedAt": now_geo,
                    "checkedAt": now_geo,
                    "source": "remote-multi",
                }
                any_updated = True
                online_ok_count += 1
            if cmeta.get("compiledMrs"):
                mrs_tag = f"{geo_tag}-mrs"
                multi_compiled.add(mrs_tag)
                cur_mrs = dict(sets_info.get(mrs_tag) or {})
                sets_info[mrs_tag] = {
                    **cur_mrs,
                    "etag": "",
                    "sha256": cmeta["mrsSha256"],
                    "bytes": cmeta["mrsBytes"],
                    "count": cmeta["count"],
                    "sourcesOk": len(ok_blobs),
                    "updatedAt": now_geo,
                    "checkedAt": now_geo,
                    "source": "remote-multi",
                }
                any_updated = True
                online_ok_count += 1
        missing_multi = sorted(skip_multi_tags - multi_compiled)
        if missing_multi:
            with concurrent.futures.ThreadPoolExecutor(max_workers=len(missing_multi)) as fb_pool:
                fb_jobs = {}
                for tag in missing_multi:
                    spec = REMOTE_SOURCES[tag]
                    cur_meta = dict(sets_info.get(tag) or {})
                    etag = "" if force else str(cur_meta.get("etag") or "")
                    fname = spec.get("filename") or f"{tag}.srs"
                    target = out_dir / fname
                    fb_jobs[tag] = fb_pool.submit(_http_fetch, spec["url"], etag if target.exists() else "", 12, proxy_avail)
                for tag, fut in fb_jobs.items():
                    fetched_remote[tag] = fut.result()

    for tag, spec in REMOTE_SOURCES.items():
        cur_meta = dict(sets_info.get(tag) or {})
        etag = "" if force else str(cur_meta.get("etag") or "")
        kind = spec["kind"]

        if kind in ("refilter_lst", "citizenlab_csv"):
            excl = BY_BANK_GOV_SAFE if tag == "by-blocked" else (AZ_SAFE_EXCLUDE if tag == "az-blocked" else ())
            allowed_tlds = (".by", ".xn--90ais") if tag == "by-blocked" else ((".az",) if tag == "az-blocked" else ())
            domains = _filter_clean_baseline(
                spec["baseline"],
                exclude_suffixes=excl,
                exclude_ru_tlds=(kind == "citizenlab_csv"),
            )
            bl_payload = {
                "baseline": sorted(set(spec["baseline"])),
                "excl": sorted(set(excl)),
                "allowed_tlds": list(allowed_tlds),
                "ip_checkers": sorted(set(IP_CHECKER_BLOCKLIST)),
                "categories": sorted(CITIZENLAB_BLOCKED_CATEGORIES) if kind == "citizenlab_csv" else [],
            }
            bl_hash = hashlib.sha256(json.dumps(bl_payload, sort_keys=True).encode("utf-8")).hexdigest()[:16]
            bl_changed = cur_meta.get("baselineSha256") != bl_hash
            src_state = str(cur_meta.get("source") or "baseline") if offline else "baseline"
            has_compiled = (
                (out_dir / f"{tag}.json").exists()
                and (out_dir / f"{tag}.yaml").exists()
                and (not sb_bin or (out_dir / f"{tag}.srs").exists())
                and (not mh_bin or (out_dir / f"{tag}.mrs").exists())
            )
            fresh_200 = False
            candidate_etag = etag
            if not offline:
                code, hdrs, raw = fetched_remote.get(tag, (0, {}, b""))
                if code == 200 and raw:
                    if kind == "refilter_lst":
                        ext_domains, remote_cnt = _extract_ru_blocked_checked(raw)
                    else:
                        ext_domains, remote_cnt = _extract_citizenlab_checked(raw, spec["baseline"], exclude_suffixes=excl, allowed_tlds=allowed_tlds)
                    if ext_domains is not None and remote_cnt > 0:
                        domains = ext_domains
                        candidate_etag = hdrs.get("ETag") or hdrs.get("etag") or etag
                        src_state = "remote"
                        fresh_200 = True
                        any_updated = True
                        online_ok_count += 1
                elif code == 304 and has_compiled and not bl_changed:
                    cur_meta["checkedAt"] = int(time.time())
                    sets_info[tag] = cur_meta
                    online_ok_count += 1
                    continue
                elif code == 304:
                    cur_meta["checkedAt"] = int(time.time())
                    src_state = str(cur_meta.get("source") or "remote")
                    online_ok_count += 1
                if (not fresh_200) and code != 304 and has_compiled and cur_meta.get("source") == "remote" and not bl_changed:
                    continue
            need_compile = force or fresh_200 or (not has_compiled) or bl_changed
            if need_compile:
                if (not fresh_200) and (out_dir / f"{tag}.json").exists():
                    try:
                        prev_obj = json.loads((out_dir / f"{tag}.json").read_text(encoding="utf-8"))
                        existing_list = (prev_obj.get("rules") or [{}])[0].get("domain_suffix") or []
                        base_set = set(domains)
                        if existing_list:
                            kept = {
                                ds
                                for ds in (str(d).strip().lower().lstrip(".") for d in existing_list)
                                if _is_clean_domain(ds)
                                and not any(ds == s or ds.endswith("." + s) for s in excl)
                                and (kind != "citizenlab_csv" or not ds.endswith((".ru", ".su", ".xn--p1ai")))
                                and (ds in base_set or not allowed_tlds or any(ds.endswith(t) for t in allowed_tlds))
                            }
                            if kept:
                                domains = sorted(base_set | kept)
                    except Exception:
                        pass
                meta = _compile_domain_srs(tag, domains, out_dir, sb_bin, mh_bin, file_mode)
                compile_failed = (bool(sb_bin) and not meta.get("compiledSrs")) or (bool(mh_bin) and not meta.get("compiledMrs"))
                out_meta = {
                    **cur_meta,
                    **meta,
                    "baselineSha256": cur_meta.get("baselineSha256", "") if compile_failed else bl_hash,
                    "source": src_state if (src_state == "remote" or offline) else ("remote" if cur_meta.get("source") == "remote" and (out_dir / f"{tag}.json").exists() else "baseline"),
                }
                if fresh_200 and not compile_failed:
                    out_meta["etag"] = candidate_etag
                elif compile_failed:
                    out_meta["etag"] = etag
                sets_info[tag] = out_meta
        elif kind == "binary_file":
            if tag in multi_compiled:
                continue
            fname = spec.get("filename") or f"{tag}.srs"
            target = out_dir / fname
            if tag == "geosite-ru" and target.exists():
                cat_alias = out_dir / "category-ru.srs"
                raw_gs = target.read_bytes()
                if _is_valid_ruleset_binary(fname, raw_gs) and ((not cat_alias.exists()) or cat_alias.read_bytes() != raw_gs):
                    _write_private(cat_alias, raw_gs, mode=file_mode)
            if offline:
                continue
            code, hdrs, raw = fetched_remote.get(tag, (0, {}, b""))
            if code == 200 and raw and _is_valid_ruleset_binary(fname, raw):
                _write_private(target, raw, mode=file_mode)
                sets_info[tag] = {
                    **cur_meta,
                    "etag": hdrs.get("ETag") or hdrs.get("etag") or "",
                    "sha256": hashlib.sha256(raw).hexdigest()[:16],
                    "bytes": len(raw),
                    "updatedAt": int(time.time()),
                    "checkedAt": int(time.time()),
                    "source": "remote",
                }
                any_updated = True
                online_ok_count += 1
                if tag == "geosite-ru":
                    cat_alias = out_dir / "category-ru.srs"
                    if (not cat_alias.exists()) or cat_alias.read_bytes() != raw:
                        _write_private(cat_alias, raw, mode=file_mode)
            elif code == 304 and target.exists():
                cur_meta["checkedAt"] = int(time.time())
                sets_info[tag] = cur_meta
                online_ok_count += 1

    now_ts = int(time.time())
    prev_checked = int(prev_status.get("lastCheckedAt") or 0)
    ru_is_remote = (sets_info.get("ru-blocked") or {}).get("source") == "remote"
    if offline:
        last_checked_out = prev_checked
        offline_only = (not ru_is_remote) and prev_checked == 0
    else:
        last_checked_out = now_ts if online_ok_count > 0 else prev_checked
        offline_only = not ru_is_remote

    status_doc = {
        "ok": True,
        "offlineBootstrapOnly": bool(offline_only),
        "lastCheckedAt": last_checked_out,
        "lastOfflineSeedAt": now_ts if offline else int(prev_status.get("lastOfflineSeedAt") or 0),
        "lastUpdatedAt": now_ts if any_updated else int(prev_status.get("lastUpdatedAt") or (now_ts if offline else 0)),
        "rulesDir": str(out_dir),
        "sets": sets_info,
    }
    _write_private(status_path, (json.dumps(status_doc, indent=2, ensure_ascii=False) + "\n").encode("utf-8"), mode=file_mode)
    return status_doc


def main():
    ap = argparse.ArgumentParser(description="Clean rule-sets sync & compiler for shytokryto")
    ap.add_argument("--out-dir", default=str(DEFAULT_RULES_DIR), help="Directory for compiled .srs/.yaml rule-sets")
    ap.add_argument("--status", default=str(SUPPORT_DIR / STATUS_FILE_NAME), help="Output status JSON path")
    ap.add_argument("--force", action="store_true", help="Force re-download & recompile ignoring ETag")
    ap.add_argument("--offline", action="store_true", help="Only compile embedded offline baselines without network")
    ap.add_argument("--public", action="store_true", help="Use 0644 permissions (for VPS Caddy webroot)")
    args = ap.parse_args()

    out_dir = pathlib.Path(args.out_dir).expanduser()
    status_path = pathlib.Path(args.status).expanduser()
    mode = 0o644 if args.public else 0o600
    res = sync_rules(out_dir=out_dir, status_path=status_path, force=args.force, offline=args.offline, file_mode=mode)
    print(f"[OK] Rule-sets synced ({len(res.get('sets', {}))} sets) -> {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
