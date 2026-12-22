#!/usr/bin/env bash
# Checks that each compose profile resolves to the expected set of services.
# Offline: uses `docker compose config`, so no Docker daemon is needed.
# Usage: docker/test-profiles.sh
set -euo pipefail

cd "$(dirname "$0")"

core="postgres postgres-ext-init proxy redis"
ai="ollama qdrant"
auth="keycloak keycloak-db-init mailpit"
dnd="dnd-app-role-init seaweedfs seaweedfs-init"
obs="cadvisor gpu-exporter grafana node-exporter otel-collector prometheus tempo"
image="comfyui comfyui-models"
ml="mlflow mlflow-db-init"
tools="ntfy pgadmin portainer postgres-mcp redisinsight searxng"
llmtrace="clickhouse langfuse-db-init langfuse-web langfuse-worker otel-collector seaweedfs seaweedfs-init"

failures=0

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# config.conf is git-ignored and personal, so the checks use their own throwaway one. Every value
# is a marker, to prove compose takes it from the file.
cat >"$tmp/test.conf" <<'CONF'
COMPOSE_PROFILES=
POSTGRES_USER=u_test
POSTGRES_PASSWORD=p_test
POSTGRES_DB=d_test
KC_BOOTSTRAP_ADMIN_USERNAME=u_test
KC_BOOTSTRAP_ADMIN_PASSWORD=p_test
GRAFANA_ADMIN_USER=u_test
GRAFANA_ADMIN_PASSWORD=p_test
PGADMIN_EMAIL=e_test@example.com
PGADMIN_PASSWORD=p_test
SEARXNG_SECRET=p_test
LANGFUSE_INIT_USER_EMAIL=e_test@example.com
LANGFUSE_INIT_USER_PASSWORD=p_test
LANGFUSE_PUBLIC_KEY=pk-lf-p_test
LANGFUSE_SECRET_KEY=sk-lf-p_test
LANGFUSE_NEXTAUTH_SECRET=p_test
LANGFUSE_SALT=p_test
LANGFUSE_ENCRYPTION_KEY=p_test
CLICKHOUSE_PASSWORD=p_test
SEAWEEDFS_ACCESS_KEY=u_test
SEAWEEDFS_SECRET_KEY=p_test
SEAWEEDFS_DND_ACCESS_KEY=u_test
SEAWEEDFS_DND_SECRET_KEY=p_test
CONF
export DEVINFRA_CONFIG=$tmp/test.conf

dc() { COMPOSE_PROFILES='' docker compose --env-file "$DEVINFRA_CONFIG" "$@"; }

