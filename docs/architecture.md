# Architecture

## The running system

```
                         ┌───────────────────────── Azure ─────────────────────────┐
                         │                                                         │
 GitHub                  │   AKS cluster  entra-expiry-aks                         │
 ┌───────────────┐ push  │   ┌──────────── namespace expiry-scanner ───────────┐   │
 │ main branch   │──────►│   │  Deployment entra-expiry (1 pod)                │   │
 └──────┬────────┘ image │   │   ServiceAccount entra-expiry-scanner           │   │
        │ GitHub         │   │   serve: rescans every hour, keeps a snapshot   │   │
        │ Actions        │   │   /healthz  /metrics  /report  on port 8081     │   │
        ▼                │   └───────────────┬─────────────────────────────────┘   │
 ghcr.io image ──────────┼──► pulled by pod  │ workload identity token (no password)│
                         │                   ▼                                     │
                         │        Entra ID  ──►  Microsoft Graph                   │
                         │        GET /v1.0/applications  (Application.Read.All)   │
                         └─────────────────────────────────────────────────────────┘
```

Two separate identities are in play. Do not mix them up:

| Identity | App registration | Used by | Can do |
|---|---|---|---|
| **Scanner** | `entra-expiry-scanner` | The pod in the cluster | Read app registrations in Graph. Nothing else. |
| **Deploy** | `entra-expiry-github-deploy` | GitHub Actions | Sign in to the cluster and update the Deployment in one namespace. |

## The code

```
main.go            calls cmd.Execute()
cmd/               command line and settings
  root.go            global flags, config file, env vars, JSON logger (to stderr)
  scan.go            one-off scan
  serve.go           long-running service
internal/graph/    HTTP calls to Microsoft Graph
  client.go          get a token, call the API, follow "next page" links
  retry.go           retry on 429 and 5xx, honour Retry-After, wait longer each time
internal/provider/ asks the graph client for apps and converts them
internal/report/   classifies each credential and prints it
internal/server/   HTTP server, background rescan, in-memory snapshot
```

### How a scan flows

1. `scan` or `serve` builds a `GraphProvider`. It creates a credential with `azidentity.NewDefaultAzureCredential`.
   - On a laptop that finds your `az login`.
   - In the pod it finds the workload identity token.
2. The provider asks Graph for `applications`, selecting only `displayName`, `appId`, `passwordCredentials`, `keyCredentials`. These fields hold **dates and IDs, never secret values**.
3. The graph client follows page links until all apps are fetched. Rate-limit and server errors are retried.
4. `report.Build` sorts every credential into **Expired**, **Expiring Soon** or **Valid**, worst first.
5. `scan` prints a table or JSON. `serve` stores the result as a *snapshot*.

### Design choices worth knowing

- **Small interfaces next to the code that uses them.** `cmd/scan.go` and `internal/server` each define a tiny `ListApplications` interface. Tests pass in a fake, so no test touches Azure.
- **One classification function.** The table and the JSON both come from `report.Build`, so they cannot disagree.
- **No Microsoft Graph SDK.** It uses `net/http` and `azidentity`, to keep the dependency list short and the retry logic visible.
- **Logs go to stderr, results go to stdout.** That way `entra-expiry scan --json | jq` works even with debug logs on.
- **A failed refresh keeps the last good snapshot.** `serve` logs the error and keeps serving old data rather than returning nothing.
- **`scan` exits 0 even when it finds expired credentials.** It reports; it does not fail the shell. Read the output or `--json` if you want to alert.

### `serve` endpoints

| Path | Returns |
|---|---|
| `/healthz` | `200 ok`. Used by Kubernetes probes. Does not call Azure. |
| `/metrics` | JSON counts: `scanned`, `total`, `expired`, `expiring`, `valid`. **Not** Prometheus text format. |
| `/report` | JSON snapshot: every row, the counts, and the scan time. |

`/metrics` and `/report` return `503` until the first scan finishes.

## Settings

Order of priority, highest first: **flag, environment variable, config file, built-in default.**

| Setting | Flag | Env var | `config.yaml` | Default |
|---|---|---|---|---|
| Days window | `--days` | `ENTRA_EXPIRY_DAYS` | `days: 20` | 30 |
| Rescan interval (seconds) | `--interval` | `ENTRA_EXPIRY_INTERVAL` | `interval: 3600` | 3600 |
| Log level | `--loglevel` | `ENTRA_EXPIRY_LOGLEVEL` | `loglevel: debug` | info |
| Port (`serve`) | `--port` | `ENTRA_EXPIRY_PORT` | `port: 8081` | 8080 |
| JSON output (`scan`) | `--json` | `ENTRA_EXPIRY_JSON` | — | false |

Two things that surprise people:

- The container image contains `config.yaml`, so the pod listens on **8081**. Running `serve` with no config file gives 8080.
- The Deployment sets `ENTRA_EXPIRY_DAYS=30`. That beats `days: 20` in the baked-in file, so the cluster uses **30 days**.

The config file is looked for in the current directory, then `~/.entra-expiry/`, then `~/.config/.entra-expiry/`. Use `--config path` to pick one.
