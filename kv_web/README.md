# kv_web — Phoenix LiveView frontend for KVStore

One page: a form to put / get / delete a key, and a cluster panel
(total keys, servers, replication factor, keys per server) that refreshes
every 3 s.

The app is its own Erlang node (`web@web`, cookie `kvstore`) and talks to the
router node (`iex@iex` by default) with `KVStore.Client`, i.e. over `:erpc`.
It depends on the kvstore project as a path dependency with `runtime: false`,
so the `:kvstore` application is never started inside it.

## Run with Docker

    scripts/docker-network.sh up 3     # cluster + router + 10k seed keys
    scripts/docker-web.sh up           # frontend on http://localhost:4000

    scripts/docker-web.sh logs
    scripts/docker-web.sh down         # (docker-network.sh down also removes it)

Environment: `KV_ROUTER` (router node, default `iex@iex`), `KV_COOKIE`
(default `kvstore`), `KV_WEB_PORT` (host port, default 4000),
`SECRET_KEY_BASE` (optional, inside the container).

## Run locally

    cd kv_web && mix deps.get
    KV_ROUTER=router@$(hostname -s) elixir --sname web --cookie kvstore -S mix run --no-halt

Values entered in the UI are stored as strings; values written by other
clients (integers, maps, …) are shown with `inspect/1`.
