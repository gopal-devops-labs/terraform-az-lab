provider "azurerm" {
  features {}
}

resource "azurerm_resource_group" "main" {
  name     = local.resource_group_name
  location = var.resource_group_location
  tags     = local.tags
}
module "network" {
  source                  = "../../modules/network"
  resource_group_location = azurerm_resource_group.main.location
  resource_group_name     = azurerm_resource_group.main.name
  vnet_name               = local.vnet_name
  subnet_name             = local.subnet_name
  network_sg_name         = local.network_sg_name
  address_space           = var.address_space
  allowed_ssh_cidr        = var.allowed_ssh_cidr # CIDR block allowed for SSH access, load from <FileName>.auto.tfvars
  tags                    = local.tags
}
module "linux_vm" {
  source                  = "../../modules/linux_vm"
  resource_group_location = azurerm_resource_group.main.location
  resource_group_name     = azurerm_resource_group.main.name
  # tflint-ignore: azurerm_linux_virtual_machine_retired_size # B-series v1 retires Nov 15, 2028; Basv2 quota is 0 here.
  vm_size              = var.vm_size
  vm_name              = local.vm_name
  vm_image             = var.vm_image
  nic_name             = local.nic_name
  pip_name             = local.pip_name
  admin_username       = var.admin_username
  subnet_id            = module.network.subnet_id
  admin_ssh_public_key = var.admin_ssh_public_key # Override this by setting environment variable: export TF_VAR_admin_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"
  tags                 = local.tags
}
locals {
  name_suffix         = "${var.appname}-${var.environment}-${local.region}"
  resource_group_name = "rg-${local.name_suffix}"
  nic_name            = "nic-${local.name_suffix}"
  pip_name            = "pip-${local.name_suffix}"
  vnet_name           = "vnet-${local.name_suffix}"
  subnet_name         = "snet-vm-${local.name_suffix}"
  network_sg_name     = "nsg-vm-${local.name_suffix}"
  vm_name             = "vm-${local.name_suffix}-01"
  tags = {
    environment = var.environment
    project     = var.project
    managed_by  = "terraform"
    repo        = var.repo
  }
  region_codes = { centralus = "cus", eastus = "eus", southcentralus = "scus" }
  region       = local.region_codes[lower(replace(var.resource_group_location, " ", ""))]
}

