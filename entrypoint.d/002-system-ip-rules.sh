#!/bin/sh
# RouterOS 7.22 добавляет ранние main/default правила — удаляем их
# и гарантируем системные приоритеты 32766/32767.

ip rule | awk '
/lookup main/ && $1+0 < 32766 {gsub(":","",$1); print $1}
/lookup default/ && $1+0 < 32767 {gsub(":","",$1); print $1}
' | while read -r prio; do
    ip rule del priority "$prio" 2>/dev/null
done

ip rule | grep -q "lookup main" || ip rule add lookup main priority 32766
ip rule | grep -q "lookup default" || ip rule add lookup default priority 32767
