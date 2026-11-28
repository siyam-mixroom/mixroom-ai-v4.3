.PHONY: up down logs test lint typecheck evals evals-conversation docs-check knowledge-check patterns-check contracts catalog dev-token sim shell migrate

up:            ## start the local stack
	@test -f .env || cp .env.example .env
	docker compose up --build -d
	@echo "gateway: http://127.0.0.1:8000/healthz   langfuse: http://127.0.0.1:3000 (dev@mixroom.ai / devpassword1)"

down:
	docker compose down

logs:
	docker compose logs -f gateway worker

test:          ## unit tests inside the image
	docker compose run --rm -T gateway pytest -q

test-local:    ## unit tests with a local uv venv (no Docker)
	uv run pytest -q

lint:
	uv run ruff check .

format:
	uv run ruff format .

typecheck:
	uv run pyright ai_agent

contracts:     ## validate contract schemas and samples
	uv run python tools/check_contracts.py
	uv run python tools/generate_client_contract.py --check

catalog:       ## regenerate Flutter identifiers from the V4 contracts
	uv run python tools/generate_client_contract.py && $(MAKE) contracts

migrate:
	docker compose run --rm -T gateway alembic upgrade head

smoke:         ## same tool-calling/structured/streaming prompt on every provider with a key (real API calls)
	docker compose run --rm -T gateway python -m ai_agent.llm.smoke

evals:         ## score the agent on outcomes in the fake DAW, on a live model (needs a provider key; not part of pytest)
	uv run python -m ai_agent.evals.agent $(ARGS)

evals-conversation: ## score help-question grounding; ARGS=--live also asks the agent on a live model
	uv run python -m ai_agent.evals.conversation $(ARGS)

docs-check:    ## chunk the manuals and confirm FAQ sections 21–27; does not write to Postgres
	uv run python -m ai_agent.docs.ingest --check

knowledge-check: ## validate skill modules, genre profiles, and curated examples; does not write
	uv run python -m ai_agent.knowledge.ingest --check

patterns-check: ## validate the pattern library and licenses; does not write
	uv run python -m ai_agent.composer.ingest_patterns --check

dev-token:     ## mint a local App-API-compatible token (SESSION_STORE=static)
	docker compose run --rm -T gateway python -m ai_agent.auth mint --sub dev-user --sid dev-session

sim:           ## run the fake DAW against the local gateway (set FAKE_DAW_TOKEN in .env)
	docker compose --profile sim run --rm fake-daw

shell:
	docker compose run --rm gateway bash
