# GitHub Rulesets

This repository uses one GitHub Ruleset to protect `main`.
Rulesets are configured via the GitHub API and documented here for auditability.

## main-branch-protection

**Target:** `refs/heads/main`
**Enforcement:** Active

| Rule | Setting |
| --- | --- |
| Block deletion | Enabled |
| Block force pushes | Enabled (non-fast-forward) |
| Require linear history | Enabled — the repository allows squash merging only |
| Require pull request | Enabled, with no approvals required (single maintainer) |
| Require status checks | All 5 checks must pass; branch must be up to date |

### Required Status Checks

All of the following must be green before a PR can merge:

| Check | Workflow | What it validates |
| --- | --- | --- |
| `Schema Validation (dev)` | `validate.yaml` | kubeconform K8s 1.32 schema — dev overlay, `argocd/` and `kyverno/policies/` |
| `Schema Validation (prod)` | `validate.yaml` | kubeconform K8s 1.32 schema — prod overlay, `argocd/` and `kyverno/policies/` |
| `Kyverno Policy Tests` | `validate.yaml` | kyverno CLI policy test suite |
| `pre-commit / Pre-commit` | `lint.yml` | pre-commit hooks on the changed files: yamllint, markdownlint, actionlint, zizmor, betterleaks, kustomize build |
| `title / Title` | `pr-title.yml` | pull request title: type, scope and length |

### Why These Rules

- **Linear history** keeps `git log` readable and makes bisect/revert straightforward
- **Status checks + up-to-date branch** prevents a situation where a PR passes CI on a
  stale base but the merged result would fail

## Repository Settings

These are repository settings, not part of the ruleset:

- Squash merging is the only merge method.
- The squash commit takes the pull request title, which `title / Title` checks. GitHub's default uses the commit message instead when a pull request has one commit.
- GitHub deletes the branch after the merge.
- Dependabot alerts are on, because Renovate uses them to find security fixes for GitHub Actions. Dependabot security updates are off, because Renovate opens those pull requests.

## Bypass Actors

Repository **Admins** can bypass the ruleset (`bypass_mode: always`). This allows
emergency hotfixes to land without waiting for CI when necessary.

All other users — including maintainers — are subject to the full ruleset.

## Re-applying Rulesets

If rulesets need to be recreated (e.g. after a repo transfer), use the GitHub API:

```shell
# List current rulesets
gh api repos/fearfactor3/nginx-kustomize-example/rulesets

# View ruleset detail
gh api repos/fearfactor3/nginx-kustomize-example/rulesets/<id>
```

The ruleset configuration is captured in this document. Recreate via the GitHub UI
or API using the settings above.
