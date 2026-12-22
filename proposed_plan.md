# Proposed Plan

* Last Updated: 2026-12-17
* Status: PROPOSED (not approved)
* Based On: current_status.md as of 2026-12-13
* Goal: Run attack exercises against the lab, write one detection rule per exercise in Kibana, and export the results before the OCI trial ends on Dec 19.
* Progress: EX-01 password spray done (DEC-015, EXERCISES.md). User pausing Dec 13 to study; ~5 days of slack remain.

## Established Constraints

* OCI trial: $300 credit, ends Dec 19.
* The trial refused a 5th VM ("resource creation limit"); a destroyed VM may not be re-creatable. E4.Flex had no host capacity on 2026-12-11 (DEC-008, DEC-010, DEC-012).
* SSH ingress to atk01 only from <YOUR_HOME_IP>/32.
* Running VMs ignore edits to cloud-init / PowerShell files (DEC-011).
* Day plan from the Claude Doc: exercise modules Dec 13-18, export Dec 18, delete everything Dec 19 (DEC-014).
* Seeded weaknesses available: svc_sql (SPN), carol (no pre-auth), user01-user20, bob (local admin on ws01), alice (Domain Admin).

## Steps

1. Session start: load key, open tunnel, run `.\check-lab.ps1` | Depends on: None | Done when: all four agents `online` and every host has events in the last hour
2. [DONE] EX-01 password spray: run, find events, write rule, verify | Depends on: 1 | Done when: rule fires on re-run — confirmed 2026-12-13 (EXERCISES.md)
3. EX-02 Kerberoasting (svc_sql SPN) | Depends on: 1 | Done when: ticket requested from atk01, 4769 events found, rule fires on re-run
4. EX-03 AS-REP roasting (carol, no pre-auth) | Depends on: 1 | Done when: AS-REP obtained, 4768 events found, rule fires on re-run
5. EX-04 Lateral movement (user01/bob creds onto ws01) | Depends on: 1 | Done when: remote exec on ws01, events found on ws01, rule fires on re-run
6. Log each exercise in EXERCISES.md | Depends on: each of 3-5 | Done when: an EX-0N entry exists with the verified rule
7. Export rules, saved objects, notes, screenshots (Dec 18) | Depends on: 2-6 | Done when: files exist in `exports/` and committed
8. `terraform destroy` (Dec 19) | Depends on: 7, DEC-012 | Done when: OCI Cost Analysis shows no running resources in purple-lab

## Additions adopted 2026-12-14 (DEC-016)

* A. Export detection rules to the repo after every rule change, not just on Dec 18. Tool: `.\export-rules.ps1` -> `exports/detection-rules.ndjson`. First export done 2026-12-14 (1 rule). | Done when: `exports/` reflects the current rules
* B. Finish EX-01 detection logic (blue-team side), without re-teaching the attack: (b1) companion rule for a *successful* spray (4625 burst then 4624 from the same source IP), higher severity; (b2) threshold tuning; (b3) false-positive tuning round — generate benign logons and confirm the spray rule stays quiet. | Done when: EXERCISES.md EX-01 updated with the extra rule(s) and the FP result
* C. Atomic Red Team on dc01/ws01 — run a few labelled technique tests for broad telemetry. Needs a PowerShell install on the Windows hosts. | Done when: at least one test run and its telemetry found in Discover
* D. BloodHound path mapping from atk01 (`bloodhound-python`) to see the attack paths before exploiting them. | Done when: domain collected and the user01->bob->ws01 / svc_sql / carol paths reviewed
* These are a backlog; order is flexible. B before EX-02 per the user; C and D can slot in whenever.

## Risks / Unknowns

* Windows Defender on dc01/ws01 may block some tools; blocked runs still log, which is itself a finding.
* Cost (~$0.75/hour) is an estimate. Resolve: Billing > Cost Analysis.
* Home IP change breaks SSH to atk01. Resolve: update `my_ip_cidr`, `terraform apply`.
* Whether the ssh-agent keeps the key after a Windows reboot: [UNKNOWN]. Resolve: `ssh-add -l`.
* elk01 cluster health is yellow (single node). Not expected to affect the lab.
* Pay As You Go upgrade failing: cause [UNKNOWN].

## Decisions Needed From User

* Which exercise comes next (suggested order: Kerberoasting, AS-REP roasting, lateral movement).
* Export location for the Dec 18 export: [UNKNOWN].
* Whether exercise records should also be mirrored into the Claude Doc (DEC-015).
* DEC-012 (leave the lab running between sessions): confirm or change. (Lab left running over the Dec 13 study break without objection.)
* DEC-007 (auditpol instead of GPO audit.csv): accept or change.
* elk01: keep 3 OCPUs or resize back to 4.
* Whether to delete the `OCI_CLI` file in the project folder.
* Whether to update the Claude Doc's Build section to point to the README / LAB-GUIDE.md.
* Whether to add a `CLAUDE.md` with lab context.
* Whether to add a Phase 2 "AI-driven attack comparison" section to the doc.
