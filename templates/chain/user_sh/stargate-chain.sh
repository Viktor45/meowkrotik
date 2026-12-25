#!/bin/sh

# ============================================================================
# Генератор цепочек через российские серверы для stargate-chain.yaml
# Источник: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/stargate-chain.yaml
# Дополнение: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/user_sh/stargate-chain.sh
# ============================================================================

# basename: работает и для плоского CONFIG, и для chain/stargate-chain.yaml
if [ "${CONFIG##*/}" = "stargate-chain.yaml" ]; then

# Для миграции (совместимости) с предыдущих версий: значения по умолчанию
# экспортируем, чтобы их видел set_default_var (printenv; учитывает и суффикс
# _<имя_провайдера>)
export HEALTH_CHECK_ENABLE="${HEALTH_CHECK_ENABLE:-true}"
export HEALTH_CHECK_URL="${HEALTH_CHECK_URL:-https://www.gstatic.com/generate_204}"
export HEALTH_CHECK_INTERVAL="${HEALTH_CHECK_INTERVAL:-60}"
export HEALTH_CHECK_TIMEOUT="${HEALTH_CHECK_TIMEOUT:-5000}"
export HEALTH_CHECK_EXPECTED_STATUS="${HEALTH_CHECK_EXPECTED_STATUS:-204}"
export HEALTH_CHECK_LAZY="${HEALTH_CHECK_LAZY:-false}"
export PROVIDER_INTERVAL="${PROVIDER_INTERVAL:-3600}"

# Провайдеры user_proxies/, которые entrypoint добавил до запуска user_sh,
# сохраняем при пересборке PROVIDERS_BLOCK/PROVIDERS_LIST
CHAIN_USER_PROXIES_BLOCK=""
CHAIN_USER_PROXIES_LIST=""
if [ -n "${PROVIDERS_BLOCK:-}" ]; then
    CHAIN_USER_PROXIES_BLOCK=$(printf '%s\n' "$PROVIDERS_BLOCK" | awk '
        /^  [^ ]/ {
            keep = ($0 ~ /^  USER_PROXY_[A-Za-z0-9_-]*:$/)
        }
        keep { print }
    ')
fi
if [ -n "${PROVIDERS_LIST:-}" ]; then
    CHAIN_USER_PROXIES_LIST=$(printf '%s\n' "$PROVIDERS_LIST" | grep '^      - USER_PROXY_' || true)
fi

# Провайдеры пересобираем здесь, чтобы не зависеть от entrypoint.sh
PROVIDERS_BLOCK=""
PROVIDERS_LIST=""

# Значение переменной с необязательным суффиксом _<имя_провайдера>
# Сначала ищем PROVIDER_<ПАРАМЕТР>_<ИМЯ>, затем общий PROVIDER_<ПАРАМЕТР>
set_default_var() {
    local name="$1"
    local var="$2"
    local value

    value="$(printenv "${var}_${name}")"
    [ -z "$value" ] && value="$(printenv "$var")"

    printf '%s' "$value"
}

# YAML-кавычки для значения (аналог yaml_quote из entrypoint)
chain_yaml_quote() {
    sed 's/\\/\\\\/g; s/"/\\"/g; s/.*/"&"/'
}

# Имя переменной PROVIDER_<ПАРАМЕТР>_<ИМЯ>
chain_provider_var() {
    local param="$1"
    local name="$2"
    printf 'PROVIDER_%s_%s' "$(printf '%s' "$param" | tr '[:lower:]-' '[:upper:]_')" "$name"
}

# Индивидуальные override-параметры: только с суффиксом _<ИМЯ>.
# $2=1 — не выводить dialer-proxy (у цепочки он всегда RU_AUTO).
# Типы строгие (с 0.31 OverrideSchema): булевы и routing-mark без кавычек,
# строки — в кавычках; неверный тип роняет сборку провайдера. udp-over-tcp,
# proxy-name и override-expr ядро не поддерживает — не эмитим.
chain_override_entries() {
    local ov_name="$1"
    local ov_skip_dialer="$2"
    local ov_entries=""
    local ov_dp ov_value ov_var ov_param

    if [ "$ov_skip_dialer" != "1" ]; then
        ov_dp="$(printenv "PROVIDER_DIALER_PROXY_${ov_name}")"
        [ -z "$ov_dp" ] && ov_dp="$(printenv PROVIDER_DIALER_PROXY)"
        [ -n "$ov_dp" ] && ov_entries="${ov_entries}
      dialer-proxy: \"${ov_dp}\""
    fi
    for ov_param in tfo mptcp udp skip-cert-verify routing-mark up down name-cert-verify interface-name ip-version additional-prefix additional-suffix; do
        ov_var="$(chain_provider_var "$ov_param" "$ov_name")"
        ov_value="$(printenv "$ov_var")"
        [ -n "$ov_value" ] || continue
        case "$ov_param" in
            tfo|mptcp|udp|skip-cert-verify|routing-mark)
                ov_entries="${ov_entries}
      ${ov_param}: ${ov_value}" ;;
            *)
                ov_value=$(printf '%s' "$ov_value" | sed 's/"/\\"/g')
                ov_entries="${ov_entries}
      ${ov_param}: \"${ov_value}\"" ;;
        esac
    done
    printf '%s' "$ov_entries"
}

