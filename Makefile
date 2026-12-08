-include .env

SECRETS     := POSTGRES_PASSWORD NEXTAUTH_SECRET SALT ENCRYPTION_KEY CLICKHOUSE_PASSWORD REDIS_AUTH MINIO_ROOT_PASSWORD
SK_SECRETS  := LITELLM_MASTER_KEY LITELLM_SALT_KEY
MODEL       ?= qwen3-1.7b
PROMPT      ?= Explique o que é um API gateway em 2 frases.

.PHONY: help env up down ps logs litellm-reload ollama-check smoke reset

help:
	@echo "make env            cria o .env com segredos aleatórios"
	@echo "make up             sobe todos os serviços"
	@echo "make down           para os serviços (mantém os dados)"
	@echo "make ps             estado dos containers"
	@echo "make logs s=litellm logs de um serviço (sem s=, todos)"
	@echo "make litellm-reload recria o LiteLLM para ler .env e config.yaml de novo"
	@echo "make ollama-check   confere se o Ollama responde no host"
	@echo "make smoke          chama o LiteLLM (MODEL=qwen3-1.7b-thinking para comparar)"
	@echo "make reset          apaga containers E volumes (todos os dados)"

env:
	@test ! -f .env || { echo ".env já existe; apague-o antes se quiser gerar outro."; exit 1; }
	@cp .env.example .env
	@for key in $(SECRETS); do \
		sed -i '' "s|^$$key=.*|$$key=$$(openssl rand -hex 32)|" .env; \
	done
	@for key in $(SK_SECRETS); do \
		sed -i '' "s|^$$key=.*|$$key=sk-$$(openssl rand -hex 32)|" .env; \
	done
	@echo ".env criado."

up:
	docker compose up -d

down:
	docker compose down

ps:
	docker compose ps

logs:
	docker compose logs -f $(s)

litellm-reload:
	docker compose up -d --force-recreate litellm

ollama-check:
	@curl -sf http://localhost:11434/api/tags > /dev/null \
		&& echo "Ollama OK" && ollama list \
		|| echo "Ollama não respondeu em localhost:11434. Ele está rodando (ollama serve)?"

smoke:
	@curl -s http://localhost:$(LITELLM_PORT)/v1/chat/completions \
		-H "Authorization: Bearer $(LITELLM_MASTER_KEY)" \
		-H "Content-Type: application/json" \
		-d '{"model": "$(MODEL)", "messages": [{"role": "user", "content": "$(PROMPT)"}]}' \
		| jq

reset:
	@read -p "Isso apaga TODOS os dados (traces, usuários, chaves). Digite 'sim' para continuar: " ans; \
		[ "$$ans" = "sim" ] && docker compose down -v || echo "Cancelado."
