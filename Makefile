# frozen_string_literal: true

# On the host, every target re-runs inside the `dev` compose service; below `else` is the in-container Makefile.
ifeq ($(wildcard /.dockerenv /run/.containerenv),)
.DEFAULT_GOAL := help
# A linked worktree's .git file points into the main checkout's .git; mount that at its host path so git works in the container.
GIT_COMMON_DIR := $(shell git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
GIT_MOUNT = $(if $(filter-out $(CURDIR)/.git,$(GIT_COMMON_DIR)),-v $(GIT_COMMON_DIR):$(GIT_COMMON_DIR))
DEV_RUN = docker compose -f docker-compose.dev.yml run --rm $(GIT_MOUNT) $(if $(CI),-T) $(if $(filter dev%,$(MAKECMDGOALS)),--service-ports) $(if $(filter mutant%,$(MAKECMDGOALS)),-e SUBJECT -e MUTANT_JOBS) dev

# Compose reuses an existing image, so stop when its Ruby differs from the Dockerfile's.
%:
	@docker info >/dev/null 2>&1 || { echo "Docker is not running. Start Docker Desktop, OrbStack, Colima or Podman." >&2; exit 1; }
	@tag=$$(sed -n 's/^FROM ruby:\([^@ ]*\).*/\1/p' Dockerfile); \
	have=$$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' html2rss/web:dev 2>/dev/null | sed -n 's/^RUBY_VERSION=//p'); \
	[ -z "$$have" ] || case "$$tag" in "$$have"|"$$have"-*) ;; *) \
		echo "The dev image has Ruby $$have, but the Dockerfile uses ruby:$$tag. Run 'make reset', then 'make $@' again." >&2; exit 1;; esac
	@$(DEV_RUN) make $@

reset: ## Drop the dev containers, volumes (bundle cache) and image; the next make call builds the image again
	docker compose -f docker-compose.dev.yml down -v --rmi all
else
.PHONY: help test lint lint-js lint-ruby lintfix lintfix-js lintfix-ruby setup dev clean frontend-setup check-frontend quick-check ready ci-ready yard-verify-public-docs openapi openapi-verify openapi-client openapi-client-verify openapi-lint openapi-lint-redocly openapi-lint-spectral openai-lint-spectral test-frontend-e2e lint-css-primitives frontend-audit mutant-test mutant

RUBOCOP_FLAGS ?= --cache false

