#!/bin/sh

# ============================================================================
# Генератор цепочек через российские серверы для stargate-chain.yaml
# Источник: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/stargate-chain.yaml
# Дополнение: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/chain/user_sh/stargate-chain.sh
# ============================================================================

# basename: работает и для плоского CONFIG, и для chain/stargate-chain.yaml
if [ "${CONFIG##*/}" = "stargate-chain.yaml" ]; then

HEALTH_CHECK_URL="${HEALTH_CHECK_URL:-https://www.gstatic.com/generate_204}"
HEALTH_CHECK_EXPECTED_STATUS="${HEALTH_CHECK_EXPECTED_STATUS:-204}"
PROVIDER_INTERVAL="${PROVIDER_INTERVAL:-3600}"

# Провайдеры пересобираем здесь, чтобы не зависеть от entrypoint.sh

PROVIDERS_BLOCK=""
PROVIDERS_LIST=""

# override провайдера: с 0.31 ядро применяет полный набор mihomo, а не только
# dialer-proxy. Типы строгие — булевы и routing-mark без кавычек, строки в
# кавычках; неверный тип роняет сборку провайдера. Ключи — per-provider
# (PROVIDER_<КЛЮЧ>_<ИМЯ>). $2=1 — не выводить dialer-proxy (у дубля он RU_AUTO)
chain_override_entries() {
    ov_name="$1"
    ov_skip_dialer="$2"
    ov_entries=""
    if [ "$ov_skip_dialer" != "1" ]; then
        ov_dp="$(printenv "PROVIDER_DIALER_PROXY_${ov_name}")"
        [ -z "$ov_dp" ] && ov_dp="$(printenv PROVIDER_DIALER_PROXY)"
        [ -n "$ov_dp" ] && ov_entries="${ov_entries}
      dialer-proxy: \"${ov_dp}\""
    fi
    for ov_param in tfo mptcp udp skip-cert-verify routing-mark up down name-cert-verify interface-name ip-version additional-prefix additional-suffix; do
        ov_var="PROVIDER_$(printf '%s' "$ov_param" | tr '[:lower:]-' '[:upper:]_')_${ov_name}"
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

add_http_provider() {
    name="$1"
    url="$2"
      # header: meow-rs принимает список mihomo
    header="
    header:
      x-hwid:
      - $HWID"
    ov_entries="$(chain_override_entries "$name" 0)"
    ov_block=""
    [ -n "$ov_entries" ] && ov_block="
    override:${ov_entries}"
    PROVIDERS_BLOCK="${PROVIDERS_BLOCK}  ${name}:
    type: http
    url: \"${url}\"
    interval: ${PROVIDER_INTERVAL}${ov_block}
    health-check:
      enable: true
      url: \"${HEALTH_CHECK_URL}\"
      interval: ${HEALTH_CHECK_INTERVAL}
      timeout: ${HEALTH_CHECK_TIMEOUT}
      expected-status: ${HEALTH_CHECK_EXPECTED_STATUS}
      lazy: ${HEALTH_CHECK_LAZY:-false}${header}
"
    PROVIDERS_LIST="${PROVIDERS_LIST}      - ${name}
"
}

# Дубль подписки с dialer-proxy: RU_AUTO, российские узлы отсеяны
add_http_chain_provider() {
    name="$1"
    url="$2"
    chain_name="${name}-via-ru"
    ov_entries="$(chain_override_entries "$name" 1)"
    PROVIDERS_CHAIN_BLOCK="${PROVIDERS_CHAIN_BLOCK}  ${chain_name}:
    type: http
    url: \"${url}\"
    interval: ${PROVIDER_INTERVAL}
    # exclude-filter — на уровне провайдера; dialer-proxy у дубля всегда RU_AUTO,
    # остальные ключи override копируются с базовой подписки
    exclude-filter: *exclude_ru
    override:
      dialer-proxy: RU_AUTO${ov_entries}
    health-check:
      enable: true
      url: \"${HEALTH_CHECK_URL}\"
      interval: ${HEALTH_CHECK_INTERVAL}
      timeout: ${HEALTH_CHECK_TIMEOUT}
      expected-status: ${HEALTH_CHECK_EXPECTED_STATUS}
      lazy: ${HEALTH_CHECK_LAZY:-false}
"
    PROVIDERS_CHAIN_LIST="${PROVIDERS_CHAIN_LIST}      - ${chain_name}
"
}

PROVIDERS_CHAIN_BLOCK=""
PROVIDERS_CHAIN_LIST=""

while IFS='=' read -r name value; do
  case "$name" in
    SUB[0-9]*)
        # кавычки экранируются: иначе ломается YAML
      value_clean=$(printf '%s' "$value" | sed 's/"/\\"/g')
      add_http_provider "$name" "$value_clean"
      add_http_chain_provider "$name" "$value_clean"
      ;;
  esac
done << EOF
$(env)
EOF

# add_provider из entrypoint.sh
if [ -f "$srv_file" ]; then
add_provider "SRV" "file" "$srv_file"
fi

# шэринг-ссылки SRV* — отдельный провайдер (ядро разбирает их с 0.31)
if [ -f "$srv_links_file" ]; then
add_provider "SRVLINKS" "file" "$srv_links_file"
fi

if [ -f "$veth_file" ]; then
add_provider "VETH" "file" "$veth_file"
fi

export PROVIDERS_CHAIN_BLOCK
export PROVIDERS_CHAIN_LIST

fi
