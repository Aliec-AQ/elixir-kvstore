FROM elixir:1.17-alpine

WORKDIR /app

COPY mix.exs mix.lock ./
COPY config ./config
RUN mix local.hex --force && mix local.rebar --force && mix deps.get

COPY lib ./lib
RUN mix compile

CMD ["mix", "run", "--no-halt"]