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
    return m && m.content ? m.content.trim() : "0.1.4";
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
      ["Setup", "QR subscriptions and offline files for RabbitHole and Clash Mi"],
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
          shortAltText: "Если нужен один личный VPS по 1-хоп схеме (AmneziaWG / XRay) без транзитной подписки, 3-ярусного БС, слоёв звонков/игр и нескольких профилей.",
          shortShyText: "Если требуется 2-хоп цепь VPN → VPS со статичным IP, автопроверка БС и синхронизация правил на Mac, телефоны и роутеры.",
          whenAlt: [
            "Нужен быстрый 1-хоп клиент AmneziaWG / XRay под свой один сервер",
            "Не требуется цепочка VPN → VPS для банков и ИИ-аккаунтов",
            "Достаточно базовых списков сайтов без слоев VoIP/игр"
          ],
          whenShy: [
            "Нужен статичный IP личного VPS за транзитным VPN + Запретить DIRECT",
            "Требуется автотест БС (TLS + WS 101 / XHTTP) и пул Звонки Авто",
            "Нужен экспорт в RabbitHole, Clash Mi, sing-box и OpenWrt"
          ],
          rows: [
            [["shy", "Связка VPN + VPS, только VPS или только VPN"], ["ok", "Быстрое развёртывание одного своего VPS (AmneziaWG / XRay)"]],
            [["shy", "Одновременные RU / BY / AZ и запрет DIRECT"], ["mid", "Ручные списки раздельного туннелирования"]],
            [["shy", "Статичный IP VPS скрыт за транзитным VPN"], ["mid", "Один IP сервера напрямую от провайдера"]],
            [["shy", "L7-проверка WS 101, VLESS XHTTP и каскад БС → VPS"], ["no", "Без выделенного 3-ярусного пула под БС-узлы"]],
            [["shy", "1-хоп Звонки Авто + игры в Real-IP DNS"], ["no", "Нет отдельного слоя VoIP и игр"]],
            [["shy", "QR и архивы под RabbitHole, Clash Mi, OpenWrt"], ["mid", "Собственное приложение без профилей Clash/Mihomo"]],
            [["shy", "pfctl Kill Switch, SecretsVault и Touch ID"], ["mid", "Базовый Kill Switch без шифрованного хранилища связок"]]
          ]
        },
        amp: {
          name: "Amnezia Premium",
          shortAltText: "Если нужна готовая платная подписка в одном приложении без аренды своего VPS, 2-хоп связки и сложной маршрутизации по странам.",
          shortShyText: "Если нужен бесплатный контроллер (PolyForm Strict), выбор любых 2+ подписок и своего VPS со статичным IP, автотест БС и профили для iOS/Android/OpenWrt.",
          whenAlt: [
            "Нужна одна готовая подписка внутри фирменного клиента Amnezia",
            "Не требуются личный VPS, 2-хоп цепь и выбор независимых провайдеров",
            "Общие серверные IP не вызывают блокировок в банках и ИИ-сервисах"
          ],
          whenShy: [
            "Бесплатный контроллер с 2+ любыми подписками и статичным IP VPS",
            "Одновременные RU / BY / AZ с Запретить DIRECT, Звонки Авто и играми в Real-IP",
            "QR и архивы в RabbitHole, Clash Mi, sing-box, OpenWrt и pfctl Kill Switch"
          ],
          rows: [
            [["shy", "Бесплатно (личное использование): связка любых подписок и свой VPS"], ["mid", "Платная подписка на провайдера Amnezia"]],
            [["shy", "Одновременные RU / BY / AZ и запрет DIRECT"], ["mid", "Базовый сплит сайтов без жёстких правил стран"]],
            [["shy", "Статичный IP своего VPS за транзитным VPN"], ["no", "Общие IP серверов подписки видны антифроду"]],
            [["shy", "Резервный пул БС по 2+ провайдерам (WS 101 + XHTTP)"], ["mid", "Привязка только к обфускации и узлам Amnezia"]],
            [["shy", "1-хоп Звонки Авто + игры в Real-IP DNS"], ["no", "Нет отдельного слоя VoIP и игр выше QUIC REJECT"]],
            [["shy", "QR и архивы под RabbitHole, Clash Mi, sing-box и OpenWrt"], ["no", "Закрыто в приложении Amnezia без Mihomo/OpenWrt"]],
            [["shy", "Изолированный pfctl Kill Switch и SecretsVault"], ["mid", "Базовый Kill Switch внутри закрытого клиента"]]
          ]
        },
        happ: {
          name: "Happ / Hiddify / Karing",
          shortAltText: "Если у вас одна готовая коммерческая подписка и устраивают правила маршрутизации, которые зашил провайдер.",
          shortShyText: "Если хотите сами управлять маршрутами RU/BY/AZ, собирать 2-хоп цепь с VPS и защищать систему через pf Kill Switch.",
          whenAlt: [
            "Достаточно одного клиента для готовой ссылки от провайдера",
            "Не нужно поднимать личный VPS и 2-хоп антифрод-цепочку",
            "Не критичны прыжки общего IP при работе в сервисах"
          ],
          whenShy: [
            "Вы объединяете несколько подписок и свой VPS в одном профиле",
            "Нужны стабильный IP, Real-IP DNS для игр и отдельный пул звонков",
            "Нужен системный Kill Switch на pfctl и единый центр на Mac"
          ],
          rows: [
            [["shy", "Контроллер для Mac, VPS, iOS, Android и роутеров"], ["ok", "Клиентская оболочка для готовых подписок"]],
            [["shy", "Свои профили с одновременными RU / BY / AZ"], ["mid", "Зависит от правил внешней подписки"]],
            [["shy", "Статичный IP VPS с блокировкой смены IP"], ["no", "Общие IP подписки меняются между узлами"]],
            [["shy", "Активный тест WS 101 / XHTTP на своих узлах"], ["mid", "Полагается на список, отданный сервером"]],
            [["shy", "1-хоп Звонки Авто + игры выше QUIC REJECT"], ["no", "Нет выделенных правил для игр и WebRTC"]],
            [["shy", "Выдаёт подписки и архивы для разных клиентов"], ["ok", "Работает как конечный клиент на устройстве"]],
            [["shy", "Изолированный pfctl якорь и SecretsVault AES-256"], ["no", "Без системного Kill Switch macOS и оркестратора VPS"]]
          ]
        },
        rcv: {
          name: "RoscomVPN Routing",
          shortAltText: "Если нужен готовый файл правил или диплинк под Happ/INCY без собственного VPS, 2-хоп цепочки и раздельных политик по странам.",
          shortShyText: "Если нужны 2-хоп VPN → VPS со статичным IP, раздельные RU/BY/AZ с запретом DIRECT, чистые IP-чекеры, пул звонков и pf Kill Switch.",
          whenAlt: [
            "Нужен быстрый диплинк с готовыми правилами для Happ или INCY",
            "Устраивает объединённый DIRECT для РФ/РБ и торрентов",
            "Не требуется 2-хоп цепочка VPN → VPS и macOS Kill Switch"
          ],
          whenShy: [
            "Нужны раздельные направления RU / BY / AZ и тумблер Запретить DIRECT",
            "Важно не отправлять IP-чекеры (ipify, 2ip) в RU и держать статичный IP VPS",
            "Нужны 1-хоп Звонки Авто, Real-IP DNS для игр, SecretsVault и pfctl Kill Switch"
          ],
          rows: [
            [["shy", "Контроллер для Mac, VPS, iOS, Android и роутеров"], ["ok", "Готовые диплинки и рулсеты для Happ, INCY и Mihomo"]],
            [["shy", "Раздельные RU / BY / AZ и тумблер Запретить DIRECT"], ["mid", "Склеенный direct РФ+РБ, торренты жёстко в DIRECT"]],
            [["shy", "2-хоп VPN → VPS, IP-чекеры исключены из RU"], ["no", "Без 2-хоп цепочки; ipify и 2ip зашиты в category-ru"]],
            [["shy", "Живой 3-ярусный тест TLS + WS 101 и XHTTP каждые 20 с"], ["mid", "Отдельный профиль WHITELIST без живого пробинга"]],
            [["shy", "1-хоп Звонки Авто + игры в Real-IP выше QUIC REJECT"], ["mid", "Есть списки игр, но без пула звонков и Real-IP слоёв"]],
            [["shy", "QR и офлайн-архивы для RabbitHole, Clash Mi, OpenWrt"], ["ok", "Диплинки routing.help для Happ/INCY и шаблон Mihomo"]],
            [["shy", "pfctl Kill Switch, SecretsVault AES-256 и 3-ярусный DoH"], ["no", "Только правила; в Mihomo DNS через Яндекс 77.88.8.8"]]
          ]
        },
        zap: {
          name: "zapret / ByeDPI / bypass-rkn-blocks",
          shortAltText: "Если нужно локально обходить DPI на ПК или роутере без шифрованного туннеля и без скрытия домашнего IP-адреса.",
          shortShyText: "Если нужен полноценный шифрованный туннель, доступ к сервисам с геоблоком и постоянный IP личного сервера.",
          whenAlt: [
            "Нужен локальный разрез пакетов DPI без смены IP",
            "Не требуются зарубежные сервисы, банки и ИИ-платформы",
            "Удобно поддерживать правила под обновления ТСПУ вручную"
          ],
          whenShy: [
            "Нужен шифрованный туннель со скрытием IP домашнего провайдера",
            "Требуется стабильный доступ к ИИ, рабочим и геоблокированным сайтам",
            "Нужна автоматическая замена каналов и клиенты для iOS / Android"
          ],
          rows: [
            [["shy", "Полный VPN/VPS-контроллер + раздельная маршрутизация"], ["ok", "Локальная фрагментация DPI без туннеля"]],
            [["shy", "Шифрованный туннель для мира, прямой канал для дома"], ["mid", "Весь трафик идет напрямую без туннеля"]],
            [["shy", "Внешние сайты видят чистый статичный IP VPS"], ["no", "Домашний IP провайдера виден любому серверу"]],
            [["shy", "3-ярусный резерв + БС-пул XHTTP / WS"], ["mid", "Чувствителен к смене правил DPI провайдера"]],
            [["shy", "1-хоп звонки и разделение игровых портов"], ["ok", "Прямой пинг без туннеля на доступных узлах"]],
            [["shy", "iOS, Android, ТВ, OpenWrt, Keenetic и Mac"], ["mid", "В основном ПК и скрипты на роутерах"]],
            [["shy", "Защита от утечек pfctl и шифрование ключей"], ["no", "Туннельного шифрования и Kill Switch нет"]]
          ]
        },
        vpn: {
          name: "Обычный коммерческий VPN",
          shortAltText: "Если нужно изредка зайти на заблокированный сайт с общего узла без тонкой настройки под банки, игры и звонки.",
          shortShyText: "Если общие IP вызывают капчи и блокировки аккаунтов, а местные сервисы и игры ломаются под общим туннелем.",
          whenAlt: [
            "Не нужно делить трафик по странам, звонкам и играм",
            "Аккаунты не блокируются из-за сотен соседей на одном IP",
            "Подходит закрытое клиентское приложение"
          ],
          whenShy: [
            "Нужен чистый личный IP без капч и фрода в банках и ИИ",
            "Важно оставлять RU/BY/AZ сервисы и игры на прямом или быстром пути",
            "Нужны открытые ядра mihomo / sing-box и свои роутеры"
          ],
          rows: [
            [["shy", "Управление своими подписками и личным VPS"], ["ok", "Готовый сервис без настройки узлов"]],
            [["shy", "Отдельные маршруты по странам, звонкам, играм, P2P"], ["no", "Весь трафик уходит в общий узел"]],
            [["shy", "Индивидуальный IP личного VPS + Запретить DIRECT"], ["no", "Массовые общие IP, частые капчи и баны"]],
            [["shy", "Пул БС-узлов из подписок (WS 101 + XHTTP) каждые 20 с"], ["no", "Без выделенного резервного пула БС"]],
            [["shy", "Отдельный пул звонков и Real-IP для игр"], ["no", "Местные сервисы и игры тормозят в общем VPN"]],
            [["shy", "Единые профили для Mac, iOS, Android, ТВ и OpenWrt"], ["mid", "Привязано к лимиту устройств проприетарного клиента"]],
            [["shy", "Локальные конфиги, pfctl и Touch ID без облачной привязки"], ["mid", "Зависит от закрытого клиента сервиса"]]
          ]
        },
        free: {
          name: "Бесплатные конфиги",
          shortAltText: "Только для разовой проверки без требований к приватности, стабильности в звонках и безопасности данных.",
          shortShyText: "Для повседневной работы без обрывов, с собственными проверенными узлами, шифрованием ключей и Kill Switch.",
          whenAlt: [
            "Задача разовая и без авторизации в личных аккаунтах",
            "Готовы перебирать падающие списки вручную каждый день",
            "Не критичны потери пакетов и риск утечек DNS"
          ],
          whenShy: [
            "Важна приватность без чужих публичных релеев",
            "Нужна стабильная связь в рабочих звонках, банках и играх",
            "Нужен полный аудит правил и защита pf Kill Switch"
          ],
          rows: [
            [["shy", "Контролируемая инфраструктура на своих ключах и VPS"], ["mid", "Публичные релеи неизвестного происхождения"]],
            [["shy", "Детерминированные правила RU / BY / AZ и категорий"], ["no", "Плоский список без изоляции направлений"]],
            [["shy", "Личный статичный IP VPS и запрет утечек"], ["no", "Забаненные IP и риск перехвата трафика"]],
            [["shy", "Стабильный 3-ярусный фоллбек под нагрузкой"], ["no", "Узлы перегружаются и отваливаются днем"]],
            [["shy", "Без потерь пакетов в Telegram, Zoom и играх"], ["no", "Высокий джиттер и разрывы голосовых каналов"]],
            [["shy", "Автообновляемые профили по QR и оффлайн-пакеты"], ["no", "Ручное добавление обрывков в клиент"]],
            [["shy", "SecretsVault AES-256-GCM и строгий pfctl Kill Switch"], ["no", "Нет гарантий безопасности и контроля утечек"]]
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
          shortAltText: "Best if you want a quick 1-hop personal VPS (AmneziaWG / XRay) without transit chaining, 3-tier БС probing, or multi-layer rules.",
          shortShyText: "When you need a 2-hop VPN → VPS chain with a static VPS IP, live БС probing, and synced profiles across Mac, phones, and routers.",
          whenAlt: [
            "You only need a simple 1-hop AmneziaWG / XRay installer for one VPS",
            "You do not need VPN → VPS masking for banking or AI accounts",
            "Basic IP/domain routing without VoIP or gaming layers suffices"
          ],
          whenShy: [
            "You want a static VPS IP behind a transit VPN + Forbid DIRECT",
            "You rely on live TLS + WS 101 / XHTTP probing and 1-hop Calls Auto",
            "You export configs to RabbitHole, Clash Mi, sing-box, and OpenWrt"
          ],
          rows: [
            [["shy", "Dual VPN + VPS, VPS Only, or VPN Only per profile"], ["ok", "Fast 1-click setup for one self-hosted VPS (AmneziaWG / XRay)"]],
            [["shy", "Concurrent RU / BY / AZ with Forbid DIRECT locks"], ["mid", "Manual custom domain and IP exception lists"]],
            [["shy", "Static VPS IP hidden behind encrypted transit VPN"], ["mid", "Single server IP directly exposed to ISP hop"]],
            [["shy", "Live TLS + WS 101 probes, VLESS XHTTP & БС → VPS chain"], ["no", "No 3-tier БС failover pool"]],
            [["shy", "1-hop Calls Auto + Real-IP DNS for gaming"], ["no", "No separate VoIP or Real-IP gaming layers"]],
            [["shy", "QR and bundles for RabbitHole, Clash Mi, OpenWrt"], ["mid", "Uses its own client app without Clash/Mihomo profiles"]],
            [["shy", "pfctl Kill Switch, SecretsVault, and Touch ID"], ["mid", "Basic Kill Switch without encrypted credential vault"]]
          ]
        },
        amp: {
          name: "Amnezia Premium",
          shortAltText: "Useful if you prefer a paid turnkey subscription in one app without your own VPS, 2-hop anti-fraud chain, or multi-country routing.",
          shortShyText: "When you want a free controller (PolyForm Strict) combining 2+ independent providers and your VPS IP, БС auto-failover, and OpenWrt/mobile exports.",
          whenAlt: [
            "One bundled commercial subscription inside the Amnezia app is enough",
            "You do not need a personal VPS or provider-independent failover",
            "Shared commercial exit IPs do not trigger banking or AI lockouts"
          ],
          whenShy: [
            "Free source-available stack pairing 2+ subscriptions with a static personal VPS IP",
            "Concurrent RU / BY / AZ with Forbid DIRECT, Calls Auto & Real-IP games",
            "QR and offline packs for RabbitHole, Clash Mi, OpenWrt + pfctl Kill Switch"
          ],
          rows: [
            [["shy", "Free (personal use): mix any subscriptions and your own VPS"], ["mid", "Paid commercial subscription tied to Amnezia servers"]],
            [["shy", "Concurrent RU / BY / AZ with Forbid DIRECT locks"], ["mid", "Basic site split without multi-country fail-closed locks"]],
            [["shy", "Dedicated VPS static IP behind transit VPN"], ["no", "Shared subscription IPs trigger anti-fraud checks"]],
            [["shy", "Isolates БС relays across 2+ subs (WS 101 + XHTTP)"], ["mid", "Locked to Amnezia's own obfuscation and node pool"]],
            [["shy", "1-hop Calls Auto + gaming in Real-IP DNS"], ["no", "No isolated VoIP or Real-IP gaming rules above QUIC"]],
            [["shy", "QR & offline bundles for Mihomo, sing-box, OpenWrt"], ["no", "Locked inside Amnezia app without Mihomo/OpenWrt exports"]],
            [["shy", "Isolated pfctl Kill Switch and SecretsVault"], ["mid", "Built-in app Kill Switch without open vault architecture"]]
          ]
        },
        happ: {
          name: "Happ / Hiddify / Karing",
          shortAltText: "Good if you use a single commercial subscription and accept the routing rules bundled by that provider.",
          shortShyText: "When you want full control over RU/BY/AZ directions, 2-hop VPS chaining, and a macOS pf Kill Switch.",
          whenAlt: [
            "One client rendering a provider link meets your needs",
            "You do not need a personal VPS or 2-hop anti-fraud lock",
            "Shared exit IP rotation does not break your accounts"
          ],
          whenShy: [
            "You combine multiple subscriptions with a personal VPS",
            "You need Real-IP gaming, crisp calls, and static IP locking",
            "You want an isolated macOS pfctl Kill Switch"
          ],
          rows: [
            [["shy", "Full orchestrator for Mac, VPS, phones, TV, and routers"], ["ok", "Client wrapper rendering external provider links"]],
            [["shy", "Custom profiles with concurrent RU / BY / AZ"], ["mid", "Bounded by whatever rules your provider ships"]],
            [["shy", "Dedicated static VPS IP with IP-lock guard"], ["no", "Shared subscription IPs change across servers"]],
            [["shy", "Active TLS + WS 101 / XHTTP liveness checks"], ["mid", "Depends solely on upstream subscription nodes"]],
            [["shy", "1-hop Calls Auto + gaming above QUIC REJECT"], ["no", "No dedicated VoIP or Real-IP gaming isolation"]],
            [["shy", "Generates synced subscriptions and offline packs"], ["ok", "Runs directly as the end-device client"]],
            [["shy", "Isolated pfctl anchor and SecretsVault AES-256"], ["no", "No system pf Kill Switch or VPS lifecycle manager"]]
          ]
        },
        rcv: {
          name: "RoscomVPN Routing",
          shortAltText: "Useful when you only want ready-made Happ or INCY deeplink rulesets without a personal VPS, 2-hop chain, or split country locks.",
          shortShyText: "When you want 2-hop VPN → VPS with a static exit IP, isolated RU/BY/AZ with Forbid DIRECT, clean IP checks, 1-hop calls, and pf Kill Switch.",
          whenAlt: [
            "You just want a quick deeplink ruleset for Happ or INCY",
            "Merged RU+BY direct lists and direct torrents are acceptable",
            "You do not need a 2-hop VPN → VPS chain or macOS Kill Switch"
          ],
          whenShy: [
            "You need independent RU / BY / AZ directions with Forbid DIRECT",
            "IP checkers (ipify, 2ip) must follow your real tunnel instead of DIRECT",
            "You want 1-hop Calls Auto, Real-IP gaming, SecretsVault, and pf Kill Switch"
          ],
          rows: [
            [["shy", "Controller for Mac, VPS, iOS, Android, TV, and routers"], ["ok", "Ready-made deeplinks and rulesets for Happ, INCY, and Mihomo"]],
            [["shy", "Isolated RU / BY / AZ with Forbid DIRECT locks"], ["mid", "Merges RU+BY direct lists; sends torrents straight to DIRECT"]],
            [["shy", "2-hop VPN → VPS; IP checkers excluded from RU rules"], ["no", "No 2-hop VPS chain; embeds ipify and 2ip inside category-ru"]],
            [["shy", "Live 3-tier TLS + WS 101 & XHTTP probing every 20s"], ["mid", "Separate static WHITELIST profile without live backend probing"]],
            [["shy", "1-hop Calls Auto + Real-IP gaming above QUIC REJECT"], ["mid", "Ships game domain lists without VoIP or Real-IP port layers"]],
            [["shy", "QR profiles & archives for RabbitHole, Clash Mi, OpenWrt"], ["ok", "One-tap routing.help deeplinks for Happ/INCY and Mihomo YAML"]],
            [["shy", "pfctl Kill Switch, SecretsVault AES-256, and 3-tier DoH"], ["no", "Rulesets only; Mihomo template resolves via Yandex DNS 77.88.8.8"]]
          ]
        },
        zap: {
          name: "zapret / ByeDPI / bypass-rkn-blocks",
          shortAltText: "Helpful when local packet/SNI desync without an encrypted tunnel or IP masking covers what you visit.",
          shortShyText: "When you need an encrypted tunnel, access to geo-restricted AI/SaaS, and a clean static exit IP.",
          whenAlt: [
            "Local DPI packet desync without hiding your IP is enough",
            "You do not use geo-restricted AI tools or foreign SaaS",
            "Maintaining router/desktop scripts manually is fine"
          ],
          whenShy: [
            "You need an encrypted tunnel masking your home ISP IP",
            "You need reliable access to AI platforms and blocked services",
            "You want synced iOS, Android, TV, and router profiles"
          ],
          rows: [
            [["shy", "Full VPN/VPS routing controller across devices"], ["ok", "Local packet desync without an encrypted tunnel"]],
            [["shy", "Encrypted tunnel globally, clean direct local paths"], ["mid", "All traffic travels direct through ISP"]],
            [["shy", "External sites see your static VPS IP"], ["no", "Home ISP IP stays visible to every server"]],
            [["shy", "3-tier failover + live XHTTP / WS pools"], ["mid", "Breaks when ISP changes DPI signatures"]],
            [["shy", "1-hop call pool and separated game ports"], ["ok", "Direct ping on unblocked regional hosts"]],
            [["shy", "iOS, Android, TV, OpenWrt, Keenetic, and Mac"], ["mid", "Mostly desktop binaries or router scripts"]],
            [["shy", "pfctl leak lock and encrypted key storage"], ["no", "No tunnel encryption or Kill Switch"]]
          ]
        },
        vpn: {
          name: "Generic Commercial VPN",
          shortAltText: "Workable for occasional browsing when shared datacenter IPs do not trigger CAPTCHAs or break local banking.",
          shortShyText: "When shared VPN exits lock accounts and degrade ping for regional apps, calls, and games.",
          whenAlt: [
            "No split-tunneling needed for local banking, calls, or games",
            "Websites you use tolerate crowded shared VPN IPs",
            "A closed proprietary desktop/mobile app is fine"
          ],
          whenShy: [
            "Work, banks, and AI tools require a clean static personal IP",
            "Regional services and games must stay fast and reliable",
            "You want transparent mihomo / sing-box configs across devices"
          ],
          rows: [
            [["shy", "Manages your own subscriptions and personal VPS"], ["ok", "Turnkey commercial service without server setup"]],
            [["shy", "Per-country, calls, gaming, and P2P routing layers"], ["no", "Sends all traffic through one datacenter exit"]],
            [["shy", "Dedicated VPS IP + Forbid DIRECT fail-closed lock"], ["no", "Crowded shared IPs trigger CAPTCHAs and bans"]],
            [["shy", "Isolates & probes subscription БС relays every 20s"], ["no", "No dedicated БС failover pool"]],
            [["shy", "1-hop voice/video calls and Real-IP gaming"], ["no", "Breaks local banking and increases game latency"]],
            [["shy", "Unified profiles for Mac, iOS, Android, TV, OpenWrt"], ["mid", "Limited to vendor's proprietary client slots"]],
            [["shy", "Local configs, pfctl, and Touch ID security"], ["mid", "Controlled by closed vendor app"]]
          ]
        },
        free: {
          name: "Free Config Lists",
          shortAltText: "Only for disposable checks without privacy, stable call quality, or account safety requirements.",
          shortShyText: "For dependable daily work on vetted nodes, encrypted secrets, and verified leak protection.",
          whenAlt: [
            "Testing throwaway connections with no personal accounts",
            "Replacing broken nodes manually every day is acceptable",
            "DNS leaks and packet loss do not matter"
          ],
          whenShy: [
            "Privacy matters and public untrusted relays are unacceptable",
            "Voice calls, banking, and gaming must stay steady",
            "You require audited rules and a system pf Kill Switch"
          ],
          rows: [
            [["shy", "Controlled infrastructure using your keys and VPS"], ["mid", "Unvetted public relays from open repositories"]],
            [["shy", "Deterministic RU / BY / AZ and app categories"], ["no", "Flat proxy list with no traffic isolation"]],
            [["shy", "Clean dedicated VPS IP without blacklisting"], ["no", "Abused IPs and interception risks"]],
            [["shy", "3-tier failover tested under failure"], ["no", "Overloaded hosts dropping during peak hours"]],
            [["shy", "Zero call degradation and steady game ping"], ["no", "Heavy jitter and voice dropouts"]],
            [["shy", "Auto-updating QR links and offline archives"], ["no", "Manual copy-paste of short-lived strings"]],
            [["shy", "SecretsVault AES-256-GCM and pfctl Kill Switch"], ["no", "Zero privacy or leak guarantees"]]
          ]
        }
      }
    }
  };

  var I18N = {
    ru: {
      pageTitle: "shytokryto — раздельное туннелирование, резерв под БС и свой VPN для macOS",
      pageDesc: "Каскадный VPN и раздельное туннелирование для macOS, личного VPS, iOS, Android и роутеров на mihomo и sing-box: без переключений для банков и карт, статичный IP для ChatGPT и Claude, резерв БС-узлов для белых списков, 1-хоп звонки и Real-IP для игр.",
      ogTitle: "shytokryto — каскадный VPN, раздельное туннелирование и свой VPS",
      ogDesc: "Раздельное туннелирование для macOS, VPS, iOS, Android и роутеров: резерв для белых списков (БС), статичный IP для ChatGPT и Claude, 1-хоп звонки, Real-IP игры и Self-SNI.",
      twTitle: "shytokryto — каскадный VPN, раздельное туннелирование и свой VPS",
      twDesc: "Без ручного переключения VPN: местные банки и карты напрямую, статичный IP VPS для ИИ, резервный пул БС для белых списков, Kill Switch на pf и профили QR для iOS/Android.",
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
      altSlide3: "Браузеры shytokryto: политики приватности, WebRTC-защита и расширения для Chrome, Firefox и Safari",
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
      heroSubtitle: "Хватит выключать VPN ради карт, банков, ChatGPT и Claude: местные сайты, резерв для белых списков (БС), звонки и игры разделяются сами, а ИИ видят один статичный IP. Для macOS, VPS, iOS, Android и роутеров.",
      ctaHeroInstall: "Установить",
      ctaDownload: "Скачать для macOS",
      spec1: "Бесплатно · PolyForm Strict",
      spec2: "macOS 15+ · mihomo & sing-box",
      spec3: "Без аккаунтов и телеметрии",
      bentoHeading: "Настройка маршрутов, звонков и устройств в одном окне",
      uiChainRoute: "VPN Авто → VPS",
      uiFastEu: "Быстрый EU",
      uiBsWs: "БС XHTTP / WS",
      uiCallsAuto: "Звонки Авто",
      uiAboveQuic: "Выше QUIC REJECT · 24 ms",
      uiFastDeNl: "Быстрый EU (DE > NL)",
      uiResBsXhttp: "Резерв EU → БС XHTTP",
      uiVpsIpLock: "Защита IP VPS",
      uiBrowsersHead: "Браузеры · Политики",
      uiUblockTest: "uBlock Origin · Тест утечек",
      uiDiagHead: "Диагностика · LuLu",
      b1Title: "Двойной · VPN + VPS",
      b1Text: "Провайдер видит канал до транзитного VPN, а сайты и банки — только постоянный IP вашего VPS.",
      b2Title: "Три режима на профиль",
      b2Text: "Работает со своим сервером или только на коммерческих подписках без аренды VPS.",
      segDual: "Двойной",
      segVps: "Только VPS",
      segVpn: "Только VPN",
      b3Title: "Резерв для белых списков (БС)",
      b3Text: "Выделяет БС-узлы из подписок в 3-й пул: L7-проверка WS 101, VLESS XHTTP и каскад БС → VPS.",
      uiForbidDirect: "Запретить DIRECT",
      b4Title: "Направления RU, BY и AZ",
      b4Text: "Включаются одновременно с очищенными базами ru-blocked-ip и блокировкой DIRECT.",
      b5Title: "Голосовые звонки и WebRTC",
      b5Text: "Отдельный 1-хоп пул для мессенджеров и рабочих созвонов с защитой эфемерных UDP-портов.",
      b6Title: "Игровой трафик в Real-IP",
      b6Text: "Игровые домены и боевые порты идут мимо Fake-IP выше STUN и блокировки QUIC.",
      b7Title: "Kill Switch и SecretsVault",
      b7Text: "Блокировка сети при обрыве, ключи в AES-256-GCM под Touch ID, без телеметрии и облака.",
      b8Title: "Телефоны, ТВ и роутеры",
      b8Text: "Подписки QR и архивы .zip/.yaml/.json для iOS, Android, ТВ, OpenWrt и Keenetic.",
      b9Title: "Правила и 3-ярусный DoH",
      b9Text: "Правки применяются одним сохранением. Control D → RethinkDNS → БС закрывают утечки DNS.",
      hlHeading: "Автоматизация, браузеры и диагностика",
      hl1Title: "CLI, локальный MCP и ИИ-агенты",
      hl1Text: "34 команды CLI с --json, локальный stdio MCP-сервер (31 инструмент без секретов и нагрузки в простое) и AGENTS.md / CLAUDE.md для автонастройки рантаймов.",
      hl2Title: "Переключение при сбое узла",
      hl2Text: "Страж проверяет каналы каждые 20 секунд и переводит транзит на резерв или БС, не меняя выходной IP там, где включена блокировка.",
      hl3Title: "Политики и расширения браузеров",
      hl3Text: "В один клик закрывает сторонний DoH, геолокацию и WebRTC в Chrome, Brave, Arc и Firefox, ставит Spoof Timezone, WebRTC Leak Prevent и uBlock, плюс запускает тест утечек.",
      hl4Title: "Диагностика и LuLu Firewall",
      hl4Text: "Живая проверка служб, якоря Kill Switch, подписок, SSH до VPS и статуса LuLu Firewall в одном окне или через diag --json с быстрыми исправлениями.",
      devHeading: "Общие правила для Mac, iOS, Android и роутеров",
      devDesc: "Профили нескольких Mac на одном VPS не перезаписывают друг друга, а для клиентов сразу готовятся QR-ссылки и оффлайн-архивы.",
      devPill1: "Нативный SwiftUI",
      devPill2: "SecretsVault AES-256-GCM",
      devPill3: "Изоляция Multi-Mac",
      devPill4: "Без телеметрии",
      compareTitle: "Сравнение с другими инструментами",
      compareDisclaimer: "Сопоставление по архитектуре, работе при БС и разделению трафика",
      cmpShowFull: "Показать подробное сравнение",
      cmpHideFull: "Скрыть подробное сравнение",
      tabCmpAmn: "Amnezia (свой VPS)",
      tabCmpAmp: "Amnezia Premium",
      tabCmpVpn: "Обычный VPN",
      tabCmpFree: "Бесплатные конфиги",
      installDesc: "Установка в одну команду, готовый .dmg, Homebrew Cask, сборка из исходников (<code>bash</code> / <code>mise</code>) или настройка через ИИ и MCP.",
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
      brewNote: "Universal macOS 15+ (<code>arm64</code> + <code>x86_64</code>): однострочный <code>install.sh</code> проверяет рабочий <code>Python 3.9+</code> (Homebrew или <code>xcode-select</code>), сверяет SHA-256, снимает карантин, ставит CLI и <code>mihomo</code> без Homebrew/<code>mise</code>/Xcode. Для ручного <code>.dmg</code> или Cask: <code>xattr -cr /Applications/shytokryto.app</code>",
      sourceNote: "Достаточно <code>xcode-select --install</code> и рабочего Python <code>3.9+</code> (полный Xcode, <code>mise</code> и Homebrew не обязательны — ядра скачаются по SHA-256)",
      aiPromptCode: "Прочитай Раздел 0 в https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md: установи shytokryto (через install.sh, Homebrew Cask, scripts/install.sh или mise), проверь активный сторонний VPN, спроси режим (VPN + VPS / VPS / Только VPN), направления (RU/BY/AZ) и параметры VPS (без паролей и ссылок подписок в чат), подключи shytokryto mcp в текущий клиент, спроси нужно ли добавить остальные найденные клиенты и проверь через shytokryto diag --json. Если позже попрошу удалить — выполни чек-лист удаления оттуда же.",
      aiNote: "Локальный stdio MCP (31 безопасный инструмент без секретов) запускается самим клиентом по требованию с нулевой нагрузкой в простое; подключите его в Настройках для Claude, Grok Build, Antigravity, Codex и Qwen Code.",
      vpsSummary: "Опционально: развёртывание личного VPS (Ubuntu 22.04+ / Debian 12+)",
      faqTitle: "Частые вопросы",
      faq1Q: "Нужен ли свой VPS-сервер для работы shytokryto?",
      faq1A: "Нет. В режиме «Только VPN» приложение работает на одной или нескольких подписках без аренды сервера, а все ключи и домены VPS вырезаются из конфигов.",
      faq2Q: "Как работает резерв для белых списков (БС) и переключение каналов?",
      faq2A: "Жёсткие L3 IP-белые списки (ACL) нельзя обойти протоколом до зарубежного VPS напрямую — нужны БС-релеи внутри разрешённых сетей или CDN в вашей подписке. shytokryto выделяет такие узлы (WS / VLESS XHTTP) в 3-й резервный пул «VPN (БС) Авто», проверяет WS-бэкенды пробой TLS + WebSocket 101 и строит каскад БС → VPS (проверка каждые 20 секунд).",
      faq3Q: "Чем shytokryto отличается от Amnezia (свой VPS и Premium), Happ, RoscomVPN Routing и zapret?",
      faq3A: "zapret и ByeDPI работают без туннеля и не скрывают IP провайдера; Amnezia (свой VPS) даёт 1-хоп к одному серверу через AmneziaWG/XRay; Amnezia Premium и Happ привязывают к общим серверам или правилам одной подписки; RoscomVPN Routing склеивает РФ+РБ без 2-хоп VPS. shytokryto объединяет 2-хоп связку VPN → VPS, защиту IP VPS, 3-ярусный БС, слои звонков и игр, pf Kill Switch и выгрузку на клиенты.",
      faq4Q: "Какие телефоны, ТВ и роутеры поддерживаются?",
      faq4A: "Вкладка «Установки» собирает QR-ссылки и оффлайн-архивы .zip/.yaml/.json для iOS (iPhone и iPad: RabbitHole, Clash Mi mips, sing-box SFI), Android и Android TV (Clash Mi, sing-box SFA gvisor), Apple TV, OpenWrt (HomeProxy, PassWall2, podkop, nikki, OpenClash) и Keenetic.",
      faq5Q: "Как разделяются звонки и онлайн-игры?",
      faq5A: "Голос и видео в Telegram, WhatsApp, FaceTime, Zoom, Google Meet, Slack/Chime, Figma и Miro идут через 1-хоп пул «Звонки Авто» с защитой эфемерного WebRTC. Игровые домены и боевые порты (MLBB, Steam и др.) работают в Real-IP DNS мимо Fake-IP выше QUIC REJECT.",
      faq6Q: "Собирается ли телеметрия и как хранятся ключи с одним VPS?",
      faq6A: "Телеметрии, аналитики и облачных аккаунтов нет: всё работает локально на Mac (SecretsVault AES-256-GCM под Touch ID), Kill Switch pfctl режет утечки, ядра пишут только ошибки (log-level: error, Fake-IP в RAM без записи на диск и 1-клик очистка логов в Настройках), личный VPS работает в режиме No-Logs, а несколько Mac изолируют профили по instance.id.",
      faq7Q: "Куда ставится приложение и как подключить CLI, MCP и ИИ-агента?",
      faq7A: "Однострочный install.sh, Universal DMG (arm64 + x86_64), Homebrew Cask и сборка из исходников ставят /Applications/shytokryto.app и POSIX-обёртку ~/.local/bin/shytokryto (34 команды с --json, живой Python 3.9+). Для Claude, Grok Build, Antigravity, Codex и Qwen Code есть встроенный локальный stdio MCP-сервер (shytokryto mcp, 31 безопасный инструмент без доступа к секретам и нагрузки в простое — вкл. поиск доменов и чтение Справки), подключение в 1 клик в Настройках, а также AGENTS.md и CLAUDE.md.",
      faq8Q: "Сколько стоит shytokryto?",
      faq8A: "Само приложение, CLI, скрипты для VPS и генератор профилей бесплатны для личного (некоммерческого) использования под лицензией PolyForm Strict 1.0.0 — код открыт для аудита, без триалов и аккаунтов (модификация, ребрендинг, распространение и коммерческое использование запрещены без лицензии автора). Вы оплачиваете только свой VPN или VPS напрямую у выбранного провайдера.",
      faq9Q: "Почему каскадный VPN защищает ChatGPT и Claude, чем Self-SNI лучше чужих доменов и как изолируются торренты?",
      faq9A: "В режиме «Двойной · VPN + VPS» каскад «транзит → свой VPS» скрывает факт VPN от оператора, а ChatGPT, Claude и банки всегда видят один и тот же выделенный IP VPS с защитой strictVpsIpLock. Свой поддомен с Caddy (Self-SNI на VLESS Reality + XHTTP) заменяет заблокированные чужие SNI вроде Microsoft, а P2P/торренты выделяются в отдельный пул «VPN Торренты», не подставляя под бан обычные узлы.",
      docsTitle: "Подробные руководства",
      docsDesc: "Встроены прямо в приложение и открыты в репозитории GitHub.",
      docsList: [
        ["Как пользоваться: профили и маршруты", "Быстрый старт, переключение профилей и настройка направлений."],
        ["Архитектура, ядра mihomo/sing-box и DNS", "Устройство туннеля, Fake-IP, Real-IP и трехъярусный DoH."],
        ["Сценарии работы: Двойной, VPS, Только VPN", "Выбор схемы под ваши подписки и наличие личного сервера."],
        ["Телефоны и планшеты (RabbitHole, Clash Mi, sing-box)", "Импорт по QR, оффлайн-архивы и настройки клиентов iOS/Android."],
        ["Роутеры OpenWrt / Keenetic, ТВ и другие ПК", "Настройка HomeProxy, PassWall2, podkop, nikki и Apple TV."],
        ["Защита от утечек, Kill Switch и LuLu", "Якорь pfctl, пауза для Captive Wi-Fi и шифрование SecretsVault."],
        ["Браузеры, политики и режим разработки", "Политики DoH/WebRTC, Spoof Timezone, WebRTC Leak Prevent, uBlock и тест утечек."],
        ["Обслуживание VPS, Self-SNI и частые решения", "Обновление узлов, XHTTP fallback, Multi-Mac и диагностика."],
        ["Тесты на утечки IP, DNS и WebRTC", "Проверка выходного IP, изоляции DNS и отсутствия утечек WebRTC."],
        ["Словарь терминов", "Краткие пояснения протоколов, режимов, БС и терминов маршрутизации."],
        ["Сравнение подходов и решений", "Архитектурные компромиссы против других клиентов и DPI-утилит."],
        ["Выбор VPN-провайдера и проверка совместимости", "На что смотреть при выборе транзитных подписок под БС и звонки."],
        ["CLI, локальный MCP и ИИ-ассистенты", "Полный справочник по всем 34 командам CLI, 31 инструменту MCP и топ-6 клиентам."]
      ],
      ctaBottomTitle: "Установить " + CTA_INLINE_ICON_HTML + " на\u00A0macOS",
      footerTagline: "Раздельное туннелирование и маршрутизация для macOS, VPS и мобильных.",
      ftColProd: "Продукт",
      ftColComp: "Сравнение",
      ftColRes: "Ресурсы",
      ftColProj: "Проект",
      ftCmpAmn: "vs Amnezia (свой VPS)",
      ftCmpAmp: "vs Amnezia Premium",
      cmpVpnName: "Обычный VPN",
      ftAllComp: "Бесплатные конфиги",
      ftLicense: "PolyForm Strict 1.0.0",
      footerReleases: "Релизы",
      footerContributing: "Правила"
    },
    en: {
      pageTitle: "shytokryto — split-tunneling controller for macOS, VPS & mobile",
      pageDesc: "Cascade VPN and split-tunneling controller for macOS, personal VPS, iOS, Android, and routers powered by mihomo and sing-box: stop toggling for local banks and maps, keep one static IP for ChatGPT & Claude, bypass БС whitelists, 1-hop calls, and Real-IP gaming.",
      ogTitle: "shytokryto — cascade VPN, split tunneling & whitelist bypass",
      ogDesc: "Split tunneling for macOS, VPS, iOS, Android & routers: БС whitelist bypass, static VPS IP for ChatGPT & Claude, 1-hop VoIP, Real-IP gaming & Self-SNI.",
      twTitle: "shytokryto — cascade VPN, split tunneling & personal VPS",
      twDesc: "Stop toggling your VPN for local banks or AI chats: whitelists, calls & Real-IP games split automatically while pf Kill Switch protects Mac, iOS & Android.",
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
      altSlide3: "shytokryto Browsers: privacy policies, WebRTC protection, and extensions for Chrome, Firefox, and Safari",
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
      heroSubtitle: "Stop toggling your VPN for local banks, maps, ChatGPT, or Claude: БС whitelist reserves, 1-hop calls, push, and Real-IP games split automatically while remote services see one static IP. Built for macOS, VPS, iOS, Android, and routers.",
      ctaHeroInstall: "Install",
      ctaDownload: "Download for Mac",
      spec1: "Free · PolyForm Strict",
      spec2: "macOS 15+ · mihomo & sing-box",
      spec3: "No accounts or telemetry",
      bentoHeading: "Routes, voice calls, and client devices in one place",
      uiChainRoute: "VPN Auto → VPS",
      uiFastEu: "Fast EU",
      uiBsWs: "БС XHTTP / WS",
      uiCallsAuto: "Calls Auto",
      uiAboveQuic: "Above QUIC REJECT · 24 ms",
      uiFastDeNl: "Fast EU (DE > NL)",
      uiResBsXhttp: "Reserve EU → БС XHTTP",
      uiVpsIpLock: "VPS IP Lock",
      uiBrowsersHead: "Browsers · Policies",
      uiUblockTest: "uBlock Origin · Leak test",
      uiDiagHead: "Diagnostics · LuLu",
      b1Title: "Dual · VPN + VPS",
      b1Text: "Your ISP sees only encrypted transit traffic while banks and SaaS see solely your static VPS IP.",
      b2Title: "Three Modes Per Profile",
      b2Text: "Runs either with your personal VPS or purely on commercial subscriptions with zero server.",
      segDual: "Dual",
      segVps: "VPS Only",
      segVpn: "VPN Only",
      b3Title: "Whitelist (БС) Failover",
      b3Text: "Isolates subscription БС relays into Tier-3 reserve with live TLS + WebSocket 101 probing, VLESS XHTTP, and БС → VPS chaining.",
      uiForbidDirect: "Forbid DIRECT",
      b4Title: "RU, BY & AZ Directions",
      b4Text: "Concurrent country directions with sanitized ru-blocked-ip sets and DIRECT lockouts.",
      b5Title: "Voice Calls & WebRTC",
      b5Text: "Dedicated 1-hop pool for Telegram, Zoom, Meet, and Slack protecting ephemeral UDP.",
      b6Title: "Real-IP Gaming",
      b6Text: "Battle UDP/TCP ports sit above STUN and QUIC REJECT outside Fake-IP for steady ping.",
      b7Title: "Kill Switch & Vault",
      b7Text: "Instant lockdown on drop, local AES-256-GCM keys behind Touch ID, zero telemetry or cloud.",
      b8Title: "Mobile, TV & Routers",
      b8Text: "QR links and offline .zip/.yaml/.json bundles for iOS, Android, TV, OpenWrt, and Keenetic.",
      b9Title: "Staged Rules & 3-Tier DoH",
      b9Text: "Batch-apply rule toggles cleanly; Control D → RethinkDNS → БС block DNS leaks.",
      hlHeading: "Automation, browsers, and diagnostics",
      hl1Title: "CLI, local MCP & AI agents",
      hl1Text: "34 JSON-ready CLI commands, an on-demand local stdio MCP server (31 safe tools, zero secret access, zero idle load), and AGENTS.md / CLAUDE.md runtime auto-setup.",
      hl2Title: "Automatic route failover",
      hl2Text: "A guard checks channels every 20 seconds and switches cleanly across EU, Reserve, and БС while locking exit IP shifts.",
      hl3Title: "Browser policies & extensions",
      hl3Text: "One-click privacy policies block custom DoH, geolocation, and WebRTC across Chrome, Brave, Arc, and Firefox, queue Spoof Timezone, WebRTC Leak Prevent, and uBlock, and run a local leak test.",
      hl4Title: "Diagnostics & LuLu Firewall",
      hl4Text: "Live checks for LaunchDaemons, pf Kill Switch, subscriptions, VPS SSH, and LuLu Firewall in one view or via diag --json with quick fixes.",
      devHeading: "Shared rules for Mac, iOS, Android, and routers",
      devDesc: "Multiple Macs sharing one VPS isolate profiles cleanly and export ready QR links and offline packages.",
      devPill1: "Native SwiftUI",
      devPill2: "SecretsVault AES-256-GCM",
      devPill3: "Multi-Mac Isolation",
      devPill4: "Zero telemetry",
      compareTitle: "How shytokryto compares",
      compareDisclaimer: "Side-by-side comparison by routing architecture, БС resilience, and IP protection",
      cmpShowFull: "Show full comparison",
      cmpHideFull: "Hide full comparison",
      tabCmpAmn: "Amnezia (Self-Hosted)",
      tabCmpAmp: "Amnezia Premium",
      tabCmpVpn: "Commercial VPN",
      tabCmpFree: "Free Configs",
      installDesc: "One-line <code>install.sh</code>, ready-to-use .dmg, Homebrew Cask, source build (<code>bash</code> / <code>mise</code>), or setup via AI &amp; MCP.",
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
      brewNote: "Universal macOS 15+ (<code>arm64</code> + <code>x86_64</code>): one-line <code>install.sh</code> verifies working <code>Python 3.9+</code> (Homebrew or <code>xcode-select</code>) &amp; SHA-256, clears quarantine, and installs the CLI &amp; <code>mihomo</code> without Homebrew/<code>mise</code>/Xcode. Manual <code>.dmg</code> or Cask may need <code>xattr -cr /Applications/shytokryto.app</code>",
      sourceNote: "<code>xcode-select --install</code> and working Python <code>3.9+</code> suffice (full Xcode, <code>mise</code>, and Homebrew are optional — cores download with SHA-256 verification)",
      aiPromptCode: "Read Section 0 in https://github.com/twelve-months/shytokryto/blob/main/AGENTS.md: install shytokryto (via install.sh, Homebrew Cask, scripts/install.sh, or mise), check for an active third-party VPN, ask for my mode (VPN + VPS / VPS / VPN Only), directions (RU/BY/AZ), and optional VPS details (never asking for passwords or subscription URLs in chat), connect shytokryto mcp to the current client, ask whether to add other detected clients, and verify with shytokryto diag --json. If I ask to uninstall later, follow the uninstall checklist from the same section.",
      aiNote: "Local stdio MCP (31 safe tools, zero secrets) launches on demand with zero idle overhead; connect it in 1 click under Settings for Claude, Grok Build, Antigravity, Codex, and Qwen Code.",
      vpsSummary: "Optional: personal VPS setup (Ubuntu 22.04+ / Debian 12+)",
      faqTitle: "Frequently asked questions",
      faq1Q: "Do I need a personal VPS server to use shytokryto?",
      faq1A: "No. VPN Only mode runs solely on one or multiple commercial VPN subscriptions and strips all VPS keys and domains from generated configs.",
      faq2Q: "How does whitelist (БС) failover and pool probing work?",
      faq2A: "Hard L3 IP-whitelists cannot be pierced directly by changing protocols to a foreign VPS — they require БС relay nodes inside allowed IP/CDN networks from your subscription. shytokryto isolates those subscription nodes (WS / VLESS XHTTP) into Tier-3 pool «VPN (БС) Авто», filters broken CDN backends with live TLS + WebSocket 101 probes, and chains БС → VPS (health checked every 20s).",
      faq3Q: "How is shytokryto different from Amnezia (Self-Hosted & Premium), Happ, RoscomVPN Routing, or zapret?",
      faq3A: "zapret and ByeDPI run without an encrypted tunnel and expose your ISP IP; Amnezia (Self-Hosted) focuses on 1-hop AmneziaWG/XRay setup for one VPS; Amnezia Premium and Happ tie you to shared server IPs or single-provider rules; RoscomVPN Routing merges RU and BY without a 2-hop VPS. shytokryto combines a 2-hop VPN → VPS chain, static VPS IP protection, 3-tier БС probing, isolated VoIP/gaming layers, pf Kill Switch, and universal client exports.",
      faq4Q: "Which phones, TVs, and routers are supported?",
      faq4A: "The Setup tab builds QR subscriptions and offline .zip/.yaml/.json archives for iOS (iPhone & iPad: RabbitHole, Clash Mi mips, sing-box SFI), Android and Android TV (Clash Mi, sing-box SFA gvisor), Apple TV, OpenWrt (HomeProxy, PassWall2, podkop, nikki, OpenClash), and Keenetic.",
      faq5Q: "How are voice calls and online games separated?",
      faq5A: "Voice and video calls on Telegram, WhatsApp, FaceTime, Zoom, Google Meet, Slack/Chime, Figma, and Miro route via the 1-hop Calls Auto pool with ephemeral WebRTC protection. Game domains and battle ports run on Real-IP DNS outside Fake-IP above QUIC REJECT.",
      faq6Q: "Is there any telemetry and how are keys & Multi-Mac setups secured?",
      faq6A: "There is zero telemetry, analytics, or cloud account: everything runs locally on Mac (SecretsVault AES-256-GCM behind Touch ID), pfctl fails closed on drops, cores log errors only (log-level: error, RAM-only Fake-IP via store-fake-ip: false, 1-click clear in Settings), self-hosted VPS deploys in No-Logs mode, and multiple Macs namespace profiles cleanly via instance.id.",
      faq7Q: "Where is the app installed and how do CLI, MCP, and AI agents work?",
      faq7A: "One-line install.sh, Universal DMG (arm64 + x86_64), Homebrew Cask, and source installs deploy /Applications/shytokryto.app and the POSIX Python-resolving wrapper ~/.local/bin/shytokryto (34 commands with --json, Python 3.9+). For Claude, Grok Build, Antigravity, Codex, and Qwen Code, shytokryto ships an on-demand local stdio MCP server (shytokryto mcp, 31 safe tools, zero secret access, zero idle load — incl. domain discovery & Guide reader) with 1-click Settings setup plus AGENTS.md and CLAUDE.md.",
      faq8Q: "How much does shytokryto cost?",
      faq8A: "The macOS app, CLI, VPS scripts, and profile generator are free for personal noncommercial use under the PolyForm Strict 1.0.0 source-available license — open for security audit with no trials or accounts (modification, rebranding, redistribution, and commercial use require a separate license from the author). You only pay for your own VPN subscription or VPS directly with your chosen provider.",
      faq9Q: "How does cascade VPN protect ChatGPT and Claude, why use Self-SNI, and how are torrents isolated?",
      faq9A: "In Dual · VPN + VPS mode, the transit → personal VPS cascade hides VPN usage from your ISP while ChatGPT, Claude, and banks always see one static VPS IP locked by strictVpsIpLock. Self-SNI with your own subdomain + Caddy on VLESS Reality & XHTTP avoids blocked third-party SNIs like Microsoft, while P2P traffic stays isolated inside the dedicated Torrent pool so everyday nodes aren't banned.",
      docsTitle: "Detailed guides",
      docsDesc: "Available directly inside the app's Help section and on GitHub.",
      docsList: [
        ["How to Use: Profiles & Routes", "First launch, switching profiles, and setting country directions."],
        ["Architecture, mihomo/sing-box & DNS", "How the TUN pipeline, Fake-IP, Real-IP, and 3-tier DoH work."],
        ["Operating Modes: Dual, VPS Only, VPN Only", "Choosing a setup with a self-hosted server or subscriptions alone."],
        ["Phones & Tablets (RabbitHole, Clash Mi, sing-box)", "QR subscriptions, offline archives, and required iOS/Android settings."],
        ["OpenWrt / Keenetic Routers, TV & Other PCs", "Configuring HomeProxy, PassWall2, podkop, nikki, and Apple TV."],
        ["Leak Protection, Kill Switch & LuLu", "pfctl anchor rules, Captive Wi-Fi pause, and SecretsVault Touch ID."],
        ["Browsers, Policies & Development Setup", "Privacy policies, Spoof Timezone, WebRTC Leak Prevent, uBlock, and built-in leak test."],
        ["VPS Operations, Self-SNI & Common Fixes", "Updating nodes, XHTTP fallback, Multi-Mac isolation, and recovery."],
        ["IP, DNS & WebRTC Leak Tests", "Verifying exit IPs, DNS containment, and ephemeral WebRTC safety."],
        ["Glossary of Terms", "Plain definitions of protocols, БС whitelists, and routing groups."],
        ["Architecture Decisions & Comparisons", "Why the two-hop controller is built this way vs alternatives."],
        ["Choosing a VPN Provider", "What to verify in transit subscriptions for БС and voice calls."],
        ["CLI, Local MCP & AI Assistants", "Complete reference for all 34 CLI commands, 31 MCP tools, and top 6 clients."]
      ],
      ctaBottomTitle: "Install " + CTA_INLINE_ICON_HTML + " on\u00A0macOS",
      footerTagline: "Split-tunneling and routing controller for macOS, VPS & mobile.",
      ftColProd: "Product",
      ftColComp: "Compare",
      ftColRes: "Resources",
      ftColProj: "Project",
      ftCmpAmn: "vs Amnezia (Self-Hosted)",
      ftCmpAmp: "vs Amnezia Premium",
      cmpVpnName: "Commercial VPN",
      ftAllComp: "Free Configs",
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
    hAlt.textContent = fixWidows("Выбирайте " + active.name, lang);
    if (lang === "en") hAlt.textContent = fixWidows("Choose " + active.name, lang);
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
      shyRow.querySelector("span:last-child").textContent = fixWidows(pair[0][1], lang);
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
      var dir = nextIdx > prev ? 1 : (nextIdx < prev ? -1 : 1);
      if (target === 0 && prev === count - 1 && nextIdx === count) dir = 1;
      if (target === count - 1 && prev === 0 && nextIdx === -1) dir = -1;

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
    if (window.location.hash === "#top") {
      window.scrollTo(0, 0);
      try {
        if (window.history && typeof window.history.replaceState === "function") {
          window.history.replaceState(null, "", window.location.pathname + window.location.search);
        }
      } catch (_) {}
    }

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
