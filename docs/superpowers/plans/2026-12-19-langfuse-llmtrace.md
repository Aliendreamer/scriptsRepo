# Langfuse `llmtrace` group Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** `devinfra up llmtrace` runs self-hosted Langfuse v4, and the
collector sends it every trace that contains an LLM call.

**Architecture:** A new Compose profile `llmtrace` in `docker/compose.yaml`
(Langfuse web + worker, ClickHouse, SeaweedFS, two one-shot init jobs) on the
shared Postgres and Redis. The existing `otel-collector` joins the profile and
gets a second traces pipeline: tail sampling keeps whole traces that have a
`gen_ai.*` span and exports them over OTLP HTTP to Langfuse. Every value comes
from `config.conf`.

**Tech Stack:** Docker Compose v5 profiles, Langfuse v4, ClickHouse,
SeaweedFS S3 gateway, OpenTelemetry Collector contrib 0.154.0, Traefik file
provider, bash tests (`docker/test-profiles.sh`, offline, `docker compose
config` + python3/PyYAML 6).

**Spec:** `docs/superpowers/specs/2026-12-19-langfuse-llmtrace-design.md`

## Global Constraints

- No defaults in compose: every user, password, key and secret is
  `${VAR:?}` from `config.conf`.
- `config.conf` stays git-ignored; its template lives in `docker/README.md`.
- Host ports bind to `127.0.0.1` only; ClickHouse and SeaweedFS publish no
  ports.
- Images pinned to exact versions (no `latest`, no bare major tag).
  ClickHouse ≥ 25.12 (Langfuse v4 floor).
- `TELEMETRY_ENABLED=false`; no AI Gateway; no media upload or batch export
  blocks.
- Organisation and project ids: `devinfra`. Project retention: 30 days.
- Langfuse URL: `http://langfuse.pcc.localhost`.
- Redis key prefix `langfuse:`; Postgres database `langfuse`.
- `ai` group unchanged.

## Review Focus

- `devinfra up llmtrace` with `obs` off: the collector must still start (its
  `depends_on: tempo` must not pull Tempo in or fail). Test in Task 1.
- `devinfra up obs` with `llmtrace` off: Tempo export unchanged; the
  collector config must not need Langfuse to be up to start. Test in Task 2
  (pipeline structure) and noted for manual check.
- A trace with no LLM call (health check, plain HTTP request) must not reach
  Langfuse; a trace with one must arrive whole. Policy asserted in Task 2;
  real behaviour is a manual check.
- A missing Langfuse setting in `config.conf` must fail loudly, not start
  Langfuse with an insecure default. Test in Task 1.
- First start creates the bucket and database before web/worker start;
  restarts don't fail because they already exist. Ordering asserted in
  Task 1; idempotency by the init commands.

---

### Task 1: `llmtrace` services and settings

**Files:**

- Modify: `docker/compose.yaml` (new `llmtrace` section after `ml`; volumes;
  `otel-collector` profiles and depends_on)
- Create: `docker/seaweedfs/` only if SeaweedFS can't take credentials from
  env (start script that writes `s3.json`)
- Modify: `docker/config.conf` (local, ignored: add the new settings with dev
  values; secrets from `openssl rand -hex 32`)
- Test: `docker/test-profiles.sh`

**Interfaces:**

- Produces: services `langfuse-web` (port 3000 on the network),
  `langfuse-worker`, `clickhouse`, `seaweedfs` (S3 on `seaweedfs:8333`),
  `langfuse-db-init`, `seaweedfs-init`; settings `LANGFUSE_PUBLIC_KEY`,
  `LANGFUSE_SECRET_KEY` used by Task 2.

- [ ] **Step 1: Write the failing tests** in `test-profiles.sh`:
  - New list `llmtrace`: `clickhouse langfuse-db-init langfuse-web
    langfuse-worker otel-collector seaweedfs seaweedfs-init`.
  - `expect "llmtrace" "$core $llmtrace" --profile llmtrace`
  - `expect "all"` gains `$llmtrace` (otel-collector already in `$obs`;
    `sort -u` dedups).
  - Targeted check: `-- langfuse-web` resolves to `clickhouse langfuse-db-init
    langfuse-web postgres redis seaweedfs seaweedfs-init`.
  - `test.conf` gains: `LANGFUSE_INIT_USER_EMAIL=e_test@example.com`,
    `LANGFUSE_INIT_USER_PASSWORD=p_test`, `LANGFUSE_PUBLIC_KEY=pk-lf-p_test`,
    `LANGFUSE_SECRET_KEY=sk-lf-p_test`, `LANGFUSE_NEXTAUTH_SECRET=p_test`,
    `LANGFUSE_SALT=p_test`, `LANGFUSE_ENCRYPTION_KEY=p_test`,
    `CLICKHOUSE_PASSWORD=p_test`, `SEAWEEDFS_ACCESS_KEY=u_test`,
    `SEAWEEDFS_SECRET_KEY=p_test`.
  - `no_builtin_credentials` also rejects the upstream defaults:
    `mysalt|mysecret|miniosecret|seaweedfssecret|myredissecret|"clickhouse"` as
    a password value, and `0{64}`.
  - New check: `dc --profile llmtrace config --format json` has
    `langfuse-web` depending on `langfuse-db-init` and `seaweedfs-init`
    (`service_completed_successfully`) and `clickhouse` (healthy).

