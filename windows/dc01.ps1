# dc01 bootstrap: rename -> promote to lab.local DC -> users, GPO, audit policy, Sysmon.
# $LabPassword is injected above this line by Terraform.
# Runs first via cloudbase-init, then as a SYSTEM startup task across reboots.
# Watch progress over RDP:  Get-Content C:\lab\progress.log -Wait

$ErrorActionPreference = 'Stop'
$LabDir   = 'C:\lab'
$Self     = Join-Path $LabDir 'setup.ps1'
$Stage    = Join-Path $LabDir 'stage.txt'
$Progress = Join-Path $LabDir 'progress.log'
$TaskName = 'LabSetup'

New-Item -ItemType Directory -Path $LabDir -Force | Out-Null
function Log($m) { "{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m | Tee-Object -FilePath $Progress -Append }
function Get-Stage { if (Test-Path $Stage) { (Get-Content $Stage -Raw).Trim() } else { 'rename' } }
function Set-Stage($s) { Set-Content -Path $Stage -Value $s; Log "Next stage: $s" }

# ---------- Bootstrap (first run from cloudbase-init) ----------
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

# One copy at a time
$mutex = New-Object System.Threading.Mutex($false, 'Global\LabSetup')
if (-not $mutex.WaitOne(0)) { exit 0 }

Start-Transcript -Path (Join-Path $LabDir 'transcript.log') -Append | Out-Null
$Sec = ConvertTo-SecureString $LabPassword -AsPlainText -Force
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Set-LabAuditPolicy {
    $subs = 'Credential Validation','Kerberos Authentication Service','Kerberos Service Ticket Operations',
            'Logon','Logoff','Special Logon','Account Lockout','Process Creation','Security Group Management',
            'User Account Management','Directory Service Access','Directory Service Changes','Detailed File Share',
            'File Share','Other Object Access Events','Security System Extension','Audit Policy Change'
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

        'rename' {
            Log 'STAGE 1/3: rename to DC01'
            if ($env:COMPUTERNAME -ne 'DC01') {
                Rename-Computer -NewName 'DC01' -Force
                Set-Stage 'promote'
                Log 'Rebooting...'
                Restart-Computer -Force
            } else {
                # Already named DC01 (OCI hostname_label). Re-starting the running task would be ignored,
                # so reboot instead: the startup task picks up the 'promote' stage.
                Set-Stage 'promote'
                Log 'Name already DC01. Rebooting into the promote stage...'
                Restart-Computer -Force
            }
        }

        'promote' {
            Log 'STAGE 2/3: install AD DS and create forest lab.local (about 10 min)'
            net user Administrator $LabPassword /active:yes | Out-Null
            Install-WindowsFeature AD-Domain-Services, DNS -IncludeManagementTools | Out-Null
            Log '  AD DS role installed, promoting...'
            Install-ADDSForest -DomainName 'lab.local' -DomainNetbiosName 'LAB' -InstallDns `
                -SafeModeAdministratorPassword $Sec -NoRebootOnCompletion -Force | Out-Null
            Set-Stage 'configure'
            Log 'Forest created. Rebooting...'
            Restart-Computer -Force
        }

        'configure' {
            Log 'STAGE 3/3: users, GPO, audit policy, Sysmon'
            Import-Module ActiveDirectory
            for ($i = 0; $i -lt 40; $i++) {
                try { Get-ADDomain | Out-Null; break } catch { Log '  waiting for AD Web Services...'; Start-Sleep 15 }
            }
            try { Add-DnsServerForwarder -IPAddress 169.254.169.254 -ErrorAction Stop; Log '  DNS forwarder -> OCI resolver' } catch { Log '  DNS forwarder already present' }

            function New-LabUser($name, $pw) {
                if (-not (Get-ADUser -Filter "SamAccountName -eq '$name'")) {
                    New-ADUser -Name $name -SamAccountName $name -UserPrincipalName "$name@lab.local" `
                        -AccountPassword (ConvertTo-SecureString $pw -AsPlainText -Force) -Enabled $true -PasswordNeverExpires $true
                }
            }

            # Admin for you and for joining ws01
            New-LabUser 'labadmin' $LabPassword
            Add-ADGroupMember 'Domain Admins' 'labadmin'

            # Seed accounts from the lab doc
            New-LabUser 'alice'   'Winter2026!'; Add-ADGroupMember 'Domain Admins' 'alice'
            New-LabUser 'bob'     'Summer2025!'
            New-LabUser 'svc_sql' 'Password123'
            Set-ADUser svc_sql -ServicePrincipalNames @{Add = 'MSSQLSvc/ws01.lab.local:1433'}
            New-LabUser 'carol'   'Spring2024!'
            Set-ADAccountControl carol -DoesNotRequirePreAuth $true
            1..20 | ForEach-Object { New-LabUser ('user{0:D2}' -f $_) ('Welcome{0:D2}!x' -f $_) }
            Log '  Users created: labadmin, alice, bob, svc_sql, carol, user01-user20'

            # GPO for the registry-based logging settings
            Import-Module GroupPolicy
            $gpo = Get-GPO -Name 'Lab-Logging' -ErrorAction SilentlyContinue
            if (-not $gpo) { $gpo = New-GPO -Name 'Lab-Logging' }
            Set-GPRegistryValue -Name 'Lab-Logging' -Key 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit' -ValueName 'ProcessCreationIncludeCmdLine_Enabled' -Type DWord -Value 1 | Out-Null
            Set-GPRegistryValue -Name 'Lab-Logging' -Key 'HKLM\Software\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -ValueName 'EnableScriptBlockLogging' -Type DWord -Value 1 | Out-Null
            Set-GPRegistryValue -Name 'Lab-Logging' -Key 'HKLM\Software\Policies\Microsoft\Windows\PowerShell\ModuleLogging' -ValueName 'EnableModuleLogging' -Type DWord -Value 1 | Out-Null
            Set-GPRegistryValue -Name 'Lab-Logging' -Key 'HKLM\Software\Policies\Microsoft\Windows\PowerShell\ModuleLogging\ModuleNames' -ValueName '*' -Type String -Value '*' | Out-Null
            Set-GPRegistryValue -Name 'Lab-Logging' -Key 'HKLM\System\CurrentControlSet\Control\Lsa' -ValueName 'SCENoApplyLegacyAuditPolicy' -Type DWord -Value 1 | Out-Null
            $domainDn = (Get-ADDomain).DistinguishedName
            $linked = @((Get-GPInheritance -Target $domainDn).GpoLinks | ForEach-Object DisplayName)
            if ($linked -notcontains 'Lab-Logging') {
                New-GPLink -Name 'Lab-Logging' -Target $domainDn | Out-Null
            }
            Log '  GPO Lab-Logging created and linked (cmdline in 4688, PowerShell 4104 + module logging)'

            Set-LabAuditPolicy
            Install-LabSysmon
            gpupdate /force | Out-Null

            Set-Stage 'done'
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
            Log 'DONE. dc01 is ready. RDP as LAB\labadmin.'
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
