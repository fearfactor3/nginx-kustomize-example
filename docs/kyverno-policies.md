# Kyverno Policies

Reference for the four ClusterPolicies in this repository.

> **Source of truth:** `stacks/kyverno/policies/` in
> [argocd-eks-terraform-spacelift-config](https://github.com/fearfactor3/argocd-eks-terraform-spacelift-config).
> Terraform applies the policies to both clusters via Spacelift, in `Audit` mode in
> dev and `Enforce` mode in prod. The copies in `kyverno/policies/` here are for
> tests and minikube only. Never apply them to EKS, because the next Terraform run
> would revert them.

## Policy Overview

All policies target `Pod` resources. Targeting Pods (rather than Deployments) ensures enforcement across all workload types — Deployments, DaemonSets, StatefulSets, Jobs, and manual pod creation. Pods in `kube-system`, `kube-public`, `kyverno` and `argocd` are exempt.

Terraform also installs the upstream `kyverno-policies` chart in `Audit` mode on both clusters. This page does not cover those policies.

Most `foreach` rules cover `containers`, `initContainers`, and `ephemeralContainers`, preventing policy bypass via `kubectl debug`. There are two exceptions, because Kubernetes does not allow probes or resources on ephemeral containers: `require-probes` targets `containers` only, and `require-resource-limits` targets `containers` and `initContainers`.

| Policy | File | What it enforces |
| --- | --- | --- |
| `require-image-tag` | `require-image-tag.yaml` | Images must have a specific tag (not `:latest`, not untagged) |
| `require-resource-limits` | `require-resource-limits.yaml` | All containers must define CPU and memory limits |
| `require-non-root` | `require-non-root.yaml` | Pod-level `runAsNonRoot: true`; no container-level root override; `drop: [ALL]` on every container |
| `require-probes` | `require-probes.yaml` | All containers must define `livenessProbe` and `readinessProbe` |

## Why nginx/nginx-unprivileged

The standard `nginx` Docker image runs as `root` (uid 0) and binds to port 80. `require-non-root` makes every pod set `runAsNonRoot: true`, and Kubernetes refuses to start a root image with that setting.

`nginx/nginx-unprivileged` is the rootless variant maintained by NGINX:

| | `nginx` | `nginx/nginx-unprivileged` |
| --- | --- | --- |
| User | root (uid 0) | nginx (uid 101) |
| Port | 80 | 8080 |
| Starts with `runAsNonRoot: true` | No | Yes |

This repository uses `nginx/nginx-unprivileged:1.30.9`. The `containerPort` and all probes target port `8080`. The Service `port: 80` is unchanged — only `targetPort` points to `8080`.

## Policy Details

### require-image-tag

Denies pods where any container uses `:latest` or has no tag at all.

Violation example:

```yaml
image: nginx/nginx-unprivileged:latest  # denied
image: nginx/nginx-unprivileged         # denied (no tag)
image: nginx/nginx-unprivileged:1.30.9  # allowed
```

Known gap: the rule only looks for a colon, so an untagged image from a registry with a port, such as `localhost:5000/nginx`, is allowed.

### require-resource-limits

Denies pods where any container is missing `resources.limits.cpu` or `resources.limits.memory`.

Violation example:

```yaml
containers:
  - name: nginx
    image: nginx/nginx-unprivileged:1.30.9
    # no resources block — denied
```

### require-non-root

Three rules:

1. `require-run-as-non-root` — pod-level `securityContext.runAsNonRoot` must be `true`
2. `deny-container-run-as-root` — no container may set `runAsNonRoot: false` or `runAsUser: 0` at the container level (prevents pod-level bypass)
3. `require-drop-all` — every container's `securityContext.capabilities.drop` must include `ALL`

Rules 2 and 3 iterate `containers + initContainers + ephemeralContainers`.

Violation examples:

```yaml
# Rule 1 — pod-level non-root not set
spec:
  securityContext:
    runAsNonRoot: false   # denied

# Rule 2 — container-level override bypasses pod-level check
spec:
  securityContext:
    runAsNonRoot: true    # passes rule 1...
  containers:
    - securityContext:
        runAsUser: 0      # ...but denied by rule 2

# Rule 3 — capabilities not dropped
  containers:
    - securityContext:
        capabilities:
          drop: []        # denied
```

### require-probes

Two rules: `require-liveness-probe` and `require-readiness-probe`. Both must be present on every container.

Known limitation: the rules also apply to Job pods, which normally have no probes, so `Enforce` mode blocks most Jobs.

## Running the Test Suite

```shell
kyverno test kyverno/tests/
# or
make test
```

Expected output:

```text
Test Summary: 14 tests passed and 0 tests failed
```

Kyverno counts skipped and errored rules as passed. `make test` and CI therefore also fail if the results contain `Excluded` or `got error`.

## Adding a New Policy

1. Create the `ClusterPolicy`, targeting `Pod`, in `stacks/kyverno/policies/` in
   `argocd-eks-terraform-spacelift-config`, with its tests in `stacks/kyverno/tests/`
2. Copy the policy to `kyverno/policies/` here, with `validationFailureAction: Enforce`
3. Add a failing test fixture to `kyverno/tests/resources/fail-<violation>.yaml`
4. Update `kyverno/tests/kyverno-test.yaml` with the expected result
5. Run `make test` locally to validate before opening a PR

Dev runs in `Audit` mode, so check the violations there before the policy reaches prod.
