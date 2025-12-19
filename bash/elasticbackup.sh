#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   ./backupelastic.sh [index_name]
#
# Override via env vars if needed:
#   ES_URL=http://127.0.0.1:9200
#   LIMIT=100
#   CONCURRENCY=1
#   SCROLLTIME=10m
#   RETRIES=5
#   RETRY_DELAY=5000   # ms
#   DEBUG=0            # 1 to enable elasticdump --debug
#   TIMESTAMP=20251114-162300  # optional fixed timestamp

INDEX="${1:-ccsconfig_service}"
ES_URL="${ES_URL:-http://127.0.0.1:9200}"
LIMIT="${LIMIT:-100}"
CONCURRENCY="${CONCURRENCY:-1}"
SCROLLTIME="${SCROLLTIME:-10m}"
RETRIES="${RETRIES:-5}"
RETRY_DELAY="${RETRY_DELAY:-5000}"
DEBUG="${DEBUG:-0}"
TIMESTAMP="${TIMESTAMP:-$(date '+%Y%m%d-%H%M%S')}"

OUT_DIR="$(pwd)"
BASE="${INDEX}.${TIMESTAMP}"

MAP_JSON="${OUT_DIR}/${BASE}.mapping.json"
DATA_JSON="${OUT_DIR}/${BASE}.data.json"
MAP_GZ="${MAP_JSON}.gz"
DATA_GZ="${DATA_JSON}.gz"

# Optional: clear proxies that can break localhost calls
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY || true

need() { command -v "$1" >/dev/null 2>&1 || { echo "Missing '$1' – please install it."; exit 1; }; }
need elasticdump
need curl
need gzip

# Reachability & index check
curl -fsS "${ES_URL}" >/dev/null || { echo "Cannot reach Elasticsearch at ${ES_URL}"; exit 1; }
curl -fsS "${ES_URL}/${INDEX}" >/dev/null || { echo "Index '${INDEX}' not found at ${ES_URL}"; exit 1; }

echo "==> Dumping index '${INDEX}' from ${ES_URL} to ${OUT_DIR}"
echo "==> Timestamp: ${TIMESTAMP}"

# Expected doc count (best effort)
ES_COUNT="$(curl -fsS "${ES_URL}/${INDEX}/_count?filter_path=count" | sed -E 's/[^0-9]//g' || true)"
echo "Expected documents (from ES): ${ES_COUNT:-unknown}"

DEBUG_FLAG=""
[ "${DEBUG}" = "1" ] && DEBUG_FLAG="--debug"

echo "→ Exporting mapping to ${MAP_JSON}"
elasticdump \
  --input="${ES_URL}/${INDEX}" \
  --output="${MAP_JSON}" \
  --type=mapping \
  --retryAttempts="${RETRIES}" \
  --retryDelay="${RETRY_DELAY}" \
  ${DEBUG_FLAG}

echo "→ Exporting data to ${DATA_JSON} (limit=${LIMIT}, concurrency=${CONCURRENCY})"
elasticdump \
  --input="${ES_URL}/${INDEX}" \
  --output="${DATA_JSON}" \
  --type=data \
  --limit="${LIMIT}" \
  --concurrency="${CONCURRENCY}" \
  --scrollTime="${SCROLLTIME}" \
  --retryAttempts="${RETRIES}" \
  --retryDelay="${RETRY_DELAY}" \
  ${DEBUG_FLAG}

echo "→ Compressing"
gzip -f "${MAP_JSON}" "${DATA_JSON}"

# Verify counts (best effort)
if command -v zcat >/dev/null 2>&1; then
  FILE_COUNT="$(zcat "${DATA_GZ}" | wc -l | tr -d '[:space:]')"
else
  FILE_COUNT="$(gzip -dc "${DATA_GZ}" | wc -l | tr -d '[:space:]')"
fi

echo "ES count: ${ES_COUNT:-unknown}"
echo "Dump lines: ${FILE_COUNT:-unknown}"
if [ -n "${ES_COUNT}" ] && [ -n "${FILE_COUNT}" ] && [ "${ES_COUNT}" = "${FILE_COUNT}" ]; then
  echo "✅ Verified: all documents exported."
else
  echo "⚠️  Counts differ or unknown. If needed, re-run with smaller LIMIT (e.g., LIMIT=50)."
fi

echo "Done:"
echo "  ${MAP_GZ}"
echo "  ${DATA_GZ}"
