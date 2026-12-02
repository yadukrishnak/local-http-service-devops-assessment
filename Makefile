# Everything an operator needs, in one place.
#
# Requires GNU make, Docker, and the Docker Compose v2 plugin.
# On Windows, run these from WSL or Git Bash.

COMPOSE   := docker compose
SERVICE   := api
CONTAINER := local-http-service
BASE_URL  ?= http://localhost:8000

.DEFAULT_GOAL := help
.PHONY: help up down logs status test restart clean verify health crash-test

help: ## Show the available commands
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  make %-12s %s\n", $$1, $$2}'

up: ## Build the image and start the service, then wait for healthy
	$(COMPOSE) up -d --build
	@echo "Waiting for the container to report healthy..."
	@for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 \
	          21 22 23 24 25 26 27 28 29 30; do \
		status=$$(docker inspect --format='{{.State.Health.Status}}' $(CONTAINER) 2>/dev/null || echo starting); \
		if [ "$$status" = "healthy" ]; then \
			echo "healthy (after $$i checks)"; \
			echo "Try: curl http://localhost:8000/health"; \
			exit 0; \
		fi; \
		sleep 2; \
	done; \
	echo "Not healthy within 60s. Run: make logs"; \
	exit 1

down: ## Stop and remove the container and network
	$(COMPOSE) down

logs: ## Follow the application logs
	$(COMPOSE) logs -f $(SERVICE)

status: ## Show container state, including health and restart count
	@$(COMPOSE) ps
	@echo
	@docker inspect \
		--format='health: {{.State.Health.Status}}   running: {{.State.Running}}   restarts: {{.RestartCount}}   startedAt: {{.State.StartedAt}}' \
		$(CONTAINER) 2>/dev/null || echo "container not running"

test: ## Run the automated tests inside the image test stage
	docker build --target test -t local-http-service:test .
	docker run --rm local-http-service:test

health: ## Call the health endpoint from the host
	@curl -fsS $(BASE_URL)/health && echo

verify: ## Call both endpoints from the host
	@echo "GET /health"; curl -fsS $(BASE_URL)/health; echo
	@echo "GET /";       curl -fsS $(BASE_URL)/;       echo

crash-test: ## Kill the app process and show the container come back by itself
	@bash scripts/crash-test.sh

restart: ## Restart the running service
	$(COMPOSE) restart $(SERVICE)

clean: ## Remove the container, volumes, and this project's images
	-$(COMPOSE) down -v --remove-orphans
	-docker image rm local-http-service:1.0.0 2>/dev/null || true
	-docker image rm local-http-service:test 2>/dev/null || true
	@echo "cleaned"
