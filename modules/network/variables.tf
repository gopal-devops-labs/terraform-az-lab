variable "vnet_name" {
  description = "Name of the Virtual Network"
  type        = string
}
variable "subnet_name" {
  description = "Name of the Subnet"
  type        = string
}
variable "address_space" {
  description = "CIDR block for the Virtual Network"
  type        = list(string)
}
variable "rg_location" {
  description = "Location of the Azure Resource Group"
  type        = string
}
variable "rg_name" {
  description = "Name of the Azure Resource Group"
  type        = string
}
variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into the VM"
  type        = string
  validation {
    condition     = can(cidrhost(var.allowed_ssh_cidr, 0)) && !contains(["0.0.0.0/0", "*", "Internet"], var.allowed_ssh_cidr)
    error_message = "The allowed_ssh_cidr must be a valid CIDR and cannot be 0.0.0.0/0, *, or Internet."
  }
}
