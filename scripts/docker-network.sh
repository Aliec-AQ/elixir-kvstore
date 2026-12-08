#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

NETWORK=kvstore-net
IMAGE=kvstore:local
COOKIE=${KV_COOKIE:-kvstore}

usage() {
  echo "Usage: $0 up [number-of-servers] | down | shell" >&2
  exit 2
}

remove_cluster() {
  local containers
  containers=$(docker ps -aq --filter "label=kvstore.network=$NETWORK")
  if [[ -n "$containers" ]]; then
    # shellcheck disable=SC2086
    docker rm -f $containers >/dev/null
  fi
  docker network rm "$NETWORK" >/dev/null 2>&1 || true
}

command=${1:-}
case "$command" in
  up)
    n=${2:-3}
    [[ "$n" =~ ^[1-9][0-9]*$ ]] || { echo "Server count must be a positive integer." >&2; exit 2; }
    initial_keys=${KV_INITIAL_KEYS:-10000}
    [[ "$initial_keys" =~ ^[0-9]+$ ]] || { echo "KV_INITIAL_KEYS must be a non-negative integer." >&2; exit 2; }
    if docker network inspect "$NETWORK" >/dev/null 2>&1; then
      echo "Network '$NETWORK' already exists. Run '$0 down' before starting another cluster." >&2
      exit 1
    fi

    docker build -t "$IMAGE" .
    docker network create "$NETWORK" >/dev/null

    seeds=""
    for i in $(seq 1 "$n"); do
      seeds="${seeds:+$seeds,}kv$i@kv$i"
    done

    for i in $(seq 1 "$n"); do
      echo "Starting server kv$i@kv$i"
      docker run -d \
        --name "kvstore-kv$i" \
        --hostname "kv$i" \
        --network "$NETWORK" \
        --label "kvstore.network=$NETWORK" \
        --label kvstore.role=server \
        -e KV_ROLE=server \
        -e "KV_SERVERS=$seeds" \
        -e "KV_RF=${KV_RF:-3}" \
        -e KV_LOG_LEVEL=info \
        "$IMAGE" elixir --sname "kv$i" --cookie "$COOKIE" -S mix run --no-halt >/dev/null
    done

    echo "Starting interactive router IEx node"
    docker run -dit \
      --name kvstore-iex \
      --hostname iex \
      --network "$NETWORK" \
      --label "kvstore.network=$NETWORK" \
      --label kvstore.role=router \
      --label "kvstore.servers=$n" \
      -e KV_ROLE=router \
      -e "KV_SERVERS=$seeds" \
      -e "KV_RF=${KV_RF:-3}" \
      -e KV_LOG_LEVEL=info \
      "$IMAGE" iex --sname iex --cookie "$COOKIE" -S mix run --no-halt >/dev/null

    echo "Started $n server container(s) and the IEx router on Docker network '$NETWORK'."
    if (( initial_keys > 0 )); then
      echo "Seeding $initial_keys key(s)..."
      seed_code=''
      read -r -d '' seed_code <<'ELIXIR' || true
expected = String.to_integer(System.get_env("KV_EXPECTED_SERVERS"))
count = String.to_integer(System.get_env("KV_INITIAL_KEYS"))

case KVStore.Client.await_cluster(node(), expected, 30_000) do
  :ok ->
    Enum.each(1..count, fn index ->
      case KVStore.Router.put("seed:#{index}", index) do
        :ok ->
          if rem(index, 1000) == 0, do: IO.puts("  seeded #{index}/#{count}")

        error ->
          IO.puts(:stderr, "Failed to seed key #{index}: #{inspect(error)}")
          System.halt(1)
      end
    end)

  {:error, :timeout} ->
    IO.puts(:stderr, "Timed out waiting for #{expected} server(s) before seeding.")
    System.halt(1)
end
ELIXIR

      docker exec \
        -e "KV_EXPECTED_SERVERS=$n" \
        -e "KV_INITIAL_KEYS=$initial_keys" \
        kvstore-iex \
        elixir --sname seed --cookie "$COOKIE" -S mix run -e "$seed_code"
    else
      echo "Skipping initial seeding (KV_INITIAL_KEYS=0)."
    fi
    echo "Attach to IEx with: $0 shell"
    echo "View network stats with: scripts/docker-stats.sh"
    ;;
  down)
    remove_cluster
    echo "Removed the KVStore Docker network and its containers."
    ;;
  shell)
    docker container inspect kvstore-iex >/dev/null 2>&1 || {
      echo "IEx container is not running. Start the cluster with '$0 up [N]'." >&2
      exit 1
    }
    exec docker attach kvstore-iex
    ;;
  *)
    usage
    ;;
esac