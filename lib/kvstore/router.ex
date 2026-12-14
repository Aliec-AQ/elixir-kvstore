defmodule KVStore.Router do
  @moduledoc """
  The entry point for clients, running on the router node.

  The router owns no data.  For every request it

    1. asks `KVStore.Membership` which servers are alive,
    2. asks `KVStore.HashRing` which of them should hold the key,
    3. forwards the request to those nodes and combines the answers.

  ## TODO

  * **version 1** -- `put/2`, `get/1`, `delete/1` and `keys/0`.  With
    `replication_factor: 1` there is a single copy of each key, so every
    request goes to exactly one server: the primary.
  * **version 2** -- the same four functions, now that `replicas/1` returns
    three nodes instead of one.  Where does a write go?  Where does a read go
    when a replica is down?
  """

  alias KVStore.{HashRing, Membership, Server}

  @type key :: term()
  @type value :: term()

  @doc """
  Stores `value` under `key` on every replica, in parallel (W = N).

  Succeeds as long as at least one replica took the write: under our failure
  model a replica that does not answer is dead, and refusing the write would
  make its whole share of the key space unwritable.  Rebalancing restores the
  missing copies once membership notices the failure.
  """
  @spec put(key(), value()) :: :ok | {:error, term()}
  def put(key, value) do
    case replicas(key) do
      [] ->
        {:error, :no_servers}

      replicas ->
        results = on_replicas(replicas, fn node -> Server.put(node, key, value) end)
        if :ok in results, do: :ok, else: hd(results)
    end
  end

  @doc """
  Reads `key` from one replica (R = 1), walking down the preference list.

  Since every acknowledged write reached every live replica, the first node
  that has the key holds its latest value, and a read usually costs a single
  message.  A replica that is down, or that just joined and has not received
  its data yet, is skipped.  An unreachable node never turns into
  `:not_found`: that is only returned if some replica actually said so.
  """
  @spec get(key()) :: {:ok, value()} | {:error, :not_found | term()}
  def get(key) do
    case replicas(key) do
      [] ->
        {:error, :no_servers}

      replicas ->
        Enum.reduce_while(replicas, nil, fn node, miss ->
          case Server.get(node, key) do
            {:ok, value} -> {:halt, {:ok, value}}
            {:error, :not_found} -> {:cont, {:error, :not_found}}
            {:error, _reason} = error -> {:cont, miss || error}
          end
        end)
    end
  end

  @doc "Removes `key`.  Succeeds whether or not the key existed."
  @spec delete(key()) :: :ok | {:error, term()}
  def delete(key) do
    case replicas(key) do
      [] ->
        {:error, :no_servers}

      replicas ->
        replicas
        |> on_replicas(fn node -> Server.delete(node, key) end)
        |> Enum.reduce_while(:ok, fn
          :ok, acc -> {:cont, acc}
          {:error, reason}, _acc -> {:halt, {:error, reason}}
        end)
    end
  end

  # Calls `fun` on every node in parallel; replies come back in node order.
  # Server.safe_call/2 already turns a dead node into {:error, ...}, so the
  # task timeout is only a backstop, set just above the server call timeout.
  defp on_replicas(nodes, fun) do
    nodes
    |> Task.async_stream(fun,
      max_concurrency: length(nodes),
      timeout: KVStore.request_timeout() + 500,
      on_timeout: :kill_task
    )
    |> Enum.map(fn
      {:ok, reply} -> reply
      {:exit, reason} -> {:error, {:task_failed, reason}}
    end)
  end

  @doc """
  Every key currently stored in the cluster, each one once, sorted.

  Hint: `:erpc.multicall(nodes, module, function, args, timeout)` runs the same
  call on many nodes in parallel and returns one `{:ok, result}` or
  `{:error, reason}` per node.  It never raises, which is what you want when
  talking to a cluster where a node might be missing.
  """
  @spec keys() :: {:ok, [key()]} | {:error, term()}
  def keys do
    case Membership.servers() do
      [] ->
        {:error, :no_servers}

      servers ->
        keys =
          servers
          |> :erpc.multicall(Server, :local_keys, [], KVStore.request_timeout())
          |> Enum.flat_map(fn
            {:ok, keys} when is_list(keys) -> keys
            _ -> []
          end)
          |> Enum.uniq()
          |> Enum.sort()

        {:ok, keys}
    end
  end

  @doc "The nodes that should hold `key`, most preferred first."
  @spec replicas(key()) :: [node()]
  def replicas(key), do: HashRing.preference_list(key, Membership.servers(), KVStore.rf())

  @doc "The live server nodes, as seen by this router."
  @spec servers() :: [node()]
  defdelegate servers(), to: Membership

  @doc "Per-node summary of the cluster; handy from a remote shell."
  @spec info() :: map()
  def info do
    nodes = Membership.servers()

    per_node =
      nodes
      |> :erpc.multicall(Server, :info, [], KVStore.request_timeout())
      |> Enum.zip(nodes)
      |> Map.new(fn
        {{:ok, info}, node} -> {node, info}
        {other, node} -> {node, other}
      end)

    %{router: node(), servers: nodes, replication_factor: KVStore.rf(), nodes: per_node}
  end
end
