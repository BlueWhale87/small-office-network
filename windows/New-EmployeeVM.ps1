param(
  [Parameter(Mandatory)][string]$InstallerIso,
  [Parameter(Mandatory)][string]$VmFolder,
  [string]$Name = 'Office-Employee'
)
$ErrorActionPreference='Stop'
$vbox=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
if (!(Test-Path -LiteralPath $vbox)){throw 'Install Oracle VirtualBox 7.2 first.'}
$iso=(Resolve-Path -LiteralPath $InstallerIso).Path
if((Get-Item -LiteralPath $iso).Extension -ne '.iso'){throw 'Provide a Windows 11 installation ISO.'}
$vmPath=Join-Path $VmFolder $Name
if(Test-Path -LiteralPath $vmPath){throw "This folder already exists. Preserving $vmPath."}
function Invoke-VBox([string[]]$Options) {
    & $vbox @Options
    if($LASTEXITCODE){throw "VBoxManage failed during $($Options[0])."}
}
Invoke-VBox @('createvm','--name',$Name,'--ostype','Windows11_64','--basefolder',$VmFolder,'--register')
Invoke-VBox @('modifyvm',$Name,'--memory','6144','--cpus','2','--firmware','efi','--tpm-type','2.0','--ioapic','on','--graphicscontroller','vboxsvga','--vram','128','--nic1','nat','--boot1','dvd','--boot2','disk')
Invoke-VBox @('modifynvram',$Name,'inituefivarstore')
Invoke-VBox @('modifynvram',$Name,'enrollmssignatures')
Invoke-VBox @('modifynvram',$Name,'enrollorclpk')
$disk=Join-Path $vmPath 'employee.vdi'
Invoke-VBox @('createmedium','disk','--filename',$disk,'--size','81920','--format','VDI','--variant','Standard')
Invoke-VBox @('storagectl',$Name,'--name','SATA','--add','sata','--controller','IntelAhci')
Invoke-VBox @('storageattach',$Name,'--storagectl','SATA','--port','0','--device','0','--type','hdd','--medium',$disk)
Invoke-VBox @('storageattach',$Name,'--storagectl','SATA','--port','1','--device','0','--type','dvddrive','--medium',$iso)
Invoke-VBox @('startvm',$Name,'--type','gui')
