# Decisions Made

## [DEC-001] Use the OCI trial credit for a purple-team lab

* Date: 2026-12-10
* Status: Accepted
* Context: $300 OCI trial credit unused, trial ends Dec 19. Claude proposed four project ideas.
* Decision: Build a lab that teaches basic red teaming, shows how the activity looks in logs, and is used to write detections.
* Alternatives Rejected: Multi-SIEM Sigma test bench, OCI-native detections, Indian-region honeypot (proposed by Claude). Reason not chosen: [UNKNOWN].
* Consequences / Invariants: Every resource is reclaimed when the trial ends; only exported material (rules, notes, screenshots) is kept.

## [DEC-002] ELK stack as the lab SIEM

* Date: 2026-12-10
* Status: Accepted
* Context: User asked for the lab to run on the ELK stack.
* Decision: Elasticsearch + Kibana + Fleet / Elastic Agent; detections written in Kibana Security.
* Alternatives Rejected: Microsoft Sentinel (user's day-job SIEM). Reason: [UNKNOWN].
* Consequences / Invariants: Kibana needs `xpack.encryptedSavedObjects.encryptionKey` set for detection rules to run.

## [DEC-003] Deploy from the CLI with Terraform

* Date: 2026-12-10
* Status: Accepted
* Context: User asked for the fastest build using the CLI.
* Decision: Terraform with the OCI provider, authenticated through an OCI CLI config profile; teardown with `terraform destroy`.
* Alternatives Rejected: Building by hand in the OCI console. Reason: user asked for CLI deployments.
* Consequences / Invariants: Needs a local OCI CLI config with an API key; `terraform.tfvars` holds the lab password and must not be committed.

## [DEC-004] ELK installed by a guided, pausing script the user runs

* Date: 2026-12-10
* Status: Accepted
* Context: First time with ELK; user wanted to see how it gets deployed.
* Decision: `elk/elk-setup.sh`, 8 stages, prints every command and explains each stage before running it; `--auto` skips the pauses. Uses Elastic's 9.x apt repository.
* Alternatives Rejected: [UNKNOWN] (no alternative discussed).
* Consequences / Invariants: ELK is not built by Terraform; elk01 only gets the script and prerequisites from cloud-init.

## [DEC-005] Claude automates the domain controller and GPO

* Date: 2026-12-10
* Status: Accepted
* Context: User: "you can handle the DC and GPO".
* Decision: `windows/dc01.ps1` and `windows/ws01.ps1` run from Windows user_data, continue across reboots as a SYSTEM startup task, and log to `C:\lab\progress.log`.
* Alternatives Rejected: [UNKNOWN] (no alternative discussed).
* Consequences / Invariants: Recovery after an error is `Start-ScheduledTask LabSetup`, which resumes from the stage in `C:\lab\stage.txt`.

## [DEC-006] Five-VM topology on E4.Flex

* Date: 2026-12-10
* Status: Accepted
* Context: Proposed in the lab doc and built into Terraform; the user did not object.
* Decision: atk01 (attacker + jump host, public), elk01, dc01, ws01 (Windows Server 2022 as the workstation), lnx01; AMD E4.Flex shapes; Kibana and RDP only through an SSH tunnel via atk01.
* Alternatives Rejected: A1 (Arm) shapes. Reason: the user's account had A1 out-of-capacity errors.
* Consequences / Invariants: 5 of the trial's 8-instance limit used; SSH ingress only from the user's IP /32.

## [DEC-007] Advanced audit policy set locally with auditpol

* Date: 2026-12-10
* Status: Tentative
* Context: Implemented by Claude in the Windows scripts; not explicitly approved by the user.
* Decision: The Lab-Logging GPO carries the registry settings (command line in 4688, PowerShell script block + module logging, force subcategory audit settings); the advanced audit subcategories are set by `auditpol` on each host.
* Alternatives Rejected: Advanced audit policy inside the GPO (audit.csv). Reason given by Claude: local auditpol is more reliable to automate.
* Consequences / Invariants: Differs from production practice; noted in README.

## [DEC-008] Linux VMs on E5.Flex, Windows VMs stay on E4.Flex

* Date: 2026-12-11
* Status: Accepted
* Context: `terraform apply` failed for atk01, elk01, lnx01 with "Out of host capacity" on E4.Flex in ap-hyderabad-1; dc01 and ws01 had already been created on E4.Flex. Capacity report showed E5.Flex, E6.Flex, Standard3.Flex, E3.Flex AVAILABLE. Executed by Claude; user did not object.
* Decision: Per-VM `shape` in `compute.tf`. atk01, elk01, lnx01 on VM.Standard.E5.Flex (E5 core limit 13); dc01, ws01 unchanged on E4.Flex.
* Alternatives Rejected: Rebuilding all VMs on another shape: not discussed, [UNKNOWN]. E6.Flex: core limit 0. Standard3.Flex, E3.Flex: reason not established, [UNKNOWN].
* Consequences / Invariants: Mixed shapes. DEC-006's "all VMs on E4.Flex" no longer holds; DEC-006 entry not edited.

## [DEC-009] Reduce elk01 from 4 to 3 OCPUs

* Date: 2026-12-11
* Status: Accepted
* Context: lnx01 creation failed with "400-LimitExceeded, Your resource creation limit has been reached". User chose this option to try to free capacity.
* Decision: elk01 resized in place to 3 OCPUs / 32 GB (one reboot).
* Alternatives Rejected: Skip lnx01 (chosen later in DEC-010 after this failed); upgrade to Pay As You Go (not chosen at this point, reason [UNKNOWN]).
* Consequences / Invariants: Retry of lnx01 still failed, so the trial cap is not OCPU-based alone. elk01 remains at 3 OCPUs. The resize reboot interrupted elk01's cloud-init (runcmd did not run).

## [DEC-010] Run the lab with 4 VMs; lnx01 disabled

* Date: 2026-12-11
* Status: Accepted
* Context: Supersedes DEC-006 (five-VM topology). lnx01 blocked by the trial resource creation limit after DEC-009. User: "PYAG is facing issues for update; well proceed with the other one".
* Decision: lnx01 commented out in `compute.tf` with restore instructions; `ssh_lnx01` output removed. Linux exercises use atk01/elk01.
* Alternatives Rejected: Upgrade to Pay As You Go: the upgrade is failing for the user.
* Consequences / Invariants: No dedicated Linux target (nginx, `deploy` user, SSH password login). DEC-006's Status line was not changed.

## [DEC-011] Terraform ignores metadata changes on instances

* Date: 2026-12-11
* Status: Accepted
* Context: Editing `cloudinit/atk01.yaml` made `terraform plan` want to replace atk01 ("metadata forces replacement"); the trial cap might refuse to create it again. Executed by Claude; user did not object.
* Decision: `lifecycle { ignore_changes = [metadata] }` on `oci_core_instance.vm`.
* Alternatives Rejected: [UNKNOWN] (no alternative discussed).
* Consequences / Invariants: Edits to cloud-init or PowerShell files apply only to newly created VMs. Running VMs must be changed by hand.

## [DEC-012] Leave the lab running between sessions

* Date: 2026-12-11
* Status: Tentative
* Context: User asked whether to tear down or leave things at the end of a session. Claude recommended leaving everything running; the user did not explicitly confirm.
* Decision: No teardown or stop between sessions; `terraform destroy` only at the end (Dec 18-19).
* Alternatives Rejected: Teardown each session: rebuild may fail on E4 capacity or the trial cap. Stopping VMs: restarting needs host capacity again (E4 was out of capacity).
* Consequences / Invariants: Credit burn estimated by Claude at about $0.75/hour from list prices; not checked in Cost Analysis.

## [DEC-013] User creates the Fleet policies and enrolls agents in the Kibana UI

* Date: 2026-12-11
* Status: Accepted
* Context: Claude offered to create the policies through the Fleet API and enroll hosts over WinRM/SSH, or let the user do it in the UI. User: "ill do it its for learning".
* Decision: Agent policies and enrollment of dc01, ws01 and atk01 done by the user in Kibana. Claude installed Fleet Server on elk01 (the user's arm64 command failed twice; user asked Claude to take over) and verified the result.
* Alternatives Rejected: Claude creating policies and enrolling hosts via the Fleet API: the user wants to learn the steps.
* Consequences / Invariants: Policy names are "Windows Lab" and "Linux lab". Enrollment commands need the x86_64 package and `--insecure`.

## [DEC-014] Halt after atk01 enrollment; attack exercises start next session

* Date: 2026-12-11
* Status: Accepted
* Context: User: "we will enroll the atk one and then halt the session for now; next session will start with the attack".
* Decision: Session ends once atk01 is enrolled; the first attack exercise is the start of the next session. Which exercise: not chosen.
* Alternatives Rejected: [UNKNOWN] (none discussed).
* Consequences / Invariants: Day plan in the Claude Doc (exercises Dec 13-18, export Dec 18, destroy Dec 19) still applies.

## [DEC-015] Exercises follow an attack-find-detect-verify loop, logged in EXERCISES.md

* Date: 2026-12-13
* Status: Accepted
* Context: Starting the attack phase. EX-01 (password spray) was run this way and the user asked to continue with guided exercises.
* Decision: Each exercise: run one technique from atk01, find its events in Kibana Discover, write a detection rule, re-run to confirm the alert fires, then record it in `EXERCISES.md` (the file to export Dec 18). Detection rules match the behaviour's shape, not specific IOCs.
* Alternatives Rejected: Recording only in the Claude Doc: the doc's "Exercise modules" section was noted earlier as empty; a local file keeps the record with the code for export. [UNKNOWN] if the user also wants it mirrored to the Claude Doc.
* Consequences / Invariants: EX-01 done. Suggested next order: Kerberoasting, AS-REP roasting, lateral movement. Detection rules accumulate in Kibana and are exported with saved objects.

## [DEC-016] Adopt four additions; export rules to the repo as a recurring habit

* Date: 2026-12-14
* Status: Accepted
* Context: Claude suggested four additions at the end of EX-01; user said "incorporate the above examples".
* Decision: (A) Export detection rules to `exports/detection-rules.ndjson` after each rule change via `export-rules.ps1`, not only on Dec 18. (B) Finish EX-01's detection logic (successful-spray companion rule, threshold tuning, false-positive tuning round). (C) Atomic Red Team on the Windows hosts for broad telemetry. (D) BloodHound path mapping from atk01. B comes before EX-02 this session; C and D are backlog.
* Alternatives Rejected: Exporting only on Dec 18: a dead VM may be unrebuildable (E4 capacity, trial limit), so rules could be lost. [UNKNOWN] whether C/D get done before the trial ends.
* Consequences / Invariants: `exports/` and `export-rules.ps1` added. C needs a PowerShell install on dc01/ws01; D needs `bloodhound-python` on atk01 (not yet installed).

## [DEC-017] Honeypot (decoy SPN) account for high-fidelity kerberoasting detection

* Date: 2026-12-16
* Status: Accepted
* Context: EX-02. Server 2022 has RC4 disabled, so the classic 4769/RC4 kerberoast rule missed the AES roast of svc_sql. Needed a detection that catches AES roasting.
* Decision: Created `svc_honey` on dc01 (SPN MSSQLSvc/honeypot.lab.local:1433, strong random password, never used legitimately) and a Critical rule firing on any 4769 for it. Kept the RC4 rule too, to show the gap.
* Alternatives Rejected: RC4-only detection (misses AES, the whole problem); "distinct SPNs per user" threshold (needs several SPN accounts; lab has one real one); enabling RC4 on the DC (would make the lab less realistic).
* Consequences / Invariants: `svc_honey` exists on dc01 but is NOT in Terraform or dc01.ps1 — recreate by hand if the DC is rebuilt. Honeypot password not saved. `/etc/hosts` on atk01 maps lab.local -> DC for Kerberos name resolution.

## [DEC-018] Did not disable Defender to run Atomic Red Team; ran equivalent discovery commands

* Date: 2026-12-16
* Status: Accepted
* Context: Backlog item C. Atomic Red Team's installer and module import were both blocked by Defender/AMSI on ws01. Disabling real-time protection would have let it run but was declined (do not weaken host security controls to run a test tool).
* Decision: Left Defender on; ran the discovery techniques' underlying commands directly (whoami/net/ipconfig/arp/tasklist/systeminfo/nltest), which Defender allows and which produce the same ATT&CK telemetry. Built a Reconnaissance threshold rule (>=5 distinct discovery binaries per host) and verified it fires.
* Alternatives Rejected: Disabling Defender real-time protection (declined — undermines the host's security posture); full ART framework (blocked by AMSI; module .psm1 is signatured).
* Consequences / Invariants: "ART framework is blocked by this host's Defender" is itself a finding. ART folder and the temporary Defender exclusion were removed from ws01; RTP confirmed on. Recon rule id b66bc1aa-5ac1-48e5-993c-a811c397fa11.
