---
title: Cut Over the Agent Inbox and Extend the Runtime
type: implementation-plan
date: 2026-11-23
last_reviewed: 2026-11-23
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Cut Over the Agent Inbox and Extend the Runtime

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective** An Agent has one Runtime instance and one durable Inbox. Webhook senders can submit Signals to the correct Inbox and recover their receipts. The same Runtime can host schedules, waits, and Agent topologies.
- **Means** Replace the active Ingress schema with Runtime-owned tables and one Ash domain. Use the existing Jido Turn handoff. Add host support where required by the exact saved definition and the product delivery contract.
- **Authority** This request covers the plan. Implementation and installation cutover need separate authority.
- **Stop conditions** Stop cutover if a receipt, Session link, credential, revision pin, or pending acknowledgement fails its migration check.
- **Next executor** A Jidoka maintainer or an implementation agent with local-write authority.

## Product Contract

### Summary

`Jidoka.Runtime` owns Agent instances, durable Inbox items, Inbox credentials, and private Sessions. An HTTP adapter selects an Agent from its endpoint and submits a Signal through the `Jidoka` facade. `Jidoka.Agents` owns saved definitions and capabilities. Jido owns Agent execution and its checkpoints. [Module boundaries](../architecture/module-boundaries.md)

### Problem Frame

