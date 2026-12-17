---
title: Extract one internal recovery loop
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Extract One Internal Recovery Loop

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Replace repeated recovery GenServer code with one internal recovery-loop mechanism.
- **Means:** Add a foundation recovery boundary with one coordinator implementation and small context-specific recovery handlers.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Sequence:** Execute after the durable Agent work and Chat-first plans, because those plans can change the recovery queues.
- **Success condition:** Sessions, Chat, and Runs use the same tested loop without sharing durable ownership or recovery policy.

## Product Contract

### Requirements

- **R1:** Each recovery queue keeps its current durable owner.
- **R2:** Each queue keeps an independent named coordinator process and independent configuration.
- **R3:** The shared loop owns timer scheduling, wake coalescing, one active batch, Task monitoring, manual `run_once`, and repeat scheduling.
- **R4:** A context handler owns record listing, one-record recovery, result classification, summary fields, errors, and telemetry names.
- **R5:** A failure in one recovery queue does not stop another queue.
- **R6:** Inbox and Schedule coordinators do not enter the first conversion. Their lease and parallel-task behavior is different.

### Scope

In scope:

- Session, Chat, and Run recovery coordinators
- Their Task Supervisor children and application configuration
- Application supervision tests
- Focused recovery tests and telemetry contracts
- A new foundation boundary documented in `module-boundaries.md`

Out of scope:

- Inbox claim and delivery logic
- Schedule lease and delivery logic
- Changes to durable schemas or recovery state machines
- Changes to Jido Durable or Jido AgentServer

## Planning Contract

### Technical Design

Add a foundation namespace such as `Jidoka.Recovery`:

- `Jidoka.Recovery.Coordinator` is the generic GenServer.
- `Jidoka.Recovery.Handler` defines the internal callback contract.
- Session, Chat, and Run handler modules implement only context policy.
- The application starts the coordinator three times with distinct names and handlers.
- One bounded `Jidoka.RecoveryTaskSupervisor` can execute batches for all three instances. Set an explicit child limit if the available Task Supervisor contract supports it.

The handler contract must cover:

- `list_pending(limit, opts)`
- `recover(item, opts)`
- `initial_summary(items)`
- `record_result(summary, item, result)`
- stable telemetry and error metadata

Do not pass Store modules or Ash resources through public APIs. A handler can call its own context Store because it remains inside that boundary.

### Compatibility

- Keep context root functions for `wake` and `run_once`.
- Remove exported concrete coordinator modules when no framework requires them.
- Keep current configuration keys during the first conversion, or provide one explicit clean-break configuration update.
- Do not add compatibility aliases for private modules.

## Work Units

### U1 - Add and test the generic loop

- Add the boundary, coordinator, handler contract, and isolated coordinator tests.
- Prove wake coalescing, stale timer rejection, manual execution, Task exit handling, disable behavior, and repeat polling.

### U2 - Convert Sessions and Chat

- Move only queue-specific work into handlers.
- Keep Chat publication and Session transcript ownership unchanged.
- Remove the two old GenServer implementations.

### U3 - Convert Runs and consolidate supervision

- Convert Run recovery.
- Replace the three Task Supervisors with the approved shared supervisor.
- Update application children, configuration, and tests.

### U4 - Verify recovery behavior

- Run focused recovery tests and the Jido v3 recovery gate.
- Run `mix precommit`.

## Verification

```sh
mix test test/jidoka/application_test.exs
mix test test/jidoka/sessions/recovery_test.exs
mix test test/jidoka/runs_test.exs
mix jido_v3.recovery
mix precommit
```

The final review must confirm that the extraction removes mechanism duplication without moving durable policy into the shared loop.
