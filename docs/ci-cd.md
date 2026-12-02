# CI/CD

The pipeline is `.github/workflows/ci.yml`. It has three jobs.

```
push / pull request
      │
      ▼
   test ───────────────────────────────  runs on every push and every PR into main
      │ (only on push to main)
      ▼
   image ──── build container, push to ghcr.io
      │
      ▼
   deploy ─── sign in to Azure, point kubectl at the cluster, roll out the new image
```

| Job | When | What |
|---|---|---|
| `test` | every push, and PRs into `main` | `gofmt` check, `go vet`, `golangci-lint`, `go test -race` |
| `image` | push to `main`, after `test` passes | Builds the Dockerfile and pushes `ghcr.io/rijojohn85/entra-expiry` with two tags: `sha-<7 chars>` and `latest` |
| `deploy` | push to `main`, after `image` passes | Signs in to Azure, installs `kubelogin`, gets cluster credentials, runs `kubectl set image` and waits for the rollout (up to 180 s) |

**Merging a pull request to `main` ships it to the cluster.** There is no manual approval step. A branch that has an open PR runs `test` twice (once for the push, once for the PR). That is harmless.

## How `deploy` signs in with no password

1. The job asks GitHub for a short-lived OIDC token. That is what `permissions: id-token: write` allows.
2. `azure/login` sends the token to Entra, together with the client, tenant and subscription IDs from repo secrets.
3. Entra checks the **federated credential** on `entra-expiry-github-deploy`. The token's subject must match exactly, so only workflows on `main` pass. Pull requests and other branches cannot deploy.
4. `azure/aks-set-context` writes a kubeconfig. `kubelogin` lets `kubectl` use the Azure login.
5. `kubectl set image` updates the Deployment to the tag `sha-<first 7 chars of the commit>`, the same tag the `image` job pushed.

Setup lives in [Azure setup](azure-setup.md#4-hack04-github-oidcsh--let-github-deploy).

### Repository secrets

Three secrets, all IDs and not passwords:

| Secret | What it is |
|---|---|
| `AZURE_CLIENT_ID` | App ID of `entra-expiry-github-deploy` |
| `AZURE_TENANT_ID` | Your Entra tenant ID |
| `AZURE_SUBSCRIPTION_ID` | The subscription that holds the cluster |

List the names (never the values) with `gh secret list`.

## Pinned actions and Dependabot

Every `uses:` line points at a full commit SHA with the version in a comment:

```yaml
- uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7
```

A tag like `v7` can be moved later, which is a known supply-chain risk. A SHA cannot. `.github/dependabot.yml` makes Dependabot open a weekly PR when a newer version exists. Review and merge those like any other change.

To add a new action, look up the commit the tag points to and pin that, keeping the tag in a comment.

## One-time registry setup

The first image was pushed by hand, so GHCR does not link the package to this repo. `GITHUB_TOKEN` then gets `permission_denied: write_package`. Fix it once in GitHub: **Package settings → Manage Actions access → add this repository with Write**.

## Roles the deploy identity needs

| Role | Scope | Why |
|---|---|---|
| Azure Kubernetes Service Cluster User Role | the cluster | fetch the cluster login details |
| Azure Kubernetes Service RBAC Writer | namespace `expiry-scanner` | change the Deployment |

`hack/04-github-oidc.sh` assigns both.

## Failure guide

| Where | Error | Meaning and fix |
|---|---|---|
| `image` | `denied: permission_denied: write_package` | Package is not linked to the repo. See "One-time registry setup". |
| `deploy` / `azure/login` | `AADSTS700213` or "No matching federated identity record" | Subject on the Azure credential does not match what GitHub sends. See the exact-match note in [Azure setup](azure-setup.md). Also check the run is on `main`. |
| `deploy` / `aks-set-context` | `Unable to locate executable file: kubelogin` | The `azure/use-kubelogin` step is missing or ran after `aks-set-context`. |
| `deploy` / `kubectl` | `Forbidden` | A role from the table above is missing on the deploy identity. Role changes can take a few minutes. |
| `deploy` / `kubectl` | connection refused, or timeout | The cluster is **stopped**. See [Operations](operations.md#start-and-stop-the-cluster). |
| `deploy` / `rollout status` | timed out | The new pod did not become Ready. Check `kubectl describe pod` and the logs. |

To see why a run failed: `gh run list`, then `gh run view <run-id> --log-failed`.

## Changing the pipeline

- Keep `permissions` as small as it can be. The workflow default is `contents: read`. Jobs add only what they need (`packages: write`, `id-token: write`).
- Keep the `make check` target and the `test` job in step.
- Pin every new action to a SHA.
