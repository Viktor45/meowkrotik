#!/bin/sh
sleep 1

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

if [ -f /etc/alpine-release ]; then
    OS="alpine"
else
    OS="other"
fi

# На RouterOS /proc/modules пуст — значит nf_tables считаем отсутствующим
lsmod 2>/dev/null | grep -q '^nf_tables' && NFT_CORE=1 || NFT_CORE=0

# Бэкенд: nft требует nf_tables в ядре, иначе iptables
if [ "${IPTABLES:-0}" -eq 1 ] || [ $NFT_CORE -eq 0 ]; then
  FW=iptables
else
  FW=nft
fi
log "Файрвол: $FW (модуль nf_tables в ядре: $NFT_CORE)"

# nft-бэкенд iptables падает в ядре без nf_tables; ссылки создаются всегда,
# иначе запечённый iptables-legacy остаётся неиспользуемым
if [ "$OS" = "alpine" ] && [ "$FW" = "iptables" ]; then
  if [ ! -x /usr/sbin/iptables-legacy ]; then
    apk add --no-cache iptables-legacy >/dev/null 2>&1 || true
  fi
  if [ -x /usr/sbin/iptables-legacy ]; then
    rm -f /usr/sbin/iptables /usr/sbin/iptables-save /usr/sbin/iptables-restore
    ln -s /usr/sbin/iptables-legacy         /usr/sbin/iptables
    ln -s /usr/sbin/iptables-legacy-save    /usr/sbin/iptables-save
    ln -s /usr/sbin/iptables-legacy-restore /usr/sbin/iptables-restore
    rm -f /usr/sbin/ip6tables /usr/sbin/ip6tables-save /usr/sbin/ip6tables-restore
    ln -s /usr/sbin/ip6tables-legacy         /usr/sbin/ip6tables
    ln -s /usr/sbin/ip6tables-legacy-save    /usr/sbin/ip6tables-save
    ln -s /usr/sbin/ip6tables-legacy-restore /usr/sbin/ip6tables-restore
  else
    log "ОШИБКА: iptables-legacy недоступен — перехват трафика невозможен"
  fi
fi

if [ "$FW" = "nft" ]; then
  nft add table ip nat
  nft add chain ip nat postrouting { type nat hook postrouting priority srcnat \; }
  nft add rule ip nat postrouting meta oiftype ether ip daddr != { 127.0.0.0/8, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255} masquerade
else
  # legacy не поддерживает несколько -d в одном правиле
  iptables -t nat -A POSTROUTING -d 127.0.0.0/8 -j RETURN
  iptables -t nat -A POSTROUTING -d 169.254.0.0/16 -j RETURN
  iptables -t nat -A POSTROUTING -d 224.0.0.0/4 -j RETURN
  iptables -t nat -A POSTROUTING -d 255.255.255.255/32 -j RETURN
  iptables -t nat -A POSTROUTING -j MASQUERADE
fi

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

# RouterOS 7.22 добавляет ранние main/default правила — удаляем их
ip rule | awk '
/lookup main/ && $1+0 < 32766 {gsub(":","",$1); print $1}
/lookup default/ && $1+0 < 32767 {gsub(":","",$1); print $1}
' | while read prio; do
    ip rule del priority "$prio" 2>/dev/null
done
ip rule | grep -q "lookup main" || ip rule add lookup main priority 32766
ip rule | grep -q "lookup default" || ip rule add lookup default priority 32767

TEMPLATE_DIR="$WORKDIR/template"
USER_SH_DIR="$WORKDIR/user_sh"
mkdir -p "$TEMPLATE_DIR" "$USER_SH_DIR"
DEFAULT_CONFIG_FILE="/etc/mihomo/template/default_config.yaml"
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
    CONFIG_FILE="$TEMPLATE_FILE"
  elif [ -f "$WORKDIR/$CONFIG" ]; then
    CONFIG_FILE="$WORKDIR/$CONFIG"
    ENVSUBST=0
  else
    log "ERROR: Config not found! Checked: $TEMPLATE_FILE and $WORKDIR/$CONFIG. Check container mounts/volume paths."
    exit 1
  fi
