#!/usr/bin/env bash
set -euo pipefail

COOKIE=${KV_COOKIE:-kvstore}
CONTAINER=kvstore-iex

if ! docker container inspect "$CONTAINER" >/dev/null 2>&1; then
  echo "IEx container is not running. Start the cluster with scripts/docker-network.sh up [N]." >&2
  exit 1
fi

n=$(docker inspect --format '{{ index .Config.Labels "kvstore.servers" }}' "$CONTAINER")
if [[ ! "$n" =~ ^[1-9][0-9]*$ ]]; then
  echo "Could not determine expected server count from container labels." >&2
  exit 1
fi

code=''
read -r -d '' code <<'ELIXIR' || true
expected = String.to_integer(System.get_env("KV_EXPECTED_SERVERS"))
deadline = System.monotonic_time(:millisecond) + 5_000

wait_until_ready = fn wait_until_ready ->
  view = KVStore.Membership.view()

  cond do
    view.status == :ready -> {:ok, view}
    System.monotonic_time(:millisecond) >= deadline -> {:error, :timeout}
    true ->
      Process.sleep(100)
      wait_until_ready.(wait_until_ready)
  end
end

case wait_until_ready.(wait_until_ready) do
  {:ok, _view} ->
    info = KVStore.Router.info()
    nodes = Map.values(info.nodes)
    key_counts =
      Enum.flat_map(nodes, fn
        %{keys: count} when is_integer(count) -> [count]
        _ -> []
      end)

    IO.puts("KVStore network statistics")
    IO.puts("Router: #{info.router}")
    IO.puts("Live servers: #{length(info.servers)} (configured: #{expected})")
    IO.puts("Replication factor: #{info.replication_factor}")
    if length(info.servers) < expected do
      IO.puts("Warning: one or more configured servers are unavailable.")
    end
    Enum.each(info.nodes, fn {node, stats} ->
      case stats do
        %{keys: count} -> IO.puts("  #{node}: #{count} key(s)")
        other -> IO.puts("  #{node}: unavailable (#{inspect(other)})")
      end
    end)
    IO.puts("Total stored key copies: #{Enum.sum(key_counts)}")

  {:error, :timeout} ->
    IO.puts(:stderr, "Timed out waiting for the membership view to become ready.")
    System.halt(1)
end
ELIXIR

docker exec \
  -e "KV_EXPECTED_SERVERS=$n" \
  "$CONTAINER" \
  elixir --sname stats --cookie "$COOKIE" -S mix run -e "$code"