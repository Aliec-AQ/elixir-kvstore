# Distributed KVStore


This is the implementation of a distributed key-value store as followed by the instructions in the [Guided Project](https://cs-gitlab.unine.ch/open/cds/project-2026) of the IN.5022 Systèmes concurrents et distribués [SA-2026]

## Group Members
- [Amaury Quilliec](https://github.com/Aliec-AQ)
- [Freddy Bindele](https://github.com/Freddy-Bindele)

## Docker cluster

With Docker installed, start a private network with three KVStore server
containers and an interactive IEx router:

```sh
scripts/docker-network.sh up 3
scripts/docker-network.sh shell
```

The IEx node runs the router and joins the server nodes. Use it directly, for
example, with `KVStore.Router.put("hello", "world")`,
`KVStore.Router.get("hello")`, `KVStore.Router.servers()`, and
`KVStore.Router.info()`. Detach from the shell with Ctrl-P then Ctrl-Q, or
press Ctrl-C twice to stop the IEx container.

Use this command to start the Phoenix Frontend. It can be accessed at this url : [http://localhost:4000](http://localhost:4000)
```sh
scripts/docker-web.sh up
```

Run `scripts/docker-stats.sh` to print live membership, the replication factor,
per-server key counts, and the total stored key copies. Stop and remove the
cluster with `scripts/docker-network.sh down`. The server count defaults to 3;
pass another positive integer to `up` to change it. Startup seeds 10,000
replicated entries (`seed:1` through `seed:10000`) by default; set
`KV_INITIAL_KEYS` to change the count or `0` to disable seeding. Set
`KV_COOKIE` on both scripts to use a cookie other than `kvstore`.

