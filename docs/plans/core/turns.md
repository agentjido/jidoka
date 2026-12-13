# Turns

[Step 3](README.md#implementation-order) · `jidoka-e5x.3` · Research `jidoka-lgq.9`

**Protect the original request before any effect.**

[Runtime.run_headless_turn/5](../../../lib/jidoka/runtime.ex) now checks the digest for a reserved ID. The original Runtime could return the first answer for different input. Use one check for synchronous and background admission under the Agent lock.

1. Compare a versioned digest of Signal type, source and canonical data. Reject ambiguous keys. Exclude delivery callbacks. Claim the ID in a conditional write with the digest, selected revision and optional connection reference. Only the caller that wins the claim can submit.
2. Reuse matching saved work before resolving current settings. Keep a pending request unresolved until Jido can confirm its state. A review wait cannot become a saved failure. For a [review successor](../../../test/jidoka/ai_persistence_compatibility_test.exs), recover by chain and acknowledge only the terminal ID after saving.
3. Extend [orchestration tests](../../../test/jidoka/runtime/orchestration_test.exs#L453) across restart, failed delivery and changed input. Race two callers with the same ID. Prove one submission. After a crash, require evidence that submission never began before allowing a new claim.

**Pass** when a mismatch causes zero submissions, callbacks or acknowledgements. Reordered keys match. Keep old receipts readable. Use `headless_outcome/2` to read unverified legacy results. Preserve existing Runtime replay until an explicit compatibility decision.
