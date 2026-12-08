# langfuse-litellm-labs

Ambiente local para testar **LiteLLM** (gateway de LLM) e **Langfuse** (observabilidade), usando um modelo **Qwen3** servido pelo **Ollama** no próprio Mac.

```
 curl / qualquer cliente OpenAI
        │
        ▼
 ┌──────────────┐  callback (traces)   ┌───────────────────────────────┐
 │   LiteLLM    │ ───────────────────► │          Langfuse v4          │
 │    :4000     │                      │ web :3000 · worker            │
 └──────┬───────┘                      │ Postgres · ClickHouse ·       │
        │ host.docker.internal         │ Redis · MinIO                 │
        ▼                              └───────────────────────────────┘
 ┌──────────────┐
 │ Ollama nativo│  fora do Docker, para usar a GPU (Metal)
 │    :11434    │
 └──────────────┘
```

## Serviços

| Serviço | Endereço no host | Para quê |
|---|---|---|
| Langfuse (UI e API) | http://localhost:3000 | traces, prompts, datasets |
| LiteLLM (API e UI) | http://localhost:4000 · http://localhost:4000/ui | gateway compatível com OpenAI |
| MinIO | http://localhost:9090 | armazenamento de eventos e mídia do Langfuse |
| Ollama | http://localhost:11434 | roda fora do Docker |
| Postgres, ClickHouse, Redis | só na rede interna do Docker | acesse com `docker compose exec <serviço> ...` |

O Postgres é compartilhado, com um banco `langfuse` e outro `litellm`. As portas internas não são publicadas no host para não conflitar com bancos de outros projetos.

O compose oficial do Langfuse v4 também traz o `langfuse-ai-gateway`. Ele ficou de fora porque o gateway em teste aqui é o LiteLLM.

## Modelos no LiteLLM

| Nome no LiteLLM | Modelo no Ollama | Thinking |
|---|---|---|
| `qwen3-1.7b` | `qwen3:1.7b` | desligado (`reasoning_effort: none` → `think: false`) |
| `qwen3-1.7b-thinking` | `qwen3:1.7b` | ligado |

Os dois nomes usam o mesmo modelo, então não ocupam memória a mais. Servem para comparar, no Langfuse, latência e tokens com e sem raciocínio.

## Passo a passo

### 1. Pré-requisitos

- **OrbStack rodando**, com limite de memória de 6 a 8 GB (Settings → System → Memory limit).
- **Ollama rodando com o modelo baixado:**

  ```bash
  brew install ollama
  OLLAMA_CONTEXT_LENGTH=8192 OLLAMA_KEEP_ALIVE=10m ollama serve   # deixe este terminal aberto
  ollama pull qwen3:1.7b                                         # em outro terminal
  ```

  - `OLLAMA_CONTEXT_LENGTH`: o padrão é menor e corta prompts longos sem avisar.
  - `OLLAMA_KEEP_ALIVE`: tira o modelo da memória depois de 10 minutos sem uso.
  - Não use `OLLAMA_HOST=0.0.0.0`: o padrão `127.0.0.1` já é alcançável pelos containers via `host.docker.internal`, e `0.0.0.0` expõe o modelo na rede.

- **jq**, usado pelo `make smoke`: `brew install jq`.

Confira com:

```bash
make ollama-check
```

### 2. Gerar o `.env`

```bash
make env
```

O comando copia o `.env.example` e preenche as senhas e chaves com valores aleatórios. As chaves do Langfuse ficam vazias: você vai criá-las no passo 4.

### 3. Subir o ambiente

```bash
make up
make ps
```

Na primeira vez, o Langfuse roda as migrações do Postgres e do ClickHouse, o que leva de 1 a 2 minutos. Acompanhe com `make logs s=langfuse-web` até aparecer `Ready`.

O LiteLLM também sobe, mas ainda sem as chaves do Langfuse. Ele já responde, só não envia traces.

### 4. Configurar o Langfuse pela UI

1. Abra http://localhost:3000 e clique em **Sign up**. O primeiro cadastro cria o usuário local; nenhum e-mail é enviado.
2. Crie uma **Organization**.
3. Dentro dela, crie um **Project**.
4. No projeto, vá em **Settings → API Keys → Create new API keys**.
5. Copie a **Public Key** (`pk-lf-...`) e a **Secret Key** (`sk-lf-...`). A secret só aparece uma vez.

### 5. Conectar o LiteLLM ao Langfuse

