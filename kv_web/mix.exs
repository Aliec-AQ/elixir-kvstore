defmodule KvWeb.MixProject do
  use Mix.Project

  def project do
    [
      app: :kv_web,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [mod: {KvWeb.Application, []}, extra_applications: [:logger]]
  end

  defp deps do
    [
      # The kvstore project, for KVStore.Client.  `runtime: false`: we only
      # need its modules, we must NOT start the :kvstore application here.
      {:kvstore, path: "..", runtime: false},
      {:phoenix, "~> 1.7"},
      {:phoenix_live_view, "~> 1.0"},
      {:phoenix_html, "~> 4.1"},
      {:bandit, "~> 1.5"},
      {:jason, "~> 1.4"}
    ]
  end
end
