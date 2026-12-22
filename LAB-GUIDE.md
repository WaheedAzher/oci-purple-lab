# Purple lab: how it works and how to operate it

> This is the **operations** manual. For what the lab teaches and where to begin, see [00-START-HERE.md](00-START-HERE.md); for the theory behind the attacks, [CONCEPTS.md](CONCEPTS.md).

Step-by-step for each session. Commands are for PowerShell on your laptop unless stated. Last verified against the running lab: 2026-12-11/12.

## 0. How the pieces fit

```
 your laptop ──SSH (port 22, your IP only)──▶ atk01 (public) ──private network 10.10.0.0/16──▶ dc01, ws01, elk01
      │                                                                                          ▲
      └── SSH tunnel: localhost:5601 → Kibana, :33891 → dc01 RDP, :33892 → ws01 RDP ───────────────┘

 dc01, ws01, atk01, elk01 ──Elastic Agent──▶ Fleet Server (elk01:8220) ──▶ Elasticsearch (elk01:9200) ──▶ Kibana (elk01:5601)
```

| Host | Private IP | Role | How you reach it |
| --- | --- | --- | --- |
| atk01 | 10.10.1.10 (public <ATK01_PUBLIC_IP>) | Attacker box and jump host (Linux): nmap, hydra, kerbrute, Impacket, NetExec | SSH directly |
| elk01 | 10.10.2.20 | Elasticsearch, Kibana, Fleet Server (Linux, 3 OCPU / 32 GB) | SSH through atk01; Kibana through the tunnel |
| dc01 | 10.10.2.10 | Domain controller for `lab.local` (Windows Server 2022) | RDP through the tunnel, `localhost:33891` |
| ws01 | 10.10.2.11 | Domain workstation (Windows Server 2022) | RDP through the tunnel, `localhost:33892` |

lnx01 (a Linux target) was planned but the OCI trial refused to create it, so it doesn't exist.

**Words you will see:**

| Term | Meaning |
| --- | --- |
| Jump host | A machine you connect through to reach private ones. atk01 is the only door from the internet. |
| Tunnel | `ssh -N -L`: your laptop listens on a local port and forwards it through atk01 to a private address. |
| Elastic Agent | A program on each host that ships its logs to Elasticsearch. |
| Fleet | The part of Kibana that manages agents. A **policy** is a bundle of settings and integrations that agents receive. |
| Integration | A log source definition, e.g. Windows (Sysmon, PowerShell) or Auditd Manager. |
| Sysmon | A Microsoft tool on dc01/ws01 that logs process creation, network connections and more. |
| Auditd | Linux's audit system; the Auditd Manager integration sends it to ELK. |
| Detection rule | A saved Kibana query that raises an alert when matching events appear. You write these. |

**What is deliberately weak in the lab (the attack targets):**

| Account / setting | Weakness | Teaches |
| --- | --- | --- |
| `svc_sql` | Has an SPN (`MSSQLSvc/ws01.lab.local:1433`) | Kerberoasting |
| `carol` | "Do not require Kerberos pre-authentication" | AS-REP roasting |
| `user01`..`user20` | Predictable passwords | Password spraying |
| `bob` | Local administrator on ws01 | Lateral movement, privilege use |
| `alice` | Domain Admin with a guessable password | Domain compromise |
| `labadmin` | Your own admin account; keep it out of attack exercises | Logging in to administer |

Passwords for the seeded accounts are in `windows/dc01.ps1`. Don't read them before an exercise if you want to practise finding them.

**Ports, from the attacker's side:** atk01 reaches dc01 on 88 (Kerberos), 389 (LDAP), 445 (SMB), 3389 (RDP), 5985 (WinRM), and ws01 on 445, 3389, 5985. All lab hosts can reach elk01 on 8220 (Fleet) and 9200 (Elasticsearch).

## 1. Start of every session

**1a. Load your SSH key** (it has a passphrase; the agent remembers it until a reboot):

