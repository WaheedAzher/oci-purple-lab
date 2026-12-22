# Exercise log

One entry per red-team exercise: the attack, what it produced in the logs, and the detection built from it. This is the record to export on Dec 18.

> New here? Start at [00-START-HERE.md](00-START-HERE.md). For *why* each attack works, read the matching section of [CONCEPTS.md](CONCEPTS.md); for the detection method and the rule catalogue, see [DETECTIONS.md](DETECTIONS.md).

---

## EX-01 Password spray (SMB) — DONE 2026-12-13

**Technique:** Password spraying. A few common passwords tried against many accounts, to avoid the lockouts a single-account brute force would trigger. MITRE ATT&CK T1110.003.

**Target:** `lab.local` accounts `user01`-`user20` on dc01 (10.10.2.10).

**From:** atk01 (10.10.1.10), tool NetExec.

**Run:**
```bash
seq -w 1 20 | sed 's/^/user/' > /tmp/users.txt
cat > /tmp/passwords.txt <<'EOF'
Summer2025!
Password1!
Welcome01!x
Spring2024!
EOF
nxc smb 10.10.2.10 -u /tmp/users.txt -p /tmp/passwords.txt --continue-on-success
```

**Result:** 1 hit, `lab.local\user01:Welcome01!x`. The seeded pattern is `WelcomeNN!x`, so only user01 matched this guess; the rest failed.

**In the logs (Kibana Discover, `logs-*`):**
- Failed guesses: Windows Security event **4625**, `event.dataset: system.security`, `winlog.event_data.LogonType: 3` (network), `source.ip: 10.10.1.10`, a different `winlog.event_data.TargetUserName` each time. Status `0xc000006d` / sub-status `0xc000006a` = bad username or password.
- Success: event **4624** for user01 from the same source IP. Note: 4624 is very noisy on a DC (SYSTEM, machine accounts, your own RDP). Filter by `source.ip: "10.10.1.10"` to isolate the attacker's logon.

**Detection rule:** `Password spray - multiple accounts from one source (SMB)`
- Type: Threshold. rule_id `9dd3971f-12d5-4574-98b0-6a37af5bb97d`.
- Query: `event.code : "4625" and winlog.event_data.LogonType : "3"`
- Group by `source.ip`, threshold = cardinality of `winlog.event_data.TargetUserName` >= 10.
- Runs every 1m, look-back 1m. Severity Medium, risk 47.

**Why this logic:** it matches the *shape* of a spray (one source touching many identities quickly), not a specific password or account, so it generalises to any spray. A user mistyping a password hits one account repeatedly, not 10+.

**Verified:** re-ran the spray; the rule fired within ~2 min. Alert reason: "event with source 10.10.1.10 created medium alert". threshold_result: cardinality TargetUserName = 20, count = 78, source.ip = 10.10.1.10.

### Leftover logic completed 2026-12-14 (blue-team side)

**Companion rule (successful spray):** `Successful password spray - failure then success from one source`
- Type: **Event Correlation (EQL)**. rule_id `5800d965-0716-4e78-849f-e4be940ad833`. Severity High, risk 73. Runs 1m, look-back 5m.
- Query:
  ```
  sequence by source.ip with maxspan=5m
    [authentication where event.code == "4625"]
    [authentication where event.code == "4624"]
  ```
- Why a second rule type: the threshold rule detects the *attempt* (many users, one IP). This EQL rule detects *correlation in time* — a failure then a success from the same IP — i.e. the spray **landed**. That is a worse event (a foothold), so higher severity.
- Verified 2026-12-14 (spray re-run at 14:39 UTC): threshold rule fired (1 medium, 14:39:45); EQL rule fired (3 high, 14:40:09).
- Observation / tuning note: the EQL rule produced **3** alerts for one spray. `sequence by source.ip` pairs the success with preceding failures and can emit several matches. Real tuning options: require several failures first (`[...4625...] with runs=5`), or dedupe. Left as-is for the lesson; noted for later.

