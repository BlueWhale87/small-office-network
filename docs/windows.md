# The Windows host

Windows 11 Pro build 26200 reported an Intel Core i7-12700F with 12 physical cores and 20 logical processors, 31.8 GiB usable RAM and 16.7 GiB available at inspection. Firmware virtualization, VM monitor extensions and second-level address translation were enabled. Hyper-V, Windows Hypervisor Platform, Virtual Machine Platform and WSL were disabled. A VirtualBox extension-pack directory remained, but the VM manager and drivers were absent.

The VM used QEMU 11.1.0 in software-emulation mode, four vCPUs, 4 GiB RAM and a dynamically allocated 32 GiB virtual disk. C: had 4.6 GiB free; D: had 161 GiB free. Everything large belongs on D:. The VM used NAT for guest package downloads and exposed SSH only on Windows loopback. The simulated office networks had no interface on that NAT segment. Software emulation requires no Windows feature change and suffices for functional tests. Throughput and latency from this setup are unsuitable for sizing a production sensor. For heavier labs, this hardware also supports Windows Hyper-V.

## Reopen the existing VM

Run `scripts/Start-LabVM.ps1` in PowerShell. Once Ubuntu has booted, connect with the following command.

```powershell
ssh -p 42222 -i D:\Homelab\runtime\lab_ed25519 lab@127.0.0.1
```

In the guest, run `sudo poweroff` when finished. The next launch reuses the same disk. Keep the SSH private key and VM disk outside Git.

## Rebuild from scratch

The Linux procedure in the README works in any disposable Ubuntu 24.04 x86-64 VM. To reproduce the recorded Windows layout:

1. Obtain [QEMU for Windows](https://www.qemu.org/download/#windows). This run used a Windows Package Manager download of `SoftwareFreedomConservancy.QEMU`, which verified the installer hash. Place the QEMU executables and their companion DLLs and firmware under `D:\Homelab\runtime\qemu`.
2. Download the [Ubuntu 24.04 cloud image and SHA256SUMS](https://cloud-images.ubuntu.com/releases/24.04/release/). Verify the amd64 image, save it as `ubuntu.img`, then run the command below **only for a new disk**. Keep the base image in place because the writable disk uses it as a backing file. The tested base SHA-256 was `04e8f2461a16a44e78a370284471f29616cdd9baf1893df25807b71f985b6c94`.
3. In the runtime directory, create an SSH key pair named `lab_ed25519` and a [NoCloud seed ISO](https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html) named `seed.iso`, with volume label `cidata`. Use the two files below. The Windows build used the built-in IMAPI2 filesystem image writer; on Linux, `cloud-localds seed.iso user-data meta-data` creates the equivalent seed.
4. Run the launcher and copy the lab scripts into the VM using SCP. The README shows the guest commands.

```powershell
cd D:\Homelab\runtime
.\qemu\qemu-img.exe create -f qcow2 -F qcow2 -b ubuntu.img office.qcow2 32G
ssh-keygen -t ed25519 -f lab_ed25519
```

**user-data**

```yaml
#cloud-config
users:
  - name: lab
    groups: [adm, sudo]
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - REPLACE_WITH_CONTENTS_OF_lab_ed25519.pub
ssh_pwauth: false
disable_root: true
```

**meta-data**

```yaml
instance-id: small-office-v1
local-hostname: office-lab
```

