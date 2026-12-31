# syntax=docker/dockerfile:1
#
# Образ meow-rs в контейнере wiktorbgu/mihomo-mikrotik: тот же entrypoint.sh и
# модель envsubst-шаблонов, бинарник meow-rs алиасится как mihomo
# ===========================================================================================

ARG MEOW_VERSION=latest

# ---- Stage 1: получение бинарника meow-rs -------------------------------------------------

FROM --platform=$BUILDPLATFORM alpine:latest AS meow
ARG MEOW_VERSION
ARG TARGETARCH
ARG TARGETVARIANT

# Скачивание идёт на BUILDPLATFORM: бинарник не исполняется, QEMU не нужен
# Все три релиза статические musl; armv7 — musleabihf (динамический gnueabihf
# требует GLIBC_2.28, отсутствующего в Alpine gcompat)
# MEOW_VERSION — конкретный тег: архивы лежат по постоянным URL, API не нужен
# fetch(): у busybox wget нет --retry, поэтому цикл попыток. Крупный архив
# (11 МБ) на длинном TLS-соединении обрывается ("connection closed prematurely"),
# поэтому попытки возобновляются (-c), а целостность проверяется $3 — оборванный
# файл не должен молча уйти в образ
RUN set -eux; \
    fetch() { \
        i=0; \
        while :; do \
            if wget -c -q -T 30 -O "$2" "$1"; then \
                if [ -z "${3:-}" ] || sh -c "$3"; then return 0; fi; \
                rm -f "$2"; \
            fi; \
            i=$((i+1)); \
            if [ "$i" -ge 5 ]; then return 1; fi; \
            sleep 5; \
        done; \
    }; \
    case "${TARGETARCH:-amd64}" in \
        amd64) target=x86_64-unknown-linux-musl ;; \
        arm64) target=aarch64-unknown-linux-musl ;; \
        arm) \
            case "${TARGETVARIANT:-v7}" in \
                v7) target=armv7-unknown-linux-musleabihf ;; \
                *) echo "unsupported TARGETVARIANT: ${TARGETVARIANT}" >&2; exit 1 ;; \
            esac ;; \
        *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    [ "$MEOW_VERSION" != "latest" ] \
        || { echo "MEOW_VERSION=latest must be resolved by the CI workflow; pin a release tag" >&2; exit 1; }; \
    asset_url="https://github.com/meow-rs/meow-rs/releases/download/${MEOW_VERSION}/meow-${MEOW_VERSION}-${target}.tar.gz"; \
    echo "fetching $asset_url"; \
    fetch "$asset_url" /tmp/meow.tar.gz 'tar -tzf /tmp/meow.tar.gz >/dev/null 2>&1' \
        || { echo "download failed after 5 attempts" >&2; exit 1; }; \
    mkdir -p /tmp/meow-extract; \
    tar -xzf /tmp/meow.tar.gz -C /tmp/meow-extract; \
    binary=$(find /tmp/meow-extract -type f -name meow -print -quit); \
    [ -n "$binary" ] || { echo "meow binary not found in the release archive" >&2; exit 1; }; \
    install -m 0755 "$binary" /usr/local/bin/meow; \
    rm -rf /tmp/meow.tar.gz /tmp/meow-extract

# ---- Stage 2: панель zashboard -------------------------------------------------------------

FROM --platform=$BUILDPLATFORM alpine:latest AS panel

