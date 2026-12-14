defmodule KvWeb.Application do
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    Logger.info("kv_web on #{node()} using router #{Application.fetch_env!(:kv_web, :router)}")

    children = [
      {Phoenix.PubSub, name: KvWeb.PubSub},
      KvWeb.Endpoint
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: KvWeb.Supervisor)
  end
end
