#!/usr/bin/env bash
# One-time copy of the PersonalCommandCenter volumes into devinfra's volumes.
# Sources are mounted read-only. Refuses (writes nothing) if any container of
# either stack runs, a source volume is missing, or a destination holds a file.
set -euo pipefail

SRC_PROJECT=personalcommandcenter
DST_PROJECT=devinfra

# source volume : destination volume : short name (compose volume key)
PAIRS=(
  "personalcommandcenter_pcc-postgres:devinfra_postgres-data:postgres-data"
  "personalcommandcenter_qdrant-data:devinfra_qdrant-data:qdrant-data"
  "personalcommandcenter_ollama-data:devinfra_ollama-data:ollama-data"
)

die() { echo "refusing: $*" >&2; exit 1; }

# 1. Both stacks must be down.
for project in "$SRC_PROJECT" "$DST_PROJECT"; do
  running=$(docker ps --filter "label=com.docker.compose.project=$project" --format '{{.Names}}')
  if [ -n "$running" ]; then
    die "stack '$project' has running containers: $(echo "$running" | tr '\n' ' ')- stop it first (docker compose down)"
  fi
done

# 2. Check every pair before any write: source exists, destination empty or absent.
for pair in "${PAIRS[@]}"; do
  IFS=: read -r src dst _ <<<"$pair"
  docker volume inspect "$src" >/dev/null 2>&1 || die "source volume '$src' is missing"
  if docker volume inspect "$dst" >/dev/null 2>&1; then
    docker run --rm -v "$dst:/to" alpine sh -c '[ -z "$(ls -A /to)" ]' \
      || die "destination volume '$dst' is not empty"
  fi
done

# 3. Copy.
compose_version=$(docker compose version --short)
for pair in "${PAIRS[@]}"; do
  IFS=: read -r src dst name <<<"$pair"
  if ! docker volume inspect "$dst" >/dev/null 2>&1; then
    docker volume create \
      --label "com.docker.compose.project=$DST_PROJECT" \
      --label "com.docker.compose.volume=$name" \
      --label "com.docker.compose.version=$compose_version" \
      "$dst" >/dev/null
  fi
  echo "== $src -> $dst"
  echo "before:"
  docker run --rm -v "$src:/from:ro" -v "$dst:/to" alpine sh -c 'du -sh /from /to'
  docker run --rm -v "$src:/from:ro" -v "$dst:/to" debian:stable-slim cp -a --sparse=always /from/. /to/
  echo "after:"
  docker run --rm -v "$src:/from:ro" -v "$dst:/to" alpine sh -c 'du -sh /from /to'
done
echo "done"
