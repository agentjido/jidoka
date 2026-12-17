# Jidoka integration plan

Use `bw show jidoka-y5c` for live status. Mike accepts delivery.
Each task owner must record its checks and the GitHub commit before closure.
Keep the original inputs until the final comparison.

## Baseline and recovery

The starting commit is `b727c49`. It includes the scoped repair from PR #10.
The previous repair branch has the same tree. The history worktree at
`d834ac4` is an ancestor. Neither needs another merge.

The two saved changes contain 87 entries across 79 paths. Ticket
`jidoka-y5c.1` covers the recovery copy and the shared issue history.
The December 7 changes include 14 exact matches and 17 later versions.
Keep the current SQLite implementation and PostgreSQL migrations. Retain
the four local files privately under `jidoka-y5c.9`.

The December 10 changes include 36 tracked files and 15 new files.
Use a three-way merge for Runtime and the Mix project. Preserve the repair
handoff and newer dependency versions. Test the combined result before
discarding any original. Previous local test results do not prove delivery.

## Integration order

The numbers below refer to children of `jidoka-y5c`.

1. **2** Update Decimal and HPAX. Check the lock diff and Hex audit.
2. **3** Integrate embedded startup, host routes and Admin authorization.
   Verify access denial and revocation, including idle sessions and downloads.
3. **4** Register host Agent definitions. Reject conflicting revisions and
   stale checkpoints. Verify that restart preserves host ownership.
4. **5** Run Signals without Chat. Save each result and its index together.
   Retry callbacks without repeating the Turn. Check concurrent admission.
5. **6** Add schedules, local Link subscriptions and Admin session history.
   Verify cursor reuse, duplicate suppression and trace privacy after restart.
6. **7** Register host operations and RunLua. Check schemas, grants, transport
   restrictions and resource limits. Repeat the Operator repair tests.
7. **jidoka-82f.10** Test and tag Jidoka UI. Pin the tag in Jidoka and
   verify both hosts before closing the UI epic.
8. **8** Test a separate ReqLLM Maintainer copy with compatible Ash and
   UI versions. Run the showcase and complete fixture suite. Record all
   changes to the test copy. Do not use live services.
9. **jidoka-tkh** Compare the Operator, a summary and scoped evidence
   with deterministic fixtures. Check the original failure, two regressions
   and denial outside the permitted Turn. Keep the paid benchmark on hold.
10. **jidoka-9l7** The owner deferred the [multiplayer proposal](2026-12-07-jidoka-multiplayer-link-plan.md).
    It no longer blocks delivery. Keep all three decisions open.
11. **10** Check dependency sources, overrides, assets, package contents and
    clean installation. Report any missing upstream releases. Do not publish.
12. **11** Verify local and remote state. Keep the shared Beadwork branch.

## Delivery checks

Run `mix precommit`, PostgreSQL and SQLite tests, and the CI coverage check.
Require passing GitHub checks for the merge. Repeat the comparison against
the resulting main commit. If a change fails, retain the inputs, isolate the
failure and repeat the affected checks. Revert a delivered regression in a
new commit. Do not rewrite shared history or move a published tag.

Preserve local data before retiring a checkout. Check both issue stores,
open pull requests, worktrees, stashes, branch tips and the final CI result.
Leave any unresolved decision visible in Beadwork.
