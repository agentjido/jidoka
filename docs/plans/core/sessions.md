# Sessions and context

[Step 7](README.md#implementation-order) · `jidoka-e5x.7` · Research `jidoka-lgq.4`

**Measure the next Turn separately from a cold restore.**

A new job starts a fresh Session. For continued work, pass the last saved
Session to [Runtime.run_turn/4](../../../lib/jidoka/runtime.ex). The optional
[window](../../../lib/jidoka/runtime/session_turn.ex) limits what the Agent
receives. The caller and the store retain every exchange.

## Verified behavior

- Runtime checks the open Session header, revision and Thread count.
  [SessionStore](../../../lib/jidoka/runtime/session_store.ex) compares the
  caller's complete history with the saved digest before activation.
  A changed entry outside the window still invalidates the request.
- The [Session tests](../../../test/jidoka/runtime_session_test.exs) cover
  malformed seeds, stale or changed history, portable documents, complete
  restore and the order of entries after restart.
- The [load test](../../../test/load/react_load_test.exs) checks 8, 16, 64 and
  256 prior Turns with 0 and 100 idle Sessions. The
  [comparison](../../../test/load/README.md#reuse-the-saved-transcript-check)
  records lower caller work and variable response times. Hashing and Jido's
  append check still grow with the transcript. No new index is required.
