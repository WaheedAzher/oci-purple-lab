#!/usr/bin/env bash
# Guided ELK install for the purple lab, one stage at a time.
#   sudo ./elk-setup.sh          pauses before every stage and explains it
#   sudo ./elk-setup.sh --auto   runs straight through
# Every command is printed (yellow $ lines) before it runs, so you can see exactly what happens.
# In a second tmux pane you can watch the logs:  sudo journalctl -u elasticsearch -u kibana -f
set -euo pipefail

AUTO=0; [[ "${1:-}" == "--auto" ]] && AUTO=1
ELK_IP="10.10.2.20"
ES_MAJOR="9.x"
CREDS=/root/elk-credentials.txt
CA=/etc/elasticsearch/certs/http_ca.crt

B='\033[1;36m'; G='\033[1;32m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
pause() { [[ $AUTO == 1 ]] && return 0; read -rp "  Press Enter to run this stage (Ctrl+C to stop) " _; }
stage() { echo; echo -e "${B}======== STAGE $1: $2 ========${N}"; shift 2; for l in "$@"; do echo "  - $l"; done; pause; }
run()   { echo -e "${Y}\$ $*${N}"; "$@"; }
sh_run(){ echo -e "${Y}\$ $1${N}"; bash -c "$1"; }
ok()    { echo -e "${G}  OK: $*${N}"; }
fail()  { echo -e "${R}  FAILED: $*${N}"; exit 1; }

[[ $EUID -eq 0 ]] || fail "run with sudo"

# ---------------------------------------------------------------------------
stage 1 "Preflight" \
  "Elasticsearch needs RAM (we give it 16 GB of the 32) and disk for indices." \
  "OCI's Ubuntu image rejects most inbound traffic with iptables; cloud-init opened the VCN range." \
  "If that rule is missing (e.g. cloud-init was interrupted), this stage adds and saves it."
run free -h
run df -h /
if ! iptables -C INPUT -s 10.10.0.0/16 -j ACCEPT 2>/dev/null; then
  run iptables -I INPUT 1 -s 10.10.0.0/16 -j ACCEPT
  run netfilter-persistent save
fi
sh_run "iptables -L INPUT -n --line-numbers | head -5"
ok "preflight done"

# ---------------------------------------------------------------------------
stage 2 "Add Elastic's apt repository" \
  "Elastic publishes signed .deb packages. We import their signing key, then add the ${ES_MAJOR} repo." \
  "From now on 'apt install elasticsearch' pulls the official build."
sh_run "curl -fsSL https://artifacts.elastic.co/GPG-KEY-elasticsearch | gpg --dearmor --yes -o /usr/share/keyrings/elasticsearch-keyring.gpg"
sh_run "echo 'deb [signed-by=/usr/share/keyrings/elasticsearch-keyring.gpg] https://artifacts.elastic.co/packages/${ES_MAJOR}/apt stable main' > /etc/apt/sources.list.d/elastic-${ES_MAJOR}.list"
run apt-get update -q
ok "repo added"

# ---------------------------------------------------------------------------
stage 3 "Install Elasticsearch" \
  "The package auto-configures security on first install: TLS certificates for HTTP and transport," \
  "a generated password for the 'elastic' superuser, and single-node discovery." \
  "Look at the certs it creates under /etc/elasticsearch/certs."
run env DEBIAN_FRONTEND=noninteractive apt-get install -y elasticsearch
run ls -l /etc/elasticsearch/certs
ok "elasticsearch installed (not started yet)"

# ---------------------------------------------------------------------------
stage 4 "Configure Elasticsearch" \
  "Heap = JVM memory for Elasticsearch. Rule of thumb: half of RAM, max ~31 GB. We set 16 GB." \
  "Then we print the active settings in elasticsearch.yml (comments stripped) so you can read them." \
  "Note http.host: 0.0.0.0 (API reachable from the VCN) and xpack.security.* (TLS + auth on)."
sh_run "printf -- '-Xms16g\n-Xmx16g\n' > /etc/elasticsearch/jvm.options.d/heap.options"
run cat /etc/elasticsearch/jvm.options.d/heap.options
sh_run "grep -vE '^\s*(#|$)' /etc/elasticsearch/elasticsearch.yml"
ok "configured"

# ---------------------------------------------------------------------------
stage 5 "Start Elasticsearch and set the elastic password" \
  "systemd starts the service (about a minute). We then reset the 'elastic' password" \
  "so you get a known value, saved to ${CREDS} (root only)." \
  "Finally we call the REST API over TLS: the cluster banner and cluster health."
