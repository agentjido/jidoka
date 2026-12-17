---
title: Actor and Runtime Boundaries - Plan
type: refactor
date: 2026-10-06
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: ce-plan-bootstrap
execution: code
---

# Actor and Runtime Boundaries - Plan

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Rename the current stored-definition context to `Jidoka.Actors`. Add one `Jidoka.Runtime` boundary for Jido topology work. Make Stored, Derived, and Runtime data explicit.
- **Authority order:** This plan, `AGENTS.md`, the behavior characterized at commit `d0f6344`, the current Jido topology contracts, and the storage-target decisions in `docs/plans/2026-10-05-001-refactor-ash-dual-storage-plan.md`. This plan replaces that older plan only where it required database and API compatibility.
- **Execution profile:** Deep refactor across product vocabulary, Ash resources, runtime ownership, public API, LiveView, base schemas, tests, and operations.
- **Stop conditions:** Stop if Runtime must parse an Actor document, resolve an Action ID, read an Ash Resource, or access the Actor Store. Stop if application code outside `Jidoka.Runtime` must call `Jido.Topology.Runtime` or `Jido.AgentServer`. Stop if observed runtime state must be persisted in an Actor projection. Stop if the work needs a compatibility alias, a table-rename migration, or a second runtime abstraction. Stop if Server and Desktop need different Actor behavior.
- **Tail ownership:** Implementation owns code, fresh-install base migrations, Ash snapshots, tests, UI names, release support, and current documentation. It does not own migration of an old Jidoka database, Desktop-to-Server synchronization, or future Agent and Session product models.

## Product Contract

### Summary

Jidoka will use Actor as the product term for a durable definition that Jido realizes as `%Jido.Agent{}` at runtime. `Jidoka.Actors` will own the durable definition, validation, derivation, desired runtime intent, and the joined public view. `Jidoka.Runtime` will own topology membership, activation, calls, readiness, live state, and runtime errors.

The refactor is a clean break. Old Agent-named APIs, modules, tables, events, routes, seed paths, and compatibility fixtures will be removed. The existing base migrations will be renamed and edited in place. Existing local databases must be reset.

### Problem Frame

`Jidoka.Agents` now owns document validation, Ash persistence, event replay, runtime reconciliation, live process inspection, call dispatch, and public view construction. `Jidoka.Agents.Loader` also crosses from stored records to Jido runtime mutation. This makes the Stored to Derived to Runtime trust boundary difficult to see and test.

The name `Jidoka.Agents` is also needed for a future durable product concept. The current records are lower-level Actor definitions. Jido must keep its own Agent vocabulary because `%Jido.Agent{}` and `Jido.AgentServer` are upstream runtime contracts.

### Actors

- A1. **Actor author:** Creates a versioned Actor document and expects invalid data to fail before storage or runtime mutation.
- A2. **Jidoka client:** Saves, starts, lists, inspects, and calls Actors through the transport-neutral `Jidoka` API.
- A3. **Desktop user:** Uses the same Actor behavior with the compile-selected SQLite store.
- A4. **Server operator:** Uses the same Actor behavior with the compile-selected PostgreSQL store.
- A5. **Jido runtime:** Owns topology targets, Jido Agent processes, runtime readiness, and checkpoint restore.

### Requirements

**Vocabulary and ownership**

- R1. Jidoka product modules, APIs, documents, events, tables, seed paths, routes, UI labels, and tests must use Actor vocabulary.
- R2. Jido-owned types and raw topology values must keep Jido Agent vocabulary. This includes `%Jido.Agent{}`, `Jido.AgentServer`, the raw topology `agents` field, and the member key `"agent/<id>"`.
- R3. `Jidoka.Agents` must not exist as an alias or compatibility facade. The namespace stays free for a future product concept.
- R4. `Jidoka.Actors` must own Actor validation, persistence, replay, desired runtime intent, public Actor operations, and the joined Actor view.
- R5. `Jidoka.Runtime` must be a concrete Jido boundary. It must not be a behaviour, port, or adapter interface.

**Stored and Derived contracts**

- R6. Ash Resources and Ash errors must stay behind `Jidoka.Actors.Store`.
- R7. The Store must return plain `%Jidoka.Actors.StoredActor{}` values and stable Actor error terms.
- R8. Saving an Actor must append `actor.created` and create its disabled projection in one transaction.
- R9. Starting an Actor must append at most one `actor.enabled` event and set desired `enabled` state in one transaction.
- R10. `enabled` and `activation` must remain stored desired runtime intent. They must not claim observed membership, readiness, or process state.
- R11. `Jidoka.Actors.Lowerer` must validate the complete portable document and return `%Jidoka.Actors.DerivedActor{}` before any Store write or Runtime mutation. New documents use disabled, lazy defaults unless the caller supplies an activation policy. Stored values pass their saved enabled and activation intent back into derivation.
- R12. `DerivedActor` must be ephemeral and rebuildable. No Derived table or projection may be added.
- R13. The public Derived view must be JSON-safe. Raw Jido definitions and trusted Elixir modules must stay internal.

**Runtime contract**

- R14. `Jidoka.Runtime` must be the only application module that calls `Jido.Topology.Runtime` or `Jido.AgentServer`.
- R15. Runtime mutation must accept only trusted `DerivedActor` values and must check their structural invariants at entry. Identity, enabled state, activation policy, Jido definition, and initial state must agree. Raw documents, untrusted maps, and malformed `DerivedActor` structs must fail before a topology change.
- R16. Reconciliation must derive the complete enabled set and preflight the complete accepted target before the first topology mutation. Preflight must find unexpected keys and compare every existing definition and initial state.
- R17. Reconciliation must reject unexpected members, definition conflicts, and initial-state conflicts. A conflict on a later Actor must not allow an earlier missing Actor to be added.
- R18. Reconciliation must activate eager Actors and leave lazy Actors dormant.
- R19. Reconciliation must be safe to repeat after no change or after a partial runtime failure. Concurrent duplicate adds must re-read the target and accept an exact result.
- R20. Jido must remain the only owner of checkpoint storage and restore. Jidoka must not read checkpoint bytes to build an Actor runtime view.
- R21. Runtime inspection must read current topology and live AgentServer state. LiveView and Actors must not cache a second runtime model.
- R22. A process exit during inspection must not crash Actor list or get operations.

