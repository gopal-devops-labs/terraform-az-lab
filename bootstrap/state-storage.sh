#!/bin/bash
# Creates (setup) or deletes (cleanup) the Azure Storage account that holds the Terraform state.
# Safe to run more than once: each step checks whether its resource exists.
#
# Usage: ./bootstrap/state-storage.sh {setup|cleanup|check-setup|check-cleanup} [location] [env]
#   setup          create the resource group, storage account, container and your data role,
#                  and write envs/<env>/backend.hcl (git-ignored)
#   cleanup        delete all of that again; refuses while the state still tracks resources
#   check-setup    run setup's checks only; changes nothing
#   check-cleanup  run cleanup's checks only; changes nothing
#   location       Azure region: centralus, eastus or southcentralus (default: centralus)
#   env            environment: dev or prod (default: dev)
#
# Set BOOTSTRAP_ASSUME_YES=1 to answer yes to the confirmation (bootstrap.sh does this
# after asking you once).
#
# Exit immediately on error, unset variable, or a failed command in a pipe
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONTAINER=tfstate
ROLE="Storage Blob Data Contributor"

usage() {
  echo "Usage: $0 {setup|cleanup|check-setup|check-cleanup} [centralus|eastus|southcentralus] [dev|prod]" >&2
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

main() {
  local cmd=${1:-}
  LOCATION=${2:-centralus}
  ENV=${3:-dev}
  case "$cmd" in
    setup|cleanup|check-setup|check-cleanup) ;;
    *) usage ;;
  esac
  init
  case "$cmd" in
    check-setup)   check_setup; echo "check-setup passed: nothing was changed" ;;
    check-cleanup) check_cleanup; echo "check-cleanup passed: nothing was changed" ;;
    setup)         setup ;;
    cleanup)       cleanup ;;
  esac
}