# Блок health-check провайдера с точечным переопределением
build_health_check() {
    local name="$1"
    local health_check_enable="$(set_default_var "$name" "HEALTH_CHECK_ENABLE")"
    local health_check_url="$(set_default_var "$name" "HEALTH_CHECK_URL")"
    local health_check_interval="$(set_default_var "$name" "HEALTH_CHECK_INTERVAL")"
    local health_check_timeout="$(set_default_var "$name" "HEALTH_CHECK_TIMEOUT")"
    local health_check_lazy="$(set_default_var "$name" "HEALTH_CHECK_LAZY")"
    local health_check_expected_status="$(set_default_var "$name" "HEALTH_CHECK_EXPECTED_STATUS")"

    printf '%s' "    health-check:
      enable: ${health_check_enable}
      url: ${health_check_url}
      interval: ${health_check_interval}
      timeout: ${health_check_timeout}
      expected-status: ${health_check_expected_status}
      lazy: ${health_check_lazy:-false}
"
}

# Кастомные HTTP-заголовки провайдера: PROVIDER_HEADER_<ИМЯ> или PROVIDER_HEADER,
# пары KEY=VALUE / KEY: VALUE через | или #. Свой x-hwid подавляет системный.
build_headers() {
    local name="$1"
    local headers_raw="$(set_default_var "$name" "PROVIDER_HEADER")"
    local custom_headers=""
    local h_key h_val pair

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

    local hwid_header=""
    if ! printf '%s' "$headers_raw" | grep -qi "x-hwid"; then
        hwid_header="
      x-hwid:
      - $HWID"
    fi

    printf '%s' "${hwid_header}${custom_headers}"
}

# Обычная подписка SUB* / http(s)-SRV*
add_http_provider() {
    local name="$1"
    local url="$2"
    local quoted_url="$(printf '%s' "$url" | chain_yaml_quote)"
    local filter="$(set_default_var "$name" "PROVIDER_FILTER")"
    local exclude_filter="$(set_default_var "$name" "PROVIDER_EXCLUDE_FILTER")"
    local exclude_type="$(set_default_var "$name" "PROVIDER_EXCLUDE_TYPE")"
    local provider_interval="$(set_default_var "$name" "PROVIDER_INTERVAL")"
    local ov_entries="$(chain_override_entries "$name" 0)"
    local sub_params="
    interval: ${provider_interval}
    header:$(build_headers "$name")"

    [ -n "$filter" ] && sub_params="${sub_params}"$'\n'"    filter: \"${filter}\""
    [ -n "$exclude_filter" ] && sub_params="${sub_params}"$'\n'"    exclude-filter: \"${exclude_filter}\""
    [ -n "$exclude_type" ] && sub_params="${sub_params}"$'\n'"    exclude-type: \"${exclude_type}\""
    [ -n "$ov_entries" ] && sub_params="${sub_params}"$'\n'"    override:${ov_entries}"

    PROVIDERS_BLOCK="${PROVIDERS_BLOCK}  ${name}:
    type: http
    url: ${quoted_url}${sub_params}
$(build_health_check "$name")
"
    PROVIDERS_LIST="${PROVIDERS_LIST}      - ${name}
"
}

