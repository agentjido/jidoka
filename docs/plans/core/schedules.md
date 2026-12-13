# Schedules

[Step 4](README.md#implementation-order) · `jidoka-e5x.4` · Research `jidoka-lgq.8`

**Use one Turn ID per scheduled slot.**

[HeadlessSchedule](../../../lib/jidoka/runtime/headless_schedule.ex#L46) now checks the builder ID against the slot before submission. Use [Runtime.run_headless/3](../../../lib/jidoka/runtime.ex) for execution and delivery. The host must tolerate repeated callbacks.

**Check** [controlled slots](../../../test/jidoka/runtime/headless_unit_test.exs#L77). Fail the first delivery, hold a callback across worker restart and repeat with a builder that changes IDs. Test a missed slot, a busy Agent and restart after terminal failure. Completion is local to the worker.

**Pass** when a stable retry produces two builds, one execution and two deliveries. Skip expired slots. Mismatches fail before submission. Use `identity: :legacy` during migration.