run systemctl daemon-reload
run systemctl enable --now elasticsearch
PW=$(/usr/share/elasticsearch/bin/elasticsearch-reset-password -u elastic -b -s)
( umask 077; echo "elastic:${PW}" > "$CREDS" )   # subshell: a global umask 077 broke Kibana's CA file in stage 6
echo -e "  elastic password: ${G}${PW}${N}   (also in ${CREDS})"
run curl -s --cacert "$CA" -u "elastic:${PW}" https://localhost:9200
run curl -s --cacert "$CA" -u "elastic:${PW}" "https://localhost:9200/_cluster/health?pretty"
ok "Elasticsearch is up (green or yellow are both fine for one node)"

# ---------------------------------------------------------------------------
stage 6 "Install Kibana and enroll it with Elasticsearch" \
  "An enrollment token lets Kibana pick up the CA cert and its service account automatically," \
  "so you don't have to copy certificates around by hand."
run env DEBIAN_FRONTEND=noninteractive apt-get install -y kibana
TOKEN=$(/usr/share/elasticsearch/bin/elasticsearch-create-enrollment-token -s kibana)
echo -e "${Y}\$ /usr/share/kibana/bin/kibana-setup --enrollment-token <token>${N}"
/usr/share/kibana/bin/kibana-setup --enrollment-token "$TOKEN"
sh_run "chmod 640 /var/lib/kibana/ca_*.crt"   # Kibana runs as user kibana and must read its CA cert
ok "Kibana enrolled"

# ---------------------------------------------------------------------------
stage 7 "Configure Kibana" \
  "server.host 0.0.0.0 so your SSH tunnel (via atk01) can reach port 5601." \
  "Encryption keys: WITHOUT xpack.encryptedSavedObjects.encryptionKey the Security app can't run detection rules" \
  "and Fleet can't store secrets. This is the step people most often miss."
grep -q '^server.host' /etc/kibana/kibana.yml || sh_run "echo 'server.host: \"0.0.0.0\"' >> /etc/kibana/kibana.yml"
if ! grep -q '^xpack.encryptedSavedObjects.encryptionKey' /etc/kibana/kibana.yml; then
  sh_run "/usr/share/kibana/bin/kibana-encryption-keys generate -q | grep '^xpack' >> /etc/kibana/kibana.yml"
fi
sh_run "grep -vE '^\s*(#|$)' /etc/kibana/kibana.yml | sed -E 's/(encryptionKey: ).*/\1<hidden>/'"
ok "configured"

# ---------------------------------------------------------------------------
stage 8 "Start Kibana" \
  "Kibana takes 1-3 minutes on first start (it runs saved-object migrations)." \
  "We poll /api/status until it reports 'available'."
run systemctl enable --now kibana
for i in $(seq 1 60); do
  if curl -s http://localhost:5601/api/status | grep -q '"level":"available"'; then ok "Kibana is available"; break; fi
  echo "  waiting for Kibana... (${i}/60)"; sleep 5
  [[ $i == 60 ]] && fail "Kibana not up after 5 min: sudo journalctl -u kibana -n 50"
done

# ---------------------------------------------------------------------------
echo
echo -e "${B}======== DONE: next steps (in the browser) ========${N}"
cat <<EOF
  1. On your laptop, open the tunnel (from: terraform output tunnel_kibana_and_rdp)
     and browse to http://localhost:5601   user: elastic   password: in ${CREDS}

  2. Fleet Server (manages all agents):
     Management > Fleet > Add Fleet Server > Quick start
       Name: elk01    URL: https://${ELK_IP}:8220
     Kibana shows an install command. Paste it HERE on elk01 with sudo.
     Done when Fleet > Agents shows elk01 as Healthy.

  3. Agent policies (Fleet > Agent policies > Create):
       "Windows lab": integrations System, Windows (turn on Sysmon Operational,
                      PowerShell, PowerShell Operational), Custom Windows Event Logs
                      with channel Microsoft-Windows-Windows Defender/Operational
       "Linux lab":   integrations System, Auditd Manager

  4. Enroll hosts: Fleet > Add agent > pick the policy > copy the command.
       Windows (admin PowerShell on dc01, ws01): add --insecure at the end
       Linux (lnx01, atk01): add --insecure at the end
     --insecure is only because Fleet Server uses a self-signed cert. Lab only.

  5. Check in Discover:  event.dataset : "windows.sysmon_operational"
EOF
