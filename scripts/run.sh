#!/bin/bash
set -Eeuo pipefail
# Usage: sudo bash scripts/run.sh /absolute/path/to/new-evidence [routing|all|explore]
[[ $EUID == 0 ]] || { echo "Run with sudo"; exit 1; }
if [[ ${LAB_PRIVATE_MOUNT:-} != yes && ${2:-all} != explore ]]; then
  exec unshare --mount --propagation private env LAB_PRIVATE_MOUNT=yes bash "$0" "$@"
fi
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?Supply a new directory for evidence}
mode=${2:-all}
[[ $out = /* && ! -e $out && ( $mode == routing || $mode == all || $mode == explore ) ]]
mkdir -p "$out"
cd "$out"
emp=office-employee; rt=office-router; web=office-server; guest=office-guest; sensor=office-sensor
for ns in "$emp" "$rt" "$web" "$guest" "$sensor"; do
  [[ ! -e /run/netns/$ns && ! -e /etc/netns/$ns ]] || { echo "Lab name in use: $ns"; exit 1; }
done
# veth pairs are created directly inside namespaces, never on the VM's uplink.
created=(); jobs_lab=(); configs=()
cleanup() {
  set +e
  for p in "${jobs_lab[@]}"; do kill -TERM "$p" 2>/dev/null; done
  for ns in "${created[@]}"; do ip netns pids "$ns" | xargs -r kill -TERM 2>/dev/null; done
  wait
  for ns in "${created[@]}"; do ip netns del "$ns"; done
  for ns in "${configs[@]}"; do rm -f "/etc/netns/$ns/resolv.conf"; rmdir "/etc/netns/$ns"; done
}
trap cleanup EXIT
nsadd(){ ip netns add "$1"; created+=("$1"); ip -n "$1" link set lo up; }
in_ns(){ ip netns exec "$@"; }
pair(){
  ip -n "$1" link add "$2" type veth peer name "$4" netns "$3"
  ip -n "$1" link set "$2" up
  ip -n "$3" link set "$4" up
  # AFPacket reinjects bytes; complete TCP checksums before they reach it.
  ip netns exec "$1" ethtool -K "$2" tx off tso off gso off gro off >/dev/null
  ip netns exec "$3" ethtool -K "$4" tx off tso off gso off gro off >/dev/null
}
wait_for(){
  local p=$1 file=$2 pattern=$3
  for ((i=0;i<180;i++)); do
    if grep -qiE "$pattern" "$file" 2>/dev/null; then return; fi
    kill -0 "$p" 2>/dev/null || { tail -30 "$file"; return 1; }
    sleep .25
  done
  tail -30 "$file"; return 1
}
capture(){
  ip netns exec "$1" tcpdump -nn -U -s 0 -i "$2" -w "$3.pcap" "$4" 2>"$3.capture" &
  cap=$!; jobs_lab+=("$cap"); wait_for "$cap" "$3.capture" 'listening on'
}
stop_capture(){ kill -INT "$1"; wait "$1"; }
nsadd "$emp"; nsadd "$rt"; nsadd "$web"
pair "$emp" eth0 "$rt" emp0
pair "$rt" srv0 "$web" eth0
ip -n "$emp" link set eth0 address 02:00:00:10:00:10
ip -n "$emp" addr add 10.10.10.10/24 dev eth0
ip -n "$rt" addr add 10.10.10.1/24 dev emp0
ip -n "$rt" addr add 10.10.20.1/24 dev srv0
ip -n "$web" addr add 10.10.20.10/24 dev eth0
ip -n "$emp" route add default via 10.10.10.1
ip -n "$web" route add default via 10.10.20.1
in_ns "$rt" sysctl -qw net.ipv4.ip_forward=1
ip netns exec "$web" python3 -u "$here/web.py" >server.log 2>&1 &
server=$!; jobs_lab+=("$server")
for ((i=0;i<100;i++)); do in_ns "$web" ss -ltnH | grep -q '10.10.20.10:80' && break; sleep .1; done
for ns in "$emp" "$rt" "$web"; do echo "[$ns]"; ip -n "$ns" -br addr; ip -n "$ns" route; done >interfaces.txt
capture "$rt" emp0 employee-side 'tcp port 80'; cap_a=$cap
capture "$rt" srv0 server-side 'tcp port 80'; cap_b=$cap
in_ns "$emp" curl --noproxy '*' -fsS --max-time 12 -D routing-headers.txt -H 'X-Lab-Probe: routing-one' http://10.10.20.10/ >routing-body.txt
sleep 1.5
stop_capture "$cap_a"; stop_capture "$cap_b"
grep -E '^HTTP/[0-9.]+ 200 OK' routing-headers.txt
python3 "$here/match_request.py" employee-side.pcap server-side.pcap | tee routing-match.txt
[[ $mode != routing ]] || exit 0

nsadd "$guest"; pair "$guest" eth0 "$rt" guest0
ip -n "$guest" link set eth0 address 02:00:00:30:00:10
ip -n "$rt" addr add 10.10.30.1/24 dev guest0
for ns in "$emp" "$guest"; do
  mkdir -p "/etc/netns/$ns"; configs+=("$ns"); touch "/etc/netns/$ns/resolv.conf"
done
cat >dnsmasq.conf <<CONF
interface=emp0
interface=guest0
bind-interfaces
no-resolv
no-hosts
address=/intranet.office.test/10.10.20.10
dhcp-authoritative
dhcp-range=10.10.10.10,10.10.10.19,255.255.255.0,1h
dhcp-range=10.10.30.10,10.10.30.19,255.255.255.0,1h
dhcp-host=02:00:00:10:00:10,10.10.10.10
dhcp-host=02:00:00:30:00:10,10.10.30.10
dhcp-leasefile=$out/leases.txt
log-dhcp
user=root
CONF
ip netns exec "$rt" dnsmasq --keep-in-foreground --conf-file="$out/dnsmasq.conf" --log-facility=- >dhcp-server.log 2>&1 &
dns=$!; jobs_lab+=("$dns"); wait_for "$dns" dhcp-server.log 'started, version'
ip -n "$emp" -4 route flush dev eth0
for ns in "$emp" "$guest"; do
  in_ns "$ns" busybox udhcpc -n -q -i eth0 -s "$here/lease.sh" >"$ns-lease.txt" 2>&1
  in_ns "$ns" getent ahostsv4 intranet.office.test >"$ns-dns.txt"
  grep -q '^10.10.20.10 ' "$ns-dns.txt"
done
grep -q 'DHCP address=10.10.10.10' "$emp-lease.txt"
grep -q 'DHCP address=10.10.30.10' "$guest-lease.txt"
in_ns "$rt" nft -f - <<'RULES'
table inet office {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "emp0" oifname "srv0" ip daddr 10.10.20.10 tcp dport 80 accept
    iifname "guest0" oifname "srv0" ip daddr 10.10.20.10 tcp dport 80 counter reject with tcp reset
  }
}
RULES
url=http://intranet.office.test
if [[ $mode == all ]]; then
  capture "$rt" emp0 soc-dns 'udp port 53'; dns_cap=$cap
fi
fetch(){ in_ns "$emp" curl --noproxy '*' -fsS --max-time 8 -o /dev/null -w '%{http_code}\n' "$@"; }
fetch "$url/" >employee-allow.txt
grep -qx 200 employee-allow.txt
if in_ns "$guest" curl --noproxy '*' -sS --max-time 5 -o /dev/null -w 'HTTP %{http_code}\n' "$url/" >guest-deny.txt 2>&1; then exit 1; else echo "curl exit=$?" >>guest-deny.txt; fi
in_ns "$rt" nft list chain inet office forward >firewall.txt
grep -Eq 'counter packets [1-9][0-9]* bytes .*reject' firewall.txt
echo 'DHCP, DNS, employee allow and guest deny verified.'

if [[ $mode == explore ]]; then
  # Leave the named namespaces visible to other shells in the Ubuntu guest.
  ip -n "$emp" route get 10.10.20.10 | tee employee-route.txt
  ip -n "$rt" route get 10.10.20.10 from 10.10.10.10 iif emp0 | tee router-route.txt
  ip -n "$rt" route get 10.10.10.10 from 10.10.20.10 iif srv0 | tee return-route.txt
  ip -n "$rt" neigh show | tee router-neighbors.txt
  echo 'Live routing lab ready.'
  trap 'exit 0' TERM INT
  wait "$server"
  exit 0
fi

root=/opt/office-lab-snort
mount --bind /dev "$root/dev"
mount -t proc proc "$root/proc"
mount --bind /sys "$root/sys"
mkdir -p "$root/evidence"; mount --bind "$out" "$root/evidence"
cat >ids.rules <<'RULE'
alert http 10.10.10.0/24 any -> 10.10.20.10 80 (msg:"Office lab exact admin path"; flow:to_server,established; http_uri:path; content:"/lab-admin"; bufferlen:10; sid:1000001; rev:1;)
RULE
sed 's/^alert /block /; s/sid:1000001/sid:1000002/' ids.rules >ips.rules
snort_args=(-c /etc/snort/snort.lua -A alert_fast)
start_snort(){
  local ns=$1 mode=$2; shift 2
  ip netns exec "$ns" chroot "$root" /usr/bin/stdbuf -oL -eL /usr/bin/snort "${snort_args[@]}" -R "/evidence/$mode.rules" "$@" >"$mode.log" 2>&1 &
  sn=$!; jobs_lab+=("$sn"); wait_for "$sn" "$mode.log" 'Commencing packet processing'
}
stop_snort(){ kill -INT "$sn"; wait "$sn"; }
chroot "$root" /usr/bin/snort -V >snort-version.txt 2>&1
start_snort "$rt" ids --daq pcap -i srv0
fetch "$url/lab-admin" >ids-client.txt
fetch "$url/help/lab-admin-guide" >ids-guide.txt
sleep 1; stop_snort
grep -qx 200 ids-client.txt; grep -qx 200 ids-guide.txt
[[ $(grep -c '\[1:1000001:1\]' ids.log) == 1 ]]
echo 'Passive detection and help-page control verified.'

nsadd "$sensor"
ip -n "$rt" addr del 10.10.20.1/24 dev srv0
ip -n "$rt" link set srv0 netns "$sensor"
ip -n "$sensor" link set srv0 name to-web
ip -n "$sensor" link set to-web up
pair "$rt" srv0 "$sensor" to-router
ip -n "$rt" addr add 10.10.20.1/24 dev srv0
ip -n "$web" neigh flush dev eth0
start_snort "$sensor" ips -Q --lua "ips.mode='inline'" --daq afpacket -i to-router:to-web
capture "$web" eth0 ips-server 'tcp port 80'
# Distinct source ports associate the blocked request and control with the traces.
if fetch --local-port 47001 "$url/lab-admin" >ips-client.txt 2>&1; then echo 'Unexpected allow'; exit 1; else echo "curl exit=$?" >>ips-client.txt; fi
date -u '+%Y-%m-%dT%H:%M:%S.%6NZ' >ips-client-finished.txt
fetch --local-port 47002 "$url/help/lab-admin-guide" >ips-guide.txt
grep -qx 200 ips-guide.txt
sleep 1.5; stop_capture "$cap"; stop_snort
stop_capture "$dns_cap"
TZ=UTC tcpdump -nn -tttt -r soc-dns.pcap >soc-dns.txt 2>/dev/null
grep -E '\[1:1000002:1\].*10.10.10.10:47001' ips.log >ips-event.txt
tcpdump -nn -A -r ips-server.pcap >ips-server-trace.txt 2>/dev/null
grep -q '47001' ips-server-trace.txt
if grep -Fq 'GET /lab-admin HTTP/' ips-server-trace.txt; then echo 'Blocked payload reached server'; exit 1; fi
grep -Fq 'GET /help/lab-admin-guide HTTP/' ips-server-trace.txt
[[ $(grep -Fc 'GET /lab-admin HTTP/' server.log) == 1 ]]
[[ $(grep -Fc 'GET /help/lab-admin-guide HTTP/' server.log) == 2 ]]
echo 'Live inline block, matching alert, server-side absence and allowed control verified.'

