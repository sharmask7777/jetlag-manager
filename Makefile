.DEFAULT_GOAL := help
SHELL := /bin/bash

FLUTTER ?= flutter

.PHONY: help hooks check format analyze test coverage packages complexity gate-tests pub-get clean

help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

hooks: ## Install the git hooks (core.hooksPath=.githooks)
	git config core.hooksPath .githooks
	chmod +x .githooks/pre-commit .githooks/pre-push scripts/*.sh scripts/tests/*.sh
	@printf 'hooks installed: core.hooksPath=%s\n' "$$(git config --get core.hooksPath)"
	@printf 'bypass in an emergency with: git commit --no-verify / git push --no-verify\n'

check: ## Run every P0 gate exactly as CI does
	./scripts/check.sh

format: ## Format all Dart sources at 100 columns
	@paths="lib test tool"; \
	if [ -d packages ]; then paths="$$paths packages"; fi; \
	if [ -d integration_test ]; then paths="$$paths integration_test"; fi; \
	dart format --line-length 100 $$paths

analyze: ## Analyze with warnings-as-errors
	$(FLUTTER) analyze --fatal-infos

test: ## Run the test suite with coverage
	$(FLUTTER) test --coverage

coverage: ## Evaluate the app lcov report against the >=90% floor
	LCOV_SCOPE=root ./scripts/coverage_gate.sh coverage/lcov.info

packages: ## Analyze + test every package and enforce the >=95% engine floor
	./scripts/package_gate.sh

complexity: ## Audit cognitive complexity
	./scripts/complexity.sh

gate-tests: ## Self-tests for the coverage and package gates
	bash scripts/tests/coverage_gate_test.sh
	bash scripts/tests/package_gate_test.sh

pub-get: ## Resolve dependencies
	$(FLUTTER) pub get

clean: ## Remove build artefacts
	$(FLUTTER) clean
