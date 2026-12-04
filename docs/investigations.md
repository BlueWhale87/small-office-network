# Office investigations

## Case 01 · Did the admin request reach the server?

**Disposition:** expected lab activity; inline prevention confirmed for the tested request. The client was 10.10.10.10, the site was 10.10.20.10 and the inline source port was 47001. DNS resolved the site. Passive Snort SID 1000001 and a web 200 established the baseline. Inline SID 1000002 recorded a block. The client timed out, the server capture contained a handshake without an admin GET, and a subsequent help request on port 47002 received 200. This supports a decision about this captured flow. It does not establish user intent or make a claim about other traffic.

[Open the clickable timeline](https://syedfahmi.com/lab/office-incident/) · [Raw evidence](../evidence/soc)

A SQLite full-text index on the lab VM combines DNS packet summaries, Snort events, client outcomes, server-side TCP summaries and access logs. It is a local, batch investigation of a controlled run. Click any timeline finding for the raw records, or search the evidence drawer by port, path or message. Times are UTC. The sensor and packet capture have microsecond precision; the web log records seconds.

To reproduce on the prepared Ubuntu VM, from the checkout:

```bash
chmod +x scripts/*.sh
sudo bash scripts/isolated-run.sh bash scripts/run.sh "$HOME/office-soc-01" all
python3 scripts/soc.py index "$HOME/office-soc-01" "$HOME/office.sqlite3" "$HOME/timeline.html"
python3 scripts/soc.py search "$HOME/office.sqlite3" 47001
```

The indexer replaces its batch on reindex. Give a second investigation its own database and output file to preserve the first. The published HTML links refer to the evidence snapshot in this repository. A fresh run produces its own timestamps, ports and sequence numbers.

## Case 02 · DNS works, but HTTP times out

```mermaid
flowchart LR
    C["Branch client · 10.10.40.10"] --- R1["Branch router · 10.10.40.1"]
    R1 ---|"10.10.254.1 ↔ 10.10.254.2 /30"| R2["Office router · 10.10.20.1"]
    R2 --- W["Web · 10.10.20.10"]
```

| Stage | Prediction | Observation |
|---|---|---|
| Static routes on both routers | HTTP works | HTTP 200 |
| Remove the office route back to the branch | DNS still resolves locally. The handshake fails. | Client resolved 10.10.20.10 and timed out. Server-side capture shows incoming SYN and outgoing SYN-ACK. The office router reported that the branch was unreachable. |
| Remove the remaining static route and start OSPF | Each router learns the remote subnet. | Both neighbors reported Full/PtP, both kernel routes were installed by BIRD, and the client received 200. |

[Client, route tables, neighbor states and capture](../evidence/branch)

The exercise runs in private namespaces in the Ubuntu VM. Reverse-path filtering is disabled on the two simulated routers so the teaching fault specifically affects the return trip. To repeat, use BIRD 2. The package can be extracted without starting a routing daemon in the guest's normal network namespace:

```bash
sudo apt-get install -y libssh-gcrypt-4
mkdir -p "$HOME/office-bird"
(cd "$HOME/office-bird" && apt-get download bird2 && dpkg-deb -x ./*.deb .)
sudo bash scripts/isolated-run.sh bash scripts/branch.sh "$HOME/office-branch-01" "$HOME/office-bird/usr/sbin"
```

## Windows sign-in exercise

[Guest-only collection script](../windows/Record-EmployeeSignins.ps1). Run inside the dedicated Windows guest as an administrator. It creates a temporary standard account, requests two deliberately unsuccessful and one successful local-account logon of type 3, then reads Security events 4625 and 4624. It deletes the account and exports only the matching timestamps, account name, logon type, status fields and record IDs. Guest logon auditing stays enabled. These are controlled network-type sign-ins, not an interactive desktop sign-in or an incident involving a real employee. Only an export from an actual Windows run verifies this exercise.

For a new VirtualBox guest, run `windows/New-EmployeeVM.ps1 -InstallerIso <Windows-11-ISO> -VmFolder <VM-directory>` on the host. It creates an 80 GiB grow-on-demand guest disk, 6 GiB RAM, two vCPUs, EFI and a virtual TPM. Use the guest console to complete Windows setup. Its initial NAT adapter is for setup. Power the guest off before attaching the small lab tools disk, then disconnect the virtual network cable for the local sign-in exercise. Keep the host Security log outside this workflow.

Copy the guest export to the Ubuntu VM. From the case directory run:

```bash
python3 scripts/soc.py import-windows windows-signins.json office.sqlite3
python3 scripts/soc.py search office.sqlite3 OfficeLabEmployee
```

The importer keeps the latest dedicated endpoint batch alongside the network evidence. The record ID identifies an individual entry in the guest's Security log. Event IDs 4624 and 4625 identify success and failure, respectively. The endpoint exercise is independent of the earlier HTTP incident.
