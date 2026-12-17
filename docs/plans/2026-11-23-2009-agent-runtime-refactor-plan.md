---
title: Unify Agent Runtime, Inbox Delivery, and Sessions
type: implementation-plan
date: 2026-11-23
last_reviewed: 2026-11-23
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Unify Agent Runtime, Inbox Delivery, and Sessions

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

The [combined Runtime and Inbox cutover plan](2026-11-23-2103-runtime-inbox-cutover-plan.md) supersedes this plan. Use it for implementation. This file records the original refactor design and requirement IDs.

## Goal Capsule

- **Objective** Accept a Signal or Session message, run it on the selected Agent instance, and let the caller recover the receipt and result after a restart.
- **Means** Put Inbox delivery, Agent instance lifecycle, and Session persistence in `Jidoka.Runtime`. Use Jido v3 for activation, checkpoints, Turns, and retained results.
- **Authority** This request authorizes this plan. Implementation and release execution require their own authority.
- **Stop conditions** Keep delivery closed if Runtime cannot prove the state of a previous submission or match a checkpoint to its applied definition. Hold legacy work until its owner makes a disposition decision.
- **Next executor** The Jidoka maintainer or an implementation agent with local-write authority.

## Product Contract

### Summary

`Jidoka.Agents` owns Agent definitions, revisions, and capability selection. `Jidoka.Runtime` owns the instances that run those definitions and the durable data that callers use to send work and read its results. Phoenix and other product entry points call the transport-neutral `Jidoka` facade. [Boundary rules](../architecture/module-boundaries.md)

### Problem Frame