fi    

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

# Список nameserver для шаблонов. С 0.31 ядро понимает и "system"
# (системный DNS контейнера) — значение проходит в шаблон как есть
DNS_NAMESERVERS="${DNS_NAMESERVERS:-1.1.1.1,8.8.8.8}"
DNS_NAMESERVERS_LIST=""
for ns in $(echo "$DNS_NAMESERVERS" | tr ',' ' '); do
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

# Кавычки обязательны: паттерны вроде *.lan без них YAML считает алиасами
yaml_list() {
    out=""
    for item in $(printf '%s' "$1" | tr ',' '\n' | tr '|' '\n'); do
        [ -n "$item" ] || continue
        q=$(printf '%s' "$item" | sed "s/'/''/g")
        out="${out}    - '${q}'
"
    done
    printf '%s' "$out"
}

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

PROVIDERS_BLOCK=""
PROVIDERS_LIST=""

# PROVIDER_*_<ИМЯ> перекрывает глобальный PROVIDER_*
set_default_var() {
    local name="$1"
    local var="$2"
    local value

    value="$(printenv "${var}_${name}")"
    [ -z "$value" ] && value="$(printenv "$var")"

    printf '%s' "$value"
}

add_provider() {
    local name="$1"
    local type="$2"        # file / http
    local source="$3"      # path / url

    local source_key="path"
    local sub_params=""

    if [ "$type" = "http" ]; then
        source_key="url"
        local filter="$(set_default_var "$name" "PROVIDER_FILTER")"
        local exclude_filter="$(set_default_var "$name" "PROVIDER_EXCLUDE_FILTER")"
        local exclude_type="$(set_default_var "$name" "PROVIDER_EXCLUDE_TYPE")"
        local headers_raw="$(set_default_var "$name" "PROVIDER_HEADER")"

        # KEY=VALUE или KEY: VALUE, разделитель |; # тоже разделитель
        local custom_headers=""
        if [ -n "$headers_raw" ]; then
            headers_raw=$(printf '%s' "$headers_raw" | tr '#' '|')
            local OLDIFS=$IFS
            IFS='|'
            for pair in $headers_raw; do
                [ -z "$pair" ] && continue
                case "$pair" in
                    *=*) h_key="${pair%%=*}"; h_val="${pair#*=}" ;;
                    *:*) h_key="${pair%%:*}"; h_val="${pair#*:}" ;;
                    *) continue ;;
                esac
                h_key=$(printf '%s' "$h_key" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
                h_val=$(printf '%s' "$h_val" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//; s/"/\\"/g')
                [ -n "$h_key" ] && [ -n "$h_val" ] && custom_headers="${custom_headers}
      ${h_key}:
      - \"${h_val}\""
            done
            IFS="$OLDIFS"
        fi

        # Свой x-hwid в заголовках подавляет автоматический
        local hwid_header=""
        if ! printf '%s' "$headers_raw" | grep -qi "x-hwid"; then
            hwid_header="
      x-hwid:
      - $HWID"
        fi

        sub_params="
    header:${hwid_header}${custom_headers}"

        [ -n "$filter" ] && sub_params="${sub_params}"$'\n'"    filter: \"${filter}\""
        [ -n "$exclude_filter" ] && sub_params="${sub_params}"$'\n'"    exclude-filter: \"${exclude_filter}\""
        [ -n "$exclude_type" ] && sub_params="${sub_params}"$'\n'"    exclude-type: \"${exclude_type}\""
    fi

    # meow-rs перечитывает file-провайдер по interval, иначе только один раз
    local provider_interval="$(set_default_var "$name" "PROVIDER_INTERVAL")"
    sub_params="
    interval: ${provider_interval}${sub_params}"

    # override: с 0.31 ядро применяет полный набор mihomo (OverrideSchema), а не
    # только dialer-proxy. Типы строгие — неверный тип роняет сборку провайдера
    # (провайдер отбрасывается с предупреждением), поэтому булевы и routing-mark
    # пишем без кавычек, строки — в кавычках. Ключи берём per-provider
    # (PROVIDER_<КЛЮЧ>_<ИМЯ>): общий override переписал бы поля у всех узлов,
    # включая VETH. dialer-proxy сохраняет прежнее поведение (per-provider, затем
    # общий). udp-over-tcp / proxy-name / override-expr ядро не поддерживает
    local override=""
    local param var value
    local dialer_proxy="$(set_default_var "$name" "PROVIDER_DIALER_PROXY")"
    [ -n "$dialer_proxy" ] && override="${override}"$'\n'"      dialer-proxy: \"${dialer_proxy}\""
    for param in tfo mptcp udp skip-cert-verify routing-mark up down name-cert-verify interface-name ip-version additional-prefix additional-suffix; do
        var="PROVIDER_$(printf '%s' "$param" | tr '[:lower:]-' '[:upper:]_')_${name}"
        value="$(printenv "$var")"
        [ -n "$value" ] || continue
        case "$param" in
            tfo|mptcp|udp|skip-cert-verify|routing-mark)
                override="${override}"$'\n'"      ${param}: ${value}" ;;
            *)
                value=$(printf '%s' "$value" | sed 's/"/\\"/g')
                override="${override}"$'\n'"      ${param}: \"${value}\"" ;;
        esac
    done
    [ -n "$override" ] && sub_params="${sub_params}"$'\n'"    override:${override}"

    # С 0.30 health-check провайдера опрашивает по таймеру. lazy с 0.33 наконец
    # учитывается (до этого warn-dropped и не эмитился): true пропускает
    # периодический опрос, пока провайдер не нужен, — на роутере это лишний
    # трафик и лишние пробуждения. Стартовый и member-replacement опрос всё
    # равно происходит, так что первый показ задержки есть. По умолчанию false
    # (как и раньше), включается HEALTH_CHECK_LAZY=true
    local health_check_enable="$(set_default_var "$name" "HEALTH_CHECK_ENABLE")"
    local health_check_url="$(set_default_var "$name" "HEALTH_CHECK_URL")"
    local health_check_interval="$(set_default_var "$name" "HEALTH_CHECK_INTERVAL")"
    local health_check_timeout="$(set_default_var "$name" "HEALTH_CHECK_TIMEOUT")"
    local health_check_expected_status="$(set_default_var "$name" "HEALTH_CHECK_EXPECTED_STATUS")"
    local health_check_lazy="$(set_default_var "$name" "HEALTH_CHECK_LAZY")"

    PROVIDERS_BLOCK="${PROVIDERS_BLOCK}  ${name}:
    type: ${type}
    ${source_key}: \"${source}\"${sub_params}
    health-check:
      enable: ${health_check_enable}
      url: ${health_check_url}
      interval: ${health_check_interval}
      timeout: ${health_check_timeout}
      expected-status: ${health_check_expected_status}
      lazy: ${health_check_lazy:-false}
