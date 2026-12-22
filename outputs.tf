locals {
  atk_ip = oci_core_instance.vm["atk01"].public_ip
}

output "atk01_public_ip" {
  value = local.atk_ip
}

output "ssh_atk01" {
  value = "ssh ubuntu@${local.atk_ip}"
}

output "ssh_elk01" {
  value = "ssh -J ubuntu@${local.atk_ip} ubuntu@10.10.2.20"
}

output "tunnel_kibana_and_rdp" {
  description = "Then open http://localhost:5601 and RDP to localhost:33891 (dc01) / localhost:33892 (ws01)"
  value       = "ssh -N -L 5601:10.10.2.20:5601 -L 33891:10.10.2.10:3389 -L 33892:10.10.2.11:3389 ubuntu@${local.atk_ip}"
}

output "windows_initial_opc_passwords" {
  description = "terraform output -json windows_initial_opc_passwords"
  value       = { for k, v in data.oci_core_instance_credentials.win : k => v.password }
  sensitive   = true
}
