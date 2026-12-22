# Start here

A self-contained purple-team course. You **attack** a small Active Directory lab, **watch the attacks surface in the logs**, and **write detections** for them in the ELK stack (Elasticsearch + Kibana). It was built on Oracle Cloud's free trial; the cloud lab is temporary, but these files are written to teach on their own **after the lab is torn down**.

If you only read one line: **open the files in the order in [Reading order](#reading-order) below, and do one exercise end-to-end to see how an attack becomes a detection.**

---

## What you'll learn

- How five classic AD attacks actually work — password spraying, Kerberoasting, AS-REP roasting, lateral movement, reconnaissance — and *why* each one works.
- What each attack looks like in Windows logs (which event IDs, which fields).
- How to turn that into a working **detection rule**, tune out false positives, and verify it fires.
- The judgement that matters most: **whether a textbook detection actually fits your environment** (sometimes it's perfect, sometimes it's silently blind).

No prior Active Directory, Kerberos or ELK knowledge is assumed — [CONCEPTS.md](CONCEPTS.md) builds it from scratch.

---

## The files, and what each is for

| File | It answers | Read it when |
| --- | --- | --- |
| **00-START-HERE.md** (this) | What is this and where do I begin? | First. |
| [CONCEPTS.md](CONCEPTS.md) | *Why* does each attack work and why is it detectable? (AD, Kerberos, the theory) | The **study** half — before/alongside the exercises. |
| [EXERCISES.md](EXERCISES.md) | *What* was run, what it produced in the logs, and the rule built from it | The **hands-on** record — one entry per exercise. |
| [DETECTIONS.md](DETECTIONS.md) | *How* to engineer a detection; the 7-rule catalogue; how to re-import them | The **blue-team** method and reference. |
| [LAB-GUIDE.md](LAB-GUIDE.md) | How do I operate the live lab? (connect, RDP, Kibana, troubleshoot) | When the lab is running and you need to drive it. |
| [README.md](README.md) | How do I build the lab from scratch? (Terraform, deploy, teardown) | When deploying or rebuilding. |

Supporting material: `exports/detection-rules.ndjson` (the 7 rules, portable backup); `check-lab.ps1` / `export-rules.ps1` (health check / rule export); the `windows/`, `cloudinit/`, `elk/` and `*.tf` files (the infrastructure code); and the handoff docs `current_status.md`, `decisions_made.md`, `proposed_plan.md` (project state and the reasoning behind each choice).

---

## Reading order

**If the lab is gone (study only):**
1. This file.
2. [CONCEPTS.md](CONCEPTS.md) — the theory, section by section.
3. [EXERCISES.md](EXERCISES.md) — each attack as it was actually run and detected.
4. [DETECTIONS.md](DETECTIONS.md) — the detection method and the rule catalogue.

**If you have a running lab (hands-on):**
1. This file, then skim [CONCEPTS.md](CONCEPTS.md).
2. [README.md](README.md) to build it (skip if already built).
3. [LAB-GUIDE.md](LAB-GUIDE.md) to connect and get your bearings in Kibana.
4. Do the exercises: read the concept in [CONCEPTS.md](CONCEPTS.md), run the attack from the recipe in [EXERCISES.md](EXERCISES.md), find the events, and build the rule following the loop in [DETECTIONS.md](DETECTIONS.md).

---

## The lab at a glance

Four cloud VMs on one private network, reached through a single jump host:

```
 your laptop ──SSH──▶ atk01 (attacker / jump host, public)
                          │ private network 10.10.0.0/16
            ┌─────────────┼───────────────┐
         dc01            ws01            elk01
   (domain controller)  (workstation)   (Elasticsearch + Kibana + Fleet)
     lab.local domain                   ← all hosts ship logs here
```

You run attacks from **atk01** against **dc01**/**ws01**, and every host's logs flow to **elk01**, where you hunt in Kibana and write detections. Full topology, IPs and the glossary of terms are in [LAB-GUIDE.md](LAB-GUIDE.md#0-how-the-pieces-fit).

## The exercises and the story they tell

They chain into one realistic intrusion — spray in, roast and crack credentials, map the domain, move laterally:

| # | Exercise | Technique (ATT&CK) | Detection built |
| --- | --- | --- | --- |
| EX-01 | Password spray | T1110.003 | Threshold + EQL (successful spray) |
| EX-02 | Kerberoasting | T1558.003 | Honeypot SPN (the RC4 classic rule is kept to show it *misses*) |
| EX-03 | AS-REP roasting | T1558.004 | PreAuthType=0 |
| EX-04 | Lateral movement (wmiexec) | T1021.006 / T1047 | WmiPrvSE → cmd/powershell |
| Backlog | Hash cracking · BloodHound · Recon | T1110.002 / discovery | Reconnaissance burst |

See the full chain diagram in [CONCEPTS.md](CONCEPTS.md#4-the-kill-chain-how-the-exercises-connect).

---

## Status

All four core exercises and the three backlog items are complete and verified; seven detection rules are built and exported. Current state, open items and the trial-end teardown are tracked in [current_status.md](current_status.md). Every design choice (and its alternatives) is in [decisions_made.md](decisions_made.md).

**Everything in this lab is deliberately weak and every password is a throwaway. Don't reuse any of it, and only ever run these attacks against a lab you own.**
