defmodule KVStore.Rebalance do
  @moduledoc """
  Repairs the placement of the data after a membership change.  **Version 3.**

  `KVStore.Server` runs `run/2` in a task every time
  `KVStore.Membership` reports a change, on every node, with the same `old`
  and `new` views everywhere.  Each node looks only at the keys it stores
  locally and decides what to do with each of them.

  ## The rule

  For a local key `k`:

      old_pref = preference_list(k, old, N)   # everybody in it held k
      new_pref = preference_list(k, new, N)   # everybody in it must hold k
      owner    = the first node of old_pref that is still alive

  `owner` is guaranteed to *have* the key, which is what makes it the right
  node to do the copying -- the new primary may be a node that has just joined
  and has nothing to copy.  If I am `owner`, I

    1. copy the entry to the replicas that are new (`new_pref -- old_pref`),
    2. tell the replicas that are out (`old_pref -- new_pref`) to drop it,
    3. drop it myself if I am no longer a replica.

  If I am not `owner`, I do nothing: `owner` is taking care of it.

  ## Two rules to respect

  * **Copy before you delete.**  A key must never be in flight and absent
    everywhere at the same time.  Step 1 before steps 2 and 3, and wait for
    the copy to be acknowledged.
  * **Batch per target node.**  Build a map `%{node => [entries]}` first and
    send one message per node.  One message per key works for the few hundred
    keys of a demo and falls over at a million.

  ## TODO

  Implement `run/2`.
  """

  alias KVStore.{HashRing, Server}

  @doc "Runs one rebalancing pass.  `old` and `new` are sorted node lists."
  @spec run([node()], [node()]) :: :ok | {:error, {:merge_failed, [node()]}}
  def run(old, new) do
    replication_factor = KVStore.rf()
    local_entries = Server.local_entries()

    {merge_batches, drop_batches, keys_to_drop_locally} =
      Enum.reduce(local_entries, {%{}, %{}, []}, fn {key, value},
                                                    {merges, drops, local_drops} ->
        old_pref = HashRing.preference_list(key, old, replication_factor)
        new_pref = HashRing.preference_list(key, new, replication_factor)

        owner = Enum.find(old_pref, fn old_node -> old_node in new end)

        if owner == node() do
          # Replica transfers are only possible when this VM participates in distribution.
          entries_to_merge = if Node.alive?(), do: new_pref -- old_pref, else: []

          merge_batches =
            Enum.reduce(entries_to_merge, merges, fn target, batches ->
              Map.update(batches, target, [{key, value}], &[{key, value} | &1])
            end)

          entries_to_drop = old_pref -- new_pref

          drop_batches =
            Enum.reduce(entries_to_drop, drops, fn target, batches ->
              Map.update(batches, target, [key], &[key | &1])
            end)

          local_drops =
            if node() in new_pref, do: local_drops, else: [key | local_drops]

          {merge_batches, drop_batches, local_drops}
        else
          {merges, drops, local_drops}
        end
      end)

    merge_results =
      Enum.map(merge_batches, fn {target, entries} ->
        {target, Server.merge(target, Enum.reverse(entries))}
      end)

    all_merges_succeeded =
      Enum.all?(merge_results, fn {_target, result} -> result == :ok end)

    if all_merges_succeeded do
      Enum.each(drop_batches, fn {target, keys} ->
        Server.drop(target, Enum.reverse(keys))
      end)

      unless Enum.empty?(keys_to_drop_locally) do
        Server.drop(node(), Enum.reverse(keys_to_drop_locally))
      end
    end

    case Enum.filter(merge_results, fn {_target, result} -> result != :ok end) do
      [] -> :ok
      failures -> {:error, {:merge_failed, Enum.map(failures, &elem(&1, 0))}}
    end
  end
end
