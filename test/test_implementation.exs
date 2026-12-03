defmodule KVStore.HarnessLevelsTest do
  use ExUnit.Case, async: false

  alias KVStore.{HashRing, Router, Server}

  @moduletag timeout: 120_000
  @replication_factor 3
  @keys for(index <- 1..40, do: {:harness_key, index})

  setup_all do
    was_alive = Node.alive?()
    ensure_distribution()

    on_exit(fn ->
      unless was_alive, do: :net_kernel.stop()
    end)

    :ok
  end

  describe "hash level" do
    test "placement is deterministic, balanced, and minimally disruptive" do
      nodes = for index <- 1..10, do: String.to_atom("hash_node_#{index}@example")
      added = :hash_node_11@example
      keys = for index <- 1..2_000, do: {:key, index}

      for key <- Enum.take(keys, 100) do
        placement = HashRing.preference_list(key, nodes, 3)
        assert length(placement) == 3
        assert Enum.uniq(placement) == placement
        assert placement == HashRing.preference_list(key, Enum.reverse(nodes), 3)
        assert List.starts_with?(HashRing.preference_list(key, nodes, 5), placement)
      end

      counts =
        keys
        |> Enum.map(&HashRing.primary(&1, nodes))
        |> Enum.frequencies()

      fair_share = length(keys) / length(nodes)
      assert map_size(counts) == length(nodes)
      assert Enum.all?(counts, fn {_node, count} -> abs(count - fair_share) / fair_share <= 0.15 end)

      grown_nodes = nodes ++ [added]

      moved =
        Enum.count(keys, fn key ->
          previous = HashRing.preference_list(key, nodes, 3)
          current = HashRing.preference_list(key, grown_nodes, 3)

          if MapSet.new(previous) != MapSet.new(current) do
            assert added in current
            true
          else
            false
          end
        end)

      assert moved <= length(keys) * 3 / length(grown_nodes) * 1.4

      removed = hd(nodes)
      remaining = nodes -- [removed]

      for key <- keys do
        unless removed in HashRing.preference_list(key, nodes, 3) do
          assert MapSet.new(HashRing.preference_list(key, nodes, 3)) ==
                   MapSet.new(HashRing.preference_list(key, remaining, 3))
        end
      end
    end
  end

  describe "basic level" do
    test "router CRUD supports arbitrary terms and keys reports live keys once" do
      {[server], router} = start_cluster(1)
      key = {:composite, "key"}
      value = %{list: [1, 2, 3], tuple: {:a, "b"}, binary: <<1, 2, 3>>}

      assert :ok == remote(router, Router, :put, [key, value])
      assert {:ok, value} == remote(router, Router, :get, [key])
      assert {:ok, [^key]} = remote(router, Router, :keys, [])
      assert remote(server, Server, :local_fetch, [key]) == {:ok, value}

      assert :ok == remote(router, Router, :put, [key, :overwritten])
      assert {:ok, :overwritten} == remote(router, Router, :get, [key])
      assert :ok == remote(router, Router, :delete, [key])
      assert :ok == remote(router, Router, :delete, [key])
      assert {:error, :not_found} == remote(router, Router, :get, [key])
      assert {:ok, []} == remote(router, Router, :keys, [])
    end
  end

  describe "replication level" do
    test "stores exactly N copies and remains readable after N-1 node failures" do
      {servers, router} = start_cluster(@replication_factor)
      server_nodes = Enum.map(servers, & &1.node) |> Enum.sort()
      values = test_values()

      for {key, value} <- values do
        assert :ok == remote(router, Router, :put, [key, value])
        assert {:ok, value} == remote(router, Router, :get, [key])
        assert_exact_replicas(key, value, server_nodes)
      end

      assert {:ok, all_keys} = remote(router, Router, :keys, [])
      assert Enum.sort(all_keys) == Enum.sort(Map.keys(values))

      [first, second, survivor] = servers
      stop_peer(first.peer)
      stop_peer(second.peer)
      remaining = [survivor.node]
      assert eventually(fn -> membership_is([survivor, router], remaining) end)
      assert eventually(fn -> placement_is_correct(Map.keys(values), remaining) end)

      for {key, value} <- values do
        assert {:ok, value} == remote(router, Router, :get, [key])
        assert_exact_replicas(key, value, remaining)
      end
    end
  end

  describe "dynamic level" do
    test "join, crash repair, and graceful leave preserve keys and placement" do
      {servers, router} = start_cluster(@replication_factor)
      initial_nodes = Enum.map(servers, & &1.node) |> Enum.sort()
      values = test_values()

      for {key, value} <- values, do: assert(:ok == remote(router, Router, :put, [key, value]))
      old_placements = placements(Map.keys(values), initial_nodes)

      fourth = start_peer(:server, initial_nodes, ensure_distribution())
      joined_servers = Enum.sort(initial_nodes ++ [fourth.node])
      assert eventually(fn -> membership_is(servers ++ [fourth, router], joined_servers) end)
      assert eventually(fn -> placement_is_correct(Map.keys(values), joined_servers) end)

      moved =
        Enum.count(Map.keys(values), fn key ->
          MapSet.new(old_placements[key]) !=
            MapSet.new(HashRing.preference_list(key, joined_servers, @replication_factor))
        end)

      expected_moved = map_size(values) * @replication_factor / length(joined_servers)
      assert moved <= expected_moved * 1.5

      [first, crashed, third] = servers
      stop_peer(crashed.peer)
      after_crash = Enum.sort([first.node, third.node, fourth.node])
      assert eventually(fn -> membership_is([first, third, fourth, router], after_crash) end)
      assert eventually(fn -> placement_is_correct(Map.keys(values), after_crash) end)

      assert :ok == remote(fourth, KVStore.Membership, :leave, [])
      stop_peer(fourth.peer)
      remaining = Enum.sort([first.node, third.node])
      assert eventually(fn -> membership_is([first, third, router], remaining) end)
      assert eventually(fn -> placement_is_correct(Map.keys(values), remaining) end)

      for {key, value} <- values do
        assert {:ok, value} == remote(router, Router, :get, [key])
        assert_exact_replicas(key, value, remaining)
      end
    end
  end

  defp ensure_distribution do
    ensure_epmd_on_path()

    unless Node.alive?() do
      name = String.to_atom("kvstore_test_#{System.unique_integer([:positive])}")
      {:ok, _pid} = :net_kernel.start([name, :shortnames])
    end

    Node.get_cookie()
  end

  defp ensure_epmd_on_path do
    if :os.find_executable(~c"epmd") == false do
      otp_root = :code.root_dir() |> List.to_string()
      erts_version = :erlang.system_info(:version) |> List.to_string()
      epmd_dir = Path.join([otp_root, "erts-#{erts_version}", "bin"])
      epmd_name = if match?({:win32, _}, :os.type()), do: "epmd.exe", else: "epmd"
      epmd_path = Path.join(epmd_dir, epmd_name)

      unless File.regular?(epmd_path) do
        raise "Could not find #{epmd_name} in the active OTP installation: #{epmd_path}"
      end

      separator = if match?({:win32, _}, :os.type()), do: ";", else: ":"
      System.put_env("PATH", Enum.join([epmd_dir, System.get_env("PATH", "")], separator))
    end
  end

  defp start_peer(role, servers, cookie) do
    name = String.to_atom("kvpeer_#{System.unique_integer([:positive])}")

    code_path_args =
      :code.get_path()
      |> Enum.flat_map(fn path -> [~c"-pa", path] end)

    args = [~c"-setcookie", Atom.to_charlist(cookie) | code_path_args]
    {:ok, peer, peer_node} = :peer.start_link(%{name: name, args: args, wait_boot: 10_000})

    unless Node.connect(peer_node) do
      raise "Could not establish a distribution connection to peer #{peer_node}"
    end

    on_exit(fn ->
      try do
        :peer.stop(peer)
      catch
        _, _ -> :ok
      end
    end)

    :ok = :erpc.call(peer_node, Application, :put_env, [:kvstore, :role, role], 10_000)
    :ok = :erpc.call(peer_node, Application, :put_env, [:kvstore, :servers, servers], 10_000)

    :ok =
      :erpc.call(
        peer_node,
        Application,
        :put_env,
        [:kvstore, :replication_factor, @replication_factor],
        10_000
      )

    :ok = :erpc.call(peer_node, Application, :put_env, [:kvstore, :join_timeout, 2_000], 10_000)
    {:ok, _started} = :erpc.call(peer_node, Application, :ensure_all_started, [:kvstore], 10_000)

    %{peer: peer, node: peer_node}
  end

  defp start_cluster(server_count) do
    cookie = ensure_distribution()

    servers =
      Enum.reduce(1..server_count, [], fn _index, peers ->
        seeds = Enum.map(peers, & &1.node)
        peers ++ [start_peer(:server, seeds, cookie)]
      end)

    router = start_peer(:router, Enum.map(servers, & &1.node), cookie)
    expected_servers = Enum.map(servers, & &1.node) |> Enum.sort()
    assert eventually(fn -> membership_is(servers ++ [router], expected_servers) end)

    {servers, router}
  end

  defp stop_peer(peer) do
    try do
      :peer.stop(peer)
    catch
      _, _ -> :ok
    end
  end

  defp test_values do
    Map.new(@keys, fn key -> {key, %{value: key, payload: <<1, 2, 3>>}} end)
  end

  defp remote(%{node: peer_node}, module, function, args),
    do: :erpc.call(peer_node, module, function, args, 10_000)

  defp membership_is(peers, expected) do
    Enum.all?(peers, fn peer ->
      try do
        remote(peer, KVStore.Membership, :servers, []) == expected
      catch
        _, _ -> false
      end
    end)
  end

  defp placements(keys, servers) do
    Map.new(keys, fn key ->
      {key, HashRing.preference_list(key, servers, @replication_factor)}
    end)
  end

  defp placement_is_correct(keys, servers) do
    Enum.all?(keys, fn key ->
      expected = HashRing.preference_list(key, servers, @replication_factor)

      stored_on =
        Enum.filter(servers, fn peer_node ->
          try do
            remote(%{node: peer_node}, Server, :local_fetch, [key]) != :error
          catch
            _, _ -> false
          end
        end)

      Enum.sort(stored_on) == Enum.sort(expected)
    end)
  end

  defp assert_exact_replicas(key, value, servers) do
    actual =
      Enum.filter(servers, fn peer_node ->
        remote(%{node: peer_node}, Server, :local_fetch, [key]) == {:ok, value}
      end)

    expected = HashRing.preference_list(key, servers, @replication_factor)
    assert Enum.sort(actual) == Enum.sort(expected)
  end

  defp eventually(predicate, timeout \\ 20_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    eventually_until(predicate, deadline)
  end

  defp eventually_until(predicate, deadline) do
    cond do
      predicate.() ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(100)
        eventually_until(predicate, deadline)
    end
  end
end
