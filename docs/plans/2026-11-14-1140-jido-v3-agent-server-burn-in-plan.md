---
title: Jido v3 Agent server burn-in
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Jido v3 Agent Server Burn-in

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Implement the 12 approved Jido v3 improvements in Jidoka and Jido core. A saved bot must survive a BEAM restart with its identity, accepted work, recoverable result, conversation, and durable work state intact.
- **Means:** Use native Jido v3 Agent lifecycle, durable checkpoints, `Jido.Durable`, `Jido.Catalog`, and Timer features. Keep Jidoka product data in the selected Ash store.
- **Authority:** Modify Jidoka and Jido core. Create local conventional commits. Do not push.
- **Sequence:** Complete one work unit at a time. Verify the unit before its commit. Do not combine unfinished units in one commit.
- **Stop conditions:** Stop if a required verification fails and no safe local fix is clear, a public data contract is unresolved, or a change overlaps unrelated user work.
- **Success condition:** All 12 requirements are implemented, all unit checks pass, final checks pass in both repositories, and all work is in local commits.
- **Next executor:** An implementation worker with write access to `/Users/mhostetler/Source/Jido/jidoka` and `/Users/mhostetler/Source/Jido/jido_core/jido`.

## Product Contract

### Actors

- A bot operator creates, enables, disables, edits, schedules, and deletes saved Agents.
- A client sends a message or a queued work item to a saved Agent.
- Jidoka accepts product work and records its product state.
- Jido runs the Agent and owns its runtime checkpoint bytes.
- An administrator checks recovery readiness before a release.

### Requirements

- **R1 — Durable Save:** Saving an Agent creates its durable Jido Agent record through a recoverable two-store operation. A retry is idempotent. A missing durable record for an established Agent is an error, not permission to create a new runtime identity.
- **R2 — Native Activation:** Enabling and startup recovery use native Jido create, activate, deactivate, and reconcile operations. Jidoka does not interpret or prepare Jido checkpoint bytes.
- **R3 — Public Runtime Controls:** Jidoka exposes transport-neutral status, async submission, cancellation, and result lookup for an Agent. Jido exposes a process-neutral exact result lookup that Jidoka can use after a crash.
- **R4 — Automatic Inbox Delivery:** An application-owned worker claims durable Inbox items, submits them to Jido, reconciles ambiguous outcomes, and completes, defers, or fails each item with at-least-once delivery.
- **R5 — Recoverable Session Results:** Session and Chat work is recorded before execution. A crash after Jido commits a result cannot lose the result or cause an untracked repeat. Transcript publication is idempotent.
- **R6 — Catalog Manifests:** The curated Catalog provides typed capability manifests, readiness checks, and operator-safe metadata. A manifest describes trusted capabilities but does not grant access.
- **R7 — Bot Builder:** A basic builder saves a data-defined bot from trusted Catalog selections and validates its model, prompt, capabilities, and desired runtime state.
- **R8 — Durable Background Task:** At least one Jidoka background workflow runs through `Jido.Durable`. Jidoka stores the product run identity and state while Jido owns execution state.
- **R9 — Saved Human Approval:** A durable workflow can wait for a human decision, survive restart, accept one idempotent decision, and continue from the saved wait state.
- **R10 — Durable Scheduling:** A saved schedule starts durable background work through the Jido v3 Timer delivery contract. The migration from the old Scheduler vocabulary is explicit. The system makes no false fixed-delay guarantee.
- **R11 — Permanent Deletion:** Permanent deletion first makes an Agent inactive, drains or rejects outstanding work, removes Jido durable state, removes product records in one defined order, and retains a tombstone that prevents silent identity reuse.
- **R12 — Recovery Gate:** An automated recovery gate proves restart recovery for Agent identity, accepted work, result publication, conversation, human waits, and schedules on supported storage targets.

### Main Flows

#### Save and enable

1. Jidoka validates and stores a pending Agent definition.
2. Runtime creates the Jido durable Agent with the external string identity.
3. Jidoka records successful runtime creation and marks the definition ready.
4. Enable activates the ready Agent.
5. A retry observes and reconciles the exact prior result.

#### Accept and publish work

1. Jidoka writes a product operation before it submits work.
2. Jidoka submits one turn and stores its Jido turn identifier.
3. Jido commits Agent state and a bounded terminal turn result in the same durable record update.
4. Jidoka reads that exact result and publishes the product outcome once.
5. Jidoka acknowledges the handoff before it accepts the next state-changing turn for that Agent.

