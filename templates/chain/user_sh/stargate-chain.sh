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

add_http_provider() {
    name="$1"
    url="$2"
      # header: meow-rs принимает список mihomo
    header="
    header:
      x-hwid:
      - $HWID"
    PROVIDERS_BLOCK="${PROVIDERS_BLOCK}  ${name}:
    type: http
    url: \"${url}\"
    interval: ${PROVIDER_INTERVAL}
    health-check:
      enable: true
      url: \"${HEALTH_CHECK_URL}\"
      interval: ${HEALTH_CHECK_INTERVAL}
      timeout: ${HEALTH_CHECK_TIMEOUT}
      expected-status: ${HEALTH_CHECK_EXPECTED_STATUS}${header}
"
    PROVIDERS_LIST="${PROVIDERS_LIST}      - ${name}
"
}

# Дубль подписки с dialer-proxy: RU_AUTO, российские узлы отсеяны
add_http_chain_provider() {
    name="$1"
    url="$2"
    chain_name="${name}-via-ru"
    PROVIDERS_CHAIN_BLOCK="${PROVIDERS_CHAIN_BLOCK}  ${chain_name}:
    type: http
    url: \"${url}\"
    interval: ${PROVIDER_INTERVAL}
    # exclude-filter — на уровне провайдера; внутри override только dialer-proxy
    exclude-filter: *exclude_ru
    override:
      dialer-proxy: RU_AUTO
    health-check:
      enable: true
      url: \"${HEALTH_CHECK_URL}\"
      interval: ${HEALTH_CHECK_INTERVAL}
      timeout: ${HEALTH_CHECK_TIMEOUT}
      expected-status: ${HEALTH_CHECK_EXPECTED_STATUS}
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

if [ -f "$veth_file" ]; then
add_provider "VETH" "file" "$veth_file"
fi

export PROVIDERS_CHAIN_BLOCK
export PROVIDERS_CHAIN_LIST

fi
