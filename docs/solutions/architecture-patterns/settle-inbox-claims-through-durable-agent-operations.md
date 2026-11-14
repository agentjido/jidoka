---
title: Settle Inbox Claims Through Durable Agent Operations
date: 2026-11-14
category: architecture-patterns
module: Jidoka Ingress delivery
problem_type: architecture_pattern
component: service_object
severity: high
applies_when:
  - Delivering a stored Signal after the accepting process has stopped
  - Resuming an Inbox claim after a coordinator or worker restart
  - Preventing two overlapping workers from applying one Signal twice
related_components:
  - database
  - testing_framework
tags:
  - inbox
  - durable-operation
  - lease
  - idempotent-retry
  - result-handoff
---

# Settle Inbox Claims Through Durable Agent Operations

## Context

An Inbox claim proves the right to settle one stored item for a short time. It
does not prove that Agent execution has not already started. A worker can stop
after Jido accepts the Turn, after Jido commits the Turn, or after Jidoka
acknowledges the retained result.

Starting a new Turn after each worker restart can apply one Signal more than
once. Keeping a process PID or `Jido.AgentServer.Pending` value in the Inbox
does not solve this problem because those values do not survive a process
restart.

## Guidance

Use the Inbox Item ID as the stable Agent Operation idempotency identity. The
operation ID remains the exact Jido Turn ID. On each delivery attempt:

1. Resume or create the database claim.
2. Find the Agent Operation by Agent ID and Inbox Item identity.
3. Submit only when no terminal operation exists.
4. Poll the process-neutral operation until it is terminal.
5. Acknowledge the retained Jido result.
6. Complete or dead-letter the Inbox claim.

If the worker stops before step 5, the next worker reads the same retained
result. If it stops after step 5, the next worker reads the acknowledged
operation and settles the claim. Both paths avoid a second Agent mutation.

Keep the claim lease and operation record separate. The lease can expire and
change its claim ID. The Inbox Item identity and Agent Operation do not change.
This distinction lets two overlapping workers converge on one result.

Work for a disabled or temporarily unavailable Agent is deferred. A terminal
failed, cancelled, or timed-out Agent Operation is acknowledged and moves the
Inbox Item to `dead_letter`.

## Evidence

- `Jidoka.Ingress.DeliveryCoordinator` polls durable candidate rows and starts
  bounded supervised workers.
- `Jidoka.Ingress.Delivery` uses only the public `Jidoka.Agents` operation API
  for Agent execution.
- `Jidoka.Ingress.DeliveryCoordinatorTest` proves automatic delivery, active
  claim restart, the acknowledgement-to-settlement crash gap, and disabled
  Agent deferral.
- The same focused tests pass with SQLite and PostgreSQL.
