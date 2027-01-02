(function () {
  var STORAGE_LANG = "shytokryto.site.lang";
  var STORAGE_VER_CACHE = "shytokryto.site.latestVer";
  var REPO = "twelve-months/shytokryto";
  var DOCS_BASE = "https://github.com/" + REPO + "/blob/main/docs/";
  var CTA_INLINE_ICON_HTML = '<span class="cta-brand-inline"><picture class="cta-inline-icon"><source type="image/avif" srcset="assets/icon-192.avif" /><source type="image/webp" srcset="assets/icon-192.webp" /><img src="assets/icon-192.png" width="68" height="68" loading="lazy" decoding="async" alt="" /></picture>shytokryto</span>';
  var WIDOW_RE = {
    ru: /(^|[\s(«„"'>])(а|без|в|во|для|до|за|и|из|или|к|как|ко|на|над|не|ни|но|о|об|от|по|под|при|про|с|со|у|что|это) (?=\S)/gi,
    en: /(^|[\s(«„"'>])(a|an|and|as|at|by|for|from|in|into|is|it|no|of|on|or|over|so|the|to|up|with) (?=\S)/gi
  };

  function fixWidows(text, lang) {
    if (!text) return "";
    var out = String(text).replace(/ — /g, "\u00A0— ");
    var re = WIDOW_RE[lang === "en" ? "en" : "ru"];
    if (!re) return out;
    out = out.replace(re, "$1$2\u00A0");
    out = out.replace(re, "$1$2\u00A0");
    return out;
  }

  function fixWidowsHtml(html, lang) {
    var parts = String(html || "").split(/(<code\b[^>]*>[\s\S]*?<\/code>|<pre\b[^>]*>[\s\S]*?<\/pre>|<[^>]+>)/gi);
    for (var i = 0; i < parts.length; i += 2) {
      parts[i] = fixWidows(parts[i], lang);
    }
    return parts.join("");
  }

  var activeVersion = (function () {
    var m = document.querySelector('meta[name="shytokryto-version"]');
    return m && m.content ? m.content.trim() : "0.1.5";
  })();

  var SLIDES = {
    ru: [
      ["Маршруты", "Автовыбор VPN → VPS, направления RU/BY/AZ и замер пингов"],
      ["Установки", "Подписки QR и архивы для RabbitHole, Clash Mi и sing-box"],
      ["Правила", "Исключения, страны, блокировка, игры и пакетное сохранение"],
      ["Браузеры", "Политики приватности, WebRTC-защита и расширения в 1 клик"],
      ["Настройки", "Оформление, цвет иконки, QR-маска, Touch ID и автозапуск"]
    ],
    en: [
      ["Routes", "Auto VPN → VPS chains, RU/BY/AZ directions, and latency checks"],
      ["Setup", "QR subscriptions and offline bundles for RabbitHole, Clash Mi, and sing-box"],
      ["Rules", "Exceptions, countries, blocklists, games, and batch-saved rules"],
      ["Browsers", "Privacy policies, WebRTC protection, and extensions in 1 click"],
      ["Settings", "Appearance, menu bar tint, QR privacy, Touch ID, and autostart"]
    ]
  };

  var PHRASES = {
    ru: [
      "без скачков IP и утечек",
      "со своим VPS и без него",
      "для всех ваших устройств",
      "с обходом белых списков"
    ],
    en: [
      "with one static IP",
      "with or without a VPS",
      "for all your devices",
      "built for whitelists"
    ]
  };

  var ICONS = {
    check: '<svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Zm3.22 5.47-3.75 3.75a.65.65 0 0 1-.92 0L4.78 8.45a.65.65 0 0 1 .92-.92l1.31 1.31 3.29-3.29a.65.65 0 0 1 .92.92Z"/></svg>',
    minus: '<svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Zm-2.6 6.35h5.2a.65.65 0 1 1 0 1.3H5.4a.65.65 0 1 1 0-1.3Z"/></svg>',
    cross: '<svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Zm2.38 8.46a.65.65 0 1 1-.92.92L8 8.92l-1.46 1.46a.65.65 0 1 1-.92-.92L7.08 8 5.62 6.54a.65.65 0 1 1 .92-.92L8 7.08l1.46-1.46a.65.65 0 1 1 .92.92L8.92 8l1.46 1.46Z"/></svg>'
  };

  var COMPARE_DATA = {
    ru: {
      criteria: [
        "Для чего подходит",
        "Маршрутизация",
        "Антифрод и IP",
        "Резерв под БС",
        "Звонки и игры",
        "Телефоны и роутеры",
        "Kill Switch и ключи"
      ],
      items: {
        amn: {
          name: "Amnezia (свой VPS)",
          shortAltText: "Подходит для одного личного сервера по 1-хоп схеме (AmneziaWG / Xray) без транзитных подписок, 3-ярусного БС и отдельных слоёв звонков или игр.",
          shortShyText: "Когда нужна 2-хоп цепь VPN → VPS со статичным IP, автопроверка БС (включая ShadowTLS и Mieru) и синхронизация правил на Mac, телефоны и роутеры.",
          whenAlt: [
            "Хватает 1-хоп клиента AmneziaWG / Xray для одного своего сервера",
            "Банки и ИИ-сервисы не требуют прятать IP сервера за цепочкой VPN → VPS",
            "Устраивают ручные списки сайтов без отдельных слоёв для VoIP и игр"
          ],
          whenShy: [
            "Нужен статичный IP личного VPS за транзитным VPN с тумблером Запретить DIRECT",
            "Важен автотест БС (TLS + WS 101 / XHTTP) и 1-хоп пул Звонки Авто",
            "Нужен экспорт по QR и архивами для RabbitHole, Clash Mi, sing-box и OpenWrt"
          ],
          rows: [
            ["Связка VPN + VPS, только VPS или только VPN", ["ok", "Установка одного личного VPS в 1 клик (AmneziaWG / Xray)"]],
            ["Одновременные RU / BY / AZ и запрет DIRECT", ["mid", "Ручные списки раздельного туннелирования"]],
            ["Статичный IP VPS скрыт за транзитным VPN", ["mid", "Один IP сервера виден напрямую от провайдера"]],
            ["Проба WS 101, VLESS XHTTP и каскад БС → VPS", ["no", "Нет 3-ярусного пула под БС-узлы"]],
            ["1-хоп Звонки Авто + Звонки (БС) и игры в Real-IP DNS", ["no", "Нет отдельных слоёв для VoIP и игр"]],
            ["QR и архивы под RabbitHole, Clash Mi, sing-box и OpenWrt", ["mid", "Свой клиент без экспорта профилей Clash или Mihomo"]],
            ["pfctl Kill Switch, SecretsVault и Touch ID", ["mid", "Базовый Kill Switch без шифрованного хранилища ключей"]]
          ]
        },
        amp: {
          name: "Amnezia Premium",
          shortAltText: "Готовая платная подписка в одном приложении без аренды сервера, 2-хоп цепочки и правил по нескольким странам.",
          shortShyText: "Нужен бесплатный контроллер (PolyForm Strict) с выбором 2+ любых подписок и своего VPS со статичным IP, автотестом БС и экспортом на iOS, Android и OpenWrt.",
          whenAlt: [
            "Устраивает одна платная подписка внутри приложения Amnezia",
            "Не нужны личный VPS, 2-хоп цепь и независимые провайдеры",
            "Общие серверные IP не вызывают блокировок в банках и ИИ-аккаунтах"
          ],
          whenShy: [
            "Бесплатный контроллер с 2+ любыми подписками и статичным IP вашего VPS",
            "Одновременные RU / BY / AZ с Запретить DIRECT, Звонками Авто и играми в Real-IP",
            "QR и архивы для RabbitHole, Clash Mi, sing-box, OpenWrt и pfctl Kill Switch"
          ],
          rows: [
            ["Бесплатно (личное использование): любые подписки и свой VPS", ["mid", "Платная подписка на провайдера Amnezia"]],
            ["Одновременные RU / BY / AZ и запрет DIRECT", ["mid", "Базовый сплит сайтов без жёстких правил стран"]],
            ["Статичный IP своего VPS за транзитным VPN", ["no", "Общие IP серверов подписки видны антифроду"]],
            ["Резерв БС по 2+ провайдерам (12 протоколов, WS 101 и XHTTP)", ["mid", "Привязка к узлам и обфускации самой Amnezia"]],
            ["1-хоп Звонки Авто + Звонки (БС) и игры в Real-IP DNS", ["no", "Нет слоёв VoIP и игр выше QUIC REJECT"]],
            ["QR и архивы под RabbitHole, Clash Mi, sing-box и OpenWrt", ["no", "Закрыто внутри клиента Amnezia без Mihomo/OpenWrt"]],
            ["Изолированный pfctl Kill Switch и SecretsVault", ["mid", "Встроенный Kill Switch внутри закрытого клиента"]]
          ]
        },
        happ: {
          name: "Happ / Hiddify / Karing",
          shortAltText: "У вас одна готовая подписка, и правила маршрутизации провайдера полностью устраивают.",
          shortShyText: "Хотите сами задавать маршруты RU/BY/AZ, собирать 2-хоп цепь с VPS и закрывать утечки через pf Kill Switch.",
          whenAlt: [
            "Хватает одного клиента для готовой ссылки от провайдера",
            "Не нужно поднимать личный VPS и 2-хоп антифрод-цепочку",
            "Смена общего IP между узлами не мешает вашим сервисам"
          ],
          whenShy: [
            "Объединяете несколько подписок и свой VPS в одном профиле",
            "Важны постоянный IP, Real-IP DNS для игр и отдельный пул звонков",
            "Нужен системный Kill Switch на pfctl и единый центр на Mac"
          ],
          rows: [
            ["Контроллер для Mac, VPS, iOS, Android и роутеров", ["ok", "Клиентская оболочка для готовых подписок"]],
            ["Свои профили с одновременными RU / BY / AZ", ["mid", "Зависит от правил внешней подписки"]],
            ["Статичный IP VPS с блокировкой смены IP", ["no", "Общие IP подписки меняются между узлами"]],
            ["Активный тест WS 101 / XHTTP и счётчик пропущенных узлов", ["mid", "Полагается на список, отданный сервером"]],
            ["1-хоп Звонки Авто + Звонки (БС) и игры выше QUIC REJECT", ["no", "Нет выделенных правил для игр и WebRTC"]],
            ["Выдаёт подписки и архивы для разных клиентов", ["ok", "Работает как конечный клиент на устройстве"]],
            ["Изолированный pfctl якорь и SecretsVault AES-256", ["no", "Без системного Kill Switch macOS и оркестратора VPS"]]
          ]
        },
        rcv: {
          name: "RoscomVPN Routing",
          shortAltText: "Нужен готовый файл правил или диплинк под Happ/INCY без личного VPS, 2-хоп цепочки и раздельных политик по странам.",
          shortShyText: "Нужна 2-хоп цепь VPN → VPS со статичным IP, раздельные RU/BY/AZ с запретом DIRECT, чистые IP-чекеры, пул звонков и pf Kill Switch.",
          whenAlt: [
            "Хватает быстрого диплинка с готовыми правилами для Happ или INCY",
            "Подходит объединённый DIRECT для РФ/РБ и торрентов",
            "Не нужны 2-хоп цепочка VPN → VPS и macOS Kill Switch"
          ],
          whenShy: [
            "Нужны раздельные RU / BY / AZ и тумблер Запретить DIRECT",
            "IP-чекеры (ipify, 2ip) не должны уходить в RU мимо туннеля",
            "Важны 1-хоп Звонки Авто, Real-IP DNS для игр, SecretsVault и pfctl Kill Switch"
          ],
          rows: [
            ["Контроллер для Mac, VPS, iOS, Android и роутеров", ["ok", "Готовые диплинки и рулсеты для Happ, INCY и Mihomo"]],
            ["Раздельные RU / BY / AZ и тумблер Запретить DIRECT", ["mid", "Склеенный direct РФ+РБ, торренты жёстко в DIRECT"]],
            ["2-хоп VPN → VPS, IP-чекеры исключены из RU", ["no", "Без 2-хоп цепочки; ipify и 2ip зашиты в category-ru"]],
            ["Живой 3-ярусный тест TLS + WS 101 и XHTTP каждые 20 с", ["mid", "Отдельный профиль WHITELIST без живого пробинга"]],
            ["1-хоп Звонки Авто + Звонки (БС) и игры выше QUIC REJECT", ["mid", "Есть списки игр, но без пула звонков и Real-IP слоёв"]],
            ["QR и офлайн-архивы для RabbitHole, Clash Mi, sing-box, OpenWrt", ["ok", "Диплинки routing.help для Happ/INCY и шаблон Mihomo"]],
            ["pfctl Kill Switch, SecretsVault AES-256 и 3-ярусный DoH", ["no", "Только правила; в Mihomo DNS через Яндекс 77.88.8.8"]]
          ]
        },
        zap: {
          name: "zapret / ByeDPI / bypass-rkn-blocks",
          shortAltText: "Подходит для локального обхода DPI на ПК или роутере без шифрованного туннеля и скрытия домашнего IP.",
          shortShyText: "Нужен шифрованный туннель, доступ к заблокированным по гео сервисам и постоянный IP личного сервера.",
          whenAlt: [
            "Достаточно локальной нарезки пакетов DPI без смены IP",
            "Не нужны зарубежные банки, ИИ-сервисы и сайты с геоблоком",
            "Удобно вручную править правила под обновления ТСПУ"
          ],
          whenShy: [
            "Нужен шифрованный туннель, скрывающий IP домашнего провайдера",
            "Требуется постоянный доступ к ИИ и зарубежным рабочим сервисам",
            "Нужно автопереключение каналов и профили для iOS / Android"
          ],
          rows: [
            ["VPN/VPS-контроллер + раздельная маршрутизация", ["ok", "Локальная фрагментация DPI без туннеля"]],
            ["Шифрованный туннель для мира, прямой канал для дома", ["mid", "Весь трафик идёт напрямую без туннеля"]],
            ["Внешние сайты видят чистый статичный IP VPS", ["no", "Домашний IP провайдера виден любому серверу"]],
            ["3-ярусный резерв + БС-пул XHTTP / WS", ["mid", "Ломается при смене правил DPI провайдера"]],
            ["1-хоп звонки и разделение игровых портов", ["ok", "Прямой пинг без туннеля на доступных узлах"]],
            ["iOS, Android, ТВ, OpenWrt, Keenetic и Mac", ["mid", "В основном ПК и скрипты на роутерах"]],
            ["Защита от утечек pfctl и шифрование ключей", ["no", "Нет туннельного шифрования и Kill Switch"]]
          ]
        },
        vpn: {
          name: "Обычный коммерческий VPN",
          shortAltText: "Годится для редких заходов на заблокированный сайт с общего узла без правил под банки, игры и звонки.",
          shortShyText: "Общие IP вызывают капчи и блокировки аккаунтов, а местные сервисы и игры тормозят в общем туннеле.",
          whenAlt: [
            "Не нужно делить трафик по странам, звонкам и играм",
            "Ваши аккаунты не банятся из-за сотен соседей на одном IP",
            "Устраивает закрытое приложение одного сервиса"
          ],
          whenShy: [
            "Банкам и ИИ нужен чистый личный IP без капч и проверок",
            "Местные сервисы и игры должны идти напрямую или по быстрому пути",
            "Нужны открытые конфиги mihomo / sing-box и настройка роутеров"
          ],
          rows: [
            ["Управление своими подписками и личным VPS", ["ok", "Готовый сервис без настройки узлов"]],
            ["Отдельные маршруты по странам, звонкам, играм и P2P", ["no", "Весь трафик уходит в общий узел"]],
            ["Личный IP своего VPS + Запретить DIRECT", ["no", "Массовые общие IP, частые капчи и баны"]],
            ["Пул БС-узлов (WS 101 + XHTTP) с проверкой каждые 20 с", ["no", "Без выделенного резервного пула БС"]],
            ["Отдельный пул звонков и Real-IP для игр", ["no", "Местные сервисы и игры тормозят в общем VPN"]],
            ["Единые профили для Mac, iOS, Android, ТВ и OpenWrt", ["mid", "Ограничено числом слотов закрытого клиента"]],
            ["Локальные конфиги, pfctl и Touch ID без облачной привязки", ["mid", "Зависит от закрытого клиента сервиса"]]
          ]
        },
        free: {
          name: "Бесплатные конфиги",
          shortAltText: "Только для разовой проверки без требований к приватности, качеству звонков и сохранности аккаунтов.",
          shortShyText: "Для ежедневной работы без обрывов, на проверенных своих узлах, с шифрованием ключей и Kill Switch.",
          whenAlt: [
            "Разовая проверка без входа в личные аккаунты",
            "Не лень перебирать падающие списки вручную каждый день",
            "Не пугают потери пакетов и утечки DNS"
          ],
          whenShy: [
            "Важна приватность без чужих публичных релеев",
            "Нужна ровная связь в рабочих звонках, банках и играх",
            "Нужен аудит правил и защита pf Kill Switch"
          ],
          rows: [
            ["Свои подписки и личный сервер без чужих прокси", ["mid", "Публичные релеи неизвестного происхождения"]],
            ["Чёткие правила RU / BY / AZ и категорий трафика", ["no", "Плоский список без разделения направлений"]],
            ["Личный статичный IP VPS и запрет утечек", ["no", "Забаненные IP и риск перехвата трафика"]],
            ["3-ярусный резерв с проверкой каждые 20 с", ["no", "Узлы перегружаются и отваливаются днём"]],
            ["Звонки в Telegram/Zoom и игры без лишних скачков пинга", ["no", "Высокий джиттер и разрывы голосовых каналов"]],
            ["Автообновляемые QR-профили и офлайн-пакеты", ["no", "Ручной перебор и вставка коротких строк в клиент"]],
            ["SecretsVault AES-256-GCM и строгий pfctl Kill Switch", ["no", "Нет гарантий приватности и защиты от утечек"]]
          ]
        }
      }
    },
    en: {
      criteria: [
        "Best for",
        "Split Routing",
        "Anti-Fraud & IP",
        "Whitelist (БС)",
        "Calls & Gaming",
        "Mobile & Routers",
        "Kill Switch & Keys"
      ],
      items: {
        amn: {
          name: "Amnezia (Self-Hosted)",
          shortAltText: "Best for a single 1-hop personal VPS (AmneziaWG / Xray) without transit chaining, 3-tier БС probing, or multi-layer rules.",
          shortShyText: "When you need a 2-hop VPN → VPS chain with a static VPS IP, live БС checks (including ShadowTLS and Mieru), and synced profiles for Mac, phones, and routers.",
          whenAlt: [
            "A 1-hop AmneziaWG / Xray installer for one VPS covers your needs",
            "Banking or AI tools do not require hiding your VPS IP behind a transit VPN",
            "Basic site rules without separate VoIP or gaming layers are enough"
          ],
          whenShy: [
            "You want a static VPS IP behind a transit VPN with Forbid DIRECT",
            "You rely on live TLS + WS 101 / XHTTP checks and 1-hop Calls Auto",
            "You export configs to RabbitHole, Clash Mi, sing-box, and OpenWrt"
          ],
          rows: [
            ["Dual VPN + VPS, VPS Only, or VPN Only per profile", ["ok", "1-click setup for one self-hosted VPS (AmneziaWG / Xray)"]],
            ["Concurrent RU / BY / AZ with Forbid DIRECT locks", ["mid", "Manual domain and IP exception lists"]],
            ["Static VPS IP hidden behind encrypted transit VPN", ["mid", "Single server IP visible directly to ISP"]],
            ["Live TLS + WS 101 probes, VLESS XHTTP & БС → VPS chain", ["no", "No 3-tier БС failover pool"]],
            ["1-hop Calls Auto + Calls (БС) & Real-IP gaming", ["no", "No separate VoIP or Real-IP gaming layers"]],
            ["QR and bundles for RabbitHole, Clash Mi, sing-box, OpenWrt", ["mid", "Uses its own client app without Clash/Mihomo exports"]],
            ["pfctl Kill Switch, SecretsVault, and Touch ID", ["mid", "Basic Kill Switch without encrypted credential vault"]]
          ]
        },
        amp: {
          name: "Amnezia Premium",
          shortAltText: "Good if you prefer one paid subscription inside a single app without your own VPS, 2-hop chaining, or multi-country locks.",
          shortShyText: "When you want a free controller (PolyForm Strict) combining 2+ any providers and your VPS IP, БС failover, and OpenWrt/mobile exports.",
          whenAlt: [
            "One bundled commercial subscription inside the Amnezia app suffices",
            "You do not need a personal VPS or provider-independent failover",
            "Shared exit IPs do not trigger banking or AI lockouts"
          ],
          whenShy: [
            "Free stack pairing 2+ subscriptions with a static personal VPS IP",
            "Concurrent RU / BY / AZ with Forbid DIRECT, Calls Auto, and Real-IP games",
            "QR and offline packs for RabbitHole, Clash Mi, sing-box, OpenWrt, plus pfctl"
          ],
          rows: [
            ["Free (personal use): mix any subscriptions and your own VPS", ["mid", "Paid commercial subscription tied to Amnezia servers"]],
            ["Concurrent RU / BY / AZ with Forbid DIRECT locks", ["mid", "Basic site split without multi-country fail-closed locks"]],
            ["Dedicated VPS static IP behind transit VPN", ["no", "Shared subscription IPs trigger anti-fraud checks"]],
            ["БС pool across 2+ subs (12 protocols, WS 101 + XHTTP)", ["mid", "Tied to Amnezia's own obfuscation and node pool"]],
            ["1-hop Calls Auto + Calls (БС) & Real-IP gaming", ["no", "No isolated VoIP or Real-IP gaming rules above QUIC"]],
            ["QR & offline bundles for RabbitHole, Clash Mi, sing-box, OpenWrt", ["no", "Locked inside Amnezia app without Mihomo/OpenWrt exports"]],
            ["Isolated pfctl Kill Switch and SecretsVault", ["mid", "Built-in app Kill Switch without open vault storage"]]
          ]
        },
        happ: {
          name: "Happ / Hiddify / Karing",
          shortAltText: "Fits a single commercial subscription when you accept the routing rules bundled by that provider.",
          shortShyText: "When you want control over RU/BY/AZ routes, 2-hop VPS chaining, and a macOS pf Kill Switch.",
          whenAlt: [
            "One client rendering a provider link meets your needs",
            "You do not need a personal VPS or 2-hop anti-fraud lock",
            "Rotating shared exit IPs do not break your accounts"
          ],
          whenShy: [
            "You combine multiple subscriptions with a personal VPS",
            "You need Real-IP gaming, steady voice calls, and static IP locking",
            "You want a system macOS pfctl Kill Switch"
          ],
          rows: [
            ["Controller for Mac, VPS, iOS, Android, TV, and routers", ["ok", "Client wrapper rendering external provider links"]],
            ["Custom profiles with concurrent RU / BY / AZ", ["mid", "Bounded by whatever rules your provider ships"]],
            ["Dedicated static VPS IP with IP-lock guard", ["no", "Shared subscription IPs change across servers"]],
            ["Active TLS + WS 101 / XHTTP probes & skipped-node metrics", ["mid", "Depends on the list pushed by the upstream provider"]],
            ["1-hop Calls Auto + Calls (БС) & gaming above QUIC REJECT", ["no", "No dedicated VoIP or Real-IP gaming isolation"]],
            ["Builds synced subscriptions and offline archives", ["ok", "Runs directly as the end-device client"]],
            ["Isolated pfctl anchor and SecretsVault AES-256", ["no", "No system pf Kill Switch or VPS lifecycle manager"]]
          ]
        },
        rcv: {
          name: "RoscomVPN Routing",
          shortAltText: "Fits ready-made Happ or INCY deeplink rulesets when you do not need a personal VPS, 2-hop chain, or country locks.",
          shortShyText: "When you want 2-hop VPN → VPS with a static exit IP, isolated RU/BY/AZ with Forbid DIRECT, clean IP checks, 1-hop calls, and pf Kill Switch.",
          whenAlt: [
            "A quick deeplink ruleset for Happ or INCY covers your setup",
            "Merged RU+BY direct lists and direct torrents are fine",
            "You do not need a 2-hop VPN → VPS chain or macOS Kill Switch"
          ],
          whenShy: [
            "You need separate RU / BY / AZ directions with Forbid DIRECT",
            "IP checkers (ipify, 2ip) must follow your tunnel instead of DIRECT",
            "You want 1-hop Calls Auto, Real-IP gaming, SecretsVault, and pf Kill Switch"
          ],
          rows: [
            ["Controller for Mac, VPS, iOS, Android, TV, and routers", ["ok", "Ready-made deeplinks and rulesets for Happ, INCY, and Mihomo"]],
            ["Isolated RU / BY / AZ with Forbid DIRECT locks", ["mid", "Merges RU+BY direct lists; sends torrents straight to DIRECT"]],
            ["2-hop VPN → VPS; IP checkers excluded from RU rules", ["no", "No 2-hop VPS chain; embeds ipify and 2ip inside category-ru"]],
            ["Live 3-tier TLS + WS 101 & XHTTP probing every 20s", ["mid", "Separate static WHITELIST profile without live backend probing"]],
            ["1-hop Calls Auto + Calls (БС) & games above QUIC REJECT", ["mid", "Ships game domain lists without VoIP or Real-IP port layers"]],
            ["QR profiles & archives for RabbitHole, Clash Mi, sing-box, OpenWrt", ["ok", "One-tap routing.help deeplinks for Happ/INCY and Mihomo YAML"]],
            ["pfctl Kill Switch, SecretsVault AES-256, and 3-tier DoH", ["no", "Rulesets only; Mihomo template resolves via Yandex DNS 77.88.8.8"]]
          ]
        },
        zap: {
          name: "zapret / ByeDPI / bypass-rkn-blocks",
          shortAltText: "Works when local packet/SNI desync without an encrypted tunnel or IP masking covers what you open.",
          shortShyText: "When you need an encrypted tunnel, geo-restricted AI/SaaS access, and a clean static exit IP.",
          whenAlt: [
            "Local DPI packet desync without hiding your IP suffices",
            "You do not open geo-restricted AI tools or foreign SaaS",
            "Maintaining router or desktop scripts by hand is fine"
          ],
          whenShy: [
            "You need an encrypted tunnel hiding your home ISP IP",
            "You need steady access to AI platforms and blocked work services",
            "You want synced iOS, Android, TV, and router profiles"
          ],
          rows: [
            ["VPN/VPS controller with split routing across devices", ["ok", "Local packet desync without an encrypted tunnel"]],
            ["Encrypted tunnel abroad, direct local paths at home", ["mid", "All traffic goes directly through your ISP"]],
            ["External sites see your static VPS IP", ["no", "Home ISP IP remains visible to every host"]],
            ["3-tier failover + live XHTTP / WS pools", ["mid", "Breaks when your ISP updates DPI filters"]],
            ["1-hop call pool and separated game ports", ["ok", "Direct ping on reachable regional hosts"]],
            ["iOS, Android, TV, OpenWrt, Keenetic, and Mac", ["mid", "Mostly desktop binaries or router scripts"]],
            ["pfctl leak lock and encrypted key vault", ["no", "No tunnel encryption or Kill Switch"]]
          ]
        },
        vpn: {
          name: "Generic Commercial VPN",
          shortAltText: "Okay for occasional browsing when crowded datacenter IPs do not trigger CAPTCHAs or break local banking.",
          shortShyText: "When shared VPN exits lock accounts and slow down local apps, voice calls, and games.",
          whenAlt: [
            "Local banking, calls, and games do not need separate routes",
            "Sites you visit tolerate crowded shared VPN IPs",
            "A closed proprietary desktop or mobile app is fine"
          ],
          whenShy: [
            "Banks, work logins, and AI tools expect a clean static IP",
            "Regional services and games must stay fast and reachable",
            "You want inspectable mihomo / sing-box configs on routers too"
          ],
          rows: [
            ["Runs your own subscriptions and personal VPS", ["ok", "Commercial subscription with managed exit nodes"]],
            ["Per-country, calls, gaming, and P2P routing layers", ["no", "Sends all traffic through one datacenter exit"]],
            ["Dedicated VPS IP + Forbid DIRECT fail-closed lock", ["no", "Crowded shared IPs trigger CAPTCHAs and bans"]],
            ["Sub БС pool (WS 101 + XHTTP) probed every 20s", ["no", "No dedicated БС failover pool"]],
            ["1-hop voice/video calls and Real-IP gaming", ["no", "Breaks local banking and raises game ping"]],
            ["Unified profiles for Mac, iOS, Android, TV, OpenWrt", ["mid", "Limited to vendor's proprietary client slots"]],
            ["Local configs, pfctl, and Touch ID security", ["mid", "Controlled by closed vendor client"]]
          ]
        },
        free: {
          name: "Free Config Lists",
          shortAltText: "Only for throwaway checks with no privacy, call stability, or account-safety requirements.",
          shortShyText: "For reliable daily work on trusted nodes, encrypted secrets, and verified leak protection.",
          whenAlt: [
            "One-off check without logging into personal accounts",
            "Replacing broken free strings by hand every day is fine",
            "Packet loss and DNS leaks do not matter"
          ],
          whenShy: [
            "You will not trust unknown public relays with your traffic",
            "Voice calls, banking, and gaming must hold steady",
            "You want audited rules and a system pf Kill Switch"
          ],
          rows: [
            ["Your own subscriptions and VPS without public relays", ["mid", "Unknown public relays from open repositories"]],
            ["Explicit RU / BY / AZ rules and traffic categories", ["no", "Flat proxy list with no route isolation"]],
            ["Dedicated static VPS IP with strict leak locks", ["no", "Blacklisted IPs and traffic inspection risks"]],
            ["3-tier failover checked every 20 seconds", ["no", "Overloaded hosts dropping during peak hours"]],
            ["Steady voice calls and games without random ping spikes", ["no", "Heavy jitter and frequent call drops"]],
            ["Auto-updating QR links and offline archives", ["no", "Manual copy-paste of short-lived strings"]],
            ["SecretsVault AES-256-GCM and pfctl Kill Switch", ["no", "No privacy or leak-protection guarantees"]]
          ]
        }
      }
    }
  };

  var I18N = {
    ru: {
      pageTitle: "shytokryto — раздельное туннелирование, резерв под БС и свой VPN для macOS",
      pageDesc: "Раздельное туннелирование и каскадный VPN на mihomo и sing-box: местные банки и карты напрямую, один постоянный IP для ChatGPT и Claude, резерв БС для белых списков, звонки, пуши и игры в Real-IP. Для macOS, VPS, iOS, Android и роутеров.",
      ogTitle: "shytokryto — каскадный VPN, раздельное туннелирование и свой VPS",
      ogDesc: "Раздельное туннелирование на mihomo и sing-box: резерв для белых списков (БС), постоянный IP VPS для ChatGPT и Claude, 1-хоп звонки, пуши, игры в Real-IP и Self-SNI.",
      twTitle: "shytokryto — каскадный VPN, раздельное туннелирование и свой VPS",
      twDesc: "Местные банки и карты напрямую, постоянный IP VPS для ИИ и работы, резерв БС для белых списков, пуши, pf Kill Switch и профили QR для iOS/Android.",
      navAria: "Основная навигация",
      langAria: "Язык сайта",
      menuOpenAria: "Открыть меню",
      menuCloseAria: "Закрыть меню",
      mobileNavAria: "Меню навигации",
      carouselAria: "Экраны приложения shytokryto",
      thumbsAria: "Выбор экрана",
      thumbRoutesAria: "Маршруты",
      thumbSetupAria: "Установки",
      thumbRulesAria: "Правила",
      thumbBrowsersAria: "Браузеры",
      thumbSettingsAria: "Настройки",
      compareTabsAria: "Сравнение с альтернативами",
      installTabsAria: "Способы установки",
      altSlide0: "Маршруты shytokryto: цепочки VPN → VPS, направления RU/BY/AZ и пинги",
      altSlide1: "Установки shytokryto: профили QR и архивы для RabbitHole, Clash Mi и sing-box",
      altSlide2: "Правила shytokryto: исключения, страны, блокировка, игры и переключатели правил",
      altSlide3: "Браузеры shytokryto: политики приватности, WebRTC-защита и расширения для Safari, Chrome, Edge и Firefox",
      altSlide4: "Настройки shytokryto: оформление, цвет иконки, QR-маска, Touch ID и автозапуск",
      altSetupShot: "Вкладка Установки shytokryto для телефонов и роутеров",
      navModes: "Режимы",
      navFeatures: "Возможности",
      navCompare: "Сравнение",
      navInstall: "Установка",
      navFaq: "FAQ",
      navDocs: "Документация",
      mobResLabel: "Ресурсы",
      mobInstallLabel: "Установить",
      mobCompare: "Сравнения",
      mobDmgSub: "Скачать приложение",
      mobMobileTitle: "iOS и Android",
      mobAiSub: "Для агентов, MCP и CLI",
      heroStatic: "Раздельное туннелирование",
      heroSubtitle: "Местные банки, карты и сервисы открываются по своим прямым маршрутам, звонки, пуши и игры работают без сбоев, а ChatGPT, Claude и рабочие аккаунты видят один постоянный IP. Настраивает macOS, личный VPS, резерв под белые списки (БС), iOS, Android и роутеры.",
      ctaHeroInstall: "Установить",
      ctaDownload: "Скачать для macOS",
      spec1: "Бесплатно · PolyForm Strict",
      spec2: "macOS 15+ · mihomo & sing-box",
      spec3: "Без аккаунтов и телеметрии",
      bentoHeading: "Маршруты, обход БС и устройства",
      uiChainRoute: "VPN Авто → VPS",
      uiStateReady: "Готов",
      uiGuardTitle: "Контроль резерва",
      uiFastEu: "Быстрый EU",
      uiStateActive: "Активен",
      uiBsWs: "БС XHTTP / WS",
      uiStateStandby: "В резерве",
      uiCallsAuto: "Звонки Авто",
      uiAboveQuic: "Выше QUIC REJECT · 24 ms",
      uiFastDeNl: "Быстрый EU (DE > NL)",
      uiResBsXhttp: "Резерв EU → БС XHTTP",
      uiVpsIpLock: "Защита IP VPS",
      uiStateLocked: "Зафиксирован",
      uiBrowsersHead: "Браузеры · Политики",
      uiBrowserPolicyRow: "DoH выкл · Гео выкл · WebRTC",
      uiUblockTest: "uBlock Origin · Тест утечек",
      uiDiagHead: "Диагностика · LuLu",
      uiStateAuto: "Авто",
      uiDiagLine1: "Службы LaunchDaemons · pf Kill Switch · OK",
      uiDiagLine2: "LuLu Firewall · расширение сети активно",
      uiDiagLine3: "VPS SSH · Подписки · 0 проблем",
      b1Title: "Двойной · VPN + VPS",
      b1Text: "Домашний провайдер видит шифрованный канал до транзитного VPN. Банки и рабочие сайты видят только статичный IP вашего VPS.",
      b2Title: "Три режима на профиль",
      b2Text: "Запускается со своим сервером или на одних коммерческих подписках без аренды VPS.",
      segDual: "Двойной",
      segVps: "Только VPS",
      segVpn: "Только VPN",
      b3Title: "Резерв для белых списков (БС)",
      b3Text: "Поддерживает 12 протоколов вплоть до ShadowTLS и Mieru. Выделяет БС-узлы в отдельный резерв с проверкой WS 101 и VLESS XHTTP.",
      uiForbidDirect: "Запретить DIRECT",
      b4Title: "Направления RU, BY и AZ",
      b4Text: "Работают одновременно, с очищенными списками заблокированных сайтов и запретом утечки в DIRECT.",
      b5Title: "Голосовые звонки и WebRTC",
      b5Text: "Отдельный 1-хоповый пул (Звонки Авто и Звонки БС в sing-box) для голоса, видео и эфемерных UDP-портов WebRTC.",
      b6Title: "Игровой трафик в Real-IP",
      b6Text: "Игровые домены и боевые порты идут мимо Fake-IP выше STUN и блокировки QUIC, сохраняя единый IP лобби и матча.",
      b7Title: "Kill Switch и SecretsVault",
      b7Text: "При обрыве туннеля pfctl режет внешнюю сеть. Ключи зашифрованы в AES-256-GCM под Touch ID, аккаунтов и телеметрии нет.",
      b8Title: "Телефоны, ТВ и роутеры",
      b8Text: "Готовые QR-ссылки и офлайн-файлы .zip, .yaml и .json для iPhone, iPad, Android, ТВ, OpenWrt и Keenetic.",
      b9Title: "Правила и 3-ярусный DoH",
      b9Text: "Правки правил применяются одним сохранением без лишних рестартов ядра. DNS идёт по 3-ярусному DoH (Control D, RethinkDNS, БС).",
      hlHeading: "Автоматизация, браузеры и диагностика",
      hl1Title: "CLI, локальный MCP и ИИ-агенты",
      hl1Text: "34 команды CLI с --json и встроенный stdio MCP-сервер (31 инструмент без доступа к секретам и нагрузки в простое). Агенты проверяют маршруты и ставят приложение по AGENTS.md.",
      hl2Title: "Переключение при сбое узла",
      hl2Text: "Фоновая проверка каждые 20 секунд переводит сбойный транзит на резерв или БС. Выходной IP вашего VPS не меняется, пока включена блокировка IP.",
      hl3Title: "Политики и расширения браузеров",
      hl3Text: "В один клик отключает встроенный DoH, геолокацию, HTTP/3 QUIC и утечки WebRTC в Chrome, Brave, Arc, Edge, Vivaldi, Opera, Firefox и Zen (плюс Safari), ставит 3 расширения и проверяет утечки локально.",
      hl4Title: "Диагностика и LuLu Firewall",
      hl4Text: "Проверяет LaunchDaemons, pf Kill Switch, подписки (счётчик пропущенных узлов без раскрытия ключей), SHA-256 дрейф демонов/VPS, SSH и LuLu Firewall, предлагая автоисправление.",
      devHeading: "Общие правила для Mac, iOS, Android и роутеров",
      devDesc: "Правила с Mac сразу готовы для телефонов, ТВ и роутеров по QR или файлу. Несколько компьютеров Mac на одном VPS не перезаписывают профили друг друга.",
      devPill1: "Нативный SwiftUI",
      devPill2: "SecretsVault AES-256-GCM",
      devPill3: "Изоляция Multi-Mac",
      devPill4: "Без телеметрии",
      compareTitle: "Сравнение с другими инструментами",
      compareDisclaimer: "Чем отличается архитектура маршрутов, обход БС и защита IP",
      cmpShowFull: "Показать подробное сравнение",
      cmpHideFull: "Скрыть подробное сравнение",
      tabCmpAmn: "Amnezia (свой VPS)",
      tabCmpAmp: "Amnezia Premium",
      tabCmpVpn: "Обычный VPN",
      tabCmpFree: "Бесплатные конфиги",
      installDesc: "Выберите удобный способ для macOS 15+: установщик, Homebrew Cask, сборка из кода или ИИ-агент.",
      installOr: "или через терминал и ИИ",
      tabInstall: "Установка",
      tabSource: "Исходники",
      tabAi: "ИИ и MCP",
      instHeadOneLine: "macOS · в одну команду",
      instHeadBrew: "Homebrew · Cask",
      instHeadSource: "bash · без mise",
      instHeadMise: "mise · альтернатива",
      copyBtn: "Копировать",
      copiedBtn: "Скопировано",
      brewNote: "Однострочный <code>install.sh</code> проверяет рабочий Python 3.9+, сверяет SHA-256, снимает карантин и ставит CLI с <code>mihomo</code> на Apple Silicon и Intel без Homebrew или Xcode. При ручной установке <code>.dmg</code> или Cask выполните <code>xattr -cr /Applications/shytokryto.app</code>.",
      sourceNote: "Достаточно <code>xcode-select --install</code> и рабочего Python <code>3.9+</code>. Полный Xcode, <code>mise</code> и Homebrew не обязательны: ядра скачаются по SHA-256.",
      aiPromptCode: "Прочитай Раздел 0 в https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md: установи shytokryto (через install.sh, Homebrew Cask, scripts/install.sh или mise), проверь активный сторонний VPN, спроси режим (VPN + VPS / VPS / Только VPN), направления (RU/BY/AZ) и параметры VPS (без паролей и ссылок подписок в чат), подключи shytokryto mcp в текущий клиент, спроси нужно ли добавить остальные найденные клиенты и проверь через shytokryto diag --json. Если позже попрошу удалить — выполни чек-лист удаления оттуда же.",
      aiNote: "Подключите в 1 клик в Настройках для Claude Desktop, Claude Code, Grok Build, Antigravity, Codex и Qwen Code. Сервер на 31 инструмент запускается по запросу без доступа к секретам.",
      vpsSummary: "Опционально: развёртывание личного VPS (Ubuntu 22.04+ / Debian 12+)",
      faqTitle: "Частые вопросы",
      faq1Q: "Нужен ли свой VPS-сервер для работы shytokryto?",
      faq1A: "Нет. В режиме «Только VPN» приложение работает на одной или нескольких подписках без аренды сервера, а все ключи и домены VPS вырезаются из конфигов.",
      faq2Q: "Как работает резерв для белых списков (БС) и переключение каналов?",
      faq2A: "Жёсткие L3 IP-белые списки (ACL) не обходятся сменой протокола до зарубежного VPS напрямую: здесь нужны БС-релеи внутри разрешённых сетей или CDN из вашей подписки. Генератор поддерживает 12 протоколов (включая ShadowTLS и Mieru), выносит БС-узлы (WS / VLESS XHTTP) в 3-й резервный пул «VPN (БС) Авто», проверяет WS-бэкенды пробой TLS + WebSocket 101, строит каскад БС → VPS с проверкой каждые 20 секунд и добавляет 1-тап селектор Звонки (БС) в sing-box.",
      faq3Q: "Чем shytokryto отличается от Amnezia (свой VPS и Premium), Happ, RoscomVPN Routing и zapret?",
      faq3A: "zapret и ByeDPI работают без туннеля и не скрывают IP провайдера. Amnezia (свой VPS) поднимает 1-хоп туннель к одному серверу через AmneziaWG или Xray. Amnezia Premium и Happ привязаны к общим серверам или правилам провайдера, а RoscomVPN Routing объединяет РФ и РБ без 2-хоп VPS. shytokryto сочетает связку VPN → VPS, защиту IP сервера, 3-ярусный резерв БС, отдельные слои звонков и игр, pf Kill Switch и выгрузку на клиенты.",
      faq4Q: "Какие телефоны, ТВ и роутеры поддерживаются?",
      faq4A: "Вкладка «Установки» собирает QR-ссылки и офлайн-архивы .zip, .yaml и .json для iOS (iPhone и iPad: RabbitHole, Clash Mi mips, sing-box MT), Android и Android TV (RabbitHole, Clash Mi, sing-box SFA gvisor), Apple TV, OpenWrt (HomeProxy, PassWall2, podkop, nikki, OpenClash) и Keenetic.",
      faq5Q: "Как разделяются звонки, пуши и онлайн-игры?",
      faq5A: "Голос и видео в Telegram, WhatsApp, FaceTime, Discord, Zoom, Google Meet, Slack/Chime, Teams, Webex, Figma и Miro идут через 1-хоп пул «Звонки Авто» (и «Звонки (БС)» в sing-box) с защитой эфемерного WebRTC. Пуш-сервисы (APNs, FCM, vkpns, oneme) получают Real-IP DNS, а игры (MLBB, Steam и др.) вынесены в Real-IP мимо Fake-IP выше QUIC REJECT.",
      faq6Q: "Собирается ли телеметрия и как хранятся ключи с одним VPS?",
      faq6A: "Телеметрии, аналитики и облачных аккаунтов нет. Ключи лежат локально в SecretsVault (AES-256-GCM под Touch ID), pfctl блокирует утечки при обрыве, ядра пишут только ошибки (Fake-IP хранится в RAM и не пишется на диск, очистка логов доступна в Настройках), свой VPS работает в режиме No-Logs, а несколько Mac изолируют профили по instance.id.",
      faq7Q: "Куда ставится приложение и как подключить CLI, MCP и ИИ-агента?",
      faq7A: "Однострочный install.sh, Universal DMG (arm64 + x86_64), Homebrew Cask и сборка из исходников ставят /Applications/shytokryto.app и обёртку ~/.local/bin/shytokryto (34 команды с --json). Локальный stdio MCP-сервер (31 инструмент без доступа к секретам, включая поиск доменов и Справку) запускается по запросу и подключается в Настройках для Claude Desktop, Claude Code, Grok Build, Antigravity, Codex и Qwen Code.",
      faq8Q: "Сколько стоит shytokryto?",
      faq8A: "Приложение, CLI, скрипты VPS и генератор профилей бесплатны для личного (некоммерческого) использования по лицензии PolyForm Strict 1.0.0. Код открыт для аудита без триалов и аккаунтов; модификация, ребрендинг, распространение и коммерческое использование без разрешения автора запрещены. Вы оплачиваете только свой VPN или VPS напрямую выбранному провайдеру.",
      faq9Q: "Почему каскад защищает ChatGPT и Claude, чем Self-SNI лучше чужих доменов и как изолируются торренты?",
      faq9A: "В режиме «Двойной · VPN + VPS» цепь «транзит → свой VPS» скрывает факт VPN от оператора, а ChatGPT, Claude и банки видят один постоянный IP вашего VPS под защитой strictVpsIpLock. Свой поддомен с Caddy (Self-SNI на VLESS Reality + XHTTP) заменяет заблокированные чужие SNI вроде Microsoft. Торренты и P2P вынесены в отдельный пул «VPN Торренты», поэтому обычные узлы не банятся.",
      faq10Q: "Есть ли версии для Windows, Linux и Android и что планируется дальше?",
      faq10A: "В дорожной карте v0.2.0 запланированы десктопные клиенты для Windows 10/11 (.exe, .msi, portable.zip) и Linux (.deb, .rpm, .AppImage) на Flutter с системным демоном на Go (WFP / nftables Kill Switch), затем перенос бэкенда на Go и собственный Android-клиент (нативное приложение для macOS на Swift сохраняется). На этапе v0.3.0 добавятся несколько VPS (Multi-VPS), новые страны (KZ, TR, UZ, GE), гостевые приглашения без SSH и список узлов прямо в подписке.",
      docsTitle: "Подробные руководства",
      docsDesc: "Встроены прямо в приложение и открыты в репозитории GitHub.",
      docsList: [
        ["Как пользоваться: профили и маршруты", "Быстрый старт, переключение профилей и настройка направлений."],
        ["Архитектура, ядра mihomo/sing-box и DNS", "Устройство туннеля, 12 протоколов, Fake-IP и трёхъярусный DoH."],
        ["Сценарии работы: Двойной, VPS, Только VPN", "Выбор схемы под ваши подписки и наличие личного сервера."],
        ["Телефоны и планшеты (RabbitHole, Clash Mi, sing-box)", "Импорт по QR, офлайн-архивы и настройки клиентов iOS/Android."],
        ["Роутеры OpenWrt / Keenetic, ТВ и другие ПК", "Настройка HomeProxy, PassWall2, podkop, nikki и Apple TV."],
        ["Защита от утечек, Kill Switch и LuLu", "Якорь pfctl, пауза для Captive Wi-Fi и шифрование SecretsVault."],
        ["Браузеры, политики и режим разработки", "Политики для 9 браузеров, Spoof Timezone, WebRTC Leak Prevent, uBlock и тест утечек."],
        ["Обслуживание VPS, Self-SNI и частые решения", "Обновление узлов, XHTTP fallback, Multi-Mac и восстановление доступа."],
        ["Тесты на утечки IP, DNS и WebRTC", "Проверка выходного IP, изоляции DNS, пушей и отсутствия утечек WebRTC."],
        ["Словарь терминов", "Краткие пояснения 12 протоколов, режимов, БС и терминов маршрутизации."],
        ["Сравнение подходов и решений", "Архитектурные компромиссы против других клиентов и DPI-утилит."],
        ["Выбор VPN-провайдера и проверка совместимости", "На что смотреть при выборе транзитных подписок под БС, звонки и игры."],
        ["CLI, локальный MCP и ИИ-ассистенты", "Полный справочник по 34 командам CLI, 31 инструменту MCP и 6 клиентам."]
      ],
      ctaBottomTitle: "Установить " + CTA_INLINE_ICON_HTML + " на\u00A0macOS",
      footerTagline: "Раздельное туннелирование и маршрутизация для macOS, VPS и мобильных.",
      ftColProd: "Продукт",
      ftColComp: "Сравнение",
      ftColRes: "Ресурсы",
      ftColProj: "Проект",
      ftCmpAmn: "vs Amnezia (свой VPS)",
      ftCmpAmp: "vs Amnezia Premium",
      cmpVpnName: "vs Обычный VPN",
      ftAllComp: "vs Бесплатные конфиги",
      ftLicense: "PolyForm Strict 1.0.0",
      footerReleases: "Релизы",
      footerContributing: "Правила"
    },
    en: {
      pageTitle: "shytokryto — split-tunneling controller for macOS, VPS & mobile",
      pageDesc: "Cascade VPN and split-tunneling controller for macOS, personal VPS, iOS, Android, and routers powered by mihomo and sing-box: keep local banks and maps direct, hold one static IP for ChatGPT & Claude, bypass БС whitelists, and run 1-hop calls, push, and Real-IP gaming.",
      ogTitle: "shytokryto — cascade VPN, split tunneling & whitelist bypass",
      ogDesc: "Split tunneling for macOS, VPS, iOS, Android & routers: БС whitelist bypass, static VPS IP for ChatGPT & Claude, 1-hop VoIP, push, Real-IP gaming & Self-SNI.",
      twTitle: "shytokryto — cascade VPN, split tunneling & personal VPS",
      twDesc: "Keep local banks and maps direct while holding one static IP for AI and work: whitelists, push, calls & Real-IP games split automatically with pf Kill Switch across Mac, iOS & Android.",
      navAria: "Primary navigation",
      langAria: "Site language",
      menuOpenAria: "Open menu",
      menuCloseAria: "Close menu",
      mobileNavAria: "Navigation menu",
      carouselAria: "shytokryto app screens",
      thumbsAria: "Select screen",
      thumbRoutesAria: "Routes",
      thumbSetupAria: "Setup",
      thumbRulesAria: "Rules",
      thumbBrowsersAria: "Browsers",
      thumbSettingsAria: "Settings",
      compareTabsAria: "Compare with alternatives",
      installTabsAria: "Installation methods",
      altSlide0: "shytokryto Routes: VPN → VPS chains, RU/BY/AZ directions, and live pings",
      altSlide1: "shytokryto Setup: QR subscriptions and offline bundles for RabbitHole, Clash Mi, and sing-box",
      altSlide2: "shytokryto Rules: exceptions, country rules, blocklists, games, and rule toggles",
      altSlide3: "shytokryto Browsers: privacy policies, WebRTC protection, and extensions for Safari, Chrome, Edge, and Firefox",
      altSlide4: "shytokryto Settings: appearance, menu bar tint, QR privacy, Touch ID, and autostart",
      altSetupShot: "shytokryto Setup tab for phones, TVs, and routers",
      navModes: "Modes",
      navFeatures: "Features",
      navCompare: "Compare",
      navInstall: "Install",
      navFaq: "FAQ",
      navDocs: "Docs",
      mobResLabel: "Resources",
      mobInstallLabel: "Install",
      mobCompare: "Comparisons",
      mobDmgSub: "Download Mac app",
      mobMobileTitle: "iOS & Android",
      mobAiSub: "For agents, MCP & CLI",
      heroStatic: "Split-tunneling",
      heroSubtitle: "Local banks, maps, and regional services open over their direct paths, voice calls, push, and games stay responsive, and ChatGPT, Claude, and work accounts see one steady IP. Configures macOS, personal VPS, БС whitelist reserves, iOS, Android, and routers.",
      ctaHeroInstall: "Install",
      ctaDownload: "Download for Mac",
      spec1: "Free · PolyForm Strict",
      spec2: "macOS 15+ · mihomo & sing-box",
      spec3: "No accounts or telemetry",
      bentoHeading: "Routes, БС bypass, and client devices",
      uiChainRoute: "VPN Auto → VPS",
      uiStateReady: "Ready",
      uiGuardTitle: "Failover Guard",
      uiFastEu: "Fast EU",
      uiStateActive: "Active",
      uiBsWs: "БС XHTTP / WS",
      uiStateStandby: "Standby",
      uiCallsAuto: "Calls Auto",
      uiAboveQuic: "Above QUIC REJECT · 24 ms",
      uiFastDeNl: "Fast EU (DE > NL)",
      uiResBsXhttp: "Reserve EU → БС XHTTP",
      uiVpsIpLock: "VPS IP Lock",
      uiStateLocked: "Locked",
      uiBrowsersHead: "Browsers · Policies",
      uiBrowserPolicyRow: "DoH off · Geo off · WebRTC",
      uiUblockTest: "uBlock Origin · Leak test",
      uiDiagHead: "Diagnostics · LuLu",
      uiStateAuto: "Auto",
      uiDiagLine1: "LaunchDaemons · pfctl Kill Switch · OK",
      uiDiagLine2: "LuLu Firewall · Network Extension Active",
      uiDiagLine3: "VPS SSH · Subscriptions · 0 issues",
      b1Title: "Dual · VPN + VPS",
      b1Text: "Your ISP sees an encrypted tunnel to the transit VPN. Banks and SaaS see only your static VPS IP.",
      b2Title: "Three Modes Per Profile",
      b2Text: "Runs with your personal VPS or purely on commercial subscriptions without renting a server.",
      segDual: "Dual",
      segVps: "VPS Only",
      segVpn: "VPN Only",
      b3Title: "Whitelist (БС) Failover",
      b3Text: "Supports 12 protocols including ShadowTLS and Mieru. Moves БС relays to Tier-3 reserve with live TLS + WebSocket 101 probes and VLESS XHTTP.",
      uiForbidDirect: "Forbid DIRECT",
      b4Title: "RU, BY & AZ Directions",
      b4Text: "Concurrent country directions with sanitized blocked-site lists and DIRECT leak locks.",
      b5Title: "Voice Calls & WebRTC",
      b5Text: "Dedicated 1-hop pool (Calls Auto and Calls БС in sing-box) for voice, video, and ephemeral WebRTC UDP ports.",
      b6Title: "Real-IP Gaming",
      b6Text: "Game domains and battle ports route outside Fake-IP above STUN and QUIC REJECT so lobby and match share one IP.",
      b7Title: "Kill Switch & Vault",
      b7Text: "On tunnel drop, pfctl blocks external traffic. Local AES-256-GCM keys sit behind Touch ID with no accounts or telemetry.",
      b8Title: "Mobile, TV & Routers",
      b8Text: "Ready QR links and offline .zip, .yaml, and .json bundles for iPhone, iPad, Android, TV, OpenWrt, and Keenetic.",
      b9Title: "Staged Rules & 3-Tier DoH",
      b9Text: "Apply rule edits in one save without unnecessary core restarts. 3-tier DoH (Control D, RethinkDNS, БС) prevents DNS leaks.",
      hlHeading: "Automation, browsers, and diagnostics",
      hl1Title: "CLI, local MCP & AI agents",
      hl1Text: "34 JSON CLI commands and a built-in stdio MCP server (31 tools with no secret access or idle load). AI agents check routes and deploy via AGENTS.md.",
      hl2Title: "Automatic route failover",
      hl2Text: "Background checks every 20 seconds move failed transit links to Reserve or БС. Your VPS exit IP does not change while IP lock stays on.",
      hl3Title: "Browser policies & extensions",
      hl3Text: "One click turns off custom DoH, geolocation, HTTP/3 QUIC, and WebRTC leaks in Chrome, Brave, Arc, Edge, Vivaldi, Opera, Firefox, and Zen (plus Safari), installs 3 extensions, and checks leaks locally.",
      hl4Title: "Diagnostics & LuLu Firewall",
      hl4Text: "Checks LaunchDaemons, pf Kill Switch, subscriptions (skipped-node counts without exposing keys), daemon/VPS SHA-256 drift, SSH, and LuLu Firewall, offering one-click fixes.",
      devHeading: "Shared rules for Mac, iOS, Android, and routers",
      devDesc: "Rules from Mac export straight to phones, TVs, and routers via QR or archive. Multiple Macs on one VPS keep separate profiles without overwriting each other.",
      devPill1: "Native SwiftUI",
      devPill2: "SecretsVault AES-256-GCM",
      devPill3: "Multi-Mac Isolation",
      devPill4: "No telemetry",
      compareTitle: "How shytokryto compares",
      compareDisclaimer: "How routing layers, whitelist bypass, and IP protection differ",
      cmpShowFull: "Show full comparison",
      cmpHideFull: "Hide full comparison",
      tabCmpAmn: "Amnezia (Self-Hosted)",
      tabCmpAmp: "Amnezia Premium",
      tabCmpVpn: "Commercial VPN",
      tabCmpFree: "Free Configs",
      installDesc: "Pick your install method for macOS 15+: one-line installer, Homebrew Cask, source build, or AI agent.",
      installOr: "or via terminal & AI",
      tabInstall: "Install",
      tabSource: "Source",
      tabAi: "AI & MCP",
      instHeadOneLine: "macOS · one-line",
      instHeadBrew: "Homebrew · Cask",
      instHeadSource: "bash · no mise needed",
      instHeadMise: "mise · optional",
      copyBtn: "Copy",
      copiedBtn: "Copied",
      brewNote: "One-line <code>install.sh</code> checks for working Python 3.9+, verifies SHA-256, clears quarantine, and installs the CLI with <code>mihomo</code> on Apple Silicon and Intel without Homebrew or Xcode. For manual <code>.dmg</code> or Cask installs, run <code>xattr -cr /Applications/shytokryto.app</code>.",
      sourceNote: "<code>xcode-select --install</code> and working Python <code>3.9+</code> suffice. Full Xcode, <code>mise</code>, and Homebrew are optional: cores download with SHA-256 verification.",
      aiPromptCode: "Read Section 0 in https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md: install shytokryto (via install.sh, Homebrew Cask, scripts/install.sh, or mise), check for an active third-party VPN, ask for my mode (VPN + VPS / VPS / VPN Only), directions (RU/BY/AZ), and optional VPS details (never asking for passwords or subscription URLs in chat), connect shytokryto mcp to the current client, ask whether to add other detected clients, and verify with shytokryto diag --json. If I ask to uninstall later, follow the uninstall checklist from the same section.",
      aiNote: "Connect in 1 click under Settings for Claude Desktop, Claude Code, Grok Build, Antigravity, Codex, and Qwen Code. The 31-tool server launches on demand without access to secrets.",
      vpsSummary: "Optional: personal VPS setup (Ubuntu 22.04+ / Debian 12+)",
      faqTitle: "Frequently asked questions",
      faq1Q: "Do I need a personal VPS server to use shytokryto?",
      faq1A: "No. VPN Only mode runs on one or more commercial VPN subscriptions without renting a server, and strips all VPS keys and domains from generated configs.",
      faq2Q: "How does whitelist (БС) failover and pool probing work?",
      faq2A: "Hard L3 IP whitelists (ACL) cannot be bypassed directly by switching protocols to a foreign VPS: they require БС relay nodes inside allowed networks or CDNs from your subscription. The generator supports 12 protocols (including ShadowTLS and Mieru), isolates БС nodes (WS / VLESS XHTTP) into Tier-3 pool \"VPN (БС) Авто\", verifies WS backends with TLS + WebSocket 101 probes, chains БС → VPS every 20 seconds, and adds a 1-tap Calls (БС) selector in sing-box.",
      faq3Q: "How is shytokryto different from Amnezia (Self-Hosted & Premium), Happ, RoscomVPN Routing, or zapret?",
      faq3A: "zapret and ByeDPI run without an encrypted tunnel and expose your ISP IP. Amnezia (Self-Hosted) sets up a 1-hop tunnel to one server via AmneziaWG or Xray. Amnezia Premium and Happ tie you to shared servers or provider rules, while RoscomVPN Routing merges RU and BY without a 2-hop VPS. shytokryto pairs a VPN → VPS cascade, exit-IP protection, 3-tier БС failover, separate VoIP and gaming layers, pf Kill Switch, and client exports.",
      faq4Q: "Which phones, TVs, and routers are supported?",
      faq4A: "The Setup tab builds QR subscriptions and offline .zip, .yaml, and .json archives for iOS (iPhone and iPad: RabbitHole, Clash Mi mips, sing-box MT), Android and Android TV (RabbitHole, Clash Mi, sing-box SFA gvisor), Apple TV, OpenWrt (HomeProxy, PassWall2, podkop, nikki, OpenClash), and Keenetic.",
      faq5Q: "How are voice calls, push notifications, and online games separated?",
      faq5A: "Voice and video calls on Telegram, WhatsApp, FaceTime, Discord, Zoom, Google Meet, Slack/Chime, Teams, Webex, Figma, and Miro route via the 1-hop Calls Auto pool (plus Calls (БС) in sing-box) with ephemeral WebRTC protection. Push services (APNs, FCM, vkpns, oneme) receive Real-IP DNS, while games (MLBB, Steam, and others) stay on Real-IP outside Fake-IP above QUIC REJECT.",
      faq6Q: "Is there any telemetry and how are keys & Multi-Mac setups secured?",
      faq6A: "There is no telemetry, analytics, or cloud account. Secrets stay locally on Mac in SecretsVault (AES-256-GCM behind Touch ID), pfctl blocks leaks on drops, cores log errors only (Fake-IP stays in RAM with no disk persistence, and log clearing is available in Settings), self-hosted VPS deploys in No-Logs mode, and multiple Macs isolate profiles via instance.id.",
      faq7Q: "Where is the app installed and how do CLI, MCP, and AI agents work?",
      faq7A: "One-line install.sh, Universal DMG (arm64 + x86_64), Homebrew Cask, and source installs deploy /Applications/shytokryto.app and ~/.local/bin/shytokryto (34 commands with --json). The local stdio MCP server (31 tools without secret access, including domain discovery and Guide reader) launches on demand and connects in Settings for Claude Desktop, Claude Code, Grok Build, Antigravity, Codex, and Qwen Code.",
      faq8Q: "How much does shytokryto cost?",
      faq8A: "The app, CLI, VPS scripts, and profile generator are free for personal noncommercial use under PolyForm Strict 1.0.0. Source is open for audit with no trials or accounts; modification, rebranding, redistribution, and commercial use without the author's permission are prohibited. You only pay your chosen VPN or VPS provider directly.",
      faq9Q: "How does cascade VPN protect ChatGPT and Claude, why use Self-SNI, and how are torrents isolated?",
      faq9A: "In Dual · VPN + VPS mode, the transit → personal VPS cascade hides VPN traffic from your ISP while ChatGPT, Claude, and banks always see one static VPS IP guarded by strictVpsIpLock. A custom subdomain with Caddy (Self-SNI on VLESS Reality + XHTTP) avoids blocked third-party SNIs such as Microsoft. Torrents and P2P sit in the separate Torrent pool so everyday nodes stay unbanned.",
      faq10Q: "Are Windows, Linux, and Android versions planned?",
      faq10A: "The v0.2.0 roadmap schedules desktop clients for Windows 10/11 (.exe, .msi, portable.zip) and Linux (.deb, .rpm, .AppImage) built in Flutter with a Go system daemon (WFP / nftables Kill Switch), followed by porting the Python backend to Go and building a dedicated Android client (keeping the native Swift macOS app). Stage v0.3.0 adds Multi-VPS, extra countries (KZ, TR, UZ, GE), guest invites without SSH, and node browsing inside subscriptions.",
      docsTitle: "Detailed guides",
      docsDesc: "Available directly inside the app's Help section and on GitHub.",
      docsList: [
        ["How to Use: Profiles & Routes", "First launch, switching profiles, and setting country directions."],
        ["Architecture, mihomo/sing-box & DNS", "How the TUN pipeline, 12 protocols, Fake-IP, and 3-tier DoH work."],
        ["Operating Modes: Dual, VPS Only, VPN Only", "Choosing a setup with a self-hosted server or subscriptions alone."],
        ["Phones & Tablets (RabbitHole, Clash Mi, sing-box)", "QR subscriptions, offline archives, and required iOS/Android settings."],
        ["OpenWrt / Keenetic Routers, TV & Other PCs", "Configuring HomeProxy, PassWall2, podkop, nikki, and Apple TV."],
        ["Leak Protection, Kill Switch & LuLu", "pfctl anchor rules, Captive Wi-Fi pause, and SecretsVault Touch ID."],
        ["Browsers, Policies & Development Setup", "Privacy policies for 9 browsers, Spoof Timezone, WebRTC Leak Prevent, uBlock, and leak test."],
        ["VPS Operations, Self-SNI & Common Fixes", "Updating nodes, XHTTP fallback, Multi-Mac isolation, and recovery."],
        ["IP, DNS & WebRTC Leak Tests", "Verifying exit IPs, DNS containment, push delivery, and ephemeral WebRTC safety."],
        ["Glossary of Terms", "Plain definitions of 12 protocols, БС whitelists, and routing groups."],
        ["Architecture Decisions & Comparisons", "Why the two-hop controller is built this way vs alternatives."],
        ["Choosing a VPN Provider", "What to verify in transit subscriptions for БС, voice calls, and gaming."],
        ["CLI, Local MCP & AI Assistants", "Complete reference for all 34 CLI commands, 31 MCP tools, and 6 clients."]
      ],
      ctaBottomTitle: "Install " + CTA_INLINE_ICON_HTML + " on\u00A0macOS",
      footerTagline: "Split-tunneling and routing controller for macOS, VPS & mobile.",
      ftColProd: "Product",
      ftColComp: "Compare",
      ftColRes: "Resources",
      ftColProj: "Project",
      ftCmpAmn: "vs Amnezia (Self-Hosted)",
      ftCmpAmp: "vs Amnezia Premium",
      cmpVpnName: "vs Commercial VPN",
      ftAllComp: "vs Free Configs",
      ftLicense: "PolyForm Strict 1.0.0",
      footerReleases: "Releases",
      footerContributing: "Contributing"
    }
  };

  var DOC_SLUGS = [
    "00-how-to-use.md",
    "01-architecture.md",
    "02-scenarios.md",
    "03-mobile.md",
    "04-devices.md",
    "05-protection.md",
    "06-browsers-dev.md",
    "07-vps-troubleshooting.md",
    "08-leak-tests.md",
    "09-glossary.md",
    "10-decisions.md",
    "11-vpn-providers.md",
    "12-cli-mcp.md"
  ];

  var HTML_KEYS = { installDesc: true, brewNote: true, sourceNote: true, ctaBottomTitle: true };
  var currentSlide = 0;
  var phraseIdx = 0;
  var activeCmpKey = "amn";
  var compareExpanded = false;

  function currentLang() {
    return document.documentElement.lang === "en" ? "en" : "ru";
  }

  function detectInitialLang() {
    try {
      var qp = new URLSearchParams(window.location.search).get("lang");
      if (qp === "ru" || qp === "en") return qp;
      var saved = window.localStorage.getItem(STORAGE_LANG);
      if (saved === "ru" || saved === "en") return saved;
    } catch (_) {}
    return "ru";
  }

  function applyVersionToDom(ver) {
    activeVersion = ver;
    var dmgUrl = "https://github.com/" + REPO + "/releases/download/v" + ver + "/shytokryto.dmg";
    var tagUrl = "https://github.com/" + REPO + "/releases/tag/v" + ver;

    var meta = document.querySelector('meta[name="shytokryto-version"]');
    if (meta) meta.setAttribute("content", ver);

    document.querySelectorAll("[data-download-dmg]").forEach(function (a) {
      a.setAttribute("href", dmgUrl);
    });
    document.querySelectorAll("[data-release-link]").forEach(function (a) {
      if ((a.getAttribute("href") || "").indexOf("/releases") !== -1) {
        a.setAttribute("href", tagUrl);
      }
    });
    document.querySelectorAll("[data-version='prefix']").forEach(function (el) {
      el.textContent = "v" + ver;
    });
    document.querySelectorAll("[data-footer-meta]").forEach(function (el) {
      el.textContent = "shytokryto · PolyForm Strict 1.0.0 · v" + ver;
    });
  }

  function refreshLatestVersionFromGitHub() {
    var now = Date.now();
    try {
      var raw = window.sessionStorage.getItem(STORAGE_VER_CACHE);
      if (raw) {
        var cached = JSON.parse(raw);
        if (cached && cached.ver && now - (cached.ts || 0) < 900000) {
          if (cached.ver !== activeVersion) applyVersionToDom(cached.ver);
          return;
        }
      }
    } catch (_) {}

    if (typeof window.fetch !== "function") return;
    window.fetch("https://api.github.com/repos/" + REPO + "/releases/latest", {
      headers: { Accept: "application/vnd.github+json" }
    })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (!data || !data.tag_name) return;
        var v = String(data.tag_name).replace(/^v/, "").trim();
        if (!/^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.]+)?$/.test(v)) return;
        try {
          window.sessionStorage.setItem(STORAGE_VER_CACHE, JSON.stringify({ ver: v, ts: Date.now() }));
        } catch (_) {}
        if (v !== activeVersion) applyVersionToDom(v);
      })
      .catch(function () {});
  }

  var DOC_ICONS = [
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><polygon points="16.24 7.76 14.12 14.12 7.76 16.24 9.88 9.88 16.24 7.76"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><line x1="6" y1="3" x2="6" y2="15"/><circle cx="18" cy="6" r="3"/><circle cx="6" cy="18" r="3"/><path d="M18 9a9 9 0 0 1-9 9"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="2" width="12" height="20" rx="2.5"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="14" width="20" height="7" rx="2"/><path d="M6 14v-3"/><path d="M18 14V7"/><line x1="12" y1="17.5" x2="12.01" y2="17.5"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><line x1="2" y1="12" x2="22" y2="12"/><path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="20" height="7" rx="2"/><rect x="2" y="14" width="20" height="7" rx="2"/><line x1="6" y1="6.5" x2="6.01" y2="6.5"/><line x1="6" y1="17.5" x2="6.01" y2="17.5"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><polyline points="22 12 18 12 15 21 9 3 6 12 2 12"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z"/><path d="M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><line x1="12" y1="3" x2="12" y2="21"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/><line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/><line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/><line x1="1" y1="14" x2="7" y2="14"/><line x1="9" y1="8" x2="15" y2="8"/><line x1="17" y1="16" x2="23" y2="16"/></svg>',
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>'
  ];

  function renderDocs(lang) {
    var grid = document.getElementById("docs-grid");
    if (!grid) return;
    var items = I18N[lang].docsList;
    var prefix = lang === "en" ? "en/" : "";
    grid.innerHTML = "";
    items.forEach(function (pair, idx) {
      var a = document.createElement("a");
      a.className = "doc-item";
      a.href = DOCS_BASE + prefix + DOC_SLUGS[idx];
      a.target = "_blank";
      a.rel = "noopener noreferrer";

      var icon = document.createElement("span");
      icon.className = "doc-icon";
      icon.setAttribute("aria-hidden", "true");
      icon.innerHTML = DOC_ICONS[idx % DOC_ICONS.length];

      var body = document.createElement("span");
      body.className = "doc-body";

      var title = document.createElement("span");
      title.className = "doc-title";
      title.textContent = fixWidows(pair[0], lang);

      var desc = document.createElement("span");
      desc.className = "doc-desc";
      desc.textContent = fixWidows(pair[1], lang);

      body.appendChild(title);
      body.appendChild(desc);
      a.appendChild(icon);
      a.appendChild(body);
      grid.appendChild(a);
    });
  }

  function syncCompareToggle(lang) {
    var dict = I18N[lang] || I18N.ru;
    var card = document.getElementById("compare-card");
    var btn = document.getElementById("compare-toggle-btn");
    var lbl = document.getElementById("compare-toggle-label");
    if (card) card.classList.toggle("is-expanded", compareExpanded);
    if (btn) btn.setAttribute("aria-expanded", compareExpanded ? "true" : "false");
    if (lbl) lbl.textContent = fixWidows(compareExpanded ? dict.cmpHideFull : dict.cmpShowFull, lang);
  }

  function renderComparison(lang) {
    var langData = COMPARE_DATA[lang] || COMPARE_DATA.ru;
    var cols = document.getElementById("compare-columns");
    var active = langData.items[activeCmpKey];
    if (!cols || !active) return;

    cols.innerHTML = "";

    var rightBg = document.createElement("div");
    rightBg.className = "compare-right-bg";
    rightBg.setAttribute("aria-hidden", "true");
    cols.appendChild(rightBg);

    var headAlt = document.createElement("div");
    headAlt.className = "cmp-head is-alt";
    var hAlt = document.createElement("h3");
    hAlt.textContent = fixWidows((lang === "en" ? "Choose " : "Выбирайте ") + active.name, lang);
    headAlt.appendChild(hAlt);
    cols.appendChild(headAlt);

    var headShy = document.createElement("div");
    headShy.className = "cmp-head is-shy";
    headShy.innerHTML = '<svg class="brand-mark" width="19" height="19" viewBox="8 8 84 84" fill="none" aria-hidden="true"><path d="M20.5 28 Q50 0 79.5 28" stroke="currentColor" stroke-width="11" stroke-linecap="round"/><line x1="20.5" y1="45" x2="79.5" y2="45" stroke="currentColor" stroke-width="11" stroke-linecap="round"/><rect x="29" y="56" width="42" height="19" rx="4.5" fill="currentColor"/><line x1="20.5" y1="86" x2="79.5" y2="86" stroke="currentColor" stroke-width="11" stroke-linecap="round"/></svg><h3></h3>';
    headShy.querySelector("h3").textContent = fixWidows(lang === "en" ? "Choose shytokryto" : "Выбирайте shytokryto", lang);
    cols.appendChild(headShy);

    var sumAlt = document.createElement("p");
    sumAlt.className = "cmp-summary is-alt";
    sumAlt.textContent = fixWidows(active.shortAltText, lang);
    cols.appendChild(sumAlt);

    var sumShy = document.createElement("p");
    sumShy.className = "cmp-summary is-shy";
    sumShy.textContent = fixWidows(active.shortShyText, lang);
    cols.appendChild(sumShy);

    var checkSvg = '<span class="choice-check" aria-hidden="true"><svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3"><polyline points="20 6 9 17 4 12"/></svg></span>';

    var listAlt = document.createElement("ul");
    listAlt.className = "choice-list is-alt";
    active.whenAlt.forEach(function (t) {
      var li = document.createElement("li");
      li.innerHTML = checkSvg + "<span></span>";
      li.querySelector("span:last-child").textContent = fixWidows(t, lang);
      listAlt.appendChild(li);
    });
    cols.appendChild(listAlt);

    var listShy = document.createElement("ul");
    listShy.className = "choice-list is-shy";
    active.whenShy.forEach(function (t) {
      var li = document.createElement("li");
      li.innerHTML = checkSvg + "<span></span>";
      li.querySelector("span:last-child").textContent = fixWidows(t, lang);
      listShy.appendChild(li);
    });
    cols.appendChild(listShy);

    var lastIdx = active.rows.length - 1;
    active.rows.forEach(function (pair, idx) {
      var critText = fixWidows(langData.criteria[idx], lang);
      var rowNum = String(idx + 4);

      var cellAlt = document.createElement("div");
      cellAlt.className = "cmp-detail-cell is-alt" + (idx === lastIdx ? " is-last" : "");
      cellAlt.style.setProperty("--row", rowNum);

      var cCritAlt = document.createElement("span");
      cCritAlt.className = "cmp-criterion";
      cCritAlt.textContent = critText;
      cellAlt.appendChild(cCritAlt);

      var cMobAlt = document.createElement("span");
      cMobAlt.className = "cmp-mobile-col";
      cMobAlt.textContent = active.name;
      cellAlt.appendChild(cMobAlt);

      var status = pair[1][0];
      var iconHtml = status === "ok" ? ICONS.check : (status === "mid" ? ICONS.minus : ICONS.cross);
      var cls = status === "ok" ? "is-ok" : (status === "mid" ? "is-mid" : "is-no");
      var altRow = document.createElement("div");
      altRow.className = "cmp-cell";
      altRow.innerHTML = '<span class="cmp-icon ' + cls + '">' + iconHtml + '</span><span></span>';
      var altSpan = altRow.querySelector("span:last-child");
      altSpan.textContent = fixWidows(pair[1][1], lang);
      if (status === "no") altSpan.className = "cmp-text-muted";
      cellAlt.appendChild(altRow);
      cols.appendChild(cellAlt);

      var cellShy = document.createElement("div");
      cellShy.className = "cmp-detail-cell is-shy" + (idx === lastIdx ? " is-last" : "");
      cellShy.style.setProperty("--row", rowNum);

      var cCritShy = document.createElement("span");
      cCritShy.className = "cmp-criterion";
      cCritShy.textContent = critText;
      cellShy.appendChild(cCritShy);

      var cMobShy = document.createElement("span");
      cMobShy.className = "cmp-mobile-col";
      cMobShy.textContent = "shytokryto";
      cellShy.appendChild(cMobShy);

      var shyRow = document.createElement("div");
      shyRow.className = "cmp-cell";
      shyRow.innerHTML = '<span class="cmp-icon is-shy">' + ICONS.check + '</span><span></span>';
      shyRow.querySelector("span:last-child").textContent = fixWidows(pair[0], lang);
      cellShy.appendChild(shyRow);
      cols.appendChild(cellShy);
    });

    syncCompareToggle(lang);

    document.querySelectorAll("[data-cmp-tab]").forEach(function (btn) {
      var on = btn.getAttribute("data-cmp-tab") === activeCmpKey;
      btn.classList.toggle("is-active", on);
      btn.setAttribute("aria-selected", on ? "true" : "false");
    });
  }

  function updateCaption() {
    var capTitle = document.getElementById("cap-title");
    var capDesc = document.getElementById("cap-desc");
    var lang = currentLang();
    var pair = (SLIDES[lang] || SLIDES.ru)[currentSlide];
    if (capTitle && capDesc && pair) {
      capTitle.textContent = pair[0];
      capDesc.textContent = fixWidows(pair[1], lang);
    }
  }

  function syncLangUrl(lang, fromUserClick) {
    try {
      if (!window.history || typeof window.history.replaceState !== "function") return;
      if (typeof window.URLSearchParams !== "function") return;
      var params = new URLSearchParams(window.location.search);
      if (lang === "en") {
        params.set("lang", "en");
      } else if (lang === "ru" && fromUserClick) {
        params.delete("lang");
      }
      var qs = params.toString();
      var next = window.location.pathname + (qs ? "?" + qs : "") + window.location.hash;
      var current = window.location.pathname + window.location.search + window.location.hash;
      if (next !== current) {
        window.history.replaceState(null, "", next);
      }
    } catch (_) {}
  }

  function applyLang(lang, fromUserClick) {
    var dict = I18N[lang] || I18N.ru;
    document.documentElement.lang = lang;
    document.title = dict.pageTitle;
    var canonicalUrl = "https://twelve-months.github.io/shytokryto/" + (lang === "en" ? "?lang=en" : "");
    var metaDesc = document.querySelector('meta[name="description"]');
    if (metaDesc && dict.pageDesc) metaDesc.setAttribute("content", dict.pageDesc);
    var canonicalLink = document.querySelector('link[rel="canonical"]');
    if (canonicalLink) canonicalLink.setAttribute("href", canonicalUrl);
    var ogTitle = document.querySelector('meta[property="og:title"]');
    if (ogTitle && dict.ogTitle) ogTitle.setAttribute("content", dict.ogTitle);
    var ogDesc = document.querySelector('meta[property="og:description"]');
    if (ogDesc && dict.ogDesc) ogDesc.setAttribute("content", dict.ogDesc);
    var ogUrl = document.querySelector('meta[property="og:url"]');
    if (ogUrl) ogUrl.setAttribute("content", canonicalUrl);
    var ogLocale = document.querySelector('meta[property="og:locale"]');
    if (ogLocale) ogLocale.setAttribute("content", lang === "en" ? "en_US" : "ru_RU");
    var twTitle = document.querySelector('meta[name="twitter:title"]');
    if (twTitle && dict.twTitle) twTitle.setAttribute("content", dict.twTitle);
    var twDesc = document.querySelector('meta[name="twitter:description"]');
    if (twDesc && dict.twDesc) twDesc.setAttribute("content", dict.twDesc);
    try {
      window.localStorage.setItem(STORAGE_LANG, lang);
    } catch (_) {}
    syncLangUrl(lang, Boolean(fromUserClick));
    document.querySelectorAll("[data-scroll-top]").forEach(function (el) {
      el.setAttribute("href", lang === "en" ? "./?lang=en" : "./");
    });

    document.querySelectorAll("[data-i18n]").forEach(function (el) {
      var key = el.getAttribute("data-i18n");
      if (!(key in dict)) return;
      if (HTML_KEYS[key]) {
        el.innerHTML = fixWidowsHtml(dict[key], lang);
      } else {
        el.textContent = key === "aiPromptCode" ? dict[key] : fixWidows(dict[key], lang);
      }
    });

    document.querySelectorAll("[data-i18n-aria]").forEach(function (el) {
      var key = el.getAttribute("data-i18n-aria");
      if (key in dict) el.setAttribute("aria-label", dict[key]);
    });

    document.querySelectorAll("[data-i18n-alt]").forEach(function (el) {
      var key = el.getAttribute("data-i18n-alt");
      if (key in dict) el.setAttribute("alt", dict[key]);
    });

    document.querySelectorAll("[data-set-lang]").forEach(function (btn) {
      var active = btn.getAttribute("data-set-lang") === lang;
      btn.classList.toggle("is-active", active);
      btn.setAttribute("aria-pressed", active ? "true" : "false");
    });

    document.querySelectorAll(".copy-btn").forEach(function (btn) {
      if (!btn.classList.contains("is-copied")) {
        btn.textContent = dict.copyBtn;
      }
    });

    var phraseEl = document.getElementById("hero-phrase");
    if (phraseEl) {
      var list = PHRASES[lang] || PHRASES.ru;
      phraseEl.querySelectorAll(".hero-phrase-item.is-exit").forEach(function (n) { n.remove(); });
      var curItem = phraseEl.querySelector(".hero-phrase-item.is-current") || phraseEl.querySelector(".hero-phrase-item");
      var phraseTxt = fixWidows(list[phraseIdx % list.length], lang);
      if (curItem) {
        curItem.textContent = phraseTxt;
      } else {
        var span = document.createElement("span");
        span.className = "hero-phrase-item is-current";
        span.textContent = phraseTxt;
        phraseEl.textContent = "";
        phraseEl.appendChild(span);
      }
    }

    renderDocs(lang);
    renderComparison(lang);
    updateCaption();
    applyVersionToDom(activeVersion);
  }

  function setupMobileOverlay() {
    var toggle = document.getElementById("menu-toggle");
    var closeBtn = document.getElementById("mobile-close");
    var overlay = document.getElementById("mobile-overlay");
    var themeMeta = document.querySelector('meta[name="theme-color"]');
    if (!toggle || !overlay) return;

    function setOpen(open) {
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
      if (open) {
        var toggleRect = toggle.getBoundingClientRect();
        var sw = window.innerWidth - document.documentElement.clientWidth;
        document.documentElement.classList.add("menu-open");
        document.body.style.paddingRight = sw > 0 ? sw + "px" : "";
        overlay.removeAttribute("hidden");
        overlay.scrollTop = 0;
        var pr = Math.max(18, Math.round(overlay.clientWidth - toggleRect.right));
        overlay.style.setProperty("--close-pr", pr + "px");
        if (themeMeta) themeMeta.setAttribute("content", "#1c1c1e");
      } else {
        overlay.setAttribute("hidden", "");
        document.documentElement.classList.remove("menu-open");
        document.body.style.paddingRight = "";
        overlay.style.removeProperty("--close-pr");
        if (themeMeta) themeMeta.setAttribute("content", "#f9f9f9");
      }
    }

    toggle.addEventListener("click", function () {
      setOpen(overlay.hasAttribute("hidden"));
    });
    if (closeBtn) {
      closeBtn.addEventListener("click", function () { setOpen(false); });
    }
    overlay.addEventListener("click", function (e) {
      if (e.target === overlay) setOpen(false);
    });
    overlay.querySelectorAll("a, [data-set-lang]").forEach(function (el) {
      el.addEventListener("click", function () { setOpen(false); });
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") setOpen(false);
    });
    window.addEventListener("resize", function () {
      if (window.innerWidth > 960) setOpen(false);
    });
  }

  function scrollChildX(container, child) {
    if (!container || !child) return;
    if (container.scrollWidth <= container.clientWidth + 1) return;
    var left = child.offsetLeft - (container.clientWidth - child.offsetWidth) / 2;
    var maxScroll = container.scrollWidth - container.clientWidth;
    var clamped = Math.max(0, Math.min(maxScroll, left));
    container.scrollTo({ left: clamped, behavior: "smooth" });
  }

  function setupEdgeFade(el) {
    if (!el) return function () {};
    function update() {
      var maxScroll = el.scrollWidth - el.clientWidth;
      if (maxScroll <= 2) {
        el.style.setProperty("--fade-start", "0px");
        el.style.setProperty("--fade-end", "0px");
        return;
      }
      var sl = el.scrollLeft;
      el.style.setProperty("--fade-start", sl > 2 ? "48px" : "0px");
      el.style.setProperty("--fade-end", sl < maxScroll - 2 ? "48px" : "0px");
    }
    el.addEventListener("scroll", update, { passive: true });
    window.addEventListener("resize", update);
    if (typeof window.ResizeObserver === "function") {
      new window.ResizeObserver(update).observe(el);
    }
    update();
    window.setTimeout(update, 80);
    return update;
  }

  function setupPhraseRotator() {
    var el = document.getElementById("hero-phrase");
    if (!el) return;
    if (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    window.setInterval(function () {
      if (document.hidden) return;
      el.querySelectorAll(".hero-phrase-item.is-exit").forEach(function (n) { n.remove(); });
      var prev = el.querySelector(".hero-phrase-item.is-current");
      var list = PHRASES[currentLang()] || PHRASES.ru;
      phraseIdx = (phraseIdx + 1) % list.length;

      var next = document.createElement("span");
      next.className = "hero-phrase-item is-enter";
      next.textContent = fixWidows(list[phraseIdx], currentLang());
      el.appendChild(next);
      void next.offsetHeight;

      if (prev) {
        prev.classList.remove("is-current");
        prev.classList.add("is-exit");
        window.setTimeout(function () {
          if (prev.parentNode === el) prev.remove();
        }, 1180);
      }
      next.classList.remove("is-enter");
      next.classList.add("is-current");
    }, 5400);
  }

  function setupCarousel() {
    var stage = document.getElementById("carousel-stage");
    var thumbsWrap = document.getElementById("carousel-thumbs");
    var slides = Array.prototype.slice.call(document.querySelectorAll(".carousel-slide"));
    var thumbs = Array.prototype.slice.call(document.querySelectorAll(".thumb-btn"));
    if (!stage || !slides.length || !thumbs.length) return;

    var count = slides.length;
    var touchStartX = null;
    var leaveTimer = null;

    function go(nextIdx) {
      var target = ((nextIdx % count) + count) % count;
      if (target === currentSlide) return;
      var prev = currentSlide;
      var dir = nextIdx > prev ? 1 : -1;

      var outgoing = slides[prev];
      var incoming = slides[target];
      if (leaveTimer) {
        window.clearTimeout(leaveTimer);
        leaveTimer = null;
      }

      slides.forEach(function (s, idx) {
        if (idx !== prev && idx !== target) {
          s.classList.remove("is-active", "is-leaving", "no-anim");
        }
      });

      incoming.classList.add("no-anim");
      incoming.classList.remove("is-leaving", "is-active");
      incoming.style.setProperty("--slide-x", (dir * 112) + "%");
      void incoming.offsetWidth;
      incoming.classList.remove("no-anim");

      outgoing.classList.remove("is-active");
      outgoing.classList.add("is-leaving");
      outgoing.style.setProperty("--slide-x", (-dir * 112) + "%");

      incoming.classList.add("is-active");
      incoming.style.setProperty("--slide-x", "0%");

      currentSlide = target;
      thumbs.forEach(function (t, i) {
        var active = i === currentSlide;
        t.classList.toggle("is-active", active);
        t.setAttribute("aria-selected", active ? "true" : "false");
      });
      scrollChildX(thumbsWrap, thumbs[currentSlide]);
      updateCaption();

      leaveTimer = window.setTimeout(function () {
        outgoing.classList.remove("is-leaving");
      }, 720);
    }

    thumbs.forEach(function (btn, i) {
      btn.addEventListener("click", function () { go(i); });
    });

    stage.addEventListener("keydown", function (e) {
      if (e.key === "ArrowLeft") go(currentSlide - 1);
      if (e.key === "ArrowRight") go(currentSlide + 1);
    });
    stage.addEventListener("touchstart", function (e) {
      if (e.touches && e.touches.length === 1) touchStartX = e.touches[0].clientX;
    }, { passive: true });
    stage.addEventListener("touchend", function (e) {
      if (touchStartX === null || !e.changedTouches || !e.changedTouches.length) return;
      var dx = e.changedTouches[0].clientX - touchStartX;
      touchStartX = null;
      if (Math.abs(dx) > 40) go(dx > 0 ? currentSlide - 1 : currentSlide + 1);
    });

    setupEdgeFade(thumbsWrap);
  }

  function setupCompareTabs() {
    var scrollWrap = document.getElementById("compare-tabs-scroll");
    var refreshFade = setupEdgeFade(scrollWrap);
    document.querySelectorAll("[data-cmp-tab]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        activeCmpKey = btn.getAttribute("data-cmp-tab") || "amn";
        renderComparison(currentLang());
        scrollChildX(scrollWrap, btn);
        refreshFade();
      });
    });
    var toggleBtn = document.getElementById("compare-toggle-btn");
    if (toggleBtn) {
      toggleBtn.addEventListener("click", function () {
        compareExpanded = !compareExpanded;
        syncCompareToggle(currentLang());
      });
    }
    document.querySelectorAll("[data-jump-cmp]").forEach(function (a) {
      a.addEventListener("click", function () {
        activeCmpKey = a.getAttribute("data-jump-cmp") || "amn";
        renderComparison(currentLang());
      });
    });
  }

  function setupInstallTabs() {
    var tabs = document.querySelectorAll(".install-tab");
    var panes = document.querySelectorAll(".install-pane");
    tabs.forEach(function (tab) {
      tab.addEventListener("click", function () {
        var target = tab.getAttribute("data-tab");
        tabs.forEach(function (t) {
          var isSel = t === tab;
          t.classList.toggle("is-active", isSel);
          t.setAttribute("aria-selected", isSel ? "true" : "false");
        });
        panes.forEach(function (p) {
          p.classList.toggle("is-active", p.getAttribute("data-pane") === target);
        });
      });
    });
  }

  function setupCopyButtons() {
    document.querySelectorAll(".copy-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        var targetId = btn.getAttribute("data-copy-target");
        var codeEl = targetId ? document.getElementById(targetId) : null;
        if (!codeEl) return;
        var text = codeEl.textContent || "";
        var copiedLabel = I18N[currentLang()].copiedBtn;
        var onCopied = function () {
          btn.classList.add("is-copied");
          btn.textContent = copiedLabel;
          window.setTimeout(function () {
            btn.classList.remove("is-copied");
            btn.textContent = I18N[currentLang()].copyBtn;
          }, 1600);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).then(onCopied).catch(function () {});
        }
      });
    });
  }

  function setupScrollTopLinks() {
    document.querySelectorAll("[data-scroll-top]").forEach(function (link) {
      link.addEventListener("click", function (e) {
        if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || e.button !== 0) return;
        e.preventDefault();
        var reduced = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
        window.scrollTo({ top: 0, behavior: reduced ? "auto" : "smooth" });
        if (window.location.hash) {
          try {
            if (window.history && typeof window.history.replaceState === "function") {
              window.history.replaceState(null, "", window.location.pathname + window.location.search);
            }
          } catch (_) {}
        }
      });
    });
  }

  document.addEventListener("DOMContentLoaded", function () {
    document.querySelectorAll("[data-set-lang]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        applyLang(btn.getAttribute("data-set-lang"), true);
      });
    });
    setupMobileOverlay();
    setupPhraseRotator();
    setupCarousel();
    setupCompareTabs();
    setupInstallTabs();
    setupCopyButtons();
    setupScrollTopLinks();
    applyLang(detectInitialLang(), false);
    refreshLatestVersionFromGitHub();
  });
})();
