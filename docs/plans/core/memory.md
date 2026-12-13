# Operator memory

[Step 6](README.md#implementation-order) · `jidoka-e5x.6` · Research `jidoka-lgq.6`

**Agree on new write limits before comparing tool implementations.**

[Remember](../../../lib/jidoka/agents/operator/remember.ex) and [Recall](../../../lib/jidoka/agents/operator/recall.ex) use a character limit in their schemas. [Lua](../../../lib/jidoka/agents/operator/run_inventory_lua.ex#L146) delegates all writes to Remember for byte validation. The earlier check found a 41-character key that requires 82 bytes. Share one UTF-8 write validator across both paths. Preserve the [scoped key hash](../../../lib/jidoka/agents/operator/memory.ex#L10).

**Check** [Lua and direct callbacks](../../../test/jidoka/operator_run_lua_test.exs) at 79/80/81 key bytes, 1,999/2,000/2,001 text bytes, invalid UTF-8 and 64/65 collection entries.

**Pass** when invalid writes produce no directive, valid writes agree and a restored long key remains readable only in its original scope. Keep legacy reads. Revert the validator if existing notes become inaccessible.
