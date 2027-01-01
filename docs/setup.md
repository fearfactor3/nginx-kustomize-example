# Setup

Prerequisites and one-time developer setup for working with this repository.

## Required Tools

| Tool | Version | Install |
| --- | --- | --- |
| `kubectl` | >= 1.29 | [docs](https://kubernetes.io/docs/tasks/tools/) |
| `kustomize` | >= 5.8 | `brew install kustomize` |
| `kyverno` CLI | v1.15.3 | See below |
| `kubeconform` | v0.8.0 | See below |
| `yamllint` | >= 1.35 | `pip install yamllint` |
| `pre-commit` | >= 3.x | `pip install pre-commit` |
| `argocd` CLI | >= 2.x | `brew install argocd` (EKS prod sync only) |
| `helm` | >= 3.x | `brew install helm` (minikube testing only) |
| `minikube` | >= 1.33 | `brew install minikube` (optional) |

### Install kyverno CLI and kubeconform

```shell
# Linux/macOS: downloads kyverno and kubeconform and verifies their checksums
make install-tools

# If /usr/local/bin is not writable
make install-tools INSTALL_DIR="$HOME/.local/bin"
```

`brew install kubeconform` also works, but installs the latest version instead of the pinned one.

## Pre-commit Hooks

Install hooks after cloning:

```shell
make pre-commit-install
```

This installs two hook types:

- `pre-commit` — runs on every `git commit`: YAML and JSON syntax, whitespace cleanup, large-file guard, branch names, GitHub Actions checks (actionlint, zizmor), secret scan (betterleaks), Markdown style (markdownlint), kustomize build validation
- `commit-msg` — runs on every commit message: enforces conventional commit format (see [development.md](development.md))

## EKS Cluster Access

The clusters are provisioned by [argocd-eks-terraform-spacelift-config](https://github.com/fearfactor3/argocd-eks-terraform-spacelift-config) (a private repository). To configure kubectl:

```shell
# Dev cluster
aws eks update-kubeconfig --name argocd-dev --region <your-region>

# Prod cluster
aws eks update-kubeconfig --name argocd-prod --region <your-region>
```

Confirm access:

```shell
kubectl get nodes
kubectl get applications -n argocd
```

## First-Time Cluster Bootstrap

Kyverno and its ClusterPolicies are applied by the `stacks/kyverno` stack in
[argocd-eks-terraform-spacelift-config](https://github.com/fearfactor3/argocd-eks-terraform-spacelift-config) via
Spacelift. Do not apply the policies by hand: the next Terraform run would revert
them. Once the kyverno stack is healthy, register the ArgoCD Applications.

```shell
# 1. Register each Application on its own cluster (also creates the AppProject).
#    Both deploy to the cluster ArgoCD runs in, so never apply both to one cluster.
kubectl config use-context <dev-context>
make argocd-apply-dev
kubectl config use-context <prod-context>
make argocd-apply-prod

# 2. Start the first prod sync. Dev syncs by itself.
argocd app sync nginx-prod

# 3. Watch the sync
kubectl get applications -n argocd -w
```

> **Note:** Prod never auto-syncs. Every deployment, including the first, needs `argocd app sync nginx-prod`. See [gitops.md](gitops.md) for details, including how to let another namespace reach nginx in prod.
