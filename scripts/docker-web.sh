#!/usr/bin/env bash
# Runs the Phoenix frontend on the kvstore Docker network.
#   scripts/docker-web.sh up | down | logs
# Start the cluster first with: scripts/docker-network.sh up [N]
set -euo pipefail
cd "$(dirname "$0")/.."

NETWORK=kvstore-net
IMAGE=kvstore-web:local
CONTAINER=kvstore-web
COOKIE=${KV_COOKIE:-kvstore}
ROUTER=${KV_ROUTER:-iex@iex}
PORT=${KV_WEB_PORT:-4000}

case ${1:-} in
  up)
    docker network inspect "$NETWORK" >/dev/null 2>&1 || {
      echo "Network '$NETWORK' not found. Run 'scripts/docker-network.sh up [N]' first." >&2
      exit 1
    }
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    docker build -f kv_web/Dockerfile -t "$IMAGE" .
    docker run -d \
      --name "$CONTAINER" \
      --hostname web \
      --network "$NETWORK" \
      --label "kvstore.network=$NETWORK" \
      --label kvstore.role=web \
      -p "$PORT:4000" \
      -e "KV_ROUTER=$ROUTER" \
      -e "KV_COOKIE=$COOKIE" \
      "$IMAGE" >/dev/null
    echo "Frontend running at http://localhost:$PORT (router: $ROUTER)"
    ;;
  down)
    docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
    echo "Removed $CONTAINER."
    ;;
  logs)
    exec docker logs -f "$CONTAINER"
    ;;
  *)
    echo "Usage: $0 up | down | logs" >&2
    exit 2
    ;;
esac