**Public view and behavior**

- R23. Each public Actor view must contain explicit `stored`, `derived`, and `runtime` sections.
- R24. The Stored section must contain the canonical `jidoka.actor` document, projection version, desired `enabled`, and desired `activation`.
- R25. The Derived section must contain the `jidoka.actor.contract` value and its operations.
- R26. The Runtime section must contain observed materialization, running state, current user state, and runtime error data. It must not contain desired `enabled` or `activation` values.
- R27. The joined status must be `:saved`, `:pending`, `:dormant`, `:running`, or `:unavailable` according to the status matrix in the Planning Contract.
- R28. Actor calls must resolve the stored route, normalize Action input, and create the Signal in `Jidoka.Actors`. Runtime must accept the expected DerivedActor with the trusted Signal, dispatch only an exact target, and return a stable pending or conflict error without implicit reconcile.
- R29. A call to a lazy Actor must allow Jido to restore its last checkpoint. The stored initial state must not change after calls.
- R30. Save and start must remain separate operations. The create convenience operation must still save and then start.
- R31. If start intent commits and Runtime reconciliation fails, the error must state that the Actor is stored and enabled but not materialized. A later reconcile must recover without a second enable event.

**Public API, startup, and UI**

- R32. Agent-specific facade functions must become `create_actor/1`, `save_actor/1`, `start_actor/1`, `list_actors/0`, `get_actor/1`, and `rebuild_actor_projection/0` without old aliases.
- R33. The generic `actions/0`, `call/4`, and `status/0` facade functions must keep their names. `status/0` must delegate to Runtime.
- R34. `Jidoka.Startup` must run schema check, seed import, and Runtime reconciliation in order before the endpoint starts.
- R35. Startup and start operations must use the same reconciliation contract.
- R36. The only workbench route must be `/actors`. The LiveView module, query key, DOM IDs, copy, and tests must use Actor vocabulary.
- R37. The workbench must render the three public view sections. It must refetch after create and call operations.

**Storage and release targets**

- R38. The tables must be `jidoka_actors` and `jidoka_actor_events` on PostgreSQL and SQLite.
- R39. Constraints, indexes, subject type, event types, Ash snapshots, schema checks, backup checks, audit keys, public status count keys, and test cleanup must use Actor names. A backup with only old Agent tables must fail validation.
- R40. The existing PostgreSQL and SQLite base migration files and module names must be renamed and edited in place. No new upgrade or rename migration may be added.
- R41. The old database schema is unsupported. Documentation must require a fresh database or local reset after this change.
- R42. PostgreSQL and SQLite must keep one shared Actor contract with compile-selected Resources and separate migration and snapshot paths.
- R43. Compatibility-only Ecto schemas, pre-Ash write fixtures, PostgreSQL upgrade tests, and old cutover claims must be removed.
- R44. The unused `jidoka_library_actions` table must be removed from the clean SQLite base migration because no current Resource owns it.

### Key Flows

- F1. **Save an Actor**
  - **Trigger:** A2 calls `save_actor/1` with a JSON document.
  - **Steps:** Actors validates JSON purity, schema, initial state, routes, Action defaults, and state requirements. Lowerer builds a trusted DerivedActor. Store appends `actor.created` and creates the disabled projection in one transaction. Actors returns a joined view.
  - **Outcome:** Stored and Derived data exist. Runtime membership does not change.
  - **Covered by:** R6-R13, R23-R26, R30.

- F2. **Start an Actor**
  - **Trigger:** A2 calls `start_actor/1` for a saved Actor.
  - **Steps:** Store commits desired enabled state and one `actor.enabled` event. Actors derives every enabled projection. Runtime reconciles the complete set, activates eager Actors, and inspects the selected Actor.
  - **Outcome:** The Actor is dormant or running. If reconciliation fails, desired intent remains committed for retry.
  - **Covered by:** R9-R10, R15-R19, R30-R31.

- F3. **Recover at startup**
  - **Trigger:** Jidoka starts after schema validation.
  - **Steps:** Startup imports missing seeds. Actors derives all enabled projections. Runtime checks the current target, adds missing exact members, rejects drift, activates eager Actors, and waits for readiness.
  - **Outcome:** The endpoint starts only after desired runtime intent is reconciled.
  - **Covered by:** R16-R20, R34-R35.

- F4. **Inspect the three views**
  - **Trigger:** A2 lists Actors, gets one Actor, or selects one in the workbench.
  - **Steps:** Store returns StoredActor values. Lowerer rebuilds DerivedActor values. Runtime reads the accepted target, member process, state, and errors. Actors joins the three sources.
  - **Outcome:** The result names the source of each value and reports one joined status.
  - **Covered by:** R21-R27, R36-R37.

- F5. **Call an Actor**
  - **Trigger:** A2 calls one declared signal type.
  - **Steps:** Actors checks stored desired state, selects the route, validates input, and creates a Signal. Runtime verifies the expected DerivedActor against the accepted target and dispatches it. Jido activates an exact lazy member and restores its checkpoint when needed. The next inspection reads live state again.
  - **Outcome:** The call returns the Jido result. Stored initial state stays unchanged.
  - **Covered by:** R20-R22, R28-R29.

- F6. **Create a fresh database**
  - **Trigger:** A3 or A4 installs a build after the clean rename.
  - **Steps:** The selected Repo runs the renamed base migration. It creates Actor tables, indexes, constraints, and Jido checkpoint storage. Schema and backup checks use the final names.
  - **Outcome:** The fresh database contains no old Agent product tables or unused library-action table.
  - **Covered by:** R38-R44.

### Acceptance Examples

