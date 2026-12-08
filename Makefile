# Lotou: comandos do monorepo. `make` ou `make help` lista tudo.

COMPOSE ?= docker compose
# Demo pública: o Compose local mais a porta de entrada HTTPS (deploy/README.md, ADR 39).
COMPOSE_DEMO ?= $(COMPOSE) -f compose.yaml -f deploy/compose.demo.yaml
# Volumes de dados da demo. Os certificados do Caddy ficam de fora, para um reset não gastar o limite do Let's Encrypt.
DEMO_VOLUMES := postgres-data mongodb-data kafka-data redis-core-data rabbitmq-data lgtm-data
INFRA   := postgres mongodb redis-cache redis-core kafka kafka-init kafka-ui rabbitmq mailpit keycloak otel-collector lgtm

.DEFAULT_GOAL := help
.PHONY: help up infra down clean demo-config demo-up demo-down demo-seed demo-reset seed seed-vendas smoke e2e logs ps test load-opening load-contention load-show-page load-check \
	load-gate-prepare load-gate load-coupon load-consumer-lag load-render \
	test-event-service test-api-gateway test-inventory-service test-order-service test-payment-mock test-checkin-service \
	test-analytics-service test-notification-service test-web replay-analytics requeue-notifications

help: ## Lista os comandos
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_-]+:.*## / {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

up: ## Sobe o ambiente inteiro e espera ficar saudável
	$(COMPOSE) up -d --build --wait
	@echo ""
	@echo "  Loja ........ http://localhost:4200"
	@echo "  API ......... http://localhost:8080/api/v1/shows"
	@echo "  Grafana ..... http://localhost:3000   (traces: Explore > Tempo)"
	@echo "  Keycloak .... http://localhost:8180   (admin / admin)"
	@echo "  E-mails ..... http://localhost:8025   (Mailpit)"
	@echo "  RabbitMQ .... http://localhost:15672  (lotou / lotou)"
	@echo ""
	@echo "  Primeira vez? Rode 'make seed' para criar os shows fictícios."

infra: ## Sobe só a infraestrutura (bancos, Redis, Keycloak e observabilidade)
	$(COMPOSE) up -d --wait $(INFRA)

down: ## Derruba o ambiente e mantém os dados
	$(COMPOSE) down --remove-orphans

clean: ## Derruba o ambiente e apaga os dados (volumes)
	$(COMPOSE) down --volumes --remove-orphans

demo-config: ## Gera o .env e o realm da demo pública: make demo-config DOMINIO=lotou.duckdns.org
	@test -n "$(DOMINIO)" || (echo "Informe o domínio: make demo-config DOMINIO=lotou.duckdns.org" && exit 1)
	python3 deploy/gerar-configuracao.py $(DOMINIO)

demo-up: ## Sobe a demo pública (HTTPS, só as portas 80 e 443 abertas) e espera ficar saudável
	$(COMPOSE_DEMO) up -d --build --wait
	@echo ""
	@echo "  Loja ........ https://$$(grep ^APP_DOMAIN= .env | cut -d= -f2)"
	@echo "  Grafana ..... https://grafana.$$(grep ^APP_DOMAIN= .env | cut -d= -f2)"

demo-down: ## Derruba a demo e mantém os dados
	$(COMPOSE_DEMO) down --remove-orphans

demo-seed: ## Shows fictícios do dia e vendas de demonstração na demo pública (rode também por cron, uma vez por dia)
	$(COMPOSE_DEMO) run --rm --no-deps seed
	$(COMPOSE_DEMO) run --rm --no-deps seed node vendas.mjs

demo-reset: ## Apaga os dados da demo (menos os certificados HTTPS), sobe de novo e recarrega os dados fictícios
	$(COMPOSE_DEMO) down --remove-orphans
	docker volume rm $(addprefix lotou_,$(DEMO_VOLUMES)) || true
	$(MAKE) demo-up
	$(MAKE) demo-seed

seed: ## Carrega locais e shows fictícios (pode rodar mais de uma vez)
	$(COMPOSE) run --rm --no-deps seed

seed-vendas: ## Compras, cupons, cancelamentos e entradas de demonstração, pela API (depois do seed)
	$(COMPOSE) run --rm --no-deps seed node vendas.mjs

smoke: ## Confere o ambiente no ar: faz uma compra de ponta a ponta e confere os traces no Tempo
	$(COMPOSE) run --rm --no-deps smoke

# Roda no host, contra o ambiente no ar. Na primeira vez: `cd e2e && npx playwright install chromium`.
e2e: ## Ponta a ponta no navegador (Playwright): compra, cupom, cancelamento, ingresso sem internet, painel e portaria (com e sem internet)
	cd e2e && ([ node_modules/.package-lock.json -nt package-lock.json ] || npm ci) && npx playwright test

# Testes de carga (k6, dentro do Compose). ENGINE escolhe o motor de reserva do inventory.
ENGINE ?= redis
VUS ?=
DURATION ?=

load-opening: ## Carga: abertura de vendas (ENGINE=redis|postgres, VUS=2000)
	RESERVATION_ENGINE=$(ENGINE) $(COMPOSE) up -d --wait inventory-service
	-$(COMPOSE) run --rm --no-deps -e VUS=$(VUS) -e DURATION=$(DURATION) k6 run --out experimental-prometheus-rw reservation-opening.js
	@$(MAKE) --no-print-directory load-check

load-contention: ## Carga: mil compradores pelas mesmas 50 cadeiras (ENGINE=redis|postgres)
	RESERVATION_ENGINE=$(ENGINE) $(COMPOSE) up -d --wait inventory-service
	-$(COMPOSE) run --rm --no-deps -e VUS=$(VUS) k6 run --out experimental-prometheus-rw seat-contention.js
	@$(MAKE) --no-print-directory load-check