# Validates the inputs, checks the Azure login and works out the names.
# Changes nothing.
init() {
  # Only known values: each maps to a name used in the resource names
  case "$ENV" in
    dev|prod) ;;
    *) echo "Unknown environment: $ENV (allowed: dev, prod)" >&2; usage ;;
  esac
  case "$LOCATION" in
    centralus) REGION=cus ;;
    eastus) REGION=eus ;;
    southcentralus) REGION=scus ;;
    *) echo "Unknown region: $LOCATION (allowed: centralus, eastus, southcentralus)" >&2; usage ;;
  esac

  command -v az >/dev/null || die "Azure CLI (az) is not installed"
  az account show -o none 2>/dev/null || die "Not logged in to Azure. Run: az login"

  # Same name on every run: a short hash of the subscription ID
  SUB_HASH=$(az account show --query id -o tsv | shasum | cut -c1-6)
  STATE_RG="rg-tfstate-${ENV}-${REGION}"
  STATE_SA="sttflab${ENV}${SUB_HASH}" # globally unique: 3-24 lowercase letters and digits
  (( ${#STATE_SA} <= 24 )) || die "Storage account name too long: $STATE_SA"

  TAGS=(project=terraform-az-lab managed_by=bootstrap-script "environment=$ENV")
  BACKEND_DIR="$SCRIPT_DIR/../envs/$ENV"
  BACKEND_FILE="$BACKEND_DIR/backend.hcl"
}

# The backend.hcl that matches these names
backend_content() {
  cat <<EOF
resource_group_name  = "$STATE_RG"
storage_account_name = "$STATE_SA"
container_name       = "$CONTAINER"
key                  = "${ENV}/terraform-az-lab.tfstate"
use_azuread_auth     = true
EOF
}

# Reads one value from the existing backend.hcl, e.g. file_value storage_account_name
# (quotes, spaces and a missing newline at the end don't matter)
file_value() {
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"?([^\"]*)\"?[[:space:]]*$/\1/p" "$BACKEND_FILE" | head -1
}

# True if the existing backend.hcl has the same five values setup would write
backend_matches() {
  [[ "$(file_value resource_group_name)" == "$STATE_RG" &&
     "$(file_value storage_account_name)" == "$STATE_SA" &&
     "$(file_value container_name)" == "$CONTAINER" &&
     "$(file_value key)" == "${ENV}/terraform-az-lab.tfstate" &&
     "$(file_value use_azuread_auth)" == "true" ]]
}

storage_account_exists() {
  az storage account show -n "$STATE_SA" -g "$STATE_RG" &>/dev/null
}

# ---------- setup ----------

# Stops if envs/<env>/backend.hcl already points to a DIFFERENT state storage,
# so setup never silently re-points Terraform at another state
check_setup() {
  if [[ -f "$BACKEND_FILE" ]] && ! backend_matches; then
    echo "envs/$ENV/backend.hcl has different values from what setup would write." >&2
    echo "Setup would write:" >&2
    backend_content | sed 's/^/    /' >&2
    echo "The file has:" >&2
    sed 's/^/    /' "$BACKEND_FILE" >&2
    echo >&2
    die "Move or delete envs/$ENV/backend.hcl first (if it points to an old state storage, clean that up)."
  fi
  echo "Subscription: $(az account show --query name -o tsv)"
  echo "State storage: $STATE_SA in $STATE_RG ($LOCATION), container $CONTAINER"
}

setup() {
  check_setup
  confirm "Create or update the state storage for '$ENV'?"

  # 1. Resource group (create is safe to repeat)
  az group create -n "$STATE_RG" -l "$LOCATION" --tags "${TAGS[@]}" -o none
  echo "Resource group $STATE_RG ready"

  # 2. Storage account: Entra ID only (no account keys), no public blobs, TLS 1.2
  if storage_account_exists; then
    echo "Storage account $STATE_SA exists"
  else
    az storage account create -n "$STATE_SA" -g "$STATE_RG" -l "$LOCATION" \
      --sku Standard_LRS --kind StorageV2 \
      --min-tls-version TLS1_2 \
      --allow-blob-public-access false \
      --allow-shared-key-access false \
      --tags "${TAGS[@]}" -o none
    echo "Storage account $STATE_SA created"
  fi

  # 3. Keep old versions of the state; allow recovery of deleted blobs and containers
  # (update is safe to repeat: it sets the same values)
  az storage account blob-service-properties update \
    --account-name "$STATE_SA" -g "$STATE_RG" \
    --enable-versioning true \
    --enable-delete-retention true --delete-retention-days 7 \
    --enable-container-delete-retention true --container-delete-retention-days 7 \
    -o none
  echo "Versioning and soft delete enabled"

  # 4. Container (created through the management API, so no data role needed yet)
  if [[ $(az storage container-rm exists --storage-account "$STATE_SA" -g "$STATE_RG" \
          -n "$CONTAINER" --query exists -o tsv) == "true" ]]; then
    echo "Container $CONTAINER exists"
  else
    az storage container-rm create --storage-account "$STATE_SA" -g "$STATE_RG" \
      -n "$CONTAINER" -o none
    echo "Container $CONTAINER created"
  fi

  # 5. Data-plane access for the signed-in user: read, write and lock the state blob
  local me sa_id
  me=$(az ad signed-in-user show --query id -o tsv)
  sa_id=$(az storage account show -n "$STATE_SA" -g "$STATE_RG" --query id -o tsv)
  [[ -n "$sa_id" ]] || die "Could not read the ID of $STATE_SA"
  if [[ $(az role assignment list --assignee-object-id "$me" --role "$ROLE" \
          --scope "$sa_id" --include-inherited --query "length(@)" -o tsv) -gt 0 ]]; then
    echo "Role assignment exists"
  else
    az role assignment create \
      --assignee-object-id "$me" \
      --assignee-principal-type User \
      --role "$ROLE" \
      --scope "$sa_id" -o none
    echo "Role assignment created (it can take 2-5 minutes to apply)"
  fi

  # 6. backend.hcl for Terraform (and for pipeline-identity.sh, which reads it)
  write_backend_file

  echo
  echo "If terraform init returns 403 AuthorizationPermissionMismatch, wait a few minutes for the role to apply."
}

write_backend_file() {
  if [[ ! -d "$BACKEND_DIR" ]]; then
    echo "There's no envs/$ENV folder yet. Save these lines as envs/$ENV/backend.hcl when you create it:"
    echo
    backend_content
    return
  fi
  if [[ -f "$BACKEND_FILE" ]]; then
    echo "envs/$ENV/backend.hcl is up to date"   # check_setup has made sure it matches
  else
    backend_content > "$BACKEND_FILE"
    echo "Wrote envs/$ENV/backend.hcl (git-ignored):"
    sed 's/^/    /' "$BACKEND_FILE"
  fi
}

# ---------- cleanup ----------

# Everything cleanup must know BEFORE it deletes anything. Sets NOTHING_TO_DELETE=1
# when the resource group is already gone. Stops if deleting would lose track of
# real resources or hit something this script didn't create.
check_cleanup() {
  NOTHING_TO_DELETE=0
  echo "Subscription: $(az account show --query name -o tsv)"
  if ! az group show -n "$STATE_RG" -o none 2>/dev/null; then
    echo "Resource group $STATE_RG doesn't exist: no state storage to delete"
    NOTHING_TO_DELETE=1
    return
  fi

  # The resource group must hold nothing but the state storage account
  local others
  others=$(az resource list -g "$STATE_RG" --query "[?name!='$STATE_SA'].name" -o tsv)
  [[ -z "$others" ]] || die "Resource group $STATE_RG also contains: $(echo "$others" | tr '\n' ' ')- not deleting it."

  if storage_account_exists; then
    check_state_is_empty
  fi
  echo "Will delete: resource group $STATE_RG with storage account $STATE_SA (every state file and old version in it)"
}

# Refuses while any state file still tracks resources, or is locked by a running Terraform.
# Deleting a state that still tracks resources would leave those resources running in Azure
# with nothing that knows about them.
check_state_is_empty() {
  if [[ $(az storage container-rm exists --storage-account "$STATE_SA" -g "$STATE_RG" \
          -n "$CONTAINER" --query exists -o tsv) != "true" ]]; then
    return
  fi
  local blobs name lease count
  blobs=$(az storage blob list --account-name "$STATE_SA" -c "$CONTAINER" --auth-mode login \
            --query "[].[name, properties.lease.state]" -o tsv) \
    || die "Could not list the state files. You need '$ROLE' on $STATE_SA (a new role can take a few minutes)."

  TMP_DIR=$(mktemp -d)
  trap 'rm -rf "$TMP_DIR"' EXIT
  while IFS=$'\t' read -r name lease; do
    [[ -n "$name" ]] || continue
    [[ "$lease" != "leased" ]] \
      || die "State file '$name' is locked: a Terraform run is in progress. Wait for it to finish."
    az storage blob download --account-name "$STATE_SA" -c "$CONTAINER" -n "$name" \
      --auth-mode login -f "$TMP_DIR/state.json" -o none
    count=$(python3 -I -c 'import json, sys; print(len(json.load(open(sys.argv[1])).get("resources", [])))' \
              "$TMP_DIR/state.json") || die "State file '$name' isn't valid Terraform state JSON; check it by hand."
    (( count == 0 )) \
      || die "State file '$name' still tracks $count resource(s). Run 'terraform destroy' in envs/$ENV first."
    echo "State file '$name' is empty"
  done <<< "$blobs"
}

cleanup() {
  check_cleanup
  if [[ "$NOTHING_TO_DELETE" == 1 ]]; then
    remove_backend_file
    return
  fi
  confirm "Delete the state storage for '$ENV' for good?"

  # 1. The resource group, with the storage account in it (waits until Azure has finished).
  #    Your data role on the account is NOT removed first: if this step failed, a rerun
  #    would need that role to check the state files again. Role assignments scoped to
  #    the account go away with it; step 2 checks.
  echo "Deleting resource group $STATE_RG (this takes a minute or two)..."
  az group delete -n "$STATE_RG" --yes
  echo "Deleted resource group $STATE_RG"

  # 2. Make sure no role assignment still points at the deleted account
  local leftovers
  leftovers=$(az role assignment list --all \
                --query "[?ends_with(scope, '/storageAccounts/$STATE_SA')].id" -o tsv)
  if [[ -n "$leftovers" ]]; then
    # shellcheck disable=SC2086 # one ID per word
    az role assignment delete --ids $leftovers -o none \
      && echo "Deleted role assignments left on $STATE_SA" \
      || echo "WARNING: could not delete these role assignments; remove them in the portal: $leftovers"
  else
    echo "No role assignments left on $STATE_SA"
  fi

  # 3. The local backend.hcl that points to it
  remove_backend_file
  echo
  echo "Note: envs/$ENV/.terraform still remembers the old backend. After a new setup the names are"
  echo "the same, so 'terraform init -backend-config=backend.hcl' works; if it complains, add -reconfigure."
}

# Deletes envs/<env>/backend.hcl only if it points to THIS storage account
remove_backend_file() {
  [[ -f "$BACKEND_FILE" ]] || return 0
  if [[ "$(file_value storage_account_name)" == "$STATE_SA" ]]; then
    rm -f "$BACKEND_FILE"
    echo "Deleted envs/$ENV/backend.hcl"
  else
    echo "Kept envs/$ENV/backend.hcl: it points to another storage account ($(file_value storage_account_name))"
  fi
}

main "$@"
