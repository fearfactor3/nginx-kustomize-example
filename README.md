# nginx-kustomize-example

A production-ready nginx application deployed to Amazon EKS using Kustomize and ArgoCD GitOps.

[![validate](https://github.com/fearfactor3/nginx-kustomize-example/actions/workflows/validate.yaml/badge.svg)](https://github.com/fearfactor3/nginx-kustomize-example/actions/workflows/validate.yaml)

## Overview

This repository manages the deployment of an nginx application to two isolated EKS environments (`dev` and `prod`) provisioned by [argocd-eks-terraform-spacelift-config](https://github.com/fearfactor3/argocd-eks-terraform-spacelift-config) (a private repository). Dev deploys automatically on every merge to `main`; prod requires a manual `argocd app sync nginx-prod`.

## Architecture

```text
GitHub repo (source of truth)
        │
        ▼
  GitHub Actions CI
  ┌─────────────────────────────────────┐
  │  pre-commit hooks,                  │
  │  kustomize build + kubeconform,     │
  │  kyverno test                       │
  └─────────────────────────────────────┘
        │
        ▼
  Each cluster runs its own ArgoCD, which watches the main branch
  ┌──────────────────────┐  ┌──────────────────────┐
  │  EKS argocd-dev      │  │  EKS argocd-prod     │
  │  app: nginx-dev      │  │  app: nginx-prod     │
  │  overlays/dev        │  │  overlays/prod       │
  │  automated sync      │  │  manual sync         │
  └──────────────────────┘  └──────────────────────┘
```

Kyverno ClusterPolicies check security standards at admission time: dev reports violations, prod blocks them.

## Repository Structure

```text
.
├── .github/
│   ├── renovate.json         # Dependency update rules
│   ├── tool-checksums.txt    # Hashes for the kubeconform, Kyverno and Trivy downloads
│   └── workflows/
│       ├── image-scan.yml    # Weekly vulnerability scan of the nginx image
│       ├── lint.yml          # Pre-commit hooks on the changed files
│       ├── pr-title.yml      # Pull request title format
│       └── validate.yaml     # kustomize build, kubeconform, kyverno test
├── argocd/
│   ├── app-dev.yaml          # ArgoCD Application — dev (automated sync)
│   ├── app-prod.yaml         # ArgoCD Application — prod (manual sync)
│   └── project.yaml          # ArgoCD AppProject — source/destination restrictions
├── base/
│   ├── deployment.yaml       # nginx/nginx-unprivileged:1.30.9, port 8080, securityContext, probes
│   ├── kustomization.yaml
│   ├── network-policy.yaml   # Base NetworkPolicy — intra-namespace ingress on port 8080, DNS egress
│   ├── service.yaml          # ClusterIP, port 80 → targetPort 8080
│   └── serviceaccount.yaml   # Dedicated SA, automountServiceAccountToken: false
├── kyverno/
│   ├── policies/             # Test copies of the 4 ClusterPolicies owned by argocd-eks-terraform-spacelift-config
│   └── tests/                # kyverno CLI test suite (passing + failing fixtures)
├── overlays/
│   ├── dev/
│   │   ├── deployment.yaml   # 1 replica, right-sized resources (50m CPU / 64Mi memory)
│   │   ├── kustomization.yaml
│   │   └── namespace.yaml    # PSS restricted enforcement labels
│   └── prod/
│       ├── deployment.yaml   # Topology spread, right-sized resources (HPA sets replicas)
│       ├── hpa.yaml          # HPA autoscaling/v2, min 3 / max 10, CPU + memory
│       ├── kustomization.yaml
│       ├── limit-range.yaml  # Default and maximum container resources
│       ├── namespace.yaml    # PSS restricted enforcement labels
│       ├── network-policy.yaml  # Prod override — label-gated ingress (nginx-access: "true")
│       ├── pdb.yaml          # PodDisruptionBudget, maxUnavailable: 1
│       └── resource-quota.yaml  # ResourceQuota, sized to 12 pods
├── docs/
│   ├── setup.md              # Prerequisites and developer setup
│   ├── development.md        # Daily workflow and two-layer feedback system
│   ├── github-rulesets.md    # Branch protection on main
│   ├── gitops.md             # ArgoCD GitOps workflow
│   └── kyverno-policies.md   # Policy reference and test guide
├── .pre-commit-config.yaml   # Pre-commit hooks (Layer 1 feedback)
└── Makefile                  # Local development targets
```

## Quick Start

### Prerequisites

See [docs/setup.md](docs/setup.md) for full tool installation instructions.

Required: `kubectl`, `kustomize`, `kyverno` CLI, `kubeconform`, `pre-commit`

### Local validation (no cluster required)

```shell
# Install pre-commit hooks
make pre-commit-install

# Run all checks
make all
```

### Minikube (local cluster testing)

```shell
minikube start
minikube addons enable metrics-server

helm repo add kyverno https://kyverno.github.io/kyverno/
helm install kyverno kyverno/kyverno --version 3.5.3 -n kyverno --create-namespace

kubectl apply -f kyverno/policies/
kubectl apply -k overlays/dev
kubectl get pods -n nginx-dev
```

See [docs/development.md](docs/development.md) for the full minikube workflow.

### EKS (via ArgoCD)

Each cluster runs its own ArgoCD and gets only its own Application. Both targets show the current kubectl context and ask before applying:

```shell
make argocd-apply-dev    # with kubectl pointed at argocd-dev
make argocd-apply-prod   # with kubectl pointed at argocd-prod

# Prod never syncs by itself, including the first time
argocd app sync nginx-prod

kubectl get applications -n argocd -w
```

nginx is internal by design: it has no Ingress or load balancer. To test it from your machine, see [Reaching nginx](docs/gitops.md#reaching-nginx).

See [docs/gitops.md](docs/gitops.md) for the full GitOps workflow.

## Kyverno Policies

[argocd-eks-terraform-spacelift-config](https://github.com/fearfactor3/argocd-eks-terraform-spacelift-config) applies four ClusterPolicies to both clusters, in `Audit` mode in dev and `Enforce` mode in prod:

| Policy | Enforcement |
|---|---|
| `require-image-tag` | Blocks pods using `:latest` or untagged images |
| `require-resource-limits` | Blocks pods missing CPU or memory limits |
| `require-non-root` | Blocks pods running as root, container-level root overrides, or missing `drop: ALL` |
| `require-probes` | Blocks pods missing liveness or readiness probes |

See [docs/kyverno-policies.md](docs/kyverno-policies.md) for the full policy reference.

## CI/CD

Two-layer feedback system:

| Layer | Tool | Trigger |
|---|---|---|
| 1 — Pre-commit | file checks, yamllint, markdownlint, actionlint, zizmor, betterleaks, commit message, kustomize-build | On every local commit. PRs and pushes to `main` repeat all but the commit message and branch name checks |
| 2 — CI | pull request title, kustomize build, kubeconform, kyverno test | On every PR |

Trivy also scans the nginx image every Monday, and on PRs that change `base/deployment.yaml`.
