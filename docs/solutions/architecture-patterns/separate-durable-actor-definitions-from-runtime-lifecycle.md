---
title: Separate Durable Actor Definitions from Runtime Lifecycle
date: 2026-10-06
category: architecture-patterns
module: Jidoka Actor lifecycle
problem_type: architecture_pattern
component: service_object
severity: high
applies_when:
  - Changing a durable Actor definition while saved runtime state can exist
  - Adding Hibernate or Thaw operations for topology members
  - Coordinating one Actor command across the Actor store and Jido checkpoint store
related_components:
  - database
  - testing_framework
tags:
  - actor-lifecycle
  - event-sourcing
  - topology-runtime
  - checkpoint-storage
  - concurrency-fence
  - idempotent-retry
---

# Separate Durable Actor Definitions from Runtime Lifecycle

## Context

Jidoka has two related lifecycles, but they have different authorities.

The durable Actor definition lifecycle belongs to Jidoka. It includes the
canonical document, Actor events, `stream_version`, `definition_version`,
enabled intent, activation intent, definition history, restore provenance, and
`reset_pending` workflow state. The Actor event stream is the durable source
for product definition and deployment intent. Jido Signals, Turns, and
checkpoints stay in Jido runtime storage
(`lib/jidoka/actors/replay.ex:3-7`).

The topology runtime lifecycle belongs to Jido. It includes topology
membership, Agent processes, checkpoints, Hibernate, Thaw, and live
availability. `Jidoka.Runtime` is a stateless boundary over Jido. It accepts
derived Actor values and does not read Actor persistence
(`lib/jidoka/runtime.ex:1-7`).

This split gives the three Actor views a precise purpose:

- **Stored** is the durable product authority. It contains the document, both
  Actor versions, definition status, enabled intent, and activation intent
  (`lib/jidoka/actors.ex:17-24`).
- **Derived** is a rebuildable boundary value. Jidoka lowers stored data into
  the contract and Jido definition that runtime operations need. It is not a
  second durable authority (`lib/jidoka/actors.ex:516-520`,
  `lib/jidoka/actors.ex:558-560`).
- **Runtime** is a current observation of Jido. It contains lifecycle,
  materialization, process state, user state, and errors
  (`lib/jidoka/actors.ex:29-35`, `lib/jidoka/actors.ex:562-568`).

The important rule is not the number of views. The important rule is that a
runtime transition must not become an Actor definition event, and an Actor
definition transition must not make Jidoka the owner of checkpoint bytes.

References marked "Jido repository" point to the separate sibling Jido V3
repository. Those paths are intentionally outside the Jidoka repository.

## Guidance

### Keep each version in its own namespace

`stream_version` is the Actor event sequence and the optimistic concurrency
token. Every accepted Actor event advances it. An activation change, for
example, appends an event and advances only `stream_version`
(`lib/jidoka/actors/store.ex:572-589`).

`definition_version` identifies canonical document history. A definition
revision advances both versions. The Store calculates each new value from the
current projection before it appends `actor.revised`
(`lib/jidoka/actors/store.ex:475-508`).

Do not use `definition_version` as a command concurrency token. Use
`expected_stream_version`. The Store compares that value with the current
stream position and returns a stable stream conflict when they differ
(`lib/jidoka/actors/store.ex:993-1003`).

Keep definition history in the Actor event stream. The history query reads
only created and revised events, orders them by stream position, and returns
plain values (`lib/jidoka/actors/store.ex:779-817`). A restore reads a
historical definition, but it appends that document as a new head. It records
`restored_from_definition_version` instead of moving the stream backward
(`lib/jidoka/actors/store.ex:447-469`,
`lib/jidoka/actors/store.ex:865-875`).

### Treat preserve as validation followed by a later definition upgrade

Use this order for a `:preserve` definition change:

1. Require a disabled Actor.
2. Ask Jido to validate the saved state against the candidate definition.
3. Append the Actor revision only after validation succeeds.

Jidoka performs runtime preparation before `Store.revise/2`. Therefore, a
validation or checkpoint read failure leaves the Actor event stream unchanged
(`lib/jidoka/actors.ex:347-366`).

Jido preserve preparation is read-only. It validates saved identity and state,
but it does not replace the checkpoint during preparation. See the Jido
repository at `lib/jido/agent_server/runtime_checkpoint.ex:191-193` and
`lib/jido/agent_server/runtime_checkpoint.ex:221-235`.

