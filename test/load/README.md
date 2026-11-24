# Runtime load tests

These tests use one `Jidoka.Jido` instance. Each workload has a three-round smoke test and separate 1,000-, 5,000-, and 10,000-round tests.

| Workload | Work per round | Raw fixture bytes per round |
| --- | --- | ---: |
| Non-AI | One Action Turn in a saved Jidoka Session | 2,560 |
| ReAct | One AI Turn with one local tool call through Runic and two offline model responses | 10,752 |
| Topology | One root Turn in a saved Session and one direct Jido Turn for each of three declared children | 10,240 |

Each input contains 512 bytes and each final reply contains 2,048 bytes. The ReAct tool result adds 8,192 bytes. The topology submits four Turns in sequence per round. The 10,000-round topology case submits 40,000 Turns and restores four Agent checkpoints. It saves a Jidoka Session for the root. The children keep their own durable Agent state.

## Run the tests

```sh
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/*_test.exs --only smoke
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/action_load_test.exs --only turns:1000
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/*_test.exs --only turns:5000
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/*_test.exs --only turns:10000
```

The default load store uses ETS. Set `JIDOKA_LOAD_STORE=db` to measure the same workload with the configured test database adapter. Use a separate test partition for concurrent commands. The tests reset the test database as part of the normal storage setup.

## Compare changes

For each change, run the same workload, scale, and storage backend. Compare the `JIDOKA_LOAD` JSON lines at the same round numbers. Each window reports storage read and write calls and bytes, deletes, retained record sizes, Agent process and VM binary memory samples, and round latency. Operation counts and byte totals are per window. Retained sizes are samples of the values written through the store. With the database adapter, these are still logical record sizes. Physical database, index, and WAL sizes require separate measurement.

Use the raw fixture bytes as the denominator for write amplification. They count each input, final reply, and tool result once. They exclude metadata, tool arguments, and repeated writes. The restore check verifies the saved transcript after the instance restarts. The Action and topology cases also verify the persisted Turn counter of each Agent.

The growth check compares the last 32 rounds to the first 32 rounds for each record family. The initial limit for each read or write total is twice the early total plus 2 KiB per Turn. Set `JIDOKA_LOAD_MODE=baseline` to report limit violations without failing on them. Workload and restore failures still fail the test and identify the round where execution stopped.
