.DEFAULT_GOAL := help

KUSTOMIZE           ?= kustomize
KYVERNO             ?= kyverno
KUBECONFORM         ?= kubeconform
KUBECTL             ?= kubectl
K8S_VERSION         ?= 1.32.0
KYVERNO_VERSION     ?= v1.15.3
KUBECONFORM_VERSION ?= v0.8.0
KUSTOMIZE_VERSION   ?= 5.8.3
INSTALL_DIR         ?= /usr/local/bin
# ArgoCD and Kyverno schemas. Keep the same as in validate.yaml.
CRD_SCHEMAS         ?= https://raw.githubusercontent.com/datreeio/CRDs-catalog/30883252474b5f2f5eba6a187d7bdc40da0678da/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json

.PHONY: all lint build validate test \
        argocd-apply-dev argocd-apply-prod \
        apply-dev apply-prod diff-dev diff-prod \
        check-context install-tools \
        pre-commit-install pre-commit help

## ── Validation ──────────────────────────────────────────────────────────────

all: lint build validate test ## Run all checks (lint → build → validate → test)

lint: ## Run every pre-commit hook on all files
	SKIP=no-commit-to-branch pre-commit run --all-files

build: ## Render both overlays with kustomize (validates structure)
	@$(KUSTOMIZE) build overlays/dev  > /dev/null
	@$(KUSTOMIZE) build overlays/prod > /dev/null

validate: ## Schema validation against K8s $(K8S_VERSION) via kubeconform
	$(KUSTOMIZE) build overlays/dev  | $(KUBECONFORM) -strict -summary -kubernetes-version $(K8S_VERSION) -schema-location default
	$(KUSTOMIZE) build overlays/prod | $(KUBECONFORM) -strict -summary -kubernetes-version $(K8S_VERSION) -schema-location default
	$(KUBECONFORM) -strict -summary -schema-location '$(CRD_SCHEMAS)' argocd kyverno/policies

test: ## Kyverno CLI policy tests — expect 14 passed, 0 failed
	@command -v $(KYVERNO) > /dev/null || { echo "error: kyverno not found (run make install-tools)"; exit 1; }
	@out=$$($(KYVERNO) test kyverno/tests/ --detailed-results 2>&1); rc=$$?; echo "$$out"; \
	if echo "$$out" | grep -qE 'Excluded|got error'; then \
		echo "error: a policy rule was skipped or errored instead of being evaluated"; exit 1; \
	fi; \
	exit $$rc

## ── Cluster bootstrap (one-time) ─────────────────────────────────────────────

argocd-apply-dev: check-context ## Register the dev Application (run against the dev cluster)
	$(KUBECTL) apply -f argocd/project.yaml
	$(KUBECTL) apply -f argocd/app-dev.yaml

argocd-apply-prod: check-context ## Register the prod Application (run against the prod cluster)
	$(KUBECTL) apply -f argocd/project.yaml
	$(KUBECTL) apply -f argocd/app-prod.yaml

## ── Per-environment operations ───────────────────────────────────────────────

apply-dev: check-context ## Apply dev overlay — confirms kubectl context first
	$(KUBECTL) apply -k overlays/dev

apply-prod: check-context ## Apply prod overlay — confirms kubectl context first
	$(KUBECTL) apply -k overlays/prod

diff-dev: ## Show diff for dev overlay vs current cluster state
	$(KUBECTL) diff -k overlays/dev

diff-prod: ## Show diff for prod overlay vs current cluster state
	$(KUBECTL) diff -k overlays/prod

check-context:
	@echo "Current context: $$($(KUBECTL) config current-context)"
	@printf "Apply to this cluster? [y/N] " && read ans && [ "$${ans}" = "y" ]

## ── Local setup ──────────────────────────────────────────────────────────────

install-tools: ## Install kyverno CLI and kubeconform (Linux/macOS), checksum-verified
	@set -e; sums="$(CURDIR)/.github/tool-checksums.txt"; cd "$$(mktemp -d)"; \
	os=$$(uname -s | tr '[:upper:]' '[:lower:]'); \
	arch=$$(uname -m | sed 's/aarch64/arm64/'); goarch=$$(echo "$$arch" | sed 's/x86_64/amd64/'); \
	kyv="kyverno-cli_$(KYVERNO_VERSION)_$${os}_$${arch}.tar.gz"; kc="kubeconform-$${os}-$${goarch}.tar.gz"; \
	curl -fsSLO "https://github.com/kyverno/kyverno/releases/download/$(KYVERNO_VERSION)/$$kyv"; \
	curl -fsSLO "https://github.com/yannh/kubeconform/releases/download/$(KUBECONFORM_VERSION)/$$kc"; \
	for f in "$$kyv" "$$kc"; do grep -F "  $$f" "$$sums" | shasum -a 256 -c -; done; \
	tar -xzf "$$kyv" -C "$(INSTALL_DIR)" kyverno; \
	tar -xzf "$$kc" -C "$(INSTALL_DIR)" kubeconform

pre-commit-install: ## Install pre-commit hooks into .git/hooks
	pre-commit install --install-hooks

pre-commit: ## Run the pre-commit hooks on staged files
	pre-commit run

## ── Help ─────────────────────────────────────────────────────────────────────

help: ## Show this help message
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  %-20s %s\n", $$1, $$2}'
