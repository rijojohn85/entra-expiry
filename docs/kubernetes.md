# Kubernetes

Everything for the cluster is in `k8s/`. It uses Kustomize: a shared **base** and one **overlay** with the settings that are specific to our cluster.

```
k8s/
  base/
    namespace.yaml        the namespace expiry-scanner
    serviceaccount.yaml   the pod's identity: entra-expiry-scanner
    deployment.yaml       1 pod running the image, with probes and limits
    service.yaml          stable in-cluster address on port 8081
    kustomization.yaml    lists the files above, sets the namespace and a label
  overlay/aks/
    kustomization.yaml    sets the image tag and the Azure client ID
```

## What each file does

**Deployment** (`deployment.yaml`)

- Runs one pod from `ghcr.io/rijojohn85/entra-expiry`.
- The pod label `azure.workload.identity/use: "true"` tells AKS to inject the workload identity token. **Without it the pod cannot sign in to Azure.**
- `serviceAccountName: entra-expiry-scanner` picks the ServiceAccount below.
- Runs as a non-root user (`10001`), and sets small CPU and memory requests and limits.
- `/healthz` is used for both the readiness and liveness probes.
- Sets `ENTRA_EXPIRY_DAYS=30` and `ENTRA_EXPIRY_INTERVAL=3600`.

**ServiceAccount** (`serviceaccount.yaml` + the overlay patch)

The base file is plain. The overlay adds the annotation `azure.workload.identity/client-id: <scanner app ID>`. That annotation is the link from this Kubernetes identity to the Entra app registration. The federated credential from `hack/02-appreg.sh` closes the loop.

**Overlay** (`overlay/aks/kustomization.yaml`)

- `images:` sets the image tag. `dev` is a placeholder; CI replaces the live image with `kubectl set image`.
- The patch sets the client ID. If you rebuild the Azure side, paste the new ID here.

## How the pod gets its Azure identity

1. Pod starts with the label `azure.workload.identity/use: "true"`.
2. AKS adds environment variables and a token file to the pod.
3. The Azure SDK in our code reads them. It sends the token to Entra.
4. Entra checks the **federated credential**: right issuer, right subject (`system:serviceaccount:expiry-scanner:entra-expiry-scanner`).
5. Entra returns an access token for Graph. The pod calls Graph.

If any name in that chain does not match, the pod gets a sign-in error. See [Operations](operations.md).

## Connect to the cluster

```bash
az login
az aks get-credentials -g rijo-expiry-scanner-rg -n entra-expiry-aks
kubectl config current-context        # should show entra-expiry-aks
```

If the cluster uses Entra login you may be asked to convert the kubeconfig with `kubelogin convert-kubeconfig -l azurecli`.

The cluster must be **running**. See [start and stop](operations.md#start-and-stop-the-cluster).

## First deploy (once, by hand)

CI only swaps the image in an existing Deployment (`kubectl set image`). It does not create anything. So the very first time you must apply the manifests yourself:

```bash
# preview what will be created
kubectl kustomize k8s/overlay/aks

# create it
kubectl apply -k k8s/overlay/aks
```

The first pod will fail to pull the image if the `dev` tag does not exist in GHCR. After CI has pushed an image, either wait for the next deploy or set one yourself:

```bash
kubectl -n expiry-scanner set image deployment/entra-expiry \
  entra-expiry=ghcr.io/rijojohn85/entra-expiry:latest
```

## Everyday commands

```bash
kubectl -n expiry-scanner get pods                       # is it Running and READY 1/1?
kubectl -n expiry-scanner logs deploy/entra-expiry       # JSON logs
kubectl -n expiry-scanner logs deploy/entra-expiry -f    # follow
kubectl -n expiry-scanner describe pod -l app.kubernetes.io/name=entra-expiry   # events, why it won't start
kubectl -n expiry-scanner rollout status deploy/entra-expiry
kubectl -n expiry-scanner rollout undo deploy/entra-expiry                       # go back one version
kubectl -n expiry-scanner rollout restart deploy/entra-expiry                    # restart pods
```

### Look at the live report

The Service is only reachable inside the cluster. Forward a port to your laptop:

```bash
kubectl -n expiry-scanner port-forward svc/entra-expiry 8081:8081
# in another terminal
curl localhost:8081/healthz
curl localhost:8081/metrics
curl localhost:8081/report | jq .
```

## Things to know

- One replica only. The snapshot is kept in the pod's memory, so more replicas would just each scan on their own.
- The image is public or private depending on the GHCR package setting. If the cluster cannot pull it you will see `ImagePullBackOff`.
- The deploy identity in CI can only change objects inside `expiry-scanner`. For cluster-wide work use your own account.
