param([string]$Runtime = 'D:\Homelab\runtime', [int]$Port = 42222)
$ErrorActionPreference = 'Stop'
$binary = Join-Path $Runtime 'qemu\qemu-system-x86_64.exe'
foreach ($path in @($binary, "$Runtime\office.qcow2", "$Runtime\seed.iso")) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing $path. See docs/windows.md." }
}
if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
    throw "Port $Port is already listening. Check whether the VM is running."
}
$options = @('-name office-lab -L qemu/share', '-machine q35,accel=tcg -cpu max -smp 4 -m 4096',
    '-drive file=office.qcow2,if=virtio,format=qcow2',
    '-drive file=seed.iso,media=cdrom,readonly=on',
    "-nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$Port-:22",
    '-display none -serial file:console.log -monitor none')
$vm = Start-Process -FilePath $binary -WorkingDirectory $Runtime -ArgumentList $options -WindowStyle Hidden -PassThru -RedirectStandardError (Join-Path $Runtime 'qemu-stderr.log')
Write-Output "Started office-lab (PID $($vm.Id)). SSH is available after Ubuntu boots on port $Port."

