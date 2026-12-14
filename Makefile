# Echo — Development Commands
.PHONY: help up down build logs logs-api logs-worker test test-all lint fmt deploy db-reset db-migrate \
	db-new-migration shell worker create-key create-user set-password set-plan revoke-example-key \
	eval-llm eval-retrieval eval-stt-collect eval-stt usage runs routine-titles screenshots accessibility coverage-new

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

# --- Docker ---

up: ## Start all services
	docker compose up -d

down: ## Stop all services
	docker compose down

build: ## Rebuild Docker images
	docker compose build

logs: ## Tail all logs
	docker compose logs -f

logs-api: ## Tail API logs
	docker compose logs -f api

logs-worker: ## Tail worker logs
	docker compose logs -f worker

# --- Development ---

# Tests and tools run on the code in the folder, in the `dev` service; api and worker run
# the code built into the image (make deploy)
DEV = docker compose run --rm -T

test: ## Run the DB-free unit tests on the code in the folder
	$(DEV) dev python -m pytest tests/test_adpcm_decoder.py tests/test_temporal.py \
		tests/test_chunking.py tests/test_circuit_breaker.py -q -p no:cacheprovider --noconftest

# The tests delete data, so they run on their own database and Redis db, never on echo
TEST_ENV = -e DATABASE_URL=postgresql+asyncpg://echo:echo@postgres:5432/echo_test \
	-e REDIS_URL=redis://redis:6379/15

test-all: ## Run all tests on the code in the folder, on the echo_test database
	docker compose exec -T postgres psql -U echo -d postgres -tAc \
		"SELECT 1 FROM pg_database WHERE datname = 'echo_test'" | grep -q 1 || \
		docker compose exec -T postgres psql -U echo -d postgres -c "CREATE DATABASE echo_test"
	$(DEV) $(TEST_ENV) dev python -m alembic upgrade head
	$(DEV) $(TEST_ENV) dev python -m pytest tests/ -q -p no:cacheprovider

# The new code of each unit, held to 80% line coverage: each unit adds its files here
NEW_CODE = app/core/runs.py,app/core/request_budget.py,app/core/redaction.py,$\
	app/models/agent_run.py,app/cli/runs.py
# Coverage data stays in the container, never in the working tree
COVERAGE_ENV = -e COVERAGE_FILE=/tmp/.coverage-echo

coverage-new: ## Line coverage of the new code (NEW_CODE), at least 80%; runs the whole suite
	docker compose exec -T postgres psql -U echo -d postgres -tAc \
		"SELECT 1 FROM pg_database WHERE datname = 'echo_test'" | grep -q 1 || \
		docker compose exec -T postgres psql -U echo -d postgres -c "CREATE DATABASE echo_test"
	$(DEV) $(TEST_ENV) dev python -m alembic upgrade head
	$(DEV) $(TEST_ENV) $(COVERAGE_ENV) dev sh -c 'python -m pytest tests/ -q \
		-p no:cacheprovider --cov=app --cov-report=; tests=$$?; \
		python -m coverage report -m --include="$(NEW_CODE)" --fail-under=80 && exit $$tests'

reembed-voices: ## After a voice model change (migration 049): new fingerprints from the kept audio
	docker compose exec -T worker python -m app.cli.reembed_voices

usage: ## What a day of Echo costs, per user and kind of work: make usage [DAYS=7]
	docker compose exec -T api python -m app.cli.usage --days "$(or $(DAYS),7)"

FLUTTER = docker run --rm -v "$(CURDIR)/mobile":/app -w /app -v echo-pub-cache:/root/.pub-cache ghcr.io/cirruslabs/flutter:stable

screenshots: ## Every screen the tests show, iPhone-sized, light/dark/large text, in mobile/build/screenshots/
	$(FLUTTER) sh -c "flutter pub get >/dev/null && rm -rf build/screenshots && flutter test --dart-define=SCREENSHOTS=true test/screens"

accessibility: ## Flutter's accessibility guidelines (44 pt taps, labels, contrast) on the same screens, printed
	$(FLUTTER) sh -c "flutter pub get >/dev/null && flutter test --dart-define=A11Y=true test/screens 2>&1 | grep '^\[a11y'"

routine-titles: ## Once: a title for the routines made before they had one
	docker compose exec -T api python -m app.cli.routine_titles

# USER is also the shell's login name: only a USER=... given to make selects a user
runs: ## Tracked runs: make runs CID=<correlation id>, or make runs USER=<email or id> [LAST=10]
	docker compose exec -T api python -m app.cli.runs \
		$(if $(CID),--cid "$(CID)") \
		$(if $(filter command line,$(origin USER)),--user "$(USER)") \
		--last "$(or $(LAST),10)"