**False-positive tuning round (validates the threshold choice):**
- Generated benign noise from atk01 at 13:55 UTC: 8 failed logons for **one** account (`user01`) — a user mistyping their password, not a spray.
- Result: Discover showed 8× 4625 from 10.10.1.10 with **1 distinct** TargetUserName. The threshold rule (>= 10 distinct users) **did not fire**. Confirmed quiet.
- Lesson: the threshold of 10 ignores a flustered user (cardinality 1) but catches the spray (cardinality 20). A threshold of 2 would have alerted on the benign burst — a false positive. The gap between 1 (benign) and 20 (attack) is why 10 is a safe line.

**Still open to try later:** spray over a different protocol (`nxc winrm`, `nxc ldap`) and compare LogonType / event set; add the `with runs=5` refinement to the EQL rule.

---

## EX-02 Kerberoasting — DONE 2026-12-16

**Technique:** Kerberoasting. Any authenticated user can request a Kerberos service ticket (TGS) for an account with an SPN; part of the ticket is encrypted with the service account's password hash, which is then cracked offline. MITRE T1558.003.

**Target:** `svc_sql` (SPN `MSSQLSvc/ws01.lab.local:1433`, weak password `Password123`) on dc01.

**From:** atk01, as `user01` (cracked in EX-01).

**Run:**
```bash
# /etc/hosts needs the domain for the Kerberos name lookup:
echo "10.10.2.10 lab.local LAB.LOCAL dc01.lab.local dc01" | sudo tee -a /etc/hosts
~/.local/bin/nxc ldap 10.10.2.10 -u user01 -p 'Welcome01!x' --kerberoasting /tmp/kroast.txt --kdcHost 10.10.2.10
```

**Result:** AES256 ticket obtained — `$krb5tgs$18$svc_sql$...`. (Password not cracked in-lab; it is the known-weak `Password123`.)

**Gotchas (both good lessons):**
- `GetUserSPNs.py ... -request` failed with `KDC_ERR_ETYPE_NOSUPP`: Server 2022 has RC4 disabled, and Impacket defaulted to requesting RC4. NetExec negotiates AES, so it works.
- NetExec's Kerberos step failed with `name resolution` for `LAB.LOCAL:88` because atk01 uses OCI DNS, not AD DNS. Fixed with an `/etc/hosts` entry.

**In the logs:** event **4769** (Kerberos service ticket requested), `event.dataset: system.security`, `winlog.event_data.ServiceName: svc_sql`, `TicketEncryptionType: 0x12` (AES256), `TargetUserName: user01@LAB.LOCAL`, `status: 0x0`. Note: no source IP on 4769 here (unlike logon events).

**Detection — two rules, to teach a real gap:**
- Rule A `Kerberoasting - RC4 service ticket requested (classic)` (Custom query, High):
  `event.code : "4769" and winlog.event_data.TicketEncryptionType : "0x17" and not winlog.event_data.ServiceName : "krbtgt" and not winlog.event_data.ServiceName : *$`
  This is the standard industry rule. It stayed **empty** — our roast was AES (0x12), not RC4 (0x17). Lesson: once RC4 is disabled, the recommended rule misses real roasting.
- Rule B `Kerberoasting honeypot - ticket requested for decoy SPN` (Custom query, Critical):
  `event.code : "4769" and winlog.event_data.ServiceName : "svc_honey"`
  A decoy account `svc_honey` (SPN `MSSQLSvc/honeypot.lab.local:1433`, strong password, never used legitimately) was created on dc01. Any 4769 for it = roasting, zero false positives, any encryption.

**Lab change:** added `svc_honey` honeypot account on dc01 (via WinRM, labadmin). Not in Terraform/dc01.ps1 — recreate manually if the DC is rebuilt. Strong random password (not saved).

**Verified:** re-ran the roast (21:01 UTC); NetExec roasted both `svc_sql` and `svc_honey`. Rule B fired Critical at 21:06:18; Rule A stayed empty.

**Still open to try later:** crack the AES hash with hashcat mode 19700 to recover `Password123`; add a "distinct SPNs per user" threshold rule for bulk-roast detection (needs more SPN accounts).

