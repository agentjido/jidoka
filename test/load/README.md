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

The final SQLite and PostgreSQL comparisons used `JIDOKA_LOAD_STORE=db`
with the same 16-Turn command. PostgreSQL also used `MIX_TARGET=server`.
Both wrote 3,483,504 logical bytes with full history at Turn 16. With the
window both wrote 492,447 bytes at Turns 8 and 16. This is an 85.9%
reduction at Turn 16 for this fixture. These figures compare two existing
history modes.

An earlier PostgreSQL restore returned `:storage_operation_failed`.
The fixture now waits for Jido's checkpoint tasks before restarting the
instance. Both modes restored all entries on both databases after this
change. A second PostgreSQL window run also restored the full Session.
The full transcript still grows. Checking it and computing the history hash
still require work that grows with the Session.

## Separate active history from inactive Sessions

```sh
ERL_FLAGS="+S 4:4" JIDOKA_LOAD=1 MIX_TEST_PARTITION=_e5xload mix test test/load/react_load_test.exs --only next_turn --seed 0
```

This ETS test copies one real offline tool exchange into a single seed block.
It changes the entry IDs and run references. Each sample uses the same recent
entries. It runs one new ReAct Turn, then reads the full Session from storage.
Each inactive Session contains one exchange. The fixture verifies the selected
entry IDs, the complete transcript and the tool results. It makes five trials
per case. These restore times exclude process startup and many-block reads.

Local results on 12 December 2026 use milliseconds and medians except for
the next Turn p95, which is the maximum of five samples. Reductions are
millions in the caller process. Reads and logical write bytes cover the
whole next Turn. Validation, selection, hashing and append are separate
probes. Do not add their times to the measured Turn.

| Prior Turns | Inactive | Next | p95 | Restore | Validate | Select | Hash | Append | Reductions | Reads | Bytes |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 | 0 | 337.8 | 365.1 | 5.1 | 2.2 | 2.0 | 0.3 | 3.8 | 2.79 | 106 | 486241 |
| 16 | 0 | 305.8 | 318.9 | 7.3 | 5.5 | 1.6 | 0.6 | 5.2 | 4.49 | 106 | 486241 |
| 64 | 0 | 375.8 | 389.5 | 31.9 | 20.7 | 1.7 | 4.3 | 24.2 | 14.65 | 108 | 486963 |
| 256 | 0 | 313.7 | 326.9 | 78.3 | 58.2 | 1.4 | 8.3 | 58.2 | 55.21 | 108 | 486963 |
| 8 | 100 | 207.3 | 210.5 | 3.2 | 2.2 | 1.4 | 0.3 | 2.2 | 2.79 | 108 | 486867 |
| 16 | 100 | 215.3 | 229.7 | 5.5 | 4.6 | 1.5 | 0.6 | 4.5 | 4.49 | 108 | 486867 |
| 64 | 100 | 214.2 | 217.2 | 19.4 | 15.1 | 1.4 | 2.1 | 15.2 | 14.65 | 108 | 486897 |
| 256 | 100 | 313.6 | 336.7 | 76.5 | 58.4 | 1.5 | 8.3 | 58.2 | 55.21 | 108 | 486897 |

The caller used about 20 times as many reductions at 256 Turns as at 8.
Selection stayed near 2 ms. Extra inactive Sessions had little effect on
reads or reductions. At that revision, Jido checked each entry twice, once
when decoding the caller's Session and once when appending the result.

## Reuse the saved transcript check

On 12 December 2026 the same command above compared main `1b0825bf` with
`jidoka-0sp.3`. Both used Jido `a21ecae7`, four schedulers and the offline
ETS fixture. Each case uses five trials per revision. The primary measure is
the caller's median reductions for one more Turn, in millions. This counts
work in the calling process. Other processes also contribute to elapsed time.

| Prior Turns | Inactive | Main | Updated | Main median / p95 (ms) | Updated median / p95 (ms) | Updated restore (ms) | Reads | Logical bytes |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 | 0 | 2.636 | 1.906 | 287 / 353 | 372 / 389 | 8.5 | 106 | 487159 |
| 16 | 0 | 4.233 | 2.769 | 299 / 303 | 349 / 359 | 8.5 | 106 | 487159 |
| 64 | 0 | 13.757 | 7.924 | 347 / 362 | 425 / 430 | 34.2 | 108 | 487902 |
| 256 | 0 | 51.808 | 28.525 | 292 / 514 | 291 / 534 | 84.8 | 108 | 487881 |
| 8 | 100 | 2.633 | 1.904 | 163 / 168 | 192 / 200 | 4.5 | 108 | 487785 |
| 16 | 100 | 4.233 | 2.771 | 166 / 168 | 198 / 236 | 5.7 | 108 | 487785 |
| 64 | 100 | 13.757 | 7.924 | 192 / 194 | 224 / 227 | 21.3 | 108 | 487815 |
| 256 | 100 | 51.808 | 28.525 | 299 / 342 | 291 / 336 | 85.6 | 108 | 487815 |

At depth 256, caller reductions fell by 44.9% with each inactive count.
The first comparison gave a similar drop from 51.79 to 28.52 million.
All 40 continuations on each revision restored the complete transcript
and retained the same selected exchanges. At 256 Turns both revisions
made 108 reads and wrote the same number of logical bytes.

The two comparisons varied in elapsed time. In the repeat shown here, the
shorter cases took longer and the 256-Turn median barely changed. The results
establish a reduction in caller work. They do not establish a latency gain.

For an open Session struct, Runtime checks the header, revision and entry
count. SessionStore compares the saved header and the SHA-256 digest of the
entire transcript before the Agent runs. Matching entries have already been
validated. New histories and mismatches still go through Jido's decoder.
Jido checks the full Thread on append. That check and the history hash
still grow with depth. The window, storage format and restore path did
not change.

The 16-Turn database test also restored every exchange on both stores.
It used `JIDOKA_LOAD_STORE=db` and the default window. SQLite wrote
493,365 logical bytes at Turns 8 and 16. PostgreSQL wrote 493,365 and
493,311 bytes. Both passed the existing per-family growth limits.

## Compare changes

For each change, run the same workload, scale, and storage backend. Compare the `JIDOKA_LOAD` JSON lines at the same round numbers. Each window reports storage read and write calls and bytes, deletes, retained record sizes, Agent process and VM binary memory samples, and round latency. Operation counts and byte totals are per window. Retained sizes are samples of the values written through the store. With the database adapter, these are still logical record sizes. Physical database, index, and WAL sizes require separate measurement.

Use the raw fixture bytes as the denominator for write amplification. They count each input, final reply, and tool result once. They exclude metadata, tool arguments, and repeated writes. The restore check verifies the saved transcript after the instance restarts. The Action and topology cases also verify the persisted Turn counter of each Agent.

For tests longer than 64 rounds, the growth check compares the last 32 rounds to the first 32 rounds for each record family. The initial limit for each read or write total is twice the early total plus 2 KiB per Turn. Set `JIDOKA_LOAD_MODE=baseline` to report these limit violations without failing on them. Workload and restore failures still fail the test and identify the round where execution stopped.
