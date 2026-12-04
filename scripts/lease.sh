#!/bin/sh
set -eu
case "$1" in
    deconfig) ip -4 addr flush dev "$interface" ;;
    bound|renew)
        test "$subnet" = 255.255.255.0
        ip addr replace "$ip/24" dev "$interface"
        ip route replace default via "${router%% *}" dev "$interface"
        printf 'nameserver %s\n' "${dns%% *}" > /etc/resolv.conf
        printf 'DHCP address=%s mask=%s router=%s dns=%s\n' "$ip" "$subnet" "$router" "$dns"
        ;;
esac
