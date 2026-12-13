# Actions and tools

[Step 6](README.md#implementation-order) · `jidoka-e5x.6` · Research `jidoka-lgq.5`

**Simplify the Operator Flow only after permission and recovery checks.**

The [Operator Flow](../../../lib/jidoka/agents/operator/reasoning.ex#L19) and [standard ReAct](https://github.com/agentjido/jido/blob/c3d6da00574f0c94211d612764a3b4f3f4933f88/lib/jido/ai/reasoning/react.ex#L80) map 11 limits. Current and saved Action identities differ. Preserve [Lua execution checks](../../../lib/jidoka/agents/operator/run_inventory_lua.ex#L31).

**Check** both Flows with identical scripted replies and synthetic permissions. Use the [memory](memory.md) and [Realm](realms.md) fixtures where applicable. Include hidden tools, denial, approval, expiry, the ninth Lua call, the last permitted model response and [review recovery](../../../test/jidoka/ai_persistence_compatibility_test.exs).

**Pass** when denial produces no effect, approval permits one execution and at most eight calls reach the host. Require equivalent outcomes and restored references. Adopt standard ReAct only for compatible new definitions. Retain the old Flow for saved checkpoints or any difference.
