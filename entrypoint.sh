#!/bin/sh
# Минимальная задержка в секундах до запуска ядра (как в upstream): защищает от
# старта прокси раньше, чем RouterOS поднимет сеть контейнера
STARTUP_MIN_TIME="${STARTUP_MIN_TIME:-1}"
read -r START_TIME _ < /proc/uptime 2>/dev/null || START_TIME=0

ENTRYPOINT_DIR="/entrypoint.d"
if [ ! -r "$ENTRYPOINT_DIR/000-common.envsh" ]; then
    printf '%s\n' "ERROR: $ENTRYPOINT_DIR/000-common.envsh not found" >&2
    exit 1
fi

# Общие функции: log, yaml_list, yaml_quote, set_default_var, add_provider,
# разбор user_proxies/ (аналог upstream entrypoint.d/000-common.envsh)
. "$ENTRYPOINT_DIR/000-common.envsh"
# Функции правил перехвата (nftables/iptables-legacy, IPv4 и dual-stack)
. "$ENTRYPOINT_DIR/030-tproxy.envsh"

TEMPLATE_DIR="$WORKDIR/template"
USER_SH_DIR="$WORKDIR/user_sh"
USER_PROXIES_DIR="$WORKDIR/user_proxies"
mkdir -p "$TEMPLATE_DIR" "$USER_SH_DIR" "$USER_PROXIES_DIR"
# Пресет лежит вне $WORKDIR (/etc/mihomo): RouterOS монтирует туда рабочую
# папку и затеняет всё, что запечено внутри /etc/mihomo (как upstream с 2026-12-18)
DEFAULT_CONFIG_FILE="/etc/mihomo_preset/template/default_config.yaml"
TEMPLATE_FILE="$TEMPLATE_DIR/$CONFIG"
BACKUP_PATH="$TEMPLATE_DIR/default_config_old.yaml"

if [ "$CONFIG" = "default_config.yaml" ]; then
  if [ -f "$TEMPLATE_FILE" ]; then
    if ! diff -q "$DEFAULT_CONFIG_FILE" "$TEMPLATE_FILE" >/dev/null; then
      mv "$TEMPLATE_FILE" "$BACKUP_PATH"
      cp "$DEFAULT_CONFIG_FILE" "$TEMPLATE_FILE"
    fi
  else
    cp "$DEFAULT_CONFIG_FILE" "$TEMPLATE_FILE"
  fi
  CONFIG_FILE=$TEMPLATE_FILE
else
  if [ -f "$TEMPLATE_FILE" ]; then
    # есть заданный шаблон — используем его
    CONFIG_FILE="$TEMPLATE_FILE"
  elif [ -f "$WORKDIR/$CONFIG" ]; then
    # шаблона нет, но есть кастомный конфиг
    CONFIG_FILE="$WORKDIR/$CONFIG"
    ENVSUBST=0
  else
    # нет ни шаблона, ни кастомного конфига
    log "ERROR: Config not found! Checked: $TEMPLATE_FILE and $WORKDIR/$CONFIG. Check container mounts/volume paths."
    exit 1
  fi
fi

# Файрвол: выбор бэкенда (nftables/iptables-legacy), симлинки, маскарад.
# Подключается через «.», чтобы FW/NFT_CORE остались в текущем shell.
. "$ENTRYPOINT_DIR/001-netfilter-backend-alpine.sh"

# Ранние main/default правила RouterOS 7.22 и системные приоритеты 32766/32767
sh "$ENTRYPOINT_DIR/002-system-ip-rules.sh" || exit 1

# Сетевые параметры контейнера
FIRST_IFACE=$(ip -o link show | awk -F': ' '/link\/ether/ {print $2; exit}' | cut -d@ -f1)
OTHER_IFACES=$(ip -o link show | awk -F': ' '/link\/ether/ {print $2}' | cut -d@ -f1)
GATEWAY=$(ip route | awk -v iface="$FIRST_IFACE" '$1=="default" && $0~iface {print $3; exit}')
LOCAL_IPS=$(
  ip -4 -o addr show scope global \
  | awk '
      NR==FNR && /link\/ether/ {
          sub(/@.*/, "", $2)
          iface[$2]=1
          next
      }
      $2 in iface {
          split($4,a,"/")
          print a[1]
      }
    ' <(ip -o link show) - \
  | paste -sd, -
)
# Для iptables тот же список через пробел — каждый адрес отдельным -d
LOCAL_IPS_LIST=$(echo "$LOCAL_IPS" | tr ',' ' ')

