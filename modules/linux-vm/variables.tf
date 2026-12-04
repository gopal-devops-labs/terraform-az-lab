variable "vm_size" {
  description = "Azure VM SKU size"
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
variable "admin_username" {
  description = "Admin username for the Ubuntu VM"
  type        = string
}
variable "ssh_public_key_path" {
  description = "Local file path to your SSH public key"
  type        = string
}
variable "subnet_id" {
  description = "ID of the Subnet where the VM will be deployed"
  type        = string
}
variable "rg_location" {
  description = "Location of the Azure Resource Group"
  type        = string
}
variable "rg_name" {
  description = "Name of the Azure Resource Group"
  type        = string
}