#### Durable workflow and approval

1. Jidoka creates a product run and starts a `Jido.Durable` execution.
2. The workflow reaches a named wait and saves its wait token.
3. Jidoka stores one human decision and signals the run.
4. The workflow resumes once and records its product outcome.

### Scope

In scope:

- `/Users/mhostetler/Source/Jido/jidoka`
- `/Users/mhostetler/Source/Jido/jido_core/jido`
- SQLite and PostgreSQL store contracts where the affected Jidoka data is store-backed
- Public Jidoka APIs, Jido core APIs, runtime ownership, migrations, tests, and operating documentation required by the 12 requirements
- One verified local commit for each implementation unit

Out of scope:

- Other Jido ecosystem repositories
- Provider-specific bot behavior
- Deployment, release publication, remote branches, and pushes
- A second runtime abstraction around Jido
- Dynamic loading of arbitrary Elixir modules from stored data
- Exactly-once delivery claims across database and process boundaries
- A fixed-delay Timer adapter feature that Jido v3 does not support

### Product Decisions

- One `Jidoka.Jido` instance owns all Agent processes.
- External Agent and operation identities stay as strings.
- Stored Agent data is authoritative product data. Derived data is rebuildable. Runtime data is an observation.
- Jido owns checkpoint bytes. Jidoka stores only product records and Jido identifiers.
- The result handoff retains one exact terminal turn result per Agent until Jidoka acknowledges it. Jidoka serializes accepted mutable work for that Agent until the handoff is complete.
- Inbox, Session, Chat, workflow, and schedule delivery are at least once. Idempotency keys and reconciliation prevent duplicate product effects.
- Catalog entries are trusted code selected by stable data keys. Stored data cannot name an arbitrary module.
- Archive and permanent deletion are separate operations.
- A tombstone reserves a deleted external identity until an explicit future product policy permits reuse.
- Timer status describes the saved Timer definition. It is not proof that external delivery occurred.

### Rejected Alternatives

- Do not add a Jidoka runtime port for Jido. Jido is the required runtime.
- Do not store PIDs, Registry keys, or runtime structs in Agent projections.
- Do not silently build a new Jido record when a historical Agent checkpoint is missing.
- Do not append a user message only after the Agent returns.
- Do not let an Inbox worker call Store or `Jido.AgentServer` directly.
- Do not treat a Catalog manifest as authorization.
- Do not use Timer fixed-delay intervals with an external delivery adapter.
- Do not delete product history before runtime deletion is confirmed.

## Planning Contract

### Technical Design

#### KTD1 — Recoverable creation protocol

Add an explicit Agent provisioning state to stored Agent data. Agent creation writes the definition and a stable provisioning operation first. Runtime then calls native Jido creation with the same Agent identity and derived definition fingerprint. A final product write records the Jido record as ready.

A retry must distinguish these cases:

- No Jido record and provisioning is pending: create it.
- A matching Jido record and provisioning is pending: mark ready.
- A nonmatching Jido record: report a conflict.
- No Jido record for a previously ready Agent: report lost durable state.
- A tombstone exists: reject creation.

The protocol is recoverable, but it does not claim one atomic transaction across Ash and Jido persistence.

#### KTD2 — Native lifecycle and reconciliation

`Jidoka.Runtime` remains the only application module that calls Jido lifecycle APIs. It accepts only `DerivedAgent` values. It uses public native Jido create, activate, deactivate, reconcile, status, cancel, and delete functions. Remove custom checkpoint probing and checkpoint preparation from application code.

Startup must reconcile saved desired state with native Jido durable state. It must report a durable-state fault instead of creating a replacement for a ready historical Agent.

#### KTD3 — Exact terminal result handoff

Extend Jido core with a process-neutral terminal turn result contract. A successful or failed terminal turn stores its turn identifier, status, reply or error summary, and completion metadata with the Agent durable record. Public lookup requires the Agent address and exact turn identifier. Acknowledge clears only the matching retained result.

The retained result is bounded to one unacknowledged terminal turn per Agent. Admission rejects a new mutable turn while that result is unacknowledged. This makes the bound explicit and prevents overwrite before Jidoka publishes the result. It also keeps the contract useful without adding a second event store to Jido core.

