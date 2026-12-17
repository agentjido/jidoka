---
title: Review Jidoka capability retention
type: review-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: review-ready
domain: software
execution: analysis
product_contract_source: direct-request
---

# Review Jidoka Capability Retention

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Decide which current capabilities remain public product features, become private adapters, move to examples, or are removed.
- **Means:** Build a current inventory from exports, routes, application children, durable resources, production callers, tests, and upstream contracts. Score each candidate against product value and maintenance cost.
- **Authority:** Read-only review. The review does not remove code, data, routes, or documentation.
- **Success condition:** Every reviewed capability has an evidence-backed retention decision and a bounded follow-up plan when change is approved.
- **Next owner:** The Jidoka product and architecture owner.

## Approved Product Inputs

- Chat remains a core product capability.
- Every user conversation, including a direct message, uses Chat.
- Sessions remain internal execution history behind Chat.
- Stored, Derived, and Runtime views remain separate.
- Agent Operation and Background Run remain separate.
- Permanent Agent deletion and archive remain separate unless a later retention decision changes that contract.
- Large-module splitting is on hold.

## Review Set

Review these candidates individually:

1. `Jidoka.Workspaces` and `Jidoka.Workspaces.Handle`
2. Broad `Jidoka.Inference` execution delegates beyond model discovery, credentials, selection, verification, and the required `Jido.AI.InferenceClient` contract
3. `:agent_readiness` Background Run and its Flow and Action
4. `:agent_approval` Background Run and approval resources
5. Manual Inbox claim as a JidokaOps Machine Operation
6. Public Session creation, listing, selection, close, and message APIs after Chat becomes the user surface
7. Root `Jidoka` delegates that duplicate context APIs without a transport need
8. Action workbench as a production operator surface versus a development surface
9. System and admin workbenches
10. Public Workspaces, Chat, Runs, and recovery OTP exports that are present only for application startup or tests

Do not reopen Chat retention in this review. Review only its public and internal surface shape.

## Decision Classes

Each item receives exactly one class:

- **Keep public:** It is a current product capability with a named user and supported contract.
- **Keep internal:** It is required for implementation or an upstream behavior but is not a product surface.
- **Move to example or development:** It is useful for demonstration, test, or diagnosis only.
- **Remove:** It has no current product or platform requirement.
- **Blocked:** A named product or dependency decision is missing.

## Evidence Matrix

For each item, record:

- Public APIs and routes
- Application supervision children
- Production callers outside its own boundary
- Durable tables, migrations, and stored data
- Upstream behaviors or callbacks that require it
- User-visible UI and documentation
- Security and authorization exposure
- Test volume and special test infrastructure
- Failure and recovery obligations
- Removal or privatization blast radius
- Selected decision class and reason

## Review Method

1. Inventory exported functions from `Jidoka`, context roots, and Boundary exports.
2. Inventory Phoenix routes, MCP tools, Jido Actions, and application children.
3. Use `rg` and `mix xref` to identify production callers. Treat dynamic framework callbacks separately.
4. Map every candidate to Ash resources and migrations.
5. Check upstream behavior contracts before classifying adapter functions as unused.
6. Compare each candidate with the approved Chat-first and durable-work direction.
7. Estimate removal and retention cost with small, medium, or large bands. Do not invent calendar estimates.
8. Produce one decision brief and separate follow-up plan candidates. Do not edit implementation code during the review.

## Candidate-Specific Questions

### Workspaces

- Is an Agent workspace part of the next product surface, or only a prior experiment?
- Does any runtime capability require filesystem or command workspaces through this context?

### Inference

- Which callbacks are required by `Jido.AI.InferenceClient`?
- Which functions are product configuration functions versus a ReqLLM mirror?
- Can required execution callbacks remain private behind the behavior implementation?

### Runs

- Is Agent readiness a product workflow or only a Jido Durable burn-in proof?
- Is human approval a committed product capability for Chat and Agent tools?
- Does Timer delivery remain the only required Background Run kind?

### Inbox claim

- Does automatic delivery make manual claim unnecessary?
- If claim remains, where are complete, defer, and fail operations and lease authority enforced?

### Sessions

- Which APIs must remain public to Chat?
- Which root delegates should disappear when users no longer open Sessions directly?

## Completion Evidence

- One matrix covers every item in the review set.
- Every Keep public decision names a user and current surface.
- Every Keep internal decision names the required caller or upstream contract.
- Every Remove decision includes durable-data and migration impact.
- Every Blocked item names the missing owner decision.
- Follow-up plans do not combine unrelated removals.

## Suggested Commands

```sh
rg "^  def(delegate)? " lib/jidoka.ex lib/jidoka/*.ex
rg -n "Jidoka\.Workspaces|Jidoka\.Inference|agent_readiness|agent_approval|signals/claim" lib config test docs
rg -n "live |forward |get |post " lib/jidoka_web/router.ex
mix xref graph --label compile
mix xref graph --label runtime
git status --short
```

The final review is evidence, not implementation authority.
