---
title: Actor Definition Versioning and Runtime Hibernation - Plan
type: feat
date: 2026-10-06
deepened: 2026-10-06
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: ce-plan-bootstrap
execution: code
---

# Actor Definition Versioning and Runtime Hibernation - Plan

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Add durable Actor definition versions, history, restore, and state-transition policies in Jidoka. Add topology-owned Hibernate and Thaw operations in Jido without turning runtime lifecycle into Actor events.
- **Authority order:** This plan, the `AGENTS.md` files in the folder and both repositories, the Actor boundaries in `docs/plans/2026-10-06-001-refactor-actor-runtime-boundaries-plan.md`, current Jidoka event replay behavior, and current Jido topology and persistence contracts.
- **Execution profile:** Deep feature work across the separate `jido` and `jidoka` repositories. Keep commits and verification separate for each repository. Implement and verify the lower-level Jido contracts before the Jidoka integration.
- **Stop conditions:** Stop if Jidoka must read or write checkpoint bytes. Stop if Hibernate, Thaw, or automatic thaw requires an Actor event. Stop if a reset can make an Actor available before checkpoint preparation completes. Stop if definition version becomes the concurrency token. Stop if implementation needs an upgrade migration, an old field alias, or a compatibility event format.
- **Tail ownership:** Implementation owns Jido topology and persistence contracts, Jidoka Actor events and projections, both fresh-install schemas, public APIs, Workbench updates, tests, and current documentation. It does not own executable state migration, a history browser, restore controls in the Workbench, durable hibernation intent, or old database support.

## Product Contract

### Summary

Jidoka will give each canonical Actor document a durable definition version. The Actor event stream remains the source of history. A restore copies one historical document into a new head version. It never rewinds the stream.

Definition changes can preserve compatible saved state or reset saved state to the new initial state. Reset uses a durable pending workflow because the Actor Store and Jido checkpoint store do not share one transaction.

Hibernate and Thaw remain runtime commands. A hibernated Actor stays enabled and stays in the accepted topology target. Jido checkpoints and stops its process. Thaw or a call restores the process. These operations do not change Actor stream or definition versions.

### Problem Frame

The current Actor projection has one generic `version` field. It is the event-stream sequence, so create, revise, enable, disable, and archive all change it. It cannot also identify a definition revision.

The current `actor.revised` event can change both the canonical document and activation policy. This mixes definition history with deployment intent. It also gives no safe protocol for deciding what happens to saved state after a definition changes.

Jido already supports AgentServer hibernation, checkpoint restore, and automatic activation on call. Direct AgentServer hibernation is not safe for a topology member. The topology Controller would retain stale selection and child state. Jido must own the full topology transition.

### Actors

- A1. **Actor author:** Revises or restores a definition and selects how existing saved state crosses that boundary.
- A2. **Jidoka client:** Reads current and historical definition versions and uses transport-neutral Actor commands.
- A3. **Runtime operator:** Hibernates or thaws an enabled Actor without changing durable Actor intent.
- A4. **Desktop user:** Uses the same contracts with SQLite and the local Jido persistence store.
- A5. **Server operator:** Uses the same contracts with PostgreSQL and the shared Jido persistence store.
- A6. **Jido topology runtime:** Owns member selection, checkpoint access, process stop and start, repair, and automatic thaw.

### Requirements

**Version model and history**

- R1. The Actor projection and public Stored view must use `stream_version` for the event-stream sequence and `definition_version` for the canonical document sequence.
- R2. `expected_stream_version` must be the optimistic concurrency token for Actor commands. `definition_version` must only select or identify definition history.
- R3. The document field `"version"`, Actor event `event_version`, Jido Agent `vsn`, and Jido checkpoint format and revision must remain separate from both Actor version values.
- R4. `actor.created` must create stream version 1 and definition version 1.
- R5. Only a canonical document revision or restore may increase `definition_version`. Every accepted Actor event must increase `stream_version` by one.
- R6. Definition history must come from accepted `actor.created` and `actor.revised` events. It must return plain transport-neutral values, not Ash records or raw event Resources.
- R7. Each history entry must include its definition version, event stream version, canonical document, creation time, state policy when applicable, and optional restored-from definition version.
- R8. Replay must validate continuous stream versions and continuous definition versions. It must reject malformed, repeated, or skipped definition versions.

**Definition commands and state policy**

- R9. A definition revision or restore must require a disabled Actor with no active topology member.
- R10. A normal revision with an unchanged canonical document must not append an event or reset saved state.
- R11. Restoring a historical version must append a new `actor.revised` event and create the next head definition version. It must preserve the current activation policy.
- R12. Restoring the current head must be a no-op after `expected_stream_version` is checked under the Actor writer lock. Restoring a missing version must fail without a write.
- R13. Revision and restore must support `:preserve` and `:reset`. Any `:migrate` request must return a stable unsupported-policy error.
- R14. `:preserve` must ask Jido to validate saved state against the candidate definition before the revision event commits. Missing saved state is valid.
- R15. A failed preserve validation or checkpoint read must leave the Actor event stream and projection unchanged.
- R16. `:reset` must first append the new definition as `:reset_pending`, then ask Jido to replace the inactive checkpoint with the candidate definition and initial state, and then append `actor.definition_prepared` to mark the definition ready.
- R17. While reset is pending, enable, call, revise, restore, activation change, and archive must fail closed. Reads, history, projection rebuild, idempotent disable, and a same-candidate reset retry remain valid. The retry must use the pending projection's current `stream_version`. A different candidate or policy must return a stable conflict.
- R18. Checkpoint reset and completion must be idempotent. A failure after either step must be safe to retry.
- R19. Activation-only changes must require a disabled, ready Actor and use `actor.activation_changed`. They must increase only `stream_version` and must not create a definition-history entry.