eval-llm: ## Evaluate an LLM (real API calls): make eval-llm MODEL=gpt-6-luna EFFORT=none SUITE=all
	$(DEV) dev python -m evals.llm --model "$(MODEL)" --suite "$(or $(SUITE),all)" \
		--reasoning-effort "$(EFFORT)" --api "$(or $(API),chat)"

eval-retrieval: ## Does memory search find the right conversation (real embedding calls): make eval-retrieval
	$(DEV) dev python -m evals.retrieval $(if $(ONLY),--only "$(ONLY)") $(if $(MINE),--mine "$(MINE)")

eval-stt-collect: ## Save transcribed clips for the STT comparison (git-ignored); CORRECTED=1: only lines corrected in the app
	$(DEV) dev python -m evals.stt collect --limit "$(or $(LIMIT),50)" $(if $(CORRECTED),--corrected)

eval-stt: ## Compare STT services: make eval-stt PROVIDERS=deepgram:nova-3,openai:gpt-transcribe
	$(DEV) dev python -m evals.stt run --providers "$(PROVIDERS)"

lint: ## Run ruff linter on the code in the folder
	$(DEV) dev python -m ruff check app/ tests/ evals/

fmt: ## Auto-format the code in the folder with ruff
	$(DEV) dev python -m ruff format app/ tests/ evals/
	$(DEV) dev python -m ruff check --fix app/ tests/ evals/

# --- Deploy ---

deploy: ## Full deploy: build, migrate, restart (idempotent, always safe)
	bash scripts/deploy.sh

web: ## Build the app for the browser and publish it at /app (each build in its own folder, past Cloudflare's cache)
	bash scripts/web-release.sh

firmware-release: ## Build the wearable firmware and publish it for the app: make firmware-release NOTES="..."
	bash scripts/firmware-release.sh "$(NOTES)"

# --- Database ---

db-reset: ## Drop and recreate database schema (DESTRUCTIVE)
	docker compose exec -T postgres psql -U echo -d echo -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"
	docker compose exec api python -m alembic upgrade head

db-migrate: ## Run pending Alembic migrations (idempotent)
	docker compose exec api python -m alembic upgrade head

backup: ## Dump the database now into ./backups and prove the dump by restoring it
	docker compose exec -T backup sh /backup.sh once

db-new-migration: ## Generate a new migration (usage: make db-new-migration MSG="add xyz")
	docker compose run --rm dev python -m alembic revision --autogenerate -m "$(MSG)"

# --- Utilities ---

shell: ## Open a shell in the API container
	docker compose exec api bash

worker: ## Restart the worker
	docker compose restart worker

create-key: ## Create an API key and print it once (random unless KEY=... is given)
	@KEY="$${KEY:-$$(openssl rand -hex 32)}"; \
	docker compose exec -T postgres psql -U echo -d echo -q -c "INSERT INTO api_keys (user_id, key_hash, name) VALUES ('a0000000-0000-0000-0000-000000000001', encode(sha256('$$KEY'::bytea), 'hex'), 'key-$$(date +%Y%m%d-%H%M%S)') ON CONFLICT DO NOTHING;" && \
	echo "API key (shown only now): $$KEY"

create-user: ## Create an account (asks the password): make create-user EMAIL=you@example.com [NEW=1 for another person]
	@if [ -n "$(NEW)" ]; then \
		docker compose exec api python -m app.cli.users create --email "$(EMAIL)"; \
	else \
		docker compose exec api python -m app.cli.users create --email "$(EMAIL)" --user-id "$${USER_ID:-a0000000-0000-0000-0000-000000000001}"; \
	fi

set-password: ## Set an account's password (asks it, and whether to sign out every device): make set-password EMAIL=you@example.com
	docker compose exec api python -m app.cli.users set-password --email "$(EMAIL)"

set-plan: ## Set an account's plan (free, plus, unlimited); a raised plan transcribes waiting speech: make set-plan EMAIL=you@example.com PLAN=plus
	docker compose exec -T api python -m app.cli.users set-plan --email "$(EMAIL)" --plan "$(PLAN)"

revoke-example-key: ## Delete the README's example key 'my-secret-key' (publicly known)
	docker compose exec -T postgres psql -U echo -d echo -c "DELETE FROM api_keys WHERE key_hash = encode(sha256('my-secret-key'::bytea), 'hex');"
