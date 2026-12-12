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
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/react_load_test.exs --only turns:16 --seed 0
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/action_load_test.exs --only turns:1000
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/*_test.exs --only turns:5000
JIDOKA_LOAD=1 MIX_TEST_PARTITION=_load mix test test/load/*_test.exs --only turns:10000
```

The default load store uses ETS. Set `JIDOKA_LOAD_STORE=db` to measure the same workload with the configured test database adapter. Use a separate test partition for concurrent commands. The tests reset the test database as part of the normal storage setup.

## Measure the next ReAct Turn

Run the 16-Turn command twice. Set `JIDOKA_LOAD_HISTORY=full` for one run
and `JIDOKA_LOAD_HISTORY=window` for the other. The default is `window`.
Both runs limit the model context to eight messages and 32,768 bytes.
Only the second run also limits the Session that enters the Flow. It uses
Jido's complete exchanges and a 65,536-byte limit for encoded history.
The test restores all user messages, final replies and tool outputs.

The report isolates Turns 1, 8 and 16. The first Turn includes cold startup.
With a window, the test permits each of the Agent, execution and Session
write totals to grow by 10% plus 2 KiB from Turn 8 to Turn 16.

On 12 December 2026, three offline ETS runs per mode with Jido `c3d6da00`,
seed 0 and `ERL_FLAGS="+S 4:4"` gave these medians. Each row measures one
Turn. Bytes include all record families.

| History sent to Jido | Turn | Logical bytes written | Elapsed time |
| --- | ---: | ---: | ---: |
| Full | 8 | 1,817,572 | 882 ms |
| Full | 16 | 3,483,471 | 1,354 ms |
| Window | 8 | 492,286 | 345 ms |
| Window | 16 | 492,393 | 368 ms |

At Turn 16 the median execution writes fell from 2,832,859 to 410,412 bytes.
Session writes stayed near 41 KB. The median Agent process sample fell from
1,804,504 to 285,096 bytes. The median binary memory sample for the whole
VM fell from 374,423,016 to 84,342,928 bytes. Garbage collection and other
processes affect these samples. They do not measure peak memory.

One additional run per database with a window wrote 492,447 logical bytes
at both Turns 8 and 16 on SQLite and PostgreSQL. Both restored the transcript.
These results measure the offline fixture.
The full transcript still grows. Checking it and computing the history hash
still require work that grows with the Session.

## Compare changes

For each change, run the same workload, scale, and storage backend. Compare the `JIDOKA_LOAD` JSON lines at the same round numbers. Each window reports storage read and write calls and bytes, deletes, retained record sizes, Agent process and VM binary memory samples, and round latency. Operation counts and byte totals are per window. Retained sizes are samples of the values written through the store. With the database adapter, these are still logical record sizes. Physical database, index, and WAL sizes require separate measurement.

Use the raw fixture bytes as the denominator for write amplification. They count each input, final reply, and tool result once. They exclude metadata, tool arguments, and repeated writes. The restore check verifies the saved transcript after the instance restarts. The Action and topology cases also verify the persisted Turn counter of each Agent.

For tests longer than 64 rounds, the growth check compares the last 32 rounds to the first 32 rounds for each record family. The initial limit for each read or write total is twice the early total plus 2 KiB per Turn. Set `JIDOKA_LOAD_MODE=baseline` to report these limit violations without failing on them. Workload and restore failures still fail the test and identify the round where execution stopped.