- [ ] **Step 2: Run** `docker/test-profiles.sh`. Expected: the new checks
  FAIL (unknown profile / missing services), the old ones pass.

- [ ] **Step 3: Implement the services.**
  - `langfuse-db-init`: `<<: *db-init`, `profiles: [llmtrace]`,
    `environment: {<<: *pg-client, DB: langfuse}`.
  - `clickhouse`: pinned `clickhouse/clickhouse-server` ≥ 25.12, `user:
    "101:101"`, env `CLICKHOUSE_DB: default`, `CLICKHOUSE_USER: clickhouse`,
    `CLICKHOUSE_PASSWORD: ${CLICKHOUSE_PASSWORD:?}`, volumes
    `clickhouse-data:/var/lib/clickhouse`, `ulimits nofile 262144`,
    healthcheck `wget --spider http://localhost:8123/ping`.
  - `seaweedfs`: pinned `chrislusf/seaweedfs`, `server -s3 -dir=/data` with
    credentials `SEAWEEDFS_ACCESS_KEY`/`SECRET_KEY` (env if supported, else a
    start script writing `s3.json`, identity actions Admin, Read, Write, List,
    Tagging; never run without credentials), volume `seaweedfs-data:/data`,
    healthcheck on the S3 port.
  - `seaweedfs-init`: one-shot, creates bucket `langfuse` if missing
    (idempotent), depends on `seaweedfs` healthy, `restart: 'no'`.
  - `x-langfuse-env` anchor shared by web and worker: `DATABASE_URL`
    (`postgres:5432/langfuse` with the POSTGRES_* settings), `SALT`,
    `ENCRYPTION_KEY`, `NEXTAUTH_URL: http://langfuse.pcc.localhost`,
    `TELEMETRY_ENABLED: 'false'`, `CLICKHOUSE_URL: http://clickhouse:8123`,
    `CLICKHOUSE_MIGRATION_URL: clickhouse://clickhouse:9000`,
    `CLICKHOUSE_USER: clickhouse`, `CLICKHOUSE_PASSWORD`,
    `CLICKHOUSE_CLUSTER_ENABLED: 'false'`, `REDIS_CONNECTION_STRING:
    redis://redis:6379`, `REDIS_KEY_PREFIX: 'langfuse:'`, and the
    `LANGFUSE_S3_EVENT_UPLOAD_*` block (bucket `langfuse`, region
    `us-east-1`, endpoint `http://seaweedfs:8333`, path style `'true'`,
    prefix `events/`, the SeaweedFS keys).
  - `langfuse-web` / `langfuse-worker`: same exact Langfuse 4.x tag. Web adds
    `NEXTAUTH_SECRET` and `LANGFUSE_INIT_ORG_ID/NAME: devinfra`,
    `LANGFUSE_INIT_PROJECT_ID/NAME: devinfra`,
    `LANGFUSE_INIT_PROJECT_RETENTION: '30'`, `LANGFUSE_INIT_PROJECT_PUBLIC_KEY`
    / `SECRET_KEY` from `LANGFUSE_PUBLIC_KEY` / `LANGFUSE_SECRET_KEY`,
    `LANGFUSE_INIT_USER_EMAIL/PASSWORD`, `LANGFUSE_INIT_USER_NAME: admin`.
    Both depend on the two init jobs (completed), `clickhouse`, `redis`
    (healthy/started).
  - `otel-collector`: `profiles: [obs, llmtrace]`; depends_on `tempo` with
    `required: false`.
  - Volumes `clickhouse-data`, `seaweedfs-data`.
  - Compose header comment lists the `llmtrace` group.

- [ ] **Step 4: Run** `docker/test-profiles.sh`, `shellcheck`, and
  `docker compose --env-file config.conf --profile '*' config -q`. Expected:
  all checks pass.

