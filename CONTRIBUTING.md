# Правила разработки и релизов · Contributing Guide

> **Русский (кратко) / English below.**

## 1. Ветки и коммиты

- Все новые возможности, правки багов и обновления документации/сайта разрабатываются в отдельных ветках от `main`:
  - `feat/<short-slug>` — новая функциональность или редизайн;
  - `fix/<short-slug>` — исправление ошибок;
  - `docs/<short-slug>` — документация, сайт, README.
- Не делайте незаверенных прямых коммитов в `main` — перед слиянием ветка обязана пройти локальные проверки и тесты.
- Если в одном репозитории используется отдельный аккаунт GitHub (например, `twelve-months`), настраивайте `user.name`, `user.email`, `core.sshCommand` и `GH_CONFIG_DIR` строго локально (`.git/config`), не затрагивая глобальную конфигурацию пользователя.

## 2. Политика конфиденциальности (Zero Secrets)

**Запрещено** коммитить или включать в скриншоты, примеры и тексты:
- реальные ключи, токены, пароли, URL подписок VPN и пути панелей (`SecretsVault` изолирует их локально);
- личные IP-адреса, личные домены, системные имена пользователей и абсолютные пути к домашней папке.

Используйте только зарезервированные адреса RFC 5737 (`198.51.100.0/24`, `203.0.113.0/24`), нейтральную страну `DE`, домен `example.com` и запускайте любые тесты/скриншоты строго с `SHYTOKRYTO_SANDBOX_DIR=<tmp>`.

## 3. Обязательные проверки перед слиянием и релизом

```bash
python3 scripts/build.py --check         # Секреты, Python 3.9+ (py_compile + ruff), shellcheck, docs/images, 8 наборов тестов, swiftc -O и --self-test-ui (или `mise run check`)
python3 scripts/build.py --secrets-only  # Аудит секретов, личных путей и бинарных метаданных + gitleaks (или `mise run secrets-check`)
```

Также при обновлении релиза (`VERSION`):
1. Запустите `python3 scripts/build_site.py --sync` и актуализируйте `site/` (`#compare`, `#faq`, `llms.txt`, `llms-full.txt`, `sitemap.xml`, `screen-*.png`, `og-image.png`). Сайт следует стилистике Resurf (`Onest` + `Geist Mono`, нейтральная палитра `#F9F9F9`/`#F2F2F2` без фиолетовых градиентов, без точек в заголовках и стрелок `↗`, концентрические скругления `2.61% / 3.26%` вокруг панели Tahoe, десктоп `1440×900` и мобильная версия `390×844`). Любые новые/обновлённые скриншоты и иконки обязательно перекодируются в **`AVIF`** (`avifenc --yuv 444`) + **`WebP`** (`cwebp -sharp_yuv`) в адаптивных размерах (`1040w`/`2070w`, миниатюры `320×255`, `440×440` `hero-sculpture-440`, `192×192` `icon-192`, 2D вектор `.brand-mark`) через `<picture>` с `preload`/`fetchpriority="high"`, `loading="lazy"` ниже первого экрана и `defer` на `app.js`.
2. Соберите Universal `.dmg` (`python3 scripts/build.py --dmg` / `mise run dmg`, срезы `arm64 + x86_64`), обновите `sha256` в `Casks/shytokryto.rb` из `dist/SHA256SUMS` и проверьте формулу Cask без предупреждений.
3. Обновите живую копию в `/Applications/shytokryto.app` (`mise run install` или `bash scripts/install.sh --no-ks` при активном VPN), удалите возможный дубликат `~/Applications/shytokryto.app` и убедитесь, что `shytokryto status --no-ip --json` и `shytokryto diag --json` без ошибок.
4. После пуша в `main`, тега и загрузки ассетов в GitHub Release проверьте зелёные статусы workflows `CI` и `Deploy Site to GitHub Pages`, а также доступность сайта по HTTPS.

---

## English Summary

1. **Branching:** Use `feat/<slug>`, `fix/<slug>`, or `docs/<slug>` branches off `main`; run `mise run check && mise run secrets-check` before opening a Pull Request. Keep repo-specific Git/SSH/`gh` credentials local to `.git/config`. See [SECURITY.md](SECURITY.md) for vulnerability reporting and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for community guidelines.
2. **Zero Secrets:** Never commit real keys, subscription URLs, personal IPs/domains, or absolute user home directory paths. Always pass `SHYTOKRYTO_SANDBOX_DIR=<tmp>` for tests and mock screenshots (use RFC 5737 `203.0.113.10` / `example.com`).
3. **Website & Release Sync (`site/`):** Whenever bumping `VERSION`, run `python3 scripts/build_site.py --sync`, keep `site/` synced (`Onest` + `Geist Mono`, neutral `#F9F9F9`/`#F2F2F2` palette without purple gradients or title periods/`↗`, concentric radii `2.61% / 3.26%`, desktop `1440×900` & mobile `390×844` parity, `#compare`, `#faq`, `llms.txt`, `llms-full.txt`, `sitemap.xml`), re-encode all updated screenshots/icons into responsive `AVIF` (`--yuv 444`) + `WebP` (`-sharp_yuv`) (`1040w`/`2070w`, `320×255` thumbs, `440×440` `hero-sculpture-440`, `192×192` `icon-192`, inline SVG `.brand-mark`) inside `<picture>` with `preload`/`lazy`/`defer`, rebuild Universal `dist/shytokryto.dmg` (`python3 scripts/build.py --dmg` / `mise run dmg`), update `Casks/shytokryto.rb` SHA256, verify `/Applications/shytokryto.app`, merge cleanly, upload release assets, and confirm green CI & GitHub Pages deployment.
