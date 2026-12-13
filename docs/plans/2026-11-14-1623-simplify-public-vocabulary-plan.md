---
title: Simplify Jidoka public vocabulary
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code-and-documentation
product_contract_source: direct-request
---

# Simplify Jidoka Public Vocabulary

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Give each public product concept one distinct name and remove terms that require repeated qualification.
- **Means:** Adopt one vocabulary table, update public copy and APIs, and preserve stable durable identifiers unless a rename is required for correctness.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Sequence:** Execute after the capability-retention review and before the durable work, Chat-first, and catalog-convergence plans.
- **Success condition:** Product documentation and UI use one term for each concept, and no two public concepts use the same unqualified name.

## Approved Vocabulary

| Public term | Meaning | Replaces or limits |
| --- | --- | --- |
| Agent Template | A reusable Catalog entry used to create an Agent | Catalog Agent Definition |
| Agent Definition | The canonical versioned document copied into one durable Agent | Agent document when it means stored definition |
| Agent | One durable identity with definition, state, checkpoint, Inbox, and schedules | Bot as a product entity |
| Live Agent Process | The current local Jido process for an Agent | Runtime Agent when process identity is meant |
| Agent Builder | The product flow that creates an Agent from an Agent Template | Bot Builder |
| Agent Operation | One durable request to one Agent and its retained Turn result | Durable Agent request, when used as a synonym |
| Background Run | One durable workflow that can wait and use Agent Operations | Generic background task |
| Machine Operation | A versioned operation that can be exposed through MCP or a Jido Action | Jidoka Operation |
| Capability Catalog | The public inventory of trusted versioned capabilities | Capability Library as a public term |
| Capability Description | Operator-safe capability metadata and readiness | Manifest in user-facing copy |
| Chat Room | The user-visible conversation, including a direct message | Direct Session or DM record |
| Session | Internal per-Agent model history for one Chat binding | User-visible conversation |
| Schedule | Jidoka's durable delayed or recurring product record | Timer when the product record is meant |
| Timer | Jido's timer plugin, occurrence, and delivery protocol | Scheduler in current Jido integration text |

## Product Contract

### Requirements

- **R1:** UI copy uses Agent, Agent Template, Agent Builder, Chat Room, and Capability Catalog.
- **R2:** Public documentation does not use Bot as a second entity.
- **R3:** Agent Operation and Machine Operation are always distinct.
- **R4:** Stored Agent Definition remains separate from the derived `Jido.Agent` value.
- **R5:** Schedule and Timer use follows the ownership table above.
- **R6:** Stable Signal types, capability IDs, event types, database table names, and persisted values do not change only for wording.

### Scope

In scope:

- `CONCEPTS.md`, README, architecture and operations documents
- Public module documentation, types, function names, and UI copy
- Bot Builder service and form naming
- JidokaOps public naming
- Tests that assert public names or copy
- Project instructions when the new terms affect architectural rules

Out of scope:

- Renaming durable IDs or event types for style
- Schema changes without a required contract change
- Module splitting
- Changing behavior while names change

## Planning Contract

### Rename Policy

- This unreleased schema can use a clean code rename, but durable values stay stable.
- Do not add aliases for private module names.
- For a public function rename, migrate all repository callers in the same work unit.
- Add a temporary compatibility function only when an external supported caller is known. Mark its removal condition.
- Do not rename the upstream Jido terms `Agent`, `Action`, `Flow`, `Plugin`, `Skill`, `Turn`, or `Timer`.

## Work Units

### U1 - Establish the vocabulary source

- Replace the glossary with the approved table and precise ownership notes.
- Update module-boundary and onboarding terminology.

### U2 - Rename Agent authoring surfaces

- Rename Bot Builder modules, functions, form names, DOM IDs, copy, and tests to Agent Builder.
- Use Agent Template for Catalog template choices.

### U3 - Rename machine-operation surfaces

- Use Machine Operation in public docs and types.
- Keep the `JidokaOps` namespace unless a separate package rename is approved.

### U4 - Normalize Catalog, Chat, Session, Schedule, and Timer copy

- Make user-facing and operator-facing terms follow the table.
- Preserve internal Manifest module names when a rename adds no maintenance value.

### U5 - Run a forbidden-term and consistency review

- Search for stale product terms.
- Classify each remaining match as upstream, durable compatibility, historical plan, or defect.

## Verification

```sh
rg -n "Bot Builder|catalog-backed bot|Jidoka Operation|Capability Library|Jido Scheduler" README.md CONCEPTS.md docs lib test
mix test test/jidoka/agents/bot_builder_test.exs
mix test test/jidoka_web/live/agent_workbench_live_test.exs
mix test test/jidoka_ops
mix precommit
```

Historical plans can retain historical wording. Active guides, code documentation, and UI copy must use the approved terms.