```powershell
ssh-add -l                                  # lists loaded keys; look for "oci-lab"
ssh-add $env:USERPROFILE\.ssh\oci_lab       # only if it is not listed; enter the passphrase
```

**1b. Open the tunnel.** Use its own terminal and leave it running. Closing it breaks Kibana and RDP.

```powershell
ssh -N -L 5601:10.10.2.20:5601 -L 33891:10.10.2.10:3389 -L 33892:10.10.2.11:3389 ubuntu@<ATK01_PUBLIC_IP>
```

It prints nothing and keeps running. That is normal: `-N` means "no shell, just forward ports".

**1c. Check the lab is healthy** (needs only step 1a, not the tunnel):

```powershell
cd "$env:USERPROFILE\Desktop\OCI detection\purple-lab"
.\check-lab.ps1
```

It reports: Terraform drift, whether dc01/ws01 answer on RDP/WinRM/LDAP, elk01's services and cluster state, each agent's status, and how many events each host sent in the last hour. Healthy looks like: all agents `online`, every host above 0 events, cluster `yellow` (normal with one node), disk well under 80%.

**If SSH says "Permission denied" or "Connection timed out":**
- Check the address. It is **<ATK01_PUBLIC_IP>** (`terraform output atk01_public_ip`). Typos like `#` for `@` or `255` for `225` fail in confusing ways.
- Your home IP may have changed. Run `curl ifconfig.me`. If it differs from `my_ip_cidr` in `terraform.tfvars`, update that line (keep `/32`) and run `terraform apply`.

## 2. Connect with Remote Desktop (RDP)

Do this once the tunnel from step 1b is running.

1. Press **Win + R**, type `mstsc`, press Enter.
2. In **Computer**, type the tunnel address: `localhost:33891` (dc01) or `localhost:33892` (ws01).
3. Click **Show Options**. In **User name** type `LAB\labadmin`. Tick **Clipboard** under Local Resources.
4. Click **Connect**.
5. A certificate warning ("identity cannot be verified") is expected: tick **Don't ask me again**, click **Yes**.
6. Enter the password. It is the `lab_password` in `terraform.tfvars`:
   ```powershell
   Select-String lab_password "$env:USERPROFILE\Desktop\OCI detection\purple-lab\terraform.tfvars"
   ```
   Use the text between the quotes.
7. Open **PowerShell as Administrator** (Start menu, type "PowerShell", right-click, Run as administrator) for admin work.

You can keep two Remote Desktop windows open, one per host.

| Problem | Cause and fix |
| --- | --- |
| "Can't connect", or the window closes straight away | The tunnel is not running. Restart 1b. |
| "Your credentials did not work" | Use `LAB\labadmin` with the `LAB\` prefix and the password from `terraform.tfvars`. |
| It connects to the wrong machine | 33891 is dc01, 33892 is ws01. |
| "The connection was lost" after a while | The tunnel dropped (laptop sleep or Wi-Fi). Restart 1b, then reconnect. |
| Copy and paste does nothing | In the VM press Win+R, run `rdpclip.exe`. Or skip it: open Edge inside the VM at `http://10.10.2.20:5601`, log in, and copy the Fleet command there. |

**Why RDP and not the command line?** Windows can be driven from the command line too (WinRM, port 5985, e.g. `nxc winrm`), and we used that to build the lab. RDP just gives you a desktop, Event Viewer and an admin PowerShell. RDP, SMB, WinRM and WMI are also the paths attackers use to move between Windows machines, so each leaves its own logs to find.

## 3. Open Kibana

With the tunnel running, browse to **http://localhost:5601** and log in as `elastic`.

### Getting the `elastic` password

It is stored on elk01 in a root-only file. From your laptop (key loaded, step 1a), this prints just the password:

```powershell
ssh -J ubuntu@<ATK01_PUBLIC_IP> ubuntu@10.10.2.20 "sudo cut -d: -f2- /root/elk-credentials.txt"
```

Or log in and read the whole file (`elastic:<password>`):

