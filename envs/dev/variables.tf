variable "resource_group_location" {
  description = "Location of the Azure Resource Group"
  type        = string
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into the VM. NOTE: Create a personal.auto.tfvars file to define this value. Terraform loads *.auto.tfvars files automatically. Alternatively, Override this by setting the environment variable: export TF_VAR_allowed_ssh_cidr=\"<Your Machine IP Address>/32\""
  type        = string
}

variable "vm_image" {
  description = "VM image in the format Publisher:Offer:Sku:Version"
  type        = map(string)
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
variable "admin_ssh_public_key" {
  description = "Admin SSH public key for the Ubuntu VM.Override this by setting the environment variable: export TF_VAR_admin_ssh_public_key=\"$(cat ~/.ssh/id_ed25519.pub)\" "
  type        = string
}
variable "environment" {
  description = "Environment for the deployment (e.g., dev, prod)"
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "Environment must be either 'dev' or 'prod'"
  }
}
variable "appname" {
  description = "Application name for the deployment"
  type        = string
}
variable "region" {
  description = "Azure region for the deployment"
  type        = string
  default     = "Central US"
}
variable "project" {
  description = "Project name for the deployment"
  type        = string
  default     = "terraform-az-lab"
}
variable "repo" {
  description = "Repository name for the deployment"
  type        = string
  default     = "github.com/gopal-devops-labs/terraform-az-lab"
}