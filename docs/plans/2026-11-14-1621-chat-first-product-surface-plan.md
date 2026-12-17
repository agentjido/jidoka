---
title: Build data-driven Chat rooms and direct messages
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-24
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Build data-driven Chat rooms and direct messages

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

Make Chat the shared conversation surface for humans and Agents. Store room
configuration, membership, and history in Ash. Use Jido Chat v3 for Room
runtime behavior and Jidoka Runtime for Agent execution. Start with the
transport-neutral API. This plan does not authorize feature implementation
or a database cutover.

## Product Contract

### Summary and actors

Humans and Agents can be room members, message authors, and recipients.
A human-to-Agent DM is the usual case. Agent-to-Agent and mixed groups use
the same room and message contract. Each Agent can participate in more than
one room.

### Requirements and key flows

| ID | Required behavior |
| --- | --- |
| CHAT-1 | Create, list, and open independent named group rooms with up to 50 active participants total, including humans and Agents. Room settings and membership come from Ash records. Authorized members can join or leave a group under its access policy. |
| CHAT-2 | Open one DM for a unique set of up to four human or Agent identities. An authorized request with the same set returns the same room regardless of order, requester, or concurrent retries. A different set has a different room. |
| CHAT-3 | Check access on room listing, transcript reads, subscriptions, membership changes, and posts. Use the authenticated human or executing Agent identity. Record the actual author on each post. |
| CHAT-4 | Save each accepted message to the ordered room transcript. Preserve reply links and thread identity across restart. Keep Agent execution context independent by room and thread. |
| CHAT-5 | Allow Agents to post through an authorized Action. Allow a room message to start selected Agent turns under stored per-member response rules. Recover accepted work without duplicate visible replies. |
| CHAT-6 | Give Chat its own room list and transcript. Agent pages open a DM through Chat. Integrate onboarding through the same contract after checking the Guide Session rules. |
| CHAT-7 | Let an Agent find its recent conversations, mentions, and replies. Give each turn a bounded context packet and let the Agent fetch older evidence with targeted queries. |

### Acceptance examples and success criteria

- A human opens a DM with an Agent. The Agent opens it with the same exact
  participants and gets the same room ID. Two Agents can also open a DM
  without a human member.
- Two callers open a DM with the same four participants concurrently in
  different orders. Both get the same room, with four membership rows and one
  declaration. A fifth participant is rejected.
- A named group at 49 active participants accepts only one of two
  concurrent join requests. A repeat join by an active member keeps the
  same participant count.
- A named group and a DM share one Agent. After a restart, both rooms have
  their own history and membership. The Agent's reply and Session context
  stay in the room that triggered the turn.
- A room has more than 1,000 messages across several threads. A mention in
  an older thread gives the Agent the trigger, the relevant prior exchange,
  and a pointer to the root within its context budget. Its query does not
  scan the room transcript. A reply in another thread uses a separate Session.
- A requester outside a private room cannot use its ID to read or subscribe
  to its transcript, or post with a member's identity.

### Scope and decisions

The first API uses private rooms and explicit access grants. The initial
design assumes two to four distinct participants in a DM, including the
requester. A DM's participant set is fixed. A change to that set opens or
finds the DM for the new set. Membership suspension can remove access
without changing the DM key. These are proposed defaults for the first slice.

Keep the shared transcript as the conversation users see. Keep Sessions as
per-Agent execution history. Provider bridges, public room discovery, file
attachments, voice, and video are outside this plan. A named group remains
the path for a separate conversation with the same people.

The installed-data review must determine which old rooms can take a DM key
without ambiguity. Decide how the UI presents historical duplicate rooms
before assigning a canonical DM among them.

## Planning Contract

### Current system