**Runtime Hibernate and Thaw**

- R20. Hibernate and Thaw must be Jidoka commands over topology-owned Jido operations. Jidoka must not stop or start a topology AgentServer directly.
- R21. Hibernate must require an enabled Actor with an exact accepted topology target. The Actor must remain enabled and remain in that target.
- R22. Hibernate must wait for an admitted turn to finish, checkpoint the last committed state, stop the process, clean up the correct local or placed-member child path, and update Controller state before it reports success.
- R23. An enabled dormant Actor may enter hibernated state without first starting a process. Repeated Hibernate must be idempotent.
- R24. Thaw must use one Controller transition that keeps the hibernated marker until activation and readiness succeed. A definite failure must keep the Actor hibernated with an error. An indeterminate result must report unavailable until observation resolves it. Repeated Thaw of a running Actor must be idempotent.
- R25. A call to a hibernated Actor must automatically thaw it through the Jido Gateway before Signal dispatch. A failed or indeterminate thaw must not dispatch the Signal.
- R26. Hibernate, Thaw, and automatic thaw must not append Actor events or change either Actor version.
- R27. Disable must remain separate. It must remove topology availability, clear any runtime hibernation marker, preserve the saved checkpoint, and reject calls.
- R28. Runtime observation must distinguish `:absent`, `:dormant`, `:hibernated`, `:running`, and `:unavailable`. The joined Actor status must report `:hibernated` when that runtime state applies.
- R29. Hibernation must be volatile. Ordinary repair, eager reconciliation, and unrelated Actor changes in the same Controller lifetime must not wake a hibernated member. Only explicit Thaw and Gateway call activation may clear the marker. A Controller or application restart may lose the marker and apply normal lazy or eager activation.
- R30. Hibernate timeout or persistence uncertainty must return a tagged indeterminate error. The caller must not receive a definite failure while a late stop can still occur.
- R31. Before checkpointing, Jido must require an idle Controller and compute the transitive reverse dependency set. It must reject Hibernate with sorted blocking keys when any dependent is selected, starting, or ready.

**Public API, UI, storage, and operations**

- R32. `Jidoka.Actors` and the `Jidoka` facade must expose definition revision, definition history, restore, activation change, Hibernate, and Thaw without exposing Store, Ash, topology, persistence, or AgentServer values.
- R33. Facade commands must use option-bearing arities for `expected_stream_version`, state policy, and bounded runtime timeouts.
- R34. The Workbench Stored view must show `stream_version`, `definition_version`, and definition readiness. It must not add history or restore controls in this change.
- R35. The Workbench Runtime view must show Hibernate or Thaw controls only when the selected Actor state permits the action. It must refetch the selected Actor after each action.
- R36. PostgreSQL and SQLite projection schemas, Ash snapshots, release checks, audit comparisons, fixtures, and support schemas must use the final version and definition-readiness fields. Both databases must constrain positive version values, accepted definition statuses, and reset-pending rows to disabled Actors.
- R37. The two existing base migrations must be edited in place. No upgrade migration or compatibility column may be added.
- R38. Documentation must define every version value and state that old Jidoka databases must be reset.

### Key Flows

- F1. **Revise and preserve state**
  - **Trigger:** A1 revises a disabled Actor with `state_policy: :preserve`.
  - **Steps:** Actors lowers the candidate. Runtime confirms that the member is inactive. Jido loads saved state and validates it against the candidate. Store appends one revised event and updates the projection.
  - **Outcome:** Both version values advance once. The saved state remains unchanged and the definition is ready.
  - **Covered by:** R1-R5, R9-R10, R13-R15.

- F2. **Revise and reset state**
  - **Trigger:** A1 revises a disabled Actor with `state_policy: :reset`.
  - **Steps:** Store appends the revised event and marks the new definition reset-pending. Jido replaces the inactive checkpoint with the candidate initial state. Store appends `actor.definition_prepared` and clears pending state.
  - **Outcome:** `definition_version` advances once. `stream_version` advances for both accepted events. Partial failure leaves a disabled, unavailable, retryable pending definition.
  - **Covered by:** R9-R10, R13, R16-R18.

- F3. **Restore a historical definition**
  - **Trigger:** A1 selects an earlier definition version and a state policy.
  - **Steps:** Store reads the matching definition event. Actors lowers the historical document with current activation intent. The normal revision flow appends a new head and records `restored_from_definition_version`.
  - **Outcome:** History remains append-only. Neither counter moves backward.
  - **Covered by:** R6-R8, R11-R13, R16-R18.

