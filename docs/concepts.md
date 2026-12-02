# Concepts

This page explains the words you will see in the other docs. You do not need to read it all at once. Come back when a term is new.

## The problem in one picture

```
 Your Entra ID tenant                 entra-expiry
 ┌──────────────────────┐   asks     ┌────────────────────┐
 │ App registrations    │ ◄───────── │ "Which secrets end │
 │  - app A: secret...  │  (Graph)   │  in the next 30    │
 │  - app B: cert...    │            │  days?"            │
 └──────────────────────┘            └────────────────────┘
```

## Azure and Entra terms

**Tenant** — your organisation's directory in Microsoft Entra ID (formerly Azure Active Directory). It holds users and apps. Everything this tool scans lives in one tenant.

**Subscription** — the billing account for Azure resources like the cluster. A tenant can have many subscriptions.

**Resource group (RG)** — a folder for Azure resources. Ours is `rijo-expiry-scanner-rg`. Delete the folder and everything inside goes too.

**App registration** — an identity record for a piece of software in Entra. It has an **application (client) ID**, like a username for software. It can hold **secrets** (like passwords) and **certificates** (like passwords made of a key file). *These secrets and certificates are what this tool watches.*

**Service principal** — the "live" copy of an app registration inside your tenant. You give permissions to the service principal. Think of the app registration as the blueprint and the service principal as the actual user account.

**Microsoft Graph** — the web API for reading Entra data. Our tool calls `GET https://graph.microsoft.com/v1.0/applications`.

**`Application.Read.All`** — the Graph permission that lets a program read app registrations. It is read-only. Granting it needs an admin to click "consent" (the script does this).

**`az` / Azure CLI** — the command line for Azure. `az login` signs you in, and other tools can borrow that login.

**Federated credential** — a rule that says "trust a token issued by system X for subject Y, and treat it as app Z". It replaces a stored password. We use two:
1. AKS (the cluster) can act as the scanner app.
2. GitHub Actions on `main` can act as the deploy app.

**Workload identity** — the AKS feature that gives a pod an Entra identity with no password. Kubernetes issues a short-lived token to the pod. Entra trusts it because of the federated credential. The tool's `DefaultAzureCredential` picks this up automatically.

**OIDC (OpenID Connect)** — the standard way one system proves who it is to another using signed tokens. Both AKS and GitHub issue OIDC tokens.

**Azure RBAC (role-based access control)** — permissions in Azure are given as *roles* on a *scope*. A scope is a resource or a part of one. Example: "AKS RBAC Writer" on the namespace `expiry-scanner`.

## Kubernetes terms

**Container image** — a packaged copy of the program and what it needs to run. Built from the `Dockerfile`.

**Registry** — where images are stored. We use GitHub's: `ghcr.io/rijojohn85/entra-expiry`.

**Cluster** — a group of machines that run containers. **AKS** is Azure Kubernetes Service, Azure's managed version. Ours is `entra-expiry-aks`.

**Node** — one machine in the cluster. We have one, which keeps the cost low.

**Pod** — the smallest thing Kubernetes runs. One pod holds our container.

**Deployment** — says "keep 1 copy of this pod running, and replace it if it dies". To ship a new version, you change the image in the Deployment and Kubernetes swaps the pods one by one (a **rollout**).

**Service** — a stable address inside the cluster for the pods. Pods come and go; the Service name stays.

**Namespace** — a folder inside the cluster. Ours is `expiry-scanner`.

**ServiceAccount** — the Kubernetes identity of a pod. Ours is `entra-expiry-scanner`. It is annotated with the Azure client ID, which links it to the app registration (see workload identity).

**Probes** — Kubernetes calls `/healthz` to check the app. *Readiness* decides if traffic can be sent. *Liveness* decides if the pod needs a restart.

**Manifest** — a YAML file that describes a Kubernetes object.

**Kustomize** — builds final manifests from a shared **base** plus small **overlays** with changes. Ours: `k8s/base` (generic) and `k8s/overlay/aks` (our client ID and image tag). Built into `kubectl` as `kubectl apply -k`.

**`kubectl`** — the command line for Kubernetes.

**kubeconfig** — a file with the address and login method for clusters. `az aks get-credentials` writes it.

**kubelogin** — a helper that lets `kubectl` sign in with Entra instead of a static password. CI installs it for you.

## GitHub terms

**GitHub Actions** — runs the workflow in `.github/workflows/ci.yml` when you push.

**GHCR** — GitHub Container Registry, where the image is stored.

**Pinned to a commit SHA** — instead of `uses: actions/checkout@v7` (a tag that can move), we use the exact commit hash. A hacked or updated tag cannot change what runs. **Dependabot** opens pull requests to update them.

## Words this repo uses

| Word | Meaning here |
|---|---|
| **Expired** | The credential's end date is in the past. |
| **Expiring Soon** | It ends within the `days` window (default 30). |
| **Valid** | It ends after the window. |
| **Fixture** | A fake app registration created by `hack/03-fixtures.sh` so there is data to find. |
| **Snapshot** | The result of the last scan, kept in memory by `serve`. |
