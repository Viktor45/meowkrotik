<!-- TOC -->
- [meowkrotik — meow-rs на MikroTik](#meowkrotik--meow-rs-на-mikrotik)
  - [Что это](#что-это)
  - [Что где лежит](#что-где-лежит)
  - [Подготовка сети MikroTik](#подготовка-сети-mikrotik)
  - [Быстрый старт](#быстрый-старт)
  - [Установка контейнера](#установка-контейнера)
  - [Веб-панель](#веб-панель)
  - [Переменные окружения](#переменные-окружения)
  - [Шаблоны конфигурации](#шаблоны-конфигурации)
  - [Сборка образа](#сборка-образа)
  - [Отличия от mihomo (важно)](#отличия-от-mihomo-важно)
  - [Диагностика](#диагностика)
  - [Дополнительная справка](#дополнительная-справка)
<!-- TOC -->

# meowkrotik — meow-rs на MikroTik

[meow-rs](https://github.com/meow-rs/meow-rs) — Rust-реализация ядра [mihomo](https://wiki.metacubex.one/) (Clash Meta), упакованная как drop-in замена контейнера [wiktorbgu/mihomo-mikrotik](https://hub.docker.com/r/wiktorbgu/mihomo-mikrotik) на маршрутизаторах MikroTik: та же модель шаблонов и переменных окружения, те же порты (mixed 1080, панель 9090).

Образ публикуется в GHCR при ручном запуске [workflow](.github/workflows/docker-meow.yml): `ghcr.io/<владелец>/<репозиторий>` — для этого репозитория `ghcr.io/viktor45/meowkrotik`. Мультиархитектурный: `linux/amd64`, `linux/arm64`, `linux/arm/v7`.

## Что это

- **Mixed-порт 1080** (SOCKS5 + HTTP одновременно) и **REST API с веб-панелью на 9090** (в образ встроена zashboard).
- **DNS-сервер на порту 53**, по умолчанию режим `fake-ip`.
- **Прозрачный перехват через tproxy** (порт 15123) — основной режим: правила для LAN ставит `entrypoint.sh` (TCP через nat DNAT, UDP через mangle TPROXY; nftables или iptables — по ядру).
- **TUN-режим** (`TUN=1`): L3-устройство; для транзитного трафика и доменных правил нужен DNS `fake-ip`, а также root/`CAP_NET_ADMIN`.
- **Протоколы full-сборки:** Shadowsocks, VMess, VLESS Vision, Trojan, Hysteria2, AnyTLS, TUIC v5, WireGuard, Tailscale/Headscale (`type: tailscale`), серверные входы Shadowsocks/VLESS Vision/WireGuard/AnyTLS/Tailscale, а также Surge-модули, HTTP-скрипты, MITM и HTTP Capture.
- CLI, совместимый с mihomo: `-t`, `-d`, `-f`, `-v`.

## Что где лежит

| Путь | Что это |
| :--- | :--- |
| `Dockerfile` | Сборка образа: релизный бинарник meow-rs под именем `mihomo`, Alpine + tini + envsubst, nftables/iptables, переменные по умолчанию |
| `entrypoint.sh`, `entrypoint.d/` | Точка входа и её модули: общие функции и провайдеры, файрвол, системные `ip rule`, миграция шаблонов, tproxy-правила |
| `default_config.yaml` | Пресет конфига по умолчанию; лежит в образе вне `/etc/mihomo` (`/etc/mihomo_preset/template/`) |
| `templates/` | Шесть шаблонов: Lite, Full, Mini, Nano, Area, Chain |
| `rules/ai-dev.yaml` | Список доменов ИИ и инструментов разработки для шаблона Full |
| `TEMPLATES.md` | Каталог шаблонов: установка, сравнение, замеры, переменные |
| `LIMITATIONS.md` | Отличия и ограничения meow-rs по сравнению с mihomo |
| `.github/workflows/` | Ручная публикация образа в GHCR |

## Подготовка сети MikroTik

```bash
/interface/bridge add name=Bridge-Docker port-cost-mode=short
/ip/address add address=192.168.250.1/24 interface=Bridge-Docker network=192.168.250.0
/interface/veth add address=192.168.250.3/24 gateway=192.168.250.1 name=MEOW
/interface/bridge/port add bridge=Bridge-Docker interface=MEOW
```

Если bridge/veth уже есть, используйте их, изменив адреса и имена.

Трафик LAN должен идти на адрес контейнера (192.168.250.3) как на шлюз — тогда правила внутри контейнера перехватят его и передадут в прокси. DNS клиентов тоже должен указывать на контейнер:

```bash
/ip/dhcp-server/network add dns-server=192.168.250.3
```

## Быстрый старт

```bash
/container envs add list=MEOW key=LOG_LEVEL value="error"
```

**Локальные серверы `SRV<n>`** — однострочный потоковый YAML (`{name: ..., type: ..., server: ..., port: ...}`) или шэринг-ссылка (`ss://`, `vmess://`, `vless://`, `trojan://`, `hysteria2://`/`hy2://`, `anytls://`, `tuic://`). YAML и ссылки из одной переменной не смешиваются; ссылки попадают в отдельный провайдер `SRVLINKS`. Приставка `_TEST` в имени переменной игнорируется.

```bash
/container envs add list=MEOW key=SRV1 value="{name: nl-1, type: vless, server: example.com, port: 443, uuid: xxxxxxxx-0000-0000-0000-xxxxxxxxxxxx, tls: true, flow: xtls-rprx-vision, udp: true}"
/container envs add list=MEOW key=SRV2 value="vless://xxxxxxxx-0000-0000-0000-xxxxxxxxxxxx@example.com:443?security=tls#nl-2"
```

**Подписки `SUB<n>`** — URL; принимаются Clash YAML и списки шэринг-ссылок (обычные или base64). К запросам добавляется заголовок `x-hwid` со стабильным ID из `.hwid`.

```bash
/container envs add list=MEOW key=SUB1 value="https://example.com/api/v1/client/subscribe?token=...&flag=clash"
```

**Свои прокси** можно положить файлами в `user_proxies/` — см. [TEMPLATES.md](TEMPLATES.md#пользовательские-прокси-user_proxies).

## Установка контейнера

```bash
/container add name=meow envlists=MEOW interface=MEOW logging=yes remote-image=ghcr.io/viktor45/meowkrotik:latest root-dir=/usb1/docker/meowkrotik dns=1.1.1.1,8.8.8.8,9.9.9.9
```

- `remote-image` — образ из GHCR (для форка: `ghcr.io/<владелец>/<репозиторий>` в нижнем регистре).
- `root-dir` — каталог на носителе роутера.
- `dns` — DNS контейнера (`/etc/resolv.conf`).
- `cmd` не задавайте: пустой `cmd` запускает ядро в рабочем режиме. `cmd="-t"` проверяет конфиг, `cmd="-v"` выводит версию.

Смонтируйте рабочую папку — в ней лежат шаблоны, скрипты и пользовательские прокси:

```bash
/container mounts add dst=/etc/mihomo list=MEOW_CFG src=/usb1/docker_configs/meowkrotik
/container set [find name="meow"] mountlists=MEOW_CFG
/ip firewall nat add action=masquerade chain=srcnat comment="MEOW" disabled=no log=no src-address=192.168.250.0/24
/container start [find name="meow"]
```

Рабочая папка внутри контейнера — `/etc/mihomo`:

| Путь в контейнере | Назначение | Кто пишет |
| :--- | :--- | :--- |
| `template/` | шаблоны конфига | вы |
| `user_sh/` | скрипты шаблонов (Area, Chain) | вы |
| `user_proxies/` | свои YAML с секцией `proxies:` | вы |
| `<имя шаблона>` | итоговый конфиг после `envsubst` | `entrypoint.sh` |
| `rule-sets/` | скачанные списки правил | ядро |
| `srv.yaml`, `srv-links.txt` | локальные прокси и ссылки `SRV*` | `entrypoint.sh` |
| `zui/` | панель zashboard | образ / `entrypoint.sh` |
| `.hwid`, `.ui-secret` | постоянные ID устройства и секрет API | `entrypoint.sh` |

Конфиг собирается при каждом старте и перезаписывается только при изменении содержимого (иначе обновляется только mtime). Правка шаблона или переменных подхватывается только после перезапуска контейнера.

⚠️ Нужен хотя бы один источник прокси: `SUB<n>`, `SRV<n>` или файл в `user_proxies/`. Иначе `proxy-providers` останется пустым, и ядро откажет в загрузке конфига (в логе — `WARNING: no SUB*/SRV*/user_proxies sources set`). Дополнительные интерфейсы VETH собираются inline-провайдером `VETH` прямо в конфиге.

## Веб-панель

Панель доступна по `http://192.168.250.3:9090/ui/`. `entrypoint.sh` разворачивает запечённый zashboard в `$WORKDIR/<EXTERNAL_UI_PATH>` (по умолчанию `zui`), если папки ещё нет; существующую папку он не трогает, поэтому туда можно вручную распаковать yacd/metacubexd. Пустое `EXTERNAL_UI_PATH` включает встроенный дашборд meow-rs.

REST API при пустом `secret` отвечает `401` всем не-loopback клиентам, поэтому при незаданном `UI_SECRET` entrypoint генерирует постоянный пароль в `$WORKDIR/.ui-secret` и печатает его в лог старта (`Пароль REST API/панели: …`). Свой пароль задаётся `UI_SECRET`.

`EXTERNAL_UI_URL` в этом образе не используется: панель уже в образе. Кнопки обновления ядра/панели, перезапуска ядра, обновления GEO и синхронизации настроек в zashboard скрыты патчем capability-флагов: `POST /upgrade`, `/restart`, `/configs/geo` отвечают 404, а `POST /upgrade/ui` тоже скрыт. Тесты задержки, переключение групп и перезагрузка конфига работают.

## Переменные окружения

**Прокси, подписки и DNS:**

| Переменная | По умолчанию | Описание |
| :--- | :--- | :--- |
| `SUB1`, `SUB2`, ... | — | URL подписки: Clash YAML или список шэринг-ссылок (в т.ч. base64) |
| `SRV1`, `SRV2`, ... | — | Локальный прокси: потоковый YAML одной строкой или шэринг-ссылка |
| `PROVIDER_INTERVAL` | `3600` | Интервал обновления подписок, с |
| `PROVIDER_*_<ИМЯ>` | — | Переопределения для одной подписки: `PROVIDER_INTERVAL_SUB1`, `PROVIDER_FILTER_SUB1`, `PROVIDER_EXCLUDE_FILTER_SUB1`, `PROVIDER_EXCLUDE_TYPE_SUB1`, `PROVIDER_HEADER_SUB1`, `PROVIDER_DIALER_PROXY_SUB1` и ключи `override:`. Полный список — в [TEMPLATES.md](TEMPLATES.md#переменные-шаблонов). Глобальный вариант без суффикса есть только у `PROVIDER_DIALER_PROXY` |
| `HEALTH_CHECK_ENABLE` | `true` | Включить проверку живости прокси |
| `HEALTH_CHECK_URL`, `HEALTH_CHECK_INTERVAL`, `HEALTH_CHECK_TIMEOUT`, `HEALTH_CHECK_EXPECTED_STATUS` | `https://www.gstatic.com/generate_204`, `60`, `5000`, `204` | URL проверки, интервал (с), таймаут (мс), ожидаемый HTTP-статус |
| `HEALTH_CHECK_LAZY` | `true` | Ленивая проверка групп и провайдеров: опрос по таймеру откладывается до трафика/использования; `false` — проверять сразу. Также действует верхнеуровневый `health-check-lazy` meow-rs |
| `GROUP_TOLERANCE` | `10` | Допуск url-test групп, мс; для старых шаблонов оставлена `TOLERANCE=10` |
| `GROUP_INTERVAL` | `60` | Интервал проверки групп url-test/fallback/load-balance, с |
| `GROUP_EMPTY_FALLBACK` | `REJECT` | Только для совместимости с upstream-шаблонами: meow-rs поле `empty-fallback` не поддерживает (предупреждение и игнор), в шаблонах репозитория оно не выводится |
| `DNS_NAMESERVERS` | `1.1.1.1,8.8.8.8` | DNS-серверы через запятую или `\|`; поддерживается `system`. Имена upstream `DNS_NAMESERVER` / `DNS` имеют приоритет |
| `DNS_FAKE_IP_FILTER`, `DNS_FAKE_IP_FILTER_MODE` | пусто, `blacklist` | Домены без fake-ip (через запятую или `\|`; допустимы `rule-set:имя` и `geosite:имя`) и режим `blacklist`/`whitelist` |
| `DNS_PROXY_SERVER_NAMESERVER` | пусто (или `DNS`) | Резолвер имён прокси-серверов. Тег прокси: `udp://1.1.1.1#SELECTOR`, для шифрованных — `tls://1.1.1.1?proxy=SELECTOR` |
| `DNS_DEFAULT_NAMESERVER` | пусто (или `DNS_BOOTSTRAP`) | Bootstrap для upstream с именем хоста: только IP-литерал или `system` |
| `DNS_RESPECT_RULES` | `true` | `respect-rules` в `default_config.yaml`; ключ пишется только при заданном `DNS_PROXY_SERVER_NAMESERVER` |

> ⚠️ Типы в `override:` строгие: булевы и `routing-mark` без кавычек, строки в кавычках (`entrypoint.sh` расставляет их сам). Неверный тип отбрасывает провайдера. Ключи `udp-over-tcp`, `proxy-name`, `override-expr` не поддерживаются.

**Контейнер и панель:**

| Переменная | По умолчанию | Описание |
| :--- | :--- | :--- |
| `CONFIG` | `default_config.yaml` | Имя шаблона в `template/` |
| `STARTUP_MIN_TIME` | `1` | Минимальная задержка перед запуском ядра, с |
| `MIXED_PORT` | `1080` | Порт mixed-прокси |
| `UI_PORT` | `9090` | Порт REST API и панели |
| `UI_SECRET` | генерируется | Bearer-секрет API и панели; пусто — постоянный секрет из `.ui-secret` |
| `EXTERNAL_UI_PATH` | `zui` | Папка панели относительно рабочей; пусто — встроенный дашборд meow-rs |
| `EXTERNAL_UI_URL` | пусто | Скачивание панели ядром; в этом образе не используется (панель запечена) |
| `EXTERNAL_CONTROLLER_ADDRESS` | `0.0.0.0` | Адрес REST API |
| `EXTERNAL_CONTROLLER_TLS` | пусто | Путь к сертификату для HTTPS-API; пусто — HTTP |
| `LOG_LEVEL` | `info` | `info`, `debug`, `warning`, `error`, `silent` |
| `NO_COLOR` | `1` | Отключить ANSI-цвета в логах |

**Прочее:**

| Переменная | По умолчанию | Описание |
| :--- | :--- | :--- |
| `IPV6`, `IP_VERSION` | `true`, `dual` | Поддержка и версия IP |
| `TUN` | `0` | `1` — TUN вместо tproxy-прослушивателя |
| `TUN_STACK`, `TUN_AUTO_ROUTE`, `TUN_INET4_ADDRESS` | `system`, `true`, `198.19.0.1/30` | Параметры секции `tun:` (`system` на Linux завершает TCP в ядре) |
| `TUN_UDP_TIMEOUT`, `TUN_ROUTE_EXCLUDE_ADDRESS` | пусто | `udp-timeout` и CIDR через запятую для `route-exclude-address` (только при `TUN=1`) |
| `TPROXY_DUAL_STACK` | `0` | `1` — слушатель на `::` и IPv6-UDP-правила; TCP-v6 всё равно не перехватывается |
| `IPTABLES` | `0` | `1` — принудительно iptables вместо nftables |
| `DNS_ENABLE`, `DNS_LISTEN`, `DNS_ENHANCED_MODE`, `DNS_FAKE_IP_RANGE`, `DNS_USE_SYSTEM_HOSTS`, `DNS_PREFER_H3` | `true`, `0.0.0.0:53`, `fake-ip`, `198.18.0.0/15`, `true`, `false` | Параметры DNS |
| `TCP_CONCURRENT`, `UNIFIED_DELAY` | `true`, `true` | Конкурентный handshake и «честный» замер задержки |
| `FIND_PROCESS_MODE` | `off` | `always` / `strict` / `off`; на роутере оставляйте `off` |
| `STORE_SELECTED` | `true` | Запоминать выбранные прокси в группах |
| `LOADBALANCE_STRATEGY` | `consistent-hashing` | Стратегия групп `load-balance` |
| `GATEWAY_<IP>`, `GATEWAY_<IFACE>` | — | Шлюз для таблицы маршрутизации дополнительного интерфейса VETH, например `GATEWAY_192_168_1_2` или `GATEWAY_eth1`. Имя интерфейса — с заменой `-` на `_`, регистр важен |

Переменные задаются так (для изменения значения удалите старую запись и добавьте новую):

```bash
/container envs add list=MEOW key=MIXED_PORT value=1080
```

## Шаблоны конфигурации

Шаблоны кладутся в `template/`, вспомогательные скрипты — в `user_sh/`; переменная `CONFIG` выбирает шаблон. Готовые шаблоны Stargate (Lite/Full/Mini/Nano/Area/Chain), их сравнение, замеры и установка описаны в [TEMPLATES.md](TEMPLATES.md).

Если `CONFIG=default_config.yaml`, работает минимальный конфиг из образа: mixed-вход, панель, DNS, группы `SELECTOR`/`AUTO`/`FALLBACK`/`MANUAL`/`LOADBALANCE` и прокси из `SUB*`/`SRV*`/`user_proxies/`. Пресет лежит в `/etc/mihomo_preset/template/default_config.yaml` (вне `/etc/mihomo`, чтобы его не затенял mount). При старте entrypoint сверяет пресет с копией в `template/default_config.yaml` и при расхождении сохраняет старую копию в `template/default_config_old.yaml`.

- **Пользовательские прокси:** `user_proxies/*.yaml` с верхнеуровневой секцией `proxies:`. Файлы с `dialer-proxy` и их цели переносятся в корневую секцию `proxies:` (`$PROXIES_BLOCK`); остальные подключаются файловыми провайдерами `USER_PROXY_<имя>`. Подробности и пример — в [TEMPLATES.md](TEMPLATES.md#пользовательские-прокси-user_proxies).
- **Группы:** шаблоны используют `include-all: true` + `include-all-proxies: true`, чтобы в группы попадали и провайдеры, и root proxies из `user_proxies/`; в Area добавлены `SG_HIDDEN` и `exclude-filter: *exclude_ru`.
- **Миграция:** старые шаблоны без секции `proxies:` и с `use: *providers_list` один раз автоматически мигрируются `entrypoint.d/010-migrate-config.sh` при старте (chain-шаблону добавляется только `proxies:`, его `use:` не трогаются).

Загрузка шаблона:

```bash
/tool fetch url="https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/stargate-lite.yaml" dst-path="/usb1/docker_configs/meowkrotik/template/stargate-lite.yaml"
/container envs add list=MEOW key=CONFIG value="stargate-lite.yaml"
/container stop [find name="meow"]
/container start [find name="meow"]
```

Перед использованием шаблонов прочитайте [«Отличия от mihomo»](#отличия-от-mihomo-важно) и [LIMITATIONS.md](LIMITATIONS.md).

## Сборка образа

```bash
docker build --build-arg MEOW_VERSION=v0.34.1 -t meowkrotik .
```

- `MEOW_VERSION` — конкретный тег meow-rs; у `v0.34.0` релизные ассеты не собраны, актуальный тег — `v0.34.1`. Без аргумента (`latest`) сборка не пройдёт; актуальный тег для CI подставляет workflow через `gh api`.
- Все три архитектуры собираются скачиванием готового статического musl-бинарника; компиляции в Dockerfile нет. `--platform linux/arm/v7` нужен для 32-битных ARM-роутеров.
- Публикация: Actions → **Docker meow** → Run workflow (GHCR, аттестация, мультиарх-манифест).

## Отличия от mihomo (важно)

Проверено на **meow-rs v0.34.1**. Полное описание — в [LIMITATIONS.md](LIMITATIONS.md). Главное, что влияет на конфиги:

- **Правила строгие по умолчанию:** неразрешённый `RULE-SET`, неизвестный тип правила, битая строка или пустой доменный payload — ошибка загрузки. `strict: false` возвращает мягкий режим; `strict: true` делает строгими и остальные секции.
- **`include-all` уже, чем в mihomo:** он включает только провайдеров, root proxies требует `include-all-proxies: true`. Фильтры `filter`/`exclude-filter`/`exclude-type` к root proxies не применяются, а `empty-fallback` meow-rs не поддерживает (предупреждение и пропуск).
- **`override:` провайдеров типизирован:** ошибка типа отбрасывает провайдера; `udp-over-tcp`, `proxy-name`, `override-expr` не поддерживаются.
- **TUN только секцией `tun:`** (не `listeners: - type: tun`); транзитный LAN-трафик заворачивается лишь в fake-ip-диапазон, `auto-redirect` отсутствует. `IN-NAME` для TUN — всегда `meow-tun`.
- **Прозрачный перехват делает entrypoint:** TCP — nat DNAT (нужен conntrack, сокет не `IP_TRANSPARENT`), UDP — mangle TPROXY. Слушатель привязан к адресу контейнера; IPv4 по умолчанию, `TPROXY_DUAL_STACK=1` добавляет UDP/6, TCP/6 не перехватывается.
- **DNS:** `sdns://` — жёсткая ошибка; `quic://` (DoQ) работает в full-сборке, но с прокси-тегом требует IP-литерал; `default-nameserver` — только IP-литерал или `system` (у IP-литерала транспорт учитывается); `hosts` — только на верхнем уровне; `dns.hosts`, `cache-algorithm`, `fake-ip-ttl` не работают; `#PROXY` на шифрованном upstream — это SNI, через прокси задаётся `?proxy=`.
- **Геоданные:** `GEOIP` только по ISO-кодам; нестандартные категории `GEOIP`/`GEOSITE` без подходящей базы загружаются, но не срабатывают. Базы качаются только под ссылки конфига; `geodata-mode`/`geodata-loader`/`geoip-matcher`/`geosite-matcher` игнорируются, `geox-url` читается как алиас `geodata.url.*`, `geo-auto-update`/`geo-update-interval` — алиасы `geodata.auto-update*`.
- **Протоколы:** нет SSH, ShadowsocksR, TrustTunnel; Snell только v3–v6; VLESS — только `xtls-rprx-vision` на TCP с TLS/REALITY; TUIC — только v5 (v4 `token` — ошибка). WireGuard, AnyTLS, Tailscale/Headscale, входящие Shadowsocks/VLESS Vision/AnyTLS/WireGuard/Tailscale и TUIC v5 есть в full-сборке.
- **YAML:** дубликат ключа — ошибка разбора; числоподобный `password` без кавычек (`password: 000000`) отбрасывает узел.
- **Группы:** `relay` только со статическим списком из 2+ узлов, без `use:`/`include-all`/фильтров и проверки живости; UDP через relay — только с одним прокси-звеном. `select`/`relay` не запускают health-check.
- **Панель и API:** без `secret` API отвечает 401 всем, кроме loopback (`skip-auth-prefixes` это не отменяет); в образе секрет генерируется сам. `PUT /configs` — холодная перезагрузка и не пересоздаёт слушатели; `PATCH /configs` меняет `mode`, `log-level`, `routing-mark`, `interface-name`, `global-ua`, `tun:`, `tcp-concurrent`, `find-process-mode` и `keep-alive-*`. `POST /upgrade`, `/restart`, `/configs/geo` отвечают 404; `/storage/{key}` и `PATCH /rules/disable` работают.
- **VETH/multi-WAN:** узел `direct` поддерживает `interface-name`, `ip-version`, `routing-mark`, но ядро называет все такие узлы `DIRECT` — выбирать интерфейс можно только фильтром на уровне провайдера или отдельным провайдером, «из коробки» multi-WAN не работает.
- **Журналы `logbook` и `traffic-ledger`** выключены во всех шаблонах, чтобы не писать на флеш; включаются удалением `enable: false`.

## Диагностика

1. Включите логирование: `/container set [find name="meow"] logging=yes`, смотрите `/log print`.
2. `ERROR: Config not found!` — проверьте `CONFIG` и наличие файла в `template/`.
3. Ошибка разбора: meow-rs указывает строку и причину; проверяйте без запуска через `cmd="-t"` (или `docker run --rm <образ> -t`).
4. Пустая подписка (`count=0`): тело не разобралось ни как YAML, ни как список ссылок — проверьте формат ответа панели и предупреждения ядра.
5. Шаблоны сохраняйте в **UTF-8 без BOM** — BOM ломает парсинг.
6. Переменные и шаблоны применяются только после перезапуска контейнера.

## Дополнительная справка

- [Шаблоны конфигурации](TEMPLATES.md)
- [Ограничения meow-rs](LIMITATIONS.md)
- [meow-rs](https://github.com/meow-rs/meow-rs)
- [Оригинальный контейнер mihomo-mikrotik](https://hub.docker.com/r/wiktorbgu/mihomo-mikrotik)
- [Документация mihomo](https://wiki.metacubex.one/)
- [Фильтр подписок fumox](https://github.com/Viktor45/fumox)

Лицензия — [MIT](LICENSE).
