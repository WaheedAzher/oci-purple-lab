variable "tenancy_ocid" {
  description = "Tenancy OCID (Profile menu > Tenancy)"
  type        = string
}

variable "compartment_ocid" {
  description = "Compartment to build the lab in (e.g. purple-lab)"
  type        = string
}

variable "region" {
  description = "OCI region identifier, e.g. ap-hyderabad-1 or ap-mumbai-1"
  type        = string
}

variable "oci_profile" {
  description = "Profile name in ~/.oci/config"
  type        = string
  default     = "DEFAULT"
}

variable "my_ip_cidr" {
  description = "Your public IP as /32, the only address allowed to SSH to atk01"
  type        = string
}

variable "ssh_public_key_path" {
  description = "Path to the SSH public key for the Linux hosts"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "lab_password" {
  description = "Lab-only password for the domain Administrator, DSRM and LAB\\labadmin. No single quotes. Must meet Windows complexity."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.lab_password) >= 12 && !strcontains(var.lab_password, "'")
    error_message = "Use at least 12 characters and no single quote."
  }
}
