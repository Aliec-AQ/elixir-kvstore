import Config

if router = System.get_env("KV_ROUTER") do
  config :kv_web, router: String.to_atom(router)
end

if port = System.get_env("PORT") do
  config :kv_web, KvWeb.Endpoint, http: [ip: {0, 0, 0, 0}, port: String.to_integer(port)]
end

if secret = System.get_env("SECRET_KEY_BASE") do
  config :kv_web, KvWeb.Endpoint, secret_key_base: secret
end
