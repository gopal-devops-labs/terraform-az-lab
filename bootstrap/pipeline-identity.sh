#!/usr/bin/env bash

set -euo pipefail
# One-time setup: gives GitHub Actions access to Azure for Terraform runs.
# Creates an app registration, service principal and GitHub OIDC federated credentials, then assigns roles.
# Prerequisites:
#   1. logged in with `az login` with enough permissions (Owner: the script creates role assignments);
#   2. logged in with `gh auth login` with admin rights on the repository (to set secrets).
#      The repository is the one this clone belongs to (your fork, for example). If the clone
#      has several remotes, choose it with GH_REPO=owner/name;
#   3. Have the backend resource group and storage account already created, and envs/dev/backend.hcl saved.
#       Run the below script to create the backend storage if it doesn't exist (it writes backend.hcl)
#           ./bootstrap/state-storage.sh setup centralus dev
#      Or run both scripts in the right order with: ./bootstrap/bootstrap.sh setup
# Usage: ./bootstrap/pipeline-identity.sh setup          # create the identity, roles and GitHub secrets
#        ./bootstrap/pipeline-identity.sh cleanup        # remove everything the setup created
#        ./bootstrap/pipeline-identity.sh check-setup    # run setup's checks only; changes nothing
#        ./bootstrap/pipeline-identity.sh check-cleanup  # run cleanup's checks only; changes nothing
# Set BOOTSTRAP_ASSUME_YES=1 to answer yes to the confirmation (bootstrap.sh does this after asking you once).

REPO="" # the GitHub repository of this clone; set by resolve_repo
APP_NAME=gh-terraform-az-lab
SSH_PUBLIC_KEY=${SSH_PUBLIC_KEY:-$HOME/.ssh/id_ed25519.pub}

# The state storage values come from the git-ignored backend.hcl, so the real
# storage account name never appears in the repository
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
BACKEND_FILE="$SCRIPT_DIR/../envs/dev/backend.hcl"

GH_SECRETS=(AZURE_CLIENT_ID AZURE_TENANT_ID AZURE_SUBSCRIPTION_ID TFSTATE_STORAGE_ACCOUNT
  TF_VAR_admin_ssh_public_key TF_VAR_allowed_ssh_cidr)
GH_VARIABLES=(TFSTATE_RESOURCE_GROUP)

# Entry point. Called on the last line, once every function below is defined.
main() {
  case "${1:-}" in
    setup)         setup ;;
    cleanup)       cleanup ;;
    check-setup)   check_setup; echo "check-setup passed: nothing was changed" ;;
    check-cleanup) check_cleanup; echo "check-cleanup passed: nothing was changed" ;;
    *)             usage ;;
  esac
}