- F4. **Hibernate an Actor**
  - **Trigger:** A3 hibernates an enabled Actor.
  - **Steps:** Jidoka validates stored intent and exact topology identity. Jido waits for idle state, checkpoints, stops the process, removes its stopped child specification, updates selection and readiness, and records an in-memory hibernated marker.
  - **Outcome:** The target remains accepted. Runtime reports hibernated. Stored intent and both Actor versions stay unchanged.
  - **Covered by:** R20-R23, R26, R28, R30-R31.

- F5. **Thaw or call a hibernated Actor**
  - **Trigger:** A3 explicitly thaws the Actor, or A2 calls one of its routes.
  - **Steps:** Jido clears hibernation, activates through the normal dependency path, restores the checkpoint, waits for readiness, and then dispatches the Signal when the trigger was a call.
  - **Outcome:** Runtime reports running and keeps the last committed state. No Actor event is appended.
  - **Covered by:** R24-R26, R28.

- F6. **Disable or restart**
  - **Trigger:** A2 disables an Actor, or the topology Controller restarts.
  - **Steps:** Disable commits durable intent and removes the member and marker. Controller restart rebuilds runtime selection without a durable hibernation marker. Jidoka reconciliation applies normal activation policy.
  - **Outcome:** Disable rejects calls. Restart keeps checkpoint state but can change hibernated to dormant or running according to activation policy.
  - **Covered by:** R27-R29.

### Acceptance Examples

- AE1. **Version values stay independent**
  - **Given:** A created Actor has both version values at 1.
  - **When:** it is enabled, disabled, and then revised.
  - **Then:** stream version is 4 and definition version is 2. The document `"version"` and Jido Agent `vsn` are unchanged.

- AE2. **Restore creates a new head**
  - **Given:** current definition version is 3.
  - **When:** the client restores definition version 1.
  - **Then:** the restored document becomes definition version 4 and its history entry records `restored_from_definition_version: 1`.

- AE3. **Preserve fails before durable change**
  - **Given:** saved state does not satisfy the candidate state schema.
  - **When:** the client revises with `state_policy: :preserve`.
  - **Then:** Jido returns a compatibility error. No Actor event or projection change exists.

- AE4. **Reset failure is recoverable**
  - **Given:** `actor.revised` committed and checkpoint replacement failed.
  - **When:** get, enable, call, or a retry runs.
  - **Then:** get reports reset-pending. Enable and call reject. A same-candidate retry completes preparation without another definition version.

- AE5. **Activation does not create a definition version**
  - **Given:** a disabled lazy Actor has definition version 2.
  - **When:** activation changes to eager.
  - **Then:** one `actor.activation_changed` event advances stream version. Definition version stays 2.

- AE6. **Hibernate keeps durable intent**
  - **Given:** an enabled running Actor has committed state.
  - **When:** Hibernate succeeds.
  - **Then:** its PID stops, its accepted target remains, runtime reports hibernated, and no Actor event or version change occurs.

- AE7. **Call automatically thaws**
  - **Given:** an Actor is hibernated.
  - **When:** a client calls a declared route.
  - **Then:** Jido restores the checkpoint, makes the member ready, and dispatches the Signal once.

- AE8. **Runtime restart does not create durable hibernation**
  - **Given:** an eager Actor is hibernated.
  - **When:** its Controller restarts and Jidoka reconciles.
  - **Then:** the in-memory marker is gone and eager activation can start the Actor from its checkpoint.

### Success Criteria

- Actor APIs and views use `stream_version`, `definition_version`, and `expected_stream_version` without a generic public Actor `version`.
- Definition history and projection rebuild agree after create, activation changes, enable, disable, revise, reset completion, restore, and archive events.
- Preserve cannot commit an incompatible definition. Reset cannot make a pending definition available.
- Hibernate and Thaw work through Jido topology ownership. Direct topology-member AgentServer control does not enter Jidoka.
- A hibernated member stays in the target and stays stopped through ordinary repair in the same Controller lifetime.
- Explicit Thaw and call-driven automatic thaw restore the last committed state.
- Jidoka never reads or writes checkpoint bytes.
- Server and Desktop pass the same Actor, persistence, replay, runtime, schema, audit, and LiveView behavior.
- The implementation leaves no compatibility column, upgrade migration, old option name, or abandoned experimental code.

### Scope Boundaries

**Now**

- Durable Actor definition versions and history.
- Restore-as-new-head behavior.
- Preserve and reset state policies.
- Separate activation-change events.
- Topology-owned Hibernate, Thaw, and automatic thaw.
- Public context and facade parity.
- Current definition and runtime lifecycle controls in the Workbench.

**Deferred**

- Executable `:migrate` state transformations.
- A definition history browser, diff view, or restore control in the Workbench.
- HTTP, DASP, MCP, or other transport endpoints for these commands.
- Durable hibernation schedules or hibernation intent after Controller restart.
- Definition retention, compaction, or event archival policy.

**Not supported**

- Rewinding an Actor event stream.
- Treating definition version as a write concurrency token.
- Reading or editing Jido checkpoint bytes from Jidoka.
- Opening an old Jidoka database without reset.

## Planning Contract

### Key Technical Decisions

