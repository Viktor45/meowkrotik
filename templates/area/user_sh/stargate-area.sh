#!/bin/sh

# ============================================================================
# Генератор переключателей по странам из SG_COUNTRIES для stargate-area.yaml
# Источник: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/stargate-area.yaml
# Дополнение: https://raw.githubusercontent.com/Viktor45/meowkrotik/refs/heads/main/templates/area/user_sh/stargate-area.sh
# ============================================================================

# basename: работает и для плоского CONFIG, и для area/stargate-area.yaml
if [ "${CONFIG##*/}" = "stargate-area.yaml" ]; then
  # SG_COUNTRIES="US,NL,DE"; SG_CODE=false — фильтр по флагу, true — флаг + код
  # SG_FASTEST/SG_FAILOVER/SG_LOADBALANCE=false отключают эти группы
  # SG_HIDDEN=true скрывает автоматические группы XX_AUTO/XX_FASTEST/
  # XX_FAILOVER и AREA_AUTO/AREA_FASTEST/AREA_FAILOVER в панели
  # При 2+ валидных странах создаются ещё и объединённые группы всех стран:
  # AREA_AUTO/AREA_LOADBALANCE/AREA_MANUAL/AREA_FASTEST/AREA_FAILOVER
  SG_CODE="${SG_CODE:-false}"
  SG_FASTEST="${SG_FASTEST:-true}"
  SG_FAILOVER="${SG_FAILOVER:-true}"
  SG_LOADBALANCE="${SG_LOADBALANCE:-true}"
  LOADBALANCE_STRATEGY="${LOADBALANCE_STRATEGY:-consistent-hashing}"
  SG_HIDDEN="${SG_HIDDEN:-false}"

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
  AREA_VALID_COUNT=0
  ALL_FILTER_PARTS=""
  ALL_CODES=""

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

    # накопление для объединённых AREA_* групп (вставляются перед группами стран)
    AREA_VALID_COUNT=$((AREA_VALID_COUNT + 1))
    if [ -z "$ALL_CODES" ]; then
      ALL_CODES="${CODE}"
    else
      ALL_CODES="${ALL_CODES}, ${CODE}"
    fi
    if [ "$SG_CODE" = "true" ]; then
      ALL_FILTER_PARTS="${ALL_FILTER_PARTS:+${ALL_FILTER_PARTS}|}${FLAG}|${CODE}"
    else
      ALL_FILTER_PARTS="${ALL_FILTER_PARTS:+${ALL_FILTER_PARTS}|}${FLAG}"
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
    hidden: ${SG_HIDDEN}
    proxies:
      ${AUTO_PROXIES_LIST}
    <<: *health_check
"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_LOADBALANCE
    type: load-balance
    strategy: ${LOADBALANCE_STRATEGY}
    include-all: true
    include-all-proxies: true
    filter: \"${FILTER_PATTERN}\"
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    <<: *health_check
    hidden: false
"
    fi
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_MANUAL
    type: select
    include-all: true
    include-all-proxies: true
    filter: '${FILTER_PATTERN}'    # ${FILTER_COMMENT}
