defmodule KvWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :kv_web

  @session_options [store: :cookie, key: "_kv_web_key", signing_salt: "kvsess"]

  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]

  plug Plug.Static, at: "/assets/phoenix", from: {:phoenix, "priv/static"}
  plug Plug.Static, at: "/assets/lv", from: {:phoenix_live_view, "priv/static"}
  plug Plug.Static, at: "/", from: :kv_web, only: ~w(app.css)

  plug Plug.Session, @session_options
  plug KvWeb.Router
end
