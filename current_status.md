# Current Status

* Last Updated: 2026-12-18
* Objective / Phase: Purple-team lab on the OCI trial ($300 credit, trial ends Dec 19) to learn basic red teaming, see the activity in logs, and write detections in ELK. Phase: exercises under way; EX-01 (password spray) complete with a working detection. User taking a break for the rest of 2026-12-13 to study concepts; lab left running.

## Working / Completed

* Checks run 2026-12-12 (all observed):
  * `terraform validate`: valid. `terraform plan -detailed-exitcode`: exit 0 (cloud matches config).
  * `oci compute instance list` (purple-lab): atk01, dc01, elk01, ws01 all RUNNING.
  * elk01: elasticsearch, kibana, elastic-agent active; cluster health yellow, 1 node; disk 6% of 193G.
  * Fleet: atk01, dc01, ws01, elk01 all `online`, agent 9.6.0.
  * Events in the last hour per host: dc01 ~8.2k, ws01 ~6.3k, elk01 ~1.2k, atk01 ~1k. Datasets seen: system.security, windows.sysmon_operational, windows.powershell, windows.powershell_operational, system.syslog, system.auth, auditd_manager.auditd (atk01), elastic_agent.*.
  * Detection rules in Kibana: 0 (as of this 2026-12-12 check; now 1, see EX-01 below).
  * From atk01: dc01 ports 88, 389, 445, 3389, 5985 open; ws01 ports 445, 3389, 5985 open; elk01 ports 8220, 9200 open.
  * ws01 services over WinRM: `Elastic Agent` and `Sysmon64` Running.
  * `bash -n elk/elk-setup.sh` OK; `cloudinit/atk01.yaml` and `lnx01.yaml` valid YAML; `windows/dc01.ps1` and `ws01.ps1` parse with the PowerShell parser. shellcheck not installed.
  * ssh-agent service Running; `oci-lab` key loaded.
* Fleet policies: "Windows Lab" (Windows integration + System; dc01, ws01), "Linux lab" (System + Auditd Manager; atk01), "Fleet Server Policy" (Fleet Server + System; elk01). Policies and enrollment of dc01, ws01, atk01 were done by the user in the Kibana UI; Fleet Server on elk01 was installed by Claude (x86_64 build).
* Topology: atk01 (E5.Flex 2 OCPU, public <ATK01_PUBLIC_IP>), elk01 (E5.Flex 3 OCPU / 32 GB), dc01 and ws01 (E4.Flex 2 OCPU / 16 GB). lab.local domain with seeded users, Lab-Logging GPO, Sysmon 15.30 on both Windows hosts.
* Project files:
  * `LAB-GUIDE.md` expanded (architecture, glossary, weak accounts, session start, RDP, Kibana password retrieval, enrollment, Discover searches and event IDs, exercise loop, troubleshooting table, session end, lab end, secrets).
  * `check-lab.ps1` added; run once successfully (Terraform drift, Windows ports, elk01 services, agents, per-host events). It sends remote scripts as base64 because PowerShell 5.1 added a BOM to piped text.
  * `README.md` updated for the 4-VM layout.
  * Learning docs added 2026-12-17 (student-perspective review): `00-START-HERE.md` (orientation, file map, reading order, exercise overview), `CONCEPTS.md` (AD/Kerberos/attack theory + why each attack is detectable + glossary), `DETECTIONS.md` (detection loop, rule-type guide, event reference, 7-rule catalogue, export/re-import). Cross-reference pointers added to README/LAB-GUIDE/EXERCISES. The folder now stands alone as a self-study course after teardown.
* Housekeeping done: stale `lab.tfplan` deleted (it contained the lab password); `.gitignore` now also excludes `*.tfplan` and `OCI_CLI`.
* EX-01 password spray complete (2026-12-13). Full record in `EXERCISES.md`. Observed: spray from atk01 against user01-user20 got 1 hit (user01:Welcome01!x); 4625/4624 events found in Discover; Threshold rule "Password spray - multiple accounts from one source (SMB)" (rule_id 9dd3971f-12d5-4574-98b0-6a37af5bb97d) created and confirmed firing on a re-run (cardinality 20 users, count 78, source.ip 10.10.1.10). Kibana now has 1 detection rule.

## In Progress

