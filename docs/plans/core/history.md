# History

[Step 4](README.md#implementation-order) · `jidoka-e5x.4` · Research `jidoka-lgq.11`

**Return a complete page or an actionable error.**

[SessionStore](../../../lib/jidoka/runtime/session_store.ex#L93) used to skip invalid rows while advancing the cursor. It now validates the entire page, including Agent ownership and required [summary fields](../../../lib/jidoka_link/operations/agents.ex#L320), before returning the page.

**Check** [headless run tests](../../../test/jidoka/runtime/headless_runs_test.exs). Corrupt a middle row, substitute another Agent’s row and remove a required field. Repair and retry the same cursor. Page through tied timestamps after restart.

**Pass** when a failed page advances no cursor and a valid run appears exactly once. New results must be readable at notification time. A replay emits no notification. Preserve successful responses and key order. Revert only the reader if necessary.
