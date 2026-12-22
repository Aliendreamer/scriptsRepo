# devinfra: shared dev stack

One compose file (`compose.yaml`) for the infrastructure most personal
projects use. It isn't tied to any project repo: projects join it over the
`devinfra` network, and you can start it from any directory.

## How it works

- **One compose file**, `compose.yaml`, holds every shared service. Its project
  and network are both named `devinfra`, whichever folder you start it from.
- **One settings file**, `config.conf`, holds every user and password, plus the
  groups that start by default. `compose.yaml` has no values of its own: it
  reads each one from `config.conf` (`${POSTGRES_PASSWORD:?}` and so on). The
  file is git-ignored, so your passwords stay on your machine.
- **Groups.** Core (proxy, postgres, redis) always runs. Everything else is in a
  group (`ai`, `auth`, `obs`, `ml`, `tools`, `llmtrace`) that you start only
  when you need it. For example, the statistics stack (`obs`) stays off unless
  you ask for it.
- **One command**, `devinfra`, wraps `docker compose` with the right file,
  settings and groups, from any directory. You never `cd` into a project to
  start the shared services.
- **Projects connect** over the `devinfra` network (from containers) or through
  `localhost` and `*.pcc.localhost` (from the host). See
  [Connect a project](#connect-a-project).

## Setup (once)

1. Put `devinfra` on your PATH:

   ```bash
   ln -s ~/projects/scriptsRepo/docker/devinfra ~/.local/bin/devinfra
   ```

2. Create `docker/config.conf` from the [template](#template) below and change
   the passwords.
3. Stop any other stack that uses ports 80, 5432 or 6379, such as
   PersonalCommandCenter's current compose.
4. Start it and check it:

   ```bash
   devinfra up
   devinfra ps
   ```

   Then open `http://keycloak.pcc.localhost` (if `auth` is a default group).

Without `config.conf`, `devinfra` stops and points back here.

## Settings: `config.conf`

| Setting | Used by |
| --- | --- |
| `COMPOSE_PROFILES` | Groups `devinfra up` starts besides core. Comma-separated; empty = core only |
| `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB` | Postgres, its init jobs, Keycloak, MLflow, postgres-mcp |
| `KC_BOOTSTRAP_ADMIN_USERNAME`, `KC_BOOTSTRAP_ADMIN_PASSWORD` | Keycloak admin |
| `GRAFANA_ADMIN_USER`, `GRAFANA_ADMIN_PASSWORD` | Grafana admin |
| `PGADMIN_EMAIL`, `PGADMIN_PASSWORD` | pgAdmin login |
| `SEARXNG_SECRET` | SearXNG secret key |
| `LANGFUSE_INIT_USER_EMAIL`, `LANGFUSE_INIT_USER_PASSWORD` | Langfuse login, created on first start |
| `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` | Langfuse project keys (`pk-lf-…` / `sk-lf-…`); the collector sends traces with the secret one |
| `LANGFUSE_NEXTAUTH_SECRET`, `LANGFUSE_SALT`, `LANGFUSE_ENCRYPTION_KEY` | Langfuse internal secrets: `openssl rand -hex 32` each |
| `CLICKHOUSE_PASSWORD` | ClickHouse, Langfuse's trace database |
| `SEAWEEDFS_ACCESS_KEY`, `SEAWEEDFS_SECRET_KEY` | SeaweedFS, Langfuse's event storage |
| `SEAWEEDFS_DND_ACCESS_KEY`, `SEAWEEDFS_DND_SECRET_KEY` | SeaweedFS, the D&D companion's `dnd-maps` bucket |

### Template

Copy this into `docker/config.conf`:

```bash
# Groups `devinfra up` starts besides core: ai, auth, obs, ml, tools, llmtrace.
COMPOSE_PROFILES=ai,auth,tools

# Postgres superuser. Also used by keycloak, mlflow and postgres-mcp.
# The password goes into connection URLs: keep it free of @ : / ? #.
POSTGRES_USER=pcc
POSTGRES_PASSWORD=pcc-dev
POSTGRES_DB=pcc

# Keycloak admin (keycloak.pcc.localhost).
KC_BOOTSTRAP_ADMIN_USERNAME=admin
KC_BOOTSTRAP_ADMIN_PASSWORD=admin

# Grafana admin (grafana.pcc.localhost).
GRAFANA_ADMIN_USER=admin
GRAFANA_ADMIN_PASSWORD=pcc-grafana-dev

# pgAdmin login (pgadmin.pcc.localhost).
PGADMIN_EMAIL=admin@pcc.dev
PGADMIN_PASSWORD=admin

# SearXNG secret key (overrides secret_key in searxng/settings.yml).
SEARXNG_SECRET=pcc-dev-searxng-secret


# Langfuse (langfuse.pcc.localhost, group llmtrace). Login is the email +
# password below, created on first start only.
LANGFUSE_INIT_USER_EMAIL=admin@pcc.dev
LANGFUSE_INIT_USER_PASSWORD=langfuse-dev
# Project API keys (must start with pk-lf- / sk-lf-).
LANGFUSE_PUBLIC_KEY=pk-lf-devinfra
LANGFUSE_SECRET_KEY=sk-lf-<openssl rand -hex 16>
# Langfuse internal secrets: generate each with `openssl rand -hex 32`.
LANGFUSE_NEXTAUTH_SECRET=<openssl rand -hex 32>
LANGFUSE_SALT=<openssl rand -hex 32>
LANGFUSE_ENCRYPTION_KEY=<openssl rand -hex 32>
# Langfuse's trace database and event storage.
CLICKHOUSE_PASSWORD=<openssl rand -hex 16>
SEAWEEDFS_ACCESS_KEY=langfuse
SEAWEEDFS_SECRET_KEY=<openssl rand -hex 16>
SEAWEEDFS_DND_ACCESS_KEY=dnd
SEAWEEDFS_DND_SECRET_KEY=<openssl rand -hex 16>
```

Replace each `<openssl …>` with the output of that command. Langfuse refuses an
`LANGFUSE_ENCRYPTION_KEY` that isn't 64 hex characters.

The rest of this README uses these values (`pcc` / `pcc-dev`) in examples.

### Rules

- **Every value is required.** A missing one stops compose with
  `required variable ... is missing a value`, instead of quietly using a
  default.
- **Change the default groups** by editing `COMPOSE_PROFILES`. `devinfra up ai`
  still adds a group for one run, and `devinfra stop ai` takes it away again.
- **Plain compose** needs the file named:
  `docker compose --env-file config.conf up -d`. `devinfra` passes it for you.
  `DEVINFRA_CONFIG=<file> devinfra ...` uses a different file.
- **Passwords apply on first start only.** Postgres and Keycloak read their
  user and password when their volume is created empty. To change them later,
  change them inside the running service too, or `devinfra down -v` to start
  over (this deletes all data).
- **pgAdmin's saved server** (`pgadmin/servers.json`) names the user `pcc`.
  Edit it if you change `POSTGRES_USER`.

## Start only what you need

Core always runs: `proxy` (Traefik), `postgres`, `redis`. Everything else is in
a group (a Compose profile):

| Group      | Services                                                                          |
| ---------- | --------------------------------------------------------------------------------- |
| `ai`       | ollama, qdrant                                                                    |
| `auth`     | keycloak, mailpit                                                                 |
| `obs`      | otel-collector, tempo, prometheus, grafana, cadvisor, node-exporter, gpu-exporter |
| `ml`       | mlflow                                                                            |
| `tools`    | pgadmin, redisinsight, portainer, searxng, ntfy, postgres-mcp                     |
| `dnd`      | dnd-app-role-init (the D&D companion's `dnd_app` Postgres login), seaweedfs       |
| `image`    | comfyui (draws pictures on the GPU; the D&D companion's maps)                     |
| `llmtrace` | langfuse-web, langfuse-worker, clickhouse, seaweedfs, otel-collector              |

`llmtrace` is the heaviest group: ClickHouse alone wants about 2–4 GB of RAM.
It also starts the collector, which feeds it.

`image` downloads its model on the first start (Z-Image-Turbo, Apache 2.0,
12.2 GB, volume `devinfra_comfyui-models`) and builds a large image. It uses the
same GPU as Ollama, so start it only when you want pictures.
Making maps in the D&D companion needs this group running. When idle it holds
about 200 MB of the card. Preview pictures are deleted after 10 minutes.

```bash
devinfra up                 # core + the groups in COMPOSE_PROFILES (config.conf)
devinfra up ai obs          # core + ai + obs
devinfra up qdrant grafana  # core + single services and their dependencies
devinfra stop obs           # stop a group; the rest keeps running
devinfra restart ml         # restart / logs -f also take groups or services
devinfra down               # stop and remove all containers (volumes stay)
devinfra ps                 # also: exec ollama sh, ...
```

Flags pass through (`devinfra up --build ml`; write values as `--flag=value`).
Any other command goes straight to `docker compose`. Without the wrapper, the
same works from `docker/`: `docker compose --profile ai --profile obs up -d`.

## Routes

Traefik is the only HTTP entry: `127.0.0.1:80`, plus `127.0.0.1:8180` for
Keycloak's Dnd entrypoint. Browsers resolve `*.localhost` to `127.0.0.1`; other
clients may need an `/etc/hosts` entry or a `Host:` header.

| Host                         | Service      | Group    |
| ---------------------------- | ------------ | -------- |
| `keycloak.pcc.localhost`     | Keycloak     | auth     |
| `mailpit.pcc.localhost`      | Mailpit UI   | auth     |
| `ollama.pcc.localhost`       | Ollama       | ai       |
| `qdrant.pcc.localhost`       | Qdrant REST  | ai       |
| `grafana.pcc.localhost`      | Grafana      | obs      |
| `prometheus.pcc.localhost`   | Prometheus   | obs      |
| `tempo.pcc.localhost`        | Tempo        | obs      |
| `mlflow.pcc.localhost`       | MLflow       | ml       |
| `langfuse.pcc.localhost`     | Langfuse     | llmtrace |
| `pgadmin.pcc.localhost`      | pgAdmin      | tools    |
| `redisinsight.pcc.localhost` | RedisInsight | tools    |
| `portainer.pcc.localhost`    | Portainer    | tools    |
| `searxng.pcc.localhost`      | SearXNG      | tools    |
| `ntfy.pcc.localhost`         | ntfy         | tools    |

`app`, `controlcenter` and `ha.pcc.localhost` route to project stacks. They
return 502 until that project is up on the `devinfra` network.

Every host port is bound to loopback only: Postgres `5432`, Redis `6379`, OTLP
`4317` (gRPC) and `4318` (HTTP).

## Connect a project

### 1. Start the stack first

```bash
devinfra up ai auth   # the groups the project needs
```

This creates the `devinfra` network. A project's `docker compose up` fails with
`network devinfra declared as external, but could not be found` until it exists.

### 2a. Project runs in Docker: join the network

Put the whole project on `devinfra` (simplest):

```yaml
# the project's compose file
networks:
  default:
    name: devinfra
    external: true
```

Or attach only the services that need shared infra, and keep the project's own
network:

```yaml
services:
  api:
    networks: [default, devinfra]

networks:
  devinfra:
    external: true
```

Then use the **container** column below. Drop the project's own copies of
postgres, redis, qdrant and the rest.

### 2b. Project runs on the host (dotnet run, npm run dev, python)

Nothing to join. Use the **host** column below.

### 3. Addresses

| Service       | From a container on `devinfra`       | From the host                     |
| ------------- | ------------------------------------ | --------------------------------- |
| Postgres      | `postgres:5432`                      | `localhost:5432`                  |
| Redis         | `redis:6379`                         | `localhost:6379`                  |
| Qdrant REST   | `http://qdrant:6333`                 | `http://qdrant.pcc.localhost`     |
| Qdrant gRPC   | `qdrant:6334`                        | not published                     |
| Ollama        | `http://ollama:11434`                | `http://ollama.pcc.localhost`     |
| ComfyUI       | `http://comfyui:8188` (no password)  | not published                     |
| OTLP gRPC     | `http://otel-collector:4317`         | `http://localhost:4317`           |
| OTLP HTTP     | `http://otel-collector:4318`         | `http://localhost:4318`           |
| Keycloak      | see the note below                   | `http://keycloak.pcc.localhost`   |
| Mailpit SMTP  | `mailpit:1025`                       | not published                     |
| Mailpit UI    | `http://mailpit:8025`                | `http://mailpit.pcc.localhost`    |
| MLflow        | `http://mlflow:5000`                 | `http://mlflow.pcc.localhost`     |
| SearXNG       | `http://searxng:8080`                | `http://searxng.pcc.localhost`    |
| ntfy          | `http://ntfy:80`                     | `http://ntfy.pcc.localhost`       |

Postgres login: `POSTGRES_USER` / `POSTGRES_PASSWORD` from `config.conf`. With
the template values:

```text
.NET    Host=postgres;Port=5432;Database=myapp;Username=pcc;Password=pcc-dev
URL     postgresql://pcc:pcc-dev@localhost:5432/myapp
```

### 4. Create the project's database (once)

```bash
devinfra exec postgres psql -U pcc -c "CREATE DATABASE myapp"
```

### LLM traces in Langfuse

Nothing to change in a project that already sends OpenTelemetry traces to the
collector (`otel-collector:4317`/`4318`, or `localhost:4317`/`4318` from the
host):

```bash
devinfra up llmtrace       # Langfuse + the collector
devinfra up llmtrace obs   # also Tempo/Grafana for the plain HTTP traces
```

Open `http://langfuse.pcc.localhost` and log in with `LANGFUSE_INIT_USER_*`.
Traces land in the project `devinfra`; filter by the app's `service.name`.

- **Only traces with an LLM call reach Langfuse,** kept whole: the request,
  retrieval, tool calls and each model call. A trace counts when any span has
  a `gen_ai.operation.name` attribute (OpenTelemetry GenAI conventions, as
  Microsoft.Extensions.AI emits them). Tempo still gets every trace.
- **Prompt and answer text** shows only if the app records it. In
  Microsoft.Extensions.AI that's `UseOpenTelemetry(configure: c =>
  c.EnableSensitiveData = true)`; otherwise Langfuse shows timings and tokens
  only.
- **Traces are kept until you delete them.** Automatic retention is a paid
  (Enterprise) feature in self-hosted Langfuse. To start over, `devinfra down`
  and remove the `devinfra_clickhouse-data` volume. Keep
  `devinfra_seaweedfs-data`: it also holds the D&D companion's map pictures.
- Traces arrive up to a minute late: the collector waits 60 s after a request
  starts to see whether it makes a model call. A request whose model call ends
  later than that doesn't reach Langfuse (Tempo still has it).

### DnD companion

Start what the DndMcpAICsharpFun app needs, and only that:

```bash
devinfra up proxy postgres postgres-ext-init dnd-app-role-init seaweedfs seaweedfs-init qdrant ollama keycloak-db-init keycloak mailpit searxng
```

`dnd-app-role-init` creates the non-owner `dnd_app` login the app connects as, so
Postgres row-level security applies. It uses the Postgres password (the app does the same
unless it sets its own) and skips quietly until the `dnd` database exists. On a
brand-new stack the app's first start creates that database, so run
`devinfra up dnd-app-role-init` again after the app has started once.

The Dnd realm is imported on Keycloak's first start. On an existing Keycloak run
`keycloak/apply-dnd-realm.sh` once: it sets the service account, mail, the
username-and-email user profile and the `dnd` login/email theme (mounted from
`keycloak-themes/dnd`). It is safe to run again; `KEYCLOAK_CONTAINER` overrides
the container name (default `devinfra-keycloak-1`).

### Keycloak from a container

On devinfra, the proxy's host ports bind `127.0.0.1` only, so `host-gateway` does not
reach it. The proxy answers every `*.pcc.localhost` name as a network alias on `devinfra`,
so containers on that network use those names directly (for example the backchannel
`http://keycloak.pcc.localhost`) and need no `extra_hosts`.

Tokens carry the issuer `http://keycloak.pcc.localhost/realms/<Realm>`, and the
API must fetch keys from that same URL. Inside a container that hostname points
at the container itself, so map it to the host, where Traefik answers:

```yaml
services:
  api:
    environment:
      Auth__Authority: http://keycloak.pcc.localhost/realms/MyRealm
    extra_hosts:
      - 'keycloak.pcc.localhost:host-gateway'
```

Add the project's realm as a JSON file in `docker/keycloak/`. It is imported
only on Keycloak's first start, so for a running Keycloak import it in the admin
UI at `http://keycloak.pcc.localhost` (admin user from `config.conf`).

### Hostnames on the host

Browsers and curl resolve `*.localhost` by themselves. If another client (a Go
CLI, some .NET or Python HTTP stacks) can't resolve `*.pcc.localhost`, add the
names it uses to `/etc/hosts`:

```text
127.0.0.1  keycloak.pcc.localhost ollama.pcc.localhost qdrant.pcc.localhost
```

Or call `http://127.0.0.1` with a `Host: ollama.pcc.localhost` header.

### Moving PersonalCommandCenter onto it

1. In PCC's `docker-compose.yml`, delete the services now in this stack (proxy,
   postgres and its init jobs, redis, keycloak, ollama, qdrant,
   observability, mlflow, tools) and their volumes.
2. Add the `devinfra` external network as in 2a. Keep core-api, web,
   token-proxy, home-assistant and radicale.
3. Keep the `keycloak.pcc.localhost:host-gateway` entry on core-api.
4. `devinfra up auth tools`, then `docker compose up -d` in PCC. The `app` and
   `ha` routes are already in `docker/traefik/dynamic.yml`.

## Data and credentials

- Volumes belong to this stack (`devinfra_postgres-data`,
  `devinfra_ollama-data`, ...) and survive `devinfra down`. Pull models after
  the first start: `devinfra exec ollama ollama pull <model>`.
- The `keycloak`, `mlflow` and `langfuse` databases are created when their
  group starts. Langfuse's login, organisation, project and keys are created on
  its first start only; change them later in its web UI.
- Keycloak imports every realm JSON in `keycloak/` the first time it starts.
- These are dev-box defaults, with no auth on Redis or Qdrant. Don't expose
  this stack beyond localhost.

## Check

```bash
docker/test-profiles.sh   # groups, settings, devinfra; no Docker daemon
```
