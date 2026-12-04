# Network topology

```mermaid
flowchart LR
    E["Employee · 10.10.10.10/24"] ---|"capture A"| R["Router + DHCP/DNS<br/>emp0 · 10.10.10.1/24<br/>srv0 · 10.10.20.1/24<br/>guest0 · 10.10.30.1/24"]
    G["Guest · 10.10.30.10/24"] --- R
    R ---|"capture B · srv0"| S["Web · 10.10.20.10/24<br/>intranet.office.test"]
```

In the routing and passive IDS tests, the router and web server share a veth pair. Passive Snort listens on srv0. For the IPS test, the runner inserts the sensor between the router and server as shown below. The sensor has two unnumbered interfaces and is the only path between those endpoints.

```mermaid
flowchart LR
    R["Router · srv0"] --- A["to-router"]
    A --- I["Snort 3 inline · AFPacket"]
    I --- B["to-web"]
    B --- W["Web · eth0<br/>server-side capture"]
```

All links shown are inside one Ubuntu VM. Only the router namespace enables IPv4 forwarding. The management NIC belongs to the VM's root namespace and has no link into this topology.