- [ ] **Step 5: Hold the commit** until the owner
  approves and verifies (CLAUDE.md). Planned commit:
  `docker/compose.yaml docker/test-profiles.sh`
  (+ `docker/seaweedfs/` if created): `feat(docker): add llmtrace group with
  self-hosted Langfuse`.

### Task 2: collector sends LLM traces to Langfuse; route

**Files:**

- Modify: `docker/otel/config.yaml`
- Modify: `docker/compose.yaml` (`otel-collector` environment)
- Modify: `docker/traefik/dynamic.yml` (router + service `langfuse`)
- Test: `docker/test-profiles.sh`

**Interfaces:**

- Consumes: `langfuse-web:3000`, `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY`
  (Task 1).

- [ ] **Step 1: Write the failing tests** (python3 + yaml over the files):
  - `otel/config.yaml`: pipeline `traces` still exports only `otlp/tempo`; a
    second traces pipeline (`traces/langfuse`) has receivers `[otlp]`,
    processors starting with `tail_sampling/genai`, exporters
    `[otlphttp/langfuse]`; that exporter's endpoint is
    `http://langfuse-web:3000/api/public/otel` and its `auth.authenticator` is
    `basicauth/langfuse`, listed in `service.extensions`.
  - The `basicauth/langfuse` client auth uses
    `${env:LANGFUSE_PUBLIC_KEY}` / `${env:LANGFUSE_SECRET_KEY}`.
  - The resolved compose (test.conf) gives `otel-collector` env
    `LANGFUSE_PUBLIC_KEY=pk-lf-p_test`.
  - `traefik/dynamic.yml`: router `langfuse` with
    ``Host(`langfuse.pcc.localhost`)``, entryPoints `[web]`, service URL
    `http://langfuse-web:3000`.

- [ ] **Step 2: Run** the tests. Expected: the new checks FAIL.

- [ ] **Step 3: Implement.**
  - `tail_sampling/genai`: one policy keeping a trace when any span has a
    `gen_ai.operation.name` attribute (OTTL span condition, e.g.
    `attributes["gen_ai.operation.name"] != nil`); `decision_wait: 10s`.
  - `otlphttp/langfuse` exporter with the endpoint above, plus the extra
    ingestion header if Langfuse v4 docs require one.
  - `basicauth/langfuse` extension as above.
  - Compose passes the two keys into `otel-collector`.
  - Traefik router and service `langfuse`.

- [ ] **Step 4: Run** `docker/test-profiles.sh`, `shellcheck`,
  `docker compose ... config -q`. Expected: all pass.

- [ ] **Step 5: Hold the commit** until the owner
  approves and verifies (CLAUDE.md). Planned commit:
  `docker/otel/config.yaml docker/compose.yaml
  docker/traefik/dynamic.yml docker/test-profiles.sh`: `feat(docker): send
  LLM traces from the collector to Langfuse`.

### Task 3: docs

**Files:**

- Modify: `docker/README.md`, `README.md` (root: group list if it names them)

- [ ] **Step 1: Update `docker/README.md`:**
  - "How it works" and groups table: `llmtrace` = Langfuse, ClickHouse,
    SeaweedFS (+ collector); note ~2–4 GB RAM for ClickHouse.
  - Settings table + template: the ten new settings with dev values; the
    secret ones say `openssl rand -hex 32`; keys must start `pk-lf-` /
    `sk-lf-`.
  - Routes: `langfuse.pcc.localhost` (llmtrace).
  - Connect a project → "LLM traces": nothing to change if the app already
    sends OTLP to the collector; run `devinfra up llmtrace` (+ `obs` for
    Tempo); only traces with a model call show up; prompt and output text
    appear only if the app records them (e.g. Microsoft.Extensions.AI
    `EnableSensitiveData`); traces are deleted after 30 days.
  - "Data and credentials": login from `LANGFUSE_INIT_USER_*`, created on
    first start only.

- [ ] **Step 2: Run** `npx -y markdownlint-cli2 README.md docker/README.md`.
  Expected: 0 issues. Check the template's keys match `config.conf`'s.

- [ ] **Step 3: Hold the commit** until the owner
  approves and verifies (CLAUDE.md). Planned commit:
  `docker/README.md README.md
  docs/superpowers/specs/2026-12-19-langfuse-llmtrace-design.md
  docs/superpowers/plans/2026-12-19-langfuse-llmtrace.md`: `docs(docker):
  document the llmtrace group`.

## Manual verification (owner, Docker needed)

1. `devinfra up llmtrace`, open `http://langfuse.pcc.localhost`, log in.
2. Ask DndMcp a question; its trace appears in project `devinfra` within a
   few seconds; a plain page load does not.
3. `devinfra up obs`: the same request still shows in Grafana → Tempo.