- AE1. **Invalid document stops before mutation**
  - **Given:** An Actor document has an unknown Action ID or an incompatible state schema.
  - **When:** A client saves or creates it.
  - **Then:** Lowering fails. No Actor event, projection row, or topology member is created.

- AE2. **Start failure keeps recoverable intent**
  - **Given:** A saved Actor is disabled and Runtime fails after desired enable state commits.
  - **When:** `start_actor/1` returns.
  - **Then:** It returns `{:error, {:actor_saved_but_not_materialized, id, reason}}`. One `actor.enabled` event exists. A later reconcile materializes the Actor without another event.

- AE3. **Exact reconcile is idempotent**
  - **Given:** The topology already contains the exact derived definition and initial state.
  - **When:** reconciliation runs again.
  - **Then:** It succeeds without a target revision change, process replacement, or additional Actor event.

- AE4. **Drift fails closed**
  - **Given:** A multi-Actor reconcile has one missing Actor before another Actor with an unexpected member, stale definition, or different initial state.
  - **When:** reconciliation runs.
  - **Then:** It returns the matching Actor error before the first add. Target revision and membership do not change.

- AE5. **View provenance is explicit**
  - **Given:** An enabled lazy Actor has a target entry but no live process.
  - **When:** a client gets the Actor.
  - **Then:** Stored shows enabled and lazy intent. Derived shows the public contract. Runtime shows materialized true, running false, state nil, and no error. The joined status is `:dormant`.

- AE6. **Live state is fresh**
  - **Given:** A running Actor changes state after a call.
  - **When:** list or get runs again.
  - **Then:** Runtime reads the new live state. Stored initial state is unchanged. The LiveView shows the new runtime value without a local runtime cache.

- AE7. **Fresh schemas use Actor names**
  - **Given:** Empty Server and Desktop databases.
  - **When:** each target runs its packaged base migration.
  - **Then:** `jidoka_actors`, `jidoka_actor_events`, and `jido_persistence_records` exist. `jidoka_agents`, `jidoka_agent_events`, and `jidoka_library_actions` do not exist.

- AE8. **Call refuses stale or pending membership**
  - **Given:** An enabled Actor is absent from the target, or its target entry has a stale definition or initial state.
  - **When:** a client calls the Actor.
  - **Then:** Runtime returns the pending or conflict error. It does not dispatch the Signal or reconcile the target.

### Success Criteria

- Product-facing source contains no active `Jidoka.Agents`, Agent-named product table, Agent event, `jidoka.agent` document, `/agents` route, or Agent workbench symbol.
- Raw `Jido.Topology.Runtime` and `Jido.AgentServer` calls in application code exist only in `lib/jidoka/runtime.ex`.
- Store writes and replay keep their atomic and deterministic contracts on PostgreSQL and SQLite.
- Runtime accepts only trusted DerivedActor values and trusted Signals.
- Reconcile, eager and lazy activation, partial-failure recovery, checkpoint restore, and fresh runtime inspection pass on both targets.
- The public API and LiveView use the same Stored, Derived, and Runtime view.
- Fresh Server and Desktop schemas pass migration drift, schema, backup, audit, and lifecycle checks with Actor names.
- No compatibility alias, upgrade migration, legacy fixture, or second runtime abstraction remains.

### Scope Boundaries

**Now**

- Rename the current definition domain to Actors.
- Add the concrete Runtime boundary.
- Make the three views explicit.
- Rename the clean base schemas and all current product edges.
- Preserve Server and Desktop behavior.

**Deferred**

- Define the future `Jidoka.Agents` product model.
- Define `Jidoka.Sessions` and relationships between Sessions, Agents, and Actors.
- Add HTTP, socket, DASP, MCP, or other transport surfaces.
- Add Desktop-to-Server transfer or synchronization.

**Not supported**

- Open an old `jidoka_agents` database with the new code.
- Select or change the datastore in a running artifact.
- Persist observed process state in Actor records.
- Start an independent AgentServer outside the root topology.

## Planning Contract

### Key Technical Decisions

- KTD1. **Use Actor as the complete Jidoka product term.** (session-settled: user-directed — chosen over retaining `Jidoka.Agents` for stored definitions: that namespace is reserved for a future durable Agent concept.) Rename active product modules, APIs, documents, events, tables, routes, seeds, UI, errors, and tests. Keep upstream Jido terms unchanged. Governs R1-R4.

- KTD2. **Add one concrete Runtime boundary.** (session-settled: user-directed — chosen over direct Jido runtime calls across the Actor context and UI: topology ownership must be visible and testable.) `Jidoka.Runtime` is a stateless module over the required Jido engine. It is not a supervised process, replaceable port, or adapter tree. Governs R5, R14-R22.

- KTD3. **Keep `%Jido.Agent{}` as the runtime implementation.** (session-settled: user-directed — chosen over renaming or wrapping the Jido type: Actor is Jidoka vocabulary and Agent is the Jido runtime contract.) The vocabulary translation occurs at the DerivedActor and Runtime boundary. Governs R2, R11-R15.

- KTD4. **Make a clean schema break.** (session-settled: user-directed — chosen over compatibility aliases and rename migrations: Jidoka is unreleased and its local databases can be reset.) Rename and edit the two existing base migrations in place. Keep their timestamps. Do not add an upgrade migration. Governs R38-R44.

- KTD5. **Keep desired runtime intent in the Actor aggregate.** `enabled` and `activation` remain in the Actor event stream and projection. This preserves the atomic event-plus-projection transaction and avoids a new Runtime table. Runtime owns only observed state. Governs R8-R10, R20-R27.

- KTD6. **Use `DerivedActor` as the trust token.** Rename `Lowering` to `DerivedActor`. It carries the canonical document, public contract, Jido definition, initial state, enabled intent, and activation policy. New documents derive as disabled and lazy unless save options select eager activation. Stored values re-derive with their saved intent. Store saves a DerivedActor. Runtime reconciles, observes, and calls with DerivedActor values. Neither boundary accepts raw documents. This is an application trust boundary, not a security capability: keep the struct opaque in types and documentation, expose no general map constructor, and check its invariants at Store and Runtime entry. Governs R11-R15.

