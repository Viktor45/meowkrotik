#!/bin/sh

# ============================================================================
# Генератор переключателей по странам из SG_COUNTRIES для stargate-area.yaml
# Источник: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/stargate-area.yaml
# Дополнение: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/user_sh/stargate-area.sh
# ============================================================================

if [ "$CONFIG" = "stargate-area.yaml" ]; then
  # SG_COUNTRIES="US,NL,DE"; SG_CODE=false — фильтр по флагу, true — флаг + код
  # SG_FASTEST/SG_FAILOVER/SG_LOADBALANCE=false отключают эти группы
  SG_CODE="${SG_CODE:-false}"
  SG_FASTEST="${SG_FASTEST:-true}"
  SG_FAILOVER="${SG_FAILOVER:-true}"
  SG_LOADBALANCE="${SG_LOADBALANCE:-true}"
  LOADBALANCE_STRATEGY="${LOADBALANCE_STRATEGY:-consistent-hashing}"

  get_flag() {
    case "$1" in
    US) echo "🇺🇸" ;;
    NL) echo "🇳🇱" ;;
    DE) echo "🇩🇪" ;;
    GB) echo "🇬🇧" ;;
    FR) echo "🇫🇷" ;;
    JP) echo "🇯🇵" ;;
    SG) echo "🇸🇬" ;;
    CA) echo "🇨🇦" ;;
    AU) echo "🇦🇺" ;;
    KR) echo "🇰🇷" ;;
    IN) echo "🇮🇳" ;;
    BR) echo "🇧🇷" ;;
    IT) echo "🇮🇹" ;;
    ES) echo "🇪🇸" ;;
    PL) echo "🇵🇱" ;;
    SE) echo "🇸🇪" ;;
    FI) echo "🇫🇮" ;;
    NO) echo "🇳🇴" ;;
    CH) echo "🇨🇭" ;;
    CZ) echo "🇨🇿" ;;
    UA) echo "🇺🇦" ;;
    TR) echo "🇹🇷" ;;
    IL) echo "🇮🇱" ;;
    AE) echo "🇦🇪" ;;
    *) echo "" ;;
    esac
  }

  get_country_name() {
    case "$1" in
    US) echo "США" ;;
    NL) echo "Нидерланды" ;;
    DE) echo "Германия" ;;
    GB) echo "Великобритания" ;;
    FR) echo "Франция" ;;
    JP) echo "Япония" ;;
    SG) echo "Сингапур" ;;
    CA) echo "Канада" ;;
    AU) echo "Австралия" ;;
    KR) echo "Южная Корея" ;;
    IN) echo "Индия" ;;
    BR) echo "Бразилия" ;;
    IT) echo "Италия" ;;
    ES) echo "Испания" ;;
    PL) echo "Польша" ;;
    SE) echo "Швеция" ;;
    FI) echo "Финляндия" ;;
    NO) echo "Норвегия" ;;
    CH) echo "Швейцария" ;;
    CZ) echo "Чехия" ;;
    UA) echo "Украина" ;;
    TR) echo "Турция" ;;
    IL) echo "Израиль" ;;
    AE) echo "ОАЭ" ;;
    *) echo "$1" ;;
    esac
  }

  # родительный падеж для подписей фильтров
  get_country_name_gen() {
    case "$1" in
    US) echo "США" ;;
    NL) echo "Нидерландов" ;;
    DE) echo "Германии" ;;
    GB) echo "Великобритании" ;;
    FR) echo "Франции" ;;
    JP) echo "Японии" ;;
    SG) echo "Сингапура" ;;
    CA) echo "Канады" ;;
    AU) echo "Австралии" ;;
    KR) echo "Южной Кореи" ;;
    IN) echo "Индии" ;;
    BR) echo "Бразилии" ;;
    IT) echo "Италии" ;;
    ES) echo "Испании" ;;
    PL) echo "Польши" ;;
    SE) echo "Швеции" ;;
    FI) echo "Финляндии" ;;
    NO) echo "Норвегии" ;;
    CH) echo "Швейцарии" ;;
    CZ) echo "Чехии" ;;
    UA) echo "Украины" ;;
    TR) echo "Турции" ;;
    IL) echo "Израиля" ;;
    AE) echo "ОАЭ" ;;
    *) echo "$1" ;;
    esac
  }

  if [ -z "$SG_COUNTRIES" ]; then
    echo "stargate-area.sh: SG_COUNTRIES not set, skipping area groups generation"
    # пустые значения: envsubst не подставит мусор
    AREA_GROUPS_BLOCK=""
    AREA_GROUPS_LIST=""
    AREA_SELECTOR_PROXIES=""
    export AREA_GROUPS_BLOCK AREA_GROUPS_LIST AREA_SELECTOR_PROXIES
    return 2>/dev/null || true
    exit 0
  fi

  AREA_GROUPS_BLOCK=""
  AREA_GROUPS_LIST=""
  AREA_SELECTOR_PROXIES=""

  echo "$SG_COUNTRIES" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' >/tmp/.area_countries.$$

  while read -r CODE; do
    [ -z "$CODE" ] && continue

    CODE=$(echo "$CODE" | tr '[:lower:]' '[:upper:]')
    FLAG=$(get_flag "$CODE")
    COUNTRY_NAME=$(get_country_name "$CODE")
    COUNTRY_NAME_GEN=$(get_country_name_gen "$CODE")

    if [ -z "$FLAG" ]; then
      echo "stargate-area.sh: Unknown country code '$CODE', skipping"
      continue
    fi

    echo "stargate-area.sh: Generating groups for $CODE ($COUNTRY_NAME) $FLAG"

    AREA_GROUPS_LIST="${AREA_GROUPS_LIST}
  - ${CODE}_AUTO"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      AREA_GROUPS_LIST="${AREA_GROUPS_LIST}
  - ${CODE}_LOADBALANCE"
    fi
    AREA_GROUPS_LIST="${AREA_GROUPS_LIST}
  - ${CODE}_MANUAL
