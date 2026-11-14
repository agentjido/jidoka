---
title: Bridge Durable Product Operations to Retained Jido Results
date: 2026-11-14
category: architecture-patterns
module: Jidoka Agent operations
problem_type: architecture_pattern
component: service_object
severity: high
applies_when:
  - Submitting asynchronous Agent work that must survive a BEAM restart
  - Retrying work after Jidoka saved an operation but did not save submission state
  - Returning an Agent result without exposing a process-bound Pending handle
related_components:
  - database
  - testing_framework
tags:
  - agent-operation
  - durable-turn
  - result-handoff
  - idempotent-retry
  - signal-codec
---

# Bridge Durable Product Operations to Retained Jido Results

## Context

Jidoka and Jido own different durable facts for one asynchronous request.
Jidoka owns the product operation and its idempotency key. Jido owns Agent
execution, checkpoint revisions, and the exact terminal Turn result.

A `Jido.AgentServer.Pending` value cannot cross this boundary. It belongs to
the submitting process. It cannot support a product request after that process
or the BEAM stops.

## Guidance

Use one ID for the Jidoka Agent Operation and the Jido Turn. Store the Jidoka
record before submission. Submit the Signal with `result_handoff: true` and the
stored ID as `turn_id`. Jido then retains one terminal result in its durable
record. It blocks later mutable Turns until the result is acknowledged.

On retry, use this order:

1. Read the Jidoka operation by Agent ID and idempotency key.
2. Ask Jido for the exact Turn result.
3. If the Turn is active, mark the Jidoka operation as submitted.
4. If the stored operation is still pending, submit the same Turn ID.
5. Copy a terminal Jido result into the Jidoka operation.
6. Clear the Jido result before Jidoka marks the operation as acknowledged.

This order covers a stop after the product write and a stop after Jido accepts
the Turn. Jido result acknowledgement is idempotent. The Jidoka state change is
also idempotent.

## Burn-in finding

Jido input validation can return a JSON object with atom keys after Agent
activation, while the same input can have string keys before activation. Both
values have the same JSON meaning, but direct Elixir map comparison reports a
difference.

Canonicalize the Signal map through JSON before Jidoka stores or compares it.
Do not change the trusted Signal that Jido executes. This keeps the database
value portable and makes idempotency stable across activation state.

## Evidence

- `Jidoka.Agents.Store` keeps the operation and result transition rules.
- `Jidoka.Runtime` contains the process-bound submit handle and returns only a
  Turn ID or a process-neutral map.
- `Jidoka.Agents.OperationsTest` proves exact retry, Instance restart, retained
  result recovery, and idempotent acknowledgement.
- Storage schema contract tests prove the table on SQLite and PostgreSQL.
