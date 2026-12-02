# Operations and troubleshooting

## Start and stop the cluster

The cluster costs money while it runs. Stop it when you are not using it. Everything stays saved and comes back when you start it.

```bash
# stop (compute billing pauses; takes a few minutes)
az aks stop  -g rijo-expiry-scanner-rg -n entra-expiry-aks

# start
az aks start -g rijo-expiry-scanner-rg -n entra-expiry-aks

# is it running?
az aks show -g rijo-expiry-scanner-rg -n entra-expiry-aks --query powerState.code -o tsv
```

`hack/01-cluster.sh` also starts a stopped cluster. A stopped cluster cannot be deployed to: the CI `deploy` job will fail until you start it. A stopped cluster does not scan either, so no credential checks happen while it is off.

## Check that it is healthy

```bash
az aks get-credentials -g rijo-expiry-scanner-rg -n entra-expiry-aks
kubectl -n expiry-scanner get pods
kubectl -n expiry-scanner logs deploy/entra-expiry --tail=50
```

You should see one pod, `1/1 Running`, and a log line `snapshot updated` after each scan. See [Kubernetes](kubernetes.md) for how to read the report.

## Troubleshooting

### Pod problems

| Symptom | Likely cause | What to do |
|---|---|---|
| `ImagePullBackOff` or `ErrImagePull` | The tag does not exist, or the cluster cannot read the package | `kubectl -n expiry-scanner describe pod ...` and read **Events**. Check the tag exists in GHCR. If the package is private, the cluster needs pull access, or make the package public. |
| `CrashLoopBackOff` | The program exits at start | `kubectl logs --previous deploy/entra-expiry`. Common cause: a credential error (below). |
| Pod `Running` but `0/1` ready | `/healthz` is failing, or the port is wrong | Port in the Deployment is 8081. The image reads `config.yaml` with `port: 8081`. Keep them equal. |
| Pod stays `Pending` | The node is full or not running | `kubectl describe pod`. Check the cluster is started. |

### Azure sign-in problems in the pod

Exact wording of Azure errors can change. Match on the meaning, and read the full message in the logs.

Look in the pod logs for `error calling graph API` or `build azure credential`.

| Message | Meaning |
|---|---|
| "no configured federated identity credentials" | The scanner app has no federated credential. Run `hack/02-appreg.sh`. |
| "No matching federated identity record" (an `AADSTS7002xx` code) | Issuer or subject does not match. The subject must be exactly `system:serviceaccount:expiry-scanner:entra-expiry-scanner`. The issuer must be the cluster's current OIDC issuer (`.state/oidc-issuer-url`). If the cluster was recreated, the issuer changed. |
| Token file missing, or the credential cannot find the workload identity variables | The pod label `azure.workload.identity/use: "true"` is missing. |
| `invalid_client` right after setup | The new federated credential is still spreading. Wait a minute and restart the pod. |
| `403 Forbidden` from Graph | `Application.Read.All` was not granted or not consented. Re-run `hack/02-appreg.sh`. |
| `WorkloadIdentityCredential` and scope errors | The token scope must be `https://graph.microsoft.com/.default`. |
| `DefaultAzureCredential failed` on a laptop | You are not signed in. Run `az login`. |

### The report looks wrong

- **Numbers differ from the Azure portal.** The tool reads app registrations only, not enterprise-app SAML certificates or managed identities.
- **Every credential is "Valid" after a scan with a big window.** The window is `--days`. The cluster uses 30.
- **`/metrics` returns 503.** The first scan has not finished yet, or it failed. Check logs. The service keeps trying every interval.
- **`/metrics` is not Prometheus format.** It returns JSON on purpose. A Prometheus scrape will not parse it today.

### Rate limits and slow scans

Graph can answer `429` (slow down) or `5xx`. The client retries with a growing wait and respects `Retry-After`. Logs show `error calling graph API:` for each failed try. A few of these followed by a success are normal.

## Cost checklist

- Stop the cluster at the end of a session.
- One small node (`Standard_D2s_v6`), free control-plane tier.
- Delete the resource group if you no longer need the environment. See [Azure setup](azure-setup.md#tear-down).

## Secrets and access hygiene

- The tool never fetches secret values. Do not change `$select` in `internal/provider/provider.go` to add any.
- No client secrets exist in this setup. If you see one proposed, ask why.
- Keep `.state/` out of git. It is already ignored.
- Give the deploy identity only the two roles listed in [CI/CD](ci-cd.md).