```powershell
ssh -J ubuntu@<ATK01_PUBLIC_IP> ubuntu@10.10.2.20
sudo cat /root/elk-credentials.txt
```

If the file is missing, set a new password on elk01 and type it yourself when asked:

```bash
sudo /usr/share/elasticsearch/bin/elasticsearch-reset-password -u elastic -i
```

Kibana and Fleet keep working after a reset; they use their own service accounts.

### Where things are in Kibana

| Task | Where |
| --- | --- |
| Look at raw logs | **Discover**, data view `logs-*` |
| Agents, policies, integrations | **Management → Fleet** |
| Detection rules and alerts | **Security → Rules** and **Security → Alerts** |
| Export or import rules and saved searches | **Management → Stack Management → Saved Objects** |

Set the time picker (top right) to **Last 24 hours** or **Last 15 minutes** depending on what you're doing. "No results" is most often a time range that is too short.

## 4. SSH to the Linux hosts

```powershell
ssh ubuntu@<ATK01_PUBLIC_IP>                           # atk01
ssh -J ubuntu@<ATK01_PUBLIC_IP> ubuntu@10.10.2.20      # elk01, hopping through atk01
```

`-J` means "jump through this host first".

## 5. Enroll a host in Fleet

All four hosts are already enrolled (atk01 and elk01 on Linux, dc01 and ws01 on Windows). Use this only for a rebuilt host.

1. In Kibana: **Fleet → Add agent**. Pick the policy: **Windows Lab** for Windows hosts, **Linux lab** for atk01.
2. Copy the command Kibana shows, then check it before running:
   - The package name must contain **x86_64** (`linux-x86_64`, `windows-x86_64`). Kibana sometimes writes `arm64`, which fails with `ELF... not found`.
   - The URL must be `https://10.10.2.20:8220`.
   - Add **`--insecure`** to the install line (the Fleet certificate is self-signed; lab only).
3. Run it: in an Administrator PowerShell on a Windows host; with `sudo` before `./elastic-agent install` on Linux. Answer `Y` when asked to continue.
4. In **Fleet → Agents** the host shows **Healthy** within about a minute.

**What each policy collects:**

| Policy | Hosts | Integrations |
| --- | --- | --- |
| Windows Lab | dc01, ws01 | System (incl. Security log), Windows (Sysmon Operational, PowerShell, PowerShell Operational) |
| Linux lab | atk01 | System, Auditd Manager |
| Fleet Server Policy | elk01 | Fleet Server, System |

## 6. Check that logs are arriving

In **Discover** (`logs-*`), search with KQL:

| Search | What it shows |
| --- | --- |
| `event.dataset : "windows.sysmon_operational"` | Sysmon from dc01/ws01 (process creation, network connections) |
| `event.dataset : "system.security"` | Windows Security log (logons, process creation, Kerberos) |
| `event.dataset : "windows.powershell_operational"` | PowerShell script block logging (event 4104) |
| `event.dataset : "auditd_manager.auditd"` | Linux audit events (atk01) |
| `event.dataset : "system.auth"` | Linux logins and `sudo` |
| `host.name : "atk01"` | Everything from one host |

**Windows event IDs you will use most:**

| Event ID | Meaning | Look for |
| --- | --- | --- |
| 4624 / 4625 | Logon succeeded / failed | Password spraying: many 4625s, then a 4624 |
| 4688 | Process created (with command line) | Suspicious tools and arguments |
| 4768 / 4769 | Kerberos TGT / service ticket requested | AS-REP roasting, Kerberoasting |
| 4104 | PowerShell script block logged | Encoded or obfuscated commands |
| Sysmon 1, 3, 10 | Process create, network connection, process access | Tool execution, outbound connections, LSASS access |

## 7. Useful checks

```powershell
# On a Windows host (Administrator PowerShell)
Get-Content C:\lab\progress.log -Tail 20      # setup log (note: UTF-16)
Get-Service Sysmon64, "Elastic Agent"         # both should be Running
```

