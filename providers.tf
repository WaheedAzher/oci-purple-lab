terraform {
  required_version = ">= 1.5"
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = ">= 6.0"
    }
  }
}

# Uses the API key profile created by `oci setup config` (~/.oci/config)
provider "oci" {
  region              = var.region
  config_file_profile = var.oci_profile
}
