.DEFAULT_GOAL := help
SHELL := /bin/bash

FLUTTER ?= flutter

.PHONY: help hooks check format analyze test coverage complexity pub-get clean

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

coverage: ## Evaluate the lcov report against the coverage floors
	./scripts/coverage_gate.sh coverage/lcov.info

complexity: ## Audit cognitive complexity
	./scripts/complexity.sh

pub-get: ## Resolve dependencies
	$(FLUTTER) pub get

clean: ## Remove build artefacts
	$(FLUTTER) clean
