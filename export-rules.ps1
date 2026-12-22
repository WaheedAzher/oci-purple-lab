# Export all Kibana detection rules to exports/detection-rules.ndjson in the repo.
# Insurance: the rules are the real work product; if a VM dies and can't be rebuilt, this file survives.
# Run from the purple-lab folder after creating or changing rules:  .\export-rules.ps1
# Needs the ssh key loaded (ssh-add). Read-only against Kibana.
$ErrorActionPreference = 'Stop'
$atk = '<ATK01_PUBLIC_IP>'   # set via: terraform output -raw atk01_public_ip
$ssh = "$env:WINDIR\System32\OpenSSH\ssh.exe"
$opt = @('-o', 'ConnectTimeout=15', '-o', 'BatchMode=yes')
$remote = @'
PW=$(sudo cut -d: -f2- /root/elk-credentials.txt)
curl -s -u "elastic:$PW" -H 'kbn-xsrf: x' -X POST 'http://localhost:5601/api/detection_engine/rules/_export'
'@
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($remote -replace "`r", '')))
$out = & $ssh @opt -J "ubuntu@$atk" ubuntu@10.10.2.20 "echo $b64 | base64 -d | bash" 2>&1
New-Item -ItemType Directory -Force -Path exports | Out-Null
# Last NDJSON line is a summary with exported_count; keep the whole NDJSON (rules + summary) as Kibana expects for re-import.
# Write UTF-8 WITHOUT a BOM: PowerShell 5.1 'Set-Content -Encoding utf8' adds a BOM that breaks Kibana's import parser.
$text = ($out -join "`n") + "`n"
[System.IO.File]::WriteAllText((Join-Path (Get-Location) 'exports/detection-rules.ndjson'), $text, (New-Object System.Text.UTF8Encoding($false)))
$summary = ($out | Select-String 'exported_count').Line
Write-Host "Saved exports/detection-rules.ndjson"
Write-Host $summary
# To re-import later (fresh Kibana): Security > Rules > Import, or
#   POST /api/detection_engine/rules/_import  (multipart file=@detection-rules.ndjson)