Read-only preparation needs one more rule. When Jido starts the accepted
current definition with preserved state, it must save that definition at a new
checkpoint revision before it publishes readiness. Jido detects that the
restored checkpoint definition differs from the current definition and selects
`definition_upgrade`. It then advances the checkpoint revision and saves the
new Agent value. See the Jido repository at
`lib/jido/agent_server/storage.ex:28-40`,
`lib/jido/agent_server/storage.ex:104-110`, and
`lib/jido/agent_server/storage.ex:228-238`.

Jido startup completes this persistence step before it publishes the Agent and
enters `idle`. See the Jido repository at
`lib/jido/agent_server/server_lifecycle.ex:101-112`. This order prevents an
immediate Hibernate from writing a different definition at the old checkpoint
revision. Jido tests cover the order for configured persistence and the
in-memory runtime checkpoint at `test/jido/topology/controller_test.exs:654-716`
and `test/jido/topology/runtime_checkpoint_test.exs:237-292`.

### Treat reset as a recoverable two-store workflow

Use this order for `:reset`:

1. Append the candidate definition with `definition_status: :reset_pending`.
2. Ask Jido to replace the inactive checkpoint with the candidate definition
   and initial state.
3. Append `actor.definition_prepared` and set the definition status to
   `:ready`.

Jidoka keeps the Actor unavailable while reset is pending. The completion event
advances `stream_version`, but it does not create another definition version
(`lib/jidoka/actors.ex:443-475`,
`lib/jidoka/actors/store.ex:593-614`). The Jido reset path writes the prepared
checkpoint at the next checkpoint revision. See the Jido repository at
`lib/jido/agent_server/runtime_checkpoint.ex:195-218`.

Put the complete reset command inside one per-Actor command fence. The fence
must cover the pending read, Jido checkpoint preparation, and Actor completion.
Jidoka uses the fence for reset commands and does not use it for preserve
commands (`lib/jidoka/actors.ex:309-312`,
`lib/jidoka/actors/store.ex:91-106`).

An exact retry must include the current `expected_stream_version`, the same
candidate document, the same reset policy, and the same restore provenance.
Otherwise, the Store returns a stable reset conflict
(`lib/jidoka/actors/store.ex:512-527`). This makes a partial reset safe to
retry without a duplicate definition head. The concurrency test proves that a
second retry cannot enter checkpoint preparation before the first retry
completes (`test/jidoka/actors_test.exs:422-508`).

### Keep Hibernate and Thaw out of the Actor Store

The public Actor lifecycle command validates the stored Actor, lowers it,
calls `Jidoka.Runtime`, and then reads the joined view. It does not call an
Actor Store write function (`lib/jidoka/actors.ex:297-307`). Jidoka delegates
Hibernate and Thaw to topology-owned Jido operations
(`lib/jidoka/runtime.ex:58-79`).

Tests verify that Hibernate, automatic call-driven Thaw, and explicit Thaw
keep the Actor event count and both Actor versions unchanged
(`test/jidoka/runtime_lifecycle_test.exs:80-135`).

Make overlapping runtime lifecycle commands explicit conflicts. Jido rejects
Hibernate while a wake is active. It also rejects Thaw and call checkout while
Hibernate is queued or uncertain. The stable error shape is
`{:lifecycle_conflict, member_key, active_intent}`. See the Jido repository at
`lib/jido/topology/controller/runtime.ex:578-599` and
`lib/jido/topology/controller/runtime.ex:770-785`.

Treat a remote `:noconnection` during uncertain Hibernate as an unknown result.
Do not mark the member as hibernated from that monitor result. Jido keeps the
member unavailable and schedules a live refresh. A later check can mark it
hibernated after confirmed absence, or clear uncertainty after it confirms a
live owned member in the idle phase. Other results keep the state uncertain.
See the Jido repository at `lib/jido/topology/controller/runtime.ex:120-139`
and `lib/jido/topology/controller/runtime.ex:1662-1683`.

## Why This Matters

The separation protects audit meaning. Actor history answers, “Which product
definition and deployment intent did Jidoka accept?” Jido checkpoints answer,
“Which runtime state can this Agent restore?” Hibernate answers, “Is this
accepted topology member currently stopped with a checkpoint?” These questions
must not share one version counter or one event type.

The separation also gives failures a safe place to remain:

- A preserve failure happens before the Actor write.
- A reset failure stays visible as `reset_pending` and can continue from that
  state.
- An uncertain Hibernate stays unavailable until Jido has enough evidence to
  select a final state.

None of these failures require Jidoka to decode or repair checkpoint bytes. The
storage runbook states that Jido owns checkpoint keys, bytes, formats,
revisions, validation, replacement, and compare-and-swap writes
(`docs/operations/storage.md:13-20`).

