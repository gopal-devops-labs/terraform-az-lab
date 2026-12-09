# Design decisions

Why this repo is built the way it is. Each decision is short: what was chosen,
why, and what it costs. The last section says what a production setup would
do differently. Written in December 2026.

## 1. Remote state in Azure Storage, Entra ID sign-in only

The state lives in a blob in a dedicated storage account
(`rg-tfstate-dev-cus`), locked with blob leases, so the laptop and the
pipeline share one state and can't run at the same time. Shared keys are
disabled: every access, by a person or the pipeline, uses an Entra ID identity
with the Storage Blob Data Contributor role, so there's no account key to leak
or rotate. Blob versioning and 7-day soft delete make a damaged or deleted
state file recoverable. The cost: each new user needs a role assignment, and a
new one takes a few minutes to apply.

## 2. Bootstrap scripts outside Terraform

The state storage and the pipeline identity are created by scripts in
`bootstrap/`, not by this Terraform code. Terraform needs its state storage
before it can run, so the storage can't live in the state it holds. The
scripts check everything first, ask once, and are safe to rerun. Cleanup
refuses while the state still tracks resources, so the state can't be deleted
by mistake. The cost: two scripts to maintain alongside the Terraform code.

## 3. Module boundaries

`modules/network` holds what other VMs could share: the virtual network, the
subnet and its NSG. `modules/linux_vm` holds what belongs to one VM: its
public IP, NIC and the VM itself, which are created and deleted together. The
provider and backend are configured only in `envs/dev`; modules declare the
providers they need and receive every value as an input, so they work the same
in any environment.

## 4. No personal values in the repo; SSH locked down

The SSH public key and the allowed SSH source range are inputs, set in a
git-ignored `personal.auto.tfvars` locally and as GitHub secrets in the
pipeline. Validation rejects `0.0.0.0/0`, `*` and `Internet`, so the VM can't
be opened to the whole internet by mistake. The VM accepts SSH keys only and
blocks VM extensions. The real state storage account name stays out of the
repo too (`backend.hcl` is git-ignored).

## 5. OIDC instead of a client secret

The pipeline signs in with workload identity federation: GitHub issues a
signed token for each run, and Entra ID exchanges it for a short-lived Azure
token. Nothing to store, leak or rotate. The federated credentials trust only
two cases: pull requests in this repo, and runs from `main`. The repo uses
GitHub's immutable subject format (`repo:OWNER@OWNER_ID/REPO@REPO_ID:…`), which
includes the owner's and repo's numeric IDs, not only their names. The reason
is name reuse: deleting a repo or organization on GitHub doesn't remove the
federated credentials in Azure, so a name-based trust stays behind. Anyone who
later creates an organization or repo with the same name would get a matching
token and sign in as this pipeline, with Contributor on the subscription.
Numeric IDs are never reused, so a recreated repo isn't trusted until someone
with access deliberately updates the credentials by rerunning the setup script.
The script reads the subject format from GitHub instead of hard-coding it.

## 6. Checks and plan in separate jobs

On a PR, the `checks` job (fmt, validate, TFLint, Checkov) runs on a runner
with no Azure access. Only the `plan` job gets `id-token: write` and the
secrets. Checkov and TFLint pull in third-party code; if any of it were
compromised, it still couldn't get an Azure token. Secrets can be limited to
one step, but `id-token: write` applies to a whole job, so a separate job is
the only way. Two more benefits: PRs from forks still get the checks (only
the plan is skipped, because forks get no secrets or OIDC token), and the PR
shows two status checks, so a code problem and an Azure problem are easy to
tell apart and each job can be rerun on its own. The cost: about a minute of
extra runner time per PR, for starting the second runner and repeating
checkout and the Terraform setup.

## 7. Actions pinned to commit SHAs

Every action is referenced by its full commit SHA, with the version in a
comment, not by a tag such as `@v7`. A tag can be moved to different code by
whoever controls the action's repository, so a pipeline pinned to a tag can
start running new, unreviewed code without any change in this repo. That is a
supply-chain security risk, and it matters most in the `plan` job, which can
get an Azure token. A commit SHA always refers to the same code.

- To find the SHA for a version:
  `gh api repos/actions/checkout/commits/v7.0.1 --jq .sha`
- Updates (planned): Dependabot with `package-ecosystem: github-actions` opens
  PRs that change both the SHA and the version comment.