- KTD1. **Use two explicit Actor version names.** Rename the projection and public field `version` to `stream_version`. Add `definition_version`. Rename command options to `expected_stream_version`. Event `subject_version` remains the stored stream sequence. This removes ambiguity without changing the document or Jido version systems. Governs R1-R5.

- KTD2. **Keep definition history in the Actor event stream.** (session-settled: user-approved — chosen over a second history table: the existing events already contain complete canonical documents and are the durable Actor authority.) Query only created and revised events and convert them to plain history values at the Store boundary. Governs R6-R8.

- KTD3. **Restore by appending a new head.** (session-settled: user-approved — chosen over rewinding or reusing an old version number: append-only history keeps replay and optimistic concurrency deterministic.) Record the source version as provenance on the new revised event. Governs R11-R12.

- KTD4. **Support preserve and reset only.** (session-settled: user-approved — chosen over adding executable migration functions now: migration requires a separate trusted-code and failure contract.) Reject `:migrate` through the public policy validator. Governs R13-R18.

- KTD5. **Separate activation from definition revision.** Add `actor.activation_changed` and a `set_actor_activation` command. Remove activation changes from revise options. Create can still set the initial activation. Restore keeps current activation. This makes every revised event one definition-history entry. Governs R5, R7, R11, R19.

- KTD6. **Use a durable reset saga with one complete command fence.** Store `definition_status: :reset_pending` in the projection after the revised event. Jido then replaces the inactive checkpoint. `actor.definition_prepared` names the pending definition version and clears it under the Actor writer lock at the current next stream version. Pending-state handling runs before unchanged-document and current-head no-op checks. Only an identical document with `:reset` and the current pending `expected_stream_version` may resume. All other write commands are fenced by R17. The completion is durable definition workflow state, not an observation of process lifecycle. Governs R16-R18.

- KTD7. **Validate preserve before the revised event.** The Actor must already be disabled and absent from Runtime, so its saved checkpoint cannot change. Jido validates the saved state against the candidate definition without returning state bytes to Jidoka. A read or validation failure leaves the Actor unchanged. Governs R9, R14-R15.

- KTD8. **Make Jido own serialized checkpoint preparation.** Route preparation through the topology Controller. Jidoka supplies the logical member key plus neutral source and candidate Agent definitions. Jido derives the physical Agent ID, namespace, partition, and checkpoint owner through the same Plan path as activation. It verifies that no accepted target, selected or ready state, repair task, stopped child, or live owned process can write the checkpoint. The caller must not supply a physical ID, checkpoint revision, partition, or checkpoint bytes. Preparation does not start an AgentServer, Plugin, topology member, or Action. Preserve validates the loaded state in the candidate Agent value. Reset uses compare-and-swap at the next revision. An exact saved candidate and initial state is an idempotent success without another revision. Apply the same equality rule to RuntimeCheckpoint fallback. Do not call `delete_agent/4`, because deletion creates a tombstone. Same-module replacement is the only supported definition preparation in this change. Governs R14-R18.

- KTD9. **Make Jido topology own Hibernate and Thaw.** (session-settled: user-approved — chosen over Actor events or direct AgentServer control: hibernation is runtime state and the topology owns member process lifecycle.) The Controller coordinates checkpointing, local or placed-member cleanup, selection, readiness, repair, and activation. The contract supports placed members through bounded Controller ownership checks and remote calls. Jidoka calls only `Jido.Topology.Runtime` through `Jidoka.Runtime`. Governs R20-R27.

- KTD10. **Track hibernation only in Controller memory and distinguish activation intent.** (session-settled: user-approved — chosen over durable Actor intent: Hibernate and Thaw must not enter the Actor event stream.) Add a `hibernated` key set to Controller state. Ordinary repair and eager reconciliation use an ensure intent that respects this set. Explicit Thaw and Gateway call activation use intents that can clear it. The Controller makes the choice atomically; Jidoka must not read status and then activate. Thaw keeps the marker until readiness succeeds. Controller restart may degrade hibernated to dormant. Governs R23-R29.

- KTD11. **Expose an explicit Runtime lifecycle value.** Add `runtime.lifecycle` with `:absent`, `:dormant`, `:hibernated`, `:running`, or `:unavailable`. Keep stored desired intent separate. Add `:hibernated` to the joined status matrix. Governs R28-R29.

- KTD12. **Keep public action parity.** Add all commands to `Jidoka.Actors` and the transport-neutral `Jidoka` facade before the Workbench uses them. History and restore remain API capabilities even though their Workbench controls are deferred. Governs R32-R35.

- KTD13. **Edit clean base schemas in place.** (session-settled: user-directed — chosen over an upgrade migration: Jidoka is unreleased and current databases can be reset.) Rename the projection column and add definition workflow fields in both base migrations and both Ash snapshots. Governs R36-R38.

### High-Level Technical Design

Paths in this plan are relative to the named repository root.

```mermaid
flowchart LR
  Edge[Jidoka facade and Workbench]
  Actors[Jidoka.Actors]
  Store[Actors.Store and event stream]
  Runtime[Jidoka.Runtime]
  Topology[Jido.Topology.Runtime and Controller]
  Checkpoint[Jido persistence or RuntimeCheckpoint]

  Edge --> Actors
  Actors --> Store
  Actors --> Runtime
  Runtime --> Topology
  Topology --> Checkpoint

  Store -. definition intent and history .-> Actors
  Checkpoint -. opaque saved Agent state .-> Topology
```