# expect "<label>" "<expected services>" [global compose args...] [-- service...]
expect() {
  local label=$1 want got
  want=$(tr ' ' '\n' <<<"$2" | sort -u | grep .)
  shift 2
  local -a global=() targets=()
  while (($#)); do
    if [[ $1 == -- ]]; then shift; targets=("$@"); break; fi
    global+=("$1"); shift
  done
  # `config --services` ignores named services, so read the service keys from the JSON instead.
  got=$(dc "${global[@]}" config --format json "${targets[@]}" |
    python3 -c 'import json, sys; print(*sorted(json.load(sys.stdin)["services"]), sep="\n")')
  if [[ "$want" == "$got" ]]; then
    echo "ok   $label"
  else
    echo "FAIL $label"
    diff <(echo "$want") <(echo "$got") | sed 's/^/       /' || true
    failures=$((failures + 1))
  fi
}

expect "core only" "$core"
expect "ai" "$core $ai" --profile ai
expect "auth" "$core $auth" --profile auth
expect "dnd" "$core $dnd" --profile dnd
expect "obs" "$core $obs" --profile obs
expect "image" "$core $image" --profile image
expect "ml" "$core $ml" --profile ml
expect "tools" "$core $tools" --profile tools
expect "llmtrace" "$core $llmtrace" --profile llmtrace
expect "all" "$core $ai $auth $dnd $image $obs $ml $tools $llmtrace" --profile '*'

# Naming a service activates its profile and pulls in what it depends on.
expect "targeted: qdrant" "qdrant" -- qdrant
expect "targeted: grafana" "grafana prometheus tempo" -- grafana
expect "targeted: keycloak" "postgres keycloak-db-init keycloak" -- keycloak
expect "targeted: langfuse-web" \
  "clickhouse langfuse-db-init langfuse-web postgres redis seaweedfs seaweedfs-init" -- langfuse-web

# Fixed project and network name, so projects can join the stack as an external network.
names=$(dc config --format json |
  python3 -c 'import json, sys; c = json.load(sys.stdin); print(c["name"], c["networks"]["default"]["name"])')
if [[ $names == "devinfra devinfra" ]]; then echo "ok   project/network named devinfra"; else
  echo "FAIL project/network named devinfra"
  failures=$((failures + 1))
fi

# check "<label>" <command...>   passes when the command succeeds
check() {
  local label=$1
  shift
  if "$@"; then echo "ok   $label"; else
    echo "FAIL $label"
    failures=$((failures + 1))
  fi
}

# --- credentials come only from config.conf ----------------------------------------------------
# Every user and password expands from the config file: no built-in one is left.
dc --profile '*' config --format json >"$tmp/resolved.json"
no_builtin_credentials() {
  ! grep -Eq 'pcc-dev|pcc-grafana-dev|admin@pcc\.dev|"admin"|[^.a-z_]pcc[^.a-z_]|mysalt|mysecret|miniosecret|seaweedfssecret|myredissecret|PASSWORD": "clickhouse"|0{64}' "$tmp/resolved.json"
}
uses_config_values() {
  [[ $(grep -o 'u_test' "$tmp/resolved.json" | wc -l) -ge 6 && $(grep -c 'p_test' "$tmp/resolved.json") -ge 6 ]]
}
check "no user or password built into compose.yaml" no_builtin_credentials
check "users and passwords expand from config.conf" uses_config_values
# Langfuse starts only after its database and bucket exist and ClickHouse is healthy.
langfuse_waits_for_storage() {
  python3 - "$tmp/resolved.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["services"]["langfuse-web"]["depends_on"]
want = {"langfuse-db-init": "service_completed_successfully",
        "seaweedfs-init": "service_completed_successfully",
        "clickhouse": "service_healthy"}
sys.exit(any(d.get(k, {}).get("condition") != v for k, v in want.items()))
PY
}
check "langfuse waits for its database, bucket and ClickHouse" langfuse_waits_for_storage
# The collector keeps sending every trace to Tempo, and sends whole traces with an LLM call to
# Langfuse, authenticated with the project's secret key.
collector_feeds_langfuse() {
  python3 - otel/config.yaml traefik/dynamic.yml "$tmp/resolved.json" <<'PY'
import json, sys, yaml
otel, traefik, resolved = (open(f).read() for f in sys.argv[1:])
c = yaml.safe_load(otel)
pipes = c["service"]["pipelines"]
lf = pipes["traces/langfuse"]
exp = c["exporters"]["otlphttp/langfuse"]
policies = c["processors"]["tail_sampling/genai"]["policies"]
router = yaml.safe_load(traefik)["http"]
env = json.loads(resolved)["services"]["otel-collector"]["environment"]
checks = {
    "tempo pipeline unchanged": pipes["traces"]["exporters"] == ["otlp/tempo"],
    "langfuse pipeline": lf["receivers"] == ["otlp"] and lf["processors"][0] == "tail_sampling/genai"
                         and lf["exporters"] == ["otlphttp/langfuse"],
    "endpoint": exp["endpoint"] == "http://langfuse-web:3000/api/public/otel",
    "auth": exp["headers"]["Authorization"] == "Bearer ${env:LANGFUSE_SECRET_KEY}",
    "project": exp["headers"]["langfuse-project-id"] == "devinfra",
    "v4 ingestion": exp["headers"]["x-langfuse-ingestion-version"] == "4",
    "gen_ai policy": any(p["type"] == "ottl_condition"
                         and any("gen_ai.operation.name" in s for s in p["ottl_condition"]["span"])
                         for p in policies),
    "collector gets key": env.get("LANGFUSE_SECRET_KEY") == "sk-lf-p_test",
    # A local model call can take tens of seconds; deciding earlier drops the trace.
    "waits for slow LLM calls": int(c["processors"]["tail_sampling/genai"]["decision_wait"].rstrip("s")) >= 60,
    "route": router["routers"]["langfuse"]["rule"] == "Host(`langfuse.pcc.localhost`)"
             and router["services"]["langfuse"]["loadBalancer"]["servers"] == [{"url": "http://langfuse-web:3000"}],
}
bad = [k for k, ok in checks.items() if not ok]
if bad: print("       failed:", ", ".join(bad))
sys.exit(bool(bad))
PY
}
check "collector sends LLM traces to Langfuse, all traces to Tempo" collector_feeds_langfuse
# The bucket job must fail unless both buckets exist afterwards: each is checked again after creating it.
bucket_init_verifies() {
  python3 - "$tmp/resolved.json" <<'PY'
import json, sys
cmd = " ".join(json.load(open(sys.argv[1]))["services"]["seaweedfs-init"]["command"])
checks_after_create = 'has_bucket "$$1"; }; };' in cmd and "s3.bucket.list" in cmd and 'grep -qw -e "$$1"' in cmd
sys.exit(not (checks_after_create and cmd.rstrip().endswith("ensure_bucket langfuse && ensure_bucket dnd-maps")))
PY
}
check "bucket job fails unless both buckets exist" bucket_init_verifies
# The D&D key must not reach Langfuse's events: every action names the dnd-maps bucket.
dnd_key_is_limited() {
  python3 - "$tmp/resolved.json" <<'PY'
import json, re, sys
cmd = " ".join(json.load(open(sys.argv[1]))["services"]["seaweedfs"]["command"])
actions = re.search(r'"name":"dnd".*?"actions":\[(.*?)\]', cmd, re.S)
sys.exit(not actions or any(not a.strip().strip('"').endswith(":dnd-maps") for a in actions[1].split(",")))
PY
}
check "the D&D key reaches only the dnd-maps bucket" dnd_key_is_limited
# The filer, master and volume ports take no key, so only S3 may listen for other containers.
only_s3_is_reachable() {
  python3 - "$tmp/resolved.json" <<'PY'
import json, sys
cmd = " ".join(json.load(open(sys.argv[1]))["services"]["seaweedfs"]["command"]).split()
sys.exit(not {"-ip.bind=127.0.0.1", "-s3.ip.bind=0.0.0.0", "-s3.port.iceberg=0", "-s3.port.lance=0"} <= set(cmd))
PY
}
check "SeaweedFS opens only its S3 port to other containers" only_s3_is_reachable
# ComfyUI's API has no password and runs whole workflows: containers on the network only.
comfyui_is_not_published() {
  python3 - traefik/dynamic.yml "$tmp/resolved.json" <<'PY'
import json, sys
sys.exit("comfyui" in open(sys.argv[1]).read() or "ports" in json.load(open(sys.argv[2]))["services"]["comfyui"])
PY
}
check "ComfyUI has no host port and no route" comfyui_is_not_published
check "a missing setting fails loudly" \
  bash -c '! COMPOSE_PROFILES= docker compose --env-file /dev/null config -q 2>/dev/null'
check "devinfra reads config.conf" ./devinfra config -q
missing_config_explains() {
  local out
  out=$(DEVINFRA_CONFIG=$tmp/none.conf ./devinfra ps 2>&1) && return 1
  [[ $out == *"README.md"* ]]
}
check "devinfra without config.conf points to the README" missing_config_explains
check "config.conf is git-ignored" git check-ignore -q config.conf

# --- devinfra wrapper: a stub `docker` prints the compose arguments it would run ---------------
# `config` calls go to the real docker, so group lookups are real.
stub=$tmp
# shellcheck disable=SC2016 # the stub expands these itself
printf '%s\n' '#!/usr/bin/env bash' \
  'for a in "$@"; do [[ $a == config ]] && exec "$REAL_DOCKER" "$@"; done' \
  'shift 7; echo "$*"' >"$stub/docker" # drop: compose --project-directory D -f F --env-file C
chmod +x "$stub/docker"

# wrapper "<label>" "<expected output>" <devinfra args...>
# Runs with COMPOSE_PROFILES=ai, as if config.conf made the ai group a default.
wrapper() {
  local label=$1 want=$2 got
  shift 2
  got=$(REAL_DOCKER=$(command -v docker) PATH="$stub:$PATH" COMPOSE_PROFILES=ai \
    ./devinfra "$@" 2>&1) || true
  if [[ "$want" == "$got" ]]; then echo "ok   devinfra $label"; else
    echo "FAIL devinfra $label"
    diff <(echo "$want") <(echo "$got") | sed 's/^/       /' || true
    failures=$((failures + 1))
  fi
}

wrapper "up groups" "--profile ai --profile obs up -d" up ai obs
wrapper "up services" $'--profile obs up -d\nup -d qdrant' up obs qdrant
wrapper "up passes flags" "--profile obs up -d --build" up --build obs
wrapper "stop active group" "--profile * stop ollama qdrant" stop ai
wrapper "stop group + service" "--profile * stop keycloak keycloak-db-init mailpit redis" stop auth redis
wrapper "restart group" "--profile * restart mlflow mlflow-db-init" restart ml
wrapper "logs group" "--profile * logs -f mlflow mlflow-db-init" logs -f ml
wrapper "stop never falls back to stop-all" "--profile * stop qdrant" stop qdrant

if ((failures)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