---

## EX-03 AS-REP roasting — DONE 2026-12-16

**Technique:** AS-REP roasting. An account with "Do not require Kerberos pre-authentication" set will have its AS-REP (TGT reply) issued to anyone, with no credentials needed; part of it is encrypted with the account's password hash and cracked offline. MITRE T1558.004.

**Target:** `carol` (DoesNotRequirePreAuth, password `Spring2024!`) on dc01.

**From:** atk01 (enumerated with user01; AS-REP roasting needs no creds at all).

**Run:**
```bash
~/.local/bin/nxc ldap 10.10.2.10 -u user01 -p 'Welcome01!x' --asreproast /tmp/asrep.txt --kdcHost 10.10.2.10
```

**Result:** `$krb5asrep$23$carol@LAB.LOCAL:...` — RC4 (23), crackable. (Note: AS-REP roasting still returns RC4 even though kerberoasting of svc_sql did not, because the encryption applies to a different part of the exchange.)

**In the logs:** event **4768** (TGT requested), `winlog.event_data.TargetUserName: carol`, **`PreAuthType: 0`** (no pre-auth — the signature). Baseline over 24h: PreAuthType=0 had 1 event (the attack) vs PreAuthType=2 had 13 (normal) — a rare, clean signal.

**Detection rule:** `AS-REP roasting - TGT requested without pre-authentication` (Custom query, High):
```
event.code : "4768" and winlog.event_data.PreAuthType : "0"
```
Doubles as a config-audit flag: PreAuthType=0 means the account is misconfigured, so an unexpected hit surfaces a dangerous setting.

**Verified:** re-ran the roast (21:14 UTC). Rule fired High twice (21:13:52 caught the first roast via look-back, 21:18:52 the second).

**Lesson vs EX-02:** here the textbook detection works and is quiet, because the attack abuses a rare misconfig. In EX-02 the textbook (RC4) detection failed. Judging whether the standard rule fits the environment is the skill.

**Still open to try later:** crack the RC4 AS-REP hash with hashcat mode 18200 to recover `Spring2024!`.

---

## EX-04 Lateral movement (wmiexec) — DONE 2026-12-16

**Technique:** Using a harvested credential to execute commands on another host. `bob` is a local admin on ws01; with his password we run commands on ws01 from atk01 via WMI. MITRE T1021.006 / T1047.

**Target:** ws01 (10.10.2.11), as `LAB\bob` (password `Summer2025!`, local admin on ws01).

**From:** atk01, NetExec SMB exec (wmiexec method).

**Run:**
```bash
~/.local/bin/nxc smb 10.10.2.11 -u bob -p 'Summer2025!' -d lab.local            # shows (Pwn3d!) = admin
~/.local/bin/nxc smb 10.10.2.11 -u bob -p 'Summer2025!' -d lab.local -x "whoami & hostname"
```

**Result:** `(Pwn3d!)` then `[+] Executed command via wmiexec`. Windows Defender blocked NetExec from *reading back* the output ("Could not retrieve output file"), but the command executed and logged.

**In the logs (on ws01, not dc01):**
- 11x event **4624** Type 3 (network logon) and 11x **4672** (special privileges) for `bob` — admin creds used over the network. Source IP was null on these.
- event **4688** (command-line process auditing, enabled by the Lab-Logging GPO) captured the wmiexec fingerprint:
  `parent=WmiPrvSE.exe  name=cmd.exe  cmd=cmd.exe /Q /c whoami & hostname 1> \Windows\Temp\<random> 2>&1`
- Note: Sysmon event 1 did **not** capture the child cmd.exe (sysmon-modular config filtered it). 4688 covered the gap — why multiple log sources matter.
- ECS field mapping: the Windows integration maps 4688/Sysmon to `process.parent.name`, `process.name`, `process.command_line` (not `winlog.event_data.*`).

**Detection rule:** `Lateral movement - WMI remote command execution (wmiexec)` (Custom query, High):
```
event.code : "4688" and process.parent.name : "WmiPrvSE.exe" and process.name : ("cmd.exe" or "powershell.exe")
```
Tightening option: add `and process.command_line : *\Windows\Temp\*` for the Impacket-specific output-redirect pattern.