"

    PROVIDERS_LIST="${PROVIDERS_LIST}      - ${name}"$'\n'
}


### SRV
srv_file="$WORKDIR/srv.yaml"
srv_links_file="$WORKDIR/srv-links.txt"
srv_file_has_content=0
srv_links_has_content=0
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
        echo "proxies:" > "$srv_file"
        printf '%s' "$srv_body" >> "$srv_file"
        add_provider "SRV" "file" "$srv_file"
    fi

    # С 0.31 ядро разбирает payload провайдера как список шэринг-ссылок, если
    # каждая непустая строка содержит "://" (обычные или base64). Смешивать со
    # списком proxies: нельзя — такой файл разбирается как YAML и ссылки из него
    # не вычитываются, поэтому ссылки идут в отдельный файл и провайдер
    if [ "$srv_links_has_content" -eq 1 ]; then
        printf '%s' "$srv_links_body" > "$srv_links_file"
        add_provider "SRVLINKS" "file" "$srv_links_file"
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

### VETH
# С 0.31 поля interface-name/ip-version/routing-mark у узла type: direct
# применяются (issue #974). Но ядро называет любой direct-узел провайдера
# "DIRECT", поэтому выбрать интерфейс штатными группами нельзя — нужен
# filter: на уровне провайдера по имени из veth.yaml (LIMITATIONS.md)
if [ -n "$OTHER_IFACES" ]; then
  TABLE_BASE=201
  i=0
  veth_file="$WORKDIR/veth.yaml"
  IFACE_COUNT=$(echo "$OTHER_IFACES" | wc -w)

  if [ -z "$PROVIDERS_LIST" ] && [ "$IFACE_COUNT" -eq 1 ]; then
    PROVIDERS_LIST="${PROVIDERS_LIST}    proxies:
      - DIRECT"
  elif [ "$IFACE_COUNT" -gt 1 ]; then
    echo "proxies:" > "$veth_file"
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

      cat >> "$veth_file" <<EOF