# Default target
help: ## Show this help message
	@echo "html2rss-web Development Commands"
	@echo "================================="
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-15s\033[0m %s\n", $$1, $$2}'

setup: ## Full development setup
	@echo "Setting up development environment..."
	bundle install
	@if [ ! -f .env ]; then \
		cp .env.example .env 2>/dev/null || echo "RACK_ENV=development" > .env; \
		echo "Created .env file"; \
	fi
	@echo "Setting up frontend..."
	@cd frontend && CI=1 pnpm install --frozen-lockfile
	@echo "Setup complete!"

dev: ## Start development server with live reload
	@echo "Starting html2rss-web development environment..."
	@bin/dev

dev-ruby: ## Start Ruby server only
	@bin/dev-ruby

dev-frontend: ## Start frontend dev server only
	@cd frontend && pnpm run dev

test: ## Run all tests (Ruby + Frontend)
	bundle exec rspec
	@cd frontend && pnpm run test:ci

test-ruby: ## Run Ruby tests only
	bundle exec rspec

test-frontend: ## Run frontend tests only
	@cd frontend && pnpm run test:ci

test-frontend-unit: ## Run frontend unit tests only
	@cd frontend && pnpm run test:unit

test-frontend-contract: ## Run frontend contract tests only
	@cd frontend && pnpm run test:contract

test-frontend-e2e: ## Run frontend Playwright smoke tests
	@cd frontend && pnpm run test:e2e

check-frontend: ## Run frontend typecheck, format, and test checks
	$(MAKE) lint-js
	$(MAKE) test-frontend


lint: lint-ruby lint-js ## Run all linters (Ruby + Frontend) - errors when issues found
	@echo "All linting complete!"

lint-ruby: ## Run Ruby linter (RuboCop) - errors when issues found
	@echo "Running RuboCop linting..."
	bundle exec rubocop $(RUBOCOP_FLAGS)
	@echo "Running Reek code-smell check..."
	bundle exec reek .
	@echo "Running Zeitwerk eager-load check..."
	bundle exec rake zeitwerk:verify
	@echo "Running YARD public-method docs check..."
	bundle exec rake yard:verify_public_docs
	bundle exec yard doc --fail-on-warning --no-output
	@echo "Ruby linting complete!"

lint-js: ## Run JavaScript/Frontend linting (TypeScript + ESLint + Stylelint + Prettier) - errors when issues found
	@echo "Running TypeScript typecheck..."
	@cd frontend && pnpm run typecheck
	@echo "Running ESLint..."
	@cd frontend && pnpm run lint
	@echo "Running Stylelint..."
	@cd frontend && pnpm exec stylelint "../public/shared-ui.css" "**/*.css"
	@$(MAKE) lint-css-primitives
	@echo "Running Prettier format check..."
	@cd frontend && pnpm run format:check
	@echo "JavaScript linting complete!"

lint-css-primitives: ## Fail if app CSS redefines shared primitives or reintroduces banned tokens
	@echo "Checking CSS primitive ownership..."
	@bundle exec ruby bin/lint-css-primitives

lintfix: lintfix-ruby lintfix-js ## Auto-fix all linting issues (Ruby + Frontend)
	@echo "All lintfix complete!"

lintfix-ruby: ## Auto-fix Ruby linting issues
	@echo "Running RuboCop auto-correct..."
	-bundle exec rubocop --auto-correct
	@echo "Ruby lintfix complete!"

lintfix-js: ## Auto-fix JavaScript/Frontend linting issues
	@echo "Running ESLint auto-fix..."
	@cd frontend && pnpm run lint:fix
	@echo "Running Prettier formatting..."
	@cd frontend && pnpm run format
	@echo "JavaScript lintfix complete!"

quick-check: ## Fast local checks (Ruby lint/docs + frontend format/typecheck)
	@echo "Running quick checks..."
	$(MAKE) lint-ruby
	$(MAKE) lint-js
	@echo "Quick checks complete!"

ready: ## Pre-commit gate (quick checks + frontend unit/contract tests + RSpec + OpenAPI verify)
	@echo "Running pre-commit checks..."
	$(MAKE) quick-check
	$(MAKE) test-frontend
	bundle exec rspec
	$(MAKE) openapi-verify
	@echo "Pre-commit checks complete!"

mutant-test: ## Run the suite through mutant's test runner
	bundle exec mutant test

mutant: ## Run mutation analysis for SUBJECT (e.g. SUBJECT='Html2rss::Web::FeedToken*')
	bundle exec mutant run --jobs $${MUTANT_JOBS:-2} $${SUBJECT:+"$$SUBJECT"}

ci-ready: ## CI parity gate (ready + frontend e2e smoke)
	@echo "Running CI parity checks..."
	$(MAKE) ready
	$(MAKE) test-frontend-e2e
	@echo "CI parity checks complete!"

yard-verify-public-docs: ## Verify essential YARD docs for all public methods in app/
	bundle exec rake yard:verify_public_docs

openapi: ## Regenerate public/openapi.yaml from request specs
	bundle exec rake openapi:generate

openapi-verify: ## Regenerate OpenAPI and fail if public/openapi.yaml or frontend client is stale
	bundle exec rake openapi:verify
	$(MAKE) openapi-client-verify

openapi-client: ## Generate frontend OpenAPI client/types from public/openapi.yaml
	@cd frontend && pnpm run openapi:generate

openapi-client-verify: ## Generate frontend OpenAPI client and fail if generated files are stale
	@cd frontend && pnpm run openapi:verify

openapi-lint: openapi-lint-redocly openapi-lint-spectral ## Lint public/openapi.yaml with Redocly and Spectral

openapi-lint-redocly: ## Lint OpenAPI using Redocly recommended rules
	npx --yes @redocly/cli lint --config .redocly.yaml public/openapi.yaml

openapi-lint-spectral: ## Lint OpenAPI using Spectral OAS rules
	npx --yes @stoplight/spectral-cli lint --ruleset .spectral.yaml public/openapi.yaml

openai-lint-spectral: openapi-lint-spectral ## Alias for openapi-lint-spectral

clean: ## Clean temporary files
	@rm -rf coverage/
	@cd frontend && rm -rf dist/ node_modules/
	@echo "Clean complete!"

frontend-audit: ## Fail on moderate+ advisories in the pnpm lockfile
	@cd frontend && pnpm audit --audit-level=moderate

frontend-setup: ## Setup frontend dependencies
	@echo "Setting up frontend dependencies..."
	@cd frontend && CI=1 pnpm install --frozen-lockfile
	@echo "Frontend setup complete!"

endif
