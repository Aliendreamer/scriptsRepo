# Langfuse in devinfra (`llmtrace` group): design

Date: 2026-12-19. Size: small change (one new group in `docker/compose.yaml`,
following the existing groups).

## Intent

See what LLM apps asked the model and what it did: one trace per question,
with retrieval, each model call (prompt, output, tokens) and each tool call.
DndMcp is the first user (its roadmap note "0v. LANGFUSE"); any project that
already sends OpenTelemetry traces to the devinfra collector gets it for free.

## Goals

- Self-hosted Langfuse v4 in the shared stack, started with
  `devinfra up llmtrace`.
- No change in apps: traces arrive through the existing collector.
- Langfuse shows only LLM work; Tempo keeps showing all HTTP request traces.
- Login, organisation, project and API keys created on first start, from
  `config.conf`.

## Non-goals

- Langfuse AI Gateway (routes calls to cloud providers; not needed to view
  traces, beta self-hosted, no confirmed Ollama route).
- Multimodal media uploads and batch exports to S3.
- App-side changes (recording full prompt text, Qdrant spans): each app's own
  change.

## Anti-goals

- `ai` getting heavier: Langfuse stays out of it.
- Every health check and page load of every app cluttering Langfuse.
- Prompts leaving the machine (Langfuse telemetry off, nothing cloud).

## Approaches considered

1. **Through the collector** (picked). The collector already gets the apps'
   traces and sends them to Tempo; it also sends the LLM ones to Langfuse. No
   app changes; Tempo keeps working.
2. Apps send straight to Langfuse: every app changes endpoint and auth, and
   Tempo loses those traces unless each app exports twice.

Also decided: keep Tempo (HTTP request debugging) rather than replace it;
Langfuse cannot forward traces on, so the collector fans out. Group placement:
own group `llmtrace` (picked) over adding to `ai`.

## Design

**Group `llmtrace`** (new Compose profile):

| Service | What | Notes |
| --- | --- | --- |
| `langfuse-web` | UI + API, `langfuse.pcc.localhost` | Langfuse v4 image, exact version pin |
| `langfuse-worker` | Moves events from storage into ClickHouse | same version as web |
| `clickhouse` | Trace database (~2–4 GB RAM) | UTC, user 101:101, not published |
| `seaweedfs` | S3-style event storage (MinIO is archived) | credentials from `config.conf`, not published |
| `langfuse-db-init` | Creates the `langfuse` Postgres database | the existing `x-db-init` pattern |
| `seaweedfs-init` | Creates the `langfuse` bucket | one-shot, like the db-init jobs |

Reuses the shared Postgres (database `langfuse`) and Redis (key prefix
`langfuse:`; our Redis has no memory limit, so its eviction policy is
`noeviction`, which Langfuse requires).

**First start** (`LANGFUSE_INIT_*` on web): organisation `devinfra`, project
`devinfra`, the user and the project keys from `config.conf`. Project
retention: owner chose 30 days, but Langfuse docs list retention as an
Enterprise feature when self-hosted, so it is left unset (kept until deleted);
reported to the owner.

**Collector** (`otel-collector`, now in profiles `obs` and `llmtrace`):

- Traces pipeline to Tempo: unchanged.
- New traces pipeline to Langfuse: OTLP HTTP to
  `http://langfuse-web:3000/api/public/otel`, Basic auth with the project keys
  (collector `basicauth` extension, keys from `config.conf` as env).
- Only traces that contain a GenAI span (`gen_ai.*` attributes) reach
  Langfuse: whole trace kept or dropped, so the tree stays complete
  (collector `tail_sampling` with an attribute condition). *My call*, from
  "Langfuse takes the LLM traces".
- Accepted noise: when `obs` is off the Tempo export logs errors, when
  `llmtrace` is off the Langfuse export does.

**New `config.conf` settings** (all required, no defaults in compose):
`LANGFUSE_INIT_USER_EMAIL`, `LANGFUSE_INIT_USER_PASSWORD`,
`LANGFUSE_PUBLIC_KEY` (`pk-lf-…`), `LANGFUSE_SECRET_KEY` (`sk-lf-…`),
`LANGFUSE_NEXTAUTH_SECRET`, `LANGFUSE_SALT`, `LANGFUSE_ENCRYPTION_KEY`
(64 hex chars), `CLICKHOUSE_PASSWORD`, `SEAWEEDFS_ACCESS_KEY`,
`SEAWEEDFS_SECRET_KEY`. Template values in the README; how to generate the
secret ones (`openssl rand -hex 32`).

**Settings fixed in compose:** `NEXTAUTH_URL=http://langfuse.pcc.localhost`,
`TELEMETRY_ENABLED=false`, `CLICKHOUSE_CLUSTER_ENABLED=false`, S3 path style,
region `us-east-1`, event prefix `events/`.

**Docs and tests:** README (groups, routes, settings, template, "LLM traces"
under Connect a project, including that apps must opt in to recording prompt
text). `test-profiles.sh`: `llmtrace` resolves to its services plus the
collector; the new settings expand from the config file with no built-in
values.

## Left to the builder

- Exact image versions (Langfuse 4.x, ClickHouse ≥ 25.12, SeaweedFS), pinned.
- How SeaweedFS reads its credentials from env (generate `s3.json` at start
  if it has no env support) and the bucket-creation command.
- Exact `tail_sampling` policy syntax and decision wait.
- Whether v4 OTLP ingestion needs an extra header.
- Whether project retention works in the free self-hosted edition. If not,
  report back to the owner before choosing another way.
