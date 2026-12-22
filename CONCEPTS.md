# Concepts: why each attack works and why it is detectable

This is the **study** half of the lab. [EXERCISES.md](EXERCISES.md) shows *what* was run and *which* rule caught it; this file explains the *why* underneath — enough Active Directory, Kerberos and detection theory to understand every exercise without any prior background. Read a section before (or after) its exercise. Nothing here needs the lab to be running, so it still teaches after teardown.

Contents:
1. [Active Directory in five minutes](#1-active-directory-in-five-minutes)
2. [How Windows proves who you are: NTLM and Kerberos](#2-how-windows-proves-who-you-are-ntlm-and-kerberos)
3. [The attacks, from first principles](#3-the-attacks-from-first-principles)
4. [The kill chain: how the exercises connect](#4-the-kill-chain-how-the-exercises-connect)
5. [Defensive concepts](#5-defensive-concepts)
6. [Glossary](#6-glossary)

---

## 1. Active Directory in five minutes

**Active Directory (AD)** is the directory service that runs most corporate Windows networks. One or more **domain controllers (DCs)** hold a shared database of every user, computer and group in a **domain** (here, `lab.local`). When you log into a company laptop with one username and password and it works on every system, that is AD.

Key ideas you need for this lab:

- **Domain controller (dc01).** Stores all accounts and passwords (as hashes), answers authentication requests, and issues Kerberos tickets. It is the crown jewel: control the DC and you control everything.
- **Domain member (ws01).** A machine joined to the domain. It trusts the DC to vouch for users, so a domain user can log into it.
- **Service account.** A user account that a service (a database, a web app) runs as, instead of a person. These matter a lot later — see SPNs.
- **Groups.** Collections of accounts that grant rights together. **Domain Admins** is the most powerful: its members fully control the domain. In this lab `alice`, `labadmin` and `administrator` are Domain Admins.
- **Local administrator vs domain admin.** A *local* admin controls one machine; a *domain* admin controls the whole domain. `bob` is a local admin on ws01 only — that is still enough to fully own ws01 (see lateral movement).
- **Everyone can read a lot.** Any authenticated domain user — even the weakest — can list users, groups, computers and service accounts by querying the DC over **LDAP**. That is by design (the network has to function), and it is why reconnaissance and roasting attacks need only one low-privilege foothold.

> The deliberately weak accounts in this lab and what each one teaches are tabulated in [LAB-GUIDE.md](LAB-GUIDE.md#0-how-the-pieces-fit) ("What is deliberately weak"). Their passwords live in [windows/dc01.ps1](windows/dc01.ps1) — don't read them before an exercise if you want to practise finding them.

---

## 2. How Windows proves who you are: NTLM and Kerberos

AD has two authentication protocols. You will see both in the logs.

### NTLM (the old one)
A challenge/response using your password hash. Simple, but it has no concept of tickets — every access re-authenticates — and it is the basis of "pass-the-hash." In this lab you mostly see its side effects: **logon events 4624 (success) / 4625 (failure)** with a **LogonType** that tells you *how* someone logged on.

LogonTypes worth knowing:

| LogonType | Meaning |
| --- | --- |
| 2 | Interactive (at the keyboard / RDP console) |
| 3 | **Network** (SMB, WMI, most remote access) — the one you see in spraying and lateral movement |
| 10 | RemoteInteractive (RDP) |

### Kerberos (the modern one)

Kerberos avoids sending the password around by handing out **tickets**. Think of an amusement park:

1. **You prove who you are once** and get a **TGT** (Ticket-Granting Ticket) — the wristband that says "the park knows this person." Issued by the DC's **Authentication Service**. Log event: **4768**.
2. **To ride a specific ride** (use a specific service) you show the wristband and get a **TGS** (service ticket) for that ride. Issued by the DC's **Ticket-Granting Service**. Log event: **4769**.
3. You hand the TGS to the service, which trusts it because it is encrypted with a key the service shares with the DC.

Two details are the whole basis of the roasting attacks:

- **Pre-authentication.** Normally, to get a TGT you must first prove you know your password (you encrypt a timestamp with your password hash; the DC checks it). This is "pre-auth." An account can be configured to *not require* it — and that is a hole (see AS-REP roasting). In logs, 4768 carries **PreAuthType**: `2` = normal pre-auth happened; `0` = **no pre-auth** (the red flag).
- **Service Principal Name (SPN).** A label on an account that says "this account runs service X on host Y," e.g. `MSSQLSvc/ws01.lab.local:1433`. To request a TGS (event 4769) for a service, you ask for it *by SPN*. Part of that TGS is encrypted with the **service account's password hash** — which is the opening for Kerberoasting.
- **Encryption type matters.** Tickets can be encrypted with **RC4** (weak, legacy — `0x17` in the logs) or **AES** (strong — `0x12`/`0x11`). Modern Windows (Server 2022 here) disables RC4 by default, which changes which detections work. See EX-02.

---

## 3. The attacks, from first principles

Each maps to an exercise in [EXERCISES.md](EXERCISES.md) and to one or more detection rules (see [DETECTIONS.md](DETECTIONS.md)).

### Password spraying → EX-01
**The idea.** Brute-forcing one account by trying thousands of passwords locks it out fast (AD lockout policies). *Spraying* flips it: try **one or two common passwords against many accounts**. Each account sees only one or two failures — below the lockout threshold — so it is quiet per-account but noisy in aggregate.

**Why it works.** In any large org, *someone* is using `Welcome2025!` or `Summer2025!`. You only need one.

**Why it is detectable.** The *shape* betrays it: one source IP producing failed logons (4625) against **many distinct usernames** in a short window. A real person mistyping their password fails against *one* account repeatedly. So you count **distinct usernames per source IP**, not failures per account. That is why the rule thresholds on username *cardinality*, not raw count. (See the false-positive tuning note in EX-01 for why the line is drawn at 10.)

### Kerberoasting → EX-02
**The idea.** Any authenticated user can request a TGS (4769) for any account that has an **SPN**. Part of that ticket is encrypted with the **service account's password hash**. You capture the ticket and crack it **offline** — no further contact with the DC, nothing to lock out, no failed logons.

**Why it works.** Service accounts often have old, weak, human-chosen passwords that never change, and crucially the attacker can grind guesses offline at billions/second.

**Why it is subtly hard to detect.** Requesting a service ticket is *normal* — it happens constantly. The classic rule keys on **RC4** tickets (`0x17`), because attackers historically forced RC4 (easier to crack). But on modern Windows **RC4 is disabled**, so the roast comes back as **AES** (`0x12`) and the textbook rule **sees nothing**. EX-02 shows exactly this: the RC4 rule stayed empty while the attack succeeded. The fix used here is a **honeypot SPN** (below). This is the lab's sharpest lesson: *a widely-recommended rule can silently fail to fit your environment.*

### AS-REP roasting → EX-03
**The idea.** If an account has **"Do not require Kerberos pre-authentication"** set, the DC will hand out that account's AS-REP (the TGT reply, event 4768) to **anyone who asks — no password needed**. Part of the reply is encrypted with the account's password hash, so again: capture, crack offline.

**Why it works.** Pre-auth-disabled accounts exist for legacy app compatibility and get forgotten. No credentials are needed to roast them — just the account name.

**Why it is cleanly detectable.** Unlike Kerberoasting, the signature is a **rare misconfiguration**: a 4768 with **PreAuthType = 0**. In this lab, 24h of traffic had 13 normal (PreAuthType 2) vs 1 with PreAuthType 0 — the attack. So the textbook rule both catches the attack *and* flags the dangerous setting. EX-03 vs EX-02 is the contrast to internalise: **sometimes the standard rule fits perfectly; sometimes it misses everything. Judging which is the skill.**

### Lateral movement → EX-04
**The idea.** Once you have a credential (e.g. `bob`, a local admin on ws01), you use it to **run commands on another machine** over the network — here via **WMI** (`wmiexec`), which spawns your command under the `WmiPrvSE.exe` service process.

**Why it works.** Admin credentials are reusable across every machine that trusts them. One compromised password becomes code execution elsewhere.

**Why it is detectable.** The *process lineage* is unusual: a command interpreter (`cmd.exe` / `powershell.exe`) launched by **`WmiPrvSE.exe`**, often redirecting output to `\Windows\Temp\`. That parent→child pattern almost never happens in normal use. EX-04 also teaches a telemetry lesson: **Sysmon missed the child process** (its config filtered it), but **Windows event 4688** (command-line process auditing, turned on by the Lab-Logging GPO) caught it — which is why you collect more than one log source.

### Reconnaissance → backlog (Atomic Red Team equivalents)
**The idea.** After landing on a host, an attacker runs a burst of built-in discovery commands — `whoami /all`, `net user /domain`, `ipconfig`, `nltest`, `tasklist` — to map the environment. These are all legitimate tools (they ship with Windows), so no single one is suspicious.

**Why it is detectable.** The **burst** is the tell: many *different* discovery binaries running on one host in a short window. So, like spraying, you threshold on the **count of distinct discovery process names** per host, not on any one command.

---

## 4. The kill chain: how the exercises connect

The exercises are not random — they chain into one realistic intrusion:

```
  spray (EX-01)            →  foothold: user01's password
      │
      ├─ roast SPNs (EX-02) →  svc_sql ticket  ─┐
      │                                          ├─ crack offline (backlog) → service-account passwords
      ├─ AS-REP roast (EX-03)→  carol's hash   ─┘
      │
      ├─ recon (backlog)     →  map hosts, groups, admins
      │
      └─ lateral move (EX-04)→  code execution on ws01 (bob = local admin)
```

A real operator sprays to get *any* valid account, uses that single low-privilege foothold to roast every service and pre-auth-disabled account (no extra privilege needed), cracks the weak ones offline, maps the domain with BloodHound to find the shortest path to Domain Admin, and uses harvested admin creds to move host-to-host. Every step leaves a different trace — which is the point of building a detection for each.

> **BloodHound** (backlog) deserves a note: it collects the whole AD graph (users, groups, sessions, admin rights, ACLs) and finds the *shortest path* from where you are to Domain Admin. Defenders use the same tool to find and cut those paths before an attacker walks them. In this lab it confirmed `svc_sql`/`svc_honey` are kerberoastable, `carol` is AS-REP-roastable, and `alice` is a weak-password Domain Admin (a crown-jewel path).

---

## 5. Defensive concepts

### Honeypot (decoy) accounts
A **honeypot SPN** is a service account that no real service ever uses — `svc_honey` here, with a strong random password. Because nothing legitimate ever requests its ticket, **any** 4769 for it is malicious *by definition*: zero false positives, works regardless of encryption type. It is the countermeasure to the EX-02 problem (the RC4 rule missing AES roasts). The general pattern — plant something only an attacker would touch and alert on any touch — is **deception engineering**.

### "Does the textbook rule fit my environment?"
The single most important blue-team lesson in this lab. A detection you copied from a blog can be:
- **Right and quiet** (EX-03: PreAuthType=0 is genuinely rare here) ✅
- **Right but blind** (EX-02: the RC4 rule can't see AES roasts on modern Windows) ❌

You only know which by **running the attack and checking what actually landed in your logs** — exactly the attack→find→detect→verify loop the lab is built around. Never deploy a rule you haven't seen fire on a real event in *your* telemetry.

### Defence in depth for logging
EX-04 showed Sysmon missing a process that event 4688 caught. No single sensor sees everything. In this lab the Windows telemetry comes from several sources at once (Security log, Sysmon, PowerShell logging) so a gap in one is covered by another. When you write a rule, know *which* source feeds the field you're matching on.

### AMSI and endpoint defence (the Atomic Red Team block)
**AMSI** (Antimalware Scan Interface) lets Windows Defender inspect scripts *as they run*, not just files on disk. When the backlog tried to install Atomic Red Team, Defender/AMSI blocked both the download cradle and the signed `.psm1` module — a realistic, correct defence. Rather than disable Defender (deliberately *not* done — weakening the host's security controls was out of scope), the equivalent discovery commands were run directly, which Defender allows, and a detection built from their telemetry. The lesson: modern endpoint defence is itself part of the environment you're testing, and "the tool was blocked" is a finding, not a failure.

### Field mapping (ECS) — a practical gotcha
Elastic normalises logs into the **Elastic Common Schema (ECS)**. Where you look for a value depends on the source:
- Logon/Kerberos fields from the Security log stay under **`winlog.event_data.*`** (e.g. `winlog.event_data.TargetUserName`, `winlog.event_data.PreAuthType`).
- Process fields from 4688/Sysmon are mapped to **`process.name`**, **`process.parent.name`**, **`process.command_line`** — *not* `winlog.event_data.*`.

Matching the wrong field name is the most common reason a rule "doesn't fire" on an event you can plainly see in Discover.

---

## 6. Glossary

| Term | Meaning |
| --- | --- |
| **AD / domain** | Active Directory; the shared account database for `lab.local`, run by the DC. |
| **DC** | Domain controller (dc01). Holds all accounts/hashes, issues Kerberos tickets. |
| **LDAP** | The protocol used to query AD (list users, groups, SPNs). Readable by any domain user. |
| **NTLM** | Legacy challenge/response auth. Produces 4624/4625 logon events. |
| **Kerberos** | Modern ticket-based auth. Produces 4768 (TGT) and 4769 (TGS) events. |
| **TGT** | Ticket-Granting Ticket — proof you authenticated, issued at logon (event 4768). |
| **TGS** | Service ticket — lets you use one specific service (event 4769). |
| **SPN** | Service Principal Name — label marking an account as running a service; the handle Kerberoasting grabs. |
| **Pre-authentication** | Proving your password *before* getting a TGT. Disabling it enables AS-REP roasting. PreAuthType=0 = disabled. |
| **RC4 / AES** | Ticket encryption. RC4 (`0x17`) = weak/legacy, usually disabled now; AES (`0x12`) = strong. Changes which detections work. |
| **Kerberoasting** | Requesting a service ticket for an SPN account, then cracking its hash offline. |
| **AS-REP roasting** | Grabbing the TGT reply of a pre-auth-disabled account and cracking it offline, with no credentials. |
| **Lateral movement** | Using a harvested credential to run code on another host (here, WMI / `wmiexec`). |
| **Honeypot account** | A decoy (e.g. `svc_honey`) nothing legitimate uses; any access to it is malicious. |
| **BloodHound** | Tool that graphs AD and finds the shortest path to Domain Admin; used by both sides. |
| **AMSI** | Antimalware Scan Interface — lets Defender scan scripts as they execute. |
| **ECS** | Elastic Common Schema — the normalised field names you query in Kibana. |
| **LogonType** | *How* a logon happened: 2 interactive, 3 network, 10 RDP. |
| **Cardinality** | Count of *distinct* values (e.g. distinct usernames) — the basis of the spray and recon thresholds. |
| **Threshold / EQL / Custom query rule** | The three Kibana rule types used here. See [DETECTIONS.md](DETECTIONS.md). |

Operational terms (jump host, tunnel, Fleet, Elastic Agent, Sysmon, Auditd) are in [LAB-GUIDE.md](LAB-GUIDE.md#0-how-the-pieces-fit).
