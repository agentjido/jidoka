# Agent definitions

[Step 2](README.md#implementation-order) · `jidoka-e5x.2` · Research `jidoka-lgq.2`

**Read the selected definition without changing who can edit or test it.**

[Definition](../../../lib/jidoka/agents/definition.ex#L110) finds the AI plugin by provider. [DraftStore](../../../lib/jidoka/agents/draft_store.ex#L122) expects one plugin. [Agent tests](../../../lib/jidoka/agents.ex#L503) also require no tools and an exact preview. Share only the configuration read. Determine text support from the trusted request route. Test eligibility cannot decide run eligibility.

**Check** one AI plugin, an extra plugin, a tool, a minimal draft and an explicit Action. Extend [revision](../../../test/jidoka/agents/revisions_test.exs), [draft](../../../test/jidoka/agents/draft_store_test.exs) and [host](../../../test/jidoka/embedded_agents_test.exs) tests.

**Pass** when stale approval adds no revision, restore preserves options and schedules, and a tool-enabled Agent can run without becoming eligible for isolated tests. Keep existing readers if extraction changes any permission or document.