usage() {
  echo "Usage: $0 {setup|cleanup|check-setup|check-cleanup}" >&2
  exit 1
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

# Asks a yes/no question; anything but y or Y stops the script
confirm() {
  if [[ "${BOOTSTRAP_ASSUME_YES:-}" == 1 ]]; then
    echo "$1 [y/N] y (BOOTSTRAP_ASSUME_YES=1)"
    return
  fi
  local answer=""
  read -r -p "$1 [y/N] " answer || true
  [[ "$answer" =~ ^[Yy]$ ]] || { echo "Aborted"; exit 1; }
}

# Reads one value from backend.hcl, e.g. hcl_value storage_account_name
# (quotes, spaces and a missing newline at the end don't matter)
hcl_value() {
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"?([^\"]*)\"?[[:space:]]*$/\1/p" "$BACKEND_FILE" | head -1
}

# Reads the state storage names from backend.hcl into STATE_SA and RG_NAME
load_backend() {
  STATE_SA=$(hcl_value storage_account_name)
  RG_NAME=$(hcl_value resource_group_name)
  [[ -n "$STATE_SA" && -n "$RG_NAME" ]] || die "storage_account_name or resource_group_name missing in $BACKEND_FILE"
}

# Prints the appId of the app registration with exactly this display name, or nothing.
# `az ad app list --display-name` matches names that START with the text, so filter on equality instead.
# Display names aren't unique in Entra ID, so stop if there is more than one.
find_app_id() {
  local app_ids count
  app_ids=$(az ad app list --filter "displayName eq '$APP_NAME'" --query "[].appId" -o tsv)
  count=$(wc -w <<< "$app_ids" | tr -d ' ')
  (( count <= 1 )) || die "$count app registrations are named '$APP_NAME'. Delete the extras in Entra ID first."
  echo "$app_ids"
}

# Both CLIs installed and logged in
check_logins() {
  command -v az >/dev/null || die "Azure CLI (az) is not installed"
  command -v gh >/dev/null || die "GitHub CLI (gh) is not installed"
  az account show -o none 2>/dev/null || die "Not logged in to Azure. Run: az login"
  gh auth status >/dev/null 2>&1 || die "Not logged in to GitHub. Run: gh auth login"
  resolve_repo
}

# Finds the GitHub repository this clone belongs to, from its git remote, so the script
# works in a fork too. GH_REPO=owner/name overrides it (gh repo view itself ignores GH_REPO).
# Admin rights are checked here, so a wrong repository stops the script before any change.
resolve_repo() {
  REPO=$(cd "$SCRIPT_DIR" && gh repo view ${GH_REPO:+"$GH_REPO"} --json nameWithOwner --jq .nameWithOwner 2>/dev/null) \
    || die "${GH_REPO:+GitHub repository '$GH_REPO' (from GH_REPO) not found. }Could not tell which GitHub repository to use. Set GH_REPO=owner/name and rerun."
  [[ "$REPO" == */* ]] || die "Unexpected GitHub repository name: '$REPO'"
  [[ $(gh api "repos/$REPO" --jq '.permissions.admin' 2>/dev/null) == "true" ]] \
    || die "You need admin rights on $REPO to set its secrets. Use your own fork, or set GH_REPO=owner/name."
}

# Checks everything setup needs that doesn't depend on the state storage, so
# bootstrap.sh can run it BEFORE the storage (and backend.hcl) exists
preflight_tools() {
  check_logins
  [[ -f "$SSH_PUBLIC_KEY" ]] || die "SSH public key not found: $SSH_PUBLIC_KEY (set SSH_PUBLIC_KEY to use another one)"
  find_app_id >/dev/null   # stops now if the app name is ambiguous

  # Your public IP for the SSH rule. A failed assignment stops the script (set -e),
  # unlike a $(...) used directly as an argument, which would silently give "/32"
  # NOTE: In enterprise environments, the ipify will not be allowed and you may need to adapt to enterprise security requirements for allowed SSH CIDR blocks.
  MY_IP=$(curl -fsS --max-time 10 https://api.ipify.org) || die "Could not get your public IP from api.ipify.org"
  [[ "$MY_IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die "Unexpected public IP value: '$MY_IP'"
}

# setup's checks that work before the state storage exists (bootstrap.sh runs this first).
# If backend.hcl is already there, it must be readable too.
check_setup() {
  preflight_tools
  if [[ -f "$BACKEND_FILE" ]]; then
    load_backend
  fi
}

# Checks everything setup needs BEFORE creating anything, so a missing tool,
# file or value can't leave a half-finished setup behind
preflight() {
  preflight_tools
  [[ -f "$BACKEND_FILE" ]] || die "Not found: $BACKEND_FILE. Run: ./bootstrap/state-storage.sh setup"

  load_backend
  az storage account show -n "$STATE_SA" -g "$RG_NAME" -o none 2>/dev/null \
    || die "Storage account '$STATE_SA' (from backend.hcl) not found in '$RG_NAME'. Run: ./bootstrap/state-storage.sh setup"

  # Show where everything will be created, and ask before going on
  echo "Subscription: $(az account show --query name -o tsv)"
  echo "GitHub repository: $REPO"
  echo "State storage:     $STATE_SA (resource group $RG_NAME)"
  echo "SSH source:        $MY_IP/32"
  confirm "Create or update the pipeline identity, its roles and the GitHub secrets?"
}

# Creates the app registration, service principal, federated credentials, role assignments
# and GitHub secrets/variables. Safe to re-run: existing objects are reused.
setup() {
  preflight
  SUB_ID=$(az account show --query id -o tsv)
  TENANT_ID=$(az account show --query tenantId -o tsv)

  # 1. An app registration (the identity's definition) and its service principal (the identity itself)
  # Reuse the app registration if one with exactly this display name already exists
  APP_ID=$(find_app_id)
  if [[ -n "$APP_ID" ]]; then
    echo "App registration '$APP_NAME' already exists (appId: $APP_ID), reusing it"
  else
    APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
    echo "Created app registration '$APP_NAME' (appId: $APP_ID)"
  fi
  # Create a service principal for the app registration, unless it already has one
  SP_OBJECT_ID=$(az ad sp list --filter "appId eq '$APP_ID'" --query "[0].id" -o tsv)
  if [[ -z "$SP_OBJECT_ID" ]]; then
    SP_OBJECT_ID=$(az ad sp create --id "$APP_ID" --query id -o tsv)
    echo "Created service principal $SP_OBJECT_ID"
  else
    echo "Service principal already exists ($SP_OBJECT_ID), reusing it"
  fi

  # 2. Trust GitHub's OIDC tokens, but only for these two cases.
  # Newer repos use immutable subjects (repo:OWNER@OWNER_ID/REPO@REPO_ID:...), so ask
  # GitHub for this repo's prefix; fall back to the old name-only form.
  SUB_PREFIX=$(gh api "repos/$REPO/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty' 2>/dev/null || true)
  SUB_PREFIX=${SUB_PREFIX:-repo:$REPO}
  # 2.1. Federated credential for pull requests
  create_federated_credential "$APP_ID" pull-requests "$SUB_PREFIX:pull_request"
  # 2.2. Federated credential for main branch
  create_federated_credential "$APP_ID" main-branch "$SUB_PREFIX:ref:refs/heads/main"

  # 3. Roles (az role assignment create is idempotent: an existing assignment is returned, not an error)
  # 3.1. Assign Contributor role at the subscription level
  az role assignment create --assignee-object-id "$SP_OBJECT_ID" --assignee-principal-type ServicePrincipal \
    --role Contributor --scope "/subscriptions/$SUB_ID" -o none
  # 3.2. Assign Storage Blob Data Contributor role at the storage account level
  # Look up the ID separately: an empty --scope would silently grant the role on the whole subscription
  STATE_SA_ID=$(az storage account show -n "$STATE_SA" -g "$RG_NAME" --query id -o tsv)
  [[ -n "$STATE_SA_ID" ]] || die "Storage account '$STATE_SA' not found in '$RG_NAME'"
  az role assignment create --assignee-object-id "$SP_OBJECT_ID" --assignee-principal-type ServicePrincipal \
    --role "Storage Blob Data Contributor" --scope "$STATE_SA_ID" -o none

  # 4. Check
  # Verify that the federated credentials and role assignments are correctly set up
  az ad app federated-credential list --id "$APP_ID" --query "[].{name:name, subject:subject}" -o table
  # Verify that the service principal has the correct role assignments
  az role assignment list --assignee-object-id "$SP_OBJECT_ID" --all --query "[].{role:roleDefinitionName, scope:scope}" -o table
  echo "APP_ID=$APP_ID"

  # 5. Set GitHub secrets and variables for the repository
  gh secret set AZURE_CLIENT_ID          --repo "$REPO" --body "$APP_ID"
  gh secret set AZURE_TENANT_ID          --repo "$REPO" --body "$TENANT_ID"
  gh secret set AZURE_SUBSCRIPTION_ID    --repo "$REPO" --body "$SUB_ID"
  # 5.1. Set Terraform-related secrets and variables
  gh secret set TFSTATE_STORAGE_ACCOUNT  --repo "$REPO" --body "$STATE_SA"
  gh secret set TF_VAR_admin_ssh_public_key --repo "$REPO" < "$SSH_PUBLIC_KEY"
  gh secret set TF_VAR_allowed_ssh_cidr  --repo "$REPO" --body "$MY_IP/32"
  gh variable set TFSTATE_RESOURCE_GROUP --repo "$REPO" --body "$RG_NAME"
  gh secret list --repo "$REPO" && gh variable list --repo "$REPO"
  echo "New role assignments can take a few minutes to apply. If the first pipeline run gets a 403, rerun it."
}

# Removes what this script creates: GitHub secrets/variables, role assignments,
# service principal and app registration (its federated credentials go with it).
# Leaves the backend resource group and storage account alone: this script doesn't create them.
# NOTE: `az ad app delete` moves the app to "Deleted applications" in Entra ID for 30 days; it isn't
# removed for good. Running setup again creates a NEW app with a new appId, and setup then updates
# the AZURE_CLIENT_ID secret, so the pipeline keeps working.
# Everything cleanup must know BEFORE it deletes anything; sets APP_ID_TO_DELETE
check_cleanup() {
  check_logins
  echo "Subscription: $(az account show --query name -o tsv)"
  # Find the app first: if the name is ambiguous, stop before deleting anything
  APP_ID_TO_DELETE=$(find_app_id)
  if [[ -n "$APP_ID_TO_DELETE" ]]; then
    echo "Will delete: GitHub secrets and variables in $REPO; app '$APP_NAME' (appId: $APP_ID_TO_DELETE), its service principal and role assignments"
  else
    echo "App registration '$APP_NAME' not found: nothing to delete in Azure"
    echo "Will delete: GitHub secrets and variables in $REPO (any that are left)"
  fi
}

cleanup() {
  check_cleanup
  local app_id=$APP_ID_TO_DELETE sp_object_id assignment_ids
  confirm "Delete app '$APP_NAME'${app_id:+ (appId: $app_id)}, its role assignments and the GitHub secrets in '$REPO'?"

  # 1. GitHub secrets and variables
  for name in "${GH_SECRETS[@]}"; do
    gh secret delete "$name" --repo "$REPO" 2>/dev/null && echo "Deleted secret $name" \
      || echo "Secret $name not found, skipping"
  done
  for name in "${GH_VARIABLES[@]}"; do
    gh variable delete "$name" --repo "$REPO" 2>/dev/null && echo "Deleted variable $name" \
      || echo "Variable $name not found, skipping"
  done

  if [[ -z "$app_id" ]]; then
    echo "App registration '$APP_NAME' not found, nothing more to delete"
    return
  fi
  sp_object_id=$(az ad sp list --filter "appId eq '$app_id'" --query "[0].id" -o tsv)

  if [[ -n "$sp_object_id" ]]; then
    # 2. Role assignments: delete them before the service principal, or they are left behind as "Unknown"
    # NOTE: this deletes EVERY role assignment the service principal has, not only the two this script
    # creates, so it also removes any role added to it by hand. They would be useless once service principal is deleted.
    assignment_ids=$(az role assignment list --assignee-object-id "$sp_object_id" --all --query "[].id" -o tsv)
    if [[ -n "$assignment_ids" ]]; then
      # shellcheck disable=SC2086 # one ID per word
      az role assignment delete --ids $assignment_ids -o none
      echo "Deleted role assignments of service principal $sp_object_id"
    fi
    # 3. Service principal
    az ad sp delete --id "$sp_object_id"
    echo "Deleted service principal $sp_object_id"
  fi

  # 4. App registration (deletes its federated credentials too)
  az ad app delete --id "$app_id"
  echo "Deleted app registration '$APP_NAME' (appId: $app_id)"
}

# Creates a federated credential, or fixes its subject if one with the same name
# exists with a different subject (for example after a repository rename)
create_federated_credential() {
  local app_id=$1 name=$2 subject=$3 current params
  params='{
    "name": "'"$name"'",
    "issuer": "https://token.actions.githubusercontent.com",
    "subject": "'"$subject"'",
    "audiences": ["api://AzureADTokenExchange"] }'
  current=$(az ad app federated-credential list --id "$app_id" --query "[?name=='$name'].subject" -o tsv)
  if [[ -z "$current" ]]; then
    az ad app federated-credential create --id "$app_id" -o none --parameters "$params"
    echo "Created federated credential '$name' ($subject)"
  elif [[ "$current" == "$subject" ]]; then
    echo "Federated credential '$name' already exists ($subject), skipping"
  else
    echo "Federated credential '$name' has subject '$current'; updating it to '$subject'"
    az ad app federated-credential update --id "$app_id" --federated-credential-id "$name" \
      -o none --parameters "$params"
  fi
}

main "$@"
