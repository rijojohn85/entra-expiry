# Azure setup

The Azure side is built by four shell scripts in `hack/`. Each one is **idempotent**: safe to run again, and it skips anything that already exists.

You only need this page if you are building the environment from scratch, or you need to understand how it was built. For day-to-day work on the Go code, skip it.

## Before you start

- `az` installed and `az login` done.
- Rights: **Global Administrator** in the tenant (to consent to a Graph permission) and **Owner** on the subscription (to create the cluster and give out roles).
- Check where you are signed in: `az account show`.

## Names used everywhere

| Thing | Value |
|---|---|
| Resource group | `rijo-expiry-scanner-rg` |
| AKS cluster | `entra-expiry-aks` (region `southindia`) |
| Kubernetes namespace | `expiry-scanner` |
| Scanner app registration | `entra-expiry-scanner` |
| Deploy app registration | `entra-expiry-github-deploy` |
| Image | `ghcr.io/rijojohn85/entra-expiry` |

If you rebuild in another tenant, change the values at the top of each script, and `k8s/overlay/aks/kustomization.yaml`, and `.github/workflows/ci.yml`.

## Run order

### 1. `hack/01-cluster.sh` — the cluster

Creates the resource group and a one-node AKS cluster with OIDC issuer and workload identity turned on. It saves the cluster's OIDC issuer URL to `.state/oidc-issuer-url` for step 2.

- Node size is `Standard_D2s_v6`. Smaller sizes were blocked by quota on this subscription (see the comment in the script).
- If the cluster exists but is stopped, the script starts it.
- Creating a cluster takes several minutes.

### 2. `hack/02-appreg.sh` — the scanner identity

Creates the `entra-expiry-scanner` app registration and its service principal. Then:

1. Grants the Graph permission `Application.Read.All` (application permission) and grants admin consent.
2. Creates a federated credential that says: *tokens from our AKS cluster's issuer, for the subject `system:serviceaccount:expiry-scanner:entra-expiry-scanner`, are this app.*
3. Waits 30 seconds, because new federated credentials take a moment to spread.

It prints the **app (client) ID**. That ID goes into `k8s/overlay/aks/kustomization.yaml` as the ServiceAccount annotation (see [Kubernetes](kubernetes.md)). No client secret is created.

The subject string must match the namespace and ServiceAccount names in `k8s/base` exactly.

### 3. `hack/03-fixtures.sh` — test data (optional)

Creates fake apps so a scan has something to show. See [Local development](local-development.md#make-test-data). Skip this on a tenant where you only want to scan real apps.

### 4. `hack/04-github-oidc.sh` — let GitHub deploy

Creates the `entra-expiry-github-deploy` app registration so GitHub Actions can deploy without a stored password. It:

1. Checks the cluster has **Entra authentication and Azure RBAC**. If not, it stops and prints the fix:
   ```bash
   az aks update -g rijo-expiry-scanner-rg -n entra-expiry-aks --enable-aad --enable-azure-rbac
   ```
   `01-cluster.sh` does not turn this on, so you usually need to run that line first.
2. Creates the app registration and its service principal.
3. Creates a federated credential named `github-main`. It trusts only workflows running on the `main` branch of this repository.
4. Gives the deploy identity two roles:
   - **Azure Kubernetes Service Cluster User Role** on the cluster, to fetch the cluster login details.
   - **Azure Kubernetes Service RBAC Writer** on the `expiry-scanner` namespace only, to change things in that namespace and nowhere else.
5. Prints three `gh secret set` commands. Run them to store the IDs in GitHub.

#### The GitHub subject must match exactly

This repo uses GitHub's *immutable* OIDC subject. It includes the numeric owner and repo IDs, like this:

```
repo:<owner>@<owner-id>/<repo>@<repo-id>:ref:refs/heads/main
```

Azure compares the text exactly. If the credential holds the plain `repo:owner/repo:ref:refs/heads/main` instead, sign-in fails with `AADSTS700213`. The script already uses the right form. To check it yourself:

```bash
gh api repos/rijojohn85/entra-expiry/actions/oidc/customization/sub --jq .sub_claim_prefix
```

The script only creates the credential if one named `github-main` is missing. To change an existing one, use `az ad app federated-credential update`.

## What is stored where

| Item | Location |
|---|---|
| Cluster OIDC issuer, app IDs, test certificates | `.state/` on your machine (git-ignored) |
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | GitHub repo secrets. They are IDs, not passwords. |
| Passwords, keys | Nowhere. Nothing in this setup uses one. |

## Tear down

Delete the resource group to remove the cluster and everything in it:

```bash
az group delete -n rijo-expiry-scanner-rg
```

App registrations live in Entra, not in the group. Remove them with `az ad app delete --id <appId>` (the three real ones plus the `fx-*` fixtures).
