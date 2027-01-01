# GitOps

How ArgoCD manages deployments from this repository to EKS.

## How It Works

ArgoCD polls this repository's `main` branch and reconciles the cluster state against the rendered Kustomize output. Each cluster runs its own ArgoCD and has one Application registered:

| Application | Overlay path | Cluster namespace | Cluster |
|---|---|---|---|
| `nginx-dev` | `overlays/dev` | `nginx-dev` | `argocd-dev` |
| `nginx-prod` | `overlays/prod` | `nginx-prod` | `argocd-prod` |

Sync behaviour differs by environment:

| | `nginx-dev` | `nginx-prod` |
|---|---|---|
| Sync mode | Automated | **Manual** |
| `prune` | `true` | — |
| `selfHeal` | `true` | — |
| How to deploy | Merge to `main` | `argocd app sync nginx-prod` |

Both Applications share:

- **`CreateNamespace=true`** — ArgoCD creates the target namespace if it doesn't exist
- **`PrunePropagationPolicy=foreground`** — dependent resources are cleaned up before parents
- **Retry** — up to 5 attempts with exponential backoff (max 3 min)

## AppProject

Both Applications belong to the `nginx` AppProject ([argocd/project.yaml](../argocd/project.yaml)), which enforces:

- **Source restriction** — only this repository's URL is permitted
- **Destination restriction** — deployments only to `nginx-dev` and `nginx-prod` namespaces on the in-cluster server
- **Resource whitelist** — only the resource types used by this repo can be managed (Deployment, Service, ServiceAccount, HPA, PDB, NetworkPolicy, ResourceQuota, LimitRange, Namespace)

## Viewing Sync Status

```shell
# List all Applications
kubectl get applications -n argocd

# Watch sync in real time
kubectl get applications -n argocd -w

# Get detailed status for a specific app
kubectl describe application nginx-dev -n argocd
```

## Deploying to Prod

Prod requires a manual sync — changes merged to `main` are **not** automatically promoted to `nginx-prod`.

```shell
# Via argocd CLI (requires argocd login)
argocd app sync nginx-prod

# Via kubectl
kubectl patch application nginx-prod -n argocd \
  --type merge -p '{"operation":{"initiatedBy":{"username":"manual"},"sync":{"revision":"HEAD"}}}'
```

## Rolling Back Prod

1. Find the ID of the last good deployment: `argocd app history nginx-prod`
2. Deploy it again: `argocd app rollback nginx-prod <id>`
3. Revert the bad commit on `main` with a PR. Until that is merged, the Application shows `OutOfSync`, and `argocd app sync nginx-prod` would deploy the bad version again.
4. Run `argocd app sync nginx-prod`, so that prod follows `main` again.

Dev syncs automatically, so ArgoCD refuses a rollback there. Revert the commit on `main` instead.

## Alerts

The Prometheus chart that Terraform installs on both clusters has alerts that cover nginx, so this repository adds none:

| Alert | Fires after 15 minutes of |
| --- | --- |
| `KubeDeploymentReplicasMismatch` | fewer available pods than wanted |
| `KubePodCrashLooping` | a container that keeps crashing |
| `KubeHpaMaxedOut` | running at the maximum of 10 pods |

Nobody is notified yet. Alertmanager uses the chart's default receiver, `null`, which drops every alert. A real receiver, such as email or Slack, belongs in `stacks/prometheus` in the Terraform repository. Until then, look in the Prometheus or Alertmanager UI.

## Triggering a Dev Sync Manually

Dev syncs automatically on merge, but you can force an immediate sync:

```shell
argocd app sync nginx-dev
```

## Applying the Applications

Both Applications deploy to the cluster that ArgoCD runs in, so register each one only on its own cluster. Each target applies the AppProject first, and shows the current kubectl context and asks before applying:

```shell
make argocd-apply-dev    # with kubectl pointed at argocd-dev
make argocd-apply-prod   # with kubectl pointed at argocd-prod
```

## NetworkPolicy — Granting Namespace Access

The prod NetworkPolicy only allows ingress from namespaces labelled `nginx-access: "true"`. On the prod cluster, label each namespace whose pods need to call nginx:

```shell
kubectl label namespace <namespace> nginx-access=true
```

The dev NetworkPolicy allows any pod within the `nginx-dev` namespace (port 8080 only).

## Reaching nginx

nginx is internal by design. Its Service is `ClusterIP`, and it must not get an Ingress or a load balancer.

To test it from your machine, open a temporary tunnel. It uses your own cluster access, and closes when you stop the command:

```shell
kubectl port-forward -n nginx-prod svc/nginx-service 8080:80
curl http://localhost:8080   # in a second terminal
```

For dev, use `-n nginx-dev`. The tunnel does not test the NetworkPolicy. To test that, call `http://nginx-service.nginx-prod` from a pod in a namespace with the `nginx-access` label.

## Connecting This Repo to argocd-eks-terraform-spacelift-config

Nothing needs to change there for these Applications. They use the `nginx` AppProject, and `argocd/project.yaml` already restricts that project to this repository.

The `argocd_source_repo` variable in the `stacks/argo-cd` stack (currently `"*"`) restricts a different project, `platform`. It has no effect on `nginx-dev` or `nginx-prod`.

## What the Clusters Must Provide

Some manifests here do nothing unless the cluster supports them:

| Manifest | Needs | Check |
| --- | --- | --- |
| `overlays/prod/hpa.yaml` | metrics-server | `kubectl top pods -n nginx-prod` |
| `network-policy.yaml` | `enableNetworkPolicy` turned on in the VPC CNI add-on | `aws eks describe-addon --cluster-name argocd-prod --addon-name vpc-cni --query addon.configurationValues` |

## Namespace Isolation

Each environment gets its own namespace with Pod Security Standards `restricted` enforcement:

| Namespace | Replicas | HPA | PDB | ResourceQuota |
| --- | --- | --- | --- | --- |
| `nginx-dev` | 1 | — | — | — |
| `nginx-prod` | 3 (min) | 3–10 | maxUnavailable: 1 | 12 pods, 1800m CPU, 1536Mi memory |

Namespaces are created by the `namespace.yaml` resources in each overlay. ArgoCD's `CreateNamespace=true` also creates them on first sync if applied before the namespace manifests.
