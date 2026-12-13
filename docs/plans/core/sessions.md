# Sessions and context

[Step 7](README.md#implementation-order) · `jidoka-e5x.7` · Research `jidoka-lgq.4`

**Measure the next Turn separately from a cold restore.**

The simple run starts a fresh Session. Continued work uses [Runtime.run_turn/4](../../../lib/jidoka/runtime.ex). The [existing window](../../../lib/jidoka/runtime/session_turn.ex#L50) limits submitted history. [Prior measurements](../../../test/load/README.md#measure-the-next-react-turn) put logical writes near 492 KB at Turns 8 and 16. Full validation, reversal and [hashing](../../../lib/jidoka/runtime/session_store.ex#L597) still scale with the transcript.

**Check** the [restore test](../../../test/jidoka/runtime_session_test.exs#L315). Extend the [load test](../../../test/load/react_load_test.exs) to 8, 16, 64 and 256 previous Turns with identical selected exchanges and 0 or 100 inactive Sessions. Separate warm selection, validation, hashing and append. Record reductions, median and p95 duration, bytes and reads.

**Pass** when tool pairs, errors, IDs and complete restored history match. Keep the write budget. Change only a measured bottleneck. Reject an index or cache without a repeatable end-to-end gain. Keep full history and the opt-in window available.
