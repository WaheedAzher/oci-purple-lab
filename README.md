# Purple lab on OCI: CLI build

> This file is the **build** reference. If you're here to learn (not deploy), start at [00-START-HERE.md](00-START-HERE.md).

One `terraform apply` builds the network and four VMs (lnx01 is disabled, see Notes). The domain controller, workstation, GPO and Linux hosts configure themselves. ELK is a guided script that you run and watch.

| Host | IP | Built by |
| --- | --- | --- |
| atk01 | 10.10.1.10 (+ public IP) | cloud-init: nmap, hydra, Impacket, NetExec, kerbrute |
| dc01 | 10.10.2.10 | `windows/dc01.ps1`: forest lab.local, users, GPO, audit policy, Sysmon |
| ws01 | 10.10.2.11 | `windows/ws01.ps1`: joins lab.local, firewall, audit policy, Sysmon |
| elk01 | 10.10.2.20 | You, with `elk/elk-setup.sh` |
| ~~lnx01~~ | 10.10.2.30 | Disabled: the OCI trial's resource creation limit refused it. Linux exercises use atk01/elk01. |

## 0. One-time setup on your laptop (about 10 min)

```bash
# OCI CLI (Linux/macOS/WSL)
bash -c "$(curl -L https://raw.githubusercontent.com/oracle/oci-cli/master/scripts/install/install.sh)"
oci setup config            # creates ~/.oci/config and an API key pair
# Console > Profile > API keys > Add API key > paste ~/.oci/oci_api_key_public.pem

# Terraform: https://developer.hashicorp.com/terraform/install

# Compartment for the lab
oci iam compartment create --compartment-id <tenancy-ocid> --name purple-lab --description "purple team lab"
```

Also set a budget alert: Billing > Budgets > $200.

## 1. Deploy (about 5 min for Terraform, then the hosts keep configuring themselves)

```bash
cp terraform.tfvars.example terraform.tfvars   # fill it in
terraform init
terraform plan
terraform apply
terraform output
```

## 2. Watch it build

| What | How | Ready when |
| --- | --- | --- |
| Linux hosts | `ssh ...` (from output), then `cloud-init status --wait` | `status: done` |
| dc01 (~25-35 min, 2 reboots) | Open the tunnel, RDP to `localhost:33891` as `opc` (initial password: `terraform output -json windows_initial_opc_passwords`). After promotion, log in as `LAB\labadmin`. Then run `Get-Content C:\lab\progress.log -Wait` | `DONE. dc01 is ready` |
| ws01 (waits for dc01, 1 reboot) | RDP `localhost:33892`, same command | `DONE. ws01 is ready` |

The tunnel command is `terraform output tunnel_kibana_and_rdp`. Leave it running in its own terminal.

If a Windows stage logs `ERROR`, fix the cause and run `Start-ScheduledTask LabSetup` to resume from that stage.

## 3. ELK: the part you watch

```bash
$(terraform output -raw ssh_elk01)
cloud-init status --wait
tmux new -s elk
sudo ./elk-setup.sh            # pauses and explains each of the 8 stages
# split the pane (Ctrl+b then ") and follow the services:
sudo journalctl -u elasticsearch -u kibana -f
```

At the end the script prints the Fleet steps. Do those in Kibana at http://localhost:5601 through the tunnel.

## 4. Teardown (Dec 18-19, after exporting)

```bash
terraform destroy
```

This deletes everything Terraform created, including the boot volumes. The compartment stays; delete it in the console if you want.

## 5. Rebuilding from scratch

Terraform rebuilds the network, the four VMs and the self-configuring Windows/ELK setup. A few things were added **by hand during the exercises** and are *not* in Terraform or the setup scripts — redo these after a fresh build, or the detections won't have anything to catch:

1. **Fill in the placeholders.** `terraform.tfvars` needs your `my_ip_cidr` (for SSH ingress) and `lab_password`. The helper scripts `check-lab.ps1` and `export-rules.ps1` have an `<ATK01_PUBLIC_IP>` placeholder — set it to the value of `terraform output -raw atk01_public_ip`. Same IP goes in the tunnel command in [LAB-GUIDE.md](LAB-GUIDE.md) section 1b.
2. **Enroll the hosts in Fleet** if they don't appear automatically: [LAB-GUIDE.md](LAB-GUIDE.md) section 5 (Windows Lab policy for dc01/ws01, Linux lab for atk01).
3. **atk01 exercise prerequisites** (the cloud-init tools — nmap, Impacket, NetExec, kerbrute — are already installed; these were added later):
   ```bash
   # Kerberos name resolution: atk01 uses OCI DNS, not AD DNS
   echo "10.10.2.10 lab.local LAB.LOCAL dc01.lab.local dc01" | sudo tee -a /etc/hosts
   # Cracking + path-mapping tools used by EX-02/03 and BloodHound
   sudo apt-get install -y john hashcat
   pipx install bloodhound        # provides bloodhound-python
   ```
4. **Recreate the `svc_honey` honeypot** on dc01 (powers the Critical Kerberoasting rule; added via WinRM as `labadmin`, not by `dc01.ps1`). A service account with SPN `MSSQLSvc/honeypot.lab.local:1433` and a strong random password that is never used legitimately — see EX-02 in [EXERCISES.md](EXERCISES.md).
5. **Re-import the detection rules** from `exports/detection-rules.ndjson` and enable them: [DETECTIONS.md](DETECTIONS.md) section 6. The rules only fire once the integrations are shipping data again (step 2), and rule 4 needs `svc_honey` to exist (step 4).

## Notes

- Advanced audit policy is set with `auditpol` on each host by the setup scripts. The GPO covers the registry settings: command line in 4688, PowerShell script block and module logging, and forcing subcategory audit settings. In a real environment you'd put the audit policy in the GPO too. Here it's local because that's more reliable to automate.
- `terraform.tfvars` holds your lab password. Don't commit it (the .gitignore excludes it).
- Every password in this lab is a throwaway. Don't reuse any of them.
- Shapes: dc01/ws01 run on E4.Flex; atk01/elk01 on E5.Flex because Hyderabad had no E4 host capacity on 2026-12-11. elk01 has 3 OCPUs (not 4) after the trial cap.
- `compute.tf` ignores `metadata` changes: editing a cloud-init or PowerShell file does not rebuild a running VM. Those files only matter for a fresh build.
- The SSH key `~/.ssh/oci_lab` has a passphrase. Load it once with `ssh-add` (Windows ssh-agent service) so the `ssh` and tunnel commands work without prompting.
- Windows Defender on dc01/ws01 blocks NetExec's default WMI exec output. `nxc winrm` works for admin tasks.