The reset flow is a saga. The Actor stays disabled for the complete flow.

```mermaid
sequenceDiagram
  participant Client
  participant Actors as Jidoka.Actors
  participant Store as Actors.Store
  participant Runtime as Jidoka.Runtime
  participant Jido as Jido topology persistence

  Client->>Actors: revise_actor(id, document, state_policy: :reset)
  Actors->>Store: append actor.revised
  Store-->>Actors: reset_pending, new definition_version
  Actors->>Runtime: prepare definition reset
  Runtime->>Jido: replace inactive checkpoint
  Jido-->>Runtime: ok
  Actors->>Store: append actor.definition_prepared
  Store-->>Actors: definition ready
  Actors-->>Client: updated Actor view
```

If checkpoint replacement or completion fails, the projection stays reset-pending. A retry with the same canonical candidate resumes the last incomplete step. Runtime availability remains closed until completion.

Hibernate changes only Runtime state:

```mermaid
stateDiagram-v2
  [*] --> Dormant: enabled lazy or restored Controller
  Dormant --> Running: Thaw or call
  Running --> Hibernated: Hibernate after idle checkpoint
  Dormant --> Hibernated: Hibernate
  Hibernated --> Running: Thaw or call
  Hibernated --> Dormant: Controller restart
  Running --> Absent: Disable
  Dormant --> Absent: Disable
  Hibernated --> Absent: Disable
```

### System-Wide Impact

- **Event lifecycle:** The event set gains `actor.activation_changed` and `actor.definition_prepared`. Created and revised payloads gain explicit definition data. Replay remains the projection authority.
- **Persistence lifecycle:** Jido validates or replaces its own checkpoint. Jidoka stores only definition workflow status and never checkpoint bytes.
- **Concurrency:** Actor commands serialize with Store locks and `expected_stream_version`. Jido checkpoint preparation uses its persistence revision contract. Hibernate serializes with AgentServer turns and Controller state.
- **Failure recovery:** Preserve fails before an Actor write. Reset can return tagged partial success and resumes from reset-pending. Hibernate timeouts report indeterminate state and require fresh observation.
- **Audit integrity:** Store audit reads projection rows and the complete event stream from one adapter-consistent snapshot under the maintenance boundary. It must compare canonical live and replayed projections and fail on a mismatch.
- **Runtime repair:** The Controller does not repair hibernated keys during its lifetime. Disable removes the key from target and hibernated state.
- **Activation intent:** Ordinary eager reconciliation preserves a hibernated marker. Explicit Thaw and call-driven activation may clear it in one Controller operation.
- **Public clients:** The facade is the stable command boundary. LiveView uses it and does not inspect events or runtime internals.
- **Storage targets:** PostgreSQL and SQLite keep the same Resource fields and replay rules. Only their selected data layer, Repo, migration path, and snapshot path differ.

### Implementation Constraints

- Keep `Jidoka.Runtime` as the only Jidoka module that calls Jido topology or AgentServer APIs.
- Keep `Jidoka.Actors.Store` as the only Actor Ash boundary.
- Do not expose raw ActorEvent, Ash, checkpoint, topology plan, or AgentServer values through public APIs.
- Do not use `Jido.Persistence.delete_agent/4` for reset.
- Require an inactive exact member before checkpoint preserve or reset preparation.
- Return a tagged partial-success error when `actor.revised` committed but reset preparation did not complete.
- Return the pending Actor view and its current `stream_version` in the reset partial-success result. A retry must use that value.
- Use bounded calls and Jido structured errors. Mark uncertain timeout results as indeterminate.
- Use process monitors and state barriers in tests. Do not use `Process.sleep/1` or `Process.alive?/1` as synchronization.
- Keep Jido Agent `vsn` nil for these dynamic Actor definitions.
- Keep each repository commit independent and use its required branch and checks.

### Sequencing

1. Implement the checkpoint preparation contract in `jido`.
2. Implement topology-owned Hibernate and Thaw in `jido` and verify their concurrency behavior.
3. Implement Actor version, event, replay, projection, and clean schema changes in `jidoka`.
4. Implement history, restore, activation change, and reset coordination in `jidoka`.
5. Add runtime commands, facade parity, joined status, and Workbench controls.
6. Run cross-target verification and update documentation.

### Risks and Dependencies

