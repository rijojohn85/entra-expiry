# entra-expiry

A small Go tool that finds **app registration secrets and certificates in Microsoft Entra ID that are expired or about to expire**.

When a secret expires, the app that uses it stops working, often with no warning. This tool lists those secrets early so you can renew them first.

- It reads **expiry dates only**. It never reads secret values.
- It only needs one read-only permission: `Application.Read.All`.
- It has no stored passwords. Locally it uses your `az login`. In the cluster it uses a "workload identity" (see [Concepts](docs/concepts.md)).

It runs in two ways:

| Command | What it does |
|---|---|
| `entra-expiry scan` | Scans once, prints a table (or JSON with `--json`), and exits. |
| `entra-expiry serve` | Runs as a service. Rescans every hour and serves `/healthz`, `/metrics` and `/report`. This is what runs in Kubernetes. |

## Quick start (no Azure resources needed to build)

You need Go (version in `go.mod`), and `golangci-lint` if you want the full check.

```bash
make check          # gofmt, go vet, golangci-lint, go test -race (same as CI)
go build -o entra-expiry .
```

To run a real scan you need an Azure login and the permission above:

```bash
az login
./entra-expiry scan --days 30
```

The full walkthrough, including what to do if you have no tenant set up yet, is in [Local development](docs/local-development.md).

## Documentation

Read these in order if you are new to Azure and Kubernetes.

| Doc | Read it to learn |
|---|---|
| [Concepts](docs/concepts.md) | Plain-English meaning of every Azure, Kubernetes and GitHub term used here. Start here. |
| [Architecture](docs/architecture.md) | How the code and the running system fit together. |
| [Local development](docs/local-development.md) | Build, test, run, and configure the tool on your laptop. |
| [Azure setup](docs/azure-setup.md) | The `hack/` scripts that create the cluster and identities. |
| [Kubernetes](docs/kubernetes.md) | The manifests, how to deploy by hand, and how to look at a running pod. |
| [CI/CD](docs/ci-cd.md) | What GitHub Actions does on every push, and how it signs in to Azure without a password. |
| [Operations and troubleshooting](docs/operations.md) | Start and stop the cluster, save money, and fix common errors. |

## Repository layout

```
main.go, cmd/        Command line (cobra): root, scan, serve
internal/graph/      Talks to Microsoft Graph over HTTP (paging, retries)
internal/provider/   Turns Graph answers into simple Application/Credential values
internal/report/     Decides Expired / Expiring Soon / Valid, prints table or JSON
internal/server/     The `serve` HTTP server and the hourly rescan loop
config.yaml          Default settings (port, days, interval, log level)
Dockerfile           Builds the container image
k8s/base/            Kubernetes manifests (namespace, service account, deployment, service)
k8s/overlay/aks/     Settings that are specific to our AKS cluster
hack/                Shell scripts that create the Azure side (cluster, identities, test data)
.github/workflows/   CI/CD pipeline (test, build image, deploy)
PLAN.md              The original build plan. Some details have since changed; the docs here are current.
```

## Ground rules

- Use this on **your own tenant only**.
- Do not commit credentials. `.state/` (local working files) and `.env` are git-ignored.
- Make changes through a pull request. Merging to `main` builds an image and deploys it to the cluster (see [CI/CD](docs/ci-cd.md)).
