# Distributed Key-Value Store


## Abstract

This project implements a distributed key-value store in Elixir, using Erlang/OTP distribution to communicate between nodes. A router node exposes the client API and directs requests to server nodes. Rendezvous (highest-random-weight) hashing determines which servers own each key; a configurable replication factor stores copies on multiple servers. Membership changes trigger data rebalancing, and a graceful-leave operation transfers data before a server departs. The system is evaluated through unit and multi-node tests covering placement, CRUD operations, replication, failures, joins, and departures. It is an in-memory prototype: it does not persist data to disk, and it assumes membership changes do not overlap client writes.

## 1. Problem statement

A single-node key-value store is simple to use but provides neither distribution of data nor continued access when its host fails. This project addresses the core systems problem of storing arbitrary Erlang terms across multiple server nodes while providing a stable client interface and surviving some server failures.

The client API supports `put`, `get`, `delete`, `keys`, and server introspection. A value is replicated to the configured number of owners, up to the number of live servers. A read should still find a value when one preferred replica is unavailable. When the set of servers changes, keys must be copied to their new owners and removed from nodes that no longer own them. The implementation must also distinguish a graceful departure, where data can be handed off, from a crash, where the cluster has no warning.

The project prioritizes a compact, demonstrable design over production completeness. It assumes accurate Erlang node-failure notifications, quiescent reconfiguration (no concurrent writes during membership changes), and volatile storage. It does not claim strong consistency, durable writes, or protection against simultaneous failures of every replica.

## 2. State of the art

Distributed key-value stores commonly partition keys across nodes and replicate data to improve availability. Consistent hashing was developed to limit the number of keys reassigned when the set of participating nodes changes [1]. Rendezvous hashing, also called highest-random-weight hashing, ranks candidate nodes independently for each key and chooses the highest-ranked nodes [2]. Its deterministic ranking makes placement independent of the order in which the membership list is supplied; adding or removing a node generally changes ownership only for keys involving that node.

Dynamo is a well-known highly available key-value store that combines partitioning, replication, membership, and failure handling [3]. It also includes mechanisms such as quorum-style reads and writes, versioning, and anti-entropy repair. This project borrows the broad goals of distributing and replicating data, but intentionally implements a narrower model: the router sends a write to every selected replica, reads try replicas in preference order, and membership changes initiate an explicit rebalance. It does not implement Dynamo’s quorum, conflict-resolution, or persistent-storage mechanisms.

Elixir and Erlang/OTP provide a suitable foundation for this prototype. A `GenServer` encapsulates each server’s local map, while Erlang distribution and remote calls allow processes on different nodes to communicate [4, 5]. A task supervisor runs rebalancing outside the storage server’s callback, avoiding long remote operations inside its serialized request loop.

## 3. Presentation of the solution

### 3.1 Architecture

The system has two node roles:

* **Router:** maintains a membership view and exposes the client-facing `KVStore.Router` functions. It stores no user data.
* **Server:** runs a `KVStore.Server` process whose state is a map from key to value, as well as a membership process and a task supervisor.

The router obtains the live server list from `KVStore.Membership`. It uses the hash-placement function to select owners and calls those nodes through Erlang’s remote process-call mechanism. Configuration is read at application start, allowing the same release to run with different roles and server lists.

### 3.2 Placement and replication

For each `{key, node}` pair, `KVStore.HashRing.score/2` hashes the deterministic Erlang binary representation using SHA-256 and converts part of the digest to an integer. `preference_list/3` sorts nodes by descending score, with a deterministic tie-break, then takes up to the replication factor. The resulting order is stable, independent of input node ordering, and prefix-stable.

The router sends a write or delete to every node in the preference list. A read tries those nodes in order and returns the first value found; this allows it to fall back when an earlier replica cannot be reached or does not contain the key. `keys/0` queries each live server for its local keys, then de-duplicates and sorts the combined result.

### 3.3 Membership and data movement

Membership uses Erlang node monitoring and a small hello/bye exchange to build a shared list of live server nodes. A joining node gathers peer replies before announcing its ready view. This avoids starting multiple rebalance passes against incomplete membership snapshots.

