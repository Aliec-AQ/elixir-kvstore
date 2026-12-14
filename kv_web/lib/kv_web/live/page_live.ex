defmodule KvWeb.PageLive do
  @moduledoc "Single page: put/get/delete a key, plus live cluster stats."
  use Phoenix.LiveView
  alias KVStore.Client

  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(3_000, :refresh)
    {:ok, socket |> assign(result: nil) |> load_stats()}
  end

  def handle_info(:refresh, socket), do: {:noreply, load_stats(socket)}

  def handle_event("run", %{"key" => key, "value" => value, "op" => op}, socket) do
    key = String.trim(key)

    result =
      case op do
        "put" -> Client.put(router(), key, value)
        "get" -> Client.get(router(), key)
        "delete" -> Client.delete(router(), key)
      end

    {:noreply, assign(socket, result: {op, key, result})}
  end

  defp router, do: Application.fetch_env!(:kv_web, :router)

  defp load_stats(socket) do
    stats =
      case Client.info(router()) do
        %{nodes: nodes} = info ->
          total = with {:ok, keys} <- Client.keys(router()), do: length(keys), else: (_ -> "?")
          %{rf: info.replication_factor, total: total, nodes: Enum.sort(nodes)}

        error ->
          error
      end

    assign(socket, stats: stats)
  end

  def render(assigns) do
    ~H"""
    <header>
      <h1>KVStore</h1>
      <span class="pill">router <code><%= router() %></code></span>
    </header>

    <section class="card">
      <h2>Keys</h2>
      <form phx-submit="run">
        <input name="key" placeholder="key" required autocomplete="off" />
        <input name="value" placeholder="value (for put)" autocomplete="off" />
        <div class="actions">
          <button name="op" value="put">Put</button>
          <button name="op" value="get" class="secondary">Get</button>
          <button name="op" value="delete" class="danger">Delete</button>
        </div>
      </form>
      <div :if={@result} class={["result", status(@result)]}>
        <span class="op"><%= elem(@result, 0) %> <code><%= elem(@result, 1) %></code></span>
        <pre><%= format(elem(@result, 2)) %></pre>
      </div>
    </section>

    <section class="card">
      <h2>Cluster <span class="live">live</span></h2>
      <%= case @stats do %>
        <% %{} = stats -> %>
          <div class="tiles">
            <div class="tile"><b><%= stats.total %></b><span>keys</span></div>
            <div class="tile"><b><%= length(stats.nodes) %></b><span>servers</span></div>
            <div class="tile"><b><%= stats.rf %></b><span>replication factor</span></div>
          </div>
          <table>
            <tr><th>Server</th><th class="num">Keys (incl. replicas)</th></tr>
            <tr :for={{node, info} <- stats.nodes}>
              <td><code><%= node %></code></td>
              <td class={["num", node_keys(info) == "down" && "err"]}><%= node_keys(info) %></td>
            </tr>
          </table>
        <% error -> %>
          <p class="result err">Cannot reach router: <code><%= inspect(error) %></code></p>
      <% end %>
    </section>
    """
  end

  defp status({_, _, :ok}), do: "ok"
  defp status({_, _, {:ok, _}}), do: "ok"
  defp status(_), do: "err"

  defp format(:ok), do: "ok"
  defp format({:ok, value}) when is_binary(value), do: value
  defp format({:ok, value}), do: inspect(value)
  defp format({:error, reason}), do: "error: #{inspect(reason)}"
  defp format(other), do: inspect(other)

  defp node_keys(%{keys: n}) when is_integer(n), do: n
  defp node_keys(_), do: "down"
end
