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
        nic["nic-tflab-dev-cus"] --> vm["vm-tflab-dev-cus-01<br/>Ubuntu 24.04, Standard_B2ats_v2"]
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
| `bootstrap/` | One-time scripts, run before Terraform: the state storage, and the pipeline's Azure identity and GitHub secrets. `bootstrap.sh` runs both in the right order (setup or cleanup). |

## Repository layout

```
.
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
#    (needs envs/dev/backend.hcl, written by step 1; see "Fresh clone" below)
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

## Fresh clone: where `backend.hcl` comes from

The state lives in Azure Storage. `envs/dev/versions.tf` declares
`backend "azurerm" {}` with no values (partial configuration). The values come
from `envs/dev/backend.hcl`, which is **git-ignored**, so a fresh clone doesn't
have it. Without it:

| You run | What happens |
|---|---|
| `terraform plan` | `Error: Backend initialization required, please run "terraform init"` |
| `terraform init` | Asks for `container_name` and `key` only, then fails: ``One of `access_key`, `sas_token`, `use_azuread_auth` and `resource_group_name` must be specified`` |
| `terraform init -input=false` (CI) | Fails with the same error straight away |

Terraform never falls back to a local state file while the backend block
exists, so there's no risk of deploying from an empty state by mistake.
**Don't answer the prompts** (Ctrl-C). Get `backend.hcl` first, in one of
these ways:

1. **Run the bootstrap script.** It's safe on an existing setup: it reuses the
   storage and only writes the file.
   ```bash
   ./bootstrap/state-storage.sh setup centralus dev
   ```
2. **Copy the example** and fill in the storage account name:
   ```bash
   cp envs/dev/backend.hcl.example envs/dev/backend.hcl
   az storage account list -g rg-tfstate-dev-cus --query "[].name" -o tsv   # the name to fill in
   ```
3. **Pass the values as flags.** This is how the CI pipeline does it, since it
   never has the file:
   ```bash
   terraform init -backend-config="resource_group_name=rg-tfstate-dev-cus" \
     -backend-config="storage_account_name=<name>" -backend-config="container_name=tfstate" \
     -backend-config="key=dev/terraform-az-lab.tfstate" -backend-config="use_azuread_auth=true"
   ```

Then run `terraform init -backend-config=backend.hcl`. If you already answered
the prompts or pointed `init` at the wrong values, add `-reconfigure`.

Why the file is git-ignored: the storage account name isn't a secret (access
needs an Entra ID role), but a public repo shouldn't advertise it.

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
| `vm_size` | no | `Standard_B2ats_v2` | VM size |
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

**PR checks and the plan run as two separate jobs, so on two separate runners.**
Only the `plan` job can sign in to Azure: it alone gets `id-token: write` and
the Azure secrets. The `checks` job runs third-party tools (Checkov and its
pip dependencies, TFLint and its plugin) on a runner that has no Azure access.
If one of those tools were compromised, it couldn't request a token for the
pipeline identity, which has Contributor rights on the subscription.
Secrets can be limited to single steps, but `id-token: write` applies to a
whole job, so only a separate job keeps the token away from the scanners.
Other benefits:
- PRs from forks still get the checks; only the plan is skipped, because forks
  get no secrets or OIDC token.
- The PR shows two status checks, so a code problem and an Azure problem are
  easy to tell apart, and each job can be rerun on its own.

The cost is about 30–60 seconds and roughly one extra runner minute per PR,
for starting the second runner and repeating checkout and the Terraform setup.

**Every action is pinned to a full commit SHA, with the version in a comment**
(`actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`), not
to a tag such as `@v7`. A tag can be moved to different code by anyone who
controls the action's repository, including an attacker with a stolen
maintainer token; a commit SHA always means the same code. This happened in
March 2025, when the tags of `tj-actions/changed-files` were moved to code
that printed workflow secrets into the build logs (CVE-2025-30066). Here it
matters because the `plan` job can get an Azure token, so every action in it
runs with that access.
- To find the SHA for a version:
  `gh api repos/actions/checkout/commits/v7.0.1 --jq .sha`
- Updates (planned): Dependabot with `package-ecosystem: github-actions` opens
  PRs that change both the SHA and the version comment.
- Pinning covers only the action's own code. The tools the workflow downloads
  are pinned separately: `tflint_version`, the ruleset version in
  `.tflint.hcl`, and `checkov==<version>` (its pip dependencies are not pinned
  yet).

## Cost and cleanup

The VM, its public IP and its disk cost roughly $12–15 a month if left
running (Central US, pay-as-you-go; check the Azure pricing calculator for
current prices). The state storage costs cents. Run `terraform destroy` when
you're done. To remove the bootstrap as well (the state storage, the pipeline
identity and the GitHub secrets):

```bash
./bootstrap/bootstrap.sh cleanup centralus
```

It refuses while the state still tracks resources, so run `terraform destroy`
first.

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
