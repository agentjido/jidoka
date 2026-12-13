# Agent execution

[Step 2](README.md#implementation-order) · `jidoka-e5x.2` · Research `jidoka-lgq.3`

**Run the revision selected for this request.**

In [Runtime](../../../lib/jidoka/runtime.ex), `activate_headless/1` checks the saved checkpoint. `activate_current/1` can reuse a resident worker. Preserve explicit activation and multi-Turn behavior. Use the headless policy for a new single run.

**Check** in [Runtime Session tests](../../../test/jidoka/runtime_session_test.exs) with two revisions that give different answers. Run revision 1, edit it, then run a fresh ID while warm and after passivation. Repeat with a busy worker, a concurrent edit and a code-owned Agent.

**Pass** when fresh calls select revision 2, matching retries retain revision 1’s result and an unchanged worker stays resident. Never interrupt active work. If replacement cannot preserve required state, report a conflict. Use disposable checkpoints because a code revert cannot recover replaced state.
