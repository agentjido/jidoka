---
title: Correct Jidoka documentation drift
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: documentation
execution: documentation
product_contract_source: direct-request
---

# Correct Jidoka Documentation Drift

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Make active Jidoka documentation describe the implemented Jido v3 behavior and the approved public vocabulary.
- **Means:** Reconcile active guides with source, tests, and the completed recovery gate. Remove stale claims and add narrow consistency checks.
- **Authority:** This plan defines local documentation and test changes. It does not grant commit or push authority.
- **Sequence:** Execute after the vocabulary, durable work, Chat-first, recovery-loop, and catalog-convergence plans.
- **Success condition:** An operator can use the active documentation without finding a known contradiction with current code.

## Product Contract

### Known Drift to Correct

- README says automatic Inbox delivery is absent, but the application starts `Jidoka.Ingress.DeliveryCoordinator`.
- README and `CONCEPTS.md` use Jido Scheduler where current code uses `Jido.Plugin.Timer`.
- Active documents must reflect the approved Chat-first surface.
- Active documents must reflect the one durable Agent work contract.
- Active documents must reflect the converged Capability Catalog and public vocabulary.

### Scope

In scope:

- `README.md`
- `CONCEPTS.md`
- Active files under `docs/architecture/`, `docs/operations/`, and current release guides
- Relevant `AGENTS.md` architectural statements
- Narrow documentation contract tests or repository checks

Out of scope:

- Rewriting historical plans to match later implementation
- Marketing copy outside this repository
- New product behavior
- Generated API reference output

## Planning Contract

### Source Order

For each active claim, use this evidence order:

1. Public Jidoka API and current runtime code.
2. Current focused tests and `mix jido_v3.recovery`.
3. Current architecture and operation guides.
4. README and glossary summaries.

When sources conflict, correct the summary document. Do not change source behavior to preserve stale text.

### Required Updates

- Describe automatic Inbox delivery, leases, durable Agent Operations, settlement, and recovery.
- Describe Jidoka Schedule ownership and Jido Timer ownership.
- Describe Chat Room as the only user conversation surface and Session as internal history.
- Describe synchronous work as a convenience over durable Agent Operations.
- Describe one Capability Catalog and separate machine-surface policy.
- Update first-run, Agent Builder, and workbench descriptions.
- Remove claims for capabilities removed by the retention review.

### Drift Guard

Add only stable checks. Good checks include:

- Current module and route names referenced by active guides exist.
- Forbidden stale statements are absent.
- The named recovery command and documented Mix aliases exist.

Do not test long prose strings that will create unnecessary maintenance.

## Work Units

### U1 - Build an active-document claim inventory

- List each statement affected by the approved plans.
- Link it to current source or a focused test.

### U2 - Update README, glossary, and architecture guides

- Correct behavior and vocabulary.
- Remove duplicate explanations when one canonical guide can be linked.

### U3 - Update operations and recovery guides

- Keep commands exact and store-target rules explicit.
- Verify SQLite and PostgreSQL command examples.

### U4 - Add stable drift checks and verify

- Add narrow checks where repeated drift is likely.
- Run format, documentation tests, recovery gate, and precommit.

## Verification

```sh
rg -n "does not include automatic delivery|Jido Scheduler|Bot Builder|Jidoka Operation" README.md CONCEPTS.md docs/architecture docs/operations
mix help jido_v3.recovery
mix jido_v3.recovery
mix precommit
```

Review rendered Markdown links and code blocks. Historical plans are not failures unless an active guide links to them as current behavior.
