#!/usr/bin/env bash
# Creates the entra-expiry-github-deploy app registration so GitHub Actions can
# deploy to AKS without a stored secret: a federated credential trusts runs on
# main, and the app gets namespace-scoped rights on the cluster.
# Needs Entra + Azure RBAC enabled on the cluster (az aks update --enable-aad --enable-azure-rbac).
# Idempotent. Prints the three values to store as GitHub secrets; no client secrets are created.
set -euo pipefail

RG="rijo-expiry-scanner-rg"
AKS="entra-expiry-aks"
NAMESPACE="expiry-scanner"
APP_NAME="entra-expiry-github-deploy"
FIC_NAME="github-main"
REPO="rijojohn85/entra-expiry"
# This repo uses GitHub's "immutable" OIDC subject, which adds the numeric owner
# and repo IDs. Azure compares the text exactly, so it must match what GitHub sends.
# To re-check: gh api repos/$REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
SUBJECT_PREFIX="repo:rijojohn85@9282678/entra-expiry@1469695056"
SUBJECT="$SUBJECT_PREFIX:ref:refs/heads/main"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="$REPO_ROOT/.state"
mkdir -p "$STATE_DIR"

# --- cluster must already use Azure RBAC for Kubernetes ---
RBAC=$(az aks show -g "$RG" -n "$AKS" --query "aadProfile.enableAzureRbac" -o tsv 2>/dev/null || true)
if [ "$RBAC" != "true" ]; then
  echo "cluster $AKS does not have Azure RBAC enabled — run: az aks update -g $RG -n $AKS --enable-aad --enable-azure-rbac" >&2
  exit 1
fi
AKS_ID=$(az aks show -g "$RG" -n "$AKS" --query id -o tsv)

# --- get or create app registration ---
APP_ID=$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv 2>/dev/null || true)
if [ -n "$APP_ID" ] && [ "$APP_ID" != "null" ]; then
  echo "app registration exists: $APP_ID"
else
  APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
  echo "app registration created: $APP_ID"
fi
echo "$APP_ID" > "$STATE_DIR/github-deploy-app-id"

# --- ensure its service principal exists ---
SP_ID=$(az ad sp list --filter "appId eq '$APP_ID'" --query "[0].id" -o tsv 2>/dev/null || true)
if [ -z "$SP_ID" ] || [ "$SP_ID" = "null" ]; then
  SP_ID=$(az ad sp create --id "$APP_ID" --query id -o tsv)
  echo "service principal created: $SP_ID"
fi

# --- federated credential: only workflow runs on main may sign in ---
FIC_EXISTS=$(az ad app federated-credential list --id "$APP_ID" \
  --query "[?name=='$FIC_NAME'] | length(@)" -o tsv 2>/dev/null || echo 0)
if [ "$FIC_EXISTS" != "0" ]; then
  echo "federated credential exists: $FIC_NAME"
else
  az ad app federated-credential create --id "$APP_ID" --parameters "$(cat <<EOF
{
  "name": "$FIC_NAME",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "$SUBJECT",
  "description": "GitHub Actions deploy from main",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF
)" -o none
  echo "federated credential created: $FIC_NAME ($SUBJECT)"
fi

# --- role assignments (skipped when already present) ---
assign_role() {
  local role="$1" scope="$2" existing
  existing=$(az role assignment list --assignee "$SP_ID" --role "$role" --scope "$scope" \
    --query "[?scope=='$scope'] | length(@)" -o tsv 2>/dev/null || echo 0)
  if [ "$existing" != "0" ]; then
    echo "role exists: $role @ $scope"
  else
    az role assignment create --role "$role" --assignee-object-id "$SP_ID" \
      --assignee-principal-type ServicePrincipal --scope "$scope" -o none
    echo "role assigned: $role @ $scope"
  fi
}

# fetch cluster credentials
assign_role "Azure Kubernetes Service Cluster User Role" "$AKS_ID"
# change workloads, but only inside the app namespace
assign_role "Azure Kubernetes Service RBAC Writer" "$AKS_ID/namespaces/$NAMESPACE"

echo
echo "Store these as GitHub Actions secrets (IDs, not passwords):"
echo "  gh secret set AZURE_CLIENT_ID       --body $APP_ID"
echo "  gh secret set AZURE_TENANT_ID       --body $(az account show --query tenantId -o tsv)"
echo "  gh secret set AZURE_SUBSCRIPTION_ID --body $(az account show --query id -o tsv)"
