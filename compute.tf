data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.E4.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-[0-9]{4}.*"] # excludes Minimal and aarch64 builds
    regex  = true
  }
}

data "oci_core_images" "windows" {
  compartment_id           = var.compartment_ocid
  operating_system         = "Windows"
  operating_system_version = "Server 2022 Standard"
  shape                    = "VM.Standard.E4.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

locals {
  ad = data.oci_identity_availability_domains.ads.availability_domains[0].name

  # Windows user_data: cloudbase-init runs it as SYSTEM on first boot.
  # A small header carries the variables; the script body is loaded as-is.
  dc01_user_data = base64encode(join("\n", [
    "#ps1_sysnative",
    "$LabPassword = '${var.lab_password}'",
    file("${path.module}/windows/dc01.ps1"),
  ]))

  ws01_user_data = base64encode(join("\n", [
    "#ps1_sysnative",
    "$LabPassword = '${var.lab_password}'",
    "$DcIp = '10.10.2.10'",
    file("${path.module}/windows/ws01.ps1"),
  ]))

  vms = {
    atk01 = { shape = "VM.Standard.E5.Flex", os = "ubuntu", ocpus = 2, mem = 8, public = true, ip = "10.10.1.10", boot = 50,
      user_data = base64encode(file("${path.module}/cloudinit/atk01.yaml")) }
    # elk01 has 3 OCPUs, not 4: the OCI trial resource cap blocked lnx01 at 10 OCPUs
    elk01 = { shape = "VM.Standard.E5.Flex", os = "ubuntu", ocpus = 3, mem = 32, public = false, ip = "10.10.2.20", boot = 200,
      user_data = base64encode(templatefile("${path.module}/cloudinit/elk01.yaml.tftpl", {
        elk_script = file("${path.module}/elk/elk-setup.sh")
    })) }
    # lnx01 removed 2026-12-11: the OCI trial's resource creation limit refused it. Linux exercises use atk01/elk01.
    # To restore (e.g. after upgrading the account), uncomment:
    # lnx01 = { shape = "VM.Standard.E5.Flex", os = "ubuntu", ocpus = 1, mem = 8, public = false, ip = "10.10.2.30", boot = 50,
    #   user_data = base64encode(file("${path.module}/cloudinit/lnx01.yaml")) }
    dc01 = { shape = "VM.Standard.E4.Flex", os = "windows", ocpus = 2, mem = 16, public = false, ip = "10.10.2.10", boot = null,
      user_data = local.dc01_user_data }
    ws01 = { shape = "VM.Standard.E4.Flex", os = "windows", ocpus = 2, mem = 16, public = false, ip = "10.10.2.11", boot = null,
      user_data = local.ws01_user_data }
  }
}

resource "oci_core_instance" "vm" {
  for_each = local.vms

  availability_domain = local.ad
  compartment_id      = var.compartment_ocid
  display_name        = each.key
  shape               = each.value.shape # E4 out of host capacity in Hyderabad on 2026-12-11; Linux hosts on E5

  shape_config {
    ocpus         = each.value.ocpus
    memory_in_gbs = each.value.mem
  }

  create_vnic_details {
    subnet_id        = each.value.public ? oci_core_subnet.public.id : oci_core_subnet.private.id
    private_ip       = each.value.ip
    assign_public_ip = each.value.public
    hostname_label   = each.key
  }

  source_details {
    source_type             = "image"
    source_id               = each.value.os == "windows" ? data.oci_core_images.windows.images[0].id : data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = each.value.boot
  }

  metadata = {
    ssh_authorized_keys = file(pathexpand(var.ssh_public_key_path))
    user_data           = each.value.user_data
  }

  preserve_boot_volume = false

  # user_data only runs on first boot. Editing a cloud-init/PowerShell file later must not
  # rebuild a running VM (and the trial's creation cap may refuse to create it again).
  lifecycle {
    ignore_changes = [metadata]
  }
}

# Initial 'opc' password for each Windows VM (you'll be forced to change it on first RDP)
data "oci_core_instance_credentials" "win" {
  for_each    = { for k, v in local.vms : k => v if v.os == "windows" }
  instance_id = oci_core_instance.vm[each.key].id
}
