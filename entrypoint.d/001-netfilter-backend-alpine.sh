#!/bin/sh
# Выбор бэкенда файрвола и маскарад.
# Отличия от upstream 001-netfilter-backend-alpine.sh: оба бэкенда (nftables и
# iptables-legacy) запечены в образ, поэтому пакеты во время старта не ставятся
# и не удаляются — на роутере может не быть интернета.

if [ -f /etc/alpine-release ]; then
    OS="alpine"
else
    OS="other"
fi

# На RouterOS /proc/modules пуст — значит nf_tables считаем отсутствующим
lsmod 2>/dev/null | grep -q '^nf_tables' && NFT_CORE=1 || NFT_CORE=0

# Бэкенд: nft требует nf_tables в ядре, иначе iptables
if [ "${IPTABLES:-0}" -eq 1 ] || [ "$NFT_CORE" -eq 0 ]; then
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

# Маскарад исходящих соединений контейнера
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