- **Cross-store partial failure:** Actor storage and Jido persistence cannot share a transaction. KTD6 makes availability depend on a durable completion event.
- **Checkpoint writer race:** An old live process could overwrite a reset checkpoint. R9 and the Jido preparation precondition require that the member is inactive before preparation.
- **Persistence revision conflict:** Reset must replace at a valid next revision and accept an exact repeated result. Tests must cover a failure after replacement but before completion.
- **Reset command race:** Archive or activation change during pending reset can orphan completion. R17 fences every write except idempotent disable and the exact retry.
- **Audit race:** Separate projection and event reads can create a mixed audit snapshot. Audit must use one adapter-consistent read boundary and fail on replay mismatch.
- **Hibernate timeout:** A timed-out AgentServer call can finish later. The topology API must either cancel it or return an indeterminate result that requires observation.
- **Topology dependency safety:** Jido is more general than Jidoka root Actors. The Jido API must reject an unsafe Hibernate when active dependents exist.
- **Eager activation race:** A status read followed by activation can thaw after a concurrent Hibernate. Activation intent must be decided inside the Controller operation.
- **Volatile marker loss:** Controller restart loses explicit hibernation. This is accepted product behavior, and documentation and tests must make it visible.
- **Two-repository compatibility:** Jidoka depends on the new Jido APIs. The lower-level Jido commit must land first, and local integration must use the sibling V3 checkout.
- **Clean schema break:** Existing databases will not migrate. Release notes and storage operations documentation must require reset.
- **Legacy schema startup:** An old database has the edited base migration marked complete. Required-column validation must fail closed with a reset-required error before normal startup.

### Sources and Research Anchors

- `jidoka: lib/jidoka/actors/store.ex` contains the event-plus-projection transaction, writer locks, optimistic concurrency, and current mixed revise behavior.
- `jidoka: lib/jidoka/actors/replay.ex` is the deterministic projection authority.
- `jidoka: lib/jidoka/runtime.ex` is the only allowed Jido boundary.
- `jido: lib/jido/topology/controller/runtime.ex` owns selected and ready members, repair, and member status.
- `jido: lib/jido/topology/runtime/gateway.ex` already activates a dormant dependency closure before call dispatch.
- `jido: lib/jido/agent_server.ex` already waits for idle state before hibernation.
- `jido: lib/jido/agent_server/storage.ex` and `lib/jido/persistence.ex` define restore and revision-safe checkpoint writes.
- `docs/plans/2026-10-06-001-refactor-actor-runtime-boundaries-plan.md` defines the Stored, Derived, and Runtime ownership boundaries that this plan extends.
- No `docs/solutions/` corpus exists, so no institutional learning record shaped these decisions.

## Implementation Units

### U1. Add Jido checkpoint definition preparation

- **Goal:** Give topology callers one safe Jido-owned operation for preserve validation and reset replacement while a member is inactive.
- **Requirements:** R9, R13-R18.
- **Dependencies:** None.
- **Repository:** `jido`.
- **Files:** `lib/jido/topology/runtime.ex`, `lib/jido/topology/controller.ex`, `lib/jido/topology/controller/runtime.ex`, `lib/jido/agent_server/storage.ex`, `lib/jido/agent_server/runtime_checkpoint.ex`, `lib/jido/persistence.ex`, `test/jido/persistence_test.exs`, `test/jido/topology/runtime_checkpoint_test.exs`, `test/jido/topology/controller_test.exs`, and focused failure-contract tests under `test/jido/agent_server/`.
- **Approach:** Add a Controller-serialized preparation API that accepts logical member identity, source and candidate Agent values, and policy without adding the member to the target. Resolve physical identity through the existing Plan path. Require an idle Controller and no accepted, selected, ready, active, pending, stopped-child, or live replacement state. Preserve loads and validates state without starting runtime children. Reset compares the saved Agent, then uses compare-and-swap only when replacement is needed. Support configured persistence and RuntimeCheckpoint fallback. An absent checkpoint is valid.
- **Test scenarios:** Compatible and incompatible preserve; no checkpoint; persistence read failure; same-module enforcement; active, starting, stopped-child, and repair-task rejection; reset at a higher revision; retry after checkpoint success keeps the same revision and digest; concurrent same-candidate requests; RuntimeCheckpoint equality and serialization; tombstone is never used.
- **Verification:** Focused persistence and topology checkpoint tests pass. The public API returns stable structured errors and never returns checkpoint bytes.

### U2. Add topology-owned Hibernate and Thaw

- **Goal:** Add safe topology member suspension and restoration with automatic thaw on call.
- **Requirements:** R20-R31.
- **Dependencies:** U1 for checkpoint behavior.
- **Repository:** `jido`.
- **Files:** `lib/jido/topology/runtime.ex`, `lib/jido/topology/controller.ex`, `lib/jido/topology/controller/runtime.ex`, `lib/jido/topology/controller/activation.ex`, `lib/jido/topology/controller/agent_supervisor.ex`, `lib/jido/topology/runtime/gateway.ex`, `lib/jido/agent_server.ex`, `lib/jido/agent_server/storage.ex`, `test/jido/topology/runtime_test.exs`, `test/jido/topology/controller_test.exs`, `test/jido/topology/controller/supervision_test.exs`, `test/jido/agent_server/failure_contract_test.exs`.
- **Approach:** Add Runtime and Controller operations. Track hibernated keys in Controller memory. Hibernate under an idle repair pass, check the transitive reverse dependency graph, wait for process termination, clean the correct local or placed-member child path, remove ready and selected state, and keep the target. Mark dormant members without activation. Use atomic activation intent so repair and eager reconciliation preserve the marker, while explicit Thaw and Gateway activation can clear it. Keep the marker through Thaw until readiness succeeds. Normalize dependent-member, persistence, remote-owner, timeout, missing-target, and stale-target errors.
- **Test scenarios:** Running and dormant Hibernate; repeated Hibernate and Thaw; state restore; automatic thaw on call; call-versus-Hibernate serialization; persistence failure leaves process available; sorted transitive dependent rejection; local and placed-member cleanup; full Jidoka-style eager reconciliation does not wake; unrelated target changes do not wake; Controller restart behavior; disable/remove clears the marker; definite Thaw failure retains hibernation; indeterminate timeout contract.
- **Verification:** Topology status and telemetry agree with live processes. No hidden process stop can be reported as a definite failure.