- KTD7. **Collapse Loader into Runtime.** Move membership validation, member addition, exact-match checks, eager activation, readiness, call dispatch, and live state inspection into `Jidoka.Runtime`. Reconcile preflights the complete target before the first add. Call only checks and dispatches; it never reconciles implicitly. Do not add `Jidoka.Runtime.Reconciler` until a separate lifecycle or reuse case exists. Governs R14-R22, R28.

- KTD8. **Keep the modules that hold independent contracts.** Keep `Store`, `Lowerer`, `Replay`, `Actor`, `ActorEvent`, `StoredActor`, `DerivedActor`, `Domain`, and the two Store backend modules. Remove the fixed `Error` wrapper, `Loader`, and Actor-owned `Startup`. The Store backend modules stay because PostgreSQL locking and SQLite transaction checks are different. Governs R6-R19.

- KTD9. **Expose one nested Actor view.** `Jidoka.Actors` returns one map with top-level identity and status plus `stored`, `derived`, and `runtime` sections. The LiveView renders this map and does not reconstruct source ownership. Governs R21-R27, R36-R37.

- KTD10. **Use stored-first, runtime-second commits.** Store commits desired state before Runtime reconciliation. A Runtime failure never rolls back the Actor transaction. The tagged partial-success error and startup reconcile are the recovery contract. Governs R9, R19, R30-R31, R34-R35.

- KTD11. **Keep generic facade names when they do not encode the old concept.** `actions/0`, `call/4`, and `status/0` remain. Agent-specific functions change to Actor names. This removes old product vocabulary without unnecessary API churn. Governs R32-R33.

- KTD12. **Move startup to the application seam.** Rename `Jidoka.Agents.Startup` to `Jidoka.Startup`. It coordinates schema, seeds, Actors, and Runtime, so it belongs to neither domain. Governs R34-R35.

- KTD13. **Preserve the compile-selected storage design.** `Jidoka.Actors.Domain` replaces the current Ash domain in configuration. Shared Resources still compile against one selected data layer and Repo. Server and Desktop keep separate base migrations and snapshots. Governs R42.

### High-Level Technical Design

This diagram states ownership and data flow. It does not prescribe private helper functions.

```mermaid
flowchart LR
  Edge[Jidoka facade and Actor workbench]
  Actors[Jidoka.Actors]
  Lowerer[Actors.Lowerer]
  Derived[DerivedActor]
  Store[Actors.Store]
  Ash[(Ash Actor resources)]
  Runtime[Jidoka.Runtime]
  Jido[Jidoka.Jido and root topology]
  Checkpoints[(Jido checkpoints)]

  Edge --> Actors
  Actors --> Lowerer
  Lowerer --> Derived
  Derived --> Store
  Store --> Ash
  Actors --> Runtime
  Derived --> Runtime
  Runtime --> Jido
  Jido --> Checkpoints
  Runtime -->|observed state| Actors
  Actors -->|joined view| Edge
```

The dependency direction is one way. Runtime does not call Actors, Store, Lowerer, or Library. Actors can call Runtime only with a DerivedActor or a trusted Signal.

### Boundary APIs and Results

Keep the Runtime surface small. Test-only options can select an isolated Jido module, topology ID, timeout, and step callback. Product callers use the defaults owned by Runtime.

| Function | Input | Result and responsibility |
| --- | --- | --- |
| `reconcile/2` | Complete enabled set as `[DerivedActor.t()]`, options | Returns `:ok` only after full preflight, missing-member adds, eager activation, and readiness. It never reads the Store. |
| `observe/2` | One `DerivedActor.t()`, options | Returns the normalized Runtime section from the current target and live member. It catches member exits and never reads checkpoints. |
| `call/3` | Expected `DerivedActor.t()`, trusted `%Jido.Signal{}`, options | Checks exact target definition and initial state, then dispatches. It never adds, activates, or reconciles first. Jido can activate a lazy member as part of dispatch. |
| `status/1` | Options | Returns the normalized root topology status for `Jidoka.status/0`. |

Runtime errors use stable Actor terms. Use `{:actor_pending, id}` when an enabled Actor has no target member, `{:actor_definition_conflict, id}` and `{:actor_initial_state_conflict, id}` for exact-match failures, `{:runtime_members_without_actors, ids}` for unexpected members, `{:invalid_derived_actor, reason}` for a malformed boundary value, and `{:runtime_unavailable, reason}` for a Jido failure that has no more specific Actor result. Preserve the original reason inside the stable wrapper for diagnostics.

### Public Actor View

The final view has this conceptual shape:

| Section | Owner | Values |
| --- | --- | --- |
| Top level | Joined by Actors | `id`, `name`, `description`, `source`, joined `status` |
| `stored` | Actors Store | canonical document, projection version, desired enabled state, desired activation policy |
| `derived` | Actors Lowerer | `jidoka.actor.contract`, schema, and public operation descriptions |
| `runtime` | Runtime | materialized, running, live user state, normalized runtime error |

Raw Jido definitions, Action modules, Ash records, Ash errors, AgentServer PIDs, and checkpoint bytes are not public view fields.

### Joined Status Matrix

| Desired state | Runtime observation | Joined status |
| --- | --- | --- |
| Disabled | No target member | `:saved` |
| Enabled | No target member and no conflict | `:pending` |
| Enabled | Exact target member, no live process | `:dormant` |
| Enabled | Exact target member and live process | `:running` |
| Any | Definition conflict, initial-state conflict, unexpected disabled member, restore error, member error, readiness error, or failed live-state read | `:unavailable` |

Runtime inspection must normalize topology-wide failure into runtime error data for the joined view. `Jidoka.status/0` can still return a topology-level error.

### Rename and Disposition Map