Cole as chaves no `.env`:

```dotenv
LANGFUSE_PUBLIC_KEY=pk-lf-...
LANGFUSE_SECRET_KEY=sk-lf-...
```

Depois recrie o container:

```bash
make litellm-reload
```

`docker compose restart` não serve aqui: ele reinicia o container com as variáveis antigas. Só a recriação lê o `.env` de novo.

### 6. Testar

```bash
make smoke
make smoke MODEL=qwen3-1.7b-thinking
make smoke PROMPT="Liste 3 usos de um API gateway."
```

Em seguida, abra o projeto no Langfuse → **Tracing**. Cada chamada aparece como um trace com prompt, resposta, modelo, latência e tokens. A ingestão é assíncrona (passa pelo worker), então o trace pode levar alguns segundos para aparecer.

### 7. UI do LiteLLM

Abra http://localhost:4000/ui e entre com usuário `admin` e senha igual ao `LITELLM_MASTER_KEY` do `.env`. Lá você cria chaves virtuais, define orçamentos e vê o gasto por chave.

Para chamar o LiteLLM de qualquer cliente compatível com OpenAI, use:
- base URL `http://localhost:4000`;
- API key igual ao master key ou a uma chave virtual criada na UI.

## Comandos

| Comando | O que faz |
|---|---|
| `make env` | cria o `.env` com segredos aleatórios |
| `make up` / `make down` | sobe e para tudo (`down` mantém os dados) |
| `make ps` | estado dos containers |
| `make logs s=<serviço>` | logs de um serviço (`litellm`, `langfuse-web`, `langfuse-worker`...) |
| `make litellm-reload` | recria o LiteLLM depois de mudar o `.env` ou o `infra/litellm/config.yaml` |
| `make ollama-check` | confere se o Ollama responde |
| `make smoke` | chamada de teste ao LiteLLM (`MODEL=` e `PROMPT=` são opcionais) |
| `make reset` | apaga containers **e volumes**: usuários, projetos, chaves e traces |

## Estrutura

```
.
├── docker-compose.yml               # todos os serviços
├── .env.example                     # versões, portas e segredos (o .env fica fora do git)
├── Makefile
└── infra/
    ├── postgres/init/01-create-dbs.sql   # cria os bancos langfuse e litellm
    ├── clickhouse/low-memory.xml          # limita a RAM do ClickHouse a ~1 GB
    └── litellm/config.yaml                # modelos e callbacks do Langfuse
```

## Memória

Limite (`mem_limit`) por container: Langfuse web 1,5 GB · worker 1 GB · ClickHouse 1,5 GB · LiteLLM 1 GB · Postgres 512 MB · MinIO 512 MB · Redis 256 MB.

Esses valores são tetos. O uso real em repouso fica bem abaixo deles, e o Ollama com `qwen3:1.7b` ocupa mais uns 2 GB fora do Docker. Para ver o consumo, use `docker stats`.

Se um container reiniciar sozinho (`make ps` mostra `Restarting`, e `docker inspect <container> | grep OOMKilled` mostra `true`), aumente o `mem_limit` dele no `docker-compose.yml`.

## Problemas comuns

- **O LiteLLM devolve erro de conexão com o Ollama.**
  - O `ollama serve` está rodando? Teste com `make ollama-check`.
  - O nome do modelo no `config.yaml` (`qwen3:1.7b`) bate com o que aparece no `ollama list`?
- **O trace não aparece no Langfuse.**
  - As chaves estão no `.env` e você rodou `make litellm-reload`?
  - Veja os erros com `make logs s=litellm` e procure por `langfuse`.
  - Confira se as chaves são do mesmo projeto que você está olhando na UI.
- **Erro de senha no Postgres depois de regenerar o `.env`.** O Postgres grava a senha só na primeira inicialização do volume. Se você trocou o `POSTGRES_PASSWORD` depois disso, use `make reset` e suba de novo.
- **Porta em uso.** Troque `LANGFUSE_PORT`, `LITELLM_PORT` ou `MINIO_PORT` no `.env` e rode `make up`.

## Trocar ou adicionar modelos

1. `ollama pull qwen3:4b`
2. Adicione uma entrada no `model_list` do `infra/litellm/config.yaml`, copiando uma das existentes e trocando `model_name` e `model`.
3. Rode `make litellm-reload`.

Como `STORE_MODEL_IN_DB` está ligado, também dá para adicionar modelos pela UI do LiteLLM sem mexer no arquivo.
