# Local development

## What to install

| Tool | Why | Check |
|---|---|---|
| Go (version in `go.mod`) | Build and test | `go version` |
| golangci-lint | Lint step in `make check` and CI (CI uses v2.15.0) | `golangci-lint version` |
| Git | Source control | |
| Azure CLI (`az`) | Only for real scans and the `hack/` scripts | `az version` |
| Docker | Only to build the image | `docker version` |

You do **not** need Azure to build or run the tests.

## Build and test

```bash
make check      # same as CI: gofmt, go vet, golangci-lint, go test -race
make test       # tests only
go build -o entra-expiry .
```

`make fmt` fails if any file needs `gofmt`. To fix it: `gofmt -w .`.

Tests use fakes and a local test server. They never call Azure, so they are safe to run anywhere.

## Run a real scan

Use this only on your own tenant.

1. Sign in: `az login`
2. Your account must be allowed to read app registrations. A Global Administrator can.
3. Run:

```bash
./entra-expiry scan                 # table, 20-day window (from config.yaml)
./entra-expiry scan --days 60       # wider window
./entra-expiry scan --json | jq .   # machine-readable
./entra-expiry scan --loglevel debug
```

Because `config.yaml` is in the repo root, run the tool from the repo root to pick it up. It sets `days: 20`. Use `--days` to override.

Example output (illustrative; your data and dates will differ):

```
AppName               Cred Kind  Name  Expires              IN(days)  STATUS
fx-d-expired-secret   Secret     fx-d  2026-11-24T...       -1        Expired
fx-a-expiring-secret  Secret     fx-a  2026-11-29T...       5         Expiring Soon

5 application(s) scanned, 6 credential(s): 1 expired, 3 expiring soon, 2 valid
```

### Run the service locally

```bash
./entra-expiry serve --port 8081 &
curl localhost:8081/healthz     # ok
curl localhost:8081/report      # JSON, after the first scan finishes
```

## Make test data

An empty tenant has nothing to find. `hack/03-fixtures.sh` creates five fake app registrations with known expiry dates:

| App | Credential |
|---|---|
| `fx-a-expiring-secret` | secret, ends in 5 days |
| `fx-b-expiring-secret` | secret, ends in 25 days |
| `fx-c-expiring-cert` | self-signed cert, ends in 45 days |
| `fx-d-expired-secret` | secret that ends 2 minutes after creation, so it is "expired" almost at once (Graph refuses a date in the past) |
| `fx-e-healthy` | secret, ends in 200 days |

Run it once: `hack/03-fixtures.sh`. It is safe to run again; existing apps are left alone. The fake secrets are never printed or saved. The certificate files go to `.state/`, which is git-ignored.

## Run the container locally

```bash
docker build -t entra-expiry:dev .
docker run --rm -p 8081:8081 entra-expiry:dev
```

Outside Azure the container has no login, so the scan fails with a credential error. The container is useful to check that it starts and answers `/healthz`.

## Code style rules the CI enforces

- `gofmt` clean.
- `go vet` clean.
- `golangci-lint` clean.
- Tests pass with the race detector (`-race`).

Wrap errors with `%w` and context (`fmt.Errorf("scan: %w", err)`). Define small interfaces in the package that uses them, and test with fakes.

## Making a change

```bash
git switch -c my-change
# edit, then
make check
git commit -am "what and why"
git push -u origin my-change
```

Open a pull request into `main`. CI runs the `test` job. **Merging to `main` also builds an image and deploys it to the cluster**, so see [CI/CD](ci-cd.md).