```bash
# On a Linux host
sudo elastic-agent status
cloud-init status
```

```powershell
# On your laptop, in the purple-lab folder
.\check-lab.ps1                               # whole-lab health, read-only
terraform plan -detailed-exitcode             # exit 0: the cloud matches the config
terraform output
```

## 8. Rules for the exercises

The detection loop below is explained in full, with rule-type guidance, in [DETECTIONS.md](DETECTIONS.md). The loop for each exercise:

1. **Attack:** run one technique from atk01 against the lab, e.g. a password spray against `user01`..`user20`. Write down the time.
2. **Find it:** in Discover, narrow the time range to that minute and find the events it caused.
3. **Detect:** write a rule in **Security → Rules → Create new rule** that matches those events but not normal activity.
4. **Re-run:** run the attack again and confirm the rule raises an alert.
5. **Save:** note the rule and what it catches, for the export on Dec 18.

Windows Defender on dc01/ws01 blocks some tools (it stopped NetExec's WMI method during the build). That is itself something to find in the logs, under Windows Defender events.

## 9. Problems we hit while building (and the fix)

| Symptom | Cause | Fix |
| --- | --- | --- |
| `oci` is not recognised | Python Scripts folder not on PATH in an old terminal | Open a new terminal, or `$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')` |
| `Out of host capacity` on E4.Flex | Oracle had no E4 hosts in Hyderabad | Use another shape; Linux VMs are on E5.Flex |
| `LimitExceeded` on a 5th VM | OCI trial resource creation limit | lnx01 disabled; a Pay As You Go upgrade would lift the limit |
| SSH "Permission denied (publickey)" | The key has a passphrase and no agent holds it | `ssh-add` the key (step 1a) |
| Kibana crashes: `EACCES ... ca_*.crt` | The CA file was root-only | `sudo chmod 640 /var/lib/kibana/ca_*.crt`, then `sudo systemctl restart kibana` |
| Tunnel says `No route to host` | elk01's firewall rejects the lab network | `sudo iptables -I INPUT 1 -s 10.10.0.0/16 -j ACCEPT && sudo netfilter-persistent save` |
| `./elastic-agent: ELF... not found` | arm64 package on an x86_64 machine | Download the `x86_64` package |
| Sysmon step 404 on a fresh build | sysmon-modular moved its config to release assets | Already fixed in the scripts |
| NetExec fails over WMI on the Windows hosts | Windows Defender blocks it | Use `nxc winrm`, or treat it as a detection to find in ELK |
| NetExec missing on a fresh atk01 | No C compiler | Already fixed in `cloudinit/atk01.yaml` |
| Editing a setup file would rebuild a VM | user_data changes force replacement | Terraform now ignores metadata changes (`ignore_changes`) |

## 10. End of a session

- **Leave everything running.** Stopping a VM gives up its host, and restarting the E4 Windows VMs can fail when Oracle has no capacity; destroying and rebuilding could also fail on the trial limit.
- Close the tunnel and the Remote Desktop windows. Nothing needs saving: ELK keeps its data.
- Cost while running is roughly **$0.75/hour** (a list-price estimate, not billing data). Check real spend under **Billing → Cost Analysis**.

## 11. End of the lab (Dec 18-19)

The trial ends **Dec 19**. Before destroying anything, export:

- Detection rules: **Security → Rules**, select all, **Export**.
- Saved searches and dashboards: **Stack Management → Saved Objects → Export**.
- Notes and screenshots of each exercise.

Then:

```powershell
terraform destroy
```

Afterwards, confirm in **Cost Analysis** that nothing in the `purple-lab` compartment is still running.

## 12. Keeping secrets out of git

Never commit these (all are already in `.gitignore`): `terraform.tfvars` (lab password), `*.tfstate` (holds passwords), `*.tfplan` (holds the password), `*.pem` (API keys), `OCI_CLI`. Your API private key lives in `~/.oci/`, outside the project folder.
