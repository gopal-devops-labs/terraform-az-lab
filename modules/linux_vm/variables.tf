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
  type        = map(string)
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
variable "admin_ssh_public_key" {
  description = "Admin SSH public key for the Ubuntu VM. Override this by setting the environment variable: export TF_VAR_admin_ssh_public_key=\"$(cat ~/.ssh/id_ed25519.pub)\""
  type        = string
}
variable "subnet_id" {
  description = "ID of the Subnet where the VM will be deployed"
  type        = string
}
variable "resource_group_location" {
  description = "Location of the Azure Resource Group"
  type        = string
}
variable "resource_group_name" {
  description = "Name of the Azure Resource Group"
  type        = string
}
variable "tags" {
  description = "Tags to be applied to the VM"
  type        = map(string)
  default     = {}
}