The previous refactor moved code under `Jidoka.Runtime`. Ash still registers separate Ingress and Sessions domains. The Runtime uses `jidoka_ingress_inboxes` for Agent revision binding and queue control. The Ingress controller expects an Agent ID and bearer token, but the router has no entry for it. [Domain registration](../../config/config.exs#L64) · [Instance binding](../../lib/jidoka/runtime/store.ex#L48) · [Existing controller](../../lib/jidoka_web/controllers/ingress_controller.ex#L7) · [Router](../../lib/jidoka_web/router.ex#L31)

### Actors

- An Agent caller manages an instance, submits a Signal, or continues a private Session.
- A webhook sender submits an event to a configured Agent endpoint and can safely repeat the delivery.
- A maintainer verifies the database transition and starts the designated Runtime node.

### Requirements

| ID | Requirement |
| --- | --- |
| R1 | Use one Runtime context and storage domain for instance binding, Inbox delivery, credentials, and Sessions. |
| R2 | Keep the Inbox in durable database rows. Use one ordered queue and receipt contract for Signals and Session messages. |
| R3 | Give the webhook a deterministic Agent target and authorize the sender for that target before acceptance. Return the Inbox receipt after the database commits. |
| R4 | Preserve stored identities, pending managed work, credentials, Session history, and Chat Session links on SQLite and PostgreSQL. Hold unresolved work from the original Ingress feature. |
| R5 | Use Jido v3 for activation, durable Turns, and retained results. Save the Inbox outcome and Session update atomically before acknowledgement. |
| R6 | Keep definition authoring independent of activation. Keep an exact applied revision at a stable Address. Apply revisions explicitly and recover interrupted changes. |
| R7 | Check host requirements for the exact definition on activation and restore. Verify each package against the behavior Jidoka offers. |
| R8 | Prove recovery for a declared Agent topology. Define the recovery contract for children started at runtime. |
| R9 | Resume an open durable Flow wait with authorized input after a restart and settle the original receipt. |
| R10 | Deliver due cron occurrences and delayed Signals to a managed root through the durable Inbox. Preserve occurrence identity across retries. |

### Key Flows

1. A caller activates an Agent or submits its first work. Runtime records the applied definition revision on the instance row. The Inbox belongs to that instance.
2. A webhook sender posts a Signal to the Agent URL. Phoenix reads the Agent ID from the path and passes it with the token and payload to the Runtime facade. Runtime validates the request and returns the committed Inbox receipt.
3. Delivery selects the oldest unresolved item and checks whether it is due. For an eligible item, delivery uses the instance revision and stable Jido Address to submit or recover the Turn. For a Session message, Runtime loads the current Session and saves the resulting transcript update with the receipt.
4. An operator applies a saved revision to an idle instance. Runtime keeps the stable Address and checks the new definition against the saved state. Earlier Sessions remain readable.
5. A schedule occurrence enters the root Inbox as new work. An authorized wait response goes to the open wait on the existing Turn. A declared child starts and restores under its root.

### Acceptance Examples

- A request for `billing-triage` with its Inbox token accepts `invoice.payment_failed`. Repeating the same event returns the original item ID. A token for a second Agent cannot write to that Inbox.
- A webhook can accept work while its Agent is passivated or its Inbox is paused. Its receipt is visible before execution. After restart and resume, the Agent receives the queued items in order.
- An installed database keeps the same item and Session IDs after migration. A managed item with a pending acknowledgement resumes settlement. An unresolved original Ingress item remains held.
- A waiting Session Turn resumes from an authorized response after restart. The original receipt settles and the Session receives one append.
- A team root and its worker recover with the same member ID and last committed member state. A due job survives downtime and produces one receipt when delivery resumes.

### Success Criteria

One Runtime owns the path from instance and Inbox records to the Jido Turn result. HTTP and Elixir callers can observe the same receipt. Both database targets pass fresh-install and upgrade checks.

### Scope Boundaries

U1–U4 cover the Inbox cutover, Agent webhook, existing lifecycle, and private Sessions. Shared Chat is in scope for its Session relationship. U5–U8 cover host bindings, Flow waits, declared topology, and schedules for managed roots. The plan records the dependency for dynamic child recovery. Provider-specific webhook conversion, a new wait webhook, direct member Inbox addressing, Jidoka Ops, UI changes, and multi-node failover are outside this plan.

### Key Decisions

- Use one instance row per Agent ID and one shared table for Inbox items ordered within that instance.
- Use the Agent ID in the webhook path and the existing per-Agent bearer authority for the first HTTP adapter.
- Use a stopped database migration and preserve the stored records and IDs during the cutover.

### Rejected Alternatives

A second webhook queue would require its own receipt and recovery step. The Agent target is already known when this endpoint accepts the work. A Jido Signal Bus cursor would still require an application receipt and the transaction for Session updates. [Prior Runtime design](2026-11-23-2009-agent-runtime-refactor-plan.md) · [Durable subscription contract](../../deps/jido/guides/signals/durable-subscriptions.md)

### Dependencies

Use the current `Jidoka.Agents` exact-revision API, Jido `3.0.0-beta.3` at `61b8836`, the selected Repo, and the existing Phoenix parsers. [Exact revision load](../../lib/jidoka/agents.ex#L107) · [Jido pin](../../mix.exs#L65) · [Endpoint parsers](../../lib/jidoka_web/endpoint.ex#L46)

### Outstanding Questions

The proposed endpoint accepts a complete Jido Signal. A future provider-specific webhook needs a selected provider and a mapping from the provider endpoint or connection to the Agent and Signal type. The installation owner retains the decision on replay, checkpoint adoption, and disposal of held records. See Open Planning Decisions for schedule policies and the topology enablement gate.

### Sources

- The user's request to fold the old Ingress feature into Runtime and the preceding webhook routing discussion.
- [Prior Runtime plan](2026-11-23-2009-agent-runtime-refactor-plan.md) · [Runtime concepts](../inbox/CONCEPTS.md#agent-runtime) · [Storage cutover](../operations/storage.md#agent-runtime-cutover)

## Planning Contract

### Product Contract Preservation

This plan combines the original Runtime refactor with the Inbox cutover. The refactor supplies exact revision pins, ordered receipts, native Jido Turns, and atomic Session publication. The later plan supplies the physical table rename and webhook exposure. The namespace change from `jidoka/primary` to `jidoka/runtime/v1` already exists in the current tree. This cutover preserves both namespaces and keeps current managed work eligible. The new units add advanced runtime contracts on that base.

The cutover IDs R1–R5, KTD1–KTD4, and U1–U4 keep their meanings. The original refactor IDs map as follows. [Original Runtime refactor](2026-11-23-2009-agent-runtime-refactor-plan.md)

| Original IDs | Location in this plan |
| --- | --- |
| R1, KTD1, U1, U4 | R6, KTD5, U2 and U4 |
| R2, R3, KTD2, KTD3, U2 | R2 and R5, KTD4 and KTD6, U2 and U4 |
| R4, KTD4, U3 | R2 and R5, KTD6, U2 and U4 |
| R5, KTD5, U5, U6 | R1 and R4, KTD1 and KTD2, U1 and U4 |

### Current System

| Surface | Evidence |
| --- | --- |
| Definitions and activation | The facade already pins and applies exact revisions. Jido uses the selected checkpoint adapter. The catalog can save Timer, Realm, and other Plugin declarations before host resources are available. [Instance](../../lib/jidoka/runtime/instance.ex) · [Catalog](../../lib/jidoka/agents/catalog.ex) |
| Instance and Inbox | The `Ingress.Inbox` row holds the revision pin, pause state, sequence counter, and old lease fields. Runtime takes the lock on that row for acceptance, revision application, and settlement. [Resource](../../lib/jidoka/runtime/ingress/inbox.ex#L65) · [Lock and claim check](../../lib/jidoka/runtime/store.ex#L511) |
| Queue and Jido | Runtime uses item ID as Turn ID, a stored submission claim, and `ack_pending`. It reads Jido's retained result before it decides whether to retry. [Delivery](../../lib/jidoka/runtime/delivery.ex#L152) · [Settlement](../../lib/jidoka/runtime/store.ex#L230) |
| Sessions | New Sessions store an encoded `Jido.Session`. Earlier Sessions use ordered Message rows. Chat refers to Session by its primary key. [Session reader](../../lib/jidoka/runtime/sessions/store.ex#L110) · [Chat relationship](../../lib/jidoka/chat/agent_binding.ex#L146) |
| Credentials and HTTP | Runtime stores token hashes scoped by Agent ID. The controller checks the token and calls the facade. Phoenix does not expose the controller. [Credential check](../../lib/jidoka/runtime/ingress/credentials.ex#L28) · [Controller](../../lib/jidoka_web/controllers/ingress_controller.ex#L7) · [Router](../../lib/jidoka_web/router.ex#L31) |
| Release gates | Schema checks and release migration queries name the current tables. Changing Ash resource names alone would leave these checks on the old schema. [Schema contract](../../lib/jidoka/release/schema.ex#L9) · [Migrator queries](../../lib/jidoka/release/migrator.ex#L11) |

### Target System

| Runtime table | Record and purpose |
| --- | --- |
| `jidoka_runtime_instances` | One row keyed by Agent ID. Holds applied and target definition versions, checkpoint readiness, Inbox pause state, and the next queue sequence. |
| `jidoka_runtime_inbox_items` | One row per accepted Signal or Session message. Holds the stable receipt ID, Agent ID, optional Session ID, exact revision, input, identity, sequence, outcome, and acknowledgement state. |
| `jidoka_runtime_inbox_credentials` | Token hashes, revocation state, and usage metadata for the Agent endpoint. |
| `jidoka_runtime_sessions` | One row per private Session. Holds the encoded `Jido.Session`, revision, status, and indexed summary fields. |

The proposed route is `POST /webhooks/agents/:agent_id`. It takes a Jido Signal as JSON and the Agent's bearer token. The path selects the Agent. The Signal `type` selects behavior inside that Agent's applied definition. Use the Signal's `source` and `id` to identify repeat deliveries within that Agent's Inbox. The sender keeps those values and the canonical payload stable across retries.

```text
POST /webhooks/agents/billing-triage
  → authenticate the billing-triage Inbox token
  → persist an invoice.payment_failed Signal in the Agent's Inbox
  → return 202 and an item ID
  → let Runtime deliver the item to Jido
```

### Key Technical Decisions

#### KTD1. Use one Runtime domain and one instance lock

Register one `Jidoka.Runtime.Domain`. Use `Jidoka.Runtime.Store` for the instance lock and queue transitions. Keep Session encoding and projection in focused Runtime modules. Move Inbox resources and credentials out of the `Runtime.Ingress` namespace. Keep one database transaction for queue sequence allocation and one for receipt and Session publication. PostgreSQL uses the instance row lock. SQLite uses the selected write transaction. This governs R1, R2, and R5 in U1 and U2. [Current transaction](../../lib/jidoka/runtime/ingress/transaction.ex#L4) · [Claim checks](../../lib/jidoka/runtime/store.ex#L511)

#### KTD2. Rename tables in place and preserve history

Use new migrations on both targets to rename the current tables and their dependent indexes or constraints as needed. Update Ash resources, snapshots, inbound foreign keys, release schema checks, and migrator queries in the same integration unit. An in-place migration keeps one writable copy of each record and preserves receipt IDs across the cutover. Keep the Jido checkpoint namespace and stable Agent Address. Preserve managed sequences, claim IDs, result data, pins, and `ack_pending` markers. A row with no sequence stays outside managed delivery. Historical revision numbers never establish a new instance binding. This governs R1 and R4 in U1 and U4. [Current migrations](../../priv/repo/sqlite/migrations/20261124021933_unify_agent_runtime.exs) · [Jido namespace](../../lib/jidoka/jido.ex#L6) · [Legacy storage rules](../operations/storage.md#agent-runtime-cutover)

Compare IDs and definitions by their original provenance. Keep unsequenced legacy work held. Backfill a native Session only if the existing reader can prove equivalent transcript and identity. Keep the original reader if conversion fails. Require explicit adoption before a legacy Session accepts new work.

Keep original lease columns as historical data in this migration. They provide no admission authority. Preserve the current Inbox view fields during the schema transition. Rename the old lifecycle, Session Request, and Message tables to `jidoka_runtime_legacy_inbox_lifecycle_entries`, `jidoka_runtime_legacy_session_requests`, and `jidoka_runtime_legacy_session_messages`. Remove their unused Ash write resources after checking references. Keep the Message reader for the existing public Session API. Keep historical migration files so fresh databases and upgrades converge. Retention or deletion of the old records is a separate maintainer decision.

#### KTD3. Route the webhook by an explicit Agent ID

Mount an Inbox controller in a JSON pipeline and keep the protected setup check and per-Agent bearer policy. Read the Agent ID from `conn.path_params` and decode the Signal from `conn.body_params`. Reject a top-level `agent_id` in the body. Reuse `Jidoka.authenticate_inbox/2` and `Jidoka.put_inbox_signal/2`. Return `202` for a new receipt, `200` for an identical retry, `409` for a changed input with the same identity, `401` for failed authentication, `422` for an invalid Signal or a body target, and `503` for incomplete setup or an Inbox write failure. Preserve the controller mappings for protected access denial and an authenticated Agent lookup failure. Return a bounded receipt with identity and state. Keep the bearer token out of responses and logs. This governs R2 and R3 in U3 and U4. [Public facade](../../lib/jidoka.ex#L175) · [Receipt identity](../../lib/jidoka/runtime/store.ex#L371)

#### KTD4. Schedule only the eligible Inbox head

Select the first unresolved item for each Agent before checking if it is due. A later queued item cannot trigger a task while that head is waiting for its next check. Preserve polling for pending acknowledgements and interrupted revision changes. Keep one local execution owner per Agent. Use the same retained-result lookup, retry rules, and acknowledgement order. This governs R2 and R5 in U2 and U4. [Current scan](../../lib/jidoka/runtime/store.ex#L136) · [Retained result contract](../../deps/jido/lib/jido.ex#L790)

#### KTD5. Keep exact revision pins and recover interrupted apply

The first explicit activation pins the selected saved revision or the current head. If a Session or accepted work establishes the binding first, it pins the current head. A read or definition save does not start an Agent. Under the per-Agent owner and instance lock, journal an apply with expected and target revisions. Require no admitted or pending Inbox work, no retained acknowledgement, and an idle Agent. Preserve the stable Address. Verify the prior checkpoint provenance, use Jido's preserve policy, and promote the target only after checking the saved checkpoint. On restart, recognize a completed replacement or retry the same pending apply. Hold an uncertain or mismatched binding. A confirmed incompatible state leaves the previous revision available. Earlier Sessions remain readable and reject new work for a different applied revision. Governs R5 and R6 in U2 and U4. [Revision transition](../../lib/jidoka/runtime/instance.ex#L81)

#### KTD6. Recover the same Turn and publish the Session once

Persist submission intent and a claim before submitting on the exact Agent worker with the Inbox ID as Turn ID. A timeout or lost handle leaves admission uncertain. Read the exact retained result and active or waiting Turn status first. If neither proves admission, confirm the old submitter exited and fence its activation before retry. Recheck after passivation. An expired lease alone grants no right to submit. Hold uncertain work and keep the head blocked. Pause blocks new admission and permits settlement of admitted work.

Load the current native Session and Thread when the message reaches the head. Verify request and Session identity, Thread positions, and expected revision before publication. In one transaction, save the receipt, any valid Thread append, and the pending acknowledgement marker. A valid AI failure can carry a valid transcript delta. Hold an invalid result before acknowledgement. Retry acknowledgement after commit and clear the marker only after Jido confirms it. Preserve duplicate and conflict semantics, including repeat sends after close. Governs R2 and R5 in U2 and U4. [Delivery recovery](../../lib/jidoka/runtime/delivery.ex#L187) · [Settlement](../../lib/jidoka/runtime/store.ex#L230)

#### KTD7. Assess host support from the exact normalized definition

Use the Jido codec, routes, Plugin declarations, and nested topology to determine capability requirements. Keep saved catalog references portable. Runtime supplies trusted bindings for the selected host and checks them at activation and restore. Keep readiness errors available to the caller and leave the saved revision available for correction. Start with one instance-wide default and one per-Agent binding. Jido accepts instance defaults, but the pinned stable Address activation accepts identity options only. If the supported hook cannot restore a per-Agent binding on every path, keep that integration unavailable and record the required Jido change. Governs R7 in U5, and capability checks in U6–U8. [Extension contract](../../deps/jido/lib/jido/agent/extension.ex) · [Activation options](../../deps/jido/lib/jido.ex#L1331) · [Instance defaults](../../deps/jido/lib/jido.ex#L386)

#### KTD8. Manage the root and let Jido restore its members

Expose the root as the product Agent. Jido stores the root topology and each declared member checkpoint under stable Addresses in the current checkpoint store. Keep the root's product Inbox and revision binding. Give each member an independent commit boundary. Ordinary topology connections are best effort. Native durable handoff supports a declared slot or its parent in the same instance, with a durable Flow at the receiver. Its acknowledgement proves acceptance. A caller that needs a worker result must wait for a separate, correlated result.

Prove root and member recovery through the managed receipt path. At this pin, retained-result acknowledgement stops and restores a resident activation. A root acknowledgement can restart owned members. Include pending member Turns and handoffs in the test. Gate topology activation if the test loses accepted work or cannot recover safely. Gate topology-changing revision apply separately until member retirement, new slot identity, and pending sends have a verified disposition. Keep old member records under the existing retention policy.

The v3 guides describe dynamic child APIs, but the pinned public AgentServer does not export `spawn_child/4` or `Directive.agent_start/3`. Treat dynamic child creation and reattachment as a package or upstream dependency. If a future package needs a dynamic worker to return, require a stable child ID, definition reference, and desired lifecycle state. After restart, reconcile that saved intent with the child's checkpoint and prove that one worker attaches. Governs R8 in U7. [Durable topology](../../deps/jido/guides/durability/durable-topology.md) · [Pinned AgentServer API](../../deps/jido/lib/jido/agent_server.ex) · [Native member restore](../../deps/jido/lib/jido/agent_server/topology.ex#L447) · [Result acknowledgement](../../deps/jido/lib/jido.ex#L820)

#### KTD9. Continue the existing Turn through its wait

Use a trusted Runtime operation with root ID, Turn ID, wait ID, and stable reply identity. Check the caller's authority for that wait. An Inbox bearer token permits new Signal submission only. Use the same per-Agent owner as Inbox delivery and revision apply. The response needs a path outside normal Inbox ordering so that the waiting head can continue.

At this pin, a matching Signal sent through `AgentServer.call/3` resumes the waiting Turn. The worker selects the wait by Signal type and data. The guide's `deliver_wait/4` API is absent. Match the expected Turn and wait in Runtime and submit on the exact worker with a finite admission budget. Use a trusted continuation Signal that cannot start mutable work through a normal Agent route. Prove that a late response or retry cannot start a new Turn or match a later wait, including when the first wait closes between the status read and call. If the pin cannot enforce that boundary for a selected Flow, keep that continuation closed and require an upstream operation that targets the exact Turn and wait atomically. An accepted response continues the original receipt. A retry reconciles with that receipt and the current wait before sending again. Governs R9 in U6. [Pinned wait admission](../../deps/jido/lib/jido/agent_server/worker.ex#L1673) · [ReAct recovery test](../../deps/jido/test/jido/ai/reasoning/react/runtime_contract_test.exs#L1483)

#### KTD10. Enqueue schedule occurrences through the Inbox

Use the Timer Plugin delivery adapter for external cron and delayed one-shot Signals. Keep local fixed-delay intervals subject to Agent residency. For this unit, target managed roots. Store the intended schedule, generation, and due occurrence in the selected database. Use the instance lock for generation and applied revision checks and to serialize occurrence acceptance with revision apply. Use a trusted Signal source that public clients cannot claim. Use the same canonical Signal envelope and occurrence identity on retry. For cron, include the root, job, generation, and scheduled instant in the identity. For one-shot delivery, use the adapter's stable context and Signal identity. Prove same-input retries and distinct requests with the pinned adapter. Make occurrence acceptance and advancement atomic where both rows share a transaction. Otherwise retry the same Inbox identity until the durable receipt is confirmed. Keep occurrence identity available for reconciliation across restart.

An accepted item retains its revision and normal Inbox ordering. A stale occurrence that has yet to enter the Inbox is held or suppressed under the schedule policy. Track scheduled, queued, and settled as separate outcomes. The adapter cannot make the Agent Turn commit atomic with schedule registration. If the required contract includes that guarantee, add a tested outbox at the authoritative commit boundary before enabling it. Governs R10 in U8. [Timer delivery adapter](../../deps/jido/lib/jido/plugin/timer/delivery_adapter.ex) · [Inbox identity](../../lib/jidoka/runtime/store.ex#L371)

### System Boundaries and Change Surface

| Surface | Planned change and compatibility |
| --- | --- |
| `Jidoka` and `Jidoka.Runtime` | Keep the transport-neutral instance, Inbox receipt, and Session calls. Use the existing token and Signal calls from Phoenix. Keep Ash records and Jido handles inside Runtime. |
| Ash and release storage | Switch current resources and release checks to the new table names together. Record which history tables are retained and which have an active reader. Verify physical foreign keys and unique indexes on both targets. |
| Delivery | Scan the eligible head and preserve stable receipt and Turn correlation. Continue acknowledgement recovery while new admissions are paused. |
| Chat | Update the Ash relationship or export if the Session resource moves. Preserve its `session_id` relationship to the same stored Session. |
| Phoenix | Mount the Agent-addressed endpoint. Replace the old controller boundary with the Inbox adapter. Keep authorization and the Agent target explicit. |
| Host bindings | Use the exact definition as input. Resolve live resources through trusted configuration or the owning package. Keep credentials out of authoring documents and portable result views. |
| Jido topology and waits | Use Jido's native activation, handoff, and continuation APIs. Keep root ownership and wait authorization in Runtime. |
| Schedule adapter | Add a Runtime-owned durable due-work path. Reuse Inbox admission and receipts. Check schedule revision and generation before acceptance. |

Use this package map to choose the first proof for each integration. A catalog entry shows which declaration Jidoka can author. A completed proof shows which runtime guarantee it can offer.

| Package | First managed-runtime proof |
| --- | --- |
| Jido core and AI | Native Session request, retained result, and authorized tool-review continuation after restart. |
| AshJido and Jido Connect | Use the selected checkpoint adapter for persistence. For Actions, prove the Ash actor or connector account retains its permissions and test recovery from an uncertain write. |
| Jido Chat | Map a trusted provider event to one Inbox receipt. Check the outcome of a repeated outbound send. Provider webhook conversion is a separate integration. |
| Jido Memory | Bind an authorized store and scope. Recall the intended data after restart and check a repeated write. |
| Jido Realm, Workspace, VFS, and Shell | Resolve a named binding. Record which files, artifacts, and processes survive Agent and provider restart. |
| Jido Harness and Browser | Use package-owned processes. Check run or session identity, cancellation, and provider-specific resume. |
| Jido UI | Render through the product boundary and prove that an event targets the correct Inbox or existing wait. |
| Additional workflow packages | Check compatibility with the current pin and prove their execution guarantees before admission. Evaluate the existing core Flows and Behavior Tree first. |

[Installed package pins](../../mix.lock) · [Realm binding contract](../../deps/jido_realm/lib/jido_realm/plugin.ex) · [Harness lifecycle](../../deps/jido_harness/lib/jido_harness.ex)

### Implementation Units

#### U1. Cut over to Runtime storage

- **Outcome and requirements** Both databases use one Runtime domain and the new table names. R1 and R4. No dependency.
- **Direction** Apply KTD1 and KTD2 together across the Ash resources, transaction registration, Runtime callers, snapshots, migrations, release checks, and Chat Session relationship. Keep the existing delivery behavior through this unit so it can compile and start with the new schema. Preserve primary keys, links, stored states, credentials, and checkpoints.
- **Proof and completion** Migrate a fresh database and an upgrade fixture for each target. Check matching row IDs and old and new state fields, Session links, order, token validity, unique indexes, and foreign keys. A fresh release schema check passes with the new names.

#### U2. Deliver through the unified Inbox

- **Outcome and requirements** Direct Signals and private Session messages use one ordered, recoverable path. R1, R2, R5, and R6. Requires U1.
- **Direction** Change the `Runtime.Store` query and `Delivery` scan under KTD4. Use the shared instance lock from U1. Preserve the revision journal and receipt-before-acknowledgement transaction under KTD5 and KTD6.
- **Proof and completion** Use a real Jido counter and the existing controlled AI fixture. Show ordered delivery after restart, the same receipt for duplicates, no task for a due tail behind a delayed head, one state change after recovery of a retained result, and atomic Session rollback when the receipt write fails. Force lost-owner races and the crash between checkpoint replacement and binding promotion. Verify incompatible state, revision conflicts, and protection of a waiting Turn or retained result.

#### U3. Accept a webhook into the Agent Inbox

- **Outcome and requirements** An authenticated HTTP sender receives a durable receipt for the Agent named in the URL. R2 and R3. Requires U1 for the Runtime facade and credential storage. Can proceed in parallel with U2.
- **Direction** Mount the endpoint under KTD3. Keep incoming HTTP handling in Phoenix and use the facade for acceptance.
- **Proof and completion** Use Phoenix connection tests for the correct Agent, a token from another Agent, a conflicting target in the body, a revoked token, a malformed Signal, a repeat delivery, a changed payload, incomplete setup, and a storage failure. Read accepted items through `Jidoka.get_inbox_item/1`.

#### U4. Verify the cutover across the public paths

- **Outcome and requirements** A fresh or upgraded Jidoka serves the unified Runtime through Elixir and HTTP. R1–R6. Requires U2 and U3.
- **Direction** Start with delivery disabled on upgraded fixtures. Verify preserved claims and results, then enable the designated Runtime. Update the architecture and storage documentation. Check active consumers for references to the retired Ingress domain and tables.
- **Proof and completion** Post a webhook to a passivated Agent and observe the expected result under the same receipt ID. Resume a migrated pending acknowledgement without repeating its Turn. Read a migrated legacy Session through the facade and verify its Chat link. Confirm that a historical unresolved Inbox item stays held. Verify namespace isolation, Session close and repeat-send behavior, and rejection of a new send against a stale Session revision. Check that product paths create no Agent Operation, Background Run, or legacy Session Request record.

#### U5. Check host readiness on activation and restore

- **Outcome and requirements** R7. Requires U2 for the managed activation and recovery path.
- **Direction and surfaces** Use KTD7 in `Runtime.Instance` and the Jido instance configuration. Use a controlled Plugin fixture for instance defaults and a Realm fixture for a named binding. Use the package map to select later checks as packages enter service.
- **Proof and completion** Saving or revising a definition activates no Agent. A valid binding reaches admission after cold activation and result acknowledgement. A missing binding gives a stable error. Verify nested member readiness or record the unsupported capability. If per-Agent binding cannot recover with the pin, show the failure with a focused test and keep the affected capability closed.

#### U6. Continue an open wait after restart

- **Outcome and requirements** R9. Requires U5 for the activation and binding check.
- **Direction and surfaces** Extend the transport-neutral Runtime facade and delivery owner with KTD9. Prove a controlled Flow wait first, then a Session or tool-review wait when supported by the fixture.
- **Proof and completion** Put a later item behind the waiting head, restart, and deliver an authorized response. The original receipt settles once and its successor runs next. Repeat the response. Check an unauthorized or mismatched target, input before wait creation, a deadline or cancellation race, and a restart after wait acceptance but before Turn completion. A Session test proves one append. Verify deadline recovery with the configured store. Prove that a stale response cannot match a later wait or enter normal route execution. A failed race check keeps the affected continuation closed.

#### U7. Prove declared topology recovery

- **Outcome and requirements** R8. Requires U5 for root and member readiness.
- **Direction and surfaces** Use KTD8 and a catalog-backed root with one declared worker. Exercise the public root Inbox with real Jido and the selected checkpoint store. Preserve the root and member records when release tooling inspects the database. Keep the dynamic spawn fixture conditional on a supported API or package.
- **Proof and completion** Verify distinct root and member checkpoint keys, stable member ID, and restored committed state. Force a root stop during pending work and exercise normal result acknowledgement with a pending handoff or member Turn. Verify that a retired slot cannot receive an old durable handoff and a replacement slot has a new identity. Prove suitable apply behavior or keep topology-changing apply closed. Record the dynamic spawn API gap and the contract required to restore and reattach a worker. Enable managed topology only when the root and member recovery checks pass.

#### U8. Deliver a durable schedule occurrence

- **Outcome and requirements** R10. Requires U4 for the storage cutover proof and U5 for adapter readiness.
- **Direction and surfaces** Use KTD10 and a controlled clock. Start with one cron and one delayed Signal directed to managed roots. Integrate the Timer callbacks, due-work persistence, Inbox acceptance, and receipt lookup.
- **Proof and completion** Cross a due time with the Agent passivated and the runtime stopped. Retry after a crash between occurrence claim and Inbox acceptance and after acceptance before any separate advancement. Verify one receipt and committed change, no duplicate on replay, stable ordering with other work, no delivery from a stale generation or revision under the selected policy, and rejection of the reserved source on public ingress. Force a failure between the Agent commit and adapter call and record the supported registration guarantee. Check explicit hibernation, pause, and enablement behavior.

### Work Graph

`U1 → {U2, U3}`, `{U2, U3} → U4`, `U2 → U5`, `U5 → {U6, U7}`, and `{U4, U5} → U8`. Start with U1. U4 is the cutover gate. U5–U7 can use isolated fixtures before U4 finishes. U6, U7, and U8 each require the cutover gate and their own proof before enablement.

### Verification Contract

| Gate | Coverage | Evidence |
| --- | --- | --- |
| Domain and migration | R1, R4 · U1, U4 | Fresh and upgraded SQLite and PostgreSQL fixtures. Check stable IDs, row counts, queue sequences, claim and acknowledgement fields, token authorization, Session transcripts, and foreign keys. |
| Execution and recovery | R2, R5 · U2, U4 | Pause and restart with two queued inputs. Verify FIFO, duplicate identity, retained-result recovery, Session rollback, and retry of an acknowledgement after restart. |
| HTTP routing | R2, R3 · U3, U4 | Assert receipt Agent IDs through the facade. Verify cross-Agent token rejection, path ownership, and duplicate and conflict responses. |
| Applied revision | R6 · U2, U4 | Check first pin, stale expected revision, state preservation, admission fencing, and recovery after checkpoint replacement. |
| Host support | R7 · U5 | Prove bindings on initial activation, cold restore, and acknowledgement restore. Record package capabilities and confirmed limits. |
| Topology | R8 · U7 | Inspect checkpoint keys and restore the worker with the same ID after root restart. Prove pending work recovery through Inbox acknowledgement and slot changes. |
| Waits | R9 · U6 | Prove authorized continuation, retry handling, deadline recovery, and settlement under the original receipt. |
| Schedules | R10 · U8 | Prove restart, repeat occurrence identity, generation fencing, reserved source enforcement, and the adapter commit gap. |
| Repository | R1–R10 · U1–U8 | Run warnings-as-errors compilation and the local precommit gate. Compare Server target failures with the baseline and report any Runtime regression separately. The previous Server run had failures in Desktop-specific tests. |

Use supervised fixtures and process monitors or storage barriers for crash tests. Prove the behavior of each new persisted record on both database targets before enablement. From the repository root, use focused `mix test` paths as each unit lands. Run the Server target against an isolated PostgreSQL test database when the implementation request authorizes that workflow. [Mix aliases](../../mix.exs#L193) · [Test database settings](../../config/runtime.exs#L131)

```sh
mix compile --force --warnings-as-errors
mix precommit
MIX_TARGET=server mix test
```

### Rollout and Recovery

1. Stop Runtime and webhook intake on all nodes. Take a verified backup. Record counts and IDs, the item state and sequence per Agent, the Session links, and checkpoint keys. Use digests for payload comparison where needed.
2. Run the new migrations with the matching binary on a stopped copy. Compare the inventory and run the target schema checks. Check that token hashes and Session links survived. Verify that unresolved historical work stays held.
3. Switch the installation to the matching binary and schema. Start the designated Runtime node after storage passes the checks. Enable webhook intake after the migrated receipts can be read. Stop delivery for missing links, a revision mismatch, repeated execution, or an acknowledgement that cannot be reconciled.
4. Before the new binary accepts work or starts delivery, use the verified backup to restore the prior binary and schema if the check fails. After the first new acceptance, Turn, or effect, keep the stored receipts and use forward recovery. Restoring an older backup at that point can lose accepted work.
5. Enable waits, topology, and schedules only after their own proof gates. Observe held work, acknowledgement age, schedule lag, and pending handoffs. Stop the affected path if receipts repeat, an old revision can admit work, or a pending Turn becomes unaccounted for. Preserve evidence and reconcile from stored state. [Storage procedures](../operations/storage.md)

### Risks and Assumptions

- The current single Runtime home per database is the operating model. The per-Agent task lock is local to that home. [Runtime home](../operations/storage.md#agent-runtime-cutover)
- Runtime and the schema change in one stopped cutover. Test the SQLite table and foreign key changes with the shipped migration adapter before an installation uses them.
- The first webhook sender can send a bearer token and a complete Jido Signal. A sender that needs provider-native conversion requires a later adapter. The first endpoint can proceed with the existing authorization policy.

### Open Planning Decisions

- **Installation owner** Decide whether to replay or adopt held history or dispose of retained data. Decide this before any action on those records.
- **Maintainer** Decide the production schedule policy for missed occurrences, generation changes, and explicit hibernation, and whether registration must be atomic with the Agent commit. Fixture scenarios and U1–U7 can proceed. Production schedule enablement waits for the decision and proof.
- **Maintainer** Review the topology acknowledgement result before enabling managed teams. Keep topology-changing apply closed until U7 proves the affected member lifecycle. Select a concrete package or workflow before exposing a dynamic-worker recovery contract.
- **Maintainer** Review the proposed route and table names during cutover implementation. Provider-specific webhook configuration stays deferred.

### Definition of Done

- One Runtime domain owns current instance, Inbox, credential, and Session storage. The old Ingress namespace and active table names have no product references.
- The webhook writes to the Agent named in the path and returns a durable receipt after the commit. A retry returns the same item ID.
- Signals and private Session messages use the same Inbox and native Jido Turn handoff. Session publication is atomic with receipt settlement.
- Both storage targets prove safe migration of IDs, credentials, checkpoint bindings, pending work, and Session links. Updated architecture and storage docs describe the verified path.
- Runtime proves host binding recovery and authorized continuation where the pin supports them. Waits, managed topology, and schedules pass their enablement gates or have an explicit, tested unsupported outcome for the affected capability.
- The package map records which runtime guarantees have evidence. Published claims are limited to those guarantees.

### Planning Sources

- [Runtime facade](../../lib/jidoka/runtime.ex) · [Store](../../lib/jidoka/runtime/store.ex) · [Runtime tests](../../test/jidoka/runtime_test.exs) · [Schema tests](../../test/jidoka/storage/schema_contract_test.exs)
- [Prior durable result pattern](../solutions/architecture-patterns/bridge-durable-product-operations-to-retained-jido-results.md) · [Jido result lookup and acknowledgement](../../deps/jido/lib/jido.ex#L790)

## Adapter Results

- This Markdown file is the canonical plan. It incorporates the earlier Runtime refactor.
- Output format is Markdown.
