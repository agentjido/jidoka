# Jidoka plans

Start with the [layer map](../architecture/layers/README.md) and the
[verified core workflow](core/README.md). Use `bw ready` for assignments.
The dated plans record decisions at the time of each change.

## Current checks

| Scope | Where to check |
| --- | --- |
| Running a saved Agent | The [core record](core/README.md#local-verification) covers the twelve layers. |
| Cost of another Turn | Compare [Sessions](core/sessions.md) with the [offline measurements](../../test/load/README.md#separate-active-history-from-inactive-sessions). |
| Link reliability | The [test ladder](2026-11-24-link-integration-test-ladder.md) separates tested behavior from future scenarios. |
| Delivery | The [integration record](2026-12-12-integration.md) describes the original inventory. Use `bw show jidoka-y5c` for remaining dependencies. |

## On hold

- [Jidoka Apps](2026-11-24-1557-jidoka-apps-decision-log-plan.md) and [Multiplayer](2026-12-07-jidoka-multiplayer-link-plan.md) need a new owner decision before work starts.
- [Hex integration](2026-11-25-0900-jidoka-hex-integration-plan.md), [Desktop signing](2026-11-28-signed-desktop-release-ci-plan.md) and [upgrade notifications](2026-11-25-0827-upgrade-notifications-plan.md) are outside this round.

## Archive

Keep the original paths so that older reviews and issues still open the
right documents. An unchecked item describes a past proposal. Archive
status makes no claim that every proposal shipped.

| Original scope | Historical plans |
| --- | --- |
| Storage and original Actor design | [Dual storage](2026-10-05-001-refactor-ash-dual-storage-plan.md), [Runtime boundaries](2026-10-06-001-refactor-actor-runtime-boundaries-plan.md), [Definition lifecycle](2026-10-06-002-feat-actor-definition-lifecycle-plan.md), [Activity domain](2026-10-06-003-feat-actor-activity-domain-plan.md), [Onboarding](2026-10-28-001-feat-global-onboarding-workflow-plan.md) |
| Jido v3 migration | [Upgrade](2026-11-14-001-jidoka-consolidated-v3-upgrade-plan.md), [Server burn-in](2026-11-14-1140-jido-v3-agent-server-burn-in-plan.md), [Workspace removal](2026-11-14-1618-remove-prototype-workspace-surface-plan.md), [Recovery loop](2026-11-14-1619-extract-internal-recovery-loop-plan.md), [Work contract](2026-11-14-1620-durable-agent-work-contract-plan.md), [Chat surface](2026-11-14-1621-chat-first-product-surface-plan.md), [Catalogs](2026-11-14-1622-converge-capability-operation-catalogs-plan.md), [Vocabulary](2026-11-14-1623-simplify-public-vocabulary-plan.md), [Documentation](2026-11-14-1624-correct-documentation-drift-plan.md), [Retention](2026-11-14-1625-capability-retention-review-plan.md), [Organization proposal](2026-11-14-2043-chat-first-agent-organization-refactor-plan.md) |
| Agent execution | [Definitions](2026-11-23-1845-agent-definition-hard-cut-plan.md), [Inference](2026-11-23-1954-inference-refactor-plan.md), [Runtime](2026-11-23-2009-agent-runtime-refactor-plan.md), [Inbox](2026-11-23-2103-runtime-inbox-cutover-plan.md), [Examples](2026-11-24-0703-runtime-example-rebuild-plan.md) |
| Chat and onboarding | [Components](2026-11-24-chat-live-components-plan.md), [Sidebar](2026-11-24-chat-sidebar-plan.md) |
| Operator setup | [Onboarding](2026-11-24-operator-onboarding-plan.md), [Scope](2026-11-24-operator-onboarding-scope.md) |
| Access | [Browser and Link credentials](2026-11-25-0940-jidoka-browser-and-link-auth-plan.md) |
| Agent editing | [Revision editor](2026-11-28-agent-chat-and-revision-editor-plan.md), [Agent experience](2026-11-28-agent-experience-plan.md), [Test runs](2026-11-28-operator-agent-test-run-plan.md), [Operator workflow](2026-11-28-operator-chat-improvement-goal.md) |
| Operations | [Context inspection](2026-11-29-admin-context-inspection.md), [Diagnostics](2026-11-29-admin-diagnostics-plan.md), [Admin review](2026-11-29-admin-ten-rounds.md), [Turn history](2026-12-07-agent-turn-history.md) |
