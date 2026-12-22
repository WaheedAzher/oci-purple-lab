# Lab health check. Run from the purple-lab folder:  .\check-lab.ps1
# Needs: the ssh key loaded (ssh-add), no tunnel required. Read-only: changes nothing.
$ErrorActionPreference = 'Continue'
$atk = '<ATK01_PUBLIC_IP>'   # set via: terraform output -raw atk01_public_ip
$ssh = "$env:WINDIR\System32\OpenSSH\ssh.exe"
$opt = @('-o', 'ConnectTimeout=15', '-o', 'BatchMode=yes')

# Sends a bash script to a remote host as base64, so no piped text (and no BOM) is involved.
function Invoke-Remote([string]$Script, [string[]]$SshArgs) {
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Script -replace "`r", '')))
    & $ssh @opt @SshArgs "echo $b64 | base64 -d | bash" 2>&1
}

Write-Host "`n== Terraform: does the cloud match the config? ==" -ForegroundColor Cyan
terraform plan -input=false -no-color -detailed-exitcode *> $null
switch ($LASTEXITCODE) { 0 { 'OK: no changes' } 2 { 'DRIFT: terraform plan wants changes (run terraform plan to see)' } default { 'ERROR running terraform plan' } }

Write-Host "`n== Windows hosts reachable from atk01 (RDP/WinRM/LDAP) ==" -ForegroundColor Cyan
$ports = @'
for h in 10.10.2.10:dc01 10.10.2.11:ws01; do ip=${h%%:*}; n=${h##*:}; for p in 3389 5985 445; do nc -z -w3 $ip $p 2>/dev/null && r=open || r=CLOSED; printf "%s:%s=%s  " $n $p $r; done; echo; done
nc -z -w3 10.10.2.10 389 2>/dev/null && echo "dc01:389 (LDAP)=open" || echo "dc01:389 (LDAP)=CLOSED"
'@
Invoke-Remote $ports @("ubuntu@$atk")

Write-Host "`n== elk01: services, cluster, Fleet agents, last-hour data ==" -ForegroundColor Cyan
$elk = @'
echo "services: $(systemctl is-active elasticsearch kibana elastic-agent | tr '\n' ' ')"
PW=$(sudo cut -d: -f2- /root/elk-credentials.txt)
echo "cluster:  $(curl -sk -u "elastic:$PW" https://localhost:9200/_cluster/health | jq -c '{status,nodes:.number_of_nodes}')  (yellow is normal for 1 node)"
echo "disk:     $(df -h / | awk 'NR==2{print $5" used of "$2}')"
echo "agents:"
curl -s -u "elastic:$PW" -H 'kbn-xsrf: x' 'http://localhost:5601/api/fleet/agents?perPage=20' | jq -r '.items[] | "  \(.local_metadata.host.hostname)\t\(.status)\tv\(.local_metadata.elastic.agent.version)"'
echo "events in the last hour, per host:"
curl -sk -u "elastic:$PW" -H 'Content-Type: application/json' 'https://localhost:9200/logs-*/_search?size=0' -d '{"query":{"range":{"@timestamp":{"gte":"now-1h"}}},"aggs":{"h":{"terms":{"field":"host.name","size":10}}}}' | jq -r '.aggregations.h.buckets[] | "  \(.key)\t\(.doc_count)"'
echo "detection rules: $(curl -s -u "elastic:$PW" -H 'kbn-xsrf: x' 'http://localhost:5601/api/detection_engine/rules/_find?per_page=1' | jq -r '.total')"
'@
Invoke-Remote $elk @("-J", "ubuntu@$atk", "ubuntu@10.10.2.20")

Write-Host "`n== Done. A host with 0 events or a status other than 'online' needs a look. ==" -ForegroundColor Cyan
