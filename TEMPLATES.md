<!-- TOC -->
- [Шаблоны конфигурации meow-rs для MikroTik](#шаблоны-конфигурации-meow-rs-для-mikrotik)
  - [Быстрый старт](#быстрый-старт)
    - [Загрузка шаблона](#загрузка-шаблона)
    - [Активация и перезапуск](#активация-и-перезапуск)
    - [Шаблоны из двух файлов (Area, Chain)](#шаблоны-из-двух-файлов-area-chain)
    - [Обновление и диагностика](#обновление-и-диагностика)
  - [Выбор шаблона](#выбор-шаблона)
  - [Сравнение функциональности](#сравнение-функциональности)
  - [Потребление ресурсов (измерено)](#потребление-ресурсов-измерено)
  - [Конфиг по умолчанию](#конфиг-по-умолчанию)
  - [Описание шаблонов](#описание-шаблонов)
  - [Шаблон Area (страны)](#шаблон-area-страны)
  - [Шаблон Chain (цепочки)](#шаблон-chain-цепочки)
  - [Переменные шаблонов](#переменные-шаблонов)
    - [Пользовательские прокси (user_proxies/)](#пользовательские-прокси-user_proxies)
  - [Переключатели в панели](#переключатели-в-панели)
  - [Оптимизация подписок](#оптимизация-подписок)
  - [Дополнительная справка](#дополнительная-справка)
<!-- TOC -->

# Шаблоны конфигурации meow-rs для MikroTik

Готовые шаблоны для контейнера [meow-rs](README.md) на маршрутизаторах MikroTik — drop-in замена модели шаблонов [wiktorbgu/mihomo-mikrotik](https://hub.docker.com/r/wiktorbgu/mihomo-mikrotik). Установка контейнера описана в [README.md](README.md#установка-контейнера), здесь — сами шаблоны.

Шаблоны иллюстративные, содержат комментарии и рассчитаны на адаптацию под ваши подписки. Редактируйте их, убирайте лишнее и присылайте PR. Лицензия — [MIT](LICENSE).

## Быстрый старт

### Загрузка шаблона

Скопируйте выбранный YAML в `/usb1/docker_configs/meowkrotik/template/` (SFTP или `/tool fetch`), а скрипт шаблона, если он есть, — в `/usb1/docker_configs/meowkrotik/user_sh/`. Свои прокси кладутся в соседнюю `user_proxies/`.

```bash
# Один из шаблонов
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate-lite.yaml" dst-path="/usb1/docker_configs/meowkrotik/template/stargate-lite.yaml"

# Area — два файла
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/stargate-area.yaml" dst-path="/usb1/docker_configs/meowkrotik/template/stargate-area.yaml"
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/user_sh/stargate-area.sh" dst-path="/usb1/docker_configs/meowkrotik/user_sh/stargate-area.sh"

# Chain — два файла
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/stargate-chain.yaml" dst-path="/usb1/docker_configs/meowkrotik/template/stargate-chain.yaml"
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/user_sh/stargate-chain.sh" dst-path="/usb1/docker_configs/meowkrotik/user_sh/stargate-chain.sh"
```

### Активация и перезапуск

```bash
/container envs add list=MEOW key=CONFIG value="stargate-lite.yaml"
```

`envs add` создаёт новую запись. Для смены значения удалите старую (`/container envs print`, затем `/container envs remove numbers=<N>`) или отредактируйте в Winbox: **Container → EnvLists → MEOW**.

```bash
/container stop [find name="meow"]
/container start [find name="meow"]
```

Перезапуск обязателен после смены `CONFIG`, шаблона, скриптов и переменных окружения.

### Шаблоны из двух файлов (Area, Chain)

| Шаблон | Файл в `template/` | Файл в `user_sh/` |
| :--- | :--- | :--- |
| Area | [stargate-area.yaml](templates/area/stargate-area.yaml) | [stargate-area.sh](templates/area/user_sh/stargate-area.sh) |
| Chain | [stargate-chain.yaml](templates/chain/stargate-chain.yaml) | [stargate-chain.sh](templates/chain/user_sh/stargate-chain.sh) |

Без скрипта шаблон загрузится, но группы не появятся. Скрипты выполняются только при старте контейнера; если в логе нет `Running user scripts: ...`, проверьте путь `user_sh/`.

### Обновление и диагностика

1. Сохраните свои правки шаблона (выбранные в панели прокси хранятся отдельно при `STORE_SELECTED`).
2. Перезапишите YAML и `.sh` тем же способом и перезапустите контейнер.
3. Старые шаблоны без корневой секции `proxies:` и с `use: *providers_list` один раз автоматически мигрируют при старте: `010-migrate-config.sh` добавляет `proxies: $PROXIES_BLOCK` и заменяет `use:` на `include-all: true` + `include-all-proxies: true`. Для chain-шаблона добавляется только секция `proxies:` (его `use:` не трогаются). Резервная копия не создаётся, повторно миграция не срабатывает.

Типичные проблемы:

- `ERROR: Config not found!` — неверная переменная `CONFIG` или файл не в `template/`.
- Нет групп `XX_*`/`AREA_*` или `VIA_RU_*` — не загружен `.sh` в `user_sh/`; для Area также проверьте `SG_COUNTRIES` (в логе `SG_COUNTRIES not set`).
- `WARNING: no SUB*/SRV*/user_proxies sources set` — нет ни одного источника прокси; ядро откажет в загрузке.
- `rule-provider ... payload unavailable` — список правил не скачался (404/сеть), правило не работает.
- BOM после редактирования файла — сохраняйте YAML в **UTF-8 без BOM**.
- Остальная диагностика — в [README.md](README.md#диагностика).

## Выбор шаблона

| Шаблон | Сложность | Для кого | Файлы шаблона | Файлы скрипта |
| :--- | :--- | :--- | :--- | :--- |
| **Lite** | Низкая | Первый запуск, базовая настройка | [stargate-lite.yaml](templates/stargate-lite.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate-lite.yaml) | — |
| **Full** | Средняя | Максимум сервисов и геоправил | [stargate.yaml](templates/stargate.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate.yaml) | — |
| **Mini** | Низкая | Минимум с основными сервисами | [stargate-mini.yaml](templates/stargate-mini.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate-mini.yaml) | — |
| **Nano** | Низкая | Минимум без сервисов | [stargate-nano.yaml](templates/stargate-nano.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate-nano.yaml) | — |
| **Area** | Высокая | Переключатели по странам | [stargate-area.yaml](templates/area/stargate-area.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/stargate-area.yaml) | [stargate-area.sh](templates/area/user_sh/stargate-area.sh) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/user_sh/stargate-area.sh) |
| **Chain** | Высокая | Цепочки через RU-сервер | [stargate-chain.yaml](templates/chain/stargate-chain.yaml) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/stargate-chain.yaml) | [stargate-chain.sh](templates/chain/user_sh/stargate-chain.sh) · [скачать](https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/user_sh/stargate-chain.sh) |

## Сравнение функциональности

| Функция | Stargate | Lite | Mini | Nano | Area | Chain |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| Геоданные (`GEOIP` по ISO + geodata-списки) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Автообновление геоданных | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| CDN-провайдеры (Fastly, Akamai, Cloudflare, Google) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Облачные хостинги (Amazon, Oracle) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| AI-сервисы (OpenAI, Gemini, Anthropic, Perplexity, Copilot) | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| Мессенджеры (Telegram, WhatsApp) | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |
| Стриминг (YouTube, Twitch) | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |
| Игры (Steam, Discord) | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| Torrent-правила | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| ECH-Refilter | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Ru-Traffic (`GEOIP,RU`) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| META (Facebook, Instagram) | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| IPv6 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Sniffer | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |
| RU-группы | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ |
| Группы по странам | ❌ | ❌ | ❌ | ❌ | ✅ | ❌ |
| Скрытие авто-групп (`SG_HIDDEN`) | ❌ | ❌ | ❌ | ❌ | ✅ | ❌ |
| Пользовательские прокси (`user_proxies/`) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Companion `.sh` (два файла) | ❌ | ❌ | ❌ | ❌ | ✅ | ✅ |
| Двойная маршрутизация через RU | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ |

> В Full группа **META** оставлена только для ручного выбора: `GEOIP`-категории `meta` в meow-rs нет, автоматических правил для Facebook/Instagram нет. Геобазы нужны только Full: он скачивает `Country.mmdb` (7.3 МБ) для `GEOIP,RU` и базу `zkeen.dat` ZKEEN (34 КБ). Остальные шаблоны на геоданные не ссылаются и ничего не качают.

## Потребление ресурсов (измерено)

Замер: meow-rs v0.33.1, `linux/amd64`, 2026-12-23; одна HTTP-подписка на 30 прокси плюс `SRV1`; 90 с после загрузки конфига; память — `VmHWM` (пик) и `VmRSS` процесса `mihomo`, место — рабочая папка. На v0.34.1 цифры **не перемерялись**. На ARM (`arm/v7`/`arm64`) значения будут другими.

| Конфиг | Пик памяти | Память после старта | Прокси / правил | Место всего | Без панели | Геобазы | rule-sets |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Full (`stargate`) | 36.9 МБ | 25.8 МБ | 49 / 59 | 13.6 МБ | 8.2 МБ | 8.1 МБ | 0.8 МБ |
| Lite | 22.8 МБ | 20.8 МБ | 32 / 42 | 5.4 МБ | 179 КБ | — | 23 КБ |
| Mini | 22.3 МБ | 20.1 МБ | 23 / 31 | 5.4 МБ | 160 КБ | — | 9 КБ |
| Nano | 18.4 МБ | 18.3 МБ | 13 / 22 | 5.4 МБ | 143 КБ | — | — |
| Area (3 страны) | 23.0 МБ | 21.6 МБ | 52 / 42 | 5.5 МБ | 183 КБ | — | 23 КБ |
| Chain | 23.8 МБ | 21.0 МБ | 35 / 42 | 5.5 МБ | 181 КБ | — | 23 КБ |
| `default_config.yaml` | 15.0 МБ | 15.0 МБ | 13 / 5 | 5.4 МБ | 139 КБ | — | — |

- «Место всего» включает распакованную панель zashboard (~5.2 МБ); без неё все шаблоны, кроме Full, занимают меньше 200 КБ. Журналы `logbook` и `traffic-ledger` в шаблонах выключены и в замер не входят.
- Пик Full зависит от скачивания и разбора геобаз: два прогона дали 36.9 и 44.7 МБ. Память после старта близка к пику — для оценки роутера смотрите на пик.
- У Area и Chain потребление зависит от числа стран и подписок: 15 стран создают заметно больше групп.

## Конфиг по умолчанию

Если `CONFIG=default_config.yaml` (значение по умолчанию), работает минимальный конфиг из образа: mixed-вход 1080, REST API и zashboard 9090, DNS, группы `SELECTOR`/`AUTO`/`FALLBACK`/`MANUAL`/`LOADBALANCE`/`QUIC UDP 443`, корневая секция `proxies:` и прокси из `SUB*`/`SRV*`/`user_proxies/`. Сервисных групп, правил по странам, цепочек, rule-providers и геоданных нет. Это самый лёгкий вариант и удобный черновик.

Пресет лежит в образе в `/etc/mihomo_preset/template/default_config.yaml` — вне `/etc/mihomo`, чтобы его не затенял смонтированный рабочий каталог. `entrypoint.sh` при старте сверяет его с копией в рабочей папке: если файл отличается, старая копия сохраняется в `default_config_old.yaml`, а на её место кладётся свежий пресет. Пустое значение `CONFIG` не подставляет default — файл не будет найден.

## Описание шаблонов

Шаблоны можно использовать как есть или редактировать под себя. Они содержат `$VARIABLE`, поэтому могут не распознаваться YAML-редакторами; сохраняйте их в UTF-8 без BOM. Синтаксис mihomo — [документация](https://wiki.metacubex.one/ru/config/general/).

### Облегченный (Lite)

[stargate-lite.yaml](templates/stargate-lite.yaml) — рабочий набор для первого запуска и роутеров с ограниченной памятью: переключатели AI, мессенджеров, стриминга и игр, RU-группы, IPv6 и sniffer. Нет геоданных, CDN/облачных списков, торрент-правил, ECH-Refilter и META.

### Полный (Stargate)

[stargate.yaml](templates/stargate.yaml) — максимальный набор: `GEOIP,RU` и GEOSITE ZKEEN (`domains`/`other`/`politic`) через `geox-url`, IP-списки CDN и облаков через rule-providers (Akamai, Amazon, Fastly, Oracle, Cloudflare, Google), torrent-правила, ECH-Refilter, отдельная группа Ru-Traffic, ручная META и собственная группа `AI & Разработка` со списком [rules/ai-dev.yaml](rules/ai-dev.yaml). Самый тяжёлый по памяти и месту.

### Минимум (Mini)

[stargate-mini.yaml](templates/stargate-mini.yaml) — только основное: YouTube, Telegram, WhatsApp, Cloudflare, базовые группы, IPv6 и sniffer. Нет AI, игр и геоданных.

### Крохотный (Nano)

[stargate-nano.yaml](templates/stargate-nano.yaml) — только базовая маршрутизация и группы `SELECTOR`, `AUTO`, `FASTEST`, `FAILOVER`, `LOADBALANCE`, `MANUAL`, `GLOBAL`; IPv6. Нет сервисных групп, AI, RU-групп, геоданных, sniffer и rule-providers.

## Шаблон Area (страны)

Два файла: [stargate-area.yaml](templates/area/stargate-area.yaml) и [stargate-area.sh](templates/area/user_sh/stargate-area.sh).

```bash
/container envs add list=MEOW key=CONFIG value="stargate-area.yaml"
/container envs add list=MEOW key=SG_COUNTRIES value="US,NL,DE"
```

Скрипт создаёт для каждой страны до пяти групп: `XX_AUTO` (fallback на `XX_FASTEST` → `XX_FAILOVER` → `AUTO`), `XX_MANUAL`, `XX_FASTEST`, `XX_FAILOVER`, `XX_LOADBALANCE`. При двух и более валидных странах добавляются объединённые группы `AREA_AUTO`, `AREA_MANUAL`, `AREA_FASTEST`, `AREA_FAILOVER`, `AREA_LOADBALANCE`. Все группы добавляются в `SELECTOR`; российские прокси и wireguard исключаются из них через `exclude-filter: *exclude_ru` и `exclude-type: *exclude_wg`, root proxies и провайдеры подключаются через `include-all` + `include-all-proxies`.

- `SG_COUNTRIES` — коды через запятую. Поддерживаются 24 кода: `US`, `NL`, `DE`, `GB`, `FR`, `JP`, `SG`, `CA`, `AU`, `KR`, `IN`, `BR`, `IT`, `ES`, `PL`, `SE`, `FI`, `NO`, `CH`, `CZ`, `UA`, `TR`, `IL`, `AE`. Прокси должны содержать флаг или код страны в названии.
- `SG_CODE` — `false` (по умолчанию) ищет только по эмодзи-флагу; `true` — по флагу или коду страны (`US`, `DE`, ...). Второй режим может давать пересечения на полных названиях стран.
- `SG_FASTEST`, `SG_FAILOVER`, `SG_LOADBALANCE` — `true`/`false`, включают соответствующие группы для стран и объединённых `AREA_*`.
- `SG_HIDDEN` — `true` скрывает в панели `XX_AUTO`, `XX_FASTEST`, `XX_FAILOVER`, `AREA_AUTO`, `AREA_FASTEST`, `AREA_FAILOVER`. Ручные и load-balance группы остаются видимыми; скрытые можно вернуть в zashboard через «Управление скрытыми группами».

> Фильтры групп не действуют на root proxies из `include-all-proxies` (см. [LIMITATIONS.md](LIMITATIONS.md)). Каждая страна добавляет до 5 групп: 15 стран — около 75 групп.

## Шаблон Chain (цепочки)

Два файла: [stargate-chain.yaml](templates/chain/stargate-chain.yaml) и [stargate-chain.sh](templates/chain/user_sh/stargate-chain.sh).

```
клиент → русский прокси → иностранный прокси → целевой сервер
```

Для каждой подписки `SUB*` и каждой http(s)-ссылки в `SRV*` скрипт создаёт дубль-провайдер `<имя>-via-ru` с `override: dialer-proxy: RU_AUTO`: иностранный узел доступен только через российский. Российские узлы и wireguard исключаются из цепочек на уровне провайдера (`exclude-filter: *exclude_ru`, `exclude-type: *exclude_wg`), остальные ключи `override:` копируются с базовой подписки. Группы `VIA_RU_*` выбирают между цепочками, `RU_AUTO` — российские узлы.

Скрипт сохраняет провайдеры `USER_PROXY_*` из `user_proxies/`, файловые `SRV`/`SRVLINKS` и inline `VETH`. Flow-YAML и шэринг-ссылки `SRV*`, файлы `user_proxies/` и VETH подключаются напрямую, без цепочки. Ограничения: `hysteria2` не едет по TCP-цепочке; `exclude-filter`/`exclude-type` задаются только на уровне провайдера; каждая подписка загружается дважды (базовая и `-via-ru`), расход памяти растёт; нужны рабочие RU-прокси.

## Переменные шаблонов

Общие переменные контейнера (`CONFIG`, `LOG_LEVEL`, DNS, TUN, `GROUP_TOLERANCE`, `GROUP_INTERVAL` и другие) описаны в [README.md](README.md#переменные-окружения). Ниже — переменные провайдеров, Area и автоматически генерируемые.

### Переменные одного провайдера

Суффикс `_<ИМЯ>` привязывает переменную к подписке, например `PROVIDER_INTERVAL_SUB1=86400`, `HEALTH_CHECK_URL_SUB2=...`, `PROVIDER_FILTER_SUB1=...`. Глобальный вариант без суффикса есть только у `PROVIDER_DIALER_PROXY`; остальные ключи `override:` читаются только per-provider (иначе общий `routing-mark`/`interface-name` переписал бы узлы VETH).

| Переменная | Назначение | Пример |
| :--- | :--- | :--- |
| `PROVIDER_INTERVAL_<ИМЯ>` | Интервал обновления подписки, с | `86400` |
| `HEALTH_CHECK_ENABLE_<ИМЯ>`, `HEALTH_CHECK_URL_<ИМЯ>`, `HEALTH_CHECK_INTERVAL_<ИМЯ>`, `HEALTH_CHECK_TIMEOUT_<ИМЯ>`, `HEALTH_CHECK_EXPECTED_STATUS_<ИМЯ>`, `HEALTH_CHECK_LAZY_<ИМЯ>` | Переопределение health-check провайдера (в Area таймаут зашит как `4000`) | `false`, `https://...`, `300`, `5000`, `204`, `true` |
| `PROVIDER_FILTER_<ИМЯ>` | Оставить узлы под регулярное выражение; `fancy-regex`, работают look-around | `(?i)holland\|amsterdam` |
| `PROVIDER_EXCLUDE_FILTER_<ИМЯ>` | Исключить узлы под регулярное выражение | `expired\|traffic` |
| `PROVIDER_EXCLUDE_TYPE_<ИМЯ>` | Исключить типы узлов через `\|` | `wireguard\|http` |
| `PROVIDER_HEADER_<ИМЯ>` | Свои HTTP-заголовки подписки: `ключ=значение` или `ключ: значение` через `\|` или `#`; свой `x-hwid` отменяет автоматический | `User-Agent=meow\|Authorization=Bearer x` |
| `PROVIDER_DIALER_PROXY_<ИМЯ>` | Все узлы провайдера через прокси/группу | `RU_AUTO` |
| `PROVIDER_TFO_<ИМЯ>`, `PROVIDER_MPTCP_<ИМЯ>`, `PROVIDER_UDP_<ИМЯ>`, `PROVIDER_SKIP_CERT_VERIFY_<ИМЯ>` | Булевы ключи `override:` | `true` |
| `PROVIDER_ROUTING_MARK_<ИМЯ>` | Целочисленный `override.routing-mark` | `6666` |
| `PROVIDER_UP_<ИМЯ>`, `PROVIDER_DOWN_<ИМЯ>`, `PROVIDER_NAME_CERT_VERIFY_<ИМЯ>`, `PROVIDER_INTERFACE_NAME_<ИМЯ>`, `PROVIDER_IP_VERSION_<ИМЯ>`, `PROVIDER_ADDITIONAL_PREFIX_<ИМЯ>`, `PROVIDER_ADDITIONAL_SUFFIX_<ИМЯ>` | Строковые ключи `override:` | `100 Mbps`, `eth1`, `ipv4`, `[Car] ` |

> Типы в `override:` строгие: неверное значение отбрасывает провайдера, и группы остаются без его узлов. `udp-over-tcp`, `proxy-name`, `override-expr` не поддерживаются. Подробнее — [LIMITATIONS.md](LIMITATIONS.md).

### Переменные Area

| Переменная | По умолчанию | Описание |
| :--- | :--- | :--- |
| `SG_COUNTRIES` | — | Коды стран через запятую |
| `SG_CODE` | `false` | `false` — фильтр по флагу, `true` — по флагу и коду |
| `SG_FASTEST`, `SG_FAILOVER`, `SG_LOADBALANCE` | `true` | Включить группы соответствующего типа по странам и в `AREA_*` |
| `SG_HIDDEN` | `false` | Скрыть автоматические группы (`*_AUTO`, `*_FASTEST`, `*_FAILOVER`) в интерфейсе |

### Автоматически генерируемые

| Переменная | Назначение |
| :--- | :--- |
| `HWID` | Идентификатор устройства из `.hwid` для заголовка `x-hwid` |
| `PROXIES_BLOCK` | Пользовательские прокси для корневой секции `proxies:` (из `user_proxies/`) |
| `PROVIDERS_BLOCK` | Блок `proxy-providers` из `SUB*`, `SRV*`, `USER_PROXY_*` и `VETH` |
| `PROVIDERS_LIST` | Список имён провайдеров (используют chain и старые шаблоны) |
| `PROVIDERS_CHAIN_BLOCK`, `PROVIDERS_CHAIN_LIST` | Провайдеры `<имя>-via-ru` и их список для Chain |
| `AREA_GROUPS_BLOCK`, `AREA_GROUPS_LIST`, `AREA_SELECTOR_PROXIES` | Группы стран, список для групп и для `SELECTOR` (Area) |
| `DNS_NAMESERVERS_LIST` | YAML-список DNS-серверов из `DNS_NAMESERVERS` |
| `TUN_IN_AUTOCONFIG` | Блок `tun:` или tproxy-listener; генерирует entrypoint |

### Пользовательские прокси (user_proxies/)

Файлы `/etc/mihomo/user_proxies/*.yaml` или `*.yml` с верхнеуровневой секцией `proxies:` разбираются entrypoint при старте:

- **Файлы с `dialer-proxy`** и файлы, содержащие цели этих `dialer-proxy` (рекурсивно, на любую глубину), переносятся в корневую секцию `proxies:` через `$PROXIES_BLOCK`. Для такого файла допустима **только** верхнеуровневая секция `proxies:` — лишние ключи останавливают запуск с ошибкой.
- **Остальные файлы** подключаются файловыми провайдерами `USER_PROXY_<имя>` (недопустимые символы заменяются на `_`, при совпадении имени добавляется `_2`, `_3`, ...).

```yaml
# user_proxies/chain.yaml
proxies:
  - name: my-front
    type: vless
    server: front.example.com
    port: 443
    uuid: xxxxxxxx-0000-0000-0000-xxxxxxxxxxxx
    tls: true
  - name: my-exit
    type: socks5
    server: 203.0.113.10
    port: 1080
    dialer-proxy: my-front
```

Здесь оба узла попадают в root proxies; если цель `dialer-proxy` лежит в другом файле `user_proxies/`, он тоже будет перенесён. Root proxies доступны группам через `include-all-proxies: true`, но фильтры групп (`filter`/`exclude-*`) к ним не применяются — см. [LIMITATIONS.md](LIMITATIONS.md).

## Переключатели в панели

- **Ручные:** `SELECTOR` (основной), `MANUAL` (иностранный прокси), `RU_MANUAL` (российский), `XX_MANUAL` (страна, только Area). При первом запуске выберите прокси вручную.
- **Автоматические:** `AUTO`, `RU_AUTO`, `XX_AUTO`, `AREA_AUTO`, `VIA_RU_AUTO` — выбор лучшего/доступного; `FAILOVER`/`RU_FAILOVER`/`XX_FAILOVER`/`AREA_FAILOVER` — резерв при отказе; `FASTEST`/`RU_FASTEST`/`XX_FASTEST`/`AREA_FASTEST`/`VIA_RU_FASTEST` — самый быстрый; `LOADBALANCE`/`RU_LOADBALANCE`/`XX_LOADBALANCE`/`AREA_LOADBALANCE` — распределение нагрузки.
- Автоматические группы вручную не переключайте. Если автоматика сбилась (иконка замка), нажмите на группу правой кнопкой → сброс/спидометр.
- `GROUP_TOLERANCE` и `GROUP_INTERVAL` управляют допуском и интервалом проверки url-test-групп; health-check провайдеров подписок задаёт `HEALTH_CHECK_INTERVAL`, а `HEALTH_CHECK_LAZY` (по умолчанию `true`) — ленивую проверку групп и провайдеров. Фильтр российских прокси ищет эмодзи 🇷🇺 или текст `RU`; при других обозначениях правьте `filter_ru` в шаблоне.
- Открытая вкладка панели держит запросы к API — закрывайте её, если нужна экономия памяти.

## Оптимизация подписок

- [Фильтр подписок fumox](https://github.com/Viktor45/fumox) удаляет нерабочие узлы, опасные конфигурации и мусор, при необходимости конвертирует txt в Clash/YAML. Для чистых платных подписок не обязателен.
- Используйте несколько подписок (`SUB1`, `SUB2`, ...): выше надёжность и больше вариантов. Для Chain нужны рабочие RU-прокси, иначе цепочке не через что идти.
- Шаблоны сохраняйте в **UTF-8 без BOM**; комментарии в них объясняют параметры. Ошибки и предложения — в [issues](https://github.com/Viktor45/meowkrotik/issues).

## Дополнительная справка

- [Контейнер meow-rs](README.md)
- [Ограничения meow-rs](LIMITATIONS.md)
- [Оригинальный контейнер mihomo-mikrotik](https://hub.docker.com/r/wiktorbgu/mihomo-mikrotik)
- [Документация mihomo](https://wiki.metacubex.one/)
- [Документация Proxy Groups](https://wiki.metacubex.one/en/config/proxy-groups/)
- [Фильтр подписок fumox](https://github.com/Viktor45/fumox)