# nat DNAT меняет адрес назначения на адрес контейнера: слушатель должен быть
# привязан к нему, сокет на 127.0.0.1 перенаправленный поток не примет
TPROXY_IP=$(ip -4 -o addr show scope global dev "$FIRST_IFACE" 2>/dev/null | awk 'NR==1 {split($4,a,"/"); print a[1]}')
if [ -z "$TPROXY_IP" ]; then
  TPROXY_IP=$(ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1 {split($4,a,"/"); print a[1]}')
fi
if [ -z "$TPROXY_IP" ]; then
  TPROXY_IP="127.0.0.1"
  log "ОШИБКА: у контейнера нет IPv4-адреса — перехват трафика работать не будет"
fi

# IPv6-адрес контейнера: нужен только для опционального dual-stack перехвата
TPROXY_IP6=$(ip -6 -o addr show scope global dev "$FIRST_IFACE" 2>/dev/null | awk 'NR==1 {split($4,a,"/"); print a[1]}' | grep -v '^fe80' | head -1)

# Дефолт EXTERNAL_UI_PATH=zui задаётся здесь: пустое значение остаётся пустым
# и включает встроенный дашборд meow-rs
EXTERNAL_UI_PATH="${EXTERNAL_UI_PATH-zui}"
export EXTERNAL_UI_PATH

# RouterOS монтирует workdir поверх /etc/mihomo и затеняет запечённую панель:
# архив лежит вне точки монтирования. Существующая папка не трогается
if [ -n "$EXTERNAL_UI_PATH" ] && [ ! -d "$WORKDIR/$EXTERNAL_UI_PATH" ] && [ -f /opt/zui.tar.gz ]; then
  log "Unpacking UI panel into $WORKDIR/$EXTERNAL_UI_PATH"
  mkdir -p "$WORKDIR/$EXTERNAL_UI_PATH"
  tar -xzf /opt/zui.tar.gz -C "$WORKDIR/$EXTERNAL_UI_PATH"
fi

# Миграция старых шаблонов (use: *providers_list → include-all + корневая
# секция proxies:). Только для шаблонов (ENVSUBST=1): готовый пользовательский
# конфиг не переписываем
if [ "${ENVSUBST:-1}" -eq 1 ]; then
    sh "$ENTRYPOINT_DIR/010-migrate-config.sh" "$CONFIG_FILE" || exit 1
fi

# Список nameserver для шаблонов. С 0.31 ядро понимает и "system"
# (системный DNS контейнера) — значение проходит в шаблон как есть.
# Поддерживаются и имена переменных upstream: DNS_NAMESERVER / DNS /
# DNS_BOOTSTRAP (если заданы, имеют приоритет над DNS_NAMESERVERS)
if [ -n "${DNS_NAMESERVER:-}" ]; then
  DNS_NAMESERVERS="$DNS_NAMESERVER"
elif [ -n "${DNS:-}" ]; then
  DNS_NAMESERVERS="$DNS"
else
  DNS_NAMESERVERS="${DNS_NAMESERVERS:-1.1.1.1,8.8.8.8}"
fi
if [ -z "${DNS_DEFAULT_NAMESERVER:-}" ] && [ -n "${DNS_BOOTSTRAP:-}" ]; then
  DNS_DEFAULT_NAMESERVER="$DNS_BOOTSTRAP"
fi
if [ -z "${DNS_PROXY_SERVER_NAMESERVER:-}" ] && [ -n "${DNS:-}" ]; then
  DNS_PROXY_SERVER_NAMESERVER="$DNS"
fi
DNS_NAMESERVERS_LIST=""
for ns in $(printf '%s' "$DNS_NAMESERVERS" | tr ',|' '  '); do
  [ -n "$ns" ] && DNS_NAMESERVERS_LIST="${DNS_NAMESERVERS_LIST}  - ${ns}
"
done
export DNS_NAMESERVERS_LIST

HWID_STORE="$WORKDIR/.hwid"
if [ ! -f "$HWID_STORE" ]; then
  cat /proc/sys/kernel/random/uuid | tr -d '-' > "$HWID_STORE"
fi
HWID="${HWID:-$(cat "$HWID_STORE")}"

# С 0.33 REST API при пустом secret отвечает 401 всем клиентам, кроме loopback
# (проверено: /version и /proxies с внешнего адреса — 401), а панель zashboard
# ходит в API из браузера, то есть с внешнего адреса. Поэтому при незаданном
# UI_SECRET берём секрет из рабочей папки, как .hwid: между перезапусками он
# тот же, панель работает сразу, а API не открыт в LAN. Пароль печатаем в лог
# каждый старт — без него пользователь не узнает пароль панели; при явном
# UI_SECRET ничего не генерируется и не печатается
UI_SECRET_STORE="$WORKDIR/.ui-secret"
if [ -z "${UI_SECRET:-}" ]; then
  if [ ! -f "$UI_SECRET_STORE" ]; then
    cat /proc/sys/kernel/random/uuid | tr -d '-' > "$UI_SECRET_STORE"
    chmod 600 "$UI_SECRET_STORE" 2>/dev/null || true
    log "UI_SECRET не задан — сгенерирован новый секрет панели в $UI_SECRET_STORE"
  fi
  UI_SECRET="$(cat "$UI_SECRET_STORE")"
  log "Пароль REST API/панели: $UI_SECRET"
fi
export UI_SECRET

DNS_FAKE_IP_FILTER=$(yaml_list "${DNS_FAKE_IP_FILTER:-}")
DNS_PROXY_SERVER_NAMESERVER=$(yaml_list "${DNS_PROXY_SERVER_NAMESERVER:-}")
DNS_DEFAULT_NAMESERVER=$(yaml_list "${DNS_DEFAULT_NAMESERVER:-}")  # bootstrap: только IP и plain UDP/TCP
# respect-rules ядро понимает с 0.31, но при пустом proxy-server-nameserver это
# жёсткая ошибка загрузки (mihomo-требование к bootstrap для хостов прокси).
# Поэтому ключ пишем только когда резолвер действительно задан, иначе секция
# приезжает пустой и default_config.yaml не получает respect-rules вовсе
DNS_RESPECT_RULES_KEY=""
if [ -n "$DNS_PROXY_SERVER_NAMESERVER" ]; then
  DNS_RESPECT_RULES_KEY="respect-rules: ${DNS_RESPECT_RULES:-true}"
  export DNS_RESPECT_RULES
fi
export DNS_FAKE_IP_FILTER DNS_PROXY_SERVER_NAMESERVER DNS_DEFAULT_NAMESERVER DNS_RESPECT_RULES_KEY

PROXIES_BLOCK=""
PROVIDERS_BLOCK=""
PROVIDERS_LIST=""

### SRV
# Локальные прокси: flow-YAML идёт в файловый провайдер SRV, шэринг-ссылки —
# в отдельный SRV_links, http(s)-ссылки — в HTTP-провайдер с тем же именем.
# Файлы пишутся только при изменении содержимого (меньше записи на флеш)
srv_file="$WORKDIR/srv.yaml"
srv_links_file="$WORKDIR/srv-links.txt"
srv_file_has_content=0
srv_links_has_content=0
write_if_changed() {
    wic_file="$1"
    wic_content="$2"
    if [ -f "$wic_file" ] && printf '%s' "$wic_content" | cmp -s "$wic_file" -; then
        touch "$wic_file"
    else
        printf '%s' "$wic_content" > "$wic_file"
    fi
}
if env | grep -qE '^SRV[0-9]'; then
    srv_body=""
    srv_links_body=""
    while IFS='=' read -r name value; do
        case "$name" in
            SRV[0-9]*)
                # http(s) — подписка; шэринг-ссылка — отдельный файл со ссылками;
                # остальное — YAML-маппинг одного прокси
                srv_scheme=$(printf '%s' "$value" | sed 's/:.*//' | tr '[:upper:]' '[:lower:]')
                case "$srv_scheme" in
                    http|https)
                        add_provider "$name" "http" "$value"
                        ;;
                    ss|vmess|vless|trojan|hysteria2|hy2|anytls)
                        srv_links_body="${srv_links_body}${value}
