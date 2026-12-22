# Detection engineering: the method, the rules, and how to reuse them

The blue-team companion to [EXERCISES.md](EXERCISES.md). That file is the chronological record of each attack; this one zooms out to the **transferable skill** — how to turn an attack into a rule — plus a catalogue of the seven rules built in this lab and how to load them into a fresh Kibana. Read [CONCEPTS.md](CONCEPTS.md) first for *why* each attack behaves the way it does.

Contents:
1. [The detection loop](#1-the-detection-loop)
2. [Choosing a rule type](#2-choosing-a-rule-type)
3. [Windows event reference](#3-windows-event-reference)
4. [The seven rules in this lab](#4-the-seven-rules-in-this-lab)
5. [Tuning: the false-positive discipline](#5-tuning-the-false-positive-discipline)
6. [Exporting and re-importing rules](#6-exporting-and-re-importing-rules)

---

## 1. The detection loop

Every exercise followed the same five steps. This is the method, independent of any particular attack:

1. **Attack** — run one technique from atk01 against the lab, and **note the exact time**. (Time is how you find the needle later.)
2. **Find it** — in Kibana **Discover** (`logs-*`), narrow the time picker to that minute and locate the events the attack produced. Read the actual field names and values (this is where you learn the data).
3. **Detect** — in **Security → Rules → Create new rule**, write a query that matches *those events* but not normal activity. Match the **shape** of the attack (many identities, a rare flag, an unusual parent process), not a literal password or account, so it generalises.
4. **Re-run** — run the attack again and confirm the rule raises an alert in **Security → Alerts**. A rule you haven't watched fire on a real event is not finished.
5. **Record** — log the rule, its logic, and the verification in [EXERCISES.md](EXERCISES.md), and export it (step 6 below).

The order matters: you write the rule **from real telemetry you've already seen**, not from a blog. That is what catches the EX-02 trap (a textbook rule that never fires because your tickets are AES, not RC4).

---

## 2. Choosing a rule type

Kibana offers several rule types. This lab used three; picking the right one is half the design.

| Rule type | Fires when | Use it for | Example here |
| --- | --- | --- | --- |
| **Custom query** | Any single event matches a KQL query | A signature that lives in one event — a rare flag, a specific field value, an unusual process | AS-REP (PreAuthType=0), honeypot ticket, wmiexec parent process |
| **Threshold** | A field's value count or **cardinality** crosses a number within the look-back, grouped by a field | "Too many *distinct* X from one Y" — the aggregate shape of spraying and recon | Password spray (≥10 distinct users per source IP), recon burst (≥5 distinct discovery binaries per host) |
| **Event Correlation (EQL)** | An ordered **sequence** of events matches within a time span | "A then B" — correlation in time that single events can't express | Successful spray (a 4625 failure *then* a 4624 success from the same IP) |

Rule of thumb:
- One weird event → **Custom query**.
- Too many of something → **Threshold** (and threshold on **cardinality** when it's "many *different*" things, on **count** when it's "many" of one thing).
- A story that needs ordering ("failed, then succeeded") → **EQL sequence**.

Severity is a judgement about **what the event means**, not how loud it is: an *attempt* (spray detected) is Medium; a *success* (spray landed, foothold gained) is High; a honeypot touch (unambiguous, pre-breach) is Critical.

---

## 3. Windows event reference

The events these rules are built on, and the field each key value lives in (mind the ECS mapping — see [CONCEPTS.md](CONCEPTS.md#field-mapping-ecs--a-practical-gotcha)):

| Event | Meaning | Key fields (ECS) | Seen in |
| --- | --- | --- | --- |
| **4624** | Logon succeeded | `winlog.event_data.LogonType`, `source.ip`, `winlog.event_data.TargetUserName` | EX-01, EX-04 |
| **4625** | Logon failed | same as 4624, plus status/sub-status codes | EX-01 |
| **4672** | Special privileges assigned at logon | `winlog.event_data.SubjectUserName` | EX-04 (admin creds used) |
| **4688** | Process created (with command line, via GPO) | `process.name`, `process.parent.name`, `process.command_line` | EX-04, recon |
| **4768** | Kerberos TGT requested | `winlog.event_data.TargetUserName`, **`winlog.event_data.PreAuthType`** | EX-03 |
| **4769** | Kerberos service ticket requested | `winlog.event_data.ServiceName`, **`winlog.event_data.TicketEncryptionType`** | EX-02 |
| **4104** | PowerShell script block logged | `powershell.file.script_block_text` | (available; not yet used) |
| **Sysmon 1** | Process create (Sysmon's view) | `process.*` | EX-04 (note: filtered out the child here) |

Encryption / pre-auth values to recognise: `TicketEncryptionType` **`0x17`** = RC4 (weak), **`0x12`** = AES256 (strong). `PreAuthType` **`0`** = no pre-auth (the AS-REP red flag), **`2`** = normal.

---

## 4. The seven rules in this lab

A human-readable catalogue of what is in [exports/detection-rules.ndjson](exports/detection-rules.ndjson). Full context for each is in the matching EXERCISES entry.

| # | Name | Type | Severity | Catches |
| --- | --- | --- | --- | --- |
| 1 | Password spray — multiple accounts from one source (SMB) | Threshold | Medium | ≥10 distinct `TargetUserName` in 4625s from one `source.ip` |
| 2 | Successful password spray — failure then success | EQL sequence | High | 4625 then 4624 from the same `source.ip` within 5m (the spray *landed*) |
| 3 | Kerberoasting — RC4 service ticket (classic) | Custom query | High | 4769 with `TicketEncryptionType 0x17`, excluding krbtgt and machine accounts |
| 4 | Kerberoasting honeypot — ticket for decoy SPN | Custom query | Critical | any 4769 for `ServiceName: svc_honey` (zero false positives) |
| 5 | AS-REP roasting — TGT without pre-auth | Custom query | High | 4768 with `PreAuthType: 0` |
| 6 | Lateral movement — WMI remote execution (wmiexec) | Custom query | High | 4688 where parent is `WmiPrvSE.exe` and child is `cmd.exe`/`powershell.exe` |
| 7 | Reconnaissance — burst of discovery commands | Threshold | Medium | ≥5 distinct discovery binaries (4688/Sysmon1) on one `host.name` |

The exact KQL/EQL for each is in [EXERCISES.md](EXERCISES.md). Two deserve a second look:

- **Rule 3 is the teaching rule that *doesn't* fire.** It is the industry-standard Kerberoasting detection, and it stayed empty because Server 2022 issues AES tickets, not RC4. It is kept on purpose, to show that a correct-looking rule can be blind. **Rule 4** (the honeypot) is what actually catches roasting here.
- **Rules 1, 6, 7 are "shape" rules** (many identities / unusual lineage / many tools) and generalise to any variant of the attack. **Rules 4, 5 are "misconfiguration" rules** (a decoy touched / a dangerous setting used) and double as config audits.

---

## 5. Tuning: the false-positive discipline

A rule is only trustworthy once you've shown it stays **quiet** on benign activity that resembles the attack. EX-01 did this deliberately:

- Generated benign noise: **8 failed logons for one account** (`user01`) — a flustered user mistyping, from the same source IP as the attack.
- The spray rule (≥10 *distinct* usernames) **did not fire**: cardinality was 1, far below 10.
- The lesson: the gap between benign (1 distinct user) and attack (20 distinct users) is why a threshold of 10 is safe. A threshold of 2 would alert on the mistyping user — a false positive that would get the rule muted and the real attack missed.

General principles the lab surfaced:
- **Threshold on the dimension that separates benign from malicious** (distinct usernames, not failure count).
- **An over-sensitive rule is worse than none** — analysts mute noisy rules, so a false-positive-prone rule hides the true positive it was meant to catch.
- **EQL sequences can over-fire**: the successful-spray rule emitted 3 alerts for one spray because `sequence by source.ip` pairs the success with several preceding failures. Real fixes: require several failures first (`with runs=N`) or dedupe. (Left as-is in the lab, noted for later.)

---

## 6. Exporting and re-importing rules

### Export (done after every rule change)
From your laptop, with the SSH key loaded and the tunnel up:

```powershell
cd "$env:USERPROFILE\Desktop\OCI detection\purple-lab"
.\export-rules.ps1        # writes exports/detection-rules.ndjson (BOM-free, re-importable)
```

The script pulls every rule from Kibana's detection-engine API. It writes **UTF-8 without a BOM** on purpose — PowerShell 5.1's default `Set-Content` adds a BOM that makes Kibana reject the file on import.

### Re-import into a fresh Kibana (e.g. after a rebuild)
The NDJSON is a portable backup — the detection logic survives teardown even though the lab does not.

1. In Kibana: **Security → Rules → Import**, choose `exports/detection-rules.ndjson`.
   - (Older/alternative path: **Stack Management → Saved Objects → Import**.)
2. The rules import **disabled**. Enable the ones you want under **Security → Rules**.
3. Rules reference data views/index patterns (`logs-*`) and fields — they only fire once the matching integrations (Windows System/Security, Sysmon) are shipping data again. Rebuild and re-enroll the hosts first (see [LAB-GUIDE.md](LAB-GUIDE.md#5-enroll-a-host-in-fleet)).
4. The **honeypot rule (4)** also needs the `svc_honey` account recreated on the DC — it was added by hand, not by Terraform (see EX-02).

> What's worth keeping after the trial ends: this NDJSON, [EXERCISES.md](EXERCISES.md), [CONCEPTS.md](CONCEPTS.md) and this file. Together they let you rebuild the knowledge — and the detections — without the running lab.
