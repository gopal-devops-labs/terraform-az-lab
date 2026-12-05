# terraform-az-lab

Terraform on Azure, built the way teams run it: reusable modules, one folder
per environment, remote state with locking, quality gates before every commit,
and (in progress) a GitHub Actions pipeline that signs in to Azure with OIDC.

It deploys a small, locked-down Linux VM environment: a virtual network, a
subnet with a network security group that allows SSH only from one IP range,
and an Ubuntu VM that accepts SSH keys only.

## What it builds

```mermaid
flowchart LR
  subgraph state["rg-tfstate-dev-cus (bootstrap script)"]
    sa["Storage account<br/>container: tfstate<br/>blob: dev/terraform-az-lab.tfstate"]
  end
  subgraph lab["rg-tflab-dev-cus (Terraform)"]
    subgraph vnet["vnet-tflab-dev-cus 10.10.0.0/16"]
      subgraph snet["snet-vm-tflab-dev-cus 10.10.1.0/24"]
        nic["nic-tflab-dev-cus"] --> vm["vm-tflab-dev-cus-01<br/>Ubuntu 24.04, Standard_B1s"]
      end
    end
    nsg["nsg-vm-tflab-dev-cus<br/>allow TCP 22 from allowed_ssh_cidr only"] -. attached to .-> snet
    pip["pip-tflab-dev-cus<br/>static public IP"] --> nic
  end
  you["You / CI runner"] -- "SSH (key only)" --> pip
  you -- "terraform state, Entra ID auth" --> sa
```

| Module | Resources |
|---|---|
| `modules/network` | Virtual network, subnet (`cidrsubnet` of the address space), NSG with one SSH rule, NSG-to-subnet association |
| `modules/linux_vm` | Static public IP, network interface, Ubuntu Linux VM (SSH key authentication, VM extensions blocked) |
| `envs/dev` | Resource group, naming and tags (`locals`), calls both modules |
| `bootstrap/` | Script that creates the state storage once, before Terraform runs |

## Repository layout

```
.
├── bootstrap/
│   └── create-state-storage.sh   # one-time: state storage account, container, role
├── envs/
│   └── dev/                      # root configuration for dev
│       ├── main.tf               # resource group, locals (names, tags), module calls
│       ├── variables.tf
│       ├── outputs.tf
│       ├── versions.tf           # provider pins + empty azurerm backend block
│       ├── terraform.tfvars      # non-secret dev values
│       └── backend.hcl.example   # copy to backend.hcl (git-ignored)
├── modules/
│   ├── network/
│   └── linux_vm/
├── .pre-commit-config.yaml       # fmt, validate, TFLint, gitleaks
└── .tflint.hcl                   # TFLint core + azurerm rulesets
```

## Design choices

- **Naming:** `<type>-<app>-<environment>-<region code>`, built in one `locals`
  block, for example `vm-tflab-dev-cus-01`. The region code comes from a lookup
  map, so an unsupported region fails at `plan`.
- **Tags on every taggable resource:** `environment`, `project`, `managed_by`,
  `repo`. (`azurerm` has no `default_tags`, so they're passed explicitly.)
- **Remote state in Azure Storage:** shared keys disabled (Entra ID sign-in
  only), no public access, TLS 1.2, blob versioning, and 7-day soft delete for
  blobs and containers. Locking uses blob leases.
- **No secrets or personal values in the repo:** the SSH public key and the
  allowed SSH source range are inputs set locally in a git-ignored
  `*.auto.tfvars` file or as `TF_VAR_*` environment variables.
- **SSH source must be a real range:** validation rejects `0.0.0.0/0`, `*` and
  `Internet`.
- **Modules don't configure providers:** the provider and backend live only in
  `envs/dev`; modules declare `required_providers` with a minimum version.

## Prerequisites

- An Azure subscription where you have **Owner** (the bootstrap creates a role
  assignment), and the Azure CLI signed in (`az login`)
- Terraform 1.9 or later
- An SSH key pair (`ssh-keygen -t ed25519`)
- For the quality checks: `pre-commit`, TFLint, Checkov and gitleaks

## Quick start

```bash
# 1. Create the state storage (once; safe to run again)
./bootstrap/create-state-storage.sh centralus dev
#    → save the printed lines as envs/dev/backend.hcl

# 2. Your personal values (git-ignored)
cd envs/dev
cat > personal.auto.tfvars <<EOF
allowed_ssh_cidr     = "$(curl -s https://api.ipify.org)/32"
admin_ssh_public_key = "$(cat ~/.ssh/id_ed25519.pub)"
EOF

# 3. Initialize with the remote backend, then plan and apply
terraform init -backend-config=backend.hcl
terraform plan -input=false -out=tfplan
terraform apply tfplan

# 4. Connect
$(terraform output -raw ssh_command)

# 5. Clean up the lab resources (the state storage stays)
terraform destroy
```

If `terraform init` returns `403 AuthorizationPermissionMismatch` right after
the bootstrap, the new role assignment hasn't applied yet. Wait a few minutes
and retry.

## Inputs (envs/dev)

| Variable | Required | Default | Description |
|---|---|---|---|
| `environment` | yes | | `dev` or `prod` (validated) |
| `appname` | yes | | Short app name used in resource names (`tflab`) |
| `resource_group_location` | yes | | Azure region, e.g. `Central US` |
| `allowed_ssh_cidr` | yes | | Source range allowed to SSH, e.g. `203.0.113.10/32` |
| `admin_ssh_public_key` | yes | | SSH public key for the admin user |
| `vm_image` | yes | | Marketplace image: `publisher`, `offer`, `sku`, `version` |
| `address_space` | no | `["10.0.0.0/16"]` | VNet address space (dev uses `10.10.0.0/16`) |
| `vm_size` | no | `Standard_B1s` | VM size |
| `admin_username` | no | `azureuser` | Admin user name |
| `project` | no | `terraform-az-lab` | `project` tag |
| `repo` | no | this repo | `repo` tag |

## Quality checks

| When | Check |
|---|---|
| Every `git commit` (pre-commit) | `terraform fmt`, `terraform validate`, TFLint (core + azurerm rules), gitleaks |
| Before a PR | `checkov -d . --framework terraform` (security and compliance policies; skips carry a written reason) |
| Every PR (CI, in progress) | All of the above plus `terraform plan` |

```bash
pre-commit install
pre-commit run --all-files
checkov -d . --framework terraform --quiet
```

## CI/CD (in progress)

GitHub Actions will run the checks and a `plan` on every pull request, and
`plan` / `apply` / `destroy` on demand from `main`. The pipeline signs in to
Azure with **OIDC workload identity federation**, so no client secret is
stored in GitHub.

## Cost and cleanup

The VM, its public IP and its disk cost roughly $12–15 a month if left
running (Central US, pay-as-you-go; check the Azure pricing calculator for
current prices). The state storage costs cents. Run `terraform destroy` when
you're done. To remove the state storage too:
`az group delete -n rg-tfstate-dev-cus`.

## Roadmap

- [x] Modules and a `dev` environment
- [x] Portable inputs, naming and tags
- [x] pre-commit, TFLint, Checkov, gitleaks
- [x] Remote state with a bootstrap script
- [ ] GitHub Actions with OIDC: checks and plan on PRs; plan, apply and destroy on demand
- [ ] `prod` environment without a public IP (Azure Bastion)
- [ ] Module versioning, `terraform test`, drift detection

## About this project

A hands-on lab built while learning Terraform on Azure, following enterprise
practices. Pair-programmed with Claude.