Jidoka can save Inbox Signals and read old Sessions. The current application does not start the Jido instance or the old delivery worker. Session creation and sending return `:agent_execution_unavailable`. The old execution path used separate Inbox, Agent Operation, and Session Request records, with recovery at each handoff. [Application](../../lib/jidoka/application.ex#L23) · [Ingress](../../lib/jidoka/ingress.ex#L19) · [Sessions](../../lib/jidoka/sessions.ex#L13) · [Earlier Inbox claim recovery](../solutions/architecture-patterns/settle-inbox-claims-through-durable-agent-operations.md)

### Actors

- An Agent author saves and revises definitions.
- An application caller sends Signals, manages an instance, or continues a private AI Session.
- A caller or operator uses a durable receipt to read the result or see why work is waiting.

### Requirements

| ID | Requirement |
| --- | --- |
| R1 | Bind one stable instance to an exact saved definition revision. Save, revise, and restore definitions independently of runtime activation. Apply a new revision explicitly. |
| R2 | Accept a Signal or Session message into one durable per-Agent Inbox. Return an idempotent receipt before execution. Expose progress and the final reply or error. |
| R3 | Use Jido for native Turn execution and result retention. Recover an interrupted delivery without publishing the result twice or admitting a second Turn for work already committed. |
| R4 | Use caller-owned `Jido.Session` and Thread values. Continue a Session in order and save its entries with the Inbox outcome in one transaction. |
| R5 | Consolidate ownership under Runtime, preserve access to existing history and credentials, and verify the SQLite and PostgreSQL storage contracts. |

### Key Flows

1. An author saves revision 1. A caller activates it or submits the first work. Runtime pins the revision and uses it to create the Jido checkpoint. A later activation restores that checkpoint.
2. A caller enqueues a Signal or a Session message. Runtime returns its Inbox ID. A worker recovers or submits the corresponding Jido Turn and publishes its result.
3. A caller opens, reads, and continues a Session across instance hibernation. Runtime passes the latest saved Thread to Jido AI for each message.
4. An operator applies another saved revision to an idle instance. The Agent address stays stable. Earlier Sessions remain readable and further messages use a new Session on the applied revision.

### Acceptance Examples

- Revise an active Agent and observe its previous applied version. Apply the new revision and verify state preservation and stable address.
- Pause an Inbox, submit two Signals, and restart. Both receipts remain available. Resume and observe the original order.
- Interrupt delivery after Jido accepts a Turn. The next worker finds its result and the Agent shows one committed state change.
- Send two messages to one Session and one to a second Session. The first pair uses the transcript in order. The second Session has its own Thread.
- Repeat a request after settlement or a restart. The same input returns the same receipt. A different input with the same key returns a conflict.

### Success Criteria

One supported public API and one recovery path serve managed work. A caller can retrieve a durable outcome using only the Inbox item ID. Storage tests prove that a crash cannot leave a published Session transcript without the matching Inbox result.

### Scope Boundaries

The refactor covers managed Agent instances, Inbox acceptance and delivery, and private AI Sessions. It keeps the selected database and the pinned Jido dependency. Shared Chat room execution, schedules, Jidoka Ops, new HTTP route exposure, and UI work are outside this plan. Remove the former background Runs API and tables. The Inbox receipt tracks each submission to a managed Agent. The current Chat storage relationship to Sessions stays valid. [Chat binding](../../lib/jidoka/chat/agent_binding.ex#L146) · [Router](../../lib/jidoka_web/router.ex)

### Key Decisions

- Use one Inbox item ID as the Jido Turn ID. Use the same receipt for both kinds of input.
- Save the participant-facing result and Session changes before acknowledging the Jido result.
- Use explicit revision application and preserve Agent state when the new definition accepts it.

### Rejected Alternatives

An additional Agent Operation or Session Request ledger would require another recovery handoff and another idempotency key. The Inbox already owns acceptance, identity, and order. A Jido durable Signal subscription can deliver log records by cursor, but the product Inbox still needs item lookup, conflict checks, pause, and Session settlement. [Former result handoff](../solutions/architecture-patterns/bridge-durable-product-operations-to-retained-jido-results.md) · [Jido durable subscriptions](../../deps/jido/guides/signals/durable-subscriptions.md)

### Dependencies

Use `Jidoka.Agents`, the pinned Jido v3 stable Address and Turn APIs, and `AshJido.Persistence.Adapter` over the compile-selected database. The application supplies inference through its existing Jido client. [Dependency pin](../../mix.exs#L65) · [Checkpoint adapter](../../lib/jidoka/storage/checkpoints.ex#L6) · [Inference configuration](../../config/config.exs#L115)

### Outstanding Questions

The local implementation and fixture cutover can proceed. The maintainer must approve any replay, checkpoint adoption, or data deletion for a specific installation. The default cutover preserves old data and holds uncertain work.

### Sources

- The current request and its Runtime public API proposal.
- [Agent definition hard cut](2026-11-23-1845-agent-definition-hard-cut-plan.md) · [Storage targets](../operations/storage.md) · [Earlier Inbox claim recovery](../solutions/architecture-patterns/settle-inbox-claims-through-durable-agent-operations.md)

## Planning Contract

### Product Contract Preservation

Product Contract unchanged. The plan gives the agreed API a durable recovery sequence and a conservative cutover. It defines the safeguards for the existing Inbox controls and Session close operation.

### Current System

| Surface | Evidence |
| --- | --- |
| Definitions | `Agents.get/1` returns the head revision. `Definition` uses the trusted catalog and Jido codec. `Store` can already select an exact revision for restore. [Agents](../../lib/jidoka/agents.ex#L90) · [Decoder](../../lib/jidoka/agents/definition.ex#L247) · [Store](../../lib/jidoka/agents/store.ex#L66) |
| Instances and Turns | The old Runtime wraps Jido behind `AgentInput`. It submits retained results and reads them by Turn ID. `Jidoka.Jido` uses the AshJido adapter and configures the `jidoka/primary` namespace. [Runtime](../../lib/jidoka/runtime.ex#L208) · [Jido instance](../../lib/jidoka/jido.ex) |
| Inbox | Ash stores the Signal envelope, unique Signal identity, current leased item, credentials, and lifecycle history. Current lease recovery can dead-letter an expired item after an attempt limit. [Item identity](../../lib/jidoka/ingress/item.ex#L162) · [Claim recovery](../../lib/jidoka/ingress/store/queue.ex#L551) |
| Sessions | Session reads and close still work. Current storage reconstructs Jido history from Message rows. The old publication transaction writes the messages and updates its Session Request. [Thread codec](../../lib/jidoka/sessions/thread_codec.ex#L19) · [Publication](../../lib/jidoka/sessions/store.ex#L375) |
| Callers and tests | The facade delegates to Ingress and Sessions. The disconnected HTTP controller calls Ingress directly. Chat holds an Ash Session relationship. One active persistence test still uses `Runtime.AgentInput`. [Facade](../../lib/jidoka.ex#L172) · [Ingress controller](../../lib/jidoka_web/controllers/ingress_controller.ex) · [Persistence test](../../test/jidoka/ai_persistence_compatibility_test.exs#L144) |

### Target System

`Jidoka` exposes the calls below. `Jidoka.Runtime` implements them. Claims, native Turn handles, acknowledgements, and Ash records stay inside Runtime.

```elixir
# Instance lifecycle
activate_agent(agent_id, definition_version: version)
get_agent_instance(agent_id)
hibernate_agent(agent_id)
apply_agent_revision(agent_id, version, expected_definition_version: previous)

# Inbox acceptance and reads
put_inbox_signal(agent_id, signal)
get_inbox_item(item_id)
list_inbox_items(agent_id, limit: 20)
pause_inbox(agent_id)
resume_inbox(agent_id)

# Private Sessions
create_session(agent_id, %{title: "Ticket 42"})
send_message(session_id, text, idempotency_key: request_id)
get_session(session_id)
list_sessions(agent_id, limit: 20)
close_session(session_id)
```

| Contract | Result and behavior |
| --- | --- |
| Instance | A plain view with `agent_id`, `definition_version`, and `residency`. A read has no activation side effect. A first activation can select an exact revision or use the current head. A later activation with a different revision returns `:instance_revision_conflict`. Hibernate returns `:ok` after Jido confirms passivation, or a retryable busy or unavailable error. New delivery can wake the instance. |
| Receipt | Both acceptance calls return `{:ok, receipt}` with `id`, `agent_id`, `definition_version`, `kind`, `state`, and `duplicate?`. A message receipt also has `session_id`. Success means the database accepted the work. `get_inbox_item/1` includes the terminal reply or error when available. Public states are `:queued`, `:running`, `:waiting`, `:completed`, `:failed`, `:discarded`, and `:held`. |
| Idempotency | Signals use `{agent_id, source, signal_id}`. Messages use `{session_id, idempotency_key}` and require a nonempty key. Compare canonical input under a unique database identity. The same input returns the original ID and current state. A changed input returns `:idempotency_conflict`. Check duplicates before rejecting a new send to a closed Session or an Agent undergoing revision application. |
| Session | Views have a string ID, Agent identity, applied definition version, revision, status, and metadata. Details include ordered visible messages. Keep summary reads bounded. Create only for an instance definition that supports the AI request route. A new send returns `:session_closed` or `:session_definition_changed` when applicable. Close is idempotent and returns `:session_busy` while accepted work can still append. Keep legacy Sessions readable. Reject new sends to a legacy Session until its binding has been adopted explicitly. |
| Existing controls | Keep `get_inbox/1`, `retry_inbox_item/1`, `discard_inbox_item/1`, `rotate_inbox_token/1`, and `list_session_summaries/2` in the facade. Retry and discard can change an item only after Runtime proves that no Turn was admitted for it. A terminal executed item keeps its receipt. A caller can submit new work with a new identity. Keep the current token checks, redaction, and rotation rules. |

First accepted work or Session creation can establish the instance binding at the current head without activating a process. Persist that pin before dispatch. A saved definition and an empty Inbox alone require no Jido activation. Use bounded list arguments and stable ordering. Return public error codes and portable views without Ash errors, PIDs, pending handles, or credentials.

### Key Technical Decisions

#### KTD1. Bind and apply an exact revision

Add `Jidoka.Agents.load_definition(id, version)`. It loads only a saved revision and returns a trusted `Jido.Agent.definition()` through the existing catalog. Start one Runtime-owned, named Jido instance with the existing database adapter. Use `Jido.agent_address/3`, `Jido.create_agent/4`, `Jido.activate_agent/3`, and Jido stop and status APIs. Use a new `jidoka/runtime/v1` namespace for managed instances so startup cannot recover work from `jidoka/primary`. [Jido stable Addresses](../../deps/jido/lib/jido.ex#L442) · [Creation and activation](../../deps/jido/lib/jido.ex#L528)

Keep the applied revision and a pending transition on the per-Agent Inbox record. Under its write lock, reserve the first revision or journal an apply operation with the expected revision, target revision, and preserve policy. Apply can begin when no accepted work or acknowledgement is pending and Jido confirms it is idle. Block new work while the change is in progress. Stamp the Agent definition passed to Jido with reserved Runtime provenance for the binding and revision. On recovery, compare the checkpoint provenance before finishing a transition. Use the public `Jido.Persistence.load_agent_with_revision/4` with the trusted source module and address partition to inspect a checkpoint without activation. During replacement, the expected and target revisions supply the only modules to check. Missing or unexpected provenance on an existing checkpoint holds the binding. [Persisted Agent snapshot](../../deps/jido/lib/jido/persistence/snapshot.ex#L12) · [Checkpoint read](../../deps/jido/lib/jido/persistence.ex#L322)

For apply, pass the trusted, stamped old definition as `expected:` to `Jido.replace_agent/4` and use `state_policy: :preserve`. Promote the binding only after the checkpoint holds the target. Recover after a restart by retrying the same transition or recognizing the applied target. Return a conflict for an unexpected current version. A confirmed incompatible state leaves the prior revision available. An uncertain write leaves the transition pending. Applies to R1 and R5 in U1, U4, and U5. [Replace contract](../../deps/jido/lib/jido.ex#L622) · [Replace comparison](../../deps/jido/lib/jido.ex#L1389)

#### KTD2. Serialize acceptance and fence submission

Keep the Inbox as the durable queue. Assign a per-Agent acceptance sequence under the Inbox transaction. An item pins the applied revision and holds its canonical input, optional Session ID, attempt information, and result. Only the head may execute. A waiting Turn holds that position. Service restarts scan due heads and pending acknowledgements in bounded batches. A committed enqueue can also wake delivery. Pause blocks new submissions while allowing in-flight result settlement. [Current Inbox lock and claim](../../lib/jidoka/ingress/store/queue.ex#L250)

Use one supervised delivery owner per Agent on the single configured Runtime home. One owner controls submission, settlement, acknowledgement, and lifecycle changes that affect admission. A coordinator restart stops its delivery tasks before admitting replacements. A database claim token guards settlement. Lease expiry provides a recovery signal. It provides no permission for a second worker to submit. Enable the dispatcher on one designated home per database. Other nodes leave delivery disabled. A deployment that needs automatic failover between homes requires a separate ownership design.

Before dispatch, record the submission intent on the item. Resolve the resident Jido worker and use `Jido.AgentServer.submit/3` on that exact PID, with `turn_id: item.id`, `result_handoff: true`, and a finite admission budget. Keep and await the `Pending` handle in its owner process when available. A `Pending` handle confirms a send. A timeout or lost handle leaves admission uncertain. An old request sent to a specific worker cannot reach a replacement activation. Applies to R2 and R3 in U2 and U5. [Address resolution](../../deps/jido/lib/jido.ex#L451) · [Jido submit and await](../../deps/jido/lib/jido/agent_server.ex#L62) · [Admission slots](../../deps/jido/lib/jido/agent_server/worker.ex#L503)

#### KTD3. Settle first and acknowledge second

Jido retains one result at a time and blocks later mutable Turns until it clears that result. After reading the exact result, use one database transaction to verify the claim, publish the Inbox outcome, and append any validated Session entries. Persist an internal `ack_pending` marker. After commit, call `Jido.acknowledge_turn_result/3` and clear the marker. The worker keeps the next item blocked until it can confirm acknowledgement. New deliveries use only the Inbox row. Applies to R3 and R4 in U2 and U3. [Jido result lookup and acknowledgement](../../deps/jido/lib/jido.ex#L790)

| Recovery evidence | Action |
| --- | --- |
| Exact retained result exists | Settle it once. If the database already published the result, continue acknowledgement. |
| Jido shows the exact active or waiting Turn | Observe or let Jido restore it. Keep its Inbox position. |
| Submission is uncertain and no Turn or result is visible | Confirm the previous delivery owner has exited. Close admission and stop the prior Jido activation using the public control API. Confirm exit or passivation before reopening admission. Recheck the exact result and restored Turn state. Submit again only when this check proves the old attempt cannot still admit or resume. |
| Stop or checkpoint inspection is uncertain | Keep the head held for reconciliation. A recovering registration, an expired lease, a timeout, or a `:not_found` result by itself gives insufficient evidence to retry, discard, or dead-letter. |
| Product commit exists and acknowledgement is pending | Retry the exact acknowledgement. Leave the saved outcome and transcript intact. |

Automatic retries use bounded backoff for evidenced pre-admission errors. The attempt limit applies to those retries. Jido owns execution and waits after admission. The contract protects committed state and publication. External Actions that can repeat across an interrupted step still need their own idempotency. [Jido stop](../../deps/jido/lib/jido/agent_server.ex#L153) · [Recovery limits](../../deps/jido/guides/durability/recovery-and-effect-limits.md)

#### KTD4. Store native Session documents and publish atomically

Store one versioned `Jido.Session.encode/1` document on the existing Session row. Keep identity, Agent ownership, status, revision, and update time available for indexed reads. Keep the existing Session ID and Chat foreign key. For a Session item, read the latest Session when it reaches the head and record the base Session and Thread revisions before submit. Send `jido.ai.request` with the encoded Session in trusted context as `:jido_ai_session`. Use the item ID as the request Signal ID. Check the reply request ID, Session ID, Thread ID, positions, and expected base revision. Decode entries with `Jido.Thread.Entry.decode/1`, append through Jido, and publish through KTD3. Use a row lock or revision comparison to reject stale writes. [Caller-owned Sessions](../../deps/jido/guides/ai/requests-responses-and-sessions.livemd#L144) · [AI response entries](../../deps/jido/lib/jido/ai/reasoning/actions/finalize_turn.ex#L45)

Keep Jido Turn failures distinct from AI response failures with a valid Thread delta. A valid delta can record an AI failure in the transcript. An invalid or incomplete result leaves the transcript intact and holds the item with a diagnostic before Runtime acknowledges anything. Project visible messages from the saved Thread. Preserve the current visibility rules for legacy messages and internal content. Current Message and Request rows are migration sources. New work uses one canonical transcript and no separate Session Request. Applies to R2, R4, and R5 in U3 and U5. [Session codec and close rules](../../deps/jido/guides/data/sessions-and-threads.md#L96) · [Current message projection](../../lib/jidoka/sessions/thread_codec.ex)

#### KTD5. Move ownership with an additive database cutover

Consolidate runtime stores and one delivery worker under `Jidoka.Runtime`. Existing Inbox, Session, Message, and credential tables keep their identities during migration. Extend the selected Ash resources and migrations on both targets. Keep legacy rows available for assessment and history reads. Use a public facade delegate for product callers and the existing declared Ash relationship for Chat. Leave application startup ordered after the Repo and Jido instance readiness. Applies to R2 and R5 in U3, U5, and U6. [Current Ash domains](../../config/config.exs#L64) · [Storage schema tests](../../test/jidoka/storage/schema_contract_test.exs)

### System Boundaries and Change Surface

| Surface | Planned change and compatibility |
| --- | --- |
| `Jidoka.Agents` and revision store | Add exact-revision loading through the trusted codec. The existing definition facade, tables, version policy, and capability authoring remain in Agents. |
| `Jidoka.Runtime`, `Jidoka.Jido`, and Application | Start the Runtime-owned instance and delivery after Repo readiness. Replace legacy lifecycle wrappers with the proposed stable-ID API. Use the existing checkpoint store and Jido process registration. |
| Ingress stores and facade | Reuse queue, credentials, and read behavior under Runtime. Change the facade's old `{:ok, {disposition, item}}` result to `{:ok, receipt}` in the same integration unit. Update the compiled controller to use the facade and map new or duplicate receipts to its existing response behavior. Keep its route disconnected. |
| Sessions store and Chat relationship | Add native Session documents and receipt settlement. Preserve Session reads, close semantics, and the physical Session primary key. Move the relationship target and explicit Boundary export together if the Session resource moves. |
| Configuration and payloads | Keep the selected database and current auth policy. Derive Agent and Session scope on the server. Use portable values in signals, context, and result views. Keep credentials, transcripts, and raw payloads out of delivery telemetry. |

### Implementation Units

U1 through U4 prove the public Runtime context with isolated supervision. U5 makes the product facade and application supervision use that context and repeats the critical checks through `Jidoka`.

#### U1. Restore an instance from a saved revision

- **Requirements and dependencies** R1, R5. No dependency.
- **Direction and surfaces** Add exact loading to `Agents` and the first native checkpoint path to Runtime. Add the Inbox binding fields and storage migrations. Use isolated supervision and an explicit test namespace. Cover KTD1 and the instance result types.
- **Proof** Pin a trusted multi-Plugin definition. Restart the instance and verify the original applied version and state after revising the saved definition. Race first activations. Stop after checkpoint creation and before the binding update, then verify recovery. An unknown revision, mismatched checkpoint, or catalog failure returns a public error and starts no managed work.
- **Completion** Public activation, status, and hibernation work on the exact pin. Dependent units can use the stable Address.

#### U2. Deliver one Signal and recover its receipt

- **Requirements and dependencies** R2, R3. Requires U1 for the binding and Address.
- **Direction and surfaces** Extend the Inbox item and ordering rules. Replace old claim recovery for managed work with KTD2 and KTD3. Submit to real Jido with an Action that changes a durable counter. Wake delivery after commit and run the same path on restart.
- **Proof** Test duplicate and conflicting requests, concurrent enqueue, pause and resume, and terminal errors. Stop workers at the submission and acknowledgement boundaries. Block an old submitter, expire its lease, and prove it cannot submit after recovery starts. Hold an unresolvable attempt. Verify the next head waits for acknowledgement.
- **Completion** The public Runtime context can return and recover one durable Signal receipt with one committed Agent state change. Sessions can use the same settlement transaction.

#### U3. Send and persist a private Session message

- **Requirements and dependencies** R2, R4, R5. Requires U2 for common acceptance and settlement.
- **Direction and surfaces** Add the native document and Session receipt type. Use the existing Session and Message reads as migration inputs. Use a controlled inference fixture through the existing Jido AI client. Follow KTD3, KTD4, and KTD5.
- **Proof** Test two queued messages on one Session, two isolated Sessions, restart with the transcript intact, close versus concurrent send, duplicate send after close, and a tool-call transcript round trip. Interrupt the transaction before publication and after commit. Test invalid response identity or positions and AI failure with a valid delta.
- **Completion** Public Sessions can continue across restart. One committed message receipt corresponds to one saved Thread append. New work creates no Session Request row.

#### U4. Apply a saved revision to an existing instance

- **Requirements and dependencies** R1, R3. Requires U2 for the admission and acknowledgement gate.
- **Direction and surfaces** Complete the revision transition under KTD1 and use the instance operations in Runtime. Share the per-Agent execution owner with delivery. Use preserve policy and require an exact expected version.
- **Proof** Verify state preservation, stale expected version, concurrent Signal acceptance and apply, waiting Turn, retained unacknowledged result, incompatible state, and a restart after Jido replaces the checkpoint but before the binding promotion.
- **Completion** A completed apply changes the revision and retains the same Address. A partial apply resolves to one valid binding with no mixed-version Turn.

#### U5. Integrate the facade, supervision, and data cutover

- **Requirements and dependencies** R1–R5. Requires U3 and U4 for the complete product contract.
- **Direction and surfaces** Switch public delegates, migrate the compiled Ingress adapter, start supervised delivery after storage readiness, and update affected docs and schema contracts. Run the rollout procedure against seeded prior data. Validate current Chat reads and onboarding.
- **Proof** Test a fresh database and an upgrade fixture. Compare counts, Session IDs, message order and outcomes, credential validity, and disposition of old Inbox work. Verify the new namespace cannot run old work and that only one delivery owner starts. After applying a revision, read the earlier Session and verify that a new send returns `:session_definition_changed`.
- **Completion** The app starts with the new path on a fresh or migrated store. Only eligible managed work can dispatch.

#### U6. Remove superseded runtime paths

- **Requirements and dependencies** R3, R5. Requires U5 for caller migration and storage compatibility.
- **Direction and surfaces** Remove unused runtime paths and `AgentInput` after migrating its active persistence test to the stable-ID contract or native Jido boundary that the test exercises. Keep legacy tables and source backups according to the rollout rule. Remove compatibility code only after its retained-data reader has a supported replacement.
- **Proof** Search active production and test callers, check Boundary compilation, and run the final verification gates. Verify that no supported entry point writes the former Operation or Session Request records.
- **Completion** One Runtime API and one delivery and settlement path serve managed work.

### Work Graph

`U1 → U2 → {U3, U4} → U5 → U6`. Start with U1. U3 and U4 can proceed after U2. U5 joins the Session and revision paths before caller and supervision cutover. U6 is the final cleanup gate.

### Verification Contract

Add public API tests with real Jido and the selected database. Start test processes with `start_supervised!/1`. Use monitors and explicit storage barriers to force each crash window. Return receipt and transcript evidence through the public API. Use lower-level test fixtures only to stop a process at a specific boundary or seed legacy data. [Storage case](../../test/support/storage_case.ex) · [Jido retained-result contract](../../deps/jido/test/jido/agent_server/durable_activation_contract_test.exs#L312)

| Gate | Requirement and units | Evidence |
| --- | --- | --- |
| Exact definition and activation | R1, U1 and U4 | Applied-version tests, cold restart, first create and apply recovery, rejection of incompatible state and wrong provenance. |
| Inbox ownership and recovery | R2, R3, U2 and U5 | Force crashes before submit, after send before admission, after admission, after Jido saves the result, after product commit before acknowledgement, and after acknowledgement before the marker clears. Check the stale-worker race and assert one receipt, one committed change, and no new admission of an already committed Turn. |
| Session publication | R4, U3 and U5 | Concurrent sends and close, repeated key, exact entry positions, JSON round trip with tool-call entries, storage error and rollback, and process restart. Check one append and one matching terminal receipt. |
| Storage and integration | R5, U1 and U3–U6 | Fresh and upgraded SQLite and PostgreSQL fixtures, namespace isolation, prior Session readback and credential check, authoring and onboarding regression, and boundary compilation. |

Run these from the repository root during implementation. Use `mix test` with the new focused test paths as each unit lands. Use the normal local PostgreSQL test database and SQL sandbox for the Server gate. The plan defines that gate for later implementation with the repository's required target authorization. [Mix aliases](../../mix.exs#L181) · [Test database configuration](../../config/runtime.exs#L131) · [Repository instructions](../../AGENTS.md)

```sh
mix compile --force --warnings-as-errors
mix precommit
MIX_TARGET=server mix test
```

### Rollout and Recovery

1. Before enabling delivery in an installation, take the existing backup and inspect a stopped copy. Inventory old checkpoints, open and terminal Inbox items, Session Requests, and Session linkage. Record IDs, counts, and digests without payloads or tokens.
2. Apply additive migrations on both targets. Preserve old namespace records. Mark Inbox items from before the cutover as legacy. Preserve terminal rows and hold unproven deliveries. Keep legacy Sessions readable. Backfill a native Session document only where the old reader can reconstruct an equivalent transcript. A failed conversion leaves the original readable and held. Treat an old definition version as historical provenance. A matching string ID and version in the new definition table is insufficient to bind an old Session or checkpoint.
3. Compare record counts, stable IDs, transcript order, and credential behavior on a copy. Enable the new Runtime for new managed bindings after these checks pass. Require explicit disposition before replaying legacy work or adopting old state. Keep the prior HTTP ingress route disconnected.
4. On duplicate admission, stale-owner mutation, mismatched binding, unaccounted legacy work, or a growing queue of unresolvable acknowledgements, close delivery for the affected scope and retain receipts for inspection. Track head age, held items, claim conflicts, acknowledgement age, and reconciliation outcomes. Test that a disabled dispatcher leaves accepted work readable.
5. Before the first new Turn commits, the previous binary can run with additive storage after a verified backup and compatibility check. After a new Turn or external effect commits, disable delivery and use forward recovery with the new state. Restoring an older backup can lose receipts or cause external effects to repeat. Leave legacy tables and checkpoint bytes in place through this refactor. [Backup and restore notes](../operations/storage.md#L116)

### Risks and Assumptions

- The first release uses one Runtime home per database. Separate hosts cannot safely take over a lease and submit to Jido without a tested ownership and admission protocol.
- The pin retains results one at a time. An unavailable database or acknowledgement can block one Agent's Inbox. Keep reconciliation bounded and allow other Agent addresses to progress.
- A saved Session document grows with its Thread. Summary reads fetch only the requested metadata page and omit transcript bodies. Check query shape with short and long Sessions. Record append cost and stored bytes on representative Session fixtures before rollout. The existing inference and payload limits govern accepted work.
- Plugin definitions that pass authoring can still fail activation if a dependency or durable checkpoint is unavailable. Surface a public error and keep the saved revision. Test a real configured AI Plugin plus representative non-AI definitions through the native instance path.

### Open Planning Decisions

- **Installation release gate** The maintainer decides which held legacy items, Sessions, or checkpoints to resume or adopt. U5 can prove the safe default on fixtures. An installation can enable new work while it preserves held legacy records. Any legacy replay, adoption, or deletion requires a separate decision with its inventory.

### Definition of Done

- The facade supports instance lifecycle, exact revision apply, Inbox receipt lookup, and Session creation, send, read, and close under the stated contracts.
- Real Jido executes a Signal and Session message and supplies restart-safe results. The tests prove that uncertain admission cannot trigger a second committed Turn and that publication and acknowledgement recover in order.
- The Session Thread and receipt settle atomically. Prior data and credential behavior pass the cutover fixture checks on both storage targets.
- Definition authoring remains independent of Runtime. No managed product caller uses the old operation or request path. Shared Chat relations and onboarding still pass their existing contracts.
- All six units, repository verification gates, and documentation updates are complete. Any deployment or disposal of retained data is a separate action.

### Planning Sources

- [Jido persistence model](../../deps/jido/lib/jido/persistence.ex#L42) · [Jido Terminal result restart test](../../deps/jido/test/jido/agent_server/durable_activation_contract_test.exs#L312) · [Jido Sessions and Threads](../../deps/jido/guides/data/sessions-and-threads.md)
- [Module boundary rules](../architecture/module-boundaries.md) · [Current Agent revision store](../../lib/jidoka/agents/store.ex) · [Existing Inbox coverage](../../test/jidoka/ingress_test.exs) · [Existing Session storage coverage](../../test/jidoka/sessions/store_test.exs)

## Adapter Results

- Markdown is canonical in this file.
- HTML and Beadwork were outside the request.