Jidoka stores a product operation before submission. The operation contains its idempotency key, Agent identity, Jido turn identifier, state, and published result reference. Public Jidoka controls use this product operation and the Jido exact-result API. No public API returns PIDs or `Pending` structs.

#### KTD4 — Inbox delivery state machine

Add one supervised Jidoka Inbox dispatcher. It claims a leased item, creates or finds the product operation, submits only when no Jido turn identifier exists, and reconciles by exact turn identifier after a timeout or restart. It completes the Inbox item only after result publication and handoff acknowledgement. Lease expiry permits safe retry. Permanent validation faults fail the item. Temporary runtime or storage faults defer it.

#### KTD5 — Session and Chat publication

Write the inbound message and product operation before Jido submission. Publish the assistant message from the exact retained result with a unique operation key. A unique store constraint makes publication idempotent. Mark the operation complete, then acknowledge the Jido result. A recovery worker resumes any operation that is not terminal.

#### KTD6 — Catalog and builder boundary

Extend the curated Catalog with stable capability keys, input and output schema metadata, operator labels, readiness checks, and availability reasons. Derivation resolves only allowlisted keys. The builder writes a normal Agent document through `Jidoka.Agents`; it does not write runtime records or Ash resources directly.

#### KTD7 — Durable workflow ownership

Add a Jidoka product run record that contains a stable run identity, workflow kind, related Agent identity, product status, idempotency key, and Jido durable run identifier. Implement one background workflow through `Jido.Durable`. Jido owns serialized execution state. Jidoka reads status and result through public durable APIs and publishes a product outcome once.

#### KTD8 — Human approval

The workflow emits a named durable wait. Jidoka stores the approval request and one decision with a unique decision key. The public decision API writes the decision before it signals the run. Recovery checks the saved decision and run status, then signals only when necessary. Conflicting second decisions are rejected.

#### KTD9 — Timer delivery

Move Jidoka integration from the old Scheduler vocabulary to Jido v3 Timer definitions and delivery adapter. The adapter callback creates or finds a product run by the Timer delivery idempotency key. Cron and one-shot Timer definitions can use the external adapter. Fixed-delay interval definitions are rejected for external delivery until Jido supports their stateful delivery contract.

The existing Jidoka durable schedule table can remain the product schedule authority during this increment. Its dispatcher must start product runs, not call an Agent directly. Document any temporary mapping that remains.

#### KTD10 — Permanent deletion protocol

Permanent deletion is a state machine. It blocks new work, makes the Agent inactive, waits for or cancels allowed outstanding operations, deletes the native Jido durable Agent, deletes product child records in the defined transaction boundary, and writes a tombstone. A retry resumes from the saved deletion state. If Jido deletion is not confirmed, product authority remains and the delete reports pending or failed.

#### KTD11 — Recovery test harness

Build a recovery harness that starts supervised application components, creates work, terminates the runtime owner, starts it again against the same store, and verifies public Jidoka outcomes. Tests must not use sleeps or `Process.alive?/1`. Use monitors, public status polling with bounded retries, and `:sys.get_state/1` for synchronization where applicable.

### System Boundaries

| Boundary | Owns | Must not expose |
| --- | --- | --- |
| `Jidoka.Agents` | Agent validation, provisioning intent, replay, derivation, joined public view | Ash resources, Ash errors, Jido processes |
| `Jidoka.Agents.Store` | Agent definitions, events, operations, deletion state, tombstones | Raw Ash results |
| `Jidoka.Runtime` | Native Jido Agent lifecycle and exact turn controls | Checkpoint bytes, AgentServer calls outside the module |
| `Jidoka.Ingress` and dispatcher | Durable input acceptance and leased delivery | Direct Store or AgentServer access at entry points |
| `Jidoka.Sessions` | Durable conversation and idempotent publication | Submit-before-save behavior |
| `Jidoka.Capabilities.Catalog` | Trusted capability metadata and readiness | Authorization grants, arbitrary module names |
| `Jidoka.Workflows` | Product run and approval records | Serialized Jido execution state |
| `Jido` public API | Durable Agent lifecycle, terminal turn result handoff | PIDs, local-only pending handles |
| `Jido.Durable` | Durable workflow execution state | Jidoka product projections |
| `Jido.Plugin.Timer` | Agent Timer definitions and delivery requests | False delivery confirmation |

### Data and Migration Rules

