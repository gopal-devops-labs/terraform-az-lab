#!/bin/bash
# Create the Azure Storage account that holds the Terraform state.
# Safe to run more than once: each step checks whether its resource exists.
#
# Usage: ./bootstrap/create-state-storage.sh [location] [env]
#   location  Azure region: centralus, eastus or southcentralus (default: centralus)
#   env       environment: dev or prod (default: dev)
#
# Exit immediately on error, unset variable, or a failed command in a pipe
set -euo pipefail

usage() {
  echo "Usage: $0 [centralus|eastus|southcentralus] [dev|prod]" >&2
  exit 1
}

LOCATION=${1:-centralus}
ENV=${2:-dev}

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

TAGS=(project=terraform-az-lab managed_by=bootstrap-script "environment=$ENV")
CONTAINER=tfstate
ROLE="Storage Blob Data Contributor"

# Show the subscription before creating anything
az account show --query "{subscription:name, id:id}" -o table

# Same name on every run: a short hash of the subscription ID
SUB_HASH=$(az account show --query id -o tsv | shasum | cut -c1-6)
STATE_RG="rg-tfstate-${ENV}-${REGION}"
STATE_SA="sttflab${ENV}${SUB_HASH}" # globally unique: 3-24 lowercase letters and digits
(( ${#STATE_SA} <= 24 )) || { echo "Storage account name too long: $STATE_SA" >&2; exit 1; }

# Resource group (create is safe to repeat)
az group create -n "$STATE_RG" -l "$LOCATION" --tags "${TAGS[@]}" -o none
echo "Resource group $STATE_RG ready"

# Storage account: Entra ID only (no account keys), no public blobs, TLS 1.2
if az storage account show -n "$STATE_SA" -g "$STATE_RG" &>/dev/null; then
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

# Keep old versions of the state; allow recovery of deleted blobs and containers
# (update is safe to repeat: it sets the same values)
az storage account blob-service-properties update \
  --account-name "$STATE_SA" -g "$STATE_RG" \
  --enable-versioning true \
  --enable-delete-retention true --delete-retention-days 7 \
  --enable-container-delete-retention true --container-delete-retention-days 7 \
  -o none
echo "Versioning and soft delete enabled"

# Container (created through the management API, so no data role needed yet)
if [[ $(az storage container-rm exists --storage-account "$STATE_SA" -g "$STATE_RG" \
        -n "$CONTAINER" --query exists -o tsv) == "true" ]]; then
  echo "Container $CONTAINER exists"
else
  az storage container-rm create --storage-account "$STATE_SA" -g "$STATE_RG" \
    -n "$CONTAINER" -o none
  echo "Container $CONTAINER created"
fi

# Data-plane access for the signed-in user: read, write and lock the state blob
ME=$(az ad signed-in-user show --query id -o tsv)
SA_ID=$(az storage account show -n "$STATE_SA" -g "$STATE_RG" --query id -o tsv)
if [[ $(az role assignment list --assignee-object-id "$ME" --role "$ROLE" \
        --scope "$SA_ID" --include-inherited --query "length(@)" -o tsv) -gt 0 ]]; then
  echo "Role assignment exists"
else
  az role assignment create \
    --assignee-object-id "$ME" \
    --assignee-principal-type User \
    --role "$ROLE" \
    --scope "$SA_ID" -o none
  echo "Role assignment created (it can take 2-5 minutes to apply)"
fi

echo
echo "Save the lines below as envs/${ENV}/backend.hcl (git-ignored):"
echo
cat <<EOF
resource_group_name  = "$STATE_RG"
storage_account_name = "$STATE_SA"
container_name       = "$CONTAINER"
key                  = "${ENV}/terraform-az-lab.tfstate"
use_azuread_auth     = true
EOF
echo
echo "If terraform init returns 403 AuthorizationPermissionMismatch, wait a few minutes for the role to apply."
