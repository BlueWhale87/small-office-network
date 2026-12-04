# Expected and observed results

The evidence below comes from one completed run. Source ports, TCP sequence numbers and timing will vary on another machine.

| Test | Expected | Observed |
| --- | --- | --- |
| Employee → web server | One GET, HTTP 200, routed one hop | HTTP/1.0 200 OK and body `Office intranet`. TCP source port 41142, sequence 2247535031 and acknowledgement 2179508185 match on both sides. TTL changed from 64 to 63. |
| DHCP | Employee on 10.10.10.0/24, guest on 10.10.30.0/24 | The employee leased 10.10.10.10 and the guest 10.10.30.10. Each received its local .1 address for both router and DNS. |
| DNS | Both clients resolve the internal name | Both returned 10.10.20.10 for intranet.office.test. |
| Firewall | Employee allowed, guest denied | Employee received HTTP 200. Guest received a TCP reset, curl exit 7. The guest reject counter recorded one 60-byte packet. |
| Passive IDS | Admin page loads and alerts; guide loads without that alert | Both requests returned 200. SID 1000001 fired once, at 15:30:19 UTC. |
| Inline IPS | Admin request blocked before the web application receives it | Client port 47001 timed out after 8 seconds (curl exit 28). Snort logged a block with SID 1000002 on that port. The server capture contains the handshake and no admin GET. |
| Inline control | A new connection to the guide still succeeds | Client port 47002 received 200. Both the server capture and the web access log show GET /help/lab-admin-guide. |

[Routing captures and HTTP response](../evidence/routing) · [Leases, DNS and firewall counter](../evidence/access) · [Snort events, client output and server-side capture](../evidence/snort)

The server log contains one successful admin GET from the **earlier passive test**. The inline phase starts at 15:30:29 UTC. Use the times and source ports to correlate the two phases. In Wireshark, filter the inline server capture with `tcp.port == 47001` for the blocked flow and `tcp.port == 47002` for the control.

## What changed during testing

The first transparent-sensor attempt timed out even on the help page. A server-side capture showed incomplete TCP checksums on forwarded SYNs. Turning off transmit checksum offload and segmentation offload on the lab veth interfaces let the handshake complete. A second run showed why a single dropped packet was insufficient for this test: Snort recorded a drop, yet the web server still logged a successful admin request. The final rule blocks the matching flow.

A single-threaded HTTP server also waited on the deliberately stalled connection and held up the unrelated help-page request. Running the tiny site with Python's ThreadingHTTPServer let both connections proceed independently. The final test requires the negative control, so a general outage fails the run.

This demonstrates one path-based policy on cleartext HTTP. It does not measure production throughput or inspect encrypted traffic.