- Use compile-selected Ash stores for all new Jidoka product resources.
- Add matching PostgreSQL and SQLite migrations.
- Use clean-break schema names. Do not add old table aliases or compatibility writes.
- Add unique constraints for Agent provisioning operations, product operation idempotency keys, transcript publication keys, workflow run keys, approval decision keys, Timer delivery keys, and tombstone identities.
- Persist Jido identifiers as strings or validated opaque values. Do not derive atoms from external input.
- Keep Jido core checkpoint format changes versioned and covered by restore tests.

## Work Units

### U1 — Make Save Create a Durable Jido Agent

- **Requirements:** R1
- **Repositories:** Jidoka
- **Depends on:** None
- **Work:** Add provisioning state and operation data, both store migrations, Store functions, Agent service orchestration, Runtime create/inspect calls, and joined view fields. Replace create-only persistence with the recoverable protocol in KTD1.
- **Acceptance:** A successful save has a matching durable Jido Agent record before it becomes ready. Exact retry returns the same ready Agent. A simulated crash between the two stores recovers. A ready Agent with a missing record reports lost durable state and is not silently recreated.
- **Checks:** Focused Agent creation, dual-store contract, Runtime creation, and crash-window tests. Compile both Jidoka store targets.
- **Commit:** `feat: provision durable agents on save`

### U2 — Use Native Activation and Reconciliation

- **Requirements:** R2
- **Repositories:** Jidoka
- **Depends on:** U1
- **Work:** Replace custom checkpoint probing and preparation with native Jido activation, deactivation, reconciliation, and status. Update startup replay and runtime tests.
- **Acceptance:** Desired enabled state activates after restart. Desired disabled state stays inactive. Missing durable state for a ready Agent is a visible fault. Jidoka does not read or prepare checkpoint bytes.
- **Checks:** Focused Runtime lifecycle, startup recovery, identity, and failure tests on both store targets where supported.
- **Commit:** `refactor: use native durable agent lifecycle`

### U3 — Add Durable Runtime Controls and Result Handoff

- **Requirements:** R3
- **Repositories:** Jido core, then Jidoka
- **Depends on:** U2
- **Work:** Implement KTD3 in Jido core with versioned restore support and public tests. Add Jidoka product operation data, Store boundary, Runtime wrappers, and public status, submit, cancel, result, and acknowledge functions.
- **Acceptance:** A caller can submit without a process handle, restart the runtime, query the exact terminal result by turn identifier, and acknowledge it. A new mutable turn is rejected until the retained result is acknowledged. Cancellation and status use public data values.
- **Checks:** Jido core AgentServer persistence and public API tests. Jidoka operation, Runtime, and public API tests. Restore an older supported checkpoint fixture.
- **Commits:** `feat: retain durable agent turn results` in Jido core, then `feat: expose durable agent operations` in Jidoka. These two repository commits together are one verified work unit.

### U4 — Deliver Inbox Items Automatically

- **Requirements:** R4
- **Repositories:** Jidoka
- **Depends on:** U3
- **Work:** Add the supervised dispatcher and implement the leased delivery state machine in KTD4. Add configuration and observability for disabled, running, deferred, and failed states.
- **Acceptance:** An accepted Inbox item is delivered without a manual claim. Worker restart during submit or publication does not lose the item or publish twice. Permanent and temporary failures reach the correct Inbox states.
- **Checks:** Focused dispatcher supervision, lease, crash-window, duplicate-delivery, and public Ingress tests.
- **Commit:** `feat: dispatch durable inbox work`

### U5 — Make Session and Chat Results Recoverable

- **Requirements:** R5
- **Repositories:** Jidoka
- **Depends on:** U3
- **Work:** Change Session and Chat flow to save inbound work first, submit through product operations, publish the exact result once, and recover incomplete publication after restart.
- **Acceptance:** A crash before submit, after submit, after Jido commit, or after transcript append reaches one correct transcript and one terminal operation. A repeated client idempotency key returns the prior outcome.
- **Checks:** Focused Session, Chat, operation recovery, transcript uniqueness, and restart tests.
- **Commit:** `feat: recover chat result publication`

### U6 — Extend Catalog Manifests and Readiness