"
                        srv_links_has_content=1
                        ;;
                    *)
                        srv_body="${srv_body}  - ${value}
"
                        srv_file_has_content=1
                        ;;
                esac
                ;;
        esac
    done <<EOF
$(env)
EOF

    if [ "$srv_file_has_content" -eq 1 ]; then
        write_if_changed "$srv_file" "proxies:
${srv_body}"
        add_provider "SRV" "file" "$srv_file"
    else
        # stale-файл не подключаем и не даём chain-скрипту его переиспользовать
        srv_file=""
    fi

    # С 0.31 ядро разбирает payload провайдера как список шэринг-ссылок, если
    # каждая непустая строка содержит "://" (обычные или base64). Смешивать со
    # списком proxies: нельзя — такой файл разбирается как YAML и ссылки из него
    # не вычитываются, поэтому ссылки идут в отдельный файл и провайдер
    if [ "$srv_links_has_content" -eq 1 ]; then
        write_if_changed "$srv_links_file" "$srv_links_body"
        add_provider "SRVLINKS" "file" "$srv_links_file"
    else
        srv_links_file=""
    fi
fi

### SUB
while IFS='=' read -r name value; do
    case "$name" in
        SUB[0-9]*)
            add_provider "$name" "http" "$value"
            ;;
    esac