### U3. Split Actor stream and definition versions

- **Goal:** Establish the new event, projection, replay, schema, and public value model in Jidoka.
- **Requirements:** R1-R8, R16, R19, R36-R38.
- **Dependencies:** None.
- **Repository:** `jidoka`.
- **Files:** `lib/jidoka/actors/actor.ex`, `lib/jidoka/actors/actor_event.ex`, `lib/jidoka/actors/stored_actor.ex`, `lib/jidoka/actors/store.ex`, `lib/jidoka/actors/replay.ex`, `priv/repo/postgres/migrations/20261004180608_create_jidoka_actor_persistence.exs`, `priv/repo/sqlite/migrations/20261006001904_create_jidoka_actor_persistence.exs`, `priv/repo/postgres/resource_snapshots/postgres/jidoka_actors/20261006001903.json`, `priv/repo/sqlite/resource_snapshots/sqlite/jidoka_actors/20261006001906.json`, `lib/jidoka/release/migrator.ex`, `lib/jidoka/release/audit.ex`, `test/support/actor_ecto_schema.ex`, `test/support/actor_fixture.ex`, `test/support/actor_fixture/actor.ex`, `test/support/actor_fixture/actor_event.ex`, `test/support/ash_data.ex`.
- **Approach:** Rename projection and plain-value fields to `stream_version`. Add `definition_version` and `definition_status`. Update created and revised payloads. Add activation-changed and definition-prepared event types. Make Replay enforce both sequences and valid pending transitions. Add equivalent database constraints for positive versions, accepted statuses, and disabled pending rows. Make Store audit read events and projections through one consistent maintenance snapshot and fail on canonical replay mismatch. Update both base schemas, snapshots, release checks, audit comparison, and fixtures in place. Detect the old completed-migration layout and return a reset-required startup error.
- **Test scenarios:** Create initializes both values; lifecycle and activation events change stream only; revised changes both; prepared targets the current pending definition and changes stream only; malformed sequences fail; pending survives rebuild; all fenced commands fail while pending; archive remains terminal after ready state; audit sees only before-or-after transaction state and rejects a deliberate mismatch; both databases enforce the same constraints; old schema fails with reset-required.
- **Verification:** Replay output equals the live projection. Fresh schema, migration drift, audit, and fixture contracts use no generic Actor `version` field.

### U4. Add definition history, restore, and reset coordination

- **Goal:** Implement the public definition lifecycle over the new Store and Jido preparation contract.
- **Requirements:** R6-R19, R32-R33.
- **Dependencies:** U1, U3.
- **Repository:** `jidoka`.
- **Files:** `lib/jidoka/actors.ex`, `lib/jidoka/actors/store.ex`, `lib/jidoka/actors/replay.ex`, `lib/jidoka/runtime.ex`, `lib/jidoka.ex`, `test/jidoka/actors_test.exs`, `test/jidoka/actors/replay_test.exs`, `test/jidoka/actors/store_contract_test.exs`, `test/jidoka/runtime_test.exs`.
- **Approach:** Add history queries that map definition events to plain values. Implement restore inside one Store transaction and writer lock: read source and current state, check `expected_stream_version`, preserve activation, decide the no-op, and append the new head when needed. Add disabled-only `set_actor_activation`. Add state-policy validation and remove activation from revise options. Preserve performs Jido validation before the Store write. Reset checks pending state before normal no-op logic, writes pending state, performs Jido replacement, and completes under a fresh Store lock at the current next stream version. Fence all other writes while pending. Return the pending Actor view and current retry stream version after partial success.
- **Test scenarios:** History ordering and shape; restore old and missing versions; current-head restore checks the concurrency token; concurrent restore has one serialized order; preserve compatible, incompatible, absent, and unavailable checkpoints; reset success and each partial-failure cut; same candidate with current token resumes; different candidate or policy conflicts; archive and activation change are fenced; concurrent retries; stale stream token; disabled-only activation changes; rebuild from pending state.
- **Verification:** Store event and projection writes remain atomic on both adapters. Every partial failure has one stable recovery path and cannot materialize an unsafe definition.

### U5. Integrate runtime lifecycle commands and views