- **Requirements:** R6
- **Repositories:** Jidoka
- **Depends on:** U1
- **Work:** Add typed manifests, stable keys, schemas, labels, readiness checks, and unavailable reasons to the curated Catalog. Update Codec and derivation to resolve only trusted keys.
- **Acceptance:** Each supported capability has a valid manifest. Readiness explains unavailable dependencies. Unknown or malformed stored capability data fails validation. Manifest presence does not bypass Agent authorization policy.
- **Checks:** Catalog contract, Codec, derivation, readiness, unknown-key, and authorization-boundary tests.
- **Commit:** `feat: add capability manifests and readiness`

### U7 — Add the Basic Bot Builder

- **Requirements:** R7
- **Repositories:** Jidoka
- **Depends on:** U1, U6
- **Work:** Add transport-neutral builder commands and the minimum LiveView needed to create a bot from Catalog choices. Use the public Jidoka API. Follow onboarding and module-boundary rules.
- **Acceptance:** An operator can select trusted capabilities, set valid bot fields, save the Agent, and see its provisioning and desired runtime state. Invalid data returns field-safe validation errors. The entry point does not call Store or Runtime directly.
- **Checks:** Builder service tests, public API tests, LiveView form and outcome tests with stable DOM IDs, and accessibility checks available in the repository.
- **Commit:** `feat: add catalog-backed bot builder`

### U8 — Run One Background Task with Jido Durable

- **Requirements:** R8
- **Repositories:** Jidoka and Jido core only if burn-in exposes a core fault
- **Depends on:** U3, U6
- **Work:** Add product run data and one useful background workflow through `Jido.Durable`. Reconcile status and publish one product outcome.
- **Acceptance:** The task starts from a public Jidoka command, survives process and application restart, resumes from its saved execution state, and publishes one product result. Jidoka does not store Jido execution bytes.
- **Checks:** Durable run creation, restart, resume, result, idempotency, and failure tests.
- **Commit:** `feat: add durable background runs`

### U9 — Persist Human Approval

- **Requirements:** R9
- **Repositories:** Jidoka and Jido core only if burn-in exposes a core fault
- **Depends on:** U8
- **Work:** Add approval request and decision data, public decision commands, and a workflow wait and resume path as in KTD8.
- **Acceptance:** The workflow waits across restart. One saved decision resumes it once. The same decision is idempotent. A conflicting decision is rejected. Recovery can complete a saved decision that was not signalled before a crash.
- **Checks:** Wait persistence, decision uniqueness, crash windows, signal recovery, conflicting decisions, and final workflow outcome tests.
- **Commit:** `feat: persist durable workflow approvals`

### U10 — Route Schedules to Durable Runs with Timer

- **Requirements:** R10
- **Repositories:** Jidoka and Jido core only if Timer burn-in exposes a core fault
- **Depends on:** U6, U8
- **Work:** Update the Jidoka Jido dependency to the verified local v3 core revision. Replace old Scheduler integration with Timer definitions and an external delivery adapter. Route delivery to product runs. Reject unsupported fixed-delay external delivery.
- **Acceptance:** A one-shot or cron Timer delivery creates one product run per delivery key and can recover from callback retry. Timer status is not shown as delivery proof. Fixed-delay external adapter configuration fails clearly. Existing product schedules have an explicit migration or clean-break behavior.
- **Checks:** Timer adapter contract, delivery idempotency, cron and one-shot mapping, unsupported interval, restart, and schedule public API tests.
- **Commit:** `feat: start durable runs from timer schedules`

### U11 — Add Safe Permanent Deletion and Tombstones

- **Requirements:** R11
- **Repositories:** Jidoka
- **Depends on:** U2, U3, U4, U8
- **Work:** Add deletion state, tombstone data, both migrations, public delete command, Runtime delete call, outstanding-work policy, and retry recovery.
- **Acceptance:** Delete blocks new work, makes the Agent inactive, handles outstanding work by policy, confirms Jido durable deletion, removes defined product records, and retains a tombstone. A retry is safe. Recreating the same identity is rejected.
- **Checks:** Delete ordering, active Agent, outstanding Inbox item, active durable run, crash-window, retry, tombstone, and both-store tests.
- **Commit:** `feat: delete agents with durable tombstones`

### U12 — Add the Recovery Verification Gate

