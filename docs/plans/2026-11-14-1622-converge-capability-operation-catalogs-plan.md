---
title: Converge the capability and operation catalogs
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Converge the Capability and Operation Catalogs

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Use one trusted source for versioned executable references while keeping machine-surface authorization in JidokaOps.
- **Means:** Add a provider contract at the capability boundary. Make JidokaOps project MCP and Jido Action surfaces from registered capabilities instead of owning a second executable registry.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Sequence:** Execute after the vocabulary plan and capability-retention review.
- **Success condition:** One executable ID and version has one trusted target, and all surface exposure remains explicit and authorized.

## Product Contract

### Requirements

- **R1:** `Jidoka.Capabilities.Catalog` is the one trusted executable reference registry.
- **R2:** JidokaOps owns principals, surfaces, effect, risk, dispatch, and adapter names.
- **R3:** A capability manifest does not grant authorization or surface exposure.
- **R4:** Registration does not expose an MCP tool or Jido Action.
- **R5:** Jidoka core does not depend on JidokaOps.
- **R6:** Application composition can add JidokaOps-provided entries without reversing the dependency direction.
- **R7:** Stable capability and machine-operation IDs do not change.

### Scope

In scope:

- Capability provider contract and Catalog startup composition
- JidokaOps operation definitions and surface projection
- MCP and Jido Action discovery and dispatch
- Signal send and claim entries
- Catalog, capability, JidokaOps, and MCP tests

Out of scope:

- Automatic authorization from a manifest
- Dynamic loading of arbitrary modules
- A general plugin system
- New MCP operations
- Making manual Inbox claim selectable before settlement operations exist

## Planning Contract

### Technical Design

#### Provider contract

- Add a provider contract owned by `Jidoka.Capabilities`.
- A provider returns validated versioned entries and operator metadata.
- Packaged Jidoka capabilities use one provider.
- JidokaOps implements another provider.
- `Jidoka.Application` composes provider modules when it starts the Catalog. This boundary already depends on both Jidoka and JidokaOps.
- Catalog startup rejects duplicate references unless the definitions are exactly equal.

#### JidokaOps projection

- Replace the static executable handler field in the second catalog with a reference to the canonical capability entry.
- Keep an immutable surface-policy projection with principals, surface names, schemas, effect, risk, and annotations.
- Resolve the trusted handler through the Capability Catalog at invocation time or at validated JidokaOps startup.
- Keep MCP tool names and Jido Action modules stable.

#### Agent selection

- The presence of a JidokaOps capability in the Catalog does not make it assignable.
- Signal send can become assignable only through an approved profile or exact Agent selection policy.
- Signal claim remains unavailable to stored Agents until complete, defer, fail, and lease-settlement operations exist.

### Failure Rules

- Catalog startup fails on duplicate IDs, invalid versions, invalid targets, or policy references to missing capabilities.
- JidokaOps startup fails when a configured surface refers to an incompatible capability kind.
- Public errors do not expose module names or raw exceptions.

## Work Units

### U1 - Add the provider contract and composition

- Add provider validation and duplicate tests.
- Move packaged entries behind the provider contract.

### U2 - Register JidokaOps executable entries once

- Add the JidokaOps provider.
- Preserve all current IDs and versions.

### U3 - Project and dispatch surfaces

- Make JidokaOps surface definitions resolve canonical entries.
- Remove the second executable lookup map.

### U4 - Verify policy and capability selection

- Prove that registration, assignment, readiness, and surface exposure remain separate.
- Run MCP and Agent capability tests.

## Verification

```sh
mix test test/jidoka/library_test.exs
mix test test/jidoka/capabilities
mix test test/jidoka_ops/catalog_test.exs
mix test test/jidoka_ops/actions/signals_test.exs
mix test test/jidoka_ops/mcp_test.exs
mix test test/jidoka_ops/mcp/handler_test.exs
mix precommit
```

Review the Boundary output and confirm that no Jidoka context depends on JidokaOps.
