"""Compare the actual HTTP request at both router interfaces (Ethernet pcaps)."""
import ipaddress
import struct
import sys
from pathlib import Path

def request(path):
    data = Path(path).read_bytes()
    order = {b"\xd4\xc3\xb2\xa1": "<", b"\xa1\xb2\xc3\xd4": ">"}[data[:4]]
    assert struct.unpack_from(order + "I", data, 20)[0] == 1, "Expected Ethernet"
    offset = 24
    matches = []
    while offset < len(data):
        length = struct.unpack_from(order + "I", data, offset + 8)[0]
        frame = data[offset + 16:offset + 16 + length]
        offset += 16 + length
        if frame[12:14] != b"\x08\x00" or frame[23] != 6:
            continue
        ip = frame[14:]
        tcp = ip[(ip[0] & 15) * 4:int.from_bytes(ip[2:4], "big")]
        payload = tcp[(tcp[12] >> 4) * 4:]
        if payload.startswith(b"GET / HTTP/") and b"X-Lab-Probe: routing-one" in payload:
            src, dst = (str(ipaddress.ip_address(ip[i:i+4])) for i in (12, 16))
            sport, dport, seq, ack = struct.unpack_from("!HHII", tcp)
            matches.append(((src, dst, sport, dport, seq, ack, bytes(ip[4:6]), payload), ip[8]))
    assert len(matches) == 1, f"{path}: expected one probe, found {len(matches)}"
    return matches[0]

a, ttl_in = request(sys.argv[1])
b, ttl_out = request(sys.argv[2])
assert a == b and ttl_in == ttl_out + 1
assert a[:2] == ("10.10.10.10", "10.10.20.10") and a[3] == 80
print(f"Matched one GET / on both interfaces: {a[0]}:{a[2]} -> {a[1]}:{a[3]}")
print(f"TCP seq={a[4]} ack={a[5]}; identical HTTP bytes and IPv4 ID; TTL {ttl_in} -> {ttl_out}")

