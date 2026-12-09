# terraform-az-lab

An Azure infrastructure lab built the way platform and DevOps teams run
Terraform:

- **Infrastructure as code:** reusable modules, one folder per environment,
  consistent names and tags
- **Remote state:** Azure Storage with locking and versioning, and Entra ID
  sign-in only (no account keys)
- **Bootstrap scripts:** set up the state storage and the pipeline's Azure
  identity in one command; they check everything before changing anything,
  and remove it all again on cleanup
- **Quality and security gates:** formatting, validation and TFLint on every
  commit and pull request, gitleaks for committed secrets, and Checkov for
  misconfigurations
- **Secretless CI/CD:** GitHub Actions signs in to Azure with OIDC; the
  scanners run without Azure access, and deploys run only by hand from `main`
  with a typed confirmation

It deploys a small, locked-down Linux VM: a virtual network and subnet, a
network security group that allows SSH only from one IP range, and an Ubuntu
VM that accepts SSH keys only.

## About this project

A hands-on portfolio lab: I developed the Terraform code, the bootstrap scripts
and the CI/CD pipeline to build this Azure infrastructure, following enterprise
practices, and tested it end to end from a fresh clone. I played both roles:
platform engineer (the bootstrap and access) and DevOps engineer (the code and
the pipeline). Built with Claude Code as a pair programmer: I made the design
decisions, and ran, tested and reviewed every change.

Shared as is under the [MIT license](LICENSE): fork it and use it freely. It
isn't maintained for outside contributions, so issues and pull requests are
turned off.

## What it builds

```mermaid
flowchart TB
  you["You / CI runner"]
  subgraph state[" "]
    stT["<b>Resource group</b><br/>rg-tfstate-dev-cus<br/>(bootstrap script)"]:::title
    subgraph sacc[" "]
      saT["<b>Storage account</b><br/>sttflabdev + 6 characters<br/>Entra ID sign-in only"]:::title
      subgraph cont[" "]
        contT["<b>Container</b><br/>tfstate"]:::title
        blob["<b>Blob</b> (the state file)<br/>dev/<br/>terraform-az-lab.tfstate<br/>versioned, locked by lease"]
        contT ~~~ blob
      end
      saT ~~~ cont
    end
    stT ~~~ sacc
  end
  subgraph lab[" "]
    labT["<b>Resource group</b><br/>rg-tflab-dev-cus<br/>(Terraform)"]:::title
    pip["pip-tflab-dev-cus<br/>static public IP"]
    nsg["nsg-vm-tflab-dev-cus<br/>TCP 22 from<br/>allowed_ssh_cidr only"]
    subgraph vnet[" "]
      vnetT["<b>VNet</b><br/>vnet-tflab-dev-cus<br/>10.10.0.0/16"]:::title
      subgraph snet[" "]
        snetT["<b>Subnet</b><br/>snet-vm-tflab-dev-cus<br/>10.10.1.0/24"]:::title
        nic["nic-tflab-dev-cus"]
        vm["vm-tflab-dev-cus-01<br/>Ubuntu 24.04<br/>Standard_B1s"]
        snetT ~~~ nic
        nic --> vm
      end
      vnetT ~~~ snet
    end
    labT ~~~ pip
    labT ~~~ nsg
    pip --> nic
    nsg -. "attached to" .-> snet
  end
  you -- "state, Entra ID sign-in" --> blob
  you -- "SSH (key only)" --> pip
  classDef title fill:none,stroke:none
  %% Line styles: thicker, colored. Links are numbered in the order they appear above
  %% (the invisible ~~~ links count too, so they're skipped here).
  linkStyle 4,8,9 stroke:#2f81f7,stroke-width:3.0px
  linkStyle 10,11 stroke:#f0883e,stroke-width:3.0px
  style state stroke:#3fb950,stroke-width:3.0px
  style lab stroke:#3fb950,stroke-width:3.0px
  style sacc stroke:#d29922,stroke-width:3.0px
  style cont stroke:#d29922,stroke-width:3.0px
  style vnet stroke:#a371f7,stroke-width:3.0px
  style snet stroke:#a371f7,stroke-width:3.0px
```