The current public Chat create and post calls return
`:agent_execution_unavailable`. Room and transcript reads check the owner.
Ash already has Room, RoomMessage, and AgentBinding resources for both
storage targets. The old Room member map and AgentBinding can both hold
Agent participation data. The current Runtime stores native Sessions by
ID in its checkpoint store. The current Chat binding does not have a
Session foreign key. [Chat API](../../lib/jidoka/chat.ex#L10) ·
[Room](../../lib/jidoka/chat/room.ex#L67) ·
[AgentBinding](../../lib/jidoka/chat/agent_binding.ex#L84) ·
[Session storage](../../lib/jidoka/runtime/session_store.ex#L8)

Jido Chat `release/v3` at `2494006` supplies durable Room records,
declarations, membership, history, and atomic storage commands. It uses a
registered definition key to start each room and restores state from
storage. Its Participant plugin observes one room and can send a fixed
reply on mention. Jidoka needs its own delivery policy for dynamic Agent
membership and saved Agent execution.
Upstream history stores `thread_id` and supports bounded pages within a
thread. Jidoka must add the thread index, participant activity, and context
assembly for its Agents.
[Runtime guide](https://github.com/agentjido/jido_chat/blob/2494006e0f4212a3c8e38275eb46243e395591ce/guides/runtime.md) ·
[Storage guide](https://github.com/agentjido/jido_chat/blob/2494006e0f4212a3c8e38275eb46243e395591ce/guides/storage_adapters.md) ·
[History contract](https://github.com/agentjido/jido_chat/blob/2494006e0f4212a3c8e38275eb46243e395591ce/lib/jido_chat/runtime/storage/history.ex) ·
[Participant plugin](https://github.com/agentjido/jido_chat/blob/2494006e0f4212a3c8e38275eb46243e395591ce/lib/jido_chat/runtime/participant.ex#L13)

### Target system and key technical decisions

**Room configuration.** Use one trusted Room definition for the first
implementation. Map its string definition key to a module in code.
Keep each room's kind, title, access and response settings, and lifecycle
data in Ash. Validate typed settings and make updates revision checked.
Apply product rules through Chat and the Room authorizer. The upstream
manager loads Plugin options from the registered definition. A setting that
must change those options needs a supported activation path.

Set the registered Room definition's member limit to 50. Enforce the named
group limit in the same database transaction as membership activation so
concurrent joins cannot exceed it. DM creation uses its four-participant limit.

**Identity and uniqueness.** Represent each participant by a typed stable
identity such as `{human, user_id}` or `{agent, agent_id}`. Resolve the
complete Jido Address for Agent delivery. Build the DM key from a versioned,
unambiguous encoding of the sorted, distinct typed identities. Scope the
database identity to the existing security boundary, or to the installation
when there is no tenant boundary. Apply the uniqueness constraint on both
database targets. Store the canonical set for verification. Authorize the
request before returning a found room. In one database transaction create
the Room, declaration, and initial membership rows. On a uniqueness race,
read the winning Room, validate its set and the caller's access, and return
its ID. Reconcile activation after commit.

Require permission to include each target participant. An Agent opens a DM
under its own identity and the grants for that Agent. Use a trusted identity
resolver for both Room commands and Chat access checks. An upstream Room
Address is an identifier and does not grant access to the room.

**Membership and history.** Use one Ash membership record per room and
principal. Project it into upstream membership callbacks. Add Agent-only
response settings on that record or in one linked binding. Keep message
identity and sequence unique within each room. Store the typed committed
Signal and its query fields in RoomMessage. Use revision and uniqueness
checks in the database and implement atomic Commit across the involved
resources. Use the room Bus for notification and re-read the authorized
projection after reconnect.

**Agent participation.** Derive the Agent author's identity from trusted
execution context. A registered Chat Action can request a post for that
Agent subject to an active membership check. A committed room post can
select active Agent members using stored `always`, `mentioned`, or
`manual` settings. Keep automatic replies as the default in a human-to-Agent
DM. Start with explicit mentions in multi-Agent rooms.
Allow Agent-authored messages to request another Agent's turn through an
explicit mention. Exclude self-delivery. Generated replies do not
automatically trigger more Agent turns. Apply the same rule to posts that an
Agent Action makes during an automatic response turn. Record trusted turn
provenance so this rule also applies after a retry. Bind each Agent Session
to the room and conversation scope. Use the Chat thread ID as the scope for
replies and the room timeline as the scope for top-level conversation.
Store the Session binding under that scope. The membership row grants
access to the room. It does not carry one shared Session ID.

**Recovery.** Preserve a durable identity for each room message and selected
Agent. Record the accepted work from the message commit or prove a durable
reconciliation path from committed history. Recheck membership before
execution and before publication. Use the same work and reply IDs on retries.
Use Runtime's retained turn result to recover a committed turn before
considering resubmission. Prove recovery across Session save, reply append,
and acknowledgement. Multiple Bus notifications must converge on the same
durable work. Keep the transcript available when an Agent turn fails.

### Durable threads and Agent context

**Preserve reply structure.** Use the root message ID as the stable Chat
thread ID within the room. Store the upstream `thread_id` and `reply_to_id`
with each reply. Check the parent and root in the same room. Apply the same
scope to nested replies and Agent posts. The root can remain a top-level
message. A thread read fetches it by ID and queries replies by thread ID.
Maintain a small Ash thread projection for root ID, last activity, and
reply count. Update it with the message commit so duplicate delivery cannot
change the count twice. Rebuild it from message facts after a failure or
migration. A Chat thread is shared. The `Jido.Thread` inside a Session
records one Agent's execution history.

**Provide narrow reads.** Expose these reads through the public `Jidoka`
API and optional trusted read-only Agent Actions. Apply current room
membership and history access rules to each read, including cursor reuse.

| Read | Expected result |
| --- | --- |
| Get a message or a window around it | Look up the exact room and message ID. Page a bounded number of messages on either side in the selected thread or timeline. |
| Get a thread or list recent threads | Return root and activity metadata. Page replies by sequence. Filter recent threads to the Agent's participation when requested. |
| List my activity | Query the Agent's mentions, authored posts, and replies to its messages. Filter by room, thread, and sequence cursor. Derive the Agent identity from trusted context. |
| Search authorized history | Query terms in a selected room or thread. Allow author and time filters, return small excerpts with message IDs, and let the caller fetch the originals. Use an indexed text query on each supported database. |

Use keyset cursors and stable tie-breakers. Bind each cursor to its query
scope. Select typed fields in Ash and add indexes for room and sequence,
room and thread and sequence, and participant activity. Record mention and
reply targets in a searchable relation or projection. Run filters and
limits in the database. Enforce a maximum page size and response byte
budget. Include a continuation when more results exist. Check query plans
on both database targets. Each query must apply access scope before it
returns results, counts, excerpts, or summaries.

**Build the turn context from indexed reads.** Anchor the context to the
committed trigger's room sequence. Include the trigger, thread root and
reply parent when applicable, a compact summary if available, and recent
relevant messages from that scope. Prefer direct mentions, replies to the
Agent, and the Agent's own recent contributions over unrelated room traffic.
Keep the trigger in the packet and bound the other content by both message
count and token budget. Start with a proposed maximum of 20 historical
messages and 4,000 tokens for the history and summary combined. Cap the
budget further if the model has less room. Mark omitted ranges and give
the Agent stable message IDs and cursors to fetch them. Save the summary
revision and selected message IDs or the assembled context with accepted
work. A retry uses those inputs after it checks access again.

**Compact long conversations without losing evidence.** Maintain a
versioned summary per room and conversation scope with the last covered
sequence and source message IDs or ranges. Update it from bounded batches
outside the post path. Preserve the original transcript. A stale or missing
summary leaves exact reads and recent messages available. Treat summary
text as derived conversation data and support source lookup. Apply the
same access rules to all covered messages before serving the summary.

**Bound the Session path too.** Measure the current Runtime's full Session
read, validation, and save. An indexed Chat query does not bound a growing
`Jido.Session` document. For long-lived scopes, use a bounded active Session
segment with durable references to prior segments. Preserve the Chat scope
and turn identity when a segment closes. Store only the context needed for
continuation in the active segment. Keep prior execution history available
by explicit lookup. Prove that a change of segment and a retry preserve
turn and reply correlation before enabling automatic responses.

### System boundaries and change surface

| Owner | Responsibility |
| --- | --- |
| Jidoka public API and Chat | Open DM, create group, list and read rooms, manage membership, post, and read history. Validate callers before exposing room data. Return public values and errors. |
| Chat Ash domain and adapter | Room, declaration, membership, history, thread and activity projections, and Chat delivery references. Implement the upstream storage capabilities required for enabled features. |
| Jido Chat Runtime | Activate Room Agents, apply Room commands, and publish committed facts. Use the existing Jidoka Jido instance. |
| Jidoka Agents and Runtime | Resolve saved Agent identities and revisions. Own lifecycle, turns and Session storage. Add Chat-specific work through the public execution contract. |
| Phoenix | Authenticate callers, render Chat, and update authorized subscriptions. Keep existing onboarding behavior during the backend slices. |

Use the dependencies and exports allowed by the module boundary guide.
Review required boundary changes when introducing the integration. Use the
onboarding guide before changing first-run routing or Guide Session behavior.
[Module boundaries](../architecture/module-boundaries.md) ·
[Onboarding](../architecture/onboarding.md)

### Implementation units and work graph

| Unit | Depends on | Change and acceptance |
| --- | --- | --- |
| U1. Durable rooms | Updated Jido Chat dependency | Map Ash to Rooms, RoomDeclarations, Memberships, History, and Commit. Provision two rooms from one registered definition. Recover both after supervised restart. |
| U2. Membership and DMs | U1 | Add typed principals, policy checks, group membership, and atomic DM open-or-create. Exercise the group capacity limit, DMs with two to four participants, Agent-only rooms, concurrent retries and access denial through the public API. |
| U6. Thread history and context | U1 for message storage, U2 for authorized reads | Preserve reply links, build the indexed thread and activity reads, and assemble bounded context. Verify exact lookups, summaries, and the 1,000-message case. |
| U3. Agent participation | U6 and recoverable Runtime turns | Register post and history Actions and add durable response work. Prove mention routing, scoped and bounded Sessions, revocation, reply recovery, and prevention of automatic reply loops. |
| U4. Chat surface | U2 for room navigation, U6 for threads, U3 for automated replies | Add authenticated room list and transcript with thread navigation. Route Agent page DM entry through Chat. Exercise room navigation, reconnect, and message delivery in LiveView tests. |
| U5. Onboarding and cutover | U3 and U4 | Apply the onboarding rules, verify supported stored data, and prove both database targets before enabling the new paths on installed databases. |

The public Chat boundary is in [`Jidoka.Chat`](../../lib/jidoka/chat.ex).
Ash stores named groups, fixed DM participant sets, settings, membership,
history, summaries, and reply work. An active shared room grants an Agent
permission to invite the same participant to a different room.
The Jido Chat Runtime reads those records and restores managed Rooms.
Product writes pass through Chat so the same transaction applies membership,
capacity, transcript, and reply work rules.

Agent replies use saved context and retained Turn results. The reply worker
builds extractive summaries from bounded batches and reuses or closes Sessions
within one room and thread scope. The authenticated Chat page opens groups,
threads, and Agent DMs. The first-run Guide Session remains transient.
Live PostgreSQL checks and installed-database cutover remain open.

### Verification Contract

Use public API tests for room access, atomic room creation, membership,
message order, and receipts. Test permutations of participant order and
requests from different members. Use distinct human and Agent IDs with the
same string value to verify type separation. Confirm a failed transaction
leaves no partial room or membership. Restart the Room Runtime to test
hydration. Interrupt reply work after turn commit and after reply append
to test deduplication. Test unauthorized reads and subscriptions, and
revocation while work is pending. Use both PostgreSQL and SQLite for
storage and concurrency checks when the Server workflow is authorized.

For CHAT-4 and CHAT-7, seed more than 1,000 unrelated room messages, an
older thread with relevant exchanges, and two threads with the same Agent.
Verify the selected source IDs, context budget, keyset paging, and index
use. Measure the rows read by context assembly and verify that unrelated
room history does not increase them. Test stale and rebuilt projections,
stale summaries, restart, cross-room reply links, access revocation on
cursor reuse, and Session rollover during interrupted reply work.

Use focused `mix test` runs for each slice and `mix precommit` for the
final application change. Use LiveView element IDs for route and transcript
assertions and verify the normal Phoenix browser workflow when the UI lands.

### Rollout, recovery, and open decisions

Inventory existing Chat rows before enabling writes for installed databases.
Preserve room IDs, message IDs, history order, reply links, and accessible
transcripts. Backfill thread projections from valid stored reply facts.
Keep messages with missing thread links in the room timeline.
Convert historical membership only where the principal and its access are
known. Check whether legacy message payloads can reconstruct valid upstream
history before choosing a conversion. Preserve ambiguous history for read
access under its existing policy. Rehearse recovery on a copy of each database.
Keep feature enablement reversible and retain old data until the new read,
write, and recovery checks pass.

U1 can start with isolated test data. Cutover requires a disposition for
historical duplicate DMs and evidence that the Runtime can recover a turn
that committed before Chat saved its reply. Defer automatic replies until
that recovery test passes.

### Definition of Done

The same authorized participant set always opens the same DM. Independent
rooms can share an Agent while their membership, transcript, and Session
context stay isolated. Agents recover bounded context from indexed, authorized
thread and activity reads. Committed messages and accepted reply work survive
restart. Both database targets pass the storage contract. Chat routes and
Agent entry points use the public API.

### Planning sources

[Public Jidoka API](../../lib/jidoka.ex#L163) ·
[Runtime execution](../../lib/jidoka/runtime.ex#L36) ·
[Runtime rebuild plan](2026-11-24-0703-runtime-example-rebuild-plan.md) ·
[Chat-first product plan](2026-11-14-2043-chat-first-agent-organization-refactor-plan.md) ·
[Jido Chat v3 branch head](https://github.com/agentjido/jido_chat/commit/2494006e0f4212a3c8e38275eb46243e395591ce)

## Adapter Results

Markdown is the canonical plan.