# dist-no-fonts.zip распаковывается busybox-инструментами без apk add. Верхний
# каталог dist/ zip'а срезается: external_ui ищет index.html в корне
# /zui -> /etc/mihomo/zui (external-ui), /opt/zui.tar.gz -> запасной архив ВНЕ
# /etc/mihomo: RouterOS монтирует туда workdir и затеняет запечённую панель
# sed отключает capability-флаги meow-нереализованных кнопок (404 на /upgrade*,
# /restart, /configs/geo, /storage). Проверка grep ниже ломает сборку, если
# апстрим изменил карту и патч перестал применяться
RUN set -eux; \
    fetch() { \
        i=0; \
        while :; do \
            if wget -c -q -T 30 -O "$2" "$1"; then \
                if [ -z "${3:-}" ] || sh -c "$3"; then return 0; fi; \
                rm -f "$2"; \
            fi; \
            i=$((i+1)); \
            if [ "$i" -ge 5 ]; then return 1; fi; \
            sleep 5; \
        done; \
    }; \
    fetch https://github.com/Zephyruso/zashboard/releases/latest/download/dist-no-fonts.zip /tmp/zui.zip \
        'unzip -l /tmp/zui.zip >/dev/null 2>&1' \
        || { echo "panel download failed after 5 attempts" >&2; exit 1; }; \
    mkdir -p /tmp/zui-src; \
    unzip -q /tmp/zui.zip -d /tmp/zui-src; \
    if [ -d /tmp/zui-src/dist ]; then src=/tmp/zui-src/dist; else src=/tmp/zui-src; fi; \
    mkdir -p /zui /opt; \
    cp -a "$src/." /zui/; \
    sed -E -i \
        -e 's/coreUpgrade:[a-zA-Z_$][a-zA-Z0-9_$]*,/coreUpgrade:!1,/' \
        -e 's/coreRestart:[a-zA-Z_$][a-zA-Z0-9_$]*,/coreRestart:!1,/' \
        -e 's/dashboardUpgrade:[a-zA-Z_$][a-zA-Z0-9_$]*,/dashboardUpgrade:!1,/' \
        -e 's/updateGeoDatabase:[a-zA-Z_$][a-zA-Z0-9_$]*,/updateGeoDatabase:!1,/' \
        -e 's/syncSettings:[a-zA-Z_$][a-zA-Z0-9_$]*,/syncSettings:!1,/' \
        -e 's/coreUpdateCheck:[a-zA-Z_$][a-zA-Z0-9_$]*,/coreUpdateCheck:!1,/' \
        /zui/assets/*.js; \
    for flag in coreUpgrade coreRestart dashboardUpgrade updateGeoDatabase syncSettings coreUpdateCheck; do \
        grep -rlq "${flag}:!1" /zui/assets || { echo "zashboard patch did not apply: ${flag}" >&2; exit 1; }; \
    done; \
    tar -czf /opt/zui.tar.gz -C /zui .; \
    rm -rf /tmp/zui.zip /tmp/zui-src

# ---- Stage 3: рантайм-слой ----------------------------------------------------------------

FROM alpine:latest AS runtime

ARG TARGETPLATFORM

# Оба файрвола запекаются: на роутере может не быть сети, а без правил нет
# перехвата LAN. nft-бэкенд iptables требует nf_tables в ядре, поэтому
# entrypoint переключает ссылки на legacy. --no-cache не оставляет индекс apk
RUN apk upgrade -U --no-cache && \
    apk add --no-cache tini tzdata nftables iptables iptables-legacy envsubst ca-certificates

# entrypoint вызывает "mihomo" — алиас на meow без правки скрипта
COPY --from=meow /usr/local/bin/meow /usr/local/bin/meow
# Панель из стадии panel: архив вне /etc/mihomo — туда RouterOS монтирует workdir
COPY --from=panel /zui /etc/mihomo/zui
COPY --from=panel /opt/zui.tar.gz /opt/zui.tar.gz
# Модульная структура entrypoint (entrypoint.d/) и пресет default_config вне
# /etc/mihomo: работающий каталог RouterOS монтируется поверх /etc/mihomo и
# затеняет всё, что запечено внутри него (как в upstream)
COPY entrypoint.sh /entrypoint.sh
COPY entrypoint.d /entrypoint.d
COPY default_config.yaml /etc/mihomo_preset/template/default_config.yaml
RUN ln -sf /usr/local/bin/meow /usr/local/bin/mihomo && chmod +x /entrypoint.sh /entrypoint.d/*.sh

# tracing-subscriber красит stdout даже без TTY; NO_COLOR отключает цвета
# Дополнительные переменные:
#   DNS_RESPECT_RULES          — respect-rules в dns:, пишется только если задан
#                                DNS_PROXY_SERVER_NAMESERVER (с пустым bootstrap
#                                ядро откажется грузить конфиг, см. entrypoint.sh)
#   EXTERNAL_CONTROLLER_TLS    — путь к сертификату для HTTPS-API (фича-гейт
#                                api-tls). Пусто = API остаётся на HTTP;
#                                при заданном пути ядро само поднимает TLS
#                                (эфемерный self-signed RSA-2048, если файлов нет)
#   TUN_UDP_TIMEOUT            — таймаут UDP-сессий TUN в секундах. Пусто = ядерный
#   TUN_ROUTE_EXCLUDE_ADDRESS  — список CIDR через запятую, не маршрутизируемых в
#                                TUN на Linux global policy routing.
#                                Пусто = в TUN уходит весь трафик
#   TPROXY_DUAL_STACK          — 1 = слушатель на '::' плюс IPv6-UDP правила:
#                                ядро принимает и v4-mapped, IPv4-перехват цел,
#                                захватывается ещё и UDP/6 из LAN. 0 = прежнее
#                                поведение (адрес контейнера, только IPv4)
#   TPROXY_LISTEN              — пусто = IP контейнера; TPROXY_DUAL_STACK
#                                перекрывает его на '::'
# Переменные шаблонов mh-templates:
#   GROUP_TOLERANCE            — tolerance для url-test-групп (мс); TOLERANCE
#                                оставлена для старых шаблонов и совместимости
#   GROUP_INTERVAL             — интервал проверки групп (url-test/fallback/
#                                load-balance), сек. HEALTH_CHECK_INTERVAL
#                                задаёт интервал health-check провайдеров
#   GROUP_EMPTY_FALLBACK       — прокси для пустой группы в upstream-шаблонах.
#                                meow-rs ключ empty-fallback не поддерживает
#                                (предупреждение и игнор), поэтому в наших
#                                шаблонах он не выводится; переменная нужна
#                                только для совместимости с upstream-шаблонами
#   UI_SECRET                  — секрет REST API/панели. При пустом secret API
#                                отвечает 401 всем, кроме loopback, а панель
#                                zashboard ходит в API с браузера — поэтому
#                                entrypoint.sh генерирует постоянный секрет в
#                                $WORKDIR/.ui-secret, если переменная не задана.
#                                Задайте свой, чтобы заменить сгенерированный
#   HEALTH_CHECK_LAZY          — lazy у health-check групп и провайдеров: true —
#                                ленивая проверка (опрос по таймеру откладывается
#                                до трафика/использования); false — проверять сразу.
#                                По умолчанию true (как в mihomo)
ENV NO_COLOR="1" \
    CONFIG="default_config.yaml" \
    LOG_LEVEL="info" \
    WORKDIR="/etc/mihomo" \
    HEALTH_CHECK_ENABLE="true" \
    HEALTH_CHECK_LAZY="true" \
    HEALTH_CHECK_URL="https://www.gstatic.com/generate_204" \
    HEALTH_CHECK_INTERVAL=60 \
    HEALTH_CHECK_TIMEOUT=5000 \
    HEALTH_CHECK_EXPECTED_STATUS=204 \
    TOLERANCE=10 \
    GROUP_TOLERANCE=10 \
    GROUP_INTERVAL=60 \
    GROUP_EMPTY_FALLBACK="REJECT" \
    MIXED_PORT=1080 \
    UI_PORT=9090 \
    EXTERNAL_CONTROLLER_ADDRESS="0.0.0.0" \
    TUN_STACK="system" \
    TUN_INET4_ADDRESS="198.19.0.1/30" \
    TUN_INET6_ADDRESS="fdfe:dcba:9876::1/126" \
    TUN_AUTO_REDIRECT="true" \
    TUN_AUTO_DETECT_INTERFACE="true" \
    TUN_AUTO_ROUTE="true" \
    TUN_DISABLE_ICMP_FORWARDING="true" \
    IPV6="true" \
    IP_VERSION="dual" \
    PROVIDER_INTERVAL=3600 \
    DNS_ENABLE="true" \
    DNS_USE_SYSTEM_HOSTS="true" \
    DNS_PREFER_H3="false" \
    DNS_LISTEN="0.0.0.0:53" \
    DNS_ENHANCED_MODE="fake-ip" \
    DNS_FAKE_IP_RANGE="198.18.0.0/15" \
    DNS_FAKE_IP_FILTER_MODE="blacklist" \
    DNS_RESPECT_RULES="true" \
    EXTERNAL_CONTROLLER_TLS="" \
    TUN_UDP_TIMEOUT="" \
    TUN_ROUTE_EXCLUDE_ADDRESS="" \
    TPROXY_DUAL_STACK="0" \
    TCP_CONCURRENT="true" \
    FIND_PROCESS_MODE="off" \
    STORE_SELECTED="true" \
    UNIFIED_DELAY="true" \
    LOADBALANCE_STRATEGY="consistent-hashing"

WORKDIR /etc/mihomo

EXPOSE 1080 9090

# Без CMD: RouterOS передаёт разовые "-v"/"-t" через cmd=. EntryPoint.sh сам
# подставляет -f собранного конфига при "-t" без своего -f (иначе meow ищет
# config.yaml и падает)
ENTRYPOINT ["tini", "--", "/entrypoint.sh"]
