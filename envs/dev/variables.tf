variable "resource_group_name" {
  description = "Name of the Azure Resource Group"
  type        = string
  default     = "rg-terraform-demo"
}

variable "location" {
  description = "Azure region where resources will be deployed"
  type        = string
  default     = "East US"
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into the VM. NOTE: Create a personal.auto.tfvars file to define this value. Terraform loads *.auto.tfvars files automatically"
  type        = string
}

variable "vnet_name" {
  description = "Name of the Virtual Network"
  type        = string
}

variable "subnet_name" {
  description = "Name of the Subnet"
  type        = string
}

variable "network_sg_name" {
  description = "Name of the Network Security Group for the Subnet"
  type        = string
}

variable "vm_name" {
  description = "Name of the Virtual Machine"
  type        = string
}

variable "vm_image" {
  description = "VM image in the format Publisher:Offer:Sku:Version"
  type        = string
}

variable "nic_name" {
  description = "Name of the Network Interface Card for the VM"
  type        = string
}

variable "pip_name" {
  description = "Name of the Public IP for the VM"
  type        = string
}

variable "address_space" {
  description = "CIDR block for the Virtual Network"
  type        = list(string)
  default     = ["10.0.0.0/16"]
}

variable "vm_size" {
  description = "Azure VM SKU size"
  type        = string
  default     = "Standard_B1s"
}

variable "admin_username" {
  description = "Admin username for the Ubuntu VM"
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Local file path to your SSH public key"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}