- name: $IFACE
  type: direct
  ip-version: $IP_VERSION
  interface-name: $IFACE
  routing-mark: $MARK
EOF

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
    add_provider "VETH" "file" "$veth_file"
  fi
fi

# meow-rs не ставит правила перехвата: auto-redirect warn-dropped, а слушатель
# с firewall: false их не создаёт. TCP — nat DNAT (сокет не IP_TRANSPARENT,
# исходный адрес через SO_ORIGINAL_DST), UDP — mangle TPROXY + fwmark/table 100
# (IP_RECVORIGDSTADDR). Только IPv4. DNAT идёт на адрес контейнера — слушатель
# обязан слушать его же, иначе поток не принять

TPROXY_PORT=15123
TPROXY_MARK=0x123
TPROXY_TABLE=100

# Неприменимое правило (нет xt_TPROXY/xt_addrtype) не должно ронять остальные
fw_run() {
  fw_err=$("$@" 2>&1) || log "Файрвол: правило не применилось ($*): $(echo "$fw_err" | tr '\n' ' ')"
}

# Исключаем локальные сервисы: без xt_addrtype адреса перечисляем явно
iptables_skip_local() {
  if iptables -t "$1" -A "$2" -m addrtype --dst-type LOCAL -j RETURN 2>/dev/null; then
    return 0
  fi
  iptables -t "$1" -A "$2" -d 127.0.0.0/8 -j RETURN
  for fw_ip in $LOCAL_IPS_LIST; do
    iptables -t "$1" -A "$2" -d "$fw_ip" -j RETURN
  done
}

