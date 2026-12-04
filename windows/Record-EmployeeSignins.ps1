# Run in an elevated PowerShell window INSIDE the disposable Windows guest.
# Exports only the new test account's selected audit fields. No passwords are exported.
#Requires -RunAsAdministrator
param([string]$OutputDirectory = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
$model = (Get-CimInstance Win32_ComputerSystem).Model
if ($model -notmatch 'VirtualBox|Virtual Machine|VMware Virtual|Standard PC|QEMU|KVM') {
    throw "This exercise requires the disposable VM. Detected model: $model."
}
$name = 'OfficeLabEmployee'
if (Get-LocalUser -Name $name -ErrorAction SilentlyContinue) { throw 'Test account already exists. Preserving it.' }
$dest = Join-Path $OutputDirectory 'windows-signins.json'
if (Test-Path -LiteralPath $dest) { throw 'An evidence file already exists. Choose a new output folder.' }
$guid = '{0CCE9215-69AE-11D9-BED3-505054503030}'
& auditpol.exe /set "/subcategory:$guid" /success:enable /failure:enable
if ($LASTEXITCODE) { throw 'Could not enable guest logon auditing.' }
if (-not ('OfficeLab.SignIn' -as [type])) {
    Add-Type -Namespace OfficeLab -Name SignIn -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("advapi32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)]
public static extern bool LogonUser(string user, string domain, string password, int type, int provider, out Microsoft.Win32.SafeHandles.SafeAccessTokenHandle token);
"@
}
$correct = 'La!7' + [guid]::NewGuid().ToString('N')
$start = Get-Date
$account = New-LocalUser -Name $name -Password (ConvertTo-SecureString $correct -AsPlainText -Force) -Description 'Disposable office sign-in audit exercise'
try {
    # Two known test failures followed by one valid local network-type logon.
    foreach ($expected in @($false,$false,$true)) {
        $attempt = if ($expected) { $correct } else { 'Mistyped!' + [guid]::NewGuid().ToString('N') }
        $handle = $null
        $ok = [OfficeLab.SignIn]::LogonUser($name, $env:COMPUTERNAME, $attempt, 3, 0, [ref]$handle)
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($handle) { $handle.Dispose() }
        if ($ok -ne $expected -or (-not $ok -and $err -ne 1326)) { throw "Unexpected guest sign-in result; Win32 $err" }
        Start-Sleep -Milliseconds 750
    }
    $xpath = "*[System[(EventID=4624 or EventID=4625)] and EventData[Data[@Name='TargetUserName']='$name']]"
    $rows = @()
    for ($i=0;$i -lt 12;$i++) {
        $rows = @(Get-WinEvent -LogName Security -FilterXPath $xpath -ErrorAction SilentlyContinue | Where-Object TimeCreated -ge $start | Sort-Object RecordId | ForEach-Object {
            $fields = @{}
            foreach ($field in ([xml]$_.ToXml()).Event.EventData.Data) { $fields[$field.Name] = [string]$field.'#text' }
            if ($fields.LogonType -eq '3') {
                [pscustomobject]@{Utc=$_.TimeCreated.ToUniversalTime().ToString('o'); EventId=$_.Id; RecordId=$_.RecordId; Account=$fields.TargetUserName; LogonType=$fields.LogonType; Status=$fields.Status; SubStatus=$fields.SubStatus}
            }
        })
        if (@($rows | Where-Object EventId -eq 4625).Count -ge 2 -and @($rows | Where-Object EventId -eq 4624).Count -ge 1) { break }
        Start-Sleep -Seconds 1
    }
    if (($rows.EventId -join ',') -ne '4625,4625,4624') { throw 'Expected two failures then a success. Evidence file was not written.' }
    [IO.Directory]::CreateDirectory($OutputDirectory) | Out-Null
    [IO.File]::WriteAllText($dest, (ConvertTo-Json -InputObject $rows), [Text.UTF8Encoding]::new($false))
    $rows | Format-Table Utc,EventId,RecordId,LogonType,SubStatus
    Write-Host "Saved $dest"
} finally {
    Remove-LocalUser -SID $account.SID
}
