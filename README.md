# Terraform-AZ-Lab

Terraform on Azure, built the way teams run it: reusable modules, one folder
per environment, remote state with locking, quality gates before every commit,
and a GitHub Actions pipeline that signs in to Azure with OIDC, so no client
secret is stored anywhere. The reasons behind each choice are in
[docs/decisions.md](docs/decisions.md).

It deploys a small, locked-down Linux VM environment: a virtual network, a
subnet with a network security group that allows SSH only from one IP range,
and an Ubuntu VM that accepts SSH keys only.

## About this project

A hands-on lab built while learning Terraform on Azure, following enterprise
practices.

## Development approach

I built this lab with Claude Code (Anthropic's AI assistant) as a pair programmer.
That's deliberate: the repo also shows how I work with AI while staying
responsible for the result.

**My part**
- Set the goals and requirements, and made the design decisions and
  trade-offs recorded in [docs/decisions.md](docs/decisions.md).
- Built it phase by phase, one branch and pull request per phase. Every
  change, AI-written or not, went through my review and the same gates:
  pre-commit, TFLint, Checkov and a reviewed `terraform plan`.
- Validated it end to end on a real Azure subscription and GitHub: the
  bootstrap, plan, apply and destroy from my laptop and from the pipeline, and
  the deploy workflow's confirmation guard.

**Where Claude helped**
- Planning and code: a phase-by-phase build plan with reference solutions,
  refactoring my earlier Terraform into portable modules, and the bootstrap
  Bash scripts with their error handling.
- Troubleshooting and docs: diagnosing CI/CD failures from the logs (a TFLint
  rule missing locally, an OIDC subject mismatch, a VM quota limit) and first
  drafts of the documentation, which I edited.

## What it builds

```mermaid
flowchart LR
  you["You / CI runner"]
  subgraph state["rg-tfstate-dev-cus (bootstrap script)"]
    sa["Storage account<br/>container: tfstate<br/>state file for dev"]
  end
  subgraph lab["rg-tflab-dev-cus (Terraform)"]
    pip["pip-tflab-dev-cus<br/>static public IP"]
    nic["nic-tflab-dev-cus"]
    vm["vm-tflab-dev-cus-01<br/>Ubuntu 24.04<br/>Standard_B1s"]
    snet["snet-vm-tflab-dev-cus<br/>10.10.1.0/24"]
    vnet["vnet-tflab-dev-cus<br/>10.10.0.0/16"]
    nsg["nsg-vm-tflab-dev-cus<br/>TCP 22 from<br/>allowed_ssh_cidr only"]
    pip --> nic --> vm
    nic -- "in subnet" --> snet
    snet -- "part of" --> vnet
    nsg -. "attached to" .-> snet
  end
  you -- "SSH (key only)" --> pip
  you -- "state, Entra ID sign-in" --> sa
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
├── docs/
│   └── decisions.md              # why things are built this way
├── envs/
│   └── dev/                      # root configuration for dev
│       ├── main.tf               # resource group, locals (names, tags), module calls
│       ├── variables.tf
│       ├── outputs.tf
│       ├── versions.tf           # provider pins + empty azurerm backend block
│       ├── terraform.tfvars      # non-secret dev values
│       └── backend.hcl.example   # template for backend.hcl; see "Already bootstrapped?"
├── modules/
│   ├── network/
│   └── linux_vm/
├── .pre-commit-config.yaml       # fmt, validate, TFLint, gitleaks
├── .tflint.hcl                   # TFLint core + azurerm rulesets
├── .gitignore                    # state, plans, personal values, keys, secrets
└── LICENSE                       # MIT
```

## Design choices

- **Naming:** `<type>-<app>-<environment>-<region code>`, built in one `locals`
  block, for example `vm-tflab-dev-cus-01`. The region code comes from a lookup
  map, so an unsupported region fails at `plan`.
- **Tags on every taggable resource:** `environment`, `project`, `managed_by`,
  `repo`. (`azurerm` has no `default_tags`, so they're passed explicitly.)
- **Remote state in Azure Storage** with Entra ID sign-in only, versioning
  and soft delete ([decision 1](docs/decisions.md#1-remote-state-in-azure-storage-entra-id-sign-in-only)).
- **Modules don't configure providers;** the provider and backend live only in
  `envs/dev` ([decision 3](docs/decisions.md#3-module-boundaries)).
- **No personal values in the repo,** and the SSH source can't be opened to the
  whole internet ([decision 4](docs/decisions.md#4-no-personal-values-in-the-repo-ssh-locked-down)).
- **VM size `Standard_B1s`,** a documented exception to a TFLint rule
  ([decision 10](docs/decisions.md#10-standard_b1s-with-a-documented-exception)).

More detail, including what a production setup would do differently:
[docs/decisions.md](docs/decisions.md).

## Prerequisites

### Tools on the machine where you run it

The scripts are Bash, so use macOS or Linux (on Windows, use WSL).

| Tool | Needed for | Notes |
|---|---|---|
| Bash, git, curl, python3, shasum | The bootstrap scripts | Already installed on macOS and most Linux distributions |
| [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) | The bootstrap scripts and Terraform's sign-in | Sign in with `az login` |
| [Terraform](https://developer.hashicorp.com/terraform/install) 1.9 or later | Plan, apply and destroy | CI uses 1.17.0 |
| An SSH key pair | Signing in to the VM | `ssh-keygen -t ed25519`; the scripts read `~/.ssh/id_ed25519.pub` (set `SSH_PUBLIC_KEY` to use another key) |
| [GitHub CLI](https://cli.github.com/) | Pipeline setup only (`pipeline-identity.sh`, and `bootstrap.sh`, which runs it) | Sign in with `gh auth login` |
| [pre-commit](https://pre-commit.com/) | Checks on every commit | Runs `terraform fmt`, `validate`, TFLint and gitleaks; install the hooks with `pre-commit install` |
| [TFLint](https://github.com/terraform-linters/tflint) | The TFLint pre-commit hook | CI uses 0.66.0 |
| [Checkov](https://www.checkov.io/) | Security checks before a PR | `pip install checkov`; CI uses 3.4.14 |

Tested on macOS with Terraform 1.17.0, Azure CLI 2.92.0, GitHub CLI 2.70.0,
TFLint 0.66.0 and pre-commit 4.7.0.

### Access you need

**NOTE: Using your own Azure account and your own GitHub repo? Skip this table.**
You already have all the access it lists.

| What you run | Azure (on the subscription unless noted) | Microsoft Entra ID | GitHub repo |
|---|---|---|---|
| `bootstrap/state-storage.sh setup` | **Contributor**, to create the resource group and storage account, **plus** **Owner**, **User Access Administrator** or **Role Based Access Control Administrator**, to grant you Storage Blob Data Contributor on the storage account | – | – |
| `bootstrap/pipeline-identity.sh setup` | **Owner**, **User Access Administrator** or **Role Based Access Control Administrator**, to give the pipeline identity Contributor on the subscription and Storage Blob Data Contributor on the storage account | Permission to register applications (allowed for members by default, unless your organization turned it off), or the **Application Developer** role | **Admin**, to set secrets and variables |
| `bootstrap/bootstrap.sh setup` | Both rows above (it runs both scripts) | Same as above | Same as above |
| The same scripts with `cleanup` | The same rights as setup | Owner of the `gh-terraform-az-lab` app registration (you are, if you created it) | **Admin** |
| `terraform init`, `plan`, `apply`, `destroy` from your machine | **Storage Blob Data Contributor** on the state storage account, and **Contributor** (the code creates its own resource group) | – | – |
| The pipelines | None for you: the pipeline uses its own identity | – | **Write**, to open PRs and start `terraform-deploy` |

**NOTE:** the bootstrap needs elevated access because it creates role
assignments and an app registration. Subscription **Owner** covers only the
Azure column; registering the app is an Entra ID permission, and setting
secrets needs repo **admin**. With your own Azure account and repo you have all
three. In a company, a platform team usually runs the bootstrap, and DevOps
engineers get only the access in the `terraform` row (see [Already
bootstrapped?](#already-bootstrapped-new-laptop-or-another-clone), option B).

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

# 3. Initialize with the remote backend, then plan and apply
#    (needs envs/dev/backend.hcl, written by step 1; see "Already bootstrapped?" below)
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

## Already bootstrapped? (new laptop or another clone)

`envs/dev/backend.hcl` tells `terraform init` where the state lives. It's
git-ignored (a public repo shouldn't advertise the storage account name), so a
new clone doesn't have it, even when the state storage already exists in Azure.

Without `envs/dev/backend.hcl`, `terraform init` asks you to type some backend
values, then fails. It never falls back to a local state file, so you can't
deploy from an empty state by mistake. Instead of typing the values, press
Ctrl-C and create the file in one of these two ways.

**Option A: let the script write it.** Needs the same rights as
`state-storage.sh setup` (see [Access you need](#access-you-need)), because
the script also reapplies the storage settings and can grant you the data
role. It reuses the existing storage, writes `backend.hcl` and leaves the
pipeline setup alone:

```bash
./bootstrap/state-storage.sh setup centralus dev
cd envs/dev && terraform init -backend-config=backend.hcl
```

**Option B: copy the example file** (if you can't or don't want to run the
script, for example a teammate whose access an owner has already granted).
`envs/dev/backend.hcl.example` has every value except the storage account
name:

```bash
cp envs/dev/backend.hcl.example envs/dev/backend.hcl
az storage account list -g rg-tfstate-dev-cus --query "[].name" -o tsv   # prints the name
# Open envs/dev/backend.hcl and replace the storage_account_name placeholder
# with the printed name, then:
cd envs/dev && terraform init -backend-config=backend.hcl
```

With option B you need the **Storage Blob Data Contributor** role on the
storage account (option A grants it to you). Without it, `terraform init`
returns `403 AuthorizationPermissionMismatch`; ask the subscription owner to
grant the role.

If you already typed values at the prompts, add `-reconfigure` to the
`terraform init` command: `terraform init -reconfigure -backend-config=backend.hcl`.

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
| Every PR (CI) | `terraform fmt`, `validate`, TFLint and Checkov, then `terraform plan` (gitleaks runs in pre-commit only) |

```bash
pre-commit install
pre-commit run --all-files
checkov -d . --framework terraform --quiet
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

How the pipeline is kept safe (the reasons are in
[docs/decisions.md](docs/decisions.md)):

- **No client secret.** The pipeline signs in to Azure with OIDC workload
  identity federation, trusted only for pull requests in this repo and runs
  from `main`. The trust uses the repo's numeric ID, not only its name, so a
  repo recreated with the same name isn't trusted until you rerun
  `bootstrap/pipeline-identity.sh setup`
  ([decision 5](docs/decisions.md#5-oidc-instead-of-a-client-secret)).
- **The scanners never get Azure access.** The `checks` job runs without an
  Azure token; only the `plan` job can sign in
  ([decision 6](docs/decisions.md#6-checks-and-plan-in-separate-jobs)).
- **Actions are pinned to commit SHAs,** with the version in a comment, so a
  moved tag can't change the code that runs
  ([decision 7](docs/decisions.md#7-actions-pinned-to-commit-shas)).
- **Deploys only by hand from `main`,** with a typed confirmation
  ([decision 8](docs/decisions.md#8-deploys-by-hand-from-main-with-a-typed-confirmation)).
- **IDs and names are stored as GitHub secrets** (client, tenant and
  subscription IDs, the state storage account, your SSH key and IP range),
  even though none of them is a password, because GitHub masks secret values
  in the run logs.

## Cost and cleanup

The lab runs in your own Azure subscription, so you pay for what it creates.
The VM, its public IP and its disk are charged for as long as they exist; the
state storage costs very little. When you're done, remove everything in this
order:

```bash
# 1. The lab resources
cd envs/dev
terraform destroy

# 2. The bootstrap: the state storage, the pipeline identity and the GitHub secrets
cd ../..
./bootstrap/bootstrap.sh cleanup centralus
```

To use the lab again later, start from Quick start step 1.

## Roadmap

- [x] Modules and a `dev` environment
- [x] Portable inputs, naming and tags
- [x] pre-commit, TFLint, Checkov, gitleaks
- [x] Remote state with a bootstrap script
- [x] GitHub Actions with OIDC: checks and plan on PRs; plan, apply and destroy on demand
- [ ] Approval gate: a `dev` environment with a required reviewer for deploys
- [ ] Dependabot for action versions; branch ruleset requiring both CI checks
- [ ] `prod` environment without a public IP (Azure Bastion)
- [ ] Module versioning, `terraform test`, drift detection