nft_rules() {
  nft delete table inet tproxy_ci >/dev/null 2>&1
  nft delete table ip tproxy_nat >/dev/null 2>&1

  fw_run nft add table inet tproxy_ci

  # prerouting mangle, до нативной nat-цепочки
  fw_run nft "add chain inet tproxy_ci divert {
    type filter hook prerouting priority mangle - 5;
    policy accept;
  }"

  # socket transparent ускоряет established TCP
  fw_run nft add rule inet tproxy_ci divert \
    meta l4proto tcp socket transparent 1 \
    meta mark set $TPROXY_MARK \
    accept

  # mangle, но не слишком рано
  fw_run nft "add chain inet tproxy_ci prerouting {
    type filter hook prerouting priority mangle;
    policy accept;
  }"

  if ! nft add rule inet tproxy_ci prerouting fib daddr type { local, broadcast, multicast } return 2>/dev/null; then
    # for ros < 7.22
    fw_run nft add rule inet tproxy_ci prerouting ip daddr { 0.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255, $LOCAL_IPS } return
  fi

  fw_run nft add rule inet tproxy_ci prerouting tcp option mptcp exists drop

  # UDP прямо на порт слушателя — цикл «прокси → сам себя»
  fw_run nft add rule inet tproxy_ci prerouting ip daddr $TPROXY_IP udp dport $TPROXY_PORT drop
  # при dual-stack слушатель на '::' принимает и v4-mapped, поэтому правило выше
  # его не накрывает: дополнительно глушим обращение к v6-адресу контейнера
  if [ "${TPROXY_DUAL_STACK:-0}" -eq 1 ] && [ -n "$TPROXY_IP6" ]; then
    fw_run nft add rule inet tproxy_ci prerouting ip6 daddr $TPROXY_IP6 udp dport $TPROXY_PORT drop
  fi

  fw_run nft add rule inet tproxy_ci prerouting \
    iifname \""$FIRST_IFACE"\" \
    meta l4proto udp \
    meta mark set $TPROXY_MARK \
    tproxy ip to $TPROXY_IP:$TPROXY_PORT \
    accept

  # fwmark → table 100 с локальным маршрутом доставляет UDP в сокет
  ip rule add fwmark $TPROXY_MARK lookup $TPROXY_TABLE pref 100 2>/dev/null || true
  ip route replace local 0.0.0.0/0 dev lo table $TPROXY_TABLE proto static scope host 2>/dev/null || true

  fw_run nft add table ip tproxy_nat
  fw_run nft "add chain ip tproxy_nat prerouting {
    type nat hook prerouting priority dstnat;
    policy accept;
  }"
  fw_run nft add rule ip tproxy_nat prerouting fib daddr type local return
  fw_run nft add rule ip tproxy_nat prerouting \
    iifname \""$FIRST_IFACE"\" \
    meta l4proto tcp \
    dnat to $TPROXY_IP:$TPROXY_PORT

  # IPv6-дубли (dual-stack). Ядро слушает '::' dual-stack сокетом и принимает
  # v4-mapped адреса — маршрутизация по table 100 + local ::/0 доставит датаграммы
  # в тот же сокет. Для TCP отдельной nat-цепочки нет: DNAT v4-адресата в nat
  # невозможен, и TCP-v6 остаётся на основной таблице маршрутов (как и в mihomo).
  if [ "${TPROXY_DUAL_STACK:-0}" -eq 1 ] && [ -n "$TPROXY_IP6" ]; then
    # локальные адреса контейнера исключаем (иначе UDP на свой сервис =
    # цикл «прокси → сам себя»). fib daddr type local работает для обеих семей,
    # поэтому это правило необязательно, но полезно как страховка
    if ! nft add rule inet tproxy_ci prerouting \
        iifname \""$FIRST_IFACE"\" \
        meta l4proto udp \
        meta nfproto ipv6 \
        fib daddr type local return 2>/dev/null; then
      log "Файрвол: ipv6 fib local return не применилось — исключение локальных адресов пропущено"
    fi
    fw_run nft add rule inet tproxy_ci prerouting \
      iifname \""$FIRST_IFACE"\" \
      meta l4proto udp \
      meta nfproto ipv6 \
      meta mark set $TPROXY_MARK \
      tproxy ip6 to [${TPROXY_IP6}]:$TPROXY_PORT \
      accept
    ip -6 rule add fwmark $TPROXY_MARK lookup $TPROXY_TABLE pref 100 2>/dev/null || true
    ip -6 route replace local ::/0 dev lo table $TPROXY_TABLE proto static scope host 2>/dev/null || true
  fi
}

