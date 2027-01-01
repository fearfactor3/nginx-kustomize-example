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

The label covers pods only. Traffic from an AWS load balancer does not come from a namespace, so exposing nginx through one also needs an `ipBlock` rule for the VPC range.

The dev NetworkPolicy allows any pod within the `nginx-dev` namespace (port 8080 only).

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