- **Requirements:** R12
- **Repositories:** Jidoka and Jido core for its own recovery gate
- **Depends on:** U1-U11
- **Work:** Add a named automated recovery suite and operator command. Cover the complete matrix in KTD11 and document how to run it for SQLite and PostgreSQL.
- **Acceptance:** The gate proves durable Agent identity, lifecycle, accepted Inbox work, exact result handoff, transcript publication, durable workflow resume, human approval, Timer delivery idempotency, and deletion tombstones across a restart. A deliberate missing checkpoint causes the gate to fail.
- **Checks:** Run the named recovery gate, Jidoka `mix precommit`, Jido core full tests and quality checks, and both Jidoka store-target checks.
- **Commit:** `test: add Jido v3 recovery gate`

## Work Graph

```text
U1 Durable Save
└── U2 Native Lifecycle
    └── U3 Runtime Controls and Result Handoff
        ├── U4 Inbox Dispatcher
        ├── U5 Session and Chat Publication
        └── U8 Durable Background Run
            ├── U9 Human Approval
            └── U10 Timer Delivery

U1 Durable Save
└── U6 Catalog Manifests
    ├── U7 Bot Builder
    ├── U8 Durable Background Run
    └── U10 Timer Delivery

U2 + U3 + U4 + U8
└── U11 Permanent Delete

U1 through U11
└── U12 Recovery Gate
```

The execution order is U1 through U12. The graph records the technical dependencies, but it does not permit parallel implementation because the user requires one verified step at a time.

## Verification Strategy

### Per-unit gate

1. Inspect the worktree and preserve unrelated files.
2. Run format and compile checks for changed code.
3. Run the focused unit tests named in the work unit.
4. Run directly affected boundary and storage tests.
5. Review the diff for public contract, process ownership, error translation, and migration consistency.
6. Stage only files for the current unit.
7. Run `git diff --cached --check` and inspect staged file names.
8. Create the specified conventional commit.
9. Confirm the worktree contains only known unrelated or next-unit work.

### Final gate

- Run the U12 recovery command for SQLite.
- Run the supported PostgreSQL recovery command with the repository test setup.
- Run `mix precommit` in Jidoka.
- Run the full Jido core test and quality aliases defined by its current `mix.exs`.
- Confirm Jidoka points at the intended verified Jido core commit.
- Confirm both repositories contain only expected local commits and no pushed branch changes.
- Confirm unrelated pre-existing untracked files remain unchanged and uncommitted.

### Evidence to report

- One commit hash for each Jidoka unit and each required Jido core part of a unit
- Exact verification commands and pass or fail result for each unit
- Final branch and HEAD for both repositories
- Any approved deviation from this plan
- Confirmation that no push occurred

## Risk Register

| Risk | Control |
| --- | --- |
| Cross-store crash creates partial Agent provisioning | Persist provisioning intent first and reconcile exact identity and fingerprint on retry. |
| Terminal reply is overwritten before product publication | Retain one exact result and reject the next mutable turn until acknowledgement. |
| Inbox lease expiry causes duplicate execution | Save the product operation and Jido turn identifier before reconciliation; never resubmit when the identifier exists. |
| Chat input is lost before execution | Persist input and operation before submit. |
| Capability data loads arbitrary code | Resolve stable keys only through the curated Catalog. |
| Durable workflow state leaks into product projections | Store only product run state and the opaque Jido run identity. |
| Approval is signalled twice | Store one decision under a unique key and reconcile run status before signal. |
| Timer callback is repeated | Use the Timer delivery key as the product run idempotency key. |
| Timer interval semantics are overstated | Reject fixed-delay external adapter use and document the current limit. |
| Delete loses authority before runtime deletion | Keep product authority until Jido deletion is confirmed; use a retryable deletion state. |
| Tests pass on one store only | Add equivalent migrations and contract checks for SQLite and PostgreSQL. |
| Local user work enters a commit | Stage explicit paths and inspect every staged file list before commit. |

## Completion Checklist

- [ ] U1 is verified and committed.
- [ ] U2 is verified and committed.
- [ ] U3 is verified and committed in each affected repository.
- [ ] U4 is verified and committed.
- [ ] U5 is verified and committed.
- [ ] U6 is verified and committed.
- [ ] U7 is verified and committed.
- [ ] U8 is verified and committed.
- [ ] U9 is verified and committed.
- [ ] U10 is verified and committed.
- [ ] U11 is verified and committed.
- [ ] U12 is verified and committed.
- [ ] Final verification passes in Jidoka and Jido core.
- [ ] No work was pushed.
