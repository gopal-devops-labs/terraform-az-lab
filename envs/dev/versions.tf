terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
  required_version = ">= 1.9"
  # The state lives in Azure Storage. The values are left out on purpose ("partial
  # configuration") and come from envs/dev/backend.hcl, which is git-ignored:
  #   terraform init -backend-config=backend.hcl
  # On a fresh clone that file is missing. Create it first (see backend.hcl.example or the
  # README, "Fresh clone"); don't answer init's prompts, because they don't ask for everything.
  backend "azurerm" {}
}