done <<EOF
$(env)
EOF

### USER PROXIES (user_proxies/*.yaml, *.yml)
# Обычные файлы остаются file-provider'ами USER_PROXY_<имя>. В корневую
# секцию proxies: переносятся только файлы с dialer-proxy и файлы, содержащие
# прокси из их зависимостей (рекурсивно): только root proxies видны как цели
# dialer-proxy из override других провайдеров/узлов.
USER_PROXY_PROMOTED=""
for USER_PROXY_FILE in "$USER_PROXIES_DIR"/*.yaml "$USER_PROXIES_DIR"/*.yml; do
    [ -f "$USER_PROXY_FILE" ] || continue
    log "Adding user proxy config: $USER_PROXY_FILE"
    USER_PROXY_SCAN=$(scan_user_proxy_file "$USER_PROXY_FILE") || {
        log "ERROR: Cannot read user proxy file: $USER_PROXY_FILE"
        exit 1
    }
    if printf '%s\n' "$USER_PROXY_SCAN" | grep -q '^D[[:space:]]'; then
        USER_PROXY_PROMOTED="${USER_PROXY_PROMOTED}${USER_PROXY_FILE}
"
    fi
done

# Добавляем файлы с целями dialer-proxy; повторяем проход для цепочек любой длины
while :; do
    USER_PROXY_CHANGED=0
    while IFS= read -r USER_PROXY_FILE; do
        [ -f "$USER_PROXY_FILE" ] || continue
        USER_PROXY_SCAN=$(scan_user_proxy_file "$USER_PROXY_FILE") || {
            log "ERROR: Cannot read user proxy file: $USER_PROXY_FILE"
            exit 1
        }
        while IFS= read -r USER_PROXY_TARGET; do
            [ -n "$USER_PROXY_TARGET" ] || continue
            for USER_PROXY_CANDIDATE in "$USER_PROXIES_DIR"/*.yaml "$USER_PROXIES_DIR"/*.yml; do
                [ -f "$USER_PROXY_CANDIDATE" ] || continue
                user_proxy_is_promoted "$USER_PROXY_CANDIDATE" && continue
                USER_PROXY_CANDIDATE_SCAN=$(scan_user_proxy_file "$USER_PROXY_CANDIDATE") || {
                    log "ERROR: Cannot read user proxy file: $USER_PROXY_CANDIDATE"
                    exit 1
                }
                if printf '%s\n' "$USER_PROXY_CANDIDATE_SCAN" | grep -Fqx -- "$(printf 'N\t%s' "$USER_PROXY_TARGET")"; then
                    USER_PROXY_PROMOTED="${USER_PROXY_PROMOTED}${USER_PROXY_CANDIDATE}
"
                    USER_PROXY_CHANGED=1
                    log "Adding referenced user proxy config to root proxies: $USER_PROXY_CANDIDATE (dialer-proxy target: $USER_PROXY_TARGET)"
                fi
            done
        done <<EOF
$(printf '%s\n' "$USER_PROXY_SCAN" | awk -F '\t' '$1 == "D" { sub(/^D\t/, ""); print }')
EOF
    done <<EOF
$USER_PROXY_PROMOTED
EOF
    [ "$USER_PROXY_CHANGED" -eq 1 ] || break
done

# В объединяемых файлах допускается только верхнеуровневая секция proxies:.
if [ -n "$USER_PROXY_PROMOTED" ]; then
    while IFS= read -r USER_PROXY_FILE; do
        [ -f "$USER_PROXY_FILE" ] || continue
        USER_PROXY_ENTRIES=$(extract_user_proxy_entries "$USER_PROXY_FILE") || {
            log "ERROR: $USER_PROXY_FILE must contain only a top-level 'proxies:' section when dialer-proxy is used"
            exit 1
        }
        if [ -z "$(printf '%s' "$USER_PROXY_ENTRIES" | tr -d '[:space:]')" ]; then
            log "ERROR: No proxy entries found in $USER_PROXY_FILE"
            exit 1
        fi
        PROXIES_BLOCK="${PROXIES_BLOCK}${PROXIES_BLOCK:+
}${USER_PROXY_ENTRIES}"
        log "Merged user proxy config into root-level proxies: $USER_PROXY_FILE"
    done <<EOF
$USER_PROXY_PROMOTED
EOF
fi

# Все файлы, не попавшие в root proxies, подключаем отдельными file-providers.
for USER_PROXY_FILE in "$USER_PROXIES_DIR"/*.yaml "$USER_PROXIES_DIR"/*.yml; do
    [ -f "$USER_PROXY_FILE" ] || continue
    user_proxy_is_promoted "$USER_PROXY_FILE" && continue

    USER_PROXY_BASE=$(basename "$USER_PROXY_FILE")
    USER_PROXY_BASE=${USER_PROXY_BASE%.*}
    USER_PROXY_BASE=$(printf '%s' "$USER_PROXY_BASE" | sed 's/[^a-zA-Z0-9_-]/_/g')
    [ -n "$USER_PROXY_BASE" ] || USER_PROXY_BASE=file

    USER_PROXY_NAME="USER_PROXY_${USER_PROXY_BASE}"
    USER_PROXY_SUFFIX=2
    while printf '%s' "$PROVIDERS_LIST" | grep -Fqx -- "      - $USER_PROXY_NAME"; do
        USER_PROXY_NAME="USER_PROXY_${USER_PROXY_BASE}_${USER_PROXY_SUFFIX}"
        USER_PROXY_SUFFIX=$((USER_PROXY_SUFFIX + 1))
    done

    log "Registering user proxy file as provider $USER_PROXY_NAME: $USER_PROXY_FILE"
    add_provider "$USER_PROXY_NAME" "file" "$USER_PROXY_FILE"
done

### VETH
# С 0.31 поля interface-name/ip-version/routing-mark у узла type: direct
# применяются (issue #974), а с 0.32 inline-провайдер поддерживается — поэтому
# VETH собирается в памяти (payload), без записи veth.yaml на флеш.
# Ядро называет любой direct-узел провайдера "DIRECT", поэтому выбрать
# интерфейс штатными группами нельзя — нужен filter: на уровне провайдера
# по имени из payload (LIMITATIONS.md)
VETH_PROXIES=""
if [ -n "$OTHER_IFACES" ]; then
  TABLE_BASE=201
  i=0
  IFACE_COUNT=$(echo "$OTHER_IFACES" | wc -w)

  if [ "$IFACE_COUNT" -gt 1 ]; then
    for IFACE in $OTHER_IFACES; do
      [ "$IFACE" = "$FIRST_IFACE" ] && continue

      SRC_CIDR=$(ip route show dev "$IFACE" scope link | awk 'NR==1 {print $1}')
      SRC_IP=$(ip -o -4 addr show dev "$IFACE" | awk 'NR==1 {
          split($4,a,"/")
          print a[1]
      }')

      [ -z "$SRC_CIDR" ] && continue
      [ -z "$SRC_IP" ] && continue

      TABLE=$((TABLE_BASE + i))
      MARK=$TABLE
      RULE_PREF=$((150 + i))
      MARK_HEX=$(printf '0x%x' "$MARK")

      VETH_PROXIES="${VETH_PROXIES}${VETH_PROXIES:+
}- name: $IFACE
  type: direct
  ip-version: $IP_VERSION
  interface-name: $IFACE
  routing-mark: $MARK"

      # policy routing по mark (как в mihomo для multi-VETH)
      if ! ip rule show | grep -q "fwmark $MARK_HEX lookup $TABLE"; then
        ip rule add fwmark "$MARK" table "$TABLE" pref "$RULE_PREF"
      fi

      # connected route в таблице нужен для резолва gateway
      ip route replace "$SRC_CIDR" dev "$IFACE" src "$SRC_IP" table "$TABLE"

      # Имена переменных регистрозависимы: GATEWAY_eth1, а не GATEWAY_ETH1
      SAFE_IFACE=$(echo "$IFACE" | tr '-' '_')
      SAFE_IP=$(echo "$SRC_IP" | tr '.' '_')
      VAR_GATEWAY_IP="GATEWAY_${SAFE_IP}"
      VAR_GATEWAY_IFACE="GATEWAY_${SAFE_IFACE}"
      if printenv "$VAR_GATEWAY_IP" >/dev/null; then GATEWAY_VETH=$(printenv "$VAR_GATEWAY_IP"); \
        elif printenv "$VAR_GATEWAY_IFACE" >/dev/null; then GATEWAY_VETH=$(printenv "$VAR_GATEWAY_IFACE"); \
        else GATEWAY_VETH="$GATEWAY"; \
      fi
      ip route replace default via "$GATEWAY_VETH" dev "$IFACE" table "$TABLE"

      i=$((i+1))
    done
    if [ -n "$VETH_PROXIES" ]; then
      add_provider "VETH" "inline" "$VETH_PROXIES"
    fi
  fi
fi

# TUN_IN_AUTOCONFIG / tproxy-слушатель и правила перехвата.
# Правила перехвата (nft_rules/iptables_rules) — в entrypoint.d/030-tproxy.envsh
if [ "${ENVSUBST:-1}" -eq 1 ]; then
if grep -Eq '^[[:space:]]*\$TUN_IN_AUTOCONFIG' "$CONFIG_FILE"; then
  if [ "${TUN:-0}" -eq 1 ]; then
  # TUN — верхнеуровневая секция (listeners: - type: tun — жёсткая ошибка)
  # Подставляется на колонке 0: закрывает listeners:, открывает свой ключ
  # stack: system работает с 0.30 (остальное warn-dropped); inet4-address —
  # строка. Нужны fake-ip DNS и CAP_NET_ADMIN; режим по запросу (TUN=1)
  # IN-NAME для TUN в meow-rs всегда "meow-tun"
  # route-exclude-address — enforced с 0.31.2 на Linux global policy routing:
  # непустые исключения отвергаются для manual-режима, глобального скоупа на
  # других платформах и пересечений с подсетями устройства/fake-IP. Пустое
  # значение (или unset) ключ не пишем вовсе — пустой список ядро тоже примет,
  # но аккуратнее не emit'ить
  # udp-timeout — таймаут UDP-сессии TUN (ядерный ключ), по умолчанию ядра
  TUN_ROUTE_EXCLUDE_BLOCK=""
  if [ -n "${TUN_ROUTE_EXCLUDE_ADDRESS:-}" ]; then
    TUN_ROUTE_EXCLUDE_BLOCK="  route-exclude-address:"
    for ex in $(echo "$TUN_ROUTE_EXCLUDE_ADDRESS" | tr ',' ' '); do
      [ -n "$ex" ] && TUN_ROUTE_EXCLUDE_BLOCK="${TUN_ROUTE_EXCLUDE_BLOCK}
  - \"${ex}\""
    done
  fi
  TUN_UDP_TIMEOUT_LINE=""
  [ -n "${TUN_UDP_TIMEOUT:-}" ] && TUN_UDP_TIMEOUT_LINE="  udp-timeout: ${TUN_UDP_TIMEOUT}"
  TUN_IN_AUTOCONFIG=$(cat <<EOF
tun:
  enable: true
  device: tun-in
  auto-route: $TUN_AUTO_ROUTE
  inet4-address: $TUN_INET4_ADDRESS
  stack: $TUN_STACK
  dns-hijack:
  - any:53
${TUN_UDP_TIMEOUT_LINE}
${TUN_ROUTE_EXCLUDE_BLOCK}
EOF
)
else
  if [ "$FW" = "nft" ]; then
    nft_rules
  else
    iptables_rules
  fi
  # udp: true требует firewall: false (иначе ядро само ставит правила,
  # мешающие нашим). transparent: false с 0.30 убирает warning: TCP идёт
  # через nat DNAT + SO_ORIGINAL_DST; true несовместим с DNAT-правилами
  # dual-stack (TPROXY_DUAL_STACK=1): слушаем '::' — ядро поднимает v6 сокет,
  # принимающий и v4-mapped, поэтому IPv4-перехват продолжает работать, а
  # IPv6-UDP заворачивается дополнительными правилами выше. Без флага поведение
  # не меняется — тот же адрес, те же только IPv4-правила
  TPROXY_LISTEN="$TPROXY_IP"
  if [ "${TPROXY_DUAL_STACK:-0}" -eq 1 ] && [ -n "$TPROXY_IP6" ]; then
    TPROXY_LISTEN="'::'"
  fi
  TUN_IN_AUTOCONFIG=$(cat <<EOF
  - name: tun-in
    type: tproxy
    listen: $TPROXY_LISTEN
    port: $TPROXY_PORT
    udp: true
    firewall: false
    transparent: false
EOF
)
fi
export TUN_IN_AUTOCONFIG
fi
fi

# Пользовательские sh-скрипты (area/chain) подключаются и выполняются в текущем
# shell с общим окружением
for script in "$USER_SH_DIR"/*.sh; do
  [ -f "$script" ] || continue
  log "Running user scripts: $script"
  . "$script"
done

export PROXIES_BLOCK
export PROVIDERS_BLOCK
export PROVIDERS_LIST
export VETH_PROXIES
export HWID

if [ "${ENVSUBST:-1}" -eq 1 ]; then
  # Пустая секция proxy-providers и пустая секция proxies — жёсткая ошибка загрузки
  if [ -z "$PROVIDERS_LIST" ] && [ -z "$PROXIES_BLOCK" ]; then
    echo "WARNING: no SUB*/SRV*/user_proxies sources set, so no proxy providers were generated;" >&2
    echo "         the kernel will refuse this config. Add at least one SUB<n> (HTTP" >&2
    echo "         subscription: Clash YAML or share links), SRV<n> (one-line YAML proxy" >&2
    echo "         mapping or a share link) or a file in user_proxies/ and restart." >&2
  fi
  # CONFIG может быть в подкаталоге (area/…) — создаём папку заранее
  mkdir -p "$WORKDIR/$(dirname "$CONFIG")"
  # Перезаписываем конфиг только при изменении содержимого; если не изменился,
  # обновляем mtime (как upstream) — меньше записи на флеш
  CONFIG_OUTPUT="$WORKDIR/$CONFIG"
  if [ -f "$CONFIG_OUTPUT" ] && envsubst < "$TEMPLATE_FILE" | cmp -s "$CONFIG_OUTPUT" -; then
    touch "$CONFIG_OUTPUT"
  else
    envsubst < "$TEMPLATE_FILE" > "$CONFIG_OUTPUT"
  fi
