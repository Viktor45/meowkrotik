<!-- TOC -->
- [Ограничения meow-rs по сравнению с mihomo](#ограничения-meow-rs-по-сравнению-с-mihomo)
  - [Как устроены расхождения](#как-устроены-расхождения)
  - [Подписки и прокси](#подписки-и-прокси)
  - [TUN и tproxy](#tun-и-tproxy)
  - [DNS](#dns)
  - [Правила маршрутизации](#правила-маршрутизации)
  - [Прокси-группы](#прокси-группы)
  - [Провайдеры](#провайдеры)
  - [Геоданные](#геоданные)
  - [Сниффер](#сниффер)
  - [Модули, скрипты и MITM](#модули-скрипты-и-mitm)
  - [Панель и REST API](#панель-и-rest-api)
  - [Ограничения контейнера meowkrotik](#ограничения-контейнера-meowkrotik)
  - [Источники](#источники)
<!-- TOC -->

# Ограничения meow-rs по сравнению с mihomo

Только существенные отличия и ограничения meow-rs (проверено на **v0.34.2**). Краткая сводка — в [README.md](README.md#отличия-от-mihomo-важно).

## Как устроены расхождения

- **Класс A — жёсткая ошибка:** конфиг не загружается.
- **Класс B — предупреждение и пропуск:** конфиг грузится, но объект или правило не работает.
- **Правила строгие по умолчанию:** без ключа `strict` неразрешённый `RULE-SET`, неизвестный тип правила, битая строка правила и пустой доменный payload останавливают загрузку. `strict: false` возвращает мягкий режим. `strict: true` превращает пропуски класса B в остальных секциях (прокси, группы, провайдеры, DNS) в ошибки.

## Подписки и прокси

- **Форматы подписки:** Clash YAML, список шэринг-ссылок и base64 поддерживаются. Схемы: `ss`, `vmess`, `vless`, `trojan`, `hysteria2`/`hy2`, `anytls`, `tuic`; `ssr://` и остальные пропускаются с предупреждением. YAML и URI-ссылки в одном payload не смешиваются: если тело разобралось как YAML, ссылки не читаются. Тело без годных ссылок оставляет провайдер на предыдущей генерации.
- **`SRV<n>`:** одна переменная — либо потоковый YAML-прокси, либо шэринг-ссылка (провайдер `SRVLINKS`, включая `tuic://`). Base64-пачка в `SRV<n>` не распознаётся — для неё нужна `SUB<n>`.
- **TUIC:** поддерживается только v5 (`uuid` + `password`), в том числе `tuic://` в подписках и `SRV<n>`; v4 (`token`) — жёсткая ошибка. `udp-over-stream: true` требует `udp-over-stream-version: 2`. Неподдерживаемые TLS-опции (`ech-opts` enabled, `fingerprint`, `name-cert-verify`, `certificate`/`private-key`) — жёсткая ошибка; tuning-ключи предупреждаются и игнорируются.
- **Tailscale/Headscale:** `type: tailscale` (outbound, `inbound: true` или `listeners: type: tailscale`, правило `TAILSCALE`, DNS `ts://`) работает в full-сборке. Состояние хранится в `tailscale/*.json` в рабочей папке; вход — по `auth-key`, OAuth или интерактивному `AuthURL`.
- **Неподдерживаемые протоколы:** SSH, ShadowsocksR, TrustTunnel (нет в релизной сборке), Snell v1/v2 (только v3–v6). Входящие Shadowsocks, VLESS Vision (`type: vless`), WireGuard, AnyTLS и Tailscale есть в full-сборке.
- **VLESS:** `flow: xtls-rprx-vision` — только на TCP с TLS/REALITY (узел с `encryption` допускает также grpc/h2); `xtls-rprx-direct`/`xtls-rprx-splice` и остальные значения flow отбрасываются. Непустой `encryption` допустим только `none` или `mlkem768x25519plus...`. `tls: false` без внешнего шифрования даёт предупреждение. `mux` поддерживается (Mux.Cool; sing-mux несовместим с Vision, UDP с Vision идёт через Mux.Cool-подпоток).
- **VLESS XHTTP:** с v0.34.2 `network: xhttp` поддерживает режимы `stream-one`/`stream-up`/`packet-up` и HTTP/3 (`alpn: [h3]`). Нереализованные wire-опции `xhttp-opts` (`download-settings`, нестандартное размещение session/seq, `h2-params`, ненулевой `uplink-chunk-size` и т.п.) — жёсткая ошибка, а не молчаливый пропуск.
- **SOCKS5/HTTP:** `socks5` с `udp: true` работает; UDP через `dialer-proxy` — только если передний узел или группа умеет UDP, иначе `NotSupported` (fail-closed). `username` без `password` у `socks5`/`http` — жёсткая ошибка; у исходящего `http` только Basic-аутентификация и нет UDP (CONNECT только TCP).
- **YAML:** дубликат ключа — жёсткая ошибка разбора (и в конфиге, и в payload провайдера). Числоподобный `password` без кавычек (`password: 000000`) разбирается как число, и узел отбрасывается с предупреждением `missing password`; заключайте значение в кавычки. Цепочки merge-ключей `<<:` раскрываются.
- **Изменения транспорта:** `direct` и любой leaf-узел поддерживают `interface-name`, `ip-version`, `routing-mark`; `routing-mark` на не-Linux пропускается. Серверное имя назначения проверяется строже: невалидные имена и raw не-ASCII в HTTP CONNECT/SOCKS5 отклоняются (400 / `0x01`).

### direct и multi-WAN

Поля `interface-name`, `ip-version` и `routing-mark` у `type: direct` применяются, и **с v0.34.2 узел сохраняет собственное имя из payload** (раньше ядро называло любой direct-узел `DIRECT`, из-за чего два узла сливались в один член группы, а групповой `filter:` по интерфейсу давал пустую группу). Проверено на v0.34.2: узлы `eth1`/`eth2` видны в `GET /proxies` и в группах под своими именами, групповой `filter: eth1` оставляет ровно один член, а `interface-name` привязывает сокет к интерфейсу (несуществующий интерфейс даёт `No such device` и 502).

Поэтому multi-WAN через inline-провайдер `VETH` работает штатно: entrypoint генерирует по узлу на каждый дополнительный интерфейс (`name: <iface>`, `interface-name`, `routing-mark`, своя таблица маршрутизации и `GATEWAY_<IFACE>`). Ограничения:

- имена переменных `GATEWAY_<IFACE>` регистрозависимы (`GATEWAY_eth1`, не `GATEWAY_ETH1`) — при несовпадении молча берётся основной шлюз и в таблице интерфейса не окажется маршрута по умолчанию;
- фильтры групп не действуют на root proxies из `include-all-proxies` — интерфейсный `filter:` работает только по узлам провайдера;
- встроенный `DIRECT` идёт через основную таблицу, поэтому для трафика, который должен уйти в конкретный интерфейс, нужен явный выбор узла `VETH`.

## TUN и tproxy

| Что | Поведение meow-rs |
| :--- | :--- |
| Формат TUN | Секция верхнего уровня `tun:`, не `listeners: - type: tun`. Плоская запись именованного `type: tun` ядром принимается, но в этом образе не используется; `enable`/вложенный `tun:`/`port`/`listen` и сочетание с `tun.enable: true` — жёсткая ошибка |
| Адреса TUN | `inet4-address` — строка или список (берётся первый); `inet6-address` учитывается только с `auto-route: global` |
| `auto-route` | `true`/`global` заворачивают в TUN трафик самого контейнера, `fake-ip` сужает захват до fake-ip-диапазона; транзитный LAN-трафик с роутера доступен только через fake-ip. `auto-redirect` не поддерживается |
| `stack` | `system` на Linux завершает TCP в ядре (нужен префикс `/31` или шире); остальные значения уходят в lwIP |
| Имя входа | Для `IN-NAME` TUN-вход всегда `meow-tun`; `device` на это не влияет |
| Требования | root/`CAP_NET_ADMIN`; для доменных правил и транзитного LAN-трафика нужен DNS в режиме `fake-ip` |
| `route-exclude-address`, `udp-timeout` | Работают на Linux; непустые исключения отклоняются при ручных маршрутах, global scope не на Linux и при пересечении с подсетями устройства или fake-ip |
| Неизвестные ключи TUN | `auto-redirect`, `auto-detect-interface`, `endpoint-independent-nat`, `mtu-v6`, `route-address`, `include-uid`/`exclude-uid`, `disable-icmp-forwarding` предупреждаются и игнорируются |
| `tproxy-port` | На Linux — настоящий TCP TPROXY-вход (`firewall: false`, `transparent: true`), правила ставит пользователь; UDP на этот порт не обрабатывается. Образ использует явный `listeners: type: tproxy`, а не `tproxy-port` |
| `udp: true` у tproxy | Требует `firewall: false` — ядро само не ставит правила UDP TPROXY |
| Верхнеуровневый `iptables:` | Игнорируется с предупреждением; правила ставит entrypoint |
| `redir-port` | Ядро поддерживает TCP REDIRECT, но entrypoint этого образа правила для него не настраивает |
| Кто ставит правила | Ядро правил не создаёт. Entrypoint ставит TCP через nat DNAT (сокет не `IP_TRANSPARENT`, исходный адрес восстанавливается через `SO_ORIGINAL_DST`, нужен conntrack-NAT) и UDP через mangle TPROXY с fwmark и policy routing. Слушатель привязан к адресу контейнера: поток на `127.0.0.1` не примет |
| IPv6 | По умолчанию только IPv4. `TPROXY_DUAL_STACK=1` переводит слушатель на `::` и добавляет UDP/6 TPROXY-правила; TCP-v6 не перехватывается ни в одном режиме |

## DNS

- **DoQ:** `quic://` работает в full-сборке (RFC 9250); `sdns://` — жёсткая ошибка. С прокси-тегом (`?proxy=`) `quic://` и `?h3=` требуют IP-литерал в адресе сервера.
- **`default-nameserver`:** только IP-литерал или `system`. Имя хоста (`tls://dns.google`, `udp://dns.google`) — жёсткая ошибка. У IP-литерала транспорт и порт учитываются (`tls://8.8.8.8:853` — DoT, `https://.../dns-query` — DoH, `tcp://...`, `udp://...`). Недоступный bootstrap — жёсткая ошибка загрузки (таймаут 3 с). Зашифрованный upstream с именем хоста без `default-nameserver` вне `respect-rules` грузится с предупреждением и bootstrap через системный DNS.
- **`system`:** работает (`system`, `system://`, `dhcp://system`) во всех DNS-списках и policy-ключах. `system#PROXY`, `system?proxy=`, `system://host`, `dhcp://<iface>` — жёсткие ошибки.
- **Прокси для DNS:** у зашифрованных upstream тег прокси задаётся `?proxy=NAME`; `#PROXY` на `tls://`/`https://` — это SNI (предупреждение). У plain-серверов `udp://host#PROXY` работает и резолвит имя удалённо через прокси.
- **`hosts`:** только верхнеуровневый ключ; `dns.hosts` предупреждается и игнорируется. Поддерживаются IP, доменные алиасы и `*.`/`+.`; невалидное значение — жёсткая ошибка. `dns.use-hosts` управляет применением.
- **`nameserver-policy`:** ключи применяются в порядке документа; матч политики по умолчанию терминален (`nameserver-policy-exclusive: true`), `false` возвращает прежнее поведение. Запись без валидного URL — жёсткая ошибка. `rule-set:` работает для `domain`/`classical`; `ipcidr` или отсутствующий провайдер — жёсткая ошибка; `geosite:` без базы пропускается.
- **`fallback-filter`:** срабатывает и на отравленных ответах; `fallback-filter.geoip: true` без MMDB — предупреждение и отключённый гейт.
- **`respect-rules`:** требует непустой `proxy-server-nameserver` (иначе жёсткая ошибка), а для upstream с именем хоста — ещё и `default-nameserver`. В образе подключается только при заданном `DNS_PROXY_SERVER_NAMESERVER`.
- **Fake-IP:** `.0` (network), `.1`–`.3` и broadcast зарезервированы; первый выдаваемый адрес — network+4. Если задан только IPv4-диапазон, на запрос AAAA возвращается пустой NOERROR. `store-fake-ip` пишет JSON `fakeip-v4.json`/`fakeip-v6.json` в рабочую папку; формат несовместим с mihomo — миграции базы нет.
- **Игнорируются:** `cache-algorithm`, `fake-ip-ttl`, `dns.hosts`. `dns.ipv6`, `prefer-h3` и `direct-nameserver` с `direct-nameserver-follow-policy` работают. `fake-ip-filter` принимает импорты `rule-set:имя` и `geosite:имя` (провайдер `rule-set:` — только `domain`/`classical`, иначе ошибка/предупреждение). `fake-ip-filter-mode: rule` реализован с v0.34.2 (упорядоченные правила с действиями `fake-ip`/`real-ip` для `DOMAIN*`, `GEOSITE`, `RULE-SET`, `MATCH`; неизвестный режим теперь ошибка загрузки). Неудачная привязка `dns.listen` или plain-TCP `external-controller` завершает процесс с ошибкой.

## Правила маршрутизации

- **Строгий допуск:** неразрешённый `RULE-SET` (включая внутри `AND`/`OR`/`NOT`), неизвестный тип правила, битая строка и пустой доменный payload — жёсткая ошибка без `strict`; `strict: false` возвращает предупреждения. Непустые «мёртвые» доменные записи (`a..b`, точки по краям, `*`/`+` в `DOMAIN`, `+.x.com` в `DOMAIN-WILDCARD`, `..` в `DOMAIN-KEYWORD`) предупреждают, а в `strict: true` останавливают загрузку.
- **`IN-TYPE`:** неизвестное значение — жёсткая ошибка. **`SUB-RULE`:** цикл, ссылка на несуществующий блок или лишние поля — жёсткая ошибка.
- **GEOIP:** только ISO-коды стран через `Country.mmdb`. Нестандартные категории (akamai, amazon, fastly, oracle, cloudflare, google и т.п.) загружаются, но никогда не срабатывают — заменяйте ipcidr-провайдерами. **Правило `GEOIP` без `Country.mmdb` — жёсткая ошибка загрузки** (ядро не стартует), а не молчаливый пропуск.
- **GEOSITE:** поддерживаются `.mrs` и V2Ray `.dat`. В стандартной базе MetaCubeX нет категорий `domains`/`other`/`politic`; с ней правило молча не срабатывает. Нужна кастомная база через `geox-url` (в Full — ZKEEN) или `geodata.url`. Отсутствующая база geosite не фатальна: ядро предупреждает и вычёркивает такие правила из индекса (`rule can never match`), то есть они не заработают до перезапуска с уже скачанной базой.
- **IP-ASN:** без `GeoLite2-ASN.mmdb`/`ASN.mmdb` правило отбрасывается с предупреждением.
- **`PROCESS-NAME`:** работает через netlink/libproc, но на роутере поиск процесса лучше выключать (`FIND_PROCESS_MODE=off`).
- **Счётчики:** `/rules` отдаёт реальный `hitCount`/`hitAt`, но `missCount` всегда `0`; внутренние ноги `AND`/`OR` и UDP-пробы не считаются.

## Прокси-группы

- **`relay`:** только явный список `proxies:` из двух и более узлов. `use:`, `include-all*`, `filter`/`exclude-*`, `url`/`interval`/`lazy`/`tolerance` не работают; один узел или пустой список — группа отбрасывается. UDP через relay — только при одном прокси-звене (DIRECT разрешён). `hysteria2` — только первым звеном. Узлы `ss` с внешними SIP003-плагинами (`gost-plugin`, `shadow-tls`, `restls`, `jls`) не могут завершать цепочку. Мультиплексирование на звеньях не работает. Звено-группа разрешена.
- **`include-all`:** `include-all` и `include-all-providers` включают только участников proxy-providers; root proxies включаются ключом `include-all-proxies: true`. **Фильтры `filter`/`exclude-filter`/`exclude-type` к root proxies не применяются** — только к провайдерам.
- **`empty-fallback`:** не поддерживается (предупреждение и игнор); пустой fallback не подставляется.
- **`load-balance`:** неизвестный `strategy` отбрасывает группу с предупреждением; допустимы `round-robin` и `consistent-hashing` (последний использует фиксированный FNV-1a-64).
- **Проверка живости:** `url`/`interval`/`lazy`/`tolerance`/`expected-status` у `select` и `relay` предупреждаются, цикл проверок не запускается. Верхнеуровневый `health-check-lazy` (по умолчанию `true`) задаёт `lazy` для `url-test`/`fallback`/`load-balance`, если он не указан явно; при `lazy: true` первый опрос запускается при первом реальном трафике. Если все прокси мертвы — `NoProxyAvailable` сразу.
- **Ошибки:** одинаковые имена групп и циклические ссылки — жёсткая ошибка; одинаковые имена прокси — побеждает последнее объявление. `store-selected` хранится в JSON (`selector-cache.json`), а не в BoltDB `cache.db`; переносить базу выбора между ядрами нельзя.

## Провайдеры

- **`type: inline`:** поддерживается с `payload:`; `interval:` указывать нельзя — провайдер будет пропущен. `PUT /providers/proxies/{name}` для него — no-op. В образе inline-провайдером собирается `VETH`.
- **`type: file`:** для перечитывания файла нужен `interval:`; без него нужен ручной `PUT /providers/proxies/{name}`. `path` обязан находиться внутри рабочей папки.
- **`health-check`:** блок провайдера опрашивает участников по таймеру; `lazy: true` (по умолчанию, если не указан иначе) пропускает периодический опрос, пока провайдер не нужен; стартовый и при смене участников остаются.
- **`override:`:** применяется полный набор (booleans, `routing-mark`, строки, `dialer-proxy`), но типы строгие — неверный тип отбрасывает провайдера. `exclude-filter` и `exclude-type` внутри `override:` не поддерживаются — ставьте на уровне провайдера. `udp-over-tcp`, `proxy-name`, `override-expr` и неизвестные ключи предупреждаются и пропускаются. Ключ, которого не знает тип узла, даёт предупреждение на каждый узел. `dialer-proxy` на `type: direct` отбрасывает узел.
- **`dialer-proxy` на узлах провайдера:** имя разрешается по статическим прокси и группам; на другие узлы провайдеров ссылаться нельзя. Динамическая цепочка через состав групп ограничена 16 прыжками.
- **Загрузка:** HTTP-провайдер не блокирует старт — подписка докачивается в фоне. Битый удалённый payload (http-провайдер, подписка, кэш) не роняет старт даже в `strict: true`: провайдер остаётся пустым и ретраится; ошибки в `file:`/`inline:` и самом конфиге фатальны. `meow -t` проверяет и `file:`-провайдеры.
- **Rule-providers:** `interval` у `file:` игнорируется (файл читается один раз), у `inline:` указание `interval` ломает провайдер, у `http:` работает. Форматы `.mrs`, YAML и текстовый определяются автоматически.
- **`subscriptionInfo`:** HTTP-провайдер отдаёт расход и срок из `subscription-userinfo`, как mihomo.

## Геоданные

- **Reference-driven:** скачивается только то, на что конфиг ссылается (`GEOIP`, `GEOSITE`, `IP-ASN`, `geosite:` в policy, geoip-гейт fallback). Без ссылок не скачивается ничего.
- **Ключи:** `geodata.proxy` задаёт egress для загрузки; без ключа ядро качает базы **через первую прокси-группу** (`SELECTOR`), которая при первом старте пуста или недоступна — поэтому в Full стоит `proxy: DIRECT`. `geox-url` — алиас `geodata.url.*`, но `geox-url.geoip` игнорируется (GEOIP только MMDB); `geo-auto-update` и `geo-update-interval` — алиасы `geodata.auto-update*`. `geodata-mode`, `geodata-loader`, `geoip-matcher`, `geosite-matcher` игнорируются с предупреждением.
- **Автообновление:** тик `geodata.auto-update` обновляет только ASN и geosite; `Country.mmdb` тиком не обновляется — качается только при отсутствии файла.
- **Ошибки загрузки:** неудачное скачивание `Country.mmdb` при наличии правила `GEOIP` — жёсткая ошибка, ядро не стартует (оборванный архив тоже считается неудачей); проверка `meow -t` этого не ловит — база нужна только при реальном старте. Неудачное скачивание geosite не фатально: правила `GEOSITE` вычёркиваются из индекса до следующего старта. Обходной путь для Full — положить `Country.mmdb` в рабочую папку заранее.

## Сниффер

- `sniffer.sniff.QUIC` извлекает SNI только в TUN-UDP-потоках; в tproxy-режиме UDP не сниффится. `TLS` и `HTTP` работают.
- `force-dns-mapping` принимается и игнорируется (DNS-маппинг применяется всегда).
- `override-destination` работает.

## Модули, скрипты и MITM

- **Full-сборка:** поддерживаются Surge-модули (`module` — упорядоченный массив HTTP(S)-URL `.sgmodule`, обновление раз в 24 часа), декларации `script`, `mitm` (TLS-терминация и перезапись заголовков) и HTTP Capture. На Linux скрипты исполняет QuickJS-NG.
- **MITM:** требуется действующий `mitm.ca-p12` (Base64 PKCS#12) и `ca-passphrase`; без валидного CA конфиг не загрузится. `script` без `mitm` загружается, но HTTPS-хуки не работают.
- **Модули:** качаются по HTTP(S); при `-t`/оффлайн-проверке незакэшированные модули пропускаются с предупреждением. Правила модулей идут перед правилами профиля в порядке URL.
- **Скрипты:** только HTTP/1.1; тело буферизуется (`requires-body`), `max-size` — до 10 МиБ на Linux, общий бюджет буферов — 128 МиБ; таймаут по умолчанию 5 с (до 120 с), активное исполнение — до 30 с на хук; `$persistentStore` — до 4 МиБ, `$httpClient` — до 16 запросов на сессию. На Linux отсутствует `Atomics`.
- **HTTP Capture:** выключен по умолчанию, требует непустой `secret`; сессии живут в памяти, на диск сохраняются только явно (`/capture/{id}/save`, хранятся 5 последних архивов).

## Панель и REST API

- **Без `secret` API закрыт:** при пустом `secret` ядро отвечает `401 Unauthorized` всем клиентам, кроме loopback. Панель zashboard ходит в API из браузера, поэтому с пустым секретом не работает. `skip-auth-prefixes` секрет не отменяет (с пустым `secret` — 401 для не-loopback, с непустым — 401 и для loopback без заголовка). В образе `UI_SECRET` генерируется в `.ui-secret` и печатается в лог.
- **`external-ui-url`:** релизная сборка ядра умеет скачивать панель в пустую папку, но в этом образе скачивание не используется — zashboard запечён, а вручную распакованная панель не перезаписывается.
- **Скрытые кнопки:** `POST /upgrade`, `/restart`, `/configs/geo`, `/upgrade/geo` отвечают 404. `POST /upgrade/ui` существует (400 без настроенного `external-ui`), но кнопка «Обновить панель» скрыта патчем capability-флагов (`dashboardUpgrade:!1`), как и опрос GitHub об обновлениях ядра. `PATCH /rules/disable` и `/storage/{key}` работают.
- **`PUT /configs`:** холодная перезагрузка — соединения в полёте обрываются, слушатели `listeners:` на лету не заменяются. Сырой YAML в теле — 400 (нужен base64).
- **`PATCH /configs`:** поддерживает `mode`, `log-level`, `routing-mark`, `interface-name`, `global-ua`, `tun:` (перезапуск TUN; отсутствие `enable` сохраняет состояние, ошибка старта TUN — 500), `tcp-concurrent`, `find-process-mode` и `keep-alive-*`. Порты, `allow-lan`, `bind-address`, `ipv6`, `sniffing`, `skip-auth-prefixes`, `global-client-fingerprint`, `profile:` и `ntp:` не меняются.
- **`GET /configs`:** возвращает вычисленные поля, включая значения по умолчанию (`0`/`false`), без `null`; не заданные опциональные секции опускаются.
- **Дополнительные эндпоинты meow-rs:** `/metrics`, `/statistics`, `/api/subscriptions`, `/api/proxy-groups`, `/rules`, `/listeners`, `/logbook`, `/traffic/ledger`, `/connections/{id}`, `/scripts`, `/scripts/logs`, `/capture*`, `/tailscale*`, `/dns/query`, `/cache/*`; панели mihomo их не знают.

## Ограничения контейнера meowkrotik

- **Нужен хотя бы один источник прокси:** `SUB<n>`, `SRV<n>` или файл в `user_proxies/`. Иначе секция провайдеров пуста и ядро отказывается загружать конфиг.
- **`user_proxies/`:** файлы с `dialer-proxy` и их цели (рекурсивно) переносятся в root `proxies:`; в таком файле допустима только верхнеуровневая секция `proxies:`, иначе контейнер завершается с ошибкой. Остальные файлы становятся провайдерами `USER_PROXY_<имя>`. Root proxies попадают в группы через `include-all-proxies: true`, но фильтры групп к ним не применяются.
- **Конфиг пересобирается при каждом старте** через `envsubst`; переменные и шаблоны применяются только после перезапуска. Файл перезаписывается только при изменении содержимого. Старые шаблоны с `use: *providers_list` один раз мигрируются на `include-all` + `include-all-proxies` (chain-шаблону добавляется только секция `proxies:`).
- **Журналы выключены в шаблонах:** `logbook` и `traffic-ledger` пишут SQLite на флеш, поэтому все шаблоны и `default_config.yaml` задают `enable: false`; `GET /logbook` и `GET /traffic/ledger` отвечают `enabled: false`. Удалите ключ, если история нужна. `/connections`, `/statistics`, `/metrics` работают в памяти и от журналов не зависят.
- **Перехват только для трафика, направленного на контейнер.** Клиенты должны использовать адрес контейнера как шлюз и DNS.
- **Порт tproxy 15123 виден с адреса контейнера:** прямые подключения к нему отбиваются проверкой исходного адреса, UDP режется правилами; использовать контейнер как открытый прокси нельзя.
- **IPv6 по умолчанию только IPv4:** `TPROXY_DUAL_STACK=1` добавляет UDP/6; TCP/6 остаётся на обычной маршрутизации.
- **Пустая переменная в шаблоне:** `envsubst` подставит пустую строку, поэтому каждая переменная шаблона должна иметь значение по умолчанию в Dockerfile или выставляться entrypoint/скриптом.

## Источники

- [Миграционный документ meow-rs](https://github.com/meow-rs/meow-rs/blob/main/docs/migration-from-go-mihomo.md)
- [TUN в meow-rs](https://github.com/meow-rs/meow-rs/blob/main/docs/tun.md)
- [Совместимость API с mihomo](https://github.com/meow-rs/meow-rs/blob/main/docs/mihomo-api-compatibility.md)
- [Политика расхождений (ADR-0002)](https://github.com/meow-rs/meow-rs/blob/main/docs/adr/0002-upstream-divergence-policy.md)
- [Surge-модули и скрипты](https://github.com/meow-rs/meow-rs/blob/main/docs/specs/surge-modules.md)
- [TUIC v5](https://github.com/meow-rs/meow-rs/blob/main/docs/tuic.md)
- [Tailscale/Headscale](https://github.com/meow-rs/meow-rs/blob/main/docs/specs/tailscale.md)
- [Документация mihomo](https://wiki.metacubex.one/)
