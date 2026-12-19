#!/usr/bin/env bash
# Checks that each compose profile resolves to the expected set of services.
# Offline: uses `docker compose config`, so no Docker daemon is needed.
# Usage: docker/test-profiles.sh
set -euo pipefail

cd "$(dirname "$0")"

core="postgres postgres-ext-init proxy redis"
ai="mineru ollama qdrant"
auth="keycloak keycloak-db-init mailpit"
dnd="dnd-app-role-init"
obs="cadvisor gpu-exporter grafana node-exporter otel-collector prometheus tempo"
ml="mlflow mlflow-db-init"
tools="ntfy pgadmin portainer postgres-mcp redisinsight searxng"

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
DND_APP_PASSWORD=p_test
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
expect "ml" "$core $ml" --profile ml
expect "tools" "$core $tools" --profile tools
expect "all" "$core $ai $auth $dnd $obs $ml $tools" --profile '*'

# Naming a service activates its profile and pulls in what it depends on.
expect "targeted: qdrant" "qdrant" -- qdrant
expect "targeted: grafana" "grafana prometheus tempo" -- grafana
expect "targeted: keycloak" "postgres keycloak-db-init keycloak" -- keycloak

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
  ! grep -Eq 'pcc-dev|pcc-grafana-dev|admin@pcc\.dev|"admin"|[^.a-z_]pcc[^.a-z_]' "$tmp/resolved.json"
}
uses_config_values() {
  [[ $(grep -o 'u_test' "$tmp/resolved.json" | wc -l) -ge 6 && $(grep -c 'p_test' "$tmp/resolved.json") -ge 6 ]]
}
check "no user or password built into compose.yaml" no_builtin_credentials
check "users and passwords expand from config.conf" uses_config_values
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
wrapper "stop active group" "--profile * stop mineru ollama qdrant" stop ai
wrapper "stop group + service" "--profile * stop keycloak keycloak-db-init mailpit redis" stop auth redis
wrapper "restart group" "--profile * restart mlflow mlflow-db-init" restart ml
wrapper "logs group" "--profile * logs -f mlflow mlflow-db-init" logs -f ml
wrapper "stop never falls back to stop-all" "--profile * stop qdrant" stop qdrant

if ((failures)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
