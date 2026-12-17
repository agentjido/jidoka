---
title: Create, test, and fix an Agent from Operator chat
type: implementation-plan
date: 2026-11-28
last_reviewed: 2026-11-28
status: proposed
---

# Create, test, and fix an Agent from Operator chat

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

One Jidoka owner can ask the Operator to draft a basic Jido chat Agent,
review and approve it, run a text input, find the cause of a failure, save a
correction, and run the original input against the new revision. Both runs
remain available by link. The milestone starts after normal sign-in and
onboarding. The requester owns and accepts the milestone. Assign one
implementer to each task when it starts. The implementation target is the
first integrated review that passes the acceptance scenario.

Use the existing basic chat Agent profile, with a model and instructions.
Keep the first test run to one text input and one Jido Turn. The owner can
change the model or instructions to correct a failure. Workbench JSON remains
available for advanced authoring. This assignment authorizes planning and
Beadwork tracking. Each implementation task needs its own assignment.

## What exists today

- The Operator's `build-agent` skill saves and activates through Link for
  configured Agent IDs. `Jidoka` already previews canonical Agent definitions,
  saves revisions, and detects stale writes. Reuse that code to build and
  approve a draft. [Skill](../../priv/skills/build-agent/SKILL.md) ·
  [Authoring API](../../lib/jidoka/agents.ex) · [Link](../../lib/jidoka_link.ex)
- Chat already displays model-generated interaction cards. Their buttons
  send a conversational reply. Use the card layout for the draft and give its
  approval button a trusted owner operation. [Chat interaction](../../lib/jidoka/chat/interaction.ex) ·
  [Chat LiveView](../../lib/jidoka_web/live/chat_live.ex)
- Runtime can load a specific saved definition. Ordinary Chat can resolve a
  live worker from the stable Agent Address. Its reply work stores a coarse
  failure and the Session writer records committed turns. A test run needs its
  own identity, exact revision, and terminal result. [Runtime](../../lib/jidoka/runtime.ex) ·
  [Reply work](../../lib/jidoka/chat/replies.ex) ·
  [Session store](../../lib/jidoka/runtime/session_store.ex)

## Proposed design

**Approval.** The Operator calls a proposal operation from the owner's private
Operator Chat. It submits structured fields to the existing basic-chat
definition builder. Agents stores the validated draft with its owner, room,
version, and canonical definition. Show the ID, name, instructions, model,
and capabilities in a server-rendered card. Let the owner edit the ID, name,
instructions, and model, then review the updated draft. The browser sends
only the draft reference and version for approval. The server checks the
current owner, room, and version, then saves the exact definition and records the approved revision in
one transaction. A retry returns the same revision. An ID collision leaves
the draft open for correction. In Operator Chat, replace the automatic
create and activate grants with proposal-only authoring. Keep the published
Link commands under their existing client grant checks. Require the browser
approval operation for every draft approval.

**Run.** The owner enters text and chooses **Run test** on the approved
Agent. Runtime loads that saved revision and starts a supervised Jido worker
with a distinct identity, a fresh Session, and `persistence: false`. Use
Jido's normal Signal and Turn APIs and the configured inference client.
Accept only the basic chat profile, with an empty tool list and no Realm
binding. Validate that profile again at execution. Stop the test worker when
the run ends. This gives the owner a real Jido execution while preserving the
live worker's state, revision, and Chat history. The alternative of executing
in the live Agent Chat would reuse its composer, but current Chat admission
can select a resident revision and carry prior history into the run.

**Result.** Runtime stores the accepted input verbatim, Agent ID, revision,
run and Turn IDs, start and end times, status, and safe result or failure
details. Reuse the checkpoint adapter's conditional writes for one record
per test run. Qualify that choice against both stores. An Ash run table
would support a history index. This milestone needs a read by ID, so use
the smaller record keyed by run ID. Authorize every read and rerun against
the saved owner and Agent. Show the original input, revision, status, and
brief output or failure stage, model, and reason. Map known failures to
short messages. Keep raw provider responses, credentials, and stack traces
out of the view and the run record. A duplicate request reuses its run ID.
If a worker stops before a result can be saved, show the outcome as unknown
and preserve its input. Require a new owner action to try again.

