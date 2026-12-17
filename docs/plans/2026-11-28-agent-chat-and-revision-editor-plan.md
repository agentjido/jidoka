---
title: Simplify Agent Chats and editing
type: implementation-plan
date: 2026-11-28
last_reviewed: 2026-11-28
status: proposed
---

# Simplify Agent Chats and editing

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

After setup, the owner can ask the pinned Operator to draft an Agent, approve
it, and open its main Chat in one click. The same Agent has one sidebar entry
even when it has several conversations. The owner can edit the Agent through
a form, save a revision, and test the saved revision. The requester owns and
accepts the milestone.

This plan follows the [Operator authoring milestone](2026-11-28-operator-agent-test-run-plan.md).
Use the checkout that contains the sidebar work from `jidoka-o6i.8` as the
implementation baseline. Review the integrated result with the requester.

## Current behavior

- The main private Chat uses a stable room ID for its participants. The pencil
  button starts a separate room. Chat lists that room under **Direct messages**
  even when the Agent has a sidebar entry. The Agent picker there also opens
  the main Chat. [Room identity](../../lib/jidoka/chat/rooms.ex#L489) ·
  [Existing sidebar test](../../test/jidoka_web/live/chat_live_test.exs#L554)
- An ordinary Agent's private Chat opens a thread after a message. The
  Operator has a flat transcript and its own reply status and Lua details.
  [Post routing](../../lib/jidoka_web/live/chat_live.ex#L574) ·
  [Reply status](../../lib/jidoka_web/live/chat_live.ex#L704)
- The workbench saves a revision from a complete JSON document. A failed test
  exposes a separate Model and Instructions form. The definition store already
  supports version checks, repeat saves, no-change saves, and restore.
  [Workbench forms](../../lib/jidoka_web/live/agent_workbench_live.html.heex#L107) ·
  [Revision store](../../lib/jidoka/agents/store.ex#L71)

## Proposed owner flow

1. On first run, connect a text model and open the Operator. Show the Operator
   model selected for a new draft. Let the owner change it before approval.
   After approval, make **Open chat** the primary action and **Run a test** the
   secondary action. [Setup](../architecture/onboarding.md) ·
   [Draft model default](../../lib/jidoka/agents.ex#L212)
2. In the Chat sidebar, show the pinned Operator, one row per saved Agent,
   and **Rooms** for shared conversations. Select an Agent to open or return
   to its main Chat. Keep its row selected when a separate Chat is open.
3. Use a labeled **Chats** menu in the header for **Main chat**, previously
   saved separate Chats, and **New chat**. Identify separate Chats by a stored
   title or a short excerpt and date. The main Chat remains the sidebar
   destination. Provide links to existing multi-party and older conversations
   through **Rooms** when they do not belong in one Agent's list.
4. Read and send messages in one private transcript. Show pending and failed
   replies there. Existing thread links still open the thread they name.
   Shared rooms keep their thread controls.
5. Select **Edit Agent** from private Chat or open the Agent definition. Use
   **Definition**, **Tests**, and **Revision history** to reach each task.
   **Definition** starts with Name and Description, plus Model and Instructions
   for a definition that already has the supported AI Plugin. Show Agent ID
   and current revision as read-only values. **Save revision** saves the edit
   and shows its revision number. **Cancel** returns to the saved values.
   Keep full JSON editing and import under **Advanced**.
6. Use **Edit Agent** from a failed test to open the same editor with the run
   reference. After saving, show **Run same input** with the target revision.
   Keep both results available by their original links.

## API and data

**Chat identity and listing.** Put saved Agent validation and the main Chat
open rule behind one transport-neutral `Jidoka` function. Call it from the
existing Link handlers. Reuse the current stable participant-set ID. Keep
`chat.start` for explicit separate Chats and send a retry key for each new
Chat request. Identify a private Chat by its authorized owner, Agent, and
room type. Use an explicit main or separate value at the boundary. Filter by
Agent before applying the cursor and limit. Keep current Link operations and
URLs valid. Verify the owner and membership on every read or write. Preserve
stored room IDs and messages. [Chat boundary](../../lib/jidoka.ex#L290) ·
[Main Chat operation](../../lib/jidoka_link/operations/chat_rooms.ex#L229) ·
[Separate Chat operation](../../lib/jidoka_link/operations/chat.ex#L15)

**Private replies.** Use room history for the private transcript, including
saved threaded replies. Submit private follow-ups in the conversation's room
scope so they use the same Session. Keep both existing message submission
paths and give them the same browser behavior. Provide authorized reply status
and cancellation in private Chats. Keep the Operator checks for its Lua
details, progress, and draft approval independent of the transcript layout.
[Message submission](../../lib/jidoka_web/live/chat_live.ex#L548) ·
[Reply status API](../../lib/jidoka/chat.ex#L189)

**Field edits.** Read the editor fields through Link. Validate a field update
in Agents, against the exact revision the owner opened. Accept only Name,
Description, Model, and Instructions in this form. Apply the fields with the
existing definition editor and save with `expected_stream_version` through
the existing revision store. Preserve the Agent ID, state schema, and all
other Plugin and capability configuration. Use the existing trusted catalog.
Return field errors and the current revision on a conflict. Keep the entered
values visible and let the owner reload the latest revision before saving.
Use the existing revision behavior for identical saves and restore. Keep
structured editing behind the owner boundary and reuse the existing full
document Link contract for machine clients. [Definition editor](../../lib/jidoka/agents/definition.ex#L62) ·
[Revision API](../../lib/jidoka/agents.ex#L230) ·
[Module boundaries](../architecture/module-boundaries.md)

**Test and runtime.** Save only the definition. Tests run the selected saved
revision in isolation. When a live Agent uses a different revision, show
**Saved revision** and **Live revision** with their numbers. Keep the
Operator's reserved definition and model controls on their existing paths.
Changing the live revision is a separate runtime decision for the requester.
[Runtime status](../../lib/jidoka/runtime.ex#L37) ·
[Test API](../../lib/jidoka.ex#L90)

## Tasks and checks

Beadwork epic `jidoka-pz1` tracks the milestone. The first work can start on
Chat identity and on field edits. Each dependency requires the preceding
checks to pass. Assign one implementer per task when work starts. The
requester reviews the integrated result.

| Task | Depends on | Acceptance check |
| --- | --- | --- |
| T1. Unify the Agent Chat API (`jidoka-pz1.1`) | None | Repeat and concurrent main opens return one room ID. A retry of a separate Chat returns one room and a new request gets its own room. A paginated Agent list shows both types, filters before pagination, and excludes unauthorized rooms. |
| T2. Show one Chat entry per Agent (`jidoka-pz1.2`) | T1 | Approval adds one row without reload. The pinned Operator and main Chat stay one click away. Separate Chats appear in the Agent's menu, with links that preserve existing history and current selection. |
| T3. Keep private replies in the transcript (`jidoka-pz1.3`) | T2 | In the main and a separate Chat, send two prompts and see replies in that transcript. Verify continuation, pending and failed reply status, and cancellation. Open an old thread link and a shared-room thread. |
| T4. Save typed Agent edits as revisions (`jidoka-pz1.4`) | None | Save an edit to a basic and a custom definition. Validate field errors and the version, reject reserved identity and unauthorized updates, preserve other fields, and verify no-change and retry behavior through public APIs. Cover both stores. |
| T5. Use one Agent revision editor (`jidoka-pz1.5`) | T4 | Edit and cancel in the workbench. On an invalid or stale save, keep the entered fields and the stored definition. From a failed test, save a correction through the same editor and rerun the original input. Verify Advanced JSON and restore. |
| T6. Connect and verify the full owner flow (`jidoka-pz1.6`) | T3, T5 | Link private Chat to the editor and the approved draft to Tests. Complete the scenario below in one signed-in in-app browser session. Run the focused automated checks and `mix precommit`. Record browser and test evidence. |

```mermaid
graph LR
  T1[Chat API] --> T2[Chat navigation] --> T3[Private transcript]
  T4[Revision API] --> T5[Revision editor]
  T3 --> T6[Owner flow]
  T5 --> T6
```

## Milestone acceptance

1. Connect a model on a fresh setup and ask the Operator for **Release Notes
   Reviewer**. Approve revision 1. Confirm that the Operator stays pinned and
   the reviewer appears once without a reload.
2. Open the main Chat. Send `Launch Friday. Priya will write the release
   notes.` and then ask who owns the task. Check both replies in the same
   transcript. Start one separate Chat from **Chats**, then reopen both Chats.
   Verify their distinct histories, one Agent entry, and the original room
   links after reload.
3. Open a failed test of revision 1. Edit Model or Instructions through
   **Edit Agent**, save revision 2, and select **Run same input**. Verify the
   same stored input, a new isolated run, and the original result link.
   Submit a different edit from a stale form and verify that it cannot replace
   revision 2. Check the **Revision history** entry and the live revision
   label when the live Agent still uses revision 1.