iptables_rules() {
  iptables -t nat -N MEOW_PREROUTING 2>/dev/null || iptables -t nat -F MEOW_PREROUTING
  iptables_skip_local nat MEOW_PREROUTING
  fw_run iptables -t nat -A MEOW_PREROUTING -i "$FIRST_IFACE" -p tcp -j DNAT --to-destination "$TPROXY_IP:$TPROXY_PORT"
  iptables -t nat -C PREROUTING -j MEOW_PREROUTING 2>/dev/null || iptables -t nat -I PREROUTING 1 -j MEOW_PREROUTING

  iptables -t mangle -N MEOW_PREROUTING 2>/dev/null || iptables -t mangle -F MEOW_PREROUTING
  iptables_skip_local mangle MEOW_PREROUTING
  # UDP прямо на порт слушателя — цикл «прокси → сам себя»
  fw_run iptables -t mangle -A MEOW_PREROUTING -p udp -d "$TPROXY_IP" --dport "$TPROXY_PORT" -j DROP
  fw_run iptables -t mangle -A MEOW_PREROUTING -i "$FIRST_IFACE" -p udp -j TPROXY --on-ip "$TPROXY_IP" --on-port "$TPROXY_PORT" --tproxy-mark "$TPROXY_MARK/$TPROXY_MARK"
  iptables -t mangle -C PREROUTING -j MEOW_PREROUTING 2>/dev/null || iptables -t mangle -I PREROUTING 1 -j MEOW_PREROUTING

  # fwmark → table 100 с локальным маршрутом доставляет UDP в сокет
  ip rule add fwmark "$TPROXY_MARK" lookup "$TPROXY_TABLE" pref 100 2>/dev/null || true
  ip route replace local 0.0.0.0/0 dev lo table "$TPROXY_TABLE" proto static scope host 2>/dev/null || true

  # IPv6-UDP — по запросу (TPROXY_DUAL_STACK=1): серверные адреса исключаем,
  # остальное из LAN идёт TPROXY в тот же dual-stack сокет ядра. TCP-v6 в nat
  # не заворачиваем — DNAT для v6-адресата в ip6tables невозможен
  if [ "${TPROXY_DUAL_STACK:-0}" -eq 1 ] && [ -n "$TPROXY_IP6" ]; then
    ip6tables -t mangle -N MEOW_PREROUTING6 2>/dev/null || ip6tables -t mangle -F MEOW_PREROUTING6
    if ip6tables -t mangle -A MEOW_PREROUTING6 -m addrtype --dst-type LOCAL -j RETURN 2>/dev/null; then
      :
    else
      ip6tables -t mangle -A MEOW_PREROUTING6 -d ::1/128 -j RETURN 2>/dev/null || true
      ip6tables -t mangle -A MEOW_PREROUTING6 -d "$TPROXY_IP6" --dport "$TPROXY_PORT" -j DROP 2>/dev/null || true
    fi
    fw_run ip6tables -t mangle -A MEOW_PREROUTING6 -i "$FIRST_IFACE" -p udp -j TPROXY --on-ip "$TPROXY_IP6" --on-port "$TPROXY_PORT" --tproxy-mark "$TPROXY_MARK/$TPROXY_MARK"
    ip6tables -t mangle -C PREROUTING -j MEOW_PREROUTING6 2>/dev/null || ip6tables -t mangle -I PREROUTING 1 -j MEOW_PREROUTING6 2>/dev/null || true
    ip -6 rule add fwmark "$TPROXY_MARK" lookup "$TPROXY_TABLE" pref 100 2>/dev/null || true
    ip -6 route replace local ::/0 dev lo table "$TPROXY_TABLE" proto static scope host 2>/dev/null || true
  fi
}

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

for script in "$USER_SH_DIR"/*.sh; do
  [ -f "$script" ] || continue
  log "Running user scripts: $script"
  . "$script"
done

export PROVIDERS_BLOCK
export PROVIDERS_LIST
export HWID

if [ "${ENVSUBST:-1}" -eq 1 ]; then
  # Пустая секция proxy-providers — жёсткая ошибка загрузки
  if [ -z "$PROVIDERS_LIST" ]; then
    echo "WARNING: no SUB*/SRV* variables set, so no proxy providers were generated;" >&2
    echo "         the kernel will refuse this config. Add at least one SUB<n> (HTTP" >&2
    echo "         subscription: Clash YAML or share links) or SRV<n> (one-line YAML proxy" >&2
    echo "         mapping or a share link) and restart." >&2
  fi
  # CONFIG может быть в подкаталоге (area/…) — создаём папку заранее
  mkdir -p "$WORKDIR/$(dirname "$CONFIG")"
  envsubst < "$TEMPLATE_FILE" > "$WORKDIR/$CONFIG"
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
exec mihomo "$@" || exit 1