After a membership change, each server examines its local entries and computes their old and new preference lists. The first surviving node in the old list is the transfer owner. It batches entries for new replicas and waits for those merges before issuing drops to former replicas; if a merge fails, it does not proceed with the deletions. Batching reduces the number of remote calls. For graceful leave, the departing server first sends its entries to owners in the remaining membership, then announces its departure. A crashed server cannot perform this handoff, so survivors repair placement from the copies they still have.

### 3.4 Deployment

The repository includes a Docker image and scripts for creating a private Docker network with server containers and an interactive IEx router. From the repository root, the documented quick start is:

```sh
scripts/docker-network.sh up 3
scripts/docker-network.sh shell
```

In the router shell, try `KVStore.Router.put("hello", "world")`, `KVStore.Router.get("hello")`, `KVStore.Router.servers()`, and `KVStore.Router.info()`. `scripts/docker-stats.sh` reports membership and per-node key counts. Use `scripts/docker-network.sh down` to stop and remove the demo cluster. The default demo seeds 10,000 entries; `KV_INITIAL_KEYS=0` disables this, and `KV_COOKIE` changes the shared Erlang distribution cookie. Docker and a Bash-compatible shell are required for these scripts.

## 4. Validation and evaluation

The repository contains several layers of tests:

* `test/hash_ring_test.exs` checks deterministic placement, order independence, prefix stability, balance across 2,000 keys and 10 nodes, and limited movement after a node is added or removed.
* `test/server_test.exs` checks local storage, overwrite and delete semantics, arbitrary Erlang terms, and batch merge/drop operations.
* `test/rebalance_test.exs` checks local retention and removal decisions during membership changes.
* `test/test_implementation.exs` starts real Erlang peer nodes and exercises CRUD and key listing, exact replica placement, availability after failures, and the join/crash/graceful-leave lifecycle. Its scenarios use a replication factor of three and poll for membership and placement convergence.
* `KVStore.Client.smoke_test/1` provides an additional live-cluster check, including a 1,000-key write/read cycle and a basic distribution check.

These tests define a repeatable functional evaluation rather than a performance benchmark. Their measurable criteria include no more than 15% deviation from fair primary placement in the hash tests, movement bounds when membership changes, exact replica count, and successful reads after failures where at least one surviving copy remains. The scripts also make it possible to observe actual per-node key counts and total stored copies in Docker.

## 5. Discussion

Rendezvous hashing keeps the placement rule simple and reproducible, while replication and fallback reads provide useful availability for a small cluster. The join logic’s ready barrier and the rebalance copy-before-delete order address two important transient-state hazards: acting on partial membership and deleting the last usable copy before its replacement is acknowledged. Real multi-node tests are especially valuable here because local unit tests cannot demonstrate distributed membership convergence or remote handoff.

The design also has clear limitations. Data exists only in memory and is lost if all copies disappear or the cluster restarts. Writes are sent sequentially and can partially succeed if a replica becomes unavailable; there is no quorum protocol or rollback. The read path returns the first available value and does not reconcile divergent replicas. `keys/0` skips failed node responses, so during a failure it can return an incomplete listing. Rebalancing is asynchronous after membership notifications, and the stated quiescent-reconfiguration assumption is needed to avoid writes racing with movement. The graceful handoff path also needs stronger failure reporting before it can guarantee that every remote merge completed. Finally, no benchmark has yet established how latency, throughput, or rebalance cost scale.


## Appendix A. Code and usage notes

The source is organized under `lib/kvstore/`: `router.ex` implements request routing, `server.ex` implements local storage and transfer operations, `hash_ring.ex` determines key placement, `membership.ex` tracks live nodes, and `rebalance.ex` moves entries after a topology change. Tests are under `test/`. The project requires Elixir `~> 1.15` and uses `libcluster` as an optional dependency; the provided demo uses Erlang distribution and Docker.

For a local test run, install a compatible Elixir/OTP toolchain and execute:

```sh
mix deps.get
mix test
```

For the containerized demo and client examples, see the deployment steps in Section 3.4 and the repository `readme.md`. Keep the distribution cookie identical across all connected Erlang nodes and expose/resolve the node names correctly in the chosen environment.
