#!/bin/bash
# Run via isolated-run.sh, passing a new evidence directory and optionally BIRD's bin directory.
set -euo pipefail
[[ ${OFFICE_SANDBOX:-} == yes && $EUID == 0 ]]
out=${1:?Supply a new absolute output directory}
bin=${2:-/usr/sbin}
[[ $out == /* && ! -e $out && -x $bin/bird && -x $bin/birdc ]]
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"; cd "$out"
nodes=(); pids=()
cleanup(){
  for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
  wait || true
  for node in "${nodes[@]}"; do ip netns del "$node"; done
}
trap cleanup EXIT
for ns in branch-client branch-router office-router office-server; do
  ip netns add "$ns"; nodes+=("$ns"); ip -n "$ns" link set lo up
done
pair(){
  ip -n "$1" link add "$2" type veth peer name "$4" netns "$3"
  ip -n "$1" link set "$2" up; ip -n "$3" link set "$4" up
}
pair branch-client eth0 branch-router lan0
pair branch-router transit office-router transit
pair office-router lan0 office-server eth0
ip -n branch-client addr add 10.10.40.10/24 dev eth0
ip -n branch-router addr add 10.10.40.1/24 dev lan0
ip -n branch-router addr add 10.10.254.1/30 dev transit
ip -n office-router addr add 10.10.254.2/30 dev transit
ip -n office-router addr add 10.10.20.1/24 dev lan0
ip -n office-server addr add 10.10.20.10/24 dev eth0
ip -n branch-client route add default via 10.10.40.1
ip -n office-server route add default via 10.10.20.1
for router in office-router branch-router; do
  ip netns exec "$router" sysctl -qw net.ipv4.ip_forward=1
  for iface in all transit lan0; do
    ip netns exec "$router" sysctl -qw "net.ipv4.conf.$iface.rp_filter=0"
  done
done
ip -n branch-router route add 10.10.20.0/24 via 10.10.254.2
ip -n office-router route add 10.10.40.0/24 via 10.10.254.1
mkdir -p /etc/netns/branch-client
echo 'nameserver 10.10.40.1' >/etc/netns/branch-client/resolv.conf
ip netns exec branch-router dnsmasq --keep-in-foreground --no-resolv --no-hosts --bind-interfaces --interface=lan0 --address=/intranet.office.test/10.10.20.10 >dns.log 2>&1 &
pids+=("$!")
ip netns exec office-server python3 -u "$here/web.py" >server.log 2>&1 &
pids+=("$!")
fetch(){ ip netns exec branch-client curl --noproxy '*' --max-time 4 -fsS -o /dev/null -w '%{http_code}\n' "$@" http://intranet.office.test/; }
for i in {1..60}; do ip netns exec office-server ss -ltnH | grep -q '10.10.20.10:80' && break; sleep .2; done
fetch >static-client.txt; grep -qx 200 static-client.txt
ip -n office-router route del 10.10.40.0/24 via 10.10.254.1
ip netns exec branch-client getent ahostsv4 intranet.office.test >fault-dns.txt
grep -q '10.10.20.10' fault-dns.txt
if ip -n office-router route get 10.10.40.10 >fault-route.txt 2>&1; then exit 1; fi
ip netns exec office-server tcpdump -n -s 0 -U -w fault-server.pcap 'tcp port 47101' 2>capture.log &
cap=$!; pids+=("$cap")
for i in {1..60}; do grep -q 'listening on' capture.log && break; sleep .2; done
if fetch --local-port 47101 >fault-client.txt 2>&1; then exit 1; else echo "curl exit=$?" >>fault-client.txt; fi
sleep 1.2; kill -INT "$cap"; wait "$cap"
tcpdump -nn -r fault-server.pcap >fault-packets.txt 2>/dev/null
grep -Fq '10.10.40.10.47101 > 10.10.20.10.80: Flags [S]' fault-packets.txt
grep -Fq '10.10.20.10.80 > 10.10.40.10.47101: Flags [S.]' fault-packets.txt
ip -n branch-router route del 10.10.20.0/24 via 10.10.254.2
for router in branch-router office-router; do
  case $router in branch-router) rid=10.10.40.1;; *) rid=10.10.20.1;; esac
  cat >"$router.conf" <<CONF
router id $rid;
protocol device {}
protocol kernel { ipv4 { export filter { if source = RTS_OSPF then accept; reject; }; }; }
protocol ospf v2 office {
  ipv4 { import all; };
  area 0 {
    interface "transit" { type ptp; hello 1; dead 5; };
    interface "lan0" { stub yes; };
  };
}
CONF
  ip netns exec "$router" "$bin/bird" -f -s "$out/$router.ctl" -P "$out/$router.pid" -c "$out/$router.conf" >"$router.log" 2>&1 &
  pids+=("$!")
done
for i in {1..60}; do
  if ip -n office-router route show 10.10.40.0/24 | grep -q 'proto bird' && ip -n branch-router route show 10.10.20.0/24 | grep -q 'proto bird'; then break; fi
  sleep 1
done
for router in office-router branch-router; do
  "$bin/birdc" -s "$out/$router.ctl" show ospf neighbors >"$router-neighbors.txt"
  grep -qi full "$router-neighbors.txt"
  ip -n "$router" route show proto bird >"$router-routes.txt"
done
grep -q '10.10.40.0/24 via 10.10.254.1' office-router-routes.txt
grep -q '10.10.20.0/24 via 10.10.254.2' branch-router-routes.txt
fetch >ospf-client.txt; grep -qx 200 ospf-client.txt
echo 'Static 200; fault resolved DNS but timed out; SYN and SYN-ACK seen at server; OSPF full and HTTP 200.'
