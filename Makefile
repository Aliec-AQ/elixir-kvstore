.PHONY: tests demos harness start stop

tests: 
	mix test test/hash_ring_test.exs
	mix test test/server_test.exs
	mix test test/rebalance_test.exs

demos:
	./scripts/demo.sh 3
	./scripts/demo.sh 5

harness:
	mix test test/implementation_test.exs

start:
	scripts/docker-network.sh 20
	scripts/docker-web.sh up

stop:
	scripts/docker-web.sh down
	scripts/docker-network.sh down