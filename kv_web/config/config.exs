import Config

config :kv_web, KvWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  url: [host: "localhost"],
  http: [ip: {0, 0, 0, 0}, port: 4000],
  server: true,
  check_origin: false,
  secret_key_base: "kv-web-default-secret-key-base-change-me-via-SECRET_KEY_BASE-0123456789",
  live_view: [signing_salt: "kvstore-lv-salt"],
  pubsub_server: KvWeb.PubSub,
  render_errors: [formats: [html: KvWeb.ErrorHTML], layout: false]

# The router node KVStore.Client talks to (overridden by KV_ROUTER).
config :kv_web, router: :"iex@iex"

config :phoenix, :json_library, Jason
config :logger, level: :info
