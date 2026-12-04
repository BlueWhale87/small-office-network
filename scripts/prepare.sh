#!/bin/bash
set -euo pipefail
[[ $EUID == 0 ]] || { echo "Run with sudo"; exit 1; }
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=2 update
apt-get install -y --no-install-recommends iproute2 ethtool tcpdump dnsmasq-base nftables busybox-static curl python3 ca-certificates
# Ubuntu Noble ships Snort 2. Use Alpine's signed Snort 3 and DAQ packages in a
# separate userspace, sharing only the guest kernel and the selected namespace.
version=3.23.8
archive=alpine-minirootfs-$version-x86_64.tar.gz
digest=56e2810205c17a5dff78cdd7b2c2af4ccdef16f18d765d5bb0f527438b136676
root=/opt/office-lab-snort
mkdir -p "$root"
cache=/var/tmp/$archive
if [[ ! -f $cache ]]; then
  curl -fLSs --retry 3 "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/x86_64/$archive" -o "$cache"
fi
echo "$digest  $cache" | sha256sum -c -
if [[ ! -x $root/sbin/apk ]]; then tar xzf "$cache" -C "$root"; fi
cp -L /etc/resolv.conf "$root/etc/resolv.conf"
# In a minimal guest, the host root and guest share a clock and CA bundle.
cp /etc/ssl/certs/ca-certificates.crt "$root/etc/ssl/certs/ca-certificates.crt"
chroot "$root" /sbin/apk add --no-cache snort coreutils
chroot "$root" /usr/bin/snort -V
chroot "$root" /usr/bin/snort --daq-list

