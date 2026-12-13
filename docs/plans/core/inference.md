# Inference

[Step 5](README.md#implementation-order) · `jidoka-e5x.5` · Research `jidoka-lgq.1`

**Let the Agent select the account. Keep credentials out of the run call.**

[Client](../../../lib/jidoka/inference/client.ex#L15) uses [provider credentials](../../../lib/jidoka/inference/credentials.ex#L181). Two accounts can share a provider and model. A telemetry ID cannot authorize either account.

**Check** [buffered and streamed calls](../../../test/jidoka/inference/client_test.exs) for two Agents using the same Signal ID and model. Include tool follow-up, restart, rotation, revocation and denied fallback. Prove a trusted path for a versioned connection reference first.

**Pass** when every attempt and [usage record](../../../test/jidoka/inference/usage_unit_test.exs) uses the right account. Then add the minimal local binding to a saved revision and verify both databases. Keep unbound credential precedence. Missing or revoked bindings make zero calls. If Jido lacks a trusted path, document the exact gap and block bound execution. Keep direct models operational.

## Implementation and checks

[Jido #599](https://github.com/agentjido/jido/pull/599) carries a versioned
reference through the reasoning Flow. The optional fourth callback argument
keeps it out of provider options. The [host configuration](../../operations/embedded.md#select-an-inference-account)
selects the account by Agent ID and revision. The [resolver](../../../lib/jidoka/inference/connection.ex)
checks the model and key on each attempt. The caller cannot select an account.

The [host tests](../../../test/jidoka/runtime_session_test.exs) exercise
concurrent Agents, streaming, direct calls, denied fallback, missing keys
and revocation. The [review test](../../../test/jidoka/ai_persistence_compatibility_test.exs)
checks key rotation after activation loss. The usage row contains only
the connection ID and version for attribution. The attempt records whether
the provider reported usage before missing counters became zero.
