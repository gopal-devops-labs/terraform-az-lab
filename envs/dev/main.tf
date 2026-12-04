provider "azurerm" {
  features {}
}

resource "azurerm_resource_group" "rg-tf-lab" {
  name     = var.resource_group_name
  location = var.location
}
module "network" {
  source           = "../../modules/network"
  rg_location      = azurerm_resource_group.rg-tf-lab.location
  rg_name          = azurerm_resource_group.rg-tf-lab.name
  vnet_name        = var.vnet_name
  subnet_name      = var.subnet_name
  address_space    = var.address_space
  allowed_ssh_cidr = var.allowed_ssh_cidr # CIDR block allowed for SSH access, load from <FileName>.auto.tfvars
}
module "linux-vm" {
  source              = "../../modules/linux-vm"
  rg_location         = azurerm_resource_group.rg-tf-lab.location
  rg_name             = azurerm_resource_group.rg-tf-lab.name
  vm_size             = var.vm_size
  vm_name             = var.vm_name
  vm_image            = var.vm_image
  nic_name            = var.nic_name
  pip_name            = var.pip_name
  admin_username      = var.admin_username
  subnet_id           = module.network.subnet_id
  ssh_public_key_path = var.ssh_public_key_path
}
