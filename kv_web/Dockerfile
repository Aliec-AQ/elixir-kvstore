# Build from the kvstore project root:
#   docker build -f kv_web/Dockerfile -t kvstore-web:local .
FROM elixir:1.17-alpine

ENV MIX_ENV=prod
WORKDIR /app

# The kvstore project (path dependency of kv_web, provides KVStore.Client).
COPY mix.exs mix.lock ./
COPY config ./config
COPY lib ./lib

WORKDIR /app/kv_web
COPY kv_web/mix.exs ./
COPY kv_web/config ./config
RUN mix local.hex --force && mix local.rebar --force && mix deps.get --only prod

COPY kv_web/lib ./lib
COPY kv_web/priv ./priv
RUN mix compile

EXPOSE 4000
# A distributed node (same cookie as the cluster) so KVStore.Client's :erpc works.
CMD ["sh", "-c", "exec elixir --sname \"${KV_WEB_NAME:-web}\" --cookie \"${KV_COOKIE:-kvstore}\" -S mix run --no-halt"]
