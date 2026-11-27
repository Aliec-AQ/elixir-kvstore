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

  @doc "Stores `value` under `key`."
  @spec put(key(), value()) :: :ok | {:error, term()}
  def put(key, value) do
    case replicas(key) do
      [] ->
        {:error, :no_servers}

      replicas ->
        replicas
        |> Enum.map(fn node -> Server.put(node, key, value) end)
        |> Enum.reduce_while(:ok, fn
          :ok, acc -> {:cont, acc}
          {:error, reason}, _acc -> {:halt, {:error, reason}}
        end)
    end
  end

  @doc "Reads `key`."
  @spec get(key()) :: {:ok, value()} | {:error, :not_found | term()}
  def get(key) do
    case replicas(key) do
      [] ->
        {:error, :no_servers}

      replicas ->
        replicas
        |> Enum.map(fn node -> Server.get(node, key) end)
        |> Enum.reduce_while({:error, :not_found}, fn
          {:ok, value}, _acc -> {:halt, {:ok, value}}
          {:error, :not_found}, acc -> {:cont, acc}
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
        |> Enum.map(fn node -> Server.delete(node, key) end)
        |> Enum.reduce_while(:ok, fn
          :ok, acc -> {:cont, acc}
          {:error, reason}, _acc -> {:halt, {:error, reason}}
        end)
    end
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