load-show-page: ## Carga: página do show com o cache ligado e desligado
	SHOW_CACHE_ENABLED=true RATE_LIMIT_ENABLED=false $(COMPOSE) up -d --wait event-service
	-$(COMPOSE) run --rm --no-deps k6 run --out experimental-prometheus-rw show-page.js
	SHOW_CACHE_ENABLED=false RATE_LIMIT_ENABLED=false $(COMPOSE) up -d --wait event-service
	-$(COMPOSE) run --rm --no-deps k6 run --out experimental-prometheus-rw show-page.js
	$(COMPOSE) up -d --wait event-service

# Portaria em duas etapas: o preparo compra os ingressos pela saga (uns 8 minutos para 30 mil) e
# serve para várias rodadas; cada rodada lê só ingressos ainda válidos. Veja load-tests/README.md.
GATE_TICKETS ?= 30000

load-gate-prepare: ## Carga: compra os ingressos do show da portaria (GATE_TICKETS=30000) e espera a cópia local
	COMPOSE="$(COMPOSE)" ./load-tests/gate.sh prepare $(GATE_TICKETS)

load-gate: ## Carga: check-ins em 10 portões com 5% de leituras repetidas (GATE_TICKETS=30000) e confere as entradas
	COMPOSE="$(COMPOSE)" ./load-tests/gate.sh run $(GATE_TICKETS)

load-coupon: ## Carga: mil compradores disputando um cupom de 100 usos, e confere os usos no banco
	-$(COMPOSE) run --rm --no-deps k6 run --out experimental-prometheus-rw coupon.js
	$(COMPOSE) exec -T postgres psql -U lotou -d orders -f /dev/stdin < load-tests/check-coupon.sql

load-consumer-lag: ## Carga: pico de pedidos com o analytics-service parado; o lag sobe e volta ao normal
	COMPOSE="$(COMPOSE)" ./load-tests/consumer-lag.sh

load-render: ## Carga: vazão da fila tickets.render com 1, 2 e 4 workers (recria o notification-service)
	COMPOSE="$(COMPOSE)" ./load-tests/render.sh

chaos: ## Experimento de caos (EXP=notificacao-fora|pagamento-recusando|estorno-falhando|pedidos-fora|portaria-sem-consumir|redis-core-reiniciado|postgres-lento|mensagem-malformada|todos)
	COMPOSE="$(COMPOSE)" node scripts/chaos.mjs $(or $(EXP),todos)

load-check: ## Confere no Postgres as invariantes de venda (tudo deve dar zero)
	@./scripts/wait-projection.sh "$(COMPOSE)"
	$(COMPOSE) exec -T postgres psql -U lotou -d inventory -f /dev/stdin < load-tests/check-invariants.sql

logs: ## Acompanha os logs de todos os serviços
	$(COMPOSE) logs -f --tail=100

ps: ## Mostra o estado dos containers
	$(COMPOSE) ps

test: test-event-service test-api-gateway test-inventory-service test-order-service test-payment-mock test-checkin-service test-analytics-service test-notification-service test-web ## Roda os testes de todos os serviços

test-event-service: ## Testes do event-service (unitários e integração com Testcontainers)
	cd services/event-service && ([ node_modules/.package-lock.json -nt package-lock.json ] || npm ci) && npm test && npm run test:e2e

test-api-gateway: ## Testes do api-gateway (inclui Keycloak real via Testcontainers)
	cd services/api-gateway && ./mvnw -B -q test

test-inventory-service: ## Testes do inventory-service (regras de lote e concorrência num Postgres real)
	cd services/inventory-service && ./mvnw -B -q test

# O checkout de ponta a ponta roda o inventory-service de verdade, a partir da imagem Docker dele.
test-order-service: ## Testes do order-service (checkout de ponta a ponta com o inventory real)
	$(COMPOSE) build inventory-service
	cd services/order-service && ./mvnw -B -q test

test-payment-mock: ## Testes do payment-mock (unitários e integração com Postgres e Kafka via Testcontainers)
	cd services/payment-mock && ([ node_modules/.package-lock.json -nt package-lock.json ] || npm ci) && npm test && npm run test:e2e

test-checkin-service: ## Testes do checkin-service (unitários e integração com Postgres, Redis e Kafka via Testcontainers)
	cd services/checkin-service && ([ node_modules/.package-lock.json -nt package-lock.json ] || npm ci) && npm test && npm run test:e2e

test-analytics-service: ## Testes do analytics-service (lint, tipos, unitários e integração com Kafka, MongoDB e Redis reais)
	cd services/analytics-service && uv sync --locked && uv run ruff check && uv run ruff format --check && uv run mypy && uv run pytest

test-notification-service: ## Testes do notification-service (lint, tipos, unitários e integração com Kafka, RabbitMQ, Redis e Mailpit reais)
	cd services/notification-service && uv sync --locked && uv run ruff check && uv run ruff format --check && uv run mypy && uv run pytest

# Reconstrói os read models do analytics a partir do começo dos tópicos, sem parar a leitura.
replay-analytics: ## Replay dos read models do analytics (roda dentro do container no ar)
	$(COMPOSE) exec analytics-service python -m analytics.replay

# Devolve as mensagens das DLQs do notification-service para uma nova rodada de tentativas.
requeue-notifications: ## Devolve as DLQs de e-mail e de PDF para a fila (roda dentro do container no ar)
	$(COMPOSE) exec notification-service python -m notification.dlq requeue

test-web: ## Testes unitários do Angular
	cd apps/web && ([ node_modules/.package-lock.json -nt package-lock.json ] || npm ci) && npm test -- --watch=false