"

    if [ "$SG_FASTEST" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_FASTEST
    type: url-test
    include-all: true
    include-all-proxies: true
    filter: \"${FILTER_PATTERN}\"    # ${FILTER_COMMENT}
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    hidden: ${SG_HIDDEN}
    <<: *url_test
"
    fi

    if [ "$SG_FAILOVER" = "true" ]; then
      AREA_GROUPS_BLOCK="${AREA_GROUPS_BLOCK}
  - name: ${CODE}_FAILOVER
    type: fallback
    include-all: true
    include-all-proxies: true
    filter: \"${FILTER_PATTERN}\"    # ${FILTER_COMMENT}
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    hidden: ${SG_HIDDEN}
    <<: *health_check
"
    fi

  done </tmp/.area_countries.$$

  rm -f /tmp/.area_countries.$$

  # Объединённые AREA_* группы всех выбранных стран: только при 2+ валидных
  # странах — при одной они полностью дублируют группу этой страны
  if [ "$AREA_VALID_COUNT" -ge 2 ]; then
    echo "stargate-area.sh: Generating combined AREA groups for $ALL_CODES"

    if [ "$SG_CODE" = "true" ]; then
      ALL_FILTER="${ALL_FILTER_PARTS}"
    else
      ALL_FILTER="(?i)${ALL_FILTER_PARTS}"
    fi

    COMBINED_LIST="
  - AREA_AUTO"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      COMBINED_LIST="${COMBINED_LIST}
  - AREA_LOADBALANCE"
    fi
    COMBINED_LIST="${COMBINED_LIST}
  - AREA_MANUAL
"

    COMBINED_PROXIES="      - AREA_AUTO"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      COMBINED_PROXIES="${COMBINED_PROXIES}
      - AREA_LOADBALANCE"
    fi
    COMBINED_PROXIES="${COMBINED_PROXIES}
      - AREA_MANUAL
"

    AREA_AUTO_PROXIES=""
    if [ "$SG_FASTEST" = "true" ]; then
      AREA_AUTO_PROXIES="${AREA_AUTO_PROXIES}
      - AREA_FASTEST"
    fi
    if [ "$SG_FAILOVER" = "true" ]; then
      AREA_AUTO_PROXIES="${AREA_AUTO_PROXIES}
      - AREA_FAILOVER"
    fi
    # если все выбранные страны недоступны — откат на общий AUTO
    AREA_AUTO_PROXIES="${AREA_AUTO_PROXIES}
      - AUTO"

    COMBINED_BLOCK="
  - name: AREA_AUTO
    type: fallback
    hidden: ${SG_HIDDEN}
    proxies:
      ${AREA_AUTO_PROXIES}
    <<: *health_check
"
    if [ "$SG_LOADBALANCE" = "true" ]; then
      COMBINED_BLOCK="${COMBINED_BLOCK}
  - name: AREA_LOADBALANCE
    type: load-balance
    strategy: ${LOADBALANCE_STRATEGY}
    include-all: true
    include-all-proxies: true
    filter: \"${ALL_FILTER}\"
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    <<: *health_check
    hidden: false
"
    fi
    COMBINED_BLOCK="${COMBINED_BLOCK}
  - name: AREA_MANUAL
    type: select
    include-all: true
    include-all-proxies: true
    filter: '${ALL_FILTER}'
"
    if [ "$SG_FASTEST" = "true" ]; then
      COMBINED_BLOCK="${COMBINED_BLOCK}
  - name: AREA_FASTEST
    type: url-test
    include-all: true
    include-all-proxies: true
    filter: \"${ALL_FILTER}\"
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    hidden: ${SG_HIDDEN}
    <<: *url_test
"
    fi
    if [ "$SG_FAILOVER" = "true" ]; then
      COMBINED_BLOCK="${COMBINED_BLOCK}
  - name: AREA_FAILOVER
    type: fallback
    include-all: true
    include-all-proxies: true
    filter: \"${ALL_FILTER}\"
    exclude-type: *exclude_wg
    exclude-filter: *exclude_ru
    hidden: ${SG_HIDDEN}
    <<: *health_check
"
    fi

    AREA_GROUPS_LIST="${COMBINED_LIST}${AREA_GROUPS_LIST}"
    AREA_SELECTOR_PROXIES="${COMBINED_PROXIES}${AREA_SELECTOR_PROXIES}"
    AREA_GROUPS_BLOCK="${COMBINED_BLOCK}${AREA_GROUPS_BLOCK}"
  elif [ "$AREA_VALID_COUNT" -eq 1 ]; then
    echo "stargate-area.sh: Only one valid country, combined AREA groups skipped"
  fi

  export AREA_GROUPS_BLOCK
  export AREA_GROUPS_LIST
  export AREA_SELECTOR_PROXIES

  echo "stargate-area.sh: Area groups generated successfully"
fi
