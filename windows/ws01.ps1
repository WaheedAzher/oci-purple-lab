# ws01 bootstrap: wait for dc01 -> rename + join lab.local -> audit policy, Sysmon, firewall.
# $LabPassword and $DcIp are injected above this line by Terraform.
# Watch progress over RDP:  Get-Content C:\lab\progress.log -Wait

$ErrorActionPreference = 'Stop'
$LabDir   = 'C:\lab'
$Self     = Join-Path $LabDir 'setup.ps1'
$Stage    = Join-Path $LabDir 'stage.txt'
$Progress = Join-Path $LabDir 'progress.log'
$TaskName = 'LabSetup'

New-Item -ItemType Directory -Path $LabDir -Force | Out-Null
function Log($m) { "{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m | Tee-Object -FilePath $Progress -Append }
function Get-Stage { if (Test-Path $Stage) { (Get-Content $Stage -Raw).Trim() } else { 'join' } }
function Set-Stage($s) { Set-Content -Path $Stage -Value $s; Log "Next stage: $s" }

if ($PSCommandPath -ne $Self) {
    Copy-Item -Path $PSCommandPath -Destination $Self -Force
    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File $Self"
    $trigger   = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -RunLevel Highest
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
    Log 'Bootstrap: setup task registered, starting it now'
    Start-ScheduledTask -TaskName $TaskName
    exit 0
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\LabSetup')
if (-not $mutex.WaitOne(0)) { exit 0 }

Start-Transcript -Path (Join-Path $LabDir 'transcript.log') -Append | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Set-LabAuditPolicy {
    $subs = 'Credential Validation','Kerberos Authentication Service','Kerberos Service Ticket Operations',
            'Logon','Logoff','Special Logon','Account Lockout','Process Creation','Security Group Management',
            'User Account Management','Detailed File Share','File Share','Other Object Access Events',
            'Security System Extension','Audit Policy Change'
    foreach ($s in $subs) { auditpol /set /subcategory:"$s" /success:enable /failure:enable | Out-Null; Log "  auditpol: $s" }
}

function Install-LabSysmon {
    $zip = Join-Path $LabDir 'Sysmon.zip'
    Invoke-WebRequest 'https://download.sysinternals.com/files/Sysmon.zip' -OutFile $zip -UseBasicParsing
    Expand-Archive $zip -DestinationPath (Join-Path $LabDir 'sysmon') -Force
    $cfg = Join-Path $LabDir 'sysmonconfig.xml'
    Invoke-WebRequest 'https://github.com/olafhartong/sysmon-modular/releases/latest/download/sysmonconfig.xml' -OutFile $cfg -UseBasicParsing
    # Sysmon 15.30+ writes INFO lines to stderr; run it via cmd so PowerShell doesn't treat them as errors
    cmd /c "`"$LabDir\sysmon\Sysmon64.exe`" -accepteula -i `"$cfg`" > `"$LabDir\sysmon-install.txt`" 2>&1"
    if ($LASTEXITCODE -ne 0 -and -not (Get-Service Sysmon64 -ErrorAction SilentlyContinue)) { throw "Sysmon install failed, see $LabDir\sysmon-install.txt" }
    Log '  Sysmon installed with sysmon-modular default config'
}

try {
    switch (Get-Stage) {

        'join' {
            Log 'STAGE 1/2: point DNS at dc01, wait for the domain, rename + join (dc01 takes ~20-30 min)'
            $nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
            Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $DcIp
            $cred = New-Object System.Management.Automation.PSCredential('LAB\labadmin', (ConvertTo-SecureString $LabPassword -AsPlainText -Force))
            $joined = $false
            for ($i = 0; $i -lt 90 -and -not $joined; $i++) {
                try {
                    Resolve-DnsName 'lab.local' -ErrorAction Stop | Out-Null
                    if ($env:COMPUTERNAME -ne 'WS01') {
                        Add-Computer -DomainName 'lab.local' -NewName 'WS01' -Credential $cred -Force -ErrorAction Stop
                    } else {
                        Add-Computer -DomainName 'lab.local' -Credential $cred -Force -ErrorAction Stop
                    }
                    $joined = $true
                } catch {
                    Log "  domain not ready yet ($($_.Exception.Message.Split([Environment]::NewLine)[0])), retrying in 60s"
                    Start-Sleep 60
                }
            }
            if (-not $joined) { throw 'Could not join lab.local after 90 minutes. Check C:\lab\progress.log on dc01.' }
            Set-Stage 'configure'
            Log 'Joined lab.local. Rebooting...'
            Restart-Computer -Force
        }

        'configure' {
            Log 'STAGE 2/2: local admin, firewall, audit policy, Sysmon'
            for ($i = 0; $i -lt 20; $i++) {
                try { Add-LocalGroupMember -Group 'Administrators' -Member 'LAB\bob' -ErrorAction Stop; break }
                catch { if ($_.Exception.Message -match 'already a member') { break }; Start-Sleep 15 }
            }
            Log '  LAB\bob added to local Administrators'
            Enable-NetFirewallRule -DisplayGroup 'File and Printer Sharing'
            Enable-NetFirewallRule -DisplayGroup 'Windows Management Instrumentation (WMI)'
            Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'
            Enable-PSRemoting -Force -SkipNetworkProfileCheck | Out-Null
            Log '  Firewall: SMB, WMI, RDP, WinRM allowed inside the domain'

            Set-LabAuditPolicy
            Install-LabSysmon
            gpupdate /force | Out-Null

            Set-Stage 'done'
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
            Log 'DONE. ws01 is ready. RDP as LAB\labadmin.'
        }

        'done' { Log 'Already complete.' }
    }
}
catch {
    Log "ERROR: $($_.Exception.Message)"
    Log 'Fix the cause, then run:  Start-ScheduledTask LabSetup   (it resumes from the current stage)'
}
finally {
    Stop-Transcript | Out-Null
}