The version split prevents false conflicts. Enable, disable, activation change,
archive, and reset completion are Actor events, so they change
`stream_version`. They are not new canonical documents, so they do not change
`definition_version`. Replay enforces both sequences. A revised event advances
both values, while `actor.definition_prepared` advances only the stream value
(`lib/jidoka/actors/replay.ex:69-105`,
`lib/jidoka/actors/replay.ex:112-139`).

The startup persistence rule closes a small but critical gap in preserve.
Validation proves that old state fits the new definition. It does not make the
checkpoint contain the new definition. Saving the accepted definition before
readiness ensures that the next Hibernate writes from the current revision,
not from stale durable metadata.

## When to Apply

Apply this pattern when a product has all of these conditions:

- It stores a durable, user-visible definition outside the runtime engine.
- It derives a runtime definition from that stored document.
- The runtime engine owns checkpoint bytes and checkpoint revisions.
- A definition change can preserve or reset saved runtime state.
- Runtime processes can stop and restart without changing durable product
  intent.

Use the same boundary for PostgreSQL Server builds and SQLite Desktop builds.
Both base migrations define `jidoka_actors`, `jidoka_actor_events`,
`stream_version`, `definition_version`, and `definition_status`
(`priv/repo/postgres/migrations/20261004180608_create_jidoka_actor_persistence.exs:7-62`,
`priv/repo/sqlite/migrations/20261006001904_create_jidoka_actor_persistence.exs:13-88`).

This schema is a clean break. The product does not support old Agent tables or
an earlier Actor layout. Operators must use a fresh database or reset the old
database. There is no rename migration or data conversion
(`docs/operations/storage.md:22-37`).

Do not apply this pattern by adding Hibernate events to the Actor stream. Do
not store Jido checkpoint revisions as Actor definition versions. Do not let
Jidoka read checkpoint bytes to decide if state is compatible. Do not describe
reset as atomic across the Actor Store and checkpoint store because there is no
shared transaction.

## Examples

### Preserve compatible state

```text
Stored v2, stream 7, disabled
  -> Jido validates saved state against candidate v3
  -> Jidoka appends actor.revised at stream 8, definition v3
  -> activation starts candidate v3 with preserved state
  -> Jido saves candidate v3 at checkpoint revision N+1
  -> Jido publishes readiness
```

If validation fails, the Actor stays at stream 7 and definition v2. This is the
current order in `Jidoka.Actors.revise_definition/4`
(`lib/jidoka/actors.ex:347-375`).

### Reset after a partial failure

```text
Stored v2, stream 7, disabled
  -> append actor.revised at stream 8, definition v3, reset_pending
  -> Jido replaces the inactive checkpoint
  -> completion fails

Retry with expected_stream_version: 8 and the same candidate
  -> do not append another actor.revised event
  -> repeat or confirm checkpoint preparation
  -> append actor.definition_prepared at stream 9
  -> definition v3 becomes ready
```

The projection rejects enable, activation change, and archive while reset is
pending. An exact retry completes without another definition version
(`test/jidoka/actors_test.exs:199-269`).

### Hibernate and Thaw

```text
Actor stream 2, definition v1, enabled
  -> Hibernate: Jido checkpoints and stops the process
  -> Actor stream 2, definition v1, enabled
  -> Thaw or call: Jido restores the process
  -> Actor stream 2, definition v1, enabled
```

The hibernation marker is Controller memory, not Actor projection state. The
Controller has separate `hibernated`, `unavailable`, `waking`, and uncertainty
state. See the Jido repository at
`lib/jido/topology/controller/runtime.ex:50-77`. If the Controller restarts,
normal eager or lazy activation can apply again. Jidoka tests verify that
behavior (`test/jidoka/runtime_lifecycle_test.exs:226-248`).

### Remote uncertainty

```text
Hibernate times out or loses the remote connection
  -> lifecycle = unavailable
  -> Thaw and call checkout return lifecycle_conflict
  -> refresh confirms no member: lifecycle = hibernated
  -> refresh confirms a live idle member: lifecycle = running
```

Jido tests cover both remote outcomes. A live member clears uncertainty, and
confirmed absence sets hibernated state. See the Jido repository at
`test/jido/topology/runtime_hibernate_test.exs:413-495`.

## Related

- [Actor Definition Versioning and Runtime Hibernation plan](../../plans/2026-10-06-002-feat-actor-definition-lifecycle-plan.md)
- [Stored, Derived, and Runtime boundary plan](../../plans/2026-10-06-001-refactor-actor-runtime-boundaries-plan.md)
- [Storage operations](../../operations/storage.md)
- [Ash dual-storage plan](../../plans/2026-10-05-001-refactor-ash-dual-storage-plan.md)