**Correction.** Link the failed result to the Agent editor. Save a corrected
model or instructions with the expected stream version. Then show the newer
saved revision and let the owner select **Run same input**. Read the text
from the original run on the server. Start a new run, Turn, and Session, and
link the two results. Keep the original evidence available. Show a conflict
if the selected revision becomes stale before the new run is accepted.

## Beadwork tasks

Epic `jidoka-o6i` tracks this milestone. Each dependency requires a checked
result. The requester accepts the integrated scenario. The test-run isolation
proof is the first runtime
checkpoint. Review the approval boundary once the Chat card is connected.

| Task | Depends on | Acceptance check |
| --- | --- | --- |
| T1. Store a draft and approve one revision (`jidoka-o6i.1`) | None | A valid proposal saves no Agent before approval. Approval creates one exact revision. Wrong owner or room, stale version, ID collision, and repeat clicks leave a consistent record. Test both storage targets. |
| T2. Show the draft in Operator chat (`jidoka-o6i.2`) | T1 | An owner can request, review, edit, and approve a draft in the private Operator Chat. Reload restores the draft. A forged card, group message, or Agent tool call cannot approve it. |
| T3. Run an exact revision in isolation (`jidoka-o6i.3`) | None | A real Jido Turn uses the selected revision and fresh state even while the live Agent exists. The worker returns an outcome and stops. A model error leaves live state intact. |
| T4. Save test-run input and outcome (`jidoka-o6i.4`) | T3 | The owner can read exact input, safe diagnostics, and revision by run ID after reload. A duplicate request starts one worker. An interrupted run remains visible with an unknown outcome. Test both storage targets. |
| T5. Show the test run and failure reason (`jidoka-o6i.5`) | T2, T4 | From the approved Agent, the owner can submit text, see progress, and open a result that names the revision, failed stage, and cause. A bad request or unavailable run has a clear message. |
| T6. Revise the Agent and run the same input (`jidoka-o6i.6`) | T5 | A revision conflict is visible. On success, a new run uses the original input and the chosen newer revision. The original run keeps its input and failure result. |
| T7. Verify the complete owner flow (`jidoka-o6i.7`) | T6 | A single browser session proves the full scenario. Automated tests prove denial, duplicate handling, and exact input and revision. The normal quality checks pass. |

```mermaid
graph LR
  T1[Draft approval] --> T2[Operator chat]
  T3[Isolated Jido Turn] --> T4[Saved test result]
  T2 --> T5[Run and inspect]
  T4 --> T5
  T5 --> T6[Revise and rerun]
  T6 --> T7[Verify the milestone]
```

## Milestone acceptance

1. In Operator Chat, request a release-notes reviewer. Review its draft.
   Approve it and confirm that Jidoka saved revision 1. Refresh and confirm
   that the same approval still refers to revision 1.
2. Run `Launch Friday. Priya will write the release notes.` Use an inference
   fixture that returns a known model error. The product shows revision 1,
   the model and failure cause, and a way to revise the Agent. Keep the exact
   input and failed result for comparison.
3. Select a working model, save revision 2, and select **Run same input**.
   Verify the same input bytes, a different run and Turn, a fresh Session,
   and the expected fixture output. Reopen both results and verify that the
   original still shows revision 1 and its failure.
4. Use the existing Operator LiveView fixture for automated coverage at the
   inference boundary. Run `mix precommit` and exercise the persisted paths
   on both SQL targets. Check a standard local Phoenix session in the Codex
   browser. Record the actual checks and evidence in T7. [Operator test](../../test/jidoka_web/live/operator_build_agent_live_test.exs) ·
   [Module boundaries](../architecture/module-boundaries.md)

Apply any draft schema change to both migration paths and the release schema
check. Keep the migration additive for existing installations and keep saved
Agents usable when the new entry points are hidden. Verify the migration on a
copy before an upgrade. These are planned checks for implementation.
