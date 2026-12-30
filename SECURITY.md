# Политика безопасности · Security Policy

> **Русский (ниже) / English below.**

## Поддерживаемые версии

| Версия | Статус |
| :--- | :--- |
| `0.1.x` / `main` | Поддерживается · Supported |

## Как сообщить об уязвимости

**Пожалуйста, НЕ открывайте публичный GitHub Issue для уязвимостей безопасности.**

Используйте приватное сообщение о безопасности (Private Vulnerability Reporting):
[Сообщить об уязвимости конфиденциально](https://github.com/twelve-months/shytokryto/security/advisories/new)

### Что входит в область проверки

- Привилегированные системные службы macOS (`LaunchDaemon`: `shytokryto-cored.sh`, `shytokryto-killswitch.sh`, правила `pf`).
- Хранилище ключей `SecretsVault` (`AES-256-GCM`, защита **Touch ID**) и обработка учётных данных.
- Локальный Clash API (Bearer-аутентификация, CORS и привязка сокетов).
- Развёртывание и изоляция профилей на VPS (`setup-vps.sh`, `shytokryto-subgen.py`, `No-Logs`).
- Утечки DNS, IP, IPv6 или WebRTC при включённом туннеле или срабатывании Kill Switch.

## Конфиденциальность в отчётах (Zero Secrets)

Никогда не прикладывайте к публичным Issues, Pull Requests или комментариям:
- реальные IP-адреса и домены личных VPS;
- UUID, Reality `publicKey` / `privateKey` / `shortId`, пароли `Hysteria2` и пути панелей;
- ссылки коммерческих VPN-подписок, содержимое `secrets.vault` или личные пути к домашней папке.

В примерах и диагностике заменяйте данные на зарезервированные адреса RFC 5737 (`198.51.100.0/24`, `203.0.113.0/24`) и нейтральный домен `example.com`.

---

## Reporting a Vulnerability (English)

**Please DO NOT disclose security issues in public GitHub Issues or Discussions.**

Report vulnerabilities privately via GitHub Private Vulnerability Reporting:
[Open a private Security Advisory](https://github.com/twelve-months/shytokryto/security/advisories/new)

In-scope areas include macOS privileged `LaunchDaemon` helpers (`shytokryto-cored.sh`, `shytokryto-killswitch.sh`, `pf` anchor rules), `SecretsVault` encryption and Touch ID gating, local Clash API authentication/CORS, VPS provisioning/isolation (`setup-vps.sh`, `shytokryto-subgen.py`), and DNS/IP/IPv6/WebRTC leak bypasses. Never attach live VPS IPs, domains, keys, subscription URLs, or personal file paths — sanitize with RFC 5737 (`203.0.113.10`) and `example.com`.