| Module | Resources |
|---|---|
| `modules/network` | Virtual network, subnet (`cidrsubnet` of the address space), NSG with one SSH rule, NSG-to-subnet association |
| `modules/linux_vm` | Static public IP, network interface, Ubuntu Linux VM (SSH key authentication, VM extensions blocked) |
| `envs/dev` | Resource group, naming and tags (`locals`), calls both modules |
| `bootstrap/` | One-time scripts, run before Terraform: the state storage, and the pipeline's Azure identity and GitHub secrets. `bootstrap.sh` runs both in the right order (setup or cleanup). |

## Repository layout

```
.
├── .github/
│   ├── workflows/
│   │   ├── terraform-ci.yml      # every PR: checks job, then plan job
│   │   └── terraform-deploy.yml  # by hand from main: plan | apply | destroy
│   └── CODEOWNERS
├── bootstrap/
│   ├── bootstrap.sh              # runs both scripts below in order: setup | cleanup
│   ├── state-storage.sh          # state storage account, container, your data role, backend.hcl
│   └── pipeline-identity.sh      # pipeline identity (OIDC), roles, GitHub secrets
├── envs/
│   └── dev/                      # root configuration for dev
│       ├── main.tf               # resource group, locals (names, tags), module calls
│       ├── variables.tf
│       ├── outputs.tf
│       ├── versions.tf           # provider pins + empty azurerm backend block
│       ├── terraform.tfvars      # non-secret dev values
│       └── backend.hcl.example   # template for backend.hcl (git-ignored)
├── modules/
│   ├── network/
│   └── linux_vm/
├── .pre-commit-config.yaml       # fmt, validate, TFLint, gitleaks
├── .tflint.hcl                   # TFLint core + azurerm rulesets
├── .gitignore                    # state, plans, personal values, keys, secrets
└── LICENSE                       # MIT
```

## Design choices

**Infrastructure**
- **Naming:** `<type>-<app>-<environment>-<region code>`, built in one `locals`
  block (`vm-tflab-dev-cus-01`); an unsupported region fails at `plan`.
- **Tags on every taggable resource:** `environment`, `project`, `managed_by`,
  `repo`.
- **Remote state in Azure Storage, Entra ID sign-in only:** no account keys to
  leak; blob leases lock the state, and versioning and soft delete make it
  recoverable.
- **Bootstrap scripts outside Terraform:** the state storage has to exist
  before Terraform can use it.
- **Modules don't configure providers:** the provider and backend live only in
  `envs/dev`, so the modules work the same in any environment.
- **No personal values in the repo:** the SSH key and the allowed source range
  are inputs, and validation rejects `0.0.0.0/0`.