| Current | Final | Disposition |
| --- | --- | --- |
| `Jidoka.Agents` | `Jidoka.Actors` | Rename and remove direct Jido inspection from the context. |
| `Jidoka.Agents.Agent` | `Jidoka.Actors.Actor` | Rename the Ash projection Resource. |
| `Jidoka.Agents.AgentEvent` | `Jidoka.Actors.ActorEvent` | Rename the Ash event Resource and constants. |
| `Jidoka.Agents.Domain` | `Jidoka.Actors.Domain` | Rename the Ash Domain and config entry. |
| `Jidoka.Agents.StoredAgent` | `Jidoka.Actors.StoredActor` | Rename the plain persistence value. |
| `Jidoka.Agents.Lowering` | `Jidoka.Actors.DerivedActor` | Rename and make it the Runtime trust token. |
| `Jidoka.Agents.Lowerer` | `Jidoka.Actors.Lowerer` | Keep as the pure validation and derivation boundary. |
| `Jidoka.Agents.Store` | `Jidoka.Actors.Store` | Keep as the closed Ash transaction boundary. |
| `Jidoka.Agents.Store.Postgres` | `Jidoka.Actors.Store.Postgres` | Keep the PostgreSQL lock contract. |
| `Jidoka.Agents.Store.Sqlite` | `Jidoka.Actors.Store.Sqlite` | Keep the SQLite transaction contract. |
| `Jidoka.Agents.Replay` | `Jidoka.Actors.Replay` | Keep the pure event fold. |
| `Jidoka.Agents.Error` | none | Replace the one fixed wrapper with stable Actor error terms. |
| `Jidoka.Agents.Loader` | `Jidoka.Runtime` | Collapse operation logic into the concrete Runtime boundary. |
| `Jidoka.Agents.Startup` | `Jidoka.Startup` | Move cross-domain startup coordination to the application seam. |
| `Jidoka.Jido` | unchanged | Keep the single Jido instance. |
| `Jidoka.Topology` | unchanged | Keep the root topology definition macro. Runtime owns its use and ID. |

### Public and Durable Rename Map

| Current | Final |
| --- | --- |
| `create_agent/1` | `create_actor/1` |
| `save_agent/1` | `save_actor/1` |
| `start_agent/1` | `start_actor/1` |
| `list_agents/0` | `list_actors/0` |
| `get_agent/1` | `get_actor/1` |
| `rebuild_agent_projection/0` | `rebuild_actor_projection/0` |
| `:agent_not_found` | `:actor_not_found` |
| `agent_saved_but_not_started` | `actor_saved_but_not_materialized` |
| `invalid_agent_document` | `invalid_actor_document` |
| `invalid_agent_projection` | `invalid_actor_projection` |
| `agent_definition_conflict` | `actor_definition_conflict` |
| `agent_initial_state_conflict` | `actor_initial_state_conflict` |
| `jidoka_agents` | `jidoka_actors` |
| `jidoka_agent_events` | `jidoka_actor_events` |
| `jidoka_agents_activation` | `jidoka_actors_activation` |
| `jidoka_agents_enabled_activation_index` | `jidoka_actors_enabled_activation_index` |
| `jidoka_agent_events_event_type_index` | `jidoka_actor_events_event_type_index` |
| `jidoka_agent_events_subject_version_index` | `jidoka_actor_events_subject_version_index` |
| subject type `agent` | subject type `actor` |
| `agent.created` | `actor.created` |
| `agent.started` | `actor.enabled` |
| `jidoka.agent` | `jidoka.actor` |
| `jidoka.agent.contract` | `jidoka.actor.contract` |
| sample signal `agent.greet` | sample signal `actor.greet` |
| `priv/jido/*.json` | `priv/actors/*.json` |
| `/agents?agent=id&panel=definition` | `/actors?actor=id&panel=stored` |
| `AgentWorkbenchLive` | `ActorWorkbenchLive` |
| startup option `load_agents` | `reconcile_runtime` |
| startup callback `agent_load` | `runtime_reconcile` |
| startup stage `:agent_load` | `:runtime_reconcile` |
| audit keys `agent_count`, `enabled_agent_count`, `agent_digest` | `actor_count`, `enabled_actor_count`, `actor_digest` |
| public status key `"agents"` | `"actors"` |
| `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs` | `priv/repo/postgres/migrations/20261004180608_create_jidoka_actor_persistence.exs` |
| `Jidoka.Repo.Postgres.Migrations.CreateJidokaPersistence` | `Jidoka.Repo.Postgres.Migrations.CreateJidokaActorPersistence` |
| `priv/repo/sqlite/migrations/20261006001904_create_jidoka_persistence.exs` | `priv/repo/sqlite/migrations/20261006001904_create_jidoka_actor_persistence.exs` |
| `Jidoka.Repo.Sqlite.Migrations.CreateJidokaPersistence` | `Jidoka.Repo.Sqlite.Migrations.CreateJidokaActorPersistence` |

### System-Wide Impact

- **Persistence:** The Actor event stream remains the durable source. The Actor table remains a rebuildable projection. Only names and boundary types change.
- **Runtime:** The target and checkpoint authorities do not change. Runtime becomes the only Jidoka application boundary to those authorities.
- **Startup:** Endpoint readiness still waits for schema, seeds, and reconciliation. Stage and option names change to Actor and Runtime terms.
- **UI and API parity:** The facade and LiveView use the same joined Actor view and the same call path.
- **Operations:** Backup validation, audit output, schema checks, and test cleanup use Actor table names. Old cutover and backward-write evidence is removed.
- **Agent-native access:** No new MCP or tool surface is added. Future transports can use the same primitive facade operations and joined context.

### Risks and Mitigations