"

    AREA_SELECTOR_PROXIES="${AREA_SELECTOR_PROXIES}      - ${CODE}_AUTO"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      AREA_SELECTOR_PROXIES="${AREA_SELECTOR_PROXIES}
      - ${CODE}_LOADBALANCE"
    fi
    AREA_SELECTOR_PROXIES="${AREA_SELECTOR_PROXIES}
      - ${CODE}_MANUAL
"

    # SG_CODE: false — только флаг, true — флаг + код
    if [ "$SG_CODE" = "true" ]; then
      FILTER_PATTERN="${FLAG}|${CODE}"
      FILTER_COMMENT="Только серверы ${COUNTRY_NAME_GEN} (флаг или код)"
    else
      FILTER_PATTERN="(?i)${FLAG}"
      FILTER_COMMENT="Только серверы ${COUNTRY_NAME_GEN} (флаг)"
    fi


    AUTO_PROXIES_LIST=""
    if [ "$SG_FASTEST" = "true" ]; then
      AUTO_PROXIES_LIST="${AUTO_PROXIES_LIST}
      - ${CODE}_FASTEST"
    fi
    if [ "$SG_FAILOVER" = "true" ]; then
      AUTO_PROXIES_LIST="${AUTO_PROXIES_LIST}
      - ${CODE}_FAILOVER"
    fi
    AUTO_PROXIES_LIST="${AUTO_PROXIES_LIST}
      - AUTO"

    AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_AUTO
    type: fallback
    proxies:
      ${AUTO_PROXIES_LIST}
    <<: *health_check
"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_LOADBALANCE
    type: load-balance
    strategy: ${LOADBALANCE_STRATEGY}
    use: *providers_list
    filter: \"${FILTER_PATTERN}\"
    <<: *health_check
    hidden: false
"
    fi
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_MANUAL
    type: select
    use: *providers_list
    filter: '${FILTER_PATTERN}'    # ${FILTER_COMMENT}
"

    if [ "$SG_FASTEST" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_FASTEST
    type: url-test
    use: *providers_list
    filter: \"${FILTER_PATTERN}\"    # ${FILTER_COMMENT}
    <<: *url_test
"
    fi

    if [ "$SG_FAILOVER" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_FAILOVER
    type: fallback
    use: *providers_list
    filter: \"${FILTER_PATTERN}\"    # ${FILTER_COMMENT}
    <<: *health_check
"
    fi

  done </tmp/.area_countries.$$

  rm -f /tmp/.area_countries.$$

  export AREA_GROUPS_BLOCK
  export AREA_GROUPS_LIST
  export AREA_SELECTOR_PROXIES

  echo "stargate-area.sh: Area groups generated successfully"
fi