* Session 2026-12-16/17: ALL FOUR exercises complete (EX-01..EX-04), each verified by re-running the attack and watching the rule fire. Full records in EXERCISES.md. 6 detection rules in Kibana, all exported to exports/detection-rules.ndjson.
* Exercises done:
  * EX-01 password spray: threshold rule + EQL successful-spray rule + FP tuning.
  * EX-02 Kerberoasting (svc_sql, AES): RC4 classic rule (missed it) + honeypot rule on svc_honey (Critical, caught it).
  * EX-03 AS-REP roasting (carol): PreAuthType=0 rule (High, clean).
  * EX-04 lateral movement (bob wmiexec to ws01): 4688 WmiPrvSE->cmd.exe rule (High). Sysmon missed the child; 4688/GPO cmdline auditing caught it.
* Backlog all done 2026-12-16 (EXERCISES.md): cracked svc_sql=Password123 and carol=Spring2024! (john/hashcat on atk01); BloodHound mapped the domain (bloodhound-python on atk01); Atomic Red Team framework blocked by Defender/AMSI (did NOT disable Defender) so ran the equivalent discovery commands and built a Reconnaissance threshold rule (fired Medium). 7 detection rules now; exported.
* Remaining (optional): Dec 18 export of other saved objects/notes, Dec 19 terraform destroy.
* Lab/tooling changes this session: `svc_honey` honeypot on dc01 (not in Terraform); `/etc/hosts` on atk01 maps lab.local -> 10.10.2.10; installed on atk01: john, hashcat, bloodhound-python (pipx), build-essential; ws01 ART artifacts and Defender exclusion removed (Defender RTP confirmed on).
* Done this session (2026-12-14):
  * EX-01 companion rule built: EQL Event Correlation "Successful password spray - failure then success from one source" (rule_id 5800d965-0716-4e78-849f-e4be940ad833, High). Verified: spray re-run at 14:39 UTC fired the threshold rule (1 medium) and the EQL rule (3 high). The EQL rule emits multiple alerts per spray (noted in EXERCISES.md for later tuning).
  * False-positive tuning round: 8 failed logons for one account (user01) → threshold rule stayed quiet (cardinality 1 < 10). Confirms the threshold of 10.
  * Kibana now has 2 detection rules. Both exported to `exports/detection-rules.ndjson` via `export-rules.ps1`.
  * Fixed `export-rules.ps1`: was writing a UTF-8 BOM (PowerShell 5.1 Set-Content) that would break Kibana re-import; now writes BOM-free. Verified first byte is '{'.
  * Adopted four additions (DEC-016): A export habit (done), B EX-01 logic (done), C Atomic Red Team (backlog), D BloodHound (backlog).

## Blocked / Open Issues

* lnx01 not created: OCI "400-LimitExceeded, Your resource creation limit has been reached" (also after shrinking elk01 to 3 OCPUs). User reports the Pay As You Go upgrade is failing. lnx01 is commented out in `compute.tf`.
* E4.Flex was out of host capacity in ap-hyderabad-1 on 2026-12-11.
* The `~/elk-setup.sh` copy on elk01 is the old version; the fixes (umask, CA chmod, firewall rule) exist only in the local file. The same fixes were applied by hand on elk01.
* Outcome of elk-setup.sh stage 8 during the user's run: [UNKNOWN].
* `OCI_CLI` file (Console API-key config snippet, no private key; duplicate of `~/.oci/config`) deleted 2026-12-18 at the user's request.
* Terraform state (`terraform.tfstate`) is in the project folder and holds the lab password; it is git-ignored.
* Claude Doc's Build section still says `network.host: 0.0.0.0`; not updated.
* Windows Defender blocks NetExec's WMI exec output on dc01/ws01; `nxc winrm` works.
* Running cost (~$0.75/hour) is a list-price estimate; not checked in Cost Analysis.

## Immediate Next Steps (Ordered)

1. Load the SSH key if needed (`ssh-add -l`), open the tunnel, run `.\check-lab.ps1` (LAB-GUIDE.md section 1).
2. Pick the next exercise. Suggested order: Kerberoasting (svc_sql has an SPN), then AS-REP roasting (carol has no pre-auth), then lateral movement (user01/bob creds onto ws01). Not yet chosen.
3. Run it from atk01, find the events in Discover, write a detection rule, re-run to confirm the alert, then log it in `EXERCISES.md`.
4. Optional triage practice: mark the EX-01 alert Acknowledged/Closed in Security > Alerts.
