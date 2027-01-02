# Инструкции для сайта и GitHub Pages (`site/`)

Охватывает [index.html](index.html), [styles.css](styles.css), [app.js](app.js), [llms.txt](llms.txt), [llms-full.txt](llms-full.txt), [sitemap.xml](sitemap.xml) и сборщик [build_site.py](../scripts/build_site.py). Общие правила релиза — в [AGENTS.md](../AGENTS.md).

## 1. Визуальная система (Resurf minimalism) и концентричность

- **Шрифты и палитра:** строго `Onest` (`400..700`, заголовки `500`) и `Geist Mono` (`400;500`). Фон `#F9F9F9`, поверхности `#F2F2F2` / `#EAEAEA` / `#FFFFFF` без неона и фиолетовых оттенков (вкл. [site.webmanifest](site.webmanifest)).
- **Концентрические сквирклы (`corner-shape: superellipse(1.3)`, `R_outer = R_inner + padding`):**
  - `.carousel-slide`, `.device-shot-frame`, `.thumb-btn` держат `2.61% / 3.26%`; `.highlight-card → .highlight-canvas → .highlight-window` — `28px → 16px → 10px` (`padding: 12px`); в миниатюрах карусели `.carousel-thumbs` сохраняй нижний запас под тень (`padding-bottom: 24px`, `margin-bottom: -14px`).
  - Карточка сравнения `#compare` (`50/50`): конкурент всегда слева на `#F2F2F2`, `shytokryto` всегда справа на `#FFFFFF` (синие галочки, без `, если` / ` when` в заголовках карточек, раскрытие всех 7 критериев по кнопке `#compare-toggle-btn`).
- **Брендинг, шапка, Hero и типографика:**
  - В шапке, мобильном меню, `#compare` и футере используется 2D SVG `.brand-mark` (`viewBox="8 8 84 84"`, `currentColor`). В правой части шапки — только переключатель `RU / EN` (место под будущий дропдаун).
  - В Hero — прозрачная 3D-скульптура `hero-sculpture-440` и кнопка `Установить` (скролл к `#install` с 3D-иконкой `icon-192`). На мобильных (`<= 960px`) — тёмный полноэкранный оверлей `#1c1c1e` с `--sbw` фиксацией кнопки закрытия и отключением скролла фона.
  - Типографика: без завершающих точек в заголовках, без нумерации и стрелок `↗` в списках, `fixWidows` / `fixWidowsHtml` в [app.js](app.js), `overflow-x: clip` против сдвига каруселью.
- **Секреты и контакты:** на `site/` запрещены личные домены, IP и почта для связи (публичный email указывается **только** в конце [README.md](../README.md) и [README.en.md](../README.en.md)).

## 2. Графика, скриншоты и бюджет скорости

- **Форматы и `picture`:** каждый растр (кроме `og-image.png`) имеет `AVIF` (`avifenc -q 78 --speed 4 --yuv 444` — `--yuv 444` обязателен для чёткого UI-текста!) + `WebP` (`cwebp -q 88 -m 6 -sharp_yuv`) + PNG-фоллбек. В CSS строго `picture { display: inline-flex; flex-shrink: 0; line-height: 0; }` и `picture > source { display: none; }` (никогда `display: contents`).
- **Вес и размеры:** миниатюры — `320×255` (`thumb-*.{avif,webp}`), слайды — `1040w` и `2070w`, Hero — `preload fetchpriority="high"` при суммарном весе первого экрана `<= ~120 КБ`, остальные скрины и иконки — `loading="lazy" decoding="async"`.
- **Стерильные скриншоты (`mise run screenshots` / `--mock-screenshots`):** снимаются через [build.py](../scripts/build.py) только в `SHYTOKRYTO_SANDBOX_DIR` (светлая тема, `203.0.113.10`, `VPS DE`, нейтральные имена), с RGBA-очисткой тёмных углов macOS (`0..<36`).

## 3. SEO / GEO / LLMO / AEO, сборка и деплой

- `hreflang="ru"` и канонический RU-адрес всегда указывают на корень `/` (без `?lang=ru`); [app.js](app.js) (`applyLang`) синхронизирует `canonical`, `meta description`, `og:*` и `twitter:*` при смене языка. В `<head>` сохраняется `<link rel="alternate" type="text/plain" ... title="LLMs.txt">`.
- **Редактура и анти-AI-проза:** все пользовательские тексты сайта (`index.html`, `I18N.ru`/`.en` в `app.js`, `llms.txt`, `llms-full.txt`) обязательно прогоняй через локальные скиллы проекта `.agents/skills/humanizer-ru-en`, `.agents/skills/stop-slop` и `.agents/skills/antislop-copywriting` (убирай канцелярит, повторы, `"cleanly"`/`"solely"`, декоративные тире-паузы; ничего не выдумывай).
- **Синхронизация ассетов и текста:** при изменениях функционала или версии обнови `VERSION` и прогони `python3 scripts/build_site.py --sync` (актуализирует версию, ссылки `.dmg`, `"dateModified"` в JSON-LD, [sitemap.xml](sitemap.xml), [llms.txt](llms.txt), [llms-full.txt](llms-full.txt)). Статический RU HTML + JSON-LD в [index.html](index.html) должен на 100% совпадать с `I18N.ru` в [app.js](app.js), а параметры `?v=` на `styles.css` и `app.js` поднимай вручную при смене этих файлов.
- Сборка [build_site.py](../scripts/build_site.py) при копировании исключает `site/AGENTS.md` и `.DS_Store`, чтобы инструкции для агента не попадали на Pages.
- Перед релизом проверяй живую вёрстку (`1440×900` десктоп + `390×844` мобильный, загрузка `.avif`, `scrollWidth <= innerWidth`), `gitleaks`, HTTP `200` для ключевых ассетов и HTTP `404` для `/AGENTS.md`. Если в репозиторий пушился перезаписанный корневой коммит (`force-push`), [pages.yml](../.github/workflows/pages.yml) может не сработать по `paths:` — запускай `gh workflow run pages.yml --ref main` вручную и жди `conclusion: success`.
