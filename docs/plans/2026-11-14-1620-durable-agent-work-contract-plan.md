---
title: Define one durable Agent work contract
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Define One Durable Agent Work Contract

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Make Agent Operation the only product path for work that can change durable Agent state.
- **Means:** Define one submit, inspect, await, cancel, and acknowledge contract. Route current direct calls and durable consumers through it.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Sequence:** Execute after the vocabulary plan and before the Chat-first plan.
- **Success condition:** Every product mutation has a saved Agent Operation before Jido accepts the Turn, and every caller can recover by stable operation identity.

## Product Contract

### Decisions

- An Agent Operation is one durable, idempotent request to one Agent.
- The Agent Operation ID is the Jido Turn ID.
- A Background Run remains a separate workflow concept. A Run can start one or more Agent Operations.
- A synchronous product call is a convenience over submit and await. It is not a separate execution path.
- Runtime-only probes and read-only status calls do not create Agent Operations.
- Product callers supply an idempotency key. Jidoka does not hide recoverability behind an inaccessible random key.

### Public Contract

The final public API must provide these operations, with final names selected by the vocabulary plan:

- Submit one complete trusted Signal with an idempotency key.
- Find an operation by Agent and idempotency key.
- Get and reconcile one operation by ID.
- Await a terminal operation with a bounded timeout.
- Cancel one non-terminal operation.
- Acknowledge one terminal operation after the product result is durable.
- Execute synchronously as submit plus await for clients that still need a blocking call.

The success value must include the operation identity, state, result status, and process-neutral result. It must not return a PID, AgentServer handle, Pending value, or live Jido Agent.

### Scope

In scope:

- `Jidoka`, `Jidoka.Agents`, `Jidoka.Runtime`, and Agent Operation Store functions
- Session, Inbox, Timer, Chat, and workbench callers
- Public types, error contracts, tests, and recovery documentation
- Removal or deprecation of the direct `call/4` and `deliver/3` execution path

Out of scope:

- Merging Agent Operation with Background Run
- Changing Jido checkpoint ownership
- Adding exactly-once delivery claims
- A new runtime abstraction around Jido

## Planning Contract

### Technical Design

1. Add one canonical operation submission function that accepts a validated `Jido.Signal` and idempotency key.
2. Add a bounded await function that polls the exact retained result and updates the Agent Operation.
3. Implement synchronous execution as submit plus await. Do not call `Runtime.dispatch/3` from a product entry point.
4. Keep Signal construction and route input normalization as helpers before submission.
5. Keep Jido result acknowledgement separate from result publication. The publishing owner acknowledges only after its durable write succeeds.
6. Make the workbench use the durable contract for state-changing Action execution.
7. Keep in-memory Action workbench tests separate because they do not run a stored Agent.
8. Add recovery listing for pending and submitted operations. The recovery worker can reconcile to terminal state, but it must not publish a Session, Chat, Inbox, or Run result that another context owns.

### API Transition

- Change internal callers first.
- Route the root synchronous call through the durable implementation during one transition unit.
- Remove the old direct dispatcher entry point from public Jidoka APIs after all callers move.
- Do not add permanent aliases for the old private path.
- Preserve durable Action IDs, Signal types, operation IDs, and stored idempotency keys.

## Work Units

### U1 - Specify the operation API and state transitions

- Add public types and focused contract tests.
- Prove idempotent submit, exact lookup, terminal reconciliation, cancellation, and acknowledgement.

### U2 - Add await and synchronous execution

- Add bounded await without `Process.sleep/1` in tests.
- Return stable operation data for success and failure.

### U3 - Migrate all product callers

- Migrate Sessions, Chat, Inbox, Timer delivery, and the Agent workbench.
- Remove direct product use of `Runtime.dispatch/3`.

### U4 - Add operation recovery and remove the old path

- Reconcile orphaned pending and submitted operations.
- Remove obsolete direct call code and tests.
- Update public documentation.

## Verification

```sh
rg -n "Runtime\.dispatch|Jidoka\.call|Jidoka\.deliver" lib test
mix test test/jidoka/agents_test.exs
mix test test/jidoka/agents/operations_test.exs
mix test test/jidoka/sessions/recovery_test.exs
mix test test/jidoka/ingress/delivery_coordinator_test.exs
mix test test/jidoka/runs_test.exs
mix jido_v3.recovery
mix precommit
```

If the operation test path changes, use the current focused Agent Operation test file. The acceptance condition does not change.