- **Goal:** Expose Hibernate, Thaw, automatic thaw, and explicit runtime lifecycle through Jidoka boundaries.
- **Requirements:** R20-R35.
- **Dependencies:** U2, U4.
- **Repository:** `jidoka`.
- **Files:** `lib/jidoka/runtime.ex`, `lib/jidoka/actors.ex`, `lib/jidoka.ex`, `test/jidoka/runtime_test.exs`, `test/jidoka/actors_test.exs`.
- **Approach:** Add exact-target Hibernate and Thaw wrappers in Runtime. Validate enabled intent and definition readiness in Actors. Add facade functions and option-bearing arities. Map Jido member status to `runtime.lifecycle` and joined Actor status. Call the Controller's ensure-eager intent during reconciliation and its distinct Thaw or Gateway intents for wakeup. Do not implement a status-read-then-activate sequence. Refetch the joined Actor view after commands. Normalize disabled, pending, missing, stale, unavailable, timeout, and indeterminate errors.
- **Test scenarios:** Disabled and pending rejection; running and dormant Hibernate; exact target mismatch; repeated operations; no Actor events or version changes; call auto-thaw; state preservation; disable after hibernate; runtime failure in list and get; eager reconcile plus unrelated Actor enable or disable does not wake in the same Controller lifetime; failed Thaw keeps hibernation; restart applies normal activation.
- **Verification:** Public facade, context, and Runtime tests agree on return shapes. No Jidoka module outside `lib/jidoka/runtime.ex` calls Jido topology or AgentServer APIs.

### U6. Update Workbench and documentation

- **Goal:** Make current definition and runtime lifecycle visible without adding the deferred history interface.
- **Requirements:** R34-R35, R38.
- **Dependencies:** U5.
- **Repository:** `jidoka`, with Jido guide updates in `jido`.
- **Files:** `jidoka: lib/jidoka_web/live/actor_workbench_live.ex`, `jidoka: lib/jidoka_web/live/actor_workbench_live.html.heex`, `jidoka: test/jidoka_web/live/actor_workbench_live_test.exs`, `jidoka: README.md`, `jidoka: docs/operations/storage.md`, `jido: guides/topology-supervision.md`, `jido: guides/runtime.md`.
- **Approach:** Show stream version, definition version, and definition status in Stored. Show runtime lifecycle in Runtime. Add Hibernate and Thaw actions with stable DOM IDs, loading state, and failure feedback. Do not add history, diff, or restore controls. Document all version namespaces, reset recovery, volatile hibernation, checkpoint ownership, and fresh-database requirement.
- **Test scenarios:** Version fields render; pending status renders; running offers Hibernate; hibernated offers Thaw; action success refetches the selected Actor; failure keeps selection and shows the reason; no history or restore controls appear.
- **Verification:** LiveView tests use the public facade behavior. Documentation uses Actor for Jidoka and Agent for Jido without mixing version terms.

## Verification Contract

### Jido repository

- Run focused topology, Controller, AgentServer failure, persistence, and RuntimeCheckpoint tests for U1 and U2.
- Run `mix compile --warnings-as-errors`.
- Run `mix quality`.
- Run `mix test.persistence`.
- Run `mix test.all`.
- Confirm coverage stays at or above the repository 90% gate.
- Confirm tests use `JidoTest.Case`, `JidoTest.Eventually`, process monitors, and state barriers where live processes are involved.

### Jidoka Server target

- Run focused Actor context, Store contract, Replay, Runtime, release audit, release migrator, schema contract, and LiveView tests with `MIX_TARGET=server`.
- Run `MIX_TARGET=server mix precommit`.
- Confirm fresh PostgreSQL migration and schema checks include `stream_version`, `definition_version`, and `definition_status`.
- Confirm database constraints reject non-positive versions, unknown statuses, and enabled reset-pending rows.
- Confirm an old completed-migration layout fails with a reset-required startup error.

### Jidoka Desktop target

- Run the same focused behavior with `MIX_TARGET=desktop` where the test applies.
- Run `MIX_TARGET=desktop mix compile --warnings-as-errors`.
- Run `MIX_TARGET=desktop mix test`.
- Confirm fresh SQLite migration, snapshot, backup, restore, and lifecycle checks preserve Actor events and Jido checkpoint records.
- Confirm SQLite applies the same version, status, and pending-state constraints as PostgreSQL.

### Cross-repository integration

- Use the sibling V3 `jido` checkout for local Jidoka integration.
- Test Jido first. Then compile and test Jidoka against that exact checkout.
- Confirm Jidoka has one Jido instance and one root topology. Do not add a separate runtime process.
- Confirm each repository has a scoped Conventional Commit and no files from the other repository.
- Run `git diff --check` in both repositories.

## Definition of Done

- R1-R38 and AE1-AE8 are implemented and verified.
- U1-U6 meet their test scenarios and verification statements.
- `jido` exposes safe topology-owned checkpoint preparation, Hibernate, and Thaw contracts.
- `jidoka` exposes transport-neutral version, history, restore, activation, Hibernate, and Thaw commands.
- Reset partial failures are durable, visible, blocked from availability, and safe to retry.
- Hibernate is visible as runtime state but never appears as Actor durable intent or an Actor event.
- Server and Desktop schemas are fresh-install clean breaks with no upgrade migration.
- Replay, live projection, audit, and history agree for every accepted Actor event.
- Workbench shows current versions and runtime controls. Deferred history and restore controls are absent.
- Current Jido and Jidoka documentation explains ownership, version namespaces, reset recovery, and volatile hibernation.
- All repository verification gates pass.
- Dead-end helpers, temporary compatibility code, debug output, and abandoned experimental paths are removed from the final diffs.
