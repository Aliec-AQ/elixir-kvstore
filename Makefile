.PHONY: test_v1 test_v2

test_v1: 
	mix test test/hash_ring_test.exs
	./scripts/demo.sh 3
	./scripts/demo.sh 5
	
test_v2:
	mix test test/hash_ring_test.exs
	./scripts/demo.sh 3
	./scripts/demo.sh 5
	mix test test/server_test.exs