- **VM size `Standard_B1s`:** a documented exception to a TFLint rule (the
  newer sizes need vCPU quota the subscription doesn't have).

**Pipeline**
- **OIDC, no client secret:** nothing to store or rotate; Azure trusts only
  PRs in this repo and runs from `main`, identified by the repo's numeric ID.
- **Scanners never get Azure access:** the `checks` job runs without an Azure
  token; only the separate `plan` job can sign in.
- **Actions pinned to commit SHAs:** a moved tag can't change the code that
  runs.
- **Deploys only by hand from `main`:** with a typed confirmation, applying
  exactly the saved plan.
- **IDs stored as GitHub secrets:** none is a password, but GitHub masks
  secret values in the run logs.

**Lab shortcuts** (an enterprise setup would not allow these):
- The pipeline identity has Contributor on the whole subscription, not only on
  the application's resource groups.
- One identity runs both PR plans and deploys; production gives plans a
  read-only identity.
- The VM has a public IP, with SSH open to one IP range; production would use
  a private subnet with Azure Bastion or a VPN.
- One person holds both roles here (see [About](#about-this-project)). In
  enterprise environments, different teams hold them, with different access:
  - **Platform team (elevated access)** runs the bootstrap: **Owner** or
    **User Access Administrator** on the subscription to grant roles,
    permission to register apps in Microsoft Entra ID, and **admin** on the
    repo to set the pipeline's secrets.
  - **DevOps team (restricted access)** changes the code and runs the
    pipeline: **write** access to the repo. Azure changes go through the
    pipeline's identity, not their own accounts. To run `terraform plan`
    locally, they also need **Storage Blob Data Contributor** on the state
    storage and **Reader** on the lab resources.

## Prerequisites

- macOS or Linux (on Windows, WSL) with the Azure CLI (`az login`), Terraform
  1.9 or later, and the GitHub CLI (`gh auth login`)
- An SSH key pair: `ssh-keygen -t ed25519`
- Your own Azure subscription where you're **Owner** and can register apps in
  Microsoft Entra ID (true for a personal Azure account)
- Your own copy of this repo (a fork) where you're **admin**, so the bootstrap
  can set the pipeline's secrets. Forks start with Actions turned off: turn
  them on in the fork's Actions tab. In your copy, update `repo` in
  `envs/dev/terraform.tfvars` (a tag on every resource) and the owner in
  `.github/CODEOWNERS`. If the bootstrap picks the original repo instead of
  yours, set `GH_REPO=your-name/terraform-az-lab` and rerun.
- Optional, for the quality and security checks: pre-commit, TFLint and
  Checkov

## Quick start

```bash
# 1. One-time bootstrap (safe to run again): the state storage, envs/dev/backend.hcl,
#    and the pipeline's Azure identity and GitHub secrets. Checks everything first,
#    then asks once.
./bootstrap/bootstrap.sh setup centralus
#    Without the pipeline: ./bootstrap/state-storage.sh setup centralus dev

# 2. Your personal values (git-ignored)
cd envs/dev
cat > personal.auto.tfvars <<EOF
allowed_ssh_cidr     = "$(curl -s https://api.ipify.org)/32"
admin_ssh_public_key = "$(cat ~/.ssh/id_ed25519.pub)"
EOF

# 3. Initialize with the remote backend (envs/dev/backend.hcl comes from step 1),
#    then plan and apply
terraform init -backend-config=backend.hcl
terraform plan -input=false -out=tfplan
terraform apply tfplan

# 4. Connect
$(terraform output -raw ssh_command)
```

If `terraform init` returns `403 AuthorizationPermissionMismatch` right after
the bootstrap, the new role assignment hasn't applied yet. Wait a few minutes
and retry.

On a second machine, `envs/dev/backend.hcl` (git-ignored) is missing. Recreate
it with `./bootstrap/state-storage.sh setup centralus dev`, which reuses the
existing storage, then run step 3.

When you're done, follow [Cleanup](#cleanup) to remove the lab, so it doesn't
keep costing money.

## Quality and security checks

- **Code quality:** `terraform fmt`, `terraform validate` and TFLint, on every
  commit (pre-commit) and every PR (CI)
- **Security:** gitleaks for committed secrets on every commit; Checkov for
  misconfigurations before a PR and on every PR
- **Change review:** every PR runs `terraform plan`, so reviewers see exactly
  what would change

```bash
pre-commit install                            # once: fmt, validate, TFLint and gitleaks on every commit
pre-commit run --all-files                    # all of them, on the whole repo
checkov -d . --framework terraform --quiet    # before opening a PR
```

## CI/CD

```mermaid
flowchart LR
  pr["Pull request to main"] --> checks["checks job<br/>fmt, validate, TFLint, Checkov<br/>(no Azure access)"]
  checks -- pass --> plan["plan job<br/>OIDC sign-in, terraform plan,<br/>change list on the run summary"]
  plan --> merge["Review and merge"]
  merge --> deploy["terraform-deploy (by hand, main only)<br/>plan | apply | destroy"]
```

| Workflow | Runs when | What it does |
|---|---|---|
| `terraform-ci` | Every PR to `main` that changes `envs/`, `modules/`, `.tflint.hcl` or the workflows | `checks` job, then the `plan` job against the shared dev state. The run's summary lists each change (action and address only). PRs from forks get the checks but no plan. |
| `terraform-deploy` | Started by hand from `main` (Actions → terraform-deploy → Run workflow) | `plan`, `apply` or `destroy` for dev. `apply` and `destroy` run only if the `confirm` box repeats the action name. It applies the saved plan file, so it does exactly what the log shows. One run at a time; others queue. |

```bash
gh workflow run terraform-deploy.yml -f action=plan
gh workflow run terraform-deploy.yml -f action=apply -f confirm=apply
gh workflow run terraform-deploy.yml -f action=destroy -f confirm=destroy
gh run watch
```

## Cleanup

The lab runs in your own Azure subscription, and you pay for what it creates.

When you're done, remove everything in this order:

```bash
# 1. The lab resources
cd envs/dev
terraform destroy

# 2. The bootstrap: the state storage, the pipeline identity and the GitHub secrets
cd ../..
./bootstrap/bootstrap.sh cleanup centralus
```
