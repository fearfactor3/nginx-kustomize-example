# Development

Daily workflow for contributing to this repository.

## Two-Layer Feedback System

Changes are validated at two points before reaching the cluster:

| Layer | Tool | When | What it checks |
| --- | --- | --- | --- |
| 1 — Pre-commit | file checks, yamllint, markdownlint, actionlint, zizmor, betterleaks, commit message, kustomize-build | Every local commit, and again on PRs and `main` (`lint.yml`) | File syntax, YAML style, workflow security, secrets, Markdown style, commit message format, overlay renders |
| 2 — CI | pull request title, kustomize build, kubeconform, kyverno test | Every PR | Title format, schema, Kyverno policy correctness |

`image-scan.yml` also scans the nginx image with Trivy every Monday, and on PRs that change `base/deployment.yaml`. The scan is shared from `github-configurations`, and fails on high or critical vulnerabilities that have a fix. To solve one, move to a newer image tag in `base/deployment.yaml`.

Fix failures at the lowest layer first. CI repeats the pre-commit hooks, except the commit message and branch name checks, which run only on your machine.

Most hooks and their rules come from the shared `standard` and `kustomize` hooks in [github-configurations](https://github.com/fearfactor3/github-configurations). `.pre-commit-config.yaml` turns them on and adds the commit scopes that this repository allows. To skip a single check, use its own name, such as `SKIP=yamllint git commit`.

## Local Validation

Run all checks locally before pushing:

```shell
make all
```

Or individually:

```shell
make lint      # every pre-commit hook on all files
make build     # kustomize build for dev + prod overlays
make validate  # kubeconform schemas: both overlays (K8s 1.32), argocd/ and kyverno/policies/
make test      # kyverno CLI policy tests — expect 14 passed, 0 failed
```

## Minikube Workflow

Test against a real Kubernetes cluster before pushing:

```shell
# 1. Start cluster with metrics-server (required for HPA)
minikube start
minikube addons enable metrics-server

# 2. Install Kyverno (pinned to match EKS clusters)
helm repo add kyverno https://kyverno.github.io/kyverno/
helm install kyverno kyverno/kyverno --version 3.5.3 -n kyverno --create-namespace

# 3. Apply Kyverno ClusterPolicies (minikube only, Terraform applies them on EKS)
kubectl apply -f kyverno/policies/

# 4. Deploy and verify
kubectl apply -k overlays/dev
kubectl get pods -n nginx-dev

# 5. Confirm Kyverno blocks each violation. The fixtures name the nginx-dev
#    namespace, where Pod Security would reject them before Kyverno does, so
#    drop the namespace and send them to default.
for f in kyverno/tests/resources/fail-*.yaml; do
  sed '/^  namespace:/d' "$f" | kubectl apply -n default --dry-run=server -f -
done
# Expected for each: admission webhook "validate.kyverno.svc-fail" denied the request

# 6. Test prod overlay (HPA, PDB, topology spread, ResourceQuota)
kubectl apply -k overlays/prod
kubectl get hpa,pdb -n nginx-prod
kubectl get resourcequota -n nginx-prod
```

## Tuning Resource Requests

After 7+ days of production traffic, review the Prometheus metrics to validate the resource requests defined in `overlays/prod/deployment.yaml`. When adjusting:

- Update `requests` and `limits` in `overlays/prod/deployment.yaml`
- Update `overlays/prod/resource-quota.yaml` and `overlays/prod/limit-range.yaml` in lockstep (quota is sized to `(maxReplicas + 2) × resources`, to leave room for rolling updates)

## Commit Message Format

Commits must follow the [Conventional Commits](https://www.conventionalcommits.org/) format:

```text
type(scope): short description
```

Enforced by the `conventional-pre-commit` hook at `commit-msg` time. The scope is required. `pr-title.yml` checks pull request titles against the same types and scopes, with a limit of 72 characters. If you change the scopes, change them in both `.pre-commit-config.yaml` and `pr-title.yml`.

**Allowed types:** `fix`, `feat`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `chore`, `ci`, `revert`

**Allowed scopes:** `base`, `overlays`, `kyverno`, `argocd`, `ci`, `deps`, `docs`

Examples:

```text
feat(base): add startupProbe to nginx deployment
fix(overlays): right-size prod CPU and memory requests
feat(kyverno): add ephemeralContainers to require-non-root foreach
chore(ci): pin kyverno CLI to v1.15.3
docs(docs): update repository structure tree
```

## Branch Strategy

- Name branches `<type>/<description>`, such as `fix/policy-enforcement`, with a type from the list above
- Open a PR against `main`
- `main` is protected — the `no-commit-to-branch` pre-commit hook blocks commits to it and to branches with other names
- All CI checks must pass before merge
- PRs are squash merged with the PR title as the commit title, and GitHub then deletes the branch
- Update `README.md` and `docs/` in the same PR as the change they describe
- Merging to `main` automatically syncs **dev only** — prod requires a manual `argocd app sync nginx-prod`