- Pinning covers only the action's own code. The tools the workflow downloads
  are pinned separately: `tflint_version`, the ruleset version in
  `.tflint.hcl`, and `checkov==<version>` (its pip dependencies are not pinned
  yet).

## 8. Deploys by hand, from `main`, with a typed confirmation

The `terraform-deploy` pipeline runs only when started by hand from `main`.
`apply` and `destroy` need the action name typed again in a `confirm` box. The
pipeline applies the saved plan file, so it changes exactly what the log
showed, and Terraform refuses a plan that went stale. Runs get queued up
instead of cancelling each other, because cancelling an apply halfway can
leave resources half created and the state locked. Inputs reach the scripts
through environment variables, never pasted into the script text, so the text
box can't inject shell commands.

## 9. Contributor on the whole subscription (lab only)

The pipeline identity has Contributor at subscription scope because the code
creates its own resource group. Contributor can create and delete resources
but can't grant roles, so the pipeline can't give itself more rights. It's
broader than an enterprise would allow; see below.

## 10. `Standard_B1s` with a documented exception

B-series v1, including `Standard_B1s`, retires on Nov 15, 2028, and the azurerm
TFLint ruleset flags it. The replacement, `Standard_B2ats_v2`, failed to deploy
because this subscription has no vCPU quota for that family. So the lab uses
`Standard_B1s`, with the TFLint check skipped on that one line and the reason
written next to it. Every skipped check in this repo (TFLint and Checkov)
carries a written reason.

## What production would do differently

This is a single-person lab, so some choices trade safety for simplicity.
A production setup would change these:

- **No public IP on the VM.** The VM would sit in a private subnet with no
  address reachable from the internet. Administrators would connect through
  Azure Bastion, a managed jump service that opens SSH sessions from the Azure
  portal or the Azure CLI and logs them, or through a VPN or ExpressRoute link
  from the company network. The NSG would allow SSH only from the Bastion
  subnet or a management subnet, and outbound traffic would leave through a
  NAT gateway or a firewall. (AWS equivalent: Systems Manager Session
  Manager, which needs no open inbound port at all.)
- **Sign-in with company identities, not personal SSH keys.** Today the VM
  trusts one person's SSH public key. In production, people sign in with
  their Microsoft Entra ID account (`az ssh vm`), with MFA and conditional
  access. Who may sign in is controlled by Azure roles (*Virtual Machine User
  Login* or *Virtual Machine Administrator Login*), often granted only for a
  few hours through Privileged Identity Management (PIM). Removing the role
  removes the access, with no keys to rotate on each VM. Azure still requires
  an SSH key for the local admin account, so that key becomes a break-glass
  key kept in Key Vault and used only in emergencies. Caveat: this lab still
  signs in with a personal key. Entra ID sign-in needs the
  `AADSSHLoginForLinux` VM extension and a managed identity on the VM, and
  decision 4 currently blocks VM extensions. (AWS equivalent: Session Manager
  or EC2 Instance Connect, controlled by IAM.)
- **Separate identities for plan and apply.** Here one identity does both. In
  production, the identity used by pull-request plans can only read the
  resources (Reader) and use the state; it can't change anything, so a
  malicious or broken PR can't touch the infrastructure. A second identity,
  used only by the approved deploy from `main`, can make changes, and only in
  the resource groups a platform team created for this application, not on
  the whole subscription.
- **An approval gate for each environment.** Changes move through dev, test
  and prod in that order, using the same code. Each environment is a GitHub
  environment with its own reviewers, Azure identity, state file and
  variables, so a deploy to prod waits for the right people to approve it.
  Prod also runs in its own Azure subscription, so a mistake in dev can't
  affect it, and access, budgets and policies can be set separately.
- **State storage that isn't reachable from the internet.** The state file
  can contain secrets in plain text. In production, the storage account would
  have public network access disabled and be reachable only through a private
  endpoint inside the company network. The pipelines would then run on
  runners inside that network (self-hosted runners, or GitHub-hosted runners
  with Azure private networking). A delete lock and access logging would
  protect the account itself.
- **Versioned, tested modules and drift detection.** The modules would live
  in their own repository and be released with version tags (`v1.2.0`). Each
  environment pins the version it uses, so a module change reaches prod only
  when someone upgrades prod on purpose. Each module would have automated
  `terraform test` checks in CI. A scheduled pipeline would run
  `terraform plan` every day and raise an alert when the real infrastructure
  no longer matches the code, for example after a manual change in the
  portal.
