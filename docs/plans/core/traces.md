# Traces

[Step 5](README.md#implementation-order) · `jidoka-e5x.5` · Research `jidoka-lgq.10`

**Tell a missing measurement from a measured zero.**

On error, [Jido CallModel](https://github.com/agentjido/jido/blob/c3d6da00574f0c94211d612764a3b4f3f4933f88/lib/jido/ai/reasoning/actions/call_model.ex#L363) normalizes absent usage to zero counters. [SessionStore](../../../lib/jidoka/runtime/session_store.ex#L203) projects saved attempts. A ReqLLM request ID identifies a logical request. Preserve the distinction from a provider ID.

**Check** the [Runtime fixture](../../../test/jidoka/runtime_session_test.exs) with missing, zero and nonzero usage, a retry, tool call, missing request ID and restart. Put dummy secrets in arguments.

**Pass** when attempt IDs match, replay adds no entries and trace metadata contains no secret. If normalization loses availability, request a producer field and mark old availability unknown. Preserve numeric counters. An unavailable observer must leave the answer unchanged.
