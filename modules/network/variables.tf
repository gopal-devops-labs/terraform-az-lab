variable "vnet_name" {
  description = "Name of the Virtual Network"
  type        = string
}
variable "subnet_name" {
  description = "Name of the Subnet"
  type        = string
}
variable "network_sg_name" {
  description = "Name of the Network Security Group"
  type        = string
}
variable "address_space" {
  description = "CIDR block for the Virtual Network"
  type        = list(string)
}
variable "resource_group_location" {
  description = "Location of the Azure Resource Group"
  type        = string
}
variable "resource_group_name" {
  description = "Name of the Azure Resource Group"
  type        = string
}
variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into the VM. Override this by setting the environment variable: export TF_VAR_allowed_ssh_cidr=<Your Machine IP Address>/32"
  type        = string
  validation {
    condition     = can(cidrhost(var.allowed_ssh_cidr, 0)) && !contains(["0.0.0.0/0", "*", "Internet"], var.allowed_ssh_cidr)
    error_message = "The allowed_ssh_cidr must be a valid CIDR and cannot be 0.0.0.0/0, *, or Internet."
  }
}
variable "tags" {
  description = "Tags to be applied to the network resources"
  type        = map(string)
  default     = {}
}