# Дубль подписки с dialer-proxy: трафик идёт через RU_AUTO, российские узлы и
# wireguard отсеяны на уровне провайдера (meow-rs не принимает exclude-* внутри
# override, поэтому они здесь, а не в override). Остальные ключи override
# копируются с базовой подписки; dialer-proxy у дубля всегда RU_AUTO.
add_http_chain_provider() {
    local name="$1"
    local url="$2"
    local chain_name="${name}-via-ru"
    local quoted_url="$(printf '%s' "$url" | chain_yaml_quote)"
    local provider_interval="$(set_default_var "$name" "PROVIDER_INTERVAL")"
    local ov_entries="$(chain_override_entries "$name" 1)"
    local sub_params="
    interval: ${provider_interval}
    header:$(build_headers "$name")"

    PROVIDERS_CHAIN_BLOCK="${PROVIDERS_CHAIN_BLOCK}  ${chain_name}:
    type: http
    url: ${quoted_url}${sub_params}
    exclude-filter: *exclude_ru
    exclude-type: *exclude_wg
    override:
      dialer-proxy: RU_AUTO${ov_entries}
$(build_health_check "$name")
"
    PROVIDERS_CHAIN_LIST="${PROVIDERS_CHAIN_LIST}      - ${chain_name}
"
}

# Это наши переменные блоков цепочек для шаблона stargate-chain.yaml
PROVIDERS_CHAIN_BLOCK=""
PROVIDERS_CHAIN_LIST=""

while IFS='=' read -r name value; do
  case "$name" in
    SUB[0-9]*)
        add_http_provider "$name" "$value"
        add_http_chain_provider "$name" "$value"
        ;;
    SRV[0-9]*)
        # http(s)-SRV — такая же подписка, как SUB*; остальные SRV entrypoint
        # уже разложил в srv.yaml / srv-links.txt (их вернём ниже)
        srv_scheme=$(printf '%s' "$value" | sed 's/:.*//' | tr '[:upper:]' '[:lower:]')
        case "$srv_scheme" in
            http|https)
                add_http_provider "$name" "$value"
                add_http_chain_provider "$name" "$value"
                ;;
        esac
        ;;
  esac
done << EOF
$(env)
EOF

# Восстановим провайдеры, которые entrypoint.sh сгенерировал до запуска user_sh:
# USER_PROXY_* (user_proxies/), SRV (srv.yaml), SRVLINKS (srv-links.txt) и
# VETH (inline payload — без файла veth.yaml)
if [ -n "$CHAIN_USER_PROXIES_BLOCK" ]; then
    PROVIDERS_BLOCK="${PROVIDERS_BLOCK}${CHAIN_USER_PROXIES_BLOCK}
"
fi
if [ -n "$CHAIN_USER_PROXIES_LIST" ]; then
    PROVIDERS_LIST="${PROVIDERS_LIST}${CHAIN_USER_PROXIES_LIST}
"
fi

if [ -n "${srv_file:-}" ] && [ -s "$srv_file" ]; then
    add_provider "SRV" "file" "$srv_file"
fi
if [ -n "${srv_links_file:-}" ] && [ -s "$srv_links_file" ]; then
    add_provider "SRVLINKS" "file" "$srv_links_file"
fi
if [ -n "${VETH_PROXIES:-}" ]; then
    add_provider "VETH" "inline" "$VETH_PROXIES"
fi

# Экспортируем свои переменные для использования в stargate-chain.yaml
export PROVIDERS_CHAIN_BLOCK
export PROVIDERS_CHAIN_LIST

fi