**Verified:** re-ran the lateral movement (21:33 UTC). Rule fired High at 21:37:46 (plus earlier look-back hits). Minor: confirm the rule severity is set to High (early look-back alerts showed Low).

**Still open to try later:** detect on the logon side too (4624 Type3 + 4672 burst for one admin account); enable Defender event collection in Fleet to catch the AV block as telemetry; try other exec methods (`--exec-method smbexec/atexec`) and compare signatures.

---

## Backlog items — DONE 2026-12-16

### Hash cracking (closing the loop on EX-02/EX-03)
- Installed john + hashcat on atk01. Built a 1,725-word list of season/month + year + common-password patterns (how weak corp passwords are actually guessed).
- `hashcat -m 19700` cracked **svc_sql = `Password123`** (AES256 TGS). `hashcat -m 18200` cracked **carol = `Spring2024!`** (AS-REP RC4). Both instant.
- Lesson: predictable passwords fall to a tiny targeted wordlist; the full chain spray -> crack -> roast -> crack -> move is proven.

### BloodHound path mapping
- `pipx install bloodhound`; `bloodhound-python -u user01 -p ... -d lab.local -ns 10.10.2.10 -c All --zip` on atk01. 32 users, 52 groups, 2 computers.
- Parsed the JSON directly (no neo4j GUI). Findings: Kerberoastable = svc_sql + svc_honey(decoy); AS-REP roastable = carol; Domain Admins = alice, labadmin, administrator (alice has a weak password = crown-jewel path); WS01 local admins = **0 collected** (couldn't read ws01's local group remotely as user01 — a real collection limitation; bob's admin rights are invisible to the graph though real).

### Atomic Red Team (blocked by Defender; ran equivalents)
- ART framework install was **blocked by Defender/AMSI** twice: the `IEX` download cradle ("malicious content...blocked by your antivirus"), and the module import (the `.psm1` is flagged, so `Invoke-AtomicTest` never loaded). Disabling Defender was deliberately NOT done.
- Finding: this host's Defender blocks Atomic Red Team's framework. Realistic.
- Instead ran the discovery techniques' actual commands on ws01 (whoami /all, net user/group /domain, ipconfig, arp, tasklist, systeminfo, nltest, net localgroup) = ATT&CK T1033/T1087.001/T1016/T1057/T1082/T1069/T1018. Defender allows these.
- Telemetry (4688/Sysmon on ws01): net.exe, net1.exe, ipconfig.exe, systeminfo.exe, tasklist.exe, whoami.exe, ARP.EXE, nltest.exe all captured.
- **Detection rule** (created via Kibana API, id b66bc1aa-5ac1-48e5-993c-a811c397fa11): `Reconnaissance - burst of discovery commands from one host` (Threshold, Medium):
  `event.code : ("4688" or "1") and process.name : ("whoami.exe" or "systeminfo.exe" or "ipconfig.exe" or "arp.exe" or "tasklist.exe" or "nltest.exe" or "net.exe" or "net1.exe" or "hostname.exe" or "netstat.exe" or "nbtstat.exe" or "route.exe" or "dsquery.exe" or "quser.exe")`, group by host.name, cardinality of process.name >= 5.
- Verified: re-ran the recon batch; rule fired Medium (22:01:17 and 22:06:17 UTC).
- Cleanup: removed the C:\AtomicRedTeam folder and the Defender exclusion; confirmed Defender real-time protection still ON.

**Rule count after backlog: 7.** All exported to exports/detection-rules.ndjson.

---

## Template for the next entry

```
## EX-0N <name> — <status> <date>

**Technique:** <what + MITRE id>
**Target:** <host/account>
**From:** <host/tool>
**Run:** <commands>
**Result:** <what happened>
**In the logs:** <event ids, datasets, key fields>
**Detection rule:** <name, type, query, threshold>
**Why this logic:** <reasoning>
**Verified:** <how you confirmed the rule fired>
```