fi

# "-t" без своего -f: подставляем собранный конфиг, иначе meow ищет
# config.yaml и падает с "failed to read config file config.yaml"
if [ "$#" -eq 0 ]; then
    set -- -d "$WORKDIR" -f "$WORKDIR/$CONFIG"
else
    has_config=0
    wants_test=0
    for arg in "$@"; do
        case "$arg" in
            -f|--config|--config=*) has_config=1 ;;
            -t|--test) wants_test=1 ;;
        esac
    done
    if [ "$wants_test" -eq 1 ] && [ "$has_config" -eq 0 ]; then
        set -- -d "$WORKDIR" -f "$WORKDIR/$CONFIG" "$@"
    fi
fi

log "$(mihomo -v)"

# Если entrypoint выполнился быстрее STARTUP_MIN_TIME, дожидаемся окончания
WAIT_TIME=""
if [ -r /proc/uptime ]; then
  WAIT_TIME=$(awk -v start="$START_TIME" -v min="$STARTUP_MIN_TIME" '{
      remaining = min - ($1 - start)
      if (remaining > 0)
          printf "%.2f", int(remaining * 100 + 0.999) / 100
  }' /proc/uptime)
fi
if [ -n "$WAIT_TIME" ]; then
    log "Waiting ${WAIT_TIME}s before starting meow-rs"
    sleep "$WAIT_TIME"
fi

exec mihomo "$@" || exit 1
