.PHONY: tests demos

tests: 
	mix test test/hash_ring_test.exs
	mix test test/server_test.exs
	mix test test/rebalance_test.exs

demos:
	./scripts/demo.sh 3
	./scripts/demo.sh 5

harness:
	mix test test/test_implementation.exs