- **Risk:** A large rename can hide a behavior regression. **Mitigation:** Add characterization tests before file moves. Keep behavior assertions through the rename.
- **Risk:** A DerivedActor can become a weak marker because Elixir callers can construct a struct directly. **Mitigation:** Mark the type opaque, expose no general constructor, keep Lowerer as the normal constructor, and validate all structural invariants at Store and Runtime entry. Treat it as an application boundary, not an authorization token.
- **Risk:** Runtime inspection can race with process exit. **Mitigation:** Catch exits, normalize the observation, and prove list and get do not crash.
- **Risk:** Same-version base migration edits do not update an existing database. **Mitigation:** Use fresh test partitions and document the mandatory local reset. Do not imply automatic recovery.
- **Risk:** A broad source rename can change upstream Jido terms. **Mitigation:** Use focused source gates. Allow Jido Agent terms only where the value is owned by Jido.
- **Risk:** Runtime can grow into another mixed context. **Mitigation:** Keep one module now, but forbid JSON, Action resolution, Store access, persistence, and implicit reconcile during call. Split only after a new independent contract appears.

### Assumptions

- Old local Jidoka data has no release compatibility value and can be discarded.
- No external client depends on the current Agent-named facade or `/agents` route.
- `Jido.Topology.Runtime` keeps the current additive target and checkpoint behavior during this refactor.
- The historical Ash migration plan remains in `docs/plans` as a record. Active documentation will name the final Actor schema.

### Sequencing

1. Freeze current behavior with characterization tests.
2. Complete the clean Actor rename, including the base schemas.
3. Make DerivedActor the strict Stored-to-Runtime trust token.
4. Collapse Loader into Runtime and route all Jido inspection through it.
5. Rebuild the public facade, startup seam, and joined Actor view.
6. Rename and simplify the workbench.
7. Remove compatibility code and qualify both fresh storage targets.

## Implementation Units

### U1. Add Boundary Characterization Tests

- **Goal:** Freeze the current behavioral contracts before namespace and ownership moves.
- **Requirements:** R8-R22, R29-R31.
- **Dependencies:** None.
- **Files:** `test/jidoka/agents_test.exs`, `test/jidoka/agents/loader_test.exs`, `test/jidoka/agents/lowerer_test.exs`, `test/jidoka/agents/store_contract_test.exs`, `test/jidoka/topology_test.exs`.
- **Approach:** Extend existing tests only. Prove the current result and failure behavior without introducing Actor names or new implementation modules in this unit.
- **Test scenarios:** Exact member reconcile keeps target revision and PID. All enabled documents lower before target mutation. A later conflict in a multi-Actor target prevents every earlier add. A process exit during state inspection does not crash list or get. A partial reconcile retry does not append another start event. Eager and lazy members keep their different activation behavior. Stored initial state stays unchanged after checkpoint restore and calls.
- **Verification:** The current Agent implementation passes the added tests before any rename starts.

### U2. Perform the Clean Actor and Schema Rename

- **Goal:** Replace the current product vocabulary and fresh-install schema without compatibility code.
- **Requirements:** R1-R4, R8-R10, R32-R44.
- **Dependencies:** U1.
- **Files:** `lib/jidoka/agents.ex`, `lib/jidoka/agents/`, `config/config.exs`, `config/test.exs`, `lib/jidoka/seeds.ex`, `priv/jido/`, `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs`, `priv/repo/postgres/resource_snapshots/`, `priv/repo/sqlite/migrations/20261006001904_create_jidoka_persistence.exs`, `priv/repo/sqlite/resource_snapshots/`, `lib/jidoka/release/`, `test/support/`, `test/jidoka/agents*`, `test/jidoka/storage/`, `test/jidoka/release/`.
- **Approach:** Move source and tests to `actors` paths. Rename Resources, Domain, stored value, Store, backend modules, Replay, event constants, document types, seed helpers, sample signal types, table names, indexes, constraints, audit keys, public status keys, startup options, and stage tags. Rename the two existing base migration files and modules while keeping their timestamps. Replace old snapshots with final Actor snapshots. Remove `jidoka_library_actions` from the SQLite base. Use stable Actor error terms instead of `Jidoka.Agents.Error`.
- **Test scenarios:** Fresh Server and Desktop migrations create only final table names. Save and concurrent start produce `actor.created` and one `actor.enabled`. Replay rebuilds Actor intent. Ash Resources and the selected Repo match on both targets. Backup and audit use Actor names.
- **Verification:** Actor persistence tests pass against fresh databases. Migration drift checks produce no new migration. Focused source search finds no old product schema or namespace in active code and tests.

### U3. Make DerivedActor the Strict Trust Boundary

- **Goal:** Make Stored to Derived transformation complete before storage or runtime effects.
- **Requirements:** R6-R13, R15-R16, R23-R26.
- **Dependencies:** U2.
- **Files:** `lib/jidoka/actors/derived_actor.ex`, `lib/jidoka/actors/lowerer.ex`, `lib/jidoka/actors/stored_actor.ex`, `lib/jidoka/actors/store.ex`, `lib/jidoka/actors/replay.ex`, `lib/jidoka/library.ex`, `test/jidoka/actors/lowerer_test.exs`, `test/jidoka/actors/actor_test.exs`, `test/jidoka/actors/store_contract_test.exs`, `test/jidoka/actors/replay_test.exs`.
- **Approach:** Rename `Lowering` to `DerivedActor`. Move public contract and operation derivation into Lowerer. Include the trusted Jido definition, wrapped initial state, enabled intent, and activation policy in the internal struct. Use disabled and lazy defaults for a new document. Re-derive a StoredActor with its saved intent. Mark the type opaque, expose no general map constructor, and add structural invariant checks that do not parse JSON or resolve Actions again. Make Store save and import accept valid DerivedActor values only. Keep Replay responsible for validating event data through Lowerer before rebuilding StoredActor values.
- **Test scenarios:** Raw maps and malformed hand-built DerivedActor structs cannot enter Store or Runtime functions. Unknown Actions, unsupported schema, non-JSON values, invalid defaults, and Action state mismatches fail before Store or Runtime effects. A StoredActor derives the same Jido definition and initial state after a JSON round trip. The public derived contract contains no module, PID, or Jido struct.
- **Verification:** Lowerer tests prove the complete boundary. Store tests prove no raw document or Ash value escapes it.

### U4. Introduce the Concrete Runtime Boundary

- **Goal:** Put all Jido topology and AgentServer operations behind one module and delete Loader.
- **Requirements:** R5, R14-R22, R28-R29.
- **Dependencies:** U3.
- **Files:** `lib/jidoka/runtime.ex`, `lib/jidoka/actors/loader.ex`, `lib/jidoka/topology.ex`, `lib/jidoka/jido.ex`, `test/jidoka/runtime_test.exs`, `test/jidoka/agents/loader_test.exs`, `test/jidoka/topology_test.exs`, `test/jidoka/ai_persistence_compatibility_test.exs`.
- **Approach:** Move Loader reconciliation into the stateless `Jidoka.Runtime` module. Implement only `reconcile/2`, `observe/2`, `call/3`, and `status/1`. Add default root Jido and topology identity, readiness, stable error normalization, exact DerivedActor call checks, trusted Signal dispatch, and current member observation. Preflight every existing member before adding any missing member. Re-read and accept an exact target after a concurrent duplicate add. Keep test options for isolated topology IDs. Delete Loader instead of retaining a forwarding wrapper. Keep the generic AI persistence test as an upstream Jido integration test; product Actor tests must use Runtime.
- **Test scenarios:** Runtime rejects raw documents and malformed DerivedActor structs. Exact target entries are accepted. A later unexpected, stale-definition, or initial-state conflict prevents all adds. Eager Actors run and lazy Actors stay dormant. Reconcile is repeatable after target update, duplicate add, and activation failures. Calls return the specified pending and conflict errors for absent or stale targets without reconcile or dispatch. Runtime observation returns current state and survives member exit. Jido restores the checkpoint on the next lazy call.
- **Verification:** Application source calls to `Jido.Topology.Runtime` and `Jido.AgentServer` exist only in `lib/jidoka/runtime.ex`, apart from the infrastructure macro modules and explicit upstream integration tests.

### U5. Rewire Actors, Facade, and Startup

- **Goal:** Use the new boundaries for all product operations and return the explicit three-view contract.
- **Requirements:** R4, R21-R35.
- **Dependencies:** U4.
- **Files:** `lib/jidoka/actors.ex`, `lib/jidoka.ex`, `lib/jidoka/startup.ex`, `lib/jidoka/agents/startup.ex`, `lib/jidoka/application.ex`, `config/test.exs`, `test/jidoka/actors_test.exs`, `test/jidoka/application_test.exs`, `test/jidoka/seeds_test.exs`.
- **Approach:** Move route selection, input normalization, Signal construction, enabled-spec derivation, and Stored/Derived/Runtime joining into Actors. Delegate reconcile, call, status, and observation to Runtime. Rename the facade without aliases. Move the startup gate to `Jidoka.Startup` and keep schema, seed, reconcile, endpoint order. Use the status matrix without persisting observed values.
- **Test scenarios:** Save, start, create, list, get, call, projection rebuild, and status use final APIs. A failed reconcile returns `actor_saved_but_not_materialized` and remains recoverable. Joined views place desired state only under Stored and live state only under Runtime. `:pending`, `:dormant`, `:running`, and `:unavailable` come from the specified conditions. Calls never cause reconcile. Startup stops before the endpoint on schema, seed, derivation, or reconcile failure.
- **Verification:** Public tests use only Actor facade names. No product caller reaches Store, Ash, Jido topology, or AgentServer directly.

### U6. Rename and Simplify the Actor Workbench

- **Goal:** Make the UI a direct client of the final Actor view and remove old route vocabulary.
- **Requirements:** R23-R26, R32-R37.
- **Dependencies:** U5.
- **Files:** `lib/jidoka_web/router.ex`, `lib/jidoka_web/components/layouts.ex`, `lib/jidoka_web/live/agent_workbench_live.ex`, `lib/jidoka_web/live/agent_workbench_live.html.heex`, `lib/jidoka_web/live/agent_workbench_live/components.ex`, `test/jidoka_web/live/agent_workbench_live_test.exs`, `README.md`.
- **Approach:** Move the LiveView files and modules to `actor_workbench_live`. Replace the route, query key, panel slug, DOM IDs, labels, and copy. Read Stored, Derived, and Runtime sections from the public Actor view. Remove local reconstruction of desired and observed state. Keep the create convenience action, but label it as validate, save, and start.
- **Test scenarios:** `/actors` loads and `/agents` is absent. Create, select, inspect, call, and post-call refresh use Actor IDs and copy. Stored shows document and desired state. Derived shows the public contract. Runtime shows only observation. Highlighted JSON and Markdown output still render.
- **Verification:** LiveView tests pass with no direct Store, Ash, Runtime internals, or Jido calls in web code.

### U7. Remove Compatibility Material and Qualify Both Targets

- **Goal:** Leave one clean unreleased design and complete operational evidence for fresh Server and Desktop databases.
- **Requirements:** R38-R44.
- **Dependencies:** U2-U6.
- **Files:** `test/support/pre_ash_fixture.ex`, `test/support/legacy_ecto_schema.ex`, `test/jidoka/storage/postgres_upgrade_test.exs`, `test/jidoka/storage/schema_compatibility_test.exs`, `test/jidoka/storage/sqlite_lifecycle_test.exs`, `lib/jidoka/release/`, `docs/operations/storage.md`, `README.md`, `AGENTS.md`.
- **Approach:** Delete backward-write and old-catalog fixtures. Replace schema compatibility coverage with a final Actor schema contract. Seed SQLite lifecycle rows through a small final-schema fixture or direct test SQL instead of a pre-Ash schema. Remove old Server cutover and rollback claims. Document fresh database setup, reset requirement, Actor audit fields, and the Stored to Derived to Runtime authority model.
- **Test scenarios:** Fresh Server schema contract, fresh Desktop lifecycle, live WAL backup, restore, migration failure restore, audit continuity, and schema check use Actor names. Old tables are absent. Validation rejects an old Agent-table backup. Both full suites pass with isolated fresh test storage.
- **Verification:** Documentation and release tests describe only the final schema. The two-target verification matrix and source gates pass.

## Verification Contract

Run all commands from `jidoka/`. Use a fresh test partition because the base migration version stays unchanged.

| Gate | Command | Required result |
| --- | --- | --- |
| Format | `mix format --check-formatted` | No formatting change. |
| Server compile | `MIX_TARGET=server MIX_ENV=test MIX_TEST_PARTITION=_actor_runtime mix compile --warnings-as-errors` | Compilation succeeds with no warning. |
| Server suite | `MIX_TARGET=server MIX_ENV=test MIX_TEST_PARTITION=_actor_runtime mix test` | Full Server suite passes on the fresh Actor schema. |
| Desktop compile | `MIX_TARGET=desktop MIX_ENV=test MIX_TEST_PARTITION=_actor_runtime mix compile --warnings-as-errors` | Compilation succeeds with no warning. |
| Desktop suite | `MIX_TARGET=desktop MIX_ENV=test MIX_TEST_PARTITION=_actor_runtime mix test` | Full Desktop suite passes on the fresh Actor schema. |
| Server migration drift | `MIX_TARGET=server mix ash_postgres.generate_migrations --check --domains Jidoka.Actors.Domain,Jidoka.Storage --snapshot-path priv/repo/postgres/resource_snapshots --migration-path priv/repo/postgres/migrations` | No new migration or snapshot drift. |
| Desktop migration drift | `MIX_TARGET=desktop mix ash_sqlite.generate_migrations --check --domains Jidoka.Actors.Domain,Jidoka.Storage --snapshot-path priv/repo/sqlite/resource_snapshots --migration-path priv/repo/sqlite/migrations` | No new migration or snapshot drift. |
| Old product vocabulary | `rg 'Jidoka\.Agents|jidoka_agents|jidoka_agent_events|jidoka\.agent|agent\.(created|started)|/agents' lib config priv test README.md docs/operations/storage.md AGENTS.md` | No obsolete product match. Review any Jido-owned false positive. |
| Runtime ownership | `rg 'Jido\.Topology\.Runtime|Jido\.AgentServer' lib` | Direct calls exist only in `lib/jidoka/runtime.ex`; macro or type references are reviewed separately. |
| Diff integrity | `git diff --check` | No whitespace error. |
| Project gate | `MIX_TEST_PARTITION=_actor_runtime mix precommit` | Default Server precommit passes after the targeted matrices. |

Manual QA must start a fresh development database, open `/actors`, create the sample Actor, inspect all three panels, call one operation, confirm Runtime state refresh, restart the server, and confirm checkpoint-backed state continues.

## Definition of Done

### Global Completion

- All Requirements have implementation and test evidence.
- All acceptance examples pass on the applicable target.
- The Actor namespace and schema rename is complete with no compatibility layer.
- Stored, Derived, and Runtime ownership is visible in code, API results, UI, and documentation.
- Runtime is the only application boundary to Jido topology and AgentServer operations.
- Server and Desktop pass the same Actor lifecycle and Runtime contracts.
- Historical migration compatibility code and abandoned intermediate wrappers are absent from the final diff.
- No generated migration beyond the renamed base migrations remains.

### Unit Completion

| Unit | Done signal |
| --- | --- |
| U1 | Current behavior passes the added boundary characterization tests before moves. |
| U2 | Active product code, schema, events, seeds, release support, and tests use Actor names on fresh databases. |
| U3 | DerivedActor is the only trusted value passed from product documents to Store and Runtime. |
| U4 | One Runtime module owns reconcile, activation, calls, status, and live inspection. Loader is absent. |
| U5 | Final facade and startup use the new boundaries and return the explicit three-view Actor contract. |
| U6 | `/actors` is the only workbench route and the UI renders the public view without its own runtime model. |
| U7 | Compatibility material is removed and both storage-target qualification suites pass. |

## Appendix

### Repository Evidence

- `lib/jidoka/agents.ex` currently combines persistence, derivation, runtime calls, live state, and presentation joining.
- `lib/jidoka/agents/loader.ex` contains the exact-member, conflict, eager, lazy, and retry behavior that moves to Runtime.
- `lib/jidoka/agents/lowerer.ex` is already the hardened JSON-to-Jido trust boundary and should remain a separate pure module.
- `lib/jidoka/agents/store.ex` is already the closed Ash transaction boundary and should remain separate from Runtime.
- `lib/jidoka/agents/replay.ex` is already a pure event fold and should remain separate from Store effects.
- `lib/jidoka/agents/error.ex` contains only one fixed storage error and does not justify a final module.
- `lib/jidoka_web/live/agent_workbench_live.ex` currently reconstructs the three views and places desired values in its Runtime map.
- `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs` and `priv/repo/sqlite/migrations/20261006001904_create_jidoka_persistence.exs` are the current base schema anchors. U2 renames them in place while keeping their timestamps.
- `priv/repo/sqlite/migrations/20261006001904_create_jidoka_persistence.exs` contains an unowned `jidoka_library_actions` table.
- `../jido/lib/jido/topology/runtime.ex` defines the required call, add, activation, readiness, target, status, and member lookup operations.
- `../jidoka_v3/apps/jidoka_session/lib/jidoka/session/store.ex` is prior art for a closed product Store.
- `../jidoka_v3/apps/jidoka/lib/jidoka/runtime.ex` is prior art for an application-owned runtime boundary.
- `docs/plans/2026-10-05-001-refactor-ash-dual-storage-plan.md` defines the compile-selected Server and Desktop storage design. Its compatibility requirements are superseded by KTD4.

### Research Notes

- No `CONCEPTS.md` or `docs/solutions/` corpus exists in this repository.
- External research was not needed. The change is governed by current local contracts and the checked-out Jido runtime